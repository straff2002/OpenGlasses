import XCTest
@testable import OpenGlasses

/// Plan OY P1: the exact body and headers of a request in each era.
final class MCPRequestBuilderTests: XCTestCase {

    private let info = MCPClientInfo(version: "9.8")
    private let modern = MCPProtocolEra.modern(version: "2026-07-28")
    private let modernMeta = #""io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"Avenkin","version":"9.8"},"io.modelcontextprotocol/protocolVersion":"2026-07-28""#

    private func build(_ payload: [String: Any], _ era: MCPProtocolEra, id: Int? = 7,
                       paramHeaders: [String: String] = [:]) throws -> (body: String, headers: [String: String]) {
        let built = MCPRequestBuilder.build(payload, era: era, id: id, clientInfo: info, paramHeaders: paramHeaders)
        let data = try JSONSerialization.data(withJSONObject: built.body,
                                              options: [.sortedKeys, .withoutEscapingSlashes])
        return (String(decoding: data, as: UTF8.self), built.headers)
    }

    private func call(_ name: String, meta: [String: String]? = nil) -> [String: Any] {
        var params: [String: Any] = ["name": name, "arguments": ["a": 1]]
        if let meta { params["_meta"] = meta }
        return ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": params]
    }

    // MARK: - Modern

    func testModernDiscoverAndList() throws {
        for method in ["server/discover", "tools/list"] {
            let request = try build(["jsonrpc": "2.0", "id": 0, "method": method], modern)
            XCTAssertEqual(request.body, #"{"id":7,"jsonrpc":"2.0","method":""# + method
                           + #"","params":{"_meta":{"# + modernMeta + "}}}")
            XCTAssertEqual(request.headers, ["MCP-Protocol-Version": "2026-07-28", "Mcp-Method": method])
        }
    }

    func testModernToolCall() throws {
        let request = try build(call("make_page"), modern,
                                paramHeaders: ["Mcp-Param-Region": "us", "Authorization": "no"])
        XCTAssertEqual(request.body, #"{"id":7,"jsonrpc":"2.0","method":"tools/call","params":{"_meta":{"#
                       + modernMeta + #"},"arguments":{"a":1},"name":"make_page"}}"#)
        XCTAssertEqual(request.headers, ["MCP-Protocol-Version": "2026-07-28", "Mcp-Method": "tools/call",
                                         "Mcp-Name": "make_page", "Mcp-Param-Region": "us"])
    }

    func testTheIdempotencyKeySurvives() throws {
        let request = try build(call("make_page", meta: ["example.test/key": "abc"]), modern)
        XCTAssertTrue(request.body.contains(#""_meta":{"example.test/key":"abc","# + modernMeta + "}"), request.body)

        let older = try build(call("make_page", meta: ["example.test/key": "abc"]),
                              .older(version: "2025-11-25", sessionID: nil))
        XCTAssertTrue(older.body.contains(#""_meta":{"example.test/key":"abc"}"#), older.body)
    }

    func testTheNameHeader() throws {
        XCTAssertEqual(try build(call("créer"), modern).headers["Mcp-Name"], "=?base64?Y3LDqWVy?=")
        XCTAssertEqual(try build(["method": "resources/read", "params": ["uri": "file:///a"]], modern)
            .headers["Mcp-Name"], "file:///a")
        XCTAssertEqual(try build(["method": "prompts/get", "params": ["name": "p"]], modern)
            .headers["Mcp-Name"], "p")
    }

    // MARK: - Older

    func testOlderVersionsWithAndWithoutASession() throws {
        for (version, sendsVersion) in [("2025-11-25", true), ("2025-06-18", true),
                                        ("2025-03-26", false), ("2024-11-05", false)] {
            for session in ["s-1", nil] {
                let request = try build(call("make_page"), .older(version: version, sessionID: session),
                                        paramHeaders: ["Mcp-Param-Region": "us"])
                XCTAssertEqual(request.body, #"{"id":7,"jsonrpc":"2.0","method":"tools/call","params":{"arguments":{"a":1},"name":"make_page"}}"#)
                var expected: [String: String] = [:]
                if sendsVersion { expected["MCP-Protocol-Version"] = version }
                if let session { expected["mcp-session-id"] = session }
                XCTAssertEqual(request.headers, expected, version)
            }
        }
    }

    func testAServerWithNoHandshake() throws {
        let request = try build(["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": [String: Any]()],
                                .older(version: nil, sessionID: nil))
        XCTAssertEqual(request.body, #"{"id":7,"jsonrpc":"2.0","method":"tools/list","params":{}}"#)
        XCTAssertEqual(request.headers, [:])
    }

    func testANotificationHasNoID() throws {
        let request = try build(["jsonrpc": "2.0", "method": "notifications/initialized"],
                                .older(version: "2025-06-18", sessionID: "s"), id: nil)
        XCTAssertEqual(request.body, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertEqual(request.headers, ["MCP-Protocol-Version": "2025-06-18", "mcp-session-id": "s"])
    }

    func testInitialize() throws {
        let request = try build(MCPRequestBuilder.initializePayload(clientInfo: info),
                                .older(version: nil, sessionID: nil))
        XCTAssertEqual(request.body, #"{"id":7,"jsonrpc":"2.0","method":"initialize","params":{"capabilities":{},"clientInfo":{"name":"Avenkin","version":"9.8"},"protocolVersion":"2025-11-25"}}"#)
        XCTAssertEqual(request.headers, [:])
    }

    // MARK: - Header values

    func testHeaderValues() {
        let rows: [(text: String, value: String)] = [
            ("us-west1", "us-west1"), ("two words", "two words"), ("a\tb", "a\tb"), ("", ""),
            ("Hello, 世界", "=?base64?SGVsbG8sIOS4lueVjA==?="),
            (" lead", "=?base64?IGxlYWQ=?="), ("trail ", "=?base64?dHJhaWwg?="), ("\tt", "=?base64?CXQ=?="),
            ("a\nb", "=?base64?YQpi?="), ("a\r\nb", "=?base64?YQ0KYg==?="), ("a\u{7F}", "=?base64?YX8=?="),
            ("=?base64?eA==?=", "=?base64?PT9iYXNlNjQ/ZUE9PT89?="),
            ("=?base64?eA==", "=?base64?eA=="),
        ]
        for row in rows { XCTAssertEqual(MCPRequestBuilder.headerValue(row.text), row.value, row.text) }
    }

    func testReservedHeaders() {
        for name in ["MCP-Protocol-Version", "mcp-method", "MCP-NAME", "Mcp-Param-Region", "Mcp-Session-Id",
                     "content-type", "Accept"] {
            XCTAssertTrue(MCPRequestBuilder.isReserved(header: name), name)
        }
        XCTAssertFalse(MCPRequestBuilder.isReserved(header: "Authorization"))
        XCTAssertFalse(MCPRequestBuilder.isReserved(header: "X-API-Key"))
    }
}
