// The EYEVUE screens (Plan OZ). Glasses-only: the phone-only build has none of this.
#if !AVENKIN_PHONE_ONLY
import SwiftUI
import UIKit

// MARK: - On the glasses screen

/// The EYEVUE part of Devices & Privacy › Glasses: where the link stands and the one thing to press, then
/// pairing, Glasses check and What to try, then whether the glasses are also the wearer's headset.
struct EyevueGlassesSection: View {
    @ObservedObject var appState: AppState
    @ObservedObject var bluetoothAudio: BluetoothAudioPortMonitor
    @ObservedObject private var session = EyevueGlassesSession.shared
    @AppStorage("eyevueGlassesName") private var audioName: String?

    private var row: GlassesFamilyStatus.Row { GlassesFamilyStatus.eyevueRow(session.linkReading) }

    private var isHeard: Bool {
        bluetoothAudio.ports.contains { MicRoutePolicy.isGlasses(portName: $0.name, chosenName: audioName) }
    }

    var body: some View {
        Section {
            LabeledContent(GlassesFamily.eyevue.displayName) {
                Text(row.status)
                    .foregroundStyle(row.tone == .warn ? OGTheme.warnLabel : Color.secondary)
            }
            .accessibilityElement(children: .combine)
            if let detail = row.detail { footnote(detail) }
            switch row.action {
            case .connect?:
                Button("Connect") {
                    session.connectRemembered()
                    SessionAnnouncer.say(String(localized: "Connecting to the glasses."))
                }
            case .disconnect?:
                Button("Disconnect", role: .destructive) { session.disconnect() }
            case .checkAgain?, .pair?, nil:
                EmptyView()
            }
            NavigationLink {
                EyevuePairingView()
            } label: {
                if Config.eyevuePeripheralID == nil {
                    Label("Pair glasses", systemImage: "antenna.radiowaves.left.and.right")
                } else {
                    Label("Pair other glasses", systemImage: "antenna.radiowaves.left.and.right")
                }
            }
            NavigationLink {
                EyevueCheckView()
            } label: {
                Label("Glasses check", systemImage: "stethoscope")
            }
            NavigationLink {
                EyevueTryListView(appState: appState)
            } label: {
                Label("What to try", systemImage: "checklist")
            }
        } header: {
            Text("Your glasses")
        } footer: {
            Text(GlassesFamily.eyevue.descriptor.abilityLines.joined(separator: " "))
        }

        Section {
            LabeledContent("Voice") {
                Text(isHeard ? String(localized: "Connected for voice") : String(localized: "Not in view"))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if !isHeard { footnote(GlassesFamilyStatus.voiceOnlyNotSeenDetail) }
            if let note = GlassesFamilyStatus.voiceOnlyMicrophoneNote(Config.micRoute) { footnote(note) }
        } footer: {
            Text("You talk and listen through the glasses once they are paired in the iPhone's Settings › Bluetooth, like a headset.")
        }
        .onAppear { bluetoothAudio.refresh() }

        // Only when something is there and none of it is known to be the glasses: iOS may give them
        // another name than the one they were paired by here.
        if !isHeard, !bluetoothAudio.ports.isEmpty {
            GlassesAudioDeviceSection(bluetoothAudio: bluetoothAudio, chosenName: $audioName)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Pairing

/// The wearer's pairing flow for EYEVUE glasses: the notes, scan and pick, connect, and a test photo.
/// `EyevuePairingFlow` decides; this screen shows and does. The test photo is shown here and nowhere else.
struct EyevuePairingView: View {
    @ObservedObject private var session: EyevueGlassesSession
    @ObservedObject private var transport: EyevueBLETransport
    @State private var flow: EyevuePairingFlow
    @State private var showAllDevices = false
    @State private var photo: UIImage?

    private struct Note: Identifiable {
        let id: Int
        let text: String
    }

    @MainActor
    init(session: EyevueGlassesSession? = nil) {
        let session = session ?? .shared
        self.session = session
        self.transport = session.bleTransport ?? EyevueBLETransport()
        _flow = State(initialValue: EyevuePairingFlow(
            remembered: Config.eyevuePeripheralID.flatMap(UUID.init(uuidString:))))
    }

    private var notes: [Note] {
        EyevuePairingFlow.beforeYouStartNotes.enumerated().map { Note(id: $0.offset, text: $0.element) }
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
                        Text(EyevueWords.phase(session.phase))
                    }
                    .accessibilityElement(children: .combine)
                } footer: {
                    Text("This can take about ten seconds. If the iPhone asks to pair with the glasses, accept.")
                }
            case .ready, .notThisFamily, .disconnected:
                linked
            }
        }
        .ogFormStyle()
        .navigationTitle("Pair glasses")
        .onReceive(session.$phase) { phase in run(.linkPhase(phase)) }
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
            ForEach(transport.devices(includingAll: showAllDevices)) { device in
                Button {
                    run(.pick(device.id, name: device.name))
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
            Text("Switch the glasses on and keep them near the phone. If they don't appear within about ten seconds, turn on Show every named device. A name is only a hint: after connecting, the app checks they are EYEVUE glasses.")
        }
    }

    @ViewBuilder
    private var linked: some View {
        Section {
            LabeledContent("Link") { Text(EyevueWords.phase(session.phase)) }
            if let problem = GlassesFamilyStatus.bluetoothProblem(session.bluetooth) { Text(problem) }
            EyevueReadings(session: session)
            if flow.stage == .notThisFamily {
                Text(GlassesFamilyStatus.notThisFamilyDetail(chosen: .eyevue, found: session.otherFamily))
                    .foregroundStyle(OGTheme.warnLabel)
            }
            if flow.canReconnect {
                Button("Connect again") { run(.reconnect) }
            }
            Button("Pick other glasses") { run(.forget) }
        } header: {
            Text("Your glasses")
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
                    EyevueTestPhoto(photo: photo, bytes: bytes, seconds: seconds)
                case .failed(let message):
                    EyevueProblem(message: message)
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

    // MARK: Effects

    private func run(_ input: EyevuePairingFlow.Input) {
        for effect in flow.handle(input) { perform(effect) }
    }

    private func perform(_ effect: EyevuePairingFlow.Effect) {
        switch effect {
        case .startScan:
            transport.startScan()
        case .stopScan:
            transport.stopScan()
        case .remember(let id, let name):
            session.remember(id, name: name)
        case .connect(let id):
            session.connect(to: id)
            // A pair that is already connected changes no phase, so the flow is told where the link stands.
            run(.linkPhase(session.phase))
        case .disconnect:
            session.disconnect()
        case .forget:
            session.forget()
            photo = nil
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

// MARK: - Glasses check

/// What the glasses say about themselves, a test photo, a count of what their own microphone sends, and the
/// frame log. The checklist that goes with it is `docs/eyevue-hardware-validation.md`.
struct EyevueCheckView: View {
    @ObservedObject private var session = EyevueGlassesSession.shared
    @State private var photo: UIImage?
    @State private var taken: (bytes: Int, seconds: Double)?
    @State private var photoProblem: String?
    @State private var showsFrameLog = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Link") { Text(EyevueWords.phase(session.phase)) }
                if let problem = GlassesFamilyStatus.bluetoothProblem(session.bluetooth) { Text(problem) }
                EyevueReadings(session: session)
                switch GlassesFamilyStatus.eyevueRow(session.linkReading).action {
                case .connect?:
                    Button("Connect") { session.connectRemembered() }
                case .disconnect?:
                    Button("Disconnect", role: .destructive) { session.disconnect() }
                case .checkAgain?, .pair?, nil:
                    EmptyView()
                }
            } header: {
                Text("Connection")
            }
            photoSection
            microphoneSection
            Section {
                DisclosureGroup("Frame log", isExpanded: $showsFrameLog) {
                    Button("Clear log") { session.clearLog() }
                    ForEach(session.log.entries.reversed()) { entry in
                        Text(verbatim: String(format: "%.2f ", entry.at) + entry.direction.rawValue + " " + entry.text)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
            } footer: {
                Text("The last 300 frames, newest first. Photo and audio contents are left out. A support report carries the last 80.")
            }
        }
        .ogFormStyle()
        .navigationTitle("Glasses check")
        // The microphone is only for this screen, so it doesn't stay on behind another.
        .onDisappear { session.stopMicrophone() }
    }

    private var photoSection: some View {
        Section {
            Button("Take a test photo") { Task { await takePhoto() } }
                .disabled(!session.isConnected || session.captureInProgress || session.microphoneOpen)
            if session.captureInProgress { ProgressView() }
            if let taken { EyevueTestPhoto(photo: photo, bytes: taken.bytes, seconds: taken.seconds) }
            if let photoProblem { EyevueProblem(message: photoProblem) }
        } header: {
            Text("Test photo")
        } footer: {
            Text("The photo is shown here only. It is not saved or sent anywhere.")
        }
    }

    private var microphoneSection: some View {
        Section {
            if session.microphoneOpen {
                Button("Stop the glasses microphone") { session.stopMicrophone() }
            } else {
                Button("Start the glasses microphone") { session.startMicrophone() }
                    .disabled(!session.isConnected || session.captureInProgress)
            }
            LabeledContent("Audio packets") { Text(session.microphonePackets.formatted()) }
            LabeledContent("Packets decoded") { Text(session.microphoneDecoded.formatted()) }
            if let problem = session.microphoneProblem { EyevueProblem(message: problem) }
        } header: {
            Text("Microphone")
        } footer: {
            Text("Counts the sound the glasses send over this app's own link, about 50 packets a second. Nothing is recorded or played. Talking to the assistant uses the iPhone's Bluetooth audio instead. The camera can't be used while the microphone is on.")
        }
    }

    private func takePhoto() async {
        photoProblem = nil
        taken = nil
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let data = try await session.capturePhoto()
            photo = UIImage(data: data)
            taken = (data.count, ProcessInfo.processInfo.systemUptime - started)
        } catch {
            photoProblem = error.localizedDescription
            SessionAnnouncer.say(error.localizedDescription)
        }
    }
}

// MARK: - Shared rows

/// The versions and battery, as far as the glasses have said.
private struct EyevueReadings: View {
    @ObservedObject var session: EyevueGlassesSession

    var body: some View {
        if let versions = session.versions {
            LabeledContent("Firmware") {
                Text(verbatim: "\(versions.bluetooth) / \(versions.cameraProcessor)")
            }
        }
        if let battery = session.battery {
            LabeledContent("Battery") {
                Text((Double(battery.level) / 100).formatted(.percent)
                     + (battery.isCharging ? " " + String(localized: "charging") : ""))
            }
        }
    }
}

private struct EyevueTestPhoto: View {
    let photo: UIImage?
    let bytes: Int
    let seconds: Double

    var body: some View {
        if let photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 240)
                .accessibilityLabel("The test photo")
        }
        Text(HeyCyanPairingFlow.photoSummary(
            bytes: bytes, seconds: seconds, pixelSize: photo.map { (Int($0.size.width), Int($0.size.height)) }))
    }
}

private struct EyevueProblem: View {
    let message: String

    var body: some View {
        Label {
            Text(verbatim: message)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .foregroundStyle(OGTheme.errorLabel)
    }
}

/// The link in words.
enum EyevueWords {
    static func phase(_ phase: EyevueLinkPhase) -> String {
        phase == .notThisFamily ? String(localized: "Not EYEVUE glasses") : HeyCyanPhaseWords.phase(phase)
    }
}

// MARK: - What to try

/// Things to try with EYEVUE glasses, each tickable on this phone, ending in Send report.
struct EyevueTryListView: View {
    @ObservedObject var appState: AppState
    @State private var ticked = EyevueTryList.ticked(
        from: UserDefaults.standard.stringArray(forKey: EyevueTryList.storageKey))

    var body: some View {
        Form {
            Section {
                ForEach(EyevueTryList.items) { item in
                    Button {
                        let next = EyevueTryList.toggled(item.id, in: ticked)
                        UserDefaults.standard.set(next, forKey: EyevueTryList.storageKey)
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
                Text("You see the whole report before anything is sent. It carries the glasses' firmware, battery, your last photo attempts and the frame log, with no photos, audio or Bluetooth addresses.")
            }
        }
        .ogFormStyle()
        .navigationTitle("What to try")
    }
}
#endif
