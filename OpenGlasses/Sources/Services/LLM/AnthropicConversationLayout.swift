import Foundation

/// Where a Claude conversation turn carries what changes from turn to turn, so that the conversation
/// before it can be cached.
///
/// A prompt cache matches from the start of a request: tools, then the system text, then the messages.
/// The date and time, memory and passages sat in the system text after the stable head, in front of the
/// messages, so the head was cached and the conversation never was. On the models that take a system
/// message among the messages, they go after the wearer's question instead, and the cache runs up to
/// the question itself. The next turn reads all of it back at a fraction of the price.
///
/// A model that refuses such a message keeps the old shape. So does a request with no question to put
/// it after.
///
/// Writing to the cache costs a quarter more than sending the same text, and pays only when the next
/// turn reads it. A conversation over its allowance loses its oldest exchange every turn, so what was
/// written would never be read: it is marked only while it starts as the last one did.
///
/// Pure: dictionaries in, dictionaries out.
struct AnthropicConversationLayout {
    /// The system blocks, with the cache mark on the stable head.
    let system: [[String: Any]]
    /// The messages, with the turn's context in place and no cache marks. What the thinking check
    /// compares: a mark that moves changes nothing the model reads.
    let messages: [[String: Any]]
    /// Where the turn's question is in `messages`; nil in the old shape.
    private let question: Int?

    init(stable: String, volatile: String?, history: [[String: Any]], model: String) {
        let context = volatile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard AnthropicModelContract.takesSystemMessages(model),
              let question = history.lastIndex(where: Self.isQuestion) else {
            system = PromptLayout.anthropicSystem(stable: stable, volatile: volatile)
            messages = history
            self.question = nil
            return
        }
        system = PromptLayout.anthropicSystem(stable: stable, volatile: nil)
        self.question = question
        guard !context.isEmpty else {
            messages = history
            return
        }
        // Right after the question, and there for the whole turn: thinking done over it is sent back
        // with the tool results that follow. It has to come before the model's next message.
        let place = history[question...].firstIndex { $0["role"] as? String == "assistant" } ?? history.count
        var placed = history
        placed.insert(["role": "system", "content": context], at: place)
        messages = placed
    }

    /// The start of this conversation, which the next turn's request has to repeat to read it back.
    /// Without the question: a photo in it is not sent a second time.
    func start(tools: [[String: Any]]) -> ThinkingReplayGuard.Sent? {
        question.map { ThinkingReplayGuard.record(system: system, tools: tools, messages: Array(messages[..<$0])) }
    }

    /// The messages to send. `previous` is the last request's `start`, nil for the first.
    func marked(since previous: ThinkingReplayGuard.Sent?, tools: [[String: Any]]) -> [[String: Any]] {
        guard let question else { return messages }
        if let previous, !ThinkingReplayGuard.prefixUnchanged(since: previous, system: system, tools: tools,
                                                              messages: Array(messages[..<question])) {
            return messages
        }
        var marked = messages
        marked[question] = Self.marking(marked[question])
        // A tool's results, for the next round of the same turn.
        let last = marked.count - 1
        if last > question, marked[last]["role"] as? String == "user" { marked[last] = Self.marking(marked[last]) }
        return marked
    }

    private static func isQuestion(_ message: [String: Any]) -> Bool {
        guard message["role"] as? String == "user" else { return false }
        guard let blocks = message["content"] as? [[String: Any]] else { return message["content"] is String }
        return !blocks.contains { $0["type"] as? String == "tool_result" }
    }

    /// The message with a cache mark on its last block. Empty text can't carry one.
    private static func marking(_ message: [String: Any]) -> [String: Any] {
        var message = message
        var blocks = message["content"] as? [[String: Any]] ?? []
        if let text = message["content"] as? String { blocks = [["type": "text", "text": text]] }
        guard let last = blocks.last, (last["text"] as? String)?.isEmpty != true else { return message }
        blocks[blocks.count - 1]["cache_control"] = ["type": "ephemeral"]
        message["content"] = blocks
        return message
    }
}
