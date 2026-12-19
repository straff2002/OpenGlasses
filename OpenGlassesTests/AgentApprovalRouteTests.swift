import XCTest
@testable import OpenGlasses

/// Plan OB P1 — asking the wearer about an agent's request: by voice when the glasses are worn,
/// a notification otherwise, held through quiet hours, expired unanswered after an hour, and no
/// more than ten waiting per address.
final class AgentApprovalRouteTests: XCTestCase {

    private typealias R = AgentApprovalRoute
    private let now = Date(timeIntervalSince1970: 1_797_674_400)

    private func route(worn: Bool?, quiet: Bool = false, age: TimeInterval = 60) -> R.Route {
        R.route(glassesWorn: worn, inQuietHours: quiet, requestedAt: now.addingTimeInterval(-age), now: now)
    }

    func testWornIsAskedByVoice() {
        XCTAssertEqual(route(worn: true), .askByVoice)
    }

    func testOtherwiseANotification() {
        XCTAssertEqual(route(worn: false), .postNotification)
        XCTAssertEqual(route(worn: nil), .postNotification)
    }

    func testQuietHoursWait() {
        XCTAssertEqual(route(worn: true, quiet: true), .waitForQuietHoursToEnd)
        XCTAssertEqual(route(worn: false, quiet: true), .waitForQuietHoursToEnd)
    }

    func testExpiresAtExactlyOneHour() {
        let life = AgentRelayLimits.requestLifetime
        XCTAssertEqual(life, 3600)
        XCTAssertEqual(route(worn: true, age: life - 1), .askByVoice)
        XCTAssertEqual(route(worn: true, age: life), .expire)
        XCTAssertEqual(route(worn: false, quiet: true, age: life + 1), .expire, "expiry wins over quiet hours")
        XCTAssertFalse(R.isExpired(requestedAt: now.addingTimeInterval(600), now: now), "a future time is not expired")
    }

    func testTheAgentHearsNoAnswerNeverAllowed() {
        XCTAssertEqual(R.RequestState.noAnswer.rawValue, "no_answer")
        XCTAssertEqual(R.RequestState.allowedAndRun.rawValue, "allowed_and_run")
        XCTAssertEqual(R.RequestState.waiting.rawValue, "waiting")
        XCTAssertEqual(R.RequestState.refused.rawValue, "refused")
    }

    func testTenWaitingIsTheCap() {
        XCTAssertEqual(AgentRelayLimits.maxWaitingRequests, 10)
        XCTAssertEqual(R.admit(waitingRequests: 0), .accept)
        XCTAssertEqual(R.admit(waitingRequests: 9), .accept)
        XCTAssertEqual(R.admit(waitingRequests: 10), .refuseTooManyWaiting)
        XCTAssertEqual(R.admit(waitingRequests: 11), .refuseTooManyWaiting)
    }
}
