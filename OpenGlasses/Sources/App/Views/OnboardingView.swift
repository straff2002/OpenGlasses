import SwiftUI
import AVFoundation
import CoreLocation
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
import Speech

/// Full-screen onboarding flow — Apple HIG compliant.
///
/// Pages (`OnboardingFlow.Page`), assistant first and devices last (Plan FY P2):
///   1. Welcome — what Avenkin is, AI transparency disclosure
///   2. Choose Provider — pick an AI provider (large tap targets)
///   3. Access Key — paste key, link to get one, inline validation
///   4. Services — optional voice and search keys
///   5. Permissions
///   6. Name Your Assistant
///   7. Add a Device — this phone is a complete answer; glasses are one tap away
///   8. Ready — success, get started
///
/// Design: the system's own language, on the OGDesign foundation — warm canvas,
/// grouped lists for anything list-shaped, standard field affordances, Dynamic
/// Type text styles throughout (no fixed point sizes), and the app accent as the
/// single call-to-action colour. Colour is never the only carrier of meaning:
/// selection, permission state and validation all say what they are in words.
/// Follows Apple Generative AI HIG — discloses AI use, sets expectations,
/// communicates that responses may contain errors.
struct OnboardingView: View {
    @Binding var isVisible: Bool
    @EnvironmentObject var appState: AppState
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Moves VoiceOver to the new page's title on every page change, so the flow
    /// reads from the top instead of leaving focus wherever the last button was.
    @AccessibilityFocusState private var focusedPage: Int?

    @State private var page: OnboardingFlow.Page = .welcome
    @State private var selectedProvider: LLMProvider?
    @State private var showingHelp = false
    @State private var apiKey = ""
    @State private var modelName = ""
    @State private var isValidating = false
    @State private var validationError: String?
    @State private var keyValid = false
    @State private var availableModels: [ModelFetcher.RemoteModel] = []
    @State private var selectedModelId: String?
    /// A chat template picked instead of a built-in provider; `selectedProvider` is `.custom` then.
    @State private var selectedTemplateID: String?
    @State private var workspaceID = ""
    @State private var modelStudioRegion: ModelStudioRegion = .beijing
    /// Read once, so the list doesn't reorder under the user.
    private let chinaFirst = OnboardingProviderPolicy.prefersChinaReachableProvidersOnThisDevice

    // Sign in with Claude (OAuth) — the no-API-key path for the Anthropic provider. Same
    // service the model editor uses; a connected account means requests authenticate with
    // the user's Claude subscription (`AnthropicAuth.resolveCredential` falls back to it
    // whenever the saved model's key is empty).
    @ObservedObject private var claudeOAuth = ClaudeOAuthService.shared
    @ObservedObject private var chatgptOAuth = ChatGPTOAuthService.shared

    /// Plan KA P1: what the key just saved can also do, shown once at the top of the next page.
    @State private var keyCard: ModelRoleKeyCard?
    @State private var keyCardOffered = false

    // Optional service keys
    @State private var elevenLabsKey = ""
    @State private var perplexityKey = ""
    @State private var searxngBaseURL = Config.searxngBaseURL

    // Permissions state
    /// Row titles whose permission iOS has already refused. See `permissionRow`.
    @State private var deniedPermissions: Set<String> = []
    @State private var micGranted = false
    @State private var locationGranted = false
    @State private var bluetoothConfigured = false
    @State private var speechGranted = false
    @State private var homeKitGranted = false

    // Reinstall welcome-back (page 1 variant). Captured at view init, so the page does not change
    // shape underneath a user who is reading it.
    @State private var isWelcomeBack = Config.isReinstallLaunch

    // Offline-model offer (Plan DH P2) — the optional download on the keyless path.
    @State private var offlineOffer: OfflineModelOffer.Verdict?
    @State private var isDownloadingOfflineModel = false
    @State private var offlineDownloadError: String?

    // Assistant name (page 7, Plan FE P6) — prefilled with whatever the assistant is called now,
    // which on a fresh install is OpenGlasses. Skipping the page keeps exactly that.
    @State private var assistantName = Config.assistantDisplayName
    @State private var assistantNameRefused = false

    // Add a device (page 7, Plan FY P2). The glasses rows start open for someone set up for
    // Field Assist, and one tap away for everyone else.
    @State private var showingGlassesSetup = OnboardingFlow.glassesStartOpen(
        fieldAssistSetUp: LicenseService.shared.activeLicense != nil || OrgProfileManager.shared.isManaged,
        glassesSupported: GlassesSupportPolicy.isSupported)
    #if !AVENKIN_PHONE_ONLY
    // Plan OC: which glasses, asked first once the glasses rows are open. Starts at the stored
    // answer (Meta's glasses for a new phone), so the Meta rows show as they always did.
    @State private var glassesFamilyAnswer: OnboardingGlassesFamilyRows.Answer? = .family(GlassesFamily.chosen)
    #endif
    @State private var cameraGranted = false
    @State private var metaRegistered = false
    @State private var registrationStatus = ""

    // Plan CT PR 3: an organisation's code, scanned from the welcome page.
    @ObservedObject private var orgProfile = OrgProfileManager.shared
    /// Plan CT 3a: the key-or-code sheet, what it handed back, and what came of it.
    @State private var showingOrgKeyEntry = false
    @State private var orgEntryOutcome: OrgKeyEntrySheet.Outcome?
    @State private var orgEntryMessage: String?
    /// "Set up with my company" was chosen here, so the profile coming into force carries the
    /// person on from the welcome page (`OrgFirstRun.continuesFromWelcome`).
    @State private var tookCompanyRoute = false
    @ObservedObject private var license = LicenseService.shared
    @State private var isRegistering = false

    // Plan KH P1: what they want it for first, on the Ready page. Starts on Everyday so "Try it
    // now" is a real choice from the first frame. Nothing is stored until they act on it.
    @State private var firstIntent: ScenarioIntent = .everyday

    // Metrics that sit beside type and have to scale with it.
    @ScaledMetric(relativeTo: .body) private var rowMinHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var iconTile: CGFloat = OGMetrics.iconTile
    @ScaledMetric(relativeTo: .largeTitle) private var logoSize: CGFloat = 76
    @ScaledMetric(relativeTo: .largeTitle) private var successGlyph: CGFloat = 56

    /// The pages this first run walks (Plan ND P2): the managed route on a phone a company
    /// manages, every page but the language line on any other. Read live, so the route changes
    /// under the welcome page the moment "Set up with my company" puts a profile in force.
    private var route: [OnboardingFlow.Page] { OnboardingFlow.route(managed: managedInputs) }

    /// What the company decided, when one manages this phone.
    private var managedInputs: ManagedOnboardingPlan.Inputs? {
        #if DEBUG
        if let fixture = UITestSupport.managedOnboardingFixture { return fixture.inputs }
        #endif
        guard let profile = orgProfile.profile else { return nil }
        return ManagedOnboardingPlan.Inputs(
            organisationChoseModel: orgChoseModel,
            aiChoices: ManagedOnboardingPlan.knownChoices(profile.aiChoices?.providers),
            editionUsesGlasses: GlassesSupportPolicy.isSupported)
    }

    /// The company that manages this phone, by name.
    private var managedOrganization: String? {
        #if DEBUG
        if let fixture = UITestSupport.managedOnboardingFixture { return fixture.organization }
        #endif
        return orgProfile.profile?.organizationName
    }

    /// The company's assistant choices this phone can offer, or nil for the full provider list.
    private var offeredChoices: [LLMProvider]? {
        guard let inputs = managedInputs, !inputs.organisationChoseModel else { return nil }
        return ManagedOnboardingPlan.offered(choices: inputs.aiChoices,
                                             appleIntelligence: FirstRunDefaults.appleIntelligenceAvailable,
                                             localModel: offlineModelIsOfferable)
    }

    /// On to the page after `current` on this run's route, or finish after its last.
    private func advance(from current: OnboardingFlow.Page) {
        if let next = OnboardingFlow.page(after: current, in: route) {
            go(to: next)
        } else {
            completeOnboarding()
        }
    }

    var body: some View {
        ZStack {
            OGTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                // Content — uses conditional views instead of paged TabView
                // so text fields on the API key page respond to taps immediately
                // (paged TabView's swipe gestures steal focus from text fields)
                Group {
                    switch page {
                    case .welcome: welcomePage
                    case .provider: providerPage
                    case .accessKey: apiKeyPage
                    case .services: servicesPage
                    case .permissions: permissionsPage
                    case .language: languagePage
                    case .assistantName: assistantNamePage
                    case .addDevice: addDevicePage
                    case .ready: readyPage
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(pageChange, value: page)
            }
        }
        .onChange(of: page) { _, newPage in focusedPage = newPage.rawValue }
        .onChange(of: orgProfile.isManaged) { wasManaged, isManaged in
            guard OrgFirstRun.continuesFromWelcome(
                tookCompanyRoute: tookCompanyRoute, onWelcomePage: page == .welcome,
                wasManaged: wasManaged, isManaged: isManaged) else { return }
            tookCompanyRoute = false
            advance(from: .welcome)
        }
        .onAppear { refreshOfflineOffer() }
    }

    /// One animation for every page transition — nil under Reduce Motion, which
    /// also stops the page indicator sliding.
    private var pageChange: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.3)
    }

    private func go(to next: OnboardingFlow.Page) {
        withAnimation(pageChange) { page = next }
    }

    // MARK: - Header

    /// Page indicator, with Back overlaid on the leading edge so the flow can be
    /// walked in both directions (the page index used to only ever increment).
    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(route, id: \.self) { dot in
                    Capsule()
                        .fill(dot == page ? accent : Color(.tertiarySystemFill))
                        .frame(width: dot == page ? 24 : 8, height: 4)
                        .animation(pageChange, value: page)
                }
            }
            // The dots are decoration: 4pt tall, so as an accessibility element they are a
            // target no finger could find, and VoiceOver would stop on them on the way to the
            // page. Where in the flow the user is now rides on the page title instead — the
            // element focus is moved to on every page change, which is where the question is
            // actually asked. See `pagePosition`.
            .accessibilityHidden(true)

            if page != .welcome {
                HStack {
                    Button {
                        go(to: OnboardingFlow.page(before: page, in: route))
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                    .accessibilitySortPriority(2)
                    Spacer()
                }
                .padding(.leading, 8)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    /// Where in the flow this page sits, spoken as the title's *value* so it is heard on arrival
    /// and re-heard on every page change, without becoming a stop of its own.
    private var pagePosition: String {
        let position = (route.firstIndex(of: page) ?? 0) + 1
        return String(localized: "Page \(position) of \(route.count)")
    }

    /// The title block every page opens with — the VoiceOver landing point.
    ///
    /// A page whose body is a `List` puts this in the list's `.safeAreaBar(edge: .top)`, not above
    /// it in the stack: the rows then scroll under the title behind the soft scroll-edge effect.
    /// Stacked above, the list's top edge cut a half-scrolled section header in two right under
    /// the subtitle, which read as garbled text (TestFlight screenshot, build 846).
    private func pageTitle(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey? = nil, page index: OnboardingFlow.Page) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(pagePosition)
                .accessibilityFocused($focusedPage, equals: index.rawValue)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }

    // MARK: - Page 1: Welcome

    /// The first page has two shapes. A reinstall gets the welcome-back variant; everyone else
    /// gets the introduction, unchanged.
    @ViewBuilder
    private var welcomePage: some View {
        if let licensee = OrgFirstRun.holdingLicensee(licence: license.activeLicense,
                                                      isManaged: orgProfile.isManaged) {
            orgHoldingPage(licensee)
        } else if isWelcomeBack {
            welcomeBackPage
        } else {
            firstRunWelcomePage
        }
    }

    /// What a delete-and-reinstall lands on.
    ///
    /// The app's own preferences went with the delete and its Keychain did not, and the copy says
    /// exactly that and nothing more — the one thing this page must never imply is that settings
    /// come back, because they don't. Both exits finish onboarding (`completeOnboarding` on the
    /// restore side, the full flow on the other), so the completion flag is written and the
    /// glasses stack is configured whichever the user picks.
    private var welcomeBackPage: some View {
        VStack(spacing: 0) {
            centeredScroll {
                VStack(spacing: 14) {
                    LogoIcon(size: logoSize)
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)

                    Text("Welcome back")
                        .font(.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(pagePosition)
                        .accessibilityFocused($focusedPage, equals: 0)

                    Text("Your sign-ins and access keys are still on this iPhone.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                OGCard {
                    OGRow(
                        "Sign-ins and keys kept",
                        icon: "key.horizontal",
                        subtitle: "Provider keys and connected accounts are stored securely on the device, so they survived the reinstall.",
                        showsChevron: false
                    )
                    OGDivider()
                    OGRow(
                        "Settings start fresh",
                        icon: "slider.horizontal.3",
                        subtitle: "Your preferences — voice, personas, permissions and the rest — were removed with the app and begin at their defaults.",
                        showsChevron: false
                    )
                }
            }

            pageFooter {
                primaryButton("Restore my setup") {
                    completeOnboarding()
                }
                Button("Set up fresh") { go(to: .provider) }
                    .buttonStyle(.ogQuiet)
            }
        }
    }

    private var firstRunWelcomePage: some View {
        VStack(spacing: 0) {
            centeredScroll {
                VStack(spacing: 14) {
                    LogoIcon(size: logoSize)
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)

                    Text("Avenkin")
                        .font(.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(pagePosition)
                        .accessibilityFocused($focusedPage, equals: 0)

                    // The tagline and the positioning sentence, in the owner's words (Plan FY P2.1):
                    // the assistant first, the devices last.
                    Text("Your AI. Your terms.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    #if AVENKIN_PHONE_ONLY
                    Text("Avenkin is a private AI assistant that works for you, not for a platform: your choice of AI, your memory on your device, on your iPhone, through headphones or AirPods, or from your watch.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    #else
                    Text("Avenkin is a private AI assistant that works for you, not for a platform: your choice of AI, your memory on your device, on your iPhone, through headphones or AirPods, from your watch or with your glasses.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    #endif
                }

                // AI transparency disclosure (Apple Generative AI HIG)
                OGCard {
                    OGRow(
                        "Powered by AI",
                        icon: "brain.head.profile",
                        subtitle: "Conversations are processed by the AI provider you choose. Responses are generated by AI and may not always be accurate.",
                        showsChevron: false
                    )
                    OGDivider()
                    OGRow(
                        "Your keys, your data",
                        icon: "lock.shield",
                        subtitle: "Your access key connects directly to your provider. We never see or store your conversations.",
                        showsChevron: false
                    )
                    OGDivider()
                    OGRow(
                        "Microphone access",
                        icon: "mic.badge.xmark",
                        subtitle: "Voice input is processed on-device for wake word detection and sent to your provider for transcription.",
                        showsChevron: false
                    )
                }

                // A phone set up from an organisation's code still needs its AI provider: a
                // profile never carries a key (Plan CT), so onboarding carries on from here.
                if let organization = managedOrganization {
                    if orgChoseModel {
                        OGNotice(text: "Managed by \(organization). Your organisation chose the AI model, so there is nothing to pick.",
                                 systemImage: "building.2")
                    } else {
                        OGNotice(text: "Managed by \(organization). Next, choose the AI provider your organisation uses.",
                                 systemImage: "building.2")
                    }
                }
                if let orgEntryMessage {
                    OGNotice(text: orgEntryMessage, systemImage: "info.circle")
                }
            }

            pageFooter {
                primaryButton("Get Started") {
                    advance(from: .welcome)
                }
                if managedOrganization == nil {
                    Button("Set up with my company") {
                        orgEntryMessage = nil
                        tookCompanyRoute = true
                        showingOrgKeyEntry = true
                    }
                    .buttonStyle(.ogQuiet)
                }
                skipButton()
            }
        }
        .sheet(isPresented: $showingOrgKeyEntry, onDismiss: {
            // Acted on only once the entry sheet has gone, so the review sheet is not asked to
            // present while this one is still dismissing.
            guard let outcome = orgEntryOutcome else { return }
            orgEntryOutcome = nil
            switch outcome {
            case .licence(let code): startOrgLicence(code)
            case .scanned(let code): appState.openScannedOrganisationCode(code)
            }
        }) {
            OrgKeyEntrySheet(service: appState.orgEnrolment) { orgEntryOutcome = $0 }
        }
    }

    /// Whether the organisation's profile names the AI model, so the provider and key pages are
    /// not the technician's to fill in.
    private var orgChoseModel: Bool { orgProfile.organizationModel != nil }

    /// A licence entered on the welcome page (Plan CT 3a). One that names its organisation's
    /// profile is activated at once — it is verified offline — and the page holds on "Setting up
    /// for …" until the profile is in force; an Avenkin Office company's is not activated (its phones
    /// are added from the Office); one that names none activates as it always has.
    private func startOrgLicence(_ code: String) {
        switch appState.orgEnrolment.openLicence(code) {
        case .enrolling:
            _ = try? license.activate(code: code)
        case .plain:
            do {
                let payload = try license.activate(code: code)
                orgEntryMessage = String(localized: "Field Assist is licensed to \(payload.licensee).")
            } catch {
                orgEntryMessage = error.localizedDescription
            }
        case .refused(let message), .office(let message):
            orgEntryMessage = message
        }
    }

    /// "Setting up for ⟨licensee⟩": the licence is active and its organisation's profile is not in
    /// force yet. No "Skip setup" here — the way out is a different key, not the general app.
    private func orgHoldingPage(_ licensee: String) -> some View {
        VStack(spacing: 0) {
            centeredScroll {
                VStack(spacing: 14) {
                    Image(systemName: "building.2")
                        .font(.system(size: 44))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    pageTitle("Setting up for \(licensee)", page: .welcome)
                }
                OrgSetupStatus(service: appState.orgEnrolment)
            }

            pageFooter {
                primaryButton("Try Again") {
                    if let code = license.storedCode {
                        _ = appState.orgEnrolment.openLicence(code)
                    }
                }
                RemoveLicenceCodeButton {
                    license.clear()
                    appState.orgEnrolment.dismiss()
                    tookCompanyRoute = true
                    showingOrgKeyEntry = true
                } label: {
                    Text("Use a different key")
                }
                .buttonStyle(.ogQuiet)
            }
        }
    }

    /// A scroll view whose content sits centred while it fits and scrolls once
    /// it doesn't — which is what keeps the two hero pages composed at default
    /// sizes without truncating them at AX5.
    private func centeredScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let body = VStack(spacing: 26, content: content)
        return GeometryReader { proxy in
            ScrollView {
                body
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .center)
            }
        }
    }

    // MARK: - Page 2: Choose Provider

    @ViewBuilder
    private var providerPage: some View {
        VStack(spacing: 0) {
            if let choices = offeredChoices {
                companyChoicesPage(choices)
            } else {
                fullProviderPage
            }
            Button("Help choosing an AI") { showingHelp = true }
                .padding(.vertical, 8)
        }
        .sheet(isPresented: $showingHelp) { AppHelpSheet(startingTopic: AppHelp.topic("models")) }
    }

    /// Plan ND P2: the assistants the company offers, and nothing else. Only on a managed phone
    /// whose profile names `aiChoices` and pins no model.
    private func companyChoicesPage(_ choices: [LLMProvider]) -> some View {
        VStack(spacing: 0) {
            List {
                Section {
                    ForEach(choices, id: \.self) { provider in
                        switch provider {
                        case .chatgpt:
                            providerRow(.chatgpt, name: "ChatGPT", model: "Codex",
                                        detail: "Sign in with your own ChatGPT account",
                                        icon: "person.crop.circle.badge.checkmark")
                        case .local:
                            providerRow(.local, name: String(localized: "On this iPhone"), model: offeredLocalModelId,
                                        detail: "Downloads a model now. No account, works offline.",
                                        icon: "iphone")
                        case .appleOnDevice:
                            providerRow(.appleOnDevice, name: String(localized: "On this iPhone"), model: "Apple Intelligence",
                                        detail: "Runs on this iPhone. Nothing to download.",
                                        icon: "iphone")
                        default:
                            providerRow(provider, name: provider.displayName, model: provider.defaultModel,
                                        detail: "Offered by your company", icon: "sparkles")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle("Choose your assistant", "Your company offers these.", page: .provider)
            }
            .ogFormStyle()

            if selectedProvider != nil {
                pageFooter {
                    primaryButton("Continue") {
                        configureDefaults()
                        advance(from: .provider)
                    }
                }
            }
        }
    }

    private var fullProviderPage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    // The keyless path, first because it is the one that needs nothing.
                    //
                    // Two devices can take it. One has Apple Intelligence and is ready to talk the
                    // moment setup ends. The other doesn't — and used to be shown no keyless
                    // option at all, because the chain's other on-device rung only exists once a
                    // model has been downloaded and nothing here ever offered to download one.
                    // It is offered now, on the devices that can actually run it; a phone below
                    // the bar still sees no dead end here, and the reason is stated on the next
                    // page rather than being left to guess at.
                    if FirstRunDefaults.appleIntelligenceAvailable {
                        providerRow(
                            .appleOnDevice,
                            name: String(localized: "Start without an API key"),
                            model: "Apple Intelligence",
                            detail: "Runs on this iPhone. Add a provider key later in Settings.",
                            icon: "iphone"
                        )
                    } else if offlineModelIsOfferable {
                        providerRow(
                            .local,
                            name: String(localized: "Start without an API key"),
                            model: offeredLocalModelId,
                            detail: "Downloads a model to this iPhone. No account, works offline.",
                            icon: "iphone"
                        )
                    }
                    if chinaFirst { chinaReachableRows }
                    providerRow(
                        .anthropic,
                        name: "Anthropic",
                        model: "Claude",
                        detail: "Best for reasoning and conversation",
                        icon: "brain"
                    )
                    providerRow(
                        .gemini,
                        name: "Google",
                        model: "Gemini",
                        detail: "Free tier available, vision capable",
                        icon: "sparkles"
                    )
                    providerRow(
                        .openai,
                        name: "OpenAI",
                        model: "GPT-4o",
                        detail: "Realtime voice mode available",
                        icon: "waveform"
                    )
                    providerRow(
                        .chatgpt,
                        name: "ChatGPT",
                        model: "Codex",
                        detail: "Use your ChatGPT subscription — no API key",
                        icon: "person.crop.circle.badge.checkmark"
                    )
                    providerRow(
                        .groq,
                        name: "Groq",
                        model: "Llama / Mixtral",
                        detail: "Ultra-fast inference, free tier",
                        icon: "bolt"
                    )
                    providerRow(
                        .mistral,
                        name: "Mistral AI",
                        model: "Medium",
                        detail: "European AI lab, strong multilingual, vision",
                        icon: "wind"
                    )
                    if !chinaFirst { chinaReachableRows }
                }

                // Collapsed section for other providers
                Section {
                    DisclosureGroup {
                        providerRow(
                            .openrouter,
                            name: "OpenRouter",
                            model: "500+ models",
                            detail: "Access many providers through one key",
                            icon: "arrow.triangle.branch"
                        )
                        // The Coding Plan is a separate subscription with its own sk-sp- keys and
                        // host; a pay-as-you-go Model Studio key fails here, so it isn't "Qwen".
                        providerRow(
                            .qwen,
                            name: String(localized: "Qwen Coding Plan"),
                            model: LLMProvider.qwen.defaultModel,
                            detail: "Only for a Coding Plan subscription key (sk-sp-…)",
                            icon: "chevron.left.forwardslash.chevron.right"
                        )
                    } label: {
                        Text("More providers")
                            .font(.body)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle("Choose your AI", "Pick a provider. You can add more later in Settings.", page: .provider)
            }
            .ogFormStyle()

            if selectedProvider != nil {
                pageFooter {
                    primaryButton("Continue") {
                        configureDefaults()
                        advance(from: .provider)
                    }
                }
            }
        }
    }

    // MARK: - Page 3: Access Key

    private var apiKeyPage: some View {
        let provider = selectedProvider ?? .anthropic
        let needsKey = provider.requiresAPIKey
        let needsAccount = provider == .chatgpt   // no key at all — sign-in is the credential
        let claudeConnected = provider == .anthropic && claudeOAuth.isConnected

        return VStack(spacing: 0) {
            List {
                if needsKey {
                    // Sign in with Claude — the subscription path; hides the key field once connected.
                    if provider == .anthropic {
                        claudeSignInSection
                    }

                    if !claudeConnected {
                        accessKeySection(provider)
                    }

                    // Model picker (shown after successful validation)
                    if keyValid && !availableModels.isEmpty {
                        modelSection
                    }
                } else if needsAccount {
                    // ChatGPT — account sign-in is the credential; model picker fills from the catalog.
                    chatgptSignInSection

                    if chatgptOAuth.isConnected && !availableModels.isEmpty {
                        modelSection
                    }
                } else {
                    // Subscription and on-device providers — no key needed
                    Section {
                        Label {
                            Text("\(provider.displayName) doesn't require an access key.")
                                .font(.body)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(OGTheme.okLabel)
                        }
                        .frame(minHeight: rowMinHeight)
                    }

                    if provider == .appleOnDevice || provider == .local {
                        offlineModelSection
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle(keyPageTitle(provider), keyPageSubtitle(provider, name: selectedTemplate?.name), page: .accessKey)
            }
            .ogFormStyle()
            .onAppear { refreshOfflineOffer() }

            pageFooter {
                if needsAccount {
                    primaryButton("Continue") {
                        saveModel()
                        advance(from: .accessKey)
                    }
                    if !chatgptOAuth.isConnected {
                        Button("I'll sign in later") {
                            saveModel()
                            advance(from: .accessKey)
                        }
                        .buttonStyle(.ogQuiet)
                    }
                } else if needsKey {
                    if keyValid || claudeConnected {
                        primaryButton("Continue") {
                            saveModel()
                            advance(from: .accessKey)
                        }
                    } else {
                        primaryButton(isValidating ? "Validating..." : "Validate Key") {
                            validateKey()
                        }
                        .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty || isValidating)
                    }

                    Button(keyValid ? "Skip model selection" : "I'll add it later") {
                        if !apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                            saveModel()
                        }
                        advance(from: .accessKey)
                    }
                    .buttonStyle(.ogQuiet)
                } else {
                    primaryButton("Continue") {
                        saveModel()
                        advance(from: .accessKey)
                    }
                }
            }
        }
    }

    private func keyPageTitle(_ provider: LLMProvider) -> LocalizedStringKey {
        if provider == .chatgpt { return "Connect ChatGPT" }
        if provider == .local || provider == .appleOnDevice { return "On this iPhone" }
        if provider.requiresAPIKey {
            return provider == .anthropic ? "Connect Claude" : "Add your access key"
        }
        return "You're all set"
    }

    private func keyPageSubtitle(_ provider: LLMProvider, name templateName: String? = nil) -> LocalizedStringKey? {
        if provider == .chatgpt {
            return "Sign in with your ChatGPT account — no API key needed"
        }
        if provider == .local || provider == .appleOnDevice {
            return "There's nothing to paste — this one runs on your iPhone."
        }
        guard provider.requiresAPIKey else { return nil }
        if provider == .anthropic { return "Sign in with your Claude account, or paste an API key" }
        let name = templateName.map { String(localized: String.LocalizationValue($0)) } ?? provider.displayName
        return "Paste your \(name) access key below"
    }

    /// The key field, its "get a key" link, and the validation state — a stock
    /// grouped section, so the field behaves like every other field on iOS.
    @ViewBuilder
    private func accessKeySection(_ provider: LLMProvider) -> some View {
        if let template = selectedTemplate, OnboardingProviderPolicy.needsWorkspace(template) {
            Section {
                Picker("Region", selection: $modelStudioRegion) {
                    ForEach(ModelStudioRegion.allCases) { Text($0.title).tag($0) }
                }
                .frame(minHeight: rowMinHeight)
                .accessibilityIdentifier("onboarding.region")
                TextField("Workspace ID", text: $workspaceID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: rowMinHeight)
                    .accessibilityIdentifier("onboarding.workspace")
            } header: {
                Text("Model Studio")
            } footer: {
                Text("Find the workspace ID on its details page in the Model Studio console. Beijing and Singapore workspaces have separate IDs and keys.")
            }
            .onChange(of: modelStudioRegion) { _, _ in
                // Keys and workspaces belong to one region; never offer one to the other.
                apiKey = ""
                workspaceID = ""
            }
            .onChange(of: workspaceID) { _, _ in
                validationError = nil
                keyValid = false
                availableModels = []
                selectedModelId = nil
            }
        }
        Section {
            HStack(spacing: 8) {
                SecretInputField(placeholder: "sk-...", text: $apiKey)
                    .onChange(of: apiKey) { _, _ in
                        validationError = nil
                        keyValid = false
                        availableModels = []
                        selectedModelId = nil
                    }

                if !apiKey.isEmpty {
                    Button {
                        apiKey = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear access key")
                }
            }
            .frame(minHeight: rowMinHeight)

            Button {
                openAPIKeyURL(for: provider)
            } label: {
                Label(apiKeyURLLabel(for: provider), systemImage: "arrow.up.forward.square")
                    .font(.subheadline)
                    .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                    .frame(minHeight: rowMinHeight)
            }
        } header: {
            Text("Access Key")
        } footer: {
            keyValidationFooter
        }
    }

    @ViewBuilder
    private var keyValidationFooter: some View {
        if let error = validationError {
            Label(error, systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(OGTheme.errorLabel)
        } else if keyValid {
            Label(
                availableModels.isEmpty
                    ? "Key valid"
                    : "Key valid — \(availableModels.count) models available",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(OGTheme.okLabel)
        }
    }

    /// The model list a validated credential unlocks — a native grouped
    /// selection list, the same shape the Settings model editor offers.
    @ViewBuilder
    private var modelSection: some View {
        let provider = selectedProvider ?? .custom
        Section {
            ForEach(availableModels.filter { $0.assistantStatus(provider: provider).isChoosable }) { model in
                let note = model.assistantStatus(provider: provider).note
                Button {
                    selectedModelId = model.id
                } label: {
                    HStack(spacing: OGMetrics.rowSpacing) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let note {
                                Text(note)
                                    .font(.footnote)
                                    .foregroundStyle(OGTheme.warnLabel)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 8)
                        OGSelectionCheck(selectedModelId == model.id)
                    }
                    .frame(minHeight: rowMinHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([model.name, note].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(
                    selectedModelId == model.id ? [.isButton, .isSelected] : .isButton
                )
            }
        } header: {
            Text("Select Model")
        }
        NotAnAssistantModelsSection(
            models: availableModels.filter { !$0.assistantStatus(provider: provider).isChoosable },
            provider: provider)
    }

    // MARK: - Account sign-in sections (shared OnboardingAccountSignInSection, BW P4)

    private var claudeSignInSection: some View {
        OnboardingAccountSignInSection(
            service: claudeOAuth,
            signInLabel: "Sign in with Claude",
            caption: "Use your Claude subscription — no API key required.",
            connectedCaption: "Requests use your Claude subscription — no API key needed.",
            pasteInstructions: "Sign in in the browser, copy the code from the callback page, then paste it here.",
            onConnected: { validateViaClaudeAccount() },
            onSignedOut: {
                keyValid = false
                availableModels = []
                selectedModelId = nil
            }
        )
    }

    private var chatgptSignInSection: some View {
        OnboardingAccountSignInSection(
            service: chatgptOAuth,
            signInLabel: "Sign in with ChatGPT",
            // The distinction that confused a real device session: signing in covers *typed and
            // spoken conversation* on your plan. Live voice mode is a different OpenAI product
            // that only accepts a platform API key — no sign-in of any kind reaches it — so the
            // caption says which one this is and where the other comes from.
            caption: "Use your ChatGPT plan for conversation — no API key required. Live voice mode is separate: it needs an OpenAI API key, added as its own model.",
            connectedCaption: "Conversation uses your ChatGPT plan. Live voice mode still needs an OpenAI API key, added as its own model in Settings.",
            pasteInstructions: "Sign in in the browser. When it ends on a localhost page that can't connect, copy the full URL from the address bar and paste it here.",
            onConnected: { markChatGPTConnected() },
            onSignedOut: {
                keyValid = false
                availableModels = []
                selectedModelId = nil
            }
        )
    }

    // MARK: - Offline model offer (Plan DH P2)

    /// Whether the keyless card is worth showing on a device without Apple Intelligence: only
    /// where a model could actually be downloaded, or already has been.
    private var offlineModelIsOfferable: Bool {
        guard let offlineOffer else { return false }
        switch offlineOffer {
        case .offer, .offerSmaller, .alreadyDownloaded: return true
        case .notEnoughStorage, .deviceTooSmall: return false
        }
    }

    /// The model the keyless card would actually configure on this device: the primary where it
    /// runs, the smaller fallback where it doesn't. The card must never name one model and
    /// activate another.
    private var offeredLocalModelId: String {
        switch offlineOffer {
        case .offer(let id, _), .offerSmaller(let id, _, _), .alreadyDownloaded(let id):
            return id
        case .notEnoughStorage, .deviceTooSmall, .none:
            return LLMProvider.local.defaultModel
        }
    }

    /// The optional download that turns the keyless path into a fully-offline one.
    ///
    /// Every branch says something true about *this* device: the size before anything starts, the
    /// reason when the device is under the bar, the storage shortfall when there is no room, and —
    /// while a download runs — that leaving the flow doesn't cancel it. The download itself goes
    /// through the same service call the local-model screen uses, so there is one download path in
    /// the app, with one cancel, one resume, and one progress reading.
    @ViewBuilder
    private var offlineModelSection: some View {
        if let verdict = offlineOffer {
            Section {
                offlineModelRows(verdict)

                if let offlineDownloadError {
                    OGStatusLabel(offlineDownloadError, kind: .error,
                                  systemImage: "exclamationmark.triangle")
                }
            } header: {
                Text("Offline Model")
            } footer: {
                offlineModelFooter(verdict)
            }
        }
    }

    @ViewBuilder
    private func offlineModelRows(_ verdict: OfflineModelOffer.Verdict) -> some View {
        switch verdict {
        case .deviceTooSmall(let requiredRAMGB):
            Label {
                Text(OfflineModelOffer.deviceTooSmallDetail(requiredRAMGB: requiredRAMGB))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "memorychip")
                    .foregroundStyle(OGTheme.warnLabel)
            }
            .frame(minHeight: rowMinHeight)

        case .notEnoughStorage(let needed, let free):
            Label {
                Text(OfflineModelOffer.notEnoughStorageDetail(neededBytes: needed, freeBytes: free))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "internaldrive")
                    .foregroundStyle(OGTheme.warnLabel)
            }
            .frame(minHeight: rowMinHeight)

        case .alreadyDownloaded:
            Label {
                Text(OfflineModelOffer.alreadyDownloadedDetail)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(OGTheme.okLabel)
            }
            .frame(minHeight: rowMinHeight)

        case .offer(let modelId, let sizeBytes):
            offlineDownloadRow(modelId: modelId, sizeBytes: sizeBytes, isSmaller: false)

        case .offerSmaller(let modelId, let sizeBytes, _):
            offlineDownloadRow(modelId: modelId, sizeBytes: sizeBytes, isSmaller: true)
        }
    }

    @ViewBuilder
    private func offlineDownloadRow(modelId: String,
                                    sizeBytes: Int64,
                                    isSmaller: Bool) -> some View {
        HStack(spacing: OGMetrics.rowSpacing) {
            OGIconTile(systemName: "arrow.down.circle")

            VStack(alignment: .leading, spacing: 2) {
                Text(isSmaller
                     ? OfflineModelOffer.smallerTitle
                     : OfflineModelOffer.title(
                        appleIntelligenceAvailable: FirstRunDefaults.appleIntelligenceAvailable))
                    .font(.body)
                // The size is stated here, beside the button, before anything is downloaded —
                // not discovered halfway through a multi-gigabyte pull on cellular.
                Text(OfflineModelOffer.formattedSize(sizeBytes))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            if isDownloadingOfflineModel, let service = appState.llmService.localLLMService {
                DownloadProgressRow(service: service) {
                    service.cancelDownload()
                    isDownloadingOfflineModel = false
                    SessionAnnouncer.say(String(localized: "Offline model download cancelled"))
                }
            } else {
                Button("Download") { downloadOfflineModel(modelId) }
                    .buttonStyle(.ogProminentCompact)
                    .accessibilityLabel(isSmaller
                        ? "Download a smaller offline model, \(OfflineModelOffer.formattedSize(sizeBytes))"
                        : "Download the offline model, \(OfflineModelOffer.formattedSize(sizeBytes))")
            }
        }
        .frame(minHeight: rowMinHeight)
    }

    @ViewBuilder
    private func offlineModelFooter(_ verdict: OfflineModelOffer.Verdict) -> some View {
        switch verdict {
        case .offer(_, let sizeBytes):
            // While it runs, the footer stops describing the offer and starts describing the
            // download — because "can I leave this screen?" is the only question a user has once
            // a multi-gigabyte transfer has started.
            Text(isDownloadingOfflineModel
                 ? OfflineModelOffer.inProgressDetail
                 : OfflineModelOffer.detail(
                    appleIntelligenceAvailable: FirstRunDefaults.appleIntelligenceAvailable,
                    sizeBytes: sizeBytes))
        case .offerSmaller(_, let sizeBytes, let primaryRequiredRAMGB):
            Text(isDownloadingOfflineModel
                 ? OfflineModelOffer.inProgressDetail
                 : OfflineModelOffer.offerSmallerDetail(
                    primaryRequiredRAMGB: primaryRequiredRAMGB,
                    sizeBytes: sizeBytes))
        case .alreadyDownloaded, .notEnoughStorage, .deviceTooSmall:
            EmptyView()
        }
    }

    private func refreshOfflineOffer() {
        let verdict = OfflineModelOffer.verdict(OfflineModelOffer.currentInputs(),
                                                modelId: OfflineModelOffer.modelId)
        offlineOffer = verdict
        // The id this path should configure is settled before the user ever reaches Continue —
        // a model already on disk, or the one the offer would fetch. On a phone under the
        // primary's RAM floor that is the smaller fallback, and defaulting to the primary there
        // would activate a model the device cannot load.
        if selectedProvider == .local {
            selectedModelId = offeredLocalModelId
        }
    }

    private func downloadOfflineModel(_ modelId: String) {
        guard let service = appState.llmService.localLLMService else {
            offlineDownloadError = String(localized: "On-device models aren't available on this build.")
            SessionAnnouncer.say(offlineDownloadError ?? "", interrupts: true)
            return
        }
        isDownloadingOfflineModel = true
        offlineDownloadError = nil
        // The keyless local path should end up pointing at what is being fetched, whether or not
        // the user waits here for it to land.
        if selectedProvider == .local { selectedModelId = modelId }
        // Both ends of a long wait are spoken. A progress spinner that replaces a button says
        // nothing to a user who isn't looking at it, and this is the longest wait in the flow.
        SessionAnnouncer.say(String(localized: "Downloading the offline model. You can carry on setting up."))
        Task {
            do {
                try await service.downloadModel(modelId)
                isDownloadingOfflineModel = false
                ensureLocalModelIsSelectable(modelId)
                refreshOfflineOffer()
                SessionAnnouncer.say(String(localized: "Offline model ready"))
            } catch is CancellationError {
                isDownloadingOfflineModel = false   // the user cancelled; not an error to report
            } catch {
                isDownloadingOfflineModel = false
                offlineDownloadError = error.localizedDescription
                SessionAnnouncer.say(String(localized: "Offline model download failed. \(error.localizedDescription)"),
                                     interrupts: true)
            }
        }
    }

    /// Make a downloaded model reachable from the model list.
    ///
    /// `FirstRunDefaults` decides what is *active*: on a device with Apple Intelligence that stays
    /// Apple Intelligence, which is exactly what the offer promised there — an upgrade, not a
    /// replacement. But "it appears alongside your other models" is only true if a saved
    /// configuration exists for it, so this adds or retargets the local entry and leaves the
    /// active model alone. On the keyless local path `saveModel` then makes it active on Continue,
    /// which is the promise made on *that* device.
    private func ensureLocalModelIsSelectable(_ modelId: String) {
        var models = Config.savedModels
        if let idx = models.firstIndex(where: { $0.llmProvider == .local }) {
            guard models[idx].model != modelId else { return }
            models[idx].model = modelId
        } else {
            var config = ModelConfig.defaultConfig(for: .local)
            config.model = modelId
            models.append(config)
        }
        Config.setSavedModels(models)
        appState.llmService.refreshActiveModel()
    }

    // MARK: - Page 4: Services (Optional)

    private var servicesPage: some View {
        VStack(spacing: 0) {
            List {
                if let keyCard {
                    ModelRoleSuggestionCard(title: keyCard.title, suggestions: keyCard.suggestions,
                                            onUse: { chosen in
                                                self.keyCard = keyCard.applying(chosen, appState: appState).card
                                            },
                                            onDismiss: { self.keyCard = nil })
                }

                Section {
                    SecretInputField(placeholder: String(localized: "ElevenLabs API Key"), text: $elevenLabsKey)
                        .frame(minHeight: rowMinHeight)

                    if elevenLabsKey.isEmpty {
                        Link(destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!) {
                            Label("Get key from elevenlabs.io", systemImage: "arrow.up.forward.square")
                                .font(.subheadline)
                                .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                                .frame(minHeight: rowMinHeight)
                        }
                    }
                } header: {
                    Label("ElevenLabs Voice", systemImage: "waveform")
                } footer: {
                    Text("Natural-sounding voice. Without this, the built-in iOS voice is used.")
                }

                Section {
                    SecretInputField(placeholder: String(localized: "Perplexity API Key"), text: $perplexityKey)
                        .frame(minHeight: rowMinHeight)

                    if perplexityKey.isEmpty {
                        Link(destination: URL(string: "https://www.perplexity.ai/settings/api")!) {
                            Label("Get key from perplexity.ai", systemImage: "arrow.up.forward.square")
                                .font(.subheadline)
                                .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                                .frame(minHeight: rowMinHeight)
                        }
                    }

                    TextField("SearXNG instance URL (optional)", text: $searxngBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .frame(minHeight: rowMinHeight)

                    if searxngBaseURL.isEmpty {
                        Link(destination: URL(string: "https://searx.space")!) {
                            Label("Find a public instance at searx.space", systemImage: "arrow.up.forward.square")
                                .font(.subheadline)
                                .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                                .frame(minHeight: rowMinHeight)
                        }
                    }
                } header: {
                    Label("Web Search", systemImage: "magnifyingglass")
                } footer: {
                    Text("Optional. With nothing added, web search uses Tavily's free tier (no signup, rate-limited), then DuckDuckGo. Perplexity gives cited AI answers; SearXNG is open-source if you have an instance URL.")
                }

                Section {
                    if hasPremiumVoiceInstalled {
                        Label("Premium voice detected", systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(OGTheme.okLabel)
                            .frame(minHeight: rowMinHeight)
                    } else {
                        Text("Go to iPhone Settings → Accessibility → Read & Speak → Voices to download a premium voice.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: rowMinHeight)
                    }
                } header: {
                    Label("iOS Fallback Voice", systemImage: "speaker.wave.2")
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle(
                    "Enhance your experience",
                    "Optional — add these later in Settings if you prefer.",
                    page: .services
                )
            }
            .ogFormStyle()

            pageFooter {
                primaryButton("Continue") {
                    // Save any keys the user entered
                    if !elevenLabsKey.isEmpty {
                        Config.setElevenLabsAPIKey(elevenLabsKey)
                    }
                    if !perplexityKey.isEmpty {
                        Config.setPerplexityAPIKey(perplexityKey)
                    }
                    Config.setSearXNGBaseURL(searxngBaseURL)
                    advance(from: .services)
                }
                skipButton()
            }
        }
    }

    /// Check if any enhanced/premium quality voice is installed.
    private var hasPremiumVoiceInstalled: Bool {
        AVSpeechSynthesisVoice.speechVoices().contains { voice in
            voice.quality == .enhanced || voice.quality == .premium
        }
    }

    // MARK: - Page 5: Permissions

    private var permissionsPage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    permissionRow(
                        icon: "mic.fill",
                        title: "Microphone",
                        detail: String(localized: "For wake word detection and voice commands"),
                        granted: micGranted
                    ) {
                        await requestMicPermission()
                    }

                    permissionRow(
                        icon: "waveform",
                        title: "Speech Recognition",
                        detail: String(localized: "To understand what you say"),
                        granted: speechGranted
                    ) {
                        await requestSpeechPermission()
                    }

                    permissionRow(
                        icon: "location.fill",
                        title: "Location",
                        detail: String(localized: "For weather, nearby places, and context"),
                        granted: locationGranted
                    ) {
                        requestLocationPermission()
                    }

                    // Plan JE: the Bluetooth prompt is the Meta SDK's; a copy without glasses has
                    // nothing to ask it for.
                    if GlassesSupportPolicy.isSupported {
                        permissionRow(
                            icon: "antenna.radiowaves.left.and.right",
                            title: "Bluetooth",
                            detail: String(localized: "To connect smart glasses, if you use them"),
                            granted: bluetoothConfigured
                        ) {
                            configureWearablesSDK()
                        }
                    }

                    permissionRow(
                        icon: "house.fill",
                        title: "Home Data",
                        detail: String(localized: "To control lights, locks, and smart home devices"),
                        granted: homeKitGranted
                    ) {
                        await requestHomeKitPermission()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle("Permissions", "Avenkin needs a few permissions to work.", page: .permissions)
            }
            .ogFormStyle()

            pageFooter {
                primaryButton("Continue") { advance(from: .permissions) }
                // Typed conversations work without microphone access, so permission denial must
                // not block onboarding.
                skipButton()
            }
        }
        .onAppear { checkExistingPermissions() }
    }

    private func permissionRow(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        // Plan FF P1/PR3: iOS asks for a permission exactly once. After a refusal the Grant button
        // is a control that does nothing — indistinguishable, without sight, from a tap that did
        // not register — and the only way back is the iOS Settings page. So after a refusal the
        // row offers that instead of a button that has stopped working.
        let denied = deniedPermissions.contains(title)
        return HStack(spacing: OGMetrics.rowSpacing) {
            permissionIcon(icon)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Title and detail are one thought, not two stops.
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            if granted {
                // Said in words, not just carried by the green — the state has
                // to survive a screen reader and a colour-blind reader alike.
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(OGTheme.okLabel)
            } else if denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.ogProminentCompact)
                .accessibilityLabel("Open Settings to grant \(title) access")
                .accessibilityHint("iOS only asks once, so this permission is granted in Settings now.")
            } else {
                Button("Grant") {
                    Task { await action() }
                }
                .buttonStyle(.ogProminentCompact)
                .accessibilityLabel("Grant \(title) access")
            }
        }
        .frame(minHeight: rowMinHeight)
    }

    @ViewBuilder
    private func permissionIcon(_ icon: String) -> some View {
        if icon == "AvenkinMark" {
            RoundedRectangle(cornerRadius: iconTile * 0.28, style: .continuous)
                .fill(accent.opacity(OGTheme.Opacity.accentFill))
                .frame(width: iconTile, height: iconTile)
                .overlay {
                    LogoIcon(size: iconTile * 0.6)
                        .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                }
                .accessibilityHidden(true)
        } else {
            OGIconTile(systemName: icon)
        }
    }

    private func checkExistingPermissions() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechGranted = SFSpeechRecognizer.authorizationStatus() == .authorized
        // A refusal from a previous run is still a refusal: iOS will not ask again, so the rows
        // have to come up already offering the route that works.
        noteOutcome("Microphone", granted: AVCaptureDevice.authorizationStatus(for: .audio) != .denied)
        noteOutcome("Speech Recognition", granted: SFSpeechRecognizer.authorizationStatus() != .denied)
        noteOutcome("Camera", granted: AVCaptureDevice.authorizationStatus(for: .video) != .denied)
        let locStatus = CLLocationManager().authorizationStatus
        locationGranted = locStatus == .authorizedWhenInUse || locStatus == .authorizedAlways
        bluetoothConfigured = Config.hasCompletedOnboarding
        homeKitGranted = false
        cameraGranted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    /// Say how a permission request came out.
    ///
    /// The system alert is accessible on its own, but its *dismissal* is where onboarding goes
    /// quiet: a grant swaps a button for a checkmark somewhere down the list, and a refusal
    /// changes nothing at all — so from behind VoiceOver, "no" and "the tap didn't register"
    /// are the same experience. Refusal is stated, because it is the answer that stalls the
    /// flow, and a stalled flow the user cannot see is where onboarding is abandoned.
    private func announcePermission(_ name: String, granted: Bool) {
        SessionAnnouncer.say(granted
            ? String(localized: "\(name) access granted")
            : String(localized: "\(name) access not granted. iOS only asks once, so the row now offers an Open Settings button instead."))
    }

    /// Remember a refusal, so the row can offer the only route that still works.
    private func noteOutcome(_ rowTitle: String, granted: Bool) {
        if granted { deniedPermissions.remove(rowTitle) } else { deniedPermissions.insert(rowTitle) }
    }

    private func requestMicPermission() async {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        micGranted = granted
        noteOutcome("Microphone", granted: granted)
        announcePermission(String(localized: "Microphone"), granted: granted)
    }

    private func requestSpeechPermission() async {
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        speechGranted = status == .authorized
        noteOutcome("Speech Recognition", granted: speechGranted)
        announcePermission(String(localized: "Speech recognition"), granted: speechGranted)
    }

    private func requestLocationPermission() {
        appState.locationService.startTracking()
        // Give time for the dialog to show and user to respond
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let status = CLLocationManager().authorizationStatus
            locationGranted = status == .authorizedWhenInUse || status == .authorizedAlways
            noteOutcome("Location", granted: locationGranted)
            announcePermission(String(localized: "Location"), granted: locationGranted)
        }
    }

    private func configureWearablesSDK() {
        guard !bluetoothConfigured else { return }
        // Funnels through the single owner of configure() so this and the launch path cannot
        // configure twice. Marked done either way: a failure here must not become a retry loop,
        // and the user can still reconnect from Settings.
        _ = WearablesBootstrap.ensureConfigured()
        bluetoothConfigured = true
        // `statusDescription` embeds the SDK's own failure text, which names the bundle and the
        // credential it rejected — it belongs to the diagnostics panel, not the device log.
        PrivacyLog.device(.sdk, WearablesBootstrap.isConfigured ? .configured : .unavailable)
        announcePermission(String(localized: "Bluetooth"), granted: true)
    }

    private func requestHomeKitPermission() async {
        // HMHomeManager triggers the permission dialog on init.
        // HomeKitTool.prepareShared() creates the singleton manager.
        HomeKitTool.prepareShared()
        // Give time for the permission dialog
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        homeKitGranted = true
        announcePermission(String(localized: "Home data"), granted: true)
    }

    // MARK: - Page 7: Add a Device (Plan FY P2)

    /// Devices come last, after everything about the assistant itself. This phone is a whole
    /// answer — it is already the device, so choosing it ends the step with nothing pending — and
    /// glasses are one tap away on the same page (open from the start for someone set up for Field
    /// Assist). There is no "skip": nobody here is missing anything.
    private var addDevicePage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    thisPhoneRow
                }

                // Plan JE: a copy that offers no glasses asks about no glasses — this phone is
                // the device, and the step ends with the one button below.
                #if !AVENKIN_PHONE_ONLY
                if GlassesSupportPolicy.isSupported {
                    Section {
                        if showingGlassesSetup {
                            OnboardingGlassesFamilyRows(answer: $glassesFamilyAnswer,
                                                        choose: { appState.chooseGlassesFamily($0) })
                        }
                        if showingGlassesSetup, glassesFamilyAnswer == .family(.meta) {
                            // iOS Camera permission — what the glasses' video arrives through
                            permissionRow(
                                icon: "camera.fill",
                                title: "Camera",
                                detail: String(localized: "Required to stream video from your Meta glasses"),
                                granted: cameraGranted
                            ) {
                                await requestCameraPermission()
                            }

                            // Meta AI integration
                            permissionRow(
                                icon: "AvenkinMark",
                                title: "Meta AI Integration",
                                detail: String(localized: "Links Avenkin to your glasses via the Meta AI app"),
                                granted: metaRegistered
                            ) {
                                await connectToMetaAI()
                            }
                        } else if !showingGlassesSetup {
                            addGlassesRow
                        }
                    } header: {
                        Text("Smart glasses")
                    } footer: {
                        if showingGlassesSetup, glassesFamilyAnswer == .family(.meta) {
                            registrationFooter
                        }
                    }
                }
                #endif
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle(
                    "Add a device",
                    GlassesSupportPolicy.isSupported
                        ? "Avenkin works on this iPhone. Add glasses now, or whenever you like in Settings."
                        : "Avenkin works on this iPhone.",
                    page: .addDevice
                )
            }
            .ogFormStyle()

            pageFooter {
                if showingGlassesSetup {
                    primaryButton("Continue") { finishDeviceStep(glassesStepAnswer) }
                    Button("Use this phone") { finishDeviceStep(.thisPhone) }
                        .buttonStyle(.ogQuiet)
                } else {
                    primaryButton("Use this phone") { finishDeviceStep(.thisPhone) }
                }
            }
        }
        .onAppear {
            cameraGranted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            // `isConfigured`, not the page's own flag: that flag is set after a configure() that may
            // have failed (or, on a copy without glasses, never ran), and an unconfigured
            // `Wearables.shared` is a fatalError, not a throw.
            metaRegistered = WearablesBootstrap.isConfigured && WearablesBootstrap.registrationSnapshot.rawValue >= 3
        }
    }

    /// This iPhone, already in use — stated as ready in words, not only by the check mark.
    private var thisPhoneRow: some View {
        HStack(spacing: OGMetrics.rowSpacing) {
            OGIconTile(systemName: ThisDeviceLabel.symbol)

            VStack(alignment: .leading, spacing: 2) {
                Text(ThisDeviceLabel.title)
                    .font(.body)
                Text("Voice, chat and the phone's camera, with nothing more to set up.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Label("Ready", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(OGTheme.okLabel)
        }
        .frame(minHeight: rowMinHeight)
        .accessibilityElement(children: .combine)
    }

    #if !AVENKIN_PHONE_ONLY
    /// The one tap that brings the glasses rows up.
    private var addGlassesRow: some View {
        Button {
            withAnimation(pageChange) { showingGlassesSetup = true }
        } label: {
            HStack(spacing: OGMetrics.rowSpacing) {
                OGIconTile(systemName: "eyeglasses")

                VStack(alignment: .leading, spacing: 2) {
                    Text("Add smart glasses")
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text("Meta glasses, HeyCyan glasses, or any pair that connects like a headset")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Asks which glasses you have, then shows the steps for connecting glasses.")
    }
    #endif

    /// Continue with the glasses rows open: "not sure yet" is this phone, anything else is glasses.
    private var glassesStepAnswer: OnboardingFlow.DeviceAnswer {
        #if !AVENKIN_PHONE_ONLY
        if glassesFamilyAnswer == .later { return .thisPhone }
        #endif
        return .glasses
    }

    /// Either answer ends the step. Glasses are recorded as a device this person uses, so the
    /// session card reports them; this phone records nothing, so nothing is left half-set-up.
    private func finishDeviceStep(_ answer: OnboardingFlow.DeviceAnswer) {
        if OnboardingFlow.addsGlasses(answer) {
            Config.glassesAdded = true
        }
        advance(from: .addDevice)
    }

    #if !AVENKIN_PHONE_ONLY
    @ViewBuilder
    private var registrationFooter: some View {
        if isRegistering {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(registrationStatus.isEmpty ? String(localized: "Connecting…") : registrationStatus)
            }
        } else if !registrationStatus.isEmpty && !metaRegistered {
            Text(registrationStatus)
                .foregroundStyle(OGTheme.warnLabel)
        } else if !metaRegistered {
            // Said before the hand-off, not after: Meta AI's own refusal is a bare "Internal
            // error" that names nothing (see `RegistrationFlow.beforeHandoffMessage`).
            Text(RegistrationFlow.beforeHandoffMessage())
        }
    }

    private func requestCameraPermission() async {
        cameraGranted = await AVCaptureDevice.requestAccess(for: .video)
        noteOutcome("Camera", granted: cameraGranted)
        announcePermission(String(localized: "Camera"), granted: cameraGranted)
    }

    private func connectToMetaAI() async {
        guard bluetoothConfigured else {
            registrationStatus = String(localized: "Grant Bluetooth permission first, on the Permissions page")
            SessionAnnouncer.say(registrationStatus, interrupts: true)
            return
        }
        isRegistering = true
        registrationStatus = String(localized: "Registering with Meta AI…")
        // This step leaves the app entirely — the user approves in another app and comes back —
        // so the one thing that must not happen is returning to a screen that says nothing about
        // whether it worked. Both ends of the wait are spoken: it started, and how it finished.
        SessionAnnouncer.say(String(localized: "Registering with Meta AI"))
        await appState.connectGlasses(awaitLink: false)
        // Behind the bootstrap's truth: `connectGlasses` degrades to "SDK unavailable" without
        // configuring, and an unconfigured `Wearables.shared` is a fatalError.
        let stateRaw = WearablesBootstrap.isConfigured ? WearablesBootstrap.registrationSnapshot.rawValue : 0
        metaRegistered = stateRaw >= 3
        registrationStatus = metaRegistered
            ? ""
            : String(localized: "Open the Meta AI app to approve, then tap Connect again")
        isRegistering = false
        SessionAnnouncer.say(metaRegistered ? String(localized: "Meta AI connected") : registrationStatus,
                             interrupts: !metaRegistered)

        // Start observing devices now that registration is in progress
        appState.glassesService.startObserving()
    }
    #endif

    // MARK: - Page 6: Name Your Assistant (Plan FE P6)

    /// Asked after the permissions and before the devices (Plan FY P2 moved the device step after
    /// it): nothing depends on the name, so naming never blocks setup, and Skip is a first-class
    /// answer.
    private var assistantNamePage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    TextField(AssistantIdentity.defaultName, text: $assistantName)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .accessibilityLabel("Assistant name")
                        .onChange(of: assistantName) { _, newValue in
                            assistantNameRefused = !Config.setAssistantDisplayName(newValue)
                        }

                    if assistantNameRefused {
                        Text("That name can't be used. Keep it to 40 characters on one line.")
                            .font(.footnote)
                            .foregroundStyle(OGTheme.warnLabel)
                    }
                } footer: {
                    Text("This is what it calls itself when it answers. Say your wake phrase as before — changing the name does not change voice activation. A name is only a name: \"Claude\" or \"Codex\" does not pick an AI provider or a coding backend. You can change it later in Settings.")
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle(
                    "Name Your Assistant",
                    "What would you like to call your assistant?",
                    page: .assistantName
                )
            }
            .ogFormStyle()

            pageFooter {
                primaryButton("Continue") { advance(from: .assistantName) }
                Button("Skip — call it \(AssistantIdentity.defaultName)") {
                    Config.resetAssistantDisplayName()
                    assistantName = AssistantIdentity.defaultName
                    assistantNameRefused = false
                    advance(from: .assistantName)
                }
                .buttonStyle(.ogQuiet)
            }
        }
    }

    // MARK: - Language (Plan ND P2, managed phones)

    /// One line naming the language the app speaks, with Change, which opens this app's page in
    /// iOS Settings, where its language is chosen. The company sets no language (decision 10).
    private var languagePage: some View {
        let line = OnboardingLanguage.current
        return VStack(spacing: 0) {
            List {
                Section {
                    HStack {
                        Label {
                            if line.matchesPhone {
                                Text("Avenkin speaks \(line.languageName), like your phone.")
                            } else {
                                Text("Avenkin speaks \(line.languageName).")
                            }
                        } icon: {
                            Image(systemName: "globe")
                                .foregroundStyle(accent)
                        }
                        Spacer(minLength: 8)
                        Button("Change") { openAppSettings() }
                            .accessibilityHint("Opens this app's language in Settings")
                    }
                    .frame(minHeight: rowMinHeight)
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .top) {
                pageTitle("Language", page: .language)
            }
            .ogFormStyle()

            pageFooter {
                primaryButton("Continue") { advance(from: .language) }
            }
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Page 8: Ready

    private var readyPage: some View {
        VStack(spacing: 0) {
            centeredScroll {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: successGlyph, weight: .regular))
                        .foregroundStyle(OGTheme.okLabel)
                        .accessibilityHidden(true)

                    Text("You're ready")
                        .font(.title.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(pagePosition)
                        .accessibilityFocused($focusedPage, equals: OnboardingFlow.Page.ready.rawValue)

                    // The configured phrase, never a literal, so the hint cannot disagree with
                    // the setting (Plan FY P1 item 12).
                    Text("Say \"\(Config.wakePhraseDisplayName)\" or tap the mic to start a conversation.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                if let line = ManagedOnboardingPlan.workizReadyLine(
                    managedKeyRunning: appState.workizConnection.isRunning && appState.workizConnection.isManagedKey) {
                    Text(line)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                readyChoice

                // AI disclosure reminder
                Text("AI responses may contain errors. Verify important information independently.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            pageFooter {
                let intent = readyIntent
                let firstTurn = ScenarioFirstRun.firstTurn(
                    for: intent, in: ScenarioEnvironment.firstRunContext(), scenarios: ScenarioCatalog.all)
                if firstTurn == nil {
                    // Nothing can run as a first turn here, so nothing claims to. The choice is
                    // still kept, and the cards lead with it.
                    primaryButton("Start Using Avenkin") {
                        finishReadyPage(intent: intent, firstTurn: nil)
                    }
                } else {
                    primaryButton("Try it now") {
                        finishReadyPage(intent: intent, firstTurn: firstTurn)
                    }
                    Button("Skip for now") {
                        completeOnboarding()
                    }
                    .buttonStyle(.ogQuiet)
                }
            }
        }
    }

    /// Whether this first run gets the choice. A managed or Field Assist phone does not.
    private var readyOffersChoice: Bool { ScenarioEnvironment.offersIntentChoice }

    private var readyIntent: ScenarioIntent { readyOffersChoice ? firstIntent : .field }

    @ViewBuilder
    private var readyChoice: some View {
        if readyOffersChoice {
            ScenarioIntentChoice(selection: firstIntent) { firstIntent = $0 }
        } else {
            let entries = ScenarioReadiness.visible(ScenarioCatalog.all,
                                                    in: ScenarioEnvironment.firstRunContext())
                .filter { $0.scenario.intent == .field }
                .prefix(ScenarioShelfPolicy.maximumCards)
            if !entries.isEmpty {
                OGCard {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { OGDivider() }
                        OGRow(entry.scenario.title, icon: entry.scenario.icon,
                              subtitle: entry.detail, showsChevron: false)
                    }
                }
            }
        }
    }

    /// Records the choice and hands the first turn to the Voice tab. `AppState` is not safely
    /// usable until onboarding completes, so the turn is stored here and run there, once.
    ///
    /// In this order on purpose: the Voice tab is alive under this overlay and watches the record,
    /// so the turn is only stored once onboarding has finished and can never be seen before it.
    private func finishReadyPage(intent: ScenarioIntent, firstTurn: Scenario?) {
        let progress = ScenarioProgressStore.shared
        progress.choose(intent)
        completeOnboarding()
        progress.setPendingFirstTurn(firstTurn?.id)
    }

    // MARK: - Components

    /// The action block every page ends with: one filled accent button, and at
    /// most one quiet escape hatch under it.
    private func pageFooter<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 2) {
            content()
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func primaryButton(_ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.ogProminent)
            .frame(maxWidth: 340)
    }

    private func skipButton() -> some View {
        Button("Skip setup") {
            completeOnboarding()
        }
        .buttonStyle(.ogQuiet)
    }

    private func providerRow(
        _ provider: LLMProvider,
        name: String,
        model: String,
        detail: LocalizedStringKey,
        icon: String
    ) -> some View {
        let selected = selectedProvider == provider && selectedTemplateID == nil

        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                selectedProvider = provider
                selectedTemplateID = nil
                modelName = model
            }
        } label: {
            providerRowLabel(name: name, detail: detail, icon: icon, selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(name) — \(Text(detail))"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// Providers that answer in mainland China without a VPN: first on a Chinese-language or
    /// mainland phone, after the others elsewhere.
    @ViewBuilder
    private var chinaReachableRows: some View {
        templateRow("qwen", name: "Qwen", detail: "Alibaba Model Studio. Vision capable, Beijing or Singapore", icon: "globe.asia.australia")
        templateRow("doubao", name: "Doubao", detail: "ByteDance Ark. Vision capable", icon: "flame")
        providerRow(
            .deepseek,
            name: "DeepSeek",
            model: "V4.1 Flash",
            detail: "Multimodal vision, strong coding, low cost",
            icon: "fish"
        )
        providerRow(
            .zai,
            name: "Z.ai",
            model: "GLM-4.5",
            detail: "Bring your own key",
            icon: "bolt.circle"
        )
        templateRow("siliconflow", name: "SiliconFlow", detail: "One key for Qwen, DeepSeek, GLM and more. Free credits", icon: "square.stack.3d.up")
    }

    /// A row for an OpenAI-compatible chat template from `RealtimeProviderCatalog`.
    @ViewBuilder
    private func templateRow(_ id: String, name: String, detail: LocalizedStringKey, icon: String) -> some View {
        if let template = RealtimeProviderCatalog.chatTemplates.first(where: { $0.id == id }) {
            let selected = selectedTemplateID == id
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    selectedProvider = .custom
                    selectedTemplateID = id
                    modelName = template.model
                }
            } label: {
                providerRowLabel(name: name, detail: detail, icon: icon, selected: selected)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(name) — \(Text(detail))"))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        }
    }

    private func providerRowLabel(name: String, detail: LocalizedStringKey, icon: String, selected: Bool) -> some View {
        HStack(spacing: OGMetrics.rowSpacing) {
            OGIconTile(systemName: icon)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            OGSelectionCheck(selected)
        }
        .frame(minHeight: rowMinHeight)
        .contentShape(Rectangle())
    }

    // MARK: - Logic

    private var selectedTemplate: RealtimeProviderCatalog.ChatTemplate? {
        RealtimeProviderCatalog.chatTemplates.first { $0.id == selectedTemplateID }
    }

    private func configureDefaults() {
        guard let provider = selectedProvider else { return }
        modelName = selectedTemplate?.model ?? provider.defaultModel
    }

    private func validateKey() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        guard let provider = selectedProvider else { return }

        // Basic format validation
        if provider == .anthropic && !trimmed.hasPrefix("sk-ant-") {
            validationError = String(localized: "Anthropic keys start with sk-ant-")
            SessionAnnouncer.say(validationError ?? "", interrupts: true)
            return
        }
        if provider == .openai && !trimmed.hasPrefix("sk-") {
            validationError = String(localized: "OpenAI keys start with sk-")
            SessionAnnouncer.say(validationError ?? "", interrupts: true)
            return
        }

        var baseURL = provider.defaultBaseURL
        var defaultModel = provider.defaultModel
        if let template = selectedTemplate {
            guard let endpoint = OnboardingProviderPolicy.endpoint(for: template, region: modelStudioRegion,
                                                                   workspaceID: workspaceID) else {
                validationError = String(localized: "Enter your Model Studio workspace ID: letters, numbers and hyphens only.")
                SessionAnnouncer.say(validationError ?? "", interrupts: true)
                return
            }
            baseURL = endpoint
            defaultModel = template.model
        }

        isValidating = true
        validationError = nil

        Task {
            let models = await ModelFetcher.fetchModels(
                provider: provider,
                apiKey: trimmed,
                baseURL: baseURL
            )

            await MainActor.run {
                isValidating = false
                if models.isEmpty {
                    // Key may still be valid even if model listing fails — accept it
                    keyValid = true
                    availableModels = []
                    selectedModelId = defaultModel
                } else {
                    keyValid = true
                    availableModels = models
                    // Pre-select the provider's default model if it's in the list, else its first
                    // chat model: a list can lead with a speech or embedding model.
                    selectedModelId = ModelFetcher.initialChoice(in: models, preferring: [defaultModel])
                }
                // The button goes back from "Validating…" to "Continue" and a model list appears
                // further down the page — neither of which reaches a user whose focus is still on
                // the key field, which is exactly where it is after typing one.
                SessionAnnouncer.say(availableModels.isEmpty
                                     ? String(localized: "Key accepted")
                                     : String(localized: "Key accepted. \(availableModels.count) models available."))
            }
        }
    }

    /// After a successful Claude sign-in: fetch the model list with the OAuth credential (an
    /// empty key resolves to the connected account) and mark the provider ready to continue.
    /// A failed listing still counts as valid — the account is connected; the default model works.
    /// After a successful ChatGPT sign-in, fetch the account-scoped Codex catalog. Model access
    /// follows the signed-in workspace, so a bundled allowlist would go stale and hide models the
    /// account can already use.
    private func markChatGPTConnected() {
        isValidating = true
        validationError = nil
        Task {
            let models = await ModelFetcher.fetchModels(
                provider: .chatgpt,
                apiKey: "",
                baseURL: LLMProvider.chatgpt.defaultBaseURL
            )
            await MainActor.run {
                isValidating = false
                keyValid = true
                availableModels = models
                selectedModelId = ModelFetcher.initialChoice(in: models, preferring: [ChatGPTOAuth.defaultModel])
                    ?? ChatGPTOAuth.defaultModel
                if models.isEmpty {
                    validationError = String(localized: "ChatGPT is connected, but its model list couldn't be loaded. You can continue with the current default and refresh models later in Settings.")
                }
            }
        }
    }

    private func validateViaClaudeAccount() {
        isValidating = true
        validationError = nil
        Task {
            let models = await ModelFetcher.fetchModels(
                provider: .anthropic,
                apiKey: "",
                baseURL: LLMProvider.anthropic.defaultBaseURL
            )
            await MainActor.run {
                isValidating = false
                keyValid = true
                availableModels = models
                if models.contains(where: { $0.id == LLMProvider.anthropic.defaultModel }) {
                    selectedModelId = LLMProvider.anthropic.defaultModel
                } else {
                    selectedModelId = models.first?.id ?? LLMProvider.anthropic.defaultModel
                }
            }
        }
    }

    private func saveModel() {
        guard let provider = selectedProvider else { return }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        // For the local provider the default is whatever this device was actually offered — on a
        // phone below the primary's RAM floor the provider default is a model it cannot run.
        let chosenModel = selectedModelId
            ?? (provider == .local ? offeredLocalModelId : provider.defaultModel)

        var model = ModelConfig(
            id: UUID().uuidString,
            name: provider.displayName,
            provider: provider.rawValue,
            apiKey: trimmedKey,
            model: chosenModel,
            baseURL: provider.defaultBaseURL
        )
        if let template = selectedTemplate {
            // Without a workspace ID yet, keep the regional placeholder: the model editor asks
            // for it and refuses to connect until it is filled in.
            model.name = String(localized: String.LocalizationValue(template.name))
            model.model = selectedModelId ?? template.model
            model.baseURL = OnboardingProviderPolicy.endpoint(for: template, region: modelStudioRegion, workspaceID: workspaceID)
                ?? ModelStudioRegion.endpoint(template.endpoint, in: modelStudioRegion)
            model.supportsVision = template.vision
            model.providerTemplateID = template.id
        }

        var models = Config.savedModels
        // Replace existing model for same provider (or template), or append
        if let idx = models.firstIndex(where: { $0.provider == provider.rawValue && $0.providerTemplateID == model.providerTemplateID }) {
            models[idx] = model
        } else {
            models.append(model)
        }
        Config.setSavedModels(models)
        Config.setActiveModelId(model.id)

        // Update the LLM service so the UI reflects the chosen model immediately
        appState.llmService.refreshActiveModel()
        CloudSharingReview.shared.run(duringSetup: true)

        // What else the key can do, offered once, after the key step (Plan KA P1). Nothing is
        // switched on until the card is tapped.
        if !keyCardOffered {
            keyCardOffered = true
            keyCard = ModelRoleKeyCard.forAdded(model, listed: availableModels)
        }

        // Ensure the default persona uses this model (so wake-word doesn't revert to a stale model)
        let personas = Config.savedPersonas
        if personas.count <= 1, let only = personas.first {
            Config.updatePersonaModelId(only.id, modelId: model.id)
        }
    }

    private func completeOnboarding() {
        Config.setHasCompletedOnboarding(true)
        CloudSharingReview.shared.run()

        // Ensure Wearables SDK is configured (may already be done from permissions page).
        // Plan OC: only for Meta's glasses; HeyCyan glasses never touch Meta's SDK.
        if !bluetoothConfigured, GlassesSupportPolicy.metaLinkRuns {
            configureWearablesSDK()
        }

        // Start all services that depend on Wearables.shared + permissions
        appState.startPermissionRequiringServices()

        // An organisation enrolment link that arrived during onboarding was held rather than
        // applied mid-flow (Plan CT PR 2); offer it now that the flags are settled.
        appState.orgEnrolment.releaseHeldLink()

        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) {
            isVisible = false
        }
    }

    private func openAPIKeyURL(for provider: LLMProvider) {
        if let template = selectedTemplate,
           let page = OnboardingProviderPolicy.keyPage(for: template, region: modelStudioRegion),
           let url = URL(string: page.url) {
            UIApplication.shared.open(url)
            return
        }
        let urlString: String
        switch provider {
        case .anthropic: urlString = "https://console.anthropic.com/settings/keys"
        case .openai: urlString = "https://platform.openai.com/api-keys"
        case .gemini: urlString = "https://aistudio.google.com/apikey"
        case .groq: urlString = "https://console.groq.com/keys"
        case .deepseek: urlString = "https://platform.deepseek.com/api_keys"
        case .mistral: urlString = "https://admin.mistral.ai/plateforme/api-keys"
        case .openrouter: urlString = "https://openrouter.ai/keys"
        case .qwen: urlString = "https://dashscope.console.aliyun.com/apiKey"
        case .zai: urlString = "https://z.ai/manage-apikey/apikey-list"
        case .xai: urlString = "https://console.x.ai"
        default: urlString = ""
        }
        if let url = URL(string: urlString) {
            UIApplication.shared.open(url)
        }
    }

    private func apiKeyURLLabel(for provider: LLMProvider) -> String {
        // One catalog key, "Get a key at %@": the host is an address, never translated.
        let host: String
        if let template = selectedTemplate, let page = OnboardingProviderPolicy.keyPage(for: template, region: modelStudioRegion) {
            host = page.host
        } else {
            switch provider {
            case .anthropic: host = "console.anthropic.com"
            case .openai: host = "platform.openai.com"
            case .gemini: host = "aistudio.google.com"
            case .groq: host = "console.groq.com"
            case .deepseek: host = "platform.deepseek.com"
            case .mistral: host = "admin.mistral.ai"
            case .openrouter: host = "openrouter.ai"
            case .qwen: host = "dashscope.console.aliyun.com"
            case .zai: host = "z.ai"
            case .xai: host = "console.x.ai"
            default: return String(localized: "Get an access key")
            }
        }
        return String(localized: "Get a key at \(host)")
    }
}
