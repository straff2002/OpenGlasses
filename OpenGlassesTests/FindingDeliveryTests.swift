import XCTest
@testable import OpenGlasses

/// What happens to something the app found by itself (Plan LM P5).
final class FindingDeliveryTests: XCTestCase {

    func testItIsSaidToSomeoneWhoCanHearIt() {
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: true, inFront: true, quiet: false), .say)
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: true, inFront: false, quiet: false), .say)
    }

    func testFoundWithNobodyThereItIsOneNotification() {
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: false, inFront: false, quiet: false), .notify(sound: true))
    }

    func testQuietHoursAreNeverBrokenBySpeechOrSound() {
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: true, inFront: false, quiet: true), .notify(sound: false))
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: false, inFront: false, quiet: true), .notify(sound: false))
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: true, inFront: true, quiet: true), .none)
    }

    func testInTheMiddleOfSomethingWithTheAppInFrontItIsOnlyFiled() {
        XCTAssertEqual(FindingDelivery.decide(canBeHeard: false, inFront: true, quiet: false), .none)
    }
}
