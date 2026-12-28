// Uses the CoreBluetooth transport, so it is left out of the phone-only build with it.
#if !AVENKIN_PHONE_ONLY
import SwiftUI
import UIKit

/// The HeyCyan "Glasses check" (Plan IG, wearer-facing since Plan OC): choose and connect, read what
/// the glasses say about themselves, see the lock, take a test photo, and — behind a disclosure —
/// watch the frames go by. Reached from Devices & Privacy › Glasses with HeyCyan chosen, and from the
/// Developer panel. The ordered checklist that goes with it is `docs/heycyan-hardware-validation.md`;
/// the wearer's own pairing flow is `HeyCyanPairingView`.
///
/// The test photo is shown here and nowhere else: it is not saved, not sent and not filed to
/// Photos. App captures go through `CameraService`, which applies the usual rules.
struct HeyCyanDiagnosticsView: View {
    @ObservedObject private var session: HeyCyanGlassesSession
    @ObservedObject private var transport: HeyCyanBLETransport

    @State private var showAllDevices = false
    @State private var shortRequestForms = false
    @State private var strategy: HeyCyanCaptureMachine.Strategy = .aiPhotoOnly
    @State private var quality: HeyCyanPhotoQuality = .smooth
    @State private var photo: UIImage?
    @State private var photoSummary: String?
    @State private var photoError: String?
    @State private var microphoneError: String?
    @State private var chosenID: String? = Config.heyCyanPeripheralID
    @State private var showsFrameLog = false

    @MainActor
    init(session: HeyCyanGlassesSession? = nil) {
        let session = session ?? .shared
        self.session = session
        self.transport = session.bleTransport ?? HeyCyanBLETransport()
    }

    var body: some View {
        Form {
            linkSection
            glassesSection
            photoSection
            microphoneSection
            logSection
        }
        .ogFormStyle()
        .navigationTitle("Glasses check")
        .onAppear {
            strategy = session.captureStrategy
            quality = session.photoQuality
            shortRequestForms = session.requestForm == .short
        }
        .onDisappear { transport.stopScan() }
    }

    // MARK: - Link

    private var visibleDevices: [HeyCyanBLETransport.Discovered] {
        transport.discovered
            .filter { showAllDevices || $0.suggestsFamily }
            .sorted(by: HeyCyanBLETransport.Discovered.nearestFirst)
    }

    private var linkSection: some View {
        Section {
            LabeledContent("Link") { Text(HeyCyanPhaseWords.phase(session.phase)) }
            if let problem = GlassesFamilyStatus.bluetoothProblem(session.bluetooth) { Text(problem) }
            if let chosenID {
                if session.phase == .idle || session.phase == .disconnected || session.phase == .notThisFamily {
                    Button("Connect") {
                        if let id = UUID(uuidString: chosenID) { session.connect(to: id) }
                    }
                } else {
                    Button("Disconnect", role: .destructive) { session.disconnect() }
                }
                Button("Forget these glasses") {
                    session.forget()
                    self.chosenID = nil
                }
            }
            if transport.isScanning {
                Button("Stop scanning") { transport.stopScan() }
            } else {
                Button("Scan for glasses") { transport.startScan() }
            }
            Toggle("Show every named device", isOn: $showAllDevices)
            ForEach(visibleDevices) { device in
                Button {
                    session.remember(device.id)
                    chosenID = device.id.uuidString
                    transport.stopScan()
                    session.connect(to: device.id)
                } label: {
                    HStack {
                        Text(verbatim: device.name)
                        Spacer()
                        if let rssi = device.rssi {
                            Text(verbatim: "\(rssi) dBm").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Connection")
        } footer: {
            Text("A name is only a hint. After connecting, glasses without the expected service are shown as not this kind of glasses. Connecting happens only when you press it, and only while the app is open.")
        }
    }

    // MARK: - Glasses

    private var glassesSection: some View {
        Section {
            if let info = session.deviceInformation, !info.isEmpty {
                LabeledContent("Device information") { Text(verbatim: info) }
            }
            if let version = session.version {
                LabeledContent("Bluetooth firmware") { Text(verbatim: version.bluetoothFirmware) }
                LabeledContent("Bluetooth hardware") { Text(verbatim: version.bluetoothHardware) }
                LabeledContent("Wi-Fi firmware") { Text(verbatim: version.wiFiFirmware) }
                LabeledContent("Wi-Fi hardware") { Text(verbatim: version.wiFiHardware) }
            }
            if let battery = session.battery {
                LabeledContent("Battery") {
                    Text(verbatim: "\(battery.level) %" + (battery.isCharging == true ? " ⚡︎" : ""))
                }
            }
            if let capability = session.capability {
                LabeledContent("Model byte") { Text(verbatim: String(format: "%02x", capability.model)) }
            }
            if let length = session.maximumWriteLength, let type = session.writeType {
                LabeledContent("Write size") { Text(verbatim: "\(length) bytes, \(type.rawValue)") }
            }
            LabeledContent("Lock") { Text(HeyCyanPhaseWords.lock(session.lock)) }
            if session.lock == .locked {
                Text(HeyCyanLockState.instruction)
                Button("Check again") { session.reprobeLock() }
            }
            if let event = session.lastEvent {
                LabeledContent("Last event") { Text(verbatim: "\(event)") }
            }
        } header: {
            Text("Glasses")
        }
    }

    // MARK: - Photo

    private var photoSection: some View {
        Section {
            Picker("Capture sequence", selection: $strategy) {
                Text("AI photo only").tag(HeyCyanCaptureMachine.Strategy.aiPhotoOnly)
                Text("Quality, then shutter").tag(HeyCyanCaptureMachine.Strategy.qualityThenShutter)
            }
            .onChange(of: strategy) { _, value in session.captureStrategy = value }
            Picker("Quality", selection: $quality) {
                ForEach(HeyCyanPhotoQuality.allCases) { level in
                    Text(verbatim: "\(level.rawValue) \(level)").tag(level)
                }
            }
            .onChange(of: quality) { _, value in session.photoQuality = value }
            Toggle("Short request forms", isOn: $shortRequestForms)
                .onChange(of: shortRequestForms) { _, value in session.requestForm = value ? .short : .sdk }
            Button("Take test photo") { Task { await takeTestPhoto() } }
                .disabled(!session.isConnected || session.captureInProgress)
            if session.captureInProgress { ProgressView() }
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 240)
            }
            if let photoSummary { Text(verbatim: photoSummary) }
            if let photoError { Text(verbatim: photoError).foregroundStyle(.red) }
        } header: {
            Text("Test photo")
        } footer: {
            Text("The photo is shown here only. It is not saved or sent anywhere. Short request forms change how the version, battery, feature and heartbeat requests are sent; use them only if the usual forms get no answer.")
        }
    }

    private func takeTestPhoto() async {
        photoError = nil
        photoSummary = nil
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let data = try await session.capturePhoto()
            let seconds = ProcessInfo.processInfo.systemUptime - started
            photo = UIImage(data: data)
            let size = photo.map { "\(Int($0.size.width))×\(Int($0.size.height)), " } ?? ""
            photoSummary = size + String(format: "%.1f KB in %.1f s", Double(data.count) / 1024, seconds)
        } catch {
            photo = nil
            photoError = error.localizedDescription
        }
    }

    // MARK: - Microphone

    private var microphoneSection: some View {
        Section {
            if session.microphoneOpen {
                Button("Stop the glasses microphone") { session.stopMicrophone() }
            } else {
                Button("Start the glasses microphone") {
                    do {
                        microphoneError = nil
                        try session.startMicrophone()
                    } catch {
                        microphoneError = error.localizedDescription
                    }
                }
                .disabled(!session.isConnected)
            }
            LabeledContent("Audio packets") { Text(verbatim: "\(session.microphonePackets)") }
            if let microphoneError { Text(verbatim: microphoneError).foregroundStyle(.red) }
        } header: {
            Text("Microphone")
        } footer: {
            Text("Counts the audio packets the glasses send. Nothing is recorded or played. The camera can't be used while the microphone is on.")
        }
    }

    // MARK: - Log

    /// Behind a disclosure: the hex is for whoever reads a report, not for the wearer.
    private var logSection: some View {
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
}

/// The link and lock in words, for the wearer-facing screens.
enum HeyCyanPhaseWords {
    static func phase(_ phase: HeyCyanLinkPhase) -> String {
        switch phase {
        case .idle: return String(localized: "Not connected")
        case .connecting: return String(localized: "Connecting…")
        case .discovering: return String(localized: "Finding the glasses' services…")
        case .opening: return String(localized: "Reading the glasses…")
        case .ready: return String(localized: "Connected")
        case .notThisFamily: return String(localized: "Not HeyCyan glasses")
        case .disconnected: return String(localized: "Disconnected")
        }
    }

    static func lock(_ lock: HeyCyanLockState) -> String {
        switch lock {
        case .unknown: return String(localized: "Not known yet")
        case .open: return String(localized: "Open (not locked)", defaultValue: "Open", comment: "The state of the glasses' lock, next to Locked. The English is only the word Open.")
        case .locked: return String(localized: "Locked")
        }
    }
}

extension HeyCyanPhotoQuality: Identifiable {
    var id: UInt8 { rawValue }
}
#endif
