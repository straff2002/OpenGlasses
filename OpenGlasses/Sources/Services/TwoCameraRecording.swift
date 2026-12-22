import AVFoundation
import Combine
import UIKit

/// The phone camera a recording adds to the glasses' picture.
enum RecordingPhoneCamera: String, CaseIterable, Sendable {
    case off, back, front

    var position: AVCaptureDevice.Position? {
        switch self {
        case .off: return nil
        case .back: return .back
        case .front: return .front
        }
    }
}

/// Where the phone's picture goes in a recording with both cameras (pure).
enum TwoCameraLayout: String, CaseIterable, Sendable {
    case bottomRight, bottomLeft, topRight, topLeft, half

    /// Where each picture is drawn. The canvas is always the size of the glasses' picture, so a
    /// recording never changes size when the phone's picture comes or goes.
    ///
    /// In a corner the phone's whole picture is shown, up to 30% of the width and 40% of the
    /// height. Half and half splits the longer side, glasses first; each picture fills its half.
    func frames(canvas: CGSize, phone: CGSize) -> (glasses: CGRect, phone: CGRect)? {
        guard canvas.width > 0, canvas.height > 0, phone.width > 0, phone.height > 0 else { return nil }
        let whole = CGRect(origin: .zero, size: canvas)
        if self == .half {
            let halves = canvas.height >= canvas.width
                ? whole.divided(atDistance: canvas.height / 2, from: .minYEdge)
                : whole.divided(atDistance: canvas.width / 2, from: .minXEdge)
            return (halves.slice, halves.remainder)
        }
        let scale = min(canvas.width * 0.30 / phone.width, canvas.height * 0.40 / phone.height)
        let size = CGSize(width: phone.width * scale, height: phone.height * scale)
        let margin = min(canvas.width, canvas.height) * 0.025
        let left = self == .topLeft || self == .bottomLeft
        let top = self == .topLeft || self == .topRight
        return (whole, CGRect(x: left ? margin : canvas.width - size.width - margin,
                              y: top ? margin : canvas.height - size.height - margin,
                              width: size.width, height: size.height))
    }

    /// `size` scaled to cover `rect`, centred on it.
    static func filling(_ rect: CGRect, with size: CGSize) -> CGRect {
        let scale = max(rect.width / size.width, rect.height / size.height)
        let scaled = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - scaled.width / 2, y: rect.midY - scaled.height / 2,
                      width: scaled.width, height: scaled.height)
    }

    func compose(glasses: UIImage, phone: UIImage) -> UIImage {
        guard let frames = frames(canvas: glasses.size, phone: phone.size) else { return glasses }
        let radius = self == .half ? 0 : min(glasses.size.width, glasses.size.height) * 0.015
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: glasses.size, format: format).image { context in
            for (image, rect, corner) in [(glasses, frames.glasses, 0), (phone, frames.phone, radius)] {
                context.cgContext.saveGState()
                UIBezierPath(roundedRect: rect, cornerRadius: corner).addClip()
                image.draw(in: Self.filling(rect, with: image.size))
                context.cgContext.restoreGState()
            }
        }
    }
}

/// The phone camera, as a recording asks for it.
protocol RecordingPhoneFrames: AnyObject {
    func claimRecordingFrames(position: AVCaptureDevice.Position, onFrame: @escaping @Sendable (UIImage) -> Void)
    func releaseRecordingFrames()
}

extension PhoneVideoSource: RecordingPhoneFrames {}

/// The glasses' and the phone's cameras as one picture, for a saved recording.
///
/// The glasses' frames set the pace and come from the blur relay. **Phone frames are never blurred**,
/// so while Blur Bystander Faces is on none is used: asked on every glasses frame, so turning it on
/// during a recording takes the phone's picture out at once. iOS stops the phone camera when the app
/// leaves the screen; the recording then carries on with the glasses alone rather than holding the
/// phone's last picture.
@MainActor
final class TwoCameraRecordingFeed {
    struct Choice: Equatable {
        var camera: RecordingPhoneCamera
        var layout: TwoCameraLayout
    }

    /// A phone picture older than this is not shown.
    nonisolated static let phoneFrameLifetime: TimeInterval = 1

    private let phone: RecordingPhoneFrames
    private let choice: () -> Choice
    private let isBlurOn: () -> Bool
    private let isCameraAuthorized: () -> Bool
    private let now: @Sendable () -> Date

    private let latest = LatestPhoneFrame()
    private let queue = DispatchQueue(label: "recording.two.cameras", qos: .userInitiated)
    private var glasses: AnyCancellable?
    private var recordingWatch: AnyCancellable?
    private var claimed: AVCaptureDevice.Position?
    private var isRecording = false

    init(phone: RecordingPhoneFrames,
         choice: @escaping () -> Choice = { Choice(camera: Config.recordingPhoneCamera, layout: Config.recordingLayout) },
         isBlurOn: @escaping () -> Bool,
         isCameraAuthorized: @escaping () -> Bool = { AVCaptureDevice.authorizationStatus(for: .video) == .authorized },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.phone = phone
        self.choice = choice
        self.isBlurOn = isBlurOn
        self.isCameraAuthorized = isCameraAuthorized
        self.now = now
    }

    /// Give the phone camera back whenever a recording ends, however it ended.
    func follow(recording: Published<Bool>.Publisher) {
        recordingWatch = recording.removeDuplicates().sink { [weak self] recording in
            self?.isRecording = recording
            if !recording { self?.stop() }
        }
    }

    /// What a recording about to start should record: `framePublisher` itself, or both cameras when
    /// the wearer has added the phone's. Call `stop()` if the recording then fails to start.
    func frames(from framePublisher: PassthroughSubject<UIImage, Never>) -> PassthroughSubject<UIImage, Never> {
        guard !isRecording else { return framePublisher }
        stop()
        guard wantedPosition != nil else { return framePublisher }
        let output = PassthroughSubject<UIImage, Never>()
        followChoice()
        glasses = framePublisher.sink { [weak self] image in self?.take(image, into: output) }
        return output
    }

    func stop() {
        glasses = nil
        releasePhone()
    }

    private var wantedPosition: AVCaptureDevice.Position? {
        guard !isBlurOn(), isCameraAuthorized() else { return nil }
        return choice().camera.position
    }

    private func followChoice() {
        let wanted = wantedPosition
        guard wanted != claimed else { return }
        guard let wanted else { return releasePhone() }
        claimed = wanted
        latest.open()
        phone.claimRecordingFrames(position: wanted) { [latest, now] image in latest.set(image, at: now()) }
    }

    private func releasePhone() {
        guard claimed != nil else { return }
        claimed = nil
        phone.releaseRecordingFrames()
        latest.close()
    }

    /// Every glasses frame goes through the queue, with or without a phone picture, so they stay in
    /// order. One that arrives while two are waiting is dropped: the recording runs in real time.
    private func take(_ image: UIImage, into output: PassthroughSubject<UIImage, Never>) {
        followChoice()
        guard latest.enter() else { return }
        let layout = choice().layout
        let inset = latest.frame(asOf: now(), lifetime: Self.phoneFrameLifetime)
        // Sent on from this one serial queue only; the recorder hops to its own.
        nonisolated(unsafe) let output = output
        queue.async { [latest] in
            output.send(inset.map { layout.compose(glasses: image, phone: $0) } ?? image)
            latest.leave()
        }
    }
}

/// The newest phone picture, and how many glasses frames are waiting to be drawn. Written from the
/// phone camera's queue and read on the main actor.
private final class LatestPhoneFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var image: UIImage?
    private var takenAt = Date.distantPast
    private var waiting = 0

    func open() { lock.withLock { isOpen = true } }

    /// Forgets the picture, and any that was already on its way.
    func close() { lock.withLock { isOpen = false; image = nil } }

    func set(_ new: UIImage, at date: Date) {
        lock.withLock {
            guard isOpen else { return }
            image = new
            takenAt = date
        }
    }

    func frame(asOf now: Date, lifetime: TimeInterval) -> UIImage? {
        lock.withLock { now.timeIntervalSince(takenAt) <= lifetime ? image : nil }
    }

    func enter() -> Bool {
        lock.withLock {
            guard waiting < 2 else { return false }
            waiting += 1
            return true
        }
    }

    func leave() { lock.withLock { waiting -= 1 } }
}
