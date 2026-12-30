import QuickLook
import SwiftUI

/// The Modes tab while Field Assist mode is on (Plan HB): the job, the vault, its scenarios, the
/// manuals, the way to Field Assist settings — and the other modes tucked under an accordion.
///
/// Thin on purpose. What a scenario tap does is `FieldAssistScenarioStart`'s, which manuals are
/// listed and when one can be asked is `FieldAssistManualShelf`'s, and whether this tab exists at
/// all is `ModesTabPresentation`'s.
struct FieldAssistModeTab: View {
    @ObservedObject var appState: AppState
    /// False under the edition's technician view: the organisation chose the persona.
    let showsOtherModes: Bool

    /// The vault for new jobs (Plan NN), and the enrolment a company default arrives through.
    @ObservedObject private var jobVaults = JobVaults.shared
    @ObservedObject private var orgProfile = OrgProfileManager.shared

    var body: some View {
        // Read once a redraw: the decision checks the licence, and the tab names the vault often.
        FieldAssistModeTabContent(appState: appState, showsOtherModes: showsOtherModes,
                                  jobVaults: jobVaults, decision: jobVaults.decision())
        // Plan MB: a tab root, so a crash on it names it.
        .diagnosticScreen()
    }
}

private struct FieldAssistModeTabContent: View {
    @ObservedObject var appState: AppState
    let showsOtherModes: Bool
    @ObservedObject var jobVaults: JobVaults
    let decision: JobVaultPolicy.Decision

    @ObservedObject private var sessions = FieldSessionService.shared
    @ObservedObject private var adminGate = AdminGate.shared
    @Environment(\.appAccent) private var accent

    @State private var vaultSheet: JobVaultSheet?
    /// The vault *Add your first manual* was tapped for. Its sheet is the list's, not the row's: the
    /// row goes as soon as the manual is in.
    @State private var firstManual: FirstManualTarget?
    @State private var pendingScenario: Procedure?
    @State private var problem: String?
    /// Collapsed every time the tab is built — "minimised" is the resting state, not a preference.
    @State private var otherModesExpanded = false
    @State private var editingPersona: Persona?
    @State private var shelf: [FieldAssistManualShelf.Vault] = []
    /// The current vault's scenarios, read with the shelf rather than on every redraw: this tab
    /// redraws on every `appState` change, and a `List` must see the same rows each time.
    @State private var procedures: [Procedure] = []
    @State private var previewURL: URL?
    @State private var askingManual: FieldAssistManualShelf.Manual?
    /// The manuals offered by the strip's Ask a manual when more than one can be asked (Plan KY).
    @State private var choosingManual = false
    @EnvironmentObject private var strip: TabStripModel

    private struct FirstManualTarget: Identifiable { let id: String }

    // MARK: - Facts

    /// The vault to add a first manual to: the settled one, made on this phone and still without a
    /// manual. Not where the organisation locked the settings its manuals are added in.
    private var vaultNeedingManual: VaultManifest? {
        guard let current, jobVaults.canMakeVault, !adminGate.lock(.tools).isLocked,
              NoManualYet.applies(to: current) else { return nil }
        return current
    }

    private var openSession: FieldSession? {
        guard let session = sessions.activeSession, session.endedAt == nil,
              session.outcome != .cancelled else { return nil }
        return session
    }

    /// "On <vault>" under "Start a job" when nothing is open.
    private var onVaultLine: String {
        if let current { return String(localized: "On \(current.name)") }
        return jobVaults.message(for: decision.selection)
    }

    private func label(for session: FieldSession) -> String {
        session.jobReference.flatMap { $0.isEmpty ? nil : String(localized: "Job \($0)") } ?? String(localized: "the open job")
    }

    private var openJob: FieldAssistScenarioStart.OpenJob? {
        guard let session = openSession else { return nil }
        return .init(vaultId: session.vaultId,
                     vaultName: VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId,
                     label: label(for: session))
    }

    /// The settled vault's id, or empty while none is.
    private var vaultId: String { decision.selection.vaultId ?? "" }

    private var current: VaultManifest? { VaultRegistry.shared.manifest(id: vaultId) }

    /// The vault whose scenarios are listed: the settled one, or the open job's while none is, so
    /// a job keeps its scenarios whether or not new jobs could use its vault.
    private var scenarioVault: VaultManifest? {
        current ?? openSession.flatMap { VaultRegistry.shared.manifest(id: $0.vaultId) }
    }

    /// The vault switcher is the organisation's to lock when it locks Field Assist's settings.
    private var vaultLocked: Bool { adminGate.lock(.fieldAssist).isLocked }

    private var manuals: [FieldAssistManualShelf.Manual] {
        FieldAssistManualShelf.manuals(vaults: shelf, activeVaultId: vaultId)
    }

    /// The shelf's manuals that can be asked now — the open job's vault, as the rows' Ask buttons.
    private var askableManuals: [FieldAssistManualShelf.Manual] {
        manuals.filter { FieldAssistManualShelf.canAsk($0, openJobVaultId: openSession?.vaultId) }
    }

    // MARK: - Body

    var body: some View {
        List {
            jobSection
            vaultSection
            scenariosSection
            practiceSection
            manualsSection
            settingsSection
            // Plan NV: tours are usable here even where the other modes are hidden.
            FieldAssistToursSection(appState: appState)
            if showsOtherModes { otherModesSections }
        }
        .navigationTitle("Field Assist")
        .listStyle(.insetGrouped)
        .ogFormStyle()
        .onAppear(perform: reload)
        .onChange(of: scenarioVault?.id) { _, _ in reload() }
        .quickLookPreview($previewURL)
        .jobVaultSheets($vaultSheet)
        .sheet(item: $firstManual, onDismiss: reload) { FirstManualSheet(vaultId: $0.id) }
        .sheet(item: $editingPersona) { persona in
            PersonaDetailView(persona: persona, appState: appState)
        }
        .sheet(item: $askingManual) { manual in
            ManualAskSheet(manual: manual) { question in ask(manual, question) }
        }
        // The bottom strip's Ask a manual (Plan KY): straight to the one manual that can be asked,
        // or a choice of them.
        .onChange(of: askableManuals.count, initial: true) { _, count in strip.facts.askableManuals = count }
        .onChange(of: strip.request) { _, _ in
            guard strip.take(.askManual) else { return }
            if askableManuals.count == 1 { askingManual = askableManuals.first } else { choosingManual = true }
        }
        .confirmationDialog("Ask a manual", isPresented: $choosingManual, titleVisibility: .visible) {
            ForEach(askableManuals) { manual in
                Button(manual.title) { askingManual = manual }
            }
        }
        .alert("Can't start that scenario",
               isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: - Job

    private var jobSection: some View {
        Section {
            Button {
                // The open job's page, or the start page — over the Jobs list (Plan HC).
                appState.openJobs(openSession == nil ? .newJob : .currentJob)
            } label: {
                FieldAssistTabRow(
                    symbol: openSession == nil ? "play.circle.fill" : "briefcase.fill",
                    title: openSession.map {
                        OpenJobWording.goToTitle(jobLabel: $0.jobReference.flatMap { $0.isEmpty ? nil : String(localized: "Job \($0)") },
                                                 isPaused: $0.pausedAt != nil)
                    } ?? String(localized: "Start a job"),
                    subtitle: openSession.map {
                        "\(VaultRegistry.shared.manifest(id: $0.vaultId)?.name ?? $0.vaultId) · "
                            + ($0.pausedAt == nil ? String(localized: "In progress") : String(localized: "Paused"))
                    } ?? onVaultLine)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the Jobs tab.")
        } header: {
            Text("Job")
        }
    }

    // MARK: - Vault

    @ViewBuilder
    private var vaultSection: some View {
        let choices = decision.usable.compactMap { VaultRegistry.shared.manifest(id: $0) }
        Section {
            // Only the ways forward this list doesn't already give: the menu is the choice.
            JobVaultStatusRows(sheet: $vaultSheet)
            if vaultLocked {
                FieldAssistTabRow(symbol: "books.vertical.fill", title: current?.name ?? String(localized: "No vault"),
                                  subtitle: String(localized: "Set by \(ManagedLockReason.organization)"))
            } else if !choices.isEmpty {
                Menu {
                    ForEach(choices, id: \.id) { manifest in
                        Button {
                            jobVaults.choose(manifest.id)
                        } label: {
                            if vaultId == manifest.id {
                                Label(manifest.name, systemImage: "checkmark")
                            } else {
                                Text(manifest.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        FieldAssistTabRow(symbol: "books.vertical.fill", title: current?.name ?? String(localized: "Choose a vault"),
                                          subtitle: String(localized: "Vault for new jobs"))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Vault for new jobs: \(current?.name ?? String(localized: "none"))")
                .accessibilityHint("Switches the vault new jobs start on.")
            }

            // The organisation chose the model on its phones — the same rule as the dock's model
            // tile under the edition.
            if !adminGate.isRestricted && !vaultLocked, current != nil {
                Picker("Model for this vault", selection: Binding(
                    get: { Config.fieldAssistVaultModelId(for: vaultId) ?? "" },
                    set: { newId in
                        // Linked to the vault and applied only while a job is running
                        // (`AppState.applyFieldSessionModel`).
                        Config.setFieldAssistVaultModelId(newId.isEmpty ? nil : newId, for: vaultId)
                    }
                )) {
                    Text("Use current model").tag("")
                    ForEach(Config.savedModels) { model in
                        Text(model.name).tag(model.id)
                    }
                }
            }
        } header: {
            Text("Vault")
        } footer: {
            if current != nil {
                Text(adminGate.isRestricted || vaultLocked
                     ? "New jobs start on this vault."
                     : "New jobs start on this vault. A vault can link its own model, used only while a job is running.")
            } else if !choices.isEmpty, !vaultLocked {
                Text("Choose a vault here for all new jobs, or choose one for each job when you start it.")
            }
        }
    }

    // MARK: - Scenarios

    @ViewBuilder
    private var scenariosSection: some View {
        if let current = scenarioVault {
            let unlocked = VaultRegistry.shared.isUnlocked(current)
            Section {
                if procedures.isEmpty {
                    Text("No guided scenarios in this vault — the assistant still answers from its reference files.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(procedures) { proc in
                        Button {
                            let decision = FieldAssistScenarioStart.decide(
                                vaultId: current.id, vaultName: current.name,
                                vaultUnlocked: unlocked, openJob: openJob)
                            if case .blocked(let reason) = decision {
                                problem = reason
                            } else {
                                pendingScenario = proc
                            }
                        } label: {
                            scenarioRow(proc)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(scenarioSpoken(proc))
                        .accessibilityHint("Starts this scenario.")
                        .accessibilityAddTraits(.isButton)
                    }
                }
            } header: {
                Text("Scenarios")
            } footer: {
                Text(openJob == nil
                     ? "Tap a scenario to start a job on \(current.name) that runs it step by step."
                     : "Tap a scenario to run it in the open job.")
            }
            .confirmationDialog(
                "Run this scenario?",
                isPresented: Binding(get: { pendingScenario != nil },
                                     set: { if !$0 { pendingScenario = nil } }),
                titleVisibility: .visible,
                presenting: pendingScenario
            ) { proc in
                let decision = FieldAssistScenarioStart.decide(
                    vaultId: current.id, vaultName: current.name, vaultUnlocked: unlocked, openJob: openJob)
                if let button = decision.confirmButton(proc.title) {
                    Button(button) { run(proc, on: current.id, decision: decision) }
                }
                Button("Cancel", role: .cancel) { pendingScenario = nil }
            } message: { proc in
                Text(FieldAssistScenarioStart.decide(
                    vaultId: current.id, vaultName: current.name, vaultUnlocked: unlocked, openJob: openJob)
                    .message(proc.title, vaultName: current.name))
            }
        }
    }

    // MARK: - Practice

    /// Plan NT P2: the app's own walkthrough, then the vault's procedures that end in a question.
    private var practiceSection: some View {
        Section {
            ForEach([PracticeWalkthrough.readingALabel] + procedures.filter { $0.askableCheck != nil }) { proc in
                NavigationLink {
                    PracticeView(procedure: proc, hudRouter: appState.hudRouter)
                } label: {
                    Text(proc.title)
                        .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                }
            }
        } header: {
            Text("Practice")
        } footer: {
            Text("Walk through the steps, then answer one question. Practice stays out of your jobs.")
        }
    }

    private func scenarioRow(_ proc: Procedure) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(proc.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color(.label))
                    .fixedSize(horizontal: false, vertical: true)
                if let desc = proc.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(stepCount(proc))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                // Plan MN §6: a fact the app states — every route is decided by a rule or a
                // tap, and every answer is typed — so the author and the technician can see it.
                if ProcedureReadiness.of(proc) == .runsWithoutModel {
                    Text("Runs with no assistant")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.22)))
                        .foregroundStyle(Color.primary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill")
                .font(.title3)
                .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                .accessibilityHidden(true)
        }
        .frame(minHeight: OGMetrics.minTouchTarget)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private func stepCount(_ proc: Procedure) -> String {
        proc.steps.count == 1 ? String(localized: "1 step") : String(localized: "\(proc.steps.count) steps")
    }

    private func scenarioSpoken(_ proc: Procedure) -> String {
        let readiness = ProcedureReadiness.of(proc) == .runsWithoutModel
            ? String(localized: "Runs with no assistant") : nil
        return [proc.title, proc.description, stepCount(proc), readiness].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: ". ")
    }

    /// Start or run the scenario. A job is started through the job flow — the one chokepoint for a
    /// job's conversation — and an open job is never ended here.
    private func run(_ proc: Procedure, on vaultId: String, decision: FieldAssistScenarioStart) {
        pendingScenario = nil
        do {
            switch decision {
            case .startJob:
                // `vaultId` is the vault the confirmation named.
                _ = try JobTabModel(host: sessions, flow: appState.guidedJobFlow, pickedVaultId: vaultId).startJob()
                // A vault id names the customer whose procedures are loaded, so it is fingerprinted;
                // the procedure, that customer's own document catalogue, is not logged at all.
                PrivacyLog.app(.fieldSessionStarted, item: PrivateIdentifier(vaultId))
                _ = try sessions.startProcedure(id: proc.id)
            case .runInOpenJob:
                _ = try sessions.startProcedure(id: proc.id)
            case .blocked(let reason):
                problem = reason
                return
            }
            appState.openJobs(.currentJob)
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: - Manuals

    @ViewBuilder
    private var manualsSection: some View {
        let all = manuals
        Section {
            if let vault = vaultNeedingManual {
                Button { firstManual = .init(id: vault.id) } label: {
                    Label("Add your first manual", systemImage: "doc.badge.plus")
                        .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                }
                .accessibilityIdentifier("fieldAssist.addFirstManual")
            } else if all.isEmpty {
                Text("No manuals yet. Add your manufacturers' manuals to a vault under Settings › Tools & Skills › Custom Vaults.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !all.isEmpty {
                ForEach(all.prefix(FieldAssistManualShelf.homeLimit)) { manual in
                    ManualShelfRow(manual: manual,
                                   canAsk: FieldAssistManualShelf.canAsk(manual, openJobVaultId: openSession?.vaultId),
                                   onOpen: { open(manual) },
                                   onAsk: { askingManual = manual })
                }
                if all.count > FieldAssistManualShelf.homeLimit {
                    NavigationLink {
                        FieldAssistManualsView(appState: appState, shelf: shelf, activeVaultId: vaultId,
                                               openJobVaultId: openSession?.vaultId)
                    } label: {
                        Text("All manuals (\(all.count))")
                            .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                    }
                }
            }
        } header: {
            Text("Manuals")
        } footer: {
            if !all.isEmpty {
                Text(openSession == nil
                     ? "Tap a manual to open it. Ask a manual a question during a job on its vault."
                     : "Tap a manual to open it, or Ask to look something up in it for this job.")
            }
        }
    }

    private func open(_ manual: FieldAssistManualShelf.Manual) {
        guard let manifest = VaultRegistry.shared.manifest(id: manual.vaultId),
              let document = manifest.documents.first(where: { $0.file == manual.file }),
              let url = FieldAssistManualFiles.url(manifest: manifest, document: document) else {
            problem = String(localized: "\(manual.title) can't be opened — its file is no longer on this phone.")
            return
        }
        previewURL = url
    }

    private func ask(_ manual: FieldAssistManualShelf.Manual, _ question: String) {
        askingManual = nil
        guard let prompt = FieldAssistManualShelf.askPrompt(manual: manual, question: question) else { return }
        appState.requestedTab = .voice
        Task { await appState.sendTextMessage(prompt) }
    }

    private func reload() {
        shelf = FieldAssistManualFiles.shelf()
        procedures = scenarioVault.map { ProcedureLibrary(store: VaultRegistry.shared.store(for: $0)).all } ?? []
    }

    // MARK: - Settings

    private var settingsSection: some View {
        Section {
            Button {
                appState.openSettings(.fieldAssist)
            } label: {
                FieldAssistTabRow(symbol: "gearshape.fill", title: String(localized: "Field Assist settings"),
                                  subtitle: String(localized: "Vaults, reports, licence and job options"))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Field Assist in Settings.")
        }
    }

    // MARK: - Other modes

    @ViewBuilder
    private var otherModesSections: some View {
        Section {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { otherModesExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    FieldAssistTabRow(symbol: MainTab.modes.systemImage, title: String(localized: "Other modes"),
                                      subtitle: appState.activePersona.map { String(localized: "Using \($0.displayName)") }
                                        ?? String(localized: "Personas and their voices"))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(otherModesExpanded ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Other modes.") + (appState.activePersona.map { " " + String(localized: "Using \($0.displayName)") } ?? ""))
            .accessibilityValue(otherModesExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(otherModesExpanded ? "Hides the other modes." : "Shows the other modes.")
            .accessibilityAddTraits(.isButton)
        } footer: {
            Text("Picking a mode changes the voice, model and prompt. Field Assist stays on.")
        }

        if otherModesExpanded {
            PersonaModeSections(appState: appState) { editingPersona = $0 }
        }
    }
}

/// One row of the Field Assist tab: a tinted symbol, a title and a quieter line.
struct FieldAssistTabRow: View {
    let symbol: String
    let title: String
    let subtitle: String?
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color(.label))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    // Explicit rather than `.secondary`: inside a `Menu` label the hierarchical
                    // style picks up the tint, and the quieter line read as a link.
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color(.secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: OGMetrics.minTouchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
