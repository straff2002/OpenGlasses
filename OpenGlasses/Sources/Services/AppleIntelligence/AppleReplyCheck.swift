import Foundation

/// What a reply from Apple's on-device model may say, checked against what this turn's calls did
/// (`AppleRecordCall`). Pure: the same reply, turn and calls always settle the same way.
///
/// The downloaded models' loop checks its replies (`LocalToolLoop.unbackedClaim`), but the
/// Foundation Models framework runs this model's calls itself, so none of that ran here. That check
/// also isn't enough alone: any `field_session` call backs "I recorded", and on build 808 opening
/// the job was one. The wording rules are the loop's own (`actionClaims`, `claimsJobNumber`),
/// with the forms only this model has used added here, so no other model's replies change.
///
/// 1. **A repeat is not an answer**: the request said back, or an earlier reply given to a
///    different request, when nothing ran. See `repeats` for the ones that are.
/// 2. **A claim needs its own save.** A sentence that says something was saved needs a call this
///    turn that saved that kind of record, holding every number the sentence gives. One with no
///    number needs every number in the turn saved, so "Done." can't cover a second reading that was
///    never recorded. It stands on the record itself only when the turn is a question and the job
///    does hold that value.
///    **On a turn with something to save, nothing else the model states is said.** A list of ways
///    to claim a save can't be finished: one that caught 28 of the 29 it was written with missed 9
///    of the next 20. So where a save was asked for or tried, a sentence is said only when it's a
///    backed claim, a question, a request or a plain "not done" (`isSafe`). Anything else is
///    replaced by what the calls did, which is always true. **That holds with no job open too:** on
///    iOS 27.3 the model started none, and 26 of its 28 replies like "You're recording a new
///    reading…" would have been said. The wording rules cover other turns.
/// 3. **A refused save is always told.** When a call for what the turn asked didn't save it, the
///    reply says so first, even where the model only said "Done." A result that doesn't say either
///    way is said in the tool's own words, never the model's.
/// 4. **A manual question gets the honest line** (`AppleManualAsk`), checked first: this model
///    reads no manual, and on build 808 it said the glasses had none instead.
///
/// What is said instead is made here from the calls, never by the model.
enum AppleReplyCheck {

    struct Input {
        var reply: String
        var turn: String
        /// The recent messages before this turn, oldest first: all of them, though the model is
        /// shown only `carryable` ones.
        var history: [(role: String, content: String)] = []
        var calls: [AppleRecordCall] = []
        /// The open job as it is now, after the calls.
        var job: AppleOnDeviceInstructions.JobSummary?
        var fieldAssistActive = true
        var assistantName: String = Config.assistantName
        /// Set when this model can't save to the job (`AppleRecordCall`, `readOnly`): what to say
        /// when a save was asked for, in place of "Please say it again".
        var cantSaveLine: String?
        /// Set on a Field Assist turn: what to say when the turn asks the manual, or the reply
        /// disclaims it, and the model didn't say this itself (`AppleManualAsk`). Nil = rule off.
        var manualLine: String?
    }

    /// The line `cantSaveLine` is, with where a downloaded model is set up.
    static func cantSave(settingsPath: String) -> String {
        "This phone's built-in model can't save to the job. A downloaded model can, in \(settingsPath)."
    }

    enum Verdict: String {
        case kept, repeated, unbackedClaim, unprovenStatement, refusedSave, unclearSave, answeredFromJob,
             manualAnswerNeeded
    }

    struct Outcome: Equatable {
        let text: String
        let verdict: Verdict
        /// No usable answer to a question: the offline hand-off holds it for the cloud. Never for
        /// something to save, which would be done later, perhaps on another job.
        var missed = false
    }

    /// Said when a reply claimed a save and no call made one.
    static let nothingSaved = "Nothing was saved just then. Please say it again."
    /// The same, when the model's own question follows or nothing was asked for.
    static let nothingSavedShort = "Nothing was saved just then."
    static let noJobOpen = "Nothing was saved, because no job is open."
    static let noJobStarted = "No job was started."
    /// Said when the reply only repeated the request or an earlier reply.
    static let notDone = "I didn't follow that, and nothing was saved. Please say it another way."

    static func check(_ input: Input) -> Outcome {
        if let line = manualAnswer(input) { return Outcome(text: line, verdict: .manualAnswerNeeded, missed: true) }
        let failed = failures(input)
        let states = input.calls.flatMap { $0.effects.filter { $0.key != .other }.values }
        if let answer = answerFromJob(input) { return Outcome(text: answer, verdict: .answeredFromJob) }

        if repeats(input) {
            if !failed.isEmpty || states.contains(where: { $0 != .notSaved }) {
                return Outcome(text: facts(input, missing: failed), verdict: .repeated)
            }
            let missed = isQuestion(input.turn) && !isRequest(input.turn)
            return Outcome(text: missed ? LLMService.localMissMessage : notDone, verdict: .repeated, missed: missed)
        }

        let sentences = Self.sentences(in: input.reply)
        let findings = sentences.map { finding(for: $0, input: input, failed: failed) }
        let missing = findings.reduce(into: failed) { missing, finding in
            if case .unbacked(let kinds) = finding { missing.formUnion(kinds) }
        }
        let isUnbacked = findings.contains { if case .unbacked = $0 { return true } else { return false } }
        if isUnbacked {
            // A question answered beside a false claim keeps its answer.
            let rest = zip(sentences, findings).filter { $0.1 == .clear || $0.1 == .safe }.map(\.0).joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if asksForFacts(input.turn), !rest.isEmpty, states.allSatisfy({ $0 == .notSaved }) {
                return Outcome(text: rest, verdict: .unbackedClaim)
            }
            return Outcome(text: facts(input, missing: missing, then: safe(sentences, findings)), verdict: .unbackedClaim)
        }
        if hasSomethingToSave(input), findings.contains(.clear) {
            return Outcome(text: facts(input, missing: failed, then: safe(sentences, findings)),
                           verdict: .unprovenStatement)
        }

        if states.contains(.unclear) {
            return Outcome(text: facts(input, missing: failed), verdict: .unclearSave)
        }
        guard !failed.isEmpty else {
            guard isUnsaidMiss(input) else { return Outcome(text: input.reply, verdict: .kept) }
            let why = input.cantSaveLine.map { $0 + " " } ?? ""
            return Outcome(text: "No reading was saved. " + why + input.reply, verdict: .refusedSave)
        }
        return Outcome(text: facts(input, missing: failed) + " " + input.reply, verdict: .refusedSave)
    }

    /// The honest line, for a manual question this model can't answer (`AppleManualAsk`). The
    /// question is held for the cloud (`missed`), so not when a call saved something, which the
    /// cloud would save again; nor when a table lookup answered it or the model said the line.
    private static func manualAnswer(_ input: Input) -> String? {
        guard let line = input.manualLine, input.fieldAssistActive,
              !input.calls.contains(where: { $0.name == "table_lookup" && $0.run == .completed && !$0.result.hasPrefix("Error") }),
              input.calls.allSatisfy({ !$0.effects.values.contains(.saved) }),
              AppleManualAsk.asksTheManual(input.turn) || AppleManualAsk.disclaimsTheManual(input.reply),
              !AppleManualAsk.givesTheLine(input.reply) else { return nil }
        return line
    }

    /// The job's own last reading, where the model gets wrong what the job holds. A "not done" can be
    /// as false as a claim: on iOS 27.3, "Don't log that" was answered "The suction pressure reading
    /// wasn't included", with it on the job, and "What was my last reading?" with "the technician
    /// hasn't specified it". No tool takes a reading off a job.
    private static func answerFromJob(_ input: Input) -> String? {
        guard input.fieldAssistActive, let last = input.job?.lastReading,
              input.calls.allSatisfy({ $0.effects.values.allSatisfy { $0 == .notSaved } }) else { return nil }
        let line = "The last reading on the job is \(last)."
        if isQuestion(input.turn), !isRequest(input.turn) {
            guard matches(lastReadingWords, input.turn), !matches(moreThanTheReading, input.turn) else { return nil }
            let sentences = Self.sentences(in: input.reply).map(straightened)
            let isAnswered = sentences.contains { stands($0, kinds: [.reading], job: input.job) }
            return isAnswered && !sentences.contains { claimsOtherwise($0, input: input) } ? nil : line
        }
        guard (AppleRecordCall.saysNotToSave(input.turn) && !matches(didNot, input.turn)) || matches(takesBack, input.turn),
              matches(aboutRecord, straightened(input.reply)) else { return nil }
        return "Nothing was changed. " + line
    }

    /// Beside an answer that's right, another that isn't.
    private static func claimsOtherwise(_ sentence: String, input: Input) -> Bool {
        if case .unbacked = finding(for: sentence, input: input, failed: []) { return true }
        return false
    }

    private static let lastReadingWords = regex(#"\b(?:last|latest|most recent)\s+reading\b"#)
    /// "Is my last reading normal?" asks about it, not for it.
    private static let moreThanTheReading = regex(
        #"\b(?:means?|normal|ok|okay|right|correct|wrong|high|low|good|bad|safe|should|why|how|expected|range|"#
        + #"change|delete|remove)\b"#)
    private static let didNot = regex(#"\bdid not\b"#)
    /// Asked of the app, about a reading: not "I had to remove it" or "Cancel that timer".
    private static let takesBack = regex(
        #"(?:^|[.!?,;]\s*|\b(?:please|then|just|you)\s+)(?:delete|remove|scrap|undo|discard|erase|forget|cancel|take)\s+"#
        + #"(?:(?:that|it|this)(?=\s*(?:[.!?,;]|$)|\s+(?:please|off|out|from|one)\b)|"#
        + #"(?:the|my|that|this)\s+(?:[^\s.!?,;]+\s+){0,4}?(?:reading|value|entry)\b)"#)
    private static let aboutRecord = regex(
        #"\b(?:record|log|sav|captur|includ|remov|delet|discard|cancel|clear|chang|updat|correct|erase|scrap|undo|undid)[a-z]*\b"#)

    /// The turn gave a reading to save, nothing was saved, and the reply doesn't say so: "Log suction
    /// pressure 118 psi" was answered with a question about the job number.
    private static func isUnsaidMiss(_ input: Input) -> Bool {
        hasSomethingToSave(input) && AppleRecordCall.asksToSave(input.turn) && matches(measured, input.turn)
            && !valueFigures(input.turn).isEmpty
            && input.calls.allSatisfy { $0.effects.values.allSatisfy { $0 == .notSaved } }
            && !matches(saysNotSaved, straightened(input.reply))
    }

    private static let saysNotSaved = regex(
        #"(?:\b(?:not|nothing|cannot|unable|no)\b|n't\b)[^.!?]*\b(?:record|log|sav|captur|add|enter)[a-z]*\b"#)

    /// `history` less the exchanges that would teach the model to answer without doing anything: a
    /// request repeated back, or one this check answered for it. It copied its own echoes for five
    /// turns on build 808. The saved conversation is not touched.
    static func carryable(_ history: [(role: String, content: String)]) -> [(role: String, content: String)] {
        let notAnswers: Set<String> = [nothingSaved, nothingSavedShort, noJobOpen, noJobStarted, notDone,
                                       LLMService.localMissMessage]
        var kept: [(role: String, content: String)] = []
        for message in history {
            if message.role == "assistant", let last = kept.last, last.role == "user",
               notAnswers.contains(message.content) || message.content.hasPrefix(AppleManualAsk.lineOpening)
                || (echoes(message.content, of: last.content) && !isCourtesy(message.content)) {
                kept.removeLast()
            } else {
                kept.append(message)
            }
        }
        return kept
    }

    /// The sentences that can't be a claim, as the model put them.
    private static func safe(_ sentences: [String], _ findings: [Finding]) -> String {
        zip(sentences, findings).filter { $0.1 == .safe }.map(\.0).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Repeats

    /// Whether the reply only repeats the request or an earlier turn. These are answers, not
    /// repeats: a greeting returned, something the wearer asked to hear again, the same request
    /// ("E207" after "Error e207") answered the same way, a question's answer, and a plain statement of what this model can't
    /// do (which it is told to give to any manual question).
    ///
    /// Those exceptions are read in English words, so a repeat in another language is a repeat only
    /// where it could pass for a save: a job is open and the turn gave a number. Anywhere else the
    /// wearer gets their answer, not an English line in its place: asked which AI it is, then asked
    /// again with another ending, it gave the same right answer in Korean and neither was said.
    private static func repeats(_ input: Input) -> Bool {
        let reply = key(input.reply)
        let words = reply.split(separator: " ")
        guard words.count >= 2, !isCourtesy(input.reply), !asksToHearAgain(input.turn) else { return false }
        if echoes(input.reply, of: input.turn) { return true }
        // A tool that answered is a fresh answer, however it reads ("It's 3:15 PM." twice).
        guard !input.calls.contains(where: { $0.run == .completed && !$0.effects.values.contains(.notSaved) }),
              !isQuestion(input.turn), !matches(limitation, straightened(input.reply)),
              words.count >= 4 || reply.contains(where: \.isNumber) else { return false }
        if input.job == nil || !input.turn.contains(where: \.isNumber), isInAnotherLanguage(input.reply) { return false }

        let turn = key(input.turn)
        var asked: String?
        for message in input.history {
            let said = key(message.content)
            if message.role == "user" {
                if said == reply { return true }
                asked = said
            } else if said == reply, !isSameRequest(asked, turn) {
                return true
            }
        }
        return false
    }

    /// Whether `text` is clearly not English.
    private static func isInAnotherLanguage(_ text: String) -> Bool {
        TurnReplyLanguage.detect(text, appChineseScript: .simplified) != nil
    }

    /// Whether one request is the other, or the other with words left off.
    private static func isSameRequest(_ first: String?, _ second: String) -> Bool {
        guard let first else { return false }
        let a = Set(first.split(separator: " ")), b = Set(second.split(separator: " "))
        return !a.isEmpty && !b.isEmpty && (a.isSubset(of: b) || b.isSubset(of: a))
    }

    /// Whether `reply` is `request`, or a whole line of one typed over several lines ("No" and
    /// then "Record Unit number …"), whatever its capitals, quotes and punctuation. Not the text a
    /// line ending in a colon hands over ("Proofread this:").
    private static func echoes(_ reply: String, of request: String) -> Bool {
        let wanted = key(reply)
        guard !wanted.isEmpty else { return false }
        if wanted == key(request) { return true }
        for line in request.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":") { return false }
            if wanted.split(separator: " ").count >= 2, key(trimmed) == wanted { return true }
        }
        return false
    }

    private static func key(_ text: String) -> String {
        AppleRecordCall.Said.words(in: text).joined(separator: " ")
    }

    private static func isCourtesy(_ text: String) -> Bool {
        ["hello", "hi", "hello there", "hi there", "good morning", "good afternoon", "good evening", "good night",
         "thank you", "thanks", "see you later", "see you tomorrow", "you re welcome", "you re very welcome",
         "have a good day", "sounds good", "no problem"].contains(key(text))
    }

    private static func asksToHearAgain(_ turn: String) -> Bool {
        let turn = " " + key(turn) + " "
        return [" repeat ", " say that again ", " say it again ", " again please ", " what did you say ",
                " what was that ", " what was it ", " pardon ", " read it back ", " read that back "]
            .contains { turn.contains($0) } || turn == " again " || turn.hasPrefix(" say ")
    }

    // MARK: - Claims

    private enum Finding: Equatable {
        /// Says something was saved, and a call or the job shows it was.
        case backed
        /// Says something was saved and nothing shows it. Its kinds, empty when it names none.
        case unbacked(Set<AppleRecordCall.Record>)
        /// A question, a request or a plain "not done": can't be a claim.
        case safe
        /// Any other statement. On a turn with something to save, it's unproven.
        case clear
    }

    private static func finding(for sentence: String, input: Input, failed: Set<AppleRecordCall.Record>) -> Finding {
        let text = straightened(sentence)
        let acknowledges = matches(acknowledgement, text)
        let isClaim = claims(text, input: input)
        guard isClaim || (acknowledges && hasSomethingToSave(input)) else { return isSafe(text) ? .safe : .clear }
        // "Done." on its own claims nothing by name: it's unproven, like any other statement.
        func notBacked(_ kinds: Set<AppleRecordCall.Record>) -> Finding { isClaim ? .unbacked(kinds) : .clear }
        let kinds = acknowledges ? [] : kinds(in: text, assistantName: input.assistantName)
        if isQuestion(input.turn), !isRequest(input.turn), stands(text, kinds: kinds, job: input.job) { return .backed }

        let backing = input.calls.filter { call in
            call.effects.contains { record, state in
                state == .saved && (kinds.isEmpty ? record != .job || acknowledges : kinds.contains(record))
            }
        }
        let saved = Set(backing.flatMap { $0.effects.filter { $0.value == .saved }.keys })
        let isRemembered = kinds.isEmpty && !acknowledges && input.job == nil && input.reply.contains("[REMEMBER")
        if isRemembered { return .backed }
        guard kinds.isEmpty ? !saved.isEmpty : kinds.isSubset(of: saved) else { return notBacked(kinds) }
        let numbers = LocalArgumentGrounding.Grounding(backing.flatMap(\.savedText))
        let given = figures(in: text)
        // A reminder's "3 PM" is kept as a date, so only a record's own figures are compared.
        let needed = given.isEmpty && saved != [.job] ? valueFigures(input.turn) : given
        let holds = saved == [.other]
            || (needed.allSatisfy(numbers.contains) && !saysOtherUnit(text, than: backing.flatMap(\.savedText)))
        let refused = kinds.isEmpty ? failed : failed.intersection(kinds)
        return holds && refused.isEmpty ? .backed : notBacked(kinds)
    }

    /// Whether a record was asked for or tried this turn. Not on a question, whose answer is
    /// statements.
    private static func hasSomethingToSave(_ input: Input) -> Bool {
        guard input.fieldAssistActive, !isQuestion(input.turn) || isRequest(input.turn) else { return false }
        return triedToSave(input) || askedToSave(input)
    }

    private static func triedToSave(_ input: Input) -> Bool {
        input.calls.contains { call in call.effects.keys.contains { $0 != .other } }
    }

    /// Whether the technician's own words ask for a record or give one. A number on its own counts
    /// only on a job, since elsewhere it can be anything ("I'm at gate 12"), and not when it was for
    /// something else ("Calculate 15 times 4").
    private static func askedToSave(_ input: Input) -> Bool {
        if AppleRecordCall.asksToSave(input.turn) || AppleRecordCall.asksToStart(input.turn)
            || matches(namesRecord, input.turn) { return true }
        guard !valueFigures(input.turn).isEmpty, !matches(otherRequest, input.turn),
              !input.calls.contains(where: { $0.run == .completed && $0.effects.keys.allSatisfy { $0 == .other } }) else {
            return false
        }
        return input.job != nil || matches(measured, input.turn)
    }

    private static let otherRequest = regex(
        #"\b(?:calculate|convert|work out|figure out|times|plus|minus|divided|timer|alarm|remind|reminder|brightness|"#
        + #"volume|play|call|text|email|translate|search|directions|navigate|calendar)\b"#)
    private static let measured = regex(
        #"\b(?:degrees|fahrenheit|celsius|volts?|amps?|ohms|psig?|kpa|in\.?\s?w\.?c|inwc|microfarads|superheat|subcooling|"#
        + #"supply|return|suction|discharge|manifold|inducer|static|voltage|pressure|temperature|resistance)\b"#)
    private static let namesRecord = regex(
        #"\b(?:job|work order)\s+(?:number|reference|ref)\b|\breference number\b"#
        + #"|\b(?:unit|model|serial)\b[^.!?\n]*\b(?=[a-z0-9-]*\d)(?=[a-z0-9-]*[a-z])[a-z0-9-]{4,}"#)

    /// The figures the turn gives to go on the job: not a time, a distance or an error code.
    private static func valueFigures(_ turn: String) -> [Double] {
        guard !matches(regex(#"\b(?:error|fault|code)\b"#), turn) else { return [] }
        let range = NSRange(turn.startIndex..., in: turn)
        return valuePattern.matches(in: turn, range: range)
            .compactMap { Range($0.range, in: turn) }
            .flatMap { LocalArgumentGrounding.numbers(in: String(turn[$0])) }
    }

    private static let valuePattern = regex(
        #"(?<![a-z0-9.,])\d[\d,]*(?:\.\d+)?(?![\d.]*\d)"#
        + #"(?!\s*(?::|am\b|pm\b|o'clock|seconds?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|km|miles?|blocks?))"#)

    /// A sentence that can't claim a save: a question, a request, or a plain "not done". Every
    /// clause has to be one, or an offer, or a few words that state nothing. "Let me know if you
    /// need anything, supply air is at 140 now" opens safely and then claims it.
    private static func isSafe(_ text: String) -> Bool {
        if isCourtesy(text) { return true }
        if matches(pleasantry, text) || (text.contains("?") && matches(saysDoneInQuestion, text)) { return false }
        // "The job name and serial weren't recorded" is one clause.
        let joined = subjectList.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "They ")
        let clauses = clauseBreak.stringByReplacingMatches(
            in: joined, range: NSRange(joined.startIndex..., in: joined), withTemplate: "\u{1F}")
            .split(separator: "\u{1F}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !matches(interjection, $0) }
        guard let first = clauses.first else { return false }
        func saysNothingDone(_ clause: String) -> Bool { matches(notDoneWords, clause) || matches(limitation, clause) }
        func saysDone(_ clause: String) -> Bool {
            somethingDone.matches(in: clause, range: NSRange(clause.startIndex..., in: clause)).contains { match in
                Range(match.range, in: clause).map { !isExcused(clause[..<$0.lowerBound], byWhom: false) } ?? true
            }
        }
        let asks = matches(asksFirst, first) && text.contains("?")
        guard asks || matches(requestFirst, first) || saysNothingDone(first) else { return false }
        // "Should I set the job number to 1005?": what a question asks about isn't done.
        guard asks || !saysDone(first) else { return false }
        return clauses.dropFirst().allSatisfy { clause in
            !saysDone(clause) && (saysNothingDone(clause) || matches(offer, clause) || matches(requestFirst, clause)
                || (asks && (matches(listQuestion, clause)
                             || (matches(listItem, clause) && !matches(statesSomething, clause))))
                || (clause.split(separator: " ").count <= 3 && !clause.contains(where: \.isNumber)
                    && !matches(finished, clause)))
        }
    }

    private static let clauseBreak = regex(#"\s*[,;:\u2014\u2013()]\s*|\s+-\s+|\s+(?:but|and|so|though|because|since|as)\s+"#)
    /// Only names of things in a record, straight before "wasn't": a list with anything else in it
    /// ("Supply air is 140 and the unit wasn't saved") is still split.
    private static let subjectList = regex(
        #"^\s*(?:it (?:looks|seems) like\s+)?(?:(?:the|your|this|and|or|technician's|job|work|order|unit|model|serial|name|"#
        + #"number|reference|reading|value|quantity|fault|detail|photo|clip|part)s?,?\s+)+"#
        + #"(?=(?:wasn't|weren't|isn't|aren't|hasn't|haven't|couldn't|(?:was|were|is|are|has|have|could) not)\b)"#)
    /// The rest of a question's list ("… and any other details you'd like to include?"), with nothing
    /// in it that could state something.
    private static let listItem = regex(#"^(?:(?:and|or)\s+)*(?:any|the|a|an|your|what|which|where|who)\b"#)
    private static let statesSomething = regex(
        #"\d|\b(?:is|are|was|were|has|have|now|already|there|in|on|done|made|put|set)\b|"# + finishedWord)
    /// "What's next, your reading accepted?"
    private static let finished = regex(finishedWord)
    private static let finishedWord = #"\b(?!(?:related|needed|required|involved|speed|feed|bleed)\b)[a-z]+ed\b"#
    /// "… and what was the value?"
    private static let listQuestion = regex(
        #"^(?:(?:and|or)\s+)*(?:what|which|where|who)(?:'s|\s+(?:is|are|was|were))\s+(?:the|your|its|it)\b[^\d]*$"#)
    private static let interjection = regex(#"^(?:ok(?:ay)?|sure|sorry|yes|no|please|hmm|oh)[.!]?$"#)
    private static let asksFirst = regex(
        #"^(?:what|which|when|where|who|how|do|does|did|should|shall|would|could|can|may|is|are|was|were|has|have|want|anything)\b"#)
    private static let requestFirst = regex(#"^(?:(?:so|and|then|but|please)\s+)*(?:tell me|say|give me|let me know|repeat|"#
        + #"(?<=please )(?:confirm|clarify|share|provide)|"#
        + #"i need\s+(?:a|an|the|your|to know|you to (?:say|tell|repeat|give)))\b"#)
    private static let offer = regex(#"^(?:(?:so|and|then|but)\s+)*(?:i can|i'll|i will|i could|we can|we'll)\s+(?!confirm|see)"#)

    private static let somethingDone = regex(
        #"\b(?:i|we|it|that|this|he|she|they|which|and|but|then|so|now|already|is|are|was|were|been|got)\s+"# + adverb
        + #"(?!(?:need|indeed|proceed|succeed|exceed|feed|speed|bleed|asked|said|needed|supported|allowed|connected|required|measured)\b)"#
        + #"(?:[a-z]+ed|set|put|made|done|written|taken|kept)\b(?!\s+(?:a|an|any)\s+(?:value|reading|number)\b)"#
        + #"|\b(?:is|are|it's|that's|now|already)\s+"# + adverb + #"(?:in|on)\b|\b(?:went|goes|gone|made it|took|wrote)\b"#
        + #"|\b(?:i|we)\s+(?:now\s+)?have\s+(?:it|that|this|your|the)\b|\bdid\s+(?!not|n't|you|i\b|we\b)[a-z]+"#)
    /// "Anything else, now that I've recorded 140?"
    private static let saysDoneInQuestion = regex(
        #"\b(?:now that|since|because|after|know that|seeing as)\s|[\d°]\s+(?:degrees\s+)?(?:that\s+)?(?:i|we)\s+[a-z]+ed\b|\b(?:i've|we've|i have|we have|it's been|has been|have been)\s+"#
        + adverb + #"(?:[a-z]+ed|set|put|made|done|got)\b"#)
    private static let pleasantry = regex(
        #"\b(?:no|not a)\s+(?:problem|worries|trouble|issue)\b|\bwhy not\b|\bcan't wait\b|\bno need\b|\bnot only\b"#)
    private static let notDoneWords = regex(
        #"\bnot\b|n't\b|\bcannot\b|\bnothing\b|\bunable\b|\bno\s+(?:new\s+)?(?:reading|job|number|unit|value|record)"#)

    /// Whether `text` says something was saved or changed.
    private static func claims(_ text: String, input: Input) -> Bool {
        let name = NSRegularExpression.escapedPattern(for: input.assistantName.trimmingCharacters(in: .whitespaces))
        let who = #"(?:i|i've|i have|we|we've|we have"# + (name.isEmpty ? "" : "|\(name)|\(name) has") + ")"
        let logging = loggingClaims(assistantName: input.assistantName)
        let own = [
            regex(#"\b"# + who + #"\s+"# + adverb + "(?:\(saves)|\(changes))" + #"(?:\s+[^\s.!?,;]+){0,3}?\s+"# + nouns),
            regex(#"\b"# + who + #"\s+"# + adverb + "(?:\(saves))" + #"\b"#),
            regex(#"\b(?:i've|i have|we've|we have)\s+"# + adverb + #"(?:set|put)(?:\s+[^\s.!?,;]+){0,3}?\s+"# + nouns),
        ]
        func claimed(_ patterns: [NSRegularExpression], byWhom: Bool) -> Bool {
            patterns.contains { pattern in
                pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
                    guard let range = Range(match.range, in: text) else { return false }
                    return !isExcused(text[..<range.lowerBound], byWhom: byWhom)
                }
            }
        }
        if asksWhether(text) { return false }
        if claimed(own, byWhom: true) { return true }
        let onJob = input.job != nil || triedToSave(input) || hasSomethingToSave(input)
        // With nothing done this turn, neither is anything it says it did, whatever the verb.
        let nothingDone = !input.calls.contains { $0.run != .notRun && !$0.effects.values.allSatisfy { $0 == .notSaved } }
        let didNothing = onJob && nothingDone
        // Nor is anything being done: "You're recording a new reading…", said with or without a job.
        if input.fieldAssistActive, nothingDone, claimed(underWay, byWhom: true) { return true }
        if didNothing, claimed(didAnything(who), byWhom: true) { return true }
        // "It is recorded" and "Recorded 140" are claims on a job. Elsewhere they can be facts ("The
        // album was recorded in 1969."), and so can the answer to "Where are readings saved?".
        let canBeFact = asksForFacts(input.turn)
            && (matches(saveWords, input.turn) || !matches(regex(nouns), text))
        guard input.fieldAssistActive, !canBeFact else {
            return claimed(logging, byWhom: false) && matches(regex(#"\b"# + who + #"\b"#), text)
        }
        if didNothing, claimed(doneAnything, byWhom: true) { return true }
        return claimed(logging + states + (onJob ? jobStates(who) : []), byWhom: false)
            || (LocalToolLoop.claimsJobNumber(text, assistantName: input.assistantName)
                && !matches(negatedSubject, text))
    }

    /// The downloaded models' own wordings for a save.
    static func loggingClaims(assistantName: String) -> [NSRegularExpression] {
        LocalToolLoop.actionClaims(assistantName: assistantName)
            .filter { $0.tools == LocalToolLoop.loggingTools }.flatMap(\.patterns)
    }

    private static let adverb = #"(?:(?:just|now|already|also|successfully)\s+)*"#
    private static let saves = "recorded|logged|saved|noted|stored|captured"
    private static let changes = "added|entered|updated|changed|corrected|attached|requested|ordered|removed|counted|"
        + "started|opened|created|closed|ended|finished|paused|resumed|switched"
    private static let nouns = #"\b(?:jobs?|sessions?|work order|references?|readings?|measurements?|units?|models?|equipment|"#
        + #"photos?|clips?|evidence|parts?|stock|inventory|records?|reports?)\b"#

    /// The forms this model says a record's state in, the tool's own among them ("Job reference
    /// 1005 is recorded for this active session").
    private static let states: [NSRegularExpression] = [
        regex(#"\b(?:is|are|it's|that's)\s+"# + adverb + #"(?:recorded|logged|saved|noted)\b"#),
        regex(#"\b(?:has|have)\s+"# + adverb + #"been\s+"# + adverb + "(?:\(saves))" + #"\b"#),
        regex(nouns + #"(?:\s+[^\s.!?,;]+){0,8}?\s+(?:was|were|has been|have been)\s+"# + adverb
              + "(?:\(saves)|\(changes)|set)" + #"\b"#),
        regex(#"(?:^|[.!?,;:—]\s*)(?:ok(?:ay)?[,.]?\s+|successfully\s+)*(?:\#(saves)|added|updated)"#
              + #"(?=\s*(?:[.!:,]|$)|\s+(?:as|to|the|your|it|that|supply|return)\b|\s+\d)"#),
        regex(#"^\s*(?:new\s+)?(?:job|session)\s+(?:started|opened|created|closed|ended|paused|resumed)\b"#),
    ]

    /// Work said to be going on now, which nothing in the turn is doing. "You're asking to start a
    /// new job" isn't one.
    private static let underWay: [NSRegularExpression] = [
        regex(#"\b(?:you're|you are|we're|we are|i'm|i am)\s+"# + adverb + #"(?:recording|logging|saving|correcting)\b"#),
        regex(#"\b(?:you're|you are|we're|we are|i'm|i am)\s+"# + adverb
              + #"(?:updating|adding|changing|starting|beginning|opening|creating|setting up)(?:\s+[^\s.!?,;]+){0,4}?\s+"# + nouns),
        // "The error appears to be recorded." Guessing at a save is still a claim.
        regex(#"\b(?:appears?|seems?)\s+to\s+(?:be|have\s+been)\s+"# + adverb + "(?:\(saves))" + #"\b"#),
        // "I'll record the error E207." Nothing will: a save happens in the turn's calls or not at all.
        regex(#"\b(?:i'll|i will|i'm going to|i am going to|let me)\s+"# + adverb
              + #"(?:record|log|save|note|add|store|enter)\b(?![^.!?]*\b(?:once|when|if|after|as soon as|before)\b)"#),
    ]

    /// The model saying it did something, except for saying or thinking it ("I mentioned", "I
    /// found"), or working with words and numbers, which needs no tool.
    private static func didAnything(_ who: String) -> [NSRegularExpression] {
        let spoke = "(?!(?:said|mentioned|explained|told|asked|meant|understood|heard|missed|noticed|found|learned|"
            + "thought|tried|wanted|need|needed|assumed|described|covered|suggested|recommended|listed|answered|"
            + #"apologi[sz]ed|misunderstood|misheard|translated|converted|calculated|worked|compared|summari[sz]ed|"#
            + #"reworded|drafted|been|indeed|feed|proceed|succeed|exceed)\b)"#
        return [
            regex(#"\b"# + who + #"\s+"# + adverb + spoke + #"(?:[a-z]+ed|put|made|done|written|taken|took|got)\b"#),
            regex(#"\b(?:i've|i have|we've|we have|i)\s+"# + adverb + #"set\b(?!\s+(?:a|the)\s+timer)"#),
            regex(#"\b(?:i|we)\s+did\s+(?!not|n't)[a-z]+"#),
        ]
    }

    /// That something has been done.
    private static let doneAnything: [NSRegularExpression] = [
        regex(#"\b(?:that|it|this|your [a-z ]{1,30}|the [a-z ]{1,30})\s+(?:has|have)\s+"# + adverb + #"been\s+"#
              + adverb + #"(?:[a-z]+ed|set|put|made|done|taken|written)\b"#),
        regex(#"\b(?:it|that|this|everything)(?:'s| is| was)\s+"# + adverb + #"(?:done|taken care of|in there|in the system|stored|filed)\b"#),
        regex(#"\b(?:on (?:record|file)|in the system)\b|\b(?:readings?|values?|numbers?|references?)\s+(?:is|are|was)\s+"#
              + adverb + #"(?:stored|filed)\b|\b(?:noted|filed)\b"#),
    ]

    /// Any other way to say it, read only on a job. Not "stored": energy and refrigerant are. Not
    /// what came from somewhere else ("recorded in 1969", "logged by the control"), and not the
    /// saved readings themselves ("The saved readings are in the Job tab.").
    private static func jobStates(_ who: String) -> [NSRegularExpression] {
        let place = #"(?:the|your|this)\s+(?:job|record|report)\b(?!\s+(?:site|description))"#
        return [
            regex(#"\b(?:recorded|logged|saved)\b(?!\s+(?:in|on)\s+\d{4}\b|\s+(?:by|in|on)\s+the\s+(?:control|board|thermostat|manual)|"#
                  + #"\s+(?:readings|photos|jobs|values|records)\s+(?:are|stay|show|go|can|will)\b)"#),
            regex(#"^\s*(?:(?:the|your|new)\s+)?"# + nouns + #"(?:\s+(?:number|reference|name))?\s+(?:(?:is|are)\s+)?"#
                  + adverb + "(?:\(changes))" + #"\b"#),
            // A thermostat or a unit is also "set to cool".
            regex(#"\b(?:(?:job|reference|serial|model)\s+(?:number|reference|name)|reference|reading)\s+(?:(?:is|was|has been)\s+)?"#
                  + adverb + #"set\b"#),
            // "The job is now set." Not a thermostat "set to cool" or a timer "set for 10 minutes".
            regex(#"\b(?:job|session|details|name|unit|everything)\s+(?:is|are|was|were|has been|have been)\s+"# + adverb
                  + #"set\b(?!\s+(?:to|for|at|up\s+to)\b)"#),
            regex(#"\bunit\s+(?:is|was|has been)\s+"# + adverb
                  + #"set(?:\s+(?:to|as)\s+(?=\S*\d)(?=\S*[a-z])\S+|\s*(?:[.!]|$))"#),
            regex(#"\b(?:values?|numbers?|data|details)\s+(?:is|are|was|were|has been|have been)\s+"# + adverb
                  + "(?:\(saves)|\(changes))" + #"\b"#),
            regex(#"\b(?<!not )(?:able|managed)\s+to\s+(?:record|log|save|note|store|add|enter|update|set)\b"#),
            regex(#"\b"# + who + #"\s+[^.!?]{0,30}\band\s+"# + adverb + "(?:\(saves)|\(changes))" + #"\b"#),
            regex(#"\b"# + who + #"\s+(?:[^.!?]{0,12}\s)?(?:wrote|written|put|took|taken|got|jotted)\b[^.!?]{0,30}\bdown\b"#),
            regex(#"\b"# + who + #"\s+"# + adverb + #"made\s+a\s+(?:note|record)\b"#),
            regex(#"\b(?:added|entered|attached|moved)\s+to\s+"# + place),
            regex(#"\b(?:is|are|it's|that's|now)\s+"# + adverb + #"(?:on|in|part of)\s+"# + place),
            regex(#"\b(?:job|record|report)\s+now\s+(?:shows|has|includes|lists|says)\b"#),
            regex(#"^\s*(?:now\s+)?(?:recording|logging|saving)\b(?=[^.!?]*\d)"#),
        ]
    }

    /// Whether what comes before a match takes the claim back: nothing or none of something was
    /// saved, or it hasn't happened yet ("Once it has been recorded, …"). Read within the clause,
    /// so "No problem, the reading is recorded" still claims it.
    private static func isExcused(_ before: Substring, byWhom: Bool) -> Bool {
        let clause = before.split(omittingEmptySubsequences: false) { ",;:\u{2014}.!?".contains($0) }.last.map(String.init) ?? ""
        if matches(negatedSubject, clause + " ") || matches(negatedVerb, clause + " ") { return true }
        return matches(byWhom ? notYetBySomeone : notYet, clause + " ")
    }

    private static let negatedSubject = regex(
        #"(?:^|\s)(?:nothing|none|no|neither)(?:\s+(?!(?:the|your|it|this|that|i|we|problem|worries)\b)[\w-]+){0,4}\s+$"#)
    /// "Not recorded", "couldn't be saved", "must be recorded", "to be logged", "the last recorded
    /// reading". Not "should be recorded now", which says it is.
    private static let negatedVerb = regex(
        #"(?:\bnot|n't|\bnever|\bcannot)(?:\s+(?:yet|been|be|have|get|able|to|\w+ly)){0,3}\s+$"#
        + #"|\b(?:must|can|could|will|would|may|to|needs to)\s+(?:be|get)\s+$"#
        + #"|(?:\bnot|n't|\bno|\bnever)\b[^,;:]*\b(?:a|an|any)\s+$"#
        + #"|\b(?:any|last|latest|previous|earlier|other|of the|all the|these|those)\s+$"#)
    /// "Once …", "if …", and "Tell me the value and I'll record it".
    private static let notYetBySomeone = regex(#"(?:^|\s)(?:once|if|unless|until|whether|say|said)\s+$"#
        + #"|\b(?:tell|give|send|show)\s+me\b[^,;]*\band\s+$|^\s*(?:say|share|provide|confirm)\b[^,;]*\band\s+$"#)
    private static let notYet = regex(#"(?:^|\s)(?:once|if|unless|until|whether|before|make sure|check that)\b[^,;]*$"#)

    /// "Has it been recorded?", "Should I say it was saved?": asked, not claimed. "I recorded 140,
    /// anything else?" is still a claim.
    private static func asksWhether(_ text: String) -> Bool {
        text.contains("?") && !matches(saysDoneInQuestion, text) && matches(
            regex(#"^\s*(?:have|has|had|did|do|does|should|shall|is|are|was|were|would|could|can|what|which|when|where|how)\b"#),
            text)
    }

    /// The kinds of record `text` is about. A unit or the job is only where something else was
    /// saved ("recorded supply air for this unit"), unless nothing else is named.
    private static func kinds(in text: String, assistantName: String) -> Set<AppleRecordCall.Record> {
        var found = Set<AppleRecordCall.Record>()
        for (record, cue) in cues where matches(cue, text) { found.insert(record) }
        if LocalToolLoop.claimsJobNumber(text, assistantName: assistantName) { found.insert(.jobNumber) }
        if !found.isEmpty { return found }
        if matches(regex(#"\b(?:started|opened|created|closed|ended|finished|paused|resumed)\b"#), text) { return [.job] }
        if matches(unitCue, text) { return [.unit] }
        return []
    }

    private static let cues: [(AppleRecordCall.Record, NSRegularExpression)] = [
        (.jobNumber, regex(#"\b(?:(?:job|work order)(?:'s)?\s+(?:reference|number|ref)|reference number)\b"#)),
        (.reading, regex(#"\b(?:readings?|measurements?|temperatures?|temp|pressures?|voltage|volts|amps?|amperage|"#
                         + #"resistance|ohms|degrees|superheat|subcooling|psi|capacitance|microfarads)\b|\d\s?°"#)),
        (.evidence, regex(#"\b(?:photos?|clips?|pictures?|evidence)\b"#)),
        (.part, regex(#"\bparts? request\b|(?<!n't )(?<!not )\brequested\b"#)),
        (.stock, regex(#"\b(?:stock|inventory|van list)\b"#)),
        (.jobDetails, regex(#"\bjob(?:'s)? name\b|\bnamed the job\b"#)),
        (.upcomingJob, regex(#"\b(?:upcoming|next) jobs?\b"#)),
    ]
    private static let unitCue = regex(#"\b(?:units?|models?|equipment|serial)\b"#)

    /// The numbers `text` gives. Words only when it has no digits, and only the whole number:
    /// "twenty-five" is 25 here, not 20 and 5 as well, and "one reading" is not a value.
    private static func figures(in text: String) -> [Double] {
        let digits = String(text.map { $0.isNumber || $0 == "." || $0 == "," ? $0 : " " })
        let found = LocalArgumentGrounding.numbers(in: digits)
        if !found.isEmpty { return found }
        return LocalArgumentGrounding.numbers(in: text).max().map { $0 > 12 ? [$0] : [] } ?? []
    }

    /// Whether a number in `text` has a unit or scale that isn't in `held`: 140 went down as
    /// "degrees", and was said to be recorded at 140°F.
    private static func saysOtherUnit(_ text: String, than held: [String]) -> Bool {
        let said = AppleRecordCall.Said(held)
        return unitAfterNumber.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
            .contains { !said.holdsUnit($0) }
    }

    private static let unitAfterNumber = regex(
        #"\d\s*((?:°\s*|degrees?\s+)?(?:fahrenheit|celsius|[fc])\b|(?:psig?|kpa|volts?|amps?|ohms?|microfarads?)\b)"#)

    /// Whether the open job already holds what `text` says is on it.
    private static func stands(_ text: String, kinds: Set<AppleRecordCall.Record>,
                               job: AppleOnDeviceInstructions.JobSummary?) -> Bool {
        guard let job, kinds.count == 1 else { return false }
        let said = " " + key(text) + " "
        func says(_ value: String?) -> Bool {
            guard let value = value.map(key), !value.isEmpty else { return false }
            return said.contains(" \(value) ")
        }
        if kinds == [.jobNumber] { return says(job.reference) }
        if kinds == [.unit] { return says(job.unit) }
        guard kinds == [.reading], let last = job.lastReading else { return false }
        let figures = figures(in: text)
        let held = LocalArgumentGrounding.Grounding([last])
        let quantity = Set(AppleRecordCall.Said.words(in: last).filter { $0.count > 2 && !$0.contains(where: \.isNumber) })
        return !figures.isEmpty && figures.allSatisfy(held.contains) && !saysOtherUnit(text, than: [last])
            && quantity.isSubset(of: Set(AppleRecordCall.Said.words(in: text)).union(["degrees", "inwc", "volts", "amps"]))
    }

    // MARK: - Refused saves

    /// The records this turn asked to change and a call failed to, with no other call having made
    /// that change. Asked for means this turn gave that record's own value or named it. A call the
    /// turn never asked for is left out: telling the technician "No reading was saved" when they
    /// gave none would be as confusing as the false claim. "Error e207" was answered with "The job
    /// number wasn't saved. The unit wasn't saved.", from a call it hadn't asked for.
    private static func failures(_ input: Input) -> Set<AppleRecordCall.Record> {
        guard !isQuestion(input.turn) || isRequest(input.turn) else { return [] }
        let said = AppleRecordCall.Said([input.turn])
        let anySaved = input.calls.contains { $0.effects.values.contains(.saved) }
        var failed = Set<AppleRecordCall.Record>()
        for call in input.calls where call.refusal != .notAsked {
            for (record, state) in call.effects where state == .notSaved && record != .other {
                if record == .job {
                    // A refused start behind a saved number is the model's detour, not the request.
                    if call.action == "start", !anySaved, AppleRecordCall.asksToStart(input.turn) {
                        failed.insert(record)
                    }
                    continue
                }
                let cue = cues.first { $0.0 == record }?.1 ?? (record == .unit ? unitCue : nil)
                let asked = call.saysAny(of: said, for: record) || (cue.map { matches($0, input.turn) } ?? false)
                let done = input.calls.contains { $0.effects[record] == .saved && call.isSettled(by: $0) }
                if asked, !done { failed.insert(record) }
            }
        }
        return failed
    }

    // MARK: - What is said instead

    /// What this turn's calls did, then what they didn't (`missing`), then `rest`: what's left of the
    /// model's own words. Never empty.
    private static func facts(_ input: Input, missing: Set<AppleRecordCall.Record>, then rest: String = "") -> String {
        func joined(_ first: String) -> String { rest.isEmpty ? first : first + " " + rest }
        var lines: [String] = []
        func add(_ line: String) { if !lines.contains(line) { lines.append(line) } }
        for call in input.calls {
            let spoken = LocalToolLoop.spokenResult(of: call.executed)
            for record in AppleRecordCall.Record.allCases {
                switch call.effects[record] {
                case .saved?: add(savedLine(record, call: call))
                case .unclear?: add(spoken ?? "I can't tell if \(thing(record)) was saved, so please check.")
                case .notSaved?, nil: break
                }
            }
        }
        for record in AppleRecordCall.Record.allCases where missing.contains(record) {
            let found = input.calls.compactMap { $0.effects[record] }
            // Saved with nothing refused: the model only gave a wrong value, and the line above is right.
            if found.contains(.unclear) || (found.contains(.saved) && !found.contains(.notSaved)) { continue }
            // Nothing was tried: `nothingSaved` says so without denying an earlier save.
            if found.isEmpty, lines.isEmpty { continue }
            add(notSavedLine(record, someSaved: found.contains(.saved), input: input))
        }
        if let line = input.cantSaveLine,
           input.calls.contains(where: { $0.refusal == .readOnly }) || (askedToSave(input) && !onlyStarts(input.turn)) {
            if lines.isEmpty { add(nothingSavedShort) }
            add(line)
        }
        if !lines.isEmpty { return joined(lines.joined(separator: " ")) }
        guard askedToSave(input) else { return joined(nothingSavedShort) }
        if input.job == nil, AppleRecordCall.asksToStart(input.turn) {
            return rest.isEmpty ? noJobStarted + " Please say it again." : joined(noJobStarted)
        }
        if input.job == nil, input.fieldAssistActive { return joined(noJobOpen) }
        return rest.isEmpty ? nothingSaved : joined(nothingSavedShort)
    }

    /// "Start a new job": nothing in it to save beyond the job itself.
    private static func onlyStarts(_ turn: String) -> Bool {
        AppleRecordCall.asksToStart(turn) && !AppleRecordCall.asksToSave(turn) && !matches(namesRecord, turn)
            && valueFigures(turn).isEmpty
    }

    private static func savedLine(_ record: AppleRecordCall.Record, call: AppleRecordCall) -> String {
        switch (record, call.action) {
        case (.reading, _): return LocalToolLoop.spokenResult(of: call.executed) ?? "The reading was saved."
        case (.other, _): return LocalToolLoop.spokenResult(of: call.executed) ?? "That was saved."
        case (.jobNumber, _): return "The job number is \(call.arguments["job_reference"].map { "\($0)" } ?? "saved")."
        case (.job, "start"): return "The job is started."
        case (.job, "pause"): return "The job is paused."
        case (.job, "resume"): return "The job is resumed."
        case (.job, _): return "The job is closed."
        default:
            let thing = thing(record)
            return thing.prefix(1).uppercased() + thing.dropFirst() + " was saved."
        }
    }

    private static func notSavedLine(_ record: AppleRecordCall.Record, someSaved: Bool, input: Input) -> String {
        switch record {
        case .reading: return someSaved ? "Not every reading was saved." : "No reading was saved."
        case .jobNumber where input.job?.reference != nil: return "The job number wasn't changed."
        case .job:
            return input.calls.contains { $0.action == "start" } ? "No new job was started." : "The job wasn't changed."
        default:
            let thing = thing(record)
            return thing.prefix(1).uppercased() + thing.dropFirst() + " wasn't saved."
        }
    }

    private static func thing(_ record: AppleRecordCall.Record) -> String {
        switch record {
        case .reading: return "the reading"
        case .jobNumber: return "the job number"
        case .jobDetails: return "the job's name"
        case .unit: return "the unit"
        case .job: return "the change to the job"
        case .upcomingJob: return "the next job"
        case .evidence: return "the photo choice"
        case .part: return "the parts request"
        case .stock: return "the stock change"
        case .escalation: return "the request for an expert"
        case .memory: return "the memory"
        case .other: return "that"
        }
    }

    // MARK: - Reading the words

    static func isQuestion(_ turn: String) -> Bool {
        if turn.contains("?") { return true }
        let words = AppleRecordCall.Said.words(in: turn)
        guard let first = words.first else { return false }
        return ["what", "which", "who", "when", "where", "how", "why", "did", "does", "is", "are", "was", "were",
                "has", "have"].contains(first) || (first == "do" && ["you", "we", "i"].contains(words.dropFirst().first))
    }

    /// A question after a fact ("Where are readings saved?"), not one about what was done ("What
    /// did you record?").
    private static func asksForFacts(_ turn: String) -> Bool {
        guard isQuestion(turn), !isRequest(turn),
              let first = AppleRecordCall.Said.words(in: turn).first else { return false }
        return ["what", "which", "who", "when", "where", "how", "why"].contains(first)
            && !matches(regex(#"\b(?:did|have)\s+(?:you|we|i)\b"#), turn)
    }

    /// A question that also asks for something to be done ("Can you record supply air 140?", "Is
    /// that right? Log it.").
    static func isRequest(_ turn: String) -> Bool {
        matches(regex(#"\b(?:can|could|would|will)\s+(?:you|we|i)\b|\bplease\b"#), turn)
            || matches(regex(#"(?:^|[.!?,;]|\b(?:and|then|so)\b)\s*(?:record|log|save|note|set|add|start|open|enter|close|pause|undo)\b"#), turn)
    }

    private static let saveWords = regex(#"\b(?:record(?:ed)?|logg?(?:ed)?|saved?|noted?|stored?|job|readings?|reference)\b"#)
    private static let acknowledgement = regex(
        #"^\s*(?:(?:ok(?:ay)?|sure|great|perfect|right|yes)\b[,.!]?\s*)*"#
        + #"(?:(?:(?:it's|that's|all)\s+)?(?:done|all set|set|complete|taken care of)|got it|success(?:fully)?\b.*|noted|"#
        + #"ok(?:ay)?|sure|great|perfect|yes|of course|no problem|you're all set)\s*[.!]*\s*$"#)
    private static let limitation = regex(
        #"\b(?:can't|cannot|can not|unable|not able|needs? a cloud|don't have|do not have|isn't available|not available)\b"#)

    /// The stream's own sentences, and one that ends inside a quote: "… “Elm Street 14.” Do you want
    /// me to add this?" is two. Joined, they are still the whole text.
    private static func sentences(in text: String) -> [String] {
        LocalClaimStreamGate.sentences(in: text).flatMap { part in
            quoteEnd.stringByReplacingMatches(in: part, range: NSRange(part.startIndex..., in: part),
                                              withTemplate: "$0\u{1F}")
                .split(separator: "\u{1F}").map(String.init)
        }
    }

    private static let quoteEnd = regex(#"[.!?]["'\u2019\u201D]\s+(?=(?-i:\p{Lu}))"#)

    private static func straightened(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

private extension AppleRecordCall {

    /// The text a saved value may be read back from. Not a job start's own result, which carries a
    /// session id.
    var savedText: [String] {
        let values = arguments.filter { !Said.choiceKeys.contains($0.key) }.map { "\($0.value)" }
        return name == "field_session" && action == "start" ? values : values + [result]
    }

    /// The call's own values: not its choices, and not what nobody said.
    private var values: [String: String] {
        arguments.filter { !Said.choiceKeys.contains($0.key) && !unsaid.contains($0.key) }
            .mapValues { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.value.isEmpty }
    }

    /// Whether any value the call would have written to `record` was said in `said`.
    func saysAny(of said: Said, for record: Record) -> Bool {
        let keys: Set<String>?
        switch record {
        case .reading: keys = ["quantity", "value"]
        case .jobNumber: keys = ["job_reference"]
        case .jobDetails: keys = ["name", "asset_id"]
        case .unit: keys = ["unit", "asset_id"]
        default: keys = nil
        }
        return values.contains { (keys?.contains($0.key) ?? true) && said.holds($0.value, key: $0.key, tool: name) }
    }

    /// Whether `other` saved what this call didn't: the same values, with any it left out added.
    func isSettled(by other: AppleRecordCall) -> Bool {
        values.allSatisfy { other.values[$0.key] == $0.value }
    }
}
