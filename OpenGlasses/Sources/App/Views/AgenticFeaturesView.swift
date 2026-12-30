import SwiftUI

/// Settings view for the Agentic Features mode.
/// When enabled, the agent uses soul.md/skills.md/memory.md instead of prompt presets.
struct AgenticFeaturesView: View {
    @ObservedObject var agentDocs: AgentDocumentStore
    @ObservedObject var localLLM: LocalLLMService
    @EnvironmentObject var appState: AppState
    @Environment(\.appAccent) private var accent
    /// Plan HA C4: Agent Mode pinned by the organisation is not shown to the technician.
    @ObservedObject private var adminGate = AdminGate.shared
    @State private var enabled = Config.agentModeEnabled
    @State private var visionAttachment = Config.agentVisionAttachmentEnabled
    @State private var editingDocument: AgentDocumentStore.DocumentType?
    @State private var tasks: [AgentScheduler.ScheduledTask] = AgentScheduler.savedTasks()
    @State private var exportShare: ShareItem?
    /// The staged archive currently on disk. Held so a screen the wearer leaves without sharing
    /// does not strand the single most concentrated copy of their data.
    @State private var exportLease: StagedExportLease?
    @State private var agentModelReady = Config.agentModelDownloaded
    @State private var agentDownloadError: String?
    @State private var selectedAgentModelId = Config.agentModelId
    @State private var downloadedModelIds: [String] = []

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
            if adminGate.presentation(.key(.agentModeEnabled)).isShown {
                Section {
                    InfoToggle(
                        title: "Agentic Features",
                        isOn: $enabled,
                        info: "Enables autonomous agent capabilities. The assistant can loop, branch, make decisions, and take multi-step actions without waiting for your input each time. Includes background tasks, a notification queue, scheduled actions, and persistent memory. Each persona can be an independent agent with its own soul, skills, and tools. Compatible with OpenClaw and NanoClaw gateways."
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
                } header: {
                    Text("Agentic Mode")
                } footer: {
                    Text("Off by default. Turn this on if you want the AI to act on its own — running background tasks, scheduling actions, looping through multi-step plans. Tap \(Image(systemName: "info.circle")) above for the full list of what it unlocks.")
                }
            }

            if enabled {
                // Plan CN — a separate switch from Agent Mode itself, so camera frames can be
                // withheld while text tasks still dispatch. It defaults on since Plan EH P1
                // (`Config.agentVisionAttachmentEnabled`).
                Section {
                    InfoToggle(
                        title: "Let Agents See",
                        isOn: $visionAttachment,
                        info: "On by default. A task you hand to a remote agent can carry one still from the camera, so the agent reads a label, serial plate or form directly instead of working from the assistant's description of it. Pin a frame first to choose exactly what it sees; otherwise the current view is used, and only when your request refers to something visible. The image is blurred for bystander faces if that setting is on, and never sent in HIPAA mode. Custom agent endpoints also need an image field named in their configuration."
                    )
                    .onChange(of: visionAttachment) { _, on in
                        Config.setAgentVisionAttachmentEnabled(on)
                    }
                } footer: {
                    Text("On by default. When a task you give an agent is about something in view, or you've pinned a frame, one still from the camera goes with it to the agent endpoint you've configured. Turn this off to send agents text only.")
                }

                // Safety supervisor (Plan S) — deterministic veto rules before any agent action.
                Section {
                    NavigationLink {
                        SafetyRulesView()
                    } label: {
                        Label("Agent Safety", systemImage: "shield.lefthalf.filled")
                    }
                } footer: {
                    Text("Deterministic rules that confirm or block risky actions before they run — voice approval, quiet hours, and an away-from-home geofence.")
                }

                // Remote Agent Harness (Plan N) — voice-drive a remote coding agent.
                Section {
                    NavigationLink {
                        AgentHarnessSettingsView()
                    } label: {
                        Label("Remote Agents", systemImage: "terminal")
                    }
                } footer: {
                    Text("Voice-control a remote coding agent (“have the agent fix the failing test”). Dispatches to OpenClaw or a custom endpoint; progress and a summary are spoken.")
                }

                // Agent Model
                Section {
                    // Picker: local downloaded + configured cloud models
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

                    // In-progress download row with cancel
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

                    // Download recommended models not yet downloaded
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

                    if let error = agentDownloadError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                    }

                    InfoToggle(
                        title: "Run On-Device Model",
                        isOn: Binding(
                            get: { Config.localAgentEnabled },
                            set: { Config.setLocalAgentEnabled($0) }
                        ),
                        info: "Answers short spoken questions and runs tools on this phone, offline, with the downloaded model picked here. When off, they stay on your assistant's model even if an on-device model is picked here, unless Auto Model Routing is on."
                    )
                } header: {
                    Text("Agent Model")
                } footer: {
                    Text("Answers short spoken questions. If your assistant's model runs on this phone, a cloud model picked here isn't used. A downloaded model picked here is used only with the switch above on.")
                }

                // Chattiness
                Section {
                    Picker("Chattiness", selection: Binding(
                        get: { Config.agentChattiness },
                        set: { Config.setAgentChattiness($0) }
                    )) {
                        ForEach(Config.AgentChattiness.allCases) { level in
                            Label(level.displayName, systemImage: level.icon).tag(level)
                        }
                    }
                } header: {
                    Text("Behavior")
                } footer: {
                    Text(Config.agentChattiness.description)
                }

                // Check intervals
                Section {
                    Stepper("Connected: every \(Config.agentConnectedInterval) min",
                            value: Binding(
                                get: { Config.agentConnectedInterval },
                                set: { Config.setAgentConnectedInterval($0) }
                            ), in: 1...60)
                    Stepper("Disconnected: every \(Config.agentDisconnectedInterval) min",
                            value: Binding(
                                get: { Config.agentDisconnectedInterval },
                                set: { Config.setAgentDisconnectedInterval($0) }
                            ), in: 5...120)
                } header: {
                    Text("Check Frequency")
                } footer: {
                    #if AVENKIN_PHONE_ONLY
                    Text("How often the agent checks for due tasks.")
                    #else
                    Text("How often the agent checks for due tasks. Faster when glasses are on, slower when off to save battery.")
                    #endif
                }
                Section {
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
                } header: {
                    Text("Meta Agent")
                } footer: {
                    Text("These follow the OpenClaw agent convention. The soul defines who the agent is, skills define what it can do, and memory stores what it learns. The agent can update its own memory but never modify code — that requires a connected OpenClaw.")
                }

                // Shortcuts the assistant can use. In the builds and for the people the unfinished
                // features are for (`ShortcutEntryTool.isInBuild`), in a place of its own.
                ExperimentalOnly {
                    Section {
                        ShortcutCatalogueLink()
                    } footer: {
                        Text("Shortcuts made for Avenkin. Add the ones you want, and the assistant can use them when you ask.")
                    }
                }

                // Daily checks of mail and messages, which run in Shortcuts
                Section {
                    NavigationLink {
                        AutomationChecksView()
                    } label: {
                        Label {
                            Text(verbatim: AutomationChecksView.screenTitle)
                        } icon: {
                            Image(systemName: "envelope.badge")
                        }
                    }
                } footer: {
                    Text("A daily look at what's unread. You hear only about what needs you.")
                }

                // Notifications from the apps the wearer chose, said aloud; started by Shortcuts
                Section {
                    NavigationLink {
                        ReadNotificationsView()
                    } label: {
                        Label {
                            Text(verbatim: ReadNotificationsView.screenTitle)
                        } icon: {
                            Image(systemName: "bell.badge")
                        }
                    }
                } footer: {
                    Text("Hear notifications from the apps you choose in your glasses or headphones.")
                }

                // Scheduled tasks
                Section {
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
                } footer: {
                    Text("Background tasks that run automatically. Search, edit prompts, adjust schedules, and add new tasks.")
                }

                if !Config.agentOnboardingComplete {
                    Section {
                        Button {
                            Config.setAgentOnboardingComplete(true)
                        } label: {
                            Label("Start Onboarding", systemImage: "person.crop.circle.badge.questionmark")
                        }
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
                } footer: {
                    Text("Export soul, skills, memory, conversations, and quick actions as a portable zip bundle. Compatible with OpenClaw/nanoclaw agent format.")
                }

                Section {
                    Button(role: .destructive) {
                        resetToDefaults()
                    } label: {
                        Label("Reset to Defaults", systemImage: "arrow.counterclockwise")
                    }
                } footer: {
                    Text("Resets soul, skills, and memory to factory defaults. Your learned memories will be lost.")
                }

                ExperimentalSection(appState: appState, area: .agentMode)
            }
        }
        .navigationTitle("Agentic Features")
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
        .sheet(item: $editingDocument) { type in
            AgentDocumentEditorView(type: type, store: agentDocs)
        }
        .sheet(item: $exportShare) { item in
            ShareSheet(items: item.items, onComplete: item.onComplete)
        }
        .onDisappear { releaseOutstandingExport() }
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
