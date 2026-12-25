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
        let table: [(ShortcutRelayResult, Bool, Bool, ShortcutAfterRelay)] = [
            (.answered, true, true, .useAnswer), (.answered, true, false, .useAnswer),
            (.answered, false, true, .useAnswer), (.answered, false, false, .useAnswer),
            (.notTaken, true, true, .fallBackToAppSwitch), (.notTaken, true, false, .notRun),
            (.notTaken, false, true, .fallBackToAppSwitch), (.notTaken, false, false, .notRun),
            (.takenNoAnswer, true, true, .fallBackToAppSwitch), (.takenNoAnswer, true, false, .outcomeUnknown),
            (.takenNoAnswer, false, true, .outcomeUnknown), (.takenNoAnswer, false, false, .outcomeUnknown)
        ]
        for (result, safe, active, expected) in table {
            XCTAssertEqual(ShortcutRunRouting.afterRelay(result, safeToRepeat: safe, appIsActive: active), expected,
                           "\(result), safe to repeat: \(safe), in front: \(active)")
        }
    }
}
