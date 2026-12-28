import XCTest
@testable import OpenGlasses

/// Plan PD P1: a length is exact and never guesses a unit; the size check never says "it fits" with
/// a side missing; the tool says the app's own words.
@MainActor
final class SizeCheckTests: XCTestCase {

    private func length(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Length {
        switch Length.parse(text) {
        case .success(let length): return length
        case .failure(let refusal):
            XCTFail("\(text) was refused: \(refusal)", file: file, line: line)
            throw refusal
        }
    }

    private func sizes(_ width: String?, _ depth: String?, _ height: String?) throws -> SizeCheck.Sizes {
        var sizes: SizeCheck.Sizes = [:]
        if let width { sizes[.width] = try length(width) }
        if let depth { sizes[.depth] = try length(depth) }
        if let height { sizes[.height] = try length(height) }
        return sizes
    }

    // MARK: - Reading a length

    func testEveryAcceptedSpelling() throws {
        let inch = 25_400_000
        let cases: [(String, Int)] = [
            ("900 mm", 900_000_000), ("900mm", 900_000_000), ("900 millimetres", 900_000_000),
            ("90 cm", 900_000_000), ("1.2 m", 1_200_000_000), ("1,2 m", 1_200_000_000),
            ("0,125 m", 125_000_000), (".5 in", inch / 2), ("1 m 20 cm", 1_200_000_000),
            ("36 1/4\"", inch * 145 / 4), ("36.25 in", inch * 145 / 4), ("36-1/4 in.", inch * 145 / 4),
            ("36¼ inches", inch * 145 / 4), ("36 and 1/4 inches", inch * 145 / 4), ("36-inch", inch * 36),
            ("3/8 in", inch * 3 / 8), ("6' 4 1/2\"", inch * 153 / 2), ("6'-4 1/2\"", inch * 153 / 2),
            ("6′ 4½″", inch * 153 / 2), ("6 ft 4 in", inch * 76), ("6 feet, 4 inches", inch * 76), ("6 ft", inch * 72),
        ]
        for (text, expected) in cases { XCTAssertEqual(try length(text).nanometres, expected, text) }
    }

    func testASixtyFourthOfAnInchIsExact() throws {
        for count in 1...64 {
            let written = try length("\(count)/64 in")
            XCTAssertEqual(written.nanometres, 396_875 * count)
            XCTAssertEqual(try length(written.text).nanometres, written.nanometres, written.text)
            let metric = Length(nanometres: written.nanometres, unit: .millimeters)
            XCTAssertEqual(try length(metric.text).nanometres, written.nanometres, metric.text)
        }
        XCTAssertEqual(try length("0.015625 in").nanometres, 396_875)
    }

    func testEveryRefusal() {
        let cases: [(String, Length.Refusal)] = [
            ("900", .noUnit), ("36 1/4", .noUnit), ("6' 4", .noUnit), ("900 yards", .unknownUnit("yards")),
            ("1,200 mm", .unclearComma), ("1/3 in", .notExact), ("1/128 in", .notExact),
            ("0 mm", .zero), ("-5 mm", .negative), ("−5 mm", .negative), ("20000 m", .tooLong),
            ("99999999999 mm", .tooLong), ("", .unreadable), ("wide", .unreadable), ("900 mm wide", .unreadable),
            ("4 in 6 ft", .unreadable), ("1 m 6 in", .unreadable), ("900 mm -", .unreadable), ("36 5/4 in", .unreadable),
        ]
        for (text, refusal) in cases { XCTAssertEqual(Length.parse(text), .failure(refusal), text) }
    }

    func testALengthPrintsInTheUnitItWasSaidIn() throws {
        for (text, printed) in [("895mm", "895 mm"), ("89.5 cm", "89.5 cm"), ("1,2 m", "1.2 meters"), ("1 m", "1 meter"),
                                ("36.25\"", "36 1/4 inches"), ("1 in", "1 inch"), ("36.3 in", "36.3 inches"),
                                ("6'4\"", "6 feet 4 inches"), ("1/2 in", "1/2 inch")] {
            XCTAssertEqual(try length(text).text, printed)
        }
        XCTAssertEqual(try length("895 mm").otherSystemText, "about 35 1/4 inches")
        XCTAssertEqual(try length("1 mm").otherSystemText, "about 1/16 inch")
        XCTAssertEqual(try length("0.5 mm").otherSystemText, "under 1/16 inch")
        XCTAssertEqual(try length("10 in").otherSystemText, "254 mm")
    }

    // MARK: - Verdicts

    func testItFits() throws {
        let answer = SizeCheck.fit(space: try sizes("900 mm", "620 mm", "2400 mm"),
                                   item: try sizes("880 mm", "600 mm", "2100 mm"))
        XCTAssertEqual(answer.verdict, .fits)
        XCTAssertEqual(answer.text, "It fits. 20 mm to spare in width, 20 mm in depth and 300 mm in height.")
    }

    func testATightFitIsRemindedAboutTheRest() throws {
        let answer = SizeCheck.fit(space: try sizes("900 mm", "620 mm", "2400 mm"),
                                   item: try sizes("895 mm", "600 mm", "2100 mm"))
        XCTAssertEqual(answer.verdict, .fits)
        XCTAssertTrue(answer.text.hasSuffix(SizeCheck.tightReminder), answer.text)
    }

    func testAMissingSideNeverFits() throws {
        let full = ["900 mm", "620 mm", "2400 mm"], item = ["800 mm", "500 mm", "2000 mm"]
        for dropped in 0..<3 {
            for (fromSpace, fromItem) in [(true, false), (false, true), (true, true)] {
                var a: [String?] = full, b: [String?] = item
                if fromSpace { a[dropped] = nil }
                if fromItem { b[dropped] = nil }
                let answer = SizeCheck.fit(space: try sizes(a[0], a[1], a[2]), item: try sizes(b[0], b[1], b[2]))
                XCTAssertEqual(answer.verdict, .notEnough)
                XCTAssertEqual(answer.missing, [SizeCheck.Side.allCases[dropped]])
                XCTAssertFalse(answer.text.hasPrefix("It fits"), answer.text)
                XCTAssertTrue(answer.text.contains("I don't have a \(SizeCheck.Side.allCases[dropped].rawValue)"), answer.text)
            }
        }
        let answer = SizeCheck.fit(space: try sizes("900 mm", "620 mm", nil), item: try sizes("895 mm", "600 mm", nil))
        XCTAssertEqual(answer.text, "I can't say yet if it fits. 5 mm to spare in width and 20 mm in depth. "
                       + "I don't have a height for either.")
    }

    func testAKnownSideTooBigIsSaidWithOthersMissing() throws {
        let answer = SizeCheck.fit(space: try sizes("900 mm", nil, nil), item: try sizes("915 mm", nil, "2 m"))
        XCTAssertEqual(answer.verdict, .doesNotFit)
        XCTAssertEqual(answer.text, "It doesn't fit. The width is 15 mm too big. I don't have a depth for either. "
                       + "I don't have a height for the space.")
    }

    func testAMissByASixtyFourthDoesNotFit() throws {
        let answer = SizeCheck.fit(space: try sizes("36 1/4 in", "24 in", "80 in"),
                                   item: try sizes("36 17/64 in", "20 in", "70 in"))
        XCTAssertEqual(answer.verdict, .doesNotFit)
        XCTAssertEqual(answer.spare[.width], -396_875)
        XCTAssertTrue(answer.text.contains("The width is 1/64 inch too big."), answer.text)
    }

    func testTooCloseToCall() throws {
        func verdict(_ space: String, _ item: String) throws -> SizeCheck.Verdict {
            SizeCheck.fit(space: try sizes(space, "1 m", "3 m"), item: try sizes(item, "50 cm", "2 m")).verdict
        }
        XCTAssertEqual(try verdict("900 mm", "900 mm"), .tooClose)
        XCTAssertEqual(try verdict("900 mm", "898 mm"), .tooClose)
        XCTAssertEqual(try verdict("900 mm", "897 mm"), .fits, "3 mm is enough")
        XCTAssertEqual(try verdict("36 in", "35 57/64 in"), .tooClose)
        XCTAssertEqual(try verdict("36 in", "35 7/8 in"), .fits, "1/8 inch is enough")
        let answer = SizeCheck.fit(space: try sizes("900 mm", "1 m", "3 m"), item: try sizes("900 mm", "50 cm", "2 m"))
        XCTAssertTrue(answer.text.hasPrefix("Too close to call. Nothing to spare in width"), answer.text)
        XCTAssertTrue(answer.text.contains("Measure the width again."), answer.text)
    }

    func testMixedUnitsAreComparedExactlyAndSaidInBoth() throws {
        let answer = SizeCheck.fit(space: try sizes("36 in", "24 in", "80 in"),
                                   item: try sizes("900 mm", "500 mm", "1.8 m"))
        XCTAssertEqual(answer.verdict, .fits)
        XCTAssertEqual(answer.spare[.width], 14_400_000)
        XCTAssertTrue(answer.text.contains("(14.4 mm) to spare in width"), answer.text)
    }

    func testTurnedAQuarterTurn() throws {
        let answer = SizeCheck.fit(space: try sizes("620 mm", "900 mm", "2400 mm"),
                                   item: try sizes("880 mm", "600 mm", "2100 mm"))
        XCTAssertEqual(answer.verdict, .doesNotFit)
        XCTAssertTrue(answer.text.hasPrefix("It doesn't fit."), answer.text)
        XCTAssertTrue(answer.text.contains("Turned a quarter turn, so its width and depth swap: It fits."), answer.text)
        // Never tipped: too tall stays too tall, though it would fit on its side.
        let tall = SizeCheck.fit(space: try sizes("2400 mm", "2400 mm", "1000 mm"),
                                 item: try sizes("600 mm", "600 mm", "2100 mm"))
        XCTAssertEqual(tall.verdict, .doesNotFit)
        XCTAssertFalse(tall.text.contains("Turned"), tall.text)
    }

    func testAGapIsTakenOffAndRepeated() throws {
        let space = try sizes("900 mm", "700 mm", "2000 mm"), item = try sizes("880 mm", "600 mm", "1700 mm")
        XCTAssertEqual(SizeCheck.fit(space: space, item: item).verdict, .fits, "the app adds no gap of its own")
        let answer = SizeCheck.fit(space: space, item: item, gap: try length("50 mm"))
        XCTAssertEqual(answer.verdict, .doesNotFit)
        XCTAssertTrue(answer.text.hasPrefix("It doesn't fit with 50 mm left empty on each measurement. The width is 30 mm too big."),
                      answer.text)
    }

    // MARK: - Area

    func testArea() throws {
        XCTAssertEqual(SizeCheck.area(length: try length("4 m"), width: try length("3 m")),
                       "The area is 12 square meters, and it's 14 meters round the edge.")
        XCTAssertEqual(SizeCheck.area(length: try length("12 ft"), width: try length("10 ft 6 in")),
                       "The area is 126 square feet, and it's 45 feet round the edge.")
        XCTAssertTrue(SizeCheck.area(length: try length("3.33 m"), width: try length("3.33 m"))
            .hasPrefix("The area is about 11.09 square meters"))
        XCTAssertTrue(SizeCheck.area(length: try length("300 mm"), width: try length("200 mm"))
            .hasPrefix("The area is 600 square centimeters"))
        XCTAssertTrue(SizeCheck.area(length: try length("4 m"), width: try length("3 m"), bothSystems: true)
            .contains("(about 129.17 square feet)"))
    }

    // MARK: - The tool

    func testTheToolAnswersAndItsWordsAreSaidUnchanged() async throws {
        let args: [String: Any] = ["action": "fits", "space_width": "900 mm", "space_depth": "620 mm", "space_height": "2400 mm",
                                   "item_width": "880 mm", "item_depth": "600 mm", "item_height": "2100 mm"]
        let (result, exact) = try await ExactToolReply.collect(for: "size_check") {
            try await SizeCheckTool().execute(args: args)
        }
        XCTAssertTrue(result.hasPrefix("It fits."), result)
        XCTAssertEqual(exact?.text, result)
        XCTAssertEqual(exact?.isRequired, true)
    }

    func testTheToolAsksForAUnitAndNeverAssumesOne() {
        for bare in ["900" as Any, 900 as Any, NSNumber(value: 900) as Any] {
            let reply = SizeCheckTool.answer(["action": "fits", "space_width": bare, "item_width": "895 mm"])
            XCTAssertTrue(reply.hasPrefix("What unit is the space's width in? I have 900 with no unit"), reply)
        }
        XCTAssertTrue(SizeCheckTool.answer(["action": "area", "length": "4 m", "width": "1,200 mm"]).contains("without the comma"))
    }

    func testTheToolWithLittleToGoOn() {
        XCTAssertTrue(SizeCheckTool.answer(["action": "fits"]).hasPrefix("Tell me the size"))
        XCTAssertTrue(SizeCheckTool.answer([:]).hasPrefix("Tell me the size"))
        XCTAssertTrue(SizeCheckTool.answer(["length": "4 m"]).hasPrefix("I don't have the width"))
        XCTAssertTrue(SizeCheckTool.answer(["length": "4 m", "width": "3 m"]).hasPrefix("The area is 12"))
        XCTAssertTrue(SizeCheckTool.answer(["action": "fits", "space_width": "900 mm", "item_width": "800 mm", "gap": "0"])
            .hasPrefix("I can't say yet if it fits. 100 mm"), "no gap is not a refusal")
        XCTAssertEqual(SizeCheckTool.answer(["action": "volume"]), "Use fits or area.")
    }

    // MARK: - Where it is offered

    func testItIsFreeReadOnlyAndWorksOffline() {
        XCTAssertEqual(SizeCheckTool().executionSemantics, ToolExecutionSemantics.read(.notCancellable))
        XCTAssertEqual(OfflineToolPolicy.availability(of: "size_check"), .local)
        XCTAssertTrue(ToolExposureCore.everyday.contains("size_check"))
        XCTAssertTrue(LLMService.localSafeTools.contains("size_check"))
        XCTAssertTrue(SystemPromptBuilder.routingRules(toolNames: ["size_check"]).contains("goes through size_check"))
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Will a cupboard fit in the gap?"), ["size_check"])
    }
}
