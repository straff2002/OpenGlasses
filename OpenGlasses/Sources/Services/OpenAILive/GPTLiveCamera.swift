import Combine
import Foundation
import UIKit

/// What the app knows about the wearer's view, read about once a second while a session runs.
struct GPTLiveCameraState {
    /// The session holds the glasses camera and it is streaming.
    var isOn = false
    /// The frame a pin holds, already blurred when the blur is on.
    var pinned: UIImage?
    var isBlurOn = false
    var isPhoneActive = true
    var powerMultiplier: Double = 1
}

/// Where a GPT-Live session's frames come from: the app's privacy-filtered relay, and the state
/// that decides whether they are sent.
struct GPTLiveCameraSource {
    let frames: PassthroughSubject<UIImage, Never>
    let state: @MainActor () -> GPTLiveCameraState
}

enum GPTLiveCameraPolicy {
    /// This long without a frame is no longer a live view.
    static let stallAfter: TimeInterval = 3

    static func view(isOn: Bool, isPinned: Bool, isBlurOn: Bool, isPhoneActive: Bool,
                     secondsWithoutFrame: TimeInterval) -> GPTLiveCameraNotes.View {
        guard isOn else { return .off }
        if isPinned { return .pinned }
        guard secondsWithoutFrame >= stallAfter else { return .on }
        // The blur can't run on a locked phone, and an unblurred frame is never sent instead.
        return isBlurOn && !isPhoneActive ? .withheld : .off
    }
}

/// Puts the camera on a session's video track and takes it off again, and tells the model which.
@MainActor
final class GPTLiveCamera {
    typealias Schedule = GPTLiveSessionService.Schedule

    static let tickInterval: TimeInterval = 1
    static var lockedLine: String { String(localized: "The camera view is paused while the phone is locked.") }

    /// A quiet note for the model.
    var onNote: ((String) -> Void)?
    /// A line for the wearer.
    var onSay: ((String) -> Void)?
    private(set) var framesSent = 0

    private let source: GPTLiveCameraSource
    private let transport: GPTLiveMediaTransport
    private let schedule: Schedule
    private let clock: () -> TimeInterval
    private var notes: GPTLiveCameraNotes
    private var feed: GPTLiveVideoFeed?
    private var cancelTick: (() -> Void)?
    private var lastFrame: TimeInterval = 0
    private var isAttached = false
    private var isHeld = false
    private var hasSaidLocked: Bool

    /// `startsOn` is what the session's instructions said about the view.
    init(source: GPTLiveCameraSource, transport: GPTLiveMediaTransport, startsOn: Bool, hasSaidLocked: Bool,
         schedule: @escaping Schedule, clock: @escaping () -> TimeInterval) {
        self.source = source
        self.transport = transport
        self.schedule = schedule
        self.clock = clock
        self.hasSaidLocked = hasSaidLocked
        notes = GPTLiveCameraNotes(view: startsOn ? .on : .off)
    }

    var view: GPTLiveCameraNotes.View { notes.view }
    var saidLocked: Bool { hasSaidLocked }

    /// Call once the session has started.
    func start() {
        guard feed == nil else { return }
        lastFrame = clock()
        let feed = GPTLiveVideoFeed(clock: clock) { [weak self] in self?.receive($0) }
        self.feed = feed
        feed.start(from: source)
        tick()
    }

    func stop() {
        cancelTick?()
        cancelTick = nil
        feed?.stop()
        feed = nil
        detach()
    }

    /// A tool is using the camera, so a gap in the frames is expected.
    func hold() { isHeld = true }

    func resume() {
        isHeld = false
        lastFrame = clock()
    }

    /// After standby the model's last picture can be from before the pause.
    func sessionResumed() { onNote?(notes.sessionResumed()) }

    private func tick() {
        update()
        cancelTick = schedule(Self.tickInterval) { [weak self] in self?.tick() }
    }

    private func update() {
        let state = source.state()
        feed?.setPowerMultiplier(state.powerMultiplier)
        if !state.isOn || state.pinned != nil || isHeld { lastFrame = clock() }
        let view = GPTLiveCameraPolicy.view(isOn: state.isOn, isPinned: state.pinned != nil,
                                            isBlurOn: state.isBlurOn, isPhoneActive: state.isPhoneActive,
                                            secondsWithoutFrame: clock() - lastFrame)
        switch view {
        case .on, .pinned: attach()
        case .off, .withheld: detach()
        }
        if let note = notes.changed(to: view) {
            onNote?(note)
            PrivacyLog.realtimeSession(.openai, .postConnectState, detail: PrivacyToken("gptLiveCamera"),
                                       state: PrivacyToken(Self.logName(view)), count: framesSent)
            if view == .withheld, !hasSaidLocked {
                hasSaidLocked = true
                onSay?(Self.lockedLine)
            }
        }
        // Sent again and again, because a track that stops carrying frames is no view at all.
        if let pinned = state.pinned, state.isOn { push(GPTLiveVideoFeed.scaled(pinned)) }
    }

    private func receive(_ image: UIImage) {
        lastFrame = clock()
        let isPinned = notes.view == .pinned
        // The first frame after a gap brings the view back at once rather than at the next tick.
        if !isPinned, notes.view != .on { update() }
        if notes.view == .on { push(image) }
    }

    private func push(_ image: UIImage) {
        guard isAttached else { return }
        framesSent += 1
        transport.pushVideoFrame(image)
    }

    private func attach() {
        guard !isAttached else { return }
        isAttached = true
        transport.attachCamera()
    }

    private func detach() {
        guard isAttached else { return }
        isAttached = false
        transport.detachCamera()
    }

    private static func logName(_ view: GPTLiveCameraNotes.View) -> String {
        switch view {
        case .on: return "on"
        case .off: return "off"
        case .pinned: return "pinned"
        case .withheld: return "withheld"
        }
    }
}
