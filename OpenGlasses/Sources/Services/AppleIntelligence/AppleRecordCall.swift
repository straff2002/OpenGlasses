import Foundation

/// A tool call Apple's on-device model made this turn that could change the technician's records,
/// and what it did to them. Pure.
///
/// On build 808, offline, the model opened a job, then called `reading` with nobody having given
/// one. The tool refused it in an ordinary result ("Say what was measured and the value."), and the
/// reply said a supply air temperature of 140 had been recorded: the example in the tool's own
/// description. So a call that completed is not a call that saved something:
///
/// - **Saved** is only what the tool's result says in its own words for saving that record
///   (`saved(_:by:)`). A refusal it is known to give is **not saved**. Any other wording is
///   **unclear**: the tool's own words are said, or that nobody can tell. `van_stock` words its
///   results for the place, so its changes are always unclear.
/// - **Before the call runs** (`admit`), this turn has to ask for the change or give what it would
///   write, and each value has to be the technician's own words. Never the assistant's, which may be
///   the false reply itself, and never a tool's description. Not the request's `user` messages
///   either: the app writes its own summaries, notes and nudges there. **Having said a value is not
///   asking to save it:** on iOS 27.3, "What was my last reading?" drew a `reading` call with the
///   turn before's value in 3 of 5 runs.
struct AppleRecordCall {

    /// The records a claim can be about. `other` is anything a tool with no record of its own here
    /// changed (a reminder, a calendar event).
    enum Record: String, CaseIterable {
        case reading, jobNumber, jobDetails, unit, job, upcomingJob, evidence, part, stock, escalation, memory, other
    }

    enum State: String { case saved, notSaved, unclear }

    enum Run { case completed, notRun, unknown }

    let name: String
    let arguments: [String: Any]
    /// The tool's own result, or why it was not run. Kept for the turn and never logged.
    let result: String
    let run: Run
    /// Arguments the technician never said: taken off, or the reason the call was not run.
    var unsaid: [String] = []
    /// Why it was not run, when `admit` refused it.
    var refusal: Refusal?
    let effects: [Record: State]

    /// - Parameter other: for a tool that changes something else, whether it reported that done
    ///   (`ActionCompletion`). Nil for one that only reads.
    init(name: String, arguments: [String: Any], result: String, run: Run = .completed, unsaid: [String] = [],
         refusal: Refusal? = nil, other: Bool? = nil) {
        self.name = name
        self.arguments = arguments
        self.result = result
        self.run = run
        self.unsaid = unsaid
        self.refusal = refusal
        let records = Self.records(name: name, arguments: arguments)
        if records.isEmpty, let other {
            effects = [.other: run == .notRun ? .notSaved : run == .completed && other ? .saved : .unclear]
            return
        }
        effects = Dictionary(uniqueKeysWithValues: records.map { record in
            switch run {
            case .notRun: return (record, .notSaved)
            case .unknown: return (record, .unclear)
            case .completed:
                return (record, Self.state(of: record, name: name, arguments: arguments, result: result))
            }
        })
    }

    var action: String { Self.action(arguments) }

    /// The call as `LocalToolLoop`'s pure rules read one.
    var executed: LocalToolLoop.Executed {
        .init(call: .init(id: "", name: name, arguments: arguments),
              result: .init(text: result, isError: run != .completed))
    }

    private static func action(_ arguments: [String: Any]) -> String {
        (arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    private static func text(_ value: Any?) -> String {
        (value.map { "\($0)" } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - What a call did

    /// The records a call would change. Empty for a call that only reads, or that stages something
    /// for the technician to send.
    static func records(name: String, arguments: [String: Any]) -> [Record] {
        let action = action(arguments)
        func given(_ key: String) -> Bool { !text(arguments[key]).isEmpty }
        switch name {
        case "reading": return [.reading]
        case "evidence": return [.evidence]
        case "remember_scene": return [.memory]
        case "parts_request": return ["send", "order", "email"].contains(action) ? [] : [.part]
        case "van_stock":
            let reads = ["", "check", "list", "low", "unrecorded", "report", "top_up", "send_to_base"]
            return reads.contains(action) ? [] : [.stock]
        case "field_session":
            switch action {
            case "start": return [.job] + (given("job_reference") ? [.jobNumber] : []) + (given("asset_id") ? [.unit] : [])
            case "set_job_reference": return [.jobNumber]
            case "set_job_details":
                let named = given("name") || given("asset_id")
                return (named || !given("job_reference") ? [.jobDetails] : []) + (given("job_reference") ? [.jobNumber] : [])
            case "next_unit", "separate_earlier_work": return [.unit]
            case "pause", "resume", "end": return [.job]
            case "escalate": return [.escalation]
            case "add_upcoming_job": return [.upcomingJob]
            default: return []
            }
        default: return []
        }
    }

    private static func state(of record: Record, name: String, arguments: [String: Any], result: String) -> State {
        let result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if saved(record, action: action(arguments), arguments: arguments, result: result) { return .saved }
        // A close held back comes back as its question, in any words.
        if record == .job, action(arguments) == "end" { return .notSaved }
        // Stock words its results for the place, and "No …" can open one that recorded something.
        let refusals = record == .stock ? ["Error:", "Field Assist is disabled"] : refusalOpeners
        if refusals.contains(where: result.hasPrefix) { return .notSaved }
        if record == .jobNumber, result.contains("Could not record job reference") { return .notSaved }
        return .unclear
    }

    /// Whether `result` is the tool's wording for having saved `record`. `AppleRecordCallTests`
    /// runs the real tools against these.
    private static func saved(_ record: Record, action: String, arguments: [String: Any], result: String) -> Bool {
        func opens(_ openers: String...) -> Bool { openers.contains(where: result.hasPrefix) }
        let started = opens("Started ") && result.contains(" Field Assist session against ")
        switch record {
        case .reading: return opens("Recorded ", "Corrected ")
        case .jobNumber:
            let reference = text(arguments["job_reference"])
            guard !reference.isEmpty else { return false }
            if action == "start" { return started && result.hasSuffix(" Job \(reference) is recorded.") }
            return result.contains("Job reference \(reference) is recorded for this active session")
                || result.contains("Job reference \(reference) is already recorded for this job")
        case .jobDetails: return opens("The job is now named ", "The job is already named ")
        case .unit:
            return action == "start" ? started : opens("Started the next unit on this job", "Separated the earlier work")
        case .job:
            switch action {
            case "start": return started
            case "pause": return opens("Session paused.")
            case "resume": return opens("Session resumed.")
            default: return opens("Session ended.")
            }
        case .upcomingJob: return opens("Added ")
        case .evidence:
            return result == "The photos and clips go as they are." || result == "Every photo and clip goes with the report."
                || result == "No photos or clips go with the report."
                || (opens("That photo ", "That clip ")
                    && (result.hasSuffix("goes with the report.") || result.hasSuffix("is left out of the report.")))
        case .part: return opens("Requested ", "Base says, about ")
        case .escalation: return opens("Escalation logged.", "Escalation recorded,")
        case .memory: return opens("Remembered ")
        case .stock, .other: return false
        }
    }

    /// How a record tool opens a result that refused the call.
    private static let refusalOpeners = [
        "Error:", "Could not ", "Couldn't ", "I couldn't ", "No ", "Nothing ", "Not ended", "Not cancelled",
        "There is no ", "There are no ", "Say ", "Use record_reading", "Name the part", "Unknown action",
        "Field Assist is disabled", "Jobs ahead can't", "The job couldn't", "The job stays open as requested",
        "The close is already pending", "Saved memory is ",
    ]

    // MARK: - Whether a call may run

    /// `notAskedAction`: an everyday change (an alarm, a timer, the calendar) the turn didn't ask
    /// for (`AppleEverydayAction.isAsked`).
    enum Refusal: String { case notAsked, notSaid, noReading, readOnly, notAskedAction }

    /// What this model may change on a job while it is read-only: the job's own state, a request
    /// for an expert, and the wearer's memory, which isn't the job's. Nothing that goes on the record.
    static let changesWhenReadOnly: Set<Record> = [.job, .escalation, .memory]

    enum Admission {
        /// Run with these arguments; `unsaid` were taken off.
        case run([String: Any], unsaid: [String])
        case refuse(Refusal, unsaid: [String])
    }

    /// Whether a call the model made may run. A call that changes no record always does, as made.
    ///
    /// - Parameters:
    ///   - before: what the technician said to open the turn before this one. Its values count only
    ///     when this turn asks to save them ("Supply air is 140." and then "Log it."), accepts an
    ///     offer, or finishes what that one started ("Log supply air", then "140").
    ///   - offered: whether the last reply asked something, so "yes" answers it.
    ///   - readings: what each of this unit's readings measured, oldest first. Nil with no job open,
    ///     which the tool says itself.
    ///   - job: every reading on the job, oldest first, and the current unit's scope. With it, a
    ///     named correction also has to pass `ReadingCorrection`, the rules every other model's
    ///     correction passes: this matcher is looser, and hands the tool a reading's exact name.
    ///   - readOnly: nothing that goes on the job record is saved (owner decision, 2026-12-02). A
    ///     new job starts with only its mode and vault; what the technician said about it isn't kept.
    static func admit(name: String, arguments: [String: Any], turn: String, before: String?,
                      offered: Bool = false, readings: [String]? = nil,
                      job: (readings: [SpokenReading], scope: String)? = nil, readOnly: Bool = false) -> Admission {
        var arguments = arguments
        if readOnly, name == "field_session", action(arguments) == "start" {
            arguments = arguments.filter { Said.choiceKeys.contains($0.key) }
        }
        guard !records(name: name, arguments: arguments).isEmpty else { return .run(arguments, unsaid: []) }
        if readOnly, !Set(records(name: name, arguments: arguments)).isSubset(of: changesWhenReadOnly) {
            return .refuse(.readOnly, unsaid: [])
        }
        let accepts = offered && agrees(turn)
        if !accepts, !isAskedFor(name: name, arguments: arguments, turn: turn, before: before) {
            return .refuse(.notAsked, unsaid: [])
        }

        // A size can come as what it is of and which way ("alcove", "width") with no name of its own.
        // Named as the job names it, it is held to the same rules as any other reading.
        if name == "reading", !text(arguments["subject"]).isEmpty,
           text(arguments["quantity"]).isEmpty || action(arguments) == "correct_reading",
           case .dimension(_, _, let size) = JobDimensions.naming(
            quantity: text(arguments["quantity"]), subject: text(arguments["subject"]), side: text(arguments["side"]),
            isLength: true) {
            arguments["quantity"] = size
        }

        // With the number or what was measured missing, nothing would be saved: the tool asks for it.
        let hasReading = !text(arguments["value"]).isEmpty
            && (!text(arguments["quantity"]).isEmpty || action(arguments) == "correct_reading")
        if name == "reading", hasReading, !isOneReading(arguments, turn: turn, before: before, accepts: accepts) {
            return .refuse(.notSaid, unsaid: ["quantity", "value"].filter { !text(arguments[$0]).isEmpty })
        }
        var corrected: String?
        if name == "reading", action(arguments) == "correct_reading", let readings {
            corrected = readingToCorrect(text(arguments["quantity"]), in: readings, turn: turn)
            if corrected == nil { return .refuse(.noReading, unsaid: []) }
        }
        let usesBefore = accepts || asksToSave(turn) || name == "reading"
            || (name == "field_session" && action(arguments) == "start")
        let said = Said([turn, usesBefore ? before : nil].compactMap { $0 })
        if name == "reading", let unit = arguments["unit"] as? String, !said.holdsUnit(unit),
           ["°F", "°C"].contains(SpokenReading.normalisedUnit(unit)), said.words.contains("degrees") {
            // "140 degrees": which scale is the model's guess, so it goes down as it was said.
            arguments["unit"] = "degrees"
        }
        // Only to refuse: what the turn before said a value was ("Error e207", then "E207").
        let heard = [turn, before].compactMap { $0 }
        let unsaid = arguments.filter { key, value in
            !said.holds(value, key: key, tool: name)
                || (namesTheJob(key, name: name, arguments: arguments) && isSaidAsSomethingElse(text(value), in: heard))
        }.map(\.key).sorted()
        let needed = required[name] ?? []
        // Any stock value is needed: one left off would change a different line, or by a different amount.
        if name == "van_stock" ? !unsaid.isEmpty : !needed.isDisjoint(with: unsaid) {
            return .refuse(.notSaid, unsaid: unsaid)
        }
        for key in unsaid { arguments.removeValue(forKey: key) }
        if let corrected, let job, let asked = arguments["quantity"] as? String {
            // The name as the model gave it, and only a unit that was said. Both have to pick the
            // same reading, or nothing is changed.
            guard case .success(let reading) = ReadingCorrection.target(
                id: nil, quantity: asked, unit: arguments["unit"] as? String, in: job.readings, scope: job.scope),
                  reading.quantity.lowercased() == corrected.lowercased() else {
                return .refuse(.noReading, unsaid: [])
            }
        }
        if let corrected {
            // The tool matches the whole name, and corrects the latest reading when none matches.
            if arguments["quantity"] != nil { arguments["quantity"] = corrected }
            arguments.removeValue(forKey: "reading_id")   // The model is never shown one.
        }
        return .run(arguments, unsaid: unsaid)
    }

    /// The reading a correction is for, by the name it has on the job, or nil when there isn't one.
    /// On iOS 27.3, "Log return air" and then "120" drew a correction of a return air reading nobody
    /// had given. The tool corrects the latest reading when no name matches, so it would have put
    /// 120 on supply air.
    private static func readingToCorrect(_ quantity: String, in readings: [String], turn: String) -> String? {
        // "Change the last reading to 130" names none of them.
        if Said.words(in: quantity).allSatisfy(["the", "that", "my", "last", "latest", "reading", "value"].contains) {
            guard let latest = readings.last else { return nil }
            let places = Set(Said.words(in: turn)).intersection(measuredPlaces)
            let named = places.union(measuredKinds(Said.words(in: turn)).subtracting(["temperature"]))
            let found = readings.filter {
                named.isSubset(of: Set(Said.words(in: $0)).union(measuredKinds(Said.words(in: $0))))
            }
            return found.last == latest && (places.isEmpty || areOne(found)) ? latest : nil
        }
        if let exact = readings.last(where: { $0.lowercased() == quantity.lowercased() }) { return exact }
        let wanted = Said.words(in: quantity)
        let matches = readings.filter { reading in
            let words = Said.words(in: reading)
            let kinds = (measuredKinds(wanted), measuredKinds(words))
            let sameKind = kinds.0.isEmpty || kinds.1.isEmpty || !kinds.0.isDisjoint(with: kinds.1)
            return sameKind && (place(wanted).isEmpty || place(wanted) == place(words))
        }
        // "The temperature", or "suction" with its pressure and temperature both on the job, could be
        // either, so neither is changed.
        return areOne(matches) ? matches.last : nil
    }

    private static func place(_ words: [String]) -> Set<String> {
        Set(words.filter { !Said.kinds.contains($0) && !["the", "of", "at"].contains($0) })
    }

    /// Whether `readings` all measured one thing, however it was named each time.
    private static func areOne(_ readings: [String]) -> Bool {
        Set(readings.map { reading -> [Set<String>] in
            let words = Said.words(in: reading)
            return [place(words), measuredKinds(words)]
        }).count <= 1
    }

    private static let measuredPlaces: Set<String> = [
        "supply", "return", "suction", "discharge", "liquid", "manifold", "inducer", "static", "outdoor", "indoor",
        "ambient", "inlet", "outlet", "superheat", "subcooling", "flame", "capacitor",
    ]

    private static func measuredKinds(_ words: [String]) -> Set<String> {
        let kinds: [String: Set<String>] = [
            "pressure": ["pressure", "psi", "psig", "inwc"], "voltage": ["voltage", "volts", "volt"],
            "current": ["current", "amperage", "amps", "amp"], "resistance": ["resistance", "ohms", "ohm"],
        ]
        let found = Set(kinds.filter { !$0.value.isDisjoint(with: words) }.keys)
        return found.isEmpty && !["air", "temperature", "temp"].allSatisfy({ !words.contains($0) }) ? ["temperature"] : found
    }

    /// Whether `key` is the job's number or name. `set_job_details` names the job with `asset_id` too;
    /// `start`'s is the unit.
    private static func namesTheJob(_ key: String, name: String, arguments: [String: Any]) -> Bool {
        guard name == "field_session" else { return false }
        return key == "job_reference" || key == "name" || (key == "asset_id" && action(arguments) == "set_job_details")
    }

    /// Whether `value` was said as something other than the job's number or name, the unit, its
    /// model or serial, or an error, and never as the job's. On iOS 27.3 "Unit QX200T36BK" became
    /// the job number and then its name, and "E207" after "Error e207" the job number.
    private static func isSaidAsSomethingElse(_ value: String, in heard: [String]) -> Bool {
        let others: Set<String> = ["unit", "model", "serial", "equipment", "error", "fault", "code", "part", "asset"]
        let fillers: Set<String> = ["is", "s", "number", "no", "the", "it", "a", "id", "as", "of", "called"]
        let theJobs: Set<String> = ["job", "reference", "ref", "order", "ticket", "call", "name", "named"]
        var wanted = Said.words(in: value)
        let label = wanted.first.flatMap { others.contains($0) ? $0 : nil }
        if label != nil { wanted = Array(wanted.dropFirst().drop(while: fillers.contains)) }
        let name = wanted.joined()
        guard !name.isEmpty else { return label != nil }
        var found = false, saidAsOther = false
        for text in heard {
            let words = Said.words(in: text)
            for start in words.indices {
                var run = ""
                for word in words[start...] {
                    run += word
                    guard name.hasPrefix(run) else { break }
                    guard run == name else { continue }
                    found = true
                    var earlier = words[..<start].reversed().drop(while: fillers.contains)
                    if label != nil, earlier.first == label { earlier = earlier.dropFirst().drop(while: fillers.contains) }
                    let nearest = earlier.first
                    if let nearest, theJobs.contains(nearest) { return false }
                    if let nearest, others.contains(nearest) { saidAsOther = true }
                }
            }
        }
        // Said without a word for what it is ("E207", "1005"), it is whatever the call says.
        return label != nil ? found : saidAsOther
    }

    /// The values a call can't go ahead without. Anything else nobody said is left off instead.
    private static let required: [String: Set<String>] = [
        "reading": ["quantity", "value"],
        "parts_request": ["part", "quantity", "answer"],
        "field_session": [],
    ]

    /// Whether this turn asks for the change. A question never does, unless it also asks for
    /// something to be done. A reading is screened by the downloaded models' own rule too. A new job
    /// needs the turn to ask for one: "Next step?", "No" and "Error e207" each drew a `start` on
    /// build 808, and the refusal tells the model to ask about finishing the current job, so it did.
    /// A change with no value to check needs a word for it. The rest are held by their values, and
    /// `field_session`'s `end` by the tool itself.
    ///
    /// A new job can also be asked for the turn before, when this turn gives what the model asked
    /// for. On iOS 27.3 it never started one on "Start a new job": it asked for the site or the
    /// fault, and called `start` on the answer, 9 times in two runs, each refused. Whether that
    /// reply still asked anything isn't read: this check often replaces it with "No job was
    /// started." A question or a "no" isn't an answer, and the tool refuses a second job, so this
    /// can't open one beside another.
    private static func isAskedFor(name: String, arguments: [String: Any], turn: String, before: String? = nil) -> Bool {
        if AppleReplyCheck.isQuestion(turn), !AppleReplyCheck.isRequest(turn) { return false }
        let call = LocalToolLoop.Call(id: "", name: name, arguments: arguments)
        let action = action(arguments)
        switch (name, action) {
        case ("reading", _): return !saysNotToSave(turn) && !LocalToolLoop.screened(call, turn: turn, routed: [])
        case ("field_session", "start"):
            if asksToStart(turn) { return !LocalToolLoop.screened(call, turn: turn, routed: []) }
            guard let before, asksToStart(before), !AppleReplyCheck.isQuestion(turn), !declines(turn) else {
                return false
            }
            return !LocalToolLoop.screened(call, turn: before, routed: [])
        default:
            guard let words = actionWords["\(name).\(action)"] ?? actionWords[name] else { return true }
            return !words.isDisjoint(with: Said.words(in: turn))
        }
    }

    /// Words that ask for a change that writes nothing the technician would have said.
    private static let actionWords: [String: Set<String>] = [
        "field_session.pause": ["pause", "break", "lunch", "stop", "hold"],
        "field_session.resume": ["resume", "back", "continue", "carry", "restart"],
        "field_session.next_unit": ["next", "another", "second", "third", "other", "unit", "now", "moving"],
        "field_session.separate_earlier_work": ["different", "separate", "another", "other", "wrong"],
        "field_session.escalate": ["escalate", "expert", "person", "human", "someone", "somebody", "supervisor",
                                   "boss", "help", "support"],
        "van_stock.undo": ["undo", "mistake", "wrong", "cancel", "back"],
        "evidence": ["photo", "photos", "picture", "pictures", "clip", "clips", "video", "evidence", "keep", "include",
                     "exclude", "leave", "send", "all", "none"],
        "remember_scene": ["remember", "save", "memory", "note"],
    ]

    /// Whether the number and what was measured are one reading. Each can be in this turn or the one
    /// before, but together: after "Supply air is 135", "Log return air" is not 135 return air. Apart
    /// only when one turn leaves out what the other gives: "Log supply air" then "140", or "It's 140"
    /// then "Log it as supply air".
    private static func isOneReading(_ arguments: [String: Any], turn: String, before: String?, accepts: Bool) -> Bool {
        let now = Said([turn])
        let earlier = before.map { Said([$0]) }
        func holds(_ said: Said?, _ key: String) -> Bool {
            guard let said, let value = arguments[key], !text(value).isEmpty else { return false }
            return said.holds(value, key: key, tool: "reading")
        }
        let mayUseBefore = accepts || asksToSave(turn)
        let isCorrection = action(arguments) == "correct_reading"
        if isCorrection, text(arguments["quantity"]).isEmpty {
            return holds(now, "value") || (mayUseBefore && holds(earlier, "value"))
        }
        if holds(now, "value") {
            if holds(now, "quantity") { return true }
            return holds(earlier, "quantity") && (isCorrection || LocalArgumentGrounding.numbers(in: before ?? "").isEmpty)
        }
        guard mayUseBefore, holds(earlier, "value") else { return false }
        return holds(earlier, "quantity") || (holds(now, "quantity") && isBareValue(before ?? ""))
    }

    /// "It's 140 degrees": a number and nothing that says what was measured.
    private static func isBareValue(_ text: String) -> Bool {
        let filler: Set<String> = ["it", "s", "is", "that", "reads", "reading", "says", "shows", "got", "i", "ve", "now",
                                   "at", "about", "a", "degrees", "degree", "fahrenheit", "celsius", "f", "c", "volts",
                                   "v", "amps", "ohms", "psi", "inches", "wc", "inwc", "mm", "millimeters",
                                   "millimetres", "cm", "centimeters", "centimetres", "m", "meters", "metres", "ft",
                                   "foot", "feet"]
        return Said.words(in: text).allSatisfy {
            filler.contains($0) || $0.contains(where: \.isNumber) || LocalToolLoop.numberWords.contains($0)
        }
    }

    /// A word to save something, as a verb: not "the record" or "my last log".
    static func asksToSave(_ turn: String) -> Bool {
        !saysNotToSave(turn) && matches(saveVerb, turn)
    }

    static func saysNotToSave(_ turn: String) -> Bool {
        matches(notToSave, turn.replacingOccurrences(of: "\u{2019}", with: "'"))
    }

    private static let saveVerb = try! NSRegularExpression(
        pattern: #"(?<!\bthe )(?<!\bmy )(?<!\byour )(?<!\ba )(?<!\blast )(?<!\bthis )(?<!\bthat )(?<!\bon )(?<!\bof )(?<!\bin )"#
            + #"\b(?:record|log(?!\s+(?:in|into|on|out)\b)|save(?!\s+(?:me|us|time|money|energy|power|battery)\b)|"#
            + #"enter(?![^.!?]*\b(?:mode|menu|setup)\b)|note|write(?=\s+(?:it|that|this|them|(?:[^\s.!?]+\s+){0,8}?down)\b))"#
            + #"\b(?!\s+(?:for|of|says|shows)\b)"#
            + #"|\bmake a (?:note|record)\b|\bput\s+(?:it|that|this|them)\s+(?:down|on the (?:job|record))\b"#,
        options: [.caseInsensitive])
    private static let notToSave = try! NSRegularExpression(
        pattern: #"\b(?:don't|do not|never|no need to|not)\s+(?:\w+\s+)?(?:record|log|save|enter|note|write)\b"#,
        options: [.caseInsensitive])

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// A word for starting, then what is started: "Open the panel on this job" and "The new igniter
    /// didn't work" ask for no job, though they have the words for it.
    static func asksToStart(_ turn: String) -> Bool { matches(startsJob, turn) }

    private static let startsJob = try! NSRegularExpression(
        pattern: #"\b(?:start|starting|open|opening|begin|beginning|create|creating)"#
            + #"(?:\s+(?!(?:on|in|at|with|from|of|to)\b)[\w'\u2019-]+){0,5}?\s+(?:jobs?|sessions?|work\s+orders?|visits?)\b"#
            + #"|\b(?:new|another)\s+(?:[\w'\u2019-]+\s+)?(?:job|session|work\s+order|visit)\b"#
            + #"|\b(?:start|starting|begin|beginning)\s+work\s+on\b"#,
        options: [.caseInsensitive])

    /// "No", "never mind", "not now": the answer to a question that turns it down. Not "No heat,
    /// E200", which is the fault.
    private static func declines(_ turn: String) -> Bool {
        let words = Said.words(in: turn)
        guard let first = words.first else { return true }
        let spoken = " " + words.joined(separator: " ") + " "
        return (["no", "nope", "nah"].contains(first) && (words.count <= 2 || words.dropFirst().first == "thanks"))
            || ["cancel", "stop", "wait", "forget", "don", "never", "hold", "later"].contains(first)
            || [" never mind ", " not now ", " don t ", " do not ", " no job ", " not a job ", " no new ", " just a question "]
                .contains { spoken.contains($0) }
    }

    /// "Yes", "ok, go ahead": the answer to an offer, when the last reply made one.
    private static func agrees(_ turn: String) -> Bool {
        let words = Said.words(in: turn)
        guard let first = words.first, words.count <= 5 else { return false }
        return ["yes", "yeah", "yep", "ok", "okay", "sure", "please"].contains(first)
            || words.prefix(2) == ["go", "ahead"] || words.prefix(2) == ["do", "it"]
    }

    /// What the model reads in place of a refused call's result. Never spoken.
    static func message(for refusal: Refusal, unsaid: [String]) -> String {
        switch refusal {
        case .notAsked:
            return "Not done: the technician did not ask for this, and nothing was saved. Answer what they said."
        case .notSaid:
            return "Not done, and nothing was saved: the technician did not say \(names(unsaid)). "
                + "Ask them. Never use an example or a guess."
        case .noReading:
            return "Not done, and nothing was changed: the job has no reading of that to correct. If the technician "
                + "gave a new one, save it with record_reading. If not, ask which reading they mean."
        case .readOnly:
            return "Not done, and nothing was saved: this model can't save to the job. Tell the technician so, and "
                + "that a downloaded model can. Don't ask for it again."
        case .notAskedAction:
            return AppleEverydayAction.notAskedResult
        }
    }

    /// What the model reads after the result of a call that ran without some of its arguments.
    static func note(unsaid: [String]) -> String {
        "Not used, because the technician did not say them: \(names(unsaid)). Do not say they were saved."
    }

    private static func names(_ unsaid: [String]) -> String {
        unsaid.prefix(8).map { String($0.prefix(40)) }.joined(separator: ", ")
    }
}

// MARK: - What the technician said

extension AppleRecordCall {

    /// The technician's own words, and whether a value came from them. Numbers are read by
    /// `LocalArgumentGrounding`, as for the downloaded models.
    struct Said {

        private let messages: [(tokens: Set<String>, joined: Set<String>)]
        private let numbers: LocalArgumentGrounding.Grounding
        let words: Set<String>
        private let units: Set<String>
        private let lengths: [Length.Unit]

        init(_ texts: [String]) {
            messages = texts.map { text in
                let tokens = Self.words(in: text)
                // "E 207" and "J B 1005" are said with gaps their values don't have.
                var joined = Set<String>()
                for start in tokens.indices {
                    var run = ""
                    for token in tokens[start...].prefix(8) {
                        run += token
                        joined.insert(run)
                    }
                }
                return (Set(tokens), joined)
            }
            numbers = LocalArgumentGrounding.Grounding(texts)
            words = messages.reduce(into: []) { $0.formUnion($1.tokens) }
            units = Set(texts.flatMap(Self.unitWords))
            lengths = texts.flatMap(Self.lengthUnits)
        }

        /// Letters and digits, lowercased and unaccented, split at everything else.
        static func words(in text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }

        /// Choices, switches, ids and things a person never says aloud. Not values of their own:
        /// each picks something that already exists, or is checked by the tool itself.
        static let choiceKeys: Set<String> = [
            "action", "mode", "outcome", "format", "section", "urgency", "vault", "period", "waste_reason",
            "send_list", "order_amount", "task_id", "request_id", "reading_id", "item", "offset", "limit", "query",
            "page", "bin", "code", "to", "answered",
        ]

        /// Switches that say what the technician told it, and change a record on that: a second line
        /// for "a different part", every short line for "I topped everything up". On, each needs
        /// one of these words. Off says nothing.
        static let switchWords: [String: Set<String>] = [
            "new_line": ["different", "new", "another", "separate"],
            "to_standard": ["all", "everything", "topped", "restocked", "filled", "full"],
            "on_van": ["van", "truck", "stock", "shelf", "shop", "store", "have", "got"],
            "for_van_stock": ["van", "truck", "stock", "restock", "shop", "store", "replace", "replacement"],
        ]

        /// Free text a model may shorten or reword. One of its own words has to have been said.
        static let rewordedKeys: Set<String> = ["description", "notes", "note", "reason"]

        /// Whether `value` came from what was said. Text with no rule of its own has to be the
        /// technician's words.
        func holds(_ value: Any, key: String, tool: String) -> Bool {
            if Self.choiceKeys.contains(key) || value is NSNull { return true }
            // An enum on these two: the reason a part came off, and how a line is counted.
            if tool == "van_stock", key == "reason" || key == "unit" { return true }
            if let list = value as? [Any] { return list.allSatisfy { holds($0, key: key, tool: tool) } }
            if let object = value as? [String: Any] {
                return object.allSatisfy { holds($0.value, key: $0.key, tool: tool) }
            }
            let text = AppleRecordCall.text(value)
            if let said = Self.switchWords[key] {
                return !["1", "true", "yes"].contains(text.lowercased()) || !words.isDisjoint(with: said)
            }
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return true }
            if text.isEmpty { return true }
            switch (tool, key) {
            case ("reading", "value"): return holdsNumbers(text)
            case ("reading", "quantity"): return holdsQuantity(text)
            case ("reading", "unit"): return holdsUnit(text)
            case ("reading", "subject"):
                let content = Self.words(in: text).filter { !["the", "a", "an", "of"].contains($0) }
                return !content.isEmpty && content.allSatisfy(holdsWord)
            case ("reading", "side"): return holdsSide(text)
            case (_, "quantity"):
                // One is said as "a". A parts request for one is what the tool asks for anyway.
                if Double(text) == 1, tool == "parts_request" || !words.isDisjoint(with: ["a", "an", "one", "another"]) {
                    return true
                }
                return holdsNumbers(text)
            case (_, let key) where Self.rewordedKeys.contains(key):
                let content = Self.words(in: text).filter { $0.count > 2 }
                return (content.isEmpty || content.contains(where: holdsWord))
                    && LocalArgumentGrounding.numbers(in: text).allSatisfy(numbers.contains)
            default: return holdsText(text)
            }
        }

        private func holdsNumbers(_ text: String) -> Bool {
            let found = LocalArgumentGrounding.numbers(in: text)
            return !found.isEmpty && found.allSatisfy(numbers.contains)
        }

        /// Whether one message says all of `text`, whatever the gaps and punctuation.
        private func holdsText(_ text: String) -> Bool {
            let tokens = Self.words(in: text).filter { !["the", "a", "an", "and", "is", "of"].contains($0) }
            if tokens.isEmpty { return false }
            if let number = LocalArgumentGrounding.plainNumber(text), numbers.contains(number) { return true }
            return messages.contains { message in
                message.joined.contains(tokens.joined()) || tokens.allSatisfy(message.joined.contains)
            }
        }

        /// Whether what was measured was said. Every word that says which one ("supply", "return",
        /// "manifold") has to be there, so a reading can't go down against another. A word for the
        /// kind of measurement may be the model's ("volts" for voltage).
        private func holdsQuantity(_ text: String) -> Bool {
            let tokens = Self.words(in: text).filter { !["the", "a", "at", "in", "of", "on"].contains($0) }
            let which = tokens.filter { !Self.kinds.contains($0) }
            if !which.isEmpty { return which.allSatisfy { holdsWord($0) || holdsSide($0) } }
            return tokens.contains { token in
                holdsWord(token) || !(Self.kindUnits[token] ?? []).isDisjoint(with: words.union(units))
            }
        }

        /// Whether which way a size was measured was said. "900 wide" says the width.
        private func holdsSide(_ side: String) -> Bool {
            guard let wanted = DimensionSide(said: side) else { return false }
            return words.contains { DimensionSide(said: $0) == wanted }
        }

        static let kinds: Set<String> = [
            "air", "temperature", "temp", "pressure", "voltage", "current", "amperage", "resistance", "reading",
            "value", "level", "measurement",
        ]

        private static let kindUnits: [String: Set<String>] = [
            "temperature": ["degree", "degrees", "fahrenheit", "celsius", "f", "c"],
            "temp": ["degree", "degrees", "fahrenheit", "celsius", "f", "c"],
            "pressure": ["psi", "psig", "kpa", "inwc", "inches", "wc"],
            "voltage": ["v", "volt", "volts"],
            "current": ["amp", "amps"],
            "resistance": ["ohm", "ohms"],
        ]

        /// The same word, its plural, or one shortened ("temp" for temperature).
        private func holdsWord(_ word: String) -> Bool {
            func stem(_ text: String) -> String { text.count > 3 && text.hasSuffix("s") ? String(text.dropLast()) : text }
            let wanted = stem(word)
            return words.contains { said in
                let said = stem(said)
                return said == wanted || (min(said.count, wanted.count) >= 3
                                          && (said.hasPrefix(wanted) || wanted.hasPrefix(said)))
            }
        }

        // MARK: Units

        func holdsUnit(_ unit: String) -> Bool {
            if let length = Length.unit(named: unit.lowercased().trimmingCharacters(in: .whitespaces)) {
                if lengths.contains(length) { return true }
                // "900 wide in the kitchen" says no inches.
                if unit.lowercased() == "in" { return false }
            }
            let wanted = Self.unitName(unit)
            return units.contains { Self.unitName($0) == wanted }
        }

        private static let unitPattern = try! NSRegularExpression(
            pattern: #"\d\s?([a-z°%µμω]+(?:\s(?:f|c)\b)?)|([a-z°%µμω]{2,}(?:\s?(?:f|c|fahrenheit|celsius)\b)?)"#)

        private static let lengthPattern = try! NSRegularExpression(
            pattern: #"(?:\d|\bhalf|\bquarter)\s?(in(?!\s+(?:the|a|an|my|this|that|here|there)\b)|m|ft|mm|cm|["'])(?![a-z])"#
                + #"|\b(mms?|cms?|(?:milli|centi)?met(?:er|re)s?|inch(?:es)?|ft|foot|feet)\b"#)

        /// The units of length said. "In" and "m" count only straight after a number.
        private static func lengthUnits(in text: String) -> [Length.Unit] {
            var lowered = text.lowercased()
            for (mark, plain) in ["″": "\"", "”": "\"", "′": "'", "’": "'"] {
                lowered = lowered.replacingOccurrences(of: mark, with: plain)
            }
            return lengthPattern.matches(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)).flatMap { match in
                (1...2).compactMap { Range(match.range(at: $0), in: lowered).flatMap { Length.unit(named: String(lowered[$0])) } }
            }
        }

        /// The words that could be a unit: anything straight after a number ("115V"), and any word
        /// of two letters or more. "A" on its own is an article.
        private static func unitWords(in text: String) -> [String] {
            let lowered = text.lowercased().replacingOccurrences(of: ".", with: "")
            let range = NSRange(lowered.startIndex..., in: lowered)
            return unitPattern.matches(in: lowered, range: range).flatMap { match in
                (1...2).compactMap { Range(match.range(at: $0), in: lowered).map { String(lowered[$0]) } }
            }
        }

        /// One name for each unit's spellings. A unit not listed is its own.
        private static func unitName(_ unit: String) -> String {
            let name = unit.lowercased().filter { $0.isLetter || "°%µμω\"".contains($0) }
            return unitNames.first { $0.value.contains(name) }?.key ?? name
        }

        private static let unitNames: [String: Set<String>] = [
            "degF": ["°f", "f", "degf", "fahrenheit", "degreesf", "degreesfahrenheit"],
            "degC": ["°c", "c", "degc", "celsius", "degreesc", "degreescelsius"],
            "degrees": ["°", "degree", "degrees"],
            "volts": ["v", "volt", "volts", "vac", "vdc"],
            "amps": ["a", "amp", "amps", "ampere", "amperes"],
            "ohms": ["ω", "ohm", "ohms"],
            "inWC": ["inwc", "inch", "inches", "\"wc", "wc", "inh", "inchesofwater", "incheswatercolumn"],
            "psi": ["psi", "psig", "pound", "pounds"],
            "microfarads": ["µf", "μf", "uf", "mfd", "microfarad", "microfarads"],
            "hertz": ["hz", "hertz"],
            "watts": ["w", "watt", "watts"],
            "percent": ["%", "percent"],
        ]
    }
}
