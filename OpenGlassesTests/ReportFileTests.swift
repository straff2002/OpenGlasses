import XCTest
@testable import OpenGlasses

/// Plan NO — the one file every report is: the same bytes everywhere (check 5), when it can still be
/// sent (check 6), and everything each kind of report has to have (check 9 and P3).
final class ReportFileTests: XCTestCase {

    private typealias F = ReportFixtures

    private func everyReport() throws -> [(name: String, report: SendableReport)] {
        let technical = try F.technicalReport()
        var reports: [(name: String, report: SendableReport)] = [(name: "technical", report: technical)]
        for (name, entry, contents) in F.fullReports {
            reports.append((name: name, report: try F.fullReport(entry, contents)))
        }
        return reports
    }

    // MARK: - The same bytes

    /// The preview rows, the attachment, the shared file, the saved file and the copied text. The
    /// attachment and the saved file are `data` itself. The shared file goes through the export
    /// store, in a throwaway folder.
    @MainActor
    func testEveryCopyIsTheSameBytes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReportFileTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = StagedExportCoordinator(
            channel: .fieldSessionExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "Reports", root: root))

        var long = try F.full(F.day)
        long.gathered.conversations[0] = JobTranscriptExport.Conversation(
            threadId: "thread-2", title: F.Planted.threadTitle,
            lines: (0..<400).map { index in
                JobTranscriptExport.Line(timestamp: F.now.addingTimeInterval(TimeInterval(index - 500)),
                                         speaker: .technician, text: "line \(index) — ā ü 漢字\r\nand another",
                                         imageAttached: false)
            })
        let longDay = try XCTUnwrap(F.build(try F.approval(.settings, F.day), full: long))
        XCTAssertGreaterThan(F.text(longDay).count, 12_000)

        var manyEvents = F.technical
        manyEvents.events.current = (0..<400).map { index in
            F.entry(.tools, .toolRun, [F.token(.event, "succeeded"), F.token(.tool, "web_search")],
                    at: F.now.addingTimeInterval(TimeInterval(index - 500)), run: "current")
        }
        let longTechnical = try XCTUnwrap(F.build(try F.approval(.settings), technical: manyEvents))
        XCTAssertGreaterThan(F.text(longTechnical).count, 12_000)

        var reports = try everyReport()
        reports.append((name: "long day", report: longDay))
        reports.append((name: "long technical", report: longTechnical))
        for (name, report) in reports {
            XCTAssertEqual(Data(report.rows.joined(separator: "\n").utf8), report.data, name)
            XCTAssertEqual(String(decoding: report.data, as: UTF8.self).components(separatedBy: "\n").count,
                           report.rows.count, name)
            let lease = try coordinator.makeLease(data: report.data, fileExtension: "txt",
                                                  displayName: report.fileName, fallbackName: "report.txt")
            XCTAssertEqual(try Data(contentsOf: lease.fileURL), report.data, name)
            XCTAssertEqual(lease.displayName, report.fileName, "\(name): nothing in the name had to change")
            coordinator.release(lease)
            if report.contents.isTechnical {
                XCTAssertEqual(report.textToCopy.map { Data($0.utf8) }, report.data, name)
            } else {
                XCTAssertNil(report.textToCopy, "\(name): only technical details can be copied")
            }
        }
        XCTAssertTrue(longDay.rows.contains { $0.contains("line 399 — ā ü 漢字") }, "nothing is cut")
    }

    // MARK: - Titles and order

    func testTitlesAndFileNames() throws {
        let expected: [String: (title: String, fileName: String)] = [
            "technical": ("Technical report — 2027-01-15 08:00", "Technical report 2027-01-15 0800.txt"),
            "reply": ("Reported reply — 2027-01-15 07:55", "Reported reply 2027-01-15 0755.txt"),
            "conversation": ("Conversation report — 2027-01-15 07:54", "Conversation report 2027-01-15 0754.txt"),
            "day": ("Report — 2027-01-15", "Report 2027-01-15.txt"),
            "job": ("Report — Job 90417 — 2027-01-15", "Report Job 90417 2027-01-15.txt"),
            "crash": ("Crash report — 2027-01-15", "Crash report 2027-01-15.txt"),
        ]
        let reports = try everyReport()
        XCTAssertEqual(Set(reports.map { $0.name }), Set(expected.keys))
        for (name, report) in reports {
            XCTAssertEqual(report.title, expected[name]?.title)
            XCTAssertEqual(report.fileName, expected[name]?.fileName)
            XCTAssertEqual(report.rows.first, "Avenkin — \(report.title)")
            for planted in F.Planted.all where !(name == "job" && planted == F.Planted.jobNumber) {
                XCTAssertFalse(report.title.contains(planted) || report.fileName.contains(planted), "\(name): \(planted)")
            }
        }
        let crash = try XCTUnwrap(F.build(try F.approval(.crash(day: F.now), policy: F.policy(company: true))))
        XCTAssertEqual(crash.title, "Crash report — 2027-01-15")
    }

    /// Someone types or says a job's number, so it could be a name.
    func testAJobsNumberIsOnlyUsedWhenItLooksLikeOne() throws {
        for number in ["1005", "JOB-90417", "WO_1234", "2027.01.15", "A1", "7"] {
            XCTAssertEqual(ReportFileBuilder.jobNumber("Job \(number)"), number)
        }
        for name in ["Moana", "Moana1", "Moana 12", "12 Example Terrace", "Hall boiler", "Rangi-1", "AB1", "../1", "1/2", "",
                     "\(String(repeating: "1", count: 21))", "1\n"] {
            XCTAssertNil(ReportFileBuilder.jobNumber("Job \(name)"), name)
        }
        XCTAssertNil(ReportFileBuilder.jobNumber(JobTabModel.noJobNumber))

        var full = try F.full(F.job)
        let named = JobTranscriptExport.Job(
            sessionId: "job-1", jobNumber: "Job \(F.Planted.customer)", vaultName: "Manuals", equipment: nil,
            outcome: "Resolved", startedAt: F.now, endedAt: F.now, threadId: nil, source: .nothing, lines: [])
        full.gathered.jobs = [named]
        let report = try XCTUnwrap(F.build(try F.approval(.pastJob(sessionId: "job-1"), F.job), full: full))
        XCTAssertTrue(F.text(report).contains("Job \(F.Planted.customer)"), "its heading in the file still has it")
        XCTAssertEqual(report.title, "Report — a job — 2027-01-15")
        XCTAssertEqual(report.fileName, "Report a job 2027-01-15.txt")

        // Nor is one the maskers change in the file.
        var taxNumber = try F.full(F.job)
        taxNumber.gathered.jobs = [JobTranscriptExport.Job(
            sessionId: "job-1", jobNumber: "Job 12-345-678", vaultName: "Manuals", equipment: nil,
            outcome: "Resolved", startedAt: F.now, endedAt: F.now, threadId: nil, source: .nothing, lines: [])]
        let masked = try XCTUnwrap(F.build(try F.approval(.pastJob(sessionId: "job-1"), F.job), full: taxNumber))
        XCTAssertFalse(F.text(masked).contains("12-345-678"))
        XCTAssertEqual(masked.title, "Report — a job — 2027-01-15")
    }

    /// §5's order, in every report.
    func testEverySectionIsInThePlansOrder() throws {
        let technical = ["Avenkin — ", "Exported ", "App 2026.12 (809)", "Covers: ", "This phone", "Self-test",
                         "Crashes the phone recorded (1)", "App events ("]
        let extras = ["More about this phone", "App events with their names ("]
        let expected: [String: [String]] = [
            "technical": technical,
            "reply": technical + extras,
            "conversation": technical + extras,
            "job": technical + extras + ["Debug log ("],
            "day": technical + extras + ["Activity trail (", "Debug log ("],
            "crash": technical + extras + ["Activity trail (", "Debug log ("],
        ]
        for (name, report) in try everyReport() {
            let headings = try XCTUnwrap(expected[name])
            let places = headings.map { heading in report.rows.firstIndex { $0.hasPrefix(heading) } ?? -1 }
            XCTAssertEqual(places, places.sorted(), "\(name): \(headings)")
            XCTAssertFalse(places.contains(-1), "\(name): \(places)")
            if let asked = report.rows.firstIndex(where: { $0.contains("AI turn answered") }) {
                XCTAssertGreaterThan(asked, places[3], name)
                XCTAssertLessThan(asked, places[4], name)
            } else {
                XCTAssertEqual(name, "technical")
            }
            XCTAssertEqual(report.rows.contains("Activity trail (1)"), headings.contains("Activity trail ("), name)
            XCTAssertEqual(report.rows.contains("Debug log (newest 2)"), headings.contains("Debug log ("), name)
        }
    }

    /// The pattern is read from `Scripts/symbolicate-crash-report.sh` itself.
    func testTheCrashScriptCanReadEveryReport() throws {
        let script = try String(contentsOf: F.sources.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/symbolicate-crash-report.sh"), encoding: .utf8)
        let line = try XCTUnwrap(script.components(separatedBy: "\n").first { $0.hasPrefix("frame_pattern='") })
        let pattern = String(line.dropFirst("frame_pattern='".count).dropLast())
            .replacingOccurrences(of: "[[:space:]]", with: "[ \\t]")
            .replacingOccurrences(of: "[^[:space:]]", with: "[^ \\t]")
        for (name, report) in try everyReport() {
            let frames = report.rows.filter { $0.range(of: pattern, options: .regularExpression) != nil }
            XCTAssertEqual(frames, ["     0  OpenGlasses  9F8E7D6C-5B4A-3928-1716-151413121110  +0x18000"], name)
        }
    }

    // MARK: - Masking

    func testTheWholeFileIsMaskedAndWhatWasMaskedIsRecorded() throws {
        let saved = "plover-quartz-lantern"
        let linkToken = "CANARY-" + "SECRET"
        var full = try F.full(F.day)
        full.gathered.details?.debugLog = ["opened https://example.test/?token=\(linkToken)"]
        full.phoneGroups.append(["Mode: \(saved)"])
        full.gathered.from = "From \(saved)"
        let approval = try F.approval(.settings, F.day)

        let unmasked = try XCTUnwrap(F.build(approval, full: full))
        XCTAssertTrue(F.text(unmasked).contains(saved), "nothing was planted")
        XCTAssertFalse(F.text(unmasked).contains(linkToken))

        let report = try XCTUnwrap(F.build(approval, full: full, secrets: [saved]))
        XCTAssertFalse(F.text(report).contains(saved))
        XCTAssertFalse(F.text(report).contains(linkToken))
        XCTAssertTrue(F.text(report).contains("token=***"), "`LogRedaction` goes over it last")
        XCTAssertTrue(report.masked.contains("configured_secret"))
        XCTAssertTrue(report.masked.contains(ReportFileBuilder.linkTokenKind))
        XCTAssertEqual(try F.fullReport(.settings, F.day).masked, [], "nothing to mask, so nothing is claimed")

        // Technical details too: here, the saved value is the phone's model.
        let technical = try XCTUnwrap(F.build(try F.approval(.settings), secrets: ["iPhone18,1"]))
        XCTAssertFalse(F.text(technical).contains("iPhone18,1"))
        XCTAssertEqual(technical.masked, ["configured_secret"])
    }

    // MARK: - Late builds and changed phones

    /// What a build is for. It's equal only when everything chosen and every rule is.
    private typealias Build = CurrentReportBuild<ReportApproval, SendableReport>

    func testALateBuildNeverReplacesANewerOne() throws {
        let replyApproval = try F.approval(.reply(threadId: "thread-2", messageId: "message-2"))
        let talkApproval = try F.approval(.reply(threadId: "thread-2", messageId: "message-2"), F.conversation)
        let reply = try XCTUnwrap(F.build(replyApproval, full: try F.full(F.reply)))
        let talk = try XCTUnwrap(F.build(talkApproval, full: try F.full(F.conversation)))
        for cancelled in [true, false] {
            var build = Build()
            build.start()
            XCTAssertTrue(build.finish(reply, for: replyApproval, current: replyApproval, cancelled: false))
            XCTAssertFalse(build.finish(talk, for: talkApproval, current: replyApproval, cancelled: cancelled))
            XCTAssertEqual(build.value(for: replyApproval)?.data, reply.data)
            XCTAssertNil(build.value(for: talkApproval))
        }
        // The same choices for someone else, or on a phone that has changed, are another build.
        let company = F.policy(company: true, email: F.support)
        let toSupport = try F.approval(.settings, policy: company)
        let selection = try XCTUnwrap(company.open(.settings))
        let toDeveloper = try XCTUnwrap(company.approve(
            try XCTUnwrap(company.choosing(.developer(F.developer), for: selection))))
        XCTAssertNotEqual(toSupport, toDeveloper)
        let changed = try F.approval(.settings, policy: F.policy(company: true, email: F.support, office: [F.office]))
        XCTAssertEqual(changed.selection, toSupport.selection)
        XCTAssertNotEqual(changed, toSupport)
    }

    func testAnyChangeToThePhoneOrItsAddressesMeansItIsMadeAgain() throws {
        let kept: Set<UUID> = [F.jobTurn.id, F.conversationTurn.id]
        let before = F.policy(email: F.support, office: [F.office], contacts: ["lead@northbridge.example"])
        let changes: [(name: String, policy: ReportPolicy)] = [
            ("a company phone", F.policy(company: true, email: F.support, office: [F.office],
                                         contacts: ["lead@northbridge.example"])),
            ("Medical Compliance", F.policy(medical: true, email: F.support, office: [F.office],
                                            contacts: ["lead@northbridge.example"])),
            ("the support email", F.policy(email: "new@northbridge.example", office: [F.office],
                                           contacts: ["lead@northbridge.example"])),
            ("the office", F.policy(email: F.support, contacts: ["lead@northbridge.example"])),
            ("the pilot contacts", F.policy(email: F.support, office: [F.office],
                                            contacts: ["other@northbridge.example"])),
        ]
        let day = try XCTUnwrap(F.build(try F.approval(.settings, F.day, policy: before), full: try F.full(F.day)))
        let pilot = try XCTUnwrap(F.build(try F.approval(.pilot(day: F.now), policy: before), full: try F.full(F.day)))
        for report in [day, pilot, try F.technicalReport(before)] {
            XCTAssertTrue(report.maySend(under: before, keptTurns: kept))
            for (name, after) in changes {
                XCTAssertFalse(report.maySend(under: after, keptTurns: kept), name)
            }
        }
        XCTAssertEqual(pilot.addresses, ["lead@northbridge.example"])
        XCTAssertEqual(pilot.title, "Report — 2027-01-15")
    }

    /// *Delete AI Turn Records* after the preview.
    func testDeletingAITurnRecordsMeansAReportWithThemIsMadeAgain() throws {
        let policy = F.policy()
        let both: Set<UUID> = [F.jobTurn.id, F.conversationTurn.id]
        for (name, report) in try everyReport() {
            XCTAssertTrue(report.maySend(under: policy, keptTurns: both), name)
            XCTAssertTrue(report.maySend(under: policy, keptTurns: both.union([UUID()])), "\(name): a newer turn")
            XCTAssertEqual(report.maySend(under: policy, keptTurns: []), name == "technical", name)
        }
        let job = try F.fullReport(.pastJob(sessionId: "job-1"), F.job)
        XCTAssertTrue(job.maySend(under: policy, keptTurns: [F.jobTurn.id]), "the other turn isn't in it")
        XCTAssertFalse(job.maySend(under: policy, keptTurns: [F.conversationTurn.id]))
    }

    /// A finished report keeps what it was made from.
    func testAReportHoldsTheChoicesItWasMadeFrom() throws {
        let policy = F.policy(company: true, email: F.support)
        let approval = try F.approval(.day(F.now), policy: policy)
        let report = try XCTUnwrap(F.build(approval, full: try F.full(F.day)))
        XCTAssertEqual(report.approval, approval)
        XCTAssertEqual(report.contents, F.day)
        XCTAssertEqual(report.addresses, [F.support])
        XCTAssertEqual([report.jobCount, report.lineCount, report.turnCount, report.failedTurnCount], [1, 4, 2, 0])
    }

    // MARK: - Kept behaviour (check 9)

    func testEachWayInOpensOnItsOwnReport() throws {
        let policy = F.policy()
        XCTAssertEqual(policy.open(.reply(threadId: "t", messageId: "m"))?.contents,
                       .reply(threadId: "t", messageId: "m"))
        XCTAssertEqual(policy.open(.failedTurn(threadId: "t", day: F.now))?.contents, .conversation(threadId: "t"))
        XCTAssertEqual(policy.open(.failedTurn(threadId: nil, day: F.now))?.contents, F.day)
        XCTAssertEqual(policy.open(.day(F.now))?.contents, F.day)
        XCTAssertEqual(policy.open(.pastJob(sessionId: "j"))?.contents, .job(sessionId: "j"))
        XCTAssertEqual(policy.open(.settings)?.contents, .technical(.lastDay))
    }

    /// Each kind of report reads its own scope, with its AI turns and records. Only a day can have
    /// conversations from outside jobs. Technical details have no scope, so there's nothing to read
    /// or unlock.
    func testEachContentsReadsOnlyItsOwnScope() {
        let expected: [(contents: ReportContents, scope: JobTranscriptExport.Scope, others: Bool)] = [
            (F.reply, .reply(threadId: "thread-2", messageId: "message-2"), false),
            (F.conversation, .conversation(threadId: "thread-2"), false),
            (F.day, .day(F.now), true),
            (.day(F.now, otherConversations: false), .day(F.now), false),
            (F.job, .job(sessionId: "job-1"), false),
        ]
        for (contents, scope, others) in expected {
            XCTAssertEqual(contents.scope, scope)
            XCTAssertTrue(contents.options.troubleshooting, "\(contents)")
            XCTAssertEqual(contents.options.otherConversations, others, "\(contents)")
        }
        for period in [TechnicalPeriod.lastDay, .allKept, .dayOfCrash(F.now)] {
            XCTAssertNil(ReportContents.technical(period).scope)
        }
    }

    /// A book's text is left out when a turn is recorded (Plan NI, `FieldToolReportTests`). The
    /// file still says how much was, and still has the note about it at the top.
    func testTheFileStillSaysABooksTextWasLeftOut() throws {
        var full = try F.full(F.job)
        var turn = F.jobTurn
        let evidence = TurnTimeline.ToolEvidence(arguments: [(name: "table", value: "Table 4")],
                                                 returned: .bookTextLeftOut("Table 4, row 2", leftOut: 30))
        turn.toolCalls = [.init(name: "table_lookup", outcome: "completed", detail: evidence)]
        full.gathered.details?.traces = [turn]
        let text = F.text(try XCTUnwrap(F.build(try F.approval(.pastJob(sessionId: "job-1"), F.job), full: full)))
        XCTAssertTrue(text.contains("with the book's own text left out (30 characters"))
        XCTAssertTrue(text.contains("Table 4, row 2"))
        XCTAssertTrue(text.contains(JobTranscriptExport.fieldToolsSentence))
    }

    // MARK: - What each kind of report has (written out in `ReportExpectedText`)

    /// The lines that say something: no blank lines or rules.
    private func contentLines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").filter { line in
            !line.allSatisfy { $0 == "=" || $0 == "-" }
        }
    }

    /// Each of the expected lines the report has fewer of.
    private func missing(_ expected: String, from report: String) -> [String] {
        var left: [String: Int] = [:]
        for line in report.components(separatedBy: "\n") { left[line, default: 0] += 1 }
        return contentLines(expected).filter { line in
            let count = left[line, default: 0]
            left[line] = count - 1
            return count <= 0
        }
    }

    func testEveryFullReportHasEverythingItShould() throws {
        XCTAssertEqual(Set(ReportExpectedText.fullReports.keys), Set(F.fullReports.map { $0.name }))
        for (name, entry, contents) in F.fullReports {
            let expected = try XCTUnwrap(ReportExpectedText.fullReports[name]).text
            XCTAssertGreaterThan(contentLines(expected).count, 30, name)
            XCTAssertEqual(missing(expected, from: F.text(try F.fullReport(entry, contents))), [], name)
        }
    }

    /// The check fails when any one of those lines is dropped.
    func testTheCheckFindsADroppedLine() throws {
        for (name, entry, contents) in F.fullReports {
            let expected = try XCTUnwrap(ReportExpectedText.fullReports[name]).text
            let report = F.text(try F.fullReport(entry, contents)).components(separatedBy: "\n")
            for line in Set(contentLines(expected)) {
                let without = report.filter { $0 != line }.joined(separator: "\n")
                XCTAssertTrue(missing(expected, from: without).contains(line), "\(name): \(line)")
            }
            // One of two that are the same counts too.
            let twice = expected + "\nsaid twice\nsaid twice\n"
            XCTAssertEqual(missing(twice, from: report.joined(separator: "\n") + "\nsaid twice"), ["said twice"], name)
        }
    }

    /// What the file says about itself, then exactly what was asked for, then the phone. Nothing
    /// else is between them.
    func testWhatWasAskedForIsExactlyThat() throws {
        let rule = String(repeating: "=", count: 60)
        for (name, entry, contents) in F.fullReports {
            let expected = try XCTUnwrap(ReportExpectedText.fullReports[name])
            XCTAssertGreaterThan(expected.asked.count, 200, name)
            let block = expected.opening + "\n" + expected.asked + "\n\n" + rule + "\nThis phone\n"
            XCTAssertEqual(F.text(try F.fullReport(entry, contents)).components(separatedBy: block).count, 2, name)
        }
    }

    /// Each value left out of one report is in another, so a report that has it would be noticed.
    func testEveryFullReportLeavesOutWhatItShould() throws {
        var texts: [String: String] = [:]
        for (name, entry, contents) in F.fullReports {
            texts[name] = F.text(try F.fullReport(entry, contents))
        }
        for (name, text) in texts {
            let leavesOut = try XCTUnwrap(ReportExpectedText.fullReports[name]).leavesOut.flatMap { $0 }
            XCTAssertGreaterThan(leavesOut.count, 4, name)
            for value in leavesOut {
                XCTAssertFalse(text.contains(value), "\(name): \(value)")
                XCTAssertTrue(texts.values.contains { $0.contains(value) }, "nothing was planted: \(value)")
            }
            for value in F.Planted.onlyAtTheirSource { XCTAssertFalse(text.contains(value), "\(name): \(value)") }
        }
    }

    func testTechnicalDetailsHaveEverythingTheyShouldAndNothingElses() throws {
        let company = F.policy(company: true)
        let reports: [(name: String, report: SendableReport?, crash: String)] = [
            ("last day", F.build(try F.approval(.settings)), ReportExpectedText.crashWithItsDate),
            ("all kept", F.build(try F.approval(.settings, .technical(.allKept))), ReportExpectedText.crashWithItsDate),
            ("crash", F.build(try F.approval(.crash(day: F.now), policy: company)), ReportExpectedText.crashOnItsDay),
        ]
        let day = F.text(try F.fullReport(.settings, F.day))
        for (name, made, crash) in reports {
            let report = try XCTUnwrap(made, name)
            let expected = ReportExpectedText.technical + [crash]
            XCTAssertEqual(missing(expected.joined(separator: "\n"), from: F.text(report)), [], name)
            for value in ReportExpectedText.notInTechnical {
                XCTAssertFalse(F.text(report).contains(value), "\(name): \(value)")
                XCTAssertTrue(day.contains(value), "nothing was planted: \(value)")
            }
        }
    }

    /// Every kind of phone line is handed to a full report, whether or not the technical section has
    /// it (a source check on what the app hands over).
    func testEveryPhoneLineIsHandedToAFullReport() throws {
        let source = try F.source("App/ReportGathering.swift")
        XCTAssertTrue(source.contains("return SupportPhoneLine.allCases.map { line in"))
        XCTAssertTrue(source.contains("phoneLines(for: line, app: app, storefront: storefront, technicalOnly: false)"))

        var full = try F.full(F.day)
        full.phoneGroups.append(["A line added later: yes"])
        let text = F.text(try XCTUnwrap(F.build(try F.approval(.settings, F.day), full: full)))
        XCTAssertTrue(text.contains("A line added later: yes"))
        // One the technical section has already isn't printed twice.
        XCTAssertEqual(text.components(separatedBy: "\nSystem: iOS 27.0\n").count, 2)
    }
}
