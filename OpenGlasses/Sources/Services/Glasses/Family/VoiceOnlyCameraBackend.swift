#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation

/// The camera of glasses that have none this app can reach: a pair it only hears and speaks through
/// (Plan MF P0), or a pair that is only a display (Plan OP). It is never
/// ready, so a photo falls back to the phone's camera exactly as it does with no glasses at all, and
/// a start that asks for live video is refused in words.
@MainActor
final class VoiceOnlyCameraBackend: GlassesCameraBackend {
    let capabilities = CameraCapabilities.unavailable
    let events = PassthroughSubject<CameraBackendEvent, Never>()
    var permissionGranted = false
    private let refusal: CameraError

    /// - Parameter refusal: what to say when a photo is asked for; ``noCamera`` when nil.
    init(noCamera refusal: CameraError? = nil) { self.refusal = refusal ?? Self.noCamera }

    /// These glasses are not on Meta's link, so Meta's link has no say in whether they are ready.
    var judgesItsOwnLink: Bool { true }
    func isReady(configuringIfNeeded: Bool) -> Bool { false }

    func ensurePermission() async throws { throw refusal }
    func capturePhoto() async throws -> Data { throw refusal }
    func startStreaming() async throws { throw refusal }
    func stopStreaming() async {}
    func tearDown() async {}

    static var noCamera: CameraError {
        .unsupported(String(localized: "These glasses carry voice only. Use this iPhone's camera instead."))
    }

    static var displayOnly: CameraError {
        .unsupported(String(localized: "These glasses have no camera. Use this iPhone's camera instead."))
    }
}
#endif
