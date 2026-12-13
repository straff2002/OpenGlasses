import SwiftUI

struct WorkizSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var controller: WorkizController
    @ObservedObject var connection: WorkizConnection
    @ObservedObject var removal: WorkizRemoval
    @ObservedObject private var gate = AdminGate.shared
    @ObservedObject private var profile = OrgProfileManager.shared
    @ObservedObject private var sealed = OrgCredentialSync.shared
    @State private var key = ""
    /// The technician picked in "Which one are you?", waiting for the one-time confirmation.
    @State private var confirming: WorkizUser?
    @State private var problem: String?
    @State private var unlocking = false
    /// Reports queued when Remove was tapped. The choices show while it is set.
    @State private var unsentAtRemoval: Int?
    @AppStorage("workizEnabled") private var enabled = true
    @AppStorage("workizReportFieldName") private var fieldName = WorkizWriteBack.defaultFieldName
    @AppStorage("workizClientNotes") private var notes = false
    @AppStorage("workizAccountTimeZone") private var timeZone = TimeZone.current.identifier
    private var canEditKey: Bool { !PolicyEnvelope.isManaged || gate.isSessionLive || gate.isAdministratorPhone }
    private var administrator: Bool { gate.isSessionLive || gate.isAdministratorPhone }
    /// Remove the key. With reports queued, the person chooses what happens to them first. While
    /// they are being sent, Remove stays available: a key that may have leaked can't wait.
    @ViewBuilder private var removeSection: some View {
        Section {
            if removal.isSending {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Sending reports to Workiz…").fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            Button(role: .destructive) {
                let queued = removal.queuedReports
                if queued > 0 { unsentAtRemoval = queued } else { removal.removeWithoutSending() }
            } label: {
                Text("Remove Workiz key").fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain).foregroundStyle(OGTheme.errorLabel).disabled(!canEditKey)
            .accessibilityIdentifier("workiz.remove")
            if let note = removal.note {
                Text(note).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("workiz.remove.note")
            }
        }
    }
    /// The readiness line and one pass/fail row per check.
    @ViewBuilder private var readinessRows: some View {
        if let readiness = controller.readiness {
            Text(readiness.statusLine).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("workiz.readiness")
            ForEach(readiness.checks) { check in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: check.state == .pass ? "checkmark.circle.fill" : check.state == .fail ? "xmark.octagon.fill" : "questionmark.circle")
                        .foregroundStyle(check.state == .fail ? OGTheme.errorLabel : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(check.title).font(.footnote.weight(.semibold))
                        Text(check.line).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(check.state == .pass ? String(localized: "Passed") : check.state == .fail ? String(localized: "Failed") : String(localized: "Not checked"))
            }
        } else if controller.checkingReadiness {
            ProgressView()
        }
    }
    private func removalMessage(_ count: Int) -> String {
        let waiting = count == 1
            ? String(localized: "1 report hasn't been sent to Workiz.", comment: "Shown before the Workiz key is removed.")
            : String(localized: "\(count) reports haven't been sent to Workiz.", comment: "Shown before the Workiz key is removed.")
        let choice = removal.canSend
            ? String(localized: "Send them first, and the key is removed only if they all go. Without sending, they stay on this phone and go to Workiz only if you connect it again and send them from their jobs.",
                     comment: "The choices before the Workiz key is removed.")
            : String(localized: "If you remove the key now, they stay on this phone and go to Workiz only if you connect it again and send them from their jobs.",
                     comment: "Before the Workiz key is removed, when sending first can't be offered.")
        return waiting + " " + choice
    }
    var body: some View {
        Form {
            if connection.officeRoute {
                Section { Text("Your office connects to Workiz for you.") }
            } else {
                Section {
                    Toggle("Connect to Workiz", isOn: Binding(get: { connection.enabled }, set: { if !PolicyEnvelope.isLocked(.workizEnabled) { enabled = $0 } }))
                        .disabled(PolicyEnvelope.isLocked(.workizEnabled))
                } footer: {
                    Text("The key can access the whole company. This phone shows only the technician's assigned jobs. Use an expiry and rotate the key when a phone leaves the company.")
                }
                if connection.isManagedKey {
                    managedKeySection
                    technicianConfirmationSection
                } else {
                    Section {
                        if sealed.workizNeedsActivationKey && administrator {
                            Text("Your company has set a Workiz key, but this phone can't open it. Enter the company's activation key again in Settings › Field Assist to receive it.")
                                .accessibilityIdentifier("workiz.needsActivationKey")
                        }
                        if connection.credential != nil {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: "key.fill").accessibilityHidden(true)
                                Text("Key stored on this phone").fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        SecureField("API key", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(!canEditKey).accessibilityIdentifier("workiz.key")
                        Button("Save key") {
                            do {
                                try connection.pasteKey(key, administrator: canEditKey)
                                controller.keyChanged()
                                key = ""; problem = nil
                                Task { await appState.syncEngine.flush() }
                            } catch { key = ""; problem = String(localized: "The Workiz key could not be saved. Check administrator access and unlock this phone.") }
                        }.disabled(key.isEmpty || !canEditKey).accessibilityIdentifier("workiz.save")
                        if !canEditKey {
                            if let policy = gate.policy, gate.offersUnlock {
                                Button("Unlock Administrator Settings") { unlocking = true }
                                    .sheet(isPresented: $unlocking) { AdminUnlockSheet(gate: gate, policy: policy) }
                            } else { Text("Your administrator must open an administrator session to change this key.").foregroundStyle(.secondary) }
                        }
                        Button { Task { await controller.testConnection() } } label: { Text(controller.testing ? "Testing…" : "Test connection").fixedSize(horizontal: false, vertical: true) }
                            .disabled(!connection.isRunning || controller.testing)
                            .accessibilityIdentifier("workiz.test")
                        if let line = problem ?? connection.problem ?? controller.message ?? controller.connectionMessage { Text(line).accessibilityIdentifier("workiz.message") }
                        if connection.isRunning { readinessRows }
                    } header: { Text("Workiz API key") } footer: {
                        Text("In Workiz, open Feature center → Developer API, then Settings → Developer → v2 → Create New API Key. Allow Jobs: Read & Write, Users: Read, Custom fields: Read. Allow Clients: Read & Write only for client notes. Set an expiry. The key stays in this phone's device-only Keychain.")
                    }
                    if !controller.users.isEmpty || connection.credential?.technicianID != nil {
                        Section("Who are you in Workiz?") {
                            if let name = connection.credential?.technicianName { Text("You're \(name) in Workiz.") }
                            ForEach(controller.users) { user in
                                Button {
                                    Task {
                                        do { try await controller.choose(user) }
                                        catch { problem = String(localized: "The technician choice could not be saved.") }
                                    }
                                } label: {
                                    HStack {
                                        Text(user.name).fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        if user.id == connection.credential?.technicianID { Image(systemName: "checkmark").accessibilityLabel("Selected") }
                                    }
                                }.accessibilityIdentifier("workiz.user." + user.id)
                            }
                        }
                    }
                }
                Section("What goes back") {
                    TextField("Report field name", text: Binding(get: { connection.fieldName }, set: { if !PolicyEnvelope.isLocked(.workizReportFieldName) { fieldName = String($0.prefix(120)) } }), axis: .vertical)
                        .disabled(PolicyEnvelope.isLocked(.workizReportFieldName))
                    Toggle("Add a client note", isOn: Binding(get: { connection.clientNotes }, set: { if !PolicyEnvelope.isLocked(.workizClientNotes) { notes = $0 } })).disabled(PolicyEnvelope.isLocked(.workizClientNotes))
                    if PolicyEnvelope.isLocked(.workizReportFieldName) || PolicyEnvelope.isLocked(.workizClientNotes) {
                        ManagedLockNote(organization: ManagedLockReason.organization)
                    }
                    Text("Reports contain the work, findings, parts, recommendations, readings and technician identity. Job status stays as it is. Photos and the transcript use your usual report channel.").font(.footnote).foregroundStyle(.secondary)
                    NavigationLink {
                        List(TimeZone.knownTimeZoneIdentifiers, id: \.self) { zone in
                            Button { timeZone = zone } label: {
                                HStack {
                                    Text(zone).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    if timeZone == zone { Image(systemName: "checkmark").accessibilityLabel("Selected") }
                                }
                            }
                        }.navigationTitle("Time zone")
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Workiz account time zone").fixedSize(horizontal: false, vertical: true)
                            Text(timeZone).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.accessibilityIdentifier("workiz.timezone")
                    Text("Use the same time zone as your Workiz account so booked times appear correctly.").font(.footnote)
                }
                // The sites this phone remembers for Workiz clients (Plan MD §4).
                ClientSiteLinksSection(store: ClientSiteLinkStore.shared)
                if connection.credential != nil && !connection.isManagedKey {
                    removeSection
                }
            }
        }
        .ogFormStyle().navigationTitle("Workiz")
        .confirmationDialog("Remove the Workiz key?", isPresented: Binding(get: { unsentAtRemoval != nil }, set: { if !$0 { unsentAtRemoval = nil } }),
                            titleVisibility: .visible, presenting: unsentAtRemoval) { _ in
            if removal.canSend {
                Button("Send reports, then remove") {
                    guard canEditKey else { return }
                    Task { await removal.sendThenRemove() }
                }.accessibilityIdentifier("workiz.remove.send")
            }
            Button("Remove without sending", role: .destructive) {
                guard canEditKey else { return }
                removal.removeWithoutSending()
            }.accessibilityIdentifier("workiz.remove.end")
            Button("Cancel", role: .cancel) {}
        } message: { count in
            Text(removalMessage(count))
        }
        .confirmationDialog("Which one are you?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { user in
            Button("I'm \(user.name)") {
                Task {
                    do { try await controller.confirm(user, administrator: administrator) }
                    catch { problem = String(localized: "The technician choice could not be saved.") }
                }
            }.accessibilityIdentifier("workiz.confirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This sets your name and technician ID from Workiz. It's set once; ask your administrator to change it.")
        }
        .task { await controller.checkReadiness() }
        .onChange(of: timeZone) { _, _ in Task { await controller.checkReadiness() } }
        .onChange(of: enabled) { _, _ in controller.client.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .orgPolicyDidChange)) { _ in
            key = ""; controller.enforceRoute()
        }
        .onDisappear { key = "" }
    }
}

extension WorkizSettingsView {
    /// The key came from the company's profile: nobody sees it, an administrator sees its last four
    /// characters, and nothing here replaces or removes it — the partner does, centrally.
    @ViewBuilder
    private var managedKeySection: some View {
        let company = connection.credential?.managedBy ?? ManagedLockReason.organization
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "checkmark.seal.fill").accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Workiz connected by \(company)").fixedSize(horizontal: false, vertical: true)
                    if administrator, let ending = connection.keyEnding {
                        Text("Key set · ends in …\(ending)").font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("workiz.keyEnding")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("workiz.managed")
            if administrator {
                Button { Task { await controller.testConnection() } } label: { Text(controller.testing ? "Testing…" : "Test connection").fixedSize(horizontal: false, vertical: true) }
                    .disabled(!connection.isRunning || controller.testing)
                    .accessibilityIdentifier("workiz.test")
            }
            if let line = problem ?? connection.problem ?? controller.message ?? (administrator ? controller.connectionMessage : nil) {
                Text(line).accessibilityIdentifier("workiz.message")
            }
        } header: { Text("Workiz API key") } footer: {
            if administrator {
                Text("Your partner set this key for \(company) and replaces it when it changes. It is never shown on a phone.")
            } else {
                Text("Your company connects this phone to Workiz.")
            }
        }
    }

    /// "Which one are you?", answered once for a key the company set.
    @ViewBuilder
    private var technicianConfirmationSection: some View {
        Section {
            if connection.technicianPinned, let name = connection.credential?.technicianName {
                Text("You're \(name) in Workiz.").accessibilityIdentifier("workiz.technician")
                if administrator {
                    Button("Choose the technician again") {
                        do { try controller.chooseAgain(); Task { await controller.testConnection() } }
                        catch { problem = String(localized: "The technician choice could not be saved.") }
                    }.accessibilityIdentifier("workiz.chooseAgain")
                } else {
                    Text("Ask your administrator to change it.").font(.footnote).foregroundStyle(.secondary)
                }
            } else if controller.users.isEmpty {
                Button { Task { await controller.testConnection() } } label: {
                    Text(controller.testing ? "Loading technicians…" : "Find me in Workiz").fixedSize(horizontal: false, vertical: true)
                }.disabled(!connection.isRunning || controller.testing).accessibilityIdentifier("workiz.loadUsers")
            } else {
                ForEach(controller.users) { user in
                    Button { confirming = user } label: {
                        Text(user.name).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.accessibilityIdentifier("workiz.user." + user.id)
                }
            }
        } header: { Text("Which one are you?") }
    }
}

struct WorkizJobsStatus: View {
    @ObservedObject var controller: WorkizController
    @ObservedObject var store: UpcomingJobStore
    var body: some View {
        if controller.connection.isRunning || store.workizLastPull != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let date = store.workizLastPull { Text("From Workiz at \(date.formatted(date: .omitted, time: .shortened))").font(.caption) }
                if let message = controller.message { Text(message).font(.caption).foregroundStyle(.secondary) }
                if let notice = store.workizNotice { Text(notice).font(.caption) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct WorkizDeliveryStatus: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sink: WorkizSyncSink
    @ObservedObject private var connection: WorkizConnection
    let sessionID: String
    init(appState: AppState, sessionID: String) {
        self.appState = appState; self.sessionID = sessionID
        sink = appState.workizSink; connection = appState.workizConnection
    }
    var body: some View {
        if let status = sink.statusLine(sessionID: sessionID) {
            Section("Workiz") {
                Text(status).accessibilityIdentifier("workiz.delivery")
                if sink.canRetry(sessionID: sessionID), connection.isRunning, !sink.endedByRemoval.contains(sessionID) {
                    Button("Retry sending to Workiz") { appState.retryWorkizReport(sessionID: sessionID) }
                        .accessibilityIdentifier("workiz.retry")
                }
                if sink.endedByRemoval.contains(sessionID), !connection.officeRoute {
                    if connection.isRunning {
                        Button("Send to Workiz again") { appState.sendWorkizReportAgain(sessionID: sessionID) }
                            .accessibilityIdentifier("workiz.sendAgain")
                        Text("This sends the report to Workiz only. Nothing is emailed again.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("To send it, connect Workiz again in Settings, then come back to this job.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
