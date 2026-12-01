import XCTest
@testable import OpenGlasses

/// What the Activity trail says about `van_stock`. `send_to_base` stages a sheet and sends nothing,
/// and its row says whether that call staged one. Every other row is checked against whether that
/// call changed the list: a refused load used to read "Loaded parts onto your van", in a shop too.
/// The calls run the real tool. Invented stock.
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
    private var probe: TrailProbe!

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
        probe = TrailProbe()
    }

    override func tearDown() {
        probe.cleanUp()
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
            jobUses: .init(record: { _ in }, remove: { _ in }, notFromVan: { _ in true },
                           unrecorded: { [unowned self] in self.unrecorded }),
            clinical: { clinical })
        let handover = VanStockHandoverService(service: service)
        handovers.append(handover)
        return Phone(tool: VanStockTool(service: service, handover: handover), handover: handover)
    }

    private func entry(_ outcome: ToolExecutionOutcome, tool: String = "van_stock", action: String? = "send_to_base",
                       report: ActivityToolReport? = nil) -> ActivityEntry? {
        ActivityFeed.toolCall(tool: tool, actionKey: action, effectClass: .write, gate: .ran(approvalSummary: nil),
                              outcome: outcome, invocationOrigin: .model, scheduledTask: nil, plannedStep: nil,
                              operationID: "call-1", jobThreadID: nil, report: report, at: clock)
    }

    /// Runs a call and gives back its reply and the report the trail titles it from.
    private func run(_ tool: VanStockTool, _ args: [String: Any]) async throws
        -> (reply: String, report: ActivityToolReport?) {
        let slot = ActivityToolReporting.Slot()
        let reply = try await ActivityToolReporting.$slot.withValue(slot) { try await tool.execute(args: args) }
        return (reply, slot.report)
    }

    /// Runs `send_to_base` and checks its row says what the call did.
    private func check(_ phone: Phone, _ args: [String: Any], staged expected: Bool, _ note: String,
                       file: StaticString = #filePath, line: UInt = #line) async throws {
        let before = phone.handover.staged?.id
        let (reply, report) = try await run(phone.tool, ["action": "send_to_base"].merging(args) { $1 })
        let after = phone.handover.staged?.id
        XCTAssertEqual(after != nil && after != before, expected, "\(note): \(reply)", file: file, line: line)
        let row = try XCTUnwrap(entry(.completed(reply), report: report), note, file: file, line: line)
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
        let titles = ["Staged on the phone for the person to look at and send.", "Nothing was staged."].compactMap {
            entry(.completed($0), report: VanStockTool.trailReport(action: "send_to_base", reply: $0,
                                                                   wording: StockPlaceWording(.van), system: false))?.title
        } + [entry(.failedBeforeExecution(reason: ""))?.title].compactMap { $0 }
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
                let (reply, report) = try await run(h.tool, ["action": "send_to_base"].merging(args) { $1 })
                XCTAssertTrue(reply.hasPrefix("Stock is kept in Square"), reply)
                XCTAssertEqual(entry(.completed(reply), report: report)?.title, notPrepared, "\(kind), \(args)")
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
            // Nor does what the tool said before it was given up on.
            XCTAssertEqual(entry(outcome, report: .titled(prepared))?.title, tried, "\(outcome)")
            for action in VanStockTool.actions + VanStockTool.clinicalActions
            where !["check", "list", "low", "unrecorded", "top_up", "report", "send_to_base"].contains(action) {
                XCTAssertEqual(entry(outcome, action: action, report: .titled("Loaded parts onto your van"))?.title,
                               "Tried to update your stock", "\(action) \(outcome)")
            }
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

    // MARK: - Every other action: the row says what the call did

    private let noChange = "Didn't update your stock"

    private func line(_ args: [String: Any]) -> [String: Any] { ["description": "Cable clip"].merging(args) { $1 } }

    /// Each kind's title for a change that was made. A van's are the ones it has always had.
    private func titles(_ kind: StockPlace.Kind) -> [String: String] {
        switch kind {
        case .van: return ["load": "Loaded parts onto your van", "use": "Recorded a part used from your van",
                           "remove": "Took a part off your van stock", "undo": "Undid a van stock change",
                           "set_standard": "Set a standard van stock level", "count": "Recorded a van stock count",
                           "waste": "Updated your van stock", "not_from_van": "Noted that a part didn't come off the van"]
        case .truck: return ["load": "Loaded parts onto your truck", "use": "Recorded a part used from your truck",
                             "remove": "Took a part off your truck stock", "undo": "Undid a truck stock change",
                             "set_standard": "Set a standard truck stock level", "count": "Recorded a truck stock count",
                             "waste": "Updated your truck stock",
                             "not_from_van": "Noted that a part didn't come off the truck"]
        case .store: return premises(["load": "Received stock into your store",
                                      "use": "Recorded stock sold or used from your store",
                                      "not_from_van": "Noted that a part didn't come from the store"])
        case .warehouse: return premises(["load": "Received stock into your warehouse",
                                          "use": "Recorded stock sold or used from your warehouse",
                                          "not_from_van": "Noted that a part didn't come from the warehouse"])
        case .stock: return premises(["load": "Received stock", "use": "Recorded stock used or sold",
                                      "not_from_van": "Noted that a part didn't come from stock"])
        }
    }

    private func premises(_ own: [String: String]) -> [String: String] {
        ["remove": "Took stock off your stock list", "undo": "Undid a stock change",
         "set_standard": "Set a par level for your stock", "count": "Recorded a stock count",
         "waste": "Updated your stock"].merging(own) { $1 }
    }

    func testAChangeThatWasMadeIsTitledForWhereTheListIsKept() async throws {
        let calls: [[String: Any]] = [
            line(["action": "load", "quantity": 2]), line(["action": "use", "quantity": 1]),
            line(["action": "remove", "quantity": 1, "reason": "damaged"]),
            line(["action": " Count ", "quantity": 8]), line(["action": "waste", "quantity": 1]),
            line(["action": "set_standard", "quantity": 12]), ["action": "undo"],
            ["action": "not_from_van", "part": "CC-7"],
        ]
        for kind in StockPlace.Kind.allCases {
            let phone = try makePhone(stocked, kind: kind)
            for args in calls {
                let action = (args["action"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                let (reply, title) = await probe.run(phone.tool, args)
                XCTAssertEqual(title, titles(kind)[action], "\(kind) \(action): \(reply)")
                XCTAssertEqual(StockPlaceWordCheck.violations(title ?? "", kind: kind), [], "\(kind): \(title ?? "")")
            }
        }
    }

    func testAClinicsChangesAreTitledInItsWords() async throws {
        let expected: [(args: [String: Any], title: String)] = [
            (line(["action": "receive", "quantity": 10]), "Recorded doses received"),
            (line(["action": "load", "quantity": 1]), "Recorded doses received"),
            (line(["action": "give", "quantity": 1]), "Recorded doses given"),
            (line(["action": "use", "quantity": 2]), "Recorded doses given"),
            (line(["action": "waste", "quantity": 1, "waste_reason": "expired"]), "Recorded doses wasted"),
            (line(["action": "remove", "quantity": 1, "reason": "returned"]), "Took doses off your stock list"),
            (line(["action": "count", "quantity": 4]), "Recorded a stock count"),
            (["action": "undo"], "Undid a stock change"),
        ]
        for kind in StockPlace.Kind.allCases {
            let phone = try makePhone(stocked, kind: kind, clinical: true)
            for (args, title) in expected {
                let (reply, row) = await probe.run(phone.tool, args)
                XCTAssertEqual(row, title, "\(kind) \(args): \(reply)")
            }
            let (reply, row) = await probe.run(phone.tool, ["action": "report", "period": "today"])
            XCTAssertNil(row, "a report only reads: \(reply)")
        }
    }

    /// Refused or asked about, on the phone's own list. Nothing on it changes, and the row says so.
    func testARefusalOrAQuestionIsNotTitledAsDone() async throws {
        var log = stocked
        log.addItem(id: "long", description: "Cable clip long", batch: "b0")
        for (kind, clinical) in wordings {
            let refused: [[String: Any]] = [
                line(["action": "load", "quantity": 0]), line(["action": "load", "quantity": "1.5"]),
                line(["action": "use", "quantity": 0]), ["action": "use", "description": "Left-handed widget"],
                ["action": "use", "description": "clip"],
                ["action": "remove", "description": "Left-handed widget"], ["action": "remove"],
                line(["action": "count"]), line(["action": "count", "quantity": -1]),
                line(["action": "set_standard"]), line(["action": "waste", "quantity": 0]),
                line(["action": "load", "unit": "furlong"]), ["action": "not_from_van"],
                ["action": "undo"], ["action": "load"], ["action": "load", "to_standard": true],
                ["action": "something_new"], [:],
            ]
            let phone = try makePhone(log, kind: kind, clinical: clinical)
            let quiet = try makePhone(VanStockLog(), kind: kind, clinical: clinical)
            for args in refused {
                // Undo has nothing to take back only where nothing was recorded; a top-up has
                // nothing to do only where no standard is set.
                let empty = args["action"] as? String == "undo" || args["to_standard"] != nil
                let (reply, title) = await probe.run((empty ? quiet : phone).tool, args)
                XCTAssertEqual(title, noChange, "\(kind), clinical \(clinical), \(args): \(reply)")
            }
            let unreadable = try makePhone(nil, kind: kind, clinical: clinical)
            for action in ["load", "use", "remove", "count", "waste", "undo", "set_standard"] {
                let (reply, title) = await probe.run(unreadable.tool, line(["action": action, "quantity": 1]))
                XCTAssertEqual(title, noChange, "\(kind), unreadable, \(action): \(reply)")
            }
            for read in ["check", "list", "low", "unrecorded", "top_up"] {
                let (reply, title) = await probe.run(phone.tool, line(["action": read]))
                XCTAssertNil(title, "\(kind) \(read): \(reply)")
            }
        }
    }

    func testSwitchedOffStockChangesNothing() async throws {
        let phone = try makePhone(stocked, kind: .van)
        UserDefaults.standard.set(true, forKey: "organizationForbidsVanStock")
        let (reply, title) = await probe.run(phone.tool, line(["action": "load", "quantity": 2]))
        XCTAssertTrue(reply.contains("switched"), reply)
        XCTAssertEqual(title, noChange)
    }

    /// Several parts in one call: one that went in makes the row true. A retry is not a second one.
    func testPartOfACallAndARetry() async throws {
        let phone = try makePhone(stocked, kind: .van)
        let mixed: [String: Any] = ["action": "use", "items": [line(["quantity": 1]),
                                                               ["description": "Left-handed widget", "quantity": 1]]]
        let (reply, title) = await probe.run(phone.tool, mixed)
        XCTAssertEqual(title, "Recorded a part used from your van", reply)
        let (again, retried) = await probe.run(phone.tool, mixed)
        XCTAssertEqual(retried, "Didn't record the same stock change twice", again)

        let refused: [String: Any] = ["action": "use", "description": "Left-handed widget", "quantity": 1]
        for _ in 0..<2 {
            let (reply, title) = await probe.run(phone.tool, refused)
            XCTAssertEqual(title, noChange, "a retried refusal changed nothing either: \(reply)")
        }
    }

    /// Words said about a part can be the app's own sentence, and never read as a change.
    func testWhatWasSaidCannotReadAsAChange() async throws {
        let phone = try makePhone(stocked, kind: .van)
        let words = VanStockService.saying("Widget", ["1 widget put on the van"])
        let (reply, title) = await probe.run(phone.tool, ["action": "use", "description": words])
        XCTAssertEqual(title, noChange, reply)
    }

    func testABusinesssOwnSystemIsNeverTitledAsChangingTheStock() async throws {
        for kind in StockPlace.Kind.allCases {
            let h = StockSystemVanStockHarness()
            defer { h.cleanUp() }
            try h.connect()
            h.kind = kind
            let goods = kind.family == .vehicle ? "parts" : "stock"
            let use: [String: Any] = ["action": "use", "part": "ZX-455", "quantity": 1]
            for args in [["action": "load", "part": "ZX-455", "quantity": 2], ["action": "count", "part": "ZX-455", "quantity": 2],
                         ["action": "set_standard", "part": "ZX-455", "quantity": 2], ["action": "waste", "part": "ZX-455"],
                         ["action": "undo"], ["action": "sell", "part": "ZX-455"], ["action": "receive", "part": "ZX-455"],
                         ["action": "remove", "part": "ZX-455", "reason": "lent"],
                         ["action": "use", "part": "NO-SUCH-1"]] as [[String: Any]] {
                let (reply, title) = await probe.run(h.tool, args)
                XCTAssertEqual(title, noChange, "\(kind) \(args): \(reply)")
            }
            let (read, none) = await probe.run(h.tool, ["action": "top_up"])
            XCTAssertNil(none, read)
            if kind.family == .vehicle {
                let (reply, title) = await probe.run(h.tool, use)
                XCTAssertEqual(title, noChange, "a vehicle's use needs a job: \(reply)")
            }
            h.job = VanStockService.Job(sessionID: "s-1", reference: "JOB-1")
            let (reply, title) = await probe.run(h.tool, use)
            XCTAssertEqual(title, "Noted \(goods) used, for you to confirm", "\(kind): \(reply)")
            XCTAssertEqual(StockPlaceWordCheck.violations(title ?? "", kind: kind), [])
            let (undone, back) = await probe.run(h.tool, ["action": "undo"])
            XCTAssertEqual(back, "Took back a note about your stock", "\(kind): \(undone)")
            XCTAssertEqual(h.staged.count, 0)
        }
    }

    func testOtherToolsKeepTheirTitles() {
        let done = ToolExecutionOutcome.completed("Done.")
        XCTAssertEqual(entry(done, tool: "field_session")?.title, "Updated your job session")
        XCTAssertEqual(entry(.completed("Not started."), tool: "rule_chain", action: "start")?.title,
                       "Didn't start a rule chain")
        XCTAssertEqual(entry(.completed(RuleChainTool.startedMarker + "Example'."), tool: "rule_chain", action: "start")?.title,
                       "Started a rule chain")
        XCTAssertEqual(entry(done, report: .unlisted), nil)
    }
}
