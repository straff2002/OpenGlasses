import Foundation

/// How much of what a Shortcut hands back is passed on to the model.
enum ShortcutReplyLimit {
    /// The most characters of a failure reason that are passed on.
    static let failureReasonCharacters = 300

    /// The most characters of a catalogue entry's output that are passed on.
    static let entryOutputCharacters = 2000

    /// The fixed words added after a cut text.
    static let cutNote = " … [cut: the Shortcut returned more than is passed on]"

    /// `text` trimmed of surrounding whitespace and newlines and cut to at most `limit` characters:
    /// whole `Character`s, never half a grapheme. `cut` says whether anything but that whitespace
    /// was dropped. A limit of zero or less gives an empty text.
    static func limited(_ text: String, to limit: Int) -> (text: String, cut: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = String(trimmed.prefix(max(0, limit)))
        return (kept, kept.count < trimmed.count)
    }

    /// Why a run failed, for the wearer to read: on one line, without characters that draw nothing,
    /// and cut to `failureReasonCharacters`. Nil when Shortcuts gave no reason.
    static func shownReason(_ reason: String?) -> String? {
        let words = HiddenCharacters.removed(from: reason ?? "")
            .split { $0.isWhitespace || $0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .control } }
        let line = limited(words.joined(separator: " "), to: failureReasonCharacters)
        guard !line.text.isEmpty else { return nil }
        return line.cut ? line.text + "…" : line.text
    }
}
