import Combine
import Foundation
import UIKit
import UniformTypeIdentifiers

/// One way into the report screen, which is presented from this value (Plan NO §2).
struct ReportScreenRequest: Identifiable {
    let id = UUID()
    let entry: ReportEntryPoint
    /// Why it was opened, when there's a reason. The screen shows it and the email says it. It's
    /// never in the file, its title or its name.
    var reason: String?
    /// The enrolment a pilot report was opened under. Its day is only marked sent under the same one.
    var pilotEnrolment: String?

    /// From a banner: the crash it's about, or the AI turn that failed.
    static func from(_ prompt: SupportPrompt) -> ReportScreenRequest {
        let time = prompt.at.formatted(date: .omitted, time: .shortened)
        guard prompt.crashNoteID == nil else {
            return ReportScreenRequest(
                entry: .crash(day: prompt.at),
                reason: String(localized: "Avenkin closed unexpectedly at \(time). This report says where."))
        }
        return ReportScreenRequest(entry: .failedTurn(threadId: prompt.threadId, day: prompt.at),
                                   reason: "An AI turn failed at \(time): \(prompt.reason).")
    }

    /// "Report this reply" (Plan MH P1): only that reply. Nil for anything `ReportedReplyScope`
    /// doesn't offer: the wearer's own message, or any message while a private conversation is open.
    static func reply(threadId: String, message: ConversationMessage, isPrivate: Bool) -> ReportScreenRequest? {
        guard ReportedReplyScope.offersReport(role: message.role, isPrivate: isPrivate) else { return nil }
        let time = message.timestamp.formatted(date: .omitted, time: .shortened)
        return ReportScreenRequest(
            entry: .reply(threadId: threadId, messageId: message.id),
            reason: String(localized: "Reporting the AI reply from \(time). Add what was wrong with it before you send."))
    }
}

/// A saved job, as the Settings choice lists it.
struct ReportJobChoice: Identifiable, Equatable {
    let id: String
    /// "Job 1005", or "No job number".
    let title: String
    let detail: String
    /// What the search field matches, lowercased.
    let searchKey: String
}

/// One email with a report attached, for Mail to show. Only the person can send it.
struct ReportEmail {
    let id: UUID
    let recipients: [String]
    let subject: String
    let message: String
    let attachment: Data
    let fileName: String

    init(id: UUID, report: SendableReport, reason: String?) {
        self.id = id
        recipients = report.addresses
        subject = report.title
        attachment = report.data
        fileName = report.fileName
        var lines: [String] = []
        if let reason { lines.append(reason) }
        let name = report.fileName
        lines.append(String(localized: "The report is attached (\(name))."))
        lines.append(String(localized: "Anything else you noticed:"))
        lines.append("")
        message = lines.joined(separator: "\n\n")
    }
}

/// The short-lived file one share or save uses.
struct ReportFileToSend {
    let id: UUID
    let url: URL
    let title: String
}

/// What Copy puts on the clipboard (decision 6): this phone only, for ten minutes.
struct ReportClipboardItem: Equatable {
    static let lifetime: TimeInterval = 10 * 60

    let text: String
    let expires: Date

    var items: [[String: Any]] { [[UTType.utf8PlainText.identifier: text]] }
    var options: [UIPasteboard.OptionsKey: Any] { [.localOnly: true, .expirationDate: expires] }
}

/// The report screen's state: what's chosen, the one report made for it, and how it's sent (Plan
/// NO §1). The view only draws this.
///
/// `ReportPolicy` decides what can be chosen and who it can go to, and `ReportFileBuilder` makes the
/// file. Everything else it needs comes through `Seams`, so a test can drive all of it.
///
/// - **Any change discards the report.** A build that finishes late, or was cancelled, is dropped
///   (`CurrentReportBuild`).
/// - **Every tap that would send, share, save or copy goes through `reportToSend()` first.** It
///   reads the phone's rules and the kept AI turns again. If either has changed, nothing is
///   presented, written or copied: the report is made again, for the person to check.
@MainActor
final class ReportScreenModel: ObservableObject {

    /// What one file is made from, read in one go under the rules it's made for.
    struct Parts {
        var technical: TechnicalReport
        var full: ReportFileBuilder.FullReport?
        var secrets: [String] = []
        var now: Date
        var calendar: Calendar
    }

    /// Why there's no report on the screen.
    enum Problem: Error, Equatable {
        /// Conversations are locked, and the unlock was cancelled.
        case locked
        case nothing
        /// A pilot report can't be made once its settings have changed.
        case pilotSettingsChanged

        var text: String {
            switch self {
            case .locked: return ReportWording.locked
            case .nothing: return ReportWording.nothing
            case .pilotSettingsChanged: return ReportWording.pilotSettingsChanged
            }
        }
    }

    struct Seams {
        /// This phone's rules, read now.
        var policy: @MainActor () -> ReportPolicy
        /// The AI turns whose records are still kept.
        var keptTurns: @MainActor () -> Set<UUID>
        var isLocked: @MainActor () -> Bool
        /// The unlock conversations already use (Face ID). Never asked for technical details.
        var unlock: @MainActor () async -> Bool
        /// Only for *Settings*, and only once conversations are open.
        var lastConversation: @MainActor () -> String? = { nil }
        var days: @MainActor () -> [JobTranscriptExport.Day] = { [] }
        var jobs: @MainActor () -> [ReportJobChoice] = { [] }
        /// Everything that has to be waited for, done before anything is read. Gives the App Store
        /// country.
        var prepare: @MainActor () async -> String? = { nil }
        /// Reads what the report is made from. It never waits.
        var gather: @MainActor (_ approval: ReportApproval, _ storefront: String?) -> Result<Parts, Problem>
        var makeFile: (_ approval: ReportApproval, _ parts: Parts) async -> SendableReport?
            = ReportScreenModel.makeFile
        var canSendMail: @MainActor () -> Bool
        var copy: @MainActor (ReportClipboardItem) -> Void
        /// False when the audit log needed this and couldn't save it.
        var record: @MainActor (ReportAudit) -> Bool
        /// Mail said a pilot day was sent, or its share was completed.
        var pilotSent: @MainActor (Date) -> Void
        var announce: @MainActor (String) -> Void
        var now: @MainActor () -> Date = { Date() }
        var calendar: Calendar = .current
    }

    /// One line of news, such as a report made again or how Mail ended.
    struct Message: Equatable {
        enum Kind { case ok, warn, error }
        let text: String
        let kind: Kind
    }

    /// What's open over the screen. Presented from this value, never from a flag, so none of them
    /// can open empty.
    enum Sheet: Identifiable {
        case mail(ReportEmail)
        case share(ReportFileToSend)
        case save(ReportFileToSend)

        var id: UUID {
            switch self {
            case .mail(let email): return email.id
            case .share(let file), .save(let file): return file.id
            }
        }
    }

    struct BuildKey: Equatable {
        let selection: ReportSelection
        let attempt: Int
    }

    typealias Outcome = Result<SendableReport, Problem>

    let request: ReportScreenRequest
    /// Nil once a pilot report's settings have changed: there's nothing it could be made from.
    @Published private(set) var selection: ReportSelection?
    /// The rules the choices on screen came from. Nothing is sent on these: `reportToSend()` reads
    /// them again.
    @Published private(set) var policy: ReportPolicy
    /// What this report can be, as the policy allows it.
    @Published private(set) var kinds: [ReportContents.Kind] = []
    /// The days and jobs Settings can choose from, once that kind of report has been chosen.
    @Published private(set) var days: [JobTranscriptExport.Day] = []
    @Published private(set) var jobs: [ReportJobChoice] = []
    /// About what's chosen: the report was made again, or the developer was taken off it.
    @Published private(set) var notice: Message?
    /// About what was tapped, such as how Mail ended.
    @Published private(set) var status: Message?
    @Published var sheet: Sheet?
    @Published private var build = CurrentReportBuild<BuildKey, Outcome>()

    /// The build under way, so a test can wait for it.
    private(set) var building: Task<Void, Never>?

    private let seams: Seams
    private let files: StagedExportCoordinator
    private var attempt = 0
    private var hasStarted = false
    private var isClosed = false
    /// Set apart two choices, so an unlock that ends after a newer choice changes nothing.
    private var choice = 0
    /// The report on screen was taken away because something changed, and that hasn't been said.
    private var owesMadeAgain = false
    /// Builds in a row that were out of date before anyone saw them.
    private var staleBuilds = 0

    /// An email, share or save that hasn't ended.
    private struct Sending {
        let contents: ReportContents.Kind
        let route: ReportAudit.Route
        /// The day, when it's a pilot report.
        let pilotDay: Date?
        let lease: StagedExportLease?
        /// The share sheet has handed the file on, so iOS may still be copying it.
        var isTaken = false
    }

    private var unfinished: [UUID: Sending] = [:]
    /// The one whose sheet is up.
    private var presented: UUID?

    init(request: ReportScreenRequest, seams: Seams, files: StagedExportCoordinator) {
        self.request = request
        self.seams = seams
        self.files = files
        let policy = seams.policy()
        self.policy = policy
        selection = policy.open(request.entry)
        refreshKinds()
    }

    // MARK: - What's on screen

    /// What came of the current choice, or nil while it's being made.
    var outcome: Outcome? {
        guard let key else { return .failure(.pilotSettingsChanged) }
        return build.value(for: key)
    }

    /// The report on screen, if there is one.
    var report: SendableReport? {
        guard case .success(let report)? = outcome else { return nil }
        return report
    }

    var isPilot: Bool { request.entry.kind == .pilot }
    var canEmail: Bool { report.map { !$0.addresses.isEmpty } ?? false }
    /// A pilot day counts as sent only when Mail or sharing says so, so saving isn't offered.
    var canSave: Bool { report != nil && !isPilot }
    var canCopy: Bool { report?.contents.isTechnical == true && !isPilot }

    /// How far back technical details can go, where there's a choice.
    var periods: [TechnicalPeriod] {
        guard selection?.contents.isTechnical == true else { return [] }
        let periods: [TechnicalPeriod] = [.lastDay, .allKept]
        return periods.filter { allows(.technical($0)) }
    }

    /// Whether *Include conversations outside jobs* is on, or nil where it can't be changed.
    var otherConversations: Bool? {
        guard case .day(let day, let isOn)? = selection?.contents,
              allows(.day(day, otherConversations: !isOn)) else { return nil }
        return isOn
    }

    /// Whether today's policy lets this report change to `contents`.
    private func allows(_ contents: ReportContents) -> Bool {
        guard let selection else { return false }
        return policy.changing(selection, to: contents) != nil
    }

    // MARK: - Choosing

    /// The screen has appeared. Makes what it opened on.
    func start() {
        guard !hasStarted, !isClosed else { return }
        hasStarted = true
        make()
    }

    /// The *Unlock* button, after the unlock was cancelled.
    func tryAgain() {
        guard case .failure(.locked)? = outcome else { return }
        make()
    }

    /// Changes what the report holds. Anything with conversations asks for the unlock first. If
    /// that's cancelled, the earlier choice and its report stay, and nothing is made.
    func chooseContents(_ kind: ReportContents.Kind) async {
        choice += 1
        let mine = choice
        guard !isClosed, let selection, selection.contents.kind != kind, kinds.contains(kind) else { return }
        if kind != .technical, seams.isLocked() {
            let unlocked = await seams.unlock()
            guard mine == choice, !isClosed else { return }
            guard unlocked else {
                tellAboutChoice(Message(text: ReportWording.lockedChoice, kind: .warn))
                return
            }
        }
        if request.entry.kind == .settings { readSettingsChoices(for: kind) }
        guard let chosen = contents(for: kind) else {
            let words = kind == .job ? ReportWording.noJobs : ReportWording.noConversation
            tellAboutChoice(Message(text: words, kind: .warn))
            return
        }
        change(to: chosen)
    }

    func choosePeriod(_ period: TechnicalPeriod) {
        guard periods.contains(period) else { return }
        change(to: .technical(period))
    }

    func includeOtherConversations(_ isOn: Bool) {
        guard otherConversations != nil, case .day(let day, _)? = selection?.contents else { return }
        change(to: .day(day, otherConversations: isOn))
    }

    /// One of the days Settings listed.
    func chooseDay(_ day: Date) {
        guard days.contains(where: { $0.day == day }) else { return }
        let keepsOthers = otherConversations ?? true
        change(to: .day(day, otherConversations: keepsOthers))
    }

    /// One of the jobs Settings listed.
    func chooseJob(_ sessionId: String) {
        guard jobs.contains(where: { $0.id == sessionId }) else { return }
        change(to: .job(sessionId: sessionId))
    }

    /// Only someone on this report's own list. Choosing changes nothing about what's in it.
    func chooseRecipient(_ recipient: ReportRecipient) {
        choice += 1
        guard !isClosed, let before = selection, before.recipient != recipient else { return }
        let policy = seams.policy()
        guard let after = policy.choosing(recipient, for: before) else {
            makeAgain(wasShown: report != nil)
            return
        }
        use(after, under: policy)
    }

    private func change(to contents: ReportContents) {
        choice += 1
        guard !isClosed, let before = selection, before.contents != contents else { return }
        let policy = seams.policy()
        guard let after = policy.changing(before, to: contents) else {
            // The rules have changed since the choices were drawn.
            makeAgain(wasShown: report != nil)
            return
        }
        use(after, under: policy)
        if let removed = ReportWording.developerRemoved(from: before, to: after) {
            tellAboutChoice(Message(text: removed, kind: .warn))
        }
    }

    private func use(_ selection: ReportSelection, under policy: ReportPolicy) {
        self.selection = selection
        self.policy = policy
        owesMadeAgain = false
        staleBuilds = 0
        notice = nil
        status = nil
        refreshKinds()
        make()
    }

    private func refreshKinds() {
        kinds = ReportContents.Kind.allCases.filter { kind in
            guard let contents = candidate(for: kind) else { return false }
            return allows(contents)
        }
    }

    /// What choosing `kind` asks the policy for. In Settings, which conversation, day or job comes
    /// later, so this stands in for any of them.
    private func candidate(for kind: ReportContents.Kind) -> ReportContents? {
        if request.entry.kind == .settings {
            switch kind {
            case .technical: return .technical(.lastDay)
            case .reply: return nil
            case .conversation: return .conversation(threadId: "")
            case .day: return .day(seams.now(), otherConversations: true)
            case .job: return .job(sessionId: "")
            }
        }
        return contents(for: kind)
    }

    /// Exactly what choosing `kind` makes, or nil when there isn't one.
    private func contents(for kind: ReportContents.Kind) -> ReportContents? {
        switch (kind, request.entry) {
        case (.technical, .crash(let day)):
            return .technical(.dayOfCrash(day))
        case (.technical, _):
            return .technical(.lastDay)
        case (.reply, .reply(let threadId, let messageId)):
            return .reply(threadId: threadId, messageId: messageId)
        case (.conversation, .reply(let threadId, _)):
            return .conversation(threadId: threadId)
        case (.conversation, .failedTurn(let threadId?, _)):
            return .conversation(threadId: threadId)
        case (.conversation, .settings):
            return seams.lastConversation().map { .conversation(threadId: $0) }
        case (.day, .failedTurn(_, let day)), (.day, .day(let day)), (.day, .crash(let day)),
             (.day, .pilot(let day)):
            return .day(day, otherConversations: true)
        case (.day, .settings):
            return days.first.map { .day($0.day, otherConversations: true) }
        case (.job, .pastJob(let sessionId)):
            return .job(sessionId: sessionId)
        case (.job, .settings):
            return jobs.first.map { .job(sessionId: $0.id) }
        default:
            return nil
        }
    }

    /// Read only once that kind has been chosen, and after any unlock. Today is always a day, as it
    /// was when it had a row of its own.
    private func readSettingsChoices(for kind: ReportContents.Kind) {
        switch kind {
        case .technical, .reply, .conversation:
            break
        case .day:
            let today = seams.calendar.startOfDay(for: seams.now())
            let active = seams.days()
            let hasToday = active.contains { $0.day == today }
            days = hasToday ? active : [JobTranscriptExport.Day(day: today, jobCount: 0)] + active
        case .job:
            jobs = seams.jobs()
        }
    }

    // MARK: - Making it

    private var key: BuildKey? {
        selection.map { BuildKey(selection: $0, attempt: attempt) }
    }

    /// Discards the report, and starts making what's chosen now.
    private func make() {
        building?.cancel()
        attempt += 1
        build.start()
        guard let key else {
            building = nil
            return
        }
        building = Task { [weak self] in
            guard let self else { return }
            await self.make(for: key)
        }
    }

    private func isCurrent(_ key: BuildKey) -> Bool {
        !isClosed && !Task.isCancelled && key == self.key
    }

    private func make(for key: BuildKey) async {
        if !key.selection.contents.isTechnical, seams.isLocked() {
            let unlocked = await seams.unlock()
            guard isCurrent(key) else { return }
            guard unlocked else {
                finish(.failure(.locked), for: key)
                return
            }
        }
        let storefront = await seams.prepare()
        guard isCurrent(key) else { return }

        // Nothing waits between reading the rules and reading what the report is made from.
        let rules = seams.policy()
        guard let approval = rules.approve(key.selection) else {
            if rules.updated(key.selection) == key.selection {
                finish(.failure(.nothing), for: key)
            } else {
                makeAgain(wasShown: false)
            }
            return
        }
        let parts: Parts
        switch seams.gather(approval, storefront) {
        case .success(let gathered):
            parts = gathered
        case .failure(let problem):
            finish(.failure(problem), for: key)
            return
        }

        let made = await seams.makeFile(approval, parts)
        guard isCurrent(key) else { return }
        guard let made else {
            finish(.failure(.nothing), for: key)
            return
        }
        // That was the last wait, so these are the rules it's shown under.
        guard maySend(made) else {
            staleBuilds += 1
            if staleBuilds > 5 {
                finish(.failure(.nothing), for: key)
            } else {
                makeAgain(wasShown: false)
            }
            return
        }
        finish(.success(made), for: key)
    }

    private func finish(_ outcome: Outcome, for key: BuildKey) {
        guard let current = self.key,
              build.finish(outcome, for: key, current: current, cancelled: Task.isCancelled || isClosed)
        else { return }
        staleBuilds = 0
        let wasTakenAway = owesMadeAgain
        owesMadeAgain = false
        if wasTakenAway, case .success = outcome {
            tellAboutChoice(Message(text: ReportWording.madeAgain, kind: .warn))
        }
    }

    /// Builds the file off the main thread: a week of events is several megabytes.
    nonisolated static func makeFile(_ approval: ReportApproval, _ parts: Parts) async -> SendableReport? {
        let work = FileWork(approval: approval, parts: parts)
        return await Task.detached(priority: .userInitiated) { work.run() }.value.report
    }

    /// Plain values, which nothing changes once they're here.
    private struct FileWork: @unchecked Sendable {
        let approval: ReportApproval
        let parts: Parts

        struct Made: @unchecked Sendable {
            let report: SendableReport?
        }

        func run() -> Made {
            Made(report: ReportFileBuilder.build(approval, technical: parts.technical, full: parts.full,
                                                 secrets: parts.secrets, now: parts.now,
                                                 calendar: parts.calendar))
        }
    }

    // MARK: - When something changes

    /// Whether `report` can still be sent: this phone's rules haven't changed, and every AI turn in
    /// it is still kept. Technical details have no turns, so no records are read for them.
    private func maySend(_ report: SendableReport) -> Bool {
        let kept: Set<UUID> = report.contents.isTechnical ? [] : seams.keptTurns()
        return report.maySend(under: seams.policy(), keptTurns: kept)
    }

    /// Makes the report again as today's rules allow it. It can lose contents or recipients, and
    /// never gains any. A pilot report whose settings have changed can't be made at all.
    private func makeAgain(wasShown: Bool) {
        let policy = seams.policy()
        guard let selection, let updated = policy.updated(selection) else {
            makeUnavailable(policy)
            return
        }
        self.selection = updated
        self.policy = policy
        if wasShown { owesMadeAgain = true }
        notice = nil
        status = nil
        refreshKinds()
        make()
    }

    private func makeUnavailable(_ policy: ReportPolicy) {
        building?.cancel()
        building = nil
        build.start()
        selection = nil
        self.policy = policy
        owesMadeAgain = false
        kinds = []
        notice = nil
        status = nil
        if !isClosed { seams.announce(ReportWording.pilotSettingsChanged) }
    }

    /// *Delete AI Turn Records* has run. A report with one of them is made again without it. One
    /// that's still being made is checked when it finishes.
    func turnRecordsWereDeleted() {
        guard !isClosed, let report, !maySend(report) else { return }
        makeAgain(wasShown: true)
    }

    /// The screen has closed, or its organisation has been left. Nothing is shown or sent after
    /// this. A file iOS has already been given stays until iOS has finished with it.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        choice += 1
        building?.cancel()
        build.start()
        sheetDismissed()
        sheet = nil
    }

    private func tellAboutChoice(_ message: Message) {
        guard !isClosed else { return }
        notice = message
        seams.announce(message.text)
    }

    private func tellAboutTap(_ message: Message) {
        guard !isClosed else { return }
        status = message
        seams.announce(message.text)
    }

    // MARK: - Sending

    /// The report on screen, checked against this phone as it is now. Nothing is presented, written
    /// or copied without this. If anything has changed, the report is made again and nothing is sent.
    private func reportToSend() -> SendableReport? {
        guard !isClosed, let report else { return nil }
        guard maySend(report) else {
            makeAgain(wasShown: true)
            return nil
        }
        return report
    }

    /// Opens Mail with the report attached. With no Mail account, the share sheet opens instead and
    /// the screen says where to send the file.
    func email() {
        guard let report = reportToSend(), !report.addresses.isEmpty else { return }
        status = nil
        guard seams.canSendMail() else {
            let words = ReportWording.noMailAccount(addresses: report.addresses, policy: policy)
            if handOver(report, by: .share) { tellAboutTap(Message(text: words, kind: .warn)) }
            return
        }
        let id = UUID()
        guard begin(id, report, by: .email, lease: nil) else { return }
        PrivacyLog.transfer(.reportExport, .shareStarted)
        sheet = .mail(ReportEmail(id: id, report: report, reason: request.reason))
    }

    func share() {
        guard let report = reportToSend() else { return }
        status = nil
        handOver(report, by: .share)
    }

    func save() {
        guard !isPilot, let report = reportToSend() else { return }
        status = nil
        handOver(report, by: .save)
    }

    /// Technical details only, for ten minutes, on this phone.
    func copy() {
        guard !isPilot, let report = reportToSend(), let text = report.textToCopy else { return }
        let expires = seams.now().addingTimeInterval(ReportClipboardItem.lifetime)
        seams.copy(ReportClipboardItem(text: text, expires: expires))
        tellAboutTap(Message(text: ReportWording.copied, kind: .ok))
    }

    /// Writes the one short-lived file, after the tap, and opens what uses it. The file is marked
    /// as in use from here until that ends, so going to the background can't remove it.
    @discardableResult
    private func handOver(_ report: SendableReport, by route: ReportAudit.Route) -> Bool {
        guard let lease = try? files.makeLease(data: report.data, fileExtension: "txt",
                                               displayName: report.title, fallbackName: "report.txt",
                                               fileName: report.fileName) else {
            tellAboutTap(Message(text: ReportWording.fileNotWritten, kind: .error))
            return false
        }
        PrivacyLog.transfer(.reportExport, .exported)
        files.beginShare(lease)
        let id = UUID()
        guard begin(id, report, by: route, lease: lease) else { return false }
        let file = ReportFileToSend(id: id, url: lease.fileURL, title: report.title)
        sheet = route == .save ? .save(file) : .share(file)
        return true
    }

    /// Records that it's about to open. If the audit log needs that record and can't save it, the
    /// file goes, the screen says why, and nothing may open.
    private func begin(_ id: UUID, _ report: SendableReport, by route: ReportAudit.Route,
                       lease: StagedExportLease?) -> Bool {
        var pilotDay: Date?
        if case .pilot(let day) = report.approval.selection.entry { pilotDay = day }
        let sending = Sending(contents: report.contents.kind, route: route, pilotDay: pilotDay, lease: lease)
        guard record(sending, .started, attempt: id) else {
            if let lease { files.finishShare(lease, outcome: .failed) }
            tellAboutTap(Message(text: ReportWording.auditNotSaved, kind: .error))
            return false
        }
        unfinished[id] = sending
        presented = id
        return true
    }

    /// How Mail ended. Only `sent` means it left the phone.
    func mailEnded(_ id: UUID, _ outcome: DiagnosticsEmailOutcome) {
        let result: AuditResult
        let kind: Message.Kind
        switch outcome {
        case .sent:
            result = .succeeded
            kind = .ok
        case .saved:
            result = .draftSaved
            kind = .warn
        case .cancelled:
            result = .cancelled
            kind = .warn
        case .failed:
            result = .failed
            kind = .error
        }
        guard end(id, result) else { return }
        tellAboutTap(Message(text: ReportWording.afterMail(outcome), kind: kind))
    }

    /// How the share sheet or the save ended. The file is removed whichever it was.
    func fileEnded(_ id: UUID, _ outcome: StagedExportCoordinator.ShareOutcome) {
        let isSave = unfinished[id]?.route == .save
        let result: AuditResult
        switch outcome {
        case .completed: result = .succeeded
        case .cancelled: result = .cancelled
        case .failed: result = .failed
        }
        guard end(id, result) else { return }
        if isSave, outcome == .completed { tellAboutTap(Message(text: ReportWording.saved, kind: .ok)) }
    }

    /// The share sheet has asked for the file, for whatever the person picked.
    func fileWasTaken(_ id: UUID) {
        unfinished[id]?.isTaken = true
    }

    /// The sheet over the screen has gone, perhaps without saying how it ended, as a swipe can.
    /// Mail can't send after that, and a share that never asked for the file can't be copying it,
    /// so both were cancelled. Anything else may still be copying: iOS says when it's finished, and
    /// if it never does, the file goes at a later launch.
    func sheetDismissed() {
        guard let id = presented else { return }
        presented = nil
        guard let sending = unfinished[id] else { return }
        switch sending.route {
        case .email:
            mailEnded(id, .cancelled)
        case .share:
            if !sending.isTaken { fileEnded(id, .cancelled) }
        case .save:
            break
        }
    }

    /// Ends one email, share or save, once. Works after the screen has closed too.
    private func end(_ id: UUID, _ result: AuditResult) -> Bool {
        guard let sending = unfinished.removeValue(forKey: id) else { return false }
        if presented == id {
            presented = nil
            sheet = nil
        }
        // It has already ended, so a record that can't be saved now can't stop it. The first one is
        // in the log.
        _ = record(sending, result, attempt: id)
        if let lease = sending.lease {
            let outcome: StagedExportCoordinator.ShareOutcome
            switch result {
            case .succeeded: outcome = .completed
            case .failed: outcome = .failed
            case .refused, .started, .draftSaved, .cancelled: outcome = .cancelled
            }
            files.finishShare(lease, outcome: outcome)
        }
        if result == .succeeded, sending.route != .save, let day = sending.pilotDay {
            seams.pilotSent(day)
        }
        return true
    }

    /// True when it's saved, or when no record is needed, as for technical details.
    private func record(_ sending: Sending, _ result: AuditResult, attempt: UUID) -> Bool {
        guard let audit = ReportAudit(sending.contents, by: sending.route, result: result, attempt: attempt)
        else { return true }
        return seams.record(audit)
    }
}

// MARK: - What's in it

enum ReportSummary {

    /// "1 job · 42 lines of conversation · 8 AI turns (1 failed)". Technical details say how long
    /// the file is.
    static func text(_ report: SendableReport) -> String {
        var parts: [String] = []
        switch report.contents.kind {
        case .technical:
            let count = report.rows.count
            return String(localized: "\(count) lines")
        case .reply:
            parts.append(String(localized: "1 reported reply"))
        case .conversation:
            parts.append(String(localized: "1 conversation"))
        case .day, .job:
            let jobs = report.jobCount
            parts.append(jobs == 1 ? String(localized: "1 job") : String(localized: "\(jobs) jobs"))
        }
        let lines = report.lineCount
        parts.append(lines == 1 ? String(localized: "1 line of conversation")
                                : String(localized: "\(lines) lines of conversation"))
        let turnCount = report.turnCount
        var turns = turnCount == 1 ? String(localized: "1 AI turn") : String(localized: "\(turnCount) AI turns")
        let failed = report.failedTurnCount
        if failed > 0 { turns += " " + String(localized: "(\(failed) failed)") }
        parts.append(turns)
        return parts.joined(separator: " · ")
    }
}
