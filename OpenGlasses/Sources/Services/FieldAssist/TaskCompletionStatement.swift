import Foundation

/// Whether the technician's own words say a piece of work is finished.
///
/// A tester said "measured the igniter and it shows me an open circuit"; in the same turn the
/// model proposed a replacement, accepted it and closed it as done with the note "Replaced
/// hot-surface ignitor". A reading is a finding, not a repair — and a closed task is what the
/// report, the next turn and the office all believe. So closing a task needs the technician to
/// have said the work is done: the task's own verb in the past tense ("replaced", "checked"), a
/// close synonym ("swapped", "put in a new one"), or a plain "done" / "finished". A check — the
/// retest a fix waits on — closes on the technician saying it passed ("works", "fine").
///
/// Pure and deliberately literal: it reads words, not intent. It is a floor under the model's
/// judgement, not a replacement for it, so it errs towards letting a stated completion through.
enum TaskCompletionStatement {

    /// Whether `utterance` says the work named by `taskTitle` is finished.
    static func states(_ utterance: String, completing taskTitle: String) -> Bool {
        let words = tokens(utterance)
        guard !words.isEmpty else { return false }
        let accepted = genericCompletion.union(verbForms(of: taskTitle))
        if words.indices.contains(where: { accepted.contains(words[$0]) && !isNegated(words, at: $0) }) {
            return true
        }
        return containsPhrase(words, replacementPhrases)
    }

    /// The past forms of the title's own verb.
    static func verbForms(of taskTitle: String) -> Set<String> {
        tokens(taskTitle).first(where: { !titleLeadIns.contains($0) }).map(pastForms) ?? []
    }

    /// Whether `utterance` says the check passed — the retest, the test run, the heat cycle.
    static func statesPassedCheck(_ utterance: String) -> Bool {
        let words = tokens(utterance)
        return words.indices.contains { passedCheck.contains(words[$0]) && !isNegated(words, at: $0) }
    }

    /// Whether `utterance` is about a test or the machine running at all — the subject a "fine"
    /// has to have before it counts as a passed check.
    static func mentionsCheck(_ utterance: String) -> Bool {
        tokens(utterance).contains(where: checkSubjects.contains)
    }

    // MARK: - Vocabulary

    private static let checkSubjects: Set<String> = [
        "test", "tested", "testing", "retest", "retested", "run", "ran", "cycle", "check", "checked",
        "working", "works", "worked", "lit", "lights", "fired", "fires", "firing", "ignites",
        "ignited", "running", "runs", "heating", "cooling"
    ]

    /// Said of any task: "that's done", "finished", "fixed".
    static let genericCompletion: Set<String> = [
        "done", "finished", "completed", "complete", "fixed", "sorted"
    ]

    /// Said of a check: "it passed", "works fine now", "the furnace is working".
    private static let passedCheck: Set<String> = [
        "passed", "passes", "pass", "works", "working", "worked", "fine", "good", "normal",
        "normally", "successful", "successfully", "success"
    ]

    /// Words a title may open with before its verb ("Verify: run a heat cycle").
    private static let titleLeadIns: Set<String> = ["verify", "then", "now", "please"]

    /// Verbs that mean the same finished work as each other: replacing a part is installing its
    /// replacement, swapping it, changing it, fitting a new one.
    private static let replacementVerbs: Set<String> = ["replace", "swap", "change", "install", "fit"]
    static let replacementPast: Set<String> = [
        "replaced", "swapped", "changed", "installed", "fitted", "fit"
    ]
    static let replacementPhrases: [[String]] = [["put", "in"], ["put", "a", "new"], ["new", "one", "in"]]

    /// Past forms the regular rules get wrong.
    private static let irregular: [String: Set<String>] = [
        "put": ["put"], "set": ["set"], "reset": ["reset"], "run": ["ran", "run"],
        "cut": ["cut"], "fit": ["fitted", "fit"], "rerun": ["reran", "rerun"],
        "make": ["made"], "take": ["took", "taken"], "redo": ["redid", "redone"]
    ]

    static let negators: Set<String> = [
        "not", "never", "no", "haven't", "hasn't", "hadn't", "didn't", "isn't", "wasn't",
        "aren't", "weren't", "doesn't", "don't", "won't", "can't", "couldn't", "havent",
        "hasnt", "didnt", "isnt", "wasnt", "doesnt", "dont", "wont", "cant", "yet", "without"
    ]

    // MARK: - Mechanics

    /// "replace" → replaced; "check" → checked; "swap" → swapped; "tidy" → tidied. A title verb
    /// already in the past tense ("Replaced the ignitor") stands for itself.
    static func pastForms(of verb: String) -> Set<String> {
        var forms: Set<String> = []
        if verb.hasSuffix("ed") { forms.insert(verb) }
        if let known = irregular[verb] { forms.formUnion(known) }
        if replacementVerbs.contains(verb) || replacementPast.contains(verb) {
            forms.formUnion(replacementPast)
        }
        if verb.hasSuffix("e") {
            forms.insert(verb + "d")
        } else if verb.hasSuffix("y"), let before = verb.dropLast().last, !"aeiou".contains(before) {
            forms.insert(String(verb.dropLast()) + "ied")
        } else {
            forms.insert(verb + "ed")
            if let last = verb.last, !"aeiouwxy".contains(last), verb.count >= 3,
               let before = verb.dropLast().last, "aeiou".contains(before),
               let third = verb.dropLast(2).last, !"aeiou".contains(third) {
                forms.insert(verb + String(last) + "ed")
            }
        }
        return forms
    }

    /// A completion word counts unless the few words before it deny it ("haven't replaced it",
    /// "not done yet") or make it future ("it needs to be replaced", "should be done").
    static func isNegated(_ words: [String], at index: Int) -> Bool {
        if index > 0, words[index - 1] == "be" { return true }
        let window = words[max(0, index - 3)..<index]
        if window.contains(where: negators.contains) { return true }
        // "Not done yet", "replaced? not yet".
        let after = words[(index + 1)..<min(words.count, index + 3)]
        return after.contains("yet")
    }

    private static func containsPhrase(_ words: [String], _ phrases: [[String]]) -> Bool {
        phrases.contains { phrase in
            guard words.count >= phrase.count else { return false }
            return (0...(words.count - phrase.count)).contains { start in
                Array(words[start..<(start + phrase.count)]) == phrase
                    && !isNegated(words, at: start)
            }
        }
    }

    /// Lower-cased words, apostrophes kept ("haven't"), curly ones straightened.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0 == "'") })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }
}

/// Whether two task titles name the same piece of work.
///
/// The same tester's job ended with two completed tasks for one repair — "Replace the open
/// hot-surface ignitor" and "Replace hot-surface ignitor" — because the later statement added a
/// task rather than closing the one already there. Same leading verb, and nearly all the
/// remaining words shared once articles, the part's condition ("open", "faulty") and spelling
/// variants ("igniter" / "ignitor") are set aside.
///
/// Two titles that number different things are different work, however alike their words:
/// "Replace the zone 2 valve" was dropped as a repeat of "Replace the zone 1 valve". A title that
/// gives no number still matches one that does, since the number may only be more detail.
enum TaskTitleMatch {

    static func isSameWork(_ a: String, _ b: String) -> Bool {
        guard !numbersDiffer(a, b) else { return false }
        let left = stems(a), right = stems(b)
        guard let verbA = left.first, let verbB = right.first, verbA == verbB else { return false }
        let restA = Set(left.dropFirst()), restB = Set(right.dropFirst())
        guard !restA.isEmpty, !restB.isEmpty else { return restA == restB }
        let shared = restA.intersection(restB).count
        return Double(shared) / Double(min(restA.count, restB.count)) >= 0.8
    }

    /// Which of `titles` name the same work as `title`: the newest of them, or all of them when
    /// they are different work from each other. "Replace the zone valve" could be zone 1's or zone
    /// 2's, and that is for the technician to say. One giving the same numbers is the one meant.
    static func matches(_ title: String, in titles: [String]) -> [Int] {
        let same = titles.indices.filter { isSameWork(titles[$0], title) }
        let wanted = numbers(title)
        let exact = same.filter { numbers(titles[$0]) == wanted }
        let best = exact.isEmpty ? same : exact
        guard let newest = best.last else { return [] }
        let differ = best.contains { first in best.contains { numbersDiffer(titles[first], titles[$0]) } }
        return differ ? best : [newest]
    }

    // MARK: - Numbers

    /// The numbers in a title, by what each one numbers: "zone 2" is 2 of "zone", "K1" is 1 of "k".
    /// One that nothing names ("Replace 2 valves") is under "", and "second" is under "#".
    private static func numbers(_ title: String) -> [String: Set<String>] {
        var found: [String: Set<String>] = [:]
        let text = title.lowercased() as NSString
        let pieces = pattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map(\.range)
        var label = ""
        var isVerb = true
        var resume = 0
        for piece in pieces where piece.location >= resume {
            let word = text.substring(with: piece)
            if word.first?.isNumber == true {
                found[label, default: []].insert(String(word.drop { $0 == "0" }))
            } else if let ordinal = ordinals[word] {
                found["#", default: []].insert(ordinal)
            } else if let spoken = spokenNumber(in: text, at: piece, numbering: label) {
                found[label, default: []].insert(String(spoken.value))
                resume = spoken.end
            } else if !ignored.contains(word) {
                // The title's verb is not what a number is of: "Replace 45/5 capacitor".
                if !isVerb { label = stem(word) }
                isVerb = false
            }
        }
        return found
    }

    /// A run of letters, or of digits: "K1" is both.
    private static let pattern = try! NSRegularExpression(pattern: #"\p{L}+|\p{N}+"#)

    /// "Zone two", "valve twelve". "One" is also a word for the thing itself ("the new one", "one
    /// valve"), so it counts only after what it numbers.
    private static func spokenNumber(in text: NSString, at piece: NSRange,
                                     numbering label: String) -> (value: Int, end: Int)? {
        guard text.substring(with: piece) != "a", let read = SpokenNumber.read(in: text, from: piece.location) else { return nil }
        if read.value == 1 {
            let before = text.substring(to: piece.location).split { !$0.isLetter }.last.map(String.init)
            guard !label.isEmpty, let before, stem(before) == label else { return nil }
        }
        return read
    }

    private static let ordinals = ["first": "1", "second": "2", "third": "3", "fourth": "4", "fifth": "5"]

    /// Whether the two titles number different things: the same word has different numbers ("zone
    /// 1", "zone 2"), or each title has a number the other doesn't.
    private static func numbersDiffer(_ a: String, _ b: String) -> Bool {
        let left = numbers(a), right = numbers(b)
        if left.contains(where: { label, values in
            !label.isEmpty && right[label].map { $0 != values } == true
        }) { return true }
        let all = (left: left.values.reduce(into: Set()) { $0.formUnion($1) },
                   right: right.values.reduce(into: Set()) { $0.formUnion($1) })
        return !all.left.isSubset(of: all.right) && !all.right.isSubset(of: all.left)
    }

    static let ignored: Set<String> = [
        "the", "a", "an", "and", "of", "on", "to", "for", "with", "in", "at", "its", "it", "this",
        "that", "open", "new", "old", "faulty", "failed", "bad", "broken", "defective", "damaged",
        "shorted", "verify"
    ]

    /// Crude stems, applied to both sides alike: "replaced" / "replace" → "replac", "igniter" /
    /// "ignitor" → "ignit". Only ever compared with each other, never shown.
    static func stems(_ title: String) -> [String] {
        TaskCompletionStatement.tokens(title)
            .filter { !ignored.contains($0) }
            .map(stem)
    }

    static func stem(_ word: String) -> String {
        var w = word
        for suffix in ["ing", "ed", "es", "s"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            w.removeLast(suffix.count)
            break
        }
        for suffix in ["er", "or", "e"] where w.hasSuffix(suffix) && w.count - suffix.count >= 4 {
            w.removeLast(suffix.count)
            break
        }
        return w
    }
}

/// Which tasks the technician's words say are finished, going by the part they name.
///
/// `TaskCompletionStatement` compares verbs, so "I replaced the igniter" also finished "Replace the
/// flame sensor". This reads what each completion word is said of ("replaced the igniter", "igniter
/// replaced", "the trap's done") and finds the titles it fits. A pronoun, or no part at all
/// ("that's done", "put a new one in"), names nothing and rules nothing out.
///
/// Pure and literal, like the gate: it knows spelling variants, not that a glow bar is an igniter.
enum StatedWork {

    /// Indices are into the titles passed to `read`.
    struct Reading: Equatable {
        /// Named by words that fit no other title as well.
        var stated: Set<Int> = []
        /// Named only by words that fit another title just as well.
        var contested: Set<Int> = []
        /// Not named, and the words name something else in its place.
        var namesOther: Set<Int> = []
        /// Not named, and the title's own verb is said of a different part: "I replaced the flame
        /// sensor" for "Replace the igniter". "Fixed the leak" says nothing of the kind.
        var ownVerbOfOther: Set<Int> = []

        var named: Set<Int> { stated.union(contested) }
    }

    static func read(_ utterance: String, titles: [String]) -> Reading {
        let tasks = titles.map(Title.init)
        let points = points(in: utterance, for: tasks)

        var reading = Reading()
        for point in points {
            for object in point.objects {
                let fits = tasks.indices.compactMap { index -> (Int, Fit)? in
                    guard point.finishes(tasks[index]) else { return nil }
                    let fit = object.fit(tasks[index])
                    return fit == .exact || fit == .partial ? (index, fit) : nil
                }
                let exact = fits.filter { $0.1 == .exact }
                let best = Set((exact.isEmpty ? fits : exact).map(\.0))
                if best.count == 1 { reading.stated.formUnion(best) } else { reading.contested.formUnion(best) }
            }
        }
        reading.contested.subtract(reading.stated)

        // A part after "and" may be the start of another sentence, so it can name a task but not
        // rule one out.
        let parts = points.flatMap(\.objects).filter { !$0.joined }
        for (index, task) in tasks.enumerated() where !reading.named.contains(index) {
            let own = points.filter { $0.isSpecific(to: task) }
            let others = (own.isEmpty ? parts : own.flatMap(\.objects).filter { !$0.joined })
                .filter { $0.fit(task) != .verbOnly }
            if !others.isEmpty { reading.namesOther.insert(index) }
            if !own.isEmpty, others.contains(where: { !$0.isWholeMachine }) { reading.ownVerbOfOther.insert(index) }
        }
        return reading
    }

    /// Whether `reply` is only an answer naming this task ("the trap", "yes, the flame sensor") and
    /// no other that was offered. Anything else in it ("the trap is next") is not an answer.
    static func answers(_ reply: String, title: String, others: [String]) -> Bool {
        let words = clauses(reply).flatMap { $0 }
        guard !words.contains(where: TaskCompletionStatement.negators.contains) else { return false }
        let said = Set(stems(words.filter { !answerWords.contains($0) }))
        let task = Title(title)
        func fits(_ other: Title) -> Bool {
            !said.isDisjoint(with: other.parts) && said.isSubset(of: Set(other.parts + [other.verb]))
        }
        guard fits(task) else { return false }
        let exact = said == Set(task.parts)
        return !others.map(Title.init).contains { fits($0) && (!exact || said == Set($0.parts)) }
    }

    /// A yes and nothing else. `isShortAffirmative` alone also takes "yes but not the sensor", and
    /// go-aheads ("do it") that say nothing is finished.
    static func isPlainYes(_ reply: String) -> Bool {
        guard TechnicianRequest.isShortAffirmative(reply) else { return false }
        let words = clauses(reply).flatMap { $0 }
        func isYes(_ word: String) -> Bool {
            !notQuiteYes.contains(word) && TechnicianRequest.isShortAffirmative(word)
        }
        return words.first.map(isYes) == true
            && words.allSatisfy { !notQuiteYes.contains($0) && (answerWords.contains($0) || isYes($0)) }
    }

    /// A no and nothing else ("no", "no, it wasn't that").
    static func isPlainNo(_ reply: String) -> Bool {
        let words = clauses(reply).flatMap { $0 }
        guard let first = words.first, noWords.contains(first), !reply.contains("?") else { return false }
        return words.dropFirst().allSatisfy {
            answerWords.contains($0) && !notQuiteYes.contains($0) || noWords.contains($0)
                || ["not", "isn't", "wasn't", "didn't"].contains($0)
        }
    }

    /// `reply` with the no that opens it taken off: "no, the flame sensor".
    static func withoutOpeningNo(_ reply: String) -> String {
        let words = clauses(reply).flatMap { $0 }
        return words.drop(while: noWords.contains).joined(separator: " ")
    }

    /// Whether `reply` ends by asking only whether the work `title` names is finished, so that a
    /// plain yes or no answers it.
    ///
    /// The question may hold nothing but the task, words for finishing it and the words around
    /// them. Any other word may change what a yes means: an offer ("shall I add it?"), a plan ("to
    /// be replaced"), a choice ("or the sensor?"). The part `said` named may come up only to ask
    /// what it meant ("by glow bar, did you mean the igniter?").
    static func asksIfFinished(_ reply: String, title: String, said: String) -> Bool {
        let sentences = TechnicianRequest.sentences(reply).filter { $0.text.contains(where: \.isLetter) }
        guard let question = sentences.last, question.asks, sentences.filter(\.asks).count == 1,
              !sentences.contains(where: { TechnicianRequest.makesOffer($0.text) }) else { return false }
        let task = Title(title)
        guard !task.parts.isEmpty else { return false }

        // The title in full may hold words that mean something else on their own ("open").
        let full = clauses(title).flatMap { $0 }
        var words = clauses(question.text).flatMap { $0 }
        var quoted = false
        if let start = words.indices.first(where: { Array(words[$0...].prefix(full.count)) == full }) {
            let verb = full.first { TaskTitleMatch.stem($0) == task.verb }
            words.replaceSubrange(start..<(start + full.count), with: [verb].compactMap { $0 } + task.parts)
            quoted = true
        }

        // "When you said glow bar" is fine; "when did you replace it?" isn't a yes-or-no question.
        if words.contains("when"), !words.contains("said") { return false }
        let didYou = words.contains("did") && words.contains("you") && !words.contains("say")

        let finishing = TaskCompletionStatement.genericCompletion.union(task.verbs)
        let saidParts = Set(points(in: said, for: [task]).flatMap(\.objects).flatMap(\.parts))
            .subtracting(task.parts)
        let means = words.contains("mean") || words.contains("meant")
        var named: Set<String> = []
        var asksToFinish = means
        var previous: String?
        for word in words {
            let stem = task.parts.contains(word) ? word : TaskTitleMatch.stem(word)
            let last = previous
            previous = nil
            if task.parts.contains(stem) {
                // "The igniter flame sensor" is one part, not two.
                if let last, saidParts.contains(last) { return false }
                named.insert(stem)
                previous = stem
            } else if saidParts.contains(stem) {
                if let last, task.parts.contains(last) { return false }
                guard means else { return false }
                previous = stem
            } else if finishing.contains(word) {
                asksToFinish = true
            } else if stem == task.verb || word == "finish" {
                if didYou { asksToFinish = true }
            } else if !questionWords.contains(word) {
                return false
            }
        }
        // "Was it replaced?" may ask about its history; "did you" and "is it finished" ask about now.
        let aboutNow = quoted || words.contains("you") || words.contains("you've")
            || words.contains("done") || words.contains("finished")
        return named == Set(task.parts) && asksToFinish && aboutNow
    }

    // MARK: - Vocabulary

    /// Work finished on something else, for a "that's done" said after it.
    private static let otherWork: Set<String> = [
        "cleaned", "repaired", "tightened", "adjusted", "flushed", "cleared", "unblocked", "sealed",
        "greased", "lubricated", "rewired", "soldered", "recharged", "patched"
    ]
    private static let determiners: Set<String> = [
        "the", "a", "an", "my", "our", "his", "her", "their", "your", "new", "old", "both"
    ]
    private static let pronouns: Set<String> = [
        "i", "i'm", "i've", "i'd", "we", "we're", "we've", "you", "you've", "he", "he's", "she",
        "she's", "they", "they've", "it", "it's", "this", "that", "that's", "these", "those", "them",
        "him", "one", "ones", "everything", "something", "there", "there's", "here's"
    ]
    /// Words a part's name stops at: joining words, places and what a sentence goes on to say.
    private static let boundaries: Set<String> = [
        "and", "plus", "or", "so", "but", "then", "because", "cause", "when", "while", "after",
        "before", "since", "if", "where", "which", "who", "what", "what's", "how", "how's", "why",
        "can", "could", "should", "would", "will", "do", "does", "did", "let's", "to", "in", "on",
        "at", "of", "off", "out", "for", "from", "with", "without", "by", "into", "up", "down",
        "over", "under", "near", "behind", "like", "using", "is", "are", "was", "were", "be",
        "been", "has", "have", "had", "got", "get", "isn't", "wasn't", "looks", "looked", "seems",
        "works", "working", "worked", "runs", "running", "needs", "need", "reads", "reading",
        "shows", "measured", "measures", "fired", "fires", "came", "comes", "went", "goes",
        "started", "starts", "passed", "still", "next", "not", "never", "no", "yet", "about",
        "around", "ago", "as", "half"
    ]
    /// Passed over on the way back from a completion word: "the igniter has been replaced".
    private static let auxiliaries: Set<String> = [
        "is", "are", "was", "were", "has", "have", "had", "been", "be", "being", "got", "gets"
    ]
    /// Said around a part, never its name.
    private static let fillers: Set<String> = [
        "ok", "okay", "yeah", "yes", "yep", "alright", "great", "cool", "well", "um", "uh", "hey",
        "thanks", "please", "mate", "buddy", "just", "now", "already", "finally", "all", "too",
        "also", "again", "today", "yesterday", "tonight", "morning", "afternoon", "earlier",
        "here", "good", "fine", "nicely", "properly", "successfully", "myself", "ourselves",
        "completely", "fully", "really", "actually", "perfect", "perfectly", "awesome", "sweet", "done", "job", "work", "repair", "replacement",
        "installation", "task", "part", "parts", "thing", "stuff", "number"
    ]
    /// Parts of nearly everything on a job, so they tell two tasks apart only when they are all
    /// there is.
    private static let machineWords: Set<String> = ["furnace", "unit", "system", "machine", "equipment"]
    private static let machineStems = Set(machineWords.map(TaskTitleMatch.stem))
    private static let units: Set<String> = [
        "ohm", "ohms", "volt", "volts", "v", "amp", "amps", "milliamps", "microamps", "microfarads",
        "degrees", "psi", "percent", "minutes", "minute", "hours", "hour", "inches", "inch"
    ]
    private static let answerWords: Set<String> = [
        "the", "a", "it", "it's", "its", "that", "that's", "was", "is", "one", "i", "mean", "meant",
        "yes", "yeah", "yep", "ok", "okay", "just", "only", "um", "uh", "please", "sorry", "task"
    ]
    /// Acknowledgements and go-aheads, which agree to something without saying it's finished.
    private static let notQuiteYes: Set<String> = ["ok", "okay", "please", "go"]
    private static let noWords: Set<String> = ["no", "nope", "nah"]
    /// Words a question about finished work may have around the task and the finishing word.
    private static let questionWords: Set<String> = [
        "is", "are", "was", "were", "did", "do", "have", "you", "you've", "your", "the", "a", "that",
        "that's", "it", "this", "what", "one", "when", "by", "said", "say", "just", "so", "now",
        "already", "actually", "task", "work", "job", "part", "mean", "meant"
    ]
    private static let replacementStems = Set(
        ["replace", "replacing", "swap", "swapping", "change", "changing", "install", "installing",
         "fit", "fitting"].map(TaskTitleMatch.stem))

    // MARK: - Mechanics

    private enum Fit { case exact, partial, verbOnly, none }

    private struct Title {
        let verb: String
        let verbs: Set<String>
        let parts: [String]

        init(_ title: String) {
            let all = StatedWork.stems(StatedWork.clauses(title).flatMap { $0 })
            verb = all.first ?? ""
            parts = Array(all.dropFirst())
            verbs = TaskCompletionStatement.verbForms(of: title)
        }
    }

    private struct Object {
        let parts: [String]
        /// "Finished cleaning the trap": the work, when the completion word says only that some is
        /// finished.
        var gerund: String?
        /// Said after "and", as a second part.
        var joined = false

        /// "Checked the furnace" is about the machine the part is in, not another part.
        var isWholeMachine: Bool { parts.allSatisfy(StatedWork.machineStems.contains) }

        func fit(_ title: Title) -> Fit {
            if let gerund, gerund != title.verb,
               !(StatedWork.replacementStems.contains(gerund)
                 && StatedWork.replacementStems.contains(title.verb)) { return .none }
            let said = parts.filter { $0 != title.verb }
            guard !said.isEmpty else { return .verbOnly }
            let saidSet = Set(said), titleSet = Set(title.parts)
            if saidSet == titleSet { return .exact }
            if saidSet.isSubset(of: titleSet) { return .partial }
            // "Hot-surface igniter" for an igniter, never "fan motor" for a fan.
            if !joined, !titleSet.isEmpty, titleSet.isSubset(of: saidSet), said.last == title.parts.last {
                return .partial
            }
            return .none
        }
    }

    private struct Completion {
        let word: String
        let objects: [Object]

        func isSpecific(to title: Title) -> Bool { title.verbs.contains(word) }
        func finishes(_ title: Title) -> Bool {
            isSpecific(to: title) || TaskCompletionStatement.genericCompletion.contains(word)
        }
    }

    /// Lower-cased words by clause. Numbers are kept ("zone 2"), and a spoken one is written as a
    /// figure where it numbers something ("zone two").
    private static func clauses(_ text: String) -> [[String]] {
        let straight = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return straight.split(whereSeparator: { ",.;:?!".contains($0) }).map { clause in
            var words: [String] = []
            for piece in clause.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") }) {
                let word = piece.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                guard !word.isEmpty else { continue }
                words.append(figure(word, after: words.last) ?? word)
            }
            return words
        }
    }

    private static let figures = ["two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
                                  "seven": "7", "eight": "8", "nine": "9", "ten": "10"]

    private static func figure(_ word: String, after previous: String?) -> String? {
        if word == "one", let previous, ["zone", "number", "stage", "unit", "circuit"].contains(previous) {
            return "1"
        }
        return figures[word]
    }

    private static func stems(_ words: [String]) -> [String] {
        let content = words
            .map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 }
            .filter { !TaskTitleMatch.ignored.contains($0) && !fillers.contains($0) }
        let specific = content.filter { !machineWords.contains($0) }
        return (specific.isEmpty ? content : specific).map(TaskTitleMatch.stem)
    }

    private static func points(in utterance: String, for tasks: [Title]) -> [Completion] {
        let known = tasks.reduce(into: otherWork) { $0.formUnion($1.verbs) }
            .union(TaskCompletionStatement.genericCompletion)
            .union(TaskCompletionStatement.replacementPast)
        return clauses(utterance).flatMap { completions(in: $0, known: known) }
    }

    /// Every completion in a clause, with the parts it is said of.
    private static func completions(in words: [String], known: Set<String>) -> [Completion] {
        var found: [Completion] = []
        for index in words.indices where known.contains(words[index])
            && !TaskCompletionStatement.isNegated(words, at: index) {
            let generic = TaskCompletionStatement.genericCompletion.contains(words[index])
            found.append(Completion(word: words[index],
                                    objects: objects(words, at: index, known: known, generic: generic)))
        }
        for opener in TaskCompletionStatement.replacementPhrases where words.count >= opener.count {
            for start in 0...(words.count - opener.count)
            where Array(words[start..<(start + opener.count)]) == opener
                && !TaskCompletionStatement.isNegated(words, at: start) {
                let after = phrase(words, from: start + opener.count, known: known)
                found.append(Completion(word: "installed",
                                        objects: after.parts.isEmpty ? [] : [Object(parts: after.parts)]))
            }
        }
        return found
    }

    private static func objects(_ words: [String], at index: Int, known: Set<String>,
                                generic: Bool) -> [Object] {
        var start = index + 1
        while start < words.count, ["out", "up", "with", "off"].contains(words[start]) { start += 1 }
        let first = phrase(words, from: start, known: known)
        // "Done mate" names nothing; "done the trap" does.
        if !first.parts.isEmpty, !generic || first.hasDeterminer {
            var result = [Object(parts: first.parts, gerund: first.gerund)]
            var end = first.end
            while end < words.count, ["and", "plus"].contains(words[end]) {
                let next = phrase(words, from: end + 1, known: known)
                let stopsClean = next.end == words.count || ["and", "plus"].contains(words[next.end])
                guard !next.parts.isEmpty, stopsClean else { break }
                result.append(Object(parts: next.parts, gerund: first.gerund, joined: true))
                end = next.end
            }
            return result
        }
        if start < words.count, pronouns.contains(words[start]) { return [] }
        return objectsBefore(words, index: index, known: known)
    }

    /// The name starting at `from`, and where it stops.
    private static func phrase(_ words: [String], from: Int, known: Set<String>)
        -> (parts: [String], gerund: String?, hasDeterminer: Bool, end: Int) {
        var name: [String] = [], gerund: String?, hasDeterminer = false
        var index = from
        while index < words.count {
            let word = words[index]
            if determiners.contains(word) {
                if name.count == 1, !hasDeterminer, name[0].hasSuffix("ing") {
                    gerund = TaskTitleMatch.stem(name[0])
                    name = []
                } else if !name.isEmpty {
                    break
                }
                hasDeterminer = true
            } else if pronouns.contains(word) || boundaries.contains(word) || known.contains(word)
                        || isMeasurement(words, at: index) {
                break
            } else {
                name.append(word)
            }
            index += 1
        }
        return (stems(name), gerund, hasDeterminer, index)
    }

    /// "Igniter replaced", "the trap and the coil are cleaned".
    private static func objectsBefore(_ words: [String], index: Int, known: Set<String>) -> [Object] {
        var result: [Object] = []
        var position = index - 1
        while position >= 0, auxiliaries.contains(words[position]) || fillers.contains(words[position]) {
            position -= 1
        }
        while position >= 0 {
            var name: [String] = []
            while position >= 0 {
                let word = words[position]
                if determiners.contains(word) {
                    while position >= 0, determiners.contains(words[position]) { position -= 1 }
                    break
                }
                if pronouns.contains(word) || boundaries.contains(word) || known.contains(word) { break }
                name.insert(word, at: 0)
                position -= 1
            }
            let parts = stems(name)
            // "I checked the trap and the igniter's replaced": the trap is what was checked.
            let ownVerb = position >= 0 && (known.contains(words[position]) || words[position].hasSuffix("ed"))
            guard !parts.isEmpty, result.isEmpty || !ownVerb else { break }
            result.append(Object(parts: parts, joined: !result.isEmpty))
            guard position >= 0, ["and", "plus"].contains(words[position]) else { break }
            position -= 1
        }
        return result
    }

    private static func isMeasurement(_ words: [String], at index: Int) -> Bool {
        guard words[index].allSatisfy(\.isNumber), index + 1 < words.count else { return false }
        return units.contains(words[index + 1])
    }
}

/// What the technician said to open the turn in flight, for the gates that check a tool call
/// against their words. Nil when nobody spoke or typed one (an agent-initiated turn), and outside
/// a spoken or typed turn altogether — a live session's tool call would otherwise be read against
/// the last direct turn's words. The gates then stay out of the way rather than refuse on the
/// strength of words nobody captured.
enum TechnicianWords {
    @MainActor static func current() -> String? {
        guard let app = AppStateProvider.shared, app.isProcessing else { return nil }
        let words = app.turnUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : words
    }

    /// Which turn the words in `current()` opened (Plan KD P2): a number that changes with every
    /// spoken or typed turn, the same words said again included. Nil exactly when `current()` is,
    /// so a turn with no captured words is never told apart from another.
    @MainActor static func currentTurn() -> Int? {
        guard current() != nil, let app = AppStateProvider.shared else { return nil }
        return app.turnSerial
    }

    /// What the assistant said last, before the turn in flight: what a bare "yes" answers (Plan
    /// KD P0 — "shall I close the job?", "want me to run the sizing chain?"). Nil outside a turn,
    /// as `current()` is.
    @MainActor static func previousReply() -> String? {
        guard let app = AppStateProvider.shared, app.isProcessing else { return nil }
        let reply = app.lastResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        return reply.isEmpty ? nil : reply
    }

    /// What the technician said to open the turn before this one, which `previousReply()`
    /// answered: a walk-through asked for there and settled in this turn's answer starts a rule
    /// chain ("help me size this cable" → "copper, three in the pipe"). Nil outside a turn, as
    /// `current()` is.
    @MainActor static func previousUtterance() -> String? {
        guard let app = AppStateProvider.shared, app.isProcessing else { return nil }
        let words = app.previousTurnUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : words
    }
}
