import XCTest
@testable import OpenGlasses

/// Plan GE P0 — one line out, one line back, nothing on flapping.
@MainActor
final class HandoffAnnouncerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testOnceOutAndOnceBack() {
        var announcer = HandoffAnnouncer()
        XCTAssertEqual(announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 0, someoneListening: true),
                       HandoffAnnouncer.lostSignalLine)
        XCTAssertNil(announcer.lineForEnteringPhone(now: at(500), canThinkOnPhone: true, queuedItems: 0, someoneListening: true),
                     "already told — once per episode")
        XCTAssertEqual(announcer.lineForReturn(now: at(600), someoneListening: true), HandoffAnnouncer.backOnlineLine)
        XCTAssertNil(announcer.lineForReturn(now: at(900), someoneListening: true), "the wearer already knows")
    }

    func testASecondAnnouncementWithinTwoMinutesIsSuppressedAndOwed() {
        var announcer = HandoffAnnouncer()
        XCTAssertNotNil(announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 0, someoneListening: true))
        XCTAssertNil(announcer.lineForReturn(now: at(60), someoneListening: true), "inside the two-minute window")
        XCTAssertTrue(announcer.wearerBelievesOffline)
        // A flap back to the phone while the return was held says nothing either.
        XCTAssertNil(announcer.lineForEnteringPhone(now: at(90), canThinkOnPhone: true, queuedItems: 0, someoneListening: true))
        // Still offline at the quiet moment: nothing owed yet.
        XCTAssertNil(announcer.owedLine(now: at(200), onCloud: false, someoneListening: true))
        // Back on the cloud once the window has passed: the held return is said.
        XCTAssertEqual(announcer.owedLine(now: at(210), onCloud: true, someoneListening: true), HandoffAnnouncer.backOnlineLine)
        XCTAssertFalse(announcer.wearerBelievesOffline)
    }

    func testTheSuppressionWindowIsTwoMinutes() {
        XCTAssertEqual(HandoffAnnouncer().suppressionWindow, 120)
        var announcer = HandoffAnnouncer()
        _ = announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 0, someoneListening: true)
        XCTAssertNil(announcer.lineForReturn(now: at(119.9), someoneListening: true))
        XCTAssertNotNil(announcer.lineForReturn(now: at(120), someoneListening: true))
    }

    func testTheSavedWorkSentenceOnlyWithQueuedItems() {
        var empty = HandoffAnnouncer()
        let quiet = empty.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 0, someoneListening: true)
        XCTAssertFalse(quiet?.contains("saved") ?? true)

        var queued = HandoffAnnouncer()
        let withWork = queued.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 3, someoneListening: true)
        XCTAssertEqual(withWork, HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence)
    }

    func testSyncLineOnlyWithQueuedItems() {
        XCTAssertNil(HandoffAnnouncer.syncLine(queuedItems: 0))
        XCTAssertEqual(HandoffAnnouncer.syncLine(queuedItems: 1), "Back online. Syncing 1 item.")
        XCTAssertEqual(HandoffAnnouncer.syncLine(queuedItems: 4), "Back online. Syncing 4 items.")
    }

    func testThePlainLineWhenNothingCanThinkOnThePhone() {
        var announcer = HandoffAnnouncer()
        XCTAssertEqual(announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: false, queuedItems: 0, someoneListening: true),
                       HandoffAnnouncer.lostSignalPlainLine)
    }

    func testTheSyncLineCountsAsTheReturnAnnouncement() {
        var announcer = HandoffAnnouncer()
        _ = announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 2, someoneListening: true)
        XCTAssertEqual(announcer.lineForSync(now: at(300), queuedItems: 2, someoneListening: true),
                       "Back online. Syncing 2 items.")
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: true), "the sync line already said it")
    }

    // MARK: - Nobody there

    func testALossNobodyHearsIsNotRecordedAsSaid() {
        var announcer = HandoffAnnouncer()
        XCTAssertNil(enter(&announcer, at: 0, listening: false))
        XCTAssertFalse(announcer.wearerBelievesOffline)
        XCTAssertNil(announcer.lastSpokenAt)
        XCTAssertTrue(announcer.lossUnheard)
        // The outage ends: it was never heard of, so nothing is said about the return, ever.
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: true))
        XCTAssertFalse(announcer.lossUnheard)
        XCTAssertNil(announcer.owedLine(now: at(900), onCloud: true, someoneListening: true))
        XCTAssertNil(announcer.lastSpokenAt)
        // A skipped line started no suppression window: the next outage, heard, is announced.
        XCTAssertEqual(enter(&announcer, at: 901, listening: true), HandoffAnnouncer.lostSignalLine)
    }

    func testAnUnheardOutageStillOnIsSaidOnceAsThingsStandNow() {
        var announcer = HandoffAnnouncer()
        XCTAssertNil(enter(&announcer, at: 0, listening: false))
        XCTAssertNil(announcer.owedLossLine(now: at(60), canThinkOnPhone: true, queuedItems: 0,
                                            someoneListening: false))
        XCTAssertTrue(announcer.lossUnheard)
        XCTAssertEqual(announcer.owedLossLine(now: at(20_000), canThinkOnPhone: true, queuedItems: 1,
                                              someoneListening: true),
                       HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence)
        XCTAssertNil(announcer.owedLossLine(now: at(20_200), canThinkOnPhone: true, queuedItems: 1,
                                            someoneListening: true))
        XCTAssertEqual(announcer.lineForReturn(now: at(20_300), someoneListening: true),
                       HandoffAnnouncer.backOnlineLine, "now they know, so the return is said")
    }

    func testASuppressedLossIsNotOwed() {
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: true)
        XCTAssertNotNil(announcer.lineForReturn(now: at(130), someoneListening: true))
        XCTAssertNil(enter(&announcer, at: 140, listening: false), "flapping")
        XCTAssertFalse(announcer.lossUnheard)
    }

    func testAReturnNobodyHearsStaysOwedForFiveMinutes() {
        XCTAssertEqual(HandoffAnnouncer().owedReturnLifetime, 300)
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: true)
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: false))
        XCTAssertTrue(announcer.wearerBelievesOffline, "not said, so not recorded as said")
        XCTAssertEqual(announcer.lastSpokenAt, at(0))
        XCTAssertNil(announcer.owedLine(now: at(700), onCloud: true, someoneListening: false))
        XCTAssertEqual(announcer.owedLine(now: at(899), onCloud: true, someoneListening: true),
                       HandoffAnnouncer.backOnlineLine)
    }

    func testAReturnNobodyHeardInTimeIsForgotten() {
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: true)
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: false))
        XCTAssertNil(announcer.owedLine(now: at(900), onCloud: true, someoneListening: true), "old news")
        XCTAssertFalse(announcer.wearerBelievesOffline)
        XCTAssertNil(announcer.returnOwedSince)
        XCTAssertEqual(announcer.lastSpokenAt, at(0), "forgetting is not speaking")
    }

    func testAForgottenReturnNeverSilencesTheNextOutage() {
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: true)
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: false))
        // Hours later, with nothing in between to clear it, the signal goes in a conversation.
        XCTAssertEqual(enter(&announcer, at: 20_000, listening: true), HandoffAnnouncer.lostSignalLine)
    }

    func testANewOutageCancelsTheReturnThatWasOwed() {
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: true)
        XCTAssertNil(announcer.lineForReturn(now: at(600), someoneListening: false))
        XCTAssertNil(enter(&announcer, at: 700, listening: true), "they still believe they are offline")
        XCTAssertNil(announcer.returnOwedSince)
        XCTAssertNil(announcer.lineForReturn(now: at(5_000), someoneListening: false))
        XCTAssertNotNil(announcer.owedLine(now: at(5_100), onCloud: true, someoneListening: true),
                        "the five minutes run from the return itself")
    }

    func testTheSyncLineIsOnlyForSomeoneThereWhoHeardOfTheOutage() {
        var unheard = HandoffAnnouncer()
        _ = enter(&unheard, at: 0, listening: false)
        XCTAssertNil(unheard.lineForSync(now: at(300), queuedItems: 1, someoneListening: true),
                     "it opens with \"Back online\", and they never heard they were offline")
        XCTAssertNil(unheard.lastSpokenAt)

        var heard = HandoffAnnouncer()
        _ = enter(&heard, at: 0, listening: true)
        XCTAssertNil(heard.lineForSync(now: at(300), queuedItems: 1, someoneListening: false))
        XCTAssertTrue(heard.wearerBelievesOffline, "a skipped sync line is not the return announcement")
        XCTAssertEqual(heard.lastSpokenAt, at(0))
        XCTAssertNil(heard.lineForSync(now: at(300), queuedItems: 0, someoneListening: true))
        XCTAssertNotNil(heard.lineForSync(now: at(310), queuedItems: 1, someoneListening: true))
        XCTAssertNil(heard.lineForSync(now: at(320), queuedItems: 1, someoneListening: true),
                     "an item that stays queued does not announce every reconnection")
    }

    func testALiveHandoffNobodyHearsIsNotRecordedAsSaid() {
        var announcer = HandoffAnnouncer()
        XCTAssertNil(announcer.lineForLiveHandoff(now: at(0), someoneListening: false))
        XCTAssertFalse(announcer.wearerBelievesOffline)
        XCTAssertNil(announcer.lastSpokenAt)
    }

    func testAHeldReplyTellsSomeoneWhoMissedTheLoss() {
        var announcer = HandoffAnnouncer()
        _ = enter(&announcer, at: 0, listening: false)
        announcer.noteHeldReply()
        XCTAssertNil(announcer.owedLossLine(now: at(10), canThinkOnPhone: true, queuedItems: 0,
                                            someoneListening: true))
        XCTAssertNotNil(announcer.lineForReturn(now: at(60), someoneListening: true))

        var untouched = HandoffAnnouncer()
        untouched.noteHeldReply()
        XCTAssertEqual(untouched, HandoffAnnouncer(), "nothing was missed")
    }

    private func enter(_ announcer: inout HandoffAnnouncer, at seconds: TimeInterval,
                       listening: Bool) -> String? {
        announcer.lineForEnteringPhone(now: at(seconds), canThinkOnPhone: true, queuedItems: 0,
                                       someoneListening: listening)
    }

    func testALiveHandoffIsSaidOnceEvenInsideTheWindow() {
        var announcer = HandoffAnnouncer()
        _ = announcer.lineForEnteringPhone(now: at(0), canThinkOnPhone: true, queuedItems: 0, someoneListening: true)
        XCTAssertNotNil(announcer.lineForReturn(now: at(130), someoneListening: true))
        // Ten seconds after the last line — inside the window — the live session drops for good.
        XCTAssertEqual(announcer.lineForLiveHandoff(now: at(140), someoneListening: true), HandoffAnnouncer.liveHandoffLine)
        XCTAssertNil(announcer.lineForLiveHandoff(now: at(150), someoneListening: true))
        XCTAssertNil(announcer.lineForEnteringPhone(now: at(500), canThinkOnPhone: true, queuedItems: 0, someoneListening: true))
    }

    func testCopyNeverNamesThePlanAndSaysAvenkinWhereItNamesTheApp() {
        let lines = [HandoffAnnouncer.lostSignalLine, HandoffAnnouncer.lostSignalPlainLine,
                     HandoffAnnouncer.backOnlineLine, HandoffAnnouncer.workSavedSentence,
                     HandoffAnnouncer.heldFirstLine, HandoffAnnouncer.heldReplacedLine,
                     HandoffAnnouncer.heldExpiredLine, HandoffAnnouncer.heldExpiredNotificationTitle,
                     HandoffAnnouncer.heldExpiredNotificationBody, HandoffAnnouncer.phoneStatusChip,
                     HandoffAnnouncer.liveHandoffLine, OfflineHandoffSettingsRow.title,
                     OfflineHandoffSettingsRow.info]
        for line in lines {
            XCTAssertNil(line.range(of: #"\bPlan [A-Z]{1,2}\b|\bGE\b"#, options: .regularExpression), line)
            XCTAssertFalse(line.contains("OpenGlasses"), line)
        }
        XCTAssertTrue(OfflineHandoffSettingsRow.info.contains("Avenkin"))
    }
}
