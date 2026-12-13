import Foundation

/// A cloud model's reply that says something was saved on the job when nothing this turn saved it.
///
/// Apple's model has `AppleReplyCheck` and the downloaded models have `LocalToolLoop.unbackedClaim`.
/// The cloud path had neither: "Done, I've recorded supply air at 140" with no call behind it went
/// to the wearer as the model wrote it, and a reading the technician believes is on the customer's
/// record was never there. This is the cloud path's check, on the same claim patterns the
/// downloaded models are held to. Pure.
///
/// The rules, in order:
/// 1. Only on a job, and never on a turn that only asks ("Has the pressure been recorded?"): the
///    answer to a question about the record says "recorded" without claiming to have done it.
/// 2. A reply claims a save when it matches one of `LocalToolLoop`'s logging claims or says a job
///    number was set. A memory command in the reply is the app's own save, so it claims nothing.
/// 3. The claim is backed by any call this turn that completed and either changed something or
///    read the job's record (the model is then reading back what the record holds). A reading the
///    tool refused backs nothing.
/// 4. Unbacked, the shared tool loop asks the model once more, with tools still offered. A reply
///    that still claims has each claiming sentence taken out and `notSavedLine` said once in their
///    place. The speech stream holds a claiming sentence back until the loop has decided, so the
///    false claim is never heard (`DirectReplySpeechStream.holdSentence`).
enum CloudSaveClaim {

    /// One call of the turn, as much as the rule reads.
    struct Call: Equatable {
        let name: String
        let completed: Bool
        let readOnly: Bool
        /// The tool's own answer when it completed, for the `reading` tool's worded refusals.
        var resultText = ""
    }

    /// Said once in place of the sentences that claimed a save. English, as the claim patterns are.
    static let notSavedLine = "I haven't saved that. Please say it again."

    /// What the model is told on the one re-ask. Read by the model, never spoken.
    static let correction = "You said it was recorded or saved, but no tool call in this turn saved anything, "
        + "so nothing is on the job. Call the tool now, or say plainly that it has not been saved. "
        + "Never say something was recorded, logged or saved unless a tool result in this turn says so."

    /// Whether a turn is checked at all: there is a job, and the wearer did more than ask.
    static func applies(toTurn turn: String, jobOpen: Bool) -> Bool {
        guard jobOpen else { return false }
        return !(AppleReplyCheck.isQuestion(turn) && !AppleReplyCheck.isRequest(turn))
    }

    /// Whether `text` says something was logged, recorded or saved, or a job number set.
    static func claimsSave(_ text: String, assistantName: String = Config.assistantName) -> Bool {
        guard !StreamSpeechGate.looksLikeMemoryCommand(text) else { return false }
        if let tools = LocalToolLoop.unbackedClaim(in: text, executed: [], assistantName: assistantName),
           !tools.isDisjoint(with: LocalToolLoop.loggingTools) {
            return true
        }
        return LocalToolLoop.claimsJobNumber(text.replacingOccurrences(of: "\u{2019}", with: "'"),
                                             assistantName: assistantName)
    }

    /// Whether anything this turn backs a save claim.
    static func isBacked(by calls: [Call]) -> Bool {
        calls.contains { call in
            guard call.completed else { return false }
            if call.name == "reading", LocalToolLoop.isReadingRefusal(call.resultText) { return false }
            return !call.readOnly || LocalToolLoop.loggingTools.contains(call.name)
        }
    }

    /// Whether `text` claims a save that nothing in `calls` backs.
    static func isUnbacked(_ text: String, calls: [Call], assistantName: String = Config.assistantName) -> Bool {
        claimsSave(text, assistantName: assistantName) && !isBacked(by: calls)
    }

    /// `text` with every sentence that claims a save taken out and `notSavedLine` where the first
    /// one stood. What is left around them is kept as written.
    static func withoutClaims(_ text: String, assistantName: String = Config.assistantName) -> String {
        var said = false
        var out = ""
        for sentence in LocalClaimStreamGate.sentences(in: text) {
            guard claimsSave(sentence, assistantName: assistantName) else {
                out += sentence
                continue
            }
            if !said {
                said = true
                let trailing = sentence.reversed().prefix(while: \.isWhitespace).reversed()
                out += notSavedLine + (trailing.isEmpty ? " " : String(trailing))
            }
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        // A claim the sentence split could not isolate still must not be said.
        if !said || trimmed.isEmpty { return notSavedLine }
        return trimmed
    }

    /// The turn's calls so far, from the shared loop's outcomes.
    static func calls(from outcomes: [ToolDispatchOutcome], readsOnly: ((ToolInvocation) -> Bool)?) -> [Call] {
        outcomes.map { outcome in
            var text = ""
            if case .completed(let value) = outcome.outcome { text = value }
            return Call(name: outcome.invocation.name, completed: outcome.outcome.isCompleted,
                        readOnly: readsOnly?(outcome.invocation) ?? false, resultText: text)
        }
    }
}
