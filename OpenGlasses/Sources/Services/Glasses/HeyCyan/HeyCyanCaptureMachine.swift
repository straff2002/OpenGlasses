import Foundation

/// Why a capture from HeyCyan-family glasses did not produce a photo. User-readable: these are what
/// the camera backend throws.
enum HeyCyanCaptureError: Error, Equatable, LocalizedError {
    /// The authorisation gate is closed (the glasses answered `03`).
    case locked
    /// The glasses' microphone stream is open; camera and microphone are exclusive on this hardware.
    case microphoneOpen
    /// The glasses are in Wi-Fi transfer mode, which also excludes the camera.
    case transferMode
    case notConnected
    /// Another capture held the camera for longer than the queue allows.
    case busy
    /// The glasses never said a photo was taken.
    case photoNotTaken
    /// A photo was taken but its transfer failed twice.
    case transferFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .locked:
            return String(localized: "These glasses are locked. Open the HeyCyan app once to unlock them, then come back. You'll need to do this again each time the glasses restart.")
        case .microphoneOpen:
            return String(localized: "The glasses can't take a photo while their microphone is streaming. Stop listening, then try again.")
        case .transferMode:
            return String(localized: "The glasses are transferring files and can't take a photo right now.")
        case .notConnected:
            return String(localized: "The glasses aren't connected.")
        case .busy:
            return String(localized: "The glasses were still busy with the last photo. Try again in a moment.")
        case .photoNotTaken:
            return String(localized: "The glasses didn't take the photo. Try again.")
        case .transferFailed:
            return String(localized: "The photo was taken but couldn't be fetched from the glasses.")
        case .cancelled:
            return String(localized: "The photo was cancelled.")
        }
    }
}

/// The capture state machine for HeyCyan-family glasses (Plan IG P2/P4). Pure: no Bluetooth, no
/// clock, no tasks. The session feeds it inputs with the current time and performs the effects it
/// returns.
///
/// # The sequence, and where each number comes from (`docs/heycyan-protocol.md` §4.3, §4.10)
///
/// 1. **One capture at a time.** A request while another runs waits for it, at most ``queueCap``
///    (15 s, field report: a second request cut the first transfer off and neither photo arrived).
///    There is no transaction id, so nothing else is safe.
/// 2. **Refusals before anything is sent:** not connected; locked; the glasses' microphone stream
///    open (camera and microphone are exclusive); transfer mode.
/// 3. **Clear the way.** Within ``micStopSettle`` of our microphone stream stopping, wait it out (a
///    photo requested as voice mode ends is lost). If the glasses' own voice mode is active (wake
///    word), release it with mode `0B` and wait the same time. The source waits 300 ms, a field
///    report ~700 ms; the longer is used.
/// 4. **Shoot**, by ``Strategy``: ``Strategy/aiPhotoOnly`` (default) sends `02 01 06 q q` and nothing
///    else — the plain shutter `02 01 01` was acknowledged and stored no photo on one firmware;
///    ``Strategy/qualityThenShutter`` sends the quality, waits ``shutterDelay`` and sends `02 01 01`
///    unless the photo-taken event already came (the source's sequence).
/// 5. **Wait for photo-taken** (`0x73` type `02`), up to ``photoReadyTimeout``. Only an event that
///    arrives after our command counts; one from before is never read as ours.
/// 6. **Settle** ``settleDelay`` before the first block request. The spec records two readings of
///    where 250 ms goes: between quality and shutter (source) and between photo-taken and the first
///    block request (field report). This machine does both — the union is the safer reading.
/// 7. **Fetch blocks**, one outstanding request at a time, each block within ``blockTimeout`` and
///    re-requested (the *same* index) at most ``maxBlockRerequests`` times; the attempt capped at
///    ``attemptCap(total:)``.
/// 8. **One retry at most**, into a fresh ``HeyCyanPhotoAssembler``, after a ``quietWindow`` with no
///    blocks arriving, so late blocks of the first attempt cannot corrupt the second.
/// 9. **Never re-send a shutter** on an unobserved result: re-requesting a block is safe, a second
///    shutter takes a second photo. A capture that gave up after shooting leaves a photo "owed" for
///    ``owedPhotoWindow``; a later photo-taken event in that window is dropped as stale, and the next
///    capture waits for the window (or the stale event) first, so the old photo is never returned for
///    a new question.
/// 10. **Locked** (a `03` control reply) fails the capture and every queued one at once, no retry.
///     **Disconnect** fails everything and clears ownership.
///
/// An acknowledgement of the shoot command is logged, never trusted: hardware acknowledges accepted
/// and ignored commands alike (`CaptureControlReply`).
struct HeyCyanCaptureMachine {

    typealias RequestID = Int

    enum Strategy: String, CaseIterable, Sendable {
        case aiPhotoOnly
        case qualityThenShutter
    }

    // MARK: Timings

    static let queueCap: TimeInterval = 15
    static let micStopSettle: TimeInterval = 0.7
    static let shutterDelay: TimeInterval = 0.25
    /// Source 4 s, the brief 5 s, another client 6 s: the longest working value.
    static let photoReadyTimeout: TimeInterval = 6
    static let settleDelay: TimeInterval = 0.25
    static let blockTimeout: TimeInterval = 1.5
    static let maxBlockRerequests = 3
    static let quietWindow: TimeInterval = 1.0
    /// The quiet window stretches while late blocks keep arriving, but not past this.
    static let quietWindowCap: TimeInterval = 3.0
    static let owedPhotoWindow: TimeInterval = 12

    /// Per-attempt cap: 10 s, or the source's `3 s + 600 ms × total` once the total is known,
    /// whichever is longer, and never over 30 s (a slow link carries ~4 KB/s).
    static func attemptCap(total: UInt16?) -> TimeInterval {
        guard let total else { return 10 }
        return min(max(10, 3 + 0.6 * Double(total)), 30)
    }

    // MARK: Inputs and effects

    /// What the session knows about the glasses when it hands an input over.
    struct Conditions: Equatable {
        var isConnected = false
        var isLocked = false
        var microphoneStreamOpen = false
        var transferMode = false
        var glassesVoiceActive = false
        /// Set when our microphone stream stopped: no photo before this time.
        var photoBlockedUntil: TimeInterval?
    }

    enum Input: Equatable {
        case request(RequestID)
        case cancel(RequestID)
        case controlReply(CaptureControlReply)
        case photoTaken
        case block(HeyCyanPhotoBlock)
        case disconnected
        case tick
    }

    enum Effect: Equatable {
        case send(CaptureCommand)
        case finished(RequestID, Result<Data, HeyCyanCaptureError>)
        case note(String)
    }

    // MARK: State

    enum Phase: Equatable {
        case idle
        case clearingTheWay(until: TimeInterval)
        case qualitySent(shutterAt: TimeInterval)
        case awaitingPhotoTaken(deadline: TimeInterval)
        case settling(until: TimeInterval)
        case fetching(Fetch)
        case quietBeforeRetry(until: TimeInterval, latest: TimeInterval)
    }

    struct Fetch: Equatable {
        var attempt: Int
        var assembler = HeyCyanPhotoAssembler()
        var wanted: UInt16 = 0
        var blockDeadline: TimeInterval
        var rerequests = 0
        var startedAt: TimeInterval
    }

    var strategy: Strategy = .aiPhotoOnly
    var quality: HeyCyanPhotoQuality = .smooth
    var conditions = Conditions()

    private(set) var phase: Phase = .idle
    private(set) var current: RequestID?
    private(set) var queue: [(id: RequestID, since: TimeInterval)] = []
    private(set) var owedPhotoUntil: TimeInterval?

    init(strategy: Strategy = .aiPhotoOnly, quality: HeyCyanPhotoQuality = .smooth) {
        self.strategy = strategy
        self.quality = quality
    }

    var isBusy: Bool { current != nil }
    var queuedCount: Int { queue.count }

    // MARK: - Handling

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .request(let id): request(id, at: now, into: &effects)
        case .cancel(let id): cancel(id, at: now, into: &effects)
        case .controlReply(let reply): controlReply(reply, into: &effects)
        case .photoTaken: photoTaken(at: now, into: &effects)
        case .block(let block): receive(block, at: now, into: &effects)
        case .disconnected: failEverything(.notConnected, into: &effects); owedPhotoUntil = nil
        case .tick: tick(at: now, into: &effects)
        }
        if current == nil { startNextIfPossible(at: now, into: &effects) }
        return effects
    }

    private func refusal() -> HeyCyanCaptureError? {
        if !conditions.isConnected { return .notConnected }
        if conditions.isLocked { return .locked }
        if conditions.microphoneStreamOpen { return .microphoneOpen }
        if conditions.transferMode { return .transferMode }
        return nil
    }

    private mutating func request(_ id: RequestID, at now: TimeInterval, into effects: inout [Effect]) {
        if let refusal = refusal() {
            effects.append(.finished(id, .failure(refusal)))
            return
        }
        queue.append((id, now))
    }

    private mutating func startNextIfPossible(at now: TimeInterval, into effects: inout [Effect]) {
        guard current == nil, !queue.isEmpty else { return }
        if let owed = owedPhotoUntil, now < owed { return }
        owedPhotoUntil = nil
        let next = queue.removeFirst()
        if let refusal = refusal() {
            effects.append(.finished(next.id, .failure(refusal)))
            startNextIfPossible(at: now, into: &effects)
            return
        }
        current = next.id
        if let blocked = conditions.photoBlockedUntil, now < blocked {
            phase = .clearingTheWay(until: blocked)
            effects.append(.note("waiting for the microphone to close before the photo"))
        } else if conditions.glassesVoiceActive {
            effects.append(.send(.control(.setMode(.speechRecognitionStop))))
            phase = .clearingTheWay(until: now + Self.micStopSettle)
            effects.append(.note("releasing the glasses' voice mode before the photo"))
        } else {
            shoot(at: now, into: &effects)
        }
    }

    private mutating func shoot(at now: TimeInterval, into effects: inout [Effect]) {
        effects.append(.send(.control(.aiPhoto(quality: quality))))
        switch strategy {
        case .aiPhotoOnly:
            phase = .awaitingPhotoTaken(deadline: now + Self.photoReadyTimeout)
        case .qualityThenShutter:
            phase = .qualitySent(shutterAt: now + Self.shutterDelay)
        }
    }

    private mutating func tick(at now: TimeInterval, into effects: inout [Effect]) {
        expireQueue(at: now, into: &effects)
        if let owed = owedPhotoUntil, now >= owed { owedPhotoUntil = nil }
        switch phase {
        case .idle:
            break
        case .clearingTheWay(let until):
            if now >= until { shoot(at: now, into: &effects) }
        case .qualitySent(let shutterAt):
            if now >= shutterAt {
                effects.append(.send(.control(.setMode(.photo))))
                phase = .awaitingPhotoTaken(deadline: now + Self.photoReadyTimeout)
            }
        case .awaitingPhotoTaken(let deadline):
            if now >= deadline {
                // The shutter went out and nothing came back: the photo may still turn up.
                owedPhotoUntil = now + Self.owedPhotoWindow
                finishCurrent(.failure(.photoNotTaken), into: &effects)
            }
        case .settling(let until):
            if now >= until { startAttempt(1, at: now, into: &effects) }
        case .fetching(var fetch):
            if now - fetch.startedAt >= Self.attemptCap(total: fetch.assembler.total) {
                attemptFailed(fetch, reason: "attempt cap reached", at: now, into: &effects)
            } else if now >= fetch.blockDeadline {
                if fetch.rerequests < Self.maxBlockRerequests {
                    fetch.rerequests += 1
                    fetch.blockDeadline = now + Self.blockTimeout
                    phase = .fetching(fetch)
                    effects.append(.send(.photoBlock(index: fetch.wanted)))
                    effects.append(.note("block \(fetch.wanted) re-requested (\(fetch.rerequests))"))
                } else {
                    attemptFailed(fetch, reason: "block \(fetch.wanted) never arrived", at: now, into: &effects)
                }
            }
        case .quietBeforeRetry(let until, _):
            if now >= until { startAttempt(2, at: now, into: &effects) }
        }
    }

    private mutating func expireQueue(at now: TimeInterval, into effects: inout [Effect]) {
        let expired = queue.filter { now - $0.since >= Self.queueCap }
        guard !expired.isEmpty else { return }
        queue.removeAll { now - $0.since >= Self.queueCap }
        for item in expired { effects.append(.finished(item.id, .failure(.busy))) }
    }

    private mutating func photoTaken(at now: TimeInterval, into effects: inout [Effect]) {
        switch phase {
        case .awaitingPhotoTaken, .qualitySent:
            phase = .settling(until: now + Self.settleDelay)
        default:
            if owedPhotoUntil != nil {
                owedPhotoUntil = nil
                effects.append(.note("late photo-taken event dropped as stale"))
            } else {
                effects.append(.note("photo-taken event with no capture waiting; ignored"))
            }
        }
    }

    private mutating func startAttempt(_ attempt: Int, at now: TimeInterval, into effects: inout [Effect]) {
        phase = .fetching(Fetch(attempt: attempt, blockDeadline: now + Self.blockTimeout, startedAt: now))
        effects.append(.send(.photoBlock(index: 0)))
    }

    private mutating func receive(_ block: HeyCyanPhotoBlock, at now: TimeInterval, into effects: inout [Effect]) {
        switch phase {
        case .fetching(var fetch):
            switch fetch.assembler.accept(block) {
            case .requestNext(let index):
                fetch.wanted = index
                fetch.rerequests = 0
                fetch.blockDeadline = now + Self.blockTimeout
                phase = .fetching(fetch)
                effects.append(.send(.photoBlock(index: index)))
            case .complete(let data):
                finishCurrent(.success(data), into: &effects)
            case .ignored(let why):
                phase = .fetching(fetch)
                effects.append(.note("block ignored: \(why)"))
            case .failed(let failure):
                attemptFailed(fetch, reason: "\(failure)", at: now, into: &effects)
            }
        case .quietBeforeRetry(_, let latest):
            // Late blocks of the first attempt: keep quiet until they stop, within the cap.
            phase = .quietBeforeRetry(until: min(now + Self.quietWindow, latest), latest: latest)
        default:
            effects.append(.note("block \(block.index) with no transfer running; ignored"))
        }
    }

    private mutating func attemptFailed(_ fetch: Fetch, reason: String, at now: TimeInterval, into effects: inout [Effect]) {
        effects.append(.note("transfer attempt \(fetch.attempt) failed: \(reason)"))
        if fetch.attempt < 2 {
            phase = .quietBeforeRetry(until: now + Self.quietWindow, latest: now + Self.quietWindowCap)
        } else {
            finishCurrent(.failure(.transferFailed), into: &effects)
        }
    }

    private mutating func controlReply(_ reply: CaptureControlReply, into effects: inout [Effect]) {
        switch reply {
        case .locked:
            guard current != nil || !queue.isEmpty else { return }
            failEverything(.locked, into: &effects)
        case .mode(let ack):
            if current != nil { effects.append(.note("acknowledged mode \(ack.mode), outcome unknown (\(ack.sdkReading))")) }
        default:
            break
        }
    }

    private mutating func cancel(_ id: RequestID, at now: TimeInterval, into effects: inout [Effect]) {
        if current == id {
            switch phase {
            case .awaitingPhotoTaken, .qualitySent:
                owedPhotoUntil = now + Self.owedPhotoWindow
            default:
                break
            }
            finishCurrent(.failure(.cancelled), into: &effects)
        } else if queue.contains(where: { $0.id == id }) {
            queue.removeAll { $0.id == id }
            effects.append(.finished(id, .failure(.cancelled)))
        }
    }

    private mutating func finishCurrent(_ result: Result<Data, HeyCyanCaptureError>, into effects: inout [Effect]) {
        guard let id = current else { return }
        current = nil
        phase = .idle
        effects.append(.finished(id, result))
    }

    private mutating func failEverything(_ error: HeyCyanCaptureError, into effects: inout [Effect]) {
        finishCurrent(.failure(error), into: &effects)
        for item in queue { effects.append(.finished(item.id, .failure(error))) }
        queue.removeAll()
        phase = .idle
    }
}
