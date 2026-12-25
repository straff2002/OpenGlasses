import XCTest
@testable import OpenGlasses

/// Plan OY: what an MCP server's answer says, read without a network. Uses only `MCPAnswerReader`
/// and `SSEEventParser`, so it also runs in a package holding just those two files.
final class MCPAnswerReaderTests: XCTestCase {

    private func data(_ text: String) -> Data { Data(text.utf8) }

    private func object(_ data: Data?) -> [String: Any]? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    // MARK: - tools/call

    func testReadCall() {
        let cases: [(name: String, body: String, expected: MCPCallReading)] = [
            ("text", #"{"result":{"content":[{"type":"text","text":"hi"}]}}"#, .answered(text: "hi")),
            ("several parts", #"{"result":{"content":[{"text":"a"},{"type":"image"},{"text":"b"}]}}"#,
             .answered(text: "a\nb\nThe server also sent 1 image, which was left out.")),
            ("structured only", #"{"result":{"structuredContent":{"b":1,"a":"x"}}}"#,
             .answered(text: #"{"a":"x","b":1}"#)),
            ("structured beside empty content", #"{"result":{"content":[],"structuredContent":{"a":1}}}"#,
             .answered(text: #"{"a":1}"#)),
            ("text wins over structured", #"{"result":{"content":[{"type":"text","text":"t"}],"structuredContent":{"a":1}}}"#,
             .answered(text: "t")),
            ("structured failure", #"{"result":{"isError":true,"structuredContent":{"a":1}}}"#,
             .toolFailed(text: #"{"a":1}"#)),
            ("mixed parts", #"{"result":{"content":[{"type":"text","text":"t"},{"type":"image","data":"x"},{"type":"resource_link","uri":"https://a.test"},{"type":"resource_link","uri":"https://b.test"}]}}"#,
             .answered(text: "t\nThe server also sent 1 image and 2 links, which were left out.")),
            ("every kind", #"{"result":{"content":[{"type":"audio"},{"type":"resource","resource":{"text":"no"}},{"type":"hologram"},{"type":"image"}]}}"#,
             .answered(text: "The server also sent 1 image, 1 audio clip, 1 attached resource and 1 other part, which were left out.")),
            ("complete", #"{"result":{"resultType":"complete","content":[{"text":"ok"}]}}"#, .answered(text: "ok")),
            ("input required", #"{"result":{"resultType":"input_required","inputRequests":{}}}"#, .inputRequired),
            ("unknown kind", #"{"result":{"resultType":"task","content":[{"text":"ok"}]}}"#, .invalid),
            ("kind not text", #"{"result":{"resultType":7,"content":[]}}"#, .invalid),
            ("empty content", #"{"result":{"content":[]}}"#, .answered(text: "")),
            ("failed with text", #"{"result":{"isError":true,"content":[{"text":"no such page"}]}}"#,
             .toolFailed(text: "no such page")),
            ("failed without content", #"{"result":{"isError":true}}"#, .toolFailed(text: "")),
            ("isError false", #"{"result":{"isError":false,"content":[{"text":"ok"}]}}"#, .answered(text: "ok")),
            ("isError is not JSON true", #"{"result":{"isError":1,"content":[{"text":"ok"}]}}"#,
             .answered(text: "ok")),
            ("error", #"{"error":{"code":-32602,"message":"bad arg"}}"#, .refused(code: -32602, message: "bad arg")),
            ("bare error", #"{"error":{}}"#, .refused(code: nil, message: "")),
            ("string code", #"{"error":{"code":"-32602","message":"m"}}"#, .refused(code: nil, message: "m")),
            ("both", #"{"result":{"content":[{"text":"ok"}]},"error":{"code":1,"message":"m"}}"#,
             .refused(code: 1, message: "m")),
            ("not JSON", "upstream down", .unreadable),
            ("an array", "[]", .unreadable),
            ("empty object", "{}", .unreadable),
        ]
        for item in cases {
            XCTAssertEqual(MCPAnswerReader.readCall(data(item.body)), item.expected, item.name)
        }
    }

    func testAResultWithNoContentIsHandedBackAsJSON() throws {
        guard case .answered(let text) = MCPAnswerReader.readCall(data(#"{"result":{"count":3}}"#)) else {
            return XCTFail("expected an answer")
        }
        XCTAssertEqual(try XCTUnwrap(object(data(text)))["count"] as? Int, 3)
    }

    // MARK: - tools/list

    func testReadToolsPage() {
        let cases: [(name: String, body: String, tools: [String]?, cursor: String?)] = [
            ("with a cursor", #"{"result":{"tools":[{"name":"a"},{"name":"b"}],"nextCursor":"n"}}"#, ["a", "b"], "n"),
            ("no cursor", #"{"result":{"tools":[{"name":"a"}]}}"#, ["a"], nil),
            ("empty cursor", #"{"result":{"tools":[],"nextCursor":""}}"#, [], nil),
            ("cursor not a string", #"{"result":{"tools":[],"nextCursor":7}}"#, [], nil),
            ("no tools", #"{"result":{"nextCursor":"n"}}"#, nil, nil),
            ("tools not objects", #"{"result":{"tools":["a"]}}"#, nil, nil),
            ("no result", "{}", nil, nil),
        ]
        for item in cases {
            let page = MCPAnswerReader.readToolsPage(data(item.body))
            XCTAssertEqual(page?.tools.compactMap { $0["name"] as? String }, item.tools, item.name)
            XCTAssertEqual(page?.nextCursor, item.cursor, item.name)
        }
    }

    func testReadToolsPageFreshness() {
        func ttl(_ field: String) -> Int? {
            MCPAnswerReader.readToolsPage(data(#"{"result":{"tools":[]"# + field + "}}"))?.ttlMs
        }
        XCTAssertEqual(ttl(#","ttlMs":60000"#), 60_000)
        XCTAssertEqual(ttl(#","ttlMs":0"#), 0)
        XCTAssertNil(ttl(""))
        XCTAssertNil(ttl(#","ttlMs":-1"#))
        XCTAssertNil(ttl(#","ttlMs":"60000""#))
        XCTAssertNil(MCPAnswerReader.readToolsPage(data(#"{"result":{"resultType":"input_required","tools":[]}}"#)))
    }

    // MARK: - initialize

    private func initialize(_ result: String) -> MCPInitializeAnswer? {
        MCPAnswerReader.readInitialize(data(#"{"jsonrpc":"2.0","id":0,"result":"# + result + "}"))
    }

    func testReadInitialize() throws {
        let answer = try XCTUnwrap(initialize(
            #"{"protocolVersion":"2025-06-18","capabilities":{"tools":{"listChanged":true},"logging":{}},"instructions":" Be kind. "}"#))
        XCTAssertEqual(answer.protocolVersion, "2025-06-18")
        XCTAssertEqual(answer.capabilityNames, ["logging", "tools"])
        XCTAssertEqual(String(decoding: answer.capabilitiesJSON, as: UTF8.self),
                       #"{"logging":{},"tools":{"listChanged":true}}"#)
        XCTAssertEqual(answer.instructions, "Be kind.")
    }

    func testReadInitializeWithPartsMissing() throws {
        let bare = try XCTUnwrap(initialize("{}"))
        XCTAssertNil(bare.protocolVersion)
        XCTAssertEqual(bare.capabilitiesJSON, data("{}"))
        XCTAssertEqual(bare.capabilityNames, [])
        XCTAssertNil(bare.instructions)
        XCTAssertNil(try XCTUnwrap(initialize(#"{"instructions":""}"#)).instructions)
        XCTAssertNil(try XCTUnwrap(initialize(#"{"instructions":" \n\t "}"#)).instructions)
        XCTAssertNil(MCPAnswerReader.readInitialize(data(#"{"error":{"code":1}}"#)))
        XCTAssertNil(MCPAnswerReader.readInitialize(data("not json")))
    }

    func testLongInstructionsAreCut() throws {
        let limit = MCPInitializeAnswer.instructionsLimit
        let long = String(repeating: "a", count: limit) + "tail"
        let instructions = try XCTUnwrap(initialize(#"{"instructions":""# + long + #""}"#)?.instructions)
        XCTAssertEqual(instructions, String(repeating: "a", count: limit))
    }

    func testCapabilityKeyOrderDoesNotMatter() {
        XCTAssertEqual(initialize(#"{"capabilities":{"a":{"x":1,"y":2},"b":{}}}"#),
                       initialize(#"{"capabilities":{"b":{},"a":{"y":2,"x":1}}}"#))
    }

    // MARK: - Error codes

    func testMeaningOfErrorCodes() {
        let cases: [(Int?, String)] = [
            (-32700, "it could not read the request"),
            (-32600, "it did not accept the request"),
            (-32601, "it has no tool or method by that name"),
            (-32602, "it did not accept the arguments"),
            (-32603, "it had an internal error"),
            (-32020, "the request's headers did not match its body"),
            (-32022, "it has no protocol version in common with this app"),
            (-32099, "it answered with error code -32099"),
            (nil, "it answered with an error"),
        ]
        for (code, meaning) in cases {
            XCTAssertEqual(MCPAnswerReader.meaning(ofErrorCode: code), meaning)
        }
    }

    // MARK: - Which stream event is the answer

    private static let serverRequest =
        #"data: {"jsonrpc":"2.0","id":2,"method":"sampling/createMessage","params":{}}"# + "\n\n"
    private static let progress =
        #"data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}"# + "\n\n"
    private static let answer = #"data: {"jsonrpc":"2.0","id":2,"result":{"content":[]}}"# + "\n\n"

    func testIsJSONRPCResponse() {
        XCTAssertTrue(SSEEventParser.isJSONRPCResponse(["id": 1, "result": [:] as [String: Any]]))
        XCTAssertTrue(SSEEventParser.isJSONRPCResponse(["error": [:] as [String: Any]]))
        XCTAssertFalse(SSEEventParser.isJSONRPCResponse(["id": 1]))
        XCTAssertFalse(SSEEventParser.isJSONRPCResponse(["id": 1, "method": "ping"]))
        XCTAssertFalse(SSEEventParser.isJSONRPCResponse(["method": "x", "result": 1]))
    }

    func testAServerRequestWithTheSameIdIsNotTheAnswer() throws {
        let events = SSEEventParser.parse(Self.serverRequest + Self.progress + Self.answer)
        let matched = try XCTUnwrap(object(SSEEventParser.jsonRPCResponse(in: events, id: 2)))
        XCTAssertNil(matched["method"])
        XCTAssertNotNil(matched["result"])
    }

    func testAStreamWithOnlyAServerRequestHasNoAnswer() {
        let events = SSEEventParser.parse(Self.serverRequest)
        XCTAssertNil(SSEEventParser.jsonRPCResponse(in: events, id: 2))
        XCTAssertNil(SSEEventParser.firstJSONRPCResponse(in: events))
    }

    func testAnOpeningEventWithEmptyDataIsSkipped() {
        let events = SSEEventParser.parse("id: 0\ndata:\n\n" + Self.answer)
        XCTAssertEqual(events.count, 2)
        XCTAssertNotNil(object(SSEEventParser.jsonRPCResponse(in: events, id: 2))?["result"])
        XCTAssertNotNil(object(SSEEventParser.firstJSONRPCResponse(in: events))?["result"])
    }

    func testAnErrorIsAnAnswerWithAMatchingOrANullId() {
        let nullID = SSEEventParser.parse(
            Self.progress + #"data: {"jsonrpc":"2.0","id":null,"error":{"code":-32700}}"# + "\n\n")
        XCTAssertNil(SSEEventParser.jsonRPCResponse(in: nullID, id: 2))
        XCTAssertNotNil(object(SSEEventParser.firstJSONRPCResponse(in: nullID))?["error"])

        let matching = SSEEventParser.parse(#"data: {"jsonrpc":"2.0","id":2,"error":{"code":-32602}}"# + "\n\n")
        XCTAssertNotNil(object(SSEEventParser.jsonRPCResponse(in: matching, id: 2))?["error"])
    }
}
