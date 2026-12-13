import Foundation
import os

/// Reads one Responses stream off the main actor. `LLMService` is on it, and a byte loop there can
/// wait for a main-actor turn on every byte: while anything else keeps the main actor busy, the
/// reply crawls and neither Cancel nor the deadline ends the turn.
///
/// The callbacks run on the reader's own thread. The bytes are any sequence, so the service keeps
/// the transfer and its permission, and tests can script a stream.
enum ResponsesStreamReader {

    /// How a stream that was read to its end finished. Unchecked because the payload is parsed
    /// JSON that nothing changes once it's read.
    enum Ending: @unchecked Sendable {
        case completed([String: Any])
        case failed(code: String?, message: String)
        case withoutCompletion
    }

    /// Cancellation ends neither a line nor the bytes already received, so it's looked for at each
    /// line end and this often within a long line.
    static let cancellationCheckBytes = 4096

    /// Stops at the terminal event without waiting for the stream to close. `onEnd` is called once,
    /// as soon as there's nothing more to read, however that came about.
    static func read<Bytes: AsyncSequence>(
        _ bytes: Bytes, acceptIncomplete: Bool,
        onDelta: @Sendable (String) -> Void, onEnd: @Sendable () -> Void
    ) async throws -> Ending where Bytes.Element == UInt8 {
        defer { onEnd() }
        var decoder = ResponsesStreamDecoder(acceptIncomplete: acceptIncomplete)
        var unchecked = 0
        for try await byte in bytes {
            unchecked += 1
            if byte == 0x0A || byte == 0x0D || unchecked == cancellationCheckBytes {
                try Task.checkCancellation()
                unchecked = 0
            }
            if decoder.consume(byte, onDelta: onDelta) { break }
        }
        return decoder.finish(onDelta: onDelta)
    }

    /// The start of a refusal's body: enough to classify it. The Chat Completions and Anthropic
    /// streams read theirs here too, whole: read on the main actor, a refusal could wait for a
    /// turn on every byte and hold up the hop to another model.
    static func readErrorBody<Bytes: AsyncSequence>(
        _ bytes: Bytes, limit: Int = 2048, onEnd: @Sendable () -> Void = {}
    ) async throws -> Data where Bytes.Element == UInt8 {
        defer { onEnd() }
        var body = Data()
        for try await byte in bytes {
            body.append(byte)
            if body.count > limit { break }
        }
        return body
    }
}

/// Frames the bytes into events and folds them into a reply. Events reach the parser only at
/// blank-line boundaries, so a network chunk can't shear a multi-byte character or a JSON payload.
/// CR, LF and CRLF all end a line.
struct ResponsesStreamDecoder {
    private var parser = SSEEventParser()
    private var accumulator: ResponsesTranslator.StreamAccumulator
    private var buffer = Data()
    private var emptyLine = true
    private var previousWasCR = false

    init(acceptIncomplete: Bool) {
        accumulator = ResponsesTranslator.StreamAccumulator(acceptIncomplete: acceptIncomplete)
    }

    /// True once the terminal event has been read: nothing after it belongs to the reply.
    mutating func consume(_ byte: UInt8, onDelta: (String) -> Void) -> Bool {
        let followsCR = previousWasCR
        previousWasCR = byte == 0x0D
        if byte == 0x0A, followsCR { return false }
        guard byte == 0x0A || previousWasCR else {
            buffer.append(byte)
            emptyLine = false
            return false
        }
        buffer.append(0x0A)
        guard emptyLine else {
            emptyLine = true
            return false
        }
        feed(parser.consume(String(decoding: buffer, as: UTF8.self)), onDelta: onDelta)
        buffer.removeAll(keepingCapacity: true)
        return accumulator.isTerminal
    }

    /// The stream is over. An event it left without its blank line still counts.
    mutating func finish(onDelta: (String) -> Void) -> ResponsesStreamReader.Ending {
        if !accumulator.isTerminal {
            let last = parser.consume(String(decoding: buffer, as: UTF8.self))
            feed(last + parser.flush(), onDelta: onDelta)
        }
        if let message = accumulator.failureMessage {
            return .failed(code: accumulator.failureCode, message: message)
        }
        return accumulator.effectiveResponse.map { .completed($0) } ?? .withoutCompletion
    }

    private mutating func feed(_ events: [SSEEvent], onDelta: (String) -> Void) {
        for event in events {
            if let delta = accumulator.consume(event) { onDelta(delta) }
        }
    }
}

/// What one Responses turn's reader, deadline and caller share. The reader hands over text deltas
/// and says when it's done, and the deadline or a cancellation stops the turn, all from any thread
/// and without waiting for the main actor. The deltas are delivered on the main actor, in order,
/// one call each; however many are waiting, they share one main-actor turn.
final class ResponsesTurnMailbox: @unchecked Sendable {
    private struct State {
        var deltas: [String] = []
        var drainScheduled = false
        var closed: Bool
        var readEnded = false
        var expired = false

        mutating func close() {
            closed = true
            deltas = []
        }
    }

    private let state: OSAllocatedUnfairLock<State>
    /// Let go of on the main actor when the turn ends, so a late drain or deadline task can't keep
    /// the caller's closure or release it elsewhere.
    @MainActor private var deliver: (@MainActor (String) -> Void)?

    /// `deliver` is nil when nobody wants the deltas.
    @MainActor init(deliver: (@MainActor (String) -> Void)?) {
        self.deliver = deliver
        state = OSAllocatedUnfairLock(initialState: State(closed: deliver == nil))
    }

    /// Never waits for the main actor. A plain task, not a detached one, so the delivery keeps the
    /// turn's task-locals (`TurnRecorder.isOffTurnWork` decides whether the first token is marked).
    func post(_ delta: String) {
        let schedule = state.withLock { state -> Bool in
            guard !state.closed else { return false }
            state.deltas.append(delta)
            defer { state.drainScheduled = true }
            return !state.drainScheduled
        }
        if schedule { Task { @MainActor in self.drain() } }
    }

    /// Nothing more is delivered, including anything waiting.
    func close() {
        state.withLock { $0.close() }
    }

    /// There's nothing more to read, so the deadline can't turn this into a slow reply any more.
    func endReading() {
        state.withLock { $0.readEnded = true }
    }

    /// The deadline has passed. False when the read had already ended: its reply stands, however
    /// late the main actor gets to it. Otherwise nothing more is delivered.
    func expire() -> Bool {
        state.withLock { state in
            guard !state.readEnded else { return false }
            state.expired = true
            state.close()
            return true
        }
    }

    var hasExpired: Bool { state.withLock { $0.expired } }

    /// The turn is over: deliver what's waiting, unless the turn was stopped, and nothing after it.
    @MainActor func finish() {
        drain()
        close()
        deliver = nil
    }

    @MainActor private func drain() {
        let waiting = state.withLock { state -> [String] in
            state.drainScheduled = false
            defer { state.deltas = [] }
            return state.deltas
        }
        for delta in waiting {
            // A cancellation can come from a delivery, or from another thread between two.
            guard !state.withLock({ $0.closed }) else { return }
            deliver?(delta)
        }
    }
}
