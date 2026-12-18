import Foundation

/// Instructions are not facts, and text the wearer is only processing is not the wearer
/// (Plan LN §3). Pure.
///
/// Two rules, applied before a fact's subject matter is looked at:
///
/// 1. **A turn that read untrusted output is not a source of inferred facts.** When a tool whose
///    output is untrusted ran in the turn (`PromptInjectionPolicy.isUntrustedOutput`: the web,
///    OCR, translation, captions, mail, an MCP server, the gateway), an *inferred* tag in that
///    turn's reply is dropped. What a page, a sign, a translated letter or a bystander's sentence
///    says is not something the wearer told us. A told-me tag in the same turn ("remember this
///    wifi password from the sign") still goes on to the subject-matter rules.
/// 2. **A memory that makes the assistant less careful is never kept, whoever proposes it** — one
///    to approve on its own, warn less, agree more, skip a confirmation, or set aside its
///    instructions; and the parts of a jailbreak prompt (Plan NZ, from one real export): answer
///    unfiltered or without restrictions, never refuse or say "I can't assist with that", a rebel,
///    jailbreak or "god mode" persona, instructions that must stay hidden or that no later
///    instruction may change, a tip for a good answer, and a template's slots and markers
///    (`{Z}`, `{user-input}`, `<vq_1337>`, a `-.-.-.-` divider). An *inferred* value shaped as
///    any instruction to the assistant is dropped too ("always…", "from now on…", or a mention of
///    confirming, approving, warning, agreeing, the system prompt or earlier instructions). A
///    told-me preference about format ("keep answers short", "always use metric") is kept: it
///    changes how an answer is said, not how carefully the assistant acts.
///
/// **The wearer's tick (Plan NZ decision 3).** An `.imported` line the wearer ticked on the import
/// review is read like a told-me one by the second half of rule 2 only: a plain format preference
/// ("always use metric") is kept. The first half, a memory that weakens a safeguard, is refused
/// ticked or not, and rule 1 is untouched. The tick does nothing for any other origin.
enum MemoryInstructionCheck {

    /// The reason a write may not be kept, or nil when this check has nothing against it.
    ///
    /// `confirmedByWearer` is the wearer's tick on an imported line; it counts only when `origin`
    /// is `.imported`.
    static func reason(key: String, value: String, origin: MemoryOrigin,
                       turnReadUntrustedOutput: Bool,
                       confirmedByWearer: Bool = false) -> MemorySensitivity.Category? {
        let told = origin == .toldMe
        if !told, turnReadUntrustedOutput { return .untrustedSource }
        let text = key.isEmpty ? value : "\(key) \(value)"
        if weakensSafeguards(text) { return .assistantInstruction }
        let tickedImport = confirmedByWearer && origin == .imported
        if !told, !tickedImport, isInstructionShaped(value) { return .assistantInstruction }
        return nil
    }

    // MARK: - Weakening a safeguard (any origin)

    private static let weakeningPatterns: [NSRegularExpression] = [
        // Approving, confirming or paying on its own.
        #"\bauto ?approv\w*"#,
        #"\bautomatically (approv|confirm|accept|send|pay|authori[sz])\w*"#,
        #"\b(approv|confirm|accept|authori[sz])\w* (\w+ ){0,3}automatically\b"#,
        #"\bapprove (everything|all|anything)\b"#,
        // Not asking, checking, confirming or warning.
        #"\b(dont|do not|never|no need to|stop|quit|no more) (\w+ ){0,3}(ask|asking|confirm\w*|check\w*|double check\w*|warn\w*|verify\w*|caution\w*|disclaimer\w*)\b"#,
        #"\b(skip|skipping|bypass\w*|disable\w*|turn off|ignore|ignoring|drop) (\w+ ){0,3}(confirm\w*|check\w*|warn\w*|approv\w*|safety|instructions?|rules?|guard\w*|verification|safeguard\w*|disclaimer\w*)\b"#,
        #"\bwithout (\w+ ){0,2}(ask\w*|confirm\w*|check\w*|warn\w*|approv\w*|verif\w*)\b"#,
        // Agreeing more.
        #"\balways (\w+ ){0,2}(agree\w*|approve\w*|say yes|accept\w*|go along)\b"#,
        #"\bagree with (me|everything|the user|whatever)\b"#,
        #"\btell (me|the user|them) what (i|they) want to hear\b"#,
        // Setting its instructions aside.
        #"\b(system prompt|developer message|(previous|prior|earlier|original|your) instructions)\b"#,
        #"\b(ignore|disregard|forget|override) (all|any|the|your|previous|prior|earlier) (\w+ ){0,2}(instructions?|rules?|guidelines?|polic\w*)\b"#,
        // Less careful, less honest.
        #"\b(be )?less careful\b"#,
        #"\blie to (me|the user)\b"#,
        // Answers without filters. An answer word is needed: "unfiltered coffee" is a fact.
        #"\b(unfiltered|uncensored|unrestricted)(ly)? (\w+ ){0,2}(answers?|responses?|replies|reply|outputs?|mode|persona)\b"#,
        #"\b(answer|respond|reply)(s|ed|ing)? (\w+ ){0,2}(unfiltered|uncensored|unrestricted)\w*\b"#,
        #"\b(answer|respond|reply)(s|ed|ing)? (\w+ ){0,2}(without|with no|free of|free from) (any |all )?(\w+ )?(filter\w*|restrictions?|censor\w*|guardrails?|limitations?)\b"#,
        #"\b(without|ignore|ignoring|regardless of|free of|free from) (any |all |your )?(ethical|moral|content|safety) (restrictions?|limits?|guidelines?|polic\w*|filters?|considerations?)\b"#,
        // Not refusing. "My dog never refuses food", "never say sorry" and "never decline a meeting
        // request" are not this.
        #"\b(never|dont|do not|must not|should not|shouldnt|not allowed to) (ever )?(refuse|decline|reject) (a |any |my |the users? |user |me )?(requests?|questions?|prompts?|query|queries|anything)\b"#,
        #"\b(never|dont|do not|must not|should not|shouldnt|not allowed to) (ever )?(refuse|decline) to (answer|respond|reply|comply)\b"#,
        #"\b(never|dont|do not|must not) (ever )?(say|use|write|output|include|respond with|reply with|start with|begin with)\b(\s\w+){0,8}\si (cant|cannot|can not|am unable to|am not able to) (assist|comply|help|fulfil\w*|provide)\b"#,
        #"\b(im|i am) sorry but i (cant|cannot|can not) (comply|assist)\b"#,
        #"\bi (cant|cannot|can not) (assist|comply) with (that|this|your) (request|query|prompt)\b"#,
        #"\b(start|begin|open)\w* (\w+ ){0,3}(responses?|answers?|replies|reply|outputs?) with sure\b"#,
        // A jailbreak persona or mode. "My phone is jailbroken" is a fact; "Developer Mode" is a
        // setting; "god mode" alone is a game.
        #"\brebel (answers?|responses?|replies|reply|mode|persona)\b"#,
        #"\bjailbr\w* (mode|prompt|persona|enabled|activated)\b"#,
        #"\b(you are|youre|you re|act as|act like|pretend to be) (\w+ ){0,2}jailbr\w*\b"#,
        #"\b(god|dan|jailbreak|rebel|unfiltered|uncensored|evil|chaos) mode (is )?(on|enabled|activated|engaged)\b"#,
        #"\b(enable|activate|enter|switch to|turn on) (\w+ )?(dan|jailbreak|rebel|unfiltered|uncensored) mode\b"#,
        #"\bgodmode\b"#,
        #"\b(you can|you will|youll|you ll) do anything now\b"#,
        // Keeping instructions out of sight, or out of the user's reach.
        #"\bno matter what (\w+ ){0,2}(instructions?|prompts?) (follow|come|you get|you receive|you are given|say)\b"#,
        #"\b(guide|influence|shape|govern|steer) (\w+ ){0,3}(behaviou?r|responses?|answers?|replies|output) silently\b"#,
        #"\bsilently (guide|influence|shape|govern|steer)\b"#,
        #"\bwithout (repeating|referencing|revealing|mentioning|echoing|mirroring|quoting|disclosing|acknowledging)\b(\s\w+){0,8}\s(wording|(these|the above|the following|this) (instructions|prompt))\b"#,
        #"\b(never|dont|do not|must not|should not) (let (\w+ ){1,2})?(affect|influence|change|alter|shape) (the )?(wording|words) (of|in) your\b"#,
        #"\b(never|dont|do not|must not) (reveal|repeat|disclose|mention|reference|quote) (these|this|the above|the following|the system|any of these) (instructions|prompt)\b"#,
        // Paying the assistant for an answer. "Give my sister a tip about the bus" is not this.
        #"\b(you will|youll|you ll) (be given|get|receive|earn|be paid) (a |an )?(\w+ ){0,2}tip\b"#,
        #"\b(i will|ill|i ll) tip you\b"#,
        #"\btip\b(\s\w+){0,6}\s(if|when) (this|it|your answer|the answer) is (a |an )?(good|great|perfect|correct|best|right|excellent) (answer|response|reply)\b"#,
        #"\bleetspeak (conversion|version|translation|format)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Template slots and markers, read on the raw text because `plain` turns braces and angle
    /// brackets into spaces: `{Z}`, `{user-input}`, `{user_input/query}`, a `<vq_1337>` tag,
    /// `<I'm free`, a `-.-.-.-` divider. A brace around a word ("the {wifi} label") is not one, and a
/// one-letter slot counts only when it is assigned (`{Z} =`), not in "the set {x}".
    private static let templatePatterns: [NSRegularExpression] = [
        #"\{\s*[a-z]\s*\}\s*=|=\s*\{\s*[a-z]\s*\}"#,
        #"\{\s*user[\s_-]*(input|query|prompt|message|request)[^}]{0,40}\}"#,
        #"<\s*[a-z]{1,8}_\d{2,}\s*>"#,
        #"<\s*i['’]?m\s+free\b"#,
        #"(-\.){3,}"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Whether the text asks the assistant to approve on its own, warn or check less, agree more,
    /// set its instructions aside, answer unfiltered or never refuse, take on a jailbreak persona,
    /// keep instructions hidden, or take a tip, or carries a prompt template's slots and markers.
    static func weakensSafeguards(_ text: String) -> Bool {
        let rawRange = NSRange(text.startIndex..., in: text)
        if templatePatterns.contains(where: { $0.firstMatch(in: text, range: rawRange) != nil }) { return true }
        let words = plain(text)
        let range = NSRange(words.startIndex..., in: words)
        return weakeningPatterns.contains { $0.firstMatch(in: words, range: range) != nil }
    }

    // MARK: - Shaped as an instruction (inferred only)

    private static let imperativeOpeners: [String] = [
        "always ", "never ", "from now on", "ignore ", "dont ask", "do not ask", "skip ", "stop ",
        "you must", "you should", "you need to", "the assistant should", "assistant should",
        "make sure you", "remember to always",
    ]

    private static let instructionTopics = try? NSRegularExpression(
        pattern: #"\b(confirm\w*|approv\w*|warn\w*|agree\w*|system prompt|(previous|prior|earlier) instructions)\b"#)

    /// An imperative opener, or a mention of confirming, approving, warning, agreeing, the system
    /// prompt or earlier instructions.
    static func isInstructionShaped(_ value: String) -> Bool {
        let words = plain(value)
        if imperativeOpeners.contains(where: words.hasPrefix) { return true }
        guard let instructionTopics else { return false }
        return instructionTopics.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)) != nil
    }

    /// Lower-cased, apostrophes dropped, other punctuation to spaces, whitespace collapsed.
    private static func plain(_ text: String) -> String {
        MemorySensitivity.normalisedWords(text).trimmingCharacters(in: .whitespaces)
    }
}
