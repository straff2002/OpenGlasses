import StoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings UI for the Field Assist (B2B) feature: master toggle, vault picker,
/// default session mode, and a manual session start/end for debugging.
@MainActor
struct FieldAssistSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var sessionService = FieldSessionService.shared
    @StateObject private var license = LicenseService.shared
    @StateObject private var store = StoreKitService.shared
    @AppStorage("fieldAssistEnabled") private var enabled: Bool = false
    /// Which vaults new jobs may use, and which one they start on (Plan NN).
    @ObservedObject private var jobVaults = JobVaults.shared
    @State private var choosingSessionVault = false
    @State private var vaultSheet: JobVaultSheet?
    @AppStorage("fieldAssistDefaultMode") private var defaultMode: String = "ai_only"
    @AppStorage("fieldAssistBillingBasis") private var billingBasis: String = "minutes"
    @AppStorage("fieldAssistMinutesPerBillingUnit") private var minutesPerBillingUnit: Int = 15
    /// `Config.fieldAssistManualSearchModel` (Plan KQ P2): Standard, Smarter (the default) or
    /// Search-trained. Read from the old switch until a choice is stored.
    @State private var manualSearchModel: ManualSearchModel = Config.fieldAssistManualSearchModel
    @StateObject private var searchModelDownloader = SearchModelDownloader()
    /// Plan IS P1: `pressure,temperature,mass`, or empty for the App Store region's default.
    @AppStorage(RefrigerationUnitsSetting.key) private var refrigerationUnitsStored: String = ""
    /// The technician's own trades (`FieldTradeSetting.key`): nil until they choose, "" for none.
    @AppStorage(FieldTradeSetting.key) private var tradesStored: String?
    /// `Config.preferredMapsApp`'s key and default, stored as its raw value.
    @AppStorage("preferredMapsApp") private var preferredMapsApp: String = MapsApp.apple.rawValue
    @AppStorage("briefOnCarPlayConnect") private var briefOnCarPlayConnect: Bool = false

    @ObservedObject private var orgProfile = OrgProfileManager.shared
    /// Plan HA C2/C4: under an organisation's edition the master switch is locked — the edition is
    /// Field Assist — and so not shown to the technician. The rest of this screen follows the
    /// organisation's per-key policy.
    @ObservedObject private var adminGate = AdminGate.shared
    /// The scan-or-type sheet first run uses ("Set up with my company"), opened from Settings.
    @State private var showingOrgKeyEntry = false
    @State private var orgEntryOutcome: OrgKeyEntrySheet.Outcome?
    @State private var orgEntryMessage: String?
    @State private var orgEntryMessageIsError = false
    @State private var showingOfficeSetupImporter = false
    @State private var showingOfficePairing = false
    @State private var officeImportError: String?
    @State private var licenseCode = ""
    @State private var licenseMessage: String?
    @State private var licenseMessageIsError = false
    @State private var isLookingUpKey = false
    @State private var shareItem: ShareItem?
    @State private var exportError: String?
    /// Whether the equipment row is showing its heading and provenance (Plan EL P2).
    @State private var equipmentExpanded = false
    /// The trade rows the technician has opened or closed; nil until they touch one, when the
    /// technician's own trades are open (`FieldTradeAccordion.initiallyExpanded`).
    @State private var expandedTrades: Set<FieldTrade>?
    /// Where job reports may go, and to whom (Plan EM P2).
    @State private var delivery = DeliverySettings()
    /// The recipient fields as typed. Kept raw so the list is only parsed on the way out — a
    /// getter that re-joins what you are typing eats the comma you just pressed.
    @State private var emailRecipientsText = ""
    /// The technician's name as their team sees it (Plan FP P3), edited here and stored cleaned.
    @State private var technicianName = ""
    @State private var technicianFullName = ""
    @State private var technicianID = ""
    @State private var messageRecipientsText = ""
    /// The task whose detail is open on the session card.
    @State private var expandedTaskId: String?
    /// The read-back, shown as well as spoken — a technician confirms what they can see.
    @State private var readBack: [String]?
    /// Why a report could not be staged, in the policy's own words.
    @State private var deliveryError: String?
    /// The send sheet, while it is up (Plan HD), and what was chosen on it. The report is staged
    /// from the sheet's `onDismiss`, so the composer never tries to open under it.
    @State private var sendPlan: ReportSendPlan?
    @State private var chosenSend: (plan: ReportSendPlan, choice: ReportTranscriptPolicy.Choice)?
    /// How many of this job's records the queue is still holding. Read on appearance and when a
    /// delivery finishes rather than from the view body — the queue is SQLite, and the body is
    /// re-evaluated on every published change the session makes.
    @State private var unsentRecordCount = 0

    /// The persona whose phrase is live: the one currently routing, or the only enabled one. With
    /// several enabled and none active, no single persona owns the answer and the global phrase is
    /// the honest thing to show.
    private var governingPersona: Persona? {
        // A received tour may have no phrase of its own (Plan OG), and then it governs none.
        if let active = appState.activePersona,
           let match = Config.enabledPersonas.first(where: { $0.id == active.id && !$0.wakePhrase.isEmpty }) {
            return match
        }
        let enabled = Config.enabledPersonas.filter { !$0.wakePhrase.isEmpty }
        return enabled.count == 1 ? enabled.first : nil
    }

    private var activeWakePhrase: String {
        governingPersona?.wakePhrase ?? Config.wakePhrase
    }

    /// Both settings are live at once — every enabled persona's phrase wakes the app, and so does
    /// the one in Voice settings. Saying so is the only way the row is not a half-truth.
    private var wakeWordFooter: String {
        // On a job the wake word is the whole interface, so a switched-off listener is said here
        // rather than discovered at the customer's door.
        if !appState.listeningEnabled {
            return wakeWordEditable
                ? String(localized: "Listening is switched off, so this phrase won't start a turn. Turn on Listen for Wake Phrase in Settings › Assistant › Voice & Triggers.")
                : String(localized: "Listening is switched off, so this phrase won't start a turn. Your administrator can turn it on.")
        }
        // The phrase is the technician's whole interface on a job, so it is always said; where the
        // organisation set it, there is just nowhere to change it (Plan HA C4).
        guard wakeWordEditable else { return String(localized: "Say this to start a hands-free turn.") }
        let global = Config.wakePhrase
        if let persona = governingPersona, persona.wakePhrase != global {
            let personaName = persona.displayName
            return String(localized: "Say this to start a hands-free turn. It belongs to the \(personaName) persona; \u{201C}\(global)\u{201D} from Voice settings still works too. Tap to change it.")
        }
        return String(localized: "Say this to start a hands-free turn. Tap to change it, or to add the spellings the recogniser writes it down as — a short phrase is matched exactly.")
    }

    /// The screen that owns the phrase — Personas or Voice & Triggers — is one the person may open.
    private var wakeWordEditable: Bool {
        adminGate.presentation(.row(in: governingPersona != nil ? .intelligence : .voice)).isShown
    }

    private var wakeWordLabel: some View {
        HStack {
            Label("Wake word", systemImage: "waveform")
            Spacer()
            Text("\u{201C}\(activeWakePhrase)\u{201D}")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var wakeWordDestination: some View {
        if governingPersona != nil {
            PersonasView()
        } else {
            VoiceTriggersSettingsScreen(appState: appState)
        }
    }

    var body: some View {
        Form {
            // ──────────────── Toggle
            let fieldAssistSwitch = adminGate.presentation(.area(.fieldAssistSwitch))
            if fieldAssistSwitch.isShown {
                Section {
                    Toggle("Enable Field Assist", isOn: $enabled)
                        .tint(AppAccent.color)
                        .disabled(!Config.fieldAssistUnlocked || !fieldAssistSwitch.isEditable)
                        // The search models for the phone's languages, fetched ahead (Plan JY P1).
                        .onChange(of: enabled) { _, on in
                            if on { ScriptModelAssets.shared.prepareForManualsIfInUse() }
                        }
                    if fieldAssistSwitch == .readOnly {
                        ManagedLockNote(organization: ManagedLockReason.organization)
                    }
                } footer: {
                    Text("Field Assist, powered by Avenkin, gives service technicians hands-free, domain-grounded guidance. When enabled, the `field_session` tool becomes available and an active session injects the relevant knowledge vault into the AI's context.")
                }
            }

            // ──────────────── Entitlement (paywall when locked, status when unlocked)
            if Config.fieldAssistUnlocked {
                entitlementStatus
                Section("Field service software") {
                    if appState.workizConnection.officeRoute {
                        Text("Your office connects to Workiz for you.")
                    } else {
                        NavigationLink("Workiz") {
                            WorkizSettingsView(controller: appState.workiz, connection: appState.workizConnection, removal: appState.workizRemoval)
                        }.accessibilityIdentifier("workiz.settings")
                    }
                }
                // Plan MM P2: hidden once the office connects the firm's systems itself.
                if !appState.stockSystem.connection.officeRoute {
                    Section {
                        NavigationLink("Stock system") {
                            StockSystemSettingsView(service: appState.stockSystem)
                        }.accessibilityIdentifier("stockSystem.settings")
                    } header: {
                        Text("Stock")
                    } footer: {
                        Text("Read stock from the business's own system, where it keeps its count.")
                    }
                }
                // Plan NS: what a supplier's branch has, read from the supplier's own sheet.
                Section {
                    NavigationLink("Supplier stock") {
                        SupplierStockSettingsView(service: SupplierStockService.shared)
                    }.accessibilityIdentifier("supplierStock.settings")
                } footer: {
                    Text("Read what a supplier's branch has from the stock list the supplier keeps.")
                }
            } else {
                entitlementPaywall
            }

            // ──────────────── The organisation's AI model still needs its key (Plan CT 3a)
            if orgProfile.needsModelSetup, let organization = orgProfile.profile?.organizationName {
                Section {
                    Label("Your administrator needs to finish setting up this phone.", systemImage: "key")
                } footer: {
                    Text("\(organization)'s AI model still needs its key. It is added from Settings › Organisation › Finish Setup.")
                }
            }

            // ──────────────── Organisation code (Plan CT PR 3)
            // Shown on a managed phone too: a company's activation card is how a phone already
            // with one company moves to another, and the review says what the move removes.
            Section {
                Button(orgProfile.isManaged ? LocalizedStringKey("Move to Another Company")
                                            : LocalizedStringKey("Scan or Enter a Company Key")) {
                    orgEntryMessage = nil
                    showingOrgKeyEntry = true
                }
                Button("Import Avenkin Office Setup File") { showingOfficeSetupImporter = true }
                if let orgEntryMessage {
                    Text(verbatim: orgEntryMessage)
                        .font(.caption)
                        .foregroundStyle(orgEntryMessageIsError ? OGTheme.errorLabel : OGTheme.okLabel)
                }
            } footer: {
                if let organization = orgProfile.profile?.organizationName {
                    Text("This phone is with \(organization). To move it to another company, scan that company's activation card or enter its key. You'll see what leaving \(organization) removes before anything changes.")
                } else {
                    Text("Scan your company's activation card or the code Avenkin Office shows when it adds a device, type the activation key, or import a signed setup file. You'll review the settings before anything changes.")
                }
            }
            #if AVENKIN_OFFICE_TRANSPORT
            if orgProfile.record?.source == .office {
                Section {
                    OfficeFieldConnectionRow(connection: appState.officeField)
                    if let officeCheckIn = appState.officeCheckIn {
                        OfficeCheckInRow(checkIn: officeCheckIn)
                    }
                    if let officeJobs = appState.officeJobs {
                        OfficeManagedJobIntakeRow(intake: officeJobs)
                    }
                    if let officeReports = appState.officeReports {
                        OfficeReportRow(reports: officeReports)
                    }
                    if let officeManuals = appState.officeManuals {
                        OfficeManualRows(manuals: officeManuals)
                    }
                    // A removed phone keeps the enrolment the office removed, which the office never
                    // binds again: pairing waits until the phone has left the organisation.
                    if orgProfile.record?.revoked != true {
                        Button("Pair with Avenkin Office") { showingOfficePairing = true }
                    }
                } footer: {
                    if orgProfile.record?.revoked == true, let organization = orgProfile.profile?.organizationName {
                        Text("\(organization) removed this phone from its office. To pair it again, leave \(organization) first: go to Settings › Organisation › \(organization) and choose Remove Profile under Leave \(organization). Then pair it from a new code.")
                    } else {
                        Text("Review the desktop identity and verify its administrator-signed binding before this phone can connect.")
                    }
                }
            }
            #endif

            // ──────────────── Vault selection
            if enabled {
                let vaults = jobVaults.decision()
                Section {
                    // The list below is the choice, so these give only the other ways forward.
                    JobVaultStatusRows(sheet: $vaultSheet)
                    ForEach(jobVaults.listedManifests(), id: \.id) { manifest in
                        let unlocked = VaultRegistry.shared.isUnlocked(manifest)
                        Button {
                            jobVaults.choose(manifest.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(manifest.name)
                                        .foregroundStyle(.primary)
                                    Text("v\(manifest.version) — \(manifest.files.count) reference files")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let note = vaultNote(manifest.id, vaults) {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if vaults.choice == manifest.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(AppAccent.color)
                                } else if !unlocked {
                                    Text("Locked")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(!vaults.allows(manifest.id) || vaults.choiceIsLocked)
                        .accessibilityAddTraits(vaults.choice == manifest.id ? .isSelected : [])
                    }
                    if vaults.choiceIsLocked { ManagedLockNote(organization: ManagedLockReason.organization) }
                    if vaults.phone == .solo {
                        NavigationLink("Reference vaults") { ReferenceVaultsView() }
                            .accessibilityIdentifier("fieldAssist.referenceVaults")
                    }
                } header: {
                    Text("Default Vault")
                        .jobVaultSheets($vaultSheet)
                } footer: {
                    Text("Used for new jobs. An active job keeps its original vault until you finish it.")
                }

                // ──────────────── Reference file editing
                Section {
                    ForEach(referenceVaults, id: \.id) { manifest in
                        NavigationLink {
                            VaultFilesEditorView(vaultId: manifest.id, title: manifest.name)
                        } label: {
                            Label("\(manifest.name) — \(manifest.files.count) files", systemImage: "doc.text")
                        }
                        .swipeActions(edge: .leading) {
                            if VaultExporter.isExportable(manifest) {
                                Button {
                                    exportVault(manifest)
                                } label: {
                                    Label("Export", systemImage: "square.and.arrow.up")
                                }
                                .tint(AppAccent.color)
                            }
                        }
                    }
                } header: {
                    Text("Reference Files")
                } footer: {
                    Text("Edit a vault's grounding references in-app — edits write to a private overlay and never touch the bundled baseline. Swipe a free or imported vault to export it with your edits; paid bundled packs can't be exported. An export leaves the manuals on this phone and lists them as files to supply.")
                }

                // ──────────────── Manual search (Plan IV P4, Plan KQ P2)
                //
                // Three models, each falling back to the next until its own is on the phone;
                // changing re-indexes the manuals once in the background, and search keeps the old
                // index until the new one is complete.
                // Plan KQ P2b: an organisation may pin the model. The choice is then read-only (and
                // hidden from the technician), but a pinned Search-trained can still be downloaded.
                let searchModelPresentation = adminGate.presentation(.key(.organizationManualSearchModel))
                Section {
                    if Config.organizationManualSearchModel == nil {
                        Picker("Search with", selection: $manualSearchModel) {
                            Text("Standard").tag(ManualSearchModel.standard)
                            Text("Smarter").tag(ManualSearchModel.smarter)
                            Text("Search-trained").tag(ManualSearchModel.searchTrained)
                        }
                        .onChange(of: manualSearchModel) { _, choice in
                            Config.fieldAssistManualSearchModel = choice
                            reindexManualsForSearchModel()
                        }
                    } else if searchModelPresentation.isShown {
                        LabeledContent("Search with", value: manualSearchModel.label)
                        ManagedLockNote(organization: ManagedLockReason.organization)
                    }
                    if manualSearchModel == .searchTrained {
                        searchModelRow
                    }
                } header: {
                    Text("Manual Search")
                } footer: {
                    Text(manualSearchFooter)
                }
                .onAppear { searchModelDownloader.refreshState() }

                // One collapsible row per trade, holding its switch and its own settings.
                tradeSection

                // ──────────────── Wake word
                //
                // On a job the wake word is the whole interface — gloves on, hands full — and it
                // was previously only visible two screens away, under two different settings that
                // both govern it. This row says what the glasses are listening for and opens the
                // one that owns it.
                Section {
                    if wakeWordEditable {
                        NavigationLink {
                            wakeWordDestination
                        } label: {
                            wakeWordLabel
                        }
                    } else {
                        wakeWordLabel
                            .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Voice")
                } footer: {
                    Text(wakeWordFooter)
                }

                // ──────────────── Offline sync (Plan T)
                Section {
                    NavigationLink {
                        SyncStatusView(engine: appState.syncEngine, reachability: appState.reachability)
                    } label: {
                        Label("Field Sync", systemImage: "arrow.triangle.2.circlepath")
                    }
                } footer: {
                    Text("Work done without signal is saved on the device and syncs automatically when you're back online. Tap to see what's queued.")
                }

                // ──────────────── Session mode
                Section {
                    Picker("Mode", selection: $defaultMode) {
                        Text("AI-Only").tag("ai_only")
                        Text("Human-Assisted (v2)").tag("human_assisted").disabled(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Default Session Mode")
                } footer: {
                    Text("AI-Only uses the vault to ground responses. Human-Assisted brings a remote expert into the session — coming in v2.")
                }

                Section {
                    Picker("Billing basis", selection: $billingBasis) {
                        ForEach(FieldAssistBillingBasis.allCases, id: \.rawValue) { basis in
                            Text(basis.label).tag(basis.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    if billingBasis == FieldAssistBillingBasis.units.rawValue {
                        Stepper("\(minutesPerBillingUnit) minute\(minutesPerBillingUnit == 1 ? "" : "s") per unit",
                                value: $minutesPerBillingUnit, in: 1...240)
                    }
                } header: {
                    Text("Time Billing")
                } footer: {
                    if billingBasis == FieldAssistBillingBasis.units.rawValue {
                        Text("Partial units round up, with a minimum of one unit after any recorded work. Applied to new jobs; the exact time remains in the record.")
                    } else {
                        Text("Reports show the exact recorded active time. Applied to new jobs.")
                    }
                }

                // ──────────────── Named experts (Plan KM P0)
                Section {
                    NavigationLink {
                        FieldAssistExpertsView()
                    } label: {
                        Label("Experts", systemImage: "person.2.badge.gearshape")
                    }
                } footer: {
                    Text("The people \u{201C}get me a furnace expert\u{201D} and \u{201C}call Sam\u{201D} reach on a job. With none listed, asking for an expert notifies the expert pool.")
                }

                // ──────────────── Expert escalation
                Section {
                    if Config.hipaaMode {
                        Label(ExpertStreamMedicalPolicy.refusalMessage, systemImage: "lock.shield")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Stream transport", selection: Binding(
                        get: { Config.expertStreamTransport },
                        set: { Config.setExpertStreamTransport($0) }
                    )) {
                        ForEach(ExpertStreamKind.allCases, id: \.self) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                } header: {
                    Text("Expert Stream Transport")
                } footer: {
                    #if AVENKIN_PHONE_ONLY
                    Text("How your view reaches the expert. MJPEG streams one-way video to a browser viewer through a relay you run. WebRTC is peer-to-peer with two-way audio and needs a signaling URL (and TURN for cross-network use) configured below.")
                    #else
                    Text("How the glasses view reaches the expert. MJPEG streams one-way video to a browser viewer through a relay you run. WebRTC is peer-to-peer with two-way audio and needs a signaling URL (and TURN for cross-network use) configured below.")
                    #endif
                }

                if Config.expertStreamTransport == .mjpeg {
                    Section {
                        webrtcField("Relay URL", "wss://relay.example/ws",
                                    { Config.webRTCSignalingURL }, { Config.setWebRTCSignalingURL($0) })
                        webrtcField("Viewer link base", "https://relay.example/view",
                                    { Config.webRTCViewerBaseURL }, { Config.setWebRTCViewerBaseURL($0) })
                    } header: {
                        Text("MJPEG Relay")
                    } footer: {
                        Text("Required for MJPEG. The app ships with no relay, so run your own and enter it here — video goes only to that server. The relay URL is the WebSocket the phone pushes JPEG frames to; the viewer link base is the page the expert opens, with the room code added to it.")
                    }
                }

                if Config.expertStreamTransport == .meetingLink {
                    Section {
                        webrtcField("Meeting URL", String(localized: "https://zoom.us/j/… or Teams/Meet/Whereby"), { Config.expertMeetingURL }, { Config.setExpertMeetingURL($0) })
                    } header: {
                        Text("Meeting Link")
                    } footer: {
                        Text("Zero-infrastructure: on escalation the technician's device opens this meeting and the expert is paged the same link. Your meeting tool (Zoom/Teams/Meet/Whereby) hosts the call — nothing for you to run.")
                    }
                }

                if Config.expertStreamTransport == .webrtc {
                    Section {
                        webrtcField("Signaling URL", "wss://signal.example/ws", { Config.expertSignalingURL }, { Config.setExpertSignalingURL($0) })
                        webrtcField("STUN", "stun:…", { Config.expertStunURL }, { Config.setExpertStunURL($0) })
                        webrtcField("TURN", String(localized: "turn:… (optional)"), { Config.expertTurnURL }, { Config.setExpertTurnURL($0) })
                        webrtcField("TURN user", String(localized: "username"), { Config.expertTurnUsername }, { Config.setExpertTurnUsername($0) })
                        webrtcField("TURN secret", String(localized: "credential"), { Config.expertTurnCredential }, { Config.setExpertTurnCredential($0) })
                    } header: {
                        Text("WebRTC Connection")
                    } footer: {
                        #if AVENKIN_PHONE_ONLY
                        Text("Required for WebRTC. The signaling server relays SDP/ICE between this phone and the expert's browser. TURN is needed when peers are on different networks (e.g. cellular).")
                        #else
                        Text("Required for WebRTC. The signaling server relays SDP/ICE between the glasses and the expert's browser. TURN is needed when peers are on different networks (e.g. cellular).")
                        #endif
                    }
                }

                Section {
                    TextField("https://hooks.slack.com/…", text: Binding(
                        get: { Config.expertWebhookURL },
                        set: { Config.setExpertWebhookURL($0) }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                } header: {
                    Text("Expert Escalation Webhook")
                } footer: {
                    Text("Optional. When a technician escalates, the expert pool is paged with the live join URL via this Slack-compatible webhook (in addition to an on-device notification).")
                }

                // ──────────────── Directions and the brief (Plan FO P3c)
                Section {
                    Picker("Maps app", selection: $preferredMapsApp) {
                        ForEach(MapsApp.allCases, id: \.rawValue) { app in
                            Text(app.label).tag(app.rawValue)
                        }
                    }
                    Toggle("Brief the next job when CarPlay connects", isOn: $briefOnCarPlayConnect)
                } header: {
                    Text("On the Way to a Job")
                } footer: {
                    Text("\u{201C}Take me there\u{201D} opens this app with directions to the job's address. If it isn't installed, Apple Maps is used and you're told so. The brief is always one tap or one sentence away; switching it on here also reads it when the car connects.")
                }

                // ──────────────── Record experience (Plan IM P1)
                if appState.experienceRecorder.verdict.isOffered {
                    Section {
                        NavigationLink {
                            ExperienceRecorderView(
                                recorder: appState.experienceRecorder, store: .shared,
                                openJob: sessionService.activeSession.map { session in
                                    session.jobReference.flatMap { $0.isEmpty ? nil : String(localized: "Job \($0)") }
                                        ?? String(localized: "Open job")
                                })
                        } label: {
                            Label("Record experience", systemImage: "mic")
                        }
                        NavigationLink {
                            ExperienceRecorderView(
                                recorder: appState.experienceRecorder, store: .shared,
                                openJob: sessionService.activeSession.map { session in
                                    session.jobReference.flatMap { $0.isEmpty ? nil : String(localized: "Job \($0)") }
                                        ?? String(localized: "Open job")
                                },
                                initialKind: .site)
                        } label: {
                            Label(ExperienceRecorderCopy.siteTitle, systemImage: "house")
                        }
                    } header: {
                        Text("Your Experience")
                    } footer: {
                        Text("Record what you already know about a machine, one case per recording, or about a site's units and how they connect, for your team to review. Also in the Jobs list, and on CarPlay.")
                    }
                }

                // ──────────────── Job reports (Plan EM P2)
                jobReportSection

                // ──────────────── Active session
                Section("Active Session") {
                    if let session = sessionService.activeSession {
                        let vault = VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vault).font(.headline)
                            if let asset = session.assetId {
                                Text("Asset: \(asset)").font(.caption).foregroundStyle(.secondary)
                            }
                            Text("Started: \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Status: \(session.outcome.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        equipmentRows

                        taskRows

                        HStack {
                            Button(session.pausedAt == nil ? "Pause" : "Resume") {
                                if session.pausedAt == nil {
                                    _ = try? sessionService.pauseSession()
                                } else {
                                    _ = try? sessionService.resumeSession()
                                }
                            }
                            .buttonStyle(.bordered)

                            Spacer()

                            Button("End Session", role: .destructive) {
                                _ = try? sessionService.endSession(outcome: .resolved)
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        Text("No active session.")
                            .foregroundStyle(.secondary)
                    }
                }

                // ──────────────── Manual start (debug aid)
                if !sessionService.isSessionActive {
                    Section("Start Session") {
                        if let vaultId = vaults.selection.vaultId {
                            LabeledContent("Vault", value: jobVaults.name(vaultId))
                        }
                        Button("Start Default Session") {
                            if let vaultId = vaults.selection.vaultId {
                                startDefaultSession(vaultId)
                            } else {
                                choosingSessionVault = true
                            }
                        }
                        .disabled(vaults.selection.isBlocked)
                        .jobVaultPicker(isPresented: $choosingSessionVault, onChoose: startDefaultSession)
                    }
                }

                // ──────────────── History
                Section("Recent Sessions") {
                    if sessionService.history.isEmpty {
                        Text("No prior sessions.").foregroundStyle(.secondary)
                    } else {
                        ForEach(sessionService.history.prefix(5), id: \.id) { session in
                            let vault = VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId
                            VStack(alignment: .leading, spacing: 2) {
                                Text(vault).font(.subheadline)
                                Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) — \(session.outcome.displayName) — \(WorkRecord.billingSummary(seconds: session.billableSeconds, basis: session.billingBasis, minutesPerUnit: session.minutesPerBillingUnit))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Field Assist")
        .sheet(isPresented: $showingOrgKeyEntry, onDismiss: {
            // Acted on only once the entry sheet has gone, so the organisation's review sheet is not
            // asked to present over it — as on the welcome page.
            guard let outcome = orgEntryOutcome else { return }
            orgEntryOutcome = nil
            switch outcome {
            case .licence(let code): enterOrganisationLicence(code)
            case .scanned(let code): appState.openScannedOrganisationCode(code)
            }
        }) {
            OrgKeyEntrySheet(service: appState.orgEnrolment,
                             title: orgProfile.isManaged ? "Move to Another Company" : "Set Up with Your Company") {
                orgEntryOutcome = $0
            }
        }
        #if AVENKIN_OFFICE_TRANSPORT
        .sheet(isPresented: $showingOfficePairing) { OfficePairingSheet(field: appState.officeField) }
        #endif
        .fileImporter(isPresented: $showingOfficeSetupImporter,
                      allowedContentTypes: [UTType(exportedAs: OfficeSetupPackage.typeIdentifier), .json]) { result in
            switch result {
            case .failure:
                officeImportError = String(localized: "Couldn't open the Avenkin Office setup file. Try selecting it again.")
            case .success(let url):
                Task {
                    do {
                        let bytes = try await Task.detached {
                            let access = url.startAccessingSecurityScopedResource()
                            defer { if access { url.stopAccessingSecurityScopedResource() } }
                            let handle = try FileHandle(forReadingFrom: url)
                            defer { try? handle.close() }
                            return try handle.read(upToCount: OfficeSetupPackage.maximumBytes + 1) ?? Data()
                        }.value
                        appState.orgEnrolment.openOfficePackageFile(bytes)
                    } catch {
                        officeImportError = String(localized: "Couldn't read the Avenkin Office setup file. Try selecting it again.")
                    }
                }
            }
        }
        .alert("Setup file", isPresented: Binding(
            get: { officeImportError != nil },
            set: { if !$0 { officeImportError = nil } })) {
            Button("OK") { officeImportError = nil }
        } message: {
            Text(officeImportError ?? "")
        }
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear {
            technicianName = Config.technicianDisplayName
            technicianFullName = Config.technicianFullName
            technicianID = Config.technicianID
            delivery = Config.deliverySettings
            emailRecipientsText = delivery.emailRecipients.joined(separator: ", ")
            messageRecipientsText = delivery.messageRecipients.joined(separator: ", ")
            refreshUnsentCount()
            license.loadStored()
            // The switch is the wearer's choice and is never written from an entitlement read. A
            // lapse already locks Field Assist through `Config.fieldAssistActive` (switched on AND
            // entitled); writing `false` here turned one empty StoreKit read after a new install
            // into a switch that stayed off once the subscription came back.
            // `FieldAssistSwitchGuardTests` fails on any such write.
        }
        .task {
            if store.hasCheckedEntitlements { await store.checkSubscriptionStatus() }
            await store.loadProducts()
        }
        .onChange(of: store.isFieldAssistPurchased) { _, _ in
            ScriptModelAssets.shared.prepareForManualsIfInUse()
        }
        .onChange(of: sessionService.lastDeliveryCancelled) { _, _ in refreshUnsentCount() }
        .onChange(of: sessionService.activeSession?.id) { _, _ in refreshUnsentCount() }
        .sheet(item: $sendPlan, onDismiss: stageChosenReport) { plan in
            ReportSendSheet(
                plan: plan,
                onContinue: { choice in
                    chosenSend = (plan, choice)
                    sendPlan = nil
                },
                onCancel: { sendPlan = nil })
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
        }
        .sheet(isPresented: Binding(get: { readBack != nil }, set: { if !$0 { readBack = nil } })) {
            readBackSheet
        }
        .alert("Export failed", isPresented: .constant(exportError != nil)) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .alert("Can't send that report", isPresented: .constant(deliveryError != nil)) {
            Button("OK") { deliveryError = nil }
        } message: {
            Text(deliveryError ?? "")
        }
    }

    // ──────────────── Vaults (Plan NN)

    private func startDefaultSession(_ vaultId: String) {
        let mode = FieldSession.Mode(rawValue: defaultMode) ?? .aiOnly
        _ = try? sessionService.startSession(vaultId: vaultId, assetId: nil, mode: mode)
    }

    /// Why a vault in the Default Vault list is there, or in use, when that isn't plain.
    private func vaultNote(_ id: String, _ vaults: JobVaultPolicy.Decision) -> String? {
        if vaults.isWorkedOut, vaults.selection.vaultId == id {
            return String(localized: "Used for new jobs, as the only vault available")
        }
        // A built-in vault kept on a company phone because it was chosen there (decision 4).
        if vaults.phone.usesCompanyRules, vaults.choice == id, JobVaults.source(id) == .builtIn,
           orgProfile.companyDefaultVaultId != id {
            return String(localized: "Chosen on this phone")
        }
        return nil
    }

    /// The vaults whose files are edited here: those listed for jobs, and the open job's own.
    /// Personal Notes and the Health Vault have editors of their own in Settings.
    private var referenceVaults: [VaultManifest] {
        var vaults = jobVaults.listedManifests()
        if let open = sessionService.activeSession?.vaultId, !vaults.contains(where: { $0.id == open }),
           let manifest = VaultRegistry.shared.manifest(id: open) {
            vaults.append(manifest)
        }
        return vaults.filter { VaultRegistry.shared.isUnlocked($0) }
    }

    // ──────────────── Trade
    //
    // Each trade adds its tiles to the Field Assist grid. Until the technician chooses, the
    // organisation's default and then the default vault's declared trades decide; the section says
    // which, and the toggles stay as that layer set them until "Use My Own Choice".
    /// What the organisation and the vault say, ignoring the technician's own choice.
    private var inheritedTrades: FieldTradeSelection {
        FieldTradeResolver.resolve(explicit: nil,
                                   organization: FieldTradeSetting.organizationDefault(),
                                   vault: FieldTradeSetting.vaultDeclaredTrades(vaultId: jobVaults.settledVaultId))
    }

    private var tradesInForce: FieldTradeSelection {
        guard let explicit = FieldTradeSetting.decode(tradesStored) else { return inheritedTrades }
        return FieldTradeResolver.resolve(explicit: explicit, organization: nil, vault: nil)
    }

    private func tradeBinding(_ trade: FieldTrade, in selection: FieldTradeSelection) -> Binding<Bool> {
        Binding(
            get: { selection.contains(trade) },
            set: { on in
                var trades = selection.trades.filter { $0 != trade }
                if on { trades.append(trade) }
                tradesStored = FieldTradeSetting.encode(trades)
            })
    }

    /// The trades a vault this phone can open declares — for the rows' order and which open first.
    private var ownedTrades: [FieldTrade] {
        let registry = VaultRegistry.shared
        return FieldTradeAccordion.ownedTrades(unlockedVaults: jobVaults.listedManifests()
            .filter { registry.isUnlocked($0) }
            .map { (id: $0.id, trades: $0.trades) })
    }

    private func tradeExpandedBinding(_ trade: FieldTrade, defaults: Set<FieldTrade>) -> Binding<Bool> {
        Binding(
            get: { (expandedTrades ?? defaults).contains(trade) },
            set: { open in
                var expanded = expandedTrades ?? defaults
                if open { expanded.insert(trade) } else { expanded.remove(trade) }
                expandedTrades = expanded
            })
    }

    private var tradeSection: some View {
        let selection = tradesInForce
        let inherited = selection.source == .organization || selection.source == .vault
        let rows = FieldTradeAccordion.rows(activeTrades: selection.trades, ownedTrades: ownedTrades)
        let openByDefault = FieldTradeAccordion.initiallyExpanded(rows)
        return Section {
            ForEach(rows) { row in
                DisclosureGroup(isExpanded: tradeExpandedBinding(row.trade, defaults: openByDefault)) {
                    Toggle("Use this trade", isOn: tradeBinding(row.trade, in: selection))
                        .disabled(inherited)
                        .accessibilityLabel(Text(verbatim: row.trade.title))
                        .accessibilityIdentifier("fieldAssist.trade.\(row.trade.rawValue)")
                    tradeSettings(row)
                } label: {
                    HStack {
                        Text(verbatim: row.trade.title)
                        Spacer()
                        Text(row.isOn ? "On" : "Off")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .accessibilityIdentifier("fieldAssist.tradeGroup.\(row.trade.rawValue)")
            }
            if inherited {
                Button("Use My Own Choice") { tradesStored = FieldTradeSetting.encode(selection.trades) }
            } else if selection.source == .technician {
                switch inheritedTrades.source {
                case .organization:
                    Button("Use Organisation's Choice") { tradesStored = nil }
                case .vault:
                    Button("Use Vault's Trades") { tradesStored = nil }
                case .technician, .none:
                    EmptyView()
                }
            }
        } header: {
            Text("Trades")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                switch selection.source {
                case .organization: Text("Set by your organisation.")
                case .vault: Text("From your vault.")
                case .technician, .none: EmptyView()
                }
                Text("Each trade adds its tiles to the Field Assist grid, after the job tiles. While a trade is on, the tools and settings of the trades that are off are hidden. Open a trade to see its settings.")
            }
        }
    }

    /// What a trade adds, and its own settings while they are offered.
    @ViewBuilder
    private func tradeSettings(_ row: FieldTradeAccordion.Row) -> some View {
        switch row.trade {
        case .refrigerationHVAC:
            tradeNote("Adds Read Gauges and P-T Lookup to the Field Assist grid.")
            if row.showsSettings {
                refrigerationUnitsRows
            } else {
                tradeNote("Its settings show while this trade is on.")
            }
        case .electrical:
            tradeNote("Adds no tiles or settings of its own yet.")
        }
    }

    private func tradeNote(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    // ──────────────── Refrigeration units (Plan IS P1)
    //
    // Gauge, superheat and subcooling answers are rendered in these; readings in any unit are
    // still understood. Until the technician picks, the App Store region decides, and the
    // note under the pickers says what that default is. They sit inside the trade's row.
    private var refrigerationUnitsInForce: RefrigerationUnits {
        RefrigerationUnits.effective(stored: refrigerationUnitsStored,
                                     storefront: MarketAvailability.shared.storefront)
    }

    private func refrigerationUnitsBinding<Value>(
        _ keyPath: WritableKeyPath<RefrigerationUnits, Value>
    ) -> Binding<Value> {
        Binding(
            get: { refrigerationUnitsInForce[keyPath: keyPath] },
            set: { value in
                var units = refrigerationUnitsInForce
                units[keyPath: keyPath] = value
                refrigerationUnitsStored = units.encoded
            })
    }

    /// The units rows, inside the Refrigeration & HVAC trade's row.
    @ViewBuilder
    private var refrigerationUnitsRows: some View {
        Picker("Pressure", selection: refrigerationUnitsBinding(\.pressure)) {
            ForEach(RefrigerationUnits.Pressure.allCases) { unit in
                Text(verbatim: unit.gaugeLabel).tag(unit)
            }
        }
        Picker("Temperature", selection: refrigerationUnitsBinding(\.temperature)) {
            ForEach(RefrigerationUnits.Temperature.allCases) { unit in
                Text(verbatim: unit.label).tag(unit)
            }
        }
        Picker("Refrigerant quantity", selection: refrigerationUnitsBinding(\.mass)) {
            ForEach(RefrigerationUnits.Mass.allCases) { unit in
                Text(verbatim: unit.label).tag(unit)
            }
        }
        if RefrigerationUnits(encoded: refrigerationUnitsStored) != nil {
            Button("Use Region Defaults") { refrigerationUnitsStored = "" }
        }
        tradeNote("Gauge readings, superheat and subcooling are answered in these units, and readings in any unit are still understood. Your region's default is \(RefrigerationUnitsSetting.regionDefault.spokenList).")
    }

    // MARK: - Job reports (where the finished record goes)

    /// Recipients, the organisation's endpoint, and which channels a report may use.
    ///
    /// Local for now. These are the organisation's call rather than each technician's — site data
    /// usually is — and an organisation profile is where they will come from; the merge rule is
    /// already written (`DeliverySettings.applying(organisation:)`), so this screen becomes the
    /// override rather than the source.
    /// "Which one are you?" was confirmed for the Workiz key the company set: the name and ID are
    /// set once, and only an administrator session changes them.
    private var workizPinsIdentity: Bool {
        appState.workizConnection.technicianPinned && !(adminGate.isSessionLive || adminGate.isAdministratorPhone)
    }

    @ViewBuilder
    private var jobReportSection: some View {
        Section {
            // JQ: report identity stays visible when the profile locks it. The short name
            // keeps FP's existing author key.
            let namePresentation = adminGate.presentation(.key(.technicianDisplayName))
            if namePresentation.isShown || PolicyEnvelope.isLocked(.technicianDisplayName) {
                TextField("Short name", text: $technicianName)
                    .textContentType(.name)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Short name")
                    .disabled(!namePresentation.isEditable)
                    .onChange(of: technicianName) { _, value in
                        Config.technicianDisplayName = value
                    }
                    .onSubmit { technicianName = Config.technicianDisplayName }
                if !namePresentation.isEditable {
                    ManagedLockNote(organization: ManagedLockReason.organization)
                }
            }
            TextField("Full name", text: $technicianFullName)
                .textContentType(.name)
                .autocorrectionDisabled()
                .disabled(!adminGate.presentation(.key(.technicianFullName)).isEditable || workizPinsIdentity)
                .onChange(of: technicianFullName) { _, value in Config.technicianFullName = value }
                .onSubmit { technicianFullName = Config.technicianFullName }
            if PolicyEnvelope.isLocked(.technicianFullName) {
                ManagedLockNote(organization: ManagedLockReason.organization)
            }
            TextField("Technician ID", text: $technicianID)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(!adminGate.presentation(.key(.technicianID)).isEditable || workizPinsIdentity)
                .onChange(of: technicianID) { _, value in Config.technicianID = value }
                .onSubmit { technicianID = Config.technicianID }
            if PolicyEnvelope.isLocked(.technicianID) {
                ManagedLockNote(organization: ManagedLockReason.organization)
            }
            if workizPinsIdentity {
                Text("Your name and technician ID were set from Workiz. Ask your administrator to change them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            TextField("office@example.com, dispatch@example.com", text: $emailRecipientsText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .onChange(of: emailRecipientsText) { _, value in
                    delivery.emailRecipients = Self.recipients(from: value)
                    Config.setDeliverySettings(delivery)
                }
            TextField("+64 21 000 000", text: $messageRecipientsText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.phonePad)
                .onChange(of: messageRecipientsText) { _, value in
                    delivery.messageRecipients = Self.recipients(from: value)
                    Config.setDeliverySettings(delivery)
                }
        } header: {
            Text("Job Reports")
        } footer: {
            Text("Your name is who a team learning you file is filed under; left empty, the phone's name is used. Below it, where a finished job report goes when nobody names anybody: the first line is email, the second is Messages; separate several with commas. Saying \u{201C}send the job report to base\u{201D} fills the composer in and you tap Send.")
        }

        Section {
            TextField("https://ops.example.com/job-reports", text: Binding(
                get: { delivery.endpoint },
                set: { delivery.endpoint = $0; Config.setDeliverySettings(delivery) }))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField("Bearer token (optional)", text: Binding(
                get: { delivery.endpointToken },
                set: { delivery.endpointToken = $0; Config.setDeliverySettings(delivery) }))
        } header: {
            Text("Office Endpoint")
        } footer: {
            Text("Optional. With an endpoint set, job records and parts requests are posted there through the offline queue — no tap needed — and retried until they arrive. The token is kept in the Keychain, never in preferences.")
        }

        Section {
            ForEach(DeliveryChannel.allCases) { channel in
                Toggle(channel.label, isOn: Binding(
                    get: { delivery.allowedChannels.contains(channel) },
                    set: { allowed in
                        if allowed { delivery.allowedChannels.insert(channel) }
                        else { delivery.allowedChannels.remove(channel) }
                        Config.setDeliverySettings(delivery)
                    }))
                    .tint(AppAccent.color)
                    .disabled(channel == .endpoint && !delivery.hasEndpoint)
            }
        } header: {
            Text("Allowed Channels")
        } footer: {
            Text("Which routes a job report may leave by. Site data is the organisation's call — switch a channel off and the assistant refuses it out loud and names the ones that are allowed. The endpoint becomes available once one is configured above.")
        }
    }

    /// "office@x, dispatch@y" → two recipients; blank entries are dropped rather than stored.
    static func recipients(from raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Tasks (what was recommended, decided and done)

    /// The job's tasks on the session card, with the read-back and the report button beside them.
    /// P1 recorded all of this and showed none of it; a wrong decision needs a screen to be seen on.
    @ViewBuilder
    private var taskRows: some View {
        let model = TaskSectionModel(host: sessionService, unsentCount: unsentRecordCount)
        let rows = model.rows

        HStack {
            Text(rows.isEmpty ? "Tasks" : "Tasks — \(model.headline)")
                .font(.subheadline)
            Spacer()
        }

        if rows.isEmpty {
            Text(model.emptyMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(rows) { row in
                Button {
                    expandedTaskId = (expandedTaskId == row.id) ? nil : row.id
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.title)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(row.statusLabel)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                                .foregroundStyle(.secondary)
                        }
                        if let evidence = row.evidence {
                            Text(evidence).font(.caption).foregroundStyle(.secondary)
                        }
                        if expandedTaskId == row.id {
                            if row.isOperatorAdded {
                                Text("Added by the technician").font(.caption).foregroundStyle(.secondary)
                            }
                            if let why = row.why {
                                Text("Why: \(why)").font(.caption).foregroundStyle(.secondary)
                            }
                            if let procedure = row.procedureLine {
                                Text(procedure).font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(row.parts, id: \.self) { part in
                                Text("Part: \(part)").font(.caption).foregroundStyle(.secondary)
                            }
                            if let note = row.completionNote {
                                Text("Note: \(note)").font(.caption).foregroundStyle(.secondary)
                            }
                            if let citation = row.citation {
                                Text("Cited \(citation)").font(.caption).foregroundStyle(.secondary)
                            }
                            if let safety = row.safetyNote {
                                Text(safety).font(.caption).foregroundStyle(OGTheme.warnLabel)
                            }
                        }
                    }
                }
            }
        }

        if let unsent = model.unsentLine {
            Text(unsent)
                .font(.caption)
                .foregroundStyle(OGTheme.warnLabel)
        }

        HStack {
            Button("Read back the job") {
                let model = TaskSectionModel(host: sessionService)
                readBack = model.readBack
                if let speech = model.readBackSpeech {
                    Task { await appState.speechService.speak(speech, source: .readAloud) }
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)

            Spacer()

            Button("Send report…") { sendReport() }
                .buttonStyle(.bordered)
                .font(.subheadline)
        }
    }

    /// The read-back on screen as well as in the ear — a technician confirms what they can see.
    @ViewBuilder
    private var readBackSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array((readBack ?? []).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("The job so far")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { readBack = nil }
                }
            }
        }
    }

    private func refreshUnsentCount() {
        guard let id = sessionService.activeSession?.id else {
            unsentRecordCount = 0
            return
        }
        unsentRecordCount = QueuedRecordRows.outstandingCount(
            in: appState.offlineQueue.all(limit: 200), sessionId: id)
    }

    /// Stage the default delivery — the same route the spoken "send the job report" takes, so the
    /// button and the sentence cannot end up doing different things.
    private func sendReport() {
        guard sessionService.workRecord() != nil else { return }
        let policy = DeliveryPolicy(settings: Config.deliverySettings)
        guard let channel = policy.defaultChannel else {
            deliveryError = String(localized: "No channel is allowed for job reports. Set one up under Job Reports above.")
            return
        }
        switch policy.decide(channel: channel) {
        case .refused(let reason):
            deliveryError = reason
        case .allowed(let recipients):
            // Who it is for and whether the conversation goes with it, first (Plan HD).
            sendPlan = ReportSendPlan.make(channel: channel, recipients: recipients)
        }
    }

    /// The send sheet has gone: stage the report with what was chosen on it, if anything was.
    private func stageChosenReport() {
        guard let chosen = chosenSend else { return }
        chosenSend = nil
        guard let record = sessionService.workRecord() else { return }
        let delivery = sessionService.reportDelivery(
            for: chosen.plan.channel,
            canSendAttachments: chosen.plan.canSendAttachments,
            recipients: chosen.plan.recipients,
            transcriptChoice: chosen.choice)
        sessionService.stageDelivery(DeliveryRequest.make(
            record: record, channel: chosen.plan.channel, recipients: chosen.plan.recipients,
            attachments: delivery.attachments,
            clipPlan: delivery.clipPlan, clipItems: delivery.clipItems,
            transcript: delivery.transcript))
    }

    // MARK: - Equipment (the machine the session is working on)

    /// The active machine on the session card: the model token, its heading, where the
    /// recognition came from and when — plus one tap to correct it and one to forget it. A vault
    /// whose core names no models draws nothing here at all.
    @ViewBuilder
    private var equipmentRows: some View {
        let equipment = EquipmentSectionModel(host: sessionService)
        switch equipment.state {
        case .unavailable:
            EmptyView()

        case .unset(let choices):
            equipmentPicker(equipment, choices: choices) {
                Label("Set equipment", systemImage: "barcode.viewfinder")
                    .font(.subheadline)
            }

        case .identified(let detail, let choices):
            Button {
                equipmentExpanded.toggle()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Equipment: \(detail.model)")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        if equipmentExpanded {
                            Text(detail.heading)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(detail.provenance)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: equipmentExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Equipment \(detail.model), \(detail.provenance). Tap for details.")

            HStack {
                equipmentPicker(equipment, choices: choices) {
                    Text("Change").font(.subheadline)
                }
                Spacer()
                Button("Clear", role: .destructive) { equipment.clear() }
                    .font(.subheadline)
            }
        }
    }

    /// The vault's own model headings, as a menu. Selecting one records it as picked on the phone.
    @ViewBuilder
    private func equipmentPicker<Content: View>(
        _ equipment: EquipmentSectionModel,
        choices: [EquipmentSectionModel.Choice],
        @ViewBuilder label: () -> Content
    ) -> some View {
        Menu {
            ForEach(choices) { choice in
                Button {
                    equipment.select(choice)
                } label: {
                    if choice.isActive {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(choice.name)
                    }
                }
            }
        } label: {
            label()
        }
    }

    private func exportVault(_ manifest: VaultManifest) {
        do {
            let url = try VaultExporter.export(id: manifest.id)
            shareItem = ShareItem(items: [url])
        } catch {
            exportError = error.localizedDescription
        }
    }

    // MARK: - Entitlement UI

    /// IAP identifiers a Field Assist entitlement unlocks (mirror of VaultRegistry's gating cases).
    private static let fieldAssistIAPs: Set<String> = ["field_assist_refrigeration", "field_assist_it", "field_assist_electrical", "enterprise"]

    /// Field-Assist-gated vaults, for the locked preview surface: those this phone lists, with the
    /// reference vaults on a Solo phone. A lapse doesn't bring the built-in vaults back to a company
    /// phone (Plan NN §2).
    private var fieldAssistVaults: [VaultManifest] {
        jobVaults.previewManifests().filter { manifest in
            guard let iap = manifest.gating.iap else { return false }
            return Self.fieldAssistIAPs.contains(iap)
        }
    }

    private var entitlementState: FieldAssistEntitlementStatus.State {
        let nonRenewing = [store.fieldAssistSubscription, store.myManualsSubscription]
            .compactMap { $0 }.filter { !$0.willAutoRenew }.map(\.productId)
        return FieldAssistEntitlementStatus.make(decision: FieldAssistEntitlement.shared.decision(),
                                                 nonRenewingProductIDs: Set(nonRenewing))
    }

    @ViewBuilder
    private var entitlementPaywall: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(FieldAssistPaywallCopy.poweredBy)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Label(FieldAssistPaywallCopy.locked, systemImage: "lock.fill")
                    .font(.headline)
                Text(FieldAssistPaywallCopy.lockedDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                switch entitlementState {
                case .expired(let date):
                    if license.activeLicense != nil || UserDefaults.standard.string(forKey: LicenseService.storageKey) != nil {
                        Text(FieldAssistPaywallCopy.renewLicense)
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                        removeStoredCodeButton
                    } else {
                        Text(FieldAssistPaywallCopy.subscriptionLapsed)
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                        Text("Lapsed \(date.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                case .seatUnavailable(let hold):
                    Text(hold.message)
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                case .unverifiableLicense:
                    Text(FieldAssistPaywallCopy.unverifiable)
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                    removeStoredCodeButton
                default:
                    EmptyView()
                }
            }
        }

        if !fieldAssistVaults.isEmpty {
            Section {
                ForEach(fieldAssistVaults, id: \.id) { manifest in
                    NavigationLink {
                        VaultFilesEditorView(vaultId: manifest.id, title: manifest.name)
                    } label: {
                        Label("\(manifest.name) — \(manifest.files.count) files", systemImage: "eye")
                    }
                }
            } header: {
                Text("Preview Vaults")
            } footer: {
                Text("Browse the reference content read-only. Unlocking lets you edit it, run grounded sessions, and export.")
            }
        }

        licenseEntrySection

        Section {
            purchaseRow(store.fieldAssistMonthlyProduct, title: String(localized: "Monthly"), subtitle: String(localized: "Cancel anytime"), period: String(localized: "/month"))
            purchaseRow(store.fieldAssistAnnualProduct, title: String(localized: "Annual"), subtitle: String(localized: "Cancel anytime"), period: String(localized: "/year"))
            if !store.hasCheckedEntitlements {
                ProgressView("Checking purchases…")
            }
            if store.isLoadingProducts {
                ProgressView("Loading plans…")
            } else if let error = store.catalogError {
                Text(error).font(.caption).foregroundStyle(.secondary)
                Button("Retry Loading Plans") { Task { await store.loadProducts() } }
            }
            Button(store.isRestoring ? "Restoring…" : "Restore Purchases") {
                Task { await store.restorePurchases() }
            }
            .disabled(store.isRestoring || store.isPurchasing)
            if let message = store.restoreMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if let error = store.purchaseError {
                Text(error).font(.caption).foregroundStyle(OGTheme.errorLabel)
            }
        } header: {
            Text(FieldAssistPaywallCopy.purchaseHeader)
        } footer: {
            Text(FieldAssistPaywallCopy.purchaseFooter)
            Text("Subscription renews automatically. Cancel anytime in iPhone Settings → [your name] → Subscriptions.")
            Link("Privacy Policy", destination: PublicSite.privacy)
            Link("Terms of Use", destination: PublicSite.termsOfUse)
        }
    }

    /// Drops a stored licence code that expired or no longer verifies, so the locked screen goes back
    /// to a plain offer. Borderless so it is its own tap target inside the multi-line row.
    private var removeStoredCodeButton: some View {
        RemoveLicenceCodeButton(role: .destructive) {
            license.clear()
            licenseMessage = nil
        } label: {
            Text(FieldAssistPaywallCopy.removeStoredCode)
        }
        .font(.caption)
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private var licenseEntrySection: some View {
        Section {
            TextField("Activation key or licence code", text: $licenseCode, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.footnote, design: .monospaced))
                .onChange(of: licenseCode) { previous, value in
                    let formatted = ActivationKey.formatEntry(value, previous: previous)
                    if formatted != value { licenseCode = formatted }
                }
            Button("Activate Licence") { activateLicense() }
                .disabled(licenseCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLookingUpKey)
            if isLookingUpKey {
                ProgressView("Looking up the key…")
                    .font(.caption)
            }
            if let licenseMessage {
                Text(licenseMessage)
                    .font(.caption)
                    .foregroundStyle(licenseMessageIsError ? OGTheme.errorLabel : OGTheme.okLabel)
            }
        } header: {
            Text(FieldAssistPaywallCopy.licenseHeader)
        } footer: {
            Text(FieldAssistPaywallCopy.licenseFooter)
        }
    }

    @ViewBuilder
    private func purchaseRow(_ product: Product?, title: String, subtitle: String, period: String) -> some View {
        if let product {
            Button {
                Task { await store.purchase(product) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        if let terms = store.offerTerms(for: product) {
                            Text(terms.line()).font(.caption.weight(.semibold))
                        }
                    }
                    Spacer()
                    Text(product.displayPrice + period).foregroundStyle(.secondary)
                }
            }
            .disabled(store.isPurchasing || store.isRestoring)
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(store.isLoadingProducts ? "Loading…" : "Unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var entitlementStatus: some View {
        Section {
            if case .granted(let grant) = entitlementState {
                LabeledContent("Tier", value: grant.tier.label)
                LabeledContent("Source", value: grant.sourceLabel)
                if let lic = license.activeLicense, case .organizationLicense = grant.source {
                    LabeledContent("Licensed to", value: lic.licensee)
                    if let plan = lic.planLabel { LabeledContent("Plan", value: plan) }
                    if let seats = lic.seats { LabeledContent("Seats", value: "\(seats)") }
                    if let reference = lic.reference, !reference.isEmpty { LabeledContent("Reference", value: reference) }
                }
                LabeledContent(grant.expiryLabel, value: grant.expiresAt?.formatted(date: .abbreviated, time: .omitted) ?? String(localized: "Never"))
                if let warning = grant.warning {
                    Label(FieldAssistPaywallCopy.expiring(warning), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                }
                if case .bundledOnly = CustomVaultGateState.current() {
                    Text(FieldAssistPaywallCopy.bundledVaultsOnly)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if case .storeProduct(let productID) = grant.source,
                   StoreKitService.fieldAssistSubscriptionIds.contains(productID) {
                    Button(FieldAssistPaywallCopy.manageSubscription) { Task { await store.showManageSubscription() } }
                }
                Text(grant.tier.capabilitySummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            // An expired code unlocks nothing, but reports still treat the phone as a company's
            // until it's removed (`ReportPhone`).
            let codeHasExpired = license.activeLicense == nil && ReportPhone.current.licence == .expired
            if codeHasExpired {
                Text("A licence code on this phone has expired.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if license.activeLicense != nil || codeHasExpired {
                RemoveLicenceCodeButton(role: .destructive) {
                    license.clear()
                    licenseCode = ""
                    licenseMessage = nil
                } label: {
                    Text("Remove Licence")
                }
            }
        } header: {
            // The licence page names the tier as it is sold (Plan FY P2).
            Text(FieldAssistPaywallCopy.poweredBy)
        } footer: {
            if license.activeLicense?.isSeatChecked == true {
                Text(FieldAssistPaywallCopy.seatCheckedNote)
            } else if license.activeLicense?.seats != nil {
                Text(FieldAssistPaywallCopy.seatsNote)
            }
        }

        // A solo device can still enter (or renew) an organisation code from here.
        if license.activeLicense == nil {
            licenseEntrySection
        }
    }

    private func activateLicense() {
        // A short activation key is looked up first and becomes the licence it stands for (Plan CT
        // 3a); a licence code goes straight through.
        let entered = licenseCode
        isLookingUpKey = true
        licenseMessage = nil
        Task { @MainActor in
            let entry = await appState.orgEnrolment.resolveEntry(entered)
            isLookingUpKey = false
            switch entry {
            case .licence(let code):
                activateLicense(code: code)
            case .refused(let message):
                licenseMessageIsError = true
                licenseMessage = message
            }
        }
    }

    private func activateLicense(code: String) {
        // A licence that names its organisation's profile enrols the phone instead (Plan CT 3a);
        // the review sheet takes it from here, and the licence activates when it is confirmed.
        switch appState.orgEnrolment.openLicence(code) {
        case .enrolling(let licensee):
            licenseMessageIsError = false
            licenseMessage = String(localized: "This licence is for \(licensee) — setting up this phone.")
            licenseCode = ""
            return
        case .refused(let message), .office(let message):
            licenseMessageIsError = true
            licenseMessage = message
            return
        case .plain:
            break
        }
        do {
            let payload = try license.activate(code: code)
            licenseMessageIsError = false
            licenseMessage = String(localized: "Activated — licensed to \(payload.licensee).")
            licenseCode = ""
        } catch {
            licenseMessageIsError = true
            licenseMessage = error.localizedDescription
        }
    }

    /// A key or licence code from the scan-or-type sheet, already looked up. One that names its
    /// company's profile goes to that company's review — a move, on a phone with another company —
    /// and its licence activates when the review is confirmed. A licence naming no company activates
    /// as one typed below does, except on a managed phone, where it would only sit under the
    /// company's own licence without moving anything.
    private func enterOrganisationLicence(_ code: String) {
        switch appState.orgEnrolment.openLicence(code) {
        case .enrolling:
            orgEntryMessage = nil
        case .refused(let message), .office(let message):
            orgEntryMessageIsError = true
            orgEntryMessage = message
        case .plain:
            if let organization = orgProfile.profile?.organizationName {
                orgEntryMessageIsError = true
                orgEntryMessage = String(localized: "That key doesn't name a company, so it can't move this phone from \(organization). Ask the company you're moving to for its activation card.")
                return
            }
            do {
                let payload = try license.activate(code: code)
                orgEntryMessageIsError = false
                orgEntryMessage = String(localized: "Activated — licensed to \(payload.licensee).")
            } catch {
                orgEntryMessageIsError = true
                orgEntryMessage = error.localizedDescription
            }
        }
    }

    /// A labeled text field bound to a Config getter/setter (used for WebRTC connection fields).
    @ViewBuilder
    private func webrtcField(_ title: String, _ placeholder: String,
                             _ get: @escaping @Sendable () -> String, _ set: @escaping @Sendable (String) -> Void) -> some View {
        TextField(placeholder, text: Binding(get: get, set: set))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
    }
}

#Preview {
    NavigationStack {
        FieldAssistSettingsView()
            .environmentObject(AppState())
    }
}

// MARK: - Manual search model (Plan KQ P2)

extension ManualSearchModel {
    /// The name the Settings picker shows.
    var label: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .smarter: return String(localized: "Smarter")
        case .searchTrained: return String(localized: "Search-trained")
        }
    }
}

extension FieldAssistSettingsView {

    /// What the footer says for the choice in force.
    var manualSearchFooter: String {
        switch manualSearchModel {
        case .standard:
            return String(localized: "The phone's built-in sentence model. Changing re-indexes your manuals once in the background, and search keeps using the current index until that finishes.")
        case .smarter:
            return String(localized: "Finds the right page in your manuals more often than Standard. Changing re-indexes your manuals once in the background, and search keeps using the current index until that finishes. The first time, your phone may download a language model from Apple.")
        case .searchTrained:
            return String(localized: "A model trained for search, which finds the right page more often still and turns away more questions your manuals don't answer. It runs on the phone and needs a one-time download of about 300 MB over Wi-Fi. Until it's downloaded, search uses Smarter.")
        }
    }

    /// The download row for the search-trained model, shown while it is chosen.
    @ViewBuilder var searchModelRow: some View {
        switch searchModelDownloader.state {
        case .ready:
            HStack {
                Label("Search-trained model", systemImage: "magnifyingglass")
                Spacer()
                Text("Downloaded").foregroundStyle(.secondary)
            }
            Button("Remove Download", role: .destructive) {
                SearchModelRuntime.unload()
                searchModelDownloader.deleteModel()
                reindexManualsForSearchModel()
            }
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading… \(Int(progress * 100))%")
                ProgressView(value: progress)
            }
        case .verifying:
            HStack {
                Text("Checking…")
                Spacer()
                ProgressView()
            }
        case .failed(let reason):
            Text(reason).font(.caption).foregroundStyle(OGTheme.errorLabel)
            searchModelDownloadButton
        case .notDownloaded:
            searchModelDownloadButton
        }
    }

    @ViewBuilder private var searchModelDownloadButton: some View {
        if appState.reachability.isExpensive {
            Text("Connect to Wi-Fi to download the search-trained model (about 300 MB).")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Button("Download (about 300 MB)") {
                Task {
                    await searchModelDownloader.download()
                    if searchModelDownloader.state == .ready { reindexManualsForSearchModel() }
                }
            }
        }
    }

    /// Load the chosen model if it's here, then bring the vaults onto whatever model is now the
    /// target, once, in the background.
    func reindexManualsForSearchModel() {
        Task {
            if Config.fieldAssistManualSearchModel == .searchTrained { await SearchModelRuntime.load() }
            if let store = FieldSessionService.shared.documentStore {
                VaultEmbeddingUpgrade.start(store: store)
            }
        }
    }
}
