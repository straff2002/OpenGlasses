#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation

/// EYEVUE glasses behind `GlassesCameraBackend` (Plan OZ). Stills only: a 320×180 photo over Bluetooth, about
/// three seconds each. Full-size photos and video need the glasses' own Wi-Fi, which this app doesn't join.
///
/// A still goes back through `CameraService.capturePhoto()` like any backend's, under the same privacy
/// and photo library rules. Readiness is this session's own, never Meta's link (``judgesItsOwnLink``).
@MainActor
final class EyevueCameraBackend: GlassesCameraBackend {

    static let declaredCapabilities = CameraCapabilities(
        liveFrames: false, stillCapture: true, stillLatency: .seconds,
        concurrentWithMic: false, hardwareEvents: false)

    let capabilities = EyevueCameraBackend.declaredCapabilities
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = true

    private let session: EyevueGlassesSession
    private var phaseObserver: AnyCancellable?

    init(session: EyevueGlassesSession) {
        self.session = session
        phaseObserver = session.$phase.removeDuplicates().sink { [weak self] phase in
            guard phase == .disconnected else { return }
            self?.events.send(.frameCleared)
            self?.events.send(.status(.stopped))
        }
    }

    var judgesItsOwnLink: Bool { true }

    /// Never connects by itself: that is the wearer's press.
    func isReady(configuringIfNeeded: Bool) -> Bool { session.isConnected }

    func ensurePermission() async throws {}

    func capturePhoto() async throws -> Data { try await session.capturePhoto() }

    func startStreaming() async throws { throw HeyCyanCameraBackendError.noLiveVideo }

    func stopStreaming() async {
        events.send(.status(.stopped))
        events.send(.frameCleared)
    }

    /// The session outlives the camera (the screens share it), so the glasses stay connected.
    func tearDown() async { phaseObserver = nil }
}
#endif
