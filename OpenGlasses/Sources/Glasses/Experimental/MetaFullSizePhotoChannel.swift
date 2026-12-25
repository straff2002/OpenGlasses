#if DAT_EXPERIMENTAL
import Foundation
import MWDATCamera
import MWDATCore

// Plan OW: the only code that touches the SDK's [Experimental] standalone photo capture. Compiled
// only in a project generated with AVENKIN_DAT_EXPERIMENTAL=1 (TestFlight only, never submitted for
// review); `DATExperimentalGuardTests` keeps it that way.

/// The one size a photo is ever asked for at. `DATExperimentalGuardTests` pins this line's use.
enum FullSizePhotoConfiguration {
    static let resolution: PhotoResolution = .full
    static let quality: PhotoQuality = .high
}

/// Meta's `Camera.photo`, for one photo. It hangs off the camera `MetaCameraBackend` already holds,
/// so it opens no session and adds no capability of its own.
@MainActor
final class MetaFullSizePhotoChannel: FullSizePhotoChannel {
    private let photo: MWDATCamera.Photo
    private let sink: @MainActor @Sendable (FullSizePhotoEvent) -> Void
    private let tokens = ListenerTokenBag()
    /// `Photo` has no state to read, so the last one it announced is kept. It is born stopped.
    private var isDown = true

    /// How long `close()` waits for the camera to be let go.
    static let closeLimit: Duration = .seconds(2)

    init(camera: MWDATCamera.Camera, sink: @escaping @MainActor @Sendable (FullSizePhotoEvent) -> Void) {
        photo = camera.photo
        self.sink = sink
        // The publishers replay nothing, so all four are listened to before `start()`.
        photo.statePublisher.listen { [weak self] state in
            Task { @MainActor in self?.heard(state) }
        }.store(in: tokens)
        photo.photoDataPublisher.listen { capture in
            Task { @MainActor in sink(.photo(capture.imageData)) }
        }.store(in: tokens)
        photo.transferProgressPublisher.listen { progress in
            Task { @MainActor in
                sink(.progress(received: progress.bytesReceived, total: progress.totalBytes))
            }
        }.store(in: tokens)
        photo.errorPublisher.listen { error in
            let reason = MetaFullSizePhotoChannel.failure(error)
            Task { @MainActor in sink(.failed(reason)) }
        }.store(in: tokens)
    }

    func start() {
        isDown = false
        photo.start()
    }

    func takePhoto() {
        photo.capturePhoto(resolution: FullSizePhotoConfiguration.resolution,
                           quality: FullSizePhotoConfiguration.quality)
    }

    func close() async {
        photo.stop()
        let deadline = ContinuousClock.now + Self.closeLimit
        while !isDown, ContinuousClock.now < deadline {
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { break }
        }
        await tokens.cancelAll()
    }

    private func heard(_ state: PhotoState) {
        switch state {
        case .started:
            sink(.ready)
        case .stopped:
            isDown = true
            sink(.closed)
        case .starting, .stopping:
            break
        @unknown default:
            break
        }
    }

    nonisolated static func failure(_ error: PhotoError) -> FullSizePhotoFailure {
        switch error {
        case .notReady: return .notReady
        case .captureFailure: return .captureFailed
        case .sessionSetupFailed: return .setupFailed
        case .busy: return .busy
        case .serviceUnavailable: return .serviceUnavailable
        case .permissionDenied: return .permissionDenied
        case .deviceHealthCritical: return .deviceHealth
        case .deviceDisconnected: return .disconnected
        @unknown default: return .unknown
        }
    }
}
#endif
