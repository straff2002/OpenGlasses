import XCTest
@testable import OpenGlasses

/// A job's, a day's or one conversation's transcript as a text file (support ask, 2026-09-26).
///
/// Headless and fixture-driven: `JobTranscriptExport` reads no store, clock or locale, so every
/// rule — which jobs a day holds, what happens when a job's conversation has gone, how a line after
/// midnight is stamped — is stated here with fixed dates in UTC.
final class JobTranscriptExportTests: XCTestCase {

    private typealias F = ReportFixtures

    private static let utc = TimeZone(identifier: "UTC")!

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    private static func date(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day,
                                           hour: hour, minute: minute))!
    }

    private static func session(_ id: String, reference: String? = "1005",
                                startedAt: Date, endedAt: Date? = nil,
                                outcome: FieldSession.Outcome = .resolved) -> FieldSession {
        var session = FieldSession(id: id, vaultId: "refrigeration", assetId: nil, mode: .aiOnly,
                                   startedAt: startedAt, outcome: outcome, escalations: [],
                                   billableSeconds: 0)
        session.endedAt = endedAt
        session.jobReference = reference
        return session
    }

    /// `ConversationMessage` stamps itself with the current time, so a fixture decodes one instead.
    private static func message(_ role: String, _ content: String, at date: Date,
                                image: Bool = false) -> ConversationMessage {
        let json: [String: Any] = ["id": UUID().uuidString, "role": role, "content": content,
                                   "imageAttached": image,
                                   "timestamp": date.timeIntervalSinceReferenceDate]
        let data = try! JSONSerialization.data(withJSONObject: json)
        return try! JSONDecoder().decode(ConversationMessage.self, from: data)
    }

    private static func thread(_ messages: [ConversationMessage]) -> ConversationThread {
        var thread = ConversationThread(mode: "fieldAssist")
        thread.messages = messages
        return thread
    }

    private static func said(_ text: String, at date: Date) -> SessionLogger.Event {
        SessionLogger.Event(timestamp: date, kind: .userMessage, text: text, payload: nil)
    }

    // MARK: - One job's lines

    func testTheConversationGivesBothSidesInTimeOrderWithoutSystemMessages() {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let thread = Self.thread([
            Self.message("assistant", "Check the flame sensor.", at: Self.date(26, 9, 14)),
            Self.message("system", "You are a field assistant.", at: Self.date(26, 9, 12)),
            Self.message("user", "It keeps short cycling.", at: Self.date(26, 9, 13)),
            Self.message("user", "   ", at: Self.date(26, 9, 15)),
        ])
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: thread, events: [Self.said("ignored", at: Self.date(26, 9, 13))])

        XCTAssertEqual(job.source, .conversation)
        XCTAssertEqual(job.lines.map(\.speaker), [.technician, .assistant])
        XCTAssertEqual(job.lines.map(\.text), ["It keeps short cycling.", "Check the flame sensor."])
        XCTAssertEqual(job.jobNumber, "Job 1005")
    }

    func testWithTheThreadGoneTheJobLogGivesTheTechniciansWordsAndSaysSo() {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let events = [
            Self.said("It keeps short cycling.", at: Self.date(26, 9, 13)),
            SessionLogger.Event(timestamp: Self.date(26, 9, 14), kind: .taskStarted,
                                text: "Not something anyone said", payload: nil),
        ]
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: nil, events: events)

        XCTAssertEqual(job.source, .jobLogOnly)
        XCTAssertEqual(job.lines.map(\.text), ["It keeps short cycling."])
        XCTAssertEqual(job.lines.map(\.speaker), [.technician])

        let body = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                exportedAt: Self.date(26, 14, 0),
                                                timeZone: Self.utc).body
        XCTAssertTrue(body.contains(JobTranscriptExport.jobLogOnlyNote))
    }

    func testAnEmptyThreadFallsBackToTheJobLogRatherThanPrintingNothing() {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: Self.thread([]),
                                          events: [Self.said("Hello", at: Self.date(26, 9, 13))])
        XCTAssertEqual(job.source, .jobLogOnly)
    }

    func testAJobWithNothingSaidSaysSo() {
        let session = Self.session("s1", reference: nil, startedAt: Self.date(26, 9, 12))
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: nil, events: [])
        XCTAssertEqual(job.source, .nothing)
        XCTAssertEqual(job.jobNumber, JobTabModel.noJobNumber)

        let body = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                exportedAt: Self.date(26, 14, 0),
                                                timeZone: Self.utc).body
        XCTAssertTrue(body.contains(JobTranscriptExport.nothingNote))
    }

    // MARK: - Choosing the jobs

    func testADayHoldsTheJobsStartedOnItOldestFirstCancelledIncluded() {
        let sessions = [
            Self.session("late", startedAt: Self.date(26, 22, 30), endedAt: Self.date(27, 1, 0)),
            Self.session("early", startedAt: Self.date(26, 8, 0), outcome: .cancelled),
            Self.session("yesterday", startedAt: Self.date(25, 15, 0)),
            Self.session("tomorrow", startedAt: Self.date(27, 0, 30)),
        ]
        let chosen = JobTranscriptExport.sessions(for: .day(Self.date(26, 12, 0)), in: sessions,
                                                  calendar: Self.calendar)
        XCTAssertEqual(chosen.map(\.id), ["early", "late"])
    }

    func testAJobScopeHoldsOnlyThatJob() {
        let sessions = [Self.session("a", startedAt: Self.date(26, 8, 0)),
                        Self.session("b", startedAt: Self.date(26, 9, 0))]
        let chosen = JobTranscriptExport.sessions(for: .job(sessionId: "b"), in: sessions,
                                                  calendar: Self.calendar)
        XCTAssertEqual(chosen.map(\.id), ["b"])
    }

    func testDaysAreNewestFirstWithTheirJobCounts() {
        let sessions = [Self.session("a", startedAt: Self.date(24, 8, 0)),
                        Self.session("b", startedAt: Self.date(26, 8, 0)),
                        Self.session("c", startedAt: Self.date(26, 13, 0))]
        let days = JobTranscriptExport.days(in: sessions, calendar: Self.calendar)
        XCTAssertEqual(days.map(\.day), [Self.date(26, 0, 0), Self.date(24, 0, 0)])
        XCTAssertEqual(days.map(\.jobCount), [2, 1])
    }

    // MARK: - The file

    func testTheFileStampsLinesAndIndentsContinuations() {
        var session = Self.session("s1", startedAt: Self.date(26, 9, 12), endedAt: Self.date(26, 10, 40))
        session.jobReference = "1005"
        let thread = Self.thread([
            Self.message("user", "What is this part?", at: Self.date(26, 9, 13), image: true),
            Self.message("assistant", "That is the flame sensor.\nClean it with emery cloth.",
                         at: Self.date(26, 9, 14)),
            Self.message("user", "Follow-up from the debrief.", at: Self.date(27, 8, 5)),
        ])
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: thread, events: [])
        let document = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                    exportedAt: Self.date(26, 14, 3),
                                                    timeZone: Self.utc)
        let lines = document.body.components(separatedBy: "\n")

        XCTAssertEqual(lines.first, "Avenkin — Job 1005 transcript — 2026-09-26")
        XCTAssertTrue(lines.contains("Exported 2026-09-26 14:03 (UTC+00:00)"))
        XCTAssertTrue(document.body.contains(JobTranscriptExport.preamble))
        XCTAssertTrue(lines.contains("Job 1005 · Resolved"))
        XCTAssertTrue(lines.contains("Vault: Refrigeration · Vault-only: off"))
        XCTAssertTrue(lines.contains("Started 2026-09-26 09:12 · Ended 10:40"))
        XCTAssertTrue(lines.contains("09:13  Technician: [with photo] What is this part?"))
        XCTAssertTrue(lines.contains("09:14  Assistant: That is the flame sensor."))
        XCTAssertTrue(lines.contains("       Clean it with emery cloth."))
        // A line on another day than the job started carries its date.
        XCTAssertTrue(lines.contains("2026-09-27 08:05  Technician: Follow-up from the debrief."))

        XCTAssertEqual(document.displayName, "Job 1005 transcript 2026-09-26.txt")
        XCTAssertEqual(document.jobCount, 1)
        XCTAssertEqual(document.lineCount, 3)
    }

    // MARK: - Troubleshooting details (a report, made as the report screen makes it)

    /// A phone with one event.
    private static func technical(eventAt date: Date) -> TechnicalReport {
        var technical = ReportFixtures.quietPhone
        technical.events.current = [DiagnosticRing.Entry(timestamp: date, category: .tools, name: .toolRun,
                                                         line: "[network] request event=failed")]
        return technical
    }

    private static func trace(at date: Date, session: String? = nil, thread: String? = nil,
                              failed: Bool = false) -> TurnTrace {
        var timeline = TurnTimeline(backend: .direct(.anthropic), model: "/var/models/claude.bin")
        timeline.mark(.commit, at: date)
        timeline.mark(.firstToken, at: date.addingTimeInterval(1.2))
        timeline.mark(.generationDone, at: date.addingTimeInterval(3.4))
        timeline.transcriber = .onDevice
        timeline.imageSent = true
        timeline.promptBlocks = [.init(name: "system prompt", characters: 4000),
                                 .init(name: "field assist: vault, job and manual passages", characters: 1500)]
        timeline.manualPassages = ["Lennox SLP99 IOM, page 12"]
        timeline.toolCalls = [.init(name: "lookup_part", outcome: "completed")]
        timeline.fieldSessionId = session
        timeline.threadId = thread
        if failed {
            timeline.abandoned = true
            timeline.failure = SafeErrorSummary(category: .rateLimited, code: 429)
        }
        return TurnTrace(timeline, sealedAt: date.addingTimeInterval(4))
    }

    func testAReportPutsEachAITurnUnderTheLineItAnswered() throws {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let thread = Self.thread([
            Self.message("user", "What's the gas pressure?", at: Self.date(26, 9, 13)),
            Self.message("assistant", "3.5 inches water column.", at: Self.date(26, 9, 14)),
        ])
        let job = JobTranscriptExport.job(session: session, vaultName: "Refrigeration",
                                          thread: thread, events: [])
        let events = [
            Self.said("What's the gas pressure?", at: Self.date(26, 9, 13)),
            SessionLogger.Event(timestamp: Self.date(26, 9, 20), kind: .taskStarted,
                                text: "Replace the flame sensor", payload: nil),
        ]
        let details = JobTranscriptExport.Details(
            traces: [Self.trace(at: Self.date(26, 9, 13), session: "s1"),
                     Self.trace(at: Self.date(26, 9, 30), session: "s1", failed: true)],
            jobEvents: ["s1": events])
        let report = try F.report(.job(sessionId: "s1"), jobs: [job], details: details,
                                  technical: Self.technical(eventAt: Self.date(26, 9, 30)),
                                  at: Self.date(26, 14, 0))
        let body = F.text(report)
        let lines = report.rows

        XCTAssertEqual(report.title, "Report — Job 1005 — 2026-09-26")
        XCTAssertTrue(body.contains(JobTranscriptExport.troubleshootingPreamble))
        XCTAssertEqual(report.turnCount, 2)
        XCTAssertEqual(report.failedTurnCount, 1)

        let asked = lines.firstIndex(of: "09:13  Technician: What's the gas pressure?")!
        let turn = lines.firstIndex(of: "09:13  · AI turn answered")!
        let answered = lines.firstIndex(of: "09:14  Assistant: 3.5 inches water column.")!
        XCTAssertLessThan(asked, turn)
        XCTAssertLessThan(turn, answered)

        // The local model's path is reduced to its file name.
        XCTAssertTrue(body.contains("model: anthropic / claude.bin · transcribed by onDevice"))
        XCTAssertTrue(body.contains("instructions of 5500 characters (system prompt 4000, field assist: vault, job and manual passages 1500) + a photo"))
        XCTAssertTrue(body.contains("manual pages: Lennox SLP99 IOM, page 12"))
        XCTAssertTrue(body.contains("tools: lookup_part (completed)"))
        XCTAssertTrue(body.contains("timing: first output after 1.2 s, reply complete after 3.4 s"))
        XCTAssertTrue(lines.contains("09:30  · AI turn FAILED — rateLimited#429"))

        // The job log is in the timeline; its conversation events are not repeated.
        XCTAssertTrue(lines.contains("09:20  [job] task started — Replace the flame sensor"))
        XCTAssertFalse(body.contains("[job] user message"))

        XCTAssertTrue(lines.contains("Device: iPhone18,1"))
        XCTAssertTrue(lines.contains("09:30:00  [network] request event=failed"))
    }

    func testAReportNamesTheAppCopyInItsHeader() throws {
        let app = "2026.10 (460) · 9f9f57e28 · TestFlight · com.example.app"
        let report = try F.report(.day(Self.date(26, 0, 0)), app: app, at: Self.date(26, 14, 0))
        // Third line: under the title and the export time, above everything said. A bundle id
        // someone chose for their own copy comes later, with the phone's other names.
        XCTAssertEqual(report.rows[2], "App " + F.quietPhone.phone.build.summary)
        XCTAssertTrue(report.rows[2].hasPrefix("App 2026.12 (809) · 9f9f57e28 · TestFlight · "))
        XCTAssertGreaterThan(try XCTUnwrap(report.rows.firstIndex(of: "App \(app)")), 2)
    }

    func testSearchEvidenceAppearsOnlyInReportsWithOutcomeAndSources() throws {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let thread = Self.thread([
            Self.message("user", "When does Sporting play today?", at: Self.date(26, 9, 13)),
        ])
        let job = JobTranscriptExport.job(session: session, vaultName: "Test", thread: thread, events: [])
        var trace = Self.trace(at: Self.date(26, 9, 13), session: "s1")
        trace.toolCalls = [
            .init(name: "web_search", outcome: "completed",
                  search: .init(query: "Sporting 2026-10-25", result: "20:30\nSources: https://example.com/fixture")),
            .init(name: "web_search", outcome: "failed",
                  search: .init(query: "second search", result: "Search unavailable")),
            .init(name: "web_search", outcome: "completed",
                  search: .init(query: "long search", result: "too long", remainingResultCharacters: 3)),
        ]
        let report = F.text(try F.report(.job(sessionId: "s1"), jobs: [job], details: .init(traces: [trace]),
                                         at: Self.date(26, 14, 0)))
        XCTAssertTrue(report.contains("Sporting 2026-10-25"))
        XCTAssertTrue(report.contains("Sources: https://example.com/fixture"))
        XCTAssertTrue(report.contains("web search (tool call 2, failed)"))
        XCTAssertTrue(report.contains("Search unavailable"))
        XCTAssertTrue(report.contains("returned text [truncated]:"))

        let plain = JobTranscriptExport.document(
            scope: .job(sessionId: "s1"), jobs: [job], exportedAt: Self.date(26, 14, 0), timeZone: Self.utc)
        XCTAssertFalse(plain.body.contains("Sporting 2026-10-25"))
        XCTAssertFalse(plain.body.contains("https://example.com/fixture"))
    }

    // MARK: - The seal, in the report (Plan KE)

    func testASealedJobsHeadingSaysSoAndARefusedCallShowsAsRefused() throws {
        var session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        session.vaultOnly = true
        let job = JobTranscriptExport.job(session: session, vaultName: "Acme Fridges", thread: nil, events: [])
        var trace = Self.trace(at: Self.date(26, 9, 13), session: "s1")
        trace.toolCalls = [.init(name: "web_search", outcome: "refused")]
        let body = F.text(try F.report(.job(sessionId: "s1"), jobs: [job], details: .init(traces: [trace]),
                                       at: Self.date(26, 14, 0)))
        XCTAssertTrue(body.components(separatedBy: "\n").contains("Vault: Acme Fridges · Vault-only: on"), body)
        XCTAssertTrue(body.contains("tools: web_search (refused)"), body)
        XCTAssertFalse(body.contains("web search (tool call"), body)
    }

    /// Plan KR P6: the line says "off" too, so a report without the seal is told from one that
    /// left it out.
    func testAJobWithoutTheSealSaysItIsOff() {
        let session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        let job = JobTranscriptExport.job(session: session, vaultName: "Acme Fridges", thread: nil, events: [])
        XCTAssertFalse(job.vaultOnly)
        let body = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                exportedAt: Self.date(26, 14, 0), timeZone: Self.utc).body
        XCTAssertTrue(body.components(separatedBy: "\n").contains("Vault: Acme Fridges · Vault-only: off"), body)
        XCTAssertFalse(body.contains("Vault-only: on"), body)
    }

    func testTheHeadingShowsTheModelAsStated() {
        var session = Self.session("s1", startedAt: Self.date(26, 9, 12))
        session.equipment = EquipmentIdentity(modelToken: "QX100", heading: "QX100", file: "models.md", source: .spoken,
                                              statedModel: "QX100-A2")
        let job = JobTranscriptExport.job(session: session, vaultName: "Acme Fridges", thread: nil, events: [])
        let body = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                exportedAt: Self.date(26, 14, 0), timeZone: Self.utc).body
        XCTAssertTrue(body.components(separatedBy: "\n").contains("Job 1005 · QX100-A2 · Resolved"), body)
    }

    func testAPlainTranscriptCarriesNoTroubleshootingLayer() {
        let job = JobTranscriptExport.job(
            session: Self.session("s1", startedAt: Self.date(26, 9, 12)), vaultName: "Refrigeration",
            thread: nil, events: [Self.said("Hello", at: Self.date(26, 9, 13))])
        let document = JobTranscriptExport.document(scope: .job(sessionId: "s1"), jobs: [job],
                                                    exportedAt: Self.date(26, 14, 0), timeZone: Self.utc)
        XCTAssertFalse(document.body.contains("AI turn"))
        XCTAssertFalse(document.body.contains("This phone"))
        XCTAssertFalse(document.body.contains(JobTranscriptExport.troubleshootingPreamble))
    }

    func testAReportMasksConfiguredSecretsEvenInWhatWasSaid() throws {
        let job = JobTranscriptExport.job(
            session: Self.session("s1", startedAt: Self.date(26, 9, 12)), vaultName: "Refrigeration",
            thread: Self.thread([Self.message("user", "the gateway code is plover-quartz-lantern",
                                              at: Self.date(26, 9, 13))]),
            events: [])
        let report = try F.report(.job(sessionId: "s1"), jobs: [job], secrets: ["plover-quartz-lantern"],
                                  at: Self.date(26, 14, 0))
        XCTAssertFalse(F.text(report).contains("plover-quartz-lantern"))
        XCTAssertFalse(report.masked.isEmpty)
    }

    func testADayCanCarryConversationsOutsideJobsWithTheirOwnTurns() throws {
        let job = JobTranscriptExport.job(
            session: Self.session("s1", startedAt: Self.date(26, 9, 0)), vaultName: "Refrigeration",
            thread: nil, events: [Self.said("On the job", at: Self.date(26, 9, 5))])
        let outside = JobTranscriptExport.Conversation(
            threadId: "t-outside", title: "Weather this afternoon",
            lines: [.init(timestamp: Self.date(26, 12, 0), speaker: .technician,
                          text: "Will it rain?", imageAttached: false)])
        let details = JobTranscriptExport.Details(traces: [
            Self.trace(at: Self.date(26, 12, 0), thread: "t-outside", failed: true),
            Self.trace(at: Self.date(26, 15, 0)),
        ])
        let report = try F.report(.day(Self.date(26, 0, 0)), jobs: [job], conversations: [outside],
                                  details: details, at: Self.date(26, 18, 0))
        let body = F.text(report)

        XCTAssertEqual(report.title, "Report — 2026-09-26")
        XCTAssertEqual(report.jobCount, 1)
        XCTAssertTrue(body.contains("Outside a job: Weather this afternoon"))
        XCTAssertTrue(body.contains("12:00  Technician: Will it rain?"))
        XCTAssertTrue(body.contains("12:00  · AI turn FAILED — rateLimited#429"))
        // A turn with no saved conversation still appears, on its own.
        XCTAssertTrue(body.contains("Other AI turns (no saved conversation)"))
        XCTAssertTrue(body.contains("15:00  · AI turn answered"))
        XCTAssertEqual(report.turnCount, 2)
        XCTAssertEqual(report.lineCount, 2)
    }

    func testAJobReportNeverCarriesTurnsFromOutsideTheJob() throws {
        let job = JobTranscriptExport.job(
            session: Self.session("s1", startedAt: Self.date(26, 9, 0)), vaultName: "Refrigeration",
            thread: nil, events: [])
        let details = JobTranscriptExport.Details(traces: [Self.trace(at: Self.date(26, 12, 0), thread: "elsewhere")])
        let report = try F.report(.job(sessionId: "s1"), jobs: [job], details: details, at: Self.date(26, 18, 0))
        XCTAssertFalse(F.text(report).contains("AI turn answered"))
        XCTAssertEqual(report.turnCount, 0)
    }

    /// Support report, build 728: a 65-second turn read as Grok's alone, when Gemini had spent
    /// 30 s of it timing out first. The attempt given up on is printed under the model line.
    func testAnAttemptTheCascadeGaveUpOnIsPrinted() {
        var timeline = TurnTimeline(backend: .direct(.xai), model: "grok-4.7")
        timeline.mark(.commit, at: Self.date(26, 10, 0))
        timeline.earlierAttempts = [.init(backend: TurnBackend.direct(.gemini).label, model: "gemini-3.8-flash",
                                          failure: "retryOtherModel", error: "timedOut(URLError)#-1001",
                                          seconds: 30)]
        let trace = TurnTrace(timeline, sealedAt: Self.date(26, 10, 1))
        let lines = JobTranscriptExport.render(trace, stamp: "10:00")
        let indent = String(repeating: " ", count: "10:00".count + 4)
        XCTAssertEqual(lines[1], indent + "model: xai / grok-4.7")
        XCTAssertEqual(lines[2], indent + "tried first: gemini / gemini-3.8-flash — gave up after 30.0 s "
                       + "(timedOut(URLError)#-1001), moved on: retryOtherModel")
    }

    func testATurnWithNoEarlierAttemptStoresNone() {
        let trace = TurnTrace(TurnTimeline(backend: .direct(.xai), model: "grok-4.7"), sealedAt: Self.date(26, 10, 0))
        XCTAssertNil(trace.earlierAttempts)
        XCTAssertFalse(JobTranscriptExport.render(trace, stamp: "10:00").contains { $0.contains("tried first") })
    }

    func testATurnThatNeverReachedTheAIDoesNotReadAsAnAnswer() {
        var timeline = TurnTimeline()
        timeline.mark(.commit, at: Self.date(26, 10, 0))
        let lines = JobTranscriptExport.render(TurnTrace(timeline, sealedAt: Self.date(26, 10, 0)),
                                               stamp: "10:00")
        XCTAssertEqual(lines, ["10:00  · Turn handled by the app (no AI request)"])
    }

    // MARK: - Where a turn sits

    private static func at(_ hour: Int, _ minute: Int, _ second: TimeInterval) -> Date {
        date(26, hour, minute).addingTimeInterval(second)
    }

    /// A turn whose time is the end of speech, not a hand-off to the model: one that failed before
    /// it reached a model, or one the app answered by other means.
    private static func speechEndTrace(at date: Date, thread: String, failed: Bool) -> TurnTrace {
        var timeline = TurnTimeline(backend: .direct(.anthropic), model: "claude")
        timeline.mark(.speechEnd, at: date)
        timeline.threadId = thread
        if failed { timeline.failure = SafeErrorSummary(category: .rateLimited, code: 429) }
        return TurnTrace(timeline, sealedAt: date.addingTimeInterval(8))
    }

    /// A tester's report printed each turn above the question it answered: the turn is stamped at
    /// the end of speech, and the question is saved a moment later, once the recogniser is done.
    func testATurnStampedBeforeItsQuestionWasSavedSitsUnderThatQuestion() throws {
        let conversation = JobTranscriptExport.Conversation(threadId: "t", title: "Weather", lines: [
            .init(timestamp: Self.at(10, 6, 4), speaker: .technician, text: "How is the weather",
                  imageAttached: false),
            .init(timestamp: Self.at(10, 10, 3), speaker: .technician,
                  text: "How is the weather how is the weather today", imageAttached: false),
            .init(timestamp: Self.at(10, 10, 9), speaker: .assistant, text: "Sunny all afternoon.",
                  imageAttached: false),
        ])
        let details = JobTranscriptExport.Details(traces: [
            Self.speechEndTrace(at: Self.at(10, 6, 2), thread: "t", failed: true),
            Self.speechEndTrace(at: Self.at(10, 10, 1), thread: "t", failed: false),
        ])
        let report = try F.report(.conversation(threadId: "t"), conversations: [conversation],
                                  details: details, at: Self.date(26, 18, 0))
        let lines = report.rows

        let first = lines.firstIndex(of: "10:06  Technician: How is the weather")!
        let failed = lines.firstIndex(of: "10:06  · AI turn FAILED — rateLimited#429")!
        let second = lines.firstIndex(of: "10:10  Technician: How is the weather how is the weather today")!
        let answered = lines.firstIndex(of: "10:10  · AI turn answered")!
        let reply = lines.firstIndex(of: "10:10  Assistant: Sunny all afternoon.")!
        XCTAssertEqual([first, failed, second, answered, reply], [first, failed, second, answered, reply].sorted())
        XCTAssertEqual(report.turnCount, 2)
    }

    /// A handed-off turn's question was saved before the hand-off. A question asked after it — the
    /// wearer trying again once the error was spoken — is the next turn's, however soon it came.
    func testAHandedOffTurnNeverMovesUnderALaterQuestion() {
        var timeline = TurnTimeline(backend: .direct(.anthropic), model: "claude")
        timeline.mark(.commit, at: Self.at(9, 13, 0))
        timeline.failure = SafeErrorSummary(category: .rateLimited, code: 429)
        let trace = TurnTrace(timeline, sealedAt: Self.at(9, 13, 1))
        let asked = [Self.at(9, 12, 58), Self.at(9, 13, 6)]
        XCTAssertEqual(JobTranscriptExport.placement(of: trace, askedAt: asked), Self.at(9, 13, 0))
    }

    /// A turn whose time is the end of speech belongs to the question saved just after it, not to
    /// one asked well after it.
    func testASpeechEndTurnOnlyReachesTheQuestionSavedJustAfterIt() {
        let trace = Self.speechEndTrace(at: Self.at(9, 0, 0), thread: "t", failed: true)
        XCTAssertEqual(JobTranscriptExport.placement(of: trace, askedAt: [Self.at(9, 0, 2)]),
                       Self.at(9, 0, 2))
        XCTAssertEqual(JobTranscriptExport.placement(of: trace, askedAt: [Self.at(8, 59, 0), Self.at(9, 0, 30)]),
                       Self.at(9, 0, 0), "a question half a minute on is the next turn's")
    }

    /// Traces written before `atHandOff` existed: what the turn recorded says whether it reached
    /// a model.
    func testATraceWrittenBeforeTheHandOffFlagIsPlacedFromWhatItRecorded() {
        var handedOff = Self.trace(at: Self.at(9, 13, 0))
        handedOff.atHandOff = nil
        XCTAssertEqual(JobTranscriptExport.placement(of: handedOff, askedAt: [Self.at(9, 12, 58), Self.at(9, 13, 6)]),
                       Self.at(9, 13, 0))

        var timeline = TurnTimeline()
        timeline.mark(.speechEnd, at: Self.at(9, 0, 0))
        var handled = TurnTrace(timeline, sealedAt: Self.at(9, 0, 3))
        handled.atHandOff = nil
        XCTAssertEqual(JobTranscriptExport.placement(of: handled, askedAt: [Self.at(9, 0, 2)]), Self.at(9, 0, 2))
    }

    /// A photo taken from a button saves its line once the answer is in, after the hand-off, and
    /// sends the app's own prompt — there are no words of the wearer's above it.
    func testAButtonPhotoTurnSitsUnderItsLineAndSaysWhatWasSent() throws {
        var timeline = TurnTimeline(backend: .direct(.anthropic), model: "claude")
        timeline.mark(.commit, at: Self.at(9, 0, 0))
        timeline.mark(.generationDone, at: Self.at(9, 0, 6))
        timeline.imageSent = true
        timeline.appPrompt = true
        timeline.promptBlocks = [.init(name: "system prompt", characters: 4000)]
        timeline.threadId = "t"
        let trace = TurnTrace(timeline, sealedAt: Self.at(9, 0, 9))
        XCTAssertEqual(trace.appPrompt, true)

        let conversation = JobTranscriptExport.Conversation(threadId: "t", title: "Photo", lines: [
            .init(timestamp: Self.at(9, 0, 6.4), speaker: .technician, text: "[Photo taken manually]",
                  imageAttached: false),
            .init(timestamp: Self.at(9, 0, 6.5), speaker: .assistant, text: "A condensing unit.",
                  imageAttached: false),
        ])
        let report = try F.report(.conversation(threadId: "t"), conversations: [conversation],
                                  details: .init(traces: [trace]), at: Self.date(26, 18, 0))
        let body = F.text(report)
        let lines = report.rows

        let asked = lines.firstIndex(of: "09:00  Technician: [Photo taken manually]")!
        let turn = lines.firstIndex(of: "09:00  · AI turn answered")!
        let reply = lines.firstIndex(of: "09:00  Assistant: A condensing unit.")!
        XCTAssertLessThan(asked, turn)
        XCTAssertLessThan(turn, reply)
        XCTAssertTrue(body.contains(
            "sent: the app's photo prompt + instructions of 4000 characters (system prompt 4000) + a photo"))
        XCTAssertFalse(body.contains("the words above"))
    }

    func testATurnOnTheWearersWordsStillPointsAtThem() {
        let lines = JobTranscriptExport.render(Self.trace(at: Self.at(9, 13, 0)), stamp: "09:13")
        XCTAssertTrue(lines.contains { $0.contains("sent: the words above + instructions") })
    }

    func testLinesCanBeLimitedToAWindow() {
        let messages = [Self.message("user", "yesterday", at: Self.date(25, 23, 0)),
                        Self.message("user", "today", at: Self.date(26, 8, 0))]
        let window = JobTranscriptExport.window(of: Self.date(26, 12, 0), calendar: Self.calendar)
        XCTAssertEqual(JobTranscriptExport.lines(of: messages, within: window).map(\.text), ["today"])
    }

    // MARK: - One conversation

    private static func thread(id: String, title: String = "New Conversation",
                               _ messages: [ConversationMessage]) -> ConversationThread {
        var thread = Self.thread(messages)
        thread.id = id
        thread.title = title
        return thread
    }

    func testTheLastConversationIsTheOneMostRecentlySpokenIn() {
        let morning = Self.thread(id: "morning", [
            Self.message("user", "Morning question", at: Self.date(26, 8, 0)),
            Self.message("assistant", "Morning answer", at: Self.date(26, 8, 1)),
        ])
        let afternoon = Self.thread(id: "afternoon", [
            Self.message("user", "Afternoon question", at: Self.date(26, 15, 0)),
        ])
        // Opened later than either, with nothing anyone said in it.
        let instructionsOnly = Self.thread(id: "instructions", [
            Self.message("system", "You are a field assistant.", at: Self.date(26, 17, 0)),
            Self.message("user", "   ", at: Self.date(26, 17, 1)),
        ])
        let empty = Self.thread(id: "empty", [])
        // Started yesterday and picked up again this evening: its last line decides, not its first.
        let resumed = Self.thread(id: "resumed", [
            Self.message("user", "Yesterday", at: Self.date(25, 9, 0)),
            Self.message("assistant", "Back again", at: Self.date(26, 18, 0)),
        ])
        let sameInstant = Self.thread(id: "same-instant", [
            Self.message("user", "Also at three", at: Self.date(26, 15, 0)),
        ])

        let cases: [(name: String, threads: [ConversationThread], expected: String?)] = [
            ("nothing on the phone", [], nil),
            ("only threads with nothing said", [instructionsOnly, empty], nil),
            ("the newest line wins, whatever the store's order", [afternoon, morning], "afternoon"),
            ("the same threads the other way round", [morning, afternoon], "afternoon"),
            ("a thread with nothing said is passed over", [instructionsOnly, empty, morning], "morning"),
            ("a resumed thread counts by its last line", [afternoon, resumed, morning], "resumed"),
            ("lines at the same instant go to the first listed", [afternoon, sameInstant], "afternoon"),
        ]
        for (name, threads, expected) in cases {
            XCTAssertEqual(JobTranscriptExport.lastConversation(in: threads)?.id, expected, name)
            XCTAssertEqual(JobTranscriptExport.hasConversation(in: threads), expected != nil, name)
            // The request Settings opens is that thread's, with the troubleshooting layer and
            // nothing wider to switch to.
            let request = SupportReportRequest.lastConversation(in: threads)
            XCTAssertEqual(request?.scope, expected.map { JobTranscriptExport.Scope.conversation(threadId: $0) }, name)
            if let request {
                XCTAssertTrue(request.options.troubleshooting, name)
                XCTAssertNil(request.widerDay, name)
                XCTAssertNil(request.reason, name)
            }
        }
    }

    func testAConversationHoldsOnlyItsOwnLinesAndTurns() {
        let wanted = Self.thread(id: "wanted", title: "Slow answers", [
            Self.message("assistant", "Still thinking.", at: Self.date(26, 14, 1)),
            Self.message("system", "You are a field assistant.", at: Self.date(26, 14, 0)),
            Self.message("user", "Why so slow?", at: Self.date(26, 14, 0)),
        ])
        let other = Self.thread(id: "other", title: "Lunch", [
            Self.message("user", "Where is lunch?", at: Self.date(26, 14, 0)),
        ])
        let traces = [
            Self.trace(at: Self.date(26, 14, 30), thread: "wanted", failed: true),
            Self.trace(at: Self.date(26, 14, 0), thread: "other"),
            Self.trace(at: Self.date(26, 14, 0), thread: "wanted"),
            // Recorded on a job with no thread, and with no context at all: neither is this
            // conversation's, however close in time.
            Self.trace(at: Self.date(26, 14, 0), session: "s1"),
            Self.trace(at: Self.date(26, 14, 0)),
        ]
        let selection = JobTranscriptExport.selection(
            threadId: "wanted", threads: [other, wanted], sessions: [], traces: traces,
            now: Self.date(26, 18, 0))

        XCTAssertEqual(selection.conversation?.threadId, "wanted")
        XCTAssertEqual(selection.conversation?.title, "Slow answers")
        XCTAssertEqual(selection.conversation?.lines.map(\.text), ["Why so slow?", "Still thinking."])
        XCTAssertNil(selection.conversation?.jobNumber)
        // Its turns, oldest first, whenever they happened.
        XCTAssertEqual(selection.traces.map(\.at), [Self.date(26, 14, 0), Self.date(26, 14, 30)])
        XCTAssertTrue(selection.traces.allSatisfy { $0.threadId == "wanted" })
    }

    func testAConversationsPeriodRunsFromFirstToLastWithTheJobScopesMargin() {
        let now = Self.date(26, 18, 0)
        let said = Self.thread(id: "t", [
            Self.message("user", "First", at: Self.date(26, 10, 0)),
            Self.message("assistant", "Last", at: Self.date(26, 10, 20)),
        ])
        let oneLine = Self.thread(id: "t", [Self.message("user", "Only", at: Self.date(26, 10, 0))])
        let overMidnight = Self.thread(id: "t", [
            Self.message("user", "Late", at: Self.date(26, 23, 58)),
            Self.message("assistant", "Early", at: Self.date(27, 0, 2)),
        ])

        let cases: [(name: String, threads: [ConversationThread], traces: [TurnTrace],
                     start: Date, end: Date)] = [
            ("first line to last line", [said], [],
             Self.date(26, 9, 55), Self.date(26, 10, 25)),
            ("a single line still has a margin either side", [oneLine], [],
             Self.date(26, 9, 55), Self.date(26, 10, 5)),
            ("a turn after the last line — a reply that never came — stretches the end",
             [said], [Self.trace(at: Self.date(26, 10, 40), thread: "t", failed: true)],
             Self.date(26, 9, 55), Self.date(26, 10, 45)),
            ("a turn before the first line stretches the start",
             [said], [Self.trace(at: Self.date(26, 9, 50), thread: "t")],
             Self.date(26, 9, 45), Self.date(26, 10, 25)),
            ("another thread's turn does not move it",
             [said], [Self.trace(at: Self.date(26, 12, 0), thread: "elsewhere")],
             Self.date(26, 9, 55), Self.date(26, 10, 25)),
            ("turns alone, when the words were not saved",
             [], [Self.trace(at: Self.date(26, 11, 0), thread: "t")],
             Self.date(26, 10, 55), Self.date(26, 11, 5)),
            ("across midnight", [overMidnight], [],
             Self.date(26, 23, 53), Self.date(27, 0, 7)),
            ("nothing to measure from: the margin either side of now", [], [],
             Self.date(26, 17, 55), Self.date(26, 18, 5)),
        ]
        XCTAssertEqual(JobTranscriptExport.windowMargin, 5 * 60)
        for (name, threads, traces, start, end) in cases {
            let window = JobTranscriptExport.selection(threadId: "t", threads: threads, sessions: [],
                                                       traces: traces, now: now).window
            XCTAssertEqual(window.start, start, name)
            XCTAssertEqual(window.end, end, name)
        }
    }

    func testAJobsThreadIsReportedAsAConversationAndNamedAsThatJobs() {
        let thread = Self.thread(id: "job-thread", title: "Job 1005", [
            Self.message("user", "What's the gas pressure?", at: Self.date(26, 9, 13)),
        ])
        var numbered = Self.session("s1", reference: "1005", startedAt: Self.date(26, 9, 12))
        numbered.conversationThreadId = "job-thread"
        var unnumbered = Self.session("s2", reference: nil, startedAt: Self.date(26, 9, 12))
        unnumbered.conversationThreadId = "job-thread"
        var elsewhere = Self.session("s3", reference: "2000", startedAt: Self.date(26, 9, 12))
        elsewhere.conversationThreadId = "another-thread"

        let cases: [(name: String, sessions: [FieldSession], expected: String?)] = [
            ("no job owns it", [], nil),
            ("a job owns another thread", [elsewhere], nil),
            ("its job has a number", [elsewhere, numbered], "Job 1005"),
            ("its job has no number yet", [unnumbered], JobTabModel.noJobNumber),
        ]
        for (name, sessions, expected) in cases {
            let selection = JobTranscriptExport.selection(
                threadId: "job-thread", threads: [thread], sessions: sessions, traces: [],
                now: Self.date(26, 18, 0))
            XCTAssertEqual(selection.conversation?.jobNumber, expected, name)
            // Never as the job: its log and its other details are not what was asked for.
            XCTAssertTrue(JobTranscriptExport.sessions(for: .conversation(threadId: "job-thread"),
                                                       in: sessions, calendar: Self.calendar).isEmpty, name)
        }
    }

    func testAConversationWithNothingOnThePhoneHasNothingToSend() {
        let empty = Self.thread(id: "t", [Self.message("system", "Instructions", at: Self.date(26, 9, 0))])
        let now = Self.date(26, 18, 0)

        XCTAssertNil(JobTranscriptExport.selection(threadId: "t", threads: [empty], sessions: [],
                                                   traces: [], now: now).conversation)
        XCTAssertNil(JobTranscriptExport.selection(threadId: "gone", threads: [empty], sessions: [],
                                                   traces: [], now: now).conversation)

        // Its words were not saved but a turn was recorded: the turn is still worth sending.
        let unsaved = JobTranscriptExport.selection(
            threadId: "gone", threads: [empty], sessions: [],
            traces: [Self.trace(at: Self.date(26, 11, 0), thread: "gone", failed: true)], now: now)
        XCTAssertEqual(unsaved.conversation?.title, JobTranscriptExport.unsavedConversationTitle)
        XCTAssertEqual(unsaved.conversation?.lines, [])
        XCTAssertEqual(unsaved.traces.count, 1)
    }

    /// The log's lines don't say which conversation they belong to. So even when it's passed in, a
    /// reply's or a conversation's report has none of it, and neither says it does. A day's and a
    /// job's still have it, and say so.
    func testOnlyADayOrAJobReportHasTheDebugLog() throws {
        let planted = "[14:32:30] planted debug line"
        let line = JobTranscriptExport.Line(timestamp: Self.date(26, 14, 32), speaker: .technician,
                                            text: "Why so slow?", imageAttached: false)
        let conversation = JobTranscriptExport.Conversation(threadId: "t", title: "Slow answers", lines: [line])
        let job = JobTranscriptExport.job(session: Self.session("s1", startedAt: Self.date(26, 9, 12)),
                                          vaultName: "Refrigeration", thread: nil, events: [])
        func body(_ scope: JobTranscriptExport.Scope, jobs: [JobTranscriptExport.Job] = [],
                  conversations: [JobTranscriptExport.Conversation] = []) throws -> String {
            F.text(try F.report(scope, jobs: jobs, conversations: conversations,
                                details: .init(debugLog: [planted]), at: Self.date(26, 18, 0)))
        }
        for (name, body) in [
            ("reply", try body(.reply(threadId: "t", messageId: "m"), conversations: [conversation])),
            ("conversation", try body(.conversation(threadId: "t"), conversations: [conversation])),
        ] {
            XCTAssertTrue(body.contains("Why so slow?"), "\(name): the fixture isn't in the report")
            XCTAssertFalse(body.contains(planted), name)
            XCTAssertFalse(body.lowercased().contains("debug log"), name)
        }
        for (name, body) in [("day", try body(.day(Self.date(26, 0, 0)))),
                             ("job", try body(.job(sessionId: "s1"), jobs: [job]))] {
            XCTAssertTrue(body.contains(planted), name)
            XCTAssertTrue(body.contains("Debug log (newest 1)"), name)
            XCTAssertTrue(body.contains(JobTranscriptExport.troubleshootingPreamble), name)
        }
        XCTAssertTrue(JobTranscriptExport.troubleshootingPreamble.contains("debug log"))
        XCTAssertFalse(JobTranscriptExport.conversationTroubleshootingPreamble.contains("debug log"))
        XCTAssertFalse(JobTranscriptExport.replyTroubleshootingPreamble.contains("debug log"))
    }

    func testAConversationReportCarriesThatConversationAndSaysWhatIsLeftOut() throws {
        let conversation = JobTranscriptExport.Conversation(
            threadId: "t", title: "Slow answers",
            lines: [.init(timestamp: Self.date(26, 14, 32), speaker: .technician,
                          text: "Why so slow?", imageAttached: false),
                    .init(timestamp: Self.date(26, 14, 33), speaker: .assistant,
                          text: "Still thinking.", imageAttached: false)])
        let details = JobTranscriptExport.Details(
            traces: [Self.trace(at: Self.date(26, 14, 32), thread: "t"),
                     Self.trace(at: Self.date(26, 14, 40), thread: "t", failed: true)],
            debugLog: ["[14:40:02] request failed"])
        let report = try F.report(.conversation(threadId: "t"), conversations: [conversation], details: details,
                                  technical: Self.technical(eventAt: Self.date(26, 14, 40)),
                                  at: Self.date(26, 18, 0))
        let body = F.text(report)
        let lines = report.rows

        // Named for the minute it began, not for the words it began with.
        XCTAssertEqual(report.title, "Conversation report — 2026-09-26 14:32")
        XCTAssertEqual(report.fileName, "Conversation report 2026-09-26 1432.txt")
        XCTAssertEqual(lines.first, "Avenkin — Conversation report — 2026-09-26 14:32")
        XCTAssertFalse(report.title.contains("Slow answers"))

        XCTAssertTrue(body.contains(JobTranscriptExport.conversationPreamble))
        XCTAssertTrue(body.contains(JobTranscriptExport.conversationTroubleshootingPreamble))
        XCTAssertFalse(body.contains(JobTranscriptExport.preamble))
        XCTAssertFalse(body.contains(JobTranscriptExport.troubleshootingPreamble))

        XCTAssertTrue(lines.contains("Conversation: Slow answers"))
        XCTAssertFalse(body.contains("Outside a job"))
        XCTAssertFalse(body.contains(JobTranscriptExport.jobConversationNote))
        XCTAssertFalse(body.contains("No jobs."))

        let asked = lines.firstIndex(of: "14:32  Technician: Why so slow?")!
        let turn = lines.firstIndex(of: "14:32  · AI turn answered")!
        let answered = lines.firstIndex(of: "14:33  Assistant: Still thinking.")!
        XCTAssertLessThan(asked, turn)
        XCTAssertLessThan(turn, answered)
        XCTAssertTrue(lines.contains("14:40  · AI turn FAILED — rateLimited#429"))
        XCTAssertTrue(body.contains("timing: first output after 1.2 s, reply complete after 3.4 s"))

        XCTAssertTrue(lines.contains("Device: iPhone18,1"))
        XCTAssertTrue(lines.contains("14:40:00  [network] request event=failed"))
        XCTAssertFalse(body.lowercased().contains("debug log"))
        XCTAssertFalse(lines.contains("[14:40:02] request failed"))

        XCTAssertEqual(report.jobCount, 0)
        XCTAssertEqual(report.lineCount, 2)
        XCTAssertEqual(report.turnCount, 2)
        XCTAssertEqual(report.failedTurnCount, 1)
    }

    func testAConversationReportSaysWhenItWasHeldOnAJobOrHasNoTurnsOrNoWords() throws {
        let line = JobTranscriptExport.Line(timestamp: Self.date(26, 9, 13), speaker: .technician,
                                            text: "What's the gas pressure?", imageAttached: false)
        func body(_ conversation: JobTranscriptExport.Conversation,
                  details: JobTranscriptExport.Details = .init()) throws -> String {
            F.text(try F.report(.conversation(threadId: conversation.threadId), conversations: [conversation],
                                details: details, at: Self.date(26, 18, 0)))
        }

        let onAJob = try body(.init(threadId: "t", title: "Job 1005", lines: [line], jobNumber: "Job 1005"))
        XCTAssertTrue(onAJob.contains("Conversation on Job 1005: Job 1005"))
        XCTAssertTrue(onAJob.contains(JobTranscriptExport.jobConversationNote))
        // The job itself is not in it: no job heading, no vault, no job log.
        XCTAssertFalse(onAJob.contains("Vault:"))
        XCTAssertFalse(onAJob.contains("[job]"))
        // Lines with no turn records say why, as a job's do.
        XCTAssertTrue(onAJob.contains(JobTranscriptExport.untracedNote))

        let wordsGone = try body(
            .init(threadId: "t", title: JobTranscriptExport.unsavedConversationTitle, lines: []),
            details: .init(traces: [Self.trace(at: Self.date(26, 11, 0), thread: "t", failed: true)]))
        XCTAssertTrue(wordsGone.contains(JobTranscriptExport.unsavedConversationNote))
        XCTAssertTrue(wordsGone.contains("11:00  · AI turn FAILED — rateLimited#429"))
        XCTAssertFalse(wordsGone.contains(JobTranscriptExport.untracedNote))
        // Dated from its first turn when there is no line to date it from.
        XCTAssertTrue(wordsGone.hasPrefix("Avenkin — Conversation report — 2026-09-26 11:00\n"))

        // The plain transcript of a conversation: no troubleshooting layer, and so no note about
        // missing turn records either.
        let plain = JobTranscriptExport.document(
            scope: .conversation(threadId: "t"), jobs: [], exportedAt: Self.date(26, 18, 0),
            timeZone: Self.utc, conversations: [.init(threadId: "t", title: "Gas", lines: [line])])
        XCTAssertEqual(plain.title, "Conversation transcript — 2026-09-26 09:13")
        XCTAssertEqual(plain.displayName, "Conversation transcript 2026-09-26 0913.txt")
        XCTAssertFalse(plain.body.contains("AI turn"))
        XCTAssertFalse(plain.body.contains("This phone"))
        XCTAssertFalse(plain.body.contains(JobTranscriptExport.untracedNote))
    }

    func testADaysConversationsAreStillHeadedOutsideAJobAndKeepTheNewestDebugLines() throws {
        // The wording a day's file has always had, with a job-owned number set or not: only a
        // conversation reported alone is headed differently.
        let outside = JobTranscriptExport.Conversation(
            threadId: "t", title: "Weather",
            lines: [.init(timestamp: Self.date(26, 12, 0), speaker: .technician,
                          text: "Will it rain?", imageAttached: false)],
            jobNumber: "Job 1005")
        let report = try F.report(.day(Self.date(26, 0, 0)), conversations: [outside],
                                  details: .init(debugLog: ["[09:00:00] one", "[09:00:01] two"]),
                                  at: Self.date(26, 18, 0))
        let body = F.text(report)

        XCTAssertTrue(report.rows.contains("Outside a job: Weather"))
        XCTAssertTrue(report.rows.contains("Debug log (newest 2)"))
        XCTAssertTrue(body.contains(JobTranscriptExport.preamble))
        XCTAssertTrue(body.contains(JobTranscriptExport.troubleshootingPreamble))
        XCTAssertFalse(body.contains(JobTranscriptExport.jobConversationNote))
        XCTAssertFalse(body.contains(JobTranscriptExport.untracedNote))
        XCTAssertFalse(body.contains("Conversation:"))
    }

    // MARK: - Where a report starts

    func testAFailedTurnOpensItsOwnConversationWithTheWholeDayStillReachable() {
        let at = Self.date(26, 10, 42)
        let reason = "An AI turn failed at 10:42: the AI service was busy (rate-limited)."

        let inAThread = SupportReportRequest.afterFailedTurn(at: at, threadId: "t", reason: reason)
        XCTAssertEqual(inAThread.scope, .conversation(threadId: "t"))
        XCTAssertEqual(inAThread.widerDay, at)
        XCTAssertEqual(inAThread.reason, reason)
        // Widened to the day, it includes everything, as the banner's report always did.
        XCTAssertEqual(inAThread.options, .init(troubleshooting: true, otherConversations: true))

        // A turn recorded against no conversation has nothing narrower to open.
        let noThread = SupportReportRequest.afterFailedTurn(at: at, threadId: nil, reason: reason)
        XCTAssertEqual(noThread.scope, .day(at))
        XCTAssertNil(noThread.widerDay)
        XCTAssertEqual(noThread.options, .init(troubleshooting: true, otherConversations: true))
    }

    func testSettingsAndTheJobTabOpenTheScopeTheyName() {
        let day = SupportReportRequest.named(.day(Self.date(26, 0, 0)))
        XCTAssertEqual(day.options, .init(troubleshooting: true, otherConversations: true))
        let job = SupportReportRequest.named(.job(sessionId: "s1"))
        XCTAssertEqual(job.options, .init(troubleshooting: true, otherConversations: false))
        let conversation = SupportReportRequest.named(.conversation(threadId: "t"))
        XCTAssertEqual(conversation.options, .init(troubleshooting: true, otherConversations: false))
        for request in [day, job, conversation] {
            XCTAssertNil(request.widerDay)
            XCTAssertNil(request.reason)
        }
    }

    /// *Transcript*'s short-lived file is the document's own text, and goes when the share ends.
    @MainActor
    func testTheSharedTranscriptIsTheWholeTextAndItsFileIsRemoved() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JobTranscriptExportTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = StagedExportCoordinator(
            channel: .fieldSessionExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "Transcripts", root: root))
        let document = JobTranscriptExport.Document(
            title: "Job 1005 transcript", displayName: "Job 1005 transcript.txt",
            body: String(repeating: "a line of the transcript — ā\n", count: 800), jobCount: 1, lineCount: 800)
        let lease = try JobTranscriptExporter.lease(for: document, coordinator: coordinator)
        XCTAssertEqual(try Data(contentsOf: lease.fileURL), Data(document.body.utf8))
        XCTAssertEqual(lease.displayName, document.displayName)
        coordinator.release(lease)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.fileURL.path))
    }

    func testADayFileNamesTheDayAndHoldsEveryJob() {
        let first = JobTranscriptExport.job(
            session: Self.session("a", reference: "1005", startedAt: Self.date(26, 8, 0)),
            vaultName: "Refrigeration", thread: nil,
            events: [Self.said("First job", at: Self.date(26, 8, 5))])
        let second = JobTranscriptExport.job(
            session: Self.session("b", reference: nil, startedAt: Self.date(26, 13, 0)),
            vaultName: "Refrigeration", thread: nil, events: [])
        let document = JobTranscriptExport.document(scope: .day(Self.date(26, 0, 0)),
                                                    jobs: [first, second],
                                                    exportedAt: Self.date(26, 18, 0),
                                                    timeZone: Self.utc)

        XCTAssertEqual(document.title, "Job transcripts — 2026-09-26 (2 jobs)")
        XCTAssertEqual(document.displayName, "Job transcripts 2026-09-26.txt")
        XCTAssertTrue(document.body.contains("Job 1005 · Resolved"))
        XCTAssertTrue(document.body.contains("\(JobTabModel.noJobNumber) · Resolved"))
        XCTAssertTrue(document.body.contains("Started 2026-09-26 13:00 · Still open"))
        let firstAt = document.body.range(of: "Job 1005")!.lowerBound
        let secondAt = document.body.range(of: JobTabModel.noJobNumber)!.lowerBound
        XCTAssertLessThan(firstAt, secondAt)
    }
}
