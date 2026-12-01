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
/// The number may be in words: "the meter show me one hundred twenty five volts". A number word is
/// also how many of something ("show me two diagrams"), or which one ("show me one"), so it has to
/// have a unit or a measurement before it, and end there (`isSpokenReading`).
///
/// A request can follow the reading: "the meter show me 125 volts show me the wiring diagram"
/// (build 802). It counts only where its words could not be more of the reading
/// (`requestAfterReading`), and so does a bare "show me 47" (`asksForNumber`). Anything less clear
/// stays a reading.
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

    /// Whether `text` says a reading with "show me" in it, and asks for nothing after it.
    static func isReadout(_ text: String) -> Bool {
        let words = ManualTurnClassifier.words(text)
        if numberReadoutEnd(text, words: words) != nil { return requestAfterReading(in: text) == nil }
        return isResultReadout(text, words: words)
    }

    /// Just past the turn's last reading, a number straight after the phrase, on
    /// `ManualTurnClassifier.words`. Nil with none.
    private static func numberReadoutEnd(_ text: String, words: [String]) -> Int? {
        var end: Int?
        for start in words.indices {
            guard let phrase = phrase(in: words, at: start) else { continue }
            let before = words[..<start]
            guard before.contains(where: { !askingWords.contains($0) }) else { continue }
            var next = start + phrase.count
            if next < words.count, hedges.contains(words[next]) { next += 1 }
            let length = numberLength(words[next...])
            guard length > 0, isNumberWithUnit(words[next])
                    || isSpokenReading(text, words: words, phrase: phrase, at: start, value: next..<(next + length))
            else { continue }
            if !asksForNumber(text, words: words, phraseAt: start) { end = next + length }
        }
        return end
    }

    // MARK: - A number in words

    /// How many of the words `words` opens with are one number: 1 for "125" or "3.2a", 4 for "one
    /// hundred twenty five", 0 for none.
    private static func numberLength(_ words: ArraySlice<String>) -> Int {
        guard let first = words.first else { return 0 }
        return isNumberWithUnit(first) ? 1 : SpokenNumber.wordCount(opening: words)
    }

    /// Whether a number said in words after `phrase` is a reading. What shows it, the clause just
    /// before the phrase, is never a page, and either:
    /// - the number has a unit, and what shows it is a measurement, "it" or a named thing ("the
    ///   capacitor show me forty five microfarads"); or
    /// - it has none, ends there, and what shows it is "it" or nothing but a measurement ("the
    ///   voltage show me one twenty five"), with no pause between them and more than "one" said.
    ///
    /// "It shows me" and "it showed me", heard right, are never a request, so anything may show it.
    private static func isSpokenReading(_ text: String, words: [String], phrase: [String], at start: Int,
                                        value: Range<Int>) -> Bool {
        let before = words[..<start]
        let clause = before[(before.lastIndex(where: clauseJoiners.contains).map { $0 + 1 } ?? 0)...]
        let subject = Array(clause.drop(while: askingWords.union(openers).contains))
        guard !subject.contains(where: pageWords.contains) else { return false }
        let mayAsk = phrase == ["show", "me"]
        let isIt = subject == ["it"]

        if value.upperBound < words.count, isSpokenUnit(words[value.upperBound]) {
            return endsValue(words, unitAt: value.upperBound)
                && (!mayAsk || isIt || subject.contains(where: measurementNouns.contains)
                    || subject.first.map(determiners.contains) == true)
        }
        guard Array(words[value]) != ["one"], endsValue(words, at: value.upperBound) else { return false }
        return !mayAsk || isIt && !hasPause(in: text, before: start)
            || isMeasurementSubject(subject, needsDeterminer: true) && !hasPause(in: text, before: start)
    }

    /// Where `words` gives a value in words with its unit, outside a "show me": "it's forty seven
    /// ohms". The range is the number's. Nil for "replace the twenty amp breaker".
    static func spokenMeasurement(in words: [String]) -> Range<Int>? {
        var start = 0
        while start < words.count {
            let length = SpokenNumber.wordCount(opening: words[start...])
            let end = start + length
            if length > 0, end < words.count, isSpokenUnit(words[end]), endsValue(words, unitAt: end) {
                return start..<end
            }
            start += max(length, 1)
        }
        return nil
    }

    /// A unit a reading is said in. "In" and "a" are words first, and a time is as likely a wait
    /// ("give me one second").
    private static func isSpokenUnit(_ word: String) -> Bool {
        if ["degree", "degrees", "microns", "kilohms", "megohms"].contains(word) { return true }
        guard word.count > 1, word != "in", let unit = ManualReadingCheck.canonicalUnit(word) else { return false }
        return !["s", "min", "h"].contains(unit)
    }

    /// Whether the value ends with the unit there. A plural does ("volts"); "amp" may go on to a
    /// part's name ("twenty amp breaker").
    private static func endsValue(_ words: [String], unitAt index: Int) -> Bool {
        let singular = ["degree", "volt", "millivolt", "amp", "ampere", "milliamp", "microamp", "ohm",
                        "microfarad", "watt", "inch", "pound"]
        return !singular.contains(words[index]) || endsValue(words, at: index + 1)
    }

    /// Whether what comes next can't be a thing the number counts ("diagrams").
    private static func endsValue(_ words: [String], at index: Int) -> Bool {
        index >= words.count || afterValue.contains(words[index])
            || ManualTurnClassifier.requestOpening(words[index...]) != nil
    }

    /// Whether a pause comes straight before word `index`.
    private static func hasPause(in text: String, before index: Int) -> Bool {
        var count = 0
        var paused = false
        for piece in text.split(whereSeparator: \.isWhitespace) {
            if count == index { return paused }
            count += ManualTurnClassifier.words(String(piece)).count
            paused = endsInPause(piece)
        }
        return false
    }

    private static let clauseJoiners: Set<String> = ["and", "but", "so", "then", "now", "because", "or"]

    /// What may follow a value, besides a request: where or when it was taken, or the start of
    /// something else said.
    private static let afterValue: Set<String> = [
        "on", "at", "across", "between", "and", "but", "so", "or", "then", "now", "because", "when", "which",
        "after", "before", "while", "again", "here", "there", "too", "ac", "dc", "i", "it", "the", "that",
        "this", "is", "was", "we", "not", "can", "could", "would", "what", "whats", "where", "how", "why",
    ]

    // MARK: - A request in the same turn

    /// The request that follows a turn's last reading, as it was said, or nil. The camera and the
    /// page go by these words alone, never the reading's.
    ///
    /// It opens the way the classifier's own requests do ("show me", "pull up", "open"), and:
    /// - names a page, table or drawing as the thing to show (`namesPage`). "Show me" may then come
    ///   anywhere, since no meter shows a page. "Pull up" and "open" can be part of the work ("when
    ///   I pull up the…"), so they have to start a clause (`startsClause`); or
    /// - is "show me where", "how", "what" or "which", starting a clause; or
    /// - is asked outright ("can you", "please"), whatever it names.
    ///
    /// Only words after the last reading count. A request said before one has no clear end: "show
    /// me the wiring diagram the meter show me 125".
    static func requestAfterReading(in text: String) -> String? {
        let words = ManualTurnClassifier.words(text)
        guard !ManualTurnClassifier.isBookkeepingOrCorrection(text, words: words) else { return nil }
        let end = numberReadoutEnd(text, words: words)
        var clause = end ?? 0
        var start = 0
        for piece in text.split(whereSeparator: \.isWhitespace) {
            let count = ManualTurnClassifier.words(String(piece)).count
            if let end, start >= end, count > 0,
               opensRequest(words[start...], after: words[end..<start], clause: words[clause..<start]) {
                return String(text[piece.startIndex...])
            }
            if asksForNumber(text, words: words, phraseAt: start), isFinishedReading(words[..<start]) {
                return String(text[piece.startIndex...])
            }
            start += count
            if let end, start >= end, endsInPause(piece) { clause = start }
        }
        return nil
    }

    private static func opensRequest(_ words: ArraySlice<String>, after said: ArraySlice<String>,
                                     clause: ArraySlice<String>) -> Bool {
        guard let opening = ManualTurnClassifier.requestOpening(words),
              ManualTurnClassifier.isShowMe(Array(words)) else { return false }
        let object = words.dropFirst(opening.words)
        if opening.isPhrase, isAskedOutright(said), !object.isEmpty { return true }
        let isShowMe = words.starts(with: ["show", "me"])
        if namesPage(object) { return isShowMe || startsClause(clause) }
        return isShowMe && startsClause(clause) && object.first.map(askedAfterShowMe.contains) == true
    }

    /// Whether a "show me 47" asks for page or item 47. It does when it is asked outright ("can you
    /// show me 47"). Otherwise the number is whole, with no hedge or unit, and ends the turn, and all
    /// that comes before is a reading already given ("the meter reads 125") or a page asked for ("I
    /// need the resistance table"), neither of which can be what shows it.
    private static func asksForNumber(_ text: String, words: [String], phraseAt start: Int) -> Bool {
        guard matches(["show", "me"], in: words, at: start), start + 2 < words.count,
              !ManualTurnClassifier.isBookkeepingOrCorrection(text, words: words) else { return false }
        let before = words[..<start], rest = words[(start + 2)...]
        let length = numberLength(rest), number = rest.prefix(length)
        guard length > 0, number.first != "a" else { return false }
        if isAskedOutright(before) { return true }
        let isWhole = number.allSatisfy { $0.contains(where: \.isNumber) }
            ? number.allSatisfy { CodeTokenizer.isNumber($0) && !CodeTokenizer.isDecimal($0) }
            : !number.contains("point")
        guard isWhole, rest.dropFirst(length).allSatisfy({ $0 == "please" }) else { return false }
        // "Reads 125 and show me 120" may be a second reading, so nothing may join the two.
        let joined = before.last.map(askingWords.contains) == true
        return !joined && isFinishedReading(before) || isRequestForPage(before)
    }

    /// Whether `words` end by asking the assistant for what comes next: "can you", "please".
    private static func isAskedOutright(_ words: ArraySlice<String>) -> Bool {
        let asking = Array(words.reversed().prefix(while: askingWords.contains).reversed())
        return asking.contains("please")
            || zip(asking, asking.dropFirst()).contains { ["can", "could", "would", "will"].contains($0) && $1 == "you" }
    }

    /// Whether nothing before a request makes it part of something else ("when I", "with the door"):
    /// only the reading's unit, where it was taken and the asking.
    private static func startsClause(_ before: ArraySlice<String>) -> Bool {
        !before.contains { notInSubject.contains($0) && !askingWords.contains($0) }
    }

    /// Whether what `object` names first is a page, a table or a drawing: "the resistance table", not
    /// "the same as the table", "no voltage on the wiring", "the chart says 120" or "a figure of
    /// 120". Bare "wiring" is also a thing that is measured, so it has to be the last word of the name.
    private static func namesPage(_ object: ArraySlice<String>) -> Bool {
        let object = object.drop(while: askingWords.contains)
        let name = object.prefix(1) + object.dropFirst().prefix { word in
            !nameEnds.contains(word) && !determiners.contains(word) && !askingWords.contains(word) && !clauseVerbs.contains(word)
        }
        guard let page = name.firstIndex(where: pageWords.contains) ?? (name.last == "wiring" ? name.indices.last : nil)
        else { return false }
        guard let next = object[(page + 1)...].first(where: { !pageWords.contains($0) }) else { return true }
        return !clauseVerbs.contains(next) && !(object[page] == "figure" && next == "of")
    }

    /// Whether `words` are all of an instrument's reading, given without "show me": "the meter
    /// reads 125 volts".
    private static func isFinishedReading(_ words: ArraySlice<String>) -> Bool {
        var said = trimmingAsking(words)
        if let unit = said.last, unit == "degrees" || ManualReadingCheck.canonicalUnit(unit) != nil { said.removeLast() }
        guard let length = (1..<(min(said.count, 10) + 1)).last(where: { numberLength(said.suffix($0)) == $0 })
        else { return false }
        said.removeLast(length)
        if let hedge = said.last, hedges.contains(hedge) { said.removeLast() }
        guard let verb = said.popLast(), ["reads", "says", "is"].contains(verb) else { return false }
        return isMeasurementSubject(Array(said.drop(while: openers.contains)), needsDeterminer: false)
    }

    /// Whether `words` are all a request for a page: "I need the resistance table", "pull up the
    /// chart". Not "let me see the chart", which may be a pause and then what shows the number.
    private static func isRequestForPage(_ words: ArraySlice<String>) -> Bool {
        let said = trimmingAsking(words)
        var object = said.dropFirst(2)
        if !said.starts(with: ["i", "need"]), !said.starts(with: ["i", "want"]) {
            guard let opening = ManualTurnClassifier.requestOpening(said) else { return false }
            object = said.dropFirst(opening.words)
            if said.prefix(opening.words).last == "see" { return false }
        }
        return object.last.map(pageWords.contains) == true && namesPage(object)
    }

    private static func trimmingAsking(_ words: ArraySlice<String>) -> ArraySlice<String> {
        var words = words.drop(while: askingWords.contains)
        while let last = words.last, askingWords.contains(last) { words.removeLast() }
        return words
    }

    private static func endsInPause(_ piece: Substring) -> Bool {
        piece.last.map(",.;:!?\u{2026}\u{2013}\u{2014}".contains) == true || piece == "-"
    }

    private static let askedAfterShowMe: Set<String> = ["where", "how", "what", "which"]

    /// What ends the name of the thing asked for, besides a verb or the start of another name.
    private static let nameEnds = subjectLinks.union([
        "in", "to", "from", "for", "with", "than", "as", "if", "through", "by", "a", "an",
    ]).union(askedAfterShowMe)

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
    private static let notInSubject = clauseVerbs.union(pageWords).union([
        // Asking, and whoever asks.
        "can", "could", "would", "will", "should", "please", "you", "your", "i", "im", "id", "ill", "ive",
        "we", "weve", "us", "me", "let", "lets", "give", "tell", "help", "want", "wants", "need", "needs",
        "what", "whats", "where", "wheres", "when", "why", "how", "which", "who", "if", "whether",
        // Looking.
        "show", "shows", "see", "look", "looking", "find", "get", "go", "pull", "bring", "put", "display",
        // The start of another clause.
        "and", "or", "but", "so", "then", "now", "just",
        "because", "while", "after", "before", "once", "for", "with", "without", "using", "about", "during",
        "not", "no",
        // A result already given.
        "open", "opened", "closed", "short", "shorted", "ol", "infinite", "infinity", "good", "bad",
        // Something else to see, where it is seen, and what a job keeps.
        "source", "step", "steps", "example", "video", "photo", "photos", "picture", "pictures", "image",
        "camera", "screen", "phone", "glasses", "lens", "report", "notes",
    ])

    /// The verb of a clause of its own.
    private static let clauseVerbs: Set<String> = [
        "is", "isnt", "are", "was", "were", "be", "been", "has", "had", "have", "do", "does", "did", "done",
        "read", "reads", "say", "says", "said", "gives", "gave", "got", "goes", "went", "came", "comes",
        "means", "seems", "looks", "stays", "keeps", "fails", "failed", "passed", "finished", "measures",
        "measured", "tested", "checked", "works", "worked",
    ]

    /// A page, or what is printed on one. No meter or control board shows any of these, as one can
    /// show a step or a picture.
    private static let pageWords: Set<String> = [
        "page", "pages", "manual", "manuals", "book", "diagram", "diagrams", "drawing", "drawings", "table",
        "tables", "chart", "charts", "figure", "figures", "schematic", "schematics", "document", "section",
        "procedure", "instructions",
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
