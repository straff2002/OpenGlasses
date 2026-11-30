import XCTest
@testable import OpenGlasses

/// What the Activity trail says about `send_to_base`, which stages a sheet and sends nothing. The
/// trail used to say "Sent your van stock to the office" for every call, a refusal or a question
/// included. Each real reply goes through the trail's own builder, and the row is checked against
/// whether that call staged a sheet. Invented stock.
@MainActor
final class VanStockTrailTests: XCTestCase {

    private let prepared = "Prepared your stock list for review"
    private let notPrepared = "Didn't prepare your stock list for review"
    /// The call ended in no reply, so the row claims neither.
    private let tried = "Tried to prepare your stock list for review"

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var directory: URL!
    /// 2026-09-21 14:13 UTC.
    private let clock = Date(timeIntervalSince1970: 1_790_000_000)
    private var unrecorded: [TaskPart] = []
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var handovers: [VanStockHandoverService] = []

    /// A list left as it is kept, or marked a clinic's.
    private let wordings: [(kind: StockPlace.Kind, clinical: Bool)] =
        StockPlace.Kind.allCases.flatMap { [(kind: $0, clinical: false), (kind: $0, clinical: true)] }

    override func setUp() {
        super.setUp()
        PolicyEnvelope.clear()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("van-stock-trail-tests-\(UUID().uuidString)", isDirectory: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
    }

    override func tearDown() {
        handovers.forEach { $0.discard() }
        handovers = []
        try? FileManager.default.removeItem(at: directory)
        PolicyEnvelope.clear()
        for key in ["fieldAssistEnabled", "hipaaMode", "organizationForbidsVanStock"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - Fixtures

    /// One line at its minimum, and one below its standard load and not low.
    private var stocked: VanStockLog {
        var log = VanStockLog()
        log.addItem(id: "clip", number: "CC-7", description: "Cable clip", minimum: .whole(5), batch: "b0")
        log.addItem(id: "bulb", description: "Indicator bulb", standard: .whole(10), standardSetBy: .base, batch: "b0")
        log.record(.counted, itemID: "clip", quantity: .whole(5), at: clock, batch: "b0", source: .handover)
        log.record(.counted, itemID: "bulb", quantity: .whole(6), at: clock, batch: "b0", source: .handover)
        return log
    }

    private struct Phone {
        let tool: VanStockTool
        let handover: VanStockHandoverService
    }

    /// A phone with `log` on it, its list kept at `kind`. A nil log is a list that cannot be read.
    private func makePhone(_ log: VanStockLog?, kind: StockPlace.Kind, clinical: Bool = false) throws -> Phone {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        if log == nil {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: folder.appendingPathComponent("van-stock.json"))
        }
        let store = VanStockStore(directory: folder, now: clock)
        if let log { store.replace(with: log, van: nil) }
        let service = VanStockService(
            store: store, place: { kind }, partsIndex: { VaultPartsIndex(files: []) }, activeJob: { nil },
            now: { [clock = self.clock] in clock.addingTimeInterval(120) }, calendar: calendar,
            jobUses: .init(record: { _ in }, remove: { _ in }, notFromVan: { _ in false },
                           unrecorded: { [unowned self] in self.unrecorded }),
            clinical: { clinical })
        let handover = VanStockHandoverService(service: service)
        handovers.append(handover)
        return Phone(tool: VanStockTool(service: service, handover: handover), handover: handover)
    }

    private func entry(_ outcome: ToolExecutionOutcome, tool: String = "van_stock",
                       action: String? = "send_to_base") -> ActivityEntry? {
        ActivityFeed.toolCall(tool: tool, actionKey: action, effectClass: .write, gate: .ran(approvalSummary: nil),
                              outcome: outcome, invocationOrigin: .model, scheduledTask: nil, plannedStep: nil,
                              operationID: "call-1", jobThreadID: nil, at: clock)
    }

    /// Runs `send_to_base` and checks its row says what the call did.
    private func check(_ phone: Phone, _ args: [String: Any], staged expected: Bool, _ note: String,
                       file: StaticString = #filePath, line: UInt = #line) async throws {
        let before = phone.handover.staged?.id
        let reply = try await phone.tool.execute(args: ["action": "send_to_base"].merging(args) { $1 })
        let after = phone.handover.staged?.id
        XCTAssertEqual(after != nil && after != before, expected, "\(note): \(reply)", file: file, line: line)
        let row = try XCTUnwrap(entry(.completed(reply)), note, file: file, line: line)
        XCTAssertEqual(row.title, expected ? prepared : notPrepared, "\(note): \(reply)", file: file, line: line)
        XCTAssertNil(row.detail, note, file: file, line: line)
    }

    // MARK: - A staged sheet is prepared, never sent

    func testAStagedSheetIsPreparedForReviewInEveryPlaceAndWording() async throws {
        for (kind, clinical) in wordings {
            let phone = try makePhone(stocked, kind: kind, clinical: clinical)
            let note = "\(kind), clinical \(clinical)"
            try await check(phone, [:], staged: true, note)
            try await check(phone, ["answered": true], staged: true, note + ", answered")
            // A clinic's list takes neither argument.
            for args in [["send_list": "top_up"], ["send_list": "top_up", "order_amount": "none"], ["send_list": "low"],
                         ["send_list": "low", "order_amount": "none"],
                         ["send_list": "low", "order_amount": "twice_minimum"]] as [[String: Any]] {
                try await check(phone, args, staged: !clinical, "\(note), \(args)")
            }
        }
    }

    func testTheRowsSayNothingWasSentAndNameNoPlace() {
        let replies: [ToolExecutionOutcome] = [.completed("Staged on the phone for the person to look at and send."),
                                               .completed("Nothing was staged."), .failedBeforeExecution(reason: "")]
        let titles = replies.compactMap { entry($0)?.title }
        XCTAssertEqual(titles, [prepared, notPrepared, tried])
        for title in titles + [ActivityTitler.templates["van_stock"]?.actions["send_to_base"] ?? "sent"] {
            XCTAssertFalse(title.lowercased().contains("sent"), title)
            for kind in StockPlace.Kind.allCases {
                XCTAssertEqual(StockPlaceWordCheck.violations(title, kind: kind), [], "\(kind): \(title)")
            }
        }
    }

    // MARK: - A refusal or a question is not

    func testAQuestionBeforeStagingIsNotPreparedInAnyPlaceOrWording() async throws {
        for (kind, clinical) in wordings {
            let phone = try makePhone(stocked, kind: kind, clinical: clinical)
            let note = "\(kind), clinical \(clinical)"
            // What was said on the job can hold a staged reply's words; it never opens the reply.
            unrecorded = [TaskPart(number: "PS-9", partDescription: "Staged on the phone for Pressure switch", verified: true)]
            try await check(phone, [:], staged: false, note + ", the job's parts")
            if !clinical {
                try await check(phone, ["send_list": "low"], staged: false, note + ", the job's parts, low")
                try await check(phone, ["send_list": "low", "order_amount": "twice_minimum"], staged: false,
                                note + ", the job's parts, twice the minimum")
            }
            try await check(phone, ["answered": true], staged: true, note + ", answered")
            unrecorded = []
        }
    }

    func testTheDaysExtrasAreAskedAboutOnAVehicleAlone() async throws {
        var log = stocked
        log.record(.loaded, itemID: "clip", quantity: .whole(1), at: clock.addingTimeInterval(60), batch: "b1", source: .spoken)
        for kind in StockPlace.Kind.allCases {
            let phone = try makePhone(log, kind: kind)
            try await check(phone, [:], staged: kind.family == .premises, "\(kind)")
            try await check(phone, ["answered": true], staged: true, "\(kind), answered")
        }
    }

    func testARefusalIsNotPreparedInAnyPlaceOrWordingWhateverWasStagedBefore() async throws {
        let refused: [[String: Any]] = [["send_list": "everything"], ["send_list": "low", "order_amount": "three"],
                                        ["order_amount": "twice_minimum"], ["send_list": 2, "answered": true]]
        for (kind, clinical) in wordings {
            let note = "\(kind), clinical \(clinical)"
            let phone = try makePhone(stocked, kind: kind, clinical: clinical)
            for earlier in [false, true] {
                if earlier { XCTAssertTrue(phone.handover.stage(), note) }
                for args in refused {
                    try await check(phone, args, staged: false, "\(note), staged earlier \(earlier), \(args)")
                }
                for key in ["hipaaMode", "organizationForbidsVanStock"] {
                    UserDefaults.standard.set(true, forKey: key)
                    try await check(phone, [:], staged: false, "\(note), staged earlier \(earlier), \(key)")
                    UserDefaults.standard.removeObject(forKey: key)
                }
                UserDefaults.standard.set(false, forKey: "fieldAssistEnabled")
                try await check(phone, [:], staged: false, "\(note), staged earlier \(earlier), Field Assist off")
                UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
            }
        }
    }

    func testWithNothingLowOrNothingReadableItIsNotPrepared() async throws {
        var full = stocked
        full.record(.counted, itemID: "clip", quantity: .whole(9), at: clock.addingTimeInterval(60), batch: "b1", source: .typed)
        for kind in StockPlace.Kind.allCases {
            for log in [full, VanStockLog()] {
                try await check(try makePhone(log, kind: kind), ["send_list": "low"], staged: false, "\(kind), nothing low")
            }
            for args in [[:], ["send_list": "low"]] as [[String: Any]] {
                try await check(try makePhone(nil, kind: kind), args, staged: false, "\(kind), not readable, \(args)")
            }
        }
    }

    func testABusinesssOwnSystemIsNotPreparedInAnyPlace() async throws {
        let h = StockSystemVanStockHarness()
        defer { h.cleanUp() }
        try h.connect()
        for kind in StockPlace.Kind.allCases {
            h.kind = kind
            for args in [[:], ["answered": true], ["send_list": "low", "order_amount": "twice_minimum"]] as [[String: Any]] {
                let reply = try await h.run(["action": "send_to_base"].merging(args) { $1 })
                XCTAssertTrue(reply.hasPrefix("Stock is kept in Square"), reply)
                XCTAssertEqual(entry(.completed(reply))?.title, notPrepared, "\(kind), \(args)")
            }
        }
    }

    // MARK: - No reply

    /// An unknown call can be settled as done later, which changes only the row's outcome, so its
    /// title must already be true either way.
    func testACallWithNoReplyClaimsNeither() throws {
        let reply = "Staged on the phone for the technician to look at and send."
        for outcome in [.failedBeforeExecution(reason: reply), .rejected(reason: reply),
                        .outcomeUnknown(operationID: "call-1", message: reply)] as [ToolExecutionOutcome] {
            XCTAssertEqual(entry(outcome)?.title, tried, "\(outcome)")
        }
        let failed = try XCTUnwrap(entry(.failedBeforeExecution(reason: "no")))
        let spoken = ActivityPhraser(now: clock.addingTimeInterval(60), timeZone: calendar.timeZone)
            .summary(of: [failed], window: .today)
        XCTAssertTrue(spoken.contains("Tried to prepare your stock list for review, but it didn't work."), spoken)
    }

    // MARK: - The router, and what stays the same

    func testTheRoutersRowSaysWhatTheCallDid() async throws {
        let phone = try makePhone(stocked, kind: .store)
        let registry = NativeToolRegistry(locationService: LocationService())
        registry.register(phone.tool)
        let router = NativeToolRouter(registry: registry)
        router.operationJournal = ProtectedOperationJournal(directory: directory.appendingPathComponent("journal"))
        let recorder = FakeActivityRecorder()
        router.activityRecorder = recorder
        _ = await router.executeRoot(name: "van_stock", args: ["action": "send_to_base", "send_list": "everything"],
                                     invocationID: "call-1")
        XCTAssertNil(phone.handover.staged)
        _ = await router.executeRoot(name: "van_stock", args: ["action": " Send_To_Base ", "send_list": "low"],
                                     invocationID: "call-2")
        XCTAssertNotNil(phone.handover.staged)
        XCTAssertEqual(recorder.entries.map(\.title), [notPrepared, prepared])
    }

    func testEveryOtherCallKeepsItsTitle() {
        let staged = ToolExecutionOutcome.completed("Staged on the phone for the technician to look at and send.")
        let expected: [(String?, String)] = [
            ("load", "Loaded parts onto your van"), ("use", "Recorded a part used from your van"),
            ("remove", "Took a part off your van stock"), ("undo", "Undid a van stock change"),
            ("top_up", "Topped up your van stock"), ("set_standard", "Set a standard van stock level"),
            (nil, "Updated your van stock"),
        ]
        for outcome in [staged, .completed("Nothing was changed."), .failedBeforeExecution(reason: "no")] {
            for (action, title) in expected {
                XCTAssertEqual(entry(outcome, action: action)?.title, title, action ?? "-")
            }
            for read in ["check", "list", "low", "count", "unrecorded"] {
                XCTAssertNil(entry(outcome, action: read), read)
            }
        }
        XCTAssertEqual(entry(staged, tool: "field_session")?.title, "Updated your job session")
        XCTAssertEqual(entry(.completed("Not started."), tool: "rule_chain", action: "start")?.title,
                       "Didn't start a rule chain")
        XCTAssertEqual(entry(.completed(RuleChainTool.startedMarker + "Example'."), tool: "rule_chain", action: "start")?.title,
                       "Started a rule chain")
    }
}
