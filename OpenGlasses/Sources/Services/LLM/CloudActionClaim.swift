import Foundation

/// A cloud model's reply that says something was asked, sent or set for the wearer when no call did it.
///
/// On a phone (2026-12-29) "ask my computer which branch the project is on" was answered as if the
/// question had gone to the computer. Nothing had been called and nothing arrived there.
/// `CloudSaveClaim` covers saves on an open job and nothing else, so the reply was said as written.
/// This is the same check for the things the wearer asks Avenkin to do elsewhere, on or off a job:
/// a question or a task for their computer or agent, a message, a reminder, a timer, an alarm. Pure.
///
/// The rules, in order:
/// 1. A turn that only asks ("Did you ask my computer?") or wants words written or read out is not checked: the
///    answer says "asked" or "sent" without claiming to have just done it.
/// 2. A claim is a sentence that says one of these was done, or is being done now. On a turn that
///    asked for one, a bare "Done." or "I've sent it" claims it too.
/// 3. The claim is backed by a call this turn that could have done it and was not refused. A tool
///    this app didn't write backs anything, since what it does is not known here, and so does a call
///    nobody could confirm: neither may be denied.
/// 4. On a turn that asked for nothing ("Thanks"), only the assistant's own "I've…" is read, and the
///    same thing done earlier in the conversation backs it. A conversation loaded back from storage
///    has lost its calls, so there an earlier one is taken as possible.
/// 5. Unbacked, the shared tool loop asks the model once more with the tools still offered. A reply
///    that still claims has those sentences taken out and what wasn't done said in their place.
///
/// The wording is English, as the other claim checks are. Timers, alarms and reminders are read with
/// the patterns Apple's model is held to (`AppleEverydayAction`).
enum CloudActionClaim {

    enum Kind: CaseIterable {
        case agent, message, reminder, timer, alarm

        /// Said in place of a claim nothing backs. Must not read as a claim itself.
        var notDone: String {
            switch self {
            case .agent: return "Nothing was sent to your computer or agent."
            case .message: return "That message wasn't sent."
            case .reminder: return "No reminder was set."
            case .timer: return "No timer was set."
            case .alarm: return "No alarm was set."
            }
        }

        /// This app's tools that can do it. Generous on purpose: a tool missing here would have the
        /// app deny something that was done.
        fileprivate var tools: Set<String> {
            switch self {
            // One set for both: "your estate agent" gets a message, and a message can go to an agent.
            case .agent, .message:
                return ToolEffectClassifier.messagingTools
                    .union(["code_agent", "send_picture", "ring", "medical_export"])
            case .reminder, .timer, .alarm:
                return ["reminder", "set_timer", "set_alarm", "calendar", "geofence", "car_reminder", "keep_asking", "watch", "shifts", "contextual_note",
                        "parking", "pomodoro", "goals", "manage_schedule", "smart_home", "home_assistant"]
            }
        }
    }

    /// Tools of this app that run other tools or something the wearer made, so they may do any of it.
    static let mayDoAnything: Set<String> = ToolEffectClassifier.arbitraryCapabilityTools.union([
        "quick_action", "voice_skills", "openclaw_skills", "propose_chain", "propose_task", "task", "playbook",
        "capture_flow", "build_addon",
    ])

    // MARK: - What was done

    /// One call, as much as the rule reads.
    struct Call: Equatable {
        let name: String
        /// It ran and answered, or may have run. False when it was refused or never reached.
        let ran: Bool
        /// A tool this app ships, rather than a connected server's or the gateway's.
        var isNative = true
        /// It could have changed something, as this app classes its tools. Read for a bare "Done."
        var changes = true
        /// The tool's own answer, for a refusal worded as an ordinary result.
        var resultText = ""

        init(name: String, ran: Bool, isNative: Bool = true, changes: Bool = true, resultText: String = "") {
            self.name = name
            self.changes = changes
            self.ran = ran
            self.isNative = isNative
            self.resultText = resultText
        }

        init(_ call: AttemptToolLedger.Call) {
            self.init(name: call.tool, ran: call.ran, isNative: call.isNative,
                      changes: call.effect != .readOnly, resultText: call.result ?? "")
        }
    }

    static func does(_ call: Call, _ kind: Kind) -> Bool {
        guard call.ran, !isRefusal(call) else { return false }
        return !call.isNative || mayDoAnything.contains(call.name) || kind.tools.contains(call.name)
    }

    /// Whether the tool's answer says it did nothing. A refusal not listed here backs a claim, as a
    /// call always did before this check.
    static func isRefusal(_ call: Call) -> Bool {
        refusals[call.name]?.contains(where: call.resultText.hasPrefix) == true
    }

    private static let refusals: [String: [String]] = [
        "code_agent": ["Avenkin isn't allowed to work on its own", "What should", "Which computer?", "There's no paired computer",
                       "The user chose to keep the running job", "The running job couldn't be stopped",
                       "A job is already running", "Couldn't start the agent", "No agent run is active",
                       "No agent is set up", "No remote agent is set up", "I can't stop a Claude task",
                       "Check-ins can be from", "Check-ins are for", "Past conversations are on", "Unknown agent action"],
        "send_message": ["No recipient", "No message body", "No contact found", "Multiple contacts match",
                         "Couldn't compose", "Messages didn't open"],
        "reminder": ["Reminders access denied", "Unknown action", "No reminder text", "The due_at value",
                     "That due date is in the past"],
        "calendar": ["Calendar access denied", "Unknown action", "No event title", "Couldn't create event",
                     "Nothing was added", "Nothing was changed", "Okay, nothing was changed",
                     "The user wasn't asked"],
        "keep_asking": ["Not set", "What should I keep", "What time should I", "I couldn't read", "It's too late in the day",
                        "The deadline has to", "Every one of those days", "That time has already passed",
                        "The keep-asking list can't", "There is nothing it keeps", "No reminder has that id",
                        "None of them has", "Which one? Nothing was changed", "Not removed", "Unknown action"],
        "watch": ["Not set", "Not changed", "The list of what", "Nothing is being watched", "Nothing watched has",
                  "Which one? Nothing was changed", "Unknown action"],
        "shifts": ["Nothing was changed", "Nothing needed changing", "No shifts are set", "The user's shifts can't",
                   "Those are already", "The user wasn't asked", "Unknown action"],
        "set_timer": ["Missing timer duration", "Timer must be"],
        "set_alarm": ["No time provided", "Couldn't parse time", "Couldn't set", "Nothing was cancelled", "No alarms to cancel"],
    ]

    /// What the conversation did before this turn, for a later mention of it.
    struct Earlier: Equatable {
        private(set) var kinds: Set<Kind> = []
        /// The history came back from storage with its words and without its calls.
        var restored = false

        mutating func note(_ calls: [Call]) {
            for call in calls { kinds.formUnion(Kind.allCases.filter { does(call, $0) }) }
        }
    }

    // MARK: - The turn

    /// One turn's words, read once, and what its calls and the conversation back.
    struct Turn {
        /// What the wearer asked to have done.
        let asked: Set<Kind>
        /// The turn asks for something now, so only its own calls can back a claim.
        let wantsItNow: Bool
        /// False for a turn that only asks, or wants words written.
        let isChecked: Bool
        private let assistantName: String
        private let earlier: Earlier
        private let calls: () -> [Call]

        /// - Parameter offered: the assistant's last reply asked something, so a bare "yes" is a request.
        init(_ words: String, offered: Bool = false, earlier: Earlier = Earlier(),
             assistantName: String = Config.assistantName, calls: @escaping () -> [Call] = { [] }) {
            let said = AppleEverydayAction.normalised(words)
            let start = CloudActionClaim.clauseStart(assistantName: assistantName)
            let asked = Set(Kind.allCases.filter { CloudActionClaim.asks($0, in: said, start: start) })
            self.asked = asked
            wantsItNow = !asked.isEmpty || matches(again, said) || (offered && matches(agrees, said))
            isChecked = wantsItNow || !(matches(writes, said)
                                        || (AppleReplyCheck.isQuestion(said) && !AppleReplyCheck.isRequest(said)))
            self.assistantName = assistantName
            self.earlier = earlier
            self.calls = calls
        }

        /// Whether a streamed sentence waits until the loop has decided: it may be a claim.
        func holds(_ sentence: String) -> Bool {
            isChecked && !CloudActionClaim.claims(in: sentence, asked: asked, anyVoice: true,
                                                  assistantName: assistantName).isEmpty
        }

        /// Whether `reply` says something was done that nothing did.
        func isUnbacked(_ reply: String) -> Bool {
            sentences(in: reply).contains { !missing(in: $0).isEmpty }
        }

        /// `reply` with each such sentence taken out, and what wasn't done said where the first stood.
        func withoutClaims(_ reply: String) -> String {
            let parts = sentences(in: reply).map { (text: $0, missing: missing(in: $0)) }
            let kinds = Kind.allCases.filter { kind in parts.contains { $0.missing.contains(kind) } }
            guard !kinds.isEmpty else { return reply }
            var said = false
            var out = ""
            for part in parts {
                if part.missing.isEmpty { out += part.text; continue }
                guard !said else { continue }
                said = true
                let trailing = String(part.text.reversed().prefix(while: \.isWhitespace).reversed())
                out += (kinds.map(\.notDone) + [askAgain]).joined(separator: " ") + (trailing.isEmpty ? " " : trailing)
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private func sentences(in reply: String) -> [String] {
            isChecked ? LocalClaimStreamGate.sentences(in: reply) : []
        }

        /// The kinds `sentence` claims and nothing did.
        private func missing(in sentence: String) -> Set<Kind> {
            let claimed = CloudActionClaim.claims(in: sentence, asked: asked, anyVoice: wantsItNow,
                                                  assistantName: assistantName)
            guard !claimed.isEmpty else { return [] }
            let made = calls()
            // "Done." names nothing, so anything done this turn may be what it means.
            if CloudActionClaim.claims(in: sentence, asked: [], anyVoice: false, assistantName: assistantName).isEmpty,
               CloudActionClaim.isBare(sentence, assistantName: assistantName),
               made.contains(where: { $0.ran && $0.changes && !CloudActionClaim.isRefusal($0) }) { return [] }
            let saysEarlier = matches(earlierWords, AppleEverydayAction.normalised(sentence))
            return claimed.filter { kind in
                if made.contains(where: { CloudActionClaim.does($0, kind) }) { return false }
                guard wantsItNow else {
                    return !(earlier.restored || earlier.kinds.contains(kind) || saysEarlier)
                }
                // Asked for now: only a sentence that says it was before can rest on an earlier call.
                if saysEarlier { return !(earlier.restored || earlier.kinds.contains(kind)) }
                return true
            }
        }
    }

    static let askAgain = "Please ask me again."

    /// What the model is told on the one re-ask. Read by the model, never spoken.
    static let correction = "You said you had asked, sent, started or set something for the user, but no tool call in "
        + "this turn did it, so it has not happened. If they asked for it, call the tool now; if its definition is "
        + "not attached, look it up first. Otherwise say plainly that it has not been done. Never say something was "
        + "asked, sent, started or set unless a tool result in this turn says so."

    // MARK: - What is asked for

    private static let agentWords = #"(?:computer|mac|macbook|imac|laptop|desktop|pc|agent|claude|codex|openclaw|hermes)\b"#
    /// "your computer", "the agent on your Mac", "Claude". Words between belong to the name ("the
    /// office computer"), so "I've told Sam the computer is fixed" is about Sam.
    private static let anAgent = #"(?:(?:your|the|my|this|a|an|[\w-]+'s)\s+"#
        + #"(?:(?!(?:your|the|my|this|that|a|an|i|you|to|on|in|at|with|for|about|if|is|was|has)\b)[\w'-]+\s+){0,2}?)?"#
        + agentWords

    /// Where a request can begin: the turn's start, after a stop or a comma, or after "and", "please",
    /// "can you", the assistant's name. Not "did you ask my computer".
    private static func clauseStart(assistantName: String) -> String {
        let name = NSRegularExpression.escapedPattern(for: assistantName.trimmingCharacters(in: .whitespaces).lowercased())
        return #"(?:^\s*|[.!?,;:]\s*|\b(?:and|then|so|please|now|just|also|ok|okay|yes|no|hey|well|right|actually|again|"#
            + #"(?:can|could|would|will)\s+(?:you|we)|(?:want|need|like)\s+you\s+to"# + (name.isEmpty ? "" : "|\(name)")
            + #")\s+)(?:(?:please|just|now|also|quickly)\s+)*"#
    }

    private static func asks(_ kind: Kind, in said: String, start: String) -> Bool {
        let pattern: String
        switch kind {
        case .agent:
            pattern = #"(?:(?:ask|tell|get|have|message|check\s+with)\s+"# + anAgent
                + #"|(?:start|run|launch|kick\s+off)\s+(?:[\w'-]+\s+){0,4}(?:agent|coding\s+(?:job|task|run))\b"#
                + #"|send\b[^.!?]{0,60}\bto\s+"# + anAgent + ")"
        case .message:
            pattern = #"(?:(?:text|message|e-?mail|reply\s+to|write\s+back\s+to)\s+\S|send\b|let\s+(?!me\b|us\b)[\w'-]+\s+know\b"#
                + #"|(?:tell|ask)\s+(?!me\b|us\b|an?\b|"# + anAgent + #")[\w'-]+)"#
        case .reminder:
            pattern = #"(?:remind\s+(?:me|us)\b|(?:set|add|make|create|put)\b[^.!?]{0,40}\breminders?\b|don't\s+let\s+me\s+forget\b)"#
        case .timer:
            pattern = #"(?:(?:set|start|put|make|give\s+me)\b[^.!?]{0,40}\btimers?\b)"#
        case .alarm:
            pattern = #"(?:wake\s+me\b|(?:set|make|put)\b[^.!?]{0,40}\balarms?\b)"#
        }
        return matches(regex(start + pattern), said)
    }

    /// "Try again", "Do it": a request whatever came before it.
    private static let again = regex(
        #"^\W*(?:(?:yes|yeah|ok|okay|please|no|then)\b\W*)*(?:try\s+(?:it\s+|that\s+)?again|again\b|do\s+(?:it|that|so)\b|"#
        + #"go\s+ahead|send\s+(?:it|that)\b|ask\s+(?:it|them|again)\b)"#)
    /// A yes on its own, which asks for something only when something was offered.
    private static let agrees = regex(#"^\W*(?:yes|yeah|yep|yup|sure|ok|okay|please)\b(?!.*\b(?:thanks|thank)\b)(?:\W+\w+){0,4}\W*$"#)
    /// Words the wearer wants written, or read to them. The "I've sent" in the reply is then someone
    /// else's.
    private static let writes = regex(
        #"\b(?:write|draft|compose|translate|read|summari[sz]e|rephrase|reword|rewrite|proofread|how\s+(?:do|would)\s+(?:i|you)\s+say)\b"#)
    private static let earlierWords = regex(
        #"\b(?:earlier|previously|before|ago|yesterday|already|last\s+(?:time|night|week)|this\s+morning)\b"#)

    // MARK: - What is claimed

    /// The kinds `sentence` says were done.
    ///
    /// - Parameter anyVoice: read "Message sent." and "Your computer has been asked" too, not only
    ///   "I've…". Off on a turn that asked for nothing, where they may describe what the wearer
    ///   already has ("Your alarm is set for 7").
    static func claims(in sentence: String, asked: Set<Kind>, anyVoice: Bool,
                       assistantName: String = Config.assistantName) -> Set<Kind> {
        let text = statement(sentence)
        guard !text.isEmpty else { return [] }
        let name = NSRegularExpression.escapedPattern(for: assistantName.trimmingCharacters(in: .whitespaces).lowercased())
        let patterns = Patterns.named(name)
        guard anyVoice || matches(patterns.firstPerson, text) else { return [] }

        var found: Set<Kind> = []
        if patterns.agent.contains(where: { holds($0, text) }) { found.insert(.agent) }
        if patterns.message.contains(where: { holds($0, text) }) { found.insert(.message) }
        for (kind, tool) in [(Kind.reminder, "reminder"), (.timer, "set_timer"), (.alarm, "set_alarm")]
        where AppleEverydayAction.kinds[tool]?.claims.contains(where: { holds($0, text) }) == true {
            found.insert(kind)
        }
        // "I've sent your question to your computer" is one thing, not two.
        if found.contains(.agent), !asked.contains(.message) { found.remove(.message) }
        guard found.isEmpty, patterns.bare.contains(where: { holds($0, text) }) else { return found }
        // "Done.", "I've sent it": the thing this turn asked for. "Ask it again" names nothing, so
        // there the claim's own verb says which.
        guard asked.isEmpty, anyVoice else { return asked }
        if matches(askedVerb, text) { return [.agent] }
        return matches(sentVerb, text) ? [.message] : []
    }

    /// Whether `sentence` claims without naming what: "Done.", "I've sent it."
    fileprivate static func isBare(_ sentence: String, assistantName: String) -> Bool {
        let name = NSRegularExpression.escapedPattern(for: assistantName.trimmingCharacters(in: .whitespaces).lowercased())
        let text = statement(sentence)
        return Patterns.named(name).bare.contains { holds($0, text) }
    }

    private static let askedVerb = regex(#"\bask(?:ed|ing)\b"#)
    private static let sentVerb = regex(#"\b(?:sent|sending|texted|messaged|passed|forwarded|relayed)\b"#)

    /// The part of a sentence that states something, in lower case: quoted words are someone's, and a
    /// question's last clause asks.
    private static func statement(_ sentence: String) -> String {
        var text = AppleEverydayAction.normalised(sentence).trimmingCharacters(in: .whitespacesAndNewlines)
        text = quoted.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "that")
        guard text.hasSuffix("?") else { return text }
        guard let cut = text.lastIndex(where: { ",;:\u{2014}".contains($0) }) else { return "" }
        return String(text[..<cut])
    }

    private static let quoted = regex(#"["\u201C][^"\u201D]*["\u201D]"#)

    /// A claim is taken back by a "not" or a "nothing" in its clause, or by a word that makes it a
    /// condition.
    private static func holds(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        guard AppleEverydayAction.claims(pattern, text),
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return false }
        let clause = text[..<range.upperBound].split { ",;:\u{2014}".contains($0) }.last.map(String.init) ?? ""
        return !matches(takenBack, clause)
    }

    private static let takenBack = regex(#"\b(?:once|after|when|if|until|unless|as\s+soon\s+as|have\s+i|had\s+i|whether|"#
        + #"nothing|nobody|no\s+one|none|no\s+(?:message|text|question|request|e-?mail))\b"#)

    /// The claim wordings, with the assistant's own name in them ("Avenkin has asked your computer").
    private struct Patterns {
        let agent: [NSRegularExpression]
        let message: [NSRegularExpression]
        let bare: [NSRegularExpression]
        let firstPerson: NSRegularExpression

        static func named(_ name: String) -> Patterns {
            lock.lock()
            defer { lock.unlock() }
            if let made = cache[name] { return made }
            let made = Patterns(name)
            cache[name] = made
            return made
        }

        private static let lock = NSLock()
        nonisolated(unsafe) private static var cache: [String: Patterns] = [:]

        private init(_ name: String) {
            let adverb = #"(?:(?:just|now|already|also|successfully|actually|gone\s+ahead\s+and)\s+)*"#
            // A bare "I" only where a clause starts: "the message I sent Sam" is about one that exists.
            let named = name.isEmpty ? "" : #"|\b"# + name + #"\s+has"#
            let did = #"(?:\b(?:i've|i\s+have|we've|we\s+have)"# + named
                + #"|(?:^|[.!,;:\u2014]\s*|\b(?:and|so|then|ok|okay|done|yes)\s+)i)\s+"# + adverb
            let doing = #"\b(?:i'm|i\s+am)\s+"# + adverb
            let been = #"(?:has\s+been|have\s+been|was|is|is\s+being)\s+"# + adverb
            let opening = #"^\W*(?:(?:ok|okay|sure|alright|right|yes|great|done)\b\W*)*"#
            // Not "to your phone": the wearer's own devices are where Avenkin shows things.
            let someone = #"to\s+(?!you\b|(?:your|the)\s+(?:i?phone|glasses|watch|display|lens|screen|clipboard|notes?|calendar|car)\b)\S"#
            let aMessage = #"\b(?:message|text|e-?mail|reply|invite|invitation)\b"#

            agent = [
                did + #"(?:asked|told|messaged|queried|pinged|checked\s+with|reached\s+out\s+to)\s+"# + anAgent,
                did + #"(?:sent|passed|put|forwarded|relayed|handed|given)\b[^.!?]{0,60}\bto\s+"# + anAgent,
                did + #"(?:started|launched|kicked\s+off|dispatched|queued)\b[^.!?]{0,40}\b(?:agent|claude|codex|coding\s+(?:job|task|run))\b"#,
                did + #"(?:started|launched|kicked\s+off|queued)\b[^.!?]{0,60}\bon\s+"# + anAgent,
                doing + #"(?:asking|telling|checking\s+with)\s+"# + anAgent,
                #"\b"# + agentWords + #"'s\s+(?:now\s+)?been\s+"# + adverb + #"(?:asked|told|sent)\b"#,
                doing + #"(?:sending|passing|putting|starting|launching)\b[^.!?]{0,60}\b"# + agentWords,
                #"\b"# + agentWords + #"(?:\s+[\w'-]+){0,3}?\s+"# + been + #"(?:asked|told|sent|started)\b"#,
                #"\b(?:sent|passed|put)\s+(?:on\s+)?to\s+"# + anAgent,
                #"\b"# + agentWords + #"(?:\s+[\w'-]+){0,3}?\s+(?:is|has)\s+"# + adverb + #"(?:working|started)\s+on\s+(?:it|that|this)\b"#,
                opening + #"(?:asked|told|messaged|asking|telling|messaging)\s+"# + anAgent,
            ].map(regex)

            message = [
                did + #"(?:texted|messaged|e-?mailed|replied\s+to)\s+(?!you\b|"# + anAgent + #")\S"#,
                did + #"(?:sent|forwarded|delivered)\s+(?!you\b)[^.!?]{0,40}"# + aMessage,
                did + #"(?:sent|forwarded|passed)\s+(?!you\b)[^.!?]{0,60}\b"# + someone,
                did + #"(?!you\b)[^.!?]{0,60}\band\s+(?:sent|forwarded)\s+(?!you\b)[^.!?]{0,40}\b"# + someone,
                did + #"let\s+(?!you\b)(?:[\w'-]+\s+){1,4}know\b"#,
                #"(?:"# + doing + "|" + opening + #"|^\W*on\s+it\W+)(?:sending|texting|messaging|e-?mailing)\s+(?!you\b)[^.!?]{0,40}(?:"# + aMessage + #"|\b"# + someone + ")",
                aMessage + #"[^.!?]{0,40}\s"# + been + #"(?:sent|delivered)\b"#,
                aMessage + #"(?:\s+to\s+[\w'-]+(?:\s+[\w'-]+)?)?\s+sent\b"#,
            ].map(regex)

            bare = [
                opening + #"(?:(?:it's|that's|it\s+is|that\s+is|all)\s+)?(?:been\s+)?"#
                    + #"(?:done|all\s+set|taken\s+care\s+of|asked|sent|texted|messaged)\s*(?:$|[.!,;:\u2014])"#,
                did + #"(?:asked|told|sent|messaged|texted|passed|forwarded|relayed|submitted|started|queued|set|done|scheduled)\s+"#
                    + #"(?:it|that|this|them|him|her|those|(?:your|the)\s+(?:question|request|task|job))\b"#,
                did + #"(?:asked|done\s+so)\s*(?:$|[.!,;:\u2014])"#,
                doing + #"(?:asking|sending|doing|starting)\s+(?:it|that|this|them|him|her|(?:your|the)\s+(?:question|request))\b"#,
                #"\b(?:question|request|it|that)\s+"# + been + #"(?:asked|sent|submitted)\b"#,
            ].map(regex)

            firstPerson = regex(#"\b(?:i've|i\s+have|i'll|i\s+will|i'm|i\s+am|i|we've|we\s+have)\b"#
                                + (name.isEmpty ? "" : #"|\b"# + name + #"\s+has\b"#))
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
