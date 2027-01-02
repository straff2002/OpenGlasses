import XCTest
@testable import OpenGlasses

/// When a lost Even G2 link is tried again: the decision by itself.
final class EvenReconnectTests: XCTestCase {

    private typealias Conditions = EvenReconnect.Conditions

    private let fine = Conditions(isInUse: true, bluetooth: .ready)

    private func lost(_ reconnect: inout EvenReconnect) -> EvenReconnect.Action {
        reconnect.handle(.lost(mayRetry: true), in: fine)
    }

    /// Runs the timer an action set.
    private func fire(_ action: EvenReconnect.Action, _ reconnect: inout EvenReconnect,
                      in conditions: Conditions? = nil) -> EvenReconnect.Action {
        guard case .wait(_, let token) = action else { return .nothing }
        return reconnect.handle(.timerFired(token: token), in: conditions ?? fine)
    }

    private func seconds(_ action: EvenReconnect.Action) -> TimeInterval? {
        if case .wait(let seconds, _) = action { return seconds } else { return nil }
    }

    func testFiveTriesFurtherAndFurtherApartThenAPress() {
        var reconnect = EvenReconnect()
        var waits: [TimeInterval] = []
        for _ in 0..<5 {
            let action = lost(&reconnect)
            waits.append(seconds(action) ?? -1)
            XCTAssertEqual(fire(action, &reconnect), .connect)
        }
        XCTAssertEqual(waits, [2, 5, 15, 30, 60])
        XCTAssertEqual(lost(&reconnect), .nothing, "the fifth failed too")
        _ = reconnect.handle(.connectAsked, in: fine)
        XCTAssertEqual(seconds(lost(&reconnect)), 2, "a press starts again")
    }

    func testTheRingWaitsTheSame() {
        XCTAssertEqual(EvenReconnect.delays, RingReconnectPolicy.delays)
    }

    func testReadyStartsTheCountAgain() {
        var reconnect = EvenReconnect()
        for _ in 0..<3 { _ = fire(lost(&reconnect), &reconnect) }
        XCTAssertEqual(reconnect.tries, 3)
        XCTAssertEqual(reconnect.handle(.ready, in: fine), .nothing)
        XCTAssertEqual(seconds(lost(&reconnect)), 2)
    }

    func testTheSecondTempleGoingChangesNothing() {
        var reconnect = EvenReconnect()
        let first = lost(&reconnect)
        XCTAssertEqual(lost(&reconnect), .nothing)
        XCTAssertEqual(fire(first, &reconnect), .connect)
        XCTAssertEqual(reconnect.tries, 1)
    }

    func testNothingIsTriedAfterTheWearerEndedIt() {
        var reconnect = EvenReconnect()
        let action = lost(&reconnect)
        XCTAssertEqual(reconnect.handle(.ended, in: fine), .cancelTimer)
        XCTAssertEqual(fire(action, &reconnect), .nothing, "a timer that ran out all the same")
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
        XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .nothing)
    }

    func testNothingIsTriedAfterARefusal() {
        var reconnect = EvenReconnect()
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: false), in: fine), .nothing)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
        _ = lost(&reconnect)
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: false), in: fine), .cancelTimer)
    }

    func testNothingIsTriedForAPairThatIsNotInUse() {
        var reconnect = EvenReconnect()
        var idle = fine
        idle.isInUse = false
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: true), in: idle), .nothing)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: idle), .nothing)
        var swapped = EvenReconnect()
        XCTAssertEqual(fire(lost(&swapped), &swapped, in: idle), .nothing, "another display was chosen meanwhile")
    }

    func testAnOldTimerDoesNothing() {
        var reconnect = EvenReconnect()
        let old = lost(&reconnect)
        _ = reconnect.handle(.connectAsked, in: fine)
        let new = lost(&reconnect)
        XCTAssertEqual(fire(old, &reconnect), .nothing)
        XCTAssertEqual(fire(new, &reconnect), .connect)
        XCTAssertEqual(fire(new, &reconnect), .nothing, "and each counts once")
    }

    func testBluetoothComingBackIsWorthOneTry() {
        for blocked in [EvenBluetoothState.off, .notAllowed] {
            var off = fine
            off.bluetooth = blocked
            var reconnect = EvenReconnect()
            XCTAssertEqual(reconnect.handle(.lost(mayRetry: true), in: off), .nothing)
            XCTAssertEqual(reconnect.handle(.returnedToForeground, in: off), .nothing)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .connect)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .nothing, "it is under way")

            _ = lost(&reconnect)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: off), .cancelTimer)
        }
    }

    func testComingBackToTheForegroundIsWorthOneTry() {
        var reconnect = EvenReconnect()
        let waiting = lost(&reconnect)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .connect, "without waiting for the timer")
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
        XCTAssertEqual(fire(waiting, &reconnect), .nothing, "and the timer it replaced does nothing")

        var spent = EvenReconnect()
        for _ in 0..<5 { _ = fire(lost(&spent), &spent) }
        _ = lost(&spent)
        XCTAssertEqual(spent.handle(.returnedToForeground, in: fine), .connect, "the five are spent; this is its own")
        XCTAssertEqual(lost(&spent), .nothing, "and it is the only one")
    }

    func testWhichTroubleMayPass() {
        let answers: Set<EvenFailure.Reason> = [.serviceMissing, .subscribeFailed, .signInRefused, .commandRefused]
        for reason in EvenFailure.Reason.allCases {
            XCTAssertEqual(reason.mayPass, !answers.contains(reason), reason.rawValue)
        }
    }
}

#if !AVENKIN_PHONE_ONLY
/// The same, carried out by the session over a pretend pair of glasses.
@MainActor
final class EvenSessionReconnectTests: XCTestCase {

    private func connected() -> EvenSessionBench {
        let bench = EvenSessionBench(remembered: true)
        bench.isDisplayInUse = true
        bench.session.connectRemembered()
        return bench
    }

    func testALostTempleComesBackByItself() {
        let bench = connected()
        bench.glasses.drop(.left)
        XCTAssertEqual(bench.session.phase, .oneSideConnected(missing: .left))
        XCTAssertEqual(bench.timers.running, [2])
        bench.timers.fire(2)
        XCTAssertEqual(bench.glasses.connects, ["connect left", "connect right", "connect left"])
        XCTAssertEqual(bench.session.phase, .ready)
        let lines = EvenReport.lines(for: bench.session.reportRecord)
        XCTAssertTrue(lines.contains("Reconnects tried by the app: 1"))
        XCTAssertTrue(lines.contains { $0.contains("connects pressed: 1;") })
        bench.glasses.drop(.right)
        XCTAssertEqual(bench.timers.running, [2], "ready started the count again")
    }

    func testAPairThatStaysAwayIsTriedFiveTimes() {
        let bench = connected()
        bench.glasses.silent = [.left: [.connect], .right: [.signIn]]
        bench.glasses.drop(.left)
        bench.glasses.drop(.right)
        for delay in LinkReconnectDelays.seconds {
            XCTAssertEqual(bench.timers.running, [delay])
            bench.timers.fire(delay)
            XCTAssertEqual(bench.session.phase, .connecting)
            bench.timers.fire(EvenSessionMachine.stepTimeout)
            bench.timers.fire(EvenSessionMachine.connectTimeout)
            XCTAssertEqual(bench.session.phase, .disconnected)
        }
        XCTAssertTrue(bench.timers.running.isEmpty)
        XCTAssertEqual(bench.glasses.connects.count, 2 + 2 * 5)
        bench.glasses.silent = [:]
        bench.session.connectRemembered()
        XCTAssertEqual(bench.session.phase, .ready)
    }

    /// Nothing says whether the app is on screen: with the phone locked a lost link is tried all the same.
    func testAWholePairComesBackWithoutTheApp() {
        let bench = connected()
        bench.glasses.drop(.left)
        bench.glasses.drop(.right)
        bench.timers.fire(2)
        XCTAssertEqual(bench.session.phase, .ready)
        bench.timers.fire(EvenSessionMachine.keepAliveInterval)
        XCTAssertEqual(bench.glasses.writes.suffix(2), ["left heartbeat", "right heartbeat"])
    }

    func testAPageThatStopsAnsweringIsConnectedAgain() async {
        let bench = connected()
        bench.glasses.silentKinds = ["createPage"]
        let show = Task { @MainActor in try? await bench.session.show("Hello") }
        await EvenSessionBench.wait(until: "the page is sent") { bench.glasses.writes.last == "right createPage" }
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        await show.value
        XCTAssertEqual(bench.session.failure?.reason, .displayTimedOut)
        bench.timers.fire(2)
        XCTAssertEqual(bench.session.phase, .ready)
    }

    func testDisconnectAndForgetEndTheTrying() {
        for end in [EvenSession.disconnect, EvenSession.forget] {
            let bench = connected()
            bench.glasses.drop(.left)
            end(bench.session)()
            XCTAssertTrue(bench.timers.running.isEmpty)
            bench.returnToForeground()
            XCTAssertEqual(bench.glasses.connects.count, 2)
        }
    }

    func testARefusedSignInIsNotTriedAgain() {
        let bench = EvenSessionBench(remembered: true)
        bench.isDisplayInUse = true
        bench.glasses.silent = [.left: [.signIn], .right: [.signIn]]
        bench.session.connectRemembered()
        // The left temple's sign-in is the first thing sent.
        let sequence = bench.glasses.packets.first.flatMap { EvenPacket.decode($0) }?.sequence ?? 0
        bench.glasses.sayLate(.left, .received(EvenFixture.refusal(service: EvenService.deviceSettings, sequence: sequence,
                                                                   code: 2)), generation: 1)
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        XCTAssertEqual(bench.session.phase, .disconnected)
        XCTAssertEqual(bench.session.failure, EvenFailure(reason: .signInTimedOut, side: .right), "the last thing said")
        XCTAssertTrue(bench.timers.running.isEmpty)
    }

    func testBluetoothSwitchedOffAndOn() {
        let bench = connected()
        bench.glasses.turnBluetooth(.off)
        bench.glasses.drop(.left)
        bench.glasses.drop(.right)
        XCTAssertTrue(bench.timers.running.isEmpty)
        bench.glasses.turnBluetooth(.ready)
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertEqual(bench.glasses.connects.count, 4)
    }

    func testComingBackToTheAppTriesAtOnce() {
        let bench = connected()
        bench.glasses.drop(.left)
        XCTAssertEqual(bench.timers.running, [2])
        bench.returnToForeground()
        XCTAssertEqual(bench.session.phase, .ready)
        XCTAssertFalse(bench.timers.running.contains(2))
        bench.returnToForeground()
        XCTAssertEqual(bench.glasses.connects.count, 3, "nothing is lost, so nothing is tried")
    }

    /// iOS may be asking its pairing question, and the pairing screen has its own button.
    func testAPairThatHasNeverConnectedIsLeftToThePairingScreen() throws {
        let bench = EvenSessionBench(remembered: false)
        bench.isDisplayInUse = true
        bench.glasses.silent = [.left: [.signIn], .right: [.signIn]]
        bench.session.startScan()
        bench.glasses.appear()
        bench.session.pair(try XCTUnwrap(bench.session.pairs.first))
        bench.timers.fire(EvenSessionMachine.stepTimeout)
        XCTAssertEqual(bench.session.phase, .disconnected)
        XCTAssertTrue(bench.timers.running.isEmpty)
    }

    func testTheReportSaysWhatTheScanCouldNotSee() {
        let bench = EvenSessionBench(remembered: false)
        bench.glasses.heldByOthers = 2
        bench.session.startScan()
        let lines = EvenReport.lines(for: bench.session.reportRecord)
        XCTAssertTrue(lines.contains { $0.contains("outside this app") && $0.contains("started: 2,") })
        XCTAssertTrue(bench.session.pairs.isEmpty, "counted, never offered")
    }
}
#endif
