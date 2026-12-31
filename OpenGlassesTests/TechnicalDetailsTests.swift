import XCTest
@testable import OpenGlasses

/// Plan NO — what technical details print, and what they can't: each kind of phone line, the names
/// in app events, the self-test's messages, and what the file says about itself.
///
/// Every name and message is invented. `ReportPlantedContentTests` plants something everywhere else.
@MainActor
final class TechnicalDetailsTests: XCTestCase {

    private typealias F = ReportFixtures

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

    private enum Place {
        /// How its line starts.
        case technical(String)
        /// Technical details have this one too, but only in a glasses build.
        case glassesBuild(String)
        /// How it starts in a full report. Technical details never have it.
        case fullReportsOnly(String)
    }

    /// Has no default, so a new kind of line doesn't compile here until someone decides about it.
    /// `TechnicalReport` prints only its own facts, so a kind nobody decided about isn't in it.
    private func place(of line: SupportPhoneLine) -> Place {
        switch line {
        case .app: return .technical("App: ")
        case .sourceCommit: return .technical("Source: ")
        case .installedFrom: return .technical("Installed from: ")
        case .buildVariant: return .technical("Build variant: ")
        case .experimentalFeatures: return .glassesBuild("Experimental glasses features: ")
        case .unfinishedFeatures: return .fullReportsOnly("Experimental features: ")
        case .system: return .technical("System: ")
        case .device: return .technical("Device: ")
        case .language: return .technical("Language: ")
        case .phoneLanguages: return .technical("Phone languages: ")
        case .appStoreRegion: return .technical("App Store region: ")
        case .mode: return .technical("Mode: ")
        case .aiModel: return .technical("AI model set now: ")
        case .transcription: return .technical("Transcription preference: ")
        // The company, technician, licence and enrolment.
        case .sender: return .fullReportsOnly("Enrolment: ")
        case .glasses: return .glassesBuild("Glasses: ")
        case .displayReadings: return .glassesBuild("Display reading now: ")
        case .bandCheck: return .glassesBuild("Band check ")
        case .lensPage: return .glassesBuild("Page on the lens")
        case .lensFitCheck: return .glassesBuild("Lens fit check ")
        case .lensAnswers: return .glassesBuild("Answers on the lens: ")
        case .glassesVideoLink: return .glassesBuild("Glasses video link: ")
        case .lockedCamera: return .glassesBuild("Camera while the phone was locked: ")
        case .voiceInvocations: return .glassesBuild("Voice invocations: ")
        case .inputsProbe: return .glassesBuild("Glasses inputs probe: ")
        case .motionProbe: return .glassesBuild("Glasses motion probe: ")
        case .captureButton: return .glassesBuild("Capture button: ")
        case .replyCheck: return .technical("Reply check: ")
        case .manualLanguages: return .technical("Document languages: ")
        case .manualLookups: return .technical("Manual lookups: ")
        // These two say the business is a clinic, and the second can hold its workbook's name.
        case .clinicalStock: return .fullReportsOnly("Stock list: ")
        case .clinicWorkbook: return .fullReportsOnly("Clinic workbook: ")
        case .goals: return .technical("Goals: ")
        case .cards: return .technical("Cards: ")
        case .scenarios: return .technical("Things to try: ")
        // The open job's number.
        case .openJob: return .fullReportsOnly("Job open: ")
        // A controller gives its own product name, which the app doesn't define.
        case .controllers: return .fullReportsOnly("Controllers: ")
        }
    }

    func testEveryPhoneLineHasBeenDecided() {
        // Everything a phone can have recorded, so each line that's only sometimes there is there.
        var technical = F.technical
        technical.counts.replyCheck.noteReplyNotEnglish()
        technical.counts.manualLookups.record(.turn, refusal: nil)
        technical.counts.cards = TechnicalReport.Cards(
            isOn: true, kindsOff: [], customerTextsAllowed: true, shownNow: 1,
            metrics: PreparedCardMetricsSnapshot(counts: [:], draftOrigins: [:], fallbacks: [:]))
        technical.glasses?.inputsProbe = InputsProbeLedger.Record(
            totalRuns: 1, runs: [InputsProbeLedger.Run(startedAt: F.now, batteryAtStart: nil)])
        let lines = technical.phoneLines(now: F.now, timeZone: F.calendar.timeZone)

        var places: [Int] = []
        for kind in SupportPhoneLine.allCases {
            let start: String
            let isExpected: Bool
            switch place(of: kind) {
            case .technical(let text):
                start = text
                isExpected = true
            case .glassesBuild(let text):
                start = text
                isExpected = AppBuildVariant.current != .phoneOnly
            case .fullReportsOnly(let text):
                start = text
                isExpected = false
            }
            let found = lines.firstIndex { $0.hasPrefix(start) }
            XCTAssertEqual(found != nil, isExpected, start)
            if let found { places.append(found) }
        }
        XCTAssertGreaterThan(places.count, 15)
        XCTAssertEqual(places, places.sorted(), "the same order as a full report")
    }

    /// The ones that are only in full reports do say those things there.
    func testTheLinesLeftOutCanHoldANameOrSayWhatTheBusinessIs() {
        let workbook = ClinicStockWorkbookReportLines.lines(
            gate: .allowed, workbookName: F.Planted.workbook, lastSentAt: nil, rowsQueued: 0, notice: nil)
        XCTAssertTrue(workbook.joined().hasPrefix("Clinic workbook: "))
        XCTAssertTrue(workbook.joined().contains(F.Planted.workbook))
        let stock = ClinicalStockReportLines.lines(clinical: true, clinicalSetByOrganisation: false, pinnedMode: false,
                                                   pinnedLocalOnly: false, retentionCeilingDays: nil)
        XCTAssertTrue(stock.joined().hasPrefix("Stock list: clinical"))
    }

    /// A source check on a full report's lines: nothing else adds one, and the glasses' own name is
    /// read in one place, which technical details never use (`TechnicalReportGuardTests`).
    func testAFullReportsPhoneLinesComeOnlyFromTheKinds() throws {
        let gathering = try Self.source("App/ReportGathering.swift")
        XCTAssertTrue(gathering.contains("return SupportPhoneLine.allCases.map { line in"))
        let lines = try Self.source("App/SupportPhoneLines.swift")
        XCTAssertEqual(lines.components(separatedBy: "deviceName").count, 2, "the name is read in one place")
        XCTAssertFalse(gathering.contains("deviceName"))
    }

    /// The AI provider is a name the app defines. The model's name and id are the person's, and
    /// technical details have neither.
    func testTheAIModelLineIsOnlyTheProvider() {
        var technical = F.quietPhone
        for provider in LLMProvider.allCases {
            technical.phone.provider = provider
            XCTAssertTrue(technical.phoneLines(now: F.now, timeZone: F.calendar.timeZone)
                .contains("AI model set now: \(provider.displayName)"), provider.rawValue)
        }
        technical.phone.provider = nil
        XCTAssertTrue(technical.phoneLines(now: F.now, timeZone: F.calendar.timeZone)
            .contains("AI model set now: none"))
    }

    /// The facts the screen names as examples are in the file. Each one is changed, and the file
    /// changes with it.
    func testEachFactTheScreenNamesIsInTheFile() throws {
        func lines(_ technical: TechnicalReport) throws -> [String] {
            try XCTUnwrap(F.build(try F.approval(.settings), technical: technical)).rows
        }
        var technical = F.technical
        XCTAssertTrue(try lines(technical).contains("AI model set now: \(LLMProvider.custom.displayName)"))
        technical.phone.provider = .anthropic
        XCTAssertTrue(try lines(technical).contains("AI model set now: \(LLMProvider.anthropic.displayName)"))
        XCTAssertFalse(try lines(technical).contains("AI model set now: \(LLMProvider.custom.displayName)"))

        XCTAssertTrue(try lines(technical).contains { $0.hasPrefix("Document languages: 1 documents (") })
        technical.counts.documents.documents = 7
        XCTAssertTrue(try lines(technical).contains { $0.hasPrefix("Document languages: 7 documents (") })

        #if !AVENKIN_PHONE_ONLY
        XCTAssertTrue(try lines(technical).contains("Glasses: connected, battery 82%"))
        let results = ["picture, custom, failed", "Band check (last run ", "Lens fit check (custom): ",
                       "outcome custom, delivered", "Glasses video link: "]
        for result in results {
            XCTAssertTrue(try lines(technical).contains { $0.contains(result) }, result)
        }
        technical.glasses?.link = .connected(battery: 47, hasDisplay: false)
        technical.glasses?.bandCheck = nil
        let changed = try lines(technical)
        XCTAssertTrue(changed.contains("Glasses: connected, battery 47%"))
        XCTAssertFalse(changed.contains { $0.contains("Band check (last run ") })
        #endif
    }

    /// A real library's documents are counted. Their titles and text aren't in the file.
    @MainActor
    func testTheDocumentCountIsTheLibrarysAndNothingInsideIsPrinted() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TechnicalDetailsTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DocumentStore(directory: directory)
        func rows() throws -> [String] {
            var technical = F.quietPhone
            technical.counts.documents = ManualLanguageReport.currentCounts(store: library)
            return try XCTUnwrap(F.build(try F.approval(.settings), technical: technical)).rows
        }
        XCTAssertTrue(try rows().contains("Document languages: none"))
        let documents = [
            (title: "Kahurangi pump handbook", text: "Tighten the gland nut on the Wharepapa pump by a quarter turn."),
            (title: "Moonlight boiler notes", text: "Bleed the Tapuwae boiler before the first winter start."),
        ]
        for (index, document) in documents.enumerated() {
            let added = await library.ingest(name: document.title, text: document.text)
            XCTAssertNotNil(added, document.title)
            XCTAssertTrue(try rows().contains { $0.hasPrefix("Document languages: \(index + 1) documents (") })
        }
        let file = try rows().joined(separator: "\n")
        for hidden in ["Kahurangi", "handbook", "gland nut", "Wharepapa", "Moonlight", "Tapuwae"] {
            XCTAssertFalse(file.contains(hidden), hidden)
        }
    }

    func testGlassesThatArentConnectedSaySo() {
        var technical = F.quietPhone
        let reachability = GlassesReachability(registration: .registered, permission: .granted)
        technical.glasses = TechnicalReport.Glasses(link: .notConnected(reachability))
        let lines = technical.phoneLines(now: F.now, timeZone: F.calendar.timeZone)
        #if AVENKIN_PHONE_ONLY
        XCTAssertFalse(lines.joined().lowercased().contains("glasses"))
        #else
        XCTAssertTrue(lines.contains("Glasses: not connected"))
        XCTAssertTrue(lines.contains(reachability.reportLine))
        XCTAssertFalse(lines.contains { $0.hasPrefix("Glasses display:") || $0.contains("battery") })
        #endif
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
            "LLMService.swift|detail|refused.model": "filtered",
            "LLMService.swift|detail|name": "filtered",
            "LLMService.swift|detail|candidate.name": "a name from AppleOnDeviceToolSet's own lists",
            "OpenClawBridge.swift|detail|hello.role": "filtered",
            "OpenClawEventClient.swift|detail|hello.role": "filtered",
            "OpenGlassesApp.swift|action|url.lastPathComponent": "filtered",
            "OperationJournal.swift|detail|rows[index].toolName": "filtered",
            "ToolLoopDriver.swift|detail|call.name": "filtered",
            "ToolLoopDriver.swift|detail|adapter.label": "the adapters' own labels",
            "ToolLoopDriver.swift|detail|label": "the adapters' own labels",
            "BoundedHTTPClient.swift|detail|name": "its own case names",
            "GPTLiveSessionService.swift|state|name": "its own state names",
            "MetaCameraBackend.swift|detail|name": "the SDK's case names, written out",
            "GeminiLiveModelCatalog.swift|detail|version": "one of its own API versions",
            "JSONStore.swift|slot|name": "a store's fixed name, written at its call site",
            "MemoryContextRecorder.swift|availability|snapshot.availability.label": "fixed words",
            "MemoryContextRecorder.swift|freshness|snapshot.freshness.label": "fixed words",
            "MemoryContextRecorder.swift|truncation|snapshot.truncation.label": "fixed words",
            "SpokenLanguageStore.swift|language|id": "a language code from Apple's own list",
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

    // MARK: - In the file

    private enum Planted {
        static let tool = "moana_invoice_tool"
        static let model = "moana-bench-model"
        static let requestID = "northbridge-req-17"
        static let glasses = "Moana's Wayfarers"
        static let reply = "The invoice for Moana is ready"
        static let rawError = "Could not reach https://boiler.example/job"
    }

    private static let eventLines = [
        line(.tools, .toolRun, [token(.event, "succeeded"), token(.tool, Planted.tool)]),
        line(.model, .model, [token(.event, "turnStarted"), .init(.model, .token(PrivacyToken(modelName: Planted.model)))]),
        line(.model, .model, [token(.event, "apiError"), token(.request, Planted.requestID)]),
    ]

    private static func entries(_ lines: [String], run: String, secondsAgo: TimeInterval) -> [DiagnosticRing.Entry] {
        lines.map { line in
            DiagnosticRing.Entry(timestamp: F.now.addingTimeInterval(-secondsAgo), category: .tools,
                                 name: .toolRun, line: line, run: run)
        }
    }

    /// Both reports with the most events: the last 24 hours, and up to 7 days.
    private func reports(_ technical: TechnicalReport) throws -> [SendableReport] {
        try [TechnicalPeriod.lastDay, .allKept].map { period in
            try XCTUnwrap(F.build(try F.approval(.settings, .technical(period)), technical: technical))
        }
    }

    func testNoNameInAnEventReachesTheFileFromThisRunOrAnEarlierOne() throws {
        var technical = F.quietPhone
        technical.events.history = Self.entries(Self.eventLines, run: "before", secondsAgo: 60)
        technical.events.current = Self.entries(Self.eventLines, run: "now", secondsAgo: 30)
        technical.crashNotes = [CrashNoteStoreTests.note(at: F.now.addingTimeInterval(-45))]
        for report in try reports(technical) {
            let text = F.text(report)
            for planted in [Planted.tool, Planted.model, Planted.requestID] {
                XCTAssertTrue(Self.eventLines.joined().contains(planted), "nothing was planted: \(planted)")
                XCTAssertFalse(text.contains(planted), planted)
            }
            for custom in ["tool=custom", "model=custom", "request=custom"] {
                XCTAssertEqual(text.components(separatedBy: custom).count - 1, 2, "\(custom): both runs")
            }
            XCTAssertTrue(text.contains("Crashes the phone recorded (1)"))
        }
    }

    /// The last check: a token in an event is masked, in this run and in an earlier one. No event's
    /// field can be an address, so this only matters if one ever gets in.
    func testATokenThatGotIntoAnEventIsMasked() throws {
        let line = #"[capture] qrFetchLoaded host=https://x.example.test/a?token=CANARY-7f3a-SECRET"#
        var technical = F.quietPhone
        technical.events.history = Self.entries([line], run: "before", secondsAgo: 60)
        technical.events.current = Self.entries([line], run: "now", secondsAgo: 30)
        for report in try reports(technical) {
            XCTAssertFalse(F.text(report).contains("CANARY-7f3a-SECRET"))
            XCTAssertEqual(F.text(report).components(separatedBy: "token=***").count - 1, 2, "both runs")
            XCTAssertFalse(report.masked.isEmpty)
        }
    }

    func testAPeriodWithNoEventsSaysSo() throws {
        for report in try reports(F.quietPhone) {
            XCTAssertTrue(report.rows.contains("App events (0)"))
            XCTAssertTrue(report.rows.contains { $0.hasPrefix("None in this period — the app keeps its own events for up to 7 days") })
        }
    }

    /// The self-test's own screen shows each message. The file has the test's name, pass or fail,
    /// how long it took and a fixed reason. A test that wasn't run says so.
    func testNoSelfTestMessageReachesTheFile() async throws {
        let messages: [(test: TechnicalReport.SelfTest.Test, result: ProbeResult)] = [
            (.query, .fail(Planted.reply, reason: .unexpectedReply)), (.tts, .fail(Planted.rawError)),
            (.glasses, .pass(Planted.glasses)), (.camera, .pass(Planted.model)),
        ]
        let runner = SubsystemTestRunner(tests: messages.map { item in
            SubsystemTest(id: item.test.rawValue, name: item.test.name, icon: "gear") { item.result }
        }, now: { F.now })
        await runner.runAll()
        let shown = runner.outcomes.values.map(\.detail)
        let planted = [Planted.glasses, Planted.model, Planted.reply, Planted.rawError]
        for message in planted { XCTAssertTrue(shown.contains(message), "the screen should show it: \(message)") }

        var technical = F.quietPhone
        technical.selfTest = TechnicalReport.SelfTest.Test.allCases.map { test in
            TechnicalReport.SelfTest(test: test, outcome: runner.outcomes[test.rawValue])
        }
        for report in try reports(technical) {
            XCTAssertTrue(report.rows.contains("FAIL — AI Query (0.0s, unexpectedReply)"))
            XCTAssertTrue(report.rows.contains("FAIL — Text to Speech (0.0s, notRecorded)"))
            XCTAssertTrue(report.rows.contains("NOT RUN — Wake Word"))
            XCTAssertEqual(report.rows.contains("PASS — Glasses Link (0.0s)"), GlassesSupportPolicy.isSupported)
            for message in planted { XCTAssertFalse(F.text(report).contains(message), message) }
        }
    }

    // MARK: - What the file says about itself

    func testTheFileSaysWhatItHasAndWhatItLeavesOut() throws {
        let text = ReportFileBuilder.technicalOpening
        for said in ["no conversations, jobs, documents, photos or names", "shown as \"custom\"",
                     "language and region, App Store country and time zone", "not its location",
                     "Keys and tokens are masked"] {
            XCTAssertTrue(text.contains(said), said)
        }
        let made = try reports(F.quietPhone)
        XCTAssertEqual(made.count, 2)
        for report in made { XCTAssertTrue(F.text(report).contains("\n\n" + text + "\n")) }
        XCTAssertTrue(F.text(made[0]).contains("\nCovers: the last 24 hours, from 2027-01-14 08:00 to "))
        XCTAssertTrue(F.text(made[1]).contains("\nCovers: up to 7 days, from 2027-01-08 08:00 to "))
        XCTAssertFalse(text.contains("this session"))
    }

    /// A source check over the screens, help and public pages: the old claims are gone.
    func testTheOldClaimsAreGone() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for path in ["OpenGlasses/Sources/App/Views/DiagnosticsSupportView.swift",
                     "OpenGlasses/Sources/App/Views/SupportReportViews.swift",
                     "OpenGlasses/Sources/App/Views/ReportScreen.swift",
                     "OpenGlasses/Sources/App/Views/PilotReportViews.swift",
                     "OpenGlasses/Sources/Services/Diagnostics/ReportWording.swift",
                     "OpenGlasses/Sources/Services/Diagnostics/ReportFile.swift",
                     "OpenGlasses/Sources/Services/Diagnostics/TechnicalReport.swift",
                     "OpenGlasses/Sources/Services/FieldAssist/Job/JobTranscriptExport.swift",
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
