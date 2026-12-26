import Foundation

/// The line under a server's name on the servers screen, or nil when there is nothing to say.
///
/// What stops the server from working comes first, on its own. Only a server that is in use and can
/// be reached says which of its tools are missing.
enum MCPServerRowLine {

    static func line(for server: MCPServerConfig, connectionProblem: String?,
                     status: MCPServerProtocolStatus?) -> String? {
        if let problem = server.transport.savedServerLine ?? connectionProblem { return problem }
        guard server.enabled, let status else { return nil }
        return leftOutLine(for: status)
    }

    /// Nil when every tool the server listed was read and kept.
    static func leftOutLine(for status: MCPServerProtocolStatus) -> String? {
        let lines = [unreadLine(for: status), invalidLine(count: status.toolsWithInvalidHeaders)].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    private static func unreadLine(for status: MCPServerProtocolStatus) -> String? {
        // How many tools are on the pages that were not read is not known, so no number is given.
        if status.hasUnreadPages {
            return String(localized: "Avenkin did not read this server's whole list of tools, so the assistant cannot use some of them.",
                          comment: "Shown under an MCP tool server whose list of tools is longer than the app reads, or broke off part way.")
        }
        let cap = MCPClient.toolListToolCap
        switch status.toolsLeftUnread {
        case ...0:
            return nil
        case 1:
            return String(localized: "1 of this server's tools was left out. Avenkin uses up to \(cap) from one server.",
                          comment: "Shown under an MCP tool server that has one tool more than the app keeps. The number is that limit, 500.")
        case let count:
            return String(localized: "\(count) of this server's tools were left out. Avenkin uses up to \(cap) from one server.",
                          comment: "Shown under an MCP tool server that has more tools than the app keeps. The first number is how many were left out, always 2 or more; the second is the limit, 500.")
        }
    }

    private static func invalidLine(count: Int) -> String? {
        switch count {
        case ...0:
            return nil
        case 1:
            return String(localized: "1 tool was left out because the server describes it in a way the protocol does not allow.",
                          comment: "Shown under an MCP tool server. The fault is in the server, not in the app or in what the wearer typed.")
        default:
            return String(localized: "\(count) tools were left out because the server describes them in a way the protocol does not allow.",
                          comment: "Shown under an MCP tool server. The number is always 2 or more. The fault is in the server, not in the app or in what the wearer typed.")
        }
    }
}
