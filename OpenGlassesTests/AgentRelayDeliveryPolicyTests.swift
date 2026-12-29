import XCTest
@testable import OpenGlasses

/// Plan OB P1 — when an agent's message is said: duplicates and old news dropped, quiet hours
/// kept, only into worn glasses, and each urgency's way of waiting for a pause.
final class AgentRelayDeliveryPolicyTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_797_674_400)

    private func decide(urgency: AgentRelayMessage.Urgency = .now, age: TimeInterval = 60,
                        heldFor: TimeInterval = 0, worn: Bool? = true, quiet: Bool = false, routeAllows: Bool = true,
                        busy: Bool = false, id: String = "m1", delivered: Set<String> = []) -> AgentRelayDeliveryPolicy.Decision {
        AgentRelayDeliveryPolicy.decide(.init(messageID: id, urgency: urgency,
                                              createdAt: now.addingTimeInterval(-age),
                                              receivedAt: now.addingTimeInterval(-heldFor),
                                              glassesWorn: worn, inQuietHours: quiet,
                                              routeAllowsSpeech: routeAllows, conversationBusy: busy,
                                              deliveredIDs: delivered, now: now))
    }

    func testWornAndInAPauseEveryUrgencyIsSaid() {
        for urgency in AgentRelayMessage.Urgency.allCases {
            XCTAssertEqual(decide(urgency: urgency), .speakNow, urgency.rawValue)
        }
    }

    func testOnThePhonesOwnSpeakerEveryUrgencyIsANotification() {
        for urgency in AgentRelayMessage.Urgency.allCases {
            XCTAssertEqual(decide(urgency: urgency, routeAllows: false), .notification, urgency.rawValue)
            XCTAssertEqual(decide(urgency: urgency, routeAllows: false, busy: true), .notification, urgency.rawValue)
        }
        XCTAssertEqual(decide(quiet: true, routeAllows: false), .notificationList, "quiet hours post nothing")
        XCTAssertEqual(decide(worn: false, routeAllows: false), .notificationList)
    }

    func testNowWaitsForThePauseHoweverLong() {
        XCTAssertEqual(decide(urgency: .now, busy: true), .waitForPause)
        XCTAssertEqual(decide(urgency: .now, age: 6 * AgentRelayLimits.day, heldFor: 6 * AgentRelayLimits.day,
                              busy: true), .waitForPause)
    }

    func testSoonWaitsFifteenMinutesThenGoesToTheList() {
        let limit = AgentRelayLimits.soonWaitForPause
        XCTAssertEqual(limit, 15 * 60)
        XCTAssertEqual(decide(urgency: .soon, heldFor: 0, busy: true), .waitForPause)
        XCTAssertEqual(decide(urgency: .soon, heldFor: limit - 1, busy: true), .waitForPause)
        XCTAssertEqual(decide(urgency: .soon, heldFor: limit, busy: true), .notificationList)
        XCTAssertEqual(decide(urgency: .soon, heldFor: limit, busy: false), .speakNow,
                       "a pause after the wait is still a pause")
    }

    func testSoonWaitRunsFromReceiptNotCreation() {
        // Created two hours ago at the relay, opened just now by the phone: it still waits.
        XCTAssertEqual(decide(urgency: .soon, age: 2 * AgentRelayLimits.hour, heldFor: 0, busy: true), .waitForPause)
    }

    func testWheneverDoesNotWait() {
        XCTAssertEqual(decide(urgency: .whenever, busy: true), .notificationList)
    }

    func testQuietHoursAreKept() {
        for urgency in AgentRelayMessage.Urgency.allCases {
            XCTAssertEqual(decide(urgency: urgency, quiet: true), .notificationList, urgency.rawValue)
            XCTAssertEqual(decide(urgency: urgency, quiet: true, busy: true), .notificationList, urgency.rawValue)
        }
    }

    func testOnlyIntoGlassesKnownToBeWorn() {
        for urgency in AgentRelayMessage.Urgency.allCases {
            XCTAssertEqual(decide(urgency: urgency, worn: false), .notificationList, urgency.rawValue)
            XCTAssertEqual(decide(urgency: urgency, worn: nil), .notificationList, urgency.rawValue)
        }
    }

    func testDuplicatesAreDroppedFirst() {
        XCTAssertEqual(decide(id: "m1", delivered: ["m1"]), .drop(.duplicate))
        XCTAssertEqual(decide(age: 8 * AgentRelayLimits.day, id: "m1", delivered: ["m1"]), .drop(.duplicate))
        XCTAssertEqual(decide(id: "m2", delivered: ["m1"]), .speakNow)
    }

    func testOldNewsIsDroppedAtSevenDays() {
        let life = AgentRelayLimits.messageLifetime
        XCTAssertEqual(life, 7 * 24 * 3600)
        XCTAssertEqual(decide(age: life - 1), .speakNow)
        XCTAssertEqual(decide(age: life), .drop(.expired))
        XCTAssertEqual(decide(age: life + 1, quiet: true), .drop(.expired), "expiry before quiet hours")
        XCTAssertEqual(decide(age: life - 1, worn: false), .notificationList)
    }

    func testAFutureCreationTimeCountsAsNew() {
        XCTAssertEqual(decide(age: -3600), .speakNow)
        XCTAssertFalse(AgentRelayDeliveryPolicy.isExpired(createdAt: now.addingTimeInterval(3600), now: now))
    }
}
