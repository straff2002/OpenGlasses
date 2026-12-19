import XCTest
@testable import OpenGlasses

/// Plan OB P1 — who gets an address: any active store subscription or a valid team licence; a
/// lapse pauses the mailbox and deletes it 30 days on; an idle mailbox goes at 60 days; five
/// mailboxes per subscription; the proof re-sent weekly.
final class AgentRelayEligibilityTests: XCTestCase {

    private typealias E = AgentRelayEligibility
    private let now = Date(timeIntervalSince1970: 1_797_674_400)
    private let day = AgentRelayLimits.day

    private func store(expires offset: TimeInterval, revoked: TimeInterval? = nil) -> E.StoreSubscription {
        E.StoreSubscription(originalTransactionID: "2000000000000001",
                            expiresAt: now.addingTimeInterval(offset),
                            revokedAt: revoked.map { now.addingTimeInterval($0) })
    }

    private func standing(store: E.StoreSubscription? = nil, licence: E.TeamLicence? = nil,
                          lastCheckIn: TimeInterval? = -AgentRelayLimits.day) -> E.Standing {
        E.standing(store: store, licence: licence, lastCheckIn: lastCheckIn.map { now.addingTimeInterval($0) }, now: now)
    }

    // MARK: - Cover

    func testAnActiveSubscriptionIsEligible() {
        XCTAssertEqual(standing(store: store(expires: day)), .eligible)
        XCTAssertEqual(standing(store: store(expires: 1)), .eligible)
    }

    func testAValidLicenceIsEligible() {
        XCTAssertEqual(standing(licence: .init(expiresAt: now.addingTimeInterval(day))), .eligible)
        XCTAssertEqual(standing(licence: .init(expiresAt: nil)), .eligible, "perpetual")
    }

    func testEitherCoverIsEnough() {
        XCTAssertEqual(standing(store: store(expires: -10 * day), licence: .init(expiresAt: nil)), .eligible)
        XCTAssertEqual(standing(store: store(expires: day), licence: .init(expiresAt: now.addingTimeInterval(-day))),
                       .eligible)
    }

    func testNoProofIsNotEligible() {
        XCTAssertEqual(standing(), .notEligible)
        XCTAssertEqual(standing(lastCheckIn: nil), .notEligible)
    }

    // MARK: - Lapse

    func testALapsePausesFromTheExpiryAndDeletesThirtyDaysOn() {
        let lapse = now.addingTimeInterval(-day)
        XCTAssertEqual(standing(store: store(expires: -day)),
                       .paused(since: lapse, deleteAt: lapse.addingTimeInterval(30 * day)))
    }

    func testExpiryExactlyNowHasLapsed() {
        XCTAssertEqual(standing(store: store(expires: 0)), .paused(since: now, deleteAt: now.addingTimeInterval(30 * day)))
    }

    func testDeletionAtExactlyThirtyDays() {
        let delay = AgentRelayLimits.lapsedMailboxDeletionDelay
        XCTAssertEqual(delay, 30 * day)
        if case .paused = standing(store: store(expires: -(delay - 1))) {} else { XCTFail("still paused a second before") }
        XCTAssertEqual(standing(store: store(expires: -delay)), .deleted(.lapsed))
        XCTAssertEqual(standing(store: store(expires: -delay - day)), .deleted(.lapsed))
    }

    func testCoverReturningUnpauses() {
        XCTAssertEqual(standing(store: store(expires: 30 * day), licence: .init(expiresAt: now.addingTimeInterval(-20 * day))),
                       .eligible)
    }

    func testARevokedSubscriptionLapsesAtTheRevocation() {
        let revoked = store(expires: 20 * day, revoked: -2 * day)
        XCTAssertFalse(revoked.isActive(at: now))
        XCTAssertEqual(standing(store: revoked),
                       .paused(since: now.addingTimeInterval(-2 * day), deleteAt: now.addingTimeInterval(28 * day)))
    }

    func testTheLatestEndAmongProofsIsTheLapse() {
        let expected = now.addingTimeInterval(-3 * day)
        XCTAssertEqual(standing(store: store(expires: -10 * day), licence: .init(expiresAt: expected)),
                       .paused(since: expected, deleteAt: expected.addingTimeInterval(30 * day)))
    }

    func testPausedTakesNoNewMessagesButWaitingOnesStayReadable() {
        let paused = standing(store: store(expires: -day))
        XCTAssertFalse(E.acceptsNewMessages(paused))
        XCTAssertTrue(E.waitingMessagesReadable(paused))
        XCTAssertTrue(E.acceptsNewMessages(.eligible))
        XCTAssertTrue(E.waitingMessagesReadable(.eligible))
        XCTAssertFalse(E.waitingMessagesReadable(.deleted(.lapsed)))
        XCTAssertFalse(E.waitingMessagesReadable(.deleted(.idle)))
        XCTAssertFalse(E.acceptsNewMessages(.notEligible))
    }

    // MARK: - Idle

    func testAnIdleMailboxGoesAtSixtyDaysWhateverTheCover() {
        let idle = AgentRelayLimits.idleMailboxLifetime
        XCTAssertEqual(idle, 60 * day)
        XCTAssertEqual(standing(store: store(expires: day), lastCheckIn: -(idle - 1)), .eligible)
        XCTAssertEqual(standing(store: store(expires: day), lastCheckIn: -idle), .deleted(.idle))
        XCTAssertEqual(standing(licence: .init(expiresAt: nil), lastCheckIn: -idle - day), .deleted(.idle))
        XCTAssertEqual(E.idleDeletionDate(lastCheckIn: now), now.addingTimeInterval(idle))
    }

    // MARK: - Mailbox cap

    func testFiveMailboxesPerSubscription() {
        XCTAssertEqual(AgentRelayLimits.mailboxesPerSubscription, 5)
        XCTAssertTrue(E.canMakeMailbox(standing: .eligible, existingMailboxes: 0))
        XCTAssertTrue(E.canMakeMailbox(standing: .eligible, existingMailboxes: 4))
        XCTAssertFalse(E.canMakeMailbox(standing: .eligible, existingMailboxes: 5))
        XCTAssertFalse(E.canMakeMailbox(standing: .eligible, existingMailboxes: 6))
    }

    func testOnlyAnEligibleWearerMakesOne() {
        XCTAssertFalse(E.canMakeMailbox(standing: .notEligible, existingMailboxes: 0))
        XCTAssertFalse(E.canMakeMailbox(standing: .paused(since: now, deleteAt: now), existingMailboxes: 0))
        XCTAssertFalse(E.canMakeMailbox(standing: .deleted(.lapsed), existingMailboxes: 0))
    }

    // MARK: - Proof

    func testTheProofIsResentWeekly() {
        let interval = AgentRelayLimits.proofResendInterval
        XCTAssertEqual(interval, 7 * day)
        XCTAssertTrue(E.proofResendDue(lastSent: nil, now: now))
        XCTAssertFalse(E.proofResendDue(lastSent: now, now: now))
        XCTAssertFalse(E.proofResendDue(lastSent: now.addingTimeInterval(-(interval - 1)), now: now))
        XCTAssertTrue(E.proofResendDue(lastSent: now.addingTimeInterval(-interval), now: now))
    }
}
