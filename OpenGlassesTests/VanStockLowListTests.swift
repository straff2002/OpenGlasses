import XCTest
@testable import OpenGlasses

/// Sending or ordering what is low: `send_to_base` with `send_list` `low` stages exactly the lines
/// the `low` action gives, and works out twice each line's minimum only when asked. Invented stock.
@MainActor
final class VanStockLowListTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var directory: URL!
    /// 2026-09-21 14:13 UTC.
    private var clock = Date(timeIntervalSince1970: 1_790_000_000)
    private var store: VanStockStore!
    private var unrecorded: [TaskPart] = []
    private var clinical = false
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("van-stock-low-list-tests-\(UUID().uuidString)", isDirectory: true)
        store = VanStockStore(directory: directory, now: clock)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
    }

    override func tearDown() {
        handover.discard()
        try? FileManager.default.removeItem(at: directory)
        for key in ["fieldAssistEnabled", "hipaaMode", "organizationForbidsVanStock"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private lazy var service = VanStockService(
        store: store,
        partsIndex: { VaultPartsIndex(files: []) },
        activeJob: { nil },
        now: { [unowned self] in self.clock },
        calendar: calendar,
        jobUses: .init(record: { _ in }, remove: { _ in }, notFromVan: { _ in false },
                       unrecorded: { [unowned self] in self.unrecorded }),
        clinical: { [unowned self] in self.clinical })
    private lazy var handover = VanStockHandoverService(service: service)
    private lazy var tool = VanStockTool(service: service, handover: handover)

    private func run(_ args: [String: Any]) async throws -> String { try await tool.execute(args: args) }

    private func send(_ more: [String: Any] = [:]) async throws -> String {
        try await run(["action": "send_to_base"].merging(more) { $1 })
    }

    /// Some lines have a standard load, so the top-up list and the low list are different lists.
    /// Low: the clips, the tape (at its minimum, above its standard load), the seal (run out, no
    /// minimum), the glue (run out, neither figure) and the hose. To top up: the bulb (below its
    /// standard load, above its minimum), the seal and the oil.
    private var mixed: VanStockLog {
        var log = VanStockLog()
        func add(_ id: String, _ description: String, number: String? = nil, unit: VanStockUnit = .each,
                 minimum: StockQuantity? = nil, standard: StockQuantity? = nil, onHand: StockQuantity) {
            log.addItem(id: id, number: number, description: description, unit: unit, minimum: minimum,
                        standard: standard, standardSetBy: standard == nil ? nil : .base, batch: "b0")
            log.record(.counted, itemID: id, quantity: onHand, at: clock, batch: "b0", source: .handover)
        }
        add("bulb", "Indicator bulb", number: "IB-20", minimum: .whole(4), standard: .whole(10), onHand: .whole(6))
        add("clip", "Cable clip", number: "CC-7", minimum: .whole(5), onHand: .whole(2))
        add("tape", "Marker tape", minimum: .whole(3), standard: .whole(2), onHand: .whole(3))
        add("seal", "Door seal", standard: .whole(4), onHand: .zero)
        add("glue", "Panel glue", onHand: .zero)
        add("hose", "Drain hose", unit: .m, minimum: StockQuantity(scaled: 12_250), onHand: StockQuantity(scaled: 1_500))
        add("oil", "Pump oil", unit: .l, minimum: StockQuantity(scaled: 500), standard: .whole(5), onHand: .whole(3))
        return log
    }

    private let low = ["clip", "tape", "seal", "glue", "hose"]
    private let toTopUp = ["bulb", "seal", "oil"]

    private func keep(_ log: VanStockLog, van: VanIdentity? = VanIdentity(id: "v4", name: "Truck 4")) {
        store.replace(with: log, van: van)
    }

    /// The lines of a low message, by id, in order.
    private func lines(of message: String, in log: VanStockLog) -> [String] {
        message.components(separatedBy: "\n").filter { $0.hasPrefix("  ") }.compactMap { line in
            log.items.first { line.contains("\($0.name) — ") }?.id
        }
    }

    private func lowMessage(_ log: VanStockLog, _ amount: VanStockHandover.OrderAmount = .unstated) throws -> String {
        try XCTUnwrap(VanStockHandover.lowMessage(log, amount: amount, van: nil, now: clock, calendar: calendar))
    }

    // MARK: The same lines as 'low'

    func testALowRequestStagesWhatLowGivesAndNotTheTopUpList() async throws {
        keep(mixed)
        XCTAssertEqual(store.log.lowItems.map(\.id), low)
        XCTAssertEqual(VanStockHandover.topUp(store.log).map(\.item.id), toTopUp)

        let spoken = try await run(["action": "low"])
        let answer = try await send(["send_list": "low"])
        let staged = try XCTUnwrap(handover.staged)
        XCTAssertEqual(staged.message, """
        Truck 4 stock, low list, 2026-09-21 14:13.
        Low stock: run out, or at or below minimum (5):
          Cable clip (CC-7) — 2 on board, minimum 5
          Marker tape — 3 on board, minimum 3
          Door seal — 0 on board
          Panel glue — 0 on board
          Drain hose — 1.5 metres on board, minimum 12.25 metres
        That is the whole low list. The attached spreadsheet is the full stock list, and its To top up column is a different list.
        """)
        XCTAssertEqual(lines(of: staged.message, in: store.log), low)
        let inTheAnswer = low.compactMap { id in store.log.item(id: id).flatMap { spoken.range(of: $0.name)?.lowerBound } }
        XCTAssertEqual(inTheAnswer.count, low.count, spoken)
        XCTAssertEqual(inTheAnswer, inTheAnswer.sorted(), "the same order as 'low': \(spoken)")
        XCTAssertTrue(spoken.hasPrefix("5 lines are low: "), spoken)

        XCTAssertTrue(answer.hasPrefix("The low list is staged on the phone for the technician to look at and send, "
                                       + "in place of anything staged before. Nothing has been sent or ordered."), answer)
        XCTAssertTrue(answer.hasSuffix("What it says: " + staged.message), "the reply gives exactly what was staged")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.fileURL.path))
    }

    func testTheLowListIsTheSameWhateverStandardLoadsAreSet() throws {
        let plain = mixed
        var all = plain
        for item in plain.items {
            all.edit(itemID: item.id, .standard(.whole(50), setBy: .van), at: clock, batch: "b1", source: .typed)
        }
        var none = plain
        for item in plain.items {
            none.edit(itemID: item.id, .standard(nil, setBy: .van), at: clock, batch: "b1", source: .typed)
        }
        XCTAssertEqual(VanStockHandover.topUp(all).count, 7)
        for amount in VanStockHandover.OrderAmount.allCases {
            let message = try lowMessage(plain, amount)
            XCTAssertEqual(lines(of: message, in: plain), low)
            XCTAssertEqual(try lowMessage(all, amount), message)
            XCTAssertEqual(try lowMessage(none, amount), message)
        }
    }

    func testTheRestOfTheHandoverIsNotInTheLowList() async throws {
        var log = mixed
        // The oil and the bulb are not low: an order for one, and one that came back, are not lines to order.
        log.record(.ordered, itemID: "oil", quantity: .whole(2), at: clock, batch: "b1", source: .spoken)
        log.record(.removed, itemID: "bulb", quantity: .whole(1), at: clock, batch: "b2", source: .spoken, reason: .returned)
        keep(log)
        _ = try await send(["send_list": "low", "order_amount": "twice_minimum"])
        let message = try XCTUnwrap(handover.staged?.message)
        for absent in ["Pump oil", "Indicator bulb", "To top up (", "Asked for", "Needs counting:", "Returned"] {
            XCTAssertFalse(message.contains(absent), "\(absent) in \(message)")
        }
        _ = try await send(["answered": true])
        let usual = try XCTUnwrap(handover.staged?.message)
        for present in ["To top up (3):", "Asked for, not yet loaded:\n  2 litres of Pump oil",
                        "Returned this shift:\n  1 × Indicator bulb (IB-20)"] {
            XCTAssertTrue(usual.contains(present), "\(present) not in \(usual)")
        }
    }

    // MARK: Without the new arguments

    func testWithoutAListItIsTheHandoverAsItWas() async throws {
        keep(mixed)
        let expected = """
        Truck 4 stock, 2026-09-21 14:13.
        To top up (3):
          4 × Indicator bulb (IB-20) — 6 on board
          4 × Door seal — 0 on board
          2 litres of Pump oil — 3 litres on board
        The full list is in the attached spreadsheet.
        """
        for args in [[:], ["send_list": NSNull(), "order_amount": NSNull()], ["send_list": " ", "order_amount": ""],
                     ["send_list": "top_up"], ["send_list": "TOP_UP", "order_amount": "none"]] as [[String: Any]] {
            let answer = try await send(args)
            XCTAssertEqual(answer, "Staged on the phone for the technician to look at and send. Nothing has been sent. "
                           + "What it says: " + expected, "\(args)")
            XCTAssertEqual(handover.staged?.message, expected, "\(args)")
        }
        handover.discard()
        XCTAssertTrue(handover.stage(), "the Stock screen's own button")
        XCTAssertEqual(handover.staged?.message, expected)
    }

    func testTheNewArgumentsDoNothingToTheOtherActions() async throws {
        keep(mixed)
        let extra: [String: Any] = ["send_list": "low", "order_amount": "twice_minimum"]
        for action in ["low", "top_up"] {
            let plain = try await run(["action": action])
            let with = try await run(["action": action].merging(extra) { $1 })
            XCTAssertEqual(with, plain)
        }
        _ = try await run(["action": "load", "to_standard": true].merging(extra) { $1 })
        XCTAssertEqual(store.log.level(of: "bulb").onHand, .whole(10), "filled to its standard load")
        XCTAssertEqual(store.log.level(of: "clip").onHand, .whole(2), "no standard load, so nothing loaded")
        XCTAssertNil(handover.staged)
    }

    // MARK: Twice the minimum

    func testTwiceTheMinimumIsTheAmountToOrderOfEachLowLine() async throws {
        keep(mixed)
        let answer = try await send(["send_list": "low", "order_amount": "twice_minimum"])
        let staged = try XCTUnwrap(handover.staged)
        XCTAssertEqual(staged.message, """
        Truck 4 stock, low list, 2026-09-21 14:13.
        Low stock to order, at twice each line's minimum (5):
          10 × Cable clip (CC-7) — 2 on board, minimum 5
          6 × Marker tape — 3 on board, minimum 3
          Door seal — 0 on board, no minimum set, so no amount was worked out
          Panel glue — 0 on board, no minimum set, so no amount was worked out
          24.5 metres of Drain hose — 1.5 metres on board, minimum 12.25 metres
        That is the whole low list. The attached spreadsheet is the full stock list, and its To top up column is a different list.
        """)
        XCTAssertTrue(answer.hasSuffix("What it says: " + staged.message))
        XCTAssertEqual(lines(of: staged.message, in: store.log), low, "nothing added or dropped by asking for amounts")
    }

    func testAnAmountIsExactAndNeverInvented() {
        func twice(_ minimum: StockQuantity?, _ unit: VanStockUnit = .each) -> VanStockHandover.TwiceMinimum {
            .init(VanStockItem(id: "x", description: "Spacer", unit: unit, minimum: minimum, createdBatch: "b"))
        }
        XCTAssertEqual(twice(.whole(7)), .order(.whole(14)))
        XCTAssertEqual(twice(StockQuantity(scaled: 333), .l), .order(StockQuantity(scaled: 666)))
        XCTAssertEqual(twice(StockQuantity(scaled: 1), .m), .order(StockQuantity(scaled: 2)))
        XCTAssertEqual(twice(nil), .noMinimum)
        XCTAssertEqual(twice(.zero), .minimumIsZero)
        XCTAssertEqual(twice(.whole(500_000)), .order(.whole(1_000_000)), "exactly the limit is an amount")
        XCTAssertEqual(twice(StockQuantity(scaled: 500_000_001), .m), .tooLarge)
        XCTAssertEqual(twice(.whole(1_000_000)), .tooLarge)
    }

    func testALineWithNoAmountStaysAndSaysWhy() throws {
        var log = VanStockLog()
        log.addItem(id: "zero", description: "Spacer", minimum: .zero, batch: "b0")
        log.addItem(id: "oil", description: "Pump oil", unit: .l, minimum: StockQuantity(scaled: 250), batch: "b0")
        log.addItem(id: "grit", description: "Filter grit", unit: .kg, minimum: .whole(600_000), batch: "b0")
        for id in ["zero", "oil", "grit"] {
            log.record(.counted, itemID: id, quantity: .zero, at: clock, batch: "b0", source: .typed)
        }
        let message = try lowMessage(log, .twiceMinimum)
        XCTAssertEqual(message.components(separatedBy: "\n").filter { $0.hasPrefix("  ") }, [
            "  Spacer — 0 on board, minimum 0, no amount was worked out from a minimum of 0",
            "  0.5 litres of Pump oil — 0 litres on board, minimum 0.25 litres",
            "  Filter grit — 0 kilograms on board, minimum 600000 kilograms, "
                + "no amount was worked out: twice the minimum is more than a million",
        ])
    }

    func testWhatIsAlreadyAskedForIsShownAndTheAmountIsNotReduced() throws {
        var log = mixed
        log.record(.ordered, itemID: "clip", quantity: .whole(4), at: clock, batch: "b1", source: .spoken)
        log.record(.ordered, itemID: "hose", quantity: .whole(30), at: clock, batch: "b1", source: .spoken)
        let amounts = try lowMessage(log, .twiceMinimum)
        XCTAssertTrue(amounts.contains("\n  10 × Cable clip (CC-7) — 2 on board, minimum 5, 4 already asked for and not yet loaded\n"), amounts)
        XCTAssertTrue(amounts.contains("\n  24.5 metres of Drain hose — 1.5 metres on board, minimum 12.25 metres, "
                                       + "30 metres already asked for and not yet loaded\n"), amounts)
        let plain = try lowMessage(log)
        XCTAssertTrue(plain.contains("\n  Cable clip (CC-7) — 2 on board, minimum 5, 4 already asked for and not yet loaded\n"), plain)
    }

    func testAnUncountedLineSaysItNeedsCounting() throws {
        var log = VanStockLog()
        log.addItem(id: "fan", description: "Cabinet fan", minimum: .whole(2), batch: "b0")
        log.addItem(id: "belt", description: "Drive belt", minimum: .whole(3), batch: "b0")
        log.record(.used, itemID: "fan", quantity: .whole(1), at: clock, batch: "b1", source: .spoken)
        XCTAssertEqual(log.level(of: "fan").unreliable, true)
        XCTAssertEqual(log.lowItems.map(\.id), ["fan", "belt"])
        XCTAssertEqual(try lowMessage(log, .twiceMinimum).components(separatedBy: "\n").filter { $0.hasPrefix("  ") }, [
            "  4 × Cabinet fan — 0 on board, needs counting, minimum 2",
            "  6 × Drive belt — needs counting, minimum 3",
        ])
    }

    func testTwiceTheMinimumIsRefusedWithAnyOtherList() async throws {
        keep(mixed)
        for args in [["order_amount": "twice_minimum"], ["order_amount": "twice_minimum", "send_list": "top_up"],
                     ["order_amount": "twice_minimum", "answered": true]] as [[String: Any]] {
            let answer = try await send(args)
            XCTAssertTrue(answer.hasPrefix("Nothing was staged: 'order_amount' 'twice_minimum' is only for 'send_list' 'low'."), answer)
            XCTAssertNil(handover.staged, "\(args)")
        }
    }

    // MARK: Nothing is staged

    func testAnUnknownListOrAmountStagesNothingAndSaysWhatIsAllowed() async throws {
        keep(mixed)
        for list in ["everything", "lowest", 2, true] as [Any] {
            let answer = try await send(["send_list": list, "answered": true])
            XCTAssertEqual(answer, "Nothing was staged: 'send_list' is 'top_up' or 'low'.", "\(list)")
        }
        for amount in ["2", "three_times_minimum", 2, 3.5, true] as [Any] {
            let answer = try await send(["send_list": "low", "order_amount": amount, "answered": true])
            XCTAssertEqual(answer, "Nothing was staged: 'order_amount' is 'none' or 'twice_minimum'; "
                           + "no other amount can be worked out.", "\(amount)")
        }
        XCTAssertNil(handover.staged)
    }

    func testWithNothingLowNothingIsStagedAndWhatWasStagedStays() async throws {
        var log = VanStockLog()
        log.addItem(id: "bulb", description: "Indicator bulb", minimum: .whole(4), standard: .whole(10),
                    standardSetBy: .base, batch: "b0")
        log.record(.counted, itemID: "bulb", quantity: .whole(6), at: clock, batch: "b0", source: .handover)
        keep(log)
        XCTAssertEqual(VanStockHandover.topUp(log).count, 1, "there is something to top up, and nothing low")
        let nothing = "Nothing on the van is at or below its minimum. Nothing was staged."
        let first = try await send(["send_list": "low"])
        XCTAssertEqual(first, nothing)
        XCTAssertNil(handover.staged)

        _ = try await send()
        let before = try XCTUnwrap(handover.staged)
        for args in [["send_list": "low"], ["send_list": "low", "order_amount": "twice_minimum"]] as [[String: Any]] {
            let answer = try await send(args)
            XCTAssertEqual(answer, nothing + " What was staged earlier is still on the phone, unchanged. It is not this request.")
        }
        XCTAssertFalse(handover.stageLow(.unstated))
        let refused = try await send(["send_list": "everything"])
        XCTAssertTrue(refused.hasSuffix("It is not this request."), refused)
        XCTAssertEqual(handover.staged, before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: before.fileURL.path))
    }

    func testAnEmptyListSaysSoAndStagesNothing() async throws {
        unrecorded = [TaskPart(number: "PS-9", partDescription: "Pressure switch", verified: true)]
        let answer = try await send(["send_list": "low"])
        XCTAssertTrue(answer.hasPrefix("The van list is empty"), answer)
        XCTAssertTrue(answer.hasSuffix("Nothing was staged."), answer)
        XCTAssertNil(handover.staged)
    }

    func testARefusedPhoneStagesNoLowList() async throws {
        keep(mixed)
        let args: [String: Any] = ["send_list": "low", "order_amount": "twice_minimum", "answered": true]
        UserDefaults.standard.set(true, forKey: "hipaaMode")
        let medical = try await send(args)
        XCTAssertTrue(medical.hasPrefix("The stock is not sent to base while Medical Compliance mode is on."), medical)
        UserDefaults.standard.removeObject(forKey: "hipaaMode")
        UserDefaults.standard.set(true, forKey: "organizationForbidsVanStock")
        let forbidden = try await send(args)
        XCTAssertTrue(forbidden.hasPrefix("Your organisation has switched van stock off"), forbidden)
        UserDefaults.standard.removeObject(forKey: "organizationForbidsVanStock")
        XCTAssertNil(handover.staged)

        // An unreadable list is refused before anything is asked.
        unrecorded = [TaskPart(number: "PS-9", partDescription: "Pressure switch", verified: true)]
        try Data("not json".utf8).write(to: directory.appendingPathComponent("van-stock.json"))
        store = VanStockStore(directory: directory, now: clock)
        service = VanStockService(store: store, partsIndex: { VaultPartsIndex(files: []) }, activeJob: { nil },
                                  jobUses: .init(record: { _ in }, remove: { _ in }, notFromVan: { _ in false },
                                                 unrecorded: { [unowned self] in self.unrecorded }))
        let broken = VanStockHandoverService(service: service)
        let answer = try await VanStockTool(service: service, handover: broken)
            .execute(args: ["action": "send_to_base", "send_list": "low"])
        XCTAssertEqual(answer, "There is no readable van list to send.")
        XCTAssertNil(broken.staged)
    }

    // MARK: What is asked first

    func testOnlyTheJobsPartsAreAskedAboutAndTheSecondCallIsToldWhatToRepeat() async throws {
        keep(mixed)
        clock.addTimeInterval(300)
        // Loaded this shift and beyond any standard load: an extra, which is the end of a shift's question.
        _ = service.load([.init(description: "cable clip", quantity: .whole(1))])
        let usual = try await send()
        XCTAssertTrue(usual.contains("Ask for each: returning it, or keeping it on the truck?"), usual)
        XCTAssertTrue(usual.hasSuffix("Then call send_to_base again with 'answered' true."), usual)
        XCTAssertNil(handover.staged)
        _ = try await send(["send_list": "low"])
        XCTAssertNotNil(handover.staged, "a low list has nothing to ask about extras")
        handover.discard()

        unrecorded = [TaskPart(number: "PS-9", partDescription: "Pressure switch", verified: true)]
        for (args, amount) in [(["send_list": "low"], "none"),
                               (["send_list": "low", "order_amount": "twice_minimum"], "twice_minimum")] as [([String: Any], String)] {
            let asked = try await send(args)
            XCTAssertTrue(asked.contains("Pressure switch (PS-9)"), asked)
            XCTAssertFalse(asked.contains("returning it"), asked)
            XCTAssertTrue(asked.hasSuffix("The low list is not staged yet. Once that is answered, call send_to_base again "
                                          + "with all of 'send_list' 'low', 'order_amount' '\(amount)' and 'answered' true."), asked)
            XCTAssertNil(handover.staged)
            _ = try await send(["send_list": "low", "order_amount": amount, "answered": true])
            let message = try XCTUnwrap(handover.staged?.message)
            XCTAssertEqual(message.contains("10 × Cable clip"), amount == "twice_minimum", message)
            XCTAssertEqual(lines(of: message, in: store.log), low)
            handover.discard()
        }
    }

    // MARK: Staged, and only staged

    func testStagingTheLowListWritesNothing() async throws {
        keep(mixed)
        let before = store.log
        _ = try await send(["send_list": "low"])
        _ = try await send(["send_list": "low", "order_amount": "twice_minimum"])
        XCTAssertEqual(store.log, before, "no movement, no order and no change to a line")
        XCTAssertEqual(VanStockStore(directory: directory, now: clock).log, before)
    }

    func testEachRequestReplacesTheSheetBeforeIt() async throws {
        keep(mixed)
        _ = try await send()
        let usual = try XCTUnwrap(handover.staged)
        _ = try await send(["send_list": "low"])
        let plain = try XCTUnwrap(handover.staged)
        _ = try await send(["send_list": "low", "order_amount": "twice_minimum"])
        let twice = try XCTUnwrap(handover.staged)
        XCTAssertEqual(Set([usual.id, plain.id, twice.id]).count, 3, "each is a sheet of its own")
        XCTAssertEqual(Set([usual.message, plain.message, twice.message]).count, 3)
        for old in [usual, plain] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.fileURL.path), "an earlier workbook goes")
        }
        let read = try XLSXReader.read(Data(contentsOf: twice.fileURL)).get()
        XCTAssertEqual(try VanStockHandover.takeover(from: read, at: clock, batch: "t").get().log.items.count, 7,
                       "the workbook is still the full list")
    }

    // MARK: Every place, a clinic and a stock system

    func testTheLowListIsInThePlacesWords() async throws {
        for kind in StockPlace.Kind.allCases {
            for (log, amount) in [(mixed, VanStockHandover.OrderAmount.unstated), (mixed, .twiceMinimum)] {
                var log = log
                log.record(.ordered, itemID: "clip", quantity: .whole(1), at: clock, batch: "b1", source: .spoken)
                let message = try XCTUnwrap(VanStockHandover.lowMessage(log, amount: amount, van: nil, now: clock,
                                                                        calendar: calendar, kind: kind))
                XCTAssertTrue(message.hasPrefix(StockPlaceWording(kind).title + ", low list, "), message)
                XCTAssertEqual(StockPlaceWordCheck.violations(message, kind: kind), [], "\(kind): \(message)")
            }
        }
        keep(mixed, van: VanIdentity(id: "s1", name: "Corner shop", place: .store))
        unrecorded = [TaskPart(number: "PS-9", partDescription: "Pressure switch", verified: true)]
        for args in [["send_list": "low"], ["send_list": "low", "answered": true], ["send_list": "other"],
                     ["order_amount": "other"], ["order_amount": "twice_minimum"]] as [[String: Any]] {
            let answer = try await send(args)
            XCTAssertEqual(StockPlaceWordCheck.violations(answer, kind: .store), [], answer)
        }
    }

    func testEveryPlaceThatIsNotAClinicIsOfferedBothChoices() throws {
        for kind in StockPlace.Kind.allCases {
            let properties = try XCTUnwrap(VanStockTool.parametersSchema(for: kind)["properties"] as? [String: [String: Any]])
            XCTAssertEqual(properties["send_list"]?["enum"] as? [String], ["top_up", "low"])
            XCTAssertEqual(properties["order_amount"]?["enum"] as? [String], ["none", "twice_minimum"],
                           "a closed choice, with a way to say none of it")
            for name in ["send_list", "order_amount"] {
                let description = try XCTUnwrap(properties[name]?["description"] as? String)
                XCTAssertEqual(StockPlaceWordCheck.violations(description, kind: kind), [], description)
                XCTAssertEqual(OnDeviceToolSchema.condense(description, limit: OnDeviceToolSchema.Limits.standard.propertyDescription),
                               description, "an on-device model reads it whole")
            }
            XCTAssertTrue(VanStockTool.description(for: kind).contains(
                "To send or order what is low, call 'send_to_base' with 'send_list' 'low'"), "\(kind)")
        }
    }

    func testAClinicIsNotOfferedThemAndIsRefusedThem() async throws {
        for kind in StockPlace.Kind.allCases {
            let schema = VanStockTool.parametersSchema(for: kind, system: nil, clinical: true)
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            let description = VanStockTool.description(for: kind, system: nil, clinical: true)
            for name in ["send_list", "order_amount"] {
                XCTAssertNil(properties[name])
                XCTAssertFalse(description.contains(name))
            }
            XCTAssertFalse(description.contains("send_to_base"), "a clinic's description does not offer sending")
        }
        clinical = true
        keep(mixed, van: VanIdentity(id: "c1", name: "Example clinic"))
        for args in [["send_list": "low"], ["send_list": "low", "order_amount": "twice_minimum"],
                     ["order_amount": "twice_minimum"], ["send_list": "top_up"]] as [[String: Any]] {
            let answer = try await send(args)
            XCTAssertTrue(answer.hasPrefix("Nothing was staged: a clinic's list takes no 'send_list' or 'order_amount'."), answer)
            XCTAssertNil(handover.staged)
        }
        _ = try await send()
        XCTAssertEqual(handover.staged?.message, service.handoverMessage(), "what a clinic could already do is as it was")
    }

    func testAStockSystemsSchemaAndDescriptionDoNotOfferThem() throws {
        for kind in StockPlace.Kind.allCases {
            let schema = VanStockTool.parametersSchema(for: kind, system: "Example system", clinical: false)
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            let description = VanStockTool.description(for: kind, system: "Example system", clinical: false)
            for name in ["send_list", "order_amount"] {
                XCTAssertNil(properties[name])
                XCTAssertFalse(description.contains(name))
            }
        }
    }
}
