import Combine
import SwiftUI

/// Root tab view — Voice / Modes / Chat / Settings, with a Job tab for Field Assist.
///
/// Replaces the previous single-screen modal design with a proper
/// tab bar matching the OpenVision-style navigation.
struct MainView: View {
    /// The launch screen is up: nothing here is for assistive technology yet.
    private let coveredByLaunchScreen: Bool
    @EnvironmentObject var appState: AppState
    @StateObject private var store = StoreKitService.shared
    @StateObject private var sessions = FieldSessionService.shared
    #if DEBUG
    @State private var selectedTab: MainTab = UITestSupport.initialTab ?? .voice
    #else
    @State private var selectedTab: MainTab = .voice
    #endif
    @StateObject private var workspace = AdaptiveWorkspaceState()
    @StateObject private var manualPresentation = ManualFigurePresentation()
    /// The Voice tab's dock, shared with the tab view's bottom accessory where its controls ride.
    @StateObject private var voiceDock = VoiceDockModel()
    /// Every tab's bottom strip (Plan KY): what each tab reports, and the strip's taps for the tab
    /// that answers them.
    @StateObject private var tabStrip = TabStripModel()
    /// Setup is on screen. Held by `AppState`, which keeps the microphone shut for as long as it is.
    private var showOnboarding: Bool { appState.setupShowing }
    /// The manual page last opened in place on the Voice tab. It stays there — rather than turning
    /// into a sheet over whatever tab the wearer moves to next — until it is closed or replaced.
    @State private var inlineManualID: String?
    /// The wearer's own Field Assist switch. Read reactively so turning it off in Settings takes
    /// the tab away in the same breath.
    @AppStorage("fieldAssistEnabled") private var fieldAssistEnabled: Bool = false
    // Default is "system" — the app follows the phone's appearance unless the user has
    // said otherwise. Kept in sync with `SettingsView` and `LookFeelSettingsScreen`.
    @AppStorage("appAppearance") private var appearance: String = "system"
    @AppStorage("accentColorName") private var accentColorName: String = AppAccent.defaultPresetID
    /// Plan CT 3b: the organisation's edition, and the administrator session that lifts it.
    @ObservedObject private var adminGate = AdminGate.shared
    @ObservedObject private var orgProfile = OrgProfileManager.shared
    @ObservedObject private var departures = OrgDepartureService.shared

    /// Whether the technician's view is in force: an edition, and no administrator session.
    private var restricted: Bool { adminGate.isRestricted }
    private let adminIdleTick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(coveredByLaunchScreen: Bool = false) {
        self.coveredByLaunchScreen = coveredByLaunchScreen
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private var accent: Color {
        AppAccent.color(for: AppAccent.effectiveName(stored: accentColorName))
    }

    /// Whether the bar carries a Job tab right now. The whole rule is in `JobTabPresence`; this
    /// only gathers the four facts it decides from.
    ///
    /// `hasCheckedEntitlements` is the one that matters at cold launch: until the store check has
    /// run, a false `fieldAssistUnlocked` means *unknown*, and a tab drawn on that guess would
    /// appear in front of somebody who never bought anything. So nothing is drawn until the
    /// answer is real — and it can only ever appear, never flash away.
    private var jobTabPresence: JobTabPresence.Decision {
        JobTabPresence.decide(.init(
            // The edition implies Field Assist for the technician without writing the switch.
            featureEnabled: fieldAssistEnabled || restricted,
            entitled: Config.fieldAssistUnlocked,
            entitlementChecked: store.hasCheckedEntitlements,
            hasOpenJob: sessions.activeSession.map { $0.endedAt == nil && $0.outcome != .cancelled } ?? false))
    }

    /// What the Modes slot is right now (Plan HB): the persona picker, or — with Field Assist mode
    /// on — the Field Assist tab. Read live from the same facts as the Job rule, so a switch turned
    /// off, an entitlement that lapsed or an edition removed reverts it on the next render.
    private var modesPresentation: ModesTabPresentation {
        ModesTabPresentation.resolve(.init(
            switchOn: fieldAssistEnabled,
            entitled: Config.fieldAssistUnlocked,
            entitlementChecked: store.hasCheckedEntitlements,
            restricted: restricted,
            personalManuals: FieldAssistEntitlement.shared.has(.personalManuals)))
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                // Declared in `MainTab.displayOrder`; keep the two in step.
                Tab(MainTab.voice.title, image: MainTab.voice.assetImage ?? "AvenkinSymbol",
                    value: MainTab.voice) {
                    VoiceTab()
                }

                // Modes, or Field Assist when Field Assist mode is on (Plan HB) — the same slot, so
                // the selection and the privacy log's token stay "modes". The edition shows it as
                // Field Assist with the other modes hidden (`ModesTabPresentation`).
                if modesPresentation.showsTab {
                    Tab(modesPresentation.title, systemImage: modesPresentation.systemImage,
                        value: MainTab.modes) {
                        NavigationStack {
                            switch modesPresentation {
                            case .fieldAssist(let otherModes):
                                FieldAssistModeTab(appState: appState, showsOtherModes: otherModes == .accordion)
                            case .modes(let shortcut):
                                PersonaPickerTab(appState: appState, fieldAssistShortcut: shortcut)
                            case .hidden:
                                EmptyView()
                            }
                        }
                        // A different tab, not the same one restyled: nothing pushed inside Field
                        // Assist survives it being turned off, and the reverse.
                        .id(modesPresentation.isFieldAssist)
                    }
                }

                // Field Assist only, and only once the entitlement is a real answer — see
                // `jobTabPresence`. The work sits beside the modes that shape it, ahead of history.
                if jobTabPresence.showsTab {
                    Tab(MainTab.job.title, systemImage: MainTab.job.systemImage, value: MainTab.job) {
                        JobTab()
                    }
                }

                if !restricted {
                    Tab(MainTab.chat.title, systemImage: MainTab.chat.systemImage, value: MainTab.chat) {
                        ChatListView(store: appState.conversationStore)
                    }
                }

                Tab(MainTab.settings.title, systemImage: MainTab.settings.systemImage, value: MainTab.settings) {
                    NavigationStack {
                        SettingsView(appState: appState)
                    }
                }
            }
            // Discard pushed pages and cached job/manual views when organisational access ends.
            .id(departures.departure?.startedAt)
            .id(orgProfile.contentLocked)
            .tabViewStyle(.sidebarAdaptable)
            // Scrolling down shrinks the bar to the mark on every tab, the Voice tab's conversation
            // included (the owner's call, 2026-11-10: the same gesture as Settings) — and the
            // accessory below slides in beside it.
            .tabBarMinimizeBehavior(.onScrollDown)
            // The bottom strip, in Apple's accessory: above the tab bar, and beside it when the bar
            // shrinks. Avenkin's is the mic, the buttons button and typing (off while the typed
            // bar is open, which takes the bottom of the tab for itself); every other tab's is the
            // mic and that tab's own action (Plan KY).
            .modifier(TabStripAccessoryModifier(enabled: showsStrip, tab: selectedTab, facts: stripFacts))
            // Plan LU §7: the first private conversation on this phone explains, once, what it keeps.
            .modifier(PrivateConversationExplainerHost())
            .tint(accent)
            // Onboarding is drawn *over* the tabs, not instead of them, so without this the whole
            // session surface stays in the accessibility tree behind it: a VoiceOver user on the
            // welcome page swipes straight out of the flow and into a status card and a capsule
            // for an app they have not set up yet. Sighted users never see it, which is why it
            // survived three phases of this plan and only a running-UI audit found it.
            //
            // Both covers in one modifier, and none on this view from outside: a second
            // `.accessibilityHidden` around it un-hides the tabs when it turns false.
            .accessibilityHidden(showOnboarding || coveredByLaunchScreen)

            if showOnboarding {
                OnboardingView(isVisible: $appState.setupShowing, coveredByLaunchScreen: coveredByLaunchScreen)
                    .accessibilityHidden(coveredByLaunchScreen)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        // An AI turn just failed, or the app crashed: offer a report, from whatever tab the
        // person is on, rather than leaving them to find a report page.
        .overlay(alignment: .top) {
            if let prompt = appState.supportPrompt, !showOnboarding {
                SupportPromptBanner(prompt: prompt,
                                    onSend: { appState.openReport(from: prompt) },
                                    onDismiss: { appState.dismissSupportPrompt() })
                    .accessibilityHidden(coveredByLaunchScreen)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Plan LC §1: Display glasses connected with the HUD off — the wearer chooses.
        .overlay(alignment: .bottom) {
            if !showOnboarding, appState.displayOfferShowing {
                DisplayOfferBanner(turnOn: { appState.answerDisplayOffer(.turnOn) },
                                   notNow: { appState.answerDisplayOffer(.notNow) })
                    .accessibilityHidden(coveredByLaunchScreen)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: appState.displayOfferShowing)
        .overlay(alignment: .bottom) {
            if !showOnboarding, appState.mayShowPilotReports, !appState.pilotReportDays.isEmpty {
                PilotReportOffer(days: appState.pilotReportDays,
                                 send: { appState.openPilotReport($0) },
                                 dismiss: { appState.pilotReportDays = [] })
                    .accessibilityHidden(coveredByLaunchScreen)
            }
        }
        // Waits for the two offers above, and for setup. A technician's edition has no model choice.
        .modifier(MistralMediumOfferHost(
            appState: appState,
            held: showOnboarding || restricted || appState.displayOfferShowing
                || (appState.mayShowPilotReports && !appState.pilotReportDays.isEmpty),
            coveredByLaunchScreen: coveredByLaunchScreen))
        .onChange(of: showOnboarding) { _, onboarding in
            if !onboarding { appState.offerPilotReports() }
        }
        .onReceive(appState.geminiLiveSession.$isActive) { active in
            if active { appState.pilotReportDays = [] }
        }
        .onReceive(appState.openAIRealtimeSession.$isActive) { active in
            if active { appState.pilotReportDays = [] }
        }
        .animation(.easeInOut(duration: 0.25), value: appState.supportPrompt)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            PrivacyLog.app(.memoryWarning)
        }
        // The raw values are the same tokens the parallel name array used to supply, so the log
        // keeps reading "voice" / "modes" / "chat" / "settings" — and a tab can no longer be
        // selected that the log has no name for.
        .onChange(of: selectedTab, initial: true) { _, tab in
            PrivacyLog.app(.tabSelected, detail: PrivacyToken(tab.rawValue))
        }
        // A tab that goes away must not leave the wearer on a blank one. Only `.job` can, and it
        // falls back to Voice rather than to whatever happens to be next along the bar.
        .onChange(of: jobTabPresence) { _, presence in
            selectedTab = JobTabPresence.selection(selectedTab, after: presence)
        }
        // The same for the edition: a session ending never leaves the technician on a hidden tab.
        .onChange(of: restricted) { _, isRestricted in
            selectedTab = EditionPresentation.tab(selectedTab, restricted: isRestricted)
        }
        .onChange(of: departures.departure?.startedAt) { _, departure in
            if departure != nil { selectedTab = .voice }
        }
        .onChange(of: orgProfile.contentLocked) { _, locked in
            if locked { selectedTab = .voice }
        }
        // …and for the Modes slot, which only goes away under an edition with no licence in force.
        .onChange(of: modesPresentation) { _, presentation in
            selectedTab = ModesTabPresentation.selection(selectedTab, after: presentation)
        }
        // An administrator session idles out after ten minutes; this is what notices.
        .onReceive(adminIdleTick) { _ in
            adminGate.refresh()
        }
        // Another surface asked for a tab — the Job tab's "Open conversation", so far. Cleared
        // here, so nothing is left holding a request that has already been honoured.
        // `initial`: a notification tapped while the app was not running asks before this view
        // first appears, and must still land.
        .onChange(of: appState.requestedTab, initial: true) { _, requested in
            guard let requested else { return }
            selectedTab = ModesTabPresentation.selection(
                EditionPresentation.tab(requested, restricted: restricted), after: modesPresentation)
            appState.requestedTab = nil
        }
        // "Check what I said before sending" draws its review only on the Avenkin tab, and the
        // strip's mic works on every tab: a review that begins elsewhere brings the wearer there,
        // or its countdown would send words they never saw (`SendReviewTabPolicy`). Asked when a
        // review begins, and again when onboarding or a sheet that held it back goes away — not
        // when the wearer moves off Avenkin themselves.
        .onChange(of: sendReviewFacts) { _, facts in
            if let tab = SendReviewTabPolicy.tab(for: facts, current: selectedTab) { selectedTab = tab }
        }
        .environment(\.appAccent, accent)
        .maoriNoticeOnFirstOpening(screenIsClear: !coveredByLaunchScreen && !showOnboarding)
        .animation(.easeInOut(duration: 0.3), value: showOnboarding)
        .preferredColorScheme(colorScheme)
        .sheet(isPresented: $appState.showManualPicker) {
            ManualPickerView(store: appState.conversationStore, threadID: appState.manualPickerThreadID)
        }
        // Plan NN: the Field Assist tile with no vault settled, whichever tab is showing.
        .jobVaultPicker(isPresented: $appState.jobVaultPickerPresented) { id in
            Task { await appState.continueQuickAction(jobVaultId: id) }
        }
        // Plan NH: the Standard subscription, from a refusal at zero, the Home line or the
        // allowance notification, whichever tab is showing.
        .sheet(isPresented: $appState.subscriptionSheetPresented) {
            StandardSubscriptionSheet()
        }
        .sheet(item: $appState.phoneCameraRequest) { request in
            PhoneCameraView(
                prompt: request.prompt,
                onCapture: { appState.handlePhoneCapture($0) },
                onCancel: { appState.phoneCameraRequest = nil }
            )
        }
        // Plan GV: a camera tool waiting on the user's phone photo. From the root, like the manual
        // figure below, because a spoken turn can ask for it on any tab. A swipe-down is a cancel.
        .sheet(item: Binding(get: { appState.toolPhotoRequest },
                             set: { if $0 == nil { appState.dismissToolPhotoRequest() } })) { request in
            PhoneCameraView(
                prompt: "",
                hint: request.hint,
                onCapture: { appState.phonePhotos.fulfil(request.id, data: $0) },
                onCancel: { appState.phonePhotos.cancel(request.id) },
                onPresented: { appState.phonePhotos.notePresented(request.id) }
            )
        }
        .sheet(item: $appState.pendingSiriContent) { link in
            SiriContentDetailView(link: link)
        }
        // The manual page a Field Assist turn pointed at (Plan EK). Presented from here because a
        // figure can be staged by a spoken turn on any tab, and the drawing is the answer.
        .sheet(item: manualSheetRequest) { request in
            ManualFigureSheet(request: request, onClose: { appState.manualFigureRequest = nil })
        }
        // The vault's own core file, opened from a citation chip (Plan EK P3) — checkable by the
        // technician and correctable by an author without leaving the answer.
        .sheet(item: $appState.vaultFileRequest) { request in
            VaultFileCitationSheet(vaultId: request.vaultId, filename: request.filename,
                                   section: request.section)
        }
        .sheet(item: $appState.closedJobReportReview, onDismiss: appState.presentApprovedClosedJobReport) { review in
            ReportSendSheet(plan: review.plan,
                            onContinue: { appState.approveClosedJobReport(review, choice: $0) },
                            onCancel: { appState.closedJobReportReview = nil },
                            workizAvailable: appState.workizReportEligible(sessionID: review.sessionID),
                            onWorkiz: {
                                appState.closedJobReportReview = nil
                                appState.sendReportToWorkiz(sessionID: review.sessionID)
                            })
        }
        // The job report, filled in and waiting for the operator's thumb (Plan EM P2). Presented
        // from here because "send the job report" can be said on any tab, and a report nobody can
        // see is a report nobody can send.
        .sheet(item: $appState.deliveryComposerRequest) { request in
            switch request.channel {
            case .messages:
                ReportMessageComposer(model: request.model) { outcome in
                    appState.finishDelivery(request.request, outcome: outcome)
                }
                .ignoresSafeArea()
            default:
                ReportMailComposer(model: request.model) { outcome in
                    appState.finishDelivery(request.request, outcome: outcome)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(item: $appState.deliveryShareItem) { item in
            ShareSheet(items: item.items, onComplete: item.onComplete)
        }
        // A My Day card's draft in the platform composer (Plan KT §7.1). From the root, like the
        // report's: a card on the home card, the job day's card or the My Day page opens the same
        // sheet, and the wearer's Send there is the only send. A swipe-down is a cancel.
        .modifier(DraftComposerHost(appState: appState, onPage: false))
        // A recording opened from outside Recordings (Plan PH).
        .modifier(RecordingSheetHost(appState: appState))
        // The My Day page a card's notification opens (Plan KT §5.3).
        .sheet(isPresented: $appState.myDayPageRequested) {
            MyDayView(service: appState.myDayService)
                .environmentObject(appState)
        }
        // A job handover to an expert (Plan KM P1), asked for by voice on any tab or from the job.
        .modifier(ExpertHandoverSheetHost(sends: appState.jobSends))
        // The report screen (Plan NO): the whole file, read before it is sent.
        .sheet(item: $appState.reportRequest) { request in
            ReportScreen(request: request, appState: appState)
        }
        .environmentObject(workspace)
        .environmentObject(manualPresentation)
        .environmentObject(voiceDock)
        .environmentObject(tabStrip)
        .onChange(of: appState.manualFigureRequest?.id) { _, requestID in
            if requestID != nil, selectedTab == .voice, !showOnboarding { inlineManualID = requestID }
            if requestID == nil {
                manualPresentation.reset()
                if workspace.section == .reference { workspace.section = .job }
            } else {
                workspace.section = .reference
            }
        }
    }

    /// Whether the strip is up on this tab (`TabStripPolicy.showsStrip`). On Avenkin it gives the
    /// bottom of the screen to the typed bar.
    private var showsStrip: Bool {
        let typing = (voiceDock.showChatInput || appState.pendingTranscript != nil)
            && !appState.currentMode.isRealtime
        return TabStripPolicy.showsStrip(on: selectedTab, facts: stripFacts,
                                         onboarding: showOnboarding, typingOnVoice: typing)
    }

    /// What decides whether a transcript under review moves the wearer to Avenkin. "A sheet is up"
    /// is every sheet this view presents from the root.
    private var sendReviewFacts: SendReviewTabPolicy.Facts {
        let manualSheetUp = appState.manualFigureRequest.map { !presentsManualInline($0) } ?? false
        let sheetUp = appState.showManualPicker || appState.jobVaultPickerPresented
            || appState.phoneCameraRequest != nil
            || appState.toolPhotoRequest != nil || appState.pendingSiriContent != nil || manualSheetUp
            || appState.vaultFileRequest != nil || appState.deliveryComposerRequest != nil
            || appState.closedJobReportReview != nil
            || appState.deliveryShareItem != nil || appState.reportRequest != nil
            || appState.jobSends.handoverDraft != nil
            || appState.draftComposerRequest != nil || appState.myDayPageRequested
            || appState.recordingRequest != nil
        return .init(reviewID: appState.pendingTranscript?.id, onboarding: showOnboarding,
                     sheetPresented: sheetUp, carPlay: appState.carPlayConnected)
    }

    /// What the tabs reported, with the parts this view already holds.
    private var stripFacts: TabStripFacts {
        var facts = tabStrip.facts
        facts.modesIsFieldAssist = modesPresentation.isFieldAssist
        facts.activeModeName = appState.activePersona?.displayName
        facts.jobOpen = sessions.activeSession.map { $0.endedAt == nil && $0.outcome != .cancelled } ?? false
        return facts
    }

    private var manualSheetRequest: Binding<AppState.ManualFigureRequest?> {
        return Binding(
            get: {
                guard let request = appState.manualFigureRequest else { return nil }
                return presentsManualInline(request) ? nil : request
            },
            set: { request in
                // Expanding dismisses the system sheet in favour of the pane. That dismissal
                // must not clear the citation that the pane is about to display.
                if let request {
                    appState.manualFigureRequest = request
                } else if let current = appState.manualFigureRequest, !presentsManualInline(current) {
                    appState.manualFigureRequest = nil
                }
            })
    }

    /// The Voice tab draws a cited page itself — in the context pane when the workspace is
    /// expanded, under the answer in its feed when it is not — so the sheet is only for a page
    /// asked for on another tab.
    private func presentsManualInline(_ request: AppState.ManualFigureRequest) -> Bool {
        guard !showOnboarding else { return false }
        return selectedTab == .voice || inlineManualID == request.id
    }
}
