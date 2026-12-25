import Foundation
import XCTest
@testable import OpenGlasses

/// When a lost link to HeyCyan glasses is tried again: the decision by itself.
final class HeyCyanReconnectTests: XCTestCase {

    private typealias Conditions = HeyCyanReconnect.Conditions

    private let fine = Conditions(isInUse: true, isInForeground: true, bluetooth: .on)

    private func lost(_ reconnect: inout HeyCyanReconnect) -> HeyCyanReconnect.Action {
        reconnect.handle(.lost(mayRetry: true), in: fine)
    }

    /// Runs the timer an action set.
    private func fire(_ action: HeyCyanReconnect.Action, _ reconnect: inout HeyCyanReconnect,
                      in conditions: Conditions? = nil) -> HeyCyanReconnect.Action {
        guard case .wait(_, let token) = action else { return .nothing }
        return reconnect.handle(.timerFired(token: token), in: conditions ?? fine)
    }

    private func seconds(_ action: HeyCyanReconnect.Action) -> TimeInterval? {
        if case .wait(let seconds, _) = action { return seconds } else { return nil }
    }

    func testFiveTriesFurtherAndFurtherApartThenAPress() {
        var reconnect = HeyCyanReconnect()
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

    func testReadyStartsTheCountAgain() {
        var reconnect = HeyCyanReconnect()
        for _ in 0..<3 { _ = fire(lost(&reconnect), &reconnect) }
        XCTAssertEqual(reconnect.tries, 3)
        XCTAssertEqual(reconnect.handle(.ready, in: fine), .nothing)
        XCTAssertEqual(seconds(lost(&reconnect)), 2)
    }

    func testNothingIsTriedAfterTheWearerEndedIt() {
        var reconnect = HeyCyanReconnect()
        let action = lost(&reconnect)
        XCTAssertEqual(reconnect.handle(.ended, in: fine), .cancelTimer)
        XCTAssertEqual(fire(action, &reconnect), .nothing, "a timer that ran out all the same")
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
        XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .nothing)
    }

    func testNothingIsTriedForADeviceThatIsNotThisFamily() {
        var reconnect = HeyCyanReconnect()
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: false), in: fine), .nothing)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
        XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .nothing)
    }

    func testNothingIsTriedForGlassesThatAreNotInUse() {
        var idle = fine
        idle.isInUse = false
        var reconnect = HeyCyanReconnect()
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: true), in: idle), .nothing)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: idle), .nothing)
        var swapped = HeyCyanReconnect()
        XCTAssertEqual(fire(lost(&swapped), &swapped, in: idle), .nothing, "another family was chosen meanwhile")
    }

    func testAnOldTimerDoesNothing() {
        var reconnect = HeyCyanReconnect()
        let old = lost(&reconnect)
        _ = reconnect.handle(.connectAsked, in: fine)
        let new = lost(&reconnect)
        XCTAssertEqual(fire(old, &reconnect), .nothing)
        XCTAssertEqual(fire(new, &reconnect), .connect)
        XCTAssertEqual(fire(new, &reconnect), .nothing, "and each counts once")
    }

    func testBluetoothComingBackIsWorthOneTry() {
        for blocked in HeyCyanBluetoothState.allCases where blocked.isBlocked {
            var off = fine
            off.bluetooth = blocked
            var reconnect = HeyCyanReconnect()
            XCTAssertEqual(reconnect.handle(.lost(mayRetry: true), in: off), .nothing)
            XCTAssertEqual(reconnect.handle(.returnedToForeground, in: off), .nothing)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .connect)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: fine), .nothing, "it is under way")

            _ = lost(&reconnect)
            XCTAssertEqual(reconnect.handle(.bluetoothChanged, in: off), .cancelTimer)
        }
    }

    func testComingBackToTheForegroundIsWorthOneTry() {
        var away = fine
        away.isInForeground = false
        var reconnect = HeyCyanReconnect()
        _ = lost(&reconnect)
        XCTAssertEqual(reconnect.handle(.leftForeground, in: away), .cancelTimer)
        XCTAssertEqual(reconnect.handle(.lost(mayRetry: true), in: away), .nothing)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .connect)
        XCTAssertEqual(reconnect.handle(.returnedToForeground, in: fine), .nothing)
    }
}

#if !AVENKIN_PHONE_ONLY
/// The same, carried out by the session over a pretend pair of glasses.
@MainActor
final class HeyCyanSessionReconnectTests: XCTestCase {

    private let glasses = UUID()
    private var now: TimeInterval = 0
    private var isInUse = true
    private var isInForeground = true
    private var transport: RecordingHeyCyanTransport!
    private var timers: EvenManualTimers!
    private var session: HeyCyanGlassesSession!
    private var savedID: String?

    override func setUp() async throws {
        savedID = Config.heyCyanPeripheralID
        now = 0
        isInUse = true
        isInForeground = true
        transport = RecordingHeyCyanTransport()
        timers = EvenManualTimers()
        session = HeyCyanGlassesSession(
            transport: transport, clock: { [unowned self] in now }, autoTick: false,
            isInUse: { [unowned self] _ in isInUse }, isInForeground: { [unowned self] in isInForeground },
            schedule: timers.scheduler)
    }

    override func tearDown() async throws {
        Config.heyCyanPeripheralID = savedID
    }

    private func advance(by seconds: TimeInterval) {
        let end = now + seconds
        while now < end - 0.0001 {
            now = min(now + 0.05, end)
            session.tick()
        }
    }

    /// The glasses answer the connect that is under way.
    private func comeUp() {
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        advance(by: 1)
        XCTAssertEqual(session.phase, .ready)
    }

    private func connected() {
        session.connect(to: glasses)
        comeUp()
    }

    private func drop() { transport.onEvent?(.disconnected(reason: "link lost: 6")) }

    private var report: [String] { HeyCyanReport.lines(for: session.reportRecord(cameraIsTheseGlasses: true)) }

    func testALostLinkComesBackByItself() {
        connected()
        drop()
        XCTAssertEqual(session.lastConnect, .droppedAfterReady)
        XCTAssertEqual(timers.running, [2])
        timers.fire(2)
        XCTAssertEqual(transport.connects, [glasses, glasses])
        comeUp()
        XCTAssertTrue(report.contains("Connects pressed: 1; reconnects tried by the app: 1"))
        drop()
        XCTAssertEqual(timers.running, [2], "ready started the count again")
    }

    func testGlassesThatStayAwayAreTriedFiveTimes() {
        connected()
        drop()
        for (index, delay) in LinkReconnectDelays.seconds.enumerated() {
            XCTAssertEqual(timers.running, [delay])
            timers.fire(delay)
            XCTAssertEqual(session.phase, .connecting)
            // Some attempts fail, the others never answer.
            if index.isMultiple(of: 2) {
                transport.onEvent?(.disconnected(reason: "connect failed: 14"))
            } else {
                advance(by: HeyCyanSessionMachine.connectTimeout)
            }
            XCTAssertEqual(session.phase, .disconnected)
        }
        XCTAssertTrue(timers.running.isEmpty)
        XCTAssertEqual(transport.connects.count, 6)
        connected()
        XCTAssertEqual(transport.connects.count, 7, "a press still connects")
    }

    func testAPressWhileATryIsWaitingReplacesIt() {
        connected()
        drop()
        session.connect(to: glasses)
        XCTAssertTrue(timers.running.isEmpty)
        XCTAssertEqual(transport.connects.count, 2)
        XCTAssertTrue(report.contains("Connects pressed: 2; reconnects tried by the app: 0"))
    }

    func testDisconnectAndForgetEndTheTrying() {
        for end in [HeyCyanGlassesSession.disconnect, HeyCyanGlassesSession.forget] {
            connected()
            let connects = transport.connects.count
            drop()
            end(session)()
            XCTAssertTrue(timers.running.isEmpty)
            transport.onEvent?(.leftForeground)
            transport.onEvent?(.returnedToForeground)
            transport.onEvent?(.bluetooth(.off))
            transport.onEvent?(.bluetooth(.on))
            XCTAssertEqual(transport.connects.count, connects)
        }
    }

    func testTheWearersDisconnectIsNotALoss() {
        connected()
        session.disconnect()
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertEqual(session.lastConnect, .disconnectedByWearer)
        XCTAssertTrue(timers.running.isEmpty)
    }

    func testADeviceThatIsNotThisFamilyIsNotTriedAgain() {
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.serialServiceMissing)
        advance(by: HeyCyanSessionMachine.connectTimeout + 1)
        XCTAssertEqual(session.phase, .notThisFamily, "the time-out is over, and doesn't replace the answer")
        drop()
        XCTAssertEqual(session.lastConnect, .notThisFamily)
        XCTAssertTrue(timers.running.isEmpty)
        transport.onEvent?(.returnedToForeground)
        XCTAssertEqual(transport.connects.count, 1)
    }

    func testADeviceThatIsNotThisFamilyCanBeConnectedAgainByAPress() {
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.serialServiceMissing)
        session.connect(to: glasses)
        XCTAssertEqual(session.phase, .connecting)
        XCTAssertEqual(transport.connects.count, 2)
    }

    func testGlassesPickedAndNotConnectedYetAreLeftToThePairingScreen() {
        session.remember(glasses)
        session.connect(to: glasses)
        advance(by: HeyCyanSessionMachine.connectTimeout)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertTrue(timers.running.isEmpty)
        transport.onEvent?(.returnedToForeground)
        XCTAssertEqual(transport.connects.count, 1)

        connected()
        drop()
        XCTAssertEqual(timers.running, [2], "they have connected once")
    }

    func testPickingTheConnectedGlassesAgainChangesNothing() {
        connected()
        session.remember(glasses)
        session.connect(to: glasses)
        XCTAssertEqual(transport.connects.count, 1)
        drop()
        XCTAssertEqual(timers.running, [2])
    }

    func testGlassesThatAreNotTheChosenOnesAreNotTried() {
        isInUse = false
        connected()
        drop()
        XCTAssertTrue(timers.running.isEmpty)
    }

    func testAnotherFamilyChosenWhileATryWaits() {
        connected()
        drop()
        isInUse = false
        timers.fire(2)
        XCTAssertEqual(transport.connects.count, 1)
    }

    func testBluetoothSwitchedOffAndOn() {
        connected()
        transport.onEvent?(.bluetooth(.off))
        transport.onEvent?(.disconnected(reason: HeyCyanBluetoothState.off.linkDownReason))
        XCTAssertTrue(timers.running.isEmpty)
        transport.onEvent?(.bluetooth(.on))
        XCTAssertEqual(transport.connects.count, 2)
        transport.onEvent?(.bluetooth(.on))
        XCTAssertEqual(transport.connects.count, 2, "one attempt")
        comeUp()
    }

    func testAwayFromTheAppNothingIsTriedUntilItIsBack() {
        connected()
        drop()
        isInForeground = false
        transport.onEvent?(.leftForeground)
        XCTAssertTrue(timers.running.isEmpty)
        isInForeground = true
        transport.onEvent?(.returnedToForeground)
        XCTAssertEqual(transport.connects.count, 2)
        comeUp()
        transport.onEvent?(.leftForeground)
        transport.onEvent?(.returnedToForeground)
        XCTAssertEqual(transport.connects.count, 2, "nothing is lost, so nothing is tried")
    }

    func testAPhotoAndTheMicrophoneInFlightEndWithTheLink() async throws {
        connected()
        let photo = Task { () -> Error? in
            do { _ = try await session.capturePhoto(); return nil } catch { return error }
        }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertTrue(session.captureInProgress)
        drop()
        let error = await photo.value
        XCTAssertEqual(error as? HeyCyanCaptureError, .notConnected)
        XCTAssertFalse(session.captureInProgress)
        XCTAssertEqual(timers.running, [2], "and the link is tried again all the same")

        timers.fire(2)
        comeUp()
        // The failed photo may still turn up, which holds the microphone back for a moment.
        advance(by: 30)
        try session.startMicrophone()
        drop()
        XCTAssertFalse(session.microphoneOpen)
    }

    func testAnotherPairEndsTheOneThatIsConnected() async {
        connected()
        let photo = Task { () -> Error? in
            do { _ = try await session.capturePhoto(); return nil } catch { return error }
        }
        for _ in 0..<5 { await Task.yield() }
        let other = UUID()
        session.connect(to: other)
        let error = await photo.value
        XCTAssertEqual(error as? HeyCyanCaptureError, .notConnected)
        XCTAssertEqual(transport.disconnects, 1)
        XCTAssertEqual(transport.connects, [glasses, other])
        XCTAssertEqual(session.phase, .connecting)
        XCTAssertTrue(timers.running.isEmpty)
    }
}
#endif
