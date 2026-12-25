import Foundation
import os.lock

/// Why a stream was given up on. Fixed words with nothing of the server's in them, so the case may
/// be logged.
enum MCPStreamFailure: Error, Equatable, Sendable, CaseIterable {
    /// The server ended the stream and had not answered.
    case closedBeforeAnswer
    case tooManyBytes, tooManyEvents, eventTooLarge
    /// No byte arrived for as long as `MCPEventStreamReader.Limits.idle`.
    case silent
    /// The whole request took longer than it may.
    case outOfTime
}

/// A request the server made of the client, on the stream that carries an answer. Only servers from
/// before 2026-07-28 may. Its parameters are not kept: nothing in the app acts on them.
struct MCPServerRequest: Equatable, Sendable {
    enum ID: Equatable, Sendable {
        case text(String)
        case number(Int)
    }

    /// An id is sent back as it came, so a very long one is not answered.
    static let maxIDLength = 256

    let id: ID
    let isPing: Bool

    /// Nil for anything that is not a request that can be answered: a response, a notification.
    init?(_ message: [String: Any]) {
        guard let method = message["method"] as? String else { return nil }
        if let text = message["id"] as? String, text.count <= Self.maxIDLength {
            id = .text(text)
        } else if let number = message["id"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let whole = message["id"] as? Int {
            id = .number(whole)
        } else {
            return nil
        }
        isPing = method == "ping"
    }

    /// The whole answer: an empty result to a ping, "method not found" to anything else.
    var reply: [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0"]
        switch id {
        case .text(let text): message["id"] = text
        case .number(let number): message["id"] = number
        }
        if isPing {
            message["result"] = [String: Any]()
        } else {
            message["error"] = ["code": -32601, "message": "Method not found"] as [String: Any]
        }
        return message
    }
}

/// Reads a `text/event-stream` answer as it arrives (Plan OY P4). The struct is the framing: bytes
/// in, events out, within the size limits. `answer(to:in:)` finds one request's answer on top of it
/// and keeps the time.
///
/// Events reach `SSEEventParser` only when their blank line has arrived, so a piece of the stream
/// may end anywhere: inside a character, or between the CR and the LF of one line end.
struct MCPEventStreamReader {

    struct Limits: Equatable, Sendable {
        /// Everything read, comments and notifications included.
        var bytes = 4 * 1024 * 1024
        var events = 2_000
        /// The answer is one event, so one event may be as large as the whole answer.
        var eventBytes = 4 * 1024 * 1024
        /// The longest wait for the next byte. As long as a silent tool call was given before
        /// streams were read as they arrive: a server may open its stream at once and say nothing
        /// until its tool has finished.
        var idle: Duration = .seconds(120)
        /// The longest the whole request may take, however steadily bytes arrive.
        var total: Duration = .seconds(120)
    }

    private let limits: Limits
    private var parser = SSEEventParser()
    /// The event being read, its line ends as LF.
    private var block = Data()
    private var bytesRead = 0
    private var eventsRead = 0
    private var lineIsEmpty = true
    private var previousWasCR = false

    init(limits: Limits = Limits()) { self.limits = limits }

    /// The events completed by these bytes.
    mutating func consume(_ bytes: some Sequence<UInt8>) throws -> [SSEEvent] {
        var events: [SSEEvent] = []
        for byte in bytes { events += try consume(byte) }
        return events
    }

    mutating func consume(_ byte: UInt8) throws -> [SSEEvent] {
        bytesRead += 1
        guard bytesRead <= limits.bytes else { throw MCPStreamFailure.tooManyBytes }

        let followsCR = previousWasCR
        previousWasCR = byte == 0x0D
        if byte == 0x0A, followsCR { return [] }
        guard byte == 0x0A || byte == 0x0D else {
            block.append(byte)
            lineIsEmpty = false
            // A stream may open with a byte order mark, which is not part of the first line.
            if bytesRead == 3, block.elementsEqual([0xEF, 0xBB, 0xBF]) {
                block.removeAll()
                lineIsEmpty = true
            }
            guard block.count <= limits.eventBytes else { throw MCPStreamFailure.eventTooLarge }
            return []
        }
        guard lineIsEmpty else {
            block.append(0x0A)
            lineIsEmpty = true
            return []
        }
        return try endBlock()
    }

    /// The stream is over. An event it left without its blank line still counts.
    mutating func finish() throws -> [SSEEvent] {
        if !lineIsEmpty { block.append(0x0A) }
        lineIsEmpty = true
        return try endBlock()
    }

    private mutating func endBlock() throws -> [SSEEvent] {
        guard !block.isEmpty else { return [] }
        let events = parser.consume(String(decoding: block, as: UTF8.self) + "\n")
        block.removeAll(keepingCapacity: true)
        eventsRead += events.count
        guard eventsRead <= limits.events else { throw MCPStreamFailure.tooManyEvents }
        return events
    }

    // MARK: - What an event is

    enum Message: Equatable, Sendable {
        case answer(Data)
        /// A response that names another request.
        case answerToAnother(Data)
        case request(MCPServerRequest)
        /// A notification, an event with no data, or something that is not a JSON-RPC message.
        case nothing
    }

    /// `id` is the request being answered. An error with no id answers it too: the server could not
    /// read which request it was refusing, and there is one on this stream.
    static func message(in event: SSEEvent, answering id: Int) -> Message {
        let data = Data(event.data.utf8)
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .nothing }
        guard SSEEventParser.isJSONRPCResponse(object) else {
            return MCPServerRequest(object).map(Message.request) ?? .nothing
        }
        if object["id"] as? Int == id { return .answer(data) }
        let namesNone = object["id"] == nil || object["id"] is NSNull
        return namesNone && object["error"] != nil ? .answer(data) : .answerToAnother(data)
    }

    // MARK: - Reading to the answer

    /// The answer to request `id`, as soon as it is there: a server that keeps the stream open after
    /// it is not waited for. `start` is when the request was sent, for the limit on the whole of it.
    ///
    /// `close` ends the stream. It is called once whichever way the reading ended, and may be called
    /// from any thread; `onRequest` is called on the reading task and must not wait.
    static func answer<Bytes: AsyncSequence & Sendable>(
        to id: Int, in bytes: Bytes, limits: Limits = Limits(), since start: ContinuousClock.Instant = .now,
        close: @escaping @Sendable () -> Void = {},
        onRequest: @escaping @Sendable (MCPServerRequest) -> Void = { _ in }
    ) async throws -> Data where Bytes.Element == UInt8 {
        let lastByte = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        return try await withThrowingTaskGroup(of: Data.self) { group in
            defer {
                group.cancelAll()
                close()
            }
            group.addTask {
                try await read(bytes, id: id, limits: limits, onByte: { lastByte.withLock { $0 = .now } },
                               onRequest: onRequest)
            }
            group.addTask {
                while true {
                    let idleEnd = lastByte.withLock { $0 } + limits.idle
                    let totalEnd = start + limits.total
                    let end = min(idleEnd, totalEnd)
                    if ContinuousClock.now >= end {
                        throw idleEnd < totalEnd ? MCPStreamFailure.silent : MCPStreamFailure.outOfTime
                    }
                    try await Task.sleep(until: end, clock: .continuous)
                }
            }
            guard let first = try await group.next() else { throw MCPStreamFailure.closedBeforeAnswer }
            return first
        }
    }

    private static func read<Bytes: AsyncSequence>(
        _ bytes: Bytes, id: Int, limits: Limits, onByte: () -> Void, onRequest: (MCPServerRequest) -> Void
    ) async throws -> Data where Bytes.Element == UInt8 {
        var reader = MCPEventStreamReader(limits: limits)
        // Some servers number their answer by themselves. It is used only once the stream has ended
        // with nothing better on it.
        var other: Data?

        func answer(in events: [SSEEvent]) -> Data? {
            for event in events {
                switch message(in: event, answering: id) {
                case .answer(let data): return data
                case .answerToAnother(let data): other = other ?? data
                case .request(let request): onRequest(request)
                case .nothing: break
                }
            }
            return nil
        }

        for try await byte in bytes {
            onByte()
            if let found = answer(in: try reader.consume(byte)) { return found }
        }
        // A cancelled sequence may end instead of throwing, which is not the server's doing.
        try Task.checkCancellation()
        if let found = answer(in: try reader.finish()) ?? other { return found }
        throw MCPStreamFailure.closedBeforeAnswer
    }
}
