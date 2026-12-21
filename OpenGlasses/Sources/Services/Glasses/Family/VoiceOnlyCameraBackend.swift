#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation

/// The camera of glasses this app can only hear and speak through (Plan MF P0): none. It is never
/// ready, so a photo falls back to the phone's camera exactly as it does with no glasses at all, and
/// a start that asks for live video is refused in words.
@MainActor
final class VoiceOnlyCameraBackend: GlassesCameraBackend {
    let capabilities = CameraCapabilities.unavailable
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = false

    /// These glasses are not on Meta's link, so Meta's link has no say in whether they are ready.
    var judgesItsOwnLink: Bool { true }
    func isReady(configuringIfNeeded: Bool) -> Bool { false }

    func ensurePermission() async throws { throw Self.noCamera }
    func capturePhoto() async throws -> Data { throw Self.noCamera }
    func startStreaming() async throws { throw Self.noCamera }
    func stopStreaming() async {}
    func tearDown() async {}

    static var noCamera: CameraError {
        .unsupported(String(localized: "These glasses carry voice only. Use this iPhone's camera instead."))
    }
}
#endif
