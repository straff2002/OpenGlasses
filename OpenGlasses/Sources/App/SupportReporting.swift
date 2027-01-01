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

/// Support reporting (support ask, 2026-09-26): every AI turn is traced, a failed one offers to
/// send a report, and every way in opens the one report screen (Plan NO §2) — the banners, Settings
/// → Advanced & Support, a reply, the Job tab and pilot reports.
///
/// Nothing is sent without the person pressing Send: the screen shows the whole file first, and
/// Mail or the share sheet does the sending.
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
        guard supportPrompt == nil, reportRequest == nil, !Config.needsOnboarding,
              let note = CrashBannerPolicy.noteToOffer(CrashNoteStore.shared.all) else { return }
        CrashNoteStore.shared.markOffered(note.id)
        supportPrompt = SupportPrompt(at: note.at, reason: CrashBannerPolicy.message(for: note),
                                      crashNoteID: note.id)
    }

    /// This phone's rules for who a report can be addressed to, read now. The report screen has its
    /// own (`reportPolicy`), made from the same readings. This one words the note under the support
    /// email.
    var reportAddressRules: ReportAddressRules {
        ReportAddressRules(companyPhone: isOrganisationPhone, medicalCompliance: Config.hipaaMode,
                           supportEmail: Config.supportReportEmail,
                           officeRecipients: Config.organizationReportRecipients)
    }

    /// From a banner: the conversation the failed turn was in, or the crash it's about. `ReportPolicy`
    /// decides what the screen opens on.
    func openReport(from prompt: SupportPrompt) {
        supportPrompt = nil
        reportRequest = .from(prompt)
    }

    /// From Settings, the Job tab, an open job or a past job.
    func openReport(_ entry: ReportEntryPoint) {
        reportRequest = ReportScreenRequest(entry: entry)
    }

    /// "Report this reply" for a message of a stored thread (Plan MH P1), or nil when the message
    /// does not offer it. Never while a private conversation is open: Plan LU's row for the support
    /// report is `.skip`, and the bubble then shows no Report action at all.
    func replyReportRequest(threadId: String, message: ConversationMessage) -> ReportScreenRequest? {
        .reply(threadId: threadId, message: message,
               isPrivate: privateConversation.isActive || PrivateConversationGate.isActive)
    }

    /// Whether reports treat this phone as a company's (`ReportPhone`). Its reports with
    /// conversations or jobs are never addressed to the developer, except to pilot contacts.
    var isOrganisationPhone: Bool { ReportPhone.current.isCompany }

    /// What only the running app knows, for a full report: who sent it, the activity trail and the
    /// newest debug log lines.
    func supportEnvironment() -> JobTranscriptExporter.Environment {
        .init(from: Config.reportIdentity?.fromLine, activity: ActivityStore.shared.entries,
              debugLog: Array(debugEvents.suffix(60)))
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
        // The glasses refused the camera (their companion app needs updating), which a report once
        // called "the AI didn't answer" although the AI was never asked.
        if category == "unknown", failure.contains("(incompatible)") {
            return "the glasses refused the camera — their companion app needs updating (Settings › Devices & Privacy › Glasses › Update Glasses App)"
        }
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
        case .noVisionModel: return "none of the AI models set up here can look at pictures"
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
        guard !Config.needsOnboarding, mayShowPilotReports, reportRequest == nil, supportPrompt == nil else { return }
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
        guard mayShowPilotReports else { return }
        reportRequest = ReportScreenRequest(entry: .pilot(day: day),
                                            pilotEnrolment: OrgProfileManager.shared.record?.enrolmentId)
    }
    /// Mail reported a pilot day's report sent, or its share was completed. `enrolment` is the one
    /// it was opened under: another company's day isn't this one's.
    func pilotReportWasSent(_ day: Date, enrolment: String?) {
        guard enrolment == OrgProfileManager.shared.record?.enrolmentId,
              PilotReportStore.shared.enabled else { return }
        PilotReportStore.shared.sent(day: day)
        pilotReportDays.removeAll { Calendar.current.isDate($0, inSameDayAs: day) }
    }
}
