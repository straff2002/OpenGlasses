import XCTest
@testable import OpenGlasses

/// Plan NO P3 — there's one report builder and one sender, and nothing can add a second of either.
/// All of it reads the app's source, without comment lines, and each rule is also shown to find a
/// planted mistake.
///
/// A second builder needs a report's own pieces: the approved builder, its facts and stores, or the
/// parts that print them. A second sender needs the report, or an address reports go to. Each of
/// those is only used in the places listed here, and a new type named like an old one fails too.
/// `ReportWaysInGuardTests` covers Mail, the share sheet, the file picker and the clipboard, and
/// `TechnicalReportGuardTests` who can make a report.
///
/// *Transcript*, customers' job reports, work orders, stock, safety, office sync and clinical
/// exports aren't reports, and use none of these pieces.
final class ReportOneRouteGuardTests: XCTestCase {

    private typealias F = ReportFixtures

    private static let gathering = "App/ReportGathering.swift"
    private static let reporting = "App/SupportReporting.swift"
    private static let phoneLines = "App/SupportPhoneLines.swift"
    private static let app = "App/OpenGlassesApp.swift"
    private static let settings = "App/Views/DiagnosticsSupportView.swift"
    private static let screen = "App/Views/ReportScreen.swift"
    private static let builder = "Services/Diagnostics/ReportFile.swift"
    private static let model = "Services/Diagnostics/ReportScreenModel.swift"
    private static let policy = "Services/Diagnostics/ReportPolicy.swift"
    private static let rules = "Services/Diagnostics/ReportAddressRules.swift"
    private static let technical = "Services/Diagnostics/TechnicalReport.swift"
    private static let ring = "Services/Diagnostics/DiagnosticRing.swift"
    private static let transcript = "Services/FieldAssist/Job/JobTranscriptExport.swift"
    private static let registry = "Services/Privacy/DataStoreRegistry.swift"
    /// Made-up data for the UI tests, in Debug builds only.
    private static let fixture = "Utils/UITestReportScreen.swift"

    private struct Piece {
        let text: String
        /// Each file that uses it, and how many times.
        let places: [String: Int]
        init(_ text: String, _ places: [String: Int]) {
            self.text = text
            self.places = places
        }
    }

    /// Making a report, and printing its parts.
    private static let makes: [Piece] = [
        Piece("SendableReport(", [builder: 1]),
        Piece("ReportFileBuilder.build(", [model: 1]),
        Piece("ReportFileBuilder.FullReport(", [gathering: 1, fixture: 1]),
        Piece("TechnicalReport(", [gathering: 1, fixture: 1]),
        Piece("technicalReport(", [gathering: 2]),
        Piece("reportParts(", [gathering: 2]),
        Piece("fullReportPhoneGroups(", [gathering: 2]),
        Piece("phoneLines(for", [gathering: 1, phoneLines: 1]),
        Piece("supportEnvironment(", [gathering: 1, reporting: 1]),
        Piece("JobTranscriptExporter.gather(", [gathering: 1]),
        Piece("JobTranscriptExport.said(", [builder: 1]),
        Piece("JobTranscriptExport.openings(", [builder: 1]),
        Piece("JobTranscriptExport.activitySection(", [builder: 1]),
        Piece("JobTranscriptExport.debugLogSection(", [builder: 2]),
        Piece("JobTranscriptExport.heading(", [builder: 2, technical: 4]),
        Piece("JobTranscriptExport.render(", [:]),
        Piece("CrashReportSection.", [technical: 1]),
        Piece("TechnicalEventLine.safeLine(", [technical: 2]),
        Piece("DiagnosticRing.timeline(", [technical: 1]),
        Piece("troubleshooting: true", [builder: 2]),
        Piece("\"Technical report\"", [builder: 1]),
        Piece("\"Crash report\"", [builder: 2]),
        Piece("\"Conversation report\"", [builder: 1]),
        Piece("\"Reported reply\"", [builder: 1, transcript: 1]),
        // *Transcript*, which isn't a report. It's made, and its file written, in one place.
        Piece("JobTranscriptExporter.document(", [app: 1]),
        Piece("JobTranscriptExport.document(", [transcript: 1]),
        Piece("JobTranscriptExporter.lease(", [app: 1]),
    ]

    /// Reading what a report is made from, which only `gathering` does, with `reporting` giving it
    /// the debug log. Everywhere else records, counts or deletes, chooses days, or offers the crash
    /// banner. The Developer panel shows the debug log, and its *Copy Log* stays a developer tool.
    private static let reads: [Piece] = [
        Piece("DiagnosticRing.shared", [app: 3, gathering: 1, registry: 1]),
        Piece("DiagnosticBreadcrumbStore(", [ring: 1]),
        Piece("CrashNoteStore.shared", [gathering: 1, reporting: 2, ring: 1, registry: 1]),
        Piece("LastScreensStore.shared", [app: 2, gathering: 1, ring: 1, "App/Views/Components/OGDesign.swift": 2]),
        Piece("TurnTraceStore.shared", [app: 1, gathering: 1, reporting: 2, settings: 1, registry: 1]),
        Piece("selfTestOutcomes", [app: 1, gathering: 1, settings: 1]),
        Piece("reportSupportLines", [phoneLines: 1, "Services/FieldAssist/ReportIdentity.swift": 1]),
        Piece("debugEvents", [app: 5, reporting: 1, "App/Views/DeveloperPanelView.swift": 4]),
    ]

    /// Having the report, or an address reports go to.
    private static let sends: [Piece] = [
        Piece("ReportEmail(", [model: 1]),
        Piece("ReportFileToSend(", [model: 1]),
        Piece("ReportScreenModel(", [screen: 1, fixture: 1]),
        Piece("reportSeams(", [gathering: 1, screen: 1]),
        Piece("textToCopy", [builder: 1, model: 1]),
        Piece("StagedExportCoordinator.report", [app: 1, gathering: 1]),
        Piece("files: .report", [screen: 1]),
        Piece("ReportPolicy(", [gathering: 1, fixture: 1]),
        Piece("reportPolicy", [gathering: 2]),
        // Settings words the note under the support email with these rules, and sends nothing.
        Piece("ReportAddressRules(", [policy: 1, reporting: 1]),
        Piece("reportAddressRules", [reporting: 1, settings: 1]),
        Piece("SupportReportRecipient.resolve(", [rules: 1]),
        Piece("CrashReportRoute.resolve(", [rules: 1]),
        Piece(".supportRecipient", [policy: 1]),
        Piece(".crashRoute", [policy: 1]),
        Piece("Config.supportReportEmail", [gathering: 1, reporting: 1]),
        Piece("PilotReportStore.shared.recipients", [gathering: 1, "App/Views/PilotReportViews.swift": 1]),
        Piece("DeveloperContact.supportEmail", [
            policy: 1, settings: 1, "Services/Diagnostics/CrashReportRoute.swift": 1,
            "Services/Diagnostics/SupportReportRecipient.swift": 1,
        ]),
        Piece("@skunkworks.kiwi", ["Services/Diagnostics/DeveloperContact.swift": 1]),
        Piece("@avenkin.com", [:]),
    ]

    private static let pieces: [Piece] = makes + reads + sends

    /// Types named like something that makes or sends a support, technical, crash, problem or
    /// diagnostics report. A new one has to be read first: the report screen may already do its job.
    private static let named: [String] = [
        "App/Views/ReportScreen.swift: ReportProblemView",
        "Services/Diagnostics/CrashReportRoute.swift: CrashReportRoute",
        "Services/Diagnostics/CrashRunMatcher.swift: CrashReportSection",
        "Services/Diagnostics/DiagnosticsEmailOutcome.swift: DiagnosticsEmailOutcome",
        "Services/Diagnostics/ReportAddressRules.swift: SupportEmailNote",
        "Services/Diagnostics/SupportReportRecipient.swift: SupportReportRecipient",
        "Services/Diagnostics/TechnicalReport.swift: TechnicalReport",
        "Services/Export/RetiredDiagnosticExports.swift: RetiredDiagnosticExports",
    ]

    private static let kinds = ["Support", "Diagnostic", "Technical", "Crash", "Problem", "Bug"]
    private static let uses = ["Report", "Export", "Email", "Mail", "Draft", "Sheet", "Composer"]

    private static let typeName = try! NSRegularExpression(pattern: #"\b(?:struct|class|enum|actor|protocol) (\w+)"#)

    /// Both a kind of report and something done with one, in either order: `SupportReportSheet`,
    /// `ExportDiagnosticsView`.
    private func isNamedLikeAReport(_ name: String) -> Bool {
        Self.kinds.contains { kind in
            guard let found = name.range(of: kind) else { return false }
            let after = name[found.upperBound...], before = name[..<found.lowerBound]
            return Self.uses.contains { after.contains($0) }
                || ["Report", "Export", "Email"].contains { before.contains($0) }
        }
    }

    /// Each piece one file uses more or less often than it should.
    private func pieceProblems(in path: String, _ source: String) -> [String] {
        Self.pieces.compactMap { piece -> String? in
            let count = F.count(of: piece.text, in: source)
            return count == (piece.places[path] ?? 0) ? nil : "\(path) has \(piece.text) \(count) times"
        }
    }

    /// Each type in one file that's named like a report and isn't listed.
    private func nameProblems(in path: String, _ source: String) -> [String] {
        guard Self.kinds.contains(where: { F.count(of: $0, in: source) > 0 }) else { return [] }
        let matches = Self.typeName.matches(in: source, range: NSRange(source.startIndex..., in: source))
        return matches.compactMap { match -> String? in
            guard let range = Range(match.range(at: 1), in: source) else { return nil }
            let name = String(source[range])
            let isListed = Self.named.contains("\(path): \(name)")
            return (isNamedLikeAReport(name) && !isListed) ? "\(path) has a type called \(name)" : nil
        }
    }

    func testThereIsOneBuilderAndOneSender() {
        let code = F.appCode
        XCTAssertGreaterThan(code.count, 500, "the guard has lost sight of the sources")
        var problems: [String] = []
        for (path, source) in code {
            problems += pieceProblems(in: path, source)
            problems += nameProblems(in: path, source)
        }
        XCTAssertEqual(problems.sorted(), [],
                       "use the report screen (AppState.openReport), or say here why this isn't another report")
    }

    /// Nothing listed has gone, and nothing is listed twice.
    func testEverythingListedIsStillThere() {
        for piece in Self.pieces {
            for path in piece.places.keys { XCTAssertNotNil(F.appCode[path], "\(path) has moved") }
        }
        XCTAssertEqual(Set(Self.pieces.map { $0.text }).count, Self.pieces.count)
        for name in Self.named {
            let parts = name.components(separatedBy: ": ")
            XCTAssertTrue(F.appCode[parts[0]]?.contains(" \(parts[1])") ?? false, name)
            XCTAssertTrue(isNamedLikeAReport(parts[1]), "\(name) doesn't need to be listed")
        }
    }

    /// Each piece, used somewhere new, used once more where it's already used, and gone from there.
    func testAnExtraOrMissingUseOfEachPieceIsFound() throws {
        func isFound(_ piece: Piece, in path: String, _ source: String) -> Bool {
            pieceProblems(in: path, source).contains { $0.hasPrefix("\(path) has \(piece.text) ") }
        }
        for piece in Self.pieces {
            let planted = "\nfunc planted() { _ = \(piece.text)) }"
            XCTAssertTrue(isFound(piece, in: "App/Elsewhere.swift", planted), "\(piece.text) somewhere new")
            for path in piece.places.keys {
                let source = try XCTUnwrap(F.appCode[path], path)
                XCTAssertFalse(isFound(piece, in: path, source), "\(piece.text) in \(path)")
                XCTAssertTrue(isFound(piece, in: path, source + planted), "\(piece.text) again in \(path)")
                XCTAssertTrue(isFound(piece, in: path, source.replacingOccurrences(of: piece.text, with: "gone(")),
                              "\(piece.text) gone from \(path)")
            }
        }
    }

    private func found(_ planted: String) -> [String] {
        let source = F.withoutComments(planted)
        return pieceProblems(in: "App/Elsewhere.swift", source) + nameProblems(in: "App/Elsewhere.swift", source)
    }

    /// Whole second builders and senders, each written the way someone might write one.
    func testAPlantedSecondBuilderOrSenderIsFound() {
        let mistakes: [(name: String, code: String)] = [
            ("the event ring as a file", "let text = DiagnosticRing.shared.timeline.map(\\.line).joined()"),
            ("crash notes in an email", "controller.setMessageBody(CrashNoteStore.shared.notes[0].summary)"),
            ("the saved events, opened again", "let kept = DiagnosticBreadcrumbStore(url: url)"),
            ("the debug log, shared", "ShareLink(item: appState.debugEvents.joined())"),
            ("AI turns, printed", "JobTranscriptExport.render(trace, stamp: stamp)"),
            ("AI turns, read", "let turns = TurnTraceStore.shared.all"),
            ("the last screens, read", "let screens = LastScreensStore.shared.all"),
            ("the phone's lines", "let lines = appState.phoneLines(for: kind, app: app, storefront: nil)"),
            ("technical details on their own", "let facts = appState.technicalReport(storefront: nil, selfTest: [:])"),
            ("another technical report", "let facts = TechnicalReport(phone: phone)"),
            ("a report made without the screen", "let report = ReportFileBuilder.build(approval, technical: facts)"),
            ("a full report read for something else", "JobTranscriptExporter.gather(scope, options: options)"),
            ("a transcript with the AI turns in", "let text = JobTranscriptExport.said(scope: scope, jobs: jobs)"),
            ("a second transcript", "JobTranscriptExporter.document(scope, sessions: sessions, store: store)"),
            ("a mail to the developer", "controller.setToRecipients([DeveloperContact.supportEmail])"),
            ("an address written out", "controller.setToRecipients([\"help@avenkin.com\"])"),
            ("the other address written out", "let address = \"me@skunkworks.kiwi\""),
            ("a mail to the support email", "controller.setToRecipients([Config.supportReportEmail])"),
            ("a mail to the pilot contacts", "let to = PilotReportStore.shared.recipients ?? []"),
            ("other rules for who gets one", "let to = SupportReportRecipient.resolve(configured: email)"),
            ("another policy", "let policy = ReportPolicy(phone: .current, medicalCompliance: false)"),
            ("the report handed on", "upload(report.textToCopy)"),
            ("the report's files used again", "try StagedExportCoordinator.report.makeLease(data: data)"),
            ("another screen's model", "let model = ReportScreenModel(request: request)"),
            ("the live report, taken", "let seams = appState.reportSeams(for: request)"),
            ("another title", "let title = \"Crash report\""),
            ("a second sheet", "struct SupportReportSheet: View {}"),
            ("a second builder", "enum DiagnosticsReportBuilder {}"),
            ("a second export", "final class ExportDiagnosticsView {}"),
            ("a second mail wrapper", "struct CrashMailComposer: UIViewControllerRepresentable {}"),
            ("a second draft", "private struct ProblemEmailDraft {}"),
        ]
        for (name, planted) in mistakes {
            XCTAssertFalse(found(planted).isEmpty, name)
            XCTAssertEqual(found("    // " + planted), [], "\(name), in a comment")
        }
    }

    /// None of these is a report, so each is left alone.
    func testOtherExportsAreLeftAlone() {
        let others = [
            "let composer = MFMailComposeViewController()", "let sheet = UIActivityViewController(activityItems: items)",
            "struct JobReportComposer {}", "struct ReportMailComposer {}", "struct StockPeriodReportSheet {}",
            "final class SafetyReportExporter {}", "struct OfficeReportDraft {}", "struct ClinicalExportSheet {}",
            "struct WorkOrderEmail {}", "enum CustomerReportBuilder {}", "struct SupportPromptBanner {}",
            "let item = ProtectedExportActivityItem(fileURL: url, displayName: name)",
            "let lease = try StagedExportCoordinator.fieldSession.makeLease(data: data)",
            "await appState.presentTranscriptExport(.day(day))", "appState.openReport(.settings)",
        ]
        for other in others { XCTAssertEqual(found(other), [], other) }
    }

    /// Both the policy and Settings' note read this phone in one place each, and read the same
    /// things, so neither can leave out Medical Compliance or the kind of phone.
    func testTheLiveRulesAreReadInOnePlaceEach() throws {
        let reporting = try F.source(Self.reporting)
        XCTAssertTrue(reporting.contains("""
                ReportAddressRules(companyPhone: isOrganisationPhone, medicalCompliance: Config.hipaaMode,
                                   supportEmail: Config.supportReportEmail,
                                   officeRecipients: Config.organizationReportRecipients)
        """))
        XCTAssertTrue(reporting.contains("var isOrganisationPhone: Bool { ReportPhone.current.isCompany }"))
        let gathering = try F.source(Self.gathering)
        XCTAssertTrue(gathering.contains("""
                ReportPolicy(phone: .current, medicalCompliance: Config.hipaaMode,
                             supportEmail: Config.supportReportEmail,
                             officeRecipients: Config.organizationReportRecipients,
                             pilot: .init(isOn: PilotReportStore.shared.enabled,
                                          enrolment: OrgProfileManager.shared.record?.enrolmentId,
                                          contacts: PilotReportStore.shared.recipients))
        """))
    }
}
