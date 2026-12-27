import XCTest
@testable import OpenGlasses

/// Which way a Shortcut is started, and what follows when the relay is silent.
final class ShortcutRunRouteTests: XCTestCase {

    func testTheRouteForEveryStanding() {
        let table: [(ShortcutRelayStanding, Bool, ShortcutRunRoute)] = [
            (.notSetUp, true, .appSwitch), (.notSetUp, false, .unavailable),
            (.setUpNotTested, true, .appSwitch), (.setUpNotTested, false, .unavailable),
            (.ready, true, .relay), (.ready, false, .relay)
        ]
        for (relay, active, expected) in table {
            XCTAssertEqual(ShortcutRunRouting.route(relay: relay, appIsActive: active), expected,
                           "\(relay), in front: \(active)")
        }
    }

    func testWhatFollowsEveryRelayResult() {
        let table: [(ShortcutRelayResult, Bool, ShortcutAfterRelay)] = [
            (.answered, true, .useAnswer), (.answered, false, .useAnswer),
            (.notTaken, true, .fallBackToAppSwitch), (.notTaken, false, .notRun),
            (.takenNoAnswer, true, .outcomeUnknown), (.takenNoAnswer, false, .outcomeUnknown)
        ]
        for (result, active, expected) in table {
            XCTAssertEqual(ShortcutRunRouting.afterRelay(result, appIsActive: active), expected,
                           "\(result), in front: \(active)")
        }
    }
}
