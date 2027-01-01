import Foundation

/// Default alternative spellings for a wake phrase nobody has hand-tuned.
///
/// `Config.defaultAlternativesForPhrase` has a canned list per shipped phrase and returned `[]`
/// for everything else. A custom phrase is exactly the case that needs the list: it is the one
/// the recogniser has never been checked against, and — now that `WakePhraseMatcher` gives short
/// phrases no fuzzy allowance — alternatives are the only cover a custom phrase has.
///
/// # What this will and will not guess
///
/// Only **structural** variants: the ways a recogniser re-shapes a phrase it heard correctly.
/// It writes `"hey"` as `"a"` or `"hi"`, it splits or joins a compound, it drops the greeting.
/// Those are safe because each one is still the wearer's own word.
///
/// It will not guess **phonetic** neighbours. Generating `"zoo"` for `"zulu"` would hand back the
/// false-triggering the matcher was tightened to stop, and it would do it invisibly, in a list the
/// wearer never typed. A phonetic alternative is a judgement about one person's voice and belongs
/// in the field they can see and edit.
enum WakePhraseAlternatives {

    /// Greetings a wake phrase can start with, and what a recogniser writes them as.
    private static let greetings = ["hey", "hi", "ok", "okay"]

    /// Substitutes offered for a leading `"hey"`. `"a"` is not a greeting — it is what the
    /// recogniser produces for an unstressed "hey", which is why two of the canned lists already
    /// carry it ("a computer", "a assistant").
    private static let greetingSubstitutes = ["hi", "a"]

    /// Structural alternatives for `phrase`, lowercased, deduplicated, and never containing the
    /// phrase itself.
    static func generated(for phrase: String) -> [String] {
        let normalized = normalize(phrase)
        guard !normalized.isEmpty else { return [] }
        let words = normalized.split(separator: " ").map(String.init)

        var out: [String] = []
        if let first = words.first, greetings.contains(first), words.count > 1 {
            // The greeting misheard. Not the greeting *dropped*: offering the bare remainder
            // would turn a two-word phrase into a one-word one, which is the shape that wakes on
            // ordinary speech — the thing a wearer chose a greeting to avoid.
            let rest = words.dropFirst().joined(separator: " ")
            out += greetingSubstitutes.map { "\($0) \(rest)" }
        } else {
            out.append("hey \(normalized)")
        }

        // Two words the recogniser runs together. Splitting a single token the other way needs a
        // dictionary to do without inventing words, so it is left alone.
        if words.count > 1 { out.append(words.joined()) }

        var seen = Set([normalized])
        return out.compactMap { candidate in
            let value = normalize(candidate)
            guard value.count >= minimumBareLength, seen.insert(value).inserted else { return nil }
            return value
        }
    }

    // MARK: - The app's own name

    /// What recognisers write for "Avenkin", said the ways people say it: "a VEN-kin", "AH-ven-kin",
    /// "AV-en-kin". Taken from what Apple's recogniser wrote for those in several voices, and from
    /// what the suggested alternatives used to catch by being matched loosely.
    ///
    /// Listened for whatever the saved alternatives are, so an edited list loses none of them, and
    /// matched exactly (`mayMatchLoosely`). Almost nothing here is something people say: "van ken"
    /// and "even king" are left out because "the van Ken drives" and "even King Charles" are, and
    /// "even kin" and "have kin" count only at the start of an utterance (`matchesAnywhere`). "venkin"
    /// and "ven kin" also cover "a venkin" and "ah ven kin".
    private static let nameAsHeard: [String] = {
        let joined = ["ahvenkin", "avvenkin", "avenken", "avemkin", "avonkin", "avankin", "avunkin",
                      "avinkin", "avamkin", "evankin", "evenkin", "evemkin", "evinkin", "ovenkin",
                      "havenkin", "venkin", "venken", "vemkin", "vankin", "vanken",
                      "vinkin", "vonkin", "vunkin", "wenkin"]
        let coined = ["aven", "avan", "avin", "avun", "avon", "avem", "ahven", "haven", "havan",
                      "havin", "havon", "ven"]
            .flatMap { first in ["kin", "ken", "keen", "king"].map { "\(first) \($0)" } }
        let words = ["van kin", "vin kin", "evan kin", "evin kin", "even kin", "have kin", "oven kin",
                     "heaven kin"]
        return joined + coined + words
    }()

    /// The spellings heard for a wake phrase that is the app's name, with or without a greeting.
    /// Empty for any other phrase.
    static func heardSpellings(for phrase: String) -> [String] {
        switch phrase.lowercased() {
        case "avenkin": return nameAsHeard
        case "hey avenkin":
            // Said "hey, a venkin", the "a" can be written as a word of its own.
            let split = nameAsHeard.filter { "vw".contains($0.prefix(1)) }
                .flatMap { name in ["a", "ah", "uh"].map { "\($0) \(name)" } }
            return (nameAsHeard + split).flatMap { ["hey \($0)", "hi \($0)"] }
        default: return []
        }
    }

    private static let heardSpellings = Set(["avenkin", "hey avenkin"].flatMap { heardSpellings(for: $0) })

    /// The suggested alternatives for the name that are written with a space.
    private static let spacedSuggestions: Set<String> = [
        "aven kin", "haven kin", "avon kin", "a ven kin",
        "hey aven kin", "hey haven kin", "hey avon kin", "hey a ven kin",
    ]

    /// Everyday words close enough to "aven", "haven" or "avon" to be taken for them, that people
    /// say before "kin": "we are kin", "they're not even kin".
    private static let wordsSaidBeforeKin: Set<String> = [
        "an", "are", "been", "even", "ever", "gave", "given", "have", "on", "our", "over", "own",
        "save", "saved", "seen", "seven", "taken", "than", "then", "upon", "when",
    ]

    /// Whether `phrase` is a spelling of the app's name that nobody says for any other reason, so it
    /// needs no start of an utterance to count.
    static func matchesAnywhere(_ phrase: String) -> Bool {
        guard spacedSuggestions.contains(phrase) || heardSpellings.contains(phrase) else { return false }
        let words = phrase.split(separator: " ")
        return !(words.count == 2 && words[1] == "kin" && wordsSaidBeforeKin.contains(String(words[0])))
    }

    /// Whether `words` may match `phrase` loosely. A suggestion for the name keeps
    /// its slack only while the last word is right: the space takes it over the length that earns a
    /// loose match, and "aven kin" is then two letters from "even in", "a ven kin" two from "a van
    /// in". With "kin" heard, the rest may still be misheard, but not as an everyday word. Any other
    /// phrase is unaffected.
    static func mayMatchLoosely(_ phrase: String, words: ArraySlice<String>) -> Bool {
        if spacedSuggestions.contains(phrase) {
            guard words.last == "kin", let before = words.dropLast().last else { return false }
            return !wordsSaidBeforeKin.contains(before)
        }
        return !heardSpellings.contains(phrase)
    }

    /// Whether `phrase` is one added here and not a suggestion. These are for a recogniser that
    /// writes Latin letters, so they are not spelled out in other scripts.
    static func isHeardSpelling(_ phrase: String) -> Bool { heardSpellings.contains(phrase) }

    /// Shortest alternative worth offering. Below this an alternative matches more sentences than
    /// it rescues, and the wearer did not ask for it.
    static let minimumBareLength = 4

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .joined(separator: " ")
    }
}
