// Glasses-only, like the HeyCyan session: the phone-only product has no glasses transport.
#if !AVENKIN_PHONE_ONLY
import Combine
import Foundation

/// The pair this phone connects to. Two CoreBluetooth identifiers, local to this iPhone, and the end
/// of the serial number the wearer picked it by: never the whole of it.
struct EvenRememberedPair: Equatable, Sendable {
    let left: UUID
    let right: UUID
    /// Nil for a pair remembered by an older version of the app.
    var serialTail: String?

    func peripheral(_ side: EvenSide) -> UUID { side == .left ? left : right }

    func isSamePair(as other: EvenRememberedPair?) -> Bool { left == other?.left && right == other?.right }
}

/// Where the pair is kept. The app's is `EvenPairStore.app`; tests keep it in memory.
@MainActor
struct EvenPairStore {
    let load: () -> EvenRememberedPair?
    let save: (EvenRememberedPair?) -> Void
}

/// Runs an action once after a delay, unless the closure it returns is called first.
typealias EvenScheduler = @MainActor (_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void

/// Why a text did not reach the lens.
enum EvenShowFailure: Error, Equatable {
    /// Both temples have to be connected, and are not.
    case notConnected
    /// The glasses refused it, or closed the page it was meant for.
    case notShown
}

/// One pair of Even G2 glasses: the transport, the session machine, its timers and the frame log,
/// wired together (Plan OP).
///
/// Every decision is `EvenSessionMachine`'s; this class carries bytes, presses and time to it, and does
/// what it says in the order it says it. The display backend, the glasses screens, the session card and
/// the support report all read this one session.
///
/// It owns nothing of Meta's: no `GlassesConnectionService`, no DAT registration, no
/// `AppState.isConnected`. Those describe Meta's link only.
@MainActor
final class EvenSession: ObservableObject {

    // MARK: Published state

    /// The link as the glasses row and the card read it.
    @Published private(set) var reading: EvenLinkReading
    /// The remembered pair.
    @Published private(set) var remembered: EvenRememberedPair?
    /// Pairs seen by the scan, complete or not.
    @Published private(set) var pairs: [EvenFoundPair] = []
    @Published private(set) var isScanning = false
    @Published private(set) var bluetooth = EvenBluetoothState.notAsked
    /// Why the last attempt, or the link it made, ended. Set before `reading` changes with it.
    @Published private(set) var failure: EvenFailure?
    /// The latest temple input, while a page is up.
    @Published private(set) var lastInput: EvenInput?
    @Published private(set) var log = EvenFrameLog()
    /// Where each temple's own link stands, for the glasses check.
    @Published private var temples: [EvenSide: EvenSessionMachine.Temple] = [:]
    @Published private(set) var writeTypes: [EvenSide: EvenWriteType] = [:]

    /// Temple input as it arrives, for whoever is waiting for a tap. A tap from before is never replayed.
    let inputs = PassthroughSubject<EvenInput, Never>()
    /// The link has just become ready to draw.
    let ready = PassthroughSubject<Void, Never>()
    /// The link that could draw no longer can.
    let lost = PassthroughSubject<Void, Never>()

    var phase: EvenLinkPhase { machine.phase }
    /// Read where it is kept, so erasing the app's settings is seen at once.
    var hasRememberedPair: Bool { store.load() != nil }
    func temple(_ side: EvenSide) -> EvenSessionMachine.Temple { temples[side] ?? EvenSessionMachine.Temple() }

    // MARK: Internals

    private let transport: EvenTransport
    private let store: EvenPairStore
    private let schedule: EvenScheduler
    private let now: () -> TimeInterval
    private var machine: EvenSessionMachine
    private var found = EvenFoundPairs()
    private var timers: [EvenTimer: () -> Void] = [:]
    /// Inputs waiting their turn. The transport may answer in the middle of an effect, and the rest of
    /// that input's effects come first.
    private var inbox: [EvenSessionMachine.Input] = []
    private var isWorking = false
    private var waiter: (text: String, continuation: CheckedContinuation<Void, Error>)?
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private let isDisplayInUse: @MainActor () -> Bool
    private var reconnect = EvenReconnect()
    private var reconnectTimer: (() -> Void)?
    /// Attempts the app made by itself, for the report.
    private var ownAttempts = 0
    private var heldByOthers: Int?
    /// The pair was picked on this phone and has not connected since, so iOS may ask about each temple.
    private var isNewPair = false

    /// - Parameters:
    ///   - isDisplayInUse: these glasses are where the app draws. Only then is a lost link tried again.
    ///   - textBrightness: the level the wearer chose (`EvenTextBrightness`).
    init(transport: EvenTransport, store: EvenPairStore,
         isDisplayInUse: @escaping @MainActor () -> Bool = { false },
         textBrightness: Int = EvenTextBrightness.standard,
         schedule: @escaping EvenScheduler = EvenSession.wallClock,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         machine: EvenSessionMachine = EvenSessionMachine()) {
        self.transport = transport
        self.store = store
        self.isDisplayInUse = isDisplayInUse
        self.schedule = schedule
        self.now = now
        self.machine = machine
        let pair = store.load()
        remembered = pair
        reading = EvenLinkReading(hasChosenGlasses: pair != nil, phase: machine.phase)
        transport.onEvent = { [weak self] event in self?.handle(event) }
        setTextBrightness(textBrightness)
    }

    /// The app's own timers.
    nonisolated static let wallClock: EvenScheduler = { seconds, action in
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }

    // MARK: - Finding a pair

    func startScan() {
        found = EvenFoundPairs()
        pairs = []
        isScanning = true
        transport.startScan()
    }

    func stopScan() {
        guard isScanning else { return }
        isScanning = false
        transport.stopScan()
    }

    /// Remember a pair from the scan. Nothing is connected.
    /// - Returns: false while only one of its temples has been seen.
    @discardableResult
    func remember(_ pair: EvenFoundPair) -> Bool {
        guard let left = pair.left, let right = pair.right else { return false }
        let next = EvenRememberedPair(left: left, right: right, serialTail: pair.ending)
        // Two pairs at once would answer each other's questions.
        if !next.isSamePair(as: remembered) { disconnect() }
        store.save(next)
        remembered = next
        isNewPair = true
        publish()
        return true
    }

    /// Remember a pair from the scan and connect it for the first time: left temple, then right, so
    /// that iOS never has two pairing questions up at once.
    func pair(_ pair: EvenFoundPair) {
        stopScan()
        guard remember(pair) else { return }
        connectRemembered()
    }

    // MARK: - The link

    /// Connect the remembered pair. With one temple already connected, only the other is tried. If the
    /// pair is lost after that, or a pair that has connected before can't be reached, `EvenReconnect`
    /// says whether it is tried again.
    /// - Returns: false when no pair is remembered.
    @discardableResult
    func connectRemembered() -> Bool {
        follow(.connectAsked)
        return connect()
    }

    /// One attempt.
    @discardableResult
    private func connect() -> Bool {
        let stored = store.load()
        if stored != remembered { remembered = stored }
        guard stored != nil else {
            publish()
            return false
        }
        feed(.connectRequested(firstPairing: isNewPair))
        return true
    }

    func disconnect() {
        follow(.ended)
        feed(.disconnectRequested)
    }

    func forget() {
        disconnect()
        store.save(nil)
        remembered = nil
        isNewPair = false
        publish()
    }

    /// Returns once pages can be drawn. Throws if no connect is under way, or when it ends short of that.
    func waitUntilReady() async throws {
        switch machine.phase {
        case .ready: return
        case .idle, .oneSideConnected, .disconnected: throw EvenShowFailure.notConnected
        case .connecting, .preparing: break
        }
        try await withCheckedThrowingContinuation { readyWaiters.append($0) }
    }

    // MARK: - The lens

    /// Put text on the lens, and return once the glasses say it is there. Nil or empty blanks the lens,
    /// which nothing waits for. While connecting, it waits for the link.
    ///
    /// The latest text wins: a call whose text was replaced before it was sent returns without error.
    func show(_ text: String?) async throws {
        // As the machine will hold it, so that `settle` can compare the two.
        let wanted = EvenHubText.forLens(text)
        endWait()
        guard let wanted else {
            feed(.show(nil))
            return
        }
        guard machine.phase == .connecting || machine.phase.isConnected else { throw EvenShowFailure.notConnected }
        try await withCheckedThrowingContinuation { continuation in
            waiter = (wanted, continuation)
            feed(.show(wanted))
        }
    }

    /// How bright the text is (`EvenTextBrightness`). What is on the lens changes at once.
    func setTextBrightness(_ level: Int) { feed(.setBrightness(level)) }

    /// Take the page down now: this app is done with the lens, for as long as it knows.
    func takePageDown() {
        endWait()
        feed(.takePageDown)
    }

    /// A text that is replaced before it was sent is not a failure.
    private func endWait() {
        let replaced = waiter
        waiter = nil
        replaced?.continuation.resume()
    }

    // MARK: - Trying again

    private var reconnectConditions: EvenReconnect.Conditions {
        // A pair this phone has yet to connect to for the first time is the pairing screen's business.
        EvenReconnect.Conditions(isInUse: remembered != nil && !isNewPair && isDisplayInUse(),
                                 bluetooth: bluetooth)
    }

    private func follow(_ event: EvenReconnect.Event) {
        switch reconnect.handle(event, in: reconnectConditions) {
        case .nothing:
            break
        case .cancelTimer:
            stopReconnectTimer()
        case .wait(let seconds, let token):
            stopReconnectTimer()
            log.note("trying again in \(Int(seconds)) s", at: now())
            reconnectTimer = schedule(seconds) { [weak self] in
                self?.reconnectTimer = nil
                self?.follow(.timerFired(token: token))
            }
        case .connect:
            stopReconnectTimer()
            ownAttempts += 1
            log.note("trying again", at: now())
            connect()
        }
    }

    private func stopReconnectTimer() {
        reconnectTimer?()
        reconnectTimer = nil
    }

    /// What the link's new phase means for trying again.
    private func followLink(_ phase: EvenLinkPhase) {
        switch phase {
        case .idle, .connecting, .preparing:
            break
        case .ready:
            follow(.ready)
        case .oneSideConnected, .disconnected:
            // No failure: it was disconnected on purpose, and `disconnect` has said so.
            guard let failure = machine.failure else { return }
            // Read off the temples too: the failure names only the last thing that went wrong.
            let refused = EvenSide.allCases.contains { machine.temple($0).signIn == .refused }
            follow(.lost(mayRetry: failure.reason.mayPass && !refused))
        }
    }

    // MARK: - The glasses check and the report

    func clearLog() { log.clear() }

    /// The support report's Even section, read now.
    var reportRecord: EvenReportRecord {
        var record = EvenReportRecord(machine: machine, frameLog: log)
        record.left.writeType = writeTypes[.left]
        record.right.writeType = writeTypes[.right]
        record.bluetooth = bluetooth
        record.ownAttempts = ownAttempts
        record.heldByOthers = heldByOthers
        return record
    }

    // MARK: - From the transport

    private func handle(_ event: EvenTransportEvent) {
        switch event {
        case .bluetooth(let state):
            guard state != bluetooth else { return }
            bluetooth = state
            log.note("Bluetooth \(state.rawValue)", at: now())
            follow(.bluetoothChanged)
        case .sighted(let peripheral, let name, let manufacturerData):
            guard isScanning,
                  let identity = EvenDiscovery.identify(name: name, manufacturerData: manufacturerData),
                  found.add(identity, peripheral: peripheral) else { return }
            pairs = found.pairs
        case .scanStopped:
            isScanning = false
        case .heldByOthers(let count):
            heldByOthers = count
        case .returnedToForeground:
            follow(.returnedToForeground)
        case .writeType(let side, let type):
            writeTypes[side] = type
            log.note("\(side.rawValue) writes \(type.rawValue)", at: now())
        case .temple(let side, let event, let generation):
            if case .received(let bytes) = event { log.record(.received, side, bytes, at: now()) }
            feed(.temple(side, event, generation: generation))
        }
    }

    // MARK: - The machine

    private func feed(_ input: EvenSessionMachine.Input) {
        inbox.append(input)
        guard !isWorking else { return }
        isWorking = true
        while !inbox.isEmpty {
            let effects = machine.handle(inbox.removeFirst(), at: now())
            effects.forEach(perform)
            publish()
            settle()
        }
        isWorking = false
    }

    private func perform(_ effect: EvenSessionMachine.Effect) {
        switch effect {
        case .connect(let side, let generation):
            writeTypes[side] = nil
            guard let remembered else { return }
            log.note("\(side.rawValue) connecting", at: now())
            transport.connect(side, peripheral: remembered.peripheral(side), generation: generation)
        case .discover(let side):
            transport.discover(side)
        case .subscribe(let side):
            transport.subscribe(side)
        case .write(let write, let generation):
            write.packets.forEach { log.record(.sent, write.side, $0, at: now()) }
            transport.write(write, generation: generation)
        case .disconnect(let side):
            transport.disconnect(side)
        case .startTimer(let timer, let seconds, let generation):
            timers.removeValue(forKey: timer)?()
            timers[timer] = schedule(seconds) { [weak self] in
                guard let self else { return }
                self.timers[timer] = nil
                self.feed(.timerFired(timer, generation: generation))
            }
        case .cancelTimer(let timer):
            timers.removeValue(forKey: timer)?()
        case .phaseChanged(let phase):
            phaseChanged(to: phase)
        case .shown, .notShown:
            // `settle` reads what the machine shows and still owes.
            break
        case .input(let input):
            lastInput = input
            inputs.send(input)
        case .pageClosedByGlasses:
            log.note("page closed by the glasses", at: now())
        }
    }

    private func phaseChanged(to phase: EvenLinkPhase) {
        let couldDraw = reading.phase == .ready
        log.note(phase.name + (machine.failure.map { ", \($0.reason.rawValue), \($0.side.rawValue)" } ?? ""), at: now())
        publish()
        if phase == .ready {
            isNewPair = false
            ready.send()
        } else if couldDraw {
            lost.send()
        }
        followLink(phase)
        if phase == .connecting || phase == .preparing { return }
        let waiting = readyWaiters
        readyWaiters = []
        for continuation in waiting {
            if phase == .ready { continuation.resume() } else { continuation.resume(throwing: EvenShowFailure.notConnected) }
        }
    }

    /// The failure goes first, so that whoever hears the phase change can read why.
    private func publish() {
        if failure != machine.failure { failure = machine.failure }
        let sides: [EvenSide: EvenSessionMachine.Temple] = [.left: machine.left, .right: machine.right]
        if temples != sides { temples = sides }
        let next = EvenLinkReading(hasChosenGlasses: remembered != nil, phase: machine.phase)
        if reading != next { reading = next }
    }

    /// The text being waited for is up, or is no longer coming.
    private func settle() {
        guard let (text, continuation) = waiter else { return }
        if machine.shownText == text {
            waiter = nil
            continuation.resume()
        } else if machine.wanted != text, !inboxHoldsText {
            waiter = nil
            let isLinked = machine.phase == .connecting || machine.phase.isConnected
            continuation.resume(throwing: isLinked ? EvenShowFailure.notShown : .notConnected)
        }
    }

    /// The text is still on its way to the machine, behind something else.
    private var inboxHoldsText: Bool {
        inbox.contains { if case .show = $0 { return true } else { return false } }
    }
}
#endif
