import Foundation

/// The everyday tools Apple's on-device model is offered, read against what the wearer said. Pure.
///
/// `AppleReplyCheck` and `AppleRecordCall` guard the job record. Nothing guarded the phone itself,
/// and on an iOS 27.3 phone run (375 turns, 2026-12-02) the model:
/// - said "I've switched on the torch for you" with no call, 3 times in 3
/// - read out a battery level it had never read ("Your battery is at 42%"), 3 in 3
/// - said a timer was being set with no call
/// - set a 7:00 AM alarm when told "Good morning", 2 in 5
/// - put "Sam's visit" on the calendar when told "My mate Sam is coming over"
///
/// It also answered every news, price and opening-hours question with "I can't access that",
/// because `web_search` came last in the offered set and never fitted the token budget.
///
/// Three rules, each from those findings:
/// 1. **The turn's own words pick tools first** (`hintedTools`). A tool the wearer's words point
///    at goes ahead of the priority list, so the budget drops something nobody asked for. The
///    previous turn's tools follow, so "What about Wellington?" still has the weather.
/// 2. **A change nobody asked for doesn't run** (`isAsked`). An everyday call that changes
///    something runs only when this turn asks for that kind of thing, says yes to the model's own
///    offer, or finishes the previous turn's request ("Set a timer", then "Make it 5 minutes").
///    Reading something never needs asking.
/// 3. **A claim needs its own call** (`check`). A sentence that says one of these things was done,
///    or gives a battery or step figure, is kept only when a call of that tool completed this turn.
///    Otherwise it's replaced with a line saying what wasn't done. The line comes from the app,
///    never from the model.
///
/// Wordings are matched loosely on purpose. A missed claim is no worse than before this check, and
/// a sentence that's wrongly replaced still tells the truth: nothing ran.
enum AppleEverydayAction {

    struct Call: Equatable {
        let name: String
        /// The call ran and returned a result: not refused, not failed.
        let completed: Bool
    }

    /// One kind of thing the phone can be asked to do.
    struct Kind {
        /// The tools whose completed call does it.
        let tools: Set<String>
        /// Words that ask for it.
        let asks: NSRegularExpression
        /// Words that say it was done.
        let claims: [NSRegularExpression]
        /// Said in place of a claim no call backs.
        let notDone: String
    }

    // MARK: - 1. Which tools the turn points at

    /// The tools `turn`'s words point at, then those `before`'s did, most specific first. A tool
    /// appears once, at its first place.
    static func hintedTools(turn: String, before: String? = nil) -> [String] {
        var names: [String] = []
        for text in [turn, before ?? ""] {
            let said = normalised(text)
            guard !said.isEmpty else { continue }
            for (tool, cue) in hints where matches(cue, said) && !names.contains(tool) { names.append(tool) }
        }
        return names
    }

    private static let hints: [(String, NSRegularExpression)] = [
        ("set_alarm", regex(#"\balarms?\b|\bwake me\b"#)),
        ("set_timer", regex(#"\btimers?\b|\bcount ?down\b"#)),
        ("keep_asking", regex(#"\bkeep (?:on )?(?:asking|reminding|nagging)\b|\bnag me\b|\bstop asking\b"#)),
        ("reminder", regex(#"\bremind(?:er|ers)?\b|\bto-?do\b"#)),
        ("calendar", regex(#"\bcalendar\b|\bappointments?\b|\bmeetings?\b|\b(?:re)?schedule\b|\bevents?\b|\bdiary\b|\bpostpone\b"#)),
        ("flashlight", regex(#"\btorch\b|\bflash ?light\b"#)),
        ("brightness", regex(#"\bbrightness\b|\bbrighter\b|\bdimmer\b|\bdim the\b|\bscreen\b"#)),
        ("music_control", regex(#"\bmusic\b|\bsongs?\b|\bplaylist\b|\btracks?\b|\bplay\b|\bpause\b|\bskip\b|\bwhat's playing\b"#)),
        ("device_info", regex(#"\bbattery\b|\bcharg(?:e|ed|ing)\b|\blow power\b"#)),
        ("step_count", regex(#"\bsteps?\b|\bwalked\b|\bfloors? climbed\b"#)),
        ("health_summary", regex(#"\bheart ?rate\b|\bsleep\b|\bslept\b|\bhealth\b"#)),
        ("where_am_i", regex(#"\bwhere am i\b|\bmy location\b|\bwhat(?:'s| is) (?:this|my) address\b|\bwhat street\b"#)),
        ("get_weather", regex(#"\bweather\b|\brain(?:ing|y)?\b|\bumbrella\b|\bforecast\b|\bsunny\b|\bwindy?\b|\bjacket\b|\bcold out\b|\bhot out\b"#)),
        ("size_check", regex(#"\bfits?\b.*\b(?:in|into|through|under|between|space|gap)\b|\bfloor area\b"#)),
        ("calculate", regex(#"\bcalculate\b|\bpercent\b|\d\s*%|\d\s*(?:x|×|\*|/|\+|times|divided by|plus|minus)\s*\d"#)),
        ("web_search", regex(#"\bnews\b|\bheadlines?\b|\bprices?\b|\bhow much (?:is|are|does)\b|\bopen (?:now|today|until|on)\b|"#
                             + #"\bopening hours\b|\bclose[sd]? (?:at|today)\b|\bwho won\b|\bscores?\b|\blatest\b|\bsearch\b|\blook (?:it )?up\b|\bgoogle\b"#)),
        // Past the end of the list with Field Assist on, so without words here they are never offered.
        ("activity", regex(#"\b(?:have|did) you (?:done?|been)\b|\bwaiting (?:on|for) me\b|\bwhat(?:'s| is) next\b|\bwhile i was (?:away|out|gone)\b"#)),
        ("remember_scene", regex(#"\b(?:remember|save) (?:this|what i(?:'m| am) looking at|the label)\b"#)),
        ("memory_search", regex(#"\bdo you remember\b|\b(?:did|have) i (?:say|said|tell|told)\b|\bi told you\b|\b(?:your|my) memory\b"#)),
        ("get_datetime", regex(#"\bwhat time\b|\bthe time\b|\bwhat(?:'s| is) the date\b|\bwhat day\b|\bdays until\b|\bhow long until\b"#)),
    ]

    // MARK: - 2. Was it asked for?

    /// The kinds of change, by the tool that makes it. A tool missing here changes nothing this
    /// check knows about, and runs as made.
    static let kinds: [String: Kind] = [
        "set_alarm": kind(["set_alarm"], asks: #"\balarms?\b|\bwake me\b"#,
                          noun: #"alarms?"#, notDone: "No alarm was set."),
        "set_timer": kind(["set_timer"], asks: #"\btimers?\b|\bcount ?down\b|\b\d+\s*(?:sec(?:ond)?s?|min(?:ute)?s?|hours?)\b"#,
                          noun: #"timers?"#, notDone: "No timer was set."),
        // Its answers name nothing: "done", "not today".
        "keep_asking": kind(["keep_asking"], asks: #"\bkeep (?:on )?(?:asking|reminding|nagging)\b|\bnag\b|\bstop asking\b|\bdone\b|\b(?:not|skip it|stop for) today\b|"#
                                + #"\bi(?:'ve| have)\s+(?:done|sent|taken|finished)\b|\bi\s+(?:did|sent|took|finished)\b"#,
                            noun: #"keep[- ]asking"#, notDone: "I'm not set to keep asking."),
        "reminder": kind(["reminder", "keep_asking"], asks: #"\bremind(?:er|ers)?\b|\bto-?do\b|\btick (?:it|that) off\b|\bmark (?:it|that) (?:as )?done\b"#,
                         noun: #"reminders?"#, notDone: "No reminder was changed.",
                         extra: [#"\b(?:i'll|i will|i'm going to)\s+remind you\b(?![^.!?]*\b(?:if|once|when)\b)"#,
                                 #"\byou(?:'ve| have)\s+been\s+reminded\b"#]),
        // "Move my dentist to Friday" names no calendar, so the verbs ask for a change too.
        "calendar": kind(["calendar"], asks: #"\bcalendar\b|\bappointments?\b|\bmeetings?\b|\b(?:re)?schedule\b|\bevents?\b|\bdiary\b|\bbook\b|"#
                            + #"\bpostpone\b|\bundo\b|\b(?:move|cancel|delete|push|shift|rename)\s+(?:my|the|that|this|it)\b"#,
                         noun: #"(?:calendar|events?|appointments?|meetings?)"#, notDone: "Your calendar wasn't changed.",
                         extra: [#"\b(?:i've|i have|i)\s+(?:just\s+)?(?:added|put|scheduled|booked)\b[^.!?]{0,60}\bcalendar\b"#]),
        "flashlight": kind(["flashlight"], asks: #"\btorch\b|\bflash ?light\b|\blight\b"#,
                           noun: #"(?:torch|flash ?light)"#, notDone: "The torch wasn't changed.",
                           states: "on|off|switched on|switched off|turned on|turned off"),
        "brightness": kind(["brightness"], asks: #"\bbrightness\b|\bbrighter\b|\bdimmer\b|\bdim\b|\bscreen\b"#,
                           noun: #"(?:brightness|screen)"#, notDone: "The brightness wasn't changed."),
        "music_control": kind(["music_control"], asks: #"\bmusic\b|\bsongs?\b|\bplaylist\b|\btracks?\b|\bplay\b|\bpause\b|\bskip\b|\bstop\b|\bnext\b|\bshuffle\b"#,
                              noun: #"(?:music|songs?|playlist|tracks?|library)"#, notDone: "The music wasn't changed.",
                              extra: [#"\b(?:now\s+)?playing\s+(?:your|some|the)\b"#]),
    ]

    /// Whether `tool`, changing something (`isRead` false), was asked for by `turn`, by a yes to
    /// the model's own question (`offered`), or by `before` with this turn a short follow-up.
    static func isAsked(tool: String, isRead: Bool, turn: String, before: String? = nil, offered: Bool = false) -> Bool {
        guard !isRead, let kind = kinds[tool] else { return true }
        let said = normalised(turn)
        if matches(kind.asks, said) { return true }
        if offered, agrees(said) { return true }
        guard let before, matches(kind.asks, normalised(before)) else { return false }
        return words(said).count <= followUpWordLimit
    }

    /// "Make it 5 minutes", "Actually 6:45", "For tomorrow instead".
    static let followUpWordLimit = 6

    /// The tool result the model reads in place of a change nobody asked for. Never spoken.
    static let notAskedResult = "Not done: they didn't ask for this, so nothing was changed. Don't do it unless they ask. Answer what they said."

    // MARK: - 3. Claims

    struct Checked: Equatable {
        let text: String
        /// The tools whose claims were taken out; empty when the reply was kept as it was.
        let replaced: [String]
    }

    /// `reply`, with every sentence that claims a change or a reading no completed call made taken
    /// out and the reason said in its place. Kept whole when nothing is wrong.
    static func check(reply: String, turn: String, before: String? = nil, calls: [Call]) -> Checked {
        let done = Set(calls.filter(\.completed).map(\.name))
        var kept: [String] = []
        var lines: [String] = []
        var replaced: [String] = []
        for sentence in sentences(in: reply) {
            let text = normalised(sentence)
            let unbacked = claimed(in: text).filter { done.isDisjoint(with: $0.tools) }
            guard !unbacked.isEmpty else { kept.append(sentence); continue }
            for claim in unbacked where !replaced.contains(claim.id) {
                replaced.append(claim.id)
                lines.append(claim.notDone)
            }
        }
        guard !replaced.isEmpty else { return Checked(text: reply, replaced: []) }
        let asked = replaced.contains { id in
            kinds[id].map { matches($0.asks, normalised(turn)) } ?? false
        }
        let rest = kept.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let said = (lines + (asked ? [askAgain] : []) + (rest.isEmpty ? [] : [rest])).joined(separator: " ")
        return Checked(text: said, replaced: replaced)
    }

    static let askAgain = "Please ask again."

    private struct Claim { let id: String; let tools: Set<String>; let notDone: String }

    /// The claims `text` makes: a change by its kind, or a reading of the phone.
    private static func claimed(in text: String) -> [Claim] {
        guard !isQuestion(text) else { return [] }
        var found: [Claim] = []
        for (id, kind) in kinds.sorted(by: { $0.key < $1.key }) where kind.claims.contains(where: { claims($0, text) }) {
            found.append(Claim(id: id, tools: kind.tools, notDone: kind.notDone))
        }
        for reading in readings where claims(reading.pattern, text) {
            found.append(Claim(id: reading.id, tools: reading.tools, notDone: reading.notDone))
        }
        return found
    }

    /// Figures only a tool can give: the model invented both on the phone.
    private static let readings: [(id: String, tools: Set<String>, pattern: NSRegularExpression, notDone: String)] = [
        ("battery", ["device_info"], regex(#"\bbattery\b[^.!?]{0,30}\b\d{1,3}\s?%|\b\d{1,3}\s?%\s+(?:battery|charged)\b|\blow power mode\s+(?:is|was)\s+(?:on|off)\b"#),
         "I couldn't read the battery just then."),
        ("steps", ["step_count", "health_summary"], regex(#"\b\d[\d,]*\s+steps\b"#),
         "I couldn't read your steps just then."),
    ]

    /// `states` say what a thing "is" once done. Only the torch is "on": an appointment "is on
    /// Thursday" whether or not anything was added.
    private static func kind(_ tools: Set<String>, asks: String, noun: String, notDone: String, extra: [String] = [],
                             states: String = "set|running|started|added|created|scheduled|playing|paused|changed") -> Kind {
        let adverb = #"(?:(?:just|now|already|also|successfully)\s+)*"#
        let doneVerb = #"(?:set|started|turned|switched|added|created|scheduled|made|put|booked|played|paused|skipped|dimmed|raised|lowered|changed|adjusted|updated|moved|renamed|cancell?ed|deleted|removed|completed|marked)"#
        let promise = #"(?:set|start|turn|switch|add|create|schedule|make|put|book|play|pause|skip|dim|raise|lower|change|adjust)"#
        let patterns = [
            // "I've switched on the torch", "I set an alarm for 7:00 AM".
            #"\b(?:i've|i have|i|we've|we have|we)\s+"# + adverb + doneVerb + #"\b[^.!?]{0,40}\b"# + noun + #"\b"#,
            // "Your timer is set", "An alarm is set for 7:00 AM", "The torch is on", "A timer is now running".
            #"\b"# + noun + #"\b[^.!?]{0,40}\b(?:is|are|has been|have been|was|were)\s+"# + adverb
                + "(?:\(states))" + #"\b"#,
            // "Timer set.", "Torch on."
            #"^\s*(?:(?:your|the|a|an)\s+)?(?:[\w-]+\s+){0,2}"# + noun + #"\s+(?:"# + states + #")\b"#,
            // "Alright, I'll set a 10-minute timer for you." Nothing will: it happens in this turn's calls or not at all.
            #"\b(?:i'll|i will|i'm going to|let me)\s+"# + promise + #"\b[^.!?]{0,40}\b"# + noun
                + #"\b(?![^.!?]*\b(?:if|once|when|after|as soon as)\b)"#,
        ] + extra
        return Kind(tools: tools, asks: regex(asks), claims: patterns.map(regex), notDone: notDone)
    }

    /// A claim is taken back by a "not" before it in its own clause ("I couldn't set the timer").
    /// Also read by the cloud path's check (`CloudActionClaim`).
    static func claims(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
            guard let range = Range(match.range, in: text) else { return false }
            let clause = text[..<range.upperBound].split { ",;:\u{2014}".contains($0) }.last.map(String.init) ?? ""
            return !matches(negated, clause)
        }
    }

    private static let negated = regex(#"\bnot\b|n't\b|\bcannot\b|\bunable\b|\bnever\b|\bno\s+(?:alarm|timer|reminder|event)\b|\bwould you like\b|\bwant me to\b|\bshould i\b|\bi can\b|\bi could\b"#)

    // MARK: - Words

    private static func isQuestion(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
    }

    private static func agrees(_ said: String) -> Bool {
        let all = words(said)
        guard let first = all.first, all.count <= 5 else { return false }
        return ["yes", "yeah", "yep", "ok", "okay", "sure", "please"].contains(first)
            || all.prefix(2) == ["go", "ahead"] || all.prefix(2) == ["do", "it"]
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    }

    /// Lower case, straight apostrophes.
    static func normalised(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
    }

    /// Sentences, each with its end mark. A full stop between digits ("6.30"), inside "a.m." or
    /// followed by a lower-case word isn't one.
    static func sentences(in text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            guard ".!?".contains(character) else { continue }
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            let previous = index > 0 ? characters[index - 1] : " "
            if character == ".", previous.isNumber, next.isNumber { continue }
            if character == ".", next.isLetter { continue }
            guard next.isWhitespace || "\"'\u{201D}\u{2019})".contains(next) else { continue }
            // "6:30 a.m. tomorrow": a sentence doesn't go on in lower case.
            if let following = characters[(index + 1)...].first(where: { !$0.isWhitespace }), following.isLowercase { continue }
            parts.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts.filter { !$0.isEmpty }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
