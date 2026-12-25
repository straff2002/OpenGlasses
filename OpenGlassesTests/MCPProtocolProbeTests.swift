import XCTest
@testable import OpenGlasses

/// Plan OY P1: which era a server is in, read from its answer to one modern request.
final class MCPProtocolProbeTests: XCTestCase {

    private func classify(_ status: Int, _ body: String,
                          type: String? = "application/json") -> MCPProtocolProbe.Answer {
        MCPProtocolProbe.classify(status: status, contentType: type, body: Data(body.utf8))
    }

    private let modernBody = #"{"jsonrpc":"2.0","id":1,"result":{"resultType":"complete","supportedVersions":["2026-07-28"],"capabilities":{},"instructions":" Be brief. "}}"#
    private let otherVersion = #"{"jsonrpc":"2.0","id":1,"error":{"code":-32022,"message":"no","data":{"supported":["2025-11-25"],"requested":"2026-07-28"}}}"#

    func testAModernAnswer() {
        let expected = MCPProtocolProbe.Answer.modern(supportedVersions: ["2026-07-28"], instructions: "Be brief.")
        XCTAssertEqual(classify(200, modernBody), expected)
        XCTAssertEqual(classify(200, "event: message\ndata: " + modernBody + "\n\n",
                                type: "text/event-stream; charset=utf-8"), expected)
        XCTAssertEqual(classify(200, #"{"result":{"supportedVersions":["2026-07-28"]}}"#),
                       .modern(supportedVersions: ["2026-07-28"], instructions: nil))
    }

    func testInstructionsAreCut() {
        let long = String(repeating: "a", count: 5_000)
        guard case .modern(_, let instructions) = classify(
            200, #"{"result":{"supportedVersions":[],"instructions":""# + long + #""}}"#) else {
            return XCTFail("expected a modern answer")
        }
        XCTAssertEqual(instructions?.count, 4_000)
    }

    func testAnotherVersionAtAnyStatus() {
        for status in [200, 400, 401, 404, 500] {
            XCTAssertEqual(classify(status, otherVersion), .modernOtherVersion(supported: ["2025-11-25"]), "\(status)")
        }
        XCTAssertEqual(classify(400, "data: " + otherVersion + "\n\n", type: "text/event-stream"),
                       .modernOtherVersion(supported: ["2025-11-25"]))
    }

    func testSignInNeeded() {
        XCTAssertEqual(classify(401, ""), .signInNeeded)
        XCTAssertEqual(classify(401, #"{"error":"invalid_token"}"#), .signInNeeded)
    }

    func testEverythingElseIsAnOlderServer() {
        let rows: [(name: String, status: Int, body: String)] = [
            ("404 method not found", 404, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"m"}}"#),
            ("400 session required", 400, #"{"jsonrpc":"2.0","id":null,"error":{"code":-32000,"message":"m"}}"#),
            ("200 method not found", 200, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"m"}}"#),
            ("200 session required", 200, #"{"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":"m"}}"#),
            ("-32022 without a list", 400, #"{"error":{"code":-32022,"message":"m"}}"#),
            ("400 with a page", 400, "<html>Bad Request</html>"),
            ("403", 403, ""), ("405", 405, ""), ("406", 406, ""), ("500", 500, "down"), ("503", 503, ""),
            ("empty", 200, ""), ("accepted", 202, ""), ("a page", 200, "<!DOCTYPE html><html></html>"),
            ("no versions", 200, #"{"result":{"ok":true}}"#),
            ("versions not a list", 200, #"{"result":{"supportedVersions":"2026-07-28"}}"#),
            ("an array", 200, "[]"),
            ("a modern result on a failure", 500, modernBody),
        ]
        for row in rows { XCTAssertEqual(classify(row.status, row.body), .older, row.name) }
    }

    func testChooseVersion() {
        XCTAssertEqual(MCPProtocolProbe.chooseVersion(serverSupported: ["2025-11-25", "2026-07-28"]), .useModern)
        for version in ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"] {
            XCTAssertEqual(MCPProtocolProbe.chooseVersion(serverSupported: ["2030-01-01", version]),
                           .useOlderHandshake, version)
        }
        XCTAssertEqual(MCPProtocolProbe.chooseVersion(serverSupported: ["2030-01-01"]), .noneInCommon)
        XCTAssertEqual(MCPProtocolProbe.chooseVersion(serverSupported: []), .noneInCommon)
    }

    // MARK: - The older handshake

    private func handshake(_ status: Int, _ body: String,
                           type: String? = "application/json") -> MCPProtocolProbe.Handshake {
        MCPProtocolProbe.readHandshake(status: status, contentType: type, body: Data(body.utf8))
    }

    func testHandshakeAnswers() {
        for version in MCPProtocolVersion.older {
            let body = #"{"result":{"protocolVersion":""# + version + #"","instructions":"hi"}}"#
            for answer in [handshake(200, body),
                           handshake(200, "data: " + body + "\n\n", type: "text/event-stream")] {
                guard case .accepted(let accepted, let said) = answer else {
                    XCTFail("\(version): \(answer)"); continue
                }
                XCTAssertEqual(accepted, version)
                XCTAssertEqual(said.instructions, "hi")
            }
        }
        for version in ["2030-01-01", "2026-07-28", ""] {
            XCTAssertEqual(handshake(200, #"{"result":{"protocolVersion":""# + version + #""}}"#),
                           .unsupportedVersion(version))
        }
        for (status, body) in [(500, #"{"result":{"protocolVersion":"2025-11-25"}}"#), (404, ""), (200, ""),
                               (200, "<html>"), (200, #"{"result":{"ok":true}}"#),
                               (200, #"{"error":{"code":-32601,"message":"m"}}"#),
                               (200, #"{"result":{"protocolVersion":7}}"#)] {
            XCTAssertEqual(handshake(status, body), .noHandshake, body)
        }
    }
}
