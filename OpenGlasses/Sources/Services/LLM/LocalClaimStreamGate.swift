import Foundation

/// Holds a native local turn's streamed reply back a sentence at a time, so a sentence that claims
/// work no call did is never spoken (Plan MQ). Pure.
///
/// Reply speech is made from the stream, and `LocalToolLoop` can only check a reply once it is
/// whole. On build 802 a technician heard "I have noted the unit you mentioned" and then the reply
/// that replaced it. Each sentence is released once it is complete and claims nothing. At the first
/// one that does, the stream stops for the rest of the pass; what the loop settles on is spoken
/// instead.
final class LocalClaimStreamGate {

    private let claims: (String) -> Bool
    private var pending = ""
    private var closed = false

    /// - Parameter claims: whether a sentence claims work that nothing this turn has done.
    init(claims: @escaping (String) -> Bool) { self.claims = claims }

    /// Feeds one streamed chunk; returns the text that may be shown and spoken now.
    func ingest(_ chunk: String) -> String {
        guard !closed else { return "" }
        pending += chunk
        var parts = Self.sentences(in: pending)
        // The last part may still grow: its end is only known once whitespace follows it.
        pending = parts.popLast() ?? ""
        return release(parts)
    }

    /// The end of the pass: the last sentence, when it claims nothing.
    func flush() -> String {
        guard !closed else { return "" }
        let last = pending
        pending = ""
        return release(last.isEmpty ? [] : [last])
    }

    private func release(_ sentences: [String]) -> String {
        var released = ""
        for sentence in sentences {
            if claims(sentence) {
                closed = true
                pending = ""
                break
            }
            released += sentence
        }
        return released
    }

    /// `text` split after each sentence and the whitespace that follows it, so the parts joined are
    /// `text` unchanged. A full stop with no space after it ("0.68", "error_codes.md") ends nothing.
    static func sentences(in text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var ended = false
        for character in text {
            if ended, !character.isWhitespace {
                parts.append(current)
                current = ""
                ended = false
            }
            if character.isNewline || (character.isWhitespace && current.last.map(".!?".contains) == true) {
                ended = true
            }
            current.append(character)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
