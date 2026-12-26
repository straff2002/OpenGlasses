import XCTest
@testable import OpenGlasses

/// Plan OY P4: answers that arrive as a stream, over the real HTTP transport with scripted replies,
/// and what the client does with a server saved with the retired connection type.
@MainActor
final class MCPStreamTransportTests: XCTestCase {

    private typealias Scripted = MockURLProtocol.Scripted

    private var directory: URL!
    private let server = MCPServerConfig(id: "streams", label: "Notion", url: "https://example.test/mcp",
                                         headers: ["X-Team": "a"], enabled: true, policy: .allow)

    private let modern = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"supportedVersions":["2026-07-28"]}}"#)
    private let older = Scripted.http(400)
    private let accepted = Scripted.http(202)
    private let answer = #"data: {"jsonrpc":"2.0","id":{{id}},"result":{"content":[{"type":"text","text":"real"}]}}"# + "\n\n"
    private let progress = #"data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}"# + "\n\n"
    private let ping = #"data: {"jsonrpc":"2.0","id":"p-1","method":"ping"}"# + "\n\n"
    private let sampling = #"data: {"jsonrpc":"2.0","id":5,"method":"sampling/createMessage","params":{}}"# + "\n\n"

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-streams-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        HTTPTransport.startOver(with: MCPAuthFixture.server())
        MockURLProtocol.reset()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeTransport(_ limits: MCPEventStreamReader.Limits = .init(),
                               signIns: MCPTokenRefresher = MCPTokenRefresher()) -> HTTPTransport {
        var transport = HTTPTransport(
            session: MockURLProtocol.session(),
            processingConsent: CloudConsentFixture.conversation(origins: ["https://example.test", "https://mcp.example.test"]),
            signIns: signIns)
        transport.streamLimits = limits
        return transport
    }

    private func makeClient(_ limits: MCPEventStreamReader.Limits = .init()) -> MCPClient {
        let client = MCPClient()
        client.transportOverride = makeTransport(limits)
        client.definitionDigests = ToolDefinitionDigestStore(directory: directory)
        client.servers = [server]
        client.discoveredTools = []
        return client
    }

    private let tool = MCPTool(name: "create_page", description: "make a page", inputSchema: ["type": "object"],
                               serverId: "streams", serverLabel: "Notion")
    private var callPayload: [String: Any] {
        MCPClient.callPayload(toolName: "create_page", arguments: [:], idempotencyKey: nil)
    }

    private var initialized: Scripted {
        var answer = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        answer.headers = ["mcp-session-id": "s-1"]
        return answer
    }

    private func call(_ client: MCPClient) async -> MCPCallOutcome {
        await client.performCall(tool: tool, server: server, arguments: [:])
    }

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// Waits for something that happens beside the call.
    private func wait(for what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("did not happen: \(what)", file: file, line: line)
    }

    private func body(_ index: Int) -> [String: Any] {
        MockURLProtocol.requests[index].body
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
    private func header(_ name: String, _ index: Int) -> String? {
        MockURLProtocol.requests[index].request.value(forHTTPHeaderField: name)
    }

    // MARK: - Reading

    /// The server never ends any of its streams, the first question included.
    func testAServerThatNeverHangsUpDoesNotHoldTheCall() async throws {
        let supported = #"data: {"jsonrpc":"2.0","id":{{id}},"result":{"supportedVersions":["2026-07-28"]}}"# + "\n\n"
        // The answer arrives in two pieces. The cut is near its end, clear of the `{{id}}` the mock
        // fills in one piece at a time.
        MockURLProtocol.script = [.openStream([supported]), .openStream([progress, String(answer.dropLast(20)),
                                                                         String(answer.suffix(20))])]
        let outcome = await call(makeClient())
        XCTAssertEqual(outcome, .answered("real"))
        XCTAssertEqual(HTTPTransport.rememberedEra(for: server), .modern(version: "2026-07-28"))
        await wait(for: "both streams closed") { MockURLProtocol.closedByCaller == 2 }
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
    }

    func testAStreamThatEndsWithNoAnswerIsSaidToBeUncertain() async {
        MockURLProtocol.script = [modern, .stream(progress)]
        let outcome = await call(makeClient())
        XCTAssertEqual(outcome, .answered("'Notion' closed the connection before answering 'notion__create_page'. "
                                          + "The call may or may not have taken effect."))
        XCTAssertEqual(MockURLProtocol.requestCount, 2, "nothing is sent again")
    }

    func testEachLimitEndsTheCall() async {
        let cases: [(limits: MCPEventStreamReader.Limits, says: String)] = [
            (.init(bytes: 20), "sent more than this app reads"),
            (.init(events: 0), "sent more than this app reads"),
            (.init(eventBytes: 20), "sent more than this app reads"),
            (.init(idle: .milliseconds(50)), "did not finish answering"),
            (.init(total: .milliseconds(50)), "did not finish answering"),
        ]
        for (limits, says) in cases {
            MockURLProtocol.reset()
            MockURLProtocol.script = [modern, .openStream([progress])]
            let outcome = await call(makeClient(limits))
            XCTAssertTrue(outcome.text.contains(says), outcome.text)
            XCTAssertTrue(outcome.text.contains("may or may not have taken effect"), outcome.text)
            await wait(for: "the stream closed") { MockURLProtocol.closedByCaller == 1 }
            XCTAssertEqual(MockURLProtocol.requestCount, 2)
        }
    }

    /// Nothing useful on a stream answers the first question like any other server that does not know it.
    func testASilentStreamOnFirstContactLeadsToTheHandshake() async throws {
        MockURLProtocol.script = [.openStream([]), initialized, accepted, .json("{}")]
        _ = try await makeTransport(.init(idle: .milliseconds(50))).request(callPayload, server: server)
        XCTAssertEqual(HTTPTransport.rememberedEra(for: server), .older(version: "2025-06-18", sessionID: "s-1"))
    }

    func testARefusalOnAStreamKeepsItsStatus() async throws {
        var refusal = Scripted.stream(progress)
        refusal.statusCode = 403
        MockURLProtocol.script = [modern, refusal]
        do {
            _ = try await makeTransport().request(callPayload, server: server)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MCPTransportError, .http(status: 403, body: "")) }
    }

    func testAStreamAfterANotificationIsNotWaitedFor() async throws {
        MockURLProtocol.script = [older, initialized, .openStream([]), .openStream([answer])]
        let data = try await makeTransport().request(callPayload, server: server)
        XCTAssertTrue(text(data).contains("real"))
        await wait(for: "both streams closed") { MockURLProtocol.closedByCaller == 2 }
    }

    // MARK: - Answering the server

    func testAnOlderServersRequestsAreAnsweredOnTheSameSession() async throws {
        MockURLProtocol.script = [older, initialized, accepted, .openStream([ping, sampling, answer]), accepted]
        let data = try await makeTransport().request(callPayload, server: server)
        XCTAssertTrue(text(data).contains("real"))
        XCTAssertFalse(text(data).contains("sampling"))
        await wait(for: "both replies") { MockURLProtocol.requestCount == 6 }

        for index in 4...5 {
            XCTAssertEqual(MockURLProtocol.requests[index].request.httpMethod, "POST")
            XCTAssertEqual(MockURLProtocol.requests[index].request.url?.absoluteString, server.url)
            XCTAssertEqual(header("mcp-session-id", index), "s-1")
            XCTAssertEqual(header("MCP-Protocol-Version", index), "2025-06-18")
            XCTAssertEqual(header("X-Team", index), "a")
            XCTAssertNil(body(index)["method"])
        }
        let replies = [body(4), body(5)]
        let pong = try XCTUnwrap(replies.first { $0["id"] as? String == "p-1" })
        XCTAssertEqual((pong["result"] as? [String: Any])?.count, 0)
        let refused = try XCTUnwrap(replies.first { $0["id"] as? Int == 5 })
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testARequestOnTheHandshakesStreamIsAnsweredOnTheNewSession() async throws {
        let hello = #"data: {"jsonrpc":"2.0","id":{{id}},"result":{"protocolVersion":"2025-06-18","capabilities":{}}}"# + "\n\n"
        var opening = Scripted.openStream([ping, hello])
        opening.headers["mcp-session-id"] = "s-2"
        MockURLProtocol.script = [older, opening, accepted]
        _ = try? await makeTransport().request(callPayload, server: server)
        await wait(for: "the reply beside the two requests that follow") { MockURLProtocol.requestCount == 5 }
        let index = try XCTUnwrap(MockURLProtocol.requests.indices.first { body($0)["id"] as? String == "p-1" })
        XCTAssertEqual(header("mcp-session-id", index), "s-2")
    }

    func testRepliesAreCapped() async throws {
        let pings = String(repeating: ping, count: HTTPTransport.replyCap + 5)
        MockURLProtocol.script = [older, initialized, accepted, .openStream([pings, answer]), accepted]
        _ = try await makeTransport().request(callPayload, server: server)
        await wait(for: "the replies") { MockURLProtocol.requestCount >= 4 + HTTPTransport.replyCap }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(MockURLProtocol.requestCount, 4 + HTTPTransport.replyCap)
        XCTAssertEqual(HTTPTransport.replyCap, 16)
    }

    func testAReplyTheServerWillNotTakeDoesNotFailTheCall() async throws {
        for refusal in [Scripted.http(500), .http(401), .networkFailure] {
            MockURLProtocol.reset()
            MockURLProtocol.script = [older, initialized, accepted, .openStream([ping, answer]), refusal]
            let data = try await makeTransport().request(callPayload, server: server)
            XCTAssertTrue(text(data).contains("real"))
            await wait(for: "the reply") { MockURLProtocol.requestCount == 5 }
            XCTAssertNotNil(HTTPTransport.rememberedEra(for: server))
            XCTAssertNil(HTTPTransport.signInReading(for: server))
        }
    }

    /// The current revision has no requests from a server to a client.
    func testAModernServersRequestIsNotAnswered() async throws {
        MockURLProtocol.script = [modern, .openStream([ping, sampling, answer])]
        _ = try await makeTransport().request(callPayload, server: server)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
    }

    // MARK: - With a sign-in

    private func signedIn() throws -> (server: MCPServerConfig, transport: HTTPTransport) {
        let server = MCPAuthFixture.server()
        HTTPTransport.startOver(with: server)
        let store = MCPTokenStore(storage: MCPAuthMemoryItems().storage)
        try store.save(try MCPAuthFixture.record(for: server))
        let clock = MCPAuthTestClock()
        let signIns = MCPTokenRefresher(store: store, network: MCPAuthParty(), flights: SingleFlightRefresher(),
                                        clock: { clock.now })
        return (server, makeTransport(signIns: signIns))
    }

    /// The redirect itself says it is a stream, and nothing on the way to the reader follows it.
    func testAStreamWithATokenIsNotRedirected() async throws {
        let (server, transport) = try signedIn()
        var redirect = Scripted.redirect(to: try XCTUnwrap(URL(string: "https://mcp.example.test/elsewhere")))
        redirect.headers["Content-Type"] = "text/event-stream"
        MockURLProtocol.script = [modern, redirect, .stream(answer)]
        do {
            _ = try await transport.request(callPayload, server: server)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MCPAuthError, .redirected) }
        XCTAssertEqual(MockURLProtocol.requests.map { $0.request.url?.path }, ["/mcp", "/mcp"])
    }

    func testAReplyCarriesTheSameToken() async throws {
        let (server, transport) = try signedIn()
        MockURLProtocol.script = [older, initialized, accepted, .openStream([ping, answer]), accepted]
        _ = try await transport.request(callPayload, server: server)
        await wait(for: "the reply") { MockURLProtocol.requestCount == 5 }
        XCTAssertEqual(header("Authorization", 4), "Bearer " + MCPAuthFixture.access)
        XCTAssertEqual(header("mcp-session-id", 4), "s-1")
    }

    // MARK: - The retired connection type

    private let saved = Data(#"{"id":"old","label":"Home","url":"https://example.test/sse","headers":{},"enabled":true,"transport":"sse"}"#.utf8)

    func testASavedServerOfTheRetiredTypeIsSentNothingAndSaysSo() async throws {
        let old = try JSONDecoder().decode(MCPServerConfig.self, from: saved)
        XCTAssertEqual(old.transport, .sse)
        let client = makeClient()
        client.servers = [old]
        await client.discoverAllTools()
        XCTAssertTrue(client.discoveredTools.isEmpty)
        XCTAssertEqual(MockURLProtocol.requestCount, 0)

        let line = try XCTUnwrap(old.transport.savedServerLine)
        XCTAssertEqual(line, "This address uses a connection type Avenkin does not use, so change it to the server's current address.")
        XCTAssertEqual(MCPWordingGuard.findings(in: line), [])
        XCTAssertNil(MCPTransportKind.http.savedServerLine)
    }

    func testTheRetiredTypeGoesWithTheAddress() {
        let old = "https://example.test/sse"
        XCTAssertEqual(MCPTransportKind.sse.afterAddressChange(from: old, to: old + " "), .sse)
        XCTAssertEqual(MCPTransportKind.sse.afterAddressChange(from: old, to: "https://example.test/mcp"), .http)
        XCTAssertEqual(MCPTransportKind.http.afterAddressChange(from: nil, to: old), .http)
    }

    /// The row and the editor, read from the screen's own source.
    func testTheScreenSaysTheLineAndOffersNoType() throws {
        let screen = try String(contentsOf: SourceTree.appSourcesRoot
            .appendingPathComponent("App/Views/MCPServersView.swift"), encoding: .utf8)
        // Which of them is said is `MCPSignInRow.serverLine`'s to choose, and has its own test.
        XCTAssertTrue(screen.contains("MCPSignInRow.serverLine("))
        XCTAssertTrue(screen.contains("savedServerLine: server.transport.savedServerLine"))
        XCTAssertTrue(screen.contains("problem: mcpClient.connectionProblems[server.id]"))
        XCTAssertTrue(screen.contains("MCPServerRowLine.line(for: server, trouble: trouble"))
        XCTAssertFalse(screen.contains("MCPTransportKind.allCases"))
        XCTAssertFalse(screen.contains("Picker("))
    }
}
