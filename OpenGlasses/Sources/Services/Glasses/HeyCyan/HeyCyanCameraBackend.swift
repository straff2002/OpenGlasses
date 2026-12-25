#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation
import UIKit

/// HeyCyan-family glasses behind `GlassesCameraBackend` (Plan IG P4).
///
/// Stills only, and slow: a photo is shot on the glasses and fetched over BLE in ~1 KB blocks
/// (field reports: 4–6 s for 25–35 KB at the lowest qualities; 512×384 at "smooth"). No live frames:
/// these glasses stream video only over their own Wi-Fi, which an iPhone cannot reach that way.
/// Camera and microphone are exclusive on this hardware. Button and voice events exist (`0x73`).
///
/// A still goes back through `CameraService.capturePhoto()` like any backend's, and from there
/// through the same privacy and photo-library rules; this backend adds no egress.
///
/// Nothing here touches Meta's link: not `GlassesConnectionService`, not DAT registration, not
/// `AppState.isConnected`. Readiness is this session's own (``judgesItsOwnLink``). There is no
/// permission to ask for: the authorisation lock is the vendor's, and the wearer clears it in the
/// vendor's app.
@MainActor
final class HeyCyanCameraBackend: GlassesCameraBackend {

    static let declaredCapabilities = CameraCapabilities(
        liveFrames: false,
        stillCapture: true,
        stillLatency: .seconds,
        concurrentWithMic: false,
        hardwareEvents: true
    )

    let capabilities = HeyCyanCameraBackend.declaredCapabilities
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = true

    let session: HeyCyanGlassesSession
    private var observers: Set<AnyCancellable> = []

    init(session: HeyCyanGlassesSession) {
        self.session = session
        session.$lockNotice
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] notice in self?.events.send(.transientNotice(notice)) }
            .store(in: &observers)
        session.$phase
            .removeDuplicates()
            .sink { [weak self] phase in
                guard phase == .disconnected else { return }
                self?.events.send(.frameCleared)
                self?.events.send(.status(.stopped))
            }
            .store(in: &observers)
    }

    var judgesItsOwnLink: Bool { true }

    /// Connected, past the opening requests, and not known to be locked. An unknown lock counts as
    /// ready: the first capture is what finds out. Never connects by itself; connecting is the
    /// wearer's choice on the diagnostics screen.
    func isReady(configuringIfNeeded: Bool) -> Bool {
        session.isConnected && session.lock != .locked
    }

    func ensurePermission() async throws {}

    func capturePhoto() async throws -> Data {
        guard session.isConnected else { throw HeyCyanCaptureError.notConnected }
        return try await session.capturePhoto()
    }

    func startStreaming() async throws {
        throw HeyCyanCameraBackendError.noLiveVideo
    }

    func stopStreaming() async {
        events.send(.status(.stopped))
        events.send(.frameCleared)
    }

    /// The session outlives the backend (the diagnostics screen shares it), so tearing down does not
    /// disconnect the glasses; it only stops this backend listening.
    func tearDown() async {
        observers.removeAll()
    }
}

enum HeyCyanCameraBackendError: Error, Equatable, LocalizedError {
    case noLiveVideo

    var errorDescription: String? {
        switch self {
        case .noLiveVideo:
            return String(localized: "These glasses don't stream live video to the app. They can take photos, which take a few seconds each.")
        }
    }
}

/// The glasses' own microphone stream, behind `GlassesMicrophoneBackend` (Plan IG P2). Hands over
/// encoded Opus packets exactly as received; decoding is `OpusPacketDecoder`'s job and wiring this
/// into the voice loop is a later phase. Exclusive with the camera.
@MainActor
final class HeyCyanMicrophoneBackend: GlassesMicrophoneBackend {

    let capabilities = MicrophoneCapabilities(
        streamsWearerAudio: true,
        liveStream: true,
        // These glasses also pair as an ordinary Bluetooth headset (CQ P0); unmeasured per model.
        routesViaBluetoothHFP: true,
        encoding: .opus16kMono
    )

    var onAudioFrame: ((Data) -> Void)?
    var onError: ((Error) -> Void)?

    private let session: HeyCyanGlassesSession

    init(session: HeyCyanGlassesSession) {
        self.session = session
        session.onMicrophonePackets = { [weak self] packets in
            for packet in packets { self?.onAudioFrame?(packet) }
        }
        session.onMicrophoneProblem = { [weak self] message in
            self?.onError?(HeyCyanMicrophoneBackendError.problem(message))
        }
    }

    var isAvailable: Bool { session.isConnected && session.lock != .locked }

    func startCapture() async throws {
        try session.startMicrophone()
    }

    func stopCapture() async {
        session.stopMicrophone()
    }

    func shutdown() async {
        if session.microphoneOpen { session.stopMicrophone() }
        session.onMicrophonePackets = nil
        session.onMicrophoneProblem = nil
    }

    func resetAfterError() {
        if session.microphoneOpen { session.stopMicrophone() }
    }
}

enum HeyCyanMicrophoneBackendError: Error, Equatable, LocalizedError {
    case problem(String)

    var errorDescription: String? {
        switch self {
        case .problem(let message): return message
        }
    }
}

extension HeyCyanGlassesSession {
    /// The one session the app holds, created on first use. Shared by the camera backend and the
    /// diagnostics screen, so a test photo and an app capture can never run on two links at once.
    static let shared = HeyCyanGlassesSession(
        transport: HeyCyanBLETransport(),
        isInUse: { GlassesFamily.chosen == .heyCyan && Config.heyCyanPeripheralID == $0.uuidString },
        isInForeground: { UIApplication.shared.applicationState != .background })

    var bleTransport: HeyCyanBLETransport? { transportForDiagnostics as? HeyCyanBLETransport }
}
#endif
