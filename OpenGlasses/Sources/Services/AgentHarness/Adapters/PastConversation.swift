import Foundation

/// "In the tea conversation": one saved by Claude Code on the wearer's computer, which `avenkin-desk` finds
/// by these words and carries on (`Tools/avenkin-desk/past.go`).
@MainActor
final class PastConversation {
    let words: String
    /// What it is called there, once the question was taken.
    private(set) var title: String?

    init(_ words: String) { self.words = words }

    nonisolated static let path = "/v1/conversations/runs"

    func added(to body: Data?) -> Data? {
        guard let body, var fields = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        fields["conversation"] = words
        fields["project"] = nil
        return try? JSONSerialization.data(withJSONObject: fields)
    }

    private struct Answer: Decodable { let session: String? }

    func readAnswer(_ body: Data) {
        title = (try? JSONDecoder().decode(Answer.self, from: body))?.session.flatMap { AgentRelayAddress.claimedName($0) }
    }

    /// Which one it was, for the wearer to notice a wrong match, and for a follow-up to go to the same one.
    var told: String {
        guard let title else { return "" }
        return "It went to the conversation called “\(title)”: say so. To ask it something more, start again with that as conversation. "
    }

    struct Found: Decodable { let title: String?, ageSeconds: Double? }

    /// Why it couldn't be asked, or nil when the reason isn't about past conversations.
    nonisolated static func problem(_ code: String?, found: [Found], on computer: String) -> String? {
        let titles: [String] = found.prefix(5).compactMap { one in
            guard let title = one.title.flatMap({ AgentRelayAddress.claimedName($0) }) else { return nil }
            return one.ageSeconds.map { "“\(title)”, \(age($0))" } ?? "“\(title)”"
        }
        let first = found.first?.title.flatMap { AgentRelayAddress.claimedName($0) }.map { "“\($0)”" } ?? "That conversation"
        switch code {
        case "no_conversation":
            return "No past Claude Code conversation on \(computer) goes by those words. Ask the user for other words from its title."
        case "which_conversation":
            return "Several past conversations on \(computer) fit: \(titles.joined(separator: "; ")). Ask the user which one, then start again with its title as conversation."
        case "conversation_open":
            return "\(first) is open on \(computer), so nothing was sent: messages can be lost when two programs write to one conversation. Going to another conversation there doesn't close it. Tell the user: if it is in a terminal, type /exit there; if it is in the Claude app, quit that app; then ask again."
        case "conversations_off":
            return "Continuing past conversations is turned off in Avenkin Desk on \(computer)."
        case "no_claude":
            return "Avenkin Desk couldn't find Claude Code on \(computer)."
        case "claude_too_old":
            return "Claude Code on \(computer) couldn't say which conversations are open, so nothing was sent. Updating Claude Code there may fix it."
        default: return nil
        }
    }

    nonisolated static func age(_ seconds: Double) -> String {
        let hours = Int(min(max(seconds, 0), 1e9) / 3600)
        switch hours {
        case 0: return "used in the last hour"
        case 1..<24: return hours == 1 ? "used an hour ago" : "used \(hours) hours ago"
        default: return hours < 48 ? "used yesterday" : "used \(hours / 24) days ago"
        }
    }
}
