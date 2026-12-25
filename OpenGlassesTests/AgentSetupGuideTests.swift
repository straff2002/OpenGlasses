import XCTest
@testable import OpenGlasses

/// Plan OB P2b: how each agent is told to add Avenkin. The commands are the ones seen working.
final class AgentSetupGuideTests: XCTestCase {

    private let address = "https://relay.example.test/mcp"

    func testTheCommands() {
        XCTAssertEqual(AgentSetupGuide.claudeCode.commands(address: address),
                       "claude mcp add --transport http avenkin https://relay.example.test/mcp\nclaude mcp login avenkin")
        XCTAssertEqual(AgentSetupGuide.codex.commands(address: address),
                       "codex mcp add avenkin --url https://relay.example.test/mcp")
        XCTAssertNil(AgentSetupGuide.claude.commands(address: address))
        XCTAssertNil(AgentSetupGuide.other.commands(address: address))
    }

    func testEveryGuideEndsWithTheCode() {
        XCTAssertEqual(AgentSetupGuide.allCases, [.claude, .claudeCode, .codex, .other])
        XCTAssertEqual(Set(AgentSetupGuide.allCases.map(\.title)).count, 4)
        for guide in AgentSetupGuide.allCases {
            XCTAssertEqual(guide.steps(address: address).last?.text, "Type the code on the page that opens.")
        }
    }
}
