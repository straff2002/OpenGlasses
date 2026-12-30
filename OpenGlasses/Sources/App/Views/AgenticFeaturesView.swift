import SwiftUI

/// Automation & Agents (Plan PL): settings, in the order they are used. What changes often is at the
/// top, and what is set up once is lower down. One suggestion of what to try next sits above them
/// (`AutomationGuide`), and `AutomationRowsPolicy` says how a row that needs the switch is drawn.
///
/// The type keeps the name it had when the page was a list behind one switch.
struct AgenticFeaturesView: View {
    @ObservedObject var agentDocs: AgentDocumentStore
    @ObservedObject var localLLM: LocalLLMService
    @EnvironmentObject var appState: AppState
    /// Plan HA C4: Agent Mode pinned by the organisation is not shown to the technician.
    @ObservedObject private var adminGate = AdminGate.shared
    @AppStorage("digestEnabled") private var digestEnabled = true
    @AppStorage(AutomationGuide.passedKey) private var guidePassed = 0
    @State private var enabled = Config.agentModeEnabled
    @State private var visionAttachment = Config.agentVisionAttachmentEnabled
    @State private var editingDocument: AgentDocumentStore.DocumentType?
    @State private var tasks: [AgentScheduler.ScheduledTask] = AgentScheduler.savedTasks()
    @State private var exportShare: ShareItem?
    /// The staged archive currently on disk. Held so a screen the wearer leaves without sharing
    /// does not strand the single most concentrated copy of their data.
    @State private var exportLease: StagedExportLease?
    /// What the guide suggests. Read when the page appears and when the wearer answers it, never
    /// while a screen it opened is in front: a row leaving the list then would close that screen.
    @State private var suggestion: AutomationGuide.Stage?

    private var rows: AutomationRowsPolicy {
        AutomationRowsPolicy(switchOn: enabled,
                             switchShown: adminGate.presentation(.key(.agentModeEnabled)).isShown)
    }

    private func guide(passed: Int, switchOn: Bool) -> AutomationGuide {
        AutomationGuide(passed: passed, switchOn: switchOn,
                        switchShown: rows.needingSwitch != .hidden,
                        switchLocked: PolicyEnvelope.isLocked(.agentModeEnabled),
                        computerPaired: !appState.agentRelayWiring.computers.computers.isEmpty,
                        computersPermitted: !Config.hipaaMode)
    }

    var body: some View {
        List {
            guideSection
            if rows.needingSwitch != .hidden {
                theSwitch
            }
            runsForYou
            if rows.needingSwitch != .hidden {
                howItBehaves
            }
            connected
            toolsAndSkills
            if rows.needingSwitch != .hidden {
                ExperimentalSection(appState: appState, area: .agentMode)
                agentNotes
                agentData
            }
        }
        .navigationTitle("Automation & Agents")
        .ogFormStyle()
        .onAppear { suggestion = guide(passed: guidePassed, switchOn: enabled).next }
        .onChange(of: enabled) { _, on in suggestion = guide(passed: guidePassed, switchOn: on).next }
        .sheet(item: $editingDocument) { type in
            AgentDocumentEditorView(type: type, store: agentDocs)
        }
        .sheet(item: $exportShare) { item in
            ShareSheet(items: item.items, onComplete: item.onComplete)
        }
        .onDisappear { releaseOutstandingExport() }
    }

    // MARK: - The guide

    /// One thing to try next, while there is one, and the way to the whole path.
    private var guideSection: some View {
        Section {
            if let suggestion {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Try this next")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(Self.title(of: suggestion))
                        .font(.headline)
                    Text(Self.words(for: suggestion))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                suggestedAction(suggestion)
                Button("Not now") {
                    let passed = guide(passed: guidePassed, switchOn: enabled).passing(suggestion)
                    guidePassed = passed
                    self.suggestion = guide(passed: passed, switchOn: enabled).next
                }
            }
            NavigationLink {
                AutomationPathView(appState: appState, switchOn: enabled,
                                   switchShown: rows.needingSwitch != .hidden)
            } label: {
                SettingsLinkLabel(title: String(localized: "The whole path"),
                                  subtitle: String(localized: "What Automation & Agents can do, from the simplest up."),
                                  icon: "stairs")
            }
        }
    }

    @ViewBuilder
    private func suggestedAction(_ stage: AutomationGuide.Stage) -> some View {
        switch stage {
        case .hearWhatNeedsYou:
            NavigationLink {
                AutomationChecksView()
            } label: {
                Text("Set up a daily check")
            }
        case .workOnItsOwn:
            Button("Turn it on") { enabled = true }
        case .yourComputer:
            NavigationLink {
                yourComputerScreen
            } label: {
                Text("Pair your computer")
            }
        }
    }

    private static func title(of stage: AutomationGuide.Stage) -> String {
        switch stage {
        case .hearWhatNeedsYou: return String(localized: "Start with a daily check")
        case .workOnItsOwn: return String(localized: "Let Avenkin work on its own")
        case .yourComputer: return String(localized: "Pair your computer")
        }
    }

    private static func words(for stage: AutomationGuide.Stage) -> String {
        switch stage {
        case .hearWhatNeedsYou:
            return String(localized: "A daily look at your unread email and messages. Nothing to switch on.")
        case .workOnItsOwn:
            return String(localized: "Tasks on a schedule and jobs of more than one step. Risky actions still wait for your yes.")
        case .yourComputer:
            return String(localized: "Scan a code from Avenkin Desk, then send it a picture or ask Claude Code on it by voice.")
        }
    }

    // MARK: - The sections

    /// Rows that need the switch: dimmed with it off, and left out where an organisation hid it.
    /// A row that never needed the switch is never drawn through this.
    @ViewBuilder
    private func needingSwitch<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if rows.needingSwitch != .hidden {
            Group { content() }
                .disabled(rows.needingSwitch != .open)
        }
    }

    /// The only words under a section: why some of its rows cannot be used yet.
    @ViewBuilder
    private var whyDimmed: some View {
        if rows.needingSwitch == .dimmed {
            Text("Dimmed rows need Let Avenkin work on its own.")
        }
    }

    private var theSwitch: some View {
        Section {
            InfoToggle(
                title: "Let Avenkin work on its own",
                isOn: $enabled,
                info: "The assistant can take several steps, and decide between them, without waiting for you each time. It can run tasks on a schedule, check in on your goals, hand jobs to coding agents and your computer, and use your own agent server and tool servers. Risky actions still wait for your yes. Off by default."
            )
            .disabled(PolicyEnvelope.isLocked(.agentModeEnabled))
            .onChange(of: enabled) { _, on in
                Config.setAgentModeEnabled(on)
                if on {
                    appState.agentScheduler.start()
                } else {
                    appState.agentScheduler.stop()
                }
            }
            ManagedSettingNote(key: .agentModeEnabled)
        }
    }

    /// What you add to, turn on and off, and look at most.
    private var runsForYou: some View {
        Section {
            needingSwitch {
                scheduledTasksLink
            }
            // Read Notifications Aloud goes here, with the checks.
            emailChecksLink
            digestLink
            describeScreenshotsLink
        } header: {
            Text("Runs for you")
        } footer: {
            whyDimmed
        }
    }

    private var howItBehaves: some View {
        Section {
            needingSwitch {
                mustAskFirstLink
                quickQuestionsLink
                sendPictureToggle
            }
        } header: {
            Text("How it behaves")
        } footer: {
            whyDimmed
        }
    }

    /// Set up once. Your own agent server and tool servers never needed the switch.
    private var connected: some View {
        Section {
            needingSwitch {
                yourComputerLink
                codingAgentsLink
            }
            agentServerLink
            toolServersLink
            needingSwitch {
                otherAppsLink
            }
        } header: {
            Text("Connected")
        } footer: {
            whyDimmed
        }
    }

    private var toolsAndSkills: some View {
        Section {
            toolsYouMadeLink
            needingSwitch {
                suggestedSkillsLink
                // Shortcuts the assistant can use. In the builds and for the people the unfinished
                // features are for (`ShortcutEntryTool.isInBuild`), in a place of its own.
                ExperimentalOnly {
                    ShortcutCatalogueLink()
                }
            }
        } header: {
            Text("Tools and skills")
        } footer: {
            whyDimmed
        }
    }

    // MARK: - Rows that never needed the switch

    private var emailChecksLink: some View {
        NavigationLink {
            AutomationChecksView()
        } label: {
            SettingsLinkLabel(title: AutomationChecksView.screenTitle,
                              subtitle: String(localized: "A daily look at what's unread. You hear only about what needs you."),
                              icon: "envelope.badge")
        }
    }

    private var digestLink: some View {
        NavigationLink {
            DigestSettingsView()
                .environmentObject(appState)
        } label: {
            HStack {
                SettingsLinkLabel(title: String(localized: "Notification Digest"), subtitle: digestLine,
                                  icon: "list.bullet.rectangle")
                Spacer()
                Text(digestEnabled ? "On" : "Off")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var describeScreenshotsLink: some View {
        NavigationLink {
            DescribeScreenshotsView()
        } label: {
            SettingsLinkLabel(title: DescribeScreenshotsView.screenTitle,
                              subtitle: String(localized: "Take a screenshot in any app and hear what is on the screen."),
                              icon: "camera.viewfinder")
        }
    }

    private var digestLine: String {
        #if AVENKIN_PHONE_ONLY
        return String(localized: "\u{201C}What's new\u{201D} — one ranked glance of pending notifications, spoken.")
        #else
        return String(localized: "\u{201C}What's new\u{201D} — one ranked glance of pending notifications on the HUD or spoken.")
        #endif
    }

    // MARK: - Rows that need the switch

    private var scheduledTasksLink: some View {
        NavigationLink {
            ScheduledTasksView()
                .environmentObject(appState)
        } label: {
            HStack {
                Label("Scheduled Tasks", systemImage: "clock.arrow.2.circlepath")
                Spacer()
                let active = tasks.filter(\.enabled).count
                Text("\(active)/\(tasks.count) active")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Safety supervisor (Plan S): deterministic veto rules before any agent action.
    private var mustAskFirstLink: some View {
        NavigationLink {
            SafetyRulesView()
        } label: {
            SettingsLinkLabel(title: String(localized: "What it must ask first"),
                              subtitle: String(localized: "Risky actions, quiet hours, and being away from home."),
                              icon: "shield.lefthalf.filled")
        }
    }

    private var quickQuestionsLink: some View {
        NavigationLink {
            AgentQuickQuestionsView(localLLM: localLLM)
        } label: {
            SettingsLinkLabel(title: String(localized: "Quick questions and check-ins"),
                              subtitle: String(localized: "The model for short questions, how much it speaks up, and how often it checks."),
                              icon: "text.bubble")
        }
    }

    /// Pairing is the one way in that needs nothing pasted: a code on the computer's screen,
    /// scanned here. So it leads the section.
    private var yourComputerLink: some View {
        NavigationLink {
            yourComputerScreen
        } label: {
            SettingsLinkLabel(title: String(localized: "Your computer"),
                              subtitle: String(localized: "Pair with Avenkin Desk by scanning a code on your computer."),
                              icon: "desktopcomputer")
        }
    }

    private var yourComputerScreen: some View {
        YourComputerView(store: appState.agentRelayWiring.computers,
                         client: appState.agentRelayWiring.computerClient,
                         push: appState.agentRelayWiring.computerPush)
    }

    /// Remote Agent Harness (Plan N): voice-drive a remote coding agent.
    private var codingAgentsLink: some View {
        NavigationLink {
            AgentHarnessSettingsView()
        } label: {
            SettingsLinkLabel(title: String(localized: "Coding agents"),
                              subtitle: String(localized: "OpenClaw, OpenAI Codex, Claude Code, or one of your own."),
                              icon: "terminal")
        }
    }

    /// Plan CN: a separate switch from Agent Mode itself, so camera frames can be withheld while
    /// text tasks still dispatch. It defaults on since Plan EH P1
    /// (`Config.agentVisionAttachmentEnabled`).
    private var sendPictureToggle: some View {
        InfoToggle(
            title: "Send a picture with a task",
            isOn: $visionAttachment,
            info: "On by default. A task you hand to a remote agent can carry one still from the camera, so the agent reads a label, serial plate or form directly instead of working from the assistant's description of it. Pin a frame first to choose exactly what it sees; otherwise the current view is used, and only when your request refers to something visible. The image is blurred for bystander faces if that setting is on, and never sent in HIPAA mode. Custom agent endpoints also need an image field named in their configuration."
        )
        .onChange(of: visionAttachment) { _, on in
            Config.setAgentVisionAttachmentEnabled(on)
        }
    }

    // MARK: - More rows, in the order the sections draw them

    private var agentServerLink: some View {
        NavigationLink {
            GatewaySettingsView(appState: appState)
        } label: {
            HStack {
                SettingsLinkLabel(title: String(localized: "Your own agent server"),
                                  subtitle: String(localized: "Connect to OpenClaw or Hermes Agent and use its tools."),
                                  icon: "server.rack")
                Spacer()
                let count = Config.enabledGateways.count
                if count > 0 {
                    Text("\(count) active")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var toolServersLink: some View {
        NavigationLink {
            MCPServersView()
                .environmentObject(appState)
        } label: {
            SettingsLinkLabel(title: String(localized: "Tool servers it can use"),
                              subtitle: String(localized: "Give the assistant tools from other services (MCP)."),
                              icon: "point.3.connected.trianglepath.dotted")
        }
    }

    /// Not in the phone-only copy, and not shown where the organisation pinned it.
    @ViewBuilder
    private var otherAppsLink: some View {
        #if !AVENKIN_PHONE_ONLY
        if adminGate.presentation(.key(.mcpServerEnabled)).isShown {
            NavigationLink {
                MCPServerSettingsView()
                    .environmentObject(appState)
            } label: {
                HStack {
                    SettingsLinkLabel(title: String(localized: "Let other apps use this phone"),
                                      subtitle: String(localized: "Other assistants on your network can see through the glasses and speak to you."),
                                      icon: "macbook.and.iphone")
                    Spacer()
                    if !LocalServiceExposurePolicy.current.permitsListener(for: .mcpGlasses) {
                        Text("Unavailable").foregroundStyle(.secondary)
                    } else if MCPGlassesServer.shared.isRunning {
                        Text("Running").foregroundStyle(.secondary)
                    }
                }
            }
        }
        #endif
    }

    private var toolsYouMadeLink: some View {
        NavigationLink {
            CustomToolsView()
                .environmentObject(appState)
        } label: {
            SettingsLinkLabel(title: String(localized: "Tools you made"),
                              subtitle: String(localized: "Tools that run a Shortcut or open a link."),
                              icon: "hammer")
        }
    }

    private var suggestedSkillsLink: some View {
        NavigationLink {
            SuggestedSkillsView()
                .environmentObject(appState)
        } label: {
            HStack {
                SettingsLinkLabel(title: String(localized: "Skills it suggests"),
                                  subtitle: String(localized: "Skills it has drafted for you to keep or turn down."),
                                  icon: "lightbulb.max")
                Spacer()
                let count = EvolvedSkillStore.shared.pending().count
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(OGTheme.onBadge)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(OGTheme.badge))
                }
            }
        }
    }

    private var agentNotes: some View {
        Section {
            Group {
                ForEach(AgentDocumentStore.DocumentType.allCases) { type in
                    Button {
                        editingDocument = type
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: type.icon)
                                .font(.title3)
                                .foregroundStyle(.primary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(type.displayName)
                                        .foregroundStyle(.primary)
                                    Text(type.filename)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                }
                                Text(type.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(agentDocs.content(for: type).count) chars")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.forward")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .disabled(rows.needingSwitch != .open)
        } header: {
            Text("The agent's own notes")
        } footer: {
            Text("The soul says who the agent is, skills say what it can do, and memory holds what it learns. It can change its own memory. The files follow the OpenClaw convention.")
        }
    }

    @ViewBuilder
    private var agentData: some View {
        let dimmed = rows.needingSwitch != .open
        if !Config.agentOnboardingComplete {
            Section {
                Button {
                    Config.setAgentOnboardingComplete(true)
                } label: {
                    Label("Start Onboarding", systemImage: "person.crop.circle.badge.questionmark")
                }
                .disabled(dimmed)
            } footer: {
                Text("The agent will ask you questions to learn about you and customize its personality. Say \"\(Config.wakePhraseDisplayName)\" to begin.")
            }
        }

        Section {
            Button {
                exportData()
            } label: {
                Label("Export Agent Data", systemImage: "square.and.arrow.up")
            }
            .disabled(dimmed)
        } footer: {
            Text("Export soul, skills, memory, conversations, and quick actions as a portable zip bundle. Compatible with OpenClaw/nanoclaw agent format.")
        }

        Section {
            Button(role: .destructive) {
                resetToDefaults()
            } label: {
                Label("Reset to Defaults", systemImage: "arrow.counterclockwise")
            }
            .disabled(dimmed)
        } footer: {
            Text("Resets soul, skills, and memory to factory defaults. Your learned memories will be lost.")
        }
    }

    // MARK: - Actions

    private func resetToDefaults() {
        for type in AgentDocumentStore.DocumentType.allCases {
            agentDocs.save(type, content: type.defaultContent)
        }
        Config.setAgentOnboardingComplete(false)
    }

    private func exportData() {
        releaseOutstandingExport()
        do {
            let lease = try AgentDataExporter.exportAll(
                agentDocs: agentDocs,
                memoryStore: appState.userMemory,
                conversationStore: appState.conversationStore
            )
            exportLease = lease
            StagedExportCoordinator.agentArchive.beginShare(lease)
            exportShare = ShareItem(
                items: [ProtectedExportActivityItem(fileURL: lease.fileURL,
                                                    displayName: lease.displayName)]
            ) { completed in
                StagedExportCoordinator.agentArchive.finishShare(
                    lease, outcome: completed ? .completed : .cancelled)
                exportLease = nil
            }
        } catch {
            PrivacyLog.transfer(.agentExport, .fileFailed, error: SafeErrorSummary(error))
        }
    }

    /// An archive the wearer never handed to a share provider must not outlive the screen.
    private func releaseOutstandingExport() {
        if let exportLease {
            StagedExportCoordinator.agentArchive.release(exportLease)
            self.exportLease = nil
        }
    }
}

// MARK: - Quick questions and check-ins

/// How it behaves › Quick questions and check-ins: the model that answers short questions, how much the assistant speaks up,
/// and how often it checks for due tasks.
struct AgentQuickQuestionsView: View {
    @ObservedObject var localLLM: LocalLLMService
    @Environment(\.appAccent) private var accent
    @State private var agentModelReady = Config.agentModelDownloaded
    @State private var agentDownloadError: String?
    @State private var selectedAgentModelId = Config.agentModelId
    @State private var downloadedModelIds: [String] = []
    // Copies, so a row redraws as it is changed; each setter writes `Config` and reads it back.
    @State private var answersOnPhone = Config.localAgentEnabled
    @State private var chattiness = Config.agentChattiness
    @State private var connectedInterval = Config.agentConnectedInterval
    @State private var disconnectedInterval = Config.agentDisconnectedInterval

    /// Combined picker entries: local downloaded models + configured cloud models.
    private var allAgentModelOptions: [(id: String, label: String)] {
        let local = downloadedModelIds.map { (id: $0, label: "📱 \(modelShortName($0))") }
        let cloud = Config.savedModels
            .filter { $0.llmProvider != .local && $0.llmProvider != .appleOnDevice }
            .map { (id: $0.id, label: "☁️ \($0.name)") }
        return local + cloud
    }

    var body: some View {
        List {
            modelSection
            speaksUpSection
            checksSection
        }
        .navigationTitle("Quick questions and check-ins")
        .ogFormStyle()
        .onAppear {
            downloadedModelIds = localLLM.downloadedModelIds()
            let isCloud = Config.savedModels.contains(where: { $0.id == Config.agentModelId })
            agentModelReady = isCloud || localLLM.isModelDownloaded(Config.agentModelId)
            if agentModelReady { Config.setAgentModelDownloaded(true) }
            // If saved agent model is no longer available, reset to first available option
            if !agentModelReady, let first = allAgentModelOptions.first {
                Config.setAgentModelId(first.id)
                selectedAgentModelId = first.id
            }
        }
    }

    private var modelSection: some View {
        Section {
            modelPicker
            downloadProgressRow
            recommendedModelRows

            if let error = agentDownloadError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            }

            InfoToggle(
                title: "Answer quick questions on this phone",
                isOn: Binding(
                    get: { answersOnPhone },
                    set: { Config.setLocalAgentEnabled($0); answersOnPhone = Config.localAgentEnabled }
                ),
                info: "Answers short spoken questions and runs tools on this phone, offline, with the downloaded model picked here. When off, they stay on your assistant's model even if an on-device model is picked here, unless Auto Model Routing is on."
            )
        } header: {
            Text("Model for quick questions")
        } footer: {
            Text("Answers short spoken questions. If your assistant's model runs on this phone, a cloud model picked here isn't used. A downloaded model picked here is used only with the switch above on.")
        }
    }

    /// Local downloaded and configured cloud models.
    @ViewBuilder
    private var modelPicker: some View {
        if allAgentModelOptions.isEmpty {
            Text("No models available. Download a local model or add a cloud provider below.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Picker("Active Model", selection: $selectedAgentModelId) {
                ForEach(allAgentModelOptions, id: \.id) { option in
                    Text(option.label).tag(option.id)
                }
            }
            .onChange(of: selectedAgentModelId) { _, newId in
                Config.setAgentModelId(newId)
                agentModelReady = localLLM.isModelDownloaded(newId)
                    || Config.savedModels.contains(where: { $0.id == newId })
            }
        }
    }

    /// In-progress download row with cancel.
    @ViewBuilder
    private var downloadProgressRow: some View {
        if localLLM.isDownloading, let dlId = localLLM.downloadingModelId {
            // Determinate only where the model's size is known (Plan FC P2): an
            // uncatalogued id has no total to divide by, and a bar drawn from a
            // per-file fraction is a number that means nothing.
            let phase = localLLM.preparation
            HStack {
                Label(modelShortName(dlId), systemImage: "arrow.down.circle")
                Spacer()
                Group {
                    if let fraction = phase.determinateFraction {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 60)
                .accessibilityLabel(phase.spokenLabel)
                .accessibilityValue(phase.accessibilityPercent.map { String(localized: "\($0) percent") } ?? "")
                Text(phase.accessibilityPercent.map { "\($0)%" } ?? phase.displayLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 80, alignment: .trailing)
                Button("Cancel") { localLLM.cancelDownload() }
                    .font(.caption)
                    .foregroundStyle(OGTheme.errorLabel)
            }
        }
    }

    /// Recommended models not yet downloaded.
    private var recommendedModelRows: some View {
        ForEach(LocalLLMService.recommendedModels.filter { !downloadedModelIds.contains($0.id) }) { model in
            switch LocalModelOfferRow.row(compatible: model.isCompatibleWithDevice,
                                          downloading: localLLM.isDownloading) {
            case .needsMemory:
                HStack {
                    Label(model.name, systemImage: "memorychip")
                    Spacer()
                    Text("Needs \(Int(model.minimumRAMGB)) GB RAM")
                        .font(.caption)
                        .foregroundStyle(OGTheme.warnLabel)
                }
                .foregroundStyle(.secondary)
            case .download(let enabled):
                Button {
                    downloadModel(model.id)
                } label: {
                    HStack {
                        Label(model.name, systemImage: "arrow.down.circle")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(model.estimatedSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Download")
                            .foregroundStyle(accent)
                    }
                }
                // Dimmed rather than taken away while another model downloads: the
                // row stays, so the list keeps its rows when a download starts or ends.
                .disabled(!enabled)
            }
        }
    }

    private var speaksUpSection: some View {
        Section {
            Picker("How much it speaks up", selection: Binding(
                get: { chattiness },
                set: { Config.setAgentChattiness($0); chattiness = Config.agentChattiness }
            )) {
                ForEach(Config.AgentChattiness.allCases) { level in
                    Label(level.displayName, systemImage: level.icon).tag(level)
                }
            }
        } header: {
            Text("How much it speaks up")
        } footer: {
            Text(chattiness.description)
        }
    }

    private var checksSection: some View {
        Section {
            Stepper(connectedLabel,
                    value: Binding(
                        get: { connectedInterval },
                        set: { Config.setAgentConnectedInterval($0); connectedInterval = Config.agentConnectedInterval }
                    ), in: 1...60)
            Stepper(disconnectedLabel,
                    value: Binding(
                        get: { disconnectedInterval },
                        set: { Config.setAgentDisconnectedInterval($0); disconnectedInterval = Config.agentDisconnectedInterval }
                    ), in: 5...120)
        } header: {
            Text("How often it checks")
        } footer: {
            #if AVENKIN_PHONE_ONLY
            Text("How often the agent checks for due tasks.")
            #else
            Text("How often the agent checks for due tasks. Faster when glasses are on, slower when off to save battery.")
            #endif
        }
    }

    private var connectedLabel: String {
        #if AVENKIN_PHONE_ONLY
        return String(localized: "Connected: every \(connectedInterval) min")
        #else
        return String(localized: "Check every \(connectedInterval) min with glasses on")
        #endif
    }

    private var disconnectedLabel: String {
        #if AVENKIN_PHONE_ONLY
        return String(localized: "Disconnected: every \(disconnectedInterval) min")
        #else
        return String(localized: "Check every \(disconnectedInterval) min with glasses off")
        #endif
    }

    private func modelShortName(_ id: String) -> String {
        String(id.split(separator: "/").last ?? Substring(id))
    }

    private func downloadModel(_ modelId: String) {
        agentDownloadError = nil
        Task {
            do {
                try await localLLM.downloadModel(modelId)
                downloadedModelIds = localLLM.downloadedModelIds()
                // Auto-select the newly downloaded model
                selectedAgentModelId = modelId
                Config.setAgentModelId(modelId)
                Config.setAgentModelDownloaded(true)
                agentModelReady = true
            } catch {
                if (error as? CancellationError) == nil {
                    agentDownloadError = error.localizedDescription
                }
            }
        }
    }
}

/// What a recommended model's row in the download list draws. Every model gets exactly one row in
/// every state. The download row used to vanish while any download ran and come back when it
/// ended, so every compatible model's row left and returned at once, in the same update as the
/// progress row above them, and a list update whose rows and data disagree is a crash in UIKit.
enum LocalModelOfferRow: Equatable {
    /// The phone has too little memory for the model: said, never offered.
    case needsMemory
    /// The model can be downloaded; not while another download is running.
    case download(enabled: Bool)

    static func row(compatible: Bool, downloading: Bool) -> LocalModelOfferRow {
        compatible ? .download(enabled: !downloading) : .needsMemory
    }
}

// MARK: - Document Editor

struct AgentDocumentEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    let type: AgentDocumentStore.DocumentType
    @ObservedObject var store: AgentDocumentStore

    @State private var content = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $content)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.primary)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(OGTheme.canvas.ignoresSafeArea())
                .navigationTitle(type.filename)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            store.save(type, content: content)
                            dismiss()
                        }
                    }
                }
                .onAppear {
                    content = store.content(for: type)
                }
        }
        .tint(accent)
    }
}
