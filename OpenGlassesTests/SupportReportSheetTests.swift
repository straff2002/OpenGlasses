import XCTest
@testable import OpenGlasses

/// Plan NO P0 — the support report sheet: which build it shows, the whole file, and the checks
/// before anything is sent. The rules are run. The live screen isn't, so the last part reads its
/// source, and says so.
final class SupportReportSheetTests: XCTestCase {

    private typealias Build = CurrentReportBuild<SupportReportBuildKey, String>

    private let reply = SupportReportBuildKey(scope: .reply(threadId: "t", messageId: "m"),
                                              options: .init(troubleshooting: true))
    private let conversation = SupportReportBuildKey(scope: .conversation(threadId: "t"),
                                                     options: .init(troubleshooting: true))

    // MARK: - Late builds

    func testAnOlderBuildFinishingLastChangesNothing() {
        // The conversation was chosen and its build began. Then the choice went back to the reply.
        for cancelled in [true, false] {
            var build = Build()
            build.start()
            XCTAssertTrue(build.finish("the reply", for: reply, current: reply, cancelled: false))
            XCTAssertFalse(build.finish("the whole conversation", for: conversation, current: reply, cancelled: cancelled))
            XCTAssertEqual(build.value(for: reply), "the reply")
            XCTAssertNil(build.value(for: conversation))
        }
    }

    func testAnOlderBuildFinishingFirstIsNotShownWhileTheNewerOneRuns() {
        var build = Build()
        build.start()
        XCTAssertFalse(build.finish("the whole conversation", for: conversation, current: reply, cancelled: false))
        XCTAssertNil(build.value(for: reply))
        XCTAssertTrue(build.finish("the reply", for: reply, current: reply, cancelled: false))
        XCTAssertEqual(build.value(for: reply), "the reply")
    }

    /// Back to the same choice: the first build was cancelled, so only the new one counts.
    func testACancelledBuildIsDroppedEvenForTheCurrentChoice() {
        var build = Build()
        build.start()
        XCTAssertFalse(build.finish("stale", for: reply, current: reply, cancelled: true))
        XCTAssertNil(build.value(for: reply))
    }

    /// A finished report can't be shown or sent under a choice it wasn't made for, even before the
    /// next build has begun.
    func testAFinishedReportIsOnlyForItsOwnChoice() {
        var build = Build()
        build.finish("the reply", for: reply, current: reply, cancelled: false)
        XCTAssertNil(build.value(for: conversation))
        var options = reply.options
        options.technicalOnly = true
        XCTAssertNil(build.value(for: .init(scope: reply.scope, options: options)))
        XCTAssertNil(build.value(for: .init(scope: reply.scope, options: reply.options, attempt: 1)),
                     "made again for changed settings is another build")
        build.start()
        XCTAssertNil(build.value(for: reply), "nothing can be sent while a build runs")
    }

    // MARK: - The whole file

    func testThePreviewIsTheWholeFileLineForLine() {
        let body = (1...600).map { $0 % 50 == 0 ? "" : "line \($0): " + String(repeating: "x", count: 40) }
            .joined(separator: "\n") + "\n"
        XCTAssertGreaterThan(body.count, 12_000)
        let document = JobTranscriptExport.Document(title: "Support report", displayName: "report.txt", body: body,
                                                    jobCount: 1, lineCount: 1)
        let report = BuiltSupportReport(request: .named(.day(Date(timeIntervalSince1970: 1_800_000_000))),
                                        document: document, delivery: .init(recipients: [], contents: .normal))
        XCTAssertEqual(report.lines.joined(separator: "\n"), document.body)
        XCTAssertEqual(report.lines.count, 601)
        XCTAssertTrue(report.lines.contains { $0.hasPrefix("line 599:") })
    }

    @MainActor
    func testTheSharedFileIsThePreviewedText() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SupportReportSheetTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = StagedExportCoordinator(
            channel: .fieldSessionExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "Reports", root: root))
        let document = JobTranscriptExport.Document(
            title: "Support report", displayName: "report.txt",
            body: String(repeating: "a line of the report — ā\n", count: 800), jobCount: 0, lineCount: 0)
        let lease = try JobTranscriptExporter.lease(for: document, coordinator: coordinator)
        let report = BuiltSupportReport(request: .named(.day(Date())), document: document,
                                        delivery: .init(recipients: [], contents: .normal))
        XCTAssertEqual(try Data(contentsOf: lease.fileURL), Data(report.lines.joined(separator: "\n").utf8))
        coordinator.release(lease)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.fileURL.path))
    }

    // MARK: - The screen (source checks: nothing here runs it)

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App").appendingPathComponent(path), encoding: .utf8)
    }

    private func sheet() throws -> String {
        let text = try Self.source("Views/SupportReportViews.swift")
        let start = try XCTUnwrap(text.range(of: "struct SupportReportSheet: View"))
        let end = try XCTUnwrap(text.range(of: "struct ReplyReportSheetHost", range: start.upperBound..<text.endIndex))
        return String(text[start.lowerBound..<end.lowerBound])
    }

    private func body(of function: String, in text: String) throws -> String {
        let start = try XCTUnwrap(text.range(of: function), function)
        let end = try XCTUnwrap(text.range(of: "\n    }\n", range: start.upperBound..<text.endIndex), function)
        return String(text[start.lowerBound..<end.lowerBound])
    }

    func testTheSheetShowsEveryLineLazilyAndCutsNothing() throws {
        let sheet = try sheet()
        XCTAssertTrue(sheet.contains("LazyVStack"))
        XCTAssertTrue(sheet.contains("ForEach(report.lines.indices, id: \\.self)"))
        for cut in ["previewLimit", "12_000", ".prefix(", "components(separatedBy"] {
            XCTAssertFalse(sheet.contains(cut), cut)
        }
    }

    /// Email and Share both check the rules first, and neither has another way to a recipient.
    func testEmailAndShareCheckTheRulesAndUseThisReportsRecipients() throws {
        let sheet = try sheet()
        for function in ["private func email() {", "private func shareReport() {"] {
            let body = try body(of: function, in: sheet)
            XCTAssertTrue(body.contains("guard let report = reportToSend() else { return }"), function)
        }
        let check = try body(of: "private func reportToSend()", in: sheet)
        XCTAssertTrue(check.contains("build.value(for: buildKey)"))
        XCTAssertTrue(check.contains("guard appState.maySend(report) else"))
        XCTAssertTrue(check.contains("request = request.under(appState.reportAddressRules)"))
        XCTAssertTrue(check.contains("return nil"))
        XCTAssertFalse(sheet.contains("supportReportRecipient"))
        XCTAssertTrue(sheet.contains("recipients: item.report.delivery.recipients"))
        XCTAssertTrue(sheet.contains(".sharedInstead(recipients: report.delivery.recipients)"))
        XCTAssertTrue(sheet.contains("Your report settings changed, so the report was made again. Check it, then send it."))
        XCTAssertEqual(sheet.components(separatedBy: "MailItem(").count, 2, "Mail opens from one place")
        XCTAssertEqual(sheet.components(separatedBy: "JobTranscriptExporter.lease(").count, 2, "so does the file")
    }

    func testMailOpensFromAValueAndClosingReleasesTheFile() throws {
        let sheet = try sheet()
        XCTAssertTrue(sheet.contains(".sheet(item: $mail)"))
        XCTAssertFalse(sheet.contains("isPresented: $showingMail"))
        XCTAssertTrue(sheet.contains(".onDisappear { releaseLease() }"))
        XCTAssertTrue(try body(of: "private func releaseLease()", in: sheet).contains(".release(lease)"))
        XCTAssertTrue(sheet.contains("build.finish(result, for: key, current: buildKey, cancelled: cancelled)"))
        XCTAssertTrue(sheet.contains("request.recipients = report.request.recipients"),
                      "a contact taken out during a build stays out")
    }

    /// The preview, the attachment and the shared file are all `document.body`.
    func testEveryCopyIsTheSameText() throws {
        let views = try Self.source("Views/SupportReportViews.swift")
        XCTAssertTrue(views.contains("controller.addAttachmentData(Data(document.body.utf8)"))
        XCTAssertTrue(try Self.source("SupportReporting.swift")
            .contains(#"lines = document.body.components(separatedBy: "\n")"#))
    }

    /// Technical details have no conversations, so "0 jobs · 0 lines" would read as something
    /// missing.
    func testTechnicalDetailsHaveTheirOwnSummary() throws {
        let summary = try body(of: "private func summary(_ report: BuiltSupportReport)", in: sheet())
        let first = try XCTUnwrap(summary.split(separator: "\n").dropFirst().first)
        XCTAssertTrue(first.contains("if report.request.options.technicalOnly { return technicalContents }"))
    }

    /// The rules are read after everything that can wait, so they're the ones the file and its
    /// address are made under. Conversations are only unlocked for a report that has them.
    func testTheRulesAreReadLastAndTechnicalDetailsNeverUnlock() throws {
        let build = try body(of: "func buildSupportReport(", in: Self.source("SupportReporting.swift"))
        let lastWait = try XCTUnwrap(build.range(of: "await ", options: .backwards))
        let rules = try XCTUnwrap(build.range(of: "let rules = reportAddressRules"))
        XCTAssertLessThan(lastWait.lowerBound, rules.lowerBound)
        XCTAssertEqual(build.components(separatedBy: "pilotIsCurrent(request)").count, 3, "checked before and after the waits")
        XCTAssertTrue(build.contains(
            "if conversationStore.isLocked && !request.under(reportAddressRules).options.technicalOnly"))
    }

    /// Every live report gets its rules from one place, so none can leave Medical Compliance or the
    /// kind of phone out.
    func testOnlyOnePlaceReadsTheLiveRules() throws {
        let reporting = try Self.source("SupportReporting.swift")
        XCTAssertTrue(reporting.contains("""
            ReportAddressRules(companyPhone: isOrganisationPhone, medicalCompliance: Config.hipaaMode,
            """.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertTrue(reporting.contains("var isOrganisationPhone: Bool { ReportPhone.current.isCompany }"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        var resolvers: [String] = []
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) where path.hasSuffix(".swift") {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            if text.contains("SupportReportRecipient.resolve(") || text.contains("CrashReportRoute.resolve(") {
                resolvers.append(path)
            }
        }
        XCTAssertEqual(resolvers, ["Services/Diagnostics/ReportAddressRules.swift"])
    }
}
