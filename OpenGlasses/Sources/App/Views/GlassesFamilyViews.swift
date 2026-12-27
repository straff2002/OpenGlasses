// The glasses family choice and the HeyCyan screens (Plan OC). Glasses-only: the phone-only build
// has no glasses at all, so none of this is compiled there.
#if !AVENKIN_PHONE_ONLY
import SwiftUI
import UIKit

// MARK: - The choice

/// "Which glasses": the family choice, first on Devices & Privacy › Glasses. The answer is stored
/// at once and the Meta gates read it at once; the app's camera follows now when it is idle
/// (`AppState.chooseGlassesFamily`), else from the next launch, and the footer says so while the
/// two differ.
struct GlassesFamilyChoiceSection: View {
    @ObservedObject var appState: AppState
    /// Read-only where an organisation draws the glasses area read-only.
    let editable: Bool
    /// The stored answer, on its own key (`Config.cameraBackend`), so the screen follows a change.
    @AppStorage("cameraBackend") private var cameraBackendRaw = CameraBackendChoice.metaRayBan.rawValue

    private var chosen: GlassesFamily {
        GlassesFamily(CameraBackendChoice(rawValue: cameraBackendRaw) ?? .metaRayBan)
    }

    private var waitsForRelaunch: Bool {
        GlassesFamilyGate.cameraWaitsForRelaunch(chosen: chosen, cameraBuiltFor: GlassesFamily.cameraBuiltFor)
    }

    var body: some View {
        Section {
            ForEach(GlassesFamily.allCases) { family in
                Button {
                    choose(family)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(family.displayName)
                                .foregroundStyle(.primary)
                            Text(family.choiceSubtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        // A shape as well as a colour: the chosen row has a check mark, the
                        // others have none.
                        if family == chosen {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!editable)
                .accessibilityAddTraits(family == chosen ? [.isSelected] : [])
            }
        } header: {
            Text("Which glasses")
        } footer: {
            if waitsForRelaunch, !chosen.descriptor.takesPhotos {
                Text("The app switches to this iPhone's camera the next time you open Avenkin. Close it fully in the app switcher, then open it again.")
            } else if waitsForRelaunch {
                Text("The app's camera switches to these glasses the next time you open Avenkin. Close it fully in the app switcher, then open it again.")
            }
        }
    }

    private func choose(_ family: GlassesFamily) {
        guard family != chosen else { return }
        appState.chooseGlassesFamily(family)
        // Choosing Meta is the wearer reaching for Meta's glasses: start watching Meta's link,
        // which launch skipped while another family was chosen. Nothing is asked of Meta AI here.
        if family.descriptor.usesMetaSDK { appState.glassesService.startObserving() }
        SessionAnnouncer.say(String(localized: "\(family.displayName) chosen."))
    }
}

// MARK: - HeyCyan on the glasses screen

/// The HeyCyan part of Devices & Privacy › Glasses: where the link stands and the one thing to
/// press, then pairing, the Glasses check and What to try.
struct HeyCyanGlassesSection: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var session = HeyCyanGlassesSession.shared

    private var row: GlassesFamilyStatus.Row { GlassesFamilyStatus.heyCyanRow(session.linkReading) }

    var body: some View {
        Section {
            LabeledContent(GlassesFamily.heyCyan.displayName) {
                Text(row.status)
                    .foregroundStyle(row.tone == .warn ? OGTheme.warnLabel : Color.secondary)
            }
            .accessibilityElement(children: .combine)
            if let detail = row.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch row.action {
            case .connect?:
                Button("Connect") {
                    session.connectRemembered()
                    SessionAnnouncer.say(String(localized: "Connecting to the glasses."))
                }
            case .checkAgain?:
                Button("Check again") { session.reprobeLock() }
            case .disconnect?:
                Button("Disconnect", role: .destructive) { session.disconnect() }
            case .pair?, nil:
                EmptyView()
            }
            NavigationLink {
                HeyCyanPairingView()
            } label: {
                if Config.heyCyanPeripheralID == nil {
                    Label("Pair glasses", systemImage: "antenna.radiowaves.left.and.right")
                } else {
                    Label("Pair other glasses", systemImage: "antenna.radiowaves.left.and.right")
                }
            }
            NavigationLink {
                HeyCyanDiagnosticsView()
            } label: {
                Label("Glasses check", systemImage: "stethoscope")
            }
            NavigationLink {
                HeyCyanTryListView(appState: appState)
            } label: {
                Label("What to try", systemImage: "checklist")
            }
        } header: {
            Text("Your glasses")
        } footer: {
            Text(GlassesFamily.heyCyan.descriptor.abilityLines.joined(separator: " "))
        }
    }
}

// MARK: - Voice-only glasses on the glasses screen

/// The voice-only part of Devices & Privacy › Glasses (Plan MF P0): whether a pair is in view, and
/// which of the Bluetooth devices in view is the wearer's glasses. The picking is there because most
/// of these glasses advertise a name that doesn't say so, and the app doesn't guess.
struct VoiceOnlyGlassesSection: View {
    @ObservedObject var bluetoothAudio: BluetoothAudioPortMonitor
    let presence: AudioGlassesPresence
    @AppStorage("voiceOnlyGlassesName") private var chosenName: String?

    private var row: GlassesFamilyStatus.Row { GlassesFamilyStatus.voiceOnlyRow(presence) }

    var body: some View {
        Section {
            LabeledContent("Your glasses") {
                Text(row.status).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if let detail = row.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = GlassesFamilyStatus.voiceOnlyMicrophoneNote(Config.micRoute) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Text(GlassesFamily.voiceOnly.descriptor.abilityLines.joined(separator: " "))
        }
        .onAppear { bluetoothAudio.refresh() }

        GlassesAudioDeviceSection(bluetoothAudio: bluetoothAudio, chosenName: $chosenName)
    }
}

/// "Which of these are your glasses?": the Bluetooth audio devices in view, one of which is the wearer's
/// pair. For glasses whose name doesn't say so. Draws nothing with nothing to pick from.
struct GlassesAudioDeviceSection: View {
    @ObservedObject var bluetoothAudio: BluetoothAudioPortMonitor
    @Binding var chosenName: String?

    private var candidates: [String] {
        AudioGlassesPresence.candidates(ports: bluetoothAudio.ports, chosenName: chosenName)
    }

    var body: some View {
        if !candidates.isEmpty {
            Section {
                ForEach(candidates, id: \.self) { name in
                    Button {
                        choose(name)
                    } label: {
                        HStack(spacing: 12) {
                            Text(verbatim: name).foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            if name == chosenName {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(name == chosenName ? [.isSelected] : [])
                }
            } header: {
                Text("Which of these are your glasses?")
            } footer: {
                Text("Glasses Mic then uses them. Tap the chosen one again to clear it. The name stays on this iPhone.")
            }
        }
    }

    private func choose(_ name: String) {
        if name == chosenName {
            chosenName = nil
            SessionAnnouncer.say(String(localized: "No glasses chosen."))
        } else {
            chosenName = name
            SessionAnnouncer.say(String(localized: "\(name) chosen."))
        }
        // The session card reads the same answer and isn't watching the key.
        bluetoothAudio.objectWillChange.send()
    }
}

// MARK: - Pairing

/// The wearer's pairing flow for HeyCyan glasses: the notes, scan and pick, connect, what the
/// glasses say, the lock, and a test photo. `HeyCyanPairingFlow` decides; this screen shows and does.
///
/// The test photo is shown here and nowhere else: not saved, not sent, not filed to Photos.
struct HeyCyanPairingView: View {
    @ObservedObject private var session: HeyCyanGlassesSession
    @ObservedObject private var transport: HeyCyanBLETransport
    @State private var flow: HeyCyanPairingFlow
    @State private var showAllDevices = false
    @State private var photo: UIImage?
    @State private var showsStillLocked = false

    private struct Note: Identifiable {
        let id: Int
        let text: String
    }

    @MainActor
    init(session: HeyCyanGlassesSession? = nil) {
        let session = session ?? .shared
        self.session = session
        self.transport = session.bleTransport ?? HeyCyanBLETransport()
        _flow = State(initialValue: HeyCyanPairingFlow(
            remembered: Config.heyCyanPeripheralID.flatMap(UUID.init(uuidString:))))
    }

    private var notes: [Note] {
        HeyCyanPairingFlow.beforeYouStartNotes.enumerated().map { Note(id: $0.offset, text: $0.element) }
    }

    private var visibleDevices: [HeyCyanBLETransport.Discovered] {
        transport.discovered
            .filter { showAllDevices || $0.suggestsFamily }
            .sorted(by: HeyCyanBLETransport.Discovered.nearestFirst)
    }

    var body: some View {
        Form {
            switch flow.stage {
            case .beforeYouStart:
                beforeYouStart
            case .choosing:
                choosing
            case .connecting:
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(HeyCyanPhaseWords.phase(session.phase))
                    }
                } footer: {
                    Text("This can take about ten seconds.")
                }
            case .ready, .notThisFamily, .disconnected:
                linked
            }
        }
        .ogFormStyle()
        .navigationTitle("Pair glasses")
        .onReceive(session.$phase) { phase in run(.linkPhase(phase)) }
        .onReceive(session.$lock) { lock in
            run(.lock(lock))
            if lock != .locked { showsStillLocked = false }
        }
        .onDisappear { transport.stopScan() }
    }

    private var beforeYouStart: some View {
        Section {
            ForEach(notes) { note in
                Label {
                    Text(note.text).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "\(note.id + 1).circle")
                }
            }
            Button("Continue") { run(.begin) }
        } header: {
            Text("Before you start")
        }
    }

    private var choosing: some View {
        Section {
            HStack {
                if transport.isScanning {
                    Text("Looking for glasses…")
                    Spacer()
                    ProgressView()
                } else {
                    Text("Not looking")
                }
            }
            .accessibilityElement(children: .combine)
            if let problem = GlassesFamilyStatus.bluetoothProblem(session.bluetooth) { Text(problem) }
            ForEach(visibleDevices) { device in
                Button {
                    run(.pick(device.id))
                } label: {
                    Text(verbatim: device.name)
                }
            }
            if !transport.isScanning {
                Button("Look again") { run(.scanAgain) }
            }
            Toggle("Show every named device", isOn: $showAllDevices)
        } header: {
            Text("Pick your glasses")
        } footer: {
            Text("Switch the glasses on and keep them near the phone. If they don't appear within about ten seconds, turn on Show every named device. A name is only a hint: after connecting, the app checks they are HeyCyan glasses.")
        }
    }

    @ViewBuilder
    private var linked: some View {
        Section {
            LabeledContent("Link") { Text(HeyCyanPhaseWords.phase(session.phase)) }
            if let problem = GlassesFamilyStatus.bluetoothProblem(session.bluetooth) { Text(problem) }
            if let version = session.version {
                LabeledContent("Firmware") { Text(verbatim: version.bluetoothFirmware) }
                LabeledContent("Hardware") { Text(verbatim: version.bluetoothHardware) }
            }
            if let battery = session.battery {
                LabeledContent("Battery") {
                    Text((Double(battery.level) / 100).formatted(.percent)
                         + (battery.isCharging == true ? " " + String(localized: "charging") : ""))
                }
            }
            LabeledContent("Lock") { Text(HeyCyanPhaseWords.lock(session.lock)) }
            if flow.stage == .notThisFamily {
                Text(GlassesFamilyStatus.notThisFamilyDetail(chosen: .heyCyan, found: session.otherFamily))
                    .foregroundStyle(OGTheme.warnLabel)
            }
            if flow.canReconnect {
                Button("Connect again") { run(.reconnect) }
            }
            Button("Pick other glasses") { run(.forget) }
        } header: {
            Text("Your glasses")
        }

        if flow.stage == .ready, session.lock == .locked {
            Section {
                Text(HeyCyanLockState.instruction)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check again") { run(.checkAgain) }
                    .disabled(!flow.canCheckAgain)
                if showsStillLocked {
                    Text(HeyCyanPairingFlow.stillLocked)
                        .foregroundStyle(OGTheme.warnLabel)
                }
            } header: {
                Text("Locked")
            } footer: {
                Text("Each press asks the glasses once. Avenkin never unlocks them itself: that belongs to the HeyCyan app.")
            }
        }

        if flow.stage == .ready {
            Section {
                Button("Take a test photo") { run(.takeTestPhoto) }
                    .disabled(!flow.canTakeTestPhoto)
                switch flow.photo {
                case .none:
                    EmptyView()
                case .taking:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Taking a photo. This takes a few seconds.")
                    }
                case .took(let bytes, let seconds):
                    if let photo {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 240)
                            .accessibilityLabel("The test photo")
                    }
                    Text(HeyCyanPairingFlow.photoSummary(
                        bytes: bytes, seconds: seconds,
                        pixelSize: photo.map { (Int($0.size.width), Int($0.size.height)) }))
                case .failed(let message):
                    Label {
                        Text(verbatim: message)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(OGTheme.errorLabel)
                }
            } header: {
                Text("Test photo")
            } footer: {
                if GlassesFamilyGate.cameraWaitsForRelaunch(chosen: GlassesFamily.chosen,
                                                            cameraBuiltFor: GlassesFamily.cameraBuiltFor) {
                    Text("The photo is shown here only. The app's camera switches to these glasses the next time you open Avenkin.")
                } else {
                    Text("The photo is shown here only. It is not saved or sent anywhere.")
                }
            }
        }
    }

    // MARK: - Effects

    private func run(_ input: HeyCyanPairingFlow.Input) {
        for effect in flow.handle(input) {
            perform(effect)
        }
    }

    private func perform(_ effect: HeyCyanPairingFlow.Effect) {
        switch effect {
        case .startScan:
            transport.startScan()
        case .stopScan:
            transport.stopScan()
        case .remember(let id):
            session.remember(id)
        case .connect(let id):
            session.connect(to: id)
            // A pair that is already connected changes no phase, so the flow is told where the
            // link stands now rather than left waiting for a change.
            run(.linkPhase(session.phase))
        case .disconnect:
            session.disconnect()
        case .forget:
            session.forget()
            photo = nil
        case .reprobeLock:
            showsStillLocked = false
            session.reprobeLock()
            // One wait per press, then the answer is read as it stands. Never a second ask.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                run(.lockAnswerTimedOut)
                if session.lock == .locked {
                    showsStillLocked = true
                    SessionAnnouncer.say(HeyCyanPairingFlow.stillLocked)
                }
            }
        case .takePhoto:
            photo = nil
            Task { @MainActor in
                let started = ProcessInfo.processInfo.systemUptime
                do {
                    let data = try await session.capturePhoto()
                    photo = UIImage(data: data)
                    run(.photoTaken(bytes: data.count, seconds: ProcessInfo.processInfo.systemUptime - started))
                    SessionAnnouncer.say(String(localized: "Test photo taken."))
                } catch {
                    run(.photoFailed(error.localizedDescription))
                    SessionAnnouncer.say(error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - What to try

/// The tester's list: things to try with HeyCyan glasses, each tickable on this phone, ending in
/// Send report. The ticks are notes to oneself and are never put in a report.
struct HeyCyanTryListView: View {
    @ObservedObject var appState: AppState
    @State private var ticked = HeyCyanTryList.ticked(
        from: UserDefaults.standard.stringArray(forKey: HeyCyanTryList.storageKey))

    var body: some View {
        Form {
            Section {
                ForEach(HeyCyanTryList.items) { item in
                    Button {
                        let next = HeyCyanTryList.toggled(item.id, in: ticked)
                        UserDefaults.standard.set(next, forKey: HeyCyanTryList.storageKey)
                        ticked = Set(next)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: ticked.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(ticked.contains(item.id) ? OGTheme.okLabel : Color.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(.primary)
                                Text(item.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(ticked.contains(item.id) ? [.isSelected] : [])
                    .accessibilityHint("Double-tap to tick or untick.")
                }
            } footer: {
                Text("Ticks stay on this phone as your own notes. The report carries what the glasses actually did.")
            }
            Section {
                Button {
                    appState.openReport(.settings)
                } label: {
                    Label("Send report", systemImage: "paperplane")
                }
            } footer: {
                Text("You see the whole report before anything is sent. It carries the glasses' firmware, battery, lock, your last photo attempts and the frame log, with no photos, audio or Bluetooth addresses.")
            }
        }
        .ogFormStyle()
        .navigationTitle("What to try")
    }
}

// MARK: - Onboarding

/// Onboarding's "Which glasses do you have?" (Plan OC P1), shown once the wearer taps Add smart
/// glasses. Meta keeps the existing camera and Meta AI rows (drawn by the onboarding page); HeyCyan,
/// EYEVUE and Even G2 offer their pairing flows; Rokid explains companion authorisation; voice-only
/// glasses are paired in iOS, so it says where; "not sure yet" records nothing.
struct OnboardingGlassesFamilyRows: View {
    enum Answer: Hashable {
        case family(GlassesFamily)
        case later
    }

    @Binding var answer: Answer?
    /// Stores the answer and hands the camera over (`AppState.chooseGlassesFamily`).
    let choose: (GlassesFamily) -> Void
    @State private var showsPairing = false
    @State private var showsEvenPairing = false
    @State private var showsEyevuePairing = false

    var body: some View {
        Picker("Which glasses do you have?", selection: $answer) {
            ForEach(GlassesFamily.allCases) { family in
                Text(family.displayName).tag(Answer?.some(.family(family)))
            }
            Text("Not sure yet").tag(Answer?.some(.later))
        }
        .pickerStyle(.inline)
        .onChange(of: answer) { _, newValue in
            if case .family(let family)? = newValue { choose(family) }
        }
        if case .family(.heyCyan)? = answer {
            Text(GlassesFamily.heyCyan.descriptor.abilityLines.joined(separator: " "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showsPairing = true
            } label: {
                Label("Pair your glasses", systemImage: "antenna.radiowaves.left.and.right")
            }
            .sheet(isPresented: $showsPairing) {
                NavigationStack {
                    HeyCyanPairingView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsPairing = false }
                            }
                        }
                }
            }
        }
        if case .family(.eyevue)? = answer {
            Text(GlassesFamily.eyevue.descriptor.abilityLines.joined(separator: " "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showsEyevuePairing = true
            } label: {
                Label("Pair your glasses", systemImage: "antenna.radiowaves.left.and.right")
            }
            .sheet(isPresented: $showsEyevuePairing) {
                NavigationStack {
                    EyevuePairingView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsEyevuePairing = false }
                            }
                        }
                }
            }
        }
        if case .family(.rokid)? = answer {
            RokidConnectionRows(forCamera: true)
        }
        if case .family(.even)? = answer {
            Text(GlassesFamily.even.descriptor.abilityLines.joined(separator: " "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showsEvenPairing = true
            } label: {
                Label("Pair your glasses", systemImage: "antenna.radiowaves.left.and.right")
            }
            .sheet(isPresented: $showsEvenPairing) {
                NavigationStack {
                    EvenPairingView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsEvenPairing = false }
                            }
                        }
                }
            }
        }
        if case .family(.voiceOnly)? = answer {
            Text(GlassesFamily.voiceOnly.descriptor.abilityLines.joined(separator: " "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if case .later? = answer {
            Text("Add them whenever you like in Settings › Devices & Privacy › Glasses.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
#endif
