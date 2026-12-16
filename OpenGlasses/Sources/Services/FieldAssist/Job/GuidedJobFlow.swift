import Foundation

/// The guided job flow: one conversation per job, the app asking for the job number itself, and a
/// question before the conversation moves to a different machine (Plan FO P1).
///
/// Everything deterministic lives in the pure types this composes — `JobThreadPolicy`,
/// `JobIntakeState`, `JobChangeDetector`. This is the part that touches the app: it performs the
/// thread moves the policy decides, speaks the two questions through an injected seam, writes both
/// questions and both answers into the session's audit log, and holds the equipment re-scope until
/// the technician has answered.
///
/// **It is the single chokepoint for a job's thread.** Five surfaces used to start, switch or end
/// a conversation on their own — the conversation page header, CarPlay's new and resume, the
/// watch's resume, and a glasses disconnect — and every one of them could have orphaned a job's
/// thread. They all come through here now. So does the launch restore, which fixes a live defect
/// on its way past: resuming a thread is two steps, the id *and* the history, and three callers
/// only ever did the first.
///
/// **It never speaks for the model and the model never drives it.** The model is told the state
/// through `FieldSessionContextSnapshot` so it does not ask for the number twice or contradict a
/// read-back; the prompts themselves are app behaviour and survive a model that ignores its
/// instructions, a provider switch, and a context compaction.
///
/// Headless by construction: every device-facing thing it needs is a closure, so the whole flow is
/// exercisable against a real `FieldSessionService` and a real `ConversationStore` in a temp
/// directory, with no `AppState`, no microphone and no glasses.
@MainActor
final class GuidedJobFlow: ObservableObject {

    /// What the flow needs from the app around it.
    struct Seams {
        /// Speak a line to the technician. `TextToSpeechService.speak` in the app.
        var speak: (String) async -> Void = { _ in }
        /// Hand a thread's prior turns to the model — the second half of a resume.
        var loadHistory: ([(role: String, content: String)]) -> Void = { _ in }
        /// Forget the model's in-memory context.
        var clearHistory: () -> Void = {}
        /// The mode a newly created thread is tagged with.
        var threadMode: () -> String = { AppMode.direct.rawValue }
        var personaId: () -> String? = { nil }
        var persistenceEnabled: () -> Bool = { Config.conversationPersistenceEnabled }
        /// Something that ends a private conversation happened here (Plan LU §8): a new
        /// conversation, another one opened, a job started. `AppState.notePrivateEvent` in the app;
        /// told before the thread moves, so the conversation the move acts on is the stored one.
        var privateEvent: (PrivateEndEvent) -> Void = { _ in }
        /// The clock the idle gap is measured on. A seam so the 30-minute rule is testable
        /// without waiting for it.
        var now: () -> Date = { Date() }
        /// Ask the model for one structured result — `LLMService.completeStructured` in the app.
        /// A debrief's summary is the only thing in this flow a model produces, and it produces it
        /// through a seam so the whole review is exercisable with no network (Plan FO P3b).
        var summarise: (String, String, [String: Any]) async -> [String: Any]? = { _, _, _ in nil }
        /// Which model answered, and a digest of the instructions it was given. Written onto the
        /// debrief so a reader can tell one summary's provenance from another's.
        var provenance: () -> AIProvenance? = {
            AIProvenance.forActiveModel(promptSources: DebriefContract.promptSources)
        }
        /// The question about the open job's parts for a business's own stock system, when it has
        /// lines waiting and sending is offered (Plan MM P4); nil otherwise.
        var partsQuestion: (_ sessionID: String) -> String? = { _ in nil }
        /// The person's answer to it, heard by the app: a confirmation for a yes, nil for a no.
        /// Returns what to say back.
        var answerParts: (_ sessionID: String, StockUseConfirmation?) -> String = { _, _ in "" }
        /// The job is about to close: lines that cannot be sent go on its record as not sent.
        var settlePartsAtClose: (_ sessionID: String) -> Void = { _ in }
        /// Show the report review for the exact job that just closed.
        var prepareReport: (_ sessionID: String) -> String = { _ in "" }
    }

    /// The parts question the voice close is held for (Plan MM P4): put by the app at the end of
    /// the turn, answered by the person's own words before the model hears them, and the close
    /// finished once it is answered. A yes sends; a no keeps the parts on the job, unsent.
    struct PendingPartsSend: Equatable {
        let sessionID: String
        let outcome: FieldSession.Outcome
        let question: String
        var asked: Bool
    }

    /// Internal rather than private so the debrief half of the flow can live in its own file
    /// (`GuidedJobFlow+Debrief.swift`) without this one growing a second personality. Nothing
    /// outside the flow touches them.
    let sessions: FieldSessionService
    let store: ConversationStore
    private(set) var seams: Seams

    /// The question waiting on the technician, if one is. Published so the Job tab (P2) can show
    /// it with buttons for the moments voice fails.
    @Published private(set) var pendingUnitQuestion: JobUnitChangeQuestion?

    /// The evidence review, while it is open (Plan FO P2a). Published because the grid and the
    /// spoken walk edit **one** selection: a picture ticked by voice has to appear ticked on the
    /// screen, and one ticked on the screen has to be what the read-out says next.
    ///
    /// Nil whenever the review is not up, which is what stops "yes" meaning anything here during
    /// an ordinary turn.
    @Published private(set) var evidenceReview: EvidenceReviewVoiceState?
    /// The evidence the open review is about. Held beside the state because the state is a pure
    /// value and the catalogue is the job's.
    private var evidenceItems: [JobMediaItem] = []

    /// The debrief in hand, when one is (Plan FO P3b). Published because the past job's page and
    /// the Job tab both show it, and because a debrief on a *finished* job is state no session
    /// publishes on its own.
    /// The setter is internal rather than private so the debrief half of the flow, which lives in
    /// `GuidedJobFlow+Debrief.swift`, can move it. Nothing outside the flow writes it.
    @Published var debrief: ActiveDebrief?

    /// The parts question waiting on the person, while a voice close is held for it.
    @Published private(set) var pendingPartsSend: PendingPartsSend?
    /// Jobs whose parts question was answered (or put and not answered) on this close.
    private var partsAnswered: Set<String> = []

    private struct PendingVoiceClose {
        let sessionID: String
        let outcome: FieldSession.Outcome
        let prepareReport: Bool
        let stockUseIDs: Set<String>
        var awaitsStockUse = false
        var lastQuestion: String
    }

    private var pendingVoiceClose: PendingVoiceClose?

    var hasPendingVoiceClose: Bool {
        guard let pendingVoiceClose else { return false }
        return pendingVoiceClose.sessionID == sessions.activeSession?.id
    }

    func cancelPendingVoiceClose() { pendingVoiceClose = nil }

    func holdCloseForEvidence(outcome: FieldSession.Outcome, prepareReport: Bool, question: String) {
        guard let job = sessions.activeSession, !hasPendingVoiceClose,
              question == JobCloseSequence.evidenceQuestion(count: job.media.count) else { return }
        pendingVoiceClose = PendingVoiceClose(sessionID: job.id, outcome: outcome,
                                              prepareReport: prepareReport, stockUseIDs: Self.stockUseIDs(job),
                                              lastQuestion: question)
    }

    /// The jobs ahead (Plan FO P3c), once the app has connected its store. Internal so the
    /// job-ahead half of the flow (`GuidedJobFlow+Upcoming.swift`) can reach it; nil headless
    /// until a test connects one.
    private(set) var upcoming: UpcomingJobStore?

    /// Which vaults a new job may use (Plan NN), for a job started without one named.
    var jobVaults: JobVaults = .shared

    /// Hand the flow the app's upcoming-jobs store.
    func connectUpcoming(_ store: UpcomingJobStore) { upcoming = store }

    init(sessions: FieldSessionService, store: ConversationStore, seams: Seams = Seams()) {
        self.sessions = sessions
        self.store = store
        self.seams = seams
        pendingUnitQuestion = Self.question(for: sessions.activeSession)
        // Every route to a job's number or unit ends in the service; only some of them come
        // through here (Plan KE).
        sessions.onJobIdentityChanged = { [weak self] in self?.applyThreadTitle() }
    }

    /// Wire the app's services in after construction — `AppState` builds its services in an order
    /// this cannot assume.
    func connect(_ seams: Seams) { self.seams = seams }

    // MARK: - What P2 calls

    /// Where the job number stands.
    var intakeState: JobIntakeState { sessions.activeSession?.jobIntake ?? .notRequired }

    /// The saved conversation this job owns, or nil while it owns none.
    var boundThreadId: String? { sessions.activeSession?.conversationThreadId }

    /// Start a job. **A service call, not a prompt** — the quick action, the tool and the Job tab
    /// all come through here, so whether a job starts is never the model's decision.
    @discardableResult
    func startJob(vaultId: String, assetId: String? = nil, mode: FieldSession.Mode = .aiOnly,
                  jobReference: String? = nil) throws -> FieldSession {
        let session = try sessions.startSession(vaultId: vaultId, assetId: assetId, mode: mode,
                                                jobReference: jobReference)
        // Plan LU §8: a job's record has to be complete, so a private conversation ends with it.
        seams.privateEvent(.jobStarted)
        apply(JobThreadPolicy.resolve(.jobStarted, inputs()), reason: .jobStarted)
        applyThreadTitle()
        return session
    }

    /// Finish the job, and let its thread go with it.
    ///
    /// **The single chokepoint for closing a job** (Plan GB P3): the Job tab and `field_session
    /// end` both come through here and run `JobCloseSequence` — checks still owed, the evidence
    /// decision, the organisation's sign-off rule — before the session ends. By voice a question
    /// comes back as `FieldSessionError.jobCloseHeld` for the model to ask; on the screen a check
    /// still owed closes the job as deferred, never as resolved.
    @discardableResult
    func closeJob(outcome: FieldSession.Outcome = .resolved) throws -> FieldSession {
        try closeJob(outcome: outcome, route: .screen)
    }

    @discardableResult
    func closeJob(outcome: FieldSession.Outcome, route: JobCloseSequence.Route,
                  evidence: EvidenceSelection? = nil) throws -> FieldSession {
        if let evidence { sessions.setEvidenceSelection(evidence) }
        let session = sessions.activeSession
        let unrecordedVanParts = VanStockReconciler.named(sessions.unrecordedVanParts)
        // Plan MM P4: by voice, parts waiting for a business's own system are asked about once.
        // Put and not answered, they stay on the job unsent: nothing goes without a yes.
        var partsQuestion = ""
        if route == .voice, let id = session?.id, !partsAnswered.contains(id), let question = seams.partsQuestion(id) {
            if let pending = pendingPartsSend, pending.sessionID == id, pending.asked {
                partsAnswered.insert(id)
                pendingPartsSend = nil
                sessions.logJobQuestion(pending.question, asked: false, answer: "no_answer",
                                        detail: ["kind": AnyCodable("parts_send")])
            } else {
                partsQuestion = question
            }
        }
        let closeInputs = JobCloseSequence.Inputs(
            requestedOutcome: outcome,
            openVerifications: session?.openVerifications.map(\.title) ?? [],
            evidenceCount: session?.media.count ?? 0,
            evidenceDecided: EvidenceSelectionPolicy.isDecided(session?.evidenceSelection),
            signOff: SignOffPolicy.decide(signOff: session?.signOff,
                                          required: sessions.customerSignOffRequired),
            route: route,
            unrecordedVanParts: unrecordedVanParts,
            // Only read when there is a stock question to word (Plan MK §3).
            stockPlace: unrecordedVanParts.isEmpty ? .default : VanStockStore.shared.resolvedPlace.kind,
            partsToSend: partsQuestion)
        let finalOutcome: FieldSession.Outcome
        switch JobCloseSequence.decide(closeInputs) {
        case .proceed(let decided): finalOutcome = decided
        case .ask(let question):
            if question == JobCloseSequence.partsHeld, let id = session?.id {
                pendingPartsSend = PendingPartsSend(sessionID: id, outcome: outcome, question: partsQuestion, asked: false)
            }
            throw FieldSessionError.jobCloseHeld(question)
        case .refuse(let reason): throw FieldSessionError.customerSignOffRequired(reason)
        }
        // The record is taken as the job ends: its parts for a system say where they stand.
        if let id = session?.id { seams.settlePartsAtClose(id) }
        let resolution = JobThreadPolicy.resolve(.jobClosed, inputs())
        let ended = try sessions.endSession(outcome: finalOutcome)
        apply(resolution)
        pendingUnitQuestion = nil
        pendingPartsSend = nil
        pendingVoiceClose = nil
        partsAnswered.remove(ended.id)
        return ended
    }

    /// The model may record an evidence choice and a stock movement in the same turn. Resume
    /// here, after its tools have finished, so the closed record includes both changes.
    func finishPendingVoiceClose(after utterance: String) -> String? {
        guard var pending = pendingVoiceClose, let job = sessions.activeSession,
              pending.sessionID == job.id else { return nil }
        if TechnicianRequest.asksToKeepJobOpen(utterance) {
            cancelPendingVoiceClose()
            return nil
        }
        guard job.media.isEmpty || EvidenceSelectionPolicy.isDecided(job.evidenceSelection),
              pendingPartsSend?.sessionID != job.id else { return nil }
        let askedToDeductStock = TechnicianRequest.asksToDeductStock(utterance)
        if askedToDeductStock {
            pending.awaitsStockUse = true
        } else if TechnicianRequest.asksToEndJob(utterance) {
            pending.awaitsStockUse = false
        }
        pendingVoiceClose = pending
        if pending.awaitsStockUse, Self.stockUseIDs(job).isSubset(of: pending.stockUseIDs) {
            return askedToDeductStock ? "The job is still open while that stock deduction is unresolved." : nil
        }
        do {
            let ended = try closeJob(outcome: pending.outcome, route: .voice)
            return continuedCloseLine(ended, prepareReport: pending.prepareReport)
        } catch FieldSessionError.jobCloseHeld(let question) {
            guard question != pending.lastQuestion else { return nil }
            pendingVoiceClose?.lastQuestion = question
            return question == JobCloseSequence.partsHeld ? nil : question
        } catch {
            cancelPendingVoiceClose()
            return error.localizedDescription
        }
    }

    private static func stockUseIDs(_ job: FieldSession) -> Set<String> {
        Set((job.vanStockUses ?? []).map(\.id) + (job.stockSystemUses?.lines ?? []).map(\.id))
    }

    private func continuedCloseLine(_ ended: FieldSession, prepareReport: Bool) -> String {
        let line = "The job is closed."
        guard prepareReport, ended.outcome != .cancelled else { return line }
        return [line, seams.prepareReport(ended.id)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Access withdrawal has already closed the record, without pretending the required
    /// checks or sign-off happened. Release the old conversation and every held question.
    func didCloseForAccessLoss(_ ended: FieldSession, withdrawingConversation: Bool = false) {
        if withdrawingConversation, let thread = ended.conversationThreadId {
            // Deleting bypasses onThreadLeft: withdrawn employer content must not be distilled
            // into the person's memory when a locally removed profile has already been cleared.
            store.deleteThread(thread)
        } else if store.activeThreadId == ended.conversationThreadId {
            store.endThread()
        }
        seams.clearHistory()
        pendingUnitQuestion = nil
        pendingVoiceClose = nil
        pendingPartsSend = nil
        endEvidenceReview()
        debrief = nil
    }

    /// A number arriving by a route that needs no read-back: typed on the Job tab, or handed to
    /// `field_session set_job_reference`.
    func supplyJobReference(_ text: String) {
        guard sessions.activeSession != nil else { return }
        let outcome = intakeState.advance(.referenceSupplied(text))
        commit(outcome, spokenAnswer: nil)
    }

    /// "I don't have one", said through a control rather than out loud. Recorded, never blocking.
    func declineJobReference() {
        guard sessions.activeSession != nil else { return }
        commit(intakeState.advance(.declinedExplicitly), spokenAnswer: nil)
    }

    /// Answer the change-of-unit question from a control.
    func answerUnitChange(_ answer: JobUnitChangeAnswer) async {
        await resolveUnitChange(answer, spoken: nil)
    }

    // MARK: - The evidence review (Plan FO P2a)

    /// The review is now in front of the technician, and listening.
    func beginEvidenceReview(selection: EvidenceSelection, items: [JobMediaItem]) {
        evidenceItems = items
        evidenceReview = EvidenceReviewVoiceState(selection: selection)
    }

    /// The technician changed something by tapping. The spoken walk edits the same value, so it
    /// takes the change rather than carrying on from a stale copy.
    func updateEvidenceReview(selection: EvidenceSelection) {
        guard evidenceReview != nil else { return }
        evidenceReview = EvidenceReviewVoiceState(selection: selection)
    }

    /// Start reading the pictures out one at a time. Offered rather than automatic: a sheet that
    /// starts talking the moment it appears is the wrong behaviour with a customer standing there.
    func readEvidenceOutLoud() async {
        guard let review = evidenceReview else { return }
        let step = review.beginWalk(items: evidenceItems)
        evidenceReview = step.state
        if let spoken = step.spoken { await seams.speak(spoken) }
    }

    /// The review has closed, however it closed.
    func endEvidenceReview() {
        evidenceReview = nil
        evidenceItems = []
    }

    // MARK: - The turn pipeline

    /// Give the app's outstanding question to the next utterance before the model sees it.
    ///
    /// Returns true when the utterance *was* an answer and must go no further. Anything that is
    /// not an answer — "what's this error code?", a bystander, the wake word firing on a cough —
    /// returns false and reaches the model untouched, with the question still outstanding.
    func handleUtterance(_ text: String) async -> Bool {
        // The debrief first, and before the active-session guard: a debrief is usually about a
        // job that finished hours ago, so "save" has to mean something with no job open at all
        // (Plan FO P3b).
        if debrief != nil, await handleDebriefUtterance(text) { return true }
        guard sessions.activeSession != nil else { return false }

        // "Checked" / "that matches the manual" while a page the technician asked for is on
        // screen verifies that page (Plan GB P1). Recorded, not consumed: the model still hears
        // the sentence and can acknowledge it.
        if sessions.openPage != nil, SpokenPageConfirmation.isConfirmation(text) {
            sessions.confirmOpenPage(.spoken)
        }

        // The evidence review first, and only while it is actually open: "yes" is an answer to a
        // question that is being put right now, and nothing else in this app may claim it.
        if let review = evidenceReview {
            let step = review.hearing(text, items: evidenceItems)
            if step.consumed {
                evidenceReview = step.state
                if let spoken = step.spoken { await seams.speak(spoken) }
                return true
            }
        }

        // The parts question (Plan MM P4), only once it has been put: a plain yes or no, read by
        // the app and never by the model. Anything else reaches the model with it still open.
        if let pending = pendingPartsSend, pending.asked, let yes = RemoteActionVoiceConsent.interpret(text) {
            await answerPartsSend(pending, yes: yes)
            return true
        }

        if pendingUnitQuestion != nil, let answer = JobUnitChangeClassifier.classify(text) {
            await resolveUnitChange(answer, spoken: text)
            return true
        }
        guard intakeState.awaitsAnswer else { return false }
        let outcome = intakeState.advance(.heard(text))
        guard outcome.consumesUtterance else { return false }
        await commitSpeaking(outcome, spokenAnswer: text)
        return true
    }

    /// The person answered the parts question by voice: a yes is their confirmation, a no keeps
    /// the parts on the job. Then the close they asked for finishes.
    private func answerPartsSend(_ pending: PendingPartsSend, yes: Bool) async {
        pendingPartsSend = nil
        partsAnswered.insert(pending.sessionID)
        sessions.logJobQuestion(pending.question, asked: false, answer: yes ? "send" : "keep",
                                detail: ["kind": AnyCodable("parts_send")])
        var line = seams.answerParts(pending.sessionID, yes ? .person(.voice) : nil)
        do {
            let prepareReport = pendingVoiceClose?.sessionID == pending.sessionID
                && pendingVoiceClose?.prepareReport == true
            let ended = try closeJob(outcome: pending.outcome, route: .voice)
            line = [line, continuedCloseLine(ended, prepareReport: prepareReport)]
                .filter { !$0.isEmpty }.joined(separator: " ")
        } catch {
            line += (line.isEmpty ? "" : " ") + "The job is still open."
        }
        await seams.speak(line)
    }

    /// A typed message while the app's job-number question is open (Plan KD P0): the answer to it,
    /// taken by the same classifier the spoken answer goes through, and recorded as typed — a
    /// typed number has nothing to mishear, so it needs no read-back, as the Job tab's field does
    /// not. Returns the app's reply line when the message was the answer and must go no further;
    /// nil otherwise, with the question still open and the message bound for the model.
    ///
    /// Only the job number: the change-of-unit question and the evidence review are answered by
    /// voice or by their own buttons, and a typed turn reaching them would be a second route to
    /// the same decision.
    func handleTypedAnswer(_ text: String) -> String? {
        guard sessions.activeSession != nil, intakeState.awaitsAnswer else { return nil }
        let outcome: JobIntakeOutcome
        switch JobReferenceClassifier.classify(text) {
        case .reference(let candidate):
            outcome = intakeState.advance(.referenceSupplied(candidate))
        case .decline:
            outcome = intakeState.advance(.heard(text))
        case .affirmative, .negative:
            // Only an answer while a heard number is being read back.
            guard case .confirming = intakeState else { return nil }
            outcome = intakeState.advance(.heard(text))
        case .unrelated:
            return nil
        }
        guard outcome.recordedReference != nil || outcome.consumesUtterance else { return nil }
        commit(outcome, spokenAnswer: text)
        return outcome.prompt?.spoken
    }

    /// Put the app's outstanding question, if one is due. Called at the end of a turn, after the
    /// reply has been spoken and before the microphone re-arms, so the next thing heard is the
    /// answer.
    ///
    /// Safe to call on every turn: it speaks only when something is genuinely due, and the ask
    /// budget means a technician who ignores it twice is left alone.
    ///
    /// Returns whether a question was put, so the finish stage can keep the microphone open for
    /// its answer when the wearer has asked for one question per activation (Plan KD P1).
    @discardableResult
    func speakPendingQuestionIfDue() async -> Bool {
        guard sessions.activeSession?.isActive == true else { return false }

        if var pending = pendingPartsSend, !pending.asked, sessions.activeSession?.id == pending.sessionID {
            pending.asked = true
            pendingPartsSend = pending
            sessions.logJobQuestion(pending.question, asked: true, detail: ["kind": AnyCodable("parts_send")])
            await seams.speak(pending.question)
            return true
        }

        if let question = pendingUnitQuestion,
           let pending = sessions.activeSession?.pendingUnitChange, pending.asked == 0 {
            sessions.setPendingUnitChange(PendingUnitChange(candidate: pending.candidate,
                                                            candidateSerial: pending.candidateSerial,
                                                            raisedAt: pending.raisedAt,
                                                            asked: 1))
            sessions.logJobQuestion(question.spoken, asked: true,
                                    detail: ["kind": AnyCodable("unit_change"),
                                             "candidate": AnyCodable(pending.candidate.modelToken)])
            await seams.speak(question.spoken)
            return true
        }

        guard intakeState.hasQuestionDue else { return false }
        let outcome = intakeState.advance(.questionAsked)
        guard case .asked(let attempt) = outcome.state else { return false }
        sessions.updateJobIntake(outcome.state)
        let line = attempt == 1 ? JobIntakePrompt.ask.spoken : JobIntakePrompt.askAgain.spoken
        sessions.logJobQuestion(line, asked: true,
                                detail: ["kind": AnyCodable("job_reference"),
                                         "attempt": AnyCodable(attempt)])
        await seams.speak(line)
        return true
    }

    /// Make sure the next turn lands in the job's conversation. Called before the store is asked
    /// to append anything, so a turn cannot be filed in the wrong thread and moved afterwards.
    func prepareThreadForTurn(_ source: JobThreadPolicy.TurnSource) {
        apply(JobThreadPolicy.resolve(.turn(source), inputs()))
        applyThreadTitle()
    }

    // MARK: - The thread chokepoint

    /// A voice turn finished. Its conversation carries on — the next turn joins it — so this ends
    /// a thread only when a running job is pulling the technician back from one they stepped into
    /// without detaching. Whether a conversation has gone quiet long enough to start a new one is
    /// decided at the start of the next turn (`prepareThreadForTurn`), not here: in push-to-talk
    /// this runs before the reply has even arrived.
    func endThreadForVoiceReturn() { apply(JobThreadPolicy.resolve(.returnToWakeWord, inputs())) }

    /// The wearer put the glasses down. Same rule: a conversation, and a job, survive a disconnect.
    func endThreadForDisconnect() { apply(JobThreadPolicy.resolve(.disconnect, inputs())) }

    /// What has to be asked before the technician is taken out of the job's conversation, or nil
    /// when nothing does.
    ///
    /// **A query, and now actually one.** It said so from the start and wrote an audit event on
    /// every call anyway (found by P2, fixed in P2a): P1's four callers all asked from a tap, so
    /// nothing was wrong in practice, but a view body asking the same question during a render
    /// would have filled the session log with questions nobody was ever put. Raising the question
    /// is `raiseLeaveJobThreadQuestion`, and that is what the surfaces call; this one is safe to
    /// ask from anywhere, as its documentation always claimed.
    ///
    /// - Parameter threadId: the conversation being opened, when one is. Re-opening the job's own
    ///   thread is never a question.
    func leaveJobThreadQuestion(switchingTo threadId: String? = nil) -> JobThreadQuestion? {
        let request: JobThreadPolicy.Request = threadId.map { .resumeThread(id: $0, confirmed: false) }
            ?? .newChat(confirmed: false)
        guard case .askFirst(let question) = JobThreadPolicy.resolve(request, inputs()) else { return nil }
        return question
    }

    /// Put the question to the technician, and write into the record that it was put.
    ///
    /// The log entry belongs here, beside the surface that is about to show the question, and not
    /// in the query — because "was the technician asked?" is a fact about a moment on a screen,
    /// not about a resolution being computed. `confirmLeaveJobThread` already records the answer.
    func raiseLeaveJobThreadQuestion(switchingTo threadId: String? = nil) -> JobThreadQuestion? {
        guard let question = leaveJobThreadQuestion(switchingTo: threadId) else { return nil }
        logThreadQuestion(question)
        return question
    }

    /// The technician chose the separate chat. The job lets go of its thread — it keeps the id so
    /// the conversation can still be reviewed under the job, but turns stop landing in it.
    func confirmLeaveJobThread() {
        guard case .detachThread = JobThreadPolicy.resolve(.newChat(confirmed: true), inputs()) else { return }
        sessions.detachConversationThread()
        sessions.logJobQuestion("leave job thread", asked: false, answer: "separate_chat",
                                detail: ["kind": AnyCodable("leave_job_thread")])
    }

    /// "New chat", for the surfaces that have no reset of their own to run (the conversation page
    /// header, CarPlay). Asks first while a job owns the open thread.
    /// - Returns: the question to put to the technician, or nil when the request went through.
    @discardableResult
    func requestNewChat(confirmed: Bool = false) -> JobThreadQuestion? {
        // Plan LU §8: a new conversation ends a private one, which then cannot be reopened.
        seams.privateEvent(.startFresh)
        if !confirmed, let question = raiseLeaveJobThreadQuestion() { return question }
        if confirmed { confirmLeaveJobThread() }
        startFresh()
        return nil
    }

    /// Open another conversation, from wherever it was tapped. Resuming the job's own thread is
    /// never a question; leaving it for another one is.
    @discardableResult
    func requestResume(threadId: String, confirmed: Bool = false) -> JobThreadQuestion? {
        // Plan LU §8: opening another stored conversation ends a private one. Reopening the one
        // open before it — the page a typed private turn is sent from — does not.
        if threadId != store.activeThreadId { seams.privateEvent(.otherConversationOpened) }
        if !confirmed, let question = raiseLeaveJobThreadQuestion(switchingTo: threadId) { return question }
        if confirmed { confirmLeaveJobThread() }
        resume(threadId)
        return nil
    }

    /// Cold launch. Re-bind the restored job to its conversation — **through the two-step resume**,
    /// because a job thread rebound by id alone is an empty-context thread wearing a job number.
    ///
    /// This also repairs the plain case: a restored active thread with no job at all got its id
    /// back at launch and none of its history, so the wearer's first sentence after relaunching
    /// carried on a conversation the model had never seen.
    ///
    /// A restored job is almost always a paused one, and a paused job claims no conversation, so
    /// in practice this replays whatever thread the store restored and the job's own thread comes
    /// back on the first turn after the job is resumed (see `JobThreadPolicy`'s `.launchRestore`).
    func restoreOnLaunch() {
        switch JobThreadPolicy.resolve(.launchRestore, inputs()) {
        case .useBoundThread(let id):
            resume(id, force: true)
        case .clearBinding(let reason):
            sessions.bindConversationThread(nil, reason: reason)
            replayActiveThread()
        default:
            replayActiveThread()
        }
        pendingUnitQuestion = Self.question(for: sessions.activeSession)
    }

    // MARK: - Equipment

    /// A machine has been recognised. Apply it, or hold it and ask.
    ///
    /// The correction path ("no, it's the 070") and a tap on the phone's model list go straight to
    /// `setEquipment`: those are the technician saying which machine this is, and a question there
    /// would be the app arguing with an instruction. This is for the paths where recognition
    /// *happened to* the session — a spoken model number, a nameplate the camera read.
    ///
    /// - Returns: the question to put, or nil when the equipment was applied as usual.
    @discardableResult
    func proposeEquipment(_ candidate: JobChangeDetector.Candidate,
                          candidateSerial: String? = nil) -> JobUnitChangeQuestion? {
        guard let session = sessions.activeSession else { return nil }
        let outcome = JobChangeDetector.compare(current: session.equipment,
                                                currentSerial: sessions.activeSerial,
                                                candidate: candidate,
                                                candidateSerial: candidateSerial)
        switch outcome {
        case .same:
            if case .model(let identity) = candidate { setEquipmentRecordingUnit(identity) }
            return nil
        case .unclear:
            // Not confident enough to re-scope and nowhere near confident enough to end a job.
            return nil
        case .additionalUnit(let identity):
            // Once per candidate. A technician who has already been asked about this machine and
            // said nothing is not asked again.
            if let pending = session.pendingUnitChange, pending.matches(identity) {
                return pendingUnitQuestion
            }
            let pending = PendingUnitChange(candidate: identity, candidateSerial: candidateSerial)
            sessions.setPendingUnitChange(pending)
            let question = JobUnitChangeQuestion(jobReference: session.jobReference, candidate: identity)
            pendingUnitQuestion = question
            return question
        }
    }

    /// Apply the held re-scope, or not, according to the answer.
    private func resolveUnitChange(_ answer: JobUnitChangeAnswer, spoken: String?) async {
        guard let session = sessions.activeSession,
              let pending = session.pendingUnitChange else { return }
        sessions.logJobQuestion("unit change", asked: false, answer: answer.rawValue,
                                detail: ["kind": AnyCodable("unit_change"),
                                         "candidate": AnyCodable(pending.candidate.modelToken),
                                         "transcript": AnyCodable(spoken ?? "")])
        switch answer {
        case .unsure:
            // Nothing changes, and the question is not asked again for this candidate.
            sessions.setPendingUnitChange(PendingUnitChange(candidate: pending.candidate,
                                                            candidateSerial: pending.candidateSerial,
                                                            raisedAt: pending.raisedAt,
                                                            asked: max(pending.asked, 1)))
            pendingUnitQuestion = nil
            await seams.speak(String(localized: "Leaving it as it is for now."))

        case .sameJob:
            // The re-scope happens exactly as it does today (FM): new continuity scope, procedure
            // dropped. The only difference is that the unit is written onto the job as well.
            sessions.setPendingUnitChange(nil)
            pendingUnitQuestion = nil
            setEquipmentRecordingUnit(pending.candidate, serial: pending.candidateSerial)
            await seams.speak(String(localized: "Same job, then — I've added \(pending.candidate.modelToken) to it."))

        case .jobFinished:
            sessions.setPendingUnitChange(nil)
            pendingUnitQuestion = nil
            let finished = try? closeJob(outcome: .resolved)
            // A new visit, to the machine that raised the question, with its own number to ask for.
            // On the vault the last one used, unless this phone no longer offers it for new jobs
            // (Plan NN). No other vault is used instead, and it isn't said to have started.
            if let finished {
                do {
                    _ = try startJob(vaultId: finished.vaultId, assetId: nil, mode: finished.mode)
                    setEquipmentRecordingUnit(pending.candidate, serial: pending.candidateSerial)
                } catch FieldSessionError.vaultNotOffered {
                    await seams.speak(String(localized: "Closed that one off. Choose a vault on your phone to start the next job."))
                    return
                } catch {}
            }
            await seams.speak(String(localized: "Closed that one off. Starting a new job on \(pending.candidate.modelToken)."))
        }
    }

    /// `setEquipment` records the unit on the job itself, whichever route reached it; all this
    /// adds is the serial the change question happened to carry, and the thread's new name.
    private func setEquipmentRecordingUnit(_ identity: EquipmentIdentity, serial: String? = nil) {
        sessions.setEquipment(identity)
        sessions.recordSerialForActiveUnit(serial)
        applyThreadTitle()
    }

    // MARK: - Applying a resolution

    /// A **paused** job is still the job — but it holds no conversation while it is paused.
    ///
    /// `FieldSession.isActive` means "accepting input", which a paused session is not — and the
    /// launch restore pauses every recovered session on purpose, so reading the binding through
    /// `isActive` made a job that had survived a crash look like no job at all: its thread would
    /// have been orphaned by the first tap, and its outstanding job number forgotten. The binding,
    /// the intake and the change question all belong to a job that has not ended, paused or not.
    ///
    /// What a paused job does *not* do is claim a conversation (2026-10-03). So the pause travels
    /// as its own fact beside `jobActive` rather than folded into it: folding it in would hand the
    /// binding back to the "no job at all" rules, and those would idle-end the job's own thread
    /// and forget it on launch. `JobThreadPolicy` reads the two together. `pausedAt` is the field
    /// `pauseSession`, `resumeSession` and the launch restore all set and clear.
    private func inputs() -> JobThreadPolicy.Inputs {
        let session = sessions.activeSession
        let bound = session?.conversationThreadId
        return JobThreadPolicy.Inputs(
            jobActive: session.map { $0.endedAt == nil && $0.outcome != .cancelled } ?? false,
            jobPaused: session?.pausedAt != nil,
            jobReference: session?.jobReference,
            boundThreadId: bound,
            boundThreadExists: bound.map { id in store.threads.contains { $0.id == id } } ?? false,
            boundThreadDetached: session?.conversationThreadDetached == true,
            activeThreadId: store.activeThreadId,
            persistenceEnabled: seams.persistenceEnabled(),
            debrief: debriefBinding(),
            activeThreadIdleFor: store.activeThreadLastActivityAt.map {
                seams.now().timeIntervalSince($0)
            })
    }

    private func apply(_ resolution: JobThreadPolicy.Resolution,
                       reason: JobThreadPolicy.BindReason? = nil) {
        switch resolution {
        case .proceedUnbound, .deferBinding, .keepThread, .askFirst:
            break
        case .bindActiveThread(let id):
            sessions.bindConversationThread(id, reason: reason ?? .jobStarted)
        case .bindNewThread(let bindReason):
            // The thread the job owned was deleted, or there has never been one. Either way the
            // job gets a fresh thread and the audit log says which it was — never a crash, never
            // an orphan pointing at something that is gone.
            let thread = store.startThread(mode: seams.threadMode(), personaId: seams.personaId())
            // Only a deletion clears the model's context: the transcript it was holding is the one
            // that has just been destroyed. A job that simply has no thread yet keeps whatever the
            // wearer was talking about a moment ago.
            if bindReason == .boundThreadDeleted { seams.clearHistory() }
            sessions.bindConversationThread(thread.id, reason: bindReason)
        case .clearBinding(let bindReason):
            sessions.bindConversationThread(nil, reason: bindReason)
        case .useBoundThread(let id):
            resume(id)
        case .detachThread:
            sessions.detachConversationThread()
        case .endThread:
            if store.activeThreadId != nil { store.endThread() }
        case .endIdleThread:
            // A new conversation, exactly as New conversation makes one: the saved thread ends
            // (titled, summarised, distilled) and the model forgets it. The turn about to run opens
            // the fresh thread lazily, as every turn with nothing active does.
            startFresh()
        }
    }

    /// The thread inputs as the policy sees them, for the debrief half of the flow.
    func debriefInputs() -> JobThreadPolicy.Inputs { inputs() }

    /// The two-step resume, for the debrief half of the flow — id **and** history, never the id
    /// alone.
    func resumeThread(_ threadId: String) { resume(threadId) }

    /// The two-step resume, always. Never the id on its own.
    private func resume(_ threadId: String, force: Bool = false) {
        if force, store.activeThreadId == threadId {
            seams.loadHistory(store.replayMessages(for: threadId))
            return
        }
        ConversationContinuity.resume(threadId, in: store) { [seams] history in
            seams.loadHistory(history)
        }
    }

    /// Hand the model whatever thread the store restored, when no job owns one. The missing half
    /// of `ConversationStore.restoreActiveSession()`.
    private func replayActiveThread() {
        guard let id = store.activeThreadId, store.threads.contains(where: { $0.id == id }) else { return }
        seams.loadHistory(store.replayMessages(for: id))
    }

    private func startFresh() {
        ConversationContinuity.startFresh(in: store) { [seams] in seams.clearHistory() }
    }

    // MARK: - Titling

    /// Name the job's conversation after the job, once there is something to name it with, and
    /// again whenever the number or the unit changes.
    private func applyThreadTitle() {
        guard let session = sessions.activeSession,
              let threadId = session.conversationThreadId,
              !session.conversationThreadDetached,
              let reference = session.jobReference,
              let title = JobThreadTitle.title(reference: reference, name: session.assetId,
                                               equipment: session.equipment?.stated) else { return }
        store.applyJobTitle(title, to: threadId) { existing in
            JobThreadTitle.isGenerated(existing, reference: reference, name: session.assetId)
        }
    }

    // MARK: - Intake plumbing

    /// Record the transition without speaking (the out-of-band routes).
    private func commit(_ outcome: JobIntakeOutcome, spokenAnswer: String?) {
        write(outcome, spokenAnswer: spokenAnswer)
    }

    /// Record the transition and say the line that goes with it.
    private func commitSpeaking(_ outcome: JobIntakeOutcome, spokenAnswer: String?) async {
        write(outcome, spokenAnswer: spokenAnswer)
        if let prompt = outcome.prompt { await seams.speak(prompt.spoken) }
    }

    private func write(_ outcome: JobIntakeOutcome, spokenAnswer: String?) {
        if let reference = outcome.recordedReference {
            // Through the service's own setter, so the number reaches the work record, the
            // exported file names and the audit log by the one path that already owns them.
            sessions.setJobReference(reference)
        }
        sessions.updateJobIntake(outcome.state)
        if let audit = outcome.audit { log(audit, spokenAnswer: spokenAnswer) }
        applyThreadTitle()
    }

    private func log(_ audit: JobIntakeOutcome.Audit, spokenAnswer: String?) {
        var detail: [String: AnyCodable] = ["kind": AnyCodable("job_reference")]
        if let spokenAnswer { detail["transcript"] = AnyCodable(spokenAnswer) }
        switch audit {
        case .asked(let attempt):
            detail["attempt"] = AnyCodable(attempt)
            sessions.logJobQuestion("job number", asked: true, detail: detail)
        case .candidateHeard(let candidate):
            sessions.logJobQuestion("job number", asked: false, answer: "heard:\(candidate)", detail: detail)
        case .recorded(let reference):
            sessions.logJobQuestion("job number", asked: false, answer: reference, detail: detail)
        case .corrected(let previous):
            detail["previous"] = AnyCodable(previous)
            sessions.logJobQuestion("job number", asked: false, answer: "corrected", detail: detail)
        case .declined:
            // Flagged, never blocking: a visit with no job number is still delivered.
            sessions.logJobQuestion("job number", asked: false, answer: "declined", detail: detail)
        case .gaveUp:
            sessions.logJobQuestion("job number", asked: false, answer: "outstanding", detail: detail)
        }
    }

    private func logThreadQuestion(_ question: JobThreadQuestion) {
        sessions.logJobQuestion(question.spoken, asked: true,
                                detail: ["kind": AnyCodable("leave_job_thread")])
    }

    private static func question(for session: FieldSession?) -> JobUnitChangeQuestion? {
        guard let session, let pending = session.pendingUnitChange else { return nil }
        return JobUnitChangeQuestion(jobReference: session.jobReference, candidate: pending.candidate)
    }
}
