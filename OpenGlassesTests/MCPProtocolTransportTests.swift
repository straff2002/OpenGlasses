import XCTest
@testable import OpenGlasses

/// Plan OY P1: the two eras over the real HTTP transport with scripted replies: finding out how a
/// server talks, remembering it, and noticing when that stops working.
@MainActor
final class MCPProtocolTransportTests: XCTestCase {

    private typealias Scripted = MockURLProtocol.Scripted

    private var directory: URL!
    private let server = MCPServerConfig(id: "eras", label: "Notion", url: "https://example.test/mcp",
                                         headers: ["Authorization": "Bearer t"], enabled: true, policy: .allow)

    private let modern = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"supportedVersions":["2026-07-28"],"instructions":"Hi."}}"#)
    private let ok = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#)
    private let done = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"done"}]}}"#)
    private let older = Scripted.http(400, #"{"jsonrpc":"2.0","id":null,"error":{"code":-32000,"message":"no session"}}"#)
    private let accepted = Scripted.http(202)
    private let list: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": [String: Any]()]

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-eras-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        MockURLProtocol.reset()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeTransport() -> HTTPTransport {
        HTTPTransport(session: MockURLProtocol.session(),
                      processingConsent: CloudConsentFixture.conversation(origins: ["https://example.test"]),
                      clientInfo: MCPClientInfo(version: "9.8"))
    }

    private func makeClient() -> MCPClient {
        let client = MCPClient()
        client.transportOverride = makeTransport()
        client.definitionDigests = ToolDefinitionDigestStore(directory: directory)
        client.servers = [server]
        client.discoveredTools = []
        return client
    }

    private func otherVersions(_ versions: [String], status: Int = 400) -> Scripted {
        let named = versions.map { "\"\($0)\"" }.joined(separator: ",")
        return .http(status, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32022,"message":"no","data":{"supported":["#
                     + named + "]}}}")
    }

    private func initialized(_ version: String, session: String? = nil) -> Scripted {
        var answer = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":""# + version
                                   + #"","capabilities":{}}}"#)
        if let session { answer.headers = ["mcp-session-id": session] }
        return answer
    }

    private func page(_ tools: [[String: Any]], next: String? = nil, ttlMs: Int? = nil) throws -> Scripted {
        var result: [String: Any] = ["tools": tools]
        result["nextCursor"] = next
        result["ttlMs"] = ttlMs
        let body: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": result]
        return Scripted(body: try JSONSerialization.data(withJSONObject: body))
    }

    private func definition(_ name: String, schema: [String: Any] = ["type": "object"]) -> [String: Any] {
        ["name": name, "description": "make a page", "inputSchema": schema]
    }

    private let regionSchema: [String: Any] = [
        "type": "object",
        "properties": ["region": ["type": "string", "x-mcp-header": "Region"]],
    ]

    private func tool(_ name: String = "create_page", schema: [String: Any] = ["type": "object"]) -> MCPTool {
        MCPTool(name: name, description: "make a page", inputSchema: schema, serverId: server.id,
                serverLabel: server.label)
    }

    private var sent: [(request: URLRequest, body: [String: Any])] {
        MockURLProtocol.requests.map { sent in
            let body = sent.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            return (sent.request, body ?? [:])
        }
    }
    private var methods: [String] { sent.map { $0.body["method"] as? String ?? $0.request.httpMethod ?? "?" } }
    private func header(_ name: String, _ index: Int) -> String? {
        sent[index].request.value(forHTTPHeaderField: name)
    }

    private func assertThrows(_ expected: MCPTransportError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () async throws -> Data) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? MCPTransportError, expected, file: file, line: line)
        }
    }

    // MARK: - The modern era

    func testAModernServerIsNeverSentAHandshake() async throws {
        MockURLProtocol.script = [modern, ok, done]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        _ = try await transport.request(MCPClient.callPayload(toolName: "créer", arguments: [:],
                                                              idempotencyKey: "k1"), server: server)

        XCTAssertEqual(methods, ["server/discover", "tools/list", "tools/call"])
        for index in 0..<3 {
            XCTAssertEqual(header("MCP-Protocol-Version", index), "2026-07-28")
            XCTAssertEqual(header("Mcp-Method", index), methods[index])
            XCTAssertNil(header("mcp-session-id", index))
            XCTAssertEqual(header("Authorization", index), "Bearer t")
            XCTAssertEqual(header("Accept", index), "application/json, text/event-stream")
            let meta = (sent[index].body["params"] as? [String: Any])?["_meta"] as? [String: Any]
            XCTAssertEqual(meta?["io.modelcontextprotocol/protocolVersion"] as? String, "2026-07-28")
            XCTAssertEqual((meta?["io.modelcontextprotocol/clientInfo"] as? [String: String])?["version"], "9.8")
        }
        XCTAssertEqual(header("Mcp-Name", 2), "=?base64?Y3LDqWVy?=")
        let meta = (sent[2].body["params"] as? [String: Any])?["_meta"] as? [String: Any]
        XCTAssertEqual(meta?[MCPClient.idempotencyMetaKey] as? String, "k1")
        XCTAssertEqual(sent[0].request.timeoutInterval, HTTPTransport.probeTimeout)
        XCTAssertEqual(HTTPTransport.rememberedEra(for: server), .modern(version: "2026-07-28"))
        XCTAssertEqual(HTTPTransport.instructions(for: server.id), "Hi.")

        let ids = sent.compactMap { $0.body["id"] as? Int }
        XCTAssertEqual(ids, [ids[0], ids[0] + 1, ids[0] + 2])
    }

    func testRequestIDsAreNotUsedAgainAfterAReset() async throws {
        MockURLProtocol.script = [modern, ok, modern, ok]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        HTTPTransport.resetSessions()
        _ = try await transport.request(list, server: server)
        let ids = sent.compactMap { $0.body["id"] as? Int }
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertEqual(ids, ids.sorted())
    }

    func testAVersionErrorLaterAsksAgainOnce() async throws {
        MockURLProtocol.script = [modern, otherVersions(["2025-06-18"]), otherVersions(["2025-06-18"]),
                                  initialized("2025-06-18"), accepted, ok]
        _ = try await makeTransport().request(list, server: server)
        XCTAssertEqual(methods, ["server/discover", "tools/list", "server/discover", "initialize",
                                 "notifications/initialized", "tools/list"])

        MockURLProtocol.reset()
        MockURLProtocol.script = [modern, otherVersions(["2026-07-28"]), modern, otherVersions(["2026-07-28"])]
        let data = try await makeTransport().request(list, server: server)
        XCTAssertEqual(MCPAnswerReader.errorCode(data), -32022)
        XCTAssertEqual(methods, ["server/discover", "tools/list", "server/discover", "tools/list"])
    }

    func testAModernRefusalIsReadAsAnError() async throws {
        MockURLProtocol.script = [modern, .http(400, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32603,"message":"boom"}}"#)]
        let outcome = await makeClient().performCall(tool: tool(), server: server, arguments: [:])
        guard case .failed(let text) = outcome else { return XCTFail("expected a failure, got \(outcome)") }
        XCTAssertTrue(text.contains("it had an internal error"), text)
        XCTAssertTrue(text.contains("boom"), text)
        XCTAssertNotNil(HTTPTransport.rememberedEra(for: server))
    }

    func testModernSignInRefusalsAndServerFaultsThrow() async throws {
        for status in [401, 403, 500] {
            MockURLProtocol.reset()
            let body = #"{"jsonrpc":"2.0","id":1,"error":{"code":-32603}}"#
            MockURLProtocol.script = [modern, .http(status, body)]
            await assertThrows(.http(status: status, body: body)) {
                try await self.makeTransport().request(self.list, server: self.server)
            }
        }
    }

    func testAModernServerThatWentBackIsAskedAgain() async throws {
        MockURLProtocol.script = [modern, older, older, initialized("2024-11-05"), accepted, ok]
        let transport = makeTransport()
        let refused = try await transport.request(list, server: server)
        XCTAssertEqual(MCPAnswerReader.errorCode(refused), -32000)
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
        _ = try await transport.request(list, server: server)
        XCTAssertEqual(HTTPTransport.rememberedEra(for: server), .older(version: "2024-11-05", sessionID: nil))
    }

    // MARK: - First contact

    func testAListOfOlderVersionsLeadsToTheHandshake() async throws {
        MockURLProtocol.script = [otherVersions(["2025-11-25"]), initialized("2025-11-25"), accepted, ok]
        _ = try await makeTransport().request(list, server: server)
        XCTAssertEqual(methods, ["server/discover", "initialize", "notifications/initialized", "tools/list"])
    }

    func testNothingInCommonIsSaidAndNotRemembered() async throws {
        MockURLProtocol.script = [otherVersions(["2030-01-01"], status: 200)]
        await assertThrows(.noCommonVersion) {
            try await self.makeTransport().request(self.list, server: self.server)
        }
        XCTAssertEqual(methods, ["server/discover"])
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))

        let client = makeClient()
        _ = await client.discoverTools(from: server)
        XCTAssertEqual(client.protocolStatus[server.id]?.problem, .noCommonVersion)
        let outcome = await client.performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertTrue(outcome.text.contains("no protocol version in common"), outcome.text)
    }

    func testEachOlderVersionIsAccepted() async throws {
        for (version, sendsVersion) in [("2025-11-25", true), ("2025-06-18", true),
                                        ("2025-03-26", false), ("2024-11-05", false)] {
            MockURLProtocol.reset()
            MockURLProtocol.script = [older, initialized(version, session: "s-1"), accepted, ok]
            _ = try await makeTransport().request(list, server: server)
            XCTAssertEqual(methods, ["server/discover", "initialize", "notifications/initialized", "tools/list"])
            XCTAssertNil(header("MCP-Protocol-Version", 1), "initialize carries no version header")
            XCTAssertNil(sent[2].body["id"], "a notification has no id")
            for index in 2...3 {
                XCTAssertEqual(header("MCP-Protocol-Version", index), sendsVersion ? version : nil)
                XCTAssertEqual(header("mcp-session-id", index), "s-1")
                XCTAssertNil(header("Mcp-Method", index))
            }
            XCTAssertNil((sent[3].body["params"] as? [String: Any])?["_meta"])
        }
    }

    func testAnUnknownVersionIsRefused() async throws {
        MockURLProtocol.script = [older, initialized("2030-01-01")]
        await assertThrows(.unsupportedProtocolVersion) {
            try await self.makeTransport().request(self.list, server: self.server)
        }
        XCTAssertEqual(methods, ["server/discover", "initialize"])
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
    }

    func testARefusedSignInRemembersNothing() async throws {
        MockURLProtocol.script = [.http(401, "who?")]
        await assertThrows(.http(status: 401, body: "who?")) {
            try await self.makeTransport().request(self.list, server: self.server)
        }
        XCTAssertEqual(methods, ["server/discover"])
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
    }

    func testAServerThatSaysNothingToTheQuestionStillGetsTheHandshake() async throws {
        MockURLProtocol.script = [.timeout, initialized("2025-03-26"), accepted, ok]
        _ = try await makeTransport().request(list, server: server)
        XCTAssertEqual(methods, ["server/discover", "initialize", "notifications/initialized", "tools/list"])
        XCTAssertEqual(HTTPTransport.rememberedEra(for: server), .older(version: "2025-03-26", sessionID: nil))
    }

    func testANetworkFaultOnFirstContactRemembersNothing() async throws {
        MockURLProtocol.script = [.networkFailure]
        do {
            _ = try await makeTransport().request(list, server: server)
            XCTFail("expected the fault")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
    }

    func testAnotherAddressIsAnotherServer() async throws {
        MockURLProtocol.script = [modern, ok, modern, ok]
        let client = makeClient()
        _ = await client.discoverTools(from: server)
        XCTAssertEqual(client.protocolStatus[server.id]?.era, .modern)

        var moved = server
        moved.url = "https://example.test/other"
        XCTAssertNil(HTTPTransport.rememberedEra(for: moved))
        // Disabled, so the update starts no discovery of its own beside this test's.
        moved.enabled = false
        client.updateServer(moved)
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
        XCTAssertNil(client.protocolStatus[server.id])
        _ = await client.discoverTools(from: moved)
        XCTAssertEqual(methods, ["server/discover", "tools/list", "server/discover", "tools/list"])
    }

    // MARK: - Older servers later on

    func testALostSessionStartsAnotherOnce() async throws {
        MockURLProtocol.script = [older, initialized("2025-06-18", session: "s-1"), accepted, ok,
                                  .http(404), initialized("2025-06-18", session: "s-2"), accepted, ok]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        _ = try await transport.request(list, server: server)
        XCTAssertEqual(Array(methods.suffix(4)),
                       ["tools/list", "initialize", "notifications/initialized", "tools/list"])
        XCTAssertEqual(header("mcp-session-id", 4), "s-1")
        XCTAssertNil(header("mcp-session-id", 5))
        XCTAssertEqual(header("mcp-session-id", 7), "s-2")
    }

    func testAServerThatKeepsRefusingIsAskedAfreshNextTime() async throws {
        for status in [400, 404, 405] {
            MockURLProtocol.reset()
            MockURLProtocol.script = [older, initialized("2025-06-18", session: "s-1"), accepted,
                                      .http(status), initialized("2025-06-18", session: "s-2"), accepted,
                                      .http(status)]
            await assertThrows(.http(status: status, body: "")) {
                try await self.makeTransport().request(self.list, server: self.server)
            }
            XCTAssertNil(HTTPTransport.rememberedEra(for: server), "\(status)")
            XCTAssertEqual(MockURLProtocol.requestCount, status == 404 ? 7 : 4, "\(status)")
        }
    }

    func testABadRequestWithoutASessionShakesHandsAgain() async throws {
        MockURLProtocol.script = [older, .networkFailure, older, initialized("2025-06-18", session: "s-1"),
                                  accepted, ok]
        _ = try await makeTransport().request(list, server: server)
        XCTAssertEqual(methods, ["server/discover", "initialize", "tools/list", "initialize",
                                 "notifications/initialized", "tools/list"])
        XCTAssertEqual(header("mcp-session-id", 5), "s-1")
    }

    func testEndingASession() async throws {
        MockURLProtocol.script = [older, initialized("2025-06-18", session: "s-1"), accepted, ok, .http(405)]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        await HTTPTransport.endSession(server: server, session: transport.session,
                                       processingConsent: transport.processingConsent)
        XCTAssertEqual(MockURLProtocol.requestCount, 5)
        XCTAssertEqual(sent[4].request.httpMethod, "DELETE")
        XCTAssertNil(MockURLProtocol.requests[4].body)
        XCTAssertEqual(header("mcp-session-id", 4), "s-1")
        XCTAssertEqual(header("MCP-Protocol-Version", 4), "2025-06-18")
        XCTAssertEqual(header("Authorization", 4), "Bearer t")
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))

        await HTTPTransport.endSession(server: server, session: transport.session,
                                       processingConsent: transport.processingConsent)
        XCTAssertEqual(MockURLProtocol.requestCount, 5, "nothing left to end")
    }

    func testAModernServerHasNoSessionToEnd() async throws {
        MockURLProtocol.script = [modern, ok]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        await HTTPTransport.endSession(server: server, session: transport.session,
                                       processingConsent: transport.processingConsent)
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
        XCTAssertNil(HTTPTransport.rememberedEra(for: server))
    }

    // MARK: - Headers saved with the server

    func testSavedHeadersCannotSetTheProtocolsOwn() async throws {
        var config = server
        config.headers = ["mcp-protocol-version": "1999-01-01", "MCP-METHOD": "x", "Mcp-Name": "x",
                          "mcp-param-region": "x", "Mcp-Session-Id": "x", "content-type": "text/plain",
                          "ACCEPT": "text/plain", "X-API-Key": "kept"]
        MockURLProtocol.script = [modern, ok, done]
        let transport = makeTransport()
        _ = try await transport.request(list, server: config)
        _ = try await transport.request(MCPClient.callPayload(toolName: "t", arguments: [:], idempotencyKey: nil),
                                        server: config,
                                        context: MCPRequestContext(paramHeaders: ["Mcp-Param-Region": "us"]))
        XCTAssertEqual(header("MCP-Protocol-Version", 1), "2026-07-28")
        XCTAssertEqual(header("Mcp-Method", 1), "tools/list")
        XCTAssertNil(header("Mcp-Name", 1))
        XCTAssertNil(header("Mcp-Param-Region", 1))
        XCTAssertNil(header("mcp-session-id", 1))
        XCTAssertEqual(header("Content-Type", 1), "application/json")
        XCTAssertEqual(header("Accept", 1), "application/json, text/event-stream")
        XCTAssertEqual(header("X-API-Key", 1), "kept")
        XCTAssertEqual(header("Mcp-Name", 2), "t")
        XCTAssertEqual(header("Mcp-Param-Region", 2), "us")
    }

    // MARK: - Arguments as headers

    func testArgumentHeadersAreTheArgumentsTheCallWasGiven() async throws {
        let schema: [String: Any] = ["type": "object", "properties": [
            "region": ["type": "string", "x-mcp-header": "Region"],
            "count": ["type": "integer", "x-mcp-header": "Count"],
            "in": ["type": "object",
                   "properties": ["loud": ["type": "boolean", "x-mcp-header": "Loud"]]] as [String: Any],
        ] as [String: Any]]
        MockURLProtocol.script = [modern, done]
        let outcome = await makeClient().performCall(
            tool: tool(schema: schema), server: server,
            arguments: ["region": "[redacted]", "count": 5, "in": ["loud": true] as [String: Any]])
        XCTAssertEqual(outcome, .answered("done"))
        XCTAssertEqual(header("Mcp-Param-Region", 1), "[redacted]")
        XCTAssertEqual(header("Mcp-Param-Count", 1), "5")
        XCTAssertEqual(header("Mcp-Param-Loud", 1), "true")
        XCTAssertNil(header("Mcp-Param-Region", 0))
    }

    func testANumberTooLargeForAHeaderIsNotSent() async throws {
        let schema: [String: Any] = ["properties": ["count": ["type": "integer", "x-mcp-header": "Count"]]]
        let outcome = await makeClient().performCall(tool: tool(schema: schema), server: server,
                                                     arguments: ["count": 9_007_199_254_740_992])
        guard case .failed(let text) = outcome else { return XCTFail("expected a failure, got \(outcome)") }
        XCTAssertTrue(text.contains("was not called"), text)
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testAToolWithABadAnnotationIsLeftOut() async throws {
        let bad: [String: Any] = ["properties": ["n": ["type": "number", "x-mcp-header": "N"]]]
        MockURLProtocol.script = [modern, try page([definition("good", schema: regionSchema),
                                                    definition("bad", schema: bad)])]
        let client = makeClient()
        let tools = await client.discoverTools(from: server)
        XCTAssertEqual(tools.map(\.name), ["good"])
        XCTAssertEqual(client.protocolStatus[server.id]?.toolsWithInvalidHeaders, 1)
    }

    // MARK: - The tool list

    func testThreePagesFromAModernServer() async throws {
        MockURLProtocol.script = [modern, try page([definition("a")], next: "1", ttlMs: 9_000),
                                  try page([definition("b")], next: "2", ttlMs: 5_000), try page([definition("c")])]
        let client = makeClient()
        let read = Date(timeIntervalSince1970: 1_000)
        client.clock = { read }
        let tools = await client.discoverTools(from: server)
        XCTAssertEqual(tools.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(client.protocolStatus[server.id], MCPServerProtocolStatus(
            era: .modern, version: "2026-07-28", listReadAt: read, listTTLMs: 5_000))
    }

    func testWhatIsPastTheToolCapIsCounted() async throws {
        MockURLProtocol.script = [modern, try page((0..<503).map { definition("t\($0)") }, next: "more")]
        let client = makeClient()
        let tools = await client.discoverTools(from: server)
        XCTAssertEqual(tools.count, 500)
        XCTAssertEqual(client.protocolStatus[server.id]?.toolsLeftUnread, 3)
        XCTAssertEqual(client.protocolStatus[server.id]?.hasUnreadPages, true)
    }

    func testAFailedDiscoveryForgetsWhatWasLeftOut() async throws {
        MockURLProtocol.script = [modern, try page((0..<503).map { definition("t\($0)") })]
        let client = makeClient()
        await client.discoverAllTools()
        XCTAssertEqual(client.protocolStatus[server.id]?.toolsLeftUnread, 3)

        MockURLProtocol.reset()
        MockURLProtocol.script = [.http(500, "down")]
        await client.discoverAllTools()
        XCTAssertTrue(client.discoveredTools.isEmpty)
        XCTAssertEqual(client.protocolStatus[server.id]?.toolsLeftUnread, 0)
    }

    func testAHeaderMismatchReadsTheListAndTriesOnceMore() async throws {
        let mismatch = Scripted.http(400, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32020,"message":"m"}}"#)
        let client = makeClient()
        var time = Date(timeIntervalSince1970: 1_000)
        client.clock = { time }

        MockURLProtocol.script = [modern, mismatch, try page([definition("create_page", schema: regionSchema)]),
                                  done, mismatch]
        let outcome = await client.performCall(tool: tool(), server: server, arguments: ["region": "us"],
                                               idempotencyKey: "k1")
        XCTAssertEqual(outcome, .answered("done"))
        XCTAssertEqual(methods, ["server/discover", "tools/call", "tools/list", "tools/call"])
        XCTAssertNil(header("Mcp-Param-Region", 1))
        XCTAssertEqual(header("Mcp-Param-Region", 3), "us")
        let meta = (sent[3].body["params"] as? [String: Any])?["_meta"] as? [String: Any]
        XCTAssertEqual(meta?[MCPClient.idempotencyMetaKey] as? String, "k1")
        XCTAssertEqual(client.discoveredTools.map(\.name), ["create_page"])

        // Within the minute the refusal is only reported.
        time += 59
        let again = await client.performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertTrue(again.text.contains("headers did not match"), again.text)
        XCTAssertEqual(methods.count, 5)
    }

    func testAToolThatIsGoneIsSaidToBeGone() async throws {
        MockURLProtocol.script = [
            modern, .json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Unknown tool"}}"#),
            try page([definition("other")]),
        ]
        let client = makeClient()
        client.discoveredTools = [tool()]
        let outcome = await client.performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertEqual(outcome, .failed("'Notion' no longer offers 'notion__create_page'."))
        XCTAssertEqual(client.discoveredTools.map(\.name), ["other"])
    }

    func testAWrongArgumentIsNotTriedAgain() async throws {
        MockURLProtocol.script = [
            modern, .json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"bad arg"}}"#),
            try page([definition("create_page")]),
        ]
        let outcome = await makeClient().performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertTrue(outcome.text.contains("it did not accept the arguments"), outcome.text)
        XCTAssertEqual(methods, ["server/discover", "tools/call", "tools/list"])
    }

    func testAStaleListIsReadAgainButNotSoonerThanTheFloor() async throws {
        let read = Date(timeIntervalSince1970: 1_000)
        let rows: [(ttlMs: Int?, fresh: TimeInterval, stale: TimeInterval?)] = [
            (1_000, 15 * 60, 15 * 60 + 1), (3_600_000, 3_600, 3_601), (nil, 1_000_000, nil),
        ]
        for row in rows {
            MockURLProtocol.reset()
            MockURLProtocol.script = [modern, try page([definition("a")], ttlMs: row.ttlMs),
                                      try page([definition("b")], ttlMs: row.ttlMs)]
            let client = makeClient()
            client.clock = { read }
            await client.discoverAllTools()
            await client.refreshStaleToolLists(now: read + row.fresh)
            XCTAssertEqual(client.discoveredTools.map(\.name), ["a"])
            XCTAssertEqual(MockURLProtocol.requestCount, 2)
            guard let stale = row.stale else { continue }
            await client.refreshStaleToolLists(now: read + stale)
            XCTAssertEqual(client.discoveredTools.map(\.name), ["b"])
            XCTAssertEqual(MockURLProtocol.requestCount, 3)
        }
    }

    func testAFailedRefreshKeepsTheToolsItHad() async throws {
        let read = Date(timeIntervalSince1970: 1_000)
        MockURLProtocol.script = [modern, try page([definition("a")], ttlMs: 0), .http(500, "down")]
        let client = makeClient()
        client.clock = { read }
        await client.discoverAllTools()
        await client.refreshStaleToolLists(now: read + 10_000)
        XCTAssertEqual(MockURLProtocol.requestCount, 3)
        XCTAssertEqual(client.discoveredTools.map(\.name), ["a"])
    }

    // MARK: - Answers

    func testAServersOwnRequestWithOurIDIsNotTheAnswer() async throws {
        MockURLProtocol.script = [modern, ok]
        let transport = makeTransport()
        _ = try await transport.request(list, server: server)
        let next = try XCTUnwrap(sent.last?.body["id"] as? Int) + 1
        let events = [
            #"{"jsonrpc":"2.0","id":\#(next),"method":"ping"}"#,
            #"{"jsonrpc":"2.0","id":9999,"result":{"content":[{"text":"other"}]}}"#,
            #"{"jsonrpc":"2.0","id":\#(next),"result":{"content":[{"text":"real"}]}}"#,
        ]
        MockURLProtocol.script = [modern, ok, .stream(events.map { "data: \($0)\n\n" }.joined())]
        let client = makeClient()
        let outcome = await client.performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertEqual(outcome, .answered("real"))
    }

    func testAnswersTheAppCannotActOn() async throws {
        MockURLProtocol.script = [
            modern, .json(#"{"jsonrpc":"2.0","id":1,"result":{"resultType":"input_required","inputRequests":{}}}"#),
            .json(#"{"jsonrpc":"2.0","id":1,"result":{"resultType":"task"}}"#),
        ]
        let client = makeClient()
        let asked = await client.performCall(tool: tool(), server: server, arguments: [:])
        guard case .failed(let text) = asked else { return XCTFail("expected a failure, got \(asked)") }
        XCTAssertTrue(text.contains("asked for more input"), text)
        let unknown = await client.performCall(tool: tool(), server: server, arguments: [:])
        XCTAssertTrue(unknown.text.contains("was not valid"), unknown.text)
    }

    func testALongRefusalIsCut() {
        let said = String(repeating: "a", count: 499) + "bc"
        let text = MCPClient.refusedText(tool: tool(), server: server, code: 1, said: said)
        XCTAssertTrue(text.contains("ab"))
        XCTAssertFalse(text.contains("abc"))
    }
}
