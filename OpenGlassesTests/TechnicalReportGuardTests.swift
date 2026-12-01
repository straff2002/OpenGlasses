import XCTest
@testable import OpenGlasses

/// Plan NO privacy check 4 — `TechnicalReport` takes only its list of facts, and only the builder
/// and the policy can make a report that can be sent. Both are checked by reading the app's source,
/// and each check is also shown to find a planted mistake.
final class TechnicalReportGuardTests: XCTestCase {

    private typealias F = ReportFixtures

    // MARK: - The allowed facts

    /// Every stored property and case in `TechnicalReport`, word for word. A new or changed one
    /// fails until someone has decided it can't hold a name, a title or anything a person typed.
    private static let facts: [String] = [
        "var phone: Phone",
        "var glasses: Glasses?",
        "var counts = Counts()",
        "var selfTest: [SelfTest] = []",
        "var events = DiagnosticRing.Snapshot()",
        "var crashNotes: [CrashNote] = []",
        "var lastScreens: [LastScreens] = []",
        "var build: TechnicalBuild",
        "var systemName: TechnicalSystemName",
        "var systemVersion: TechnicalVersion",
        "var hardware: TechnicalHardware",
        "var language: TechnicalLocale",
        "var phoneLanguages: [TechnicalLocale]",
        "var storefront: TechnicalCountry",
        "var mode: AppMode",
        "var provider: LLMProvider?",
        "var transcription: ASREnginePreference",
        "var replyCheck = BlindReplyCheckTally()",
        "var documents = ManualLanguageReport.Counts()",
        "var goals = GoalActivityReportLine.Counts()",
        "var cards: Cards?",
        "var scenarios = ScenarioReportLine.Counts()",
        "var isOn: Bool",
        "var kindsOff: Set<PreparedCardKind>",
        "var customerTextsAllowed: Bool",
        "var shownNow: Int",
        "var metrics: PreparedCardMetricsSnapshot",
        "var link: Link",
        "var experimentalSwitches: [DATExperimentalPolicy.Feature: Bool] = [:]",
        "var display = DisplayReportRecord()",
        "var bandCheck: BandCheckResult?",
        "var lensPage = LensPageStats()",
        "var fitModel = TechnicalGlassesModel(nil)",
        "var fitReading: LensPictureScale.Reading?",
        "var answers = Answers()",
        "var videoLink = GlassesVideoLinkSnapshot.noVideo",
        "var voiceInvocations: [[VoiceInvocationLedger.Entry]] = []",
        "var inputsProbe = InputsProbeLedger.Record()",
        "var motionProbe = MotionProbeLedger.Record()",
        "case connected(battery: Int?, hasDisplay: Bool)",
        "case notConnected(GlassesReachability)",
        "case scroll, pages",
        "var stats = LensReadingStats()",
        "var held = 0",
        "var style = Style.pages",
        "case glasses, camera, hud, query, tts, telemetry, wakeword",
        "static var offered: [Test] {",
        "case notRun",
        "case passed(seconds: Double)",
        "case failed(seconds: Double, reason: ProbeFailureReason)",
        "var test: Test",
        "var result: Result",
    ]

    /// Types that can hold free text, or everything from a store.
    private static let banned = [
        "String", "Substring", "Character", "Any", "AnyObject", "AnyHashable", "Data", "NSString", "URL",
        "Error", "LocalizedStringResource", "ActivityEntry", "ConversationThread", "ConversationMessage",
        "ConversationStore", "DocumentStore", "FieldSession", "FieldSessionService", "TurnTrace", "Goal",
        "ModelConfig", "ReportIdentity", "JobTranscriptExport", "JobTranscriptExporter",
    ]

    private func code(_ line: String) -> String {
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.hasPrefix("//") ? "" : text
    }

    /// Every property and case before the printing starts, whatever comes before `var`.
    private func declarations(in source: String) -> [String] {
        source.components(separatedBy: "// MARK: - Printing")[0].components(separatedBy: "\n").map(code).filter {
            $0.range(of: #"(^|\s)(var|let|case)\s"#, options: .regularExpression) != nil
        }
    }

    private func names(_ type: String, in text: String) -> Bool {
        text.range(of: "\\b\(type)\\b", options: .regularExpression) != nil
    }

    /// Anything that isn't a listed fact, or could take free text: a property, a case, or a
    /// parameter anywhere in the file.
    private func problems(in source: String) -> [String] {
        var found = declarations(in: source).filter { !Self.facts.contains($0) }
        found += declarations(in: source).filter { line in
            line.contains("\"") || Self.banned.contains { names($0, in: line) }
        }
        // Anywhere in the printing, on any line: a name, a colon and one of those types. An enum's
        // raw values are fixed, and a computed property only gives text back.
        let gives = #"\bvar \w+: \[?String\]? \{$"#
        let typed = #"\w\s*:\s*[\[(]*("# + Self.banned.joined(separator: "|") + #")\b"#
        let printing = source.components(separatedBy: "// MARK: - Printing").dropFirst().joined()
        for line in printing.components(separatedBy: "\n").map(code) where !line.contains("enum ") {
            if line.range(of: typed, options: .regularExpression) != nil,
               line.range(of: gives, options: .regularExpression) == nil { found.append(line) }
        }
        return found
    }

    func testTechnicalReportTakesOnlyItsListOfFacts() throws {
        let source = try F.source("Services/Diagnostics/TechnicalReport.swift")
        XCTAssertEqual(declarations(in: source), Self.facts,
                       "decide whether this can hold a name, a title or anything typed, then list it")
        XCTAssertEqual(problems(in: source), [])
        XCTAssertGreaterThan(source.components(separatedBy: "func ").count, 8, "the printing wasn't read")
        // It prints with no store, clock, locale or preference of its own.
        for live in [".shared", "Config.", "UserDefaults", "Date()", ".current,", "supportEnvironment", "debugEvents",
                     "ActivityStore", "conversationStore", "deviceName"] {
            XCTAssertFalse(source.contains(live), live)
        }
        XCTAssertTrue(source.contains("TechnicalEventLine.safeLine(event.line)"))
    }

    /// The scan finds each of these when it's added to the real file, so it can't pass by not
    /// looking.
    func testTheFactScanFindsAPlantedProblem() throws {
        let source = try F.source("Services/Diagnostics/TechnicalReport.swift")
        let marker = "    var phone: Phone\n"
        XCTAssertTrue(source.contains(marker))
        for planted in ["var note: String", "var lines: [String] = []", "let anything: Any", "var note = \"\"",
                        "case other(String)", "private var name: String?", "static let word: Any = 1", "var trail: [ActivityEntry] = []", "var extra = Extra()"] {
            let changed = source.replacingOccurrences(of: marker, with: marker + "    \(planted)\n")
            XCTAssertEqual(problems(in: changed).first, planted)
        }
        for parameter in ["func add(_ line: String) -> [String] {", "lines: [String], now: Date) {",
                          "init(test: Test, message: String?) {"] {
            XCTAssertEqual(problems(in: source + "    " + parameter + "\n"), [parameter])
        }
    }

    /// The identifier types start from text, so each must be able to hold nothing but its own
    /// shape.
    func testEveryIdentifierKeepsOnlyItsOwnShape() {
        for kept in ["1", "2026.12", "27.0.1"] { XCTAssertEqual(TechnicalVersion(kept).text, kept) }
        for kept in ["iPhone18,1", "iPad16,3", "arm64"] { XCTAssertEqual(TechnicalHardware(kept).text, kept) }
        for kept in ["en", "en_NZ", "zh-Hans-CN", "es_419", "uk"] { XCTAssertEqual(TechnicalLocale(kept).text, kept) }
        XCTAssertEqual(TechnicalLocale("en_US@calendar=buddhist").text, "en_US")
        XCTAssertEqual(TechnicalLocale("en-NZ-u-hc-h12").text, "en-NZ")
        for kept in ["NZ", "BRA"] { XCTAssertEqual(TechnicalCountry(kept).text, kept) }
        XCTAssertEqual(TechnicalSystemName("iPadOS").rawValue, "iPadOS")
        XCTAssertEqual(TechnicalSystemName("Moana's phone"), .unknown)

        for text in F.Planted.all + ["1.0-moana", "moana", "Moana", "en_NZ Moana", "iPhone18,1\nMoana", "NZ\n",
                                     "iPhone", "27.0 (Moana)"] {
            XCTAssertEqual(TechnicalHardware(text).text, "custom", text)
            XCTAssertEqual(TechnicalLocale(text).text, "custom", text)
            XCTAssertEqual(TechnicalCountry(text).text, "custom", text)
            XCTAssertEqual(TechnicalGlassesModel(text).text, "custom", text)
            // A planted job number is all digits, as a version can be. It has no way here.
            if text != F.Planted.jobNumber { XCTAssertEqual(TechnicalVersion(text).text, "custom", text) }
        }
        for missing in [nil, "", "–"] as [String?] {
            XCTAssertEqual(TechnicalVersion(missing).text, "unknown")
            XCTAssertEqual(TechnicalHardware(missing).text, "unknown")
            XCTAssertEqual(TechnicalCountry(missing).text, "unknown")
        }
        XCTAssertEqual(TechnicalGlassesModel(nil).text, "unknown")
    }

    func testACopySomeoneBuiltThemselvesIsCustom() {
        func summary(_ version: String, _ build: String, _ commit: String?, _ bundleID: String) -> String {
            TechnicalBuild(AppBuildIdentity(version: version, build: build, commit: commit, channel: .development,
                                            bundleID: bundleID)).summary
        }
        let variant = AppBuildVariant.current.rawValue
        let own = summary("1.0-moana", "moana", "moana", "nz.moana.assistant")
        XCTAssertEqual(own, "custom (custom) · development build · \(variant) · custom")
        let published = RegistrationFlow.publishedBundleID
        XCTAssertEqual(summary("2026.12", "809", "9f9f57e28", published),
                       "2026.12 (809) · 9f9f57e28 · development build · \(variant) · \(published)")
    }

    func testTheRecordsWordsAreKeptOnlyWhenTheAppOrTheSDKDefinesThem() {
        let word = F.Planted.recordWord
        for planted in [word, "refused \(word)", "refused \(word).1", "\(word)(noDisplay)#1", "unknown#\(word)",
                        "unknown(noDisplay", "unknown(noDisplay)\(word)", "refused-\(word)", "inputs-\(word)"] {
            XCTAssertEqual(TechnicalWord.displayFailure(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.voiceOutcome(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.motionProbeError(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.backend(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.highlight(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.pictureSize(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.bandFailure(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.bandEnd(planted), "custom", planted)
            XCTAssertEqual(TechnicalWord.wristFailure(planted), "custom", planted)
        }
        XCTAssertEqual(TechnicalWord.displayFailure("unknown(\(word))#3"), "unknown(custom)#3")
        XCTAssertEqual(TechnicalWord.displayFailure("refused errorEvent.\(word)"), "refused errorEvent.custom")

        var failures: [String] = ["unknown", "cancelled(CancellationError)", "timedOut", "offline#-1009"]
        let errors: [GlassesDisplayError] = [.noDisplay, .sessionUnavailable, .displayInUse, .sendTimedOut,
                                             .displayDidNotStart]
        for error in errors { failures.append(SafeErrorSummary(error).description) }
        for kind in DisplayRefusalReason.Kind.allCases {
            failures.append("refused \(DisplayRefusalReason(kind: kind).token)")
        }
        for message in ["DISPLAY_ERROR_CODE_NOT_ACTIVE code=1", "code=404 went wrong", "DWA error: invalidRequest",
                        "something new"] {
            failures.append("refused \(DisplayRefusalReason(sdkMessage: message).token)")
        }
        for reason in failures {
            XCTAssertEqual(TechnicalWord.displayFailure(reason), reason)
        }
        var outcomes: [VoiceInvocationOutcome] = [.run(.startListening), .run(.interruptAndListen), .alreadyListening]
        for refusal in VoiceInvocationRefusal.allCases { outcomes.append(.refuse(refusal)) }
        for outcome in outcomes { XCTAssertEqual(TechnicalWord.voiceOutcome(outcome.reportToken), outcome.reportToken) }
        for failure in MotionChannelFailure.allCases {
            XCTAssertEqual(TechnicalWord.motionProbeError(failure.rawValue), failure.rawValue)
        }
        for failure in InputsProbeFailure.allCases {
            XCTAssertEqual(TechnicalWord.motionProbeError("inputs-" + failure.rawValue), "inputs-" + failure.rawValue)
        }
        XCTAssertEqual(TechnicalWord.motionProbeError("inputs-ended"), "inputs-ended")
        XCTAssertEqual(TechnicalWord.backend("none"), "none", "a phone-only build's")
        XCTAssertEqual(TechnicalWord.pictureSize(LensPictureScale.sizeText(CGSize(width: 576, height: 426))), "576×426")
        #if !AVENKIN_PHONE_ONLY
        for choice in DisplayBackendChoice.allCases { XCTAssertEqual(TechnicalWord.backend(choice.rawValue), choice.rawValue) }
        #endif
    }

    /// The self-tests' ids and names are the app's own (a source check).
    func testTheSelfTestsAreTheAppsOwn() throws {
        let source = try F.source("Services/Diagnostics/SubsystemProbes.swift")
        for test in TechnicalReport.SelfTest.Test.allCases {
            XCTAssertTrue(source.contains("SubsystemTest(id: \"\(test.rawValue)\", name: \"\(test.name)\""), test.rawValue)
        }
        XCTAssertEqual(source.components(separatedBy: "SubsystemTest(id:").count - 1,
                       TechnicalReport.SelfTest.Test.allCases.count)
    }

    /// What the live app gathers (a source check: a test can't run `AppState`). Each store it names
    /// is only counted, and none of the full report's text is near it.
    func testWhatTheAppGathersIsFactsAndCounts() throws {
        let source = try F.source("App/ReportGathering.swift")
        let start = try XCTUnwrap(source.range(of: "func technicalReport("))
        let end = try XCTUnwrap(source.range(of: "/// Every phone line a full report has"))
        let gathering = String(source[start.lowerBound..<end.lowerBound])
        for (store, use) in [
            ("documentStore", "ManualLanguageReport.currentCounts(store: documentStore)"),
            ("GoalStore", "GoalActivityReportLine.counts(goals: GoalStore.shared.goals,"),
            ("ActivityStore", "entries: ActivityStore.shared.entries, now: Date())"),
            ("myDayService", "shownNow: myDayService.todayFeed.cards.count,"),
        ] {
            XCTAssertTrue(gathering.contains(use), use)
            XCTAssertEqual(gathering.components(separatedBy: store).count, 2, "\(store) is named once")
        }
        for text in ["supportEnvironment", "debugEvents", "conversationStore", "FieldSessionService", "TurnTraceStore",
                     "reportIdentity", "reportSupportLines", "deviceName", "phoneLines(", "reportLines", "activeModel.map",
                     ".detail", "knownSecretValues"] {
            XCTAssertFalse(gathering.contains(text), text)
        }
    }

    // MARK: - Who can make a report

    private func appSources() throws -> [String: String] {
        var sources: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: F.sources.path) where path.hasSuffix(".swift") {
            sources[path] = try F.source(path)
        }
        XCTAssertGreaterThan(sources.count, 500, "the guard has lost sight of the sources")
        return sources
    }

    private static let policyFile = "Services/Diagnostics/ReportPolicy.swift"
    private static let builderFile = "Services/Diagnostics/ReportFile.swift"
    private static let reportFile = "Services/Diagnostics/TechnicalReport.swift"

    /// Each place that makes one of the guarded types, or extends it, as `path: text`. A guarded
    /// type is only made and extended in its own file.
    private func strangers(in sources: [String: String]) -> [String] {
        let homes = ["SendableReport": Self.builderFile, "ReportApproval": Self.policyFile,
                     "ReportSelection": Self.policyFile, "ReportPolicy": Self.policyFile,
                     "TechnicalReport": Self.reportFile]
        var found: [String] = []
        for (type, home) in homes {
            // The policy and the facts are made where the phone is read.
            let mayBeMade = ["ReportPolicy", "TechnicalReport"].contains(type)
            for (path, source) in sources where path != home && source.contains(type) {
                for line in source.components(separatedBy: "\n").map(code) {
                    let isMade = !mayBeMade && line.range(of: "\\b\(type)(\\.init)?\\(", options: .regularExpression) != nil
                    let isExtended = line.range(of: "\\bextension \(type)\\b", options: .regularExpression) != nil
                    if isMade || isExtended { found.append("\(path): \(line)") }
                }
            }
        }
        return found.sorted()
    }

    func testOnlyTheBuilderAndThePolicyCanMakeAReport() throws {
        let sources = try appSources()
        XCTAssertEqual(strangers(in: sources), [])

        let policy = try XCTUnwrap(sources[Self.policyFile])
        XCTAssertEqual(policy.components(separatedBy: "return ReportApproval(").count, 2, "only `approve` gives one")
        XCTAssertEqual(policy.components(separatedBy: "ReportApproval(").count, 2)
        XCTAssertEqual(policy.components(separatedBy: "ReportSelection(").count, 2)
        XCTAssertTrue(policy.contains("    fileprivate init(opened: Opened, contents: ReportContents"))
        XCTAssertTrue(policy.contains("    fileprivate init(selection: ReportSelection, policy: ReportPolicy)"))

        let builder = try XCTUnwrap(sources[Self.builderFile])
        XCTAssertEqual(builder.components(separatedBy: "SendableReport(").count, 2)
        XCTAssertTrue(builder.contains("    fileprivate init(approval: ReportApproval,"))
        XCTAssertTrue(builder.contains("static func build(_ approval: ReportApproval, technical: TechnicalReport,"))
        for source in [policy, builder] {
            XCTAssertEqual(source.components(separatedBy: "init(").filter { $0.hasSuffix("fileprivate ") }.count,
                           source == policy ? 2 : 1)
            for way in ["Codable", "Decodable", "unsafe"] { XCTAssertFalse(source.contains(way), way) }
        }
    }

    /// None of them can be decoded either.
    func testNothingCanBeDecodedIntoAReport() {
        func isDecodable<T>(_ type: T.Type) -> Bool { type is Decodable.Type }
        XCTAssertTrue(isDecodable(CrashNote.self), "the check must be able to say yes")
        XCTAssertFalse(isDecodable(SendableReport.self))
        XCTAssertFalse(isDecodable(ReportApproval.self))
        XCTAssertFalse(isDecodable(ReportSelection.self))
        XCTAssertFalse(isDecodable(ReportPolicy.self))
        XCTAssertFalse(isDecodable(TechnicalReport.self))
    }

    func testTheCreationScanFindsAPlantedProblem() {
        for planted in ["let report = SendableReport(approval: approval, title: title)",
                        "return ReportApproval.init(selection: selection, policy: policy)",
                        "let chosen = ReportSelection(contents: contents)",
                        "extension ReportApproval {", "extension TechnicalReport.Phone {"] {
            XCTAssertEqual(strangers(in: ["App/Elsewhere.swift": "import Foundation\n" + planted + "\n"]),
                           ["App/Elsewhere.swift: " + planted])
        }
        XCTAssertEqual(strangers(in: ["App/Elsewhere.swift": "// SendableReport(approval: approval)"]), [])
    }

    /// Until the report screen is built, nothing live uses any of this. Today's reports still come
    /// from `SupportReporting.swift`. The next phase removes this test.
    func testNothingInTheAppUsesThisYet() throws {
        let own = ["Services/Diagnostics/ReportPolicy.swift", "Services/Diagnostics/ReportFile.swift",
                   "Services/Diagnostics/ReportWording.swift", "Services/Diagnostics/TechnicalReport.swift",
                   "Services/Diagnostics/TechnicalIdentifiers.swift", "App/ReportGathering.swift"]
        for (path, source) in try appSources() where !own.contains(path) {
            for name in ["reportPolicy", "technicalReport(", "fullReportPhoneGroups", "ReportFileBuilder.", "ReportWording.",
                         " ReportPolicy(", "SendableReport", "TechnicalReport("] where source.contains(name) {
                let lines = source.components(separatedBy: "\n").map(code)
                XCTAssertFalse(lines.contains { $0.contains(name) }, "\(path): \(name)")
            }
        }
    }
}
