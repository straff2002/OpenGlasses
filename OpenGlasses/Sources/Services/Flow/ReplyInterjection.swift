import Foundation

/// What a few words said over a reply mean, when they may not be a turn of their own.
///
/// People say "yeah" and "okay, got it" to somebody who is talking and expect them to carry on. Two
/// words used to end the reply (`BargeInPolicy`), whatever the words were. So what was heard is read
/// here first: a nod leaves the voice going, "hold on" pauses it, and "go on" picks it up again where
/// it stopped. Anything else is the wearer's turn, as before.
///
/// Only as everything that was said: "hold on, which one was that?" is a question, and "okay, got it,
/// what about Tuesday?" is another. The words are each language's own (`CommandPhrases.Group.replyNod`,
/// `replyWait`, `replyGoOn`), with English beside them. Pure.
enum ReplyInterjection: Equatable {
    /// "Yeah", "okay, got it". The reply goes on.
    case nod
    /// "Go on", "carry on, sorry". The reply goes on from where it stopped.
    case goOn
    /// "Hold on", "no, wait". The reply waits.
    case wait
    /// The start of one of those and no more: "give me a", "go". Heard on, it is one of them or a turn.
    case unfinished
    /// Something to answer.
    case turn

    /// How long a reply waits for the wearer before it is given up.
    static let longestWait: TimeInterval = 30
    /// How long after "go on" the voice waits for more words before it does.
    static let goOnSettle: TimeInterval = 0.7

    /// The reply as the words arrive.
    struct Moment: Equatable {
        /// The reply is waiting after a "hold on".
        var isHeld = false
        /// The reply is asking something at this moment, so "yes" answers it.
        var isAsking = false
    }

    static func reading(_ text: String, language identifier: String, moment: Moment,
                        in table: CommandPhrases = .shipped) -> ReplyInterjection {
        // "Right?" and "okay?" are questions. A recogniser that writes the mark has heard the tone.
        guard !text.contains(where: { SpeechContinuationPolicy.questionMarks.contains($0) }) else { return .turn }
        let languages = CommandPhrases.languageCode(identifier) == "en" ? ["en"] : [identifier, "en"]
        let readings = languages.map { reading(text, in: $0, table: table) }
        let best = [.goOn, .wait, .nod, .unfinished].first { readings.contains($0) } ?? .turn
        // "Shall I go on?" "Yes." / "Go on." Both are answers, and the model is waiting for one.
        if moment.isAsking, best == .nod || best == .goOn { return .turn }
        return best
    }

    private static func reading(_ text: String, in language: String, table: CommandPhrases) -> ReplyInterjection {
        guard let nod = table.own(.replyNod, language: language),
              let wait = table.own(.replyWait, language: language),
              let goOn = table.own(.replyGoOn, language: language) else { return .turn }
        let unspaced = nod.isUnspaced
        let said = PhraseMatcher.units(text, unspaced: unspaced)
        guard !said.isEmpty else { return .turn }
        let nods = nod.set.phrases + nod.set.around
        let waits = wait.set.phrases + wait.set.around + nods
        let goOns = goOn.set.phrases + goOn.set.around + nods

        func holds(_ phrases: [String]) -> Bool {
            phrases.contains { !PhraseMatcher.ranges(of: $0, in: said, unspaced: unspaced).isEmpty }
        }
        if holds(goOn.set.phrases), PhraseMatcher.consists(said, of: goOns, unspaced: unspaced) { return .goOn }
        if holds(wait.set.phrases), PhraseMatcher.consists(said, of: waits, unspaced: unspaced) { return .wait }
        if holds(nod.set.phrases), PhraseMatcher.consists(said, of: nods, unspaced: unspaced) { return .nod }
        if PhraseMatcher.mayBecome(said, of: waits, unspaced: unspaced)
            || PhraseMatcher.mayBecome(said, of: goOns, unspaced: unspaced) { return .unfinished }
        return .turn
    }
}

/// How much of a reply came out of the speaker before it was cut off.
struct ReplyHeard: Equatable {
    /// The words heard, to the last whole one.
    let heard: String
    /// The words not heard, as far as they were written.
    let rest: String

    /// A reply that was `fraction` of the way through one text. The engines report a time or a
    /// place in the spoken form, not in these words, so it is right to within a word or two.
    init(_ text: String, fraction: Double) {
        self.init(before: "", playing: text, fraction: fraction, after: "")
    }

    /// A reply said in parts: the ones heard whole, the one playing, and the ones still to come.
    init(before: String, playing: String, fraction: Double, after: String) {
        let characters = Array(playing)
        var cut = Int((Double(characters.count) * min(max(fraction, 0), 1)).rounded(.down))
        if cut < characters.count, !characters[cut].isWhitespace {
            // Back to the last whole word. Where no space is near, the script has none.
            let start = max(0, cut - 24)
            if let space = characters[start..<cut].lastIndex(where: \.isWhitespace) {
                cut = space
            } else if start == 0, characters.contains(where: \.isWhitespace) {
                cut = 0
            }
        }
        func joined(_ parts: [String]) -> String {
            parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        heard = joined([before, String(characters[..<cut])])
        rest = joined([String(characters[cut...]), after])
    }

    /// Everything known of the reply.
    var whole: String { [heard, rest].filter { !$0.isEmpty }.joined(separator: " ") }

    /// Whether the question a reply ends on is being asked now, rather than some way off.
    var isAsking: Bool {
        guard SpeechContinuationPolicy.isQuestionShaped(whole) else { return false }
        var sentences = 0
        rest.enumerateSubstrings(in: rest.startIndex..., options: [.bySentences, .substringNotRequired]) { _, _, _, stop in
            sentences += 1
            stop = sentences > 1
        }
        return sentences <= 1
    }
}
