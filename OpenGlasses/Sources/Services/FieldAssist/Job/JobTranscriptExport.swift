import Foundation

/// What was said on a job, or on a whole day, as one plain-text file the technician can send
/// (support ask, 2026-09-26).
///
/// When a customer reports that something went wrong on site, the question support asks first is
/// "what did the technician say, and what did the assistant say back?". The answer is on the phone
/// already — a job owns a conversation thread (Plan FO P1), and the job log keeps the technician's
/// words — but the only way to read it was one bubble at a time on `JobTranscriptView`. This turns
/// the same messages into a file, so one tap and the share sheet replace screenshots.
///
/// Two layers, chosen by the person exporting:
/// - **the transcript** — who said what, and when, for a job or every job on a day;
/// - **troubleshooting details** on top — for each AI turn, which model answered, what went with
///   the words (prompt parts by size, manual pages, photos, tools), how long it took and how it
///   ended (`TurnTrace`); the job's own log; the phone and glasses; and the app's event log.
///   Keys and tokens are masked across the whole file when this layer is on, because this is the
///   file that goes to support.
///
/// A day can also carry the conversations held **outside** any job, because a problem does not
/// wait for a job to be open.
///
/// A third scope is **one conversation**: a single thread, its AI turns and the app's events around
/// it, and nothing else from the day — for the person who wants to show one exchange that went
/// wrong without sending everything else they said.
///
/// **Pure.** The inputs are values; the output is the document. No store, no clock and no locale is
/// read in here, so every rule is a fixture test rather than a hope.
///
/// **Nothing is sent from here.** The file is handed to Mail or the share sheet, and the person
/// chooses where it goes.
enum JobTranscriptExport {

    /// One job, everything started on one calendar day, or one conversation thread.
    enum Scope: Equatable {
        case job(sessionId: String)
        case day(Date)
        /// A single thread, whether a job owns it or not. Reported as a conversation either way:
        /// see `selection(threadId:threads:sessions:traces:now:)`.
        case conversation(threadId: String)
        /// One reported AI reply and the question that led to it (Plan MH P1): the turn
        /// `ReportedReplyScope` chooses, and nothing else from its conversation.
        case reply(threadId: String, messageId: String)

        var isReply: Bool {
            if case .reply = self { return true }
            return false
        }

        /// A conversation, or one reply from it: it reads as one conversation, and has no debug log.
        var isOneConversation: Bool {
            switch self {
            case .conversation, .reply: return true
            case .job, .day: return false
            }
        }
    }

    enum Speaker: String, Equatable {
        case technician = "Technician"
        case assistant = "Assistant"
    }

    struct Line: Equatable {
        let timestamp: Date
        let speaker: Speaker
        let text: String
        /// A camera frame or photo went with this message. The picture is not in the file, but
        /// "the assistant answered about a photo" is part of what happened.
        let imageAttached: Bool
    }

    /// Where a job's lines came from. Said in the file, because a transcript with no assistant
    /// replies reads as an assistant that never answered unless the file says why.
    enum Source: Equatable {
        /// The job's own conversation thread: both sides.
        case conversation
        /// The thread is no longer on the phone (deleted, or never saved); the technician's words
        /// from the job log are all there is.
        case jobLogOnly
        /// Nothing said on the job is on the phone.
        case nothing
    }

    struct Job: Equatable {
        let sessionId: String
        /// "Job 1005", or `JobTabModel.noJobNumber` — never blank.
        let jobNumber: String
        let vaultName: String
        /// The model as stated, suffix included: the unit line says the same (Plan KE).
        let equipment: String?
        let outcome: String
        let startedAt: Date
        let endedAt: Date?
        /// The thread the job owns, so its AI turns can be matched to it.
        let threadId: String?
        let source: Source
        let lines: [Line]
        /// Whether the job ran sealed to its vault (Plan KE).
        var vaultOnly: Bool = false
        /// What the technician named the job (`FieldSession.assetId`, Plan KR P6), for the heading.
        var name: String? = nil
        /// Whether another job owns the same conversation thread (Plan KR P6). Its lines are then
        /// only those inside this job's window, and its AI turns are claimed inside it too.
        var sharesThread: Bool = false

        /// The job's own period, a minute either side, for a thread it shares (Plan KR P6). An open
        /// job runs to the end of time.
        var window: (start: Date, end: Date) {
            let margin = JobTranscriptExport.sharedThreadMargin
            return (startedAt.addingTimeInterval(-margin),
                    endedAt.map { $0.addingTimeInterval(margin) } ?? .distantFuture)
        }
    }

    /// The margin either side of a job's own period when its thread is shared with another job.
    static let sharedThreadMargin: TimeInterval = 60

    /// Whether another of `sessions` owns `session`'s conversation thread — two jobs held in one
    /// conversation (Plan KR P6).
    static func sharesThread(_ session: FieldSession, among sessions: [FieldSession]) -> Bool {
        guard let thread = session.conversationThreadId else { return false }
        return sessions.contains { $0.id != session.id && $0.conversationThreadId == thread }
    }

    /// A conversation held outside any job on the chosen day, or the one thread a conversation
    /// scope is about.
    struct Conversation: Equatable {
        let threadId: String
        let title: String
        let lines: [Line]
        /// "Job 1005" when a job owns this thread and the thread is being reported by itself. Said
        /// in the file, so the reader knows the job's own log exists and is not in it.
        var jobNumber: String? = nil
    }

    /// The troubleshooting layer's inputs, gathered by the caller.
    struct Details {
        /// Every AI turn in the scope's window.
        var traces: [TurnTrace] = []
        /// Each job's log events, by session id. Conversation lines are left out when rendering —
        /// they are already in the transcript.
        var jobEvents: [String: [SessionLogger.Event]] = [:]
        /// The phone, app and glasses, one fact per line.
        var from: String?
        var activity: [ActivityEntry] = []
        var phone: [String] = []
        /// Which copy of the app wrote this (`AppBuildIdentity.summary`), for the header: the
        /// first thing anyone reading a report needs, and it used to sit below the transcript.
        var app: String?
        /// The app's event log (`DiagnosticRing`) within the scope's window.
        var appEvents: [AppEvent] = []
        /// The newest lines of the in-app debug log. Only a day's or a job's report prints them.
        var debugLog: [String] = []
        /// Crash notes dated inside the scope's window (Plan MB), the earlier runs they are
        /// matched against, and those runs' last screens.
        var crashNotes: [CrashNote] = []
        var crashRuns: [CrashRunMatcher.Run] = []
        var lastScreens: [LastScreens] = []
        /// Technical details only (`CrashReportRoute`): the crash, the phone and the app's events —
        /// no job, conversation, activity, debug log or name. Custom names in the events print as
        /// `custom` (`TechnicalEventLine`).
        var technicalOnly = false
    }

    struct AppEvent: Equatable {
        let at: Date
        let line: String
    }

    struct Document: Equatable {
        /// The first line of the file, and the subject Mail and the share sheet offer.
        let title: String
        /// The name offered to the share UI and used for a Mail attachment.
        let displayName: String
        let body: String
        let jobCount: Int
        let lineCount: Int
        /// AI turns in the file, and how many of them failed.
        var turnCount: Int = 0
        var failedTurnCount: Int = 0
        /// What the masking pass found, by kind, for the person to see before sending.
        var redactionHits: [String] = []
    }

    // MARK: - Choosing the jobs

    /// The sessions a scope covers, oldest first — the order the day happened in.
    ///
    /// A day is the day a job **started**, so a job that ran past midnight belongs to the day it
    /// began, the same day the Job tab's list files it under. Cancelled jobs are included: a job
    /// abandoned because something went wrong is the one support most wants to read.
    static func sessions(for scope: Scope, in sessions: [FieldSession],
                         calendar: Calendar) -> [FieldSession] {
        let chosen: [FieldSession]
        switch scope {
        case .job(let id):
            chosen = sessions.filter { $0.id == id }
        case .day(let day):
            chosen = sessions.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
        case .conversation, .reply:
            // No job, even when a job owns the thread: the job's log, its tasks and its other
            // details are more than the person asked to send.
            chosen = []
        }
        return chosen.sorted { $0.startedAt < $1.startedAt }
    }

    /// A calendar day that has jobs on it.
    struct Day: Identifiable, Equatable {
        /// The start of the day, in the calendar it was grouped with.
        let day: Date
        let jobCount: Int
        var conversationCount: Int = 0
        var traceCount: Int = 0
        var activityCount: Int = 0
        var summary: String {
            var parts: [String] = []
            if jobCount > 0 { parts.append("\(jobCount) \(jobCount == 1 ? "job" : "jobs")") }
            if conversationCount > 0 { parts.append("\(conversationCount) \(conversationCount == 1 ? "conversation" : "conversations")") }
            if traceCount > 0 { parts.append("\(traceCount) AI turns") }
            if activityCount > 0 { parts.append("\(activityCount) activities") }
            return parts.joined(separator: ", ")
        }
        var id: Date { day }
    }

    /// One entry per day that has at least one job, newest first, with how many jobs it has.
    static func days(in sessions: [FieldSession], calendar: Calendar) -> [Day] {
        Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startedAt) }
            .map { Day(day: $0.key, jobCount: $0.value.count) }
            .sorted { $0.day > $1.day }
    }

    /// All retained activity days, not only visits. Count a conversation once per day it spoke.
    static func activityDays(sessions: [FieldSession], conversations: [[Date]], traces: [Date],
                             activity: [Date], now: Date, calendar: Calendar) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -13, to: today) ?? today
        var days: [Date: Day] = [:]
        func add(_ date: Date, job: Int = 0, conversation: Int = 0, trace: Int = 0, entry: Int = 0) {
            let day = calendar.startOfDay(for: date)
            guard day >= oldest, day <= today, date <= now else { return }
            let old = days[day]
            days[day] = Day(day: day, jobCount: (old?.jobCount ?? 0) + job,
                            conversationCount: (old?.conversationCount ?? 0) + conversation,
                            traceCount: (old?.traceCount ?? 0) + trace,
                            activityCount: (old?.activityCount ?? 0) + entry)
        }
        for session in sessions { add(session.startedAt, job: 1) }
        for conversation in conversations {
            for day in Set(conversation.filter { $0 <= now }.map { calendar.startOfDay(for: $0) }) {
                add(day, conversation: 1)
            }
        }
        for date in traces { add(date, trace: 1) }
        for date in activity { add(date, entry: 1) }
        return days.values.sorted { $0.day > $1.day }
    }

    /// The half-open window a day scope covers.
    static func window(of day: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return (start, end)
    }

    // MARK: - One conversation

    /// How far either side of a job or a conversation its period reaches, so the events that led
    /// up to the first line and the ones that followed the last are in the report.
    static let windowMargin: TimeInterval = 5 * 60

    /// The conversation "the last conversation" means: the thread someone most recently spoke in.
    ///
    /// Judged by the transcript lines, the same ones the file prints — a thread holding only the
    /// app's own instructions has nothing in it to send, however recently it was opened. Two
    /// threads whose last lines share an instant resolve to the one the store lists first.
    static func lastConversation(in threads: [ConversationThread]) -> ConversationThread? {
        var latest: (thread: ConversationThread, at: Date)?
        for thread in threads {
            guard let at = lines(of: thread.messages).last?.timestamp else { continue }
            if latest.map({ at > $0.at }) ?? true { latest = (thread, at) }
        }
        return latest?.thread
    }

    /// Whether there is a conversation to send at all: the question a button asks before it
    /// offers one. Stops at the first thread with something said in it.
    static func hasConversation(in threads: [ConversationThread]) -> Bool {
        threads.contains { !lines(of: $0.messages).isEmpty }
    }

    /// What a conversation scope holds.
    struct ConversationSelection {
        /// Nil when nothing said in the thread and none of its AI turns is on the phone.
        let conversation: Conversation?
        /// The thread's AI turns, whenever they happened.
        let traces: [TurnTrace]
        /// The half-open period the app's events are limited to.
        let window: (start: Date, end: Date)
    }

    /// One thread, its AI turns and its period, chosen from values.
    ///
    /// - **Lines:** that thread's only.
    /// - **Turns:** the ones recorded against that thread id. A turn recorded against a job but
    ///   another thread is not this conversation's.
    /// - **Period:** from the first thing said or asked to the last, with `windowMargin` either
    ///   side. With nothing to measure from, the margin either side of `now`.
    ///
    /// A thread a job owns is still reported as a conversation, and named as that job's. The
    /// alternative — widening to the job's report — would add the job log, its tasks and readings
    /// to a file whose whole point is to carry one conversation; the job's own report is on the
    /// Job tab for when that is what support needs.
    static func selection(threadId: String, threads: [ConversationThread], sessions: [FieldSession],
                          traces: [TurnTrace], now: Date) -> ConversationSelection {
        let thread = threads.first { $0.id == threadId }
        let said = lines(of: thread?.messages ?? [])
        let turns = traces.filter { $0.threadId == threadId }.sorted { $0.at < $1.at }

        var conversation: Conversation?
        if !said.isEmpty || !turns.isEmpty {
            let job = sessions.first { $0.conversationThreadId == threadId }
            let jobNumber = job.map { job in
                job.jobReference.flatMap { $0.isEmpty ? nil : "Job \($0)" } ?? JobTabModel.noJobNumber
            }
            conversation = Conversation(threadId: threadId,
                                        title: thread?.title ?? unsavedConversationTitle,
                                        lines: said, jobNumber: jobNumber)
        }
        return ConversationSelection(
            conversation: conversation, traces: turns,
            window: window(around: said.map(\.timestamp) + turns.map(\.at), now: now))
    }

    /// From the earliest of `moments` to the latest, with `margin` either side.
    static func window(around moments: [Date], now: Date,
                       margin: TimeInterval = windowMargin) -> (start: Date, end: Date) {
        ((moments.min() ?? now).addingTimeInterval(-margin),
         (moments.max() ?? now).addingTimeInterval(margin))
    }

    // MARK: - One reported reply

    /// What a reply scope holds (Plan MH P1).
    struct ReplySelection {
        /// The turn's lines under a heading of its own; nil when the reply is not on the phone.
        let conversation: Conversation?
        /// The turn's AI records.
        let traces: [TurnTrace]
        /// Which provider and model answered (`ReportedReplyScope.answeredBy`).
        let answeredBy: String?
        /// The turn's period, with `ReportedReplyScope.windowMargin` either side.
        let window: (start: Date, end: Date)
    }

    /// The heading a reported reply's lines go under. The thread's own title stays out: it is made
    /// from the first words said in the conversation, which this report does not carry.
    static let reportedReplyTitle = "Reported reply"

    /// One reported reply's turn, chosen from values by `ReportedReplyScope`: the question and the
    /// reply, the records of that turn, and no other line of the thread. A thread a job owns is
    /// not named as the job's either: the job is not part of what was reported.
    static func replySelection(threadId: String, messageId: String, threads: [ConversationThread],
                               traces: [TurnTrace], now: Date) -> ReplySelection {
        guard let thread = threads.first(where: { $0.id == threadId }),
              let turn = ReportedReplyScope.turn(in: thread.messages, reportedId: messageId) else {
            return ReplySelection(conversation: nil, traces: [], answeredBy: nil,
                                  window: window(around: [], now: now,
                                                 margin: ReportedReplyScope.windowMargin))
        }
        let said = lines(of: turn.messages)
        let turns = ReportedReplyScope.traces(traces, threadId: threadId, for: turn)
        return ReplySelection(
            conversation: said.isEmpty ? nil : Conversation(threadId: threadId,
                                                            title: reportedReplyTitle, lines: said),
            traces: turns,
            answeredBy: ReportedReplyScope.answeredBy(turns, reply: turn.reply),
            window: window(around: said.map(\.timestamp) + turns.map(\.at), now: now,
                           margin: ReportedReplyScope.windowMargin))
    }

    // MARK: - Lines

    /// A thread's messages as transcript lines: user and assistant only, trimmed, in time order,
    /// optionally limited to a window. System messages are left out — they are instructions the app
    /// gave the model, not something anyone said.
    static func lines(of messages: [ConversationMessage], within window: (start: Date, end: Date)? = nil) -> [Line] {
        messages.compactMap { message in
            let speaker: Speaker
            switch message.role {
            // An app instruction is not something the technician said (Plan GB P0).
            case "user" where TranscriptOriginClassifier.origin(of: message.content) == .appInstruction:
                return nil
            case "user": speaker = .technician
            case "assistant": speaker = .assistant
            default: return nil
            }
            if let window, message.timestamp < window.start || message.timestamp >= window.end { return nil }
            let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(timestamp: message.timestamp, speaker: speaker, text: text,
                        imageAttached: message.imageAttached)
        }
        .sorted { $0.timestamp < $1.timestamp }
    }

    /// A job's lines from its own log: what the technician said and what the assistant replied,
    /// in time order (Plan HD).
    ///
    /// The log rather than the conversation thread, because the log is the job's record: it is
    /// what the work order printed under "Transcript" until that section was removed, so the
    /// internal transcript PDF built from it carries nothing the report did not already carry. The
    /// app's own prompts are left out by the same rule every transcript reader follows.
    static func logLines(from events: [SessionLogger.Event]) -> [Line] {
        events.enumerated().compactMap { index, event -> (Int, Line)? in
            let speaker: Speaker
            if TranscriptOriginClassifier.isTechnicianLine(event) {
                speaker = .technician
            } else if event.kind == .assistantMessage {
                speaker = .assistant
            } else {
                return nil
            }
            guard let text = event.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return (index, Line(timestamp: event.timestamp, speaker: speaker, text: text,
                                imageAttached: false))
        }
        // Stable: two lines logged in the same instant keep the order they were written in.
        .sorted { $0.1.timestamp == $1.1.timestamp ? $0.0 < $1.0 : $0.1.timestamp < $1.1.timestamp }
        .map(\.1)
    }

    /// A job's lines: its conversation when that is still on the phone, and otherwise the
    /// technician's words from its job log.
    ///
    /// `thread` is the thread the job owns (`FieldSession.conversationThreadId`), or nil when the
    /// job never had one or it has been deleted.
    ///
    /// `sharesThread` (Plan KR P6): another job owns the same thread. Each job then prints only what
    /// was said from its start to its end, a minute either side — the partner's two jobs in one
    /// conversation each printed the whole of it.
    static func job(session: FieldSession, vaultName: String, thread: ConversationThread?,
                    events: [SessionLogger.Event], sharesThread: Bool = false) -> Job {
        var window: (start: Date, end: Date)?
        if sharesThread {
            window = (session.startedAt.addingTimeInterval(-sharedThreadMargin),
                      session.endedAt.map { $0.addingTimeInterval(sharedThreadMargin) } ?? .distantFuture)
        }
        let spoken = lines(of: thread?.messages ?? [], within: window)

        let source: Source
        let chosen: [Line]
        if !spoken.isEmpty {
            source = .conversation
            chosen = spoken
        } else {
            let logged: [Line] = events.compactMap { event in
                guard TranscriptOriginClassifier.isTechnicianLine(event),
                      let text = event.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { return nil }
                return Line(timestamp: event.timestamp, speaker: .technician, text: text,
                            imageAttached: false)
            }
            source = logged.isEmpty ? .nothing : .jobLogOnly
            chosen = logged.sorted { $0.timestamp < $1.timestamp }
        }

        let reference = session.jobReference.flatMap { $0.isEmpty ? nil : $0 }
        return Job(
            sessionId: session.id,
            jobNumber: reference.map { "Job \($0)" } ?? JobTabModel.noJobNumber,
            vaultName: vaultName,
            equipment: session.equipment?.stated,
            outcome: session.outcome.displayName,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            threadId: session.conversationThreadId,
            source: source,
            lines: chosen,
            vaultOnly: session.vaultOnly == true,
            name: session.assetId.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            sharesThread: sharesThread)
    }

    // MARK: - The file

    /// The sentence at the top of every file. It travels in the file because the file outlives
    /// the screen it was made on, and whoever opens it should know what it can contain.
    static let preamble = """
        What the technician said, as the phone transcribed it, and what the assistant replied. \
        Times are the phone's clock. This file can contain customer names, addresses and anything \
        else said on site: share it only with people who should see these jobs.
        """

    /// What every troubleshooting preamble says about the Field Assist tools' records (Plan NI).
    static let fieldToolsSentence = "Rule chains, table lookups and manual lookups include what they were asked " +
        "and what they answered, with the code books' own text (table cells, notes and manual passages) left out."

    static let troubleshootingPreamble = """
        Troubleshooting details are included: for each AI turn, which model answered, what went \
        with the words (the parts of the instructions by size, manual pages, photos, tools), how \
        long it took and how it ended; each job's own log; \(GlassesSupportPolicy.reportDevices); the \
        app's event log; and the newest lines of its debug log. The words sent to the AI are the \
        transcript lines themselves. Keys and tokens are masked. Recorded web searches include \
        their queries and returned text, including source URLs when returned. \(fieldToolsSentence) \
        Long contents are marked as truncated.
        """

    /// The opening of a crash report with technical details only.
    static let technicalPreamble = """
        This is a crash report with technical details only: the crash the phone recorded and where \
        in the app it happened, the screens last opened, the app's event log, the build and this \
        phone's state. It contains no conversations, jobs, transcripts, documents or names: tools \
        and models somebody named themselves are shown as "custom". It includes the phone's \
        language and region, App Store country and time zone, but not its location. Keys and \
        tokens are masked.
        """

    static let jobLogOnlyNote = """
        The assistant's replies for this job are no longer on the phone. Below are the \
        technician's words from the job log only.
        """

    static let nothingNote = "Nothing said on this job is on the phone."

    /// The top of a file that holds one conversation. It says what is *not* in it, because that is
    /// the reason this scope exists.
    static let conversationPreamble = """
        One conversation: what was said, as the phone transcribed it, and what the assistant \
        replied. Times are the phone's clock. Nothing else said that day is in this file. It can \
        still contain names, addresses and anything else that was said: share it only with people \
        who should see it.
        """

    static let conversationTroubleshootingPreamble = """
        Troubleshooting details are included: for each AI turn in this conversation, which model \
        answered, what went with the words (the parts of the instructions by size, manual pages, \
        photos, tools), how long it took and how it ended; \(GlassesSupportPolicy.reportDevices); and the \
        app's event log from five minutes before the conversation to five minutes after it. The \
        words sent to the AI are the transcript lines themselves. Keys and tokens are masked. \
        Recorded web searches include their queries and returned text, including source URLs when \
        returned. \(fieldToolsSentence) Long contents are marked as truncated.
        """

    /// The top of a file that holds one reported reply (Plan MH P1). Like the conversation's, it
    /// says what is not in it.
    static let replyPreamble = """
        One reported AI reply: the question that led to it, as the phone transcribed it, and the \
        assistant's reply. Times are the phone's clock. Nothing else said in the conversation, or \
        that day, is in this file. It can still contain names, addresses and anything else said in \
        the question or the reply: share it only with people who should see it.
        """

    static let replyTroubleshootingPreamble = """
        Troubleshooting details are included: for this turn, which model answered, what went with \
        the words (the parts of the instructions by size, manual pages, photos, tools), how long it \
        took and how it ended; \(GlassesSupportPolicy.reportDevices); and the app's event log from a \
        minute before the turn to a minute after it. The words sent to the AI are the transcript \
        lines themselves. Keys and tokens are masked. Recorded web searches include their queries \
        and returned text, including source URLs when returned. \(fieldToolsSentence) Long contents \
        are marked as truncated.
        """

    static let jobConversationNote = """
        This conversation was held on a job. Only the conversation is in this file: the job's own \
        log is not. For that, send the job's support report from the Job tab.
        """

    /// The title a conversation is given when its turns are on the phone and its words are not.
    static let unsavedConversationTitle = "not saved on this phone"

    static let unsavedConversationNote = """
        Nothing said in this conversation is on the phone. Below are its AI turns only.
        """

    static let untracedNote = """
        No AI turn records: turns in the live voice modes are not recorded yet, and turn recording \
        can be switched off in the Developer panel.
        """

    /// What a full report says first: what was said, then the troubleshooting details.
    static func openings(for scope: Scope) -> (said: String, troubleshooting: String) {
        switch scope {
        case .reply: return (replyPreamble, replyTroubleshootingPreamble)
        case .conversation: return (conversationPreamble, conversationTroubleshootingPreamble)
        case .job, .day: return (preamble, troubleshootingPreamble)
        }
    }

    /// Render the file. `jobs` and `conversations` must already be in the order they should appear.
    /// With `details`, the troubleshooting layer is added and the whole body is masked with
    /// `secrets` plus the shared patterns.
    static func document(scope: Scope, jobs: [Job], exportedAt: Date, timeZone: TimeZone,
                         conversations: [Conversation] = [], details: Details? = nil,
                         secrets: [String] = [], from: String? = nil,
                         answeredBy: String? = nil) -> Document {
        let format = Format(timeZone: timeZone)
        let troubleshooting = details != nil
        let kind = troubleshooting ? "support report" : "transcript"

        let title: String
        let displayName: String
        switch scope {
        case .job:
            let job = jobs.first
            let name = job?.jobNumber ?? JobTabModel.noJobNumber
            let date = job.map { format.date($0.startedAt) } ?? format.date(exportedAt)
            title = "\(name) \(kind) — \(date)"
            displayName = "\(name) \(kind) \(date).txt"
        case .day(let day) where details?.technicalOnly == true:
            let date = format.date(day)
            title = "Crash report — \(date)"
            displayName = "Crash report \(date).txt"
        case .day(let day):
            let date = format.date(day)
            let count = jobs.count == 1 ? "1 job" : "\(jobs.count) jobs"
            if troubleshooting {
                title = "Support report — \(date) (\(count))"
                displayName = "Support report \(date).txt"
            } else {
                title = "Job transcripts — \(date) (\(count))"
                displayName = "Job transcripts \(date).txt"
            }
        case .conversation(let threadId):
            // Dated to the minute it began, so two conversations on one day make two files. The
            // thread's own title stays out of the name and the subject line: it is made from the
            // first words said, and a subject line is read by more people than the file is.
            let began = conversations.first?.lines.first?.timestamp
                ?? details?.traces.first { $0.threadId == threadId }?.at
                ?? exportedAt
            title = "Conversation \(kind) — \(format.dateTime(began))"
            displayName = "Conversation \(kind) \(format.fileDateTime(began)).txt"
        case .reply:
            // Dated to the reply, the line the report is about.
            let answered = conversations.first?.lines.last?.timestamp ?? exportedAt
            title = "Reported reply \(kind) — \(format.dateTime(answered))"
            displayName = "Reported reply \(kind) \(format.fileDateTime(answered)).txt"
        }
        let technicalOnly = details?.technicalOnly == true
        let opening = openings(for: scope)

        var out: [String] = [
            "Avenkin — \(title)",
            "Exported \(format.dateTime(exportedAt)) (\(format.offset(exportedAt)))",
        ]
        if !technicalOnly, let from = from ?? details?.from { out.append("From: " + from) }
        if let app = details?.app { out.append("App \(app)") }
        out += ["", technicalOnly ? technicalPreamble : opening.said]
        if troubleshooting && !technicalOnly {
            out += ["", opening.troubleshooting]
        }

        let asked = said(scope: scope, jobs: jobs, conversations: conversations, details: details,
                         exportedAt: exportedAt, timeZone: timeZone, answeredBy: answeredBy)
        out += asked.lines

        if let details {
            out += heading("This phone")
            out += details.phone.isEmpty ? ["(not available)"] : details.phone

            if !details.crashNotes.isEmpty {
                out += heading("Crashes the phone recorded (\(details.crashNotes.count))")
                out += CrashReportSection.lines(notes: details.crashNotes, runs: details.crashRuns,
                                                lastScreens: details.lastScreens,
                                                time: { format.time($0, seconds: true) })
            }

            out += heading("App events (\(details.appEvents.count))")
            if details.appEvents.isEmpty { out.append(noEventsNote) }
            for event in details.appEvents {
                let line = technicalOnly ? TechnicalEventLine.safeLine(event.line) : event.line
                out.append("\(format.time(event.at, seconds: true))  \(line)")
            }

            if !technicalOnly { out += activitySection(details.activity, timeZone: timeZone) }
            // Its lines don't say which conversation they belong to, so a report that promises
            // nothing from outside one conversation or reply can't carry them.
            if !technicalOnly && !scope.isOneConversation { out += debugLogSection(details.debugLog) }
        }

        var body = out.joined(separator: "\n") + "\n"
        var hits: [String] = []
        if troubleshooting {
            let masked = DiagnosticsRedactor.redact(body, extraSecrets: secrets)
            body = masked.redacted
            hits = masked.hits
        }
        return Document(title: title, displayName: displayName, body: body,
                        jobCount: jobs.count, lineCount: asked.lineCount,
                        turnCount: asked.turnCount, failedTurnCount: asked.failedTurnCount,
                        redactionHits: hits)
    }

    /// Said under *App events* when there are none.
    static let noEventsNote = "None in this period — the app keeps its own events for up to \(DiagnosticRing.retentionDays) days; the \(DiagnosticRing.defaultCapacity)-event capacity may be reached sooner."

    /// A section's heading: a rule, its title and another rule, after a blank line.
    static func heading(_ title: String) -> [String] {
        ["", rule("="), title, rule("-")]
    }

    /// The activity trail's section, or nothing when there's none.
    static func activitySection(_ activity: [ActivityEntry], timeZone: TimeZone) -> [String] {
        guard !activity.isEmpty else { return [] }
        let format = Format(timeZone: timeZone)
        return heading("Activity trail (\(activity.count))") + activity.map { entry in
            "\(format.time(entry.at, seconds: true))  \(entry.title)" + (entry.detail.map { " — " + $0 } ?? "")
        }
    }

    /// The debug log's section, or nothing when there's none.
    static func debugLogSection(_ log: [String]) -> [String] {
        guard !log.isEmpty else { return [] }
        return heading("Debug log (newest \(log.count))") + log
    }

    /// What was asked for, with its AI turns, as it's printed, before any masking.
    struct Said: Equatable {
        var lines: [String] = []
        /// Transcript lines, as `Document` counts them.
        var lineCount = 0
        /// The AI turns printed, and how many of them failed.
        var turnIDs: [UUID] = []
        var failedTurnCount = 0

        var turnCount: Int { turnIDs.count }
    }

    /// The AI turns a day's report may hold. With conversations outside jobs left out, a day with no
    /// jobs has none: every turn was outside one, and a turn can hold what it searched for. When
    /// there are jobs, `said` prints only the turns that belong to them.
    static func dayTurns(_ traces: [TurnTrace], hasJobs: Bool, otherConversations: Bool) -> [TurnTrace] {
        hasJobs || otherConversations ? traces : []
    }

    /// The jobs, conversations and AI turns a file prints between its opening and its details about
    /// the phone. `document` and `ReportFileBuilder` both print exactly this (Plan NO).
    static func said(scope: Scope, jobs: [Job], conversations: [Conversation], details: Details?,
                     exportedAt: Date, timeZone: TimeZone, answeredBy: String?) -> Said {
        let format = Format(timeZone: timeZone)
        let troubleshooting = details != nil
        let technicalOnly = details?.technicalOnly == true
        let aboutOneReply = scope.isReply
        // A reported reply is a conversation of one turn, and reads like one below.
        let aboutOneConversation = scope.isOneConversation
        var out: [String] = []

        // Which traces belong where. A trace is claimed by the first thing it matches, so no turn
        // is printed twice.
        var unclaimed = details?.traces ?? []
        func claim(_ matches: (TurnTrace) -> Bool) -> [TurnTrace] {
            let mine = unclaimed.filter(matches)
            unclaimed.removeAll(where: matches)
            return mine
        }

        if jobs.isEmpty && conversations.isEmpty && !technicalOnly {
            out += ["", aboutOneReply ? "This reply is not on the phone any more."
                        : aboutOneConversation ? "Nothing from this conversation is on the phone." : "No jobs."]
        }

        var turnIDs: [UUID] = []
        var failedTurns = 0

        // A job's turns by its own session id first, for every job, before any is matched by its
        // thread (Plan KR P6): two jobs in one conversation had the first claim the second one's
        // turns, and the second read "No AI turn records". By thread, then, a turn recorded for no
        // other job — and, for a shared thread, only inside the job's own window.
        var turnsBySession: [String: [TurnTrace]] = [:]
        for job in jobs {
            turnsBySession[job.sessionId] = claim { $0.fieldSessionId == job.sessionId }
        }
        let jobsByThread = Dictionary(grouping: jobs.compactMap(\.threadId), by: { $0 }).mapValues(\.count)

        for job in jobs {
            out += ["", rule("="), jobHeading(job, format: format), vaultLine(job),
                    jobTimes(job, format: format), rule("-")]
            switch job.source {
            case .conversation: break
            case .jobLogOnly: out += [jobLogOnlyNote, ""]
            case .nothing: out.append(nothingNote)
            }

            let shared = job.sharesThread || (job.threadId.map { jobsByThread[$0, default: 0] > 1 } ?? false)
            let window = job.window
            let byThread = claim { trace in
                guard trace.threadId != nil, trace.threadId == job.threadId else { return false }
                guard shared else { return true }
                return trace.fieldSessionId == nil && trace.at >= window.start && trace.at < window.end
            }
            let traces = ((turnsBySession[job.sessionId] ?? []) + byThread).sorted { $0.at < $1.at }
            turnIDs += traces.map(\.id)
            failedTurns += traces.filter { $0.outcome == .failed }.count
            let events = (details?.jobEvents[job.sessionId] ?? []).filter {
                $0.kind != .userMessage && $0.kind != .assistantMessage
            }
            out += timeline(lines: job.lines, traces: traces, events: events,
                            reference: job.startedAt, format: format)
            if troubleshooting && traces.isEmpty && !job.lines.isEmpty {
                out += ["", untracedNote]
            }
        }

        for conversation in conversations {
            out += ["", rule("="), aboutOneReply ? reportedReplyTitle
                        : conversationHeading(conversation, alone: aboutOneConversation)]
            if aboutOneReply { out.append("Answered by: " + (answeredBy ?? "not recorded on this phone")) }
            out.append(rule("-"))
            let traces = claim { $0.threadId == conversation.threadId }
            turnIDs += traces.map(\.id)
            failedTurns += traces.filter { $0.outcome == .failed }.count
            if aboutOneConversation {
                if conversation.jobNumber != nil { out += [jobConversationNote, ""] }
                if conversation.lines.isEmpty { out += [unsavedConversationNote, ""] }
            }
            let reference = conversation.lines.first?.timestamp ?? traces.first?.at ?? exportedAt
            out += timeline(lines: conversation.lines, traces: traces, events: [],
                            reference: reference, format: format)
            if aboutOneConversation && troubleshooting && traces.isEmpty && !conversation.lines.isEmpty {
                out += ["", untracedNote]
            }
        }

        // Turns nothing above claimed: a conversation that was not saved, or one outside a job
        // when only jobs were asked for. Only on a day that asked for everything, so a job's
        // report never carries turns from outside it.
        if case .day = scope, !conversations.isEmpty || jobs.isEmpty, !unclaimed.isEmpty {
            out += heading("Other AI turns (no saved conversation)")
            turnIDs += unclaimed.map(\.id)
            failedTurns += unclaimed.filter { $0.outcome == .failed }.count
            let reference = unclaimed.first?.at ?? exportedAt
            out += timeline(lines: [], traces: unclaimed, events: [], reference: reference,
                            format: format)
        }

        let lineCount = jobs.reduce(0) { $0 + $1.lines.count }
            + conversations.reduce(0) { $0 + $1.lines.count }
        return Said(lines: out, lineCount: lineCount, turnIDs: turnIDs, failedTurnCount: failedTurns)
    }

    // MARK: - Rendering

    private static func rule(_ character: Character) -> String {
        String(repeating: character, count: 60)
    }

    /// "Outside a job: …" on a day, where the heading sets the conversation apart from the jobs
    /// around it. A conversation reported alone says whose it is instead.
    private static func conversationHeading(_ conversation: Conversation, alone: Bool) -> String {
        guard alone else { return "Outside a job: \(conversation.title)" }
        if let job = conversation.jobNumber { return "Conversation on \(job): \(conversation.title)" }
        return "Conversation: \(conversation.title)"
    }

    /// "Job 1027 — Boiler swap · <unit> · Resolved": the number and the name by the thread
    /// title's rule (Plan KR P6), so the report and the Chat tab call the job the same thing.
    private static func jobHeading(_ job: Job, format: Format) -> String {
        var heading = [job.jobNumber]
        if let name = job.name {
            let reference = job.jobNumber.hasPrefix("Job ") ? String(job.jobNumber.dropFirst(4)) : ""
            heading = [reference.isEmpty ? job.jobNumber + JobThreadTitle.separator + name
                       : JobThreadTitle.named(reference: reference, name: name) ?? job.jobNumber]
        }
        if let equipment = job.equipment { heading.append(equipment) }
        heading.append(job.outcome)
        return heading.joined(separator: " · ")
    }

    /// The vault the job ran on, and whether it was sealed. A reader of the trace needs to know a
    /// `web_search` here was never possible — and, with it off, that it was (Plan KR P6: the line
    /// said only "on", so a report without it could not be told from one that left it out).
    static func vaultLine(_ job: Job) -> String {
        "Vault: \(job.vaultName) · Vault-only: " + (job.vaultOnly ? "on" : "off")
    }

    private static func jobTimes(_ job: Job, format: Format) -> String {
        var times = "Started \(format.dateTime(job.startedAt))"
        if let ended = job.endedAt {
            times += " · Ended \(format.sameDayTime(ended, as: job.startedAt))"
        } else {
            times += " · Still open"
        }
        return times
    }

    /// Transcript lines, AI turns and job-log events in one time order. Each turn sits under the
    /// technician line it answered (`placement(of:askedAt:)`); at equal times a line comes before
    /// the turn that answered it, and the turn before any event it caused. Every entry keeps its
    /// own time stamp.
    private static func timeline(lines: [Line], traces: [TurnTrace], events: [SessionLogger.Event],
                                 reference: Date, format: Format) -> [String] {
        typealias Entry = (at: Date, rank: Int, stamp: Date, render: (String) -> [String])
        var entries: [Entry] = []
        for line in lines {
            entries.append((line.timestamp, 0, line.timestamp, { stamp in render(line, stamp: stamp) }))
        }
        let askedAt = lines.filter { $0.speaker == .technician }.map(\.timestamp).sorted()
        for trace in traces {
            entries.append((placement(of: trace, askedAt: askedAt), 1, trace.at,
                            { stamp in render(trace, stamp: stamp) }))
        }
        for event in events {
            entries.append((event.timestamp, 2, event.timestamp, { stamp in render(event, stamp: stamp) }))
        }
        // Stable on full ties, so two turns placed under one line keep their own order.
        let ordered = entries.enumerated().sorted { a, b in
            if a.element.at != b.element.at { return a.element.at < b.element.at }
            if a.element.rank != b.element.rank { return a.element.rank < b.element.rank }
            if a.element.stamp != b.element.stamp { return a.element.stamp < b.element.stamp }
            return a.offset < b.offset
        }
        return ordered.flatMap { $0.element.render(format.sameDayTime($0.element.stamp, as: reference)) }
    }

    /// How far after a turn's own time its question can have been saved, when that time is not the
    /// hand-off to the model: the end of speech, which comes before the recogniser's final text and
    /// the app saving it.
    static let questionLead: TimeInterval = 10

    /// Where a turn's block goes in the timeline: under the technician line it answered.
    ///
    /// Sorting by the turn's own time is not enough. That time is the hand-off to the model when
    /// there was one, but otherwise the end of speech — before the question is saved — so a turn
    /// the app handled itself, or one that failed before the hand-off, printed above its own line
    /// (and "sent: the words above" then pointed at the wrong words). A photo taken from a button
    /// saves its line only once the answer is in, after the hand-off. So the question is the latest
    /// technician line no later than the turn could have saved it: the end of the reply for a
    /// handed-off turn, `questionLead` after its time for any other. A question later than the
    /// turn's own time moves the turn down to sit just under it; an earlier one changes nothing.
    static func placement(of trace: TurnTrace, askedAt: [Date]) -> Date {
        let handedOff = trace.atHandOff
            ?? (trace.backend != nil || !trace.promptBlocks.isEmpty
                || trace.timeToFirstToken != nil || trace.backendSeconds != nil)
        let reach = handedOff ? (trace.backendSeconds ?? 0) + 1 : questionLead
        let latest = trace.at.addingTimeInterval(reach)
        guard let asked = askedAt.last(where: { $0 <= latest }), asked > trace.at else { return trace.at }
        return asked
    }

    private static func render(_ line: Line, stamp: String) -> [String] {
        let photo = line.imageAttached ? "[with photo] " : ""
        let indent = String(repeating: " ", count: stamp.count + 2)
        let textLines = line.text.components(separatedBy: .newlines)
        var out = ["\(stamp)  \(line.speaker.rawValue): " + photo + (textLines.first ?? "")]
        for continuation in textLines.dropFirst() {
            out.append(continuation.isEmpty ? "" : indent + continuation)
        }
        return out
    }

    /// One AI turn, as a short block under the line it answered.
    static func render(_ trace: TurnTrace, stamp: String) -> [String] {
        let indent = String(repeating: " ", count: stamp.count + 4)
        // A turn with no model and no prompt never reached the AI: a voice command the app
        // handled itself. Said so, rather than reading as an AI answer with its details missing.
        let reachedAI = trace.backend != nil || !trace.promptBlocks.isEmpty
        let word: String
        switch trace.outcome {
        case .answered: word = reachedAI ? "answered" : "handled by the app (no AI request)"
        case .interrupted: word = "interrupted by the wearer"
        case .cancelled: word = "cancelled before it answered"
        case .failed: word = "FAILED"
        }
        var out = ["\(stamp)  · \(reachedAI ? "AI turn" : "Turn") \(word)"
                   + (trace.failure.map { " — \($0)" } ?? "")
                   + (trace.outcome == .failed ? failureDetail(trace) : "")]

        var who = [[trace.backend, trace.model].compactMap { $0 }.joined(separator: " / ")]
        if let transcriber = trace.transcriber { who.append("transcribed by \(transcriber)") }
        if let mic = trace.micRoute { who.append("mic: \(mic)") }
        if let voice = trace.speechEngine { who.append("voice: \(voice)") }
        let whoLine = who.filter { !$0.isEmpty }.joined(separator: " · ")
        if !whoLine.isEmpty { out.append(indent + "model: " + whoLine) }
        // The attempts the cascade gave up on first: the wait the wearer sat through before the
        // model above answered (support report, build 728).
        for attempt in trace.earlierAttempts ?? [] {
            let who = [attempt.backend, attempt.model].compactMap { $0 }.joined(separator: " / ")
            var line = indent + "tried first: " + (who.isEmpty ? "another model" : who)
            line += attempt.seconds.map { " — gave up after \(seconds($0))" } ?? " — gave up"
            if let error = attempt.error { line += " (\(error))" }
            line += ", moved on: \(attempt.failure)"
            out.append(line)
        }

        if !trace.promptBlocks.isEmpty || trace.imageSent {
            // A photo from a button or quick action went with the app's own prompt; there are no
            // words of the wearer's above it to point at.
            var sent = trace.appPrompt == true
                ? (trace.imageSent ? "sent: the app's photo prompt" : "sent: the app's prompt")
                : "sent: the words above"
            if !trace.promptBlocks.isEmpty {
                let parts = trace.promptBlocks.map { "\($0.name) \($0.characters)" }.joined(separator: ", ")
                sent += " + instructions of \(trace.promptCharacters) characters (\(parts))"
            }
            if trace.imageSent { sent += " + a photo" }
            out.append(indent + sent)
        }
        if !trace.manualPassages.isEmpty {
            out.append(indent + "manual pages: " + trace.manualPassages.joined(separator: "; "))
        } else if trace.manualRefused {
            out.append(indent + "manual pages: none — the manual search found nothing it would stand behind")
        }
        if !trace.toolCalls.isEmpty {
            out.append(indent + "tools: " + trace.toolCalls.map { "\($0.name) (\($0.outcome))" }
                .joined(separator: ", "))
            for (index, call) in trace.toolCalls.enumerated() {
                if let detail = call.detail {
                    out += render(detail, of: call, number: index + 1, indent: indent)
                }
                guard let search = call.search else { continue }
                out.append(indent + "web search (tool call \(index + 1), \(call.outcome)):")
                out.append(indent + "  query" + (search.queryTruncated ? " [truncated]" : "") + ":")
                out += search.query.components(separatedBy: .newlines).map { indent + "    " + $0 }
                out.append(indent + "  returned text" + (search.resultTruncated ? " [truncated]" : "") + ":")
                out += search.result.components(separatedBy: .newlines).map { indent + "    " + $0 }
            }
        }
        var timing: [String] = []
        if let first = trace.timeToFirstToken { timing.append("first output after \(seconds(first))") }
        if let backend = trace.backendSeconds { timing.append("reply complete after \(seconds(backend))") }
        if let tools = trace.toolSeconds { timing.append("tools took \(seconds(tools))") }
        if let heard = trace.perceivedLatency { timing.append("heard \(seconds(heard)) after speech ended") }
        if !timing.isEmpty { out.append(indent + "timing: " + timing.joined(separator: ", ")) }
        return out
    }

    /// A Field Assist tool call's arguments and what it answered (Plan NI). A lookup that found
    /// something in a book says how much of the book's text was left out, or, when the tool could
    /// not say what it returned, gives the size alone.
    ///
    /// The labels are chosen with the masking pass in mind, like `failureDetail`'s: none of the
    /// argument names is one the pass blanks after.
    private static func render(_ detail: TurnTimeline.ToolEvidence, of call: TurnTimeline.ToolNote,
                               number: Int, indent: String) -> [String] {
        var out = [indent + "\(call.name) (tool call \(number), \(call.outcome)):"]
        let arguments = detail.arguments.map { "\($0.name): \($0.value)" + ($0.truncated ? " [truncated]" : "") }
        out.append(indent + "  arguments: " + (arguments.isEmpty ? "none" : arguments.joined(separator: " · ")))
        if let size = detail.notShownCharacters {
            out.append(indent + "  returned text: not shown (\(size) characters, which may hold a book's own text)")
            return out
        }
        let leftOut = detail.bookTextLeftOut.map {
            ", with the book's own text left out (\($0) characters of table cells, notes and passages)"
        } ?? ""
        out.append(indent + "  returned text" + leftOut + (detail.returnedTruncated ? " [truncated]" : "") + ":")
        out += detail.returned.components(separatedBy: .newlines).map { indent + "    " + $0 }
        return out
    }

    /// What a failed turn's line says after the error category (Plan IE P0): why the provider
    /// refused, which kind of credential was sent, how many tool definitions went with it, and
    /// the provider's id for the request. Each part appears only when the turn recorded it.
    ///
    /// The labels are chosen with the masking pass in mind. It blanks whatever follows
    /// `credential:` or `key:`, so the credential kind is labelled `auth`.
    private static func failureDetail(_ trace: TurnTrace) -> String {
        var parts: [String] = []
        if let reason = trace.rejectionReason { parts.append("reason: \(reason)") }
        // Plan KL P1: the allowance the request was over, and the provider's count of it.
        if let limit = trace.allowanceLimit { parts.append("allowance: \(limit) tokens a minute") }
        if let requested = trace.allowanceRequested { parts.append("requested: \(requested) tokens") }
        if let credential = trace.credential {
            let label = AnthropicAuth.CredentialKind(rawValue: credential)?.reportLabel ?? credential
            parts.append("auth: \(label)")
        }
        if let sent = trace.toolsSent {
            parts.append("tools sent: \(sent)" + (trace.toolsFromMCP.map { " (\($0) from MCP servers)" } ?? ""))
        }
        if let request = trace.requestId { parts.append("request: \(request)") }
        return parts.map { " · " + $0 }.joined()
    }

    private static func render(_ event: SessionLogger.Event, stamp: String) -> [String] {
        let name = event.kind.rawValue.replacingOccurrences(of: "_", with: " ")
        var line = "\(stamp)  [job] \(name)"
        if let text = event.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let first = text.components(separatedBy: .newlines).first ?? text
            line += " — " + (first.count > 200 ? String(first.prefix(200)) + "…" : first)
        }
        if event.kind == .figurePresented, let place = presentedPlace(event.payload?["presented"]?.value as? String) {
            line += " · " + place
            line += presentedWhy(reason: event.payload?["reason"]?.value as? String,
                                 turnKind: event.payload?["turn_kind"]?.value as? String)
        }
        return [line]
    }

    /// Why the figure policy put that page where it did, and what it took the turn for (build 799:
    /// a reading in volts opened a vent-length table, and the line could not say why). Both are the
    /// app's own case names, already in the event; anything not shaped like one is left out.
    static func presentedWhy(reason: String?, turnKind: String?) -> String {
        let kept = [("why", reason), ("turn", turnKind)].compactMap { label, value -> String? in
            guard let value, PrivacyToken(value).description == value else { return nil }
            return "\(label): \(value)"
        }
        return kept.isEmpty ? "" : " (" + kept.joined(separator: "; ") + ")"
    }

    /// Where a "figure presented" page went (Plan KR P6), from the event's `presented`: the line
    /// named the page and never said whether anyone saw it.
    static func presentedPlace(_ presented: String?) -> String? {
        switch presented {
        case "phone": return "on the phone"
        case "model_only": return "to the model only"
        case "none": return "nowhere"
        default: return nil
        }
    }

    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f s", value)
    }

    /// Fixed, unambiguous formats: a file read by someone in another country should not have to
    /// guess whether 03/04 is March or April.
    struct Format {
        let timeZone: TimeZone
        private var calendar: Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            return calendar
        }

        private func formatter(_ pattern: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = timeZone
            formatter.dateFormat = pattern
            return formatter
        }

        func date(_ value: Date) -> String { formatter("yyyy-MM-dd").string(from: value) }
        func dateTime(_ value: Date) -> String { formatter("yyyy-MM-dd HH:mm").string(from: value) }
        /// The same minute with no colon, which a file name cannot carry everywhere.
        func fileDateTime(_ value: Date) -> String { formatter("yyyy-MM-dd HHmm").string(from: value) }
        func time(_ value: Date, seconds: Bool) -> String {
            formatter(seconds ? "HH:mm:ss" : "HH:mm").string(from: value)
        }
        func offset(_ value: Date) -> String { formatter("'UTC'xxx").string(from: value) }

        /// Time only when `value` falls on the same day as `reference`; date and time otherwise, so
        /// a line after midnight, or a debrief the next morning, is not read as the same day.
        func sameDayTime(_ value: Date, as reference: Date) -> String {
            calendar.isDate(value, inSameDayAs: reference)
                ? formatter("HH:mm").string(from: value)
                : dateTime(value)
        }
    }
}

/// Assembles a transcript or a support report from the live stores, and writes it where the share
/// sheet can take it.
///
/// The one place the pure builder meets `FieldSessionService`, `ConversationStore`,
/// `TurnTraceStore` and the disk.
@MainActor
enum JobTranscriptExporter {

    struct Options: Equatable {
        /// Add the troubleshooting layer, and mask keys and tokens.
        var troubleshooting = false
        /// On a day, also include conversations held outside any job.
        var otherConversations = false
        /// Technical details and nothing else (`CrashReportRoute`). Implies the troubleshooting
        /// layer.
        var technicalOnly = false
    }

    /// What only the app can supply: the phone and glasses, the app's event log, the debug log and
    /// the configured secrets to mask.
    struct Environment {
        var from: String?
        var activity: [ActivityEntry] = []
        var phone: [String] = []
        var app: String?
        var appEvents: [JobTranscriptExport.AppEvent] = []
        var debugLog: [String] = []
        var secrets: [String] = []
        /// Every crash note on the phone, the earlier runs, and their last screens (Plan MB). The
        /// export keeps the notes dated inside its window.
        var crashNotes: [CrashNote] = []
        var crashRuns: [CrashRunMatcher.Run] = []
        var lastScreens: [LastScreens] = []
    }

    enum Failure: Error, Equatable {
        /// Conversations are encrypted and locked. Exporting now would print "no longer on the
        /// phone" for every job, which is untrue, so the caller unlocks first or says why not.
        case conversationsLocked
        case nothingToExport
        case writeFailed

        var message: String {
            switch self {
            case .conversationsLocked:
                return String(localized: "Conversations are locked. Unlock them with Face ID to export what was said.")
            case .nothingToExport:
                return String(localized: "There's nothing on this phone for that.")
            case .writeFailed:
                return String(localized: "The file could not be written on this phone. Try again.")
            }
        }
    }

    /// What one scope's file is made from, read from the stores: its jobs, conversations, AI turns
    /// and the troubleshooting layer, all limited to its period. Never technical details only,
    /// which read no store.
    struct Gathered {
        var scope: JobTranscriptExport.Scope
        var options: Options
        /// The half-open period the scope covers.
        var window: (start: Date, end: Date)
        var jobs: [JobTranscriptExport.Job] = []
        var conversations: [JobTranscriptExport.Conversation] = []
        var details: JobTranscriptExport.Details?
        var from: String?
        var answeredBy: String?
    }

    static func document(_ scope: JobTranscriptExport.Scope,
                         options: Options = Options(),
                         sessions: FieldSessionService,
                         store: ConversationStore,
                         traces: TurnTraceStore? = nil,
                         environment: Environment = Environment(),
                         now: Date = Date(),
                         calendar: Calendar = .current) -> Result<JobTranscriptExport.Document, Failure> {
        if options.technicalOnly {
            return .success(technicalDocument(scope, environment: environment, now: now, calendar: calendar))
        }
        return gather(scope, options: options, sessions: sessions, store: store, traces: traces,
                      environment: environment, now: now, calendar: calendar)
            .map { gathered in
                JobTranscriptExport.document(
                    scope: gathered.scope, jobs: gathered.jobs, exportedAt: now, timeZone: calendar.timeZone,
                    conversations: gathered.conversations, details: gathered.details,
                    secrets: environment.secrets, from: gathered.from, answeredBy: gathered.answeredBy)
            }
    }

    /// Reads everything `scope` covers. Today's reports and `ReportFileBuilder` both start here, so
    /// they can't choose different jobs, conversations, turns or periods (Plan NO).
    static func gather(_ scope: JobTranscriptExport.Scope,
                       options: Options,
                       sessions: FieldSessionService,
                       store: ConversationStore,
                       traces: TurnTraceStore? = nil,
                       environment: Environment,
                       now: Date,
                       calendar: Calendar) -> Result<Gathered, Failure> {
        let traces = traces ?? .shared
        guard !store.isLocked else { return .failure(.conversationsLocked) }
        let chosen = JobTranscriptExport.sessions(for: scope, in: sessions.history, calendar: calendar)
        let jobs = chosen.map { session in
            JobTranscriptExport.job(
                session: session,
                vaultName: VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId,
                thread: session.conversationThreadId.flatMap { id in
                    store.threads.first { $0.id == id }
                },
                events: SessionLogger.readEvents(at: sessions.sessionDirectory(sessionId: session.id)),
                sharesThread: JobTranscriptExport.sharesThread(session, among: sessions.history))
        }

        // The period the scope covers: the day, or the job or conversation from start to finish
        // with a margin for the events either side of it.
        let margin = JobTranscriptExport.windowMargin
        let window: (start: Date, end: Date)
        var conversations: [JobTranscriptExport.Conversation] = []
        var conversationTraces: [TurnTrace] = []
        var answeredBy: String?
        switch scope {
        case .day(let day):
            window = JobTranscriptExport.window(of: day, calendar: calendar)
        case .job:
            let start = (chosen.first?.startedAt ?? now).addingTimeInterval(-margin)
            let end = (chosen.first?.endedAt ?? now).addingTimeInterval(margin)
            window = (start, max(end, start))
        case .conversation(let threadId):
            // Without the troubleshooting layer a thread's turns are not printed, so they cannot
            // be what makes an unsaved conversation worth exporting.
            let selection = JobTranscriptExport.selection(
                threadId: threadId, threads: store.threads, sessions: sessions.history,
                traces: options.troubleshooting ? traces.all : [], now: now)
            window = selection.window
            conversations = selection.conversation.map { [$0] } ?? []
            conversationTraces = selection.traces
        case .reply(let threadId, let messageId):
            // The turn's records are read whatever the layer: they are where the model and the
            // provider are known from. They are printed only with the troubleshooting layer.
            let selection = JobTranscriptExport.replySelection(
                threadId: threadId, messageId: messageId, threads: store.threads,
                traces: traces.all, now: now)
            // A reply that is not on the phone any more has nothing to report: its records alone
            // say nothing about what it said.
            guard let conversation = selection.conversation else { return .failure(.nothingToExport) }
            window = selection.window
            conversations = [conversation]
            conversationTraces = options.troubleshooting ? selection.traces : []
            answeredBy = selection.answeredBy
        }

        if case .day = scope, options.otherConversations {
            let jobThreads = Set(sessions.history.compactMap(\.conversationThreadId))
            conversations = store.threads
                .filter { !jobThreads.contains($0.id) }
                .compactMap { thread in
                    let lines = JobTranscriptExport.lines(of: thread.messages, within: window)
                    guard !lines.isEmpty else { return nil }
                    return .init(threadId: thread.id, title: thread.title, lines: lines)
                }
                .sorted { ($0.lines.first?.timestamp ?? now) < ($1.lines.first?.timestamp ?? now) }
        }

        var details: JobTranscriptExport.Details?
        if options.troubleshooting {
            let jobIds = Set(chosen.map(\.id))
            let jobThreadIds = Set(chosen.compactMap(\.conversationThreadId))
            let scoped: [TurnTrace]
            switch scope {
            case .day:
                scoped = JobTranscriptExport.dayTurns(
                    traces.traces(from: window.start, to: window.end),
                    hasJobs: !chosen.isEmpty, otherConversations: options.otherConversations)
            case .job:
                // A job's turns by what they belong to, whenever they happened — a debrief the
                // next morning is still this job's.
                scoped = traces.all.filter { trace in
                    trace.fieldSessionId.map { jobIds.contains($0) } == true
                        || trace.threadId.map { jobThreadIds.contains($0) } == true
                }
            case .conversation, .reply:
                scoped = conversationTraces
            }
            let debugLog: [String]
            switch scope {
            case .conversation, .reply: debugLog = []
            case .job, .day: debugLog = environment.debugLog
            }
            var events: [String: [SessionLogger.Event]] = [:]
            for session in chosen {
                events[session.id] = SessionLogger.readEvents(
                    at: sessions.sessionDirectory(sessionId: session.id))
            }
            details = .init(
                traces: scoped,
                jobEvents: events,
                from: environment.from,
                activity: { if case .day = scope {
                    return environment.activity.filter { $0.at >= window.start && $0.at < window.end }
                }; return [] }(),
                phone: environment.phone,
                app: environment.app,
                appEvents: environment.appEvents.filter { $0.at >= window.start && $0.at < window.end },
                debugLog: debugLog,
                crashNotes: environment.crashNotes.filter { $0.at >= window.start && $0.at < window.end },
                crashRuns: environment.crashRuns,
                lastScreens: environment.lastScreens)
        }

        if jobs.isEmpty && conversations.isEmpty && (details?.traces.isEmpty ?? true) {
            if case .day = scope, options.troubleshooting {
                // A report on a day with nothing said can still carry the phone and the app's
                // events — which is exactly the report for "it wouldn't even start".
            } else {
                return .failure(.nothingToExport)
            }
        }

        return .success(Gathered(scope: scope, options: options, window: window, jobs: jobs,
                                 conversations: conversations, details: details,
                                 from: environment.from, answeredBy: answeredBy))
    }

    /// The crash report with technical details only, for the day of the crash. No store is read —
    /// no job, conversation or turn can reach it — and the environment it is given has already left
    /// the names out (`SupportPhoneLine.technical`).
    static func technicalDocument(_ scope: JobTranscriptExport.Scope, environment: Environment,
                                  now: Date, calendar: Calendar) -> JobTranscriptExport.Document {
        let day: Date
        if case .day(let chosen) = scope { day = chosen } else { day = now }
        let window = JobTranscriptExport.window(of: day, calendar: calendar)
        let details = JobTranscriptExport.Details(
            phone: environment.phone,
            app: environment.app,
            appEvents: environment.appEvents.filter { $0.at >= window.start && $0.at < window.end },
            crashNotes: environment.crashNotes.filter { $0.at >= window.start && $0.at < window.end },
            crashRuns: environment.crashRuns,
            lastScreens: environment.lastScreens,
            technicalOnly: true)
        return JobTranscriptExport.document(scope: .day(day), jobs: [], exportedAt: now,
                                            timeZone: calendar.timeZone, details: details,
                                            secrets: environment.secrets)
    }

    /// Write the document to a protected, short-lived file. The lease is released when the share
    /// finishes, however it finishes, by the caller's share completion.
    static func lease(for document: JobTranscriptExport.Document,
                      coordinator: StagedExportCoordinator? = nil) throws -> StagedExportLease {
        let coordinator = coordinator ?? .fieldSession
        let lease = try coordinator.makeLease(data: Data(document.body.utf8), fileExtension: "txt",
                                              displayName: document.displayName,
                                              fallbackName: "job-transcript.txt")
        PrivacyLog.transfer(.fieldSessionExport, .exported, count: document.lineCount,
                            total: document.jobCount)
        return lease
    }
}
