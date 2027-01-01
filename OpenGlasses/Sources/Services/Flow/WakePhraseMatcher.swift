import Foundation

/// Does this transcript contain a wake phrase? Pure, so the answer can be tested against a corpus
/// of ordinary sentences instead of only against the phrases it is supposed to match.
///
/// # Why it moved out of `WakeWordService`
///
/// The matcher there did substring containment plus Levenshtein with a two-edit allowance for any
/// phrase of ten characters or fewer. Both halves are fine for `"hey claude"` and fall apart for a
/// short phrase, which is exactly what a field tester asked for — the single word `"zulu"`:
///
/// - Substring containment fires *inside longer words*: `"the zoo"` is not a match but a phrase
///   like `"rule"` matches `"ruler"`, and a compound like `"openglasses"` matches nothing else
///   only by luck of being long.
/// - Two edits on a four-letter word matches a large slice of ordinary English. `"zulu"` is two
///   edits from `"zoo"`, `"blue"`, `"rule"` and `"you'll"`, and a wearer who picks it would find
///   the assistant waking up through half their sentences.
///
/// So: whole-token matching, and a fuzzy allowance that scales with the phrase and switches off
/// entirely for short ones. A short wake phrase has no room for misrecognition slack; the honest
/// way to cover how a recogniser mangles it is the alternatives list, which is exact and which the
/// wearer can see and edit.
///
/// # Units
///
/// Length and edit distance are measured in canonically decomposed scalars (`fuzzyUnits`), not in
/// characters. For Latin text the two are the same. For Hangul they are not: a syllable block is
/// one character but two or three letters (jamo), so measured in characters a three-syllable name
/// is "short" and gets no allowance, and the one-vowel mishearing a Korean recogniser makes of it
/// ("에벤킨" for "아벤킨") would be a whole-character edit. Decomposed, that name is eight letters
/// with a two-edit allowance — the same footing as "hey claude" — and the vowel is one edit.
///
/// # Scripts without word spacing
///
/// Whole-token matching needs tokens. A Japanese or Chinese recogniser writes a sentence as one
/// run — "アベンキン今日の天気は" — and there is no word boundary for the matcher to respect, so
/// for a phrase and a token that are both written without Latin letters the phrase is looked for
/// *inside* the token (`embeddedMatch`), exactly or within the usual allowance. That is the
/// substring containment this type refuses for Latin ("rule" in "ruler"), and the reason it is
/// safe here is the reason it is unsafe there: in a spaced script a token *is* a word, and a
/// phrase inside a word is a different word; in an unspaced script a token is a sentence, and a
/// phrase inside it is the phrase.
enum WakePhraseMatcher {

    /// A phrase to listen for, and the primary phrase to report when it matches. Alternatives
    /// report their primary so callers route to the right persona.
    struct Candidate: Equatable {
        let phrase: String
        let primary: String
        /// Plan LT §5: matches only where an utterance starts (`WakeAlternativePosition`) — an
        /// alternative made of ordinary words. Everything else matches anywhere.
        let startOnly: Bool

        init(phrase: String, primary: String? = nil, startOnly: Bool = false) {
            self.phrase = phrase
            self.primary = primary ?? phrase
            self.startOnly = startOnly
        }
    }

    /// A match, with how it was made (for the support log).
    struct Match: Equatable {
        enum Kind: Equatable { case exact, fuzzy, embedded }
        let primary: String
        let kind: Kind
        let distance: Int
    }

    /// A match and where it sits, for a caller that needs the words straight after it (Plan ON).
    struct LocatedMatch: Equatable {
        let match: Match
        /// The tokens the phrase covers. An embedded match covers the one token it is inside.
        let range: Range<Int>
        /// What the last covered token still holds after the phrase: "醒醒" in "阿文金醒醒". Empty
        /// for a whole-token match.
        let tail: String
    }

    /// Shortest phrase that may be fuzzy-matched at all, in letters.
    ///
    /// Below this the edit-distance neighbourhood of a phrase is full of ordinary words, and no
    /// threshold above zero is safe. Eight is low enough that every phrase the app ships as a
    /// default (`"hey claude"` is the shortest, at ten) keeps the allowance it has always had, and
    /// high enough to exclude a bare single word, which is the case that goes wrong.
    static let shortestFuzzyPhrase = 8

    /// How many character edits a window may differ from a phrase by, given the phrase's length.
    ///
    /// Zero under `shortestFuzzyPhrase`. Two through the length of the default phrases, which is
    /// what they were matched with before this existed (`"hey claude"` ← `"hey cloud"`, two
    /// edits). Three for the long compounds, where two edits cannot bridge a recogniser that
    /// splits the word.
    static func fuzzyThreshold(forPhraseLength length: Int) -> Int {
        switch length {
        case ..<shortestFuzzyPhrase: return 0
        case shortestFuzzyPhrase...11: return 2
        default: return 3
        }
    }

    /// The primary phrase matched by `transcript`, or nil.
    ///
    /// Exact whole-token matches across every candidate first, so an alternative never loses to a
    /// fuzzy match on a different persona's phrase. A `startOnly` candidate matches only where an
    /// utterance starts — the first token, after a pause in `segments`, or after one of `openers`
    /// at either (`WakeAlternativePosition`).
    static func match(transcript: String, candidates: [Candidate],
                      segments: [WakeAlternativePosition.Segment] = [],
                      openers: Set<String> = WakeAlternativePosition.openers(forLanguage: nil)) -> String? {
        let tokens = PhraseMatcher.tokenize(transcript)
        let starts = WakeAlternativePosition.allowedStarts(
            tokens: tokens,
            utteranceStarts: WakeAlternativePosition.utteranceStarts(tokenCount: tokens.count,
                                                                     segments: segments),
            openers: openers)
        return detailedMatch(tokens: tokens, candidates: candidates, allowedStarts: starts)?.primary
    }

    /// The matching itself, on tokens already split, with the token indices a `startOnly`
    /// candidate may begin at.
    static func detailedMatch(tokens: [String], candidates: [Candidate],
                              allowedStarts: Set<Int>) -> Match? {
        guard !tokens.isEmpty else { return nil }
        for candidate in candidates where !candidate.phrase.isEmpty {
            let ranges = PhraseMatcher.ranges(of: candidate.phrase, in: tokens)
            let placed = candidate.startOnly
                ? ranges.contains { allowedStarts.contains($0.lowerBound) }
                : !ranges.isEmpty
            if placed { return Match(primary: candidate.primary, kind: .exact, distance: 0) }
        }
        if let fuzzy = fuzzyMatch(tokens: tokens, candidates: candidates, allowedStarts: allowedStarts) {
            return Match(primary: fuzzy.primary, kind: .fuzzy, distance: fuzzy.distance)
        }
        if let embedded = embeddedMatch(tokens: tokens, candidates: candidates,
                                        allowedStarts: allowedStarts) {
            return Match(primary: embedded.primary, kind: .embedded, distance: embedded.distance)
        }
        return nil
    }

    /// Every place a candidate matches, not only the first: asleep, one mention of the assistant
    /// must not hide a later one that is followed by "wake up". Exact matches first, then fuzzy,
    /// then embedded, by the same rules as `detailedMatch`, which returns a match exactly when
    /// this is not empty.
    static func allMatches(tokens: [String], candidates: [Candidate],
                           allowedStarts: Set<Int>) -> [LocatedMatch] {
        guard !tokens.isEmpty else { return [] }
        var exact: [LocatedMatch] = []
        var fuzzy: [LocatedMatch] = []
        for candidate in candidates {
            let phraseTokens = PhraseMatcher.tokenize(candidate.phrase)
            let size = phraseTokens.count
            guard size > 0, tokens.count >= size else { continue }
            let phrase = phraseTokens.joined(separator: " ")
            let threshold = fuzzyThreshold(forPhraseLength: fuzzyUnits(phrase).count)
            for start in 0...(tokens.count - size)
            where !candidate.startOnly || allowedStarts.contains(start) {
                let range = start..<(start + size)
                if Array(tokens[range]) == phraseTokens {
                    exact.append(LocatedMatch(match: Match(primary: candidate.primary, kind: .exact,
                                                           distance: 0), range: range, tail: ""))
                } else if threshold > 0,
                          WakePhraseAlternatives.mayMatchLoosely(phrase, lastWord: tokens[range].last) {
                    let distance = levenshteinDistance(tokens[range].joined(separator: " "), phrase)
                    guard distance <= threshold else { continue }
                    fuzzy.append(LocatedMatch(match: Match(primary: candidate.primary, kind: .fuzzy,
                                                           distance: distance), range: range, tail: ""))
                }
            }
        }
        return exact + fuzzy + allEmbeddedMatches(tokens: tokens, candidates: candidates,
                                                  allowedStarts: allowedStarts)
    }

    /// `embeddedMatch`, reporting every place with what follows it inside the token.
    private static func allEmbeddedMatches(tokens: [String], candidates: [Candidate],
                                           allowedStarts: Set<Int>) -> [LocatedMatch] {
        var found: [LocatedMatch] = []
        for candidate in candidates {
            let needle = PhraseMatcher.tokenize(candidate.phrase).joined()
            guard needle.count >= shortestEmbeddedPhrase, !WakePhraseScript.hasLatinLetters(needle) else { continue }
            let needleUnits = fuzzyUnits(needle)
            let threshold = fuzzyThreshold(forPhraseLength: needleUnits.count)
            for (index, token) in tokens.enumerated()
            where token.count > needle.count && !WakePhraseScript.hasLatinLetters(token) {
                if candidate.startOnly && !allowedStarts.contains(index) { continue }
                let units = fuzzyUnits(token)
                let sizes = max(1, needleUnits.count - threshold)...(needleUnits.count + threshold)
                for size in sizes where size <= units.count {
                    for start in 0...(candidate.startOnly ? 0 : units.count - size) {
                        let end = start + size
                        let distance = editDistance(Array(units[start..<end]), needleUnits)
                        guard distance <= threshold else { continue }
                        var tail = String.UnicodeScalarView()
                        tail.append(contentsOf: units[end...])
                        found.append(LocatedMatch(
                            match: Match(primary: candidate.primary, kind: .embedded, distance: distance),
                            range: index..<(index + 1),
                            tail: String(tail).precomposedStringWithCanonicalMapping))
                    }
                }
            }
        }
        return found.sorted { $0.match.distance < $1.match.distance }
    }

    /// Shortest phrase, in characters, that may be looked for inside a longer token. Two Han
    /// characters are a common word; three are a name.
    static let shortestEmbeddedPhrase = 3

    /// A phrase found inside one token of the transcript, for a phrase and a token written
    /// without Latin letters (see the type comment). The phrase is compared with its spaces
    /// removed, which is how an unspaced recogniser writes it; the allowance is the ordinary
    /// `fuzzyThreshold` for its length.
    ///
    /// A `startOnly` candidate is looked for only at the beginning of a token at an allowed start
    /// (an unspaced token is a sentence, so its beginning is the utterance's).
    static func embeddedMatch(tokens: [String], candidates: [Candidate],
                              allowedStarts: Set<Int> = [0]) -> (primary: String, distance: Int)? {
        for candidate in candidates {
            let needle = PhraseMatcher.tokenize(candidate.phrase).joined()
            guard needle.count >= shortestEmbeddedPhrase, !WakePhraseScript.hasLatinLetters(needle) else { continue }
            let needleUnits = fuzzyUnits(needle)
            let threshold = fuzzyThreshold(forPhraseLength: needleUnits.count)
            for (index, token) in tokens.enumerated()
            where token.count > needle.count && !WakePhraseScript.hasLatinLetters(token) {
                if candidate.startOnly {
                    guard allowedStarts.contains(index) else { continue }
                    if token.hasPrefix(needle) { return (candidate.primary, 0) }
                } else if token.contains(needle) {
                    return (candidate.primary, 0)
                }
                guard threshold > 0 else { continue }
                let units = fuzzyUnits(token)
                let sizes = max(1, needleUnits.count - threshold)...(needleUnits.count + threshold)
                for size in sizes where size <= units.count {
                    for start in 0...(candidate.startOnly ? 0 : units.count - size) {
                        let distance = editDistance(Array(units[start..<(start + size)]), needleUnits)
                        if distance <= threshold { return (candidate.primary, distance) }
                    }
                }
            }
        }
        return nil
    }

    /// The letters of `text` as the fuzzy pass counts them: canonically decomposed, so a composed
    /// syllable or an accented letter is its parts. Latin ASCII is unchanged.
    static func fuzzyUnits(_ text: String) -> [Unicode.Scalar] {
        Array(text.decomposedStringWithCanonicalMapping.unicodeScalars)
    }

    /// The fuzzy half, separated so callers that want to log the distance can reach it. A
    /// `startOnly` candidate's windows begin only at `allowedStarts`.
    static func fuzzyMatch(tokens: [String], candidates: [Candidate],
                           allowedStarts: Set<Int> = [0]) -> (primary: String, distance: Int)? {
        for candidate in candidates {
            let phraseTokens = PhraseMatcher.tokenize(candidate.phrase)
            let windowSize = phraseTokens.count
            let phrase = phraseTokens.joined(separator: " ")
            let threshold = fuzzyThreshold(forPhraseLength: fuzzyUnits(phrase).count)
            guard threshold > 0, windowSize > 0, tokens.count >= windowSize else { continue }

            for start in 0...(tokens.count - windowSize)
            where (!candidate.startOnly || allowedStarts.contains(start))
                && WakePhraseAlternatives.mayMatchLoosely(phrase, lastWord: tokens[start + windowSize - 1]) {
                let window = tokens[start..<(start + windowSize)].joined(separator: " ")
                let distance = levenshteinDistance(window, phrase)
                if distance <= threshold && distance > 0 {
                    return (candidate.primary, distance)
                }
            }
        }
        return nil
    }

    /// Levenshtein edit distance between two strings, in `fuzzyUnits`.
    static func levenshteinDistance(_ a: String, _ b: String) -> Int {
        editDistance(fuzzyUnits(a), fuzzyUnits(b))
    }

    static func editDistance(_ aChars: [Unicode.Scalar], _ bChars: [Unicode.Scalar]) -> Int {
        let m = aChars.count
        let n = bChars.count
        if m == 0 { return n }
        if n == 0 { return m }

        var prev = Array(0...n)
        var curr = [Int](repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            prev = curr
        }
        return prev[n]
    }
}
