import Foundation

/// The app side of the reply check for Direct turns (Plan NA P1): which turns are checked, the
/// streamed reply told how to check its sentences, and the final reply screened by the same
/// function before anything accepts, shows or speaks it. Every decision lives in
/// `BlindReplyCheck`, `BlindReplyGuard` and `BlindReplyScreen`; this file only reads settings and
/// calls them.
extension AppState {

    /// Decision 8: the phrase tables while a preset for a blind wearer is selected; the reading-number check
    /// on any turn with reading evidence; never the interpreter; nothing with the kill switch off.
    var directReplyCheckScope: BlindReplyScreen.Scope {
        var scope = BlindReplyScreen.Scope.forTurn(activeModeId: Config.activeLiveAIModeId,
                                                   enabled: Config.blindReplyCheckEnabled)
        // Plan NN §5: any job whose vault has no manual, whatever the blind check's switch says.
        // Whether there is one is asked at each sentence. Never the interpreter's words.
        scope.noManual = Config.fieldAssistActive && Config.activeLiveAIModeId != LiveAIMode.interpreterID
        return scope
    }

    /// A Direct turn is starting: its reading evidence starts empty, and a streamed reply checks
    /// each sentence before it is queued.
    func beginDirectReplyCheck(question: String, stream: DirectReplySpeechStream?) {
        ReadingEvidenceBoard.shared.clear()
        NoManualEvidenceBoard.shared.noteTurn(words: question, jobId: FieldSessionService.shared.activeSession?.id)
        // A sentence that says something was asked, sent or set for the wearer, or on a job that
        // something was saved, waits for the turn's end, when the tool loop knows whether a call
        // backs it (`CloudActionClaim`, `CloudSaveClaim`).
        let onJob = Config.fieldAssistActive && FieldSessionService.shared.activeSession != nil
        let actions = CloudActionClaim.Turn(question, offered: true)
        stream?.holdSentence = { (onJob && CloudSaveClaim.claimsSave($0)) || actions.holds($0) }
        let scope = directReplyCheckScope
        guard !scope.isOff, let stream else { return }
        stream.checkReplies(
            with: BlindReplyScreen(surface: .direct, scope: scope, question: question,
                                   appLanguageIsEnglish: BlindReplyScreen.appLanguageIsEnglish),
            evidence: { ReadingEvidenceBoard.shared.current },
            noManual: { FieldSessionService.shared.noManualEvidence(question: question) })
    }

    /// The final reply, screened sentence by sentence as the stream screened it. The transcript,
    /// the answer card, the whole-reply speech and the model's history all get what this returns,
    /// so what was heard is what is shown and what the model remembers saying.
    ///
    /// `noManualOnly` nil runs every check. A photo answer is checked for a missing manual before
    /// the app adds its own notices (true), and for the rest afterwards (false): the app's words
    /// about its camera are not the model's answer, and are never replaced with it.
    func screenDirectReply(_ reply: String, question: String, noManualOnly: Bool? = nil) -> String {
        var scope = directReplyCheckScope
        if noManualOnly == true { scope = .init(phrases: false, numbers: false, noManual: scope.noManual) }
        if noManualOnly == false { scope.noManual = false }
        guard !scope.isOff else { return reply }
        let whole = BlindReplyScreen.screenWhole(
            reply, surface: .direct, scope: scope, question: question,
            evidence: ReadingEvidenceBoard.shared.current,
            appLanguageIsEnglish: BlindReplyScreen.appLanguageIsEnglish,
            // Only a photo answer asks for this check by itself.
            noManual: scope.noManual
                ? FieldSessionService.shared.noManualEvidence(question: question, canSee: noManualOnly == true) : nil)
        BlindReplyCheckRecorder.record(whole.screened, surface: .direct)
        guard whole.changed else { return reply }
        llmService.applyReplyCheckReplacements(whole.replacements)
        return whole.text
    }

    /// The turn is over: its reading evidence goes with it.
    func endDirectReplyCheck() {
        ReadingEvidenceBoard.shared.clear()
    }
}
