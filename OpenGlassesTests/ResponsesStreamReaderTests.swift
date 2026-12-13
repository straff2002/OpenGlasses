import XCTest
@testable import OpenGlasses

/// The Responses stream is read off the main actor. `LLMService` is on it, so every byte could wait
/// for a main-actor turn: while manuals re-indexed, replies crawled and Cancel didn't end them.
@MainActor
final class ResponsesStreamReaderTests: XCTestCase {

    // MARK: - Fixtures

    private static func delta(_ text: String) -> String {
        "event: response.output_text.delta\n"
            + #"data: {"type":"response.output_text.delta","delta":"\#(text)"}"# + "\n\n"
    }

    private static let completed = "event: response.completed\n"
        + #"data: {"type":"response.completed","response":{"id":"resp_1"}}"# + "\n\n"

    /// `Thread.isMainThread` can't be read directly in an async function.
    nonisolated private static func isOnMainThread() -> Bool { Thread.isMainThread }

    private func read(_ bytes: ScriptedBytes, acceptIncomplete: Bool = false)
        async throws -> (ending: ResponsesStreamReader.Ending, deltas: [String]) {
        let seen = Recorder()
        let ending = try await ResponsesStreamReader.read(
            bytes, acceptIncomplete: acceptIncomplete, onDelta: { seen.add($0) }, onEnd: {})
        return (ending, seen.values)
    }

    private func completedID(_ ending: ResponsesStreamReader.Ending) -> String? {
        guard case .completed(let response) = ending else { return nil }
        return response["id"] as? String
    }

    // MARK: - Off the main actor

    func testAReadStartedOnTheMainActorRunsOffIt() async throws {
        XCTAssertTrue(Self.isOnMainThread())
        let threads = Recorder()
        let onMain: @Sendable () -> String = { Self.isOnMainThread() ? "main" : "off" }
        _ = try await ResponsesStreamReader.read(
            ScriptedBytes(Self.delta("a") + Self.delta("b") + Self.completed), acceptIncomplete: false,
            onDelta: { _ in threads.add(onMain()) }, onEnd: { threads.add(onMain()) })
        XCTAssertEqual(threads.values, ["off", "off", "off"])

        let refusal = Recorder()
        _ = try await ResponsesStreamReader.readErrorBody(ScriptedBytes("{}"), onEnd: { refusal.add(onMain()) })
        XCTAssertEqual(refusal.values, ["off"])
    }

    /// One wait per delta would be enough to stall a reply, so the main thread is blocked for the
    /// whole read: anything that waited for it would never finish.
    func testTheReadNeverWaitsForTheMainActor() async throws {
        let expected = (0..<500).map { "d\($0) " }
        let body = expected.map { Self.delta($0) }.joined() + Self.completed
        var delivered: [String] = []
        let mailbox = ResponsesTurnMailbox { delivered.append($0) }

        func readWhileTheMainThreadIsBlocked() -> Task<ResponsesStreamReader.Ending, Error> {
            let ended = DispatchSemaphore(value: 0)
            let read = Task.detached {
                try await ResponsesStreamReader.read(
                    ScriptedBytes(body), acceptIncomplete: false,
                    onDelta: { mailbox.post($0) },
                    onEnd: { mailbox.endReading(); ended.signal() })
            }
            XCTAssertEqual(ended.wait(timeout: .now() + 60), .success, "the read waited for the main actor")
            return read
        }
        let read = readWhileTheMainThreadIsBlocked()
        XCTAssertEqual(delivered, [], "deltas are delivered on the main actor only")

        let ending = try await read.value
        mailbox.finish()
        XCTAssertEqual(completedID(ending), "resp_1")
        XCTAssertEqual(delivered, expected)
    }

    // MARK: - Framing

    func testEveryLineEndingGivesTheSameReply() async throws {
        let body = ": keep alive\n\n" + Self.delta("one ") + Self.delta("two") + Self.completed
        for (name, ending) in [("LF", "\n"), ("CR", "\r"), ("CRLF", "\r\n")] {
            let reply = try await read(ScriptedBytes(body.replacingOccurrences(of: "\n", with: ending)))
            XCTAssertEqual(reply.deltas, ["one ", "two"], name)
            XCTAssertEqual(completedID(reply.ending), "resp_1", name)
        }
    }

    func testMultiByteCharactersAndAVeryLongLineArriveWhole() async throws {
        let text = "Ünïcödé 日本語 👩🏽‍🔧 °C"
        let long = String(repeating: "長い行é", count: 20_000)
        let reply = try await read(ScriptedBytes(Self.delta(text) + Self.delta(long) + Self.completed))
        XCTAssertEqual(reply.deltas, [text, long])
        XCTAssertEqual(completedID(reply.ending), "resp_1")
    }

    func testNothingAfterTheTerminalEventIsRead() async throws {
        let body = Self.delta("a") + Self.completed
        let bytes = ScriptedBytes(body + Self.delta("late") + String(repeating: "x", count: 50_000))
        let reply = try await read(bytes)
        XCTAssertEqual(reply.deltas, ["a"])
        XCTAssertEqual(completedID(reply.ending), "resp_1")
        XCTAssertEqual(bytes.served, body.utf8.count)
    }

    func testALastEventWithoutItsBlankLineStillCounts() async throws {
        let reply = try await read(ScriptedBytes(Self.delta("a") + Self.completed.trimmingCharacters(in: .newlines)))
        XCTAssertEqual(reply.deltas, ["a"])
        XCTAssertEqual(completedID(reply.ending), "resp_1")
    }

    func testHowAStreamWithoutACompletionEnds() async throws {
        let cut = try await read(ScriptedBytes(Self.delta("half")))
        XCTAssertEqual(cut.deltas, ["half"])
        guard case .withoutCompletion = cut.ending else { return XCTFail("\(cut.ending)") }

        let incomplete = "event: response.incomplete\n"
            + #"data: {"type":"response.incomplete","response":{"id":"resp_i","status":"incomplete"}}"# + "\n\n"
        let refused = try await read(ScriptedBytes(Self.delta("a") + incomplete))
        guard case .withoutCompletion = refused.ending else { return XCTFail("\(refused.ending)") }
        let accepted = try await read(ScriptedBytes(Self.delta("a") + incomplete), acceptIncomplete: true)
        XCTAssertEqual(completedID(accepted.ending), "resp_i")

        let failure = "event: response.failed\n"
            + #"data: {"type":"response.failed","response":{"error":{"code":"server_error","message":"Try again"}}}"#
            + "\n\n"
        let failed = try await read(ScriptedBytes(Self.delta("a") + failure))
        XCTAssertEqual(failed.deltas, ["a"])
        guard case .failed(let code, let message) = failed.ending else { return XCTFail("\(failed.ending)") }
        XCTAssertEqual(code, "server_error")
        XCTAssertEqual(message, "Try again")
    }

    func testARefusalsBodyIsReadOnlyFarEnoughToClassifyIt() async throws {
        let bytes = ScriptedBytes(String(repeating: "x", count: 50_000))
        let body = try await ResponsesStreamReader.readErrorBody(bytes, onEnd: {})
        XCTAssertEqual(body.count, 2049)
        XCTAssertEqual(bytes.served, 2049)
    }

    // MARK: - Stopping

    /// The bytes keep coming after the cancel, as a transfer's buffered bytes do, and there's no
    /// line end among them.
    func testCancellationIsNoticedWithinALongLine() async {
        let cancelAt = 10_000
        let bytes = ScriptedBytes("data: " + String(repeating: "x", count: 1_000_000)) { served in
            if served == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let ends = Recorder()
        // Its own task: the cancel must not reach the test's.
        let result = await Task {
            try await ResponsesStreamReader.read(bytes, acceptIncomplete: false, onDelta: { _ in },
                                                 onEnd: { ends.add("end") })
        }.result
        guard case .failure(let error) = result else { return XCTFail("expected a cancellation") }
        XCTAssertTrue(error is CancellationError, "\(error)")
        XCTAssertLessThanOrEqual(bytes.served, cancelAt + ResponsesStreamReader.cancellationCheckBytes)
        XCTAssertEqual(ends.values, ["end"])
    }

    func testNoEventIsReadAfterACancellation() async {
        let first = Self.delta("first")
        let bytes = ScriptedBytes(first + Self.delta("second") + Self.completed) { served in
            if served == first.utf8.count + 1 { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let seen = Recorder()
        let result = await Task {
            try await ResponsesStreamReader.read(bytes, acceptIncomplete: false, onDelta: { seen.add($0) },
                                                 onEnd: {})
        }.result
        guard case .failure(let error) = result else { return XCTFail("expected a cancellation") }
        XCTAssertTrue(error is CancellationError, "\(error)")
        XCTAssertEqual(seen.values, ["first"])
    }

    func testDeltasReadBeforeTheConnectionDropsAreStillDelivered() async {
        var delivered: [String] = []
        let mailbox = ResponsesTurnMailbox { delivered.append($0) }
        let bytes = ScriptedBytes(Self.delta("a") + Self.delta("b"), failure: URLError(.networkConnectionLost))
        do {
            _ = try await ResponsesStreamReader.read(bytes, acceptIncomplete: false,
                                                     onDelta: { mailbox.post($0) },
                                                     onEnd: { mailbox.endReading() })
            XCTFail("expected the connection's error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        }
        XCTAssertFalse(mailbox.expire(), "the connection dropped before the deadline")
        mailbox.finish()
        XCTAssertEqual(delivered, ["a", "b"])
    }

    // MARK: - The mailbox

    func testDeltasAreDeliveredInOrderOnceEachWithoutWaitingForTheTurnToEnd() async {
        let expected = (0..<200).map(String.init)
        let all = expectation(description: "every delta delivered")
        var delivered: [String] = []
        let mailbox = ResponsesTurnMailbox { delta in
            delivered.append(delta)
            if delivered.count == expected.count { all.fulfill() }
        }
        Task.detached { expected.forEach { mailbox.post($0) } }
        await fulfillment(of: [all], timeout: 30)
        mailbox.finish()
        XCTAssertEqual(delivered, expected, "ending the turn delivers nothing twice")
    }

    /// The last event was read in time; only the main actor was late to it.
    func testAReplyReadBeforeTheDeadlineStandsHoweverLateItSurfaces() async throws {
        var delivered: [String] = []
        let mailbox = ResponsesTurnMailbox { delivered.append($0) }
        let ending = try await ResponsesStreamReader.read(
            ScriptedBytes(Self.delta("a") + Self.completed), acceptIncomplete: false,
            onDelta: { mailbox.post($0) }, onEnd: { mailbox.endReading() })
        XCTAssertFalse(mailbox.expire())
        XCTAssertFalse(mailbox.hasExpired)
        mailbox.finish()
        XCTAssertEqual(delivered, ["a"])
        XCTAssertEqual(completedID(ending), "resp_1")
    }

    func testADeadlineThatComesFirstDeliversNothingMore() {
        var delivered: [String] = []
        let mailbox = ResponsesTurnMailbox { delivered.append($0) }
        mailbox.post("waiting")
        XCTAssertTrue(mailbox.expire())
        mailbox.post("late")
        mailbox.endReading()
        mailbox.finish()
        XCTAssertTrue(mailbox.hasExpired, "the end of the read can't undo it")
        XCTAssertEqual(delivered, [])
    }

    func testClosingFromADeliveryStopsTheOnesWaitingBehindIt() {
        var delivered: [String] = []
        var close: () -> Void = {}
        let mailbox = ResponsesTurnMailbox { delta in
            delivered.append(delta)
            close()
        }
        close = { [unowned mailbox] in mailbox.close() }
        ["first", "second", "third"].forEach { mailbox.post($0) }
        mailbox.finish()
        XCTAssertEqual(delivered, ["first"])
    }

    /// A delivery already queued on the main actor when the turn ends must reach neither that
    /// turn's caller nor the next one's, and must not keep either alive.
    func testADeliveryLeftOverFromAFinishedTurnDoesNothing() async {
        final class Caller { var deltas: [String] = [] }
        var first: Caller? = Caller()
        weak var releasedFirst: Caller?
        releasedFirst = first
        let finished = ResponsesTurnMailbox { [first] delta in first?.deltas.append(delta) }
        finished.post("a")
        finished.finish()
        XCTAssertEqual(first?.deltas, ["a"])

        var next: [String] = []
        let running = ResponsesTurnMailbox { next.append($0) }
        finished.post("late")
        XCTAssertEqual(first?.deltas, ["a"])
        first = nil
        XCTAssertNil(releasedFirst, "a finished turn let go of its caller")
        for _ in 0..<10 { await Task.yield() }
        running.finish()
        XCTAssertEqual(next, [])
    }

    func testNobodyListeningQueuesNothing() {
        let mailbox = ResponsesTurnMailbox(deliver: nil)
        mailbox.post("a")
        XCTAssertTrue(mailbox.expire(), "the deadline still applies")
        mailbox.finish()
    }
}

/// What a callback on the reader's thread saw.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    func add(_ value: String) { lock.withLock { recorded.append(value) } }
    var values: [String] { lock.withLock { recorded } }
}

/// A transfer's bytes, already received: handed out one by one, cancelled or not.
private final class ScriptedBytes: AsyncSequence, AsyncIteratorProtocol, @unchecked Sendable {
    typealias Element = UInt8
    private let bytes: [UInt8]
    private let failure: Error?
    private let onServe: (Int) -> Void
    private(set) var served = 0

    init(_ text: String, failure: Error? = nil, onServe: @escaping (Int) -> Void = { _ in }) {
        bytes = Array(text.utf8)
        self.failure = failure
        self.onServe = onServe
    }

    func makeAsyncIterator() -> ScriptedBytes { self }

    func next() async throws -> UInt8? {
        guard served < bytes.count else {
            if let failure { throw failure }
            return nil
        }
        defer {
            served += 1
            onServe(served)
        }
        return bytes[served]
    }
}
