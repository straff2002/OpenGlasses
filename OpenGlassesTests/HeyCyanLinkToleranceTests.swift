import Foundation
import XCTest
@testable import OpenGlasses

/// The link slot: whose goodbye counts, and when a new link may open.
final class HeyCyanLinkSlotTests: XCTestCase {

    private let glasses = UUID()
    private let others = UUID()

    private func holding() -> HeyCyanLinkSlot {
        var slot = HeyCyanLinkSlot()
        slot.ask(for: glasses)
        XCTAssertEqual(slot.open(), glasses)
        XCTAssertNil(slot.open(), "opened once")
        return slot
    }

    func testOnlyTheCurrentGlassesCanSayGoodbye() {
        var slot = holding()
        XCTAssertEqual(slot.goodbye(from: others), .stranger)
        XCTAssertTrue(slot.isFor(glasses))
        XCTAssertEqual(slot.goodbye(from: glasses), .current)
        XCTAssertFalse(slot.isInUse)
        XCTAssertEqual(slot.goodbye(from: glasses), .stranger, "with nothing held, nobody's goodbye counts")
    }

    func testAQuickReconnectWaitsForTheOldGoodbye() {
        var slot = holding()
        slot.letGo(wasConnected: true)
        slot.ask(for: glasses)
        XCTAssertNil(slot.open())
        XCTAssertEqual(slot.goodbye(from: glasses), .previous)
        XCTAssertEqual(slot.open(), glasses)
        XCTAssertEqual(slot.goodbye(from: glasses), .current)
    }

    func testOtherGlassesNeedNotWait() {
        var slot = holding()
        slot.letGo(wasConnected: true)
        slot.ask(for: others)
        XCTAssertEqual(slot.open(), others)
        XCTAssertEqual(slot.goodbye(from: glasses), .previous)
        XCTAssertTrue(slot.isFor(others))
    }

    func testAGoodbyeThatNeverComesIsWaitedForOnce() {
        var slot = holding()
        slot.letGo(wasConnected: true)
        slot.ask(for: glasses)
        slot.letGo(wasConnected: false) // the connect timed out
        slot.ask(for: glasses)
        XCTAssertEqual(slot.open(), glasses)
    }

    func testALinkThatNeverCameUpOwesNoGoodbye() {
        var slot = holding()
        slot.letGo(wasConnected: false)
        slot.ask(for: glasses)
        XCTAssertEqual(slot.open(), glasses)
    }

    func testTheRadioGoingClearsEverything() {
        var slot = holding()
        slot.letGo(wasConnected: true)
        slot.radioLost()
        slot.ask(for: glasses)
        XCTAssertEqual(slot.open(), glasses)
    }
}

/// The connect time-out and the count of opening requests answered, on the machine by itself.
final class HeyCyanMachineToleranceTests: XCTestCase {

    private let limit = HeyCyanSessionMachine.connectTimeout

    func testAConnectTimesOutFromTheRequestWhateverHoldsItUp() {
        for linkUp in [false, true] {
            var machine = HeyCyanSessionMachine()
            _ = machine.handle(.connectRequested, at: 100)
            if linkUp { _ = machine.handle(.linkConnected, at: 101) }
            XCTAssertEqual(machine.handle(.tick, at: 100 + limit - 0.1), [])
            XCTAssertEqual(machine.handle(.tick, at: 100 + limit), [.connectTimedOut])
            XCTAssertEqual(machine.handle(.tick, at: 100 + limit + 1), [], "said once")
        }
    }

    func testALinkThatOpenedOrEndedDoesNotTimeOut() {
        let ends: [HeyCyanSessionMachine.Input] = [.serialChannelReady, .serialServiceMissing, .disconnected]
        for end in ends {
            var machine = HeyCyanSessionMachine()
            _ = machine.handle(.connectRequested, at: 0)
            _ = machine.handle(.linkConnected, at: 1)
            _ = machine.handle(end, at: 5)
            for time in stride(from: 5.0, through: limit * 2, by: 0.2) {
                XCTAssertFalse(machine.handle(.tick, at: time).contains(.connectTimedOut), "\(end)")
            }
        }
    }

    private func opened() -> HeyCyanSessionMachine {
        var machine = HeyCyanSessionMachine()
        _ = machine.handle(.connectRequested, at: 0)
        _ = machine.handle(.linkConnected, at: 1)
        _ = machine.handle(.serialChannelReady, at: 5)
        for step in 1...6 { _ = machine.handle(.tick, at: 5 + Double(step) * 0.2) }
        XCTAssertTrue(machine.isReady, "answered or not")
        XCTAssertEqual(machine.openingSent.count, 5)
        return machine
    }

    func testSilentGlassesAnswerNothing() {
        var machine = opened()
        _ = machine.handle(.notification(.heartbeatAcknowledged), at: 7)
        _ = machine.handle(.notification(.event(.photoTaken(raw: [0x02]))), at: 7)
        XCTAssertTrue(machine.openingAnswered.isEmpty)
    }

    func testAnyReplyToAnOpeningRequestCountsOnce() {
        var machine = opened()
        _ = machine.handle(.notification(.battery(HeyCyanBattery(level: 80, isCharging: false))), at: 7)
        _ = machine.handle(.notification(.battery(HeyCyanBattery(level: 79, isCharging: false))), at: 8)
        XCTAssertEqual(machine.openingAnswered, [.battery])
        _ = machine.handle(.notification(.control(.locked)), at: 8)
        XCTAssertEqual(machine.openingAnswered, [.battery, .mediaCounts], "a refusal is an answer")
        _ = machine.handle(.notification(.timeSyncAcknowledged), at: 8)
        _ = machine.handle(.notification(.malformed(opcode: CaptureCommand.versionOpcode, payload: [0x01])), at: 8)
        _ = machine.handle(.notification(.malformed(opcode: CaptureCommand.capabilityOpcode, payload: [])), at: 8)
        XCTAssertEqual(machine.openingAnswered.count, 5, "too short to read, but the glasses talk")

        _ = machine.handle(.disconnected, at: 9)
        XCTAssertEqual(machine.openingAnswered.count, 5, "a report is made after the link has gone")
        _ = machine.handle(.connectRequested, at: 10)
        _ = machine.handle(.serialChannelReady, at: 11)
        XCTAssertEqual(machine.openingSent, [.version])
        XCTAssertTrue(machine.openingAnswered.isEmpty)
    }

    func testAReplyToARequestNotSentYetIsNotAnAnswer() {
        var machine = HeyCyanSessionMachine()
        _ = machine.handle(.connectRequested, at: 0)
        _ = machine.handle(.linkConnected, at: 0)
        _ = machine.handle(.serialChannelReady, at: 0)
        _ = machine.handle(.notification(.event(.battery(level: 50, isCharging: nil))), at: 0)
        _ = machine.handle(.notification(.battery(HeyCyanBattery(level: 50, isCharging: nil))), at: 0)
        XCTAssertTrue(machine.openingAnswered.isEmpty)
    }
}

#if !AVENKIN_PHONE_ONLY
/// A transport that keeps CoreBluetooth's hours: an old link's goodbye comes later, for the same glasses
/// as the new link. It uses the slot the real transport uses.
@MainActor
private final class LateGoodbyeTransport: HeyCyanTransport {
    var onEvent: ((HeyCyanTransportEvent) -> Void)?
    var onNotify: (([UInt8]) -> Void)?
    private var slot = HeyCyanLinkSlot()
    private(set) var opened = 0

    func connect(peripheralID: UUID) {
        guard !slot.isFor(peripheralID) else { return }
        slot.ask(for: peripheralID)
        onEvent?(.connecting)
        open()
    }

    func disconnect() { slot.letGo(wasConnected: true) }
    func write(frame: [UInt8]) {}

    private func open() {
        guard slot.open() != nil else { return }
        opened += 1
        onEvent?(.connected)
    }

    func sayGoodbye(_ id: UUID) {
        switch slot.goodbye(from: id) {
        case .current: onEvent?(.disconnected(reason: "link lost: 6"))
        case .previous: open()
        case .stranger: break
        }
    }
}

/// The session over a transport that tells it about Bluetooth, failed writes and late goodbyes.
@MainActor
final class HeyCyanLinkToleranceTests: XCTestCase {

    private let glasses = UUID()
    private var now: TimeInterval = 0
    private var transport: RecordingHeyCyanTransport!
    private var session: HeyCyanGlassesSession!

    override func setUp() async throws {
        now = 0
        transport = RecordingHeyCyanTransport()
        session = makeSession(transport)
    }

    private func makeSession(_ transport: HeyCyanTransport) -> HeyCyanGlassesSession {
        HeyCyanGlassesSession(transport: transport, clock: { [unowned self] in now }, autoTick: false)
    }

    private func advance(by seconds: TimeInterval) {
        let end = now + seconds
        while now < end - 0.0001 {
            now = min(now + 0.05, end)
            session.tick()
        }
    }

    private func connected() {
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withResponse, maximumWriteLength: 244))
        advance(by: 1)
    }

    private var report: [String] { HeyCyanReport.lines(for: session.reportRecord(cameraIsTheseGlasses: true)) }

    // MARK: Bluetooth

    func testBluetoothIsReadWhileIdleConnectingAndReady() {
        for state in HeyCyanBluetoothState.allCases {
            for phase in [HeyCyanLinkPhase.idle, .connecting, .ready] {
                transport = RecordingHeyCyanTransport()
                session = makeSession(transport)
                if phase == .connecting { session.connect(to: glasses) }
                if phase == .ready { connected() }
                XCTAssertEqual(session.phase, phase)
                transport.onEvent?(.bluetooth(state))
                // As the transport does when the radio goes with a link up or asked for.
                if state.isBlocked, phase != .idle {
                    transport.onEvent?(.disconnected(reason: state.linkDownReason))
                }
                let label = "\(state.rawValue), \(phase.rawValue)"
                XCTAssertEqual(session.bluetooth, state, label)
                XCTAssertEqual(session.linkReading.bluetooth, state, label)
                XCTAssertEqual(session.phase, state.isBlocked && phase != .idle ? .disconnected : phase, label)
                XCTAssertTrue(report.contains("Bluetooth: \(state.rawValue)"), label)
                if state.isBlocked, phase != .idle {
                    XCTAssertTrue(report.contains { $0.hasSuffix("link down: " + state.linkDownReason) }, label)
                }
            }
        }
    }

    // MARK: The connect time-out

    func testAConnectWaitingForBluetoothTimesOut() {
        session.connect(to: glasses)
        advance(by: HeyCyanSessionMachine.connectTimeout - 1)
        XCTAssertEqual(session.phase, .connecting)
        advance(by: 1.1)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertEqual(session.lastConnect, .droppedBeforeReady)
        XCTAssertEqual(transport.disconnects, 1, "the attempt is dropped")
        XCTAssertTrue(report.contains { $0.hasSuffix("link down: connect timed out") })
        session.connect(to: glasses)
        XCTAssertEqual(transport.connects.count, 2)
    }

    // MARK: Goodbyes

    func testAWearersDisconnectEndsInTheRightState() {
        let late = LateGoodbyeTransport()
        session = makeSession(late)
        session.connect(to: glasses)
        XCTAssertEqual(session.phase, .discovering)
        session.disconnect()
        late.sayGoodbye(glasses)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertEqual(session.lastConnect, .disconnectedByWearer)
    }

    func testALateGoodbyeAfterAQuickReconnectChangesNothing() {
        let late = LateGoodbyeTransport()
        session = makeSession(late)
        session.connect(to: glasses)
        session.disconnect()
        session.connect(to: glasses)
        XCTAssertEqual(session.phase, .connecting, "it waits for the old link to finish")
        late.sayGoodbye(glasses)
        XCTAssertEqual(session.phase, .discovering)
        XCTAssertEqual(late.opened, 2)
        late.sayGoodbye(UUID())
        XCTAssertEqual(session.phase, .discovering, "a stranger's goodbye")
        late.sayGoodbye(glasses)
        XCTAssertEqual(session.phase, .disconnected, "and its own still counts")
    }

    // MARK: The report

    func testFailedWritesAreCountedWithTheLastCode() {
        connected()
        XCTAssertTrue(report.contains("Failed writes: 0"))
        transport.onEvent?(.writeFailed(code: 3))
        transport.onEvent?(.writeFailed(code: 14))
        XCTAssertTrue(report.contains("Failed writes: 2, last error 14"))
        XCTAssertEqual(session.phase, .ready, "a failed write doesn't end the link")
    }

    func testTheReportSaysHowManyOpeningRequestsWereAnswered() {
        XCTAssertTrue(report.contains("Opening requests answered: none sent"))
        connected()
        XCTAssertTrue(report.contains("Opening requests answered: 0 of 5"))
        transport.reply(0x42, [0x55, 0x01])
        transport.reply(0x41, [0x03])
        XCTAssertTrue(report.contains("Opening requests answered: 2 of 5"))
        transport.onEvent?(.disconnected(reason: nil))
        XCTAssertTrue(report.contains("Opening requests answered: 2 of 5"))
    }

    func testTheReportSaysWhatIOSAlreadyHolds() {
        XCTAssertFalse(report.contains { $0.contains("outside this app") }, "nothing before a scan")
        transport.onEvent?(.heldByOthers(1))
        XCTAssertTrue(report.contains { $0.contains("outside this app") && $0.hasSuffix(": 1") })
    }
}
#endif
