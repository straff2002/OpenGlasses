import Foundation

/// How to add Avenkin to each agent (Plan OB P2b). Pure. A guide says only what was seen working; an
/// agent with no guide of its own uses `other`.
enum AgentSetupGuide: String, CaseIterable, Identifiable, Sendable {
    case claude, claudeCode, codex, other

    struct Step: Equatable, Sendable {
        let text: String
        /// Run on the computer the agent is on. The same in every language.
        var command: String?
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .other: return String(localized: "Another agent", comment: "A guide for an AI agent that has none of its own.")
        }
    }

    /// The connector's name in a desk agent's own list.
    static let connectorName = "avenkin"

    /// - Parameter address: the public address (`AgentRelayRecord.publicAddress`). It holds no secret.
    func steps(address: String) -> [Step] {
        let typeCode = Step(text: String(localized: "Type the code on the page that opens."))
        switch self {
        case .claude:
            return [Step(text: String(localized: "In Claude's desktop app, open Settings, then Connectors.")),
                    Step(text: String(localized: "Add a custom connector and paste the address.")),
                    typeCode]
        case .claudeCode:
            return [Step(text: String(localized: "On your computer, add Avenkin:"),
                         command: "claude mcp add --transport http \(Self.connectorName) \(address)"),
                    Step(text: String(localized: "Then sign in:"), command: "claude mcp login \(Self.connectorName)"),
                    typeCode]
        case .codex:
            return [Step(text: String(localized: "On your computer, add Avenkin. The sign-in page opens by itself:"),
                         command: "codex mcp add \(Self.connectorName) --url \(address)"),
                    typeCode]
        case .other:
            return [Step(text: String(localized: "Use this for any agent that takes a remote MCP server. Add the address to it as one.")),
                    Step(text: String(localized: "If it asks how to sign in, choose OAuth.")),
                    typeCode]
        }
    }

    /// Every command of the guide, one a line, to send to the computer. nil when there is none.
    func commands(address: String) -> String? {
        let commands = steps(address: address).compactMap(\.command)
        return commands.isEmpty ? nil : commands.joined(separator: "\n")
    }
}
