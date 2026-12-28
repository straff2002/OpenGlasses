import Combine
import Foundation

/// A still-only camera using the same authorised Custom View session as the HUD.
@MainActor
final class RokidCameraBackend: GlassesCameraBackend {
    let capabilities = CameraCapabilities(
        liveFrames: false, stillCapture: true, stillLatency: .seconds,
        concurrentWithMic: true, hardwareEvents: false
    )
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    let judgesItsOwnLink = true
    private let session: RokidSession

    init(session: RokidSession? = nil) {
        self.session = session ?? .shared
    }

    var permissionGranted: Bool {
        get { session.cameraAllowed }
        set { /* Only the companion app can grant this scope. */ }
    }

    func isReady(configuringIfNeeded: Bool) -> Bool {
        session.isConnected && permissionGranted
    }

    func ensurePermission() async throws {
        guard permissionGranted else { throw RokidError.cameraDenied }
    }

    func capturePhoto() async throws -> Data {
        try await session.capture()
    }

    func startStreaming() async throws { throw RokidCameraError.liveFramesUnavailable }

    func stopStreaming() async {
        events.send(.status(.stopped))
        events.send(.frame(nil, fresh: false))
    }

    func tearDown() async {
        // A display-only connection is independent of the chosen camera.
        await stopStreaming()
    }
}

enum RokidCameraError: LocalizedError {
    case liveFramesUnavailable
    var errorDescription: String? { String(localized: "Rokid glasses do not stream live frames to the app.") }
}
