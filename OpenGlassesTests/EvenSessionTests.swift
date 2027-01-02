#if !AVENKIN_PHONE_ONLY
import Combine
import XCTest
@testable import OpenGlasses

/// The Even G2 session: the real machine between a pretend pair of glasses and hand-run timers.
@MainActor
final class EvenSessionTests: XCTestCase {

    /// Starts a show and keeps how it ended.
    private final class Show {
        private(set) var outcome: Result<Void, Error>?
        private var hasStarted = false
        private var task: Task<Void, Never>?

        @MainActor
        init(_ session: EvenSession, _ text: String?) {
            task = Task { @MainActor in
                // Nothing else runs on the main actor between here and the show's own wait.
                hasStarted = true
                do {
                    try await session.show(text)
                    outcome = .success(())
                } catch {
                    outcome = .failure(error)
                }
            }
        }

        /// Once this returns, the session has the text.
        @MainActor
        func started(file: StaticString = #filePath, line: UInt = #line) async {
            await EvenSessionBench.wait(until: "the show has started", file: file, line: line) { hasStarted }
        }

        @MainActor
        func ended(file: StaticString = #filePath, line: UInt = #line) async {
            await EvenSessionBench.wait(until: "the show has ended", file: file, line: line) { outcome != nil }
        }

        var succeeded: Bool { if case .success? = outcome { return true } else { return false } }
        var failure: EvenShowFailure? {
            if case .failure(let error)? = outcome { return error as? EvenShowFailure } else { return nil }
        }
    }

    // MARK: - Finding a pair

    func testAScanGathersTwoTemplesIntoOnePair() throws {
        let bench = EvenSessionBench(remembered: false)
        bench.session.startScan()
        XCTAssertTrue(bench.session.isScanning)
        bench.glasses.onEvent?(.sighted(peripheral: UUID(), name: "Someone's earbuds", manufacturerData: [1, 2]))
        XCTAssertEqual(bench.session.pairs, [])
        bench.glasses.appear([.right])
        XCTAssertEqual(bench.session.pairs.first?.missingSide, .left)
        bench.glasses.appear([.left])
        let pair = try XCTUnwrap(bench.session.pairs.first)
        XCTAssertEqual(bench.session.pairs.count, 1)
        XCTAssertTrue(pair.isComplete)
        XCTAssertEqual(pair.ending, "0042")

        bench.session.stopScan()
        XCTAssertFalse(bench.session.isScanning)
        bench.glasses.appear(serial: "TESTSERIAL9999")
        XCTAssertEqual(bench.session.pairs.count, 1, "nothing is added once the scan has stopped")
    }

    func testAScanTheAppLeftIsNoLongerRunning() {
        let bench = EvenSessionBench(remembered: false)
        bench.session.startScan()
        bench.glasses.onEvent?(.scanStopped)
        XCTAssertFalse(bench.session.isScanning)
    }

    func testPairingRemembersThePairAndTakesTheLeftTempleFirst() throws {
        let bench = EvenSessionBench(remembered: false)
        XCTAssertFalse(bench.session.connectRemembered(), "there is nothing to connect")
        XCTAssertFalse(bench.session.reading.hasChosenGlasses)
        bench.session.startScan()
        bench.glasses.appear()
        bench.glasses.silent[.left] = [.subscribe]
        bench.session.pair(try XCTUnwrap(bench.session.pairs.first))

        XCTAssertFalse(bench.session.isScanning)
        XCTAssertEqual(bench.saved, [EvenRememberedPair(left: bench.glasses.left, right: bench.glasses.right,
                                                        serialTail: "0042")], "the end of the serial, never the whole")
        XCTAssertTrue(bench.session.reading.hasChosenGlasses)
        XCTAssertEqual(bench.glasses.connects, ["connect left"], "the right waits for the left's pairing question")
        XCTAssertEqual(bench.timers.running, [EvenSessionMachine.firstPairingTimeout])

        bench.glasses.sayLate(.left, .subscribed, generation: 1)
        XCTAssertEqual(bench.glasses.connects, ["connect left", "connect right"])
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.glasses.peripherals, [.left: bench.glasses.left, .right: bench.glasses.right])
    }

    func testHalfAPairIsNotRemembered() throws {
        let bench = EvenSessionBench(remembered: false)
        bench.session.startScan()
        bench.glasses.appear([.left])
        bench.session.pair(try XCTUnwrap(bench.session.pairs.first))
        XCTAssertTrue(bench.saved.isEmpty)
        XCTAssertTrue(bench.glasses.connects.isEmpty)
    }

    func testOnceConnectedAPairIsNoLongerNew() throws {
        let bench = EvenSessionBench(remembered: false)
        bench.session.startScan()
        bench.glasses.appear()
        bench.session.pair(try XCTUnwrap(bench.session.pairs.first))
        XCTAssertEqual(bench.session.phase, .ready)
        bench.session.disconnect()
        bench.glasses.silent = [.left: [.connect], .right: [.connect]]
        bench.session.connectRemembered()
        XCTAssertEqual(bench.glasses.connects.suffix(2), ["connect left", "connect right"], "both at once now")
    }

    // MARK: - All the way

    func testAPairRememberedByTheOldScreenConnectsAndDraws() async {
        let bench = EvenSessionBench(remembered: true)
        XCTAssertEqual(bench.session.reading, EvenLinkReading(hasChosenGlasses: true, phase: .idle))
        XCTAssertTrue(bench.glasses.calls.isEmpty, "nothing touches Bluetooth until something is pressed")
        var readyCount = 0
        let watch = bench.session.ready.sink { readyCount += 1 }
        defer { watch.cancel() }

        XCTAssertTrue(bench.session.connectRemembered())
        XCTAssertEqual(bench.session.reading.phase, .ready)
        XCTAssertEqual(readyCount, 1)
        XCTAssertNil(bench.session.failure)
        XCTAssertEqual(bench.glasses.writes, ["left signIn", "right signIn", "right role", "right timeSync"])

        let show = Show(bench.session, "Hello")
        await show.ended()
        XCTAssertTrue(show.succeeded)
        XCTAssertEqual(bench.glasses.texts, ["Hello"])
        XCTAssertEqual(bench.glasses.writes.last, "right createPage")

        let clear = Show(bench.session, nil)
        await clear.ended()
        XCTAssertTrue(clear.succeeded)
        XCTAssertEqual(bench.glasses.writes.last, "right updateText")
        XCTAssertEqual(bench.glasses.texts, ["Hello", " "], "blanked, and the page is kept")
        bench.session.takePageDown()
        XCTAssertEqual(bench.glasses.writes.last, "right shutDownPage")
    }

    func testALongTextIsShownOnlyOnceAllOfItIsUp() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.glasses.silentKinds = ["updateText"]
        let text = String(repeating: "0123456789", count: 150)
        let show = Show(bench.session, text)
        await show.started()
        await bench.settle()
        XCTAssertEqual(bench.glasses.writes.suffix(2), ["right createPage", "right updateText"])
        XCTAssertNil(show.outcome, "the page holds only its first part")
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        await bench.settle()
        XCTAssertNil(show.outcome, "sent once more")
        bench.glasses.answerLast()
        await show.ended()
        XCTAssertTrue(show.succeeded)
    }

    /// Glasses that take every page and never its update: the text is given up, not the link.
    func testATextThatIsNeverAnsweredIsGivenUpAndTheLinkStays() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.glasses.silentKinds = ["updateText"]
        let show = Show(bench.session, String(repeating: "0123456789", count: 150))
        await show.started()
        for _ in 0..<6 {
            bench.timers.fire(EvenSessionMachine.stepTimeout)
            bench.timers.fire(EvenSessionMachine.pageGoneWindow)
        }
        await show.ended()
        XCTAssertEqual(show.failure, .notShown)
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.session.failure, EvenFailure(reason: .displayTimedOut, side: .right))
        XCTAssertEqual(bench.glasses.writes.filter { $0 == "right createPage" }.count, 3)
    }

    func testAShowDuringTheConnectWaitsForIt() async {
        let bench = EvenSessionBench(remembered: true)
        bench.glasses.silent[.right] = [.signIn]
        bench.session.connectRemembered()
        let show = Show(bench.session, "Hello")
        await show.started()
        await bench.settle()
        XCTAssertNil(show.outcome)
        XCTAssertEqual(bench.session.phase, .connecting)
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        await show.ended()
        XCTAssertEqual(show.failure, .notConnected)
        XCTAssertEqual(bench.session.phase, .oneSideConnected(missing: .right))

        // The other temple comes back: the text from before is not drawn late.
        bench.glasses.silent = [:]
        bench.session.connectRemembered()
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.glasses.texts, [])
    }

    func testTheLatestTextWins() async {
        let bench = EvenSessionBench(remembered: true)
        bench.glasses.silent[.right] = [.subscribe]
        bench.session.connectRemembered()
        let first = Show(bench.session, "First")
        await first.started()
        let second = Show(bench.session, "Second")
        await first.ended()
        await bench.settle()
        XCTAssertTrue(first.succeeded, "replaced before it was sent, which is not a failure")
        XCTAssertNil(second.outcome)
        bench.glasses.sayLate(.right, .subscribed, generation: 1)
        await second.ended()
        XCTAssertTrue(second.succeeded)
        XCTAssertEqual(bench.glasses.texts, ["Second"])
    }

    // MARK: - Failing to show

    func testShowWithNoLinkFailsAndConnectsNothing() async {
        let bench = EvenSessionBench(remembered: true)
        let show = Show(bench.session, "Hello")
        await show.ended()
        XCTAssertEqual(show.failure, .notConnected)
        let clear = Show(bench.session, nil)
        await clear.ended()
        XCTAssertTrue(clear.succeeded, "there is nothing up to take down")
        XCTAssertTrue(bench.glasses.calls.isEmpty)
    }

    func testARefusedTextFailsAndTheLinkStays() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.glasses.refusals = [.createPage: 3]
        let show = Show(bench.session, "Hello")
        await show.ended()
        XCTAssertEqual(show.failure, .notShown)
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.session.failure?.reason, .commandRefused)

        bench.glasses.refusals = [:]
        let again = Show(bench.session, "Hello again")
        await again.ended()
        XCTAssertTrue(again.succeeded)
    }

    func testAShowFailsWhenTheLinkDrops() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.glasses.silentKinds = ["createPage"]
        var losses = 0
        let watch = bench.session.lost.sink { losses += 1 }
        defer { watch.cancel() }
        let show = Show(bench.session, "Hello")
        await show.started()
        await bench.settle()
        XCTAssertNil(show.outcome)
        bench.glasses.drop(.left)
        await show.ended()
        XCTAssertEqual(show.failure, .notConnected)
        XCTAssertEqual(losses, 1)
        XCTAssertEqual(bench.session.reading.phase, .oneSideConnected(missing: .left))
        XCTAssertEqual(bench.session.failure, EvenFailure(reason: .linkDropped, side: .left))
    }

    /// A refused heartbeat takes the page away without a word about the text waiting behind it.
    func testATextWaitingBehindARefusedHeartbeatIsNotLeftWaiting() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        await Show(bench.session, "One").ended()
        bench.glasses.silentKinds = ["heartbeat"]
        bench.timers.fire(EvenHubCommands.heartbeatInterval)
        let next = Show(bench.session, "Two")
        await next.started()
        await bench.settle()
        XCTAssertNil(next.outcome, "one command at a time")
        bench.glasses.answerLast(result: 3)
        await next.ended()
        XCTAssertEqual(next.failure, .notShown)
        XCTAssertEqual(bench.session.phase, .ready)
        let after = Show(bench.session, "Three")
        await after.ended()
        XCTAssertTrue(after.succeeded)
        XCTAssertEqual(bench.glasses.texts, ["One", "Three"])
    }

    func testAPageTheGlassesCloseFailsTheTextOnItsWay() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        await Show(bench.session, "One").ended()
        bench.glasses.silentKinds = ["updateText"]
        let next = Show(bench.session, "Two")
        await next.started()
        bench.glasses.closePage(session: 500)
        await next.ended()
        XCTAssertEqual(next.failure, .notShown)
        XCTAssertEqual(bench.session.phase, .ready)
    }

    // MARK: - Input

    func testATempleTapIsReportedWhileAPageIsUp() async {
        let bench = EvenSessionBench(remembered: true)
        var heard: [EvenInput] = []
        let watch = bench.session.inputs.sink { heard.append($0) }
        defer { watch.cancel() }
        bench.session.connectRemembered()
        bench.glasses.tap(.left)
        XCTAssertNil(bench.session.lastInput, "no page, no input")
        await Show(bench.session, "Hello").ended()
        bench.glasses.tap(.left)
        bench.glasses.tap(.right)
        XCTAssertEqual(heard, [.click], "both temples told of the one tap")
        bench.glasses.tap(.left)
        XCTAssertEqual(heard, [.click, .click])
        XCTAssertEqual(bench.session.lastInput, .click)
    }

    // MARK: - Reconnecting, disconnecting, forgetting

    func testConnectWithOneTempleUpTriesOnlyTheOther() {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.glasses.drop(.left)
        XCTAssertEqual(bench.session.phase, .oneSideConnected(missing: .left))
        XCTAssertEqual(bench.glasses.connects.count, 2, "not the display in use, so nothing tries again")
        bench.session.connectRemembered()
        XCTAssertEqual(bench.glasses.connects, ["connect left", "connect right", "connect left"])
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.glasses.open, [.left: 2, .right: 1], "each link keeps its own attempt's number")
    }

    func testOldAttemptsEventsChangeNothing() {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        bench.session.disconnect()
        bench.session.connectRemembered()
        XCTAssertEqual(bench.session.phase, .ready)
        bench.glasses.sayLate(.right, .disconnected, generation: 1)
        XCTAssertEqual(bench.session.phase, .ready)
    }

    func testDisconnectDropsBothTemplesAndTheTimers() async {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        await Show(bench.session, "Hello").ended()
        XCTAssertEqual(bench.timers.running.sorted(),
                       [EvenHubCommands.heartbeatInterval, EvenSessionMachine.keepAliveInterval])
        bench.session.disconnect()
        XCTAssertEqual(bench.session.reading, EvenLinkReading(hasChosenGlasses: true, phase: .disconnected))
        XCTAssertNil(bench.session.failure, "the wearer's own wish is not a failure")
        XCTAssertTrue(bench.glasses.open.isEmpty)
        XCTAssertTrue(bench.timers.running.isEmpty)
    }

    func testForgetDisconnectsAndKeepsNothing() {
        let bench = EvenSessionBench(remembered: true, serialTail: "0042")
        bench.session.connectRemembered()
        bench.session.forget()
        XCTAssertTrue(bench.glasses.open.isEmpty)
        XCTAssertEqual(bench.saved, [nil])
        XCTAssertNil(bench.session.remembered)
        XCTAssertFalse(bench.session.reading.hasChosenGlasses)
        XCTAssertFalse(bench.session.connectRemembered())
    }

    func testPickingAnotherPairLeavesTheFirst() {
        let bench = EvenSessionBench(remembered: true)
        bench.session.connectRemembered()
        let other = EvenFoundPair(serial: "TESTSERIAL9999", left: UUID(), right: UUID())
        bench.session.pair(other)
        XCTAssertEqual(bench.glasses.peripherals, [.left: other.left, .right: other.right])
        XCTAssertEqual(bench.session.remembered?.serialTail, "9999")
        XCTAssertEqual(bench.session.phase, .ready)
    }

    // MARK: - Waiting for ready

    func testWaitingForReadyEndsWhenTheAttemptDoes() async {
        let bench = EvenSessionBench(remembered: true)
        do {
            try await bench.session.waitUntilReady()
            XCTFail("nothing is connecting")
        } catch { XCTAssertEqual(error as? EvenShowFailure, .notConnected) }

        bench.glasses.silent = [.left: [.connect], .right: [.connect]]
        bench.session.connectRemembered()
        var hasStarted = false
        var ended: EvenShowFailure?
        let wait = Task { @MainActor in
            hasStarted = true
            do { try await bench.session.waitUntilReady() } catch { ended = error as? EvenShowFailure }
        }
        await EvenSessionBench.wait(until: "the wait has started") { hasStarted }
        await bench.settle()
        XCTAssertNil(ended)
        bench.timers.fire(EvenSessionMachine.connectTimeout)
        await wait.value
        XCTAssertEqual(ended, .notConnected)
        XCTAssertEqual(bench.session.failure?.reason, .connectTimedOut)
    }

    // MARK: - Bluetooth, the write type and the report

    func testBluetoothOffIsSaidAndEndsTheAttemptAtOnce() {
        let bench = EvenSessionBench(remembered: true)
        XCTAssertEqual(bench.session.bluetooth, .notAsked)
        bench.glasses.bluetooth = .off
        bench.session.connectRemembered()
        XCTAssertEqual(bench.session.bluetooth, .off)
        XCTAssertTrue(bench.session.bluetooth.isBlocked)
        XCTAssertEqual(bench.session.phase, .disconnected)
        XCTAssertEqual(bench.session.failure?.reason, .couldNotConnect)
        XCTAssertTrue(bench.timers.running.isEmpty)
        XCTAssertTrue(EvenReport.lines(for: bench.session.reportRecord).contains("Bluetooth: off"))
    }

    func testTheReportSaysHowEachTempleIsWrittenTo() {
        let bench = EvenSessionBench(remembered: true)
        bench.glasses.writeType = .withoutResponse
        bench.session.connectRemembered()
        XCTAssertEqual(bench.session.writeTypes, [.left: .withoutResponse, .right: .withoutResponse])
        let lines = EvenReport.lines(for: bench.session.reportRecord)
        XCTAssertTrue(lines.contains(
            "Right temple: signedIn; sign-in: signedIn; write length: 244 bytes; write type: withoutResponse"))
    }

    func testTheLogAndTheReportHoldNoTextOrIdentifier() async throws {
        let bench = EvenSessionBench(remembered: false)
        bench.session.startScan()
        bench.glasses.appear()
        bench.session.pair(try XCTUnwrap(bench.session.pairs.first))
        await Show(bench.session, "SECRETWORDS1234").ended()
        let lines = EvenReport.lines(for: bench.session.reportRecord)
        XCTAssertGreaterThan(lines.count, 20)
        let secret = EvenFrameLog.hex(Array("SECRET".utf8))
        for line in lines + bench.session.log.entries.map(\.text) {
            XCTAssertFalse(line.contains(secret) || line.contains("SECRET"), line)
            XCTAssertFalse(line.contains("TESTSERIAL") || line.contains("0042"), line)
            XCTAssertFalse(EvenReport.holdsIdentifier(line), line)
        }
        bench.session.clearLog()
        XCTAssertTrue(bench.session.log.entries.isEmpty)
    }
}
#endif
