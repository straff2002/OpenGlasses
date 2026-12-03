import XCTest
import CoreLocation
@testable import OpenGlasses

/// The owner's change of 2026-12-03: branches with the part in stock, nearest first across every
/// supplier read, three at most and "and N more"; branches with none never named; a branch with no
/// place after those with one, the company's own first; no recent location, no distance order.
/// Straight-line distances in the phone's measurement system. Fixed coordinates only.
final class SupplierStockNearestTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func candidate(_ supplier: String, _ branch: String, _ figure: SupplierStockSnapshot.Figure,
                           km: Double?, isDefault: Bool = false) -> SupplierBranchCandidate {
        .init(supplierName: supplier, branch: branch, figure: figure, isDefault: isDefault, source: .live,
              distance: km.map { $0 * 1_000 })
    }

    func testInStockBranchesGoNearestFirstAcrossSuppliersAndNoneAreNotNamed() {
        let candidates = [
            candidate("Northside Supply", "Eastgate", .count(0), km: 2),
            candidate("Northside Supply", "Westfield", .count(4), km: 30),
            candidate("Southgate Parts", "Harbour", .inStock, km: 12),
            candidate("Southgate Parts", "Ridge", .count(1), km: nil, isDefault: false),
            candidate("Northside Supply", "Docks", .count(2), km: nil, isDefault: true),
            candidate("Southgate Parts", "Airport", .count(9), km: 140),
        ]
        let (shown, more) = SupplierStockNearest.order(candidates)
        XCTAssertEqual(shown.map(\.branch), ["Harbour", "Westfield", "Airport"])
        XCTAssertEqual(more, 2)
        XCTAssertFalse(shown.contains { $0.branch == "Eastgate" }, "a nearer branch with none is not named")
        let unplaced = SupplierStockNearest.order(candidates.filter { $0.distance == nil })
        XCTAssertEqual(unplaced.shown.map(\.branch), ["Docks", "Ridge"], "the company's own first among those with no place")
    }

    func testDistancesAreStraightLineAndRoundedInThePhonesSystem() {
        let canada = Locale(identifier: "en_CA"), us = Locale(identifier: "en_US")
        XCTAssertEqual(SupplierStockNearest.distanceWords(400, locale: canada), "less than 1 km")
        XCTAssertEqual(SupplierStockNearest.distanceWords(4_700, locale: canada), "about 5 km")
        XCTAssertEqual(SupplierStockNearest.distanceWords(23_000, locale: canada), "about 25 km")
        XCTAssertEqual(SupplierStockNearest.distanceWords(138_000, locale: canada), "140 km")
        XCTAssertEqual(SupplierStockNearest.distanceWords(8_047, locale: us), "about 5 mi")
    }

    func testTheSentenceNamesEachBranchItsDistanceAndFigure() {
        let candidates = [
            candidate("Northside Supply", "Westfield", .count(4), km: 30),
            candidate("Southgate Parts", "Harbour", .inStock, km: 4.6),
        ]
        let said = SupplierStockNearest.sentence(partLabel: "QMX90-12, Condenser fan motor", candidates, now: now,
                                                 locale: Locale(identifier: "en_CA"))
        XCTAssertEqual(said, "QMX90-12, Condenser fan motor, nearest in stock: Southgate Parts' Harbour branch, about 5 km away, shows it in stock; Northside Supply's Westfield branch, about 30 km away, shows 4. Straight-line distances. That's their list, not a hold.")
    }

    func testAnOldOrMissingLocationIsNotUsed() {
        let fresh = CLLocation(coordinate: .init(latitude: -36.85, longitude: 174.76), altitude: 0, horizontalAccuracy: 50,
                               verticalAccuracy: 10, timestamp: now.addingTimeInterval(-120))
        XCTAssertNotNil(SupplierStockNearest.usable(fresh, now: now))
        let old = CLLocation(coordinate: fresh.coordinate, altitude: 0, horizontalAccuracy: 50, verticalAccuracy: 10,
                             timestamp: now.addingTimeInterval(-601))
        XCTAssertNil(SupplierStockNearest.usable(old, now: now))
        XCTAssertNil(SupplierStockNearest.usable(nil, now: now))
        XCTAssertFalse(SupplierStockNearest.ordersByDistance([candidate("A", "B", .count(1), km: nil),
                                                              candidate("A", "C", .count(0), km: 3)]))
    }
}
