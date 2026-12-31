import XCTest
@testable import OpenGlasses

/// Plan NO — every way to make a report opens the one screen, the old route is gone, and nothing but
/// a tap on that screen can send one (checks 7 and 11). All of it reads the app's source, and each
/// scan is also shown to find a planted mistake. `ReportOneRouteGuardTests` keeps a second builder or
/// sender out.
final class ReportWaysInGuardTests: XCTestCase {

    private typealias F = ReportFixtures

    /// Every Swift file in the app, by its path under `Sources`, without its comment lines.
    private func appCode() -> [String: String] {
        XCTAssertGreaterThan(F.appCode.count, 500, "the guard has lost sight of the sources")
        return F.appCode
    }

    /// Only the files that have any of `texts`. Planting a mistake needs no others, and each planted
    /// one is looked for in everything it's given.
    private func appCode(naming texts: [String]) -> [String: String] {
        appCode().filter { file in texts.contains { F.count(of: $0, in: file.value) > 0 } }
    }

    /// Each file that has `text`, as `path: how many times`.
    private func uses(of text: String, in code: [String: String]) -> [String] {
        code.compactMap { path, source -> String? in
            let count = F.count(of: text, in: source)
            return count > 0 ? "\(path): \(count)" : nil
        }.sorted()
    }

    private static let reporting = "App/SupportReporting.swift"

    // MARK: - The old route

    /// Everything that opened, made, emailed, shared or copied a report before the screen, by name.
    /// All of it has been removed, and none of it may come back.
    private static let removed: [String] = [
        // Report a Problem.
        "DiagnosticsSnapshot", "DiagnosticsReport", "DiagnosticsReportBuilder", "DiagnosticsReportSheet",
        "DiagnosticsReportMailComposer", "DiagnosticsEmailDraft", "DiagnosticsEmailRoute",
        "DiagnosticsEmailActivityItem",
        // Export Diagnostics. `RetiredDiagnosticExports` stays, to empty its old folder.
        "DiagnosticExportEnvironment", "DiagnosticExportDocument", "DiagnosticExportBuilder",
        "DiagnosticExportLease", "DiagnosticExportCoordinator", "DiagnosticExportActivityItem",
        "DiagnosticExportView",
        // The support report, and its crash and pilot reports.
        "SupportReportSheet", "SupportReportRequest", "SupportReportBuildKey", "SupportReportMailComposer",
        "BuiltSupportReport", "ActivityDayMenu", "supportReportRequest", "openSupportReport",
        "buildSupportReport", "finishPilotReport", "technicalDocument", "technicalPreamble",
        "pilotDeveloperNote", "noAddressNote", "redactionHits", "appEvents", "crashRuns",
    ]

    /// Parts with ordinary names, each in the one file it was in.
    private static let removedFrom: [(file: String, text: String)] = [
        ("Services/FieldAssist/Job/JobTranscriptExport.swift", "technicalOnly"),
        ("Services/FieldAssist/Job/JobTranscriptExport.swift", "\"support report\""),
        ("Services/FieldAssist/Job/JobTranscriptExport.swift", "hasConversation"),
        ("Services/Diagnostics/SubsystemTestRunner.swift", "reportLines"),
        ("App/SupportPhoneLines.swift", "technicalOnly"),
        ("App/SupportPhoneLines.swift", "static let technical"),
        (reporting, "technicalOnly"),
        (reporting, "maySend"),
        ("App/Views/SupportReportViews.swift", "MessageUI"),
        ("App/Views/DiagnosticsSupportView.swift", "report.body"),
    ]

    private static let removedFiles = [
        "App/Views/DiagnosticExportView.swift", "App/Views/DiagnosticsReportMailComposer.swift",
        "Services/Diagnostics/DiagnosticsEmailDraft.swift", "Services/Diagnostics/DiagnosticsReportBuilder.swift",
        "Services/Diagnostics/DiagnosticExportBuilder.swift", "Services/Diagnostics/DiagnosticExportCoordinator.swift",
    ]

    private func names(_ name: String, in source: String) -> Bool {
        F.count(of: name, in: source) > 0
            && source.range(of: "\\b\(name)\\b", options: .regularExpression) != nil
    }

    private func oldRouteProblems(in code: [String: String]) -> [String] {
        var problems = Self.removedFiles.filter { code[$0] != nil }
        for name in Self.removed {
            for (path, source) in code where names(name, in: source) { problems.append("\(name) in \(path)") }
        }
        for (file, text) in Self.removedFrom where F.count(of: text, in: code[file] ?? "") > 0 {
            problems.append("\(text) in \(file)")
        }
        return problems.sorted()
    }

    func testTheOldRouteIsGone() {
        XCTAssertEqual(oldRouteProblems(in: appCode()), [], "open the report screen instead (AppState.openReport)")
        for (file, _) in Self.removedFrom { XCTAssertNotNil(appCode()[file], "\(file) has moved") }
        XCTAssertEqual(Set(Self.removed).count, Self.removed.count, "a part is listed twice")
    }

    func testEachOldPartWouldBeFoundAgain() {
        for name in Self.removed {
            XCTAssertEqual(oldRouteProblems(in: ["App/Elsewhere.swift": "func planted() { _ = \(name)() }"]),
                           ["\(name) in App/Elsewhere.swift"])
            XCTAssertEqual(oldRouteProblems(in: ["App/Elsewhere.swift": "func planted() { _ = Other\(name)s() }"]), [],
                           "another name with it in")
        }
        for (file, text) in Self.removedFrom {
            XCTAssertEqual(oldRouteProblems(in: [file: "func planted() { _ = \(text) }"]), ["\(text) in \(file)"])
            XCTAssertEqual(oldRouteProblems(in: ["App/Elsewhere.swift": text]), [], "it's an ordinary word elsewhere")
        }
        for file in Self.removedFiles { XCTAssertEqual(oldRouteProblems(in: [file: ""]), [file]) }
    }

    /// Older builds' files are still removed at launch, so this and its folder's name stay.
    func testTheOldFolderIsStillEmptied() throws {
        XCTAssertNotNil(appCode()["Services/Export/RetiredDiagnosticExports.swift"])
        XCTAssertTrue(try XCTUnwrap(appCode()["App/OpenGlassesApp.swift"]).contains("RetiredDiagnosticExports.removeAll()"))
    }

    /// The transcript export is the one that stayed. It isn't a report, so it has no
    /// troubleshooting details.
    func testTheTranscriptExportIsUnchanged() throws {
        let app = try F.source("App/OpenGlassesApp.swift")
        let start = try XCTUnwrap(app.range(of: "JobTranscriptExporter.document("))
        let call = app[start.lowerBound...].prefix(300)
        XCTAssertFalse(call.contains("troubleshooting"))
        XCTAssertFalse(call.contains("options:"))
        XCTAssertTrue(try F.source("App/Views/DeveloperPanelView.swift").contains(
            "UIPasteboard.general.string = appState.debugEvents.joined(separator: \"\\n\")"), "Copy Log is unchanged")
    }

    // MARK: - Every way in

    /// Each way in, by where it is and what it opens. Plan NO §2, and every place found by searching
    /// the app for what made, opened, previewed, emailed, shared or copied a report.
    private static let waysIn: [(name: String, file: String, text: String, count: Int)] = [
        (name: "the Settings row, and what search and a pin open", file: "App/Views/DiagnosticsSupportView.swift",
         text: "appState.openReport(.settings)", count: 2),
        (name: "a Settings search result or pin", file: "App/Views/SettingsSearchViews.swift",
         text: "case .sendReport:\n            return AnyView(SendReportSettingsScreen(appState: appState))", count: 1),
        (name: "Ask Avenkin and Help", file: "Services/AppHelp/AppHelpLibrary.swift",
         text: "setting: \"send-a-report\"", count: 1),
        (name: "the failed-turn and crash banners", file: "App/Views/MainView.swift",
         text: "onSend: { appState.openReport(from: prompt) },", count: 1),
        (name: "the banners' request", file: reporting, text: "reportRequest = .from(prompt)", count: 1),
        (name: "a pilot offer, and its choice of day", file: "App/Views/MainView.swift",
         text: "send: { appState.openPilotReport($0) },", count: 1),
        (name: "the pilot request", file: reporting,
         text: "reportRequest = ReportScreenRequest(entry: .pilot(day: day),", count: 1),
        (name: "a reply in the Chat tab", file: "App/Views/Chat/ChatThreadView.swift",
         text: "return { replyReport = request }", count: 1),
        (name: "a reply in the Voice tab", file: "App/Views/ConversationPageBody.swift",
         text: "return { replyReport = request }", count: 1),
        (name: "a reply in a finished job", file: "App/Views/Job/JobTranscriptView.swift",
         text: "return { replyReport = request }", count: 1),
        (name: "a reply's screen", file: "App/Views/SupportReportViews.swift",
         text: "content.sheet(item: $request) { request in\n            ReportScreen(request: request, appState: appState)",
         count: 1),
        (name: "the Job tab's today, and an open job's", file: "App/Views/Job/JobTab.swift",
         text: "onSendToday: { appState.openReport(.day(Date())) }", count: 2),
        (name: "the Job tab's past days", file: "App/Views/Job/JobTab.swift",
         text: "onReportDay: { appState.openReport(.day($0)) }", count: 1),
        (name: "a past job", file: "App/Views/Job/PastJobView.swift",
         text: "appState.openReport(.pastJob(sessionId: sessionId))", count: 1),
        (name: "What to try, for HeyCyan glasses", file: "App/Views/GlassesFamilyViews.swift",
         text: "appState.openReport(.settings)", count: 1),
        (name: "What to try, for Even G2 glasses", file: "App/Views/EvenGlassesViews.swift",
         text: "appState.openReport(.settings)", count: 1),
        (name: "What to try, for EYEVUE glasses", file: "App/Views/EyevueGlassesViews.swift",
         text: "appState.openReport(.settings)", count: 1),
        (name: "every other screen", file: "App/Views/MainView.swift",
         text: ".sheet(item: $appState.reportRequest) { request in\n            ReportScreen(request: request, appState: appState)",
         count: 1),
    ]

    /// Everything that can open the screen. A new one has to be added here, and to the list above.
    private static let openers: [(text: String, places: [String])] = [
        (" ReportScreen(", ["App/Views/MainView.swift: 1", "App/Views/SupportReportViews.swift: 1",
                            "Utils/UITestReportScreen.swift: 1"]),
        ("appState.openReport(", ["App/Views/DiagnosticsSupportView.swift: 2", "App/Views/EvenGlassesViews.swift: 1",
                                  "App/Views/EyevueGlassesViews.swift: 1",
                                  "App/Views/GlassesFamilyViews.swift: 1",
                                  "App/Views/Job/JobTab.swift: 3",
                                  "App/Views/Job/PastJobView.swift: 1", "App/Views/MainView.swift: 1"]),
        ("openPilotReport(", ["\(reporting): 1", "App/Views/MainView.swift: 1"]),
        ("reportRequest = ", ["App/ReportGathering.swift: 1", "\(reporting): 3"]),
        (".replyReportSheet($replyReport)", ["App/Views/Chat/ChatThreadView.swift: 1",
                                             "App/Views/ConversationPageBody.swift: 1",
                                             "App/Views/Job/JobTranscriptView.swift: 1"]),
    ]

    private func wayInProblems(in code: [String: String]) -> [String] {
        var problems = Self.waysIn.filter { way in
            (code[way.file] ?? "").components(separatedBy: way.text).count - 1 != way.count
        }.map { $0.name }
        for opener in Self.openers {
            let found = uses(of: opener.text, in: code)
            if found != opener.places.sorted() { problems.append("\(opener.text) is in \(found)") }
        }
        return problems
    }

    func testEveryWayInOpensTheReportScreen() {
        XCTAssertEqual(wayInProblems(in: appCode()), [])
    }

    func testAWayInThatStopsOpeningItOrANewOneIsFound() {
        let code = appCode(naming: Self.waysIn.map { $0.text } + Self.openers.map { $0.text })
        XCTAssertEqual(wayInProblems(in: code), [])
        for way in Self.waysIn {
            var changed = code
            changed[way.file] = changed[way.file]?.replacingOccurrences(of: way.text, with: "nothing()")
            XCTAssertTrue(wayInProblems(in: changed).contains(way.name), way.name)
        }
        for opener in Self.openers {
            var changed = code
            changed["App/Elsewhere.swift"] = "func planted() {\(opener.text)entry) }"
            XCTAssertEqual(wayInProblems(in: changed).count, 1, opener.text)
        }
    }

    // MARK: - No automatic sending

    /// What can hold a report's text. None may be named outside `reportFiles`.
    private static let holders = ["SendableReport", "ReportEmail", "ReportFileToSend", "ReportClipboardItem",
                                  "ReportShareItem", "ReportScreenModel", "ReportScreenMail",
                                  "ReportScreenShareSheet", "ReportScreenSavePicker"]

    private static let model = "Services/Diagnostics/ReportScreenModel.swift"
    private static let screen = "App/Views/ReportScreen.swift"
    private static let sending = "App/Views/ReportSending.swift"
    private static let gathering = "App/ReportGathering.swift"
    private static let reportFiles = [model, screen, sending, gathering,
                                      "Services/Diagnostics/ReportFile.swift", "Utils/UITestReportScreen.swift"]

    /// Anything that can open Mail, the share sheet, the file picker or the clipboard, or use the
    /// network.
    private static let waysOut = [
        "MFMailComposeViewController()", "MFMessageComposeViewController", "UIActivityViewController(",
        "UIDocumentPickerViewController(", "UIDocumentInteractionController", "UIPasteboard.general", "ShareLink(",
        "ShareSheet(items", "ShareItem(items", ".fileExporter(", ".fileMover(", ".draggable(", ".onDrag", "mailto:",
        "UIApplication.shared.open", "URLSession", "NWConnection", ".write(to:", "UIPrint",
    ]

    /// The only ones a report has. Each one opens over the screen after a tap, and needs another tap
    /// to send anything.
    private static let allowedWaysOut: [String: [String]] = [
        "MFMailComposeViewController()": ["\(sending): 1"],
        "UIActivityViewController(": ["\(sending): 1"],
        "UIDocumentPickerViewController(": ["\(sending): 1"],
        "UIPasteboard.general": ["\(gathering): 1"],
    ]

    private func sendingProblems(in code: [String: String]) -> [String] {
        var problems: [String] = []
        for holder in Self.holders {
            for (path, source) in code where !Self.reportFiles.contains(path) && source.contains(holder) {
                if source.range(of: "\\b\(holder)\\b", options: .regularExpression) != nil {
                    problems.append("\(holder) in \(path)")
                }
            }
        }
        let ours = code.filter { Self.reportFiles.contains($0.key) }
        for way in Self.waysOut {
            let found = uses(of: way, in: ours)
            if found != Self.allowedWaysOut[way] ?? [] { problems.append("\(way) is in \(found)") }
        }
        return problems.sorted()
    }

    func testOnlyTheseCanEmailShareSaveOrCopyAReport() {
        let code = appCode()
        XCTAssertEqual(sendingProblems(in: code), [])
        XCTAssertEqual(Set(Self.reportFiles).subtracting(code.keys), [], "a file has moved")
    }

    func testAPlantedExtraWayOutIsFound() {
        let code = appCode().filter { Self.reportFiles.contains($0.key) }
        XCTAssertEqual(sendingProblems(in: code), [])
        for way in Self.waysOut {
            for file in [Self.model, Self.screen, Self.gathering] {
                var changed = code
                changed[file]?.append("\nfunc planted() { \(way)) }")
                XCTAssertEqual(sendingProblems(in: changed).count, 1, "\(way) in \(file)")
            }
        }
        for holder in Self.holders {
            var changed = code
            changed["App/Elsewhere.swift"] = "func planted(_ value: \(holder)) {}"
            XCTAssertEqual(sendingProblems(in: changed), ["\(holder) in App/Elsewhere.swift"])
        }
    }

    private func body(of function: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: function), function)
        let end = try XCTUnwrap(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex), function)
        return String(source[start.lowerBound..<end.lowerBound])
    }

    /// In the model, each of the four taps starts with `reportToSend()`, and nothing else presents,
    /// writes or copies. `reportToSend()` asks the live rules and the kept turns.
    func testEachTapChecksFirstAndNothingElseCanSend() throws {
        let model = try XCTUnwrap(appCode()[Self.model])
        for function in ["func email() {", "func share() {", "func save() {", "func copy() {"] {
            let lines = try body(of: function, in: model).components(separatedBy: "\n")
            XCTAssertTrue(lines[1].contains("let report = reportToSend()"), "\(function) does something first")
            XCTAssertTrue(lines[1].contains("else { return }"), function)
        }
        let check = try body(of: "private func reportToSend() -> SendableReport? {", in: model)
        XCTAssertTrue(check.contains("guard maySend(report) else {\n            makeAgain(wasShown: true)\n            return nil"))
        let maySend = try body(of: "private func maySend(_ report: SendableReport) -> Bool {", in: model)
        XCTAssertTrue(maySend.contains("seams.keptTurns()"))
        XCTAssertTrue(maySend.contains("report.maySend(under: seams.policy(), keptTurns: kept)"))

        let email = try body(of: "func email() {", in: model)
        let handOver = try body(of: "private func handOver(", in: model)
        let copy = try body(of: "func copy() {", in: model)
        for (text, home, count) in [("sheet = .mail(", email, 1), (".share(file)", handOver, 1),
                                    ("files.makeLease(", handOver, 1), ("seams.copy(", copy, 1)] {
            XCTAssertTrue(home.contains(text), text)
            XCTAssertEqual(model.components(separatedBy: text).count - 1, count, "\(text) is in one place")
        }
        XCTAssertEqual(model.components(separatedBy: " handOver(").count, 5, "its own, and three taps")
        XCTAssertEqual(model.components(separatedBy: "report.data").count, 3, "the email's, and the file's")
    }

    /// In the view, each of the four is only called by its own button.
    func testOnlyAButtonCallsEachOne() throws {
        let screen = try XCTUnwrap(appCode()[Self.screen])
        for (call, button) in [("model.email()", "Button { model.email() } label: {"),
                               ("model.share()", "note: ReportWording.shareNote) { model.share() }"),
                               ("model.save()", "note: ReportWording.saveNote) { model.save() }"),
                               ("model.copy()", "note: nil) { model.copy() }")] {
            XCTAssertEqual(screen.components(separatedBy: call).count, 2, call)
            XCTAssertTrue(screen.contains(button), call)
        }
        XCTAssertTrue(screen.contains("Button(action: action) {\n            OGRow(title, icon: icon"))
        XCTAssertTrue(screen.contains(".sheet(item: $model.sheet, onDismiss: { model.sheetDismissed() })"))
        XCTAssertFalse(screen.contains("isPresented"), "nothing opens from a flag")
        let code = appCode()
        for (path, source) in code where path != Self.screen {
            XCTAssertFalse(source.contains("model.email()"), path)
        }
    }

    /// The whole file, one row per line, made only as it's scrolled to.
    func testThePreviewIsTheWholeFileAndLazy() throws {
        let screen = try F.source(Self.screen)
        XCTAssertTrue(screen.contains("LazyVStack(alignment: .leading, spacing: 0) {\n                    ReportScreenTop(model: model)"))
        XCTAssertTrue(screen.contains("ForEach(report.rows.indices, id: \\.self) { index in"))
        for cut in [".prefix(", "components(separatedBy", "12_000", "OGScrollPage {"] {
            XCTAssertFalse(screen.contains(cut), cut)
        }
    }

    /// What's shown over Settings, and the old rows that are gone.
    func testSettingsHasOneReportRowAndGetHelpBelowIt() throws {
        let settings = try F.source("App/Views/DiagnosticsSupportView.swift")
        XCTAssertFalse(settings.contains("UIPasteboard"), "nothing is copied before it's been shown")
        XCTAssertEqual(settings.components(separatedBy: "\"Send a Report\"").count, 2)
        for gone in ["Send Last Conversation", "Send Today's Activity", "Send a Day's Activity", "Report a Problem",
                     "Copy Report", "Export Diagnostics"] {
            XCTAssertFalse(settings.contains(gone), gone)
        }
        for kept in ["supportEmailField", "PilotReportSettings(appState: appState)", "Run Diagnostics",
                     "Delete AI Turn Records"] {
            XCTAssertTrue(settings.contains(kept), kept)
        }
        let row = try XCTUnwrap(settings.range(of: "\"Send a Report\""))
        let help = try XCTUnwrap(settings.range(of: "\n            getHelp\n"))
        XCTAssertLessThan(row.lowerBound, help.lowerBound)
        XCTAssertTrue(settings.contains("footer: \"Discord is public. Don't post reports there.\""))
        let support = try XCTUnwrap(settings.range(of: "UIApplication.shared.open(PublicSite.support)"))
        let discord = try XCTUnwrap(settings.range(of: "UIApplication.shared.open(Self.discordURL)"))
        XCTAssertLessThan(support.lowerBound, discord.lowerBound, "the support page is first")
        XCTAssertTrue(try F.source("App/Views/SupportReportViews.swift").contains("ReportWording.bannerButton"))
        XCTAssertEqual(ReportWording.bannerButton, "Send a Report")
    }

    // MARK: - Both builds

    /// Nothing the screen says itself mentions glasses. The words that can are in `ReportWording`,
    /// and `ReportWordingTests` checks those in both builds.
    func testTheScreenNeverMentionsGlasses() throws {
        for path in [Self.model, Self.screen, Self.sending, "Services/Diagnostics/ReportAudit.swift"] {
            let code = try XCTUnwrap(appCode()[path]).lowercased()
            XCTAssertFalse(code.contains("glasses"), path)
            XCTAssertFalse(code.contains("wearables"), path)
        }
        let help = try XCTUnwrap(AppHelp.topic("support")).explanation.lowercased()
        XCTAssertFalse(help.contains("glasses"))
        XCTAssertTrue(help.contains("send a report"))
    }

    // MARK: - Search and help

    /// Every old name still finds *Send a Report*, whoever is looking.
    func testEveryOldNameFindsTheNewRow() {
        for query in ["Send a Report", "Send Last Conversation", "Send Today's Activity", "Send a Day's Activity",
                      "Report a Problem", "Copy Report", "Export Diagnostics", "Send to Support", "diagnostics file",
                      "bug", "problem", "log"] {
            for conditions in [SettingsSearchConditions(), SettingsSearchConditions(simpleMode: true)] {
                let found = SettingsSearch.results(for: query, in: conditions).map { $0.entry.id }
                XCTAssertTrue(found.contains("send-a-report"), query)
            }
        }
        XCTAssertEqual(SettingsIndex.entry("send-a-report")?.destination, .screen(.sendReport))
    }

    /// Someone who pinned an old row still has a pin, in its place, for the new one.
    func testAPinForAnOldRowOpensTheNewOne() {
        let old = ["send-todays-activity", "report-a-problem", "export-diagnostics"]
        // Other rows have been replaced since; these are the ones the report replaced.
        XCTAssertEqual(Set(SettingsIndex.replacements.filter { $0.value == "send-a-report" }.keys), Set(old))
        XCTAssertTrue(SettingsIndex.ids.isDisjoint(with: SettingsIndex.replacements.keys))
        XCTAssertTrue(SettingsIndex.ids.isSuperset(of: SettingsIndex.replacements.values))
        for id in old {
            XCTAssertEqual(SettingsPins(ids: ["theme", id, "microphone"]).ids, ["theme", "send-a-report", "microphone"])
        }
        XCTAssertEqual(SettingsPins(ids: old + ["theme"]).ids, ["send-a-report", "theme"], "once")
    }

    func testOldQuestionsStillGetTheNewAnswer() throws {
        for question in ["How do I report a problem?", "How do I report a bug?", "How do I contact support?",
                         "How do I send diagnostics?", "How do I report a reply?", "How do I export diagnostics?",
                         "How do I send a report to support?"] {
            XCTAssertEqual(AppHelp.request(question), .topic("support"), question)
        }
        XCTAssertEqual(AppHelp.request("How do I send the job report?"), .topic("job-report"))
        let topic = try XCTUnwrap(AppHelp.topic("support"))
        XCTAssertEqual(topic.settingsID, "send-a-report")
        for said in ["Send a Report", "technical details", "last conversation", "a day or a job",
                     "who the report is addressed to", "the whole of it", "Report this reply"] {
            XCTAssertTrue(topic.explanation.contains(said), said)
        }
        XCTAssertFalse(topic.explanation.contains("Report a Problem"))
    }
}
