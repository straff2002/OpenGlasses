import XCTest
@testable import OpenGlasses

/// Made-up phones, jobs and records for Plan NO's report tests. Every name, part, address and
/// message is invented. Nothing here reads a live service, a preference or a file.
enum ReportFixtures {

    static let support = "help@northbridge.example"
    static let office = "office@northbridge.example"
    static let developer = DeveloperContact.supportEmail

    /// 2027-01-15 08:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let hour: TimeInterval = 3_600

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func policy(company: Bool = false, medical: Bool = false, email: String = "",
                       office: [String] = [], contacts: [String]? = nil) -> ReportPolicy {
        ReportPolicy(phone: ReportPhone(hasStoredEnrolment: company), medicalCompliance: medical,
                     supportEmail: email, officeRecipients: office,
                     pilot: .init(isOn: contacts != nil, enrolment: "enrol123", contacts: contacts))
    }

    static func approval(_ entry: ReportEntryPoint, _ contents: ReportContents? = nil,
                         policy: ReportPolicy = ReportFixtures.policy()) throws -> ReportApproval {
        var selection = try XCTUnwrap(policy.open(entry))
        if let contents { selection = try XCTUnwrap(policy.changing(selection, to: contents)) }
        return try XCTUnwrap(policy.approve(selection))
    }

    /// The app's source, by its path under `OpenGlasses/Sources`.
    static func source(_ path: String) throws -> String {
        try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
    }

    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
    }

    // MARK: - The whole app, for the source guards

    /// Every Swift file in the app, by its path under `sources`, without its comment lines. Read
    /// once: several guards need it.
    static let appCode: [String: String] = {
        var code: [String: String] = [:]
        let paths = (try? FileManager.default.subpathsOfDirectory(atPath: sources.path)) ?? []
        for path in paths where path.hasSuffix(".swift") {
            code[path] = withoutComments((try? source(path)) ?? "")
        }
        return code
    }()

    static func withoutComments(_ source: String) -> String {
        source.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// How many times `text` is in `source`. It searches the bytes, so a guard can look through the
    /// whole app for dozens of texts.
    static func count(of text: String, in source: String) -> Int {
        let wanted = Array(text.utf8)
        let found = source.utf8.withContiguousStorageIfAvailable { bytes -> Int in
            guard let start = bytes.baseAddress, !wanted.isEmpty else { return 0 }
            var count = 0
            var offset = 0
            while let hit = memmem(start + offset, bytes.count - offset, wanted, wanted.count) {
                count += 1
                offset = UnsafeRawPointer(start).distance(to: UnsafeRawPointer(hit)) + wanted.count
            }
            return count
        }
        return found ?? source.components(separatedBy: text).count - 1
    }

    // MARK: - Planted content

    /// A value for each kind of thing technical details mustn't have.
    enum Planted {
        static let technician = "Moana Example, technician T-5512"
        static let customer = "Rangi Example"
        static let address = "12 Example Terrace"
        static let part = "PN-7741-X"
        static let jobNumber = "90417"
        static let jobName = "Northbridge plant room"
        static let spoken = "the flue is blocked again"
        static let threadTitle = "Blocked flue at the hall"
        static let query = "Kererū burner recall"
        static let searchResult = "Two burners were recalled in May"
        static let argument = "the Tui Street freezer"
        static let toolResult = "Use the larger breaker for Tui Street"
        static let lookup = "Kōwhai chiller ratings"
        static let lookupResult = "Found in row 3, under Full load"
        static let document = "Northbridge boiler handbook"
        static let vault = "Northbridge private manuals"
        static let workbook = "Riverside Clinic stock"
        static let tool = "moana_invoice_tool"
        static let model = "moana-bench-model"
        static let modelName = "Moana's bench model"
        static let glasses = "Moana's Wayfarers"
        static let wakePhrase = "Hey Kererū Boilers"
        static let activity = "Messaged Aroha Example"
        static let requestID = "northbridge-req-17"
        static let bundleID = "nz.moana.assistant"
        /// A day's full report is meant to carry every one of these.
        static let inADayReport = [
            technician, customer, address, part, jobNumber, jobName, spoken, threadTitle, query, searchResult,
            argument, toolResult, lookup, lookupResult, document, vault, workbook, tool, model, modelName, glasses, wakePhrase,
            activity, requestID, bundleID,
        ]

        static let selfTestReply = "The invoice for Hone is ready"
        static let rawError = "Could not reach https://boiler.example/job"
        static let recordWord = "northbridge_word"
        static let documentID = "northbridge-manual-7"
        /// No report carries these, so the test looks for each where it was put.
        static let onlyAtTheirSource = [selfTestReply, rawError, recordWord, documentID]

        static let all = inADayReport + onlyAtTheirSource
    }

    static func token(_ key: PrivacyEvent.Key, _ value: String) -> PrivacyEvent.Field {
        .init(key, .token(PrivacyToken(value)))
    }

    static func entry(_ category: PrivacyLog.Category, _ name: PrivacyEvent.Name,
                      _ fields: [PrivacyEvent.Field], at date: Date, run: String) -> DiagnosticRing.Entry {
        DiagnosticRing.Entry(timestamp: date, category: category, name: name,
                             line: PrivacyEventEncoder.encode(PrivacyEvent(category, name, fields)), run: run)
    }

    /// An earlier run and this one, with custom names in both.
    static var events: DiagnosticRing.Snapshot {
        let earlier = entry(.tools, .toolRun, [token(.event, "succeeded"), token(.tool, Planted.tool)],
                            at: now.addingTimeInterval(-hour), run: "earlier")
        let request = entry(.model, .model, [token(.event, "apiError"), token(.request, Planted.requestID)],
                            at: now.addingTimeInterval(-600), run: "current")
        let model = entry(.model, .model, [token(.event, "turnStarted"), token(.model, Planted.model)],
                          at: now.addingTimeInterval(-300), run: "current")
        let plain = entry(.tools, .toolRun, [token(.event, "succeeded"), token(.tool, "web_search")],
                          at: now.addingTimeInterval(-200), run: "current")
        return DiagnosticRing.Snapshot(history: [earlier], historyProblem: nil,
                                       current: [request, model, plain], runID: "current")
    }

    /// Records with a planted word everywhere one can be kept as text.
    static var glasses: TechnicalReport.Glasses {
        let word = Planted.recordWord
        var glasses = TechnicalReport.Glasses(link: .connected(battery: 82, hasDisplay: true))
        glasses.display.failures.record(.picture, outcome: .failed, reason: word, at: now)
        glasses.display.failures.record(.picture, outcome: .failed, reason: "unknown(\(word))#3", at: now)
        glasses.display.failures.record(.screen, outcome: .failed,
                                        reason: "refused glassesAppError.invalidRequest", at: now)
        glasses.bandCheck = BandCheckResult(endedAt: now, ending: .finished, backend: word, lessons: [],
                                            stalePresses: 0, intervalsMs: [])
        glasses.lensPage.update(word) { entry in
            entry.viewsOpened = 1
            entry.highlights = [word: 2]
            entry.pictureSizes = [word]
            entry.bandFailures = 1
            entry.bandFailureReasons = [word: 1]
            entry.bandEnds = [word: 1]
            entry.wristFailures = 1
            entry.wristFailureReasons = [word: 1]
        }
        glasses.fitModel = TechnicalGlassesModel(Planted.glasses)
        glasses.voiceInvocations = [[
            .init(at: now, event: .answered(outcome: word, answer: .success, milliseconds: 5, delivered: true)),
            .init(at: now, event: .lateOutcome(outcome: word, success: false, milliseconds: 9)),
        ]]
        var run = MotionProbeLedger.Run(startedAt: now)
        run.errors = [(word, 5), ("inputs-" + word, 6)]
        glasses.motionProbe = MotionProbeLedger.Record(totalRuns: 1, runs: [run])
        return glasses
    }

    static let selfTestOutcomes: [String: SubsystemTestRunner.Outcome] = [
        "query": .init(passed: false, detail: Planted.selfTestReply, seconds: 1.2, reason: .unexpectedReply),
        "tts": .init(passed: false, detail: Planted.rawError, seconds: 0.4, reason: nil),
        "wakeword": .init(passed: true, detail: Planted.wakePhrase, seconds: 0.1, reason: nil),
    ]

    static let documents = [DocumentStore.LanguageDiagnostic(
        documentId: Planted.documentID, isManual: true, profile: .unknown, script: .latin,
        modelClass: Planted.recordWord, chunksWithVectors: 1, chunks: 2)]

    static let activity = ActivityEntry(id: UUID(), at: now.addingTimeInterval(-500), kind: .action,
                                        title: Planted.activity, detail: "at \(Planted.address)",
                                        authorisation: .asked, origin: .wearer, outcome: .done)

    static let identity = AppBuildIdentity(version: "2026.12", build: "809", commit: "9f9f57e28",
                                           channel: .testFlight, bundleID: Planted.bundleID)

    /// Every kind of technical fact, with something planted wherever text could get in.
    static var technical: TechnicalReport {
        let phone = TechnicalReport.Phone(
            build: TechnicalBuild(identity), systemName: TechnicalSystemName("iOS"),
            systemVersion: TechnicalVersion("27.0"), hardware: TechnicalHardware("iPhone18,1"),
            language: TechnicalLocale("en_NZ"),
            phoneLanguages: [TechnicalLocale("en-NZ"), TechnicalLocale("mi-NZ")],
            storefront: TechnicalCountry("NZ"), mode: .direct, provider: .custom, transcription: .auto)
        var report = TechnicalReport(phone: phone)
        report.glasses = glasses
        report.counts.documents = ManualLanguageReport.counts(documents, models: [])
        report.counts.goals = GoalActivityReportLine.counts(goals: [], entries: [activity], now: now)
        report.counts.scenarios = .init(tried: 2, total: 9)
        report.selfTest = TechnicalReport.SelfTest.Test.allCases.map { test in
            TechnicalReport.SelfTest(test: test, outcome: selfTestOutcomes[test.rawValue])
        }
        report.events = events
        report.crashNotes = [crash]
        return report
    }

    /// With a frame `Scripts/symbolicate-crash-report.sh` can read.
    static let crash = CrashNote(
        windowStart: now.addingTimeInterval(-1_800), windowEnd: now.addingTimeInterval(-1_740),
        appVersion: "2026.12", build: "809", osVersion: "iPhone OS 27.0", exceptionType: 10,
        exceptionCode: 0, signal: 6, terminationReason: nil, exception: nil,
        frames: [.init(binary: "OpenGlasses", uuid: "9F8E7D6C-5B4A-3928-1716-151413121110", offset: 98_304)])

    // MARK: - A full report

    static let day = ReportContents.day(now, otherConversations: true)
    static let job = ReportContents.job(sessionId: "job-1")
    static let conversation = ReportContents.conversation(threadId: "thread-2")
    static let reply = ReportContents.reply(threadId: "thread-2", messageId: "message-2")

    /// Each kind of full report, with how it's opened and changed to.
    static let fullReports: [(name: String, entry: ReportEntryPoint, contents: ReportContents)] = [
        ("reply", .reply(threadId: "thread-2", messageId: "message-2"), reply),
        ("conversation", .settings, conversation),
        ("day", .settings, day),
        ("job", .pastJob(sessionId: "job-1"), job),
        ("crash", .crash(day: now), day),
    ]

    private static func trace(thread: String, session: String?, at date: Date) -> TurnTrace {
        var timeline = TurnTimeline(backend: .direct(.custom), model: Planted.model)
        timeline.mark(.commit, at: date)
        timeline.threadId = thread
        timeline.fieldSessionId = session
        timeline.manualPassages = ["\(Planted.document), page 12"]
        let evidence = TurnTimeline.ToolEvidence(arguments: [(name: "where", value: Planted.argument)],
                                                 returned: .asReturned(Planted.toolResult))
        // A lookup's record has no text from the book itself, only how much was left out.
        let lookup = TurnTimeline.ToolEvidence(arguments: [(name: "table", value: Planted.lookup)],
                                               returned: .bookTextLeftOut(Planted.lookupResult, leftOut: 41))
        timeline.toolCalls = [
            .init(name: Planted.tool, outcome: "completed"),
            .init(name: "web_search", outcome: "completed",
                  search: .init(query: Planted.query, result: Planted.searchResult)),
            .init(name: "rule_chain", outcome: "completed", detail: evidence),
            .init(name: "table_lookup", outcome: "completed", detail: lookup),
        ]
        return TurnTrace(timeline, sealedAt: date.addingTimeInterval(3))
    }

    static let jobTurn = trace(thread: "thread-1", session: "job-1", at: now.addingTimeInterval(-900))
    static let conversationTurn = trace(thread: "thread-2", session: nil, at: now.addingTimeInterval(-300))

    private static func said(_ text: String, _ speaker: JobTranscriptExport.Speaker,
                             secondsAgo: TimeInterval) -> JobTranscriptExport.Line {
        .init(timestamp: now.addingTimeInterval(-secondsAgo), speaker: speaker, text: text, imageAttached: false)
    }

    static let visit = JobTranscriptExport.Job(
        sessionId: "job-1", jobNumber: "Job \(Planted.jobNumber)", vaultName: Planted.vault, equipment: nil,
        outcome: "Resolved", startedAt: now.addingTimeInterval(-1_000), endedAt: now.addingTimeInterval(-800),
        threadId: "thread-1", source: .conversation,
        lines: [said("\(Planted.spoken), says \(Planted.customer)", .technician, secondsAgo: 910),
                said("Order \(Planted.part).", .assistant, secondsAgo: 890)],
        name: Planted.jobName)

    static let talk = JobTranscriptExport.Conversation(
        threadId: "thread-2", title: Planted.threadTitle,
        lines: [said("Is the spare at \(Planted.address)?", .technician, secondsAgo: 310),
                said("It's in the van.", .assistant, secondsAgo: 290)])

    /// What `JobTranscriptExporter.gather` would return for `contents`.
    static func gathered(for contents: ReportContents) throws -> JobTranscriptExporter.Gathered {
        var gathered = JobTranscriptExporter.Gathered(
            scope: try XCTUnwrap(contents.scope), options: contents.options,
            window: (now.addingTimeInterval(-2 * hour), now.addingTimeInterval(1)))
        var traces: [TurnTrace] = [conversationTurn]
        switch contents {
        case .technical:
            break
        case .reply:
            gathered.conversations = [.init(threadId: talk.threadId, title: JobTranscriptExport.reportedReplyTitle,
                                            lines: talk.lines)]
            gathered.answeredBy = "Custom / \(Planted.model)"
        case .conversation:
            gathered.conversations = [talk]
        case .day(let day, let otherConversations):
            gathered.window = JobTranscriptExport.window(of: day, calendar: calendar)
            gathered.jobs = [visit]
            gathered.conversations = otherConversations ? [talk] : []
            traces = [jobTurn, conversationTurn]
        case .job:
            gathered.jobs = [visit]
            traces = [jobTurn]
        }
        var details = JobTranscriptExport.Details(traces: traces)
        details.jobEvents = ["job-1": [SessionLogger.Event(timestamp: now.addingTimeInterval(-850),
                                                           kind: .taskStarted, text: "Fit \(Planted.part)",
                                                           payload: nil)]]
        details.activity = contents.kind == .day ? [activity] : []
        // A reply and a conversation are given it too, so the test for it can't pass by default.
        details.debugLog = ["[07:59:00] heard \(Planted.wakePhrase)", "[07:59:30] debug line two"]
        gathered.details = details
        gathered.from = Planted.technician
        return gathered
    }

    /// The phone lines a full report is given, a group for each kind. Written out here, apart from
    /// `TechnicalReport`.
    static let phoneGroups: [[String]] = [
        ["App: 2026.12 (809)"],
        ["Source: 9f9f57e28 when the Xcode project was generated"],
        ["Installed from: TestFlight (\(Planted.bundleID))"],
        ["System: iOS 27.0"], ["Device: iPhone18,1"], ["Language: en_NZ"], ["Phone languages: en-NZ, mi-NZ"],
        ["App Store region: NZ"], ["Mode: direct"],
        ["AI model set now: \(Planted.modelName) (Custom (OpenAI-compatible)); each turn above names the model that answered it"],
        ["Transcription preference: auto"],
        ["Reported by: \(Planted.technician)"],
        ["Glasses: connected — \(Planted.glasses), battery 82%", "Glasses display: yes"],
        ["Document languages: 1 documents (1 manuals); by script Latin 1; words only 0",
         "Document 1: manual · latin · vectors 1/2"],
        ["Clinic workbook: \(Planted.workbook)"],
        ["Goals: 0 active; activity entries (14 d): 1"],
        ["Things to try: 2 of 9"],
        ["Job open: Job \(Planted.jobNumber)"],
    ]

    static func full(_ contents: ReportContents) throws -> ReportFileBuilder.FullReport {
        .init(gathered: try gathered(for: contents), phoneGroups: phoneGroups, app: identity.summary)
    }

    static func build(_ approval: ReportApproval, technical: TechnicalReport = ReportFixtures.technical,
                      full: ReportFileBuilder.FullReport? = nil, secrets: [String] = []) -> SendableReport? {
        ReportFileBuilder.build(approval, technical: technical, full: full, secrets: secrets, now: now,
                                calendar: calendar)
    }

    static func fullReport(_ entry: ReportEntryPoint, _ contents: ReportContents) throws -> SendableReport {
        try XCTUnwrap(build(try approval(entry, contents), full: try full(contents)))
    }

    /// A phone with nothing recorded on it.
    static var quietPhone: TechnicalReport { TechnicalReport(phone: technical.phone) }

    /// A full report made by the report screen's own policy and builder, for a test with its own
    /// jobs, conversations and turns.
    static func report(_ scope: JobTranscriptExport.Scope, jobs: [JobTranscriptExport.Job] = [],
                       conversations: [JobTranscriptExport.Conversation] = [],
                       details: JobTranscriptExport.Details = .init(),
                       technical: TechnicalReport = ReportFixtures.quietPhone, app: String? = nil,
                       answeredBy: String? = nil, secrets: [String] = [],
                       at now: Date) throws -> SendableReport {
        let entry: ReportEntryPoint
        let contents: ReportContents
        var window = (start: now.addingTimeInterval(-24 * hour), end: now.addingTimeInterval(1))
        switch scope {
        case .job(let sessionId):
            entry = .pastJob(sessionId: sessionId)
            contents = .job(sessionId: sessionId)
        case .day(let day):
            entry = .day(day)
            contents = .day(day, otherConversations: true)
            window = JobTranscriptExport.window(of: day, calendar: calendar)
        case .conversation(let threadId):
            entry = .settings
            contents = .conversation(threadId: threadId)
        case .reply(let threadId, let messageId):
            entry = .reply(threadId: threadId, messageId: messageId)
            contents = .reply(threadId: threadId, messageId: messageId)
        }
        var gathered = JobTranscriptExporter.Gathered(scope: scope, options: contents.options, window: window)
        gathered.jobs = jobs
        gathered.conversations = conversations
        gathered.details = details
        gathered.answeredBy = answeredBy
        let full = ReportFileBuilder.FullReport(gathered: gathered, app: app)
        let made = ReportFileBuilder.build(try approval(entry, contents), technical: technical, full: full,
                                           secrets: secrets, now: now, calendar: calendar)
        return try XCTUnwrap(made)
    }

    static func technicalReport(_ policy: ReportPolicy = ReportFixtures.policy()) throws -> SendableReport {
        try XCTUnwrap(build(try approval(.settings, policy: policy)))
    }

    static func text(_ report: SendableReport) -> String {
        String(decoding: report.data, as: UTF8.self)
    }
}
