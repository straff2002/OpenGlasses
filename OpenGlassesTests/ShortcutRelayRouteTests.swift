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

    private func run(_ relay: any ShortcutRelay, inFront: Bool) async
        -> ShortcutRunner.Run {
        switches = 0
        return await ShortcutRunner.runToEnding(
            shortcutName: "Avenkin Example Read", input: "{}", toolName: "shortcut_example_read",
            isAppActive: { inFront }, relay: relay,
            appSwitch: { [weak self] _, _, _ in
                self?.switches += 1
                return ShortcutRunner.Run(reply: "by the app switch", ending: .finished)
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
        XCTAssertEqual(failed.reason, "No note")
        let cancelled = await run(StandInRelay(.ready, .answered(.init(text: "x", ending: .cancelled))), inFront: true)
        XCTAssertEqual(cancelled.reply, ShortcutRunner.cancelledMessage)
        XCTAssertEqual(cancelled.ending, .cancelled)
        XCTAssertNil(cancelled.reason)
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

    /// Not even a read: a run must never happen twice.
    func testARunTheRelayTookIsNeverStartedAgain() async {
        for inFront in [true, false] {
            let ended = await run(StandInRelay(.ready, .takenNoAnswer), inFront: inFront)
            XCTAssertEqual(switches, 0, "in front \(inFront)")
            XCTAssertEqual(ended.ending, .noReply, "in front \(inFront)")
            XCTAssertTrue(ended.reply.contains("within 20 seconds"))
            XCTAssertTrue(ended.reply.contains("Do not run it again"))
        }
    }

    func testACallCancelledWhileTheRelayWaitedOpensNothing() async {
        let ended = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await self.run(StandInRelay(.ready), inFront: true)
        }.value
        XCTAssertEqual(ended.ending, .notRun)
        XCTAssertEqual(switches, 0)
    }

    /// What the runner says has to come before the router stops waiting.
    func testAToolWaitsLongerThanTheLongestRun() {
        let longest = AutomationShortcutRelay.collectTimeout + ShortcutRunner.callbackTimeout
        XCTAssertGreaterThanOrEqual(ShortcutRunner.longestRun, longest)
        XCTAssertGreaterThanOrEqual(ShortcutRunner.longestRun, ShortcutRunner.relayAnswerTimeout)
        XCTAssertGreaterThan(ShortcutEntryEffect.runTimeout, ShortcutRunner.longestRun)
        XCTAssertLessThan(AutomationShortcutRelay.collectTimeout, ShortcutRunner.relayAnswerTimeout)
        func custom(_ action: CustomToolDefinition.ActionType) -> ToolExecutionSemantics {
            CustomToolWrapper(definition: CustomToolDefinition(
                id: "t", name: "example", description: "Example", parameters: [], actionType: action,
                shortcutName: "Example", urlTemplate: nil)).executionSemantics
        }
        for semantics in [SiriShortcutsTool().executionSemantics, custom(.shortcut)] {
            XCTAssertGreaterThan(semantics.timeout.resolved(default: 0), ShortcutRunner.longestRun)
        }
        XCTAssertEqual(custom(.urlScheme), .conservativeDefault)
        XCTAssertEqual(custom(.shortcut).effect, ToolExecutionSemantics.conservativeDefault.effect)
    }

    func testTheRelayTheAppUsesIsTheWearersAndAChecksIsNone() async {
        XCTAssertTrue(ShortcutRunner.relay is AutomationShortcutRelay)
        XCTAssertEqual(NoShortcutRelay().standing, .notSetUp)
        let answer = await NoShortcutRelay().run(shortcutName: "Avenkin Example Read", input: nil, timeout: 1)
        XCTAssertEqual(answer, .notTaken)
    }
}
