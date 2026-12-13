import XCTest
@testable import OpenGlasses

/// Plan NS §5: the part found with the van stock matcher, and the sentences — the supplier named,
/// "their list, not a hold", the time when it is the saved copy, a day-old copy's age first, the
/// company's branch first and the others named when it has none. Invented fixtures only.
final class SupplierStockAnswerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }()
    /// 2026-12-03 11:00 in Auckland.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 11))! }

    private func snapshot() -> SupplierStockSnapshot {
        SupplierStockSnapshot(supplierId: "northside", supplierName: "Northside Supply", sheet: "0123456789abcdef", readAt: now,
                              lines: [
                                .init(part: "QMX90-12", description: "Condenser fan motor", branch: "Eastgate", figure: .count(6)),
                                .init(part: "QMX90-12", description: "Condenser fan motor", branch: "Westfield", figure: .count(2)),
                                .init(part: "CAP-455", description: "Run capacitor 45/5", branch: "Eastgate", figure: .count(0)),
                                .init(part: "CAP-455", description: "Run capacitor 45/5", branch: "Westfield", figure: .count(4)),
                                .init(part: "CAP-455", description: "Run capacitor 45/5", branch: "Harbour", figure: .inStock),
                                .init(part: "CAP-355", description: "Run capacitor 35/5", branch: "Eastgate", figure: .unknown),
                                .init(part: nil, description: "Copper tubing 3/8 coil", branch: "Eastgate", figure: .out),
                              ], columns: .init(part: "Part #", description: "Description", branch: "Branch", quantity: "Qty"))
    }

    private func answer(_ source: SupplierStockAnswer.Source, branch: String? = "Eastgate") -> SupplierStockAnswer {
        SupplierStockAnswer(supplierName: "Northside Supply", defaultBranch: branch, source: source, now: now, calendar: calendar)
    }

    private var parts: [SupplierStockPart] { SupplierStockMatch.parts(of: snapshot()) }

    func testLinesAreGroupedIntoPartsWithEveryBranch() {
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts[1].figures.map(\.branch), ["Eastgate", "Westfield", "Harbour"])
        XCTAssertEqual(parts[3].label, "Copper tubing 3/8 coil")
    }

    func testALiveReadNamesTheSupplierAndTheBranchAndSaysItIsNotAHold() {
        guard case .one(let part) = SupplierStockMatch.find(number: "QMX90-12", description: nil, in: parts) else {
            return XCTFail("one part")
        }
        XCTAssertEqual(answer(.live).figures(for: part),
                       "Northside Supply's Eastgate branch list shows 6 of QMX90-12, Condenser fan motor. That's their list, not a hold.")
    }

    func testASavedCopySaysWhenItWasRead() {
        let readAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9, minute: 40))!
        guard case .one(let part) = SupplierStockMatch.find(number: "QMX 90 12", description: nil, in: parts) else {
            return XCTFail("the number said with other gaps is the same part")
        }
        XCTAssertEqual(answer(.saved(readAt: readAt)).figures(for: part),
                       "Northside Supply's Eastgate branch list showed 6 of QMX90-12, Condenser fan motor as of 9:40 this morning. That's their list, not a hold.")
    }

    func testACopyOlderThanADaySaysSoFirst() {
        let readAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 16, minute: 15))!
        let said = answer(.saved(readAt: readAt)).check(SupplierStockMatch.find(number: "QMX90-12", description: nil, in: parts),
                                                       asked: "QMX90-12")
        XCTAssertTrue(said.hasPrefix("The copy of Northside Supply's list on this phone is more than a day old: it was read Tuesday at 4:15 PM. "),
                      said)
        XCTAssertTrue(said.contains("showed 6"))
        let yesterday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 16, minute: 15))!
        XCTAssertEqual(answer(.saved(readAt: yesterday)).asOf(), "as of yesterday at 4:15 PM")
    }

    func testWhenTheCompanysBranchHasNoneTheOthersAreNamed() {
        guard case .one(let part) = SupplierStockMatch.find(number: "CAP-455", description: nil, in: parts) else {
            return XCTFail("one part")
        }
        XCTAssertEqual(answer(.live).figures(for: part),
                       "Northside Supply's Eastgate branch list shows none of CAP-455, Run capacitor 45/5. Their Westfield branch shows 4, Harbour in stock. That's their list, not a hold.")
    }

    func testAnUnknownFigureIsSaidAsNoFigure() {
        guard case .one(let part) = SupplierStockMatch.find(number: "CAP-355", description: nil, in: parts) else {
            return XCTFail("one part")
        }
        XCTAssertEqual(answer(.live).figures(for: part),
                       "Northside Supply's Eastgate branch list gives no figure for CAP-355, Run capacitor 35/5. That's their list, not a hold.")
    }

    func testWordsFindAPartWithNoNumber() {
        guard case .one(let part) = SupplierStockMatch.find(number: nil, description: "copper tubing coil", in: parts) else {
            return XCTFail("one part")
        }
        XCTAssertTrue(answer(.live).figures(for: part).contains("shows Copper tubing 3/8 coil out of stock"))
    }

    func testAMissIsSaidBackSlowlyAndNeverGuessed() {
        let match = SupplierStockMatch.find(number: "ZZT77-01", description: nil, in: parts)
        guard case .notFound = match else { return XCTFail("nothing fits") }
        XCTAssertEqual(answer(.live).check(match, asked: "ZZT77-01"),
                       "ZZT77-01 (Z Z T seven seven, dash, zero one) isn't on Northside Supply's list.")
    }

    func testSeveralFitsAreAskedAbout() {
        let match = SupplierStockMatch.find(number: nil, description: "run capacitor", in: parts)
        guard case .several(let found) = match else { return XCTFail("two capacitors") }
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(answer(.live).check(match, asked: "run capacitor").hasSuffix("Which one?"))
    }

    func testAListGivesEightLinesAtMostWithTheCompanysBranchFirst() {
        let many = (1...10).map { SupplierStockPart(key: "#P\($0)", number: "P\($0)-100", description: "Fuse \($0)A",
                                                     figures: [.init(branch: "Eastgate", figure: .count($0))]) }
        let said = answer(.live).list(many, words: "fuse")
        XCTAssertTrue(said.hasPrefix("Northside Supply's list shows P1-100, Fuse 1A: 1 at Eastgate;"), said)
        XCTAssertTrue(said.contains("and 2 more"))
        XCTAssertFalse(said.contains("P9-100"))
        XCTAssertTrue(said.hasSuffix("That's their list, not a hold."))
    }

    func testWithNoDefaultBranchEveryBranchWithSomeIsNamed() {
        guard case .one(let part) = SupplierStockMatch.find(number: "CAP-455", description: nil, in: parts) else {
            return XCTFail("one part")
        }
        XCTAssertEqual(answer(.live, branch: nil).figures(for: part),
                       "Northside Supply's list shows CAP-455, Run capacitor 45/5 at Westfield 4, Harbour in stock. That's their list, not a hold.")
    }

    func testABranchIsNamedWithItsCityNeverItsRegion() {
        guard case .one(let part) = SupplierStockMatch.find(number: "CAP-455", description: nil, in: parts) else {
            return XCTFail("one part")
        }
        var said = answer(.live)
        said.cities = ["eastgate": "Harbourton", "westfield": "Lakeside"]
        XCTAssertEqual(said.figures(for: part),
                       "Northside Supply's list for the Eastgate branch in Harbourton shows none of CAP-455, Run capacitor 45/5. Their Westfield branch in Lakeside shows 4, Harbour in stock. That's their list, not a hold.")
    }

    func testOneListWithNoBranchColumnIsTheCompanysBranch() {
        let part = SupplierStockPart(key: "#A", number: "QMX90-12", description: "Fan motor",
                                     figures: [.init(branch: nil, figure: .count(3))])
        XCTAssertEqual(answer(.live).figures(for: part),
                       "Northside Supply's Eastgate branch list shows 3 of QMX90-12, Fan motor. That's their list, not a hold.")
        XCTAssertEqual(answer(.live, branch: nil).figures(for: part),
                       "Northside Supply's list shows 3 of QMX90-12, Fan motor. That's their list, not a hold.")
    }
}
