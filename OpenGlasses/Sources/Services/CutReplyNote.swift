import Foundation

/// What the model is told about a reply the wearer cut off.
///
/// The history keeps the whole reply, so the model went on as if all of it had been heard: asked
/// "what was the second one?", it would say it had already told them. The reply stays whole, because
/// the rest is what they may ask for next, and a note after it says how far they got.
///
/// A reply cut while it was still being written has no history to note: a cancelled request leaves it
/// as it was before the question. The question and the part that was heard are put back.
enum CutReplyNote {
    /// As much of what was heard as is quoted, in characters: enough to find the place.
    static let quoteLength = 80

    /// The note on a whole reply, or nil when all of it was heard.
    static func modelNote(_ cut: ReplyHeard) -> String? {
        guard !cut.rest.isEmpty else { return nil }
        guard !cut.heard.isEmpty else {
            return "[Note from the app: the user stopped this reply before hearing any of it.]"
        }
        return "[Note from the app: this reply was read aloud and the user stopped it. They heard it only as far as \"\(quote(cut.heard))\" and have not heard the rest.]"
    }

    static let unfinishedNote = "[Note from the app: the user stopped this reply here, before the rest was written.]"

    /// The end of what was heard, from the start of a word where the script has them.
    static func quote(_ heard: String) -> String {
        guard heard.count > quoteLength else { return heard }
        let end = heard.suffix(quoteLength)
        let whole = end.firstIndex(where: \.isWhitespace).map { end[$0...] } ?? end
        return "…" + whole.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The history with a finished reply noted.
    static func noting(_ cut: ReplyHeard, in history: [[String: Any]]) -> [[String: Any]] {
        guard let note = modelNote(cut) else { return history }
        return HeldActionNote.appendingToLastAssistant(history, note: note)
    }

    /// The history after a request cancelled part-way through its reply: the question, when the
    /// cancelled request took it back out, and the part heard.
    static func adding(_ cut: ReplyHeard, question: String, to history: [[String: Any]]) -> [[String: Any]] {
        if let last = history.last, isAssistant(last) {
            // Written after all, a moment before the cancellation.
            if text(of: last).map({ matches($0, cut.whole) }) == true { return noting(cut, in: history) }
            // A tool call still waiting for its result: nothing may come between the two.
            if holdsToolCall(last) { return history }
        }
        var history = history
        if !(history.last.map { isWaiting($0, for: question) } ?? false) {
            history.append(["role": "user", "content": question])
        }
        let words = cut.heard.isEmpty ? unfinishedNote : cut.heard + "\n\n" + unfinishedNote
        history.append(["role": "assistant", "content": words])
        return history
    }

    // MARK: - Reading a message of any provider's shape

    private static func isAssistant(_ message: [String: Any]) -> Bool {
        message["role"] as? String == "assistant"
    }

    private static func blocks(_ message: [String: Any]) -> [[String: Any]] {
        message["content"] as? [[String: Any]] ?? message["parts"] as? [[String: Any]] ?? []
    }

    private static func text(of message: [String: Any]) -> String? {
        if let content = message["content"] as? String { return content }
        let texts = blocks(message).compactMap { $0["text"] as? String }
        return texts.isEmpty ? nil : texts.joined(separator: " ")
    }

    private static func holdsToolCall(_ message: [String: Any]) -> Bool {
        message["tool_calls"] != nil
            || blocks(message).contains { $0["type"] as? String == "tool_use" || $0["functionCall"] != nil }
    }

    /// Whether `message` is this question, or a tool's result it is being answered from.
    private static func isWaiting(_ message: [String: Any], for question: String) -> Bool {
        if message["role"] as? String == "tool" { return true }
        guard message["role"] as? String == "user" else { return false }
        if blocks(message).contains(where: { $0["type"] as? String == "tool_result" || $0["functionResponse"] != nil }) {
            return true
        }
        return text(of: message)?.hasPrefix(question) ?? false
    }

    /// Whether a saved reply is the one that was being said. Letters and digits only: what is said
    /// has lost its markup.
    private static func matches(_ saved: String, _ said: String) -> Bool {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let start = plain(said).prefix(24)
        return !start.isEmpty && plain(saved).hasPrefix(start)
    }
}
