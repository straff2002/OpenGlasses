#if !AVENKIN_PHONE_ONLY
import Foundation
import XCTest
@testable import OpenGlasses

/// A pretend pair of Even G2 glasses behind the transport's protocol. It reads each request out of the
/// packets themselves and answers as the glasses would, at once, unless told to keep quiet.
@MainActor
final class EvenFakeGlasses: EvenTransport {

    enum Step: Hashable { case connect, discover, subscribe, signIn }

    var onEvent: ((EvenTransportEvent) -> Void)?

    let left = UUID()
    let right = UUID()
    /// What was asked of the transport, in order: "scan", "connect left", "write right role"…
    private(set) var calls: [String] = []
    /// The generation each side's link was opened with, while it is open.
    private(set) var open: [EvenSide: Int] = [:]
    private(set) var peripherals: [EvenSide: UUID] = [:]
    /// The text of every page created or updated, in order.
    private(set) var texts: [String] = []
    /// Whole packets, in order.
    private(set) var packets: [[UInt8]] = []

    // How it behaves.
    var writeType = EvenWriteType.withResponse
    var maximumWriteLength = 244
    var silent: [EvenSide: Set<Step>] = [:]
    var silentKinds: Set<String> = []
    /// Results to give instead of success, by command.
    var refusals: [EvenHubCommands.Kind: UInt64] = [:]
    var bluetooth = EvenBluetoothState.ready
    /// Temples another app holds when a scan starts.
    var heldByOthers = 0

    /// The latest display command, for an answer given later than at once.
    private var lastHub: (kind: EvenHubCommands.Kind, magic: UInt8)?

    private func say(_ side: EvenSide, _ event: EvenSessionMachine.TempleEvent) {
        guard let generation = open[side] else { return }
        onEvent?(.temple(side, event, generation: generation))
    }

    private func answers(_ side: EvenSide, _ step: Step) -> Bool { silent[side]?.contains(step) != true }

    // MARK: - EvenTransport

    func startScan() {
        calls.append("scan")
        onEvent?(.bluetooth(bluetooth))
        onEvent?(.heldByOthers(heldByOthers))
    }

    func stopScan() { calls.append("stop scan") }

    func connect(_ side: EvenSide, peripheral: UUID, generation: Int) {
        calls.append("connect \(side.rawValue)")
        open[side] = generation
        peripherals[side] = peripheral
        onEvent?(.bluetooth(bluetooth))
        guard bluetooth == .ready else {
            say(side, .couldNotConnect)
            open[side] = nil
            return
        }
        if answers(side, .connect) { say(side, .connected) }
    }

    func discover(_ side: EvenSide) {
        calls.append("discover \(side.rawValue)")
        guard answers(side, .discover) else { return }
        onEvent?(.writeType(side, writeType))
        say(side, .serviceFound(maximumWriteLength: maximumWriteLength))
    }

    func subscribe(_ side: EvenSide) {
        calls.append("subscribe \(side.rawValue)")
        if answers(side, .subscribe) { say(side, .subscribed) }
    }

    func disconnect(_ side: EvenSide) {
        calls.append("disconnect \(side.rawValue)")
        open[side] = nil
    }

    func write(_ write: EvenWrite, generation: Int) {
        packets += write.packets
        let decoded = write.packets.compactMap { EvenPacket.decode($0) }
        guard open[write.side] == generation, let service = decoded.first?.service,
              let root = EvenPacket.reassemble(decoded).flatMap({ EvenWire.Message($0) }),
              let command = root.numberOrZero(1), let number = root.numberOrZero(2) else {
            calls.append("write \(write.side.rawValue) unreadable")
            return
        }
        let magic = UInt8(truncatingIfNeeded: number)
        let side = write.side
        switch (service, command) {
        case (EvenService.deviceSettings, 4):
            calls.append("write \(side.rawValue) signIn")
            say(side, .written(id: write.id))
            guard answers(side, .signIn) else { return }
            reply(side, EvenService.deviceSettings, EvenFixture.signInAcceptedPayload(magic: magic))
            reply(side, EvenService.deviceSettings, flags: 1, EvenFixture.signInPushPayload())
        case (EvenService.deviceSettings, 5):
            calls.append("write \(side.rawValue) role")
            if !silentKinds.contains("role") { say(side, .written(id: write.id)) }
        case (EvenService.deviceSettings, 128):
            calls.append("write \(side.rawValue) timeSync")
            say(side, .written(id: write.id))
            if silentKinds.contains("timeSync") { return }
            reply(side, EvenService.deviceSettings, EvenFixture.timeSyncReplyPayload(magic: magic))
        case (EvenService.evenHub, 0):
            // The page's one container is field 3 of field 3, and its text is field 12.
            answer(.createPage, write, magic, text: root.message(3)?.message(3)?.bytes(12))
        case (EvenService.evenHub, 5):
            answer(.updateText, write, magic, text: root.message(9)?.bytes(5))
        case (EvenService.evenHub, 9):
            answer(.shutDownPage, write, magic)
        case (EvenService.evenHub, 12):
            answer(.heartbeat, write, magic)
        default:
            calls.append("write \(side.rawValue) unknown \(command)")
        }
    }

    private func answer(_ kind: EvenHubCommands.Kind, _ write: EvenWrite, _ magic: UInt8,
                        text: EvenWire.Lookup<[UInt8]>? = nil) {
        calls.append("write \(write.side.rawValue) \(kind.rawValue)")
        if case .value(let bytes)? = text { texts.append(String(decoding: bytes, as: UTF8.self)) }
        lastHub = (kind, magic)
        say(write.side, .written(id: write.id))
        guard !silentKinds.contains(kind.rawValue) else { return }
        reply(write.side, EvenService.evenHub,
              EvenFixture.hubReplyPayload(kind, magic: magic, result: refusals[kind]))
    }

    private func reply(_ side: EvenSide, _ service: UInt8, flags: UInt8 = 0, _ payload: [UInt8]) {
        say(side, .received(EvenFixture.frame(service: service, flags: flags, payload: payload)))
    }

    // MARK: - What the glasses do by themselves

    /// The pair turns up in a scan, one temple at a time.
    func appear(_ sides: [EvenSide] = [.left, .right], serial: String = "TESTSERIAL0042") {
        for side in sides {
            onEvent?(.sighted(peripheral: side == .left ? left : right,
                              name: side == .left ? "Even G2_7_L_AB12" : "Even G2_7_R_AB12",
                              manufacturerData: EvenDiscovery.manufacturerPrefix + Array(serial.utf8)))
        }
    }

    /// Answer the latest display command now, having kept quiet about it.
    func answerLast(result: UInt64? = nil) {
        guard let last = lastHub else { return }
        reply(.right, EvenService.evenHub, EvenFixture.hubReplyPayload(last.kind, magic: last.magic, result: result))
    }

    func drop(_ side: EvenSide) {
        say(side, .disconnected)
        open[side] = nil
    }

    /// Say something on a link opened by an earlier attempt.
    func sayLate(_ side: EvenSide, _ event: EvenSessionMachine.TempleEvent, generation: Int) {
        onEvent?(.temple(side, event, generation: generation))
    }

    func tap(_ side: EvenSide) {
        reply(side, EvenService.evenHub, flags: 1, EvenFixture.textEventPayload(type: 0))
    }

    func turnBluetooth(_ state: EvenBluetoothState) {
        bluetooth = state
        onEvent?(.bluetooth(state))
    }

    func closePage(session: UInt64) {
        reply(.right, EvenService.evenHub, flags: 1, EvenFixture.systemEventPayload(type: 7, widget: EvenHubPage.widgetID,
                                                                                session: session))
    }

    var connects: [String] { calls.filter { $0.hasPrefix("connect") } }
    var writes: [String] { calls.filter { $0.hasPrefix("write") }.map { String($0.dropFirst(6)) } }
}

/// Timers that run out only when a test says so.
@MainActor
final class EvenManualTimers {
    private struct Timer {
        let id: Int
        let seconds: TimeInterval
        let action: @MainActor () -> Void
    }

    private var timers: [Timer] = []
    private var nextID = 0

    var scheduler: EvenScheduler {
        { [self] seconds, action in
            nextID += 1
            let id = nextID
            timers.append(Timer(id: id, seconds: seconds, action: action))
            return { [weak self] in
                MainActor.assumeIsolated { self?.timers.removeAll { $0.id == id } }
            }
        }
    }

    var running: [TimeInterval] { timers.map(\.seconds) }

    /// Run out every timer set for `seconds`.
    func fire(_ seconds: TimeInterval) {
        let due = timers.filter { $0.seconds == seconds }
        timers.removeAll { $0.seconds == seconds }
        due.forEach { $0.action() }
    }
}

/// The session over the pretend glasses, with nothing of the app's own settings in it.
@MainActor
final class EvenSessionBench {
    let glasses = EvenFakeGlasses()
    let timers = EvenManualTimers()
    /// Everything saved, in order.
    private(set) var saved: [EvenRememberedPair?] = []
    private var stored: EvenRememberedPair?
    var isDisplayInUse = false
    var isInForeground = true
    private(set) lazy var session: EvenSession = {
        var machine = EvenSessionMachine(pageSession: 500)
        machine.clock = { EvenFixture.contractClock }
        let store = EvenPairStore(load: { [self] in stored }, save: { [self] pair in
            stored = pair
            saved.append(pair)
        })
        return EvenSession(transport: glasses, store: store, isDisplayInUse: { [self] in isDisplayInUse },
                           isInForeground: { [self] in isInForeground }, schedule: timers.scheduler, now: { 100 },
                           machine: machine)
    }()

    /// - Parameter remembered: a pair was chosen before. By default, as an older version left it.
    init(remembered: Bool, serialTail: String? = nil) {
        if remembered {
            stored = EvenRememberedPair(left: glasses.left, right: glasses.right, serialTail: serialTail)
        }
    }

    func leaveForeground() {
        isInForeground = false
        glasses.onEvent?(.leftForeground)
    }

    func returnToForeground() {
        isInForeground = true
        glasses.onEvent?(.returnedToForeground)
    }

    /// Let work that was started or resumed on the main actor run, before asserting that something has
    /// not happened. How many turns a task needs is not fixed: for something that has to happen, use
    /// `wait(until:)`.
    func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    /// Wait for something that has to happen, and fail if it has not within `timeout`.
    static func wait(until what: String, timeout: TimeInterval = 10, file: StaticString = #filePath,
                     line: UInt = #line, _ condition: () -> Bool) async {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                XCTFail("waited \(Int(timeout)) s until \(what)", file: file, line: line)
                return
            }
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
#endif
