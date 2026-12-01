import Foundation
import UIKit

/// The offer made after an AI turn fails: what went wrong, in words, and when.
struct SupportPrompt: Identifiable, Equatable {
    let id = UUID()
    let at: Date
    /// A plain sentence for the banner — never an error's own description.
    let reason: String
    /// The conversation the failed turn belonged to, when it had one.
    var threadId: String? = nil
    /// The crash note this offer is about (Plan MB), when the app closed unexpectedly rather than
    /// a turn failing. The banner then reads as the crash offer.
    var crashNoteID: String? = nil
}

/// A support report on its way to the review sheet.
struct SupportReportRequest: Identifiable {
    let id = UUID()
    var scope: JobTranscriptExport.Scope
    var options: JobTranscriptExporter.Options
    /// Why the report was started, when an error started it. Shown on the sheet and in the email.
    let reason: String?
    /// The day this report can be widened to on the sheet, when it opened on one conversation
    /// after a failed turn. Nil everywhere else: the other entry points each name their scope.
    var widerDay: Date? = nil
    var pilotDay: Date? = nil
    var pilotEnrolment: String? = nil
    /// The saved pilot contacts when the report was opened. If they change, the report is void.
    var pilotContacts: [String]? = nil
    /// Opened by the banner after a crash, so `CrashReportRoute` decides where it goes.
    var isCrashReport = false
    /// Who a crash or pilot report was addressed to when it was opened or last made again. Every
    /// other report's address is worked out as it's made (`ReportAddressRules`).
    var recipients: [String]? = nil
    /// The conversation a reported reply can be widened to on the sheet (Plan MH P1). Nil
    /// everywhere else.
    var widerThreadId: String? = nil

    /// From Settings or the Job tab: the scope asked for, with the troubleshooting layer. A day
    /// carries the conversations outside its jobs unless the person turns that off on the sheet.
    static func named(_ scope: JobTranscriptExport.Scope) -> SupportReportRequest {
        let isDay: Bool
        if case .day = scope { isDay = true } else { isDay = false }
        return SupportReportRequest(
            scope: scope,
            options: .init(troubleshooting: true, otherConversations: isDay),
            reason: nil)
    }

    /// After a failed turn: the conversation the turn belonged to, with the whole day one switch
    /// away on the sheet. A turn recorded against no conversation opens the day, as every failed
    /// turn did before conversations could be sent alone.
    ///
    /// The conversation is the default because the person pressing Send has one failure in mind,
    /// and the report that answers it should not carry everything else they said that day.
    /// Widening to the day keeps "everything included", which is what the banner always sent.
    static func afterFailedTurn(at: Date, threadId: String?, reason: String) -> SupportReportRequest {
        let everything = JobTranscriptExporter.Options(troubleshooting: true, otherConversations: true)
        guard let threadId else {
            return SupportReportRequest(scope: .day(at), options: everything, reason: reason)
        }
        return SupportReportRequest(scope: .conversation(threadId: threadId), options: everything,
                                    reason: reason, widerDay: at)
    }

    /// "Report this reply" (Plan MH P1): the one turn that produced `message` — the question, the
    /// reply, and which model and provider answered — with the troubleshooting layer, which carries
    /// the build and masks keys. The rest of the conversation is one switch away on the sheet, and
    /// off until the wearer turns it on. Nil for anything `ReportedReplyScope` does not offer: the
    /// wearer's own message, or any message while a private conversation is open.
    static func reportedReply(threadId: String, message: ConversationMessage,
                              isPrivate: Bool) -> SupportReportRequest? {
        guard ReportedReplyScope.offersReport(role: message.role, isPrivate: isPrivate) else { return nil }
        let time = message.timestamp.formatted(date: .omitted, time: .shortened)
        return SupportReportRequest(
            scope: .reply(threadId: threadId, messageId: message.id),
            options: .init(troubleshooting: true, otherConversations: false),
            reason: String(localized: "Reporting the AI reply from \(time). Add what was wrong with it before you send."),
            widerThreadId: threadId)
    }

    /// After a crash (Plan MB): the day of the crash with the troubleshooting layer, to the
    /// address `CrashReportRoute` chose — or the technical layer only, where that's all the
    /// developer may get, with no way on the sheet to widen it.
    static func afterCrash(at: Date, route: CrashReportRoute) -> SupportReportRequest {
        let time = at.formatted(date: .omitted, time: .shortened)
        let options: JobTranscriptExporter.Options
        switch route.contents {
        case .normal: options = .init(troubleshooting: true, otherConversations: true)
        case .technicalOnly: options = .init(troubleshooting: true, otherConversations: false, technicalOnly: true)
        }
        return SupportReportRequest(
            scope: .day(at), options: options,
            reason: String(localized: "Avenkin closed unexpectedly at \(time). This report says where."),
            isCrashReport: true,
            recipients: [route.recipient])
    }

    /// Any day's report to the saved pilot contacts. Medical Compliance takes the developer out of
    /// them, and can leave nobody.
    static func pilot(day: Date, enrolment: String?, contacts: [String],
                      rules: ReportAddressRules) -> SupportReportRequest {
        var request = SupportReportRequest.named(.day(day))
        request.pilotDay = day
        request.pilotEnrolment = enrolment
        request.pilotContacts = contacts
        request.recipients = contacts
        return request.under(rules)
    }

    var route: ReportAddressRules.Route {
        if pilotDay != nil { return .pilot(contacts: recipients ?? []) }
        return isCrashReport ? .crash : .support
    }

    /// This request as today's rules allow it: who it goes to, and technical details only where
    /// that's all it may carry. Never adds to either.
    func under(_ rules: ReportAddressRules) -> SupportReportRequest {
        let delivery = rules.delivery(for: route, technicalOnly: options.technicalOnly)
        var next = self
        if route != .support { next.recipients = delivery.recipients }
        if delivery.contents == .technicalOnly {
            next.options = .init(troubleshooting: true, otherConversations: false, technicalOnly: true)
            next.widerDay = nil
            next.widerThreadId = nil
        }
        return next
    }

    /// Whether a pilot report may still be made: pilot reports are on, for the same enrolment, with
    /// the contacts it was opened with. Always true for any other report.
    func pilotIsCurrent(enabled: Bool, enrolment: String?, contacts: [String]?) -> Bool {
        guard pilotDay != nil else { return true }
        guard enabled, pilotEnrolment == enrolment, let pilotContacts else { return false }
        return pilotContacts == contacts
    }

    /// The most recent conversation on the phone, or nil when nothing has been said yet.
    static func lastConversation(in threads: [ConversationThread]) -> SupportReportRequest? {
        JobTranscriptExport.lastConversation(in: threads).map {
            SupportReportRequest.named(.conversation(threadId: $0.id))
        }
    }
}

/// A finished report: the file, what it was made from and who it's for. The sheet shows, emails and
/// shares this and nothing else.
struct BuiltSupportReport {
    /// As it was made. Its options can be narrower than the ones asked for.
    let request: SupportReportRequest
    let document: JobTranscriptExport.Document
    let delivery: ReportAddressRules.Delivery
    /// `document.body`, one row per line. Split once, when the report is made.
    let lines: [String]

    init(request: SupportReportRequest, document: JobTranscriptExport.Document,
         delivery: ReportAddressRules.Delivery) {
        self.request = request
        self.document = document
        self.delivery = delivery
        lines = document.body.components(separatedBy: "\n")
    }
}

/// Support reporting (support ask, 2026-09-26): every AI turn is traced, a failed one offers to
/// send a report, and the report is one review sheet away from any of its entry points — the
/// banner, Settings → Advanced & Support, and the Job tab.
///
/// Nothing is sent without the person pressing Send: the offer opens a sheet showing the whole
/// file, and Mail or the share sheet does the sending.
extension AppState {

    /// How long a dismissed offer stays quiet. A run of failures while the network is out would
    /// otherwise put the same banner back after every turn.
    static let supportPromptQuietPeriod: TimeInterval = 10 * 60

    /// Point the turn recorder at the trace store, and raise the offer when a turn fails.
    func configureSupportTrace() {
        let store = conversationStore
        TurnRecorder.traceContext = {
            (store.activeThreadId, FieldSessionService.shared.activeSession?.id)
        }
        TurnRecorder.traceSink = { [weak self] timeline in
            let trace = TurnTrace(timeline, sealedAt: Date())
            TurnTraceStore.shared.append(trace)
            if trace.outcome == .failed { self?.offerSupportReport(after: trace) }
        }
        // Plan MB: the system's crash diagnostics become crash notes; a new one is offered once.
        // The callback is @Sendable and runs on MetricKit's thread, so it hops to the main actor.
        CrashDiagnosticsSubscriber.shared.start { [weak self] in
            Task { @MainActor in self?.offerCrashReportIfDue() }
        }
    }

    /// Put the banner up for a failed turn, unless the wearer waved it away a moment ago.
    func offerSupportReport(after trace: TurnTrace) {
        if let dismissed = supportPromptDismissedAt,
           Date().timeIntervalSince(dismissed) < Self.supportPromptQuietPeriod { return }
        supportPrompt = SupportPrompt(at: trace.at,
                                      reason: Self.plainReason(trace.failure, rejection: trace.rejectionReason,
                                                               toolsSent: trace.toolsSent,
                                                               allowance: trace.allowanceLimit),
                                      threadId: trace.threadId)
    }

    func dismissSupportPrompt() {
        // A crash offer's dismissal is final for its note, which is already marked offered; it
        // does not quiet the failed-turn offer.
        if supportPrompt?.crashNoteID == nil { supportPromptDismissedAt = Date() }
        supportPrompt = nil
    }

    /// Plan MB: after a crash, the banner offers a report once per note. Called when MetricKit
    /// delivers notes and when the app becomes active; waits while another offer or a report is
    /// up rather than replacing it.
    func offerCrashReportIfDue() {
        guard supportPrompt == nil, supportReportRequest == nil, !Config.needsOnboarding,
              let note = CrashBannerPolicy.noteToOffer(CrashNoteStore.shared.all) else { return }
        CrashNoteStore.shared.markOffered(note.id)
        supportPrompt = SupportPrompt(at: note.at, reason: CrashBannerPolicy.message(for: note),
                                      crashNoteID: note.id)
    }

    /// Where the crash report goes from this phone, and what it carries (`CrashReportRoute`).
    var crashReportRoute: CrashReportRoute {
        reportAddressRules.crashRoute
    }

    /// This phone's rules for who a report can be addressed to, read now.
    var reportAddressRules: ReportAddressRules {
        ReportAddressRules(companyPhone: isOrganisationPhone, medicalCompliance: Config.hipaaMode,
                           supportEmail: Config.supportReportEmail,
                           officeRecipients: Config.organizationReportRecipients)
    }

    /// Whether a report on screen can still be sent as it was made. Asked again as Email or Share
    /// is tapped.
    func maySend(_ report: BuiltSupportReport) -> Bool {
        pilotIsCurrent(report.request)
            && reportAddressRules.allows(report.delivery, for: report.request.route)
    }

    private func pilotIsCurrent(_ request: SupportReportRequest) -> Bool {
        request.pilotIsCurrent(enabled: PilotReportStore.shared.enabled,
                               enrolment: OrgProfileManager.shared.record?.enrolmentId,
                               contacts: PilotReportStore.shared.recipients)
    }

    /// From the banner: the conversation the failure happened in, ready to review, with the whole
    /// day one switch away (`SupportReportRequest.afterFailedTurn`). For a crash, the crash
    /// report (`SupportReportRequest.afterCrash`).
    func openSupportReport(from prompt: SupportPrompt) {
        supportPrompt = nil
        if prompt.crashNoteID != nil {
            supportReportRequest = .afterCrash(at: prompt.at, route: crashReportRoute)
            return
        }
        let time = prompt.at.formatted(date: .omitted, time: .shortened)
        supportReportRequest = .afterFailedTurn(
            at: prompt.at, threadId: prompt.threadId,
            reason: "An AI turn failed at \(time): \(prompt.reason).")
    }

    /// From Settings or the Job tab.
    func openSupportReport(_ scope: JobTranscriptExport.Scope) {
        supportReportRequest = .named(scope)
    }

    /// "Report this reply" for a message of a stored thread (Plan MH P1), or nil when the message
    /// does not offer it. Never while a private conversation is open: Plan LU's row for the support
    /// report is `.skip`, and the bubble then shows no Report action at all.
    func replyReportRequest(threadId: String, message: ConversationMessage) -> SupportReportRequest? {
        .reportedReply(threadId: threadId, message: message,
                       isPrivate: privateConversation.isActive || PrivateConversationGate.isActive)
    }

    /// Why "Send Last Conversation" did not open the review sheet.
    enum LastConversationProblem: Equatable {
        /// Conversations are encrypted and Face ID did not unlock them.
        case locked
        case noConversation
    }

    /// From Settings: the most recent conversation, and nothing else from the day.
    ///
    /// Which conversation is the last one cannot be known while conversations are locked, so they
    /// are unlocked first (Face ID) — the same unlock the review sheet would ask for a moment
    /// later. Returns what stopped it, or nil once the sheet is up.
    func openSupportReportForLastConversation() async -> LastConversationProblem? {
        if conversationStore.isLocked {
            guard await conversationStore.unlock() else { return .locked }
        }
        guard let request = SupportReportRequest.lastConversation(in: conversationStore.threads) else {
            return .noConversation
        }
        supportReportRequest = request
        return nil
    }

    /// Build the report for the review sheet. Unlocks encrypted conversations first (Face ID).
    func buildSupportReport(_ request: SupportReportRequest) async
        -> Result<BuiltSupportReport, JobTranscriptExporter.Failure> {
        guard pilotIsCurrent(request) else { return .failure(.nothingToExport) }
        if conversationStore.isLocked && !request.under(reportAddressRules).options.technicalOnly {
            _ = await conversationStore.unlock()
        }
        let storefront = await StoreKitStorefrontReader().countryCode()
        // The glasses video link is read thirty seconds into a stream; look again now, so a
        // report sent later in the same stream says if the link changed since, and one sent
        // after a stream too short to have been read still has an answer. Local, off the main
        // thread, and nothing is read when there has been no video. Bounded: how long the pass
        // takes on a long-running phone is unmeasured, and past the limit the report goes out
        // with what was already known.
        await GlassesTransportProbe.shared.read(waitingAtMost: 3)
        // Everything from here runs without a pause, so the rules read now are the ones the file
        // and its address are made under, however long the steps above took.
        guard !Task.isCancelled, pilotIsCurrent(request) else { return .failure(.nothingToExport) }
        let rules = reportAddressRules
        let current = request.under(rules)
        return JobTranscriptExporter.document(current.scope, options: current.options,
                                              sessions: FieldSessionService.shared,
                                              store: conversationStore,
                                              environment: supportEnvironment(
                                                storefront: storefront,
                                                technicalOnly: current.options.technicalOnly))
            .map { document in
                BuiltSupportReport(request: current, document: document,
                                   delivery: rules.delivery(for: current.route,
                                                            technicalOnly: current.options.technicalOnly))
            }
    }

    /// Whether reports treat this phone as a company's (`ReportPhone`). Its reports with
    /// conversations or jobs are never addressed to the developer, except to pilot contacts.
    var isOrganisationPhone: Bool { ReportPhone.current.isCompany }

    /// What only the running app knows: the phone, the glasses, the app's event log and the
    /// debug log, and the configured secrets the report is masked with.
    ///
    /// `storefront` is the App Store country as alpha-2 (`StorefrontReader`), read by the caller
    /// because StoreKit answers asynchronously. A country code, not personal data.
    ///
    /// `technicalOnly` (`CrashReportRoute`) prints only `SupportPhoneLine.technical`, with no From
    /// line, activity trail or debug log.
    func supportEnvironment(storefront: String? = nil,
                            technicalOnly: Bool = false) -> JobTranscriptExporter.Environment {
        let app = technicalOnly ? AppBuildIdentity.current.forTechnicalDetails : AppBuildIdentity.current
        let phone = (technicalOnly ? SupportPhoneLine.technical : SupportPhoneLine.allCases).flatMap {
            phoneLines(for: $0, app: app, storefront: storefront, technicalOnly: technicalOnly)
        }
        // Earlier runs, then this one, with a line wherever events were not kept and wherever one
        // run of the app gave way to the next.
        let events = DiagnosticRing.shared.timeline.map {
            JobTranscriptExport.AppEvent(at: $0.at, line: $0.line)
        }
        // Plan MB: the crash notes, the earlier runs they are matched against and those runs' last
        // screens. The export keeps the notes dated inside its window.
        let ring = DiagnosticRing.shared
        let lastScreens = LastScreensStore.shared.all
        let runs = CrashRunMatcher.runs(history: ring.previousEntries, lastScreens: lastScreens,
                                        excluding: ring.runID)
        if technicalOnly {
            return .init(phone: phone, app: app.summary, appEvents: events,
                         secrets: Config.knownSecretValues, crashNotes: CrashNoteStore.shared.notes,
                         crashRuns: runs, lastScreens: lastScreens)
        }
        return .init(from: Config.reportIdentity?.fromLine, activity: ActivityStore.shared.entries,
                     phone: phone, app: app.summary, appEvents: events, debugLog: Array(debugEvents.suffix(60)),
                     secrets: Config.knownSecretValues, crashNotes: CrashNoteStore.shared.notes,
                     crashRuns: runs, lastScreens: lastScreens)
    }

    /// The phone section's model line: what the AI model is set to as the report is made. A field
    /// report read the old "AI model:" line as the model behind the turns above it, which had been
    /// answered by another configuration before the setting changed.
    static func activeModelReportLine(_ model: ModelConfig?) -> String {
        guard let model else { return "AI model set now: none" }
        return "AI model set now: \(model.name) (\(model.llmProvider.displayName)); each turn above names the model that answered it"
    }

    /// "Rate-limited by the AI service" rather than `rateLimited#429`, for the banner. The exact
    /// category still travels in the report.
    ///
    /// `rejection` is the reason a provider's refusal classified as (`ProviderRejection.Reason`,
    /// by raw value). It refines a refused request into what the wearer can do about it: a model
    /// that does not take what the app sent is a different model's job; a credential that was
    /// not accepted is a key to check or a sign-in to repeat.
    ///
    /// `toolsSent` and `allowance` are the trace's tool count and per-minute allowance (Plan KL
    /// P1): a request over the allowance is pointed at Small context only when it carried no
    /// tools, since the setting removes them.
    static func plainReason(_ failure: String?, rejection: String? = nil, toolsSent: Int? = nil,
                            allowance: Int? = nil) -> String {
        guard let failure else { return "the AI didn't answer" }
        let category = failure.split(whereSeparator: { $0 == "(" || $0 == "#" }).first.map(String.init) ?? failure
        let reason = rejection.flatMap(ProviderRejection.Reason.init(rawValue:))
        // Whatever status carried it: a 400 from the ChatGPT backend, a 404 from most others. The
        // subscription sends the same refusal when a model's allowance is used up, so the banner
        // allows for both.
        if reason == .modelNotAvailable {
            return "the AI service didn't offer this model right now — it may have reached its usage limit; try again later, or choose another model"
        }
        // Waiting does not help: the request alone is over what the account takes in a minute —
        // as the provider said, or as the app's own fit found before sending (Plan KL P1).
        if reason == .requestOverTokenRateLimit || category == SafeErrorSummary.Category.overAllowance.rawValue {
            if let allowance {
                return "the AI service allows this account about \(PerMinuteNotice.amount(allowance)) tokens a minute, fewer than this question needs — choose another model"
            }
            return toolsSent == 0
                ? "the AI service allows this account fewer tokens per minute than the request needs — turn on Small context for this model, or choose another model"
                : "the AI service allows this account fewer tokens per minute than the request needs — choose another model"
        }
        switch SafeErrorSummary.Category(rawValue: category) {
        case .clientError, .unauthorized, .forbidden:
            if reason?.isModelContract == true {
                return "the AI service rejected the request — this model doesn't accept it, so try another model"
            }
            if reason == .credentialNotAccepted || reason == .betaHeaderUnknown {
                return "the AI service didn't accept the key or sign-in — check the key, or sign in again"
            }
            return category == SafeErrorSummary.Category.clientError.rawValue
                ? "the AI service rejected the request"
                : "the AI service refused the key"
        case .offline: return "no internet connection"
        case .timedOut: return "the AI service took too long"
        case .cannotConnect, .tlsFailure: return "the AI service couldn't be reached"
        case .rateLimited: return "the AI service was busy (rate-limited)"
        case .serverError: return "the AI service had an error"
        case .decoding, .badServerResponse: return "the AI's reply couldn't be read"
        case .modelDeclined: return "the AI declined to answer that — rephrase it, or try another model"
        case .outputTruncated: return "the AI ran out of room before it answered — try again, or lower the model's reasoning setting"
        case .contextTooLarge: return "the request was too large for this model — choose a model with a larger context window"
        case .contextOverflow: return "the on-device model's window was too small for this turn: it cannot hold the instructions and tools together — use a cloud model for this"
        case .refused: return "the app refused the request"
        case .unavailableOnDevice: return "this phone can't run the on-device model now"
        case .stoppedAfterTools: return "the AI stopped after a tool had already done something, so it wasn't run again on another model"
        default: return "the AI didn't answer"
        }
    }

    /// "iPhone17,1" — the hardware model, which is what triage needs. `UIDevice.model` only ever
    /// says "iPhone".
    static var hardwareIdentifier: String {
        var info = utsname()
        uname(&info)
        let identifier = withUnsafeBytes(of: &info.machine) { raw in
            String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
        }
        return identifier.isEmpty ? "unknown" : identifier
    }
}


extension AppState {
    var reportActivityDays: [JobTranscriptExport.Day] {
        JobTranscriptExport.activityDays(sessions: FieldSessionService.shared.history,
            conversations: conversationStore.threads.map { JobTranscriptExport.lines(of: $0.messages).map(\.timestamp) },
            traces: TurnTraceStore.shared.all.map(\.at), activity: ActivityStore.shared.entries.map(\.at),
            now: Date(), calendar: .current)
    }
    var mayShowPilotReports: Bool {
        let store = PilotReportStore.shared
        return store.enabled && store.recipients != nil && !OrgProfileManager.shared.contentLocked
            && FieldSessionService.shared.activeSession == nil
            && !geminiLiveSession.isActive && !openAIRealtimeSession.isActive && !carPlayConnected
    }
    func offerPilotReports() {
        let store = PilotReportStore.shared
        let now = Date()
        // A card left open before a long background stay must not outlive its seven-day window.
        pilotReportDays = PilotReportPromptPolicy.daysToOffer(now: now, activityDays: pilotReportDays,
            sentDays: store.sentDays, lastPromptDay: nil, enabled: store.enabled,
            jobOpen: false, live: false, carPlay: false, calendar: .current)
        guard !Config.needsOnboarding, mayShowPilotReports, supportReportRequest == nil, supportPrompt == nil else { return }
        let days = PilotReportPromptPolicy.daysToOffer(now: now, activityDays: reportActivityDays.map(\.day),
            sentDays: store.sentDays, lastPromptDay: store.lastPromptDay, enabled: store.enabled,
            jobOpen: FieldSessionService.shared.activeSession != nil,
            live: geminiLiveSession.isActive || openAIRealtimeSession.isActive,
            carPlay: carPlayConnected, calendar: .current)
        guard !days.isEmpty else { return }
        pilotReportDays = days
        store.prompted(at: now, calendar: .current)
    }
    func openPilotReport(_ day: Date) {
        guard mayShowPilotReports, let recipients = PilotReportStore.shared.recipients else { return }
        supportReportRequest = .pilot(day: day, enrolment: OrgProfileManager.shared.record?.enrolmentId,
                                      contacts: recipients, rules: reportAddressRules)
    }
    func finishPilotReport(_ request: SupportReportRequest, completed: Bool) {
        guard completed, let day = request.pilotDay,
              request.pilotEnrolment == OrgProfileManager.shared.record?.enrolmentId,
              PilotReportStore.shared.enabled else { return }
        PilotReportStore.shared.sent(day: day)
        pilotReportDays.removeAll { Calendar.current.isDate($0, inSameDayAs: day) }
    }
}
