import XCTest
@testable import OpenGlasses

/// Build 858's 20 Dec log: with captions on, the idle session was re-tuned about once a second, two
/// at a time, for over a minute. The gate lets one re-apply wait at a time, drops one whose change
/// has gone, and caps real ones.
final class IdlePlanReapplyGateTests: XCTestCase {

    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func testOnlyOneReapplyWaitsAtATime() {
        var gate = IdlePlanReapplyGate()
        XCTAssertEqual(gate.request(), .schedule)
        XCTAssertEqual(gate.request(), .alreadyScheduled)
        XCTAssertEqual(gate.request(), .alreadyScheduled)
        XCTAssertEqual(gate.due(stillChanged: true, at: start), .reapply)
        XCTAssertEqual(gate.request(), .schedule, "a new change after the re-apply is heard")
    }

    func testAChangeThatHasGoneByTheTimeItIsDueDoesNothing() {
        var gate = IdlePlanReapplyGate()
        _ = gate.request()
        XCTAssertEqual(gate.due(stillChanged: false, at: start), .unchanged)
        XCTAssertTrue(gate.recent.isEmpty, "a dropped change does not count toward the cap")
        XCTAssertFalse(gate.scheduled)
    }

    func testRealChangesAreCappedAndTheNextIsCheckedWhenTheWindowHasRoom() {
        var gate = IdlePlanReapplyGate()
        for second in 0..<IdlePlanReapplyGate.maxInWindow {
            _ = gate.request()
            XCTAssertEqual(gate.due(stillChanged: true, at: start.addingTimeInterval(TimeInterval(second))), .reapply)
        }
        _ = gate.request()
        let blocked = gate.due(stillChanged: true, at: start.addingTimeInterval(3))
        XCTAssertEqual(blocked, .deferred(retryAfter: IdlePlanReapplyGate.window - 3))
        XCTAssertFalse(gate.scheduled, "the caller asks again after the wait")

        _ = gate.request()
        XCTAssertEqual(gate.due(stillChanged: true, at: start.addingTimeInterval(IdlePlanReapplyGate.window)), .reapply,
                       "the oldest re-tune has left the window")
    }

    func testTheLoopIn858WouldHaveRunAtMostThreeTimesInTenSeconds() {
        // Two consumer changes a second for 75 seconds, each still a change when it fell due.
        var gate = IdlePlanReapplyGate()
        var reapplied: [TimeInterval] = []
        var pendingSince: TimeInterval?
        for tick in stride(from: 0.0, to: 75.0, by: 0.5) {
            if gate.request() == .schedule { pendingSince = tick }
            if let since = pendingSince, tick - since >= IdlePlanReapplyGate.settle {
                pendingSince = nil
                if gate.due(stillChanged: true, at: start.addingTimeInterval(tick)) == .reapply {
                    reapplied.append(tick)
                }
            }
        }
        for (index, time) in reapplied.enumerated() where index >= IdlePlanReapplyGate.maxInWindow {
            XCTAssertGreaterThanOrEqual(time - reapplied[index - IdlePlanReapplyGate.maxInWindow],
                                        IdlePlanReapplyGate.window)
        }
        XCTAssertLessThanOrEqual(reapplied.count, 24, "at most 3 per 10 s over 75 s, not about 60")
    }

    func testARetryIsNeverSoonerThanTheSettle() {
        var gate = IdlePlanReapplyGate()
        for _ in 0..<IdlePlanReapplyGate.maxInWindow {
            _ = gate.request()
            _ = gate.due(stillChanged: true, at: start)
        }
        _ = gate.request()
        let late = gate.due(stillChanged: true, at: start.addingTimeInterval(IdlePlanReapplyGate.window - 0.01))
        XCTAssertEqual(late, .deferred(retryAfter: IdlePlanReapplyGate.settle))
    }
}
