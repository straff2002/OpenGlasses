import Foundation

/// What a live conversation does about its pictures while the app is not in front, and what is said
/// about it (Plan OT P0).
///
/// Two things stop them then. The camera gives up reconnecting and waits for the app to be opened,
/// and faces cannot be blurred, so with the blur on no picture may be sent. The conversation itself
/// carries on, so neither shows unless it is said. Every decision is here; the engine and the app
/// carry them out.
enum LockedSessionPolicy {

    /// Why the pictures stopped.
    enum Cause: CaseIterable, Hashable, Sendable {
        /// The face blur is on and cannot run, so nothing is sent.
        case blurUnavailable
        /// The camera stopped and starts again only once the app is opened.
        case cameraParked

        /// The reason as the session's instructions and the wearer are given it.
        var absence: LiveCameraAbsence {
            switch self {
            case .blurUnavailable: return .pausedForFaceBlur
            case .cameraParked: return .stoppedWhileAway
            }
        }
    }

    struct Reading: Equatable, Sendable {
        var presence: StreamEndRecoveryPolicy.Presence
        /// `nil` is a camera nobody can ask about, which is never read as a loss.
        var phase: CameraReadiness.Phase?
        /// Whether the camera is still meant to be running. A stop the wearer asked for, and glasses
        /// that refuse this app, are not undone by opening it.
        var cameraWanted: Bool
        var blurOn: Bool
        var blurCanRun: Bool
    }

    /// Whether a picture may be offered to the live model. With the blur on and unable to run,
    /// nothing is sent: not the picture, and not an opaque one in its place.
    static func sendsFrames(blurOn: Bool, blurCanRun: Bool) -> Bool {
        !blurOn || blurCanRun
    }

    /// Why there are no pictures now, or `nil` when neither cause holds. The blur comes first: while
    /// it cannot run, a camera that came back would still send nothing. Paused glasses keep their
    /// own reason, because opening the app does not unfold them.
    static func cause(for reading: Reading) -> Cause? {
        guard reading.cameraWanted, let phase = reading.phase,
              phase != .paused, phase != .stopping else { return nil }
        let parked = phase == .stopped
        if parked, reading.presence == .foreground { return nil }
        if !sendsFrames(blurOn: reading.blurOn, blurCanRun: reading.blurCanRun) { return .blurUnavailable }
        return parked ? .cameraParked : nil
    }

    /// Whether an owed line is said now: never over the assistant or VoiceOver, and never while the
    /// session has somebody speaking or no connection.
    static func delivery(stillOwed: Bool, route: AudibleLifecyclePolicy.SpeechRoute,
                         sessionQuiet: Bool) -> GlassesLinkCuePolicy.Delivery {
        let delivery = CompatibilityNoticePolicy.delivery(stillOwed: stillOwed, route: route)
        return delivery == .play && !sessionQuiet ? .wait : delivery
    }
}

/// What one live session has been through while the app was away, and what it still owes the wearer.
///
/// A cause has to last before it counts, so a glance at another app says nothing. Each is said once
/// a session, and the return is said once, when a picture arrives, only after one was heard.
struct LockedSessionWatch: Equatable {

    enum Line: Equatable, Sendable {
        case lost(LockedSessionPolicy.Cause)
        case back

        var wearerLine: String {
            switch self {
            case .lost(let cause): return cause.absence.wearerLine
            case .back: return String(localized: "The camera is back. I can see again.")
            }
        }
    }

    private struct Forming: Equatable {
        let cause: LockedSessionPolicy.Cause
        let since: Date
    }

    /// The cause that holds. It stays while the camera is on its way back, and ends with a picture.
    private(set) var cause: LockedSessionPolicy.Cause?
    /// The line waiting to be heard.
    private(set) var owed: Line?

    private var forming: Forming?
    private var gapSince: Date?
    private var said: Set<LockedSessionPolicy.Cause> = []
    /// The wearer heard that the pictures stopped and has not heard that they are back.
    private var owesReturn = false
    /// The app came forward before the owed line was heard, and the camera is not back yet.
    private var droppedUnheard = false
    private var handedOver = false

    mutating func follow(_ reading: LockedSessionPolicy.Reading, now: Date) {
        if let found = LockedSessionPolicy.cause(for: reading) {
            gapSince = nil
            if owed == .back { owe(nil) }
            if found == cause {
                forming = nil
                if droppedUnheard { oweLost(found) }
                return
            }
            let current = forming.flatMap { $0.cause == found ? $0 : nil } ?? Forming(cause: found, since: now)
            forming = current
            guard now.timeIntervalSince(current.since) >= LiveCameraWatch.settle else { return }
            forming = nil
            cause = found
            oweLost(found)
            return
        }
        forming = nil
        guard cause != nil else { return }
        // "Open the app" is no longer the thing to say.
        dropOwedLoss()
        guard let phase = reading.phase, LiveCameraWatch.isGap(phase) else {
            gapSince = nil
            return
        }
        // The app is in front and the camera is not coming back: an ordinary stop from here.
        let start = gapSince ?? now
        gapSince = start
        guard now.timeIntervalSince(start) >= LiveCameraWatch.settle else { return }
        gapSince = nil
        cause = nil
        droppedUnheard = false
    }

    /// A picture reached the session.
    mutating func notePicture() {
        forming = nil
        gapSince = nil
        cause = nil
        dropOwedLoss()
        droppedUnheard = false
        if owesReturn, owed != .back { owe(.back) }
    }

    /// The owed line, the first time it is asked for.
    mutating func takeNewlyOwed() -> Line? {
        guard let owed, !handedOver else { return nil }
        handedOver = true
        return owed
    }

    /// The line was played, or could not be. Only one that was heard counts as said.
    mutating func noteSpoken(_ line: Line, heard: Bool) {
        switch line {
        case .lost(let cause):
            if heard {
                said.insert(cause)
                owesReturn = true
            }
        case .back:
            owesReturn = false
        }
        if owed == line { owe(nil) }
    }

    private mutating func oweLost(_ cause: LockedSessionPolicy.Cause) {
        droppedUnheard = false
        owe(said.contains(cause) ? nil : .lost(cause))
    }

    private mutating func dropOwedLoss() {
        guard case .lost? = owed else { return }
        owe(nil)
        droppedUnheard = true
    }

    private mutating func owe(_ line: Line?) {
        owed = line
        handedOver = false
    }
}
