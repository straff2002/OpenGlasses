import XCTest
@testable import OpenGlasses

/// Plan GB P3: a correction changes the reading it names, or nothing. Every value is invented.
@MainActor
final class ReadingCorrectionTests: XCTestCase {

    private var tempRoot: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingCorrectionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    // MARK: - Which reading (pure)

    private func reading(_ quantity: String, _ value: String = "1", _ unit: String? = nil, id: String? = nil,
                         scope: String = "now", supersedes: String? = nil, method: String? = nil) -> SpokenReading {
        SpokenReading(id: id ?? "\(quantity) \(value)", quantity: quantity, value: value, unit: unit, unitScope: scope,
                      supersedes: supersedes, method: method)
    }

    private func target(_ quantity: String?, unit: String? = nil, id: String? = nil,
                        in readings: [SpokenReading]) -> Result<String, ReadingCorrection.Refusal> {
        ReadingCorrection.target(id: id, quantity: quantity, unit: unit, in: readings, scope: "now").map(\.id)
    }

    func testAWrongNameMatchesNothing() {
        let rows: [(asked: String, held: String, unit: String?)] = [
            // The phone test: 120 for return air went on supply air.
            ("return air", "supply air", nil), ("return air", "supply air", "°F"),
            ("return air temperature", "supply air temperature", "°F"),
            ("suction pressure", "suction temperature", nil), ("suction temperature", "suction pressure", "psig"),
            ("suction temperature", "suction", "psig"), ("suction temperature", "suction", nil),
            ("supply air pressure", "supply air", nil), ("supply air", "supply air pressure", "inWC"),
            ("supply air temperature", "supply air", "CFM"),
            ("line voltage", "line current", nil), ("compressor amps", "compressor voltage", "V"),
            ("capacitor resistance", "capacitor", "µF"),
            ("supply air", "supply water", "°F"), ("supply temperature", "supply water temperature", "°F"),
            // Water and air can both be a supply.
            ("supply temperature", "supply air", "°F"), ("supply", "supply air", "°F"),
            ("temperature", "supply air", "°F"), ("voltage", "line voltage", "V"), ("air", "supply air", "°F"),
            ("supply air stage 2", "supply air stage 1", "°F"), ("phase b voltage", "phase a voltage", "V"),
            ("phase voltage", "phase a voltage", "V"), ("phase voltage", "a phase voltage", "V"),
            ("-24V rail", "+24V rail", "V"), ("return to supply", "supply to return", nil),
            ("switch pressure", "pressure switch", "inWC"), ("pressure in", "pressure", "psi"),
            ("the previous reading", "supply air", "°F"), ("3", "supply air", "°F"),
            ("température de reprise", "température de soufflage", "°C"), ("回风温度", "送风温度", "°C"),
            ("áp suất hụt", "áp suất hút", "psi"),
        ]
        for row in rows {
            XCTAssertEqual(target(row.asked, in: [reading(row.held, "1", row.unit)]), .failure(.notFound(row.asked)),
                           "\(row.asked) is not \(row.held)")
        }
    }

    func testTheSameMeasurementSaidAnotherWayMatches() {
        let rows: [(asked: String, held: String, unit: String?)] = [
            ("supply air", "supply air", nil), ("Supply Air", "supply air", "°F"), (" supply  air. ", "supply air", nil),
            ("supply-air", "supply air", nil), ("supply_air", "supply air", nil),
            ("supply air temperature", "supply air", nil), ("supply air temperature", "Supply air", "°F"),
            ("supply air temp", "supply air temperature", nil), ("supply air", "supply air temperature", "°F"),
            ("the supply air reading", "supply air", nil), ("temperature of the supply air", "supply air", "degrees"),
            ("temp at the coil", "coil temperature", nil),
            ("suction", "suction pressure", "psig"), ("suction pressure", "suction", "psig"),
            ("manifold", "manifold pressure", nil), ("manifold pressure", "manifold", "in. w.c."),
            ("line voltage", "line", "VAC"), ("line volts", "line voltage", nil), ("compressor amps", "compressor current", "A"),
            ("igniter resistance", "igniter", "Ω"), ("superheat temperature", "superheat", "°F"),
            ("Température de soufflage", "température de soufflage", "°C"), ("送风温度", "送风温度", "°C"),
            // Nothing else it could be, so the unit is what is corrected.
            ("line", "line", "A"),
        ]
        for row in rows {
            let held = reading(row.held, "1", row.unit)
            XCTAssertEqual(target(row.asked, in: [reading("return air", "2", "°F"), held, reading("flame sensor", "3", "µA")]),
                           .success(held.id), "\(row.asked) is \(row.held)")
        }
        XCTAssertEqual(target("line", unit: "V", in: [reading("line", "24", "A")]), .success("line 24"))
    }

    func testMoreThanOneMatchIsRefused() {
        let pressure = reading("suction pressure", "118", "psig")
        let temperature = reading("suction temperature", "45", "°F")
        XCTAssertEqual(target("suction", in: [pressure, temperature]),
                       .failure(.several("suction", ["suction temperature 45 °F", "suction pressure 118 psig"])))
        XCTAssertEqual(target("suction pressure", in: [pressure, temperature]), .success(pressure.id))
        // Two names for what could be one thing: nothing says which was meant.
        XCTAssertEqual(target("supply air temperature", in: [reading("supply air", "140", "°F"),
                                                             reading("supply air temp", "142", "°F")]),
                       .failure(.several("supply air temperature", ["supply air temp 142 °F", "supply air 140 °F"])))
        // One name, two things measured.
        let same = [reading("suction", "118", "psig"), reading("suction", "45", "°F")]
        XCTAssertEqual(target("suction", in: same), .failure(.several("suction", ["suction 45 °F", "suction 118 psig"])))
        XCTAssertEqual(target("suction", in: [reading("supply air", "120", "°F"), reading("supply air", "800", "CFM")]),
                       .failure(.notFound("suction")))
        XCTAssertEqual(target("supply air", in: [reading("supply air", "120", "°F"), reading("supply air", "800", "CFM")]),
                       .failure(.several("supply air", ["supply air 800 CFM", "supply air 120 °F"])))
    }

    func testTheUnitTellsTwoMatchesApart() {
        let same = [reading("suction", "118", "psig"), reading("suction", "45", "°F")]
        XCTAssertEqual(target("suction", unit: "psi", in: same), .success("suction 118"))
        XCTAssertEqual(target("suction", unit: "F", in: same), .success("suction 45"))
        XCTAssertEqual(target("suction", unit: "V", in: same),
                       .failure(.several("suction", ["suction 45 °F", "suction 118 psig"])))
        // The exact name is a pressure, and there is a temperature as well.
        let named = [reading("suction temperature", "45", "°F"), reading("suction", "118", "psig")]
        XCTAssertEqual(target("suction", unit: "°F", in: named), .success("suction temperature 45"))
        XCTAssertEqual(target("suction", unit: "psig", in: named), .success("suction 118"))
        XCTAssertEqual(target("suction", in: named), .success("suction 118"))
        // Nothing says what the exact name measured, so it could be either.
        XCTAssertEqual(target("suction", unit: "°F", in: [named[0], reading("suction", "50")]),
                       .failure(.several("suction", ["suction 50", "suction temperature 45 °F"])))
    }

    func testTheLatestOfOneMeasurementIsCorrectedAndACorrectedValueIsNotASecondMatch() {
        XCTAssertEqual(target("supply air", in: [reading("supply air", "140", "°F"), reading("return air", "70", "°F"),
                                                 reading("supply air", "142")]), .success("supply air 142"))
        // Amps put right to volts: only the volts stand.
        let corrected = [reading("line", "24", "A"), reading("line", "25", "V", supersedes: "line 24")]
        XCTAssertEqual(target("line", in: corrected), .success("line 25"))
        XCTAssertEqual(target(nil, in: corrected), .success("line 25"))
    }

    func testNoNameIsTheLatestOnThisUnit() {
        let readings = [reading("supply air", "140"), reading("return air", "70"),
                        reading("chain: Example", "steps", method: SpokenReading.ruleChainMethod),
                        reading("suction pressure", "118", scope: "before")]
        for name in [nil, "", "  ", "?", "reading", "the last reading", "Latest", "it", "that one"] as [String?] {
            XCTAssertEqual(target(name, in: readings), .success("return air 70"), name ?? "nil")
        }
        // A reading that was given a word like that as its name.
        XCTAssertEqual(target("reading", in: [reading("reading", "5"), reading("supply air", "140")]),
                       .success("reading 5"))
    }

    func testAnotherUnitsReadingIsNotChangedByNameOrByDefault() {
        let readings = [reading("supply air", "140", scope: "before"), reading("return air", "70", scope: "before")]
        XCTAssertEqual(target(nil, in: readings), .failure(.noneOnThisUnit(elsewhere: true)))
        XCTAssertEqual(target("supply air", in: readings), .failure(.notFound("supply air")))
        XCTAssertEqual(target(nil, in: []), .failure(.noneOnThisUnit(elsewhere: false)))
        // The same name on both: this unit's.
        XCTAssertEqual(target("supply air", in: [reading("supply air", "141"), readings[0]]), .success("supply air 141"))
        XCTAssertEqual(target("supply air", id: "supply air 140", in: readings), .success("supply air 140"))
    }

    func testAnIdPicksItsReadingUnlessTheNameIsForAnother() {
        let readings = [reading("supply air", "140", id: "r1", scope: "before"), reading("return air", "70", id: "r2"),
                        reading("chain: Example", "steps", id: "chain", method: SpokenReading.ruleChainMethod)]
        XCTAssertEqual(target(nil, id: "r1", in: readings), .success("r1"))
        XCTAssertEqual(target("the last reading", id: " r1 ", in: readings), .success("r1"))
        XCTAssertEqual(target("supply air temperature", id: "r1", in: readings), .success("r1"))
        XCTAssertEqual(target("return air", id: "r1", in: readings), .failure(.idIsForAnother("return air")))
        XCTAssertEqual(target(nil, id: "chain", in: readings), .failure(.unknownId))
        XCTAssertEqual(target("chain: Example", in: readings), .failure(.notFound("chain: Example")))
    }

    func testAnIdThatIsNotOnTheJobIsNeverAGuess() {
        let readings = [reading("supply air", "140", id: "r1"), reading("return air", "70", id: "r2")]
        XCTAssertEqual(target(nil, id: "140", in: readings), .failure(.unknownId))
        XCTAssertEqual(target("supply air", id: "latest", in: readings), .success("r1"))
        XCTAssertEqual(target("suction pressure", id: "latest", in: readings), .failure(.notFound("suction pressure")))
        XCTAssertEqual(target(nil, id: " ", in: readings), .success("r2"))
    }

    // MARK: - On the job, through the tool

    private func started() throws -> FieldSessionService {
        let service = FieldSessionService(sessionsRoot: tempRoot)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        return service
    }

    /// Runs the tool, as every model's call does, and gives back its reply and its Activity title.
    private func correct(_ service: FieldSessionService, _ arguments: [String: Any]) async throws
        -> (reply: String, title: ActivityToolReport?) {
        let slot = ActivityToolReporting.Slot()
        let reply = try await ActivityToolReporting.$slot.withValue(slot) {
            try await ReadingTool(sessionService: service)
                .execute(args: ["action": "correct_reading"].merging(arguments) { $1 })
        }
        return (reply, slot.report)
    }

    func testReturnAirDoesNotChangeSupplyAir() async throws {
        let service = try started()
        let supply = try XCTUnwrap(service.recordReading(quantity: "supply air", value: "140", unit: "°F"))
        let refused = try await correct(service, ["quantity": "return air", "value": "120"])
        XCTAssertEqual(refused.reply, "There is no reading for return air on this unit to correct, so nothing was "
                       + "changed. If it's a new reading, record it. If not, ask which reading to change.")
        XCTAssertEqual(refused.title, .titled("Didn't correct a reading"))
        XCTAssertEqual(service.activeSession?.spokenReadings, [supply])
        XCTAssertFalse(try XCTUnwrap(service.workRecord()).summary.contains("corrected to"))

        let done = try await correct(service, ["quantity": "supply air temperature", "value": "135"])
        XCTAssertEqual(done.reply, "Corrected supply air to 135 °F. The earlier value stays on the record as corrected; "
                       + "it is not a second reading.")
        XCTAssertEqual(done.title, .titled("Corrected a reading"))
        let correction = try XCTUnwrap(service.activeSession?.spokenReadings.last)
        XCTAssertEqual(correction.supersedes, supply.id)
        XCTAssertEqual(correction.quantity, "supply air", "the name it has on the record")
    }

    func testAPreviousUnitsReadingNeedsItsId() async throws {
        let service = try started()
        let first = try XCTUnwrap(service.recordReading(quantity: "supply air", value: "140", unit: "°F"))
        service.startNextUnit(nil)
        let latest = try await correct(service, ["value": "135"])
        XCTAssertEqual(latest.reply, "There is no reading on this unit to correct, so nothing was changed. The job's "
                       + "readings are on another unit. Only record this one if it was taken on this unit.")
        let named = try await correct(service, ["quantity": "supply air", "value": "135"])
        XCTAssertTrue(named.reply.hasPrefix("There is no reading for supply air on this unit"), named.reply)
        XCTAssertEqual(service.activeSession?.spokenReadings, [first])

        let byId = try await correct(service, ["reading_id": first.id, "value": "135"])
        XCTAssertTrue(byId.reply.hasPrefix("Corrected supply air to 135 °F."), byId.reply)
        let correction = try XCTUnwrap(service.activeSession?.spokenReadings.last)
        XCTAssertEqual(correction.supersedes, first.id)
        XCTAssertEqual(correction.unitScope, first.unitScope, "it stays on its own unit")
    }

    func testACorrectionKeepsWhatTheReadingHad() throws {
        let service = try started()
        let photographed = try XCTUnwrap(service.recordInstrumentReading(
            quantity: "suction pressure", value: "118", unit: "psig", method: SpokenReading.instrumentReadingMethod,
            photoId: "p.jpg", refrigerant: "R-410A", refrigerantSource: "nameplate", at: Date()))
        _ = service.recordReading(quantity: "supply air", value: "140", unit: "°F")
        let correction = try service.correctReading(quantity: "suction", value: "120", unit: nil).get()
        XCTAssertEqual(correction.supersedes, photographed.id)
        XCTAssertEqual(correction.unit, "psig")
        XCTAssertEqual(correction.refrigerant, "R-410A")
        XCTAssertEqual(correction.refrigerantSource, "nameplate")
        XCTAssertNil(correction.method, "a correction is the technician's word")
        XCTAssertNil(correction.photoId)
        XCTAssertEqual(service.correctReading(quantity: "suction", value: " ", unit: nil), .failure(.noValue))
        XCTAssertEqual(service.activeSession?.spokenReadings.count, 3)
    }

    func testANameGivenAsANumberIsStillAName() async throws {
        let service = try started()
        _ = service.recordReading(quantity: "supply air", value: "140", unit: "°F")
        for arguments in [["quantity": 3, "value": 120], ["reading_id": 140, "value": 120]] {
            let refused = try await correct(service, arguments)
            XCTAssertTrue(refused.reply.hasPrefix("There is no reading "), refused.reply)
        }
        XCTAssertEqual(service.activeSession?.spokenReadings.map(\.value), ["140"])
    }

    // MARK: - A refusal is not saved, wherever the reply is read

    func testEveryReaderTakesARefusalAsNotSaved() async throws {
        let service = try started()
        func check(_ arguments: [String: Any], line: UInt = #line) async throws {
            let before = service.activeSession?.spokenReadings
            let refused = try await correct(service, arguments)
            XCTAssertEqual(service.activeSession?.spokenReadings, before, refused.reply, line: line)
            XCTAssertEqual(refused.title, .titled("Didn't correct a reading"), refused.reply, line: line)
            let call = AppleRecordCall(name: "reading", arguments: ["action": "correct_reading"].merging(arguments) { $1 },
                                       result: refused.reply)
            XCTAssertEqual(call.effects, [.reading: .notSaved], refused.reply, line: line)
            XCTAssertTrue(LocalToolLoop.isRefusedReading(call.executed), refused.reply, line: line)
            for claim in ["I've logged 120.", "The reading has been recorded."] {
                XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: claim, executed: [call.executed]), refused.reply, line: line)
            }
            XCTAssertEqual(LocalToolLoop.spokenResult(of: call.executed), refused.reply, "said as it is", line: line)
        }
        try await check(["value": "120"])
        _ = service.recordReading(quantity: "supply air", value: "140", unit: "°F")
        service.startNextUnit(nil)
        try await check(["value": "120"])
        let pressure = try XCTUnwrap(service.recordReading(quantity: "suction pressure", value: "118", unit: "psig"))
        _ = service.recordReading(quantity: "suction temperature", value: "45", unit: "°F")
        try await check(["quantity": "return air", "value": "120"])
        try await check(["quantity": "suction", "value": "120"])
        try await check(["reading_id": "latest", "value": "120"])
        try await check(["quantity": "return air", "reading_id": pressure.id, "value": "120"])
        try await check(["quantity": "suction pressure", "value": ""])
        // However long or broken up the name is.
        try await check(["quantity": String(repeating: "return air\n", count: 40), "value": "120"])

        let saved = try await correct(service, ["quantity": "suction pressure", "value": "120"])
        let call = AppleRecordCall(name: "reading", arguments: ["action": "correct_reading", "value": "120"],
                                   result: saved.reply)
        XCTAssertEqual(call.effects, [.reading: .saved])
        XCTAssertFalse(LocalToolLoop.isRefusedReading(call.executed))
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: "I've logged 120.", executed: [call.executed]))
    }

    func testARefusedRecordingIsNotTitledOrCountedAsSaved() async throws {
        let service = try started()
        let slot = ActivityToolReporting.Slot()
        let arguments = ["action": "record_reading", "value": "140"]
        let reply = try await ActivityToolReporting.$slot.withValue(slot) {
            try await ReadingTool(sessionService: service).execute(args: arguments)
        }
        XCTAssertEqual(slot.report, .titled("Didn't record a reading"))
        let refused = LocalToolLoop.Executed(call: .init(id: "call_1", name: "reading", arguments: arguments),
                                             result: .init(text: reply))
        XCTAssertNotNil(LocalToolLoop.unbackedClaim(in: "I've logged 140.", executed: [refused]), reply)
        XCTAssertEqual(ReadingTool.trailReport(action: "record_reading", reply: "Recorded supply air 140 °F, as the "
                                               + "technician reported it."), .titled("Recorded a reading"))
    }
}
