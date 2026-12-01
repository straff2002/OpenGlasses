import XCTest
@testable import OpenGlasses

/// Plan NO P0 — what technical details, Export Diagnostics and Report a Problem can hold.
///
/// Every name, part, address and message is invented. Each one is planted in every input a test can
/// reach. Each also has to show up in a full report, so the technical checks can't pass just
/// because nothing was planted.
@MainActor
final class TechnicalDetailsTests: XCTestCase {

    private static let utc = TimeZone(identifier: "UTC")!
    private static let at = Date(timeIntervalSince1970: 1_800_000_000)

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources").appendingPathComponent(path), encoding: .utf8)
    }

    private static func line(_ category: PrivacyLog.Category, _ name: PrivacyEvent.Name,
                             _ fields: [PrivacyEvent.Field]) -> String {
        PrivacyEventEncoder.encode(PrivacyEvent(category, name, fields))
    }

    private static func token(_ key: PrivacyEvent.Key, _ value: String) -> PrivacyEvent.Field {
        .init(key, .token(PrivacyToken(value)))
    }

    // MARK: - Which phone lines are technical

    /// A new line fails here until it's put on one side or the other. `technical` is a written-out
    /// list, so a line nobody decided about isn't in it.
    func testEveryPhoneLineHasBeenDecided() {
        let fullReportsOnly: [SupportPhoneLine] = [.sender, .clinicalStock, .clinicWorkbook, .openJob]
        let technical = SupportPhoneLine.technical
        XCTAssertEqual(Set(technical).count, technical.count, "a line is listed twice")
        XCTAssertTrue(Set(technical).isDisjoint(with: fullReportsOnly))
        XCTAssertEqual(Set(technical).union(fullReportsOnly), Set(SupportPhoneLine.allCases),
                       "decide whether each new line belongs in technical details")
        XCTAssertEqual(technical, SupportPhoneLine.allCases.filter(technical.contains), "same order as a full report")
    }

    /// A source check: the phone section is built from those lists and nothing is added after, and
    /// the three lines that say less in technical details do.
    func testThePhoneSectionComesOnlyFromTheLists() throws {
        let reporting = try Self.source("App/SupportReporting.swift")
        XCTAssertTrue(reporting.contains("technicalOnly ? SupportPhoneLine.technical : SupportPhoneLine.allCases"))
        for added in ["phone +=", "phone.append", "var phone"] { XCTAssertFalse(reporting.contains(added), added) }

        let lines = try Self.source("App/SupportPhoneLines.swift")
        XCTAssertTrue(lines.contains("if !technicalOnly, let name = glassesService.deviceName"))
        XCTAssertEqual(lines.components(separatedBy: "deviceName").count, 2, "the name is read in one place")
        XCTAssertTrue(lines.contains(#"? "AI model set now: " + (Config.activeModel.map { $0.llmProvider.displayName } ?? "none")"#))
        XCTAssertTrue(reporting.contains("technicalOnly ? AppBuildIdentity.current.forTechnicalDetails"))
    }

    func testABundleIDSomeoneChoseIsNotPrinted() {
        func identity(_ bundleID: String) -> AppBuildIdentity {
            AppBuildIdentity(version: "2026.11", build: "807", commit: nil, channel: .development, bundleID: bundleID)
        }
        XCTAssertTrue(identity("nz.moana.assistant").summary.contains("moana"), "a full report has it")
        XCTAssertEqual(identity("nz.moana.assistant").forTechnicalDetails.bundleID, "custom")
        XCTAssertFalse(identity("nz.moana.assistant").forTechnicalDetails.summary.contains("moana"))
        XCTAssertEqual(identity(RegistrationFlow.publishedBundleID).forTechnicalDetails,
                       identity(RegistrationFlow.publishedBundleID))
    }

    // MARK: - Names in app events

    func testToolNamesTheAppDoesNotDefinePrintAsCustom() {
        for tool in ["web_search", "van_stock", "execute"] {
            let line = Self.line(.tools, .toolRun, [Self.token(.event, "succeeded"), Self.token(.tool, tool),
                                                    .init(.elapsed, .seconds(1.5))])
            XCTAssertEqual(TechnicalEventLine.safeLine(line), line)
        }
        for tool in ["moana_invoice_tool", "mcp__northbridge__search", "Web_Search", "web_search2"] {
            let line = Self.line(.tools, .toolRun, [Self.token(.event, "succeeded"), Self.token(.tool, tool),
                                                    .init(.elapsed, .seconds(1.5))])
            XCTAssertTrue(line.contains(tool), "nothing was planted: \(line)")
            XCTAssertEqual(TechnicalEventLine.safeLine(line),
                           "[tools] toolRun event=succeeded tool=custom elapsed=1.5s")
        }
    }

    func testModelNamesTheAppDoesNotDefinePrintAsCustom() {
        func line(_ model: String) -> String {
            Self.line(.model, .model, [Self.token(.event, "turnStarted"),
                                       .init(.model, .token(PrivacyToken(modelName: model)))])
        }
        for provider in LLMProvider.allCases where PrivacyToken(modelName: provider.defaultModel).description == provider.defaultModel {
            XCTAssertEqual(TechnicalEventLine.safeLine(line(provider.defaultModel)), line(provider.defaultModel))
        }
        for model in ["moana-bench-model", "moana/private:7b", "0B5D4D9E-8E0B-4A36-9E0F-4E1B6E9AF001"] {
            XCTAssertTrue(line(model).contains(model), "nothing was planted")
            XCTAssertEqual(TechnicalEventLine.safeLine(line(model)), "[model] model event=turnStarted model=custom")
        }
        XCTAssertEqual(TechnicalEventLine.safeLine(line("has a space")), line("has a space"),
                       "a value the log had already dropped stays `unnamed`")
    }

    /// The other fields that a person, a company, a server or a pack can write.
    func testEveryOtherFieldSomeoneElseCanWritePrintsAsCustom() {
        typealias T = TechnicalDetailsTests
        let cases: [(line: String, filtered: String)] = [
            (T.line(.model, .model, [T.token(.event, "modelSubstituted"), T.token(.detail, "moana-model")]),
             "[model] model event=modelSubstituted detail=custom"),
            (T.line(.model, .model, [T.token(.event, "yieldedToHuman"), T.token(.detail, "moana_tool")]),
             "[model] model event=yieldedToHuman detail=custom"),
            (T.line(.model, .model, [T.token(.event, "hopToolRan"), T.token(.detail, "moana_pack_tool")]),
             "[model] model event=hopToolRan detail=custom"),
            (T.line(.model, .model, [T.token(.event, "toolsPayloadRejected"), T.token(.detail, "moana_tool")]),
             "[model] model event=toolsPayloadRejected detail=custom"),
            (T.line(.realtime, .realtimeSession, [T.token(.event, "modelSubstituted"), T.token(.detail, "moana-live")]),
             "[realtime] realtimeSession event=modelSubstituted detail=custom"),
            (T.line(.store, .store, [T.token(.store, "operationJournal"), T.token(.event, "recovered"),
                                     T.token(.detail, "moana_tool")]),
             "[store] store store=operationJournal event=recovered detail=custom"),
            (T.line(.gateway, .gatewayConnection, [T.token(.event, "helloReceived"), T.token(.detail, "northbridge")]),
             "[gateway] gatewayConnection event=helloReceived detail=custom"),
            (T.line(.lifecycle, .deepLink, [T.token(.route, "persona"), T.token(.action, "moana-persona")]),
             "[lifecycle] deepLink route=persona action=custom"),
            (T.line(.transfer, .transfer, [T.token(.event, "installed"), T.token(.version, "northbridge-1.0")]),
             "[transfer] transfer event=installed version=custom"),
            (T.line(.model, .model, [T.token(.event, "apiError"), T.token(.request, "northbridge-req-17")]),
             "[model] model event=apiError request=custom"),
            (T.line(.model, .model, [T.token(.event, "apiError"), .init(.error, .summary(SafeErrorSummary(
                category: .clientError, detail: PrivacyToken("northbridge_error"), code: 400)))]),
             "[model] model event=apiError error=clientError(custom)#400"),
            (T.line(.gateway, .gatewayFailed, [T.token(.phase, "request"),
                                               .init(.error, .summary(.remote(code: "northbridge_gone")))]),
             "[gateway] gatewayFailed phase=request error=badServerResponse(custom)"),
            (T.line(.model, .model, [T.token(.event, "apiError"), .init(.error, .summary(SafeErrorSummary(
                category: .unknown, detail: PrivacyToken("northbridge_redirect"), code: 302)))]),
             "[model] model event=apiError error=unknown(custom)#302"),
        ]
        for (line, filtered) in cases {
            XCTAssertNotEqual(line, filtered)
            XCTAssertEqual(TechnicalEventLine.safeLine(line), filtered)
        }
    }

    /// Fixed words in the same fields are still there, so the events stay useful.
    func testTheAppsOwnWordsAreKept() {
        typealias T = TechnicalDetailsTests
        for line in [
            T.line(.model, .model, [T.token(.event, "hopToolRan"), T.token(.detail, "web_search"), T.token(.reason, "readOnly")]),
            T.line(.model, .model, [T.token(.event, "hopToolRan"), T.token(.detail, "other")]),
            T.line(.gateway, .gatewayConnection, [T.token(.event, "helloReceived"), T.token(.detail, "operator")]),
            T.line(.gateway, .gatewayConnection, [T.token(.event, "pairingEnded"), T.token(.detail, "rejected")]),
            T.line(.lifecycle, .deepLink, [T.token(.route, "capture"), T.token(.action, "photo")]),
            T.line(.mcp, .mcpEgress, [T.token(.action, "redacted"), T.token(.tool, "web_search")]),
            T.line(.transfer, .transfer, [T.token(.event, "held"), T.token(.version, "12")]),
            T.line(.transfer, .transfer, [T.token(.event, "held"), T.token(.version, "none")]),
            T.line(.model, .model, [T.token(.event, "apiError"), .init(.status, .count(400)), .init(.error, .summary(
                SafeErrorSummary(category: .clientError, detail: PrivacyToken("invalid_request_error"), code: 400)))]),
            T.line(.capture, .camera, [.init(.error, .summary(
                SafeErrorSummary(category: .cannotConnect, detail: PrivacyToken("sessionEndedByDevice"))))]),
            T.line(.lifecycle, .app, [T.token(.event, "screenAppeared"), T.token(.detail, "MemoryView.swift")]),
            "… 12 earlier events not kept …", "── an earlier run of the app ──", "",
        ] {
            XCTAssertEqual(TechnicalEventLine.safeLine(line), line)
        }
    }

    /// A source check: an event field built from something called a name, id, model, role, version
    /// or label, other than `tool=` and `model=` (always filtered), has been read. Each is either
    /// filtered, or fixed words for the reason given.
    func testEveryEventFieldBuiltFromANameHasBeenRead() throws {
        let read: [String: String] = [
            "AddOnStore.swift|version|manifest.version": "filtered",
            "SkillPackStore.swift|version|manifest.version": "filtered",
            "ClawHubService.swift|version|installed.version": "filtered",
            "GeminiLiveService.swift|detail|resolution.model": "filtered",
            "LLMService.swift|detail|modelConfig.model": "filtered",
            "LLMService.swift|detail|name": "filtered",
            "OpenClawBridge.swift|detail|hello.role": "filtered",
            "OpenClawEventClient.swift|detail|hello.role": "filtered",
            "OpenGlassesApp.swift|action|url.lastPathComponent": "filtered",
            "OperationJournal.swift|detail|rows[index].toolName": "filtered",
            "ToolLoopDriver.swift|detail|call.name": "filtered",
            "ToolLoopDriver.swift|detail|adapter.label": "the adapters' own labels",
            "BoundedHTTPClient.swift|detail|name": "its own case names",
            "MetaCameraBackend.swift|detail|name": "the SDK's case names, written out",
            "GeminiLiveModelCatalog.swift|detail|version": "one of its own API versions",
            "JSONStore.swift|slot|name": "a store's fixed name, written at its call site",
            "MemoryContextRecorder.swift|availability|snapshot.availability.label": "fixed words",
            "MemoryContextRecorder.swift|freshness|snapshot.freshness.label": "fixed words",
            "MemoryContextRecorder.swift|truncation|snapshot.truncation.label": "fixed words",
            "StoreKitService.swift|product|product.id": "the app's own product ids",
            "TextToSpeechService.swift|detail|label": "the tones' fixed names",
        ]
        let pattern = try NSRegularExpression(pattern:
            #"(\w+): PrivacyToken\((?:modelName: )?([^()]*?\b(?:name|toolName|model|modelId|role|version|lastPathComponent|label|title|id))\)"#)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        var found = Set<String>()
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
        where path.hasSuffix(".swift") && !path.hasSuffix("/PrivacyLog.swift") {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            guard text.contains("PrivacyToken(") else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let key = Range(match.range(at: 1), in: text), let value = Range(match.range(at: 2), in: text),
                      !["tool", "model"].contains(String(text[key])) else { continue }
                found.insert("\((path as NSString).lastPathComponent)|\(text[key])|\(text[value])")
            }
        }
        XCTAssertEqual(found.subtracting(read.keys).sorted(), [],
                       "can someone else write this name? Filter it in TechnicalEventLine if so, then list it")
        XCTAssertEqual(Set(read.keys).subtracting(found).sorted(), [], "gone; take it off the list")
    }

    /// The lists hold only names written into the app, so a custom tool or a saved model never joins
    /// them. A source check for the second half.
    func testTheListsAreFixed() throws {
        XCTAssertTrue(BuiltInNames.tools.isSuperset(of: OfflineToolPolicy.table.keys))
        XCTAssertGreaterThan(BuiltInNames.tools.count, 100)
        XCTAssertTrue(BuiltInNames.models.isSuperset(of: LLMProvider.allCases.map(\.defaultModel)))
        XCTAssertFalse(BuiltInNames.models.contains(""))
        let filter = try Self.source("Services/Diagnostics/TechnicalEventLine.swift")
        for live in ["NativeToolRegistry", "Config.", "UserDefaults", "savedModels"] {
            XCTAssertFalse(filter.contains(live), live)
        }
    }

    // MARK: - Planted content

    private enum Planted {
        static let customer = "Moana Example"
        static let address = "12 Example Terrace"
        static let part = "PN-7741-X"
        static let job = "JOB-90417"
        static let spoken = "the flue is blocked again"
        static let document = "Northbridge boiler handbook"
        static let workbook = "Riverside Clinic stock"
        static let tool = "moana_invoice_tool"
        static let model = "moana-bench-model"
        static let glasses = "Moana's Wayfarers"
        static let wakePhrase = "Hey Kererū Boilers"
        static let reply = "The invoice for Moana is ready"
        static let rawError = "Could not reach https://boiler.example/job"
        static let sender = "Northbridge Mechanical, technician T-5512"
        static let requestID = "northbridge-req-17"
        static let all = [customer, address, part, job, spoken, document, workbook, tool, model, glasses, wakePhrase,
                          reply, rawError, sender, requestID]
    }

    private static let eventLines = [
        line(.tools, .toolRun, [token(.event, "succeeded"), token(.tool, Planted.tool)]),
        line(.model, .model, [token(.event, "turnStarted"), .init(.model, .token(PrivacyToken(modelName: Planted.model)))]),
        line(.model, .model, [token(.event, "apiError"), token(.request, Planted.requestID)]),
    ]

    private func environment(phone: [String]) -> JobTranscriptExporter.Environment {
        JobTranscriptExporter.Environment(
            from: Planted.sender,
            activity: [ActivityEntry(id: UUID(), at: Self.at, kind: .action, title: "Messaged \(Planted.customer)",
                                     detail: "at \(Planted.address)", authorisation: .asked, origin: .wearer,
                                     outcome: .done)],
            phone: phone, app: "2026.11 (807)",
            appEvents: Self.eventLines.map { .init(at: Self.at, line: $0) },
            debugLog: ["[10:00:00] ordered \(Planted.part)", "[10:00:01] heard \(Planted.wakePhrase)",
                       "[10:00:02] \(Planted.reply)", "[10:00:03] \(Planted.rawError)"],
            crashNotes: [CrashNoteStoreTests.note(at: Self.at)])
    }

    /// The same environment goes to both reports. Only the phone lines differ, since a live
    /// `AppState` builds those and chooses them by the lists above.
    func testNothingPlantedReachesTechnicalDetailsAndAllOfItReachesAFullReport() {
        let workbookLines = ClinicStockWorkbookReportLines.lines(
            gate: .allowed, workbookName: Planted.workbook, lastSentAt: nil, rowsQueued: 0, notice: nil)
        XCTAssertTrue(workbookLines.joined().contains(Planted.workbook), "the line that can hold its name")

        let technical = JobTranscriptExporter.technicalDocument(
            .day(Self.at), environment: environment(phone: ["System: iOS 27.0"]), now: Self.at, calendar: Self.calendar)
        for planted in Planted.all {
            XCTAssertFalse(technical.body.contains(planted), planted)
            XCTAssertFalse(technical.title.contains(planted) || technical.displayName.contains(planted), planted)
        }
        XCTAssertTrue(technical.body.contains("tool=custom"))
        XCTAssertTrue(technical.body.contains("model=custom"))
        XCTAssertTrue(technical.body.contains("Crashes the phone recorded (1)"))
        XCTAssertTrue(technical.body.contains("System: iOS 27.0"))
        XCTAssertEqual(technical.jobCount, 0)
        XCTAssertEqual(technical.lineCount, 0)

        let said = JobTranscriptExport.Line(timestamp: Self.at, speaker: .technician,
                                            text: "\(Planted.spoken), says \(Planted.customer)", imageAttached: false)
        let job = JobTranscriptExport.Job(sessionId: "s", jobNumber: "Job \(Planted.job)", vaultName: Planted.document,
                                          equipment: nil, outcome: "Resolved", startedAt: Self.at, endedAt: Self.at,
                                          threadId: nil, source: .conversation, lines: [said])
        let full = environment(phone: ["Glasses: connected — \(Planted.glasses)"] + workbookLines)
        let document = JobTranscriptExport.document(
            scope: .day(Self.at), jobs: [job], exportedAt: Self.at, timeZone: Self.utc,
            details: .init(from: full.from, activity: full.activity, phone: full.phone, app: full.app,
                           appEvents: full.appEvents, debugLog: full.debugLog, crashNotes: full.crashNotes))
        for planted in Planted.all {
            XCTAssertTrue(document.body.contains(planted), "a full report should carry it: \(planted)")
        }
    }

    func testNothingPlantedReachesExportDiagnosticsFromThisRunOrAnEarlierOne() {
        func entries(_ run: String) -> [DiagnosticRing.Entry] {
            Self.eventLines.map {
                DiagnosticRing.Entry(timestamp: Self.at, category: .tools, name: .toolRun, line: $0, run: run)
            }
        }
        let document = DiagnosticExportBuilder.build(
            entries: entries("now"), environment: .unknown, previousEntries: entries("before"),
            crashNotes: [CrashNoteStoreTests.note(at: Self.at)], currentRun: "now", now: Self.at, timeZone: Self.utc)
        for planted in [Planted.tool, Planted.model, Planted.requestID] {
            XCTAssertTrue(Self.eventLines.joined().contains(planted), "nothing was planted: \(planted)")
            XCTAssertFalse(document.body.contains(planted), planted)
            XCTAssertFalse(document.eventLines.joined().contains(planted), planted)
        }
        XCTAssertEqual(document.body.components(separatedBy: "tool=custom").count - 1, 2, "both runs")
        XCTAssertEqual(document.eventCount, Self.eventLines.count * 2)
        for line in document.eventLines { XCTAssertTrue(document.body.contains(line), "previewed and written alike") }
    }

    func testNothingPlantedReachesReportAProblem() async {
        let messages: [ProbeResult] = [
            .pass(Planted.glasses), .pass(Planted.wakePhrase), .pass(Planted.model),
            .fail(Planted.reply, reason: .unexpectedReply), .fail(Planted.rawError),
        ]
        let runner = SubsystemTestRunner(tests: messages.enumerated().map { index, result in
            SubsystemTest(id: "\(index)", name: "Test \(index)", icon: "gear") { result }
        })
        await runner.runAll()
        let shown = runner.outcomes.values.map(\.detail)
        for planted in [Planted.glasses, Planted.wakePhrase, Planted.model, Planted.reply, Planted.rawError] {
            XCTAssertTrue(shown.contains(planted), "the screen should show it: \(planted)")
        }

        let report = DiagnosticsReportBuilder.build(DiagnosticsSnapshot(
            appVersion: "2026.11", buildNumber: "807", systemName: "iOS", systemVersion: "27.0",
            deviceModel: "iPhone18,1", localeIdentifier: "en_NZ", glassesConnected: true,
            glassesBatteryPercent: 82, hasDisplayCapability: true,
            providerName: LLMProvider.custom.displayName, selfTestSummary: runner.reportLines))
        XCTAssertTrue(report.body.contains("FAIL — Test 3 (0.0s, unexpectedReply)"))
        for planted in Planted.all { XCTAssertFalse(report.body.contains(planted), planted) }
    }

    /// Masking is still the last check, over the whole technical file.
    func testTechnicalDetailsAreStillMasked() {
        var planted = environment(phone: ["Mode: plain-looking-secret"])
        planted.secrets = ["plain-looking-secret"]
        let document = JobTranscriptExporter.technicalDocument(.day(Self.at), environment: planted, now: Self.at,
                                                               calendar: Self.calendar)
        XCTAssertFalse(document.body.contains("plain-looking-secret"))
        XCTAssertEqual(document.redactionHits, ["configured_secret"])
    }

    // MARK: - What each file says about itself

    func testTheTechnicalFileSaysWhatItHasAndWhatItLeavesOut() {
        let text = JobTranscriptExport.technicalPreamble
        for said in ["no conversations, jobs, transcripts, documents or names", "shown as \"custom\"",
                     "language and region, App Store country and time zone", "not its location"] {
            XCTAssertTrue(text.contains(said), said)
        }
        #if AVENKIN_PHONE_ONLY
        XCTAssertFalse(text.lowercased().contains("glasses"))
        XCTAssertFalse(DiagnosticExportBuilder.explanation.joined().lowercased().contains("glasses"))
        #endif
        let export = DiagnosticExportBuilder.explanation.joined(separator: " ")
        for said in ["no names", "shown as \"custom\"", "up to 7 days old", "time zone"] {
            XCTAssertTrue(export.contains(said), said)
        }
        XCTAssertFalse(export.contains("this session"))
    }

    /// A source check over the screens, help and public pages: the old claims are gone.
    func testTheOldClaimsAreGone() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for path in ["OpenGlasses/Sources/App/Views/DiagnosticsSupportView.swift",
                     "OpenGlasses/Sources/App/Views/SupportReportViews.swift",
                     "OpenGlasses/Sources/App/Views/DiagnosticExportView.swift",
                     "OpenGlasses/Sources/App/Views/PilotReportViews.swift",
                     "OpenGlasses/Sources/Services/Diagnostics/DiagnosticsReportBuilder.swift",
                     "OpenGlasses/Sources/Services/Diagnostics/DiagnosticExportBuilder.swift",
                     "OpenGlasses/Sources/Services/AppHelp/AppHelpLibrary.swift",
                     "privacy.html", "support.html", "docs/support-reports-guide.md"] {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8).lowercased()
            for claim in ["no conversations or private data", "conversations or other private data",
                          "personal identifier", "this session only", "public github issue",
                          "from this session"] {
                XCTAssertFalse(text.contains(claim), "\(path): \(claim)")
            }
        }
    }
}
