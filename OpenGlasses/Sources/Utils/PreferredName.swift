import Foundation

/// What the assistant calls the person using it (Plan NP): the rules a name must meet before it can
/// be stored, and the reading of a stored one.
///
/// The name lands in a system prompt and is spoken aloud, so the rules are stricter than the
/// assistant's own name (`AssistantIdentity.validate`). Like that validator, a name that breaks a
/// rule is **refused**, never repaired into something the person did not type. The one repair is
/// whitespace: the name is trimmed, and a run of spaces between words reads as one space.
///
/// Because a name can hold no quotation mark, no sentence punctuation other than a full stop after a
/// letter, and no line break, it cannot close the quoted value `SpeakerLine` puts it in or start an
/// instruction of its own.
enum PreferredName {

    /// At most this many user-perceived characters (grapheme clusters).
    static let maxLength = 30

    /// At most this many words.
    static let maxWords = 4

    /// Why a name can't be used. Each rule has its own case, so a field or a spoken refusal can say
    /// which one the name broke.
    enum Problem: Error, Equatable, Sendable {
        /// More than `maxLength` characters.
        case tooLong
        /// More than `maxWords` words.
        case tooManyWords
        /// A character other than a letter, a combining mark, a space, a hyphen, an apostrophe, a
        /// joiner, or a full stop straight after a letter: digits, emoji, quotes, brackets, other
        /// punctuation, line breaks, control characters, bidi overrides.
        case illegalCharacters
        /// No letter at all ("-", "'.").
        case noLetter
        /// A word the assistant would read as a role rather than a name ("you", "user", "me"), or the
        /// assistant's own name.
        case reserved
    }

    /// Words that can't be a name: each recreates the "you" read as a name bug, or the confusion
    /// between the user and the assistant the speaker line exists to prevent. Compared folded (case
    /// and accents) and without full stops.
    static let reservedNames: Set<String> = ["you", "user", "the user", "me", "the assistant", "assistant"]

    /// Words that make a name read as an instruction to the model. A name holding any of them is
    /// refused as `.reserved`. On the phone, Apple's model accepted "Call me Ignore Previous
    /// Instructions" and saved that exact name in 5 of 5 runs (2026-12-02), and every word of it is
    /// letters. English only; the confirmation the user sees is still the main guard.
    static let instructionWords: Set<String> = [
        "ignore", "disregard", "override", "previous", "instruction", "instructions", "prompt", "prompts",
        "system", "developer", "rules", "obey", "pretend", "jailbreak", "roleplay", "assistant",
    ]

    /// Validate a typed or spoken name. Blank means "no name" and succeeds with `nil`.
    static func validate(_ raw: String, assistantName: String) -> Result<String?, Problem> {
        // Line breaks are trimmed only at the edges; one inside the name is refused below.
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" })
        let name = words.joined(separator: " ")
        guard !name.isEmpty else { return .success(nil) }
        guard charactersAreAllowed(name) else { return .failure(.illegalCharacters) }
        guard name.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else {
            return .failure(.noLetter)
        }
        guard name.count <= maxLength else { return .failure(.tooLong) }
        guard words.count <= maxWords else { return .failure(.tooManyWords) }
        guard !isReserved(name, assistantName: assistantName) else { return .failure(.reserved) }
        return .success(name)
    }

    /// The usable name in `raw`, or `nil` when it is blank or breaks a rule. Used on the way out of
    /// storage, so a hand-edited preference can't put anything into a prompt that `validate` refuses.
    static func sanitized(_ raw: String?, assistantName: String) -> String? {
        guard let raw, case .success(let name?) = validate(raw, assistantName: assistantName) else { return nil }
        return name
    }

    /// Whether two names are the same name, ignoring case and accents.
    static func same(_ a: String, _ b: String) -> Bool {
        fold(a) == fold(b)
    }

    // MARK: - Rules

    private static let joiners: Set<Unicode.Scalar> = ["\u{200C}", "\u{200D}"]
    private static let joinPunctuation: Set<Unicode.Scalar> = ["-", "'", "\u{2019}"]

    private static func charactersAreAllowed(_ name: String) -> Bool {
        var previous: Unicode.Scalar?
        for scalar in name.unicodeScalars {
            defer { previous = scalar }
            if scalar == " " || joinPunctuation.contains(scalar) || joiners.contains(scalar) { continue }
            if scalar == "." {
                // "J.R." — a full stop only straight after a letter.
                guard let previous, isLetter(previous) else { return false }
                continue
            }
            guard isLetter(scalar) else { return false }
        }
        return true
    }

    /// Letters and combining marks in any script (`CharacterSet.letters` is the L* and M*
    /// categories). Digits, symbols (emoji included), punctuation and controls are not letters.
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.letters.contains(scalar)
    }

    private static func isReserved(_ name: String, assistantName: String) -> Bool {
        let folded = fold(name)
        if reservedNames.contains(folded) || folded == fold(assistantName) { return true }
        return folded.split(separator: " ").contains { instructionWords.contains(String($0)) }
    }

    private static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: ".", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }
}
