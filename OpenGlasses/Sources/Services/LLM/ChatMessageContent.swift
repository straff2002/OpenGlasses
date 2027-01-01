import Foundation

/// The wearer-facing text of a Chat Completions `content` value, for a whole message or one
/// streamed delta.
///
/// Most providers send a string. Mistral sends a list of parts whenever the model reasons
/// (reasoning guide, read 2027-01-01): `[{"type":"thinking","thinking":[…]},
/// {"type":"text","text":"…"}]`. While it streams, `content` is a list during the thinking, one
/// list that closes the thinking and opens the answer, then a plain string. Reading only the
/// string lost a whole reply, or the first words of a streamed one.
///
/// Only `text` parts are read. The thinking is never spoken, shown or kept in the history.
/// Pure and fixture-tested.
enum ChatMessageContent {

    /// The text, or nil when `content` is missing, null or a shape this does not know. A list with
    /// no text part (a turn that only thought, or thought and called a tool) is an empty string.
    static func text(_ content: Any?) -> String? {
        if let string = content as? String { return string }
        guard let parts = content as? [[String: Any]] else { return nil }
        return parts.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
    }

    /// `message` with a list `content` replaced by its text, so the history holds the string every
    /// other reader, and every other provider, expects. Anything else is returned as it was.
    static func flattened(_ message: [String: Any]) -> [String: Any] {
        guard message["content"] is [[String: Any]], let text = text(message["content"]) else { return message }
        var message = message
        message["content"] = text
        return message
    }
}
