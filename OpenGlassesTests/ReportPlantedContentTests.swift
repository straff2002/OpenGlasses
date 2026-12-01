import XCTest
@testable import OpenGlasses

/// Plan NO privacy check 3 — what each kind of report can't hold. Every planted value also has to
/// turn up in a full day's report, or where it was put, so no check can pass because nothing was
/// planted.
final class ReportPlantedContentTests: XCTestCase {

    private typealias F = ReportFixtures
    private typealias Planted = ReportFixtures.Planted

    private func assertNone(_ planted: [String], in report: SendableReport, _ label: String) {
        let text = F.text(report)
        for value in planted {
            XCTAssertFalse(text.contains(value), "\(label): \(value)")
            XCTAssertFalse(report.title.contains(value) || report.fileName.contains(value), "\(label): \(value)")
        }
    }

    // MARK: - Technical details

    func testNothingPlantedReachesTechnicalDetails() throws {
        let personal = F.policy(), company = F.policy(company: true)
        let reports: [(name: String, report: SendableReport?)] = [
            ("last day", F.build(try F.approval(.settings, policy: personal))),
            ("all kept", F.build(try F.approval(.settings, .technical(.allKept), policy: personal))),
            ("from a reply", F.build(try F.approval(.reply(threadId: "thread-2", messageId: "message-2"),
                                                    .technical(.lastDay), policy: personal))),
            ("company", F.build(try F.approval(.settings, policy: company))),
            ("company crash", F.build(try F.approval(.crash(day: F.now), policy: company))),
        ]
        for (name, made) in reports {
            let report = try XCTUnwrap(made, name)
            assertNone(Planted.all, in: report, name)
            let text = F.text(report)
            // The same facts, with nothing named.
            for line in ["tool=custom", "model=custom", "request=custom", "App: 2026.12 (809)", "System: iOS 27.0",
                         "Device: iPhone18,1", "Language: en_NZ", "Phone languages: en-NZ, mi-NZ",
                         "App Store region: NZ", "Time zone: UTC+00:00", "Mode: direct",
                         "AI model set now: \(LLMProvider.custom.displayName)", "Transcription preference: auto",
                         "Document languages: 1 documents (1 manuals)", "Goals: 0 active", "Things to try: 2 of 9",
                         "Installed from: TestFlight (custom)", "FAIL — AI Query (1.2s, unexpectedReply)",
                         "FAIL — Text to Speech (0.4s, notRecorded)", "PASS — Wake Word (0.1s)",
                         "Crashes the phone recorded (1)", "── an earlier run of the app ──",
                         "── this run of the app ──", "tool=web_search"] {
                XCTAssertTrue(text.contains(line), "\(name): \(line)")
            }
            XCTAssertFalse(text.contains("Debug log"), name)
            XCTAssertFalse(text.contains("Activity trail"), name)
            XCTAssertFalse(text.contains("More about this phone"), name)
            XCTAssertEqual([report.jobCount, report.lineCount, report.turnCount], [0, 0, 0], name)
        }
    }

    func testEveryPlantedValueIsInADayReportOrWhereItWasPut() throws {
        let day = F.text(try F.fullReport(.settings, F.day))
        for value in Planted.inADayReport {
            XCTAssertTrue(day.contains(value), "a day's report should have it: \(value)")
        }

        let details = F.selfTestOutcomes.values.map(\.detail)
        let glasses = F.glasses
        let records: [[String]] = [
            glasses.display.lines(), BandCheckReport.lines(for: glasses.bandCheck),
            LensPageReport.lines(for: glasses.lensPage), VoiceInvocationLedger.lines(glasses.voiceInvocations),
            MotionProbeLedger.lines(for: glasses.motionProbe), F.documents.map(\.line),
        ]
        for record in records {
            XCTAssertTrue(record.joined().contains(Planted.recordWord), "nothing was planted: \(record)")
        }
        XCTAssertTrue(details.contains(Planted.selfTestReply))
        XCTAssertTrue(details.contains(Planted.rawError))
        XCTAssertTrue(details.contains(Planted.wakePhrase))
        XCTAssertEqual(F.documents.map(\.documentId), [Planted.documentID])
        XCTAssertEqual(Set(Planted.onlyAtTheirSource),
                       [Planted.selfTestReply, Planted.rawError, Planted.recordWord, Planted.documentID])
    }

    #if !AVENKIN_PHONE_ONLY
    /// In a glasses build the records are printed, with every planted word as `custom`.
    func testTheGlassesRecordsArePrintedWithoutTheirWords() throws {
        let text = F.text(try F.technicalReport())
        for line in ["Glasses: connected, battery 82%", "Glasses display: yes",
                     "picture, custom, failed", "picture, unknown(custom)#3, failed",
                     "screen, refused glassesAppError.invalidRequest, failed", "backend custom, finished",
                     "  custom: views opened 1", "Highlighted: custom 2", "Pictures sent: custom ×1",
                     "Lens fit check (custom): not run", "outcome custom, delivered", "outcome custom, not listening",
                     "error custom", "Glasses video link: not known"] {
            XCTAssertTrue(text.contains(line), line)
        }
    }
    #else
    func testAPhoneOnlyBuildsTechnicalDetailsDontMentionGlasses() throws {
        XCTAssertFalse(F.text(try F.technicalReport()).lowercased().contains("glasses"))
        XCTAssertFalse(ReportFileBuilder.technicalOpening.lowercased().contains("glasses"))
    }
    #endif

    /// A full report's parts have no way into technical details.
    func testTechnicalDetailsRefuseAFullReportsParts() throws {
        for contents in [F.reply, F.conversation, F.day, F.job] {
            XCTAssertNil(F.build(try F.approval(.settings), full: try F.full(contents)))
        }
        let crash = try F.approval(.crash(day: F.now), policy: F.policy(company: true))
        XCTAssertTrue(crash.contents.isTechnical)
        XCTAssertNil(F.build(crash, full: try F.full(F.day)))
    }

    // MARK: - Each kind of full report

    /// What was read must be exactly what was approved.
    func testAFullReportRefusesAnythingElsesContents() throws {
        for (name, entry, contents) in F.fullReports {
            let approval = try F.approval(entry, contents)
            XCTAssertNil(F.build(approval), "\(name) with nothing read")
            XCTAssertNotNil(F.build(approval, full: try F.full(contents)), name)
            for other in [F.reply, F.conversation, F.job, F.day, .day(F.now, otherConversations: false)]
            where other != contents {
                XCTAssertNil(F.build(approval, full: try F.full(other)), "\(name) with \(other)")
            }
            var widened = try F.full(contents)
            widened.gathered.jobs = [F.visit]
            widened.gathered.conversations = [.init(threadId: "thread-9", title: "Another", lines: F.talk.lines)]
            XCTAssertEqual(F.build(approval, full: widened) == nil, contents.kind != .day, "\(name), widened")
            var plain = try F.full(contents)
            plain.gathered.details = nil
            XCTAssertNil(F.build(approval, full: plain), "\(name) without its technical layer")
        }
        let off = ReportContents.day(F.now, otherConversations: false)
        var widened = try F.full(off)
        widened.gathered.conversations = [F.talk]
        XCTAssertNil(F.build(try F.approval(.settings, off), full: widened))
    }

    /// The fixture gives every report a debug log and a job's events.
    func testEachReportHasOnlyItsOwnExtras() throws {
        let expected: [(entry: ReportEntryPoint, contents: ReportContents, log: Bool, trail: Bool)] = [
            (.settings, F.reply, false, false), (.settings, F.conversation, false, false),
            (.settings, F.job, true, false), (.settings, F.day, true, true),
        ]
        for (entry, contents, log, trail) in expected {
            let opened = contents == F.reply ? ReportEntryPoint.reply(threadId: "thread-2", messageId: "message-2") : entry
            let full = try F.full(contents)
            XCTAssertEqual(full.gathered.details?.debugLog.count, 2, "nothing was planted")
            let text = F.text(try F.fullReport(opened, contents))
            XCTAssertEqual(text.contains("debug line two"), log, "\(contents)")
            XCTAssertEqual(text.contains(Planted.wakePhrase), log, "\(contents)")
            XCTAssertEqual(text.contains("Debug log (newest 2)"), log, "\(contents)")
            XCTAssertEqual(text.contains("Activity trail (1)"), trail, "\(contents)")
            XCTAssertEqual(text.contains(Planted.activity), trail, "\(contents)")
            XCTAssertTrue(text.contains(Planted.technician), "\(contents)")
        }
    }

    /// Every full report has each web search, rule chain and lookup, with what was asked and then
    /// what came back. The screen says so for all four kinds (`ReportWordingTests`).
    func testEveryFullReportHasWhatWasAskedAndWhatCameBack() throws {
        let records: [(heading: String, asked: String, cameBack: String)] = [
            ("web search (tool call 2, completed):", "Kererū burner recall", "Two burners were recalled in May"),
            ("rule_chain (tool call 3, completed):", "the Tui Street freezer", "Use the larger breaker for Tui Street"),
            ("table_lookup (tool call 4, completed):", "Kōwhai chiller ratings", "Found in row 3, under Full load"),
        ]
        XCTAssertEqual(Set(F.fullReports.map { $0.contents.kind }), [.reply, .conversation, .day, .job])
        for (name, entry, contents) in F.fullReports {
            let text = F.text(try F.fullReport(entry, contents))
            // A day's report has two AI turns, one on a job and one outside any.
            let turns = contents.kind == .day ? 2 : 1
            for record in records {
                let parts = text.components(separatedBy: record.heading).dropFirst()
                XCTAssertEqual(parts.count, turns, "\(name): \(record.heading)")
                for part in parts {
                    let lines = part.components(separatedBy: "\n").prefix(5).joined(separator: "\n")
                    let asked = try XCTUnwrap(lines.range(of: record.asked), "\(name): \(record.asked)")
                    XCTAssertNotNil(lines.range(of: record.cameBack, range: asked.upperBound..<lines.endIndex),
                                    "\(name): \(record.cameBack)")
                }
            }
        }
    }

    func testAReplyAndAConversationHaveNothingFromAJob() throws {
        let reports: [(entry: ReportEntryPoint, contents: ReportContents)] = [
            (.reply(threadId: "thread-2", messageId: "message-2"), F.reply), (.settings, F.conversation),
        ]
        for (entry, contents) in reports {
            let text = F.text(try F.fullReport(entry, contents))
            XCTAssertTrue(text.contains("Is the spare at \(Planted.address)?"), "nothing was planted")
            for value in [Planted.spoken, Planted.customer, Planted.vault, Planted.jobName, "[job]"] {
                XCTAssertFalse(text.contains(value), "\(contents): \(value)")
            }
        }
        XCTAssertFalse(F.text(try F.fullReport(.reply(threadId: "thread-2", messageId: "message-2"), F.reply))
            .contains(Planted.threadTitle), "the title is made from words this report doesn't have")
    }

    /// With the switch off, nothing from outside a job is left: not what was said, and not what a
    /// turn searched for, even on a day with no jobs.
    func testADayWithoutOtherConversationsHasNoneOfThem() throws {
        let off = ReportContents.day(F.now, otherConversations: false)
        let approval = try F.approval(.settings, off)
        for hasJob in [true, false] {
            var full = try F.full(off)
            var outside = F.conversationTurn
            outside.toolCalls = [.init(name: "web_search", outcome: "completed",
                                       search: .init(query: "outside query", result: "outside result"))]
            full.gathered.details?.traces = hasJob ? [F.jobTurn, outside] : [outside]
            if !hasJob { full.gathered.jobs = [] }
            let report = try XCTUnwrap(F.build(approval, full: full))
            let text = F.text(report)
            for value in ["outside query", "outside result", Planted.threadTitle, "It's in the van."] {
                XCTAssertFalse(text.contains(value), "has a job: \(hasJob), \(value)")
            }
            XCTAssertEqual(report.turnCount, hasJob ? 1 : 0)
            XCTAssertTrue(text.contains("Leaves out: \(ReportFileBuilder.outsideJobsLeftOut)"))
            // The trail stays in whole, and both the file and the switch say so.
            XCTAssertTrue(text.contains(Planted.activity), "has a job: \(hasJob), the trail")
            let trail = "The activity trail is still included, and can mention things from outside jobs."
            XCTAssertTrue(ReportFileBuilder.outsideJobsLeftOut.hasSuffix(trail))
            XCTAssertTrue(ReportWording.otherConversationsNote.hasSuffix(trail))
        }
        let on = F.text(try F.fullReport(.settings, F.day))
        XCTAssertTrue(on.contains(Planted.threadTitle) && on.contains("It's in the van."), "nothing was planted")
        XCTAssertFalse(on.contains("Leaves out:"))
    }

    func testTheRuleForADaysTurns() {
        let turns = [F.conversationTurn]
        XCTAssertEqual(JobTranscriptExport.dayTurns(turns, hasJobs: false, otherConversations: false).count, 0)
        XCTAssertEqual(JobTranscriptExport.dayTurns(turns, hasJobs: false, otherConversations: true).count, 1)
        XCTAssertEqual(JobTranscriptExport.dayTurns(turns, hasJobs: true, otherConversations: false).count, 1)
        XCTAssertEqual(JobTranscriptExport.dayTurns(turns, hasJobs: true, otherConversations: true).count, 1)
    }

    /// Read from real stores, as the app reads them. Before this was fixed, turning the switch off on
    /// a day with no jobs left out what was said, but not its AI turns or what they searched for.
    @MainActor
    func testADayReadFromTheStoresLeavesOutTurnsOutsideJobsToo() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReportPlantedContentTests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions", isDirectory: true))
        let store = ConversationStore(directory: root.appendingPathComponent("conversations", isDirectory: true))
        XCTAssertTrue(sessions.history.isEmpty && !store.isLocked, "this is a day with no jobs")
        let traces = TurnTraceStore(url: nil, clock: { F.now })
        traces.append(F.conversationTurn)

        func gathered(otherConversations: Bool) throws -> JobTranscriptExporter.Gathered {
            let contents = ReportContents.day(F.now, otherConversations: otherConversations)
            return try JobTranscriptExporter.gather(
                XCTUnwrap(contents.scope), options: contents.options, sessions: sessions, store: store,
                traces: traces, environment: .init(), now: F.now, calendar: F.calendar).get()
        }
        func body(otherConversations: Bool) throws -> String {
            let contents = ReportContents.day(F.now, otherConversations: otherConversations)
            let full = ReportFileBuilder.FullReport(gathered: try gathered(otherConversations: otherConversations))
            return F.text(try XCTUnwrap(F.build(try F.approval(.settings, contents), full: full)))
        }
        XCTAssertEqual(try gathered(otherConversations: true).details?.traces.count, 1)
        XCTAssertEqual(try gathered(otherConversations: false).details?.traces.count, 0,
                       "they're left out when they're read, not only when they're printed")
        let on = try body(otherConversations: true)
        for value in ["Other AI turns", Planted.query, Planted.searchResult] {
            XCTAssertTrue(on.contains(value), "nothing was planted: \(value)")
        }
        let off = try body(otherConversations: false)
        for value in ["Other AI turns", Planted.query, Planted.searchResult] {
            XCTAssertFalse(off.contains(value), value)
        }
    }

    // MARK: - Periods, runs and gaps (decision 8)

    private func timeReport(_ period: TechnicalPeriod) throws -> String {
        func event(_ tool: String, daysAgo: Double, run: String, gap: Int? = nil) -> DiagnosticRing.Entry {
            var entry = F.entry(.tools, .toolRun, [F.token(.event, "succeeded"), F.token(.tool, tool)],
                                at: F.now.addingTimeInterval(-daysAgo * 86_400), run: run)
            entry.gapBefore = gap
            return entry
        }
        var technical = F.technical
        technical.events = DiagnosticRing.Snapshot(
            history: [event("get_weather", daysAgo: 8, run: "first"),
                      event("set_timer", daysAgo: 3, run: "second"),
                      // This run began three days ago. Its gap is inside the last day.
                      event("van_stock", daysAgo: 0.5, run: "second", gap: 12)],
            historyProblem: nil, current: [event("web_search", daysAgo: 0, run: "current")], runID: "current")
        technical.crashNotes = [1.0, 48, 24 * 8].map { hours in
            CrashNoteStoreTests.note(at: F.now.addingTimeInterval(-hours * F.hour), build: "\(Int(hours))")
        }
        let approval: ReportApproval
        if case .dayOfCrash(let day) = period {
            approval = try F.approval(.crash(day: day), policy: F.policy(company: true))
        } else {
            approval = try F.approval(.settings, .technical(period))
        }
        return F.text(try XCTUnwrap(F.build(approval, technical: technical)))
    }

    func testTheLastDayMarksEachRunAndGap() throws {
        let text = try timeReport(.lastDay)
        for value in ["tool=van_stock", "tool=web_search", "… 12 earlier events not kept …",
                      "── an earlier run of the app ──", "── this run of the app ──", "── 2027-01-15 ──",
                      "Crashes the phone recorded (1)", "dated 2027-01-15 07:00:00"] {
            XCTAssertTrue(text.contains(value), value)
        }
        for value in ["tool=set_timer", "tool=get_weather"] { XCTAssertFalse(text.contains(value), value) }
        XCTAssertEqual(text.components(separatedBy: "── an earlier run of the app ──").count, 2)
    }

    func testUpToSevenDaysHasEarlierDaysAndNothingOlder() throws {
        let text = try timeReport(.allKept)
        for value in ["tool=set_timer", "tool=van_stock", "tool=web_search", "── 2027-01-12 ──", "── 2027-01-15 ──",
                      "Crashes the phone recorded (2)"] {
            XCTAssertTrue(text.contains(value), value)
        }
        XCTAssertFalse(text.contains("tool=get_weather"), "over 7 days old")
    }

    func testACrashReportCoversItsDayOnly() throws {
        let text = try timeReport(.dayOfCrash(F.now.addingTimeInterval(-3 * 86_400)))
        XCTAssertTrue(text.contains("tool=set_timer"))
        XCTAssertTrue(text.contains("Covers: the day of the crash, from 2027-01-12 00:00 to 2027-01-13 00:00."))
        XCTAssertTrue(text.contains("Crashes the phone recorded (0)"))
        for value in ["tool=van_stock", "tool=web_search", "── 2027-01-12 ──"] { XCTAssertFalse(text.contains(value), value) }
    }

    func testEventsThatCouldntBeReadAreSaid() throws {
        var technical = F.technical
        technical.events.history = []
        technical.events.historyProblem = .unreadable
        let text = F.text(try XCTUnwrap(F.build(try F.approval(.settings), technical: technical)))
        XCTAssertTrue(text.contains("events from earlier runs could not be read yet"))
    }
}
