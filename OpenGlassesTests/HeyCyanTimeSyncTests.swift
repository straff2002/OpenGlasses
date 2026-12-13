import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2 — the `0x40` time-sync payload: BCD, the SDK's +1 s, the language table and the
/// time-zone byte, including its collisions beyond ±12 h.
final class HeyCyanTimeSyncTests: XCTestCase {

    private func zone(hours: Double) -> TimeZone {
        TimeZone(secondsFromGMT: Int(hours * 3600))!
    }

    func testTheSpecsWorkedExample() throws {
        // 2031-02-03 04:05:05 UTC+1, +1 s → 04:05:06; English; UTC+1.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone(hours: 1)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2031, month: 2, day: 3, hour: 4, minute: 5, second: 5)))
        let sync = HeyCyanTimeSync(date: date, timeZone: zone(hours: 1), languageCode: "en", regionCode: "GB")
        XCTAssertEqual(sync.payload, [0x31, 0x02, 0x03, 0x04, 0x05, 0x06, 0x01, 0x03, 0x01])
        XCTAssertEqual(try CaptureCommand.timeSync(sync).packet().encoded,
                       [0xBC, 0x40, 0x09, 0x00, 0xBC, 0x44, 0x31, 0x02, 0x03, 0x04, 0x05, 0x06, 0x01, 0x03, 0x01])
    }

    func testThePlusOneSecondCarriesAcrossMidnightAndYearEnd() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59)))
        let sync = HeyCyanTimeSync(date: date, timeZone: .gmt, languageCode: "en", regionCode: nil)
        XCTAssertEqual(Array(sync.payload.prefix(6)), [0x27, 0x01, 0x01, 0x00, 0x00, 0x00])
    }

    func testBCD() {
        XCTAssertEqual(HeyCyanTimeSync.bcd(59), 0x59)
        XCTAssertEqual(HeyCyanTimeSync.bcd(0), 0x00)
        XCTAssertEqual(HeyCyanTimeSync.bcd(9), 0x09)
        XCTAssertEqual(HeyCyanTimeSync.bcd(31), 0x31)
    }

    func testTimeZoneByteExamples() {
        let cases: [(Double, UInt8)] = [
            (0, 0x01), (1, 0x03), (5.5, 0x0C), (8, 0x11), (-5, 0x27), (-3.5, 0x2A),
            (5.75, 0x0C), // the quarter hour is lost: same as +5:30
        ]
        for (hours, expected) in cases {
            XCTAssertEqual(HeyCyanTimeSync.timeZoneByte(offsetSeconds: Int(hours * 3600)), expected, "UTC\(hours)")
        }
    }

    func testTimeZoneByteCollidesBeyondTwelveHours() {
        let byte = { HeyCyanTimeSync.timeZoneByte(offsetSeconds: Int($0 * 3600)) }
        XCTAssertEqual(byte(12), 0x19)
        XCTAssertEqual(byte(-12), 0x19)
        XCTAssertEqual(byte(13), 0x1B)
        XCTAssertEqual(byte(-11), 0x1B)
        XCTAssertEqual(byte(14), 0x1D)
        XCTAssertEqual(byte(-10), 0x1D)
    }

    func testLanguageTableIncludingOldCodesAndChinese() {
        let code = HeyCyanTimeSync.languageCode
        XCTAssertEqual(code("id", "ID"), 0x13, "iOS reports id; the SDK's table says in")
        XCTAssertEqual(code("in", nil), 0x13)
        XCTAssertEqual(code("he", "IL"), 0x18, "iOS reports he; the SDK's table says iw")
        XCTAssertEqual(code("iw", nil), 0x18)
        XCTAssertEqual(code("zh", "CN"), 0x00)
        XCTAssertEqual(code("zh", "TW"), 0x02)
        XCTAssertEqual(code("zh", "HK"), 0x02)
        XCTAssertEqual(code("zh", "SG"), 0x01, "Chinese with another region sends English, as the SDK does")
        XCTAssertEqual(code("zh", nil), 0x01)
        XCTAssertEqual(code("ja", "JP"), 0x0C)
        XCTAssertEqual(code("sl", nil), 0x1A)
        XCTAssertEqual(code("uk", "UA"), 0x01, "unlisted → English")
        XCTAssertEqual(code(nil, nil), 0x01)
        XCTAssertEqual(code("EN", "us"), 0x01)
    }

    func testYearsOutsideTheCenturyAreClamped() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let late = try XCTUnwrap(calendar.date(from: DateComponents(year: 2150, month: 6, day: 1)))
        XCTAssertEqual(HeyCyanTimeSync(date: late, timeZone: .gmt, languageCode: "en", regionCode: nil).year, 0x99)
        let early = try XCTUnwrap(calendar.date(from: DateComponents(year: 1990, month: 6, day: 1)))
        XCTAssertEqual(HeyCyanTimeSync(date: early, timeZone: .gmt, languageCode: "en", regionCode: nil).year, 0x00)
    }
}
