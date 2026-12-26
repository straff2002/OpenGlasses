import XCTest
@testable import OpenGlasses

/// What a server's row says when some of its tools are missing (Plan OY).
final class MCPServerRowLineTests: XCTestCase {

    private func server(enabled: Bool = true, transport: MCPTransportKind = .http) -> MCPServerConfig {
        MCPServerConfig(id: "s", label: "Server", url: "https://example.com/mcp", headers: [:],
                        enabled: enabled, transport: transport)
    }

    private func leftOut(unread: Int = 0, morePages: Bool = false, invalid: Int = 0) -> String? {
        MCPServerRowLine.leftOutLine(for: MCPServerProtocolStatus(
            toolsLeftUnread: unread, hasUnreadPages: morePages, toolsWithInvalidHeaders: invalid))
    }

    func testNothingIsSaidWhenEveryToolWasKept() {
        XCTAssertNil(leftOut())
        XCTAssertNil(MCPServerRowLine.line(for: server(), connectionProblem: nil, status: MCPServerProtocolStatus()))
        XCTAssertNil(MCPServerRowLine.line(for: server(), connectionProblem: nil, status: nil))
    }

    func testToolsPastTheLimitAreCounted() {
        XCTAssertEqual(leftOut(unread: 1),
                       "1 of this server's tools was left out. Avenkin uses up to 500 from one server.")
        XCTAssertEqual(leftOut(unread: 3),
                       "3 of this server's tools were left out. Avenkin uses up to 500 from one server.")
    }

    /// The pages that were not read hold an unknown number of tools, so a number would be wrong.
    func testNoNumberIsGivenWhenPagesWereNotRead() throws {
        let line = try XCTUnwrap(leftOut(unread: 3, morePages: true))
        XCTAssertEqual(line, leftOut(morePages: true))
        XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
    }

    func testToolsTheProtocolRefusesAreCounted() {
        XCTAssertEqual(leftOut(invalid: 1),
                       "1 tool was left out because the server describes it in a way the protocol does not allow.")
        XCTAssertEqual(leftOut(invalid: 2),
                       "2 tools were left out because the server describes them in a way the protocol does not allow.")
    }

    func testBothReasonsAreGiven() throws {
        let both = try XCTUnwrap(leftOut(unread: 3, invalid: 1))
        XCTAssertEqual(both, try XCTUnwrap(leftOut(unread: 3)) + " " + XCTUnwrap(leftOut(invalid: 1)))
    }

    func testWhatStopsTheServerComesFirstAndAlone() {
        let status = MCPServerProtocolStatus(toolsLeftUnread: 3)
        XCTAssertEqual(MCPServerRowLine.line(for: server(), connectionProblem: "No answer.", status: status), "No answer.")
        XCTAssertEqual(MCPServerRowLine.line(for: server(transport: .sse), connectionProblem: "No answer.", status: status),
                       MCPTransportKind.sse.savedServerLine)
    }

    func testAServerThatIsOffSaysNothingAboutItsTools() {
        let status = MCPServerProtocolStatus(toolsLeftUnread: 3)
        XCTAssertNil(MCPServerRowLine.line(for: server(enabled: false), connectionProblem: nil, status: status))
        XCTAssertNotNil(MCPServerRowLine.line(for: server(), connectionProblem: nil, status: status))
    }

    func testTheLinesSayWhatTheAppDoesToday() {
        for line in [leftOut(unread: 1), leftOut(unread: 2), leftOut(morePages: true), leftOut(invalid: 1), leftOut(invalid: 2)] {
            XCTAssertEqual(MCPWordingGuard.findings(in: line ?? "coming"), [])
        }
    }
}
