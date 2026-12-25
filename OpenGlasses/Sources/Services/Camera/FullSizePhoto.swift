import Foundation
import ImageIO
import UniformTypeIdentifiers

// Plan OX: full-size photos from the glasses. Everything here is ours and compiled in every build.
// Only the channel that reaches Meta's experimental still capture is not: it lives in
// `Glasses/Experimental/`, in a flagged TestFlight build alone (Plan JV).

/// When a photo is taken at full size, and what stands in when that fails. Pure.
///
/// The glasses can send a larger still than the one taken from the running video, but not while
/// the video runs: it has to stop for the shot and start again after it. So a full-size photo is
/// for the photo the wearer asked for (one Avenkin then describes included), never for one taken to
/// answer a question, and never in the middle of something the video is feeding.
enum FullSizePhotoPolicy {

    enum Choice: Equatable, Sendable {
        case fullSize
        /// The still taken from the running video, as in every other build.
        case quick(Reason)
    }

    enum Reason: String, Equatable, Sendable {
        /// Taken to answer a question or for a tool: a quick answer is worth more than pixels.
        case notTheWearersShot
        /// This build, this pair or the wearer's switch does not offer it.
        case notOffered
        /// A recording, a broadcast, a call, a live session or a walking aid is using the video.
        case videoInUse
    }

    static func choice(wearersPhoto: Bool, offered: Bool, videoInUse: Bool) -> Choice {
        guard offered else { return .quick(.notOffered) }
        guard wearersPhoto else { return .quick(.notTheWearersShot) }
        guard !videoInUse else { return .quick(.videoInUse) }
        return .fullSize
    }

    /// Holders of the video that lose nothing when it pauses for a photo: the smart camera's hold is
    /// a follow-up window with nobody watching.
    static let holdersThatCanWait: Set<CameraStreamClaims.Owner> = [.smartCamera]

    static func videoInUse(unclaimedConsumers: Bool, holders: Set<CameraStreamClaims.Owner>) -> Bool {
        unclaimedConsumers || !holders.subtracting(holdersThatCanWait).isEmpty
    }

    enum Fallback: Equatable, Sendable {
        /// Take the ordinary still now: barely any time has passed.
        case quickPhoto
        /// Use the video frame from just before the shot. By now the wearer may be looking at
        /// something else, so a photo taken late would be a photo of the wrong thing.
        case momentFrame
        case fail
    }

    /// How long after the shot was asked for an ordinary still is still a photo of the same thing.
    static let quickPhotoWindow: Duration = .seconds(5)

    static func fallback(after elapsed: Duration, hasMomentFrame: Bool) -> Fallback {
        if elapsed < quickPhotoWindow { return .quickPhoto }
        return hasMomentFrame ? .momentFrame : .fail
    }

    /// How long the video has to let go of the camera before the shot is asked for anyway.
    static let setAsideLimit: Duration = .seconds(2)
    /// How often, and for how long each time, the video is asked back after the shot before the
    /// reconnect ladder takes over.
    static let videoRestartAttempts = 3
    static let videoRestartLimit: Duration = .seconds(5)
}

/// Why a full-size photo did not arrive. The case name is what the log carries.
enum FullSizePhotoFailure: String, Error, Equatable, Sendable, CaseIterable {
    // The glasses' own answers.
    case notReady, captureFailed, setupFailed, busy, serviceUnavailable
    case permissionDenied, deviceHealth, disconnected, unknown
    // Ours.
    /// The still capture never said it was ready.
    case neverReady
    /// It stopped under the shot.
    case closed
    /// No photo, and no more of one arriving.
    case timedOut
    /// Something arrived that is not a picture.
    case unreadable
}

/// What the still capture says, in the app's own words.
enum FullSizePhotoEvent: Equatable, Sendable {
    case ready
    case closed
    /// How much of the photo has crossed.
    case progress(received: UInt64, total: UInt64)
    case photo(Data)
    case failed(FullSizePhotoFailure)
}

/// One opening of the glasses' still capture. Events arrive on the main actor from the moment it is
/// made, so nothing is missed between `start()` and the first answer.
@MainActor
protocol FullSizePhotoChannel: AnyObject {
    func start()
    func takePhoto()
    /// Stops it and waits, for a bounded time, until the camera is free for the video again.
    func close() async
}

/// One full-size photo: bring the still capture up while the video still runs, stop the video, ask
/// for the photo and wait for it.
///
/// The order is Meta's own sample app's. The still capture cannot wake a camera that is off, and it
/// is refused while video is running, so the video starts the camera and then steps aside.
@MainActor
final class FullSizePhotoExchange {

    struct Limits: Sendable {
        /// For the still capture to come up, a second try included.
        var ready: Duration = .seconds(8)
        var startAttempts = 2
        var startRetryDelay: Duration = .milliseconds(500)
        /// With nothing more of the photo arriving. A full-size photo is several megabytes and
        /// crosses in pieces, so a slow one is waited for as long as it moves.
        var silence: Duration = .seconds(12)
        /// However well it is moving.
        var total: Duration = .seconds(45)
        var poll: Duration = .milliseconds(50)
    }

    private let limits: Limits
    private var isReady = false
    private var hasAsked = false
    private var photo: Data?
    private var failure: FullSizePhotoFailure?
    private var bytesReceived: UInt64 = 0
    private var lastMovement = ContinuousClock.now

    init(limits: Limits = Limits()) {
        self.limits = limits
    }

    func receive(_ event: FullSizePhotoEvent) {
        switch event {
        case .ready:
            isReady = true
        case .closed:
            // Closed is also the state it is born in, so it means something only once it was up.
            guard isReady else { return }
            isReady = false
            note(.closed)
        case .progress(let received, _):
            guard received > bytesReceived else { return }
            bytesReceived = received
            lastMovement = .now
        case .photo(let data):
            // A press of the glasses' own button arrives here too. One from before the shot was
            // asked for is not this photo.
            guard hasAsked, photo == nil else { return }
            if PhotoFileFacts(data) == nil { note(.unreadable) } else { photo = data }
        case .failed(let reason):
            note(reason)
        }
    }

    /// The first reason is the cause; what follows it is usually the closing down.
    private func note(_ reason: FullSizePhotoFailure) {
        if failure == nil { failure = reason }
    }

    /// Throws `FullSizePhotoFailure`, or `CancellationError`. The caller closes the channel.
    func run(on channel: any FullSizePhotoChannel, setVideoAside: () async -> Void) async throws -> Data {
        try await bringUp(channel)
        await setVideoAside()
        if let failure { throw failure }

        hasAsked = true
        lastMovement = .now
        let deadline = ContinuousClock.now + limits.total
        channel.takePhoto()
        while true {
            if let photo { return photo }
            if let failure { throw failure }
            let now = ContinuousClock.now
            if now >= deadline || now - lastMovement >= limits.silence { throw FullSizePhotoFailure.timedOut }
            try await Task.sleep(for: limits.poll)
        }
    }

    private func bringUp(_ channel: any FullSizePhotoChannel) async throws {
        let deadline = ContinuousClock.now + limits.ready
        var attempt = 1
        channel.start()
        while !isReady {
            if failure == .setupFailed, attempt < limits.startAttempts {
                // Meta documents setup as failing now and then; the same capture can be started again.
                attempt += 1
                failure = nil
                try await Task.sleep(for: limits.startRetryDelay)
                channel.start()
            }
            if let failure { throw failure }
            guard ContinuousClock.now < deadline else { throw FullSizePhotoFailure.neverReady }
            try await Task.sleep(for: limits.poll)
        }
    }
}

/// What a photo's bytes say about themselves, from the file's header alone: nothing is decoded.
/// Nil when they are not a picture.
struct PhotoFileFacts: Equatable, Sendable {
    let width: Int
    let height: Int
    /// "jpg", "heic": what a file holding these bytes should be called.
    let fileExtension: String

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        self.width = width
        self.height = height
        fileExtension = Self.fileExtension(forType: identifier)
    }

    static func fileExtension(forType identifier: String) -> String {
        // The system's own answer for JPEG is "jpeg"; every photo this app has written is "jpg".
        if identifier == UTType.jpeg.identifier { return "jpg" }
        return UTType(identifier)?.preferredFilenameExtension ?? "jpg"
    }
}
