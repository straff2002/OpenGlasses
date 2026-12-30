import XCTest
@testable import OpenGlasses

/// Plan PD P2: sizes kept on a job, and used by name. Every value is invented.
@MainActor
final class JobDimensionsTests: XCTestCase {

    private func size(_ subject: String, _ side: DimensionSide, _ value: String, _ unit: String? = "mm",
                      quantity: String? = nil, id: String? = nil, scope: String = "now", at: TimeInterval = 0,
                      supersedes: String? = nil) throws -> SpokenReading {
        let read = try JobDimensions.read(value: value, unit: unit, assuming: nil).get()
        return SpokenReading(id: id ?? "\(subject) \(side) \(value)", quantity: quantity ?? "\(subject) \(side.rawValue)",
                             value: value, unit: unit, unitScope: scope, at: Date(timeIntervalSince1970: at),
                             supersedes: supersedes, subject: subject, side: side, nanometres: read.length.nanometres)
    }

    private func alcove() throws -> [SpokenReading] {
        [try size("alcove", .width, "900"), try size("alcove", .depth, "620")]
    }

    // MARK: - What a call names

    func testWhatACallNames() {
        func naming(_ quantity: String?, _ subject: String?, _ side: String?, length: Bool = true) -> JobDimensions.Naming {
            JobDimensions.naming(quantity: quantity, subject: subject, side: side, isLength: length)
        }
        XCTAssertEqual(naming(nil, "the alcove", "width"),
                       .dimension(subject: "alcove", side: .width, quantity: "alcove width"))
        XCTAssertEqual(naming("alcove", nil, "wide"), .dimension(subject: "alcove", side: .width, quantity: "alcove width"))
        XCTAssertEqual(naming("width of the alcove", nil, "width"),
                       .dimension(subject: "alcove", side: .width, quantity: "width of the alcove"))
        XCTAssertEqual(naming("alcove top", "alcove", "width"),
                       .dimension(subject: "alcove", side: .width, quantity: "alcove top width"))
        XCTAssertEqual(naming("alcove width", nil, nil), .dimension(subject: "alcove", side: .width, quantity: "alcove width"),
                       "a model can leave both fields out")
        XCTAssertEqual(naming("alcove width", nil, nil, length: false), .ordinary)
        XCTAssertEqual(naming("supply air", nil, nil, length: false), .ordinary)
        XCTAssertEqual(naming("supply air", "furnace", nil, length: false), .ordinary, "a subject alone is not a size")
        XCTAssertEqual(naming("manifold pressure", nil, nil), .ordinary, "a unit of length alone is not a size")
        XCTAssertEqual(naming("width", nil, nil), .ordinary)
        XCTAssertEqual(naming(nil, "alcove", nil), .missingSide(subject: "alcove"))
        XCTAssertEqual(naming(nil, "alcove", "top"), .missingSide(subject: "alcove"))
        XCTAssertEqual(naming("width", nil, "width"), .missingSubject(.width))
    }

    func testReadingASize() throws {
        func read(_ value: String, _ unit: String?, _ assumed: Length.Unit? = nil) -> String {
            switch JobDimensions.read(value: value, unit: unit, assuming: assumed) {
            case .success(let read): return "\(read.length.text) | \(read.value) | \(read.unit ?? "-")"
            case .failure(let why): return "\(why)"
            }
        }
        XCTAssertEqual(read("900", "millimetres"), "900 mm | 900 | millimetres")
        XCTAssertEqual(read("900 mm", "mm"), "900 mm | 900 mm | mm")
        XCTAssertEqual(read("6 ft 4 in", "ft"), "6 feet 4 inches | 6 ft 4 in | -")
        XCTAssertEqual(read("36 1/4", "in"), "36 1/4 inches | 36 1/4 | in")
        XCTAssertEqual(read("900", nil), "noUnit")
        XCTAssertEqual(read("620", nil, .millimeters), "620 mm | 620 | mm")
        XCTAssertEqual(read("600", nil, .meters), "noUnit", "600 after 4.2 m is not 600 meters")
        XCTAssertEqual(read("0", nil, .millimeters), "noUnit")
        XCTAssertEqual(read("5", "volts"), "unknownUnit(\"volts\")")
    }

    func testTheJobsUnitIsTheLastSaid() throws {
        XCTAssertNil(JobDimensions(readings: []).assumedUnit)
        XCTAssertEqual(JobDimensions(readings: try alcove()).assumedUnit, .millimeters)
        let feet = try alcove() + [size("room", .length, "12", "ft")]
        XCTAssertNil(JobDimensions(readings: feet).assumedUnit, "a bare number after feet can be inches")
    }

    // MARK: - Stored

    func testAnOrdinaryReadingStoresWhatItAlwaysDid() throws {
        let plain = SpokenReading(id: "r", quantity: "supply air", value: "140", unit: "°F", at: Date(timeIntervalSince1970: 0))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any]).keys
        XCTAssertTrue(Set(keys).isDisjoint(with: ["subject", "side", "nanometres"]))
        XCTAssertFalse(plain.isDimension)
        let held = try size("alcove", .width, "36.25", "in")
        let back = try JSONDecoder().decode(SpokenReading.self, from: JSONEncoder().encode(held))
        XCTAssertEqual(back, held)
        XCTAssertEqual(back.dimensionLength?.text, "36 1/4 inches")
        XCTAssertEqual(back.movedToScope("other").nanometres, held.nanometres)
    }

    // MARK: - By name

    func testNamesAreMatchedAndNeverPicked() throws {
        let job = JobDimensions(readings: try alcove() + [size("left cupboard", .width, "600"),
                                                          size("right cupboard", .width, "800")])
        XCTAssertEqual(try job.sizes(of: "The Alcove", as: .space).get().sizes[.width]?.text, "900 mm")
        XCTAssertEqual(job.sizes(of: "cupboard", as: .item),
                       .failure(.ask("Which cupboard do you mean: the left cupboard or right cupboard?")))
        XCTAssertEqual(try job.sizes(of: "left cupboard", as: .item).get().notes, [])
        XCTAssertEqual(job.sizes(of: "fridge", as: .item),
                       .failure(.notFound("I don't have sizes for the fridge on this job. "
                                          + "It has sizes for the alcove, left cupboard and right cupboard.")))
        let one = JobDimensions(readings: [try size("left cupboard", .width, "600")])
        XCTAssertEqual(try one.sizes(of: "cupboard", as: .item).get().notes, ["That's the left cupboard."])
    }

    func testSeveralOfOneSide() throws {
        let top = try size("alcove", .width, "902", quantity: "alcove top width")
        let bottom = try size("alcove", .width, "897", quantity: "alcove bottom width")
        let job = JobDimensions(readings: [top, bottom])
        let space = try job.sizes(of: "alcove", as: .space).get()
        XCTAssertEqual(space.sizes[.width]?.text, "897 mm")
        XCTAssertEqual(space.notes, ["The alcove has 2 sizes for width, and I used the smallest, 897 mm."])
        XCTAssertEqual(try job.sizes(of: "alcove", as: .item).get().sizes[.width]?.text, "902 mm")
        XCTAssertEqual(job.alsoHeld(beside: bottom), " The alcove now has 2 sizes for width: 902 mm and 897 mm.")

        let two = JobDimensions(readings: [try size("cupboard", .width, "600"), try size("cupboard", .width, "900")])
        XCTAssertEqual(two.sizes(of: "cupboard", as: .item),
                       .failure(.ask("The cupboard has more than one width on this job: 600 mm and 900 mm. Which one is it?")))
        XCTAssertNoThrow(try two.sizes(of: "cupboard", as: .item, given: [.width]).get(), "the wearer said which")
    }

    func testACorrectedSizeIsNotUsed() throws {
        let first = try size("alcove", .width, "900", id: "a")
        let job = JobDimensions(readings: [first, try size("alcove", .width, "890", id: "b", supersedes: "a")])
        XCTAssertEqual(try job.sizes(of: "alcove", as: .space).get().sizes[.width]?.text, "890 mm")
    }

    // MARK: - The size check

    func testTheCheckUsesTheJobsSizes() throws {
        let job = JobDimensions(readings: try alcove())
        XCTAssertEqual(SizeCheckTool.answer(["action": "fits", "space": "alcove", "item": "cupboard", "item_width": "895",
                                             "item_depth": 600], job: job),
                       "I can't say yet if it fits. 5 mm to spare in width and 20 mm in depth. "
                       + "I don't have a height for either.")
        XCTAssertTrue(SizeCheckTool.answer(["action": "fits", "space": "alcove", "space_height": "2400 mm",
                                            "item_width": "880", "item_depth": "600", "item_height": "2100"], job: job)
            .hasPrefix("It fits. 20 mm to spare in width, 20 mm in depth and 300 mm in height."))
        XCTAssertTrue(SizeCheckTool.answer(["action": "fits", "space": "alcove", "space_width": "850 mm",
                                            "item_width": "895 mm"], job: job)
            .hasPrefix("It doesn't fit. The width is 45 mm too big."), "a size just given beats the saved one")
    }

    func testTheCheckSaysWhatItTookFromTheJob() throws {
        let job = JobDimensions(readings: [try size("cupboard", .width, "600"), try size("cupboard", .height, "2100"),
                                           try size("tank", .diameter, "500"), try size("kitchen", .length, "4", "m"),
                                           try size("kitchen", .width, "3", "m")])
        XCTAssertTrue(SizeCheckTool.answer(["space_width": "900 mm", "item": "cupboard", "item_width": "895 mm"], job: job)
            .hasSuffix("I used the cupboard's saved height."))
        XCTAssertTrue(SizeCheckTool.answer(["space_width": "900 mm", "space_depth": "600 mm", "item": "tank"], job: job)
            .contains("400 mm to spare in width and 100 mm in depth."))
        XCTAssertEqual(SizeCheckTool.answer(["room": "kitchen"], job: job),
                       "The area is 12 square meters, and it's 14 meters round the edge.")
        XCTAssertTrue(SizeCheckTool.answer(["space": "tank", "item": "cupboard"], job: job)
            .hasPrefix("I have a size for the tank on this job, but no width"), "a round opening is not a square one")
    }

    func testTheCheckWithNoJobOrNoSuchName() throws {
        XCTAssertTrue(SizeCheckTool.answer(["space": "alcove", "item_width": "895 mm"]).hasPrefix("I only keep sizes on an open job"))
        XCTAssertTrue(SizeCheckTool.answer(["room": "kitchen"]).hasPrefix("I only keep sizes on an open job"))
        XCTAssertTrue(SizeCheckTool.answer(["space_width": "900 mm", "item": "cupboard", "item_width": "895 mm"])
            .hasPrefix("I can't say yet if it fits. 5 mm"), "a name beside its sizes needs no job")
        XCTAssertTrue(SizeCheckTool.answer(["item_width": "895"]).hasPrefix("What unit"), "with no job, the unit is always asked")
        XCTAssertTrue(SizeCheckTool.answer(["space": "alcove"], job: JobDimensions(readings: []))
            .contains("No sizes are saved on it yet."))
    }

    // MARK: - Corrections and the record

    func testWhichSizeACorrectionIsFor() throws {
        let top = try size("alcove", .width, "902", quantity: "alcove top width", id: "top")
        let bottom = try size("alcove", .width, "897", quantity: "alcove bottom width", id: "bottom")
        let depth = try size("alcove", .depth, "620", id: "depth", scope: "earlier unit")
        let air = SpokenReading(id: "air", quantity: "supply air", value: "140", unit: "°F", unitScope: "now")
        func target(_ name: String?, _ readings: [SpokenReading]) -> Result<String, ReadingCorrection.Refusal> {
            ReadingCorrection.target(id: nil, quantity: name, unit: nil, in: readings, scope: "now").map(\.id)
        }
        XCTAssertEqual(target("alcove width", [top, depth, air]), .success("top"))
        XCTAssertEqual(target("alcove width", [top, bottom]),
                       .failure(.several("alcove width", ["alcove bottom width 897 mm", "alcove top width 902 mm"])))
        XCTAssertEqual(target("the alcove depth", [top, depth, air]), .success("depth"), "a size is the whole job's")
        XCTAssertEqual(target("alcove height", [top, depth]), .failure(.notFound("alcove height")))
        XCTAssertEqual(target(nil, [air, depth]), .success("depth"))
        XCTAssertEqual(target("alcove", [top]), .failure(.notFound("alcove")), "no side, no guess")
    }

    func testTheRecordGroupsSizesByWhatTheyAreOf() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let readings = [
            try size("alcove", .width, "900", id: "a", at: 0),
            try size("cupboard", .width, "36.25", "in", at: 10),
            try size("Alcove", .depth, "620", at: 20),
            try size("alcove", .width, "890", id: "b", at: 60, supersedes: "a"),
            try size("alcove", .height, "2.4", "m", quantity: "alcove left height", at: 70),
            SpokenReading(quantity: "supply air", value: "140", unit: "°F"),
        ]
        XCTAssertEqual(SpokenReadingLedger.dimensionLines(readings, timeZone: utc), [
            "Alcove: width 900 mm (corrected to 890 mm at 12:01 AM), depth 620 mm, left height 2.4 m",
            "Cupboard: width 36.25 in",
        ])
        XCTAssertEqual(SpokenReadingLedger.line(for: .init(original: readings[0], corrections: []), timeZone: utc),
                       "Alcove width 900 mm", "one on its own reads as any reading")
    }
}

/// The same through the real job and the real tools.
@MainActor
final class JobDimensionsSessionTests: XCTestCase {
    private var root: URL!
    private var service: FieldSessionService!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("JobDimensionsTests-\(UUID().uuidString)")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
        service = FieldSessionService(sessionsRoot: root)
    }

    override func tearDown() {
        service = nil
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private func call(_ arguments: [String: Any], action: String = "record_reading") async throws -> String {
        try await ReadingTool(sessionService: service).execute(args: ["action": action].merging(arguments) { $1 })
    }

    func testSizesAreTakenSaidBackAndUsed() async throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        let asked = try await call(["subject": "alcove", "side": "width", "value": "900"])
        XCTAssertEqual(asked, "Say the unit for the alcove width: I have 900, so is that millimeters, centimeters, meters, "
                       + "inches or feet? Nothing was saved.")
        XCTAssertEqual(service.activeSession?.spokenReadings.count, 0)

        let width = try await call(["subject": "alcove", "side": "width", "value": "900", "unit": "mm"])
        XCTAssertEqual(width, "Recorded alcove width 900 mm, as the technician reported it.")
        let depth = try await call(["subject": "alcove", "side": "depth", "value": 620])
        XCTAssertEqual(depth, "Recorded alcove depth 620 mm, as the technician reported it.", "the unit is asked once a job")
        let corrected = try await call(["subject": "alcove", "side": "width", "value": "890"], action: "correct_reading")
        XCTAssertTrue(corrected.hasPrefix("Corrected alcove width to 890 mm."), corrected)

        let reading = try XCTUnwrap(service.activeSession?.spokenReadings.last)
        XCTAssertEqual(reading.nanometres, 890_000_000)
        XCTAssertEqual(reading.subject, "alcove")
        XCTAssertEqual(reading.side, .width)
        let job = try XCTUnwrap(service.jobDimensions)
        XCTAssertTrue(SizeCheckTool.answer(["space": "alcove", "item_width": "895"], job: job).hasPrefix("It doesn't fit."))
    }

    func testNothingIsSavedWhenSomethingIsMissing() async throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        let refused: [[String: Any]] = [
            ["subject": "alcove", "value": "900", "unit": "mm"],
            ["side": "width", "value": "900", "unit": "mm"],
            ["subject": "alcove", "side": "width", "value": "900"],
            ["subject": "alcove", "side": "width", "value": "900", "unit": "volts"],
            ["subject": "alcove", "side": "width", "value": "-900", "unit": "mm"],
        ]
        for arguments in refused {
            let reply = try await call(arguments)
            XCTAssertTrue(LocalToolLoop.isReadingRefusal(reply), reply)
            let read = AppleRecordCall(name: "reading", arguments: ["action": "record_reading"], result: reply)
            XCTAssertEqual(read.effects, [.reading: .notSaved], reply)
        }
        XCTAssertEqual(service.activeSession?.spokenReadings.count, 0)

        _ = try await call(["subject": "alcove", "side": "width", "value": "900", "unit": "mm"])
        let hot = try await call(["value": "135", "unit": "°F"], action: "correct_reading")
        XCTAssertTrue(LocalToolLoop.isReadingRefusal(hot), hot)
        XCTAssertEqual(service.activeSession?.spokenReadings.count, 1, "a size is not corrected to a temperature")
    }

    func testAnOrdinaryReadingIsAsItWas() async throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        let reply = try await call(["quantity": "supply air", "value": "140", "unit": "°F"])
        XCTAssertEqual(reply, "Recorded supply air 140 °F, as the technician reported it.")
        XCTAssertEqual(service.activeSession?.spokenReadings.first?.isDimension, false)
    }

    func testSizesStayWithTheJobAndReachTheRecordAndTheModel() async throws {
        try service.startSession(vaultId: "refrigeration", assetId: nil)
        _ = try await call(["subject": "alcove", "side": "width", "value": "900", "unit": "mm"])
        _ = try await call(["quantity": "supply air", "value": "140", "unit": "°F"])
        service.startNextUnit(nil)
        let context = try XCTUnwrap(service.continuityContext())
        XCTAssertTrue(context.contains("alcove width 900 mm"), context)
        XCTAssertFalse(context.contains("supply air 140"), "the other unit's reading stays with it")
        XCTAssertTrue(service.recallContinuity(query: "alcove").contains("alcove width 900 mm"))

        let summary = try XCTUnwrap(service.workRecord()).summary
        XCTAssertTrue(summary.contains("Dimensions reported by the technician:\n  Alcove: width 900 mm"), summary)
        XCTAssertTrue(summary.contains("Readings reported by the technician:\n  Supply air 140 °F"), summary)
        XCTAssertFalse(summary.contains("Alcove width 900 mm"), "it is not listed twice")

        let restored = FieldSessionService(sessionsRoot: root)
        XCTAssertEqual(restored.jobDimensions?.current.first?.dimensionLength?.text, "900 mm")
    }
}
