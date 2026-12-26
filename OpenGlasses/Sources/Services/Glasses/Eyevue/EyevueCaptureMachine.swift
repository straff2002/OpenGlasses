import Foundation

/// Why a photo from EYEVUE glasses failed. The case name goes in the support report; the text goes to the wearer.
enum EyevueCaptureError: Error, Equatable, LocalizedError {
    case notConnected
    /// The glasses' own microphone stream is on (Glasses check).
    case microphoneOpen
    /// Another photo held the camera for too long.
    case busy
    /// The glasses never started sending a photo.
    case noPhoto
    /// It started and stopped short, twice.
    case incomplete
    /// It arrived whole and wrong, twice.
    case damaged
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return String(localized: "The glasses aren't connected.")
        case .microphoneOpen:
            return String(localized: "The glasses can't take a photo while their microphone is streaming. Stop listening, then try again.")
        case .busy:
            return String(localized: "The glasses were still busy with the last photo. Try again in a moment.")
        case .noPhoto:
            return String(localized: "The glasses didn't take the photo. Try again.")
        case .incomplete, .damaged:
            return String(localized: "The photo didn't arrive whole from the glasses. Try again.")
        case .cancelled:
            return String(localized: "The photo was cancelled.")
        }
    }
}

/// Takes one photo at a time from EYEVUE glasses (Plan OZ). Pure: the session feeds it inputs with the
/// time and performs its effects.
///
/// 1. Ask (`22 31`). The glasses normally say yes at once, and the first block was measured about 2.2 s
///    later; after a yes, ``startTimeout`` allows for more. With no yes, a photo that hasn't begun by
///    ``unansweredTimeout`` isn't coming. That is later than a photo normally begins, so glasses that
///    never answer, or answer in a way this app doesn't know, still get their photo through.
/// 2. Collect the blocks until the end frame, or until ``blockTimeout`` passes with none.
/// 3. A photo that never came, stopped short or can't be repaired is asked for once more. The glasses keep
///    no copy to fetch again, so that is a new photo of whatever is in front of them.
///
/// The photo carries nothing to say which request it answers. After a request is dropped, the next one
/// therefore waits for the dropped photo to finish arriving, at most ``drainLimit``.
struct EyevueCaptureMachine {

    typealias RequestID = Int

    static let startTimeout: TimeInterval = 6
    static let unansweredTimeout: TimeInterval = 3
    static let blockTimeout: TimeInterval = 3
    static let attempts = 2
    static let queueCap: TimeInterval = 20
    static let drainLimit: TimeInterval = 4
    /// Between the microphone stopping and a photo.
    static let microphoneSettle: TimeInterval = 0.5

    struct Conditions: Equatable {
        var isConnected = false
        var microphoneOpen = false
        var photoBlockedUntil: TimeInterval?
    }

    enum Input: Equatable {
        case request(RequestID)
        case cancel(RequestID)
        /// The glasses' answer to being asked.
        case answered(accepted: Bool)
        /// A frame from the photo channel.
        case photoFrame(EyevueFrame)
        case disconnected
        case tick
    }

    enum Effect: Equatable {
        case send(EyevueCommand)
        case note(String)
        case finished(RequestID, Result<Data, EyevueCaptureError>)
    }

    private enum State: Equatable {
        case idle
        /// The microphone has just stopped.
        case settling(RequestID, until: TimeInterval)
        case asked(RequestID, attempt: Int, since: TimeInterval, accepted: Bool)
        case receiving(RequestID, attempt: Int, EyevuePhotoTransfer, deadline: TimeInterval)
        /// A photo nobody is waiting for may still be arriving.
        case draining(until: TimeInterval)
    }

    var conditions = Conditions()
    private var state: State = .idle
    private var queue: [(id: RequestID, since: TimeInterval)] = []
    /// Blocks received for the last photo, whole or not.
    private(set) var lastBlocks = 0

    var isBusy: Bool {
        switch state {
        case .idle, .draining: return !queue.isEmpty
        case .settling, .asked, .receiving: return true
        }
    }

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Effect] {
        switch input {
        case .request(let id):
            queue.append((id, now))
        case .cancel(let id):
            if let index = queue.firstIndex(where: { $0.id == id }) {
                queue.remove(at: index)
                return [.finished(id, .failure(.cancelled))]
            }
            guard active == id else { return [] }
            if case .settling = state { state = .idle } else { state = .draining(until: now + Self.drainLimit) }
            return [.finished(id, .failure(.cancelled))] + startNext(at: now)
        case .answered(let accepted):
            guard case .asked(let id, let attempt, let since, _) = state else { return [] }
            guard accepted else { return [.note("photo: the glasses didn't say yes")] }
            state = .asked(id, attempt: attempt, since: since, accepted: true)
            return []
        case .photoFrame(let frame):
            return receive(frame, at: now) + startNext(at: now)
        case .disconnected:
            let waiting = [active].compactMap { $0 } + queue.map(\.id)
            state = .idle
            queue.removeAll()
            return waiting.map { .finished($0, .failure(.notConnected)) }
        case .tick:
            return expire(at: now) + startNext(at: now)
        }
        return startNext(at: now)
    }

    private var active: RequestID? {
        switch state {
        case .idle, .draining: return nil
        case .settling(let id, _), .asked(let id, _, _, _), .receiving(let id, _, _, _): return id
        }
    }

    // MARK: Starting

    private mutating func startNext(at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        while state == .idle, !queue.isEmpty {
            let id = queue.removeFirst().id
            if !conditions.isConnected {
                effects.append(.finished(id, .failure(.notConnected)))
            } else if conditions.microphoneOpen {
                effects.append(.finished(id, .failure(.microphoneOpen)))
            } else if let until = conditions.photoBlockedUntil, now < until {
                state = .settling(id, until: until)
            } else {
                effects.append(ask(id, attempt: 1, at: now))
            }
        }
        return effects
    }

    private mutating func ask(_ id: RequestID, attempt: Int, at now: TimeInterval) -> Effect {
        state = .asked(id, attempt: attempt, since: now, accepted: false)
        lastBlocks = 0
        return .send(.photo)
    }

    // MARK: Receiving

    private mutating func receive(_ frame: EyevueFrame, at now: TimeInterval) -> [Effect] {
        if case .draining = state {
            state = frame.command == EyevuePhotoTransfer.endCommand
                ? .idle : .draining(until: now + Self.blockTimeout)
            return []
        }
        switch (state, frame.command) {
        case (.asked(let id, let attempt, _, _), EyevuePhotoTransfer.startCommand),
             (.receiving(let id, let attempt, _, _), EyevuePhotoTransfer.startCommand):
            guard let transfer = EyevuePhotoTransfer(start: frame) else {
                return [.note("photo: a start with no size")]
            }
            state = .receiving(id, attempt: attempt, transfer, deadline: now + Self.blockTimeout)
            return [.note("photo: \(transfer.announced) bytes announced")]
        case (.receiving(let id, let attempt, var transfer, _), EyevuePhotoTransfer.blockCommand):
            transfer.add(block: frame)
            lastBlocks = transfer.blocks
            state = .receiving(id, attempt: attempt, transfer, deadline: now + Self.blockTimeout)
            return []
        case (.receiving(let id, let attempt, let transfer, _), EyevuePhotoTransfer.endCommand):
            return finish(id, attempt: attempt, transfer, at: now)
        default:
            // Nobody asked: a photo from somewhere else, or blocks whose start was missed.
            return []
        }
    }

    private mutating func finish(_ id: RequestID, attempt: Int, _ transfer: EyevuePhotoTransfer,
                                 at now: TimeInterval) -> [Effect] {
        let sizes = "\(transfer.bytes.count) of \(transfer.announced) bytes in \(transfer.blocks) blocks"
        switch transfer.finish() {
        case .success(let photo):
            state = .idle
            return [.note("photo: \(sizes)"), .finished(id, .success(photo))]
        case .failure(let failure):
            return [.note("photo: \(failure), \(sizes)")]
                + failed(id, attempt: attempt, with: failure == .incomplete ? .incomplete : .damaged, at: now)
        }
    }

    private mutating func failed(_ id: RequestID, attempt: Int, with error: EyevueCaptureError,
                                 at now: TimeInterval) -> [Effect] {
        guard attempt < Self.attempts, conditions.isConnected else {
            state = .idle
            return [.finished(id, .failure(error))]
        }
        return [.note("photo: asking once more"), ask(id, attempt: attempt + 1, at: now)]
    }

    // MARK: Time

    private mutating func expire(at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        switch state {
        case .idle:
            break
        case .settling(let id, let until):
            guard now >= until else { break }
            // The microphone may have been started again while this waited.
            state = .idle
            queue.insert((id, now), at: 0)
        case .asked(let id, let attempt, let since, let accepted):
            guard now >= since + (accepted ? Self.startTimeout : Self.unansweredTimeout) else { break }
            effects += [.note("photo: none came" + (accepted ? "" : ", and no yes"))]
                + failed(id, attempt: attempt, with: .noPhoto, at: now)
        case .receiving(let id, let attempt, let transfer, let deadline):
            guard now >= deadline else { break }
            // The end frame can be lost with everything else there.
            effects += finish(id, attempt: attempt, transfer, at: now)
        case .draining(let until):
            if now >= until { state = .idle }
        }
        for waiting in queue where now - waiting.since >= Self.queueCap {
            effects.append(.finished(waiting.id, .failure(.busy)))
        }
        queue.removeAll { now - $0.since >= Self.queueCap }
        return effects
    }
}
