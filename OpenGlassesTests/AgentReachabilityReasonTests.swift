import XCTest
@testable import OpenGlasses

/// Plan OB P1 — the one word the agent hears when the wearer can't be reached: the fixed list,
/// the order when several apply, and `not_now` when the address's switch is off.
final class AgentReachabilityReasonTests: XCTestCase {

    private typealias Reason = AgentReachabilityReason
    private let now = Date(timeIntervalSince1970: 1_797_674_400)

    private func facts(quiet: Bool = false, worn: Bool? = true, locked: Bool = false, firstRun: Bool = false,
                       checkedIn: TimeInterval = -60, waiting: TimeInterval? = nil) -> Reason.Facts {
        Reason.Facts(inQuietHours: quiet, glassesWorn: worn, phoneLocked: locked, needsFirstRun: firstRun,
                     lastCheckIn: now.addingTimeInterval(checkedIn),
                     oldestWaitingSince: waiting.map { now.addingTimeInterval($0) })
    }

    func testReachableHasNoReason() {
        XCTAssertNil(Reason.reason(facts(), reasonsEnabled: true))
        XCTAssertNil(Reason.reason(facts(), reasonsEnabled: false))
        XCTAssertNil(Reason.reason(facts(checkedIn: -60, waiting: -120), reasonsEnabled: true),
                     "checked in after the message was left")
    }

    func testEachReasonOnItsOwn() {
        XCTAssertEqual(Reason.reason(facts(quiet: true), reasonsEnabled: true), .quietHours)
        XCTAssertEqual(Reason.reason(facts(worn: false), reasonsEnabled: true), .glassesOff)
        XCTAssertEqual(Reason.reason(facts(worn: nil), reasonsEnabled: true), .glassesOff)
        XCTAssertEqual(Reason.reason(facts(locked: true), reasonsEnabled: true), .phoneLocked)
        XCTAssertEqual(Reason.reason(facts(firstRun: true), reasonsEnabled: true), .needsFirstRun)
        XCTAssertEqual(Reason.reason(facts(checkedIn: -7200, waiting: -3600), reasonsEnabled: true),
                       .notCheckedInSince(now.addingTimeInterval(-7200)))
    }

    func testThePriorityWhenSeveralApply() {
        let all = facts(quiet: true, worn: false, locked: true, firstRun: true, checkedIn: -7200, waiting: -3600)
        XCTAssertEqual(Reason.reason(all, reasonsEnabled: true), .notCheckedInSince(now.addingTimeInterval(-7200)))
        XCTAssertEqual(Reason.reason(facts(quiet: true, worn: false, locked: true, firstRun: true), reasonsEnabled: true),
                       .quietHours)
        XCTAssertEqual(Reason.reason(facts(worn: false, locked: true, firstRun: true), reasonsEnabled: true),
                       .needsFirstRun)
        XCTAssertEqual(Reason.reason(facts(worn: false, locked: true), reasonsEnabled: true), .glassesOff)
    }

    func testTheSwitchOffCollapsesEveryReasonToNotNow() {
        let cases = [facts(quiet: true), facts(worn: false), facts(locked: true), facts(firstRun: true),
                     facts(checkedIn: -7200, waiting: -3600)]
        for item in cases {
            XCTAssertEqual(Reason.reason(item, reasonsEnabled: false), .notNow)
        }
    }

    func testTheWordsAreFixed() {
        XCTAssertEqual(Reason.quietHours.wireText, "quiet_hours")
        XCTAssertEqual(Reason.glassesOff.wireText, "glasses_off")
        XCTAssertEqual(Reason.phoneLocked.wireText, "phone_locked")
        XCTAssertEqual(Reason.needsFirstRun.wireText, "needs_first_run")
        XCTAssertEqual(Reason.notNow.wireText, "not_now")
        XCTAssertEqual(Reason.notCheckedInSince(now).wireText, "not_checked_in_since 2026-12-19T10:00:00Z")
    }

    /// Nothing finer than the fixed words: the only variable part is a UTC timestamp to the second.
    func testNothingFinerLeaks() throws {
        let odd = Date(timeIntervalSince1970: 1_797_674_400.789)
        let text = Reason.notCheckedInSince(odd).wireText
        XCTAssertEqual(text, "not_checked_in_since 2026-12-19T10:00:00Z")
        let pattern = try NSRegularExpression(pattern: #"^not_checked_in_since \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$"#)
        XCTAssertNotNil(pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)))
    }
}
