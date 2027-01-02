import SwiftUI
import AVFoundation
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
struct SettingsView: View {
    @ObservedObject var appState: AppState
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The locked-settings lock glyph is decorative and drawn well past body size — scale it
    /// with Dynamic Type rather than pinning it to a literal point size.
    @ScaledMetric(relativeTo: .largeTitle) private var lockGlyphSize: CGFloat = 44

    /// Written by Advanced & Support › Handing It Over and by Leave Simple Mode, so the hub redraws.
    @AppStorage("simpleModeEnabled") private var simpleModeEnabled = false
    /// Plan CT 3b / HA C2: the Field Assist edition's lockdown, lifted by an administrator session.
    @ObservedObject private var adminGate = AdminGate.shared
    @ObservedObject private var orgProfile = OrgProfileManager.shared
    /// Plan KW: the Assisting row is drawn only where it is the owner's.
    @ObservedObject private var assisting = AssistingPresenceFeed.shared
    @AppStorage("appAppearance") private var appearance: String = "system"
    @AppStorage("wakePhrase") private var wakePhrase = Config.defaultWakePhrase
    @AppStorage("activeModelId") private var activeModelId = ""
    @AppStorage("glassesDisplayEnabled") private var glassesDisplayEnabled = false
    @AppStorage("fieldAssistEnabled") private var fieldAssistEnabled = false

    // Owner gate (BM P10): Settings entry asks when Lock Settings is on. Leaving Simple Mode always
    // asks, in `LeaveSimpleModeSection`.
    @State private var settingsLocked = Config.settingsOwnerGateEnabled
    @State private var entryGate = OwnerGateMachine()

    // The individual settings live in per-category screens (SettingsScreens.swift and
    // SettingsCategoryScreens.swift); this view is the hub (Plan HA): the hero device card, the
    // rows of `SettingsHub` (Plan KH P2; Assisting only on an expert's phone, Plan KW), Leave Simple
    // Mode while it is on, then About.
    // Simple Mode and Lock Settings themselves are on Advanced & Support
    // (`SimpleModeControlsPlacement`).
    //
    // A row draws categories together and decides nothing about them. Simple Mode filters the
    // owner-configuration categories out. On a managed phone, a category the organisation locked
    // whole is not shown to the technician either (Plan HA C4, `SettingsVisibilityPolicy`) — the
    // Organisation section says so, and an administrator session shows it again.

    private var visibleCategories: [SettingsCategory] {
        SettingsHub.visibleCategories(simpleMode: simpleModeEnabled, in: adminGate.settingsContext, on: .current,
                                      assistingPresent: assisting.presence.isPresent)
    }

    private var visibleRows: [SettingsHub.VisibleRow] {
        SettingsHub.visibleRows(simpleMode: simpleModeEnabled, in: adminGate.settingsContext, on: .current,
                                assistingPresent: assisting.presence.isPresent)
    }

    private var heroDevice: SettingsHeroDevice {
        SettingsHeroDevice.resolve(phase: appState.glassesPhase, glassesAdded: appState.glassesAdded)
    }

    // Plan NE P1: what is typed in the search field, the pins, and the result or pin opened.
    @State private var searchQuery = ""
    @State private var showingHelp = false
    @State private var pins = SettingsPinStore().load()
    @State private var openedEntry: SettingsIndexEntry?

    private var searchConditions: SettingsSearchConditions { .current(simpleMode: simpleModeEnabled) }

    var body: some View {
        // Plan NE P1: a search replaces the hub with its results while there is something to find.
        Group {
            if SettingsSearch.isSearching(searchQuery) {
                SettingsSearchResultsPage(query: searchQuery, conditions: searchConditions, pins: $pins) {
                    openedEntry = $0
                }
            } else {
                hub
            }
        }
        .navigationTitle("Settings")
        .tint(accent)
        // Only while the Lock Settings cover is not up: no search field and no pins behind it.
        .modifier(SettingsSearchField(query: $searchQuery, isActive: !settingsLocked))
        // Owner gate on Settings entry (BM P10, opt-in): an opaque cover — never a blur that
        // leaks decrypted key fields — until device-owner auth grants entry.
        .overlay {
            if settingsLocked { settingsLockCover }
        }
        .onAppear {
            if settingsLocked { authenticateSettingsEntry() }
        }
        // A category another surface asked for (Plan HB — the Modes tab's Field Assist row). Opened
        // through the same lock wrapper its hub row uses, and held while the Lock Settings cover is
        // up: the cover sits over this view, not over what is pushed on top of it.
        .navigationDestination(item: $openedCategory) { id in
            SettingsCategoryScreen(appState: appState, id: id)
        }
        // Plan NE P1: a search result or a pin, through a screen that re-checks it on every draw.
        .navigationDestination(item: $openedEntry) { entry in
            SettingsIndexDestinationScreen(appState: appState, entry: entry)
        }
        .onChange(of: appState.requestedSettingsCategory, initial: true) { _, _ in
            openRequestedCategory()
        }
        .onChange(of: settingsLocked) { _, _ in openRequestedCategory() }
        .onChange(of: pins) { _, newValue in SettingsPinStore().save(newValue) }
        .sheet(isPresented: $showingHelp) { AppHelpSheet() }
        // Plan MB: a tab root, so a crash on it names it.
        .diagnosticScreen()
    }

    /// The hub is an OGDesign page (Plan CL): hero device card, then one grouped card of category
    /// rows, each with a live value summary.
    private var hub: some View {
        OGScrollPage {
            // The device in use (Plan HA C3): the glasses while they are attached — connected,
            // paused or connecting — and this iPhone or iPad otherwise. Glasses settings stay one row
            // away under Devices & Privacy › Glasses whichever card is showing.
            switch heroDevice {
            case .phone:
                OGHeroDeviceCard(
                    title: ThisDeviceLabel.title,
                    status: heroDevice.phoneStatus ?? String(localized: "In use"),
                    dot: OGTheme.ok,
                    chips: [(String(localized: "Voice"), true), (String(localized: "Chat"), true),
                            (String(localized: "Camera"), true)],
                    symbol: ThisDeviceLabel.symbol
                )
            case .glasses:
                #if AVENKIN_PHONE_ONLY
                EmptyView()
                #else
                OGHeroDeviceCard(
                    title: appState.glassesService.deviceName ?? String(localized: "Meta Glasses", comment: "Settings: the glasses' name while they have not given one. Meta is a brand."),
                    status: glassesStatus,
                    dot: appState.isConnected ? OGTheme.ok
                        : (appState.glassesPhase.isConnecting ? OGTheme.warn : Color.secondary),
                    batteryPercent: appState.glassesService.batteryLevel,
                    chips: glassesChips
                )
                #endif
            }

            // Plan CT PR 2: a managed phone says so, always, with the way out beside it.
            ManagedByOrganisationSection(manager: OrgProfileManager.shared)
            OrgAdministratorSection(gate: adminGate, manager: orgProfile)

            // Plan NE P1: what this person pinned and may see, above the category rows. Not drawn
            // while nothing is, nor behind the Lock Settings cover.
            if !settingsLocked {
                SettingsPinnedSection(pins: $pins, conditions: searchConditions) { openedEntry = $0 }
            }

            OGSection {
                ForEach(Array(visibleRows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { OGDivider() }
                    hubRow(row)
                }
            }

            OGSection {
                NavigationLink {
                    AppHelpView()
                } label: {
                    OGRow("Help", icon: "questionmark.circle", subtitle: "Browse help or ask by voice or text")
                }
                .buttonStyle(.plain)
            }

            // Plan NH: Settings › Subscription — the plan, today's minutes and the plans above.
            // Not a category: no profile names it, and a managed phone has no daily limit to show.
            if !PolicyEnvelope.isManaged {
                OGSection {
                    NavigationLink {
                        SubscriptionSettingsView(appState: appState)
                    } label: {
                        OGRow("Subscription", icon: "creditcard",
                              subtitle: "Your plan, today's free minutes, and no daily limit")
                    }
                    .buttonStyle(.plain)
                }
            }

            // The owner's hand-off switches are on Advanced & Support while Simple Mode is off, and
            // Simple Mode hides that page, so the way out is here while it is on. Under an
            // organisation's edition both are locked and the technician sees neither (Plan HA C4).
            if SimpleModeControlsPlacement.place(simpleModeOn: simpleModeEnabled,
                                                 ownerControlsShown: ownerControls.isShown) == .leaveRowOnHub {
                LeaveSimpleModeSection(isEditable: ownerControls.isEditable)
            }

            // Plan KH P1: not a category. Scenarios are not settings, and a category id is a
            // profile's to name. Plan KH P2: the first row of Everyday, and a row here only where
            // Everyday's screen cannot be reached.
            if SettingsHub.thingsToTryPlace(visible: visibleCategories) == .besideAbout {
                OGSection {
                    NavigationLink {
                        ThingsToTryView()
                    } label: {
                        ThingsToTryRow()
                    }
                    .buttonStyle(.plain)
                }
            }

            OGSection(
                header: "About",
                // The tagline and the device line, in the owner's words (Plan FY P2.1).
                footer: GlassesSupportPolicy.isSupported
                    ? "Your AI. Your terms. On your iPhone, through headphones or AirPods, from your wrist, or hands-free with glasses.\n\nAvenkin © 2026 SKUNKWORKS NZ LIMITED.\n\nJoin the Discord for help, ideas, and to share what you've built."
                    : "Your AI. Your terms. On your iPhone, through headphones or AirPods, or from your wrist.\n\nAvenkin © 2026 SKUNKWORKS NZ LIMITED.\n\nJoin the Discord for help, ideas, and to share what you've built."
            ) {
                OGRow("Version", icon: "info.circle", mutedIcon: true, verbatimValue: Self.appVersion, showsChevron: false)
                OGDivider()
                OGRow("Build", icon: "hammer", mutedIcon: true, verbatimValue: Self.buildNumber, showsChevron: false)
                OGDivider()
                NavigationLink {
                    AttributionsView()
                } label: {
                    OGRow("Attributions", icon: "doc.text", mutedIcon: true,
                          subtitle: "Third-party models and libraries")
                }
                .buttonStyle(.plain)
                OGDivider()
                Button {
                    UIApplication.shared.open(PublicSite.privacy)
                } label: {
                    OGRow("Privacy Policy", icon: "hand.raised", mutedIcon: true, showsChevron: false) {
                        Image(systemName: "arrow.up.forward")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                OGDivider()
                Button {
                    let webURL = URL(string: "https://discord.gg/8W2qaXJzz9")!
                    UIApplication.shared.open(webURL)
                } label: {
                    OGRow("Discord", icon: "bubble.left.and.bubble.right", showsChevron: false) {
                        HStack(spacing: 4) {
                            Text("Avenkin Discord")
                                .font(.body)
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.up.forward")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    @State private var openedCategory: SettingsCategoryID?

    private func openRequestedCategory() {
        guard !settingsLocked, let requested = appState.requestedSettingsCategory else { return }
        appState.requestedSettingsCategory = nil
        // Simple Mode hides the owner's configuration from the hub, and an organisation's lockdown
        // hides what it locked (Plan HA C4); a shortcut is not a way round either. The hub itself
        // is where the request lands instead.
        guard case .category(let id) = SettingsHub.route(requested, visible: visibleCategories) else { return }
        openedCategory = id
    }

    // MARK: - Simple Mode

    private var ownerControls: SettingPresentation { adminGate.presentation(.area(.ownerControls)) }

    // MARK: - Row rendering

    /// One hub row. A category the organisation locked whole never gets here (`visibleRows`); a
    /// partly open one is a normal row, and its screen leaves out the rows that are locked.
    @ViewBuilder
    private func hubRow(_ row: SettingsHub.VisibleRow) -> some View {
        categoryLink(destination: SettingsHubRowScreen(appState: appState, row: row.id)) {
            OGRow(
                row.title,
                icon: row.row.icon,
                mutedIcon: row.row.mutedIcon,
                subtitle: rowSubtitle(row),
                value: summary(for: row.summaryCategory),
                alwaysStacksValue: true
            )
        }
    }

    /// A copy without glasses says hardware where Devices & Privacy is the only category showing.
    private func rowSubtitle(_ row: SettingsHub.VisibleRow) -> String {
        row.children.map(\.id) == [.devices] && !GlassesSupportPolicy.isSupported
            ? String(localized: "Hardware, privacy, and medical compliance") : row.subtitle
    }

    #if !AVENKIN_PHONE_ONLY
    /// What these glasses can do. The display is only mentioned to someone who has one.
    private var glassesChips: [(label: String, available: Bool)] {
        let camera = (label: String(localized: "Camera"), available: appState.cameraService.hasPhotoLink)
        let hasDisplay = appState.glassesDisplay.hasDisplayCapability
        guard hasDisplay || Config.glassesDisplayChoice != .none else { return [camera] }
        return [camera,
                (label: String(localized: "Display"), available: hasDisplay),
                (label: glassesDisplayEnabled ? String(localized: "HUD on") : String(localized: "HUD off"),
                 available: glassesDisplayEnabled)]
    }
    #endif

    /// The hero card's glasses status, from the link's phase.
    private var glassesStatus: String {
        if appState.glassesPaused { return String(localized: "Connected · paused") }
        switch appState.glassesPhase {
        case .connected: return String(localized: "Connected")
        case .connecting: return String(localized: "Connecting…")
        case .noGlassesAdded, .addedDisconnected: return String(localized: "Not connected")
        }
    }

    /// The live value summary beside a category row, where one is worth showing.
    private func summary(for id: SettingsCategoryID) -> String? {
        switch id {
        case .voice: return "“\(displayedWakePhrase)”"
        case .intelligence: return displayedActiveModelName
        case .devices:
            if appState.glassesPaused { return String(localized: "Paused") }
            switch appState.glassesPhase {
            case .connected: return String(localized: "Connected")
            case .connecting: return String(localized: "Connecting…")
            case .noGlassesAdded, .addedDisconnected: return nil
            }
        case .fieldAssist: return fieldAssistEnabled ? String(localized: "On") : nil
        case .myManuals: return FieldAssistEntitlement.shared.has(.personalManuals) ? String(localized: "Available") : nil
        case .lookAndFeel: return appearanceName
        case .automation: return Config.agentModeEnabled ? String(localized: "On") : String(localized: "Off")
        case .accessibility: return Config.accessibilityModeEnabled ? String(localized: "On") : nil
        case .display: return glassesDisplayEnabled ? String(localized: "On") : nil
        case .advanced: return String(localized: "Test panel")
        case .everyday, .assisting, .tools, .connections, .capture, .diagnostics: return nil
        }
    }

    /// The Look & Feel row's value: the stored appearance (`system`/`light`/`dark`) in words.
    private var appearanceName: String {
        switch appearance {
        case "light": return String(localized: "Light")
        case "dark": return String(localized: "Dark")
        case "system": return String(localized: "System")
        default: return appearance.capitalized
        }
    }

    private var displayedWakePhrase: String {
        let phrase = wakePhrase.isEmpty ? Config.wakePhrase : wakePhrase
        return phrase.capitalized
    }

    private var displayedActiveModelName: String? {
        Config.savedModels.first { $0.id == activeModelId }?.name ?? Config.chosenModel?.name
    }

    /// A hub row wrapped in a plain-styled NavigationLink — outside a List,
    /// the link adds no chrome of its own, so `OGRow` supplies the chevron.
    private func categoryLink<D: View, L: View>(
        destination: D, @ViewBuilder label: () -> L
    ) -> some View {
        NavigationLink { destination } label: { label() }
            .buttonStyle(.plain)
    }

    // MARK: - Owner gate (BM P10)

    private var settingsLockCover: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: lockGlyphSize))
                    .foregroundStyle(.secondary)
                Text("Settings are locked")
                    .font(.headline)
                if entryGate.lastFailed {
                    Text("Authentication failed. Try again.")
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                }
                Button {
                    authenticateSettingsEntry()
                } label: {
                    Label("Unlock", systemImage: "faceid")
                }
                .buttonStyle(.ogProminentCompact)
                Button("Help") { showingHelp = true }
            }
        }
    }

    private func authenticateSettingsEntry() {
        guard entryGate.begin() else { return }
        OwnerGateAuth.authenticate(reason: String(localized: "Unlock Avenkin Settings")) { granted in
            entryGate.finish(success: granted)
            if entryGate.consume() {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { settingsLocked = false }
            }
        }
    }

    // MARK: - Voice Isolation

    /// Shows Apple's system Voice Isolation / Mic Modes picker.
    /// Enables noise cancellation for use in noisy environments.
    private func showVoiceIsolationPicker() {
        #if !targetEnvironment(simulator)
        AVCaptureDevice.showSystemUserInterface(.microphoneModes)
        #endif
    }

    // MARK: - About

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
    }

    private static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"
    }
}

// MARK: - Tier Model Picker

/// Lets the user assign a specific model to a complexity tier for smart routing.
struct TierModelPicker: View {
    let tier: Config.ModelTier
    let models: [ModelConfig]

    @State private var selectedModelId: String

    init(tier: Config.ModelTier, models: [ModelConfig]) {
        self.tier = tier
        self.models = models
        _selectedModelId = State(initialValue: Config.modelIdForTier(tier) ?? "")
    }

    private var selectedModelName: String {
        if selectedModelId.isEmpty { return String(localized: "Auto") }
        guard let model = models.first(where: { $0.id == selectedModelId }) else { return String(localized: "Auto") }
        return model.model.isEmpty ? model.name : model.model
    }

    var body: some View {
        NavigationLink {
            TierModelDetailPicker(
                tier: tier,
                models: models,
                selectedModelId: $selectedModelId
            )
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tier.icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tier.displayName)
                    Text(tier.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(selectedModelName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .onChange(of: selectedModelId) { _, newValue in
            Config.setModelForTier(tier, modelId: newValue.isEmpty ? nil : newValue)
        }
    }
}

/// Detail picker for selecting a specific model for a routing tier.
/// Groups saved models by provider and fetches all available models from each provider's API.
struct TierModelDetailPicker: View {
    let tier: Config.ModelTier
    let models: [ModelConfig]
    @Binding var selectedModelId: String

    /// Unique providers from saved models (all providers, not just those with API keys).
    private var providers: [(config: ModelConfig, provider: LLMProvider)] {
        // De-duplicated on the provider the rows are keyed by, not the raw string: every
        // unrecognised provider string maps to `.custom`, and two `.custom` sections share an id.
        var seen = Set<LLMProvider>()
        return models.compactMap { model in
            guard seen.insert(model.llmProvider).inserted else { return nil }
            return (config: model, provider: model.llmProvider)
        }.sorted { $0.provider.displayName < $1.provider.displayName }
    }

    /// The currently selected model ID — could be a saved ModelConfig.id or a "provider:modelId" composite.
    private var currentSelection: String {
        if selectedModelId.isEmpty { return "" }
        // Check if it's a saved model
        if let model = models.first(where: { $0.id == selectedModelId }) {
            return model.model
        }
        // It's a provider:modelId composite — extract the model part
        if let range = selectedModelId.range(of: "::") {
            return String(selectedModelId[range.upperBound...])
        }
        return selectedModelId
    }

    var body: some View {
        List {
            Section {
                selectionRow(label: String(localized: "Auto-detect"), isSelected: selectedModelId.isEmpty) {
                    selectedModelId = ""
                }
            } footer: {
                Text("Automatically selects the best available model for \(tier.displayName.lowercased()) requests.")
            }

            ForEach(providers, id: \.provider) { entry in
                TierProviderSection(
                    config: entry.config,
                    provider: entry.provider,
                    selectedModelId: $selectedModelId
                )
            }
        }
        .ogFormStyle()
        .navigationTitle(tier.displayName)
    }

    private func selectionRow(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(OGTheme.okLabel)
                }
            }
        }
        .foregroundStyle(Color(.label))
    }
}

/// A section within the tier picker showing all available models for one provider.
private struct TierProviderSection: View {
    let config: ModelConfig
    let provider: LLMProvider
    @Binding var selectedModelId: String

    @State private var availableModels: [ModelFetcher.RemoteModel] = []
    @State private var isFetching = false
    @State private var hasFetched = false

    /// Always read live from Config so newly created models are visible.
    private var allModels: [ModelConfig] { Config.savedModels }

    var body: some View {
        Section {
            if isFetching {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading models…")
                        .foregroundStyle(.secondary)
                }
            } else if availableModels.isEmpty && hasFetched {
                // Fallback: show the saved model(s) for this provider
                ForEach(allModels.filter({ $0.provider == provider.rawValue })) { model in
                    modelRow(id: model.model, name: model.model, configId: model.id)
                }
            } else {
                ForEach(availableModels.filter { $0.assistantStatus(provider: provider).isChoosable }) { remote in
                    modelRow(id: remote.id, name: remote.name, configId: nil,
                             note: remote.assistantStatus(provider: provider).note)
                }
                // Labelled, not offered: a speech or embedding model, or a retired one, can't
                // answer a turn.
                ForEach(availableModels.filter { !$0.assistantStatus(provider: provider).isChoosable }) { remote in
                    NotAnAssistantModelRow(model: remote, provider: provider)
                }
            }
        } header: {
            Text(provider.displayName)
        }
        .task {
            guard !hasFetched else { return }
            isFetching = true
            availableModels = await ModelFetcher.fetchModels(
                provider: provider,
                apiKey: config.apiKey,
                baseURL: config.baseURL
            )
            hasFetched = true
            isFetching = false
        }
    }

    /// Check if a given model ID is currently selected for this provider.
    private func isSelected(_ modelId: String, configId: String?) -> Bool {
        // Direct match on saved model config ID
        if let cid = configId, selectedModelId == cid { return true }
        // Match on composite key
        if selectedModelId == "\(provider.rawValue)::\(modelId)" { return true }
        // Match if a saved model with this model ID is selected
        if let selected = allModels.first(where: { $0.id == selectedModelId }),
           selected.model == modelId { return true }
        return false
    }

    private func modelRow(id: String, name: String, configId: String?, note: String? = nil) -> some View {
        Button {
            // Prefer selecting via saved ModelConfig if one exists with this model ID
            if let existing = allModels.first(where: { $0.provider == provider.rawValue && $0.model == id }) {
                selectedModelId = existing.id
            } else {
                // Create or update a ModelConfig for this provider+model and select it
                selectRemoteModel(id: id, name: name)
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .lineLimit(1)
                    if name != id {
                        Text(id)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(OGTheme.warnLabel)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if isSelected(id, configId: configId) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(OGTheme.okLabel)
                }
            }
        }
        .foregroundStyle(Color(.label))
    }

    /// When user picks a model that doesn't have a saved ModelConfig, create one
    /// using the same API key and base URL from the existing config for this provider.
    private func selectRemoteModel(id: String, name: String) {
        let newConfig = ModelConfig(
            id: UUID().uuidString,
            name: "\(provider.displayName) — \(name)",
            provider: provider.rawValue,
            apiKey: config.apiKey,
            model: id,
            baseURL: config.baseURL
        )
        var saved = Config.savedModels
        saved.append(newConfig)
        Config.setSavedModels(saved)
        selectedModelId = newConfig.id
    }
}

// MARK: - Smart Routing Sub-View

struct SmartRoutingView: View {
    @Binding var autoModelRoutingEnabled: Bool
    let modelConfigs: [ModelConfig]

    var body: some View {
        Form {
            Section {
                InfoToggle(
                    title: "Auto Model Routing",
                    isOn: $autoModelRoutingEnabled,
                    info: "Automatically classifies each request by complexity and routes it to the right model. Simple queries like \"what time is it\" use a fast, cheap model. Complex reasoning uses your best model. Saves cost without sacrificing quality. Assign models to each tier below."
                )
                .onChange(of: autoModelRoutingEnabled) { _, newValue in
                    Config.setAutoModelRoutingEnabled(newValue)
                }
            } footer: {
                Text(autoModelRoutingEnabled
                     ? "Requests are classified by complexity and routed to the assigned model. Memory and conversation context are always preserved."
                     : "When enabled, simple requests use a faster model while complex questions use your best model."
                )
            }

            if autoModelRoutingEnabled {
                Section {
                    ForEach(Config.ModelTier.allCases) { tier in
                        TierModelPicker(tier: tier, models: modelConfigs)
                    }
                } header: {
                    Text("Tier Assignments")
                } footer: {
                    Text("Assign any model to each tier. Simple queries use Fast, most use Balanced, complex reasoning uses Best.")
                }
            }

            Section {
                InfoToggle(
                    title: "Model Fallback",
                    isOn: Binding(
                        get: { Config.modelCascadeEnabled },
                        set: { Config.setModelCascadeEnabled($0) }
                    ),
                    info: "If a model can't handle a request — the prompt is too long, it's rate-limited, or it returns nothing — the assistant automatically tries the next model instead of failing. Photos always require a vision-capable model: your selected model gets the first attempt when it supports images, then cloud vision models are preferred before local fallbacks."
                )
                InfoToggle(
                    title: "Don't Wait on a Stuck Reply",
                    isOn: Binding(
                        get: { Config.firstReplyRaceEnabled },
                        set: { Config.setFirstReplyRaceEnabled($0) }
                    ),
                    info: "If Gemini takes too long to answer, the assistant asks again, then moves to your next model. A slow reply may be asked for twice on your key, which can cost a little more or use more of your quota."
                )
                InfoToggle(
                    title: "Narrate Model Switches",
                    isOn: Binding(
                        get: { Config.narrateModelSwitchesEnabled },
                        set: { Config.setNarrateModelSwitchesEnabled($0) }
                    ),
                    info: "Speaks a short notice when the assistant changes models mid-request (for example, \"That's a bit much for the on-device model — switching to Claude\"), so you know the model — and its cost — changed. Turn off for silent switching."
                )
            } header: {
                Text("Fallback")
            } footer: {
                Text("Fallback keeps a turn alive across model limits; narration keeps you informed when it happens.")
            }
        }
        .ogFormStyle()
        .navigationTitle("Smart Routing")
    }
}

// MARK: - Hardware & Privacy Sub-View

struct HardwarePrivacyView: View {
    @ObservedObject var appState: AppState
    @Binding var micRoute: MicRoute
    @Binding var conversationEncryptionEnabled: Bool
    /// W03.3 — how long the wearer's own conversations and memories are kept. Zero means forever
    /// and is the default; see `Config.historyRetentionDays`.
    @State private var historyRetentionDays = Config.historyRetentionDays
    @Binding var isTogglingEncryption: Bool
    @State private var showEncryptionInfo = false
    var body: some View {
        Form {
            // Plan CL P3: unified capture route. Headset mode exists because the
            // glasses' hands-free mic link makes Display glasses put their call
            // screen over the lens HUD — earbuds carry mic + voice, lens stays free.
            Section {
                Picker("Microphone", selection: $micRoute) {
                    ForEach(MicRoute.available) { route in
                        Text(route.label).tag(route)
                    }
                }
            } footer: {
                #if AVENKIN_PHONE_ONLY
                Text("Where you are heard once the conversation starts, and where its replies play. Headset Mic keeps voice in your earbuds. iPhone Mic never uses a Bluetooth mic.")
                #else
                VStack(alignment: .leading, spacing: 6) {
                    Text("Where you are heard once the conversation starts, and where its replies play. Glasses Mic is truly hands-free; while it is open, other audio on the glasses drops to call quality, and on Display glasses the call screen covers the lens HUD. Headset Mic keeps voice in your earbuds while the lens keeps the HUD; it never falls back to the glasses mic. iPhone Mic never uses a Bluetooth mic. Where the app waits for the wake word is set separately, under Devices & Privacy › Glasses.")
                    // Plan LC §2.5: say so when the Glasses Mic choice is overridden for the display.
                    if LensMicPolicy.overrides(preferred: micRoute, lensOn: Config.lensIsOn,
                                               keepPhoneMic: Config.lensKeepsPhoneMic) {
                        Text(LensMicPolicy.settingsFootnote)
                    }
                }
                #endif
            }

            Section {
                #if !AVENKIN_PHONE_ONLY
                InfoToggle(
                    title: "Audio-Only Mode",
                    isOn: Binding(
                        get: { Config.audioOnlyMode },
                        set: { Config.setAudioOnlyMode($0) }
                    ),
                    info: "Disables camera video streaming from the glasses. Voice commands still work but vision features (photo capture, live video analysis) are unavailable. Significantly extends glasses battery life."
                )
                // The in-lens display's own switches are on Devices & Privacy › Glasses › Display & HUD,
                // for someone with display glasses (`DisplaySettingsPlacement`), and only there.
                InfoToggle(
                    title: "Dwell Capture",
                    isOn: Binding(
                        get: { Config.dwellCaptureEnabled },
                        set: { newValue in
                            Config.setDwellCaptureEnabled(newValue)
                            if !newValue { appState.dwellCapture.stop() }
                            else {
                                appState.dwellCapture.start(cameraService: appState.cameraService,
                                                            privacyFilter: appState.privacyFilter)
                            }
                        }
                    ),
                    info: "Hold your gaze on an object for about two seconds and it's captured to Photos automatically — hands-free, no wake word. Uses on-device object detection while the camera streams; off by default because the detection loop uses extra battery."
                )
                #else
                // A copy with glasses has the teleprompter on Display & HUD. This copy has no such
                // page, so it is here, and only here.
                NavigationLink {
                    TeleprompterSettingsView(service: appState.teleprompterService,
                                             store: appState.teleprompterStore)
                } label: {
                    HStack {
                        Label("Teleprompter", systemImage: "text.alignleft")
                        Spacer()
                        if appState.teleprompterService.isActive {
                            Text("Running").foregroundStyle(.secondary)
                        }
                    }
                }
                #endif
                NavigationLink {
                    InsightsView().environmentObject(appState)
                } label: {
                    Label("Insights", systemImage: "chart.bar")
                }
                NavigationLink {
                    MemoryView(model: appState.memoryFacts.makeScreenModel())
                } label: {
                    Label("Memory", systemImage: "brain.head.profile")
                }
                #if !AVENKIN_PHONE_ONLY
                InfoToggle(
                    title: "Use Phone Mic for Translation",
                    isOn: Binding(
                        get: { Config.usePhoneMicForTranslation },
                        set: { Config.setUsePhoneMicForTranslation($0) }
                    ),
                    info: "Uses the phone's microphone instead of the glasses mic for live translation. Useful when holding the phone near the person speaking a foreign language, or when the glasses mic has too much background noise."
                )
                InfoToggle(
                    title: "Glasses Only Audio",
                    isOn: Binding(
                        get: { Config.glassesOnlyAudio },
                        set: { Config.setGlassesOnlyAudio($0) }
                    ),
                    info: "When on, the agent and notification sounds are silent if your glasses aren't connected. When off (default), audio plays through the phone speaker even without glasses."
                )
                #endif
                Button {
                    #if !targetEnvironment(simulator)
                    AVCaptureDevice.showSystemUserInterface(.microphoneModes)
                    #endif
                } label: {
                    Label("Voice Isolation Mode", systemImage: "waveform.badge.mic")
                }
            } header: {
                Text("Hardware")
            } footer: {
                #if AVENKIN_PHONE_ONLY
                Text("Where the mic listens and how audio is routed. Tap any \(Image(systemName: "info.circle")) for a full explanation.")
                #else
                Text("Where the mic listens and how audio is routed. Tap any \(Image(systemName: "info.circle")) for a full explanation. Glasses mic uses more battery but is truly hands-free.")
                #endif
            }

            Section {
                NavigationLink {
                    RecordingsView(
                        store: appState.recordedSessionStore,
                        controller: appState.sessionRecorder,
                        audioRecorder: appState.audioRecorder
                    )
                } label: {
                    HStack {
                        Label("Recordings", systemImage: "waveform")
                        Spacer()
                        if appState.sessionRecorder.isRecording {
                            OGStatusLabel("Recording", kind: .error, systemImage: "record.circle")
                        }
                    }
                }
                NavigationLink {
                    MeetingRecordsView()
                } label: {
                    Label("Meeting Records", systemImage: "text.book.closed")
                }
            } header: {
                Text("Recordings")
            } footer: {
                Text("Preserved meeting recordings with playback and transcripts, and summaries saved by the Meeting Summary tool.")
            }

            Section {
                BystanderBlurSwitch(appState: appState)
                #if !AVENKIN_PHONE_ONLY
                InfoStatusRow(
                    title: "Glasses Analytics",
                    status: MetaTelemetryBlock.disclosureState.summary,
                    info: "Avenkin has no analytics or crash-reporting service of its own and no account, so the app never sends us usage data or crash reports. If Avenkin closes unexpectedly, the phone keeps a short technical note of where. It is sent only in a report you choose to send. Apple can, in TestFlight builds or if you turn on Share with App Developers in iOS. The glasses SDK does collect its own — connection sessions, camera streams, permission checks, crashes — and uploads them to Meta. This app opts out and additionally blocks those uploads from leaving your phone; there is nothing to turn on. This row says Off when nothing has ever had to be stopped, and Blocked if an upload was attempted anyway — the self-test in Advanced & Support shows how many. Pairing still contacts Meta once to verify the app is allowed to talk to your glasses, which is what makes the connection work and carries no usage data."
                )
                #endif
            } header: {
                Text("Privacy")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    #if AVENKIN_PHONE_ONLY
                    Text("Bystander Face Blur runs entirely on-device: faces are found and blurred on your phone, and the blurred picture is what an AI provider receives. Share Health Data with AI (under Everyday) is off by default: Apple Health numbers are sent to your AI provider only when you turn it on. Cloud dictation is off by default: only when you choose Deepgram, OpenAI or ElevenLabs as the recognizer does the audio of each question go to that vendor. A seat-checked organisation licence checks this phone's seat with Avenkin's licence service about once a day, sending only the enrolment id, a key made for this phone, the app build, the profile id, the versions of your organisation's vaults on this phone and the version of your organisation's settings it has applied; never a name, device model or location. A phone your organisation manages through device management (MDM) tells that MDM which version of your organisation's settings it has, whether it is enrolled, and the app build; this goes only to your organisation's own MDM, never to Avenkin. Learnings you file are sent to your company's administrator for review when your company's vaults come from Avenkin's portal: Avenkin's licence service carries them with this phone's seat, with the job number, the machine and your name as your team sees it; never a photo, a reading, a customer or a site. A supplier's in-store code you scan fetches the supplier's stock-list card from Avenkin's licence service by the code alone, sending nothing about you or this phone, about once a day while the supplier is on this phone; the service keeps only an anonymous count of fetches per card each day. Sending a job to an expert sends its details, and the photos you pick with faces blurred, only to the expert you choose, by your own Messages, Mail or share sheet. An invitation asking an expert for their card carries only your organisation's name, yours and where to reply. A job sent to you as an expert stays on this phone only, for the days its organisation set, and never reaches the assistant or its memory; your time reply goes only when you share it. Avenkin has no analytics or crash reporting of its own (Apple may share crash reports with us from TestFlight, or if you allow it in iOS). If Avenkin closes unexpectedly, the phone keeps a short technical note of where. It is sent only in a report you choose to send.")
                    #else
                    Text("Bystander Face Blur runs entirely on-device: faces are found and blurred on your phone, and the blurred frame is what an AI provider, recording, broadcast or expert call receives. Share Health Data with AI (under Everyday) is off by default: Apple Health numbers are sent to your AI provider only when you turn it on. Cloud dictation is off by default: only when you choose Deepgram, OpenAI or ElevenLabs as the recognizer does the audio of each question go to that vendor. A seat-checked organisation licence checks this phone's seat with Avenkin's licence service about once a day, sending only the enrolment id, a key made for this phone, the app build, the profile id, the versions of your organisation's vaults on this phone and the version of your organisation's settings it has applied; never a name, device model or location. A phone your organisation manages through device management (MDM) tells that MDM which version of your organisation's settings it has, whether it is enrolled, and the app build; this goes only to your organisation's own MDM, never to Avenkin. Learnings you file are sent to your company's administrator for review when your company's vaults come from Avenkin's portal: Avenkin's licence service carries them with this phone's seat, with the job number, the machine and your name as your team sees it; never a photo, a reading, a customer or a site. A supplier's in-store code you scan fetches the supplier's stock-list card from Avenkin's licence service by the code alone, sending nothing about you or this phone, about once a day while the supplier is on this phone; the service keeps only an anonymous count of fetches per card each day. Sending a job to an expert sends its details, and the photos you pick with faces blurred, only to the expert you choose, by your own Messages, Mail or share sheet. An invitation asking an expert for their card carries only your organisation's name, yours and where to reply. A job sent to you as an expert stays on this phone only, for the days its organisation set, and never reaches the assistant or its memory; your time reply goes only when you share it. Avenkin has no analytics or crash reporting of its own (Apple may share crash reports with us from TestFlight, or if you allow it in iOS), and the glasses SDK's own analytics are opted out and blocked on this phone. If Avenkin closes unexpectedly, the phone keeps a short technical note of where. It is sent only in a report you choose to send.")
                    #endif
                    // Plan QB: only a build that offers the sign-in can send any of this.
                    if CompanySignInService.shared.isAvailable {
                        Text("The exception: if you joined your organisation by signing in with your work account, this phone's seat checks also send Avenkin's licence service your name, work email address and Microsoft ids, so your organisation can see who holds each phone.")
                    }
                    // Plan OB: only a build that has the feature can send any of this.
                    if ExperimentalFeaturePolicy.isIncluded(.ownAgents) {
                        Text("Connect your own agents (in Automation & Agents) sends nothing to Avenkin's relay at connector.avenkin.com until you add an agent. Then this phone sends the relay an id, a key and a token made for that agent, proof of your subscription (the App Store's signed record of it, or your team's licence code, which names your organisation), the tools the agent may use, whether it may hear why you can't be reached, and a one-time code and a secret that sign the agent in. When it checks for messages it also sends one fixed word if you can't be reached, and which messages were finished with and how each went; the proof is sent again about once a week. When you send an agent a picture, faces in it are blurred and it goes sealed, with what you said about it. The relay keeps the last one for up to a day and opens it only while that agent is asking to see it. It never sends any other photo, your conversations, recordings, location or your name for the agent. A picture you send to a computer you paired is blurred the same way and goes straight to it over your own network, never through Avenkin. While notifications from that computer are on, this phone also gives Avenkin's service at push.avenkin.com the token Apple made for its notifications and a key for each computer. Your computer tells the service that something is waiting, with no words, and Apple shows the notification. The service forgets the token when you turn notifications off or remove the computer, or 90 days after it was last used. The relay sees an agent's message for the length of one request, then stores it sealed so that only this phone can open it.")
                    } else {
                        // Your computer is in every build. The sentence above covers it where the relay is too.
                        Text("A picture you send to a computer you paired (in Automation & Agents) has faces in it blurred and goes straight to that computer over your own network, never through Avenkin. While notifications from that computer are on, this phone also gives Avenkin's service at push.avenkin.com the token Apple made for its notifications and a key for each computer. Your computer tells the service that something is waiting, with no words, and Apple shows the notification. The service forgets the token when you turn notifications off or remove the computer, or 90 days after it was last used.")
                    }
                    // Plan MB P4: CrashScreenMarker puts these names in Apple's own crash logs.
                    Text("Crash reports Apple shares with us can name the app screens that were open, never what was on them.")
                }
            }

            Section {
                Toggle(isOn: Binding(
                    get: { conversationEncryptionEnabled },
                    set: { newValue in
                        guard !isTogglingEncryption else { return }
                        isTogglingEncryption = true
                        Task {
                            if newValue {
                                let success = await appState.conversationStore.enableEncryption()
                                await MainActor.run { conversationEncryptionEnabled = success }
                            } else {
                                let success = await appState.conversationStore.disableEncryption()
                                await MainActor.run { conversationEncryptionEnabled = !success }
                            }
                            await MainActor.run { isTogglingEncryption = false }
                        }
                    }
                )) {
                    HStack(spacing: 6) {
                        Text("Encrypt Conversations")
                        Button { showEncryptionInfo = true } label: {
                            Image(systemName: "info.circle")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        // Unlabelled, this read as "info circle" — the same three words on every
                        // one of these rows, which tells the user nothing about which explanation
                        // they are about to open.
                        .accessibilityLabel("About encrypting conversations")
                        if isTogglingEncryption {
                            Spacer()
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                    }
                }
                .disabled(isTogglingEncryption)
            } header: {
                Text("Security")
            } footer: {
                Text("Locks saved conversation transcripts behind Face ID / passcode. The key lives in the Secure Enclave and never leaves your device.")
            }
            .alert("Encrypt Conversations", isPresented: $showEncryptionInfo) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Encrypts all saved conversation transcripts using ChaCha20-Poly1305 authenticated encryption. The encryption key is stored in the Secure Enclave via Keychain and requires Face ID, Touch ID, or your device passcode to unlock. Conversations are automatically locked when the app moves to the background.")
            }

            Section {
                Picker("Keep History For", selection: Binding(
                    get: { historyRetentionDays },
                    set: { newValue in
                        historyRetentionDays = newValue
                        Config.historyRetentionDays = newValue
                    }
                )) {
                    Text("Forever").tag(0)
                    Text("30 Days").tag(30)
                    Text("90 Days").tag(90)
                    Text("6 Months").tag(180)
                    Text("1 Year").tag(365)
                }
            } header: {
                Text("History")
            } footer: {
                Text("Applies to saved conversations and the things you asked to be remembered. Kept forever unless you choose otherwise — this is your own record, and the app will not decide to delete it for you. Anything older than the period you pick is deleted for real, not hidden, next time the app opens or comes back to the foreground. Memories you gave an expiry to are removed when that expiry passes, whatever this is set to.")
            }
        }
        .ogFormStyle()
        .navigationTitle("Hardware & Privacy")
    }
}

// MARK: - Glasses Sub-View

#if !AVENKIN_PHONE_ONLY
/// Devices & Privacy › Glasses (Plan HA C3): the settings that belong to the glasses themselves —
/// where the wake word waits, how replies play, sleep, and the glasses-side updates. Reachable
/// whether or not the glasses are attached, and open on an organisation's locked phone, where a
/// technician still has to get the glasses working.
struct GlassesSettingsView: View {
    @ObservedObject var appState: AppState
    @State private var glassesUpdateError: String?
    // Plan HX P3 — the wearer's "Allow camera access in Meta AI" is in flight. How it ended is
    // the service's published permission status, which the launch check writes too.
    @State private var isRequestingCameraAccess = false
    // Plan GU — where the wake word waits, and how replies play.
    @State private var wakeListenMic = Config.wakeListenMic
    @State private var replyAudioMode = Config.replyAudioMode
    @State private var replySwitchTimeLimit = Config.replySwitchTimeLimit
    @ObservedObject private var adminGate = AdminGate.shared
    @AppStorage("glassesDisplayEnabled") private var glassesDisplayEnabled = false
    @AppStorage("displayGlassesSeen") private var displayGlassesSeen = false
    @AppStorage("displayOfferAnswered") private var displayOfferAnswered = false
    /// Nil until chosen by hand, so camera-only glasses aren't shown with a display.
    @AppStorage("displayBackend") private var displayBackendRaw: String?
    @AppStorage("displayDeclined") private var displayDeclined = false
    @AppStorage("simpleModeEnabled") private var simpleModeEnabled = false
    /// Plan OC: which glasses this person has, on its own key (`Config.cameraBackend`).
    @AppStorage("cameraBackend") private var cameraBackendRaw = CameraBackendChoice.metaRayBan.rawValue
    /// Plan MF P0: the pair picked as voice-only glasses (`Config.voiceOnlyGlassesName`).
    @AppStorage("voiceOnlyGlassesName") private var voiceOnlyGlassesName: String?
    @ObservedObject private var bluetoothAudio = BluetoothAudioPortMonitor.shared

    private var family: GlassesFamily {
        GlassesFamily(CameraBackendChoice(rawValue: cameraBackendRaw) ?? .metaRayBan)
    }

    /// The family choice can be changed: drawn read-only where an organisation draws the glasses
    /// area read-only.
    private var familyChoiceEditable: Bool {
        let area = adminGate.presentation(.area(.glasses))
        return GlassesFamilyGate.choiceEditable(glassesSupported: GlassesSupportPolicy.isSupported,
                                                glassesAreaShown: area.isShown,
                                                glassesAreaEditable: area.isEditable)
    }

    /// Display & HUD is among the hub's visible categories: not in Simple Mode, not where a
    /// lockdown locks it.
    private var displayCategoryVisible: Bool {
        SettingsHub.visibleCategories(simpleMode: simpleModeEnabled, in: adminGate.settingsContext, on: .current)
            .contains { $0.id == .display }
    }

    private var displayedDisplayBackendName: String {
        GlassesDisplayChoice.shown(stored: displayBackendRaw.flatMap(DisplayBackendChoice.init(rawValue:)),
                                   declined: displayDeclined, displaySeen: displayGlassesSeen,
                                   displayEnabled: glassesDisplayEnabled,
                                   defaultRokid: family == .rokid && RokidSession.included,
                                   defaultEven: family == .even).displayName
    }

    /// Whether this page carries the link to Display & HUD: only for someone with display glasses,
    /// connected or not, and only where the category itself is visible (`DisplaySettingsPlacement`).
    private var showsDisplaySettings: Bool {
        let context = adminGate.settingsContext
        return DisplaySettingsPlacement.showsOnGlassesPage(
            categoryVisible: displayCategoryVisible,
            evidence: .init(
                displayGlassesSeen: displayGlassesSeen || appState.glassesDisplay.hasDisplayCapability,
                displayEnabled: glassesDisplayEnabled,
                displayOfferAnswered: displayOfferAnswered,
                evenBackendChosen: family == .even || displayBackendRaw == DisplayBackendChoice.evenG2.rawValue,
                rokidBackendChosen: RokidSession.included && (family == .rokid || displayBackendRaw == DisplayBackendChoice.rokidRV101.rawValue),
                organisationOpensDisplay: DisplaySettingsPlacement.organisationOpensDisplay(context.lockdown)))
    }

    /// Deep-link to the glasses-side DAT app update flow. Failure is reported rather than
    /// swallowed: the whole point is that the user could not find this screen on their own, so a
    /// button that silently does nothing is worse than the copy it replaced. Both presses are
    /// logged (`GlassesUpdateScreen`), so a support report says whether the wearer reached Meta's
    /// screen.
    @MainActor
    private func openGlassesAppUpdate() async {
        glassesUpdateError = nil
        GlassesUpdateScreen.logPress(.glassesApp)
        guard WearablesBootstrap.ensureConfigured() else {
            GlassesUpdateScreen.logOutcome(.glassesApp, .sdkUnavailable)
            glassesUpdateError = String(localized: "Meta SDK unavailable — connect the glasses first.")
            return
        }
        do {
            try await Wearables.shared.openDATGlassesAppUpdate()
            GlassesUpdateScreen.logOutcome(.glassesApp, .opened)
        } catch {
            GlassesUpdateScreen.logOutcome(.glassesApp, .failed(SafeErrorSummary(error)))
            glassesUpdateError = String(localized: "Couldn't open the update screen: \(error.localizedDescription)")
        }
    }

    @MainActor
    private func openGlassesFirmwareUpdate() async {
        glassesUpdateError = nil
        GlassesUpdateScreen.logPress(.firmware)
        guard WearablesBootstrap.ensureConfigured() else {
            GlassesUpdateScreen.logOutcome(.firmware, .sdkUnavailable)
            glassesUpdateError = String(localized: "Meta SDK unavailable — connect the glasses first.")
            return
        }
        do {
            try await Wearables.shared.openFirmwareUpdate()
            GlassesUpdateScreen.logOutcome(.firmware, .opened)
        } catch {
            GlassesUpdateScreen.logOutcome(.firmware, .failed(SafeErrorSummary(error)))
            glassesUpdateError = String(localized: "Couldn't open the firmware screen: \(error.localizedDescription)")
        }
    }

    /// What shows above the settings while the glasses are not connected: the row to press, if
    /// there is one, and why they are not connected (Plan HX P3).
    private var connectRow: GlassesConnectRow? {
        // Meta's row, for Meta's glasses only: with another family chosen it would offer Meta AI
        // to someone whose glasses have nothing to do with it (Plan OC).
        guard family == .meta else { return nil }
        return GlassesConnectRow(appState.glassesReachability)
    }

    /// Why the last glasses connect gave up, while that is still the reason (the glasses' reading
    /// moving on clears it, and so does trying again). Only the error class
    /// `connectGlasses()` sets: any other error belongs to whatever raised it.
    private var glassesConnectFailure: String? {
        appState.errorMessageIsGlassesConnection ? appState.errorMessage : nil
    }

    /// The row's connect, and where it ended said aloud: the row changes, or goes away, while a
    /// VoiceOver user's focus is still on the button.
    @MainActor
    private func connectGlasses() async {
        await appState.connectGlasses()
        if let failure = glassesConnectFailure {
            SessionAnnouncer.say(failure)
        } else {
            SessionAnnouncer.say(GlassesConnectRow.announcement(after: appState.glassesService.reachability))
        }
    }

    /// Check the Meta camera permission and ask for it once when it is not granted — as the
    /// wearer's own action, which launch never takes. Asking leaves for Meta AI, so where things
    /// stand afterwards is also said: the row changes while a VoiceOver user's focus is still on
    /// the button.
    @MainActor
    private func requestCameraAccess() async {
        guard !isRequestingCameraAccess else { return }
        isRequestingCameraAccess = true
        defer { isRequestingCameraAccess = false }
        await appState.requestGlassesCameraAccess()
        SessionAnnouncer.say(GlassesConnectRow.announcement(after: appState.glassesService.reachability))
    }

    /// Glasses in view as a Bluetooth headset (Plan MF P0).
    private var audioGlasses: AudioGlassesPresence {
        .resolve(ports: bluetoothAudio.ports,
                 chosenName: family == .voiceOnly ? voiceOnlyGlassesName : nil,
                 metaLinkConnected: appState.glassesPhase.isConnected)
    }

    /// The picked pair's name as a Bluetooth headset, for the families that have one.
    private var chosenAudioName: String? {
        family == .voiceOnly ? voiceOnlyGlassesName : family == .eyevue ? Config.eyevueGlassesName : nil
    }

    /// Plan CQ P0: what class of device is connected, resolved from the three things that
    /// actually determine it. Re-read on each render — this view is cheap and the answer
    /// changes when glasses connect or drop.
    private var connectedTier: GlassesTier? {
        GlassesTierPolicy.resolve(
            cameraCapabilities: appState.cameraService.activeCapabilities,
            displayBackendActive: appState.glassesDisplay.isDisplayActive,
            // Asked without Meta's link: a Meta pair whose camera isn't ready is still heard.
            audioGlasses: .resolve(ports: bluetoothAudio.ports,
                                   chosenName: chosenAudioName,
                                   metaLinkConnected: false)
        )
    }

    /// What the chosen "Reply audio" means, in the wearer's terms.
    private var replyAudioFootnote: String {
        switch replyAudioMode {
        case .callQuality:
            return String(localized: "Replies play over the glasses' call link, so you can always interrupt by speaking or saying stop.")
        case .fullQuality:
            return String(localized: "Replies play in full quality. To interrupt one, speak towards your iPhone — the glasses' mic is off while it plays. Each follow-up waits a moment longer while the glasses switch back.")
        case .automatic:
            return String(localized: "Full quality when your glasses switch fast enough, measured on these glasses; otherwise call quality. Until the switch has been measured, replies use call quality.")
        }
    }

    var body: some View {
        Form {
            // Plan OC: which glasses, first, then that family's own section.
            GlassesFamilyChoiceSection(appState: appState, editable: familyChoiceEditable)
            if family == .heyCyan {
                HeyCyanGlassesSection(appState: appState)
            }
            if family == .eyevue {
                EyevueGlassesSection(appState: appState, bluetoothAudio: bluetoothAudio)
            }
            if family == .rokid {
                RokidGlassesSection()
            }
            if family == .even {
                EvenGlassesSection(appState: appState)
            }
            if family == .voiceOnly {
                VoiceOnlyGlassesSection(bluetoothAudio: bluetoothAudio, presence: audioGlasses)
            }

            // The only way back while the glasses are not connected: the session card's pill no
            // longer starts a connect, so without this row there is nowhere to ask. What it is,
            // and the line under it that says why the glasses are not connected, is
            // `GlassesConnectRow`'s call (Plan HX P3).
            if let row = connectRow {
                Section {
                    switch row.action {
                    case .connect?:
                        // Removed from Meta AI, or never added past onboarding: ask for
                        // registration, and then for camera access.
                        Button {
                            Task { await connectGlasses() }
                        } label: {
                            HStack {
                                Label("Connect to Meta AI", systemImage: "link")
                                Spacer()
                                if appState.isConnectingGlasses { ProgressView() }
                            }
                        }
                        .disabled(appState.isConnectingGlasses)
                    case .allowCameraAccess?:
                        // Registered, nothing listed. The SDK lists a device only once a
                        // permission is granted in Meta AI; this asks, and the footer keeps the
                        // answer.
                        Button {
                            Task { await requestCameraAccess() }
                        } label: {
                            HStack {
                                Label("Allow camera access in Meta AI", systemImage: "camera")
                                Spacer()
                                if isRequestingCameraAccess { ProgressView() }
                            }
                        }
                        .disabled(isRequestingCameraAccess || appState.isConnectingGlasses)
                    case nil:
                        // Nothing to press from here: the glasses are waited for, and the row
                        // says which wait it is.
                        Label {
                            Text(row.title ?? "")
                        } icon: {
                            Image(systemName: "eyeglasses")
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    GlassesConnectFooter(glasses: appState.glassesService,
                                         connecting: appState.isConnectingGlasses,
                                         failure: glassesConnectFailure,
                                         footer: row.footer)
                }
            }

            // The in-lens display: near the top, where a wearer with new display glasses looks
            // first. The link to its settings is for someone with display glasses, through the
            // category's own lock wrapper; which glasses draw the lens is chosen here by anyone, since
            // EVEN G2 glasses are nothing but a display and are only recognised once chosen.
            if DisplaySettingsPlacement.showsBackendChoiceOnGlassesPage(categoryVisible: displayCategoryVisible) {
                Section {
                    if showsDisplaySettings {
                        NavigationLink {
                            SettingsCategoryScreen(appState: appState, id: .display)
                        } label: {
                            HStack {
                                SettingsLinkLabel(.display)
                                Spacer()
                                Text(glassesDisplayEnabled ? String(localized: "On") : String(localized: "Off"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    NavigationLink {
                        EvenDisplaySettingsView(appState: appState)
                    } label: {
                        HStack {
                            Label("Display Backend", systemImage: "display")
                            Spacer()
                            Text(displayedDisplayBackendName)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // Plan CQ P0: "which glasses work with OpenGlasses?" stopped being a product name.
            // Any glasses that pair as a Bluetooth headset already run the whole voice loop, so
            // say what the connected pair CAN do rather than letting the user find the limits
            // one failed feature at a time.
            Section {
                // Plan GU: first in the glasses section, so it can be flipped per situation —
                // phone in a bag → the glasses.
                Picker("Listen for the wake word on", selection: $wakeListenMic) {
                    ForEach(WakeListenMic.allCases) { mic in
                        Text(mic.label).tag(mic)
                    }
                }
                .onChange(of: wakeListenMic) { _, newValue in
                    Config.setWakeListenMic(newValue)
                    appState.restartWakeWordIfIdle()
                }
                Text("iPhone keeps music and podcasts on your glasses in full quality and saves their battery. Choose Same as Microphone if your phone is usually in a bag.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                NavigationLink {
                    ListenOnConnectView()
                } label: {
                    Text("Listening When Glasses Connect")
                }
                Picker("Reply audio", selection: $replyAudioMode) {
                    ForEach(ReplyAudioMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .onChange(of: replyAudioMode) { _, newValue in
                    Config.setReplyAudioMode(newValue)
                }
                if replyAudioMode == .automatic {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Switch time limit")
                            Spacer()
                            Text(String(format: "%.1f s", replySwitchTimeLimit))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $replySwitchTimeLimit,
                               in: ReplyRoutePolicy.thresholdRange, step: 0.1)
                            .accessibilityLabel("Switch time limit")
                            .accessibilityValue(String(format: "%.1f seconds", replySwitchTimeLimit))
                            .onChange(of: replySwitchTimeLimit) { _, newValue in
                                Config.setReplySwitchTimeLimit(newValue)
                            }
                    }
                }
                Text(replyAudioFootnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let tier = connectedTier {
                    LabeledContent("Device class", value: tier.label)
                    Text(tier.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent(
                        "Camera",
                        value: CameraFeatureGate.summary(given: appState.cameraService.capabilities)
                    )
                    let blocked = CameraFeatureGate.unavailableFeatures(
                        given: appState.cameraService.activeCapabilities ?? .unavailable
                    )
                    if !blocked.isEmpty {
                        Text("Unavailable on these glasses: \(blocked.map(\.displayName).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No glasses detected. Pair them in iOS Settings — any glasses that connect as a Bluetooth headset can run the voice features.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Device-traced 2026-08-23: streaming was refused with
                // `datAppOnTheGlassesUpdateRequired`, and our copy said "install the pending
                // update" — but Meta AI's update screen showed none, because the glasses-side DAT
                // app is not the same artefact as the firmware or the phone app. The SDK has
                // deep links straight to both flows; we were telling people to go looking instead
                // of taking them there.
                InfoToggle(
                    title: "Sleep When Quiet, Even While Worn",
                    isOn: Binding(
                        get: { Config.sleepWhenQuietWhileWorn },
                        set: { Config.sleepWhenQuietWhileWorn = $0 }
                    ),
                    info: "Only while the wake word listens on the glasses' own mic (Listen for the wake word on: Same as Microphone, with Glasses Mic) — that is what keeps their mic open. Listening on the iPhone holds nothing open on the glasses, so they never sleep and the wake word keeps listening on the phone when you take them off. Glasses you take off sleep after 30 seconds and wake when you put them back on. Glasses you're wearing stay awake however quiet it gets, unless this is on: then they also sleep after \(Config.autoSleepMinutes) minutes of silence, and wake when you take them off and put them on again, or tap to talk. Glasses that can't tell whether they're worn always sleep after that much silence. With push-to-talk, or listening off, nothing is held open and the glasses never sleep."
                )
                // Meta's own update screens, for Meta's glasses. HeyCyan and EYEVUE glasses are
                // updated in their own apps.
                if family == .meta {
                    Button("Update Glasses App") { Task { await openGlassesAppUpdate() } }
                    Button("Update Glasses Firmware") { Task { await openGlassesFirmwareUpdate() } }
                }
                if let glassesUpdateError {
                    Text(glassesUpdateError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Connected Glasses")
            } footer: {
                if family == .meta {
                    Text("The glasses run their own companion app for developer access, updated separately from the firmware and from the Meta AI app on your phone. If streaming is refused as needing an update, this is usually the one to open.")
                }
            }

            // Instant Replay rides the glasses camera's stream, so its switch lives here too.
            InstantReplaySettingsSection(replay: appState.instantReplay)
            // Unfinished glasses features, ours and Meta's, in a build that has them (Plans OI, JV).
            ExperimentalSection(appState: appState, area: .glasses)
        }
        .ogFormStyle()
        .navigationTitle("Glasses")
        // Opening this screen is when the line above is read, so the permission it is built on
        // is read again: it may have been allowed or taken back in Meta AI since launch. A read
        // only. It never leaves the app, and it does nothing unless the app is registered.
        // Not with another family chosen: Meta's permission is nothing to it (Plan OC).
        .task {
            guard GlassesFamilyGate.metaLinkRuns(family: family, glassesSupported: GlassesSupportPolicy.isSupported)
            else { return }
            await appState.glassesService.checkCameraPermission()
        }
    }
}
#endif

// MARK: - Info Status Row

/// A read-only counterpart to ``InfoToggle``: states a privacy fact and explains it, with
/// nothing for the user to switch. For guarantees that are compiled in rather than configured —
/// presenting one as a toggle would imply an "on" state the app does not offer.
struct InfoStatusRow: View {
    /// Title and info are written at the call site, so they are
    /// `LocalizedStringKey`s and reach the string catalog; the status is a
    /// runtime summary and stays a `String`.
    let title: LocalizedStringKey
    let status: String
    let info: LocalizedStringKey

    @State private var showInfo = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Button {
                showInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("About \(Text(title))"))
            Spacer()
            Text(status)
                .foregroundStyle(.secondary)
        }
        .alert(title, isPresented: $showInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(info)
        }
    }
}

// MARK: - Info Toggle

/// A toggle with an info button that shows an explanation popover.
///
/// Title and info written at a call site are `LocalizedStringKey`s, so they reach the string
/// catalog; a runtime `String` (a trigger's display name, say) takes the disfavored generic form
/// and is shown as given.
struct InfoToggle: View {
    private let title: Text
    @Binding var isOn: Bool
    private let info: Text

    @State private var showInfo = false

    init(title: LocalizedStringKey, isOn: Binding<Bool>, info: LocalizedStringKey) {
        self.title = Text(title)
        self._isOn = isOn
        self.info = Text(info)
    }

    /// Disfavored so a string literal still picks the `LocalizedStringKey` form.
    @_disfavoredOverload
    init<Title: StringProtocol, Info: StringProtocol>(title: Title, isOn: Binding<Bool>, info: Info) {
        self.title = Text(title)
        self._isOn = isOn
        self.info = Text(info)
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 6) {
                title
                Button {
                    showInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("About \(title)"))
            }
        }
        .alert(title, isPresented: $showInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            info
        }
    }
}

#if !AVENKIN_PHONE_ONLY
/// The footer under the glasses connect row, with the connect's progress above it
/// (`GlassesConnectRow.progress`): the step while it runs, and why it gave up once it has. Its own
/// view so it can observe the glasses service, whose status line `AppState` does not republish.
private struct GlassesConnectFooter: View {
    @ObservedObject var glasses: GlassesConnectionService
    let connecting: Bool
    let failure: String?
    let footer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress = GlassesConnectRow.progress(connecting: connecting,
                                                         connectionStatus: glasses.connectionStatus,
                                                         failure: failure) {
                Text(progress.text)
                    .fontWeight(.semibold)
                    .foregroundStyle(progressColor(progress))
            }
            Text(footer)
        }
    }

    private func progressColor(_ progress: GlassesConnectRow.Progress) -> Color {
        switch progress {
        case .step: return .primary
        case .gaveUp: return OGTheme.warnLabel
        }
    }
}
#endif
