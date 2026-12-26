import XCTest
@testable import OpenGlasses

/// Plan OY P4: reading an answer that arrives as a stream. Bytes only, no network.
final class MCPEventStreamReaderTests: XCTestCase {

    private typealias Reader = MCPEventStreamReader

    private let answer = #"data: {"jsonrpc":"2.0","id":7,"result":{"ok":true}}"# + "\n\n"
    private let progress = #"data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}"# + "\n\n"

    /// Bytes that arrive and then nothing, until the reader lets go. `closed` says that it did.
    private final class OpenStream: @unchecked Sendable {
        let bytes: AsyncStream<UInt8>
        private let continuation: AsyncStream<UInt8>.Continuation
        let closed = XCTestExpectation(description: "the client closed the stream")

        init(_ text: String) {
            (bytes, continuation) = AsyncStream.makeStream(of: UInt8.self)
            send(text)
        }
        func send(_ text: String) { Data(text.utf8).forEach { continuation.yield($0) } }
        @Sendable func close() {
            continuation.finish()
            closed.fulfill()
        }
    }

    private func ended(_ text: String) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            Data(text.utf8).forEach { continuation.yield($0) }
            continuation.finish()
        }
    }

    private func result(_ data: Data) throws -> [String: Any]? {
        try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func assertFails(_ expected: MCPStreamFailure, file: StaticString = #filePath, line: UInt = #line,
                             _ body: () async throws -> Data) async {
        do {
            let data = try await body()
            XCTFail("expected \(expected), got \(String(decoding: data, as: UTF8.self))", file: file, line: line)
        } catch { XCTAssertEqual(error as? MCPStreamFailure, expected, file: file, line: line) }
    }

    // MARK: - Framing

    func testByteByByteAndInOnePieceGiveTheSameEvents() throws {
        let body = "id: 0\ndata:\n\n: still here\n\nevent: message\ndata: caf\u{E9} \u{1F453}\ndata: two\n\n" + answer
            + "data: no blank line"
        for text in [body, body.replacingOccurrences(of: "\n", with: "\r\n"),
                     body.replacingOccurrences(of: "\n", with: "\r"), "\u{FEFF}" + body] {
            var whole = Reader()
            let atOnce = try whole.consume(Data(text.utf8)) + whole.finish()
            var single = Reader()
            var oneByOne: [SSEEvent] = []
            for byte in Data(text.utf8) { oneByOne += try single.consume(byte) }
            oneByOne += try single.finish()

            XCTAssertEqual(atOnce, oneByOne)
            XCTAssertEqual(atOnce, SSEEventParser.parse(body))
            XCTAssertEqual(atOnce.count, 4)
            XCTAssertEqual(atOnce[1], SSEEvent(event: "message", data: "caf\u{E9} \u{1F453}\ntwo", id: nil))
        }
    }

    func testAnEventIsThereAsSoonAsItsBlankLineIs() throws {
        var reader = Reader()
        XCTAssertEqual(try reader.consume(Data("data: a\r\n\r".utf8)).map(\.data), ["a"])
        XCTAssertEqual(try reader.consume(Data("\ndata: b\r\n".utf8)), [])
        XCTAssertEqual(try reader.consume(Data("\r\n".utf8)).map(\.data), ["b"])
    }

    // MARK: - Finding the answer

    func testTheAnswerIsFoundAmongNotifications() async throws {
        let data = try await Reader.answer(to: 7, in: ended(progress + progress + answer + progress))
        XCTAssertNotNil(try result(data)?["result"])
    }

    func testTheAnswerIsFoundAfterAnEmptyOpeningEvent() async throws {
        let data = try await Reader.answer(to: 7, in: ended("id: 0\nretry: 1000\ndata:\n\n" + answer))
        XCTAssertNotNil(try result(data)?["result"])
    }

    func testTheAnswerIsFoundAfterAServerRequestWithTheSameID() async throws {
        let request = #"data: {"jsonrpc":"2.0","id":7,"method":"roots/list"}"# + "\n\n"
        let seen = Seen()
        let data = try await Reader.answer(to: 7, in: ended(request + answer), onRequest: seen.add)
        XCTAssertNotNil(try result(data)?["result"])
        XCTAssertEqual(seen.requests.map(\.id), [.number(7)])
    }

    func testAnAnswerToAnotherRequestWaitsForTheEnd() async throws {
        let other = #"data: {"jsonrpc":"2.0","id":99,"result":{"other":true}}"# + "\n\n"
        let ours = try await Reader.answer(to: 7, in: ended(other + answer))
        XCTAssertEqual(try result(ours)?["id"] as? Int, 7)
        let onlyThat = try await Reader.answer(to: 7, in: ended(other))
        XCTAssertEqual(try result(onlyThat)?["id"] as? Int, 99)
    }

    func testAnErrorThatNamesNoRequestIsTheAnswer() async throws {
        let stream = OpenStream(#"data: {"jsonrpc":"2.0","id":null,"error":{"code":-32700}}"# + "\n\n")
        let data = try await Reader.answer(to: 7, in: stream.bytes, close: stream.close)
        XCTAssertNotNil(try result(data)?["error"])
    }

    // MARK: - Ending

    /// The stream stays open for good. Without the client closing it, this test would not end.
    func testTheClientClosesTheStreamAtTheAnswer() async throws {
        let stream = OpenStream(progress + answer)
        let data = try await Reader.answer(to: 7, in: stream.bytes, close: stream.close)
        XCTAssertNotNil(try result(data)?["result"])
        await fulfillment(of: [stream.closed], timeout: 0)
    }

    func testAStreamThatEndsWithNoAnswer() async {
        await assertFails(.closedBeforeAnswer) { try await Reader.answer(to: 7, in: self.ended(self.progress)) }
        await assertFails(.closedBeforeAnswer) { try await Reader.answer(to: 7, in: self.ended("")) }
        let cut = String(answer.dropLast(12))
        await assertFails(.closedBeforeAnswer) { try await Reader.answer(to: 7, in: self.ended(cut)) }
    }

    func testACancelledCallIsNotAClosedStream() async {
        let stream = OpenStream(progress)
        let call = Task { try await Reader.answer(to: 7, in: stream.bytes, close: stream.close) }
        call.cancel()
        do {
            _ = try await call.value
            XCTFail("expected a cancellation")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        await fulfillment(of: [stream.closed], timeout: 1)
    }

    // MARK: - Limits

    func testTheLimits() {
        XCTAssertEqual(Reader.Limits(), Reader.Limits(bytes: 4_194_304, events: 2_000, eventBytes: 4_194_304,
                                                      idle: .seconds(120), total: .seconds(120)))
    }

    func testTooManyBytes() async throws {
        let text = progress + answer
        _ = try await Reader.answer(to: 7, in: ended(text), limits: .init(bytes: text.utf8.count))
        await assertFails(.tooManyBytes) {
            try await Reader.answer(to: 7, in: self.ended(text), limits: .init(bytes: text.utf8.count - 1))
        }
        // Comments are not events, and still count.
        await assertFails(.tooManyBytes) {
            try await Reader.answer(to: 7, in: self.ended(String(repeating: ":\n\n", count: 50)), limits: .init(bytes: 100))
        }
    }

    func testTooManyEvents() async throws {
        let two = progress + progress
        _ = try await Reader.answer(to: 7, in: ended(two + answer), limits: .init(events: 3))
        await assertFails(.tooManyEvents) {
            try await Reader.answer(to: 7, in: self.ended(two + self.answer), limits: .init(events: 2))
        }
    }

    func testAnEventThatIsTooLarge() async throws {
        let size = answer.utf8.count - 2
        _ = try await Reader.answer(to: 7, in: ended(answer + answer), limits: .init(eventBytes: size))
        await assertFails(.eventTooLarge) {
            try await Reader.answer(to: 7, in: self.ended(self.answer), limits: .init(eventBytes: size - 1))
        }
    }

    func testSilenceEndsTheReading() async {
        let stream = OpenStream(progress)
        await assertFails(.silent) {
            try await Reader.answer(to: 7, in: stream.bytes, limits: .init(idle: .milliseconds(30)), close: stream.close)
        }
        await fulfillment(of: [stream.closed], timeout: 0)
    }

    /// The request was sent almost two minutes ago; the stream itself has only just gone quiet.
    func testTheWholeRequestHasALimit() async {
        let stream = OpenStream(progress)
        let start = ContinuousClock.now - .seconds(119.98)
        await assertFails(.outOfTime) {
            try await Reader.answer(to: 7, in: stream.bytes, since: start, close: stream.close)
        }
    }

    // MARK: - What the server asks

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [MCPServerRequest] = []
        var requests: [MCPServerRequest] { lock.withLock { kept } }
        @Sendable func add(_ request: MCPServerRequest) { lock.withLock { kept.append(request) } }
    }

    private func reply(to json: String) throws -> String? {
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        guard let request = MCPServerRequest(object) else { return nil }
        return String(decoding: try JSONSerialization.data(withJSONObject: request.reply, options: .sortedKeys), as: UTF8.self)
    }

    func testAPingIsAnsweredWithAnEmptyResult() throws {
        XCTAssertEqual(try reply(to: #"{"jsonrpc":"2.0","id":3,"method":"ping"}"#), #"{"id":3,"jsonrpc":"2.0","result":{}}"#)
        XCTAssertEqual(try reply(to: #"{"jsonrpc":"2.0","id":"a-1","method":"ping"}"#),
                       #"{"id":"a-1","jsonrpc":"2.0","result":{}}"#)
    }

    func testAnythingElseIsNotFoundAndNotRepeated() throws {
        XCTAssertEqual(try reply(to: #"{"jsonrpc":"2.0","id":3,"method":"sampling/createMessage","params":{"x":"y"}}"#),
                       #"{"error":{"code":-32601,"message":"Method not found"},"id":3,"jsonrpc":"2.0"}"#)
    }

    func testWhatIsNotARequestHasNoReply() throws {
        let long = String(repeating: "a", count: MCPServerRequest.maxIDLength + 1)
        for json in [#"{"method":"notifications/progress"}"#, #"{"id":null,"method":"ping"}"#, #"{"id":true,"method":"ping"}"#,
                     #"{"id":1.5,"method":"ping"}"#, #"{"id":1,"result":{}}"#, #"{"id":"\#(long)","method":"ping"}"#] {
            XCTAssertNil(try reply(to: json), json)
        }
    }
}
