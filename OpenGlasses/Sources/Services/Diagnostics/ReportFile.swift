import Foundation

/// A finished report: the one file that's shown, emailed, shared, saved or copied, and everything
/// it was made from (Plan NO §1).
///
/// It can't be changed. Only `ReportFileBuilder` can make one, and only from a `ReportApproval`,
/// which only `ReportPolicy` can make.
struct SendableReport {
    /// What it was made for: how it was opened, its contents and who it's addressed to.
    let approval: ReportApproval
    /// The first line of the file and the subject of the email. It never has a conversation's or
    /// a job's name in it, a person's or a customer's. A job's report has its number.
    let title: String
    let fileName: String
    /// The whole file. The preview, attachment, shared file, saved file and copied text are all this.
    let data: Data
    /// `data`, one row per line, for the preview. Split once, when the report is made.
    let rows: [String]
    /// What the maskers found, by kind.
    let masked: [String]
    let jobCount: Int
    let lineCount: Int
    let turnCount: Int
    let failedTurnCount: Int
    /// The AI turns in the file. Deleting any of their records means it's made again.
    private let turnIDs: Set<UUID>

    fileprivate init(approval: ReportApproval, title: String, fileName: String, text: String,
                     masked: [String], jobCount: Int, said: JobTranscriptExport.Said) {
        self.approval = approval
        self.title = title
        self.fileName = fileName
        data = Data(text.utf8)
        rows = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        self.masked = masked
        self.jobCount = jobCount
        lineCount = said.lineCount
        turnCount = said.turnCount
        failedTurnCount = said.failedTurnCount
        turnIDs = Set(said.turnIDs)
    }

    var contents: ReportContents { approval.contents }
    /// Empty means share or save only.
    var addresses: [String] { approval.addresses }

    /// What Copy puts on the clipboard. Only technical details can be copied (decision 6).
    var textToCopy: String? {
        contents.isTechnical ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Whether this may still be sent: nothing about the phone, its addresses or the pilot settings
    /// has changed, and every AI turn in it is still kept (*Delete AI Turn Records*). Otherwise
    /// it's made again and shown first.
    func maySend(under policy: ReportPolicy, keptTurns: Set<UUID>) -> Bool {
        policy.stillAllows(approval) && turnIDs.isSubset(of: keptTurns)
    }
}

extension ReportContents {
    /// What to read from the stores, or nil for technical details, which read none.
    var scope: JobTranscriptExport.Scope? {
        switch self {
        case .technical: return nil
        case .reply(let threadId, let messageId): return .reply(threadId: threadId, messageId: messageId)
        case .conversation(let threadId): return .conversation(threadId: threadId)
        case .day(let day, _): return .day(day)
        case .job(let sessionId): return .job(sessionId: sessionId)
        }
    }

    var options: JobTranscriptExporter.Options {
        switch self {
        case .day(_, let otherConversations):
            return .init(troubleshooting: true, otherConversations: otherConversations)
        case .technical, .reply, .conversation, .job:
            return .init(troubleshooting: true, otherConversations: false)
        }
    }
}

/// Makes the one file every report is (Plan NO §5). Pure: it reads no store or clock.
enum ReportFileBuilder {

    /// What only a full report adds to the technical section.
    struct FullReport {
        /// What was asked for, read by `JobTranscriptExporter.gather` for exactly the approved
        /// contents.
        var gathered: JobTranscriptExporter.Gathered
        /// Every `SupportPhoneLine`'s full lines, one group for each. A group is printed when it
        /// says something the technical section doesn't, such as the sender or the glasses' name.
        var phoneGroups: [[String]] = []
        /// `AppBuildIdentity.summary`, with the bundle ID as it is.
        var app: String?
    }

    /// The approved report, or nil when `full` isn't what was approved. Technical details take no
    /// `full` at all, so nothing in one can reach them.
    static func build(_ approval: ReportApproval, technical: TechnicalReport, full: FullReport? = nil,
                      secrets: [String], now: Date, calendar: Calendar) -> SendableReport? {
        let format = JobTranscriptExport.Format(timeZone: calendar.timeZone)
        let period: (start: Date, end: Date)
        switch approval.contents {
        case .technical(let technicalPeriod):
            guard full == nil else { return nil }
            period = window(of: technicalPeriod, now: now, calendar: calendar)
        case .reply, .conversation, .day, .job:
            guard let full, holds(full.gathered, only: approval.contents) else { return nil }
            period = full.gathered.window
        }

        let names = Self.names(for: approval, full: full, secrets: secrets, now: now, format: format)
        var out = [
            "Avenkin — \(names.title)",
            "Exported \(format.dateTime(now)) (\(format.offset(now)))",
            "App \(technical.phone.build.summary)",
            "Covers: " + covers(approval.contents, from: period.start, to: period.end, format: format),
        ]

        var said = JobTranscriptExport.Said()
        if let full, let scope = approval.contents.scope {
            if case .day(_, otherConversations: false) = approval.contents {
                out.append("Leaves out: " + outsideJobsLeftOut)
            }
            let opening = JobTranscriptExport.openings(for: scope)
            out += ["", opening.said, "", opening.troubleshooting]
            said = JobTranscriptExport.said(
                scope: scope, jobs: full.gathered.jobs, conversations: full.gathered.conversations,
                details: details(of: full, for: approval.contents), exportedAt: now,
                timeZone: calendar.timeZone, answeredBy: full.gathered.answeredBy)
            out += said.lines
        } else {
            out += ["", technicalOpening]
        }

        out += technical.lines(from: period.start, to: period.end, now: now, timeZone: calendar.timeZone)
        if let full {
            out += extraLines(full, technical: technical, period: period, now: now, timeZone: calendar.timeZone)
            out += trailAndLog(full, for: approval.contents, timeZone: calendar.timeZone)
        }

        let text = out.joined(separator: "\n") + "\n"
        let masked = mask(text, secrets: secrets)
        return SendableReport(approval: approval, title: names.title, fileName: names.fileName,
                              text: masked.text, masked: masked.kinds,
                              jobCount: full?.gathered.jobs.count ?? 0, said: said)
    }

    // MARK: - What it says about itself

    /// The top of technical details. `ReportPlantedContentTests` checks what it says is left out.
    static let technicalOpening = """
        Technical details only: \(GlassesSupportPolicy.reportDevices), the app's own events, its \
        self-test and any crash notes. It has no conversations, jobs, documents, photos or names. \
        Tools and models somebody named themselves are shown as "\(TechnicalEventLine.custom)". It \
        includes the phone's language and region, App Store country and time zone, but not its \
        location. Keys and tokens are masked.
        """

    /// The activity trail doesn't say which of its rows were part of a job, so it stays in whole
    /// and the file says so (the owner's choice).
    static let outsideJobsLeftOut = "conversations that weren't part of a job. "
        + "The activity trail is still included, and can mention things from outside jobs."

    private static func covers(_ contents: ReportContents, from start: Date, to end: Date,
                               format: JobTranscriptExport.Format) -> String {
        let period = "from \(format.dateTime(start)) to \(format.dateTime(end))"
        switch contents {
        case .technical(.lastDay): return "the last 24 hours, \(period)."
        case .technical(.allKept): return "up to \(DiagnosticRing.retentionDays) days, \(period)."
        case .technical(.dayOfCrash): return "the day of the crash, \(period)."
        case .reply: return "one reply, and the app's events \(period)."
        case .conversation: return "one conversation, and the app's events \(period)."
        case .day: return "one day, \(period)."
        case .job: return "one job, and the app's events \(period)."
        }
    }

    private static func names(for approval: ReportApproval, full: FullReport?, secrets: [String], now: Date,
                              format: JobTranscriptExport.Format) -> (title: String, fileName: String) {
        let gathered = full?.gathered
        let said = gathered?.conversations.first?.lines
        switch approval.contents {
        case .technical(.dayOfCrash(let day)):
            return dated("Crash report", format.date(day))
        case .technical:
            return timed("Technical report", now, format)
        case .reply:
            return timed("Reported reply", said?.last?.timestamp ?? now, format)
        case .conversation:
            // Dated to when it began, so two on one day make two files.
            return timed("Conversation report",
                         said?.first?.timestamp ?? gathered?.details?.traces.first?.at ?? now, format)
        case .day(let day, _):
            return dated(approval.isCrashReport ? "Crash report" : "Report", format.date(day))
        case .job:
            let job = gathered?.jobs.first
            var name = "Report — a job"
            // A number the maskers would change in the file can't be in its name either.
            if let job, let number = jobNumber(job.jobNumber), mask(number, secrets: secrets).text == number {
                name = "Report — Job \(number)"
            }
            return dated(name, format.date(job?.startedAt ?? now))
        }
    }

    private static func dated(_ name: String, _ date: String) -> (title: String, fileName: String) {
        ("\(name) — \(date)", name.replacingOccurrences(of: " —", with: "") + " \(date).txt")
    }

    private static func timed(_ name: String, _ at: Date,
                              _ format: JobTranscriptExport.Format) -> (title: String, fileName: String) {
        ("\(name) — \(format.dateTime(at))", "\(name) \(format.fileDateTime(at)).txt")
    }

    /// The number in "Job 1005", for a title. A job's number is whatever someone typed or said, so
    /// it's only used when it looks like one: mostly digits, at most four letters and no spaces.
    /// A name is never used, and the job's heading in the file still has it.
    static func jobNumber(_ name: String) -> String? {
        guard name.hasPrefix("Job ") else { return nil }
        let number = String(name.dropFirst("Job ".count))
        let isPlain = number.range(of: #"\A[A-Za-z0-9._-]{1,20}\z"#, options: .regularExpression) != nil
        let letters = number.filter { $0.isLetter }.count
        let digits = number.filter { $0.isNumber }.count
        return isPlain && digits > 0 && letters <= 4 && letters <= digits ? number : nil
    }

    // MARK: - What's in it

    private static func window(of period: TechnicalPeriod, now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        // A second past now, so an event logged as the report is made is in it.
        let end = now.addingTimeInterval(1)
        switch period {
        case .lastDay: return (now.addingTimeInterval(-24 * 60 * 60), end)
        case .allKept: return (now.addingTimeInterval(-DiagnosticRing.defaultMaxAge), end)
        case .dayOfCrash(let day): return JobTranscriptExport.window(of: day, calendar: calendar)
        }
    }

    /// Whether what was read is exactly what was approved: the same scope and choices, and no job
    /// or conversation from outside it.
    private static func holds(_ gathered: JobTranscriptExporter.Gathered, only contents: ReportContents) -> Bool {
        guard let scope = contents.scope, gathered.scope == scope, gathered.options == contents.options,
              gathered.details?.technicalOnly == false else { return false }
        switch contents {
        case .technical:
            return false
        case .reply(let threadId, _), .conversation(let threadId):
            return gathered.jobs.isEmpty && gathered.conversations.allSatisfy { $0.threadId == threadId }
        case .day(_, let otherConversations):
            return otherConversations || gathered.conversations.isEmpty
        case .job(let sessionId):
            return gathered.conversations.isEmpty && gathered.jobs.allSatisfy { $0.sessionId == sessionId }
        }
    }

    /// `JobTranscriptExporter.gather` has already left out a day's turns that were outside jobs when
    /// they aren't wanted. This checks again, with the same rule.
    private static func details(of full: FullReport, for contents: ReportContents) -> JobTranscriptExport.Details? {
        var details = full.gathered.details
        if case .day(_, let otherConversations) = contents, let traces = details?.traces {
            details?.traces = JobTranscriptExport.dayTurns(traces, hasJobs: !full.gathered.jobs.isEmpty,
                                                           otherConversations: otherConversations)
        }
        return details
    }

    /// What a full report says about the phone that the technical section leaves out, then the app's
    /// events with the names left out of it, as they were logged.
    private static func extraLines(_ full: FullReport, technical: TechnicalReport,
                                   period: (start: Date, end: Date), now: Date,
                                   timeZone: TimeZone) -> [String] {
        var extras: [String] = []
        if let from = full.gathered.from { extras.append("From: " + from) }
        if let app = full.app, app != technical.phone.build.summary { extras.append("App " + app) }
        let printed = Set(technical.phoneLines(now: now, timeZone: timeZone))
        for group in full.phoneGroups where !printed.isSuperset(of: group) { extras += group }

        var out: [String] = []
        if !extras.isEmpty { out += JobTranscriptExport.heading("More about this phone") + extras }
        let named = technical.namedEventLines(from: period.start, to: period.end, now: now, timeZone: timeZone)
        if !named.isEmpty {
            out += JobTranscriptExport.heading("App events with their names (\(named.count))") + named
        }
        return out
    }

    /// A day's activity trail, and a day's or a job's debug log (decision 9). Debug lines don't say
    /// which conversation they belong to, so a reply or a conversation can't carry them.
    private static func trailAndLog(_ full: FullReport, for contents: ReportContents,
                                    timeZone: TimeZone) -> [String] {
        guard let details = full.gathered.details else { return [] }
        switch contents {
        case .technical, .reply, .conversation:
            return []
        case .day:
            return JobTranscriptExport.activitySection(details.activity, timeZone: timeZone)
                + JobTranscriptExport.debugLogSection(details.debugLog)
        case .job:
            return JobTranscriptExport.debugLogSection(details.debugLog)
        }
    }

    /// The last check on the whole file, and not the reason it's safe.
    private static func mask(_ text: String, secrets: [String]) -> (text: String, kinds: [String]) {
        let first = DiagnosticsRedactor.redact(text, extraSecrets: secrets)
        let second = LogRedaction.redact(first.redacted)
        return (second, first.hits + (second == first.redacted ? [] : [linkTokenKind]))
    }

    /// What's recorded when `LogRedaction` masks something.
    static let linkTokenKind = "link_or_json_token"
}
