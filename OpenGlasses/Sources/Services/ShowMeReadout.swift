import Foundation

/// Whether a "show me" is a meter's reading said aloud rather than a request to see something. Pure.
///
/// Build 799: the technician said "the voltage shows me 125 V" and speech recognition wrote "the
/// voltage show me 125 V". The turn classifier took "show me" as a page request and opened the
/// search's best guess (an unrelated vent-length table), and the camera detector took it as a
/// request to look and sent a glasses photo with the turn.
///
/// A readout has something before the phrase (the instrument or the quantity: "the meter", "the
/// voltage", "it") and a number straight after it, past at most one hedge ("about", "like"), with
/// or without a unit glued on ("125", "125v", "3.2"). A "show me" with nothing before it but the
/// asking ("can you show me 47", "show me 47") stays a request, as does one followed by a word
/// ("show me page 47", "show me the table").
///
/// A result can also have no number: "the measurement of the igniter resistance show me shows me
/// the open circuits" (build 802). Nothing after the phrase then tells it from a request, so the
/// whole turn has to be the result and nothing else (`isResultReadout`).
enum ShowMeReadout {

    /// The phrase as heard, in its forms ("shows me" when recognition gets it right).
    static let phrases: [[String]] = [["show", "me"], ["shows", "me"], ["showing", "me"], ["showed", "me"]]

    /// Words before the phrase that are only the asking, not an instrument or a quantity.
    private static let askingWords: Set<String> = [
        "can", "could", "would", "will", "you", "please", "just", "now", "ok", "okay", "so", "hey",
        "um", "uh", "er", "erm", "and", "then", "go", "ahead", "yeah", "right",
    ]

    /// Hedges a technician puts between the phrase and the number.
    private static let hedges: Set<String> = [
        "about", "around", "like", "roughly", "approximately", "nearly", "almost", "only", "just",
        "over", "under", "maybe", "exactly", "a", "minus", "negative",
    ]

    /// Whether `text` says a reading with "show me" in it.
    static func isReadout(_ text: String) -> Bool {
        let words = ManualTurnClassifier.words(text)
        return isNumberReadout(words: words) || isResultReadout(text, words: words)
    }

    /// A number straight after the phrase, on `ManualTurnClassifier.words`.
    private static func isNumberReadout(words: [String]) -> Bool {
        for start in words.indices {
            guard let phrase = phrases.first(where: { matches($0, in: words, at: start) }) else { continue }
            let before = words[..<start]
            guard before.contains(where: { !askingWords.contains($0) }) else { continue }
            var next = start + phrase.count
            if next < words.count, hedges.contains(words[next]) { next += 1 }
            if next < words.count, isNumberWithUnit(words[next]) { return true }
        }
        return false
    }

    // MARK: - A result with no number

    /// Whether the whole turn is a measurement, the phrase, and a known result: openers, a subject
    /// (`isMeasurementSubject`), the phrase (once, or repeated straight after itself), softeners,
    /// and one of `results` as the last words. Any other word before or after it ("…diagram", "…in the
    /// manual", "…so what next"), a question mark, or a pause between the subject and the phrase
    /// leaves the turn a request.
    ///
    /// Only for a turn with "show me" itself in that phrase. "The meter shows me an open circuit",
    /// heard right, is no request to either detector, and it stays a statement so that what was
    /// found still counts towards the job's later searches (`JobSearchContext`).
    private static func isResultReadout(_ text: String, words: [String]) -> Bool {
        guard !text.contains("?"),
              let start = words.indices.first(where: { phrase(in: words, at: $0) != nil }) else { return false }
        var end = start
        var heard: [String] = []
        while let next = phrase(in: words, at: end) {
            heard.append(next[0])
            end += next.count
        }
        guard heard.contains("show") else { return false }
        // "Shows me" beside it cannot be an instruction, so any measurement before it is its
        // subject. "Show me" alone can be, so there the subject also needs its "the" or "my":
        // "igniter resistance show me open circuits" may be a topic, then a request.
        let subject = Array(words[..<start].drop(while: openers.contains))
        guard isMeasurementSubject(subject, needsDeterminer: heard.allSatisfy { $0 == "show" }),
              !hasPauseBeforePhrase(text) else { return false }
        return results.contains(Array(words[end...].drop(while: softeners.contains)))
    }

    /// "The meter", "my resistance reading", "the measurement of the igniter resistance": a name
    /// ending in a measurement, meter or test, then nothing or what was measured ("of …", "across
    /// …"), with no word or number that makes it an instruction, a clause of its own or a page.
    private static func isMeasurementSubject(_ words: [String], needsDeterminer: Bool) -> Bool {
        var named = words[...]
        if let first = named.first, determiners.contains(first) {
            named = named.dropFirst()
        } else if needsDeterminer {
            return false
        }
        guard named.count <= maximumSubjectWords,
              !named.contains(where: { notInSubject.contains($0) || $0.contains(where: \.isNumber) }) else { return false }
        let core = named.prefix { !subjectLinks.contains($0) }
        let complement = named.dropFirst(core.count + 1).drop(while: determiners.contains)
        guard let head = core.last, measurementNouns.contains(head), !core.contains(where: determiners.contains),
              core.count == named.count || complement.contains(where: { !subjectLinks.contains($0) }) else { return false }
        return true
    }

    /// Whether punctuation parts the subject from the phrase ("the resistance test, show me …"),
    /// which makes it a topic and then a request. A comma after an opener ("OK, the meter …") is
    /// no such pause.
    private static func hasPauseBeforePhrase(_ text: String) -> Bool {
        guard let phrase = text.range(of: #"\bshow(?:s|ing|ed)?\s+me\b"#,
                                      options: [.regularExpression, .caseInsensitive]) else { return true }
        return text[..<phrase.lowerBound].split(whereSeparator: \.isWhitespace)
            .drop { ManualTurnClassifier.words(String($0)).allSatisfy(openers.contains) }
            .contains { $0.contains(where: ",.;:!\u{2026}\u{2013}\u{2014}".contains) || $0 == "-" }
    }

    /// The results a meter or a test gives in words. Each is a condition and never the name of a
    /// page or a part, and each has to end the turn: "open circuit diagram" and "short version"
    /// match nothing here.
    private static let results: Set<[String]> = [
        ["open"], ["open", "circuit"], ["open", "circuits"], ["open", "line"], ["ol"], ["o", "l"],
        ["short"], ["shorted"], ["short", "circuit"], ["short", "circuits"],
        ["short", "to", "ground"], ["shorted", "to", "ground"],
        ["continuity"], ["no", "continuity"], ["no", "voltage"],
        ["infinite"], ["infinity"], ["infinite", "resistance"],
    ]

    /// What may stand between the phrase and the result.
    private static let softeners: Set<String> = [
        "the", "a", "an", "like", "just", "only", "still", "basically", "definitely", "complete", "dead",
    ]

    /// What may stand before the subject. Unlike `askingWords`, none of them asks for anything or
    /// turns to something new ("now the resistance, show me …").
    private static let openers: Set<String> = [
        "ok", "okay", "so", "well", "um", "uh", "er", "erm", "yeah", "and", "but",
    ]

    private static let determiners: Set<String> = ["the", "my", "our", "this", "that"]

    private static let measurementNouns: Set<String> = [
        "measurement", "measurements", "reading", "readings", "result", "results", "test", "tests",
        "tester", "check", "meter", "multimeter", "ohmmeter", "voltmeter", "ammeter", "clamp",
        "resistance", "continuity", "ohms", "voltage", "current", "amperage",
    ]

    /// What ties a measurement to the thing measured. The others ("for", "with",
    /// "from", "in") are as likely to make a topic: "the test from earlier, show me …".
    private static let subjectLinks: Set<String> = ["of", "on", "at", "across", "between"]

    private static let maximumSubjectWords = 8

    /// Words that make what comes before the phrase something other than the thing measured.
    private static let notInSubject: Set<String> = [
        // Asking, and whoever asks.
        "can", "could", "would", "will", "should", "please", "you", "your", "i", "im", "id", "ill", "ive",
        "we", "weve", "us", "me", "let", "lets", "give", "tell", "help", "want", "wants", "need", "needs",
        "what", "whats", "where", "wheres", "when", "why", "how", "which", "who", "if", "whether",
        // Looking.
        "show", "shows", "see", "look", "looking", "find", "get", "go", "pull", "bring", "put", "display",
        // A clause of its own, or the start of another.
        "is", "isnt", "are", "was", "were", "be", "been", "has", "had", "have", "do", "does", "did", "done",
        "read", "reads", "say", "says", "said", "gives", "gave", "got", "goes", "went", "came", "comes",
        "means", "seems", "looks", "stays", "keeps", "fails", "failed", "passed", "finished", "measures",
        "measured", "tested", "checked", "works", "worked", "and", "or", "but", "so", "then", "now", "just",
        "because", "while", "after", "before", "once", "for", "with", "without", "using", "about", "during",
        "not", "no",
        // A result already given.
        "open", "opened", "closed", "short", "shorted", "ol", "infinite", "infinity", "good", "bad",
        // A page or a picture.
        "page", "pages", "manual", "manuals", "book", "diagram", "diagrams", "drawing", "drawings", "table",
        "tables", "chart", "charts", "figure", "figures", "schematic", "schematics", "source", "document",
        "section", "procedure", "step", "steps", "instructions", "example", "video", "photo", "photos",
        "picture", "pictures", "image", "camera", "screen", "phone", "glasses", "lens", "report", "notes",
    ]

    private static func phrase(in words: [String], at start: Int) -> [String]? {
        phrases.first { matches($0, in: words, at: start) }
    }

    private static func matches(_ phrase: [String], in words: [String], at start: Int) -> Bool {
        guard start + phrase.count <= words.count else { return false }
        return Array(words[start..<(start + phrase.count)]) == phrase
    }

    /// "125", "3.2", "1,200", or one with a short unit glued on: "125v", "3.2a", "40psi".
    static func isNumberWithUnit(_ word: String) -> Bool {
        word.range(of: #"^\d+(?:[.,]\d+)*[a-zµΩω°%]{0,4}$"#, options: .regularExpression) != nil
    }
}
