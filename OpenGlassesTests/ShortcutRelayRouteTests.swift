import XCTest
@testable import OpenGlasses

/// Which way a run goes, and what follows when the relay is silent.
@MainActor
final class ShortcutRelayRouteTests: XCTestCase {

    @MainActor
    private final class StandInRelay: ShortcutRelay {
        let standing: ShortcutRelayStanding
        let answer: ShortcutRelayAnswer
        private(set) var timeouts: [TimeInterval] = []

        init(_ standing: ShortcutRelayStanding, _ answer: ShortcutRelayAnswer = .notTaken) {
            self.standing = standing
            self.answer = answer
        }

        func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer {
            timeouts.append(timeout)
            return answer
        }
    }

    private var switches = 0

    private func run(_ relay: any ShortcutRelay, inFront: Bool, safeToRepeat: Bool = false) async
        -> (reply: String, ending: ShortcutRunner.Ending) {
        switches = 0
        return await ShortcutRunner.runToEnding(
            shortcutName: "Avenkin Example Read", input: "{}", toolName: "shortcut_example_read",
            safeToRepeat: safeToRepeat, isAppActive: { inFront }, relay: relay,
            appSwitch: { [weak self] _, _, _ in
                self?.switches += 1
                return ("by the app switch", .finished)
            })
    }

    func testAReadyRelaysAnswerIsUsedInFrontOrNot() async {
        for inFront in [true, false] {
            let relay = StandInRelay(.ready, .answered(.init(text: "by the relay", ending: .finished)))
            let ended = await run(relay, inFront: inFront)
            XCTAssertEqual(ended.reply, "by the relay")
            XCTAssertEqual(ended.ending, .finished)
            XCTAssertEqual(switches, 0)
            XCTAssertEqual(relay.timeouts, [ShortcutRunner.relayAnswerTimeout])
        }
    }

    func testARelayedRunThatDidNotFinishReadsLikeAnyOther() async {
        let failed = await run(StandInRelay(.ready, .answered(.init(text: "x", ending: .failed(reason: "No note")))), inFront: true)
        XCTAssertEqual(failed.reply, ShortcutRunner.failureMessage(reason: "No note", toolName: "shortcut_example_read"))
        XCTAssertEqual(failed.ending, .failed)
        let cancelled = await run(StandInRelay(.ready, .answered(.init(text: "x", ending: .cancelled))), inFront: true)
        XCTAssertEqual(cancelled.reply, ShortcutRunner.cancelledMessage)
        XCTAssertEqual(cancelled.ending, .cancelled)
        XCTAssertEqual(switches, 0)
    }

    func testARelayThatIsNotReadyIsNotAsked() async {
        for standing in [ShortcutRelayStanding.notSetUp, .setUpNotTested] {
            let relay = StandInRelay(standing)
            let inFront = await run(relay, inFront: true)
            XCTAssertEqual(inFront.reply, "by the app switch")
            XCTAssertEqual(switches, 1)
            let behind = await run(relay, inFront: false)
            XCTAssertEqual(behind.reply, ShortcutRunner.notInForegroundMessage)
            XCTAssertEqual(behind.ending, .notRun)
            XCTAssertEqual(switches, 0)
            XCTAssertEqual(relay.timeouts, [])
        }
    }

    func testARunTheRelayNeverTookFallsBackOnlyInFront() async {
        let inFront = await run(StandInRelay(.ready), inFront: true)
        XCTAssertEqual(inFront.reply, "by the app switch")
        XCTAssertEqual(switches, 1)
        let behind = await run(StandInRelay(.ready), inFront: false)
        XCTAssertEqual(behind.reply, ShortcutRunner.relayNotTakenMessage)
        XCTAssertEqual(behind.ending, .notRun)
        XCTAssertEqual(switches, 0)
    }

    func testARunTheRelayTookIsRepeatedOnlyWhenThatIsHarmless() async {
        for (inFront, safe) in [(true, true), (true, false), (false, true), (false, false)] {
            let ended = await run(StandInRelay(.ready, .takenNoAnswer), inFront: inFront, safeToRepeat: safe)
            let repeated = inFront && safe
            XCTAssertEqual(switches, repeated ? 1 : 0, "in front \(inFront), safe \(safe)")
            XCTAssertEqual(ended.ending, repeated ? .finished : .noReply, "in front \(inFront), safe \(safe)")
            if !repeated {
                XCTAssertTrue(ended.reply.contains("within 10 seconds"))
                XCTAssertTrue(ended.reply.contains("Do not run it again"))
            }
        }
    }

    func testTheUnbuiltRelayIsTheDefaultAndTakesNothing() async {
        XCTAssertTrue(ShortcutRunner.relay is UnbuiltShortcutRelay)
        XCTAssertEqual(UnbuiltShortcutRelay().standing, .notSetUp)
        let answer = await UnbuiltShortcutRelay().run(shortcutName: "Avenkin Example Read", input: nil, timeout: 1)
        XCTAssertEqual(answer, .notTaken)
    }
}
