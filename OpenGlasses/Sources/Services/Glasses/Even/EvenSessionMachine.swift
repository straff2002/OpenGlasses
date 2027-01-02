import Foundation

/// How far one temple's link has come.
enum EvenTemplePhase: String, CaseIterable, Equatable, Sendable {
    case idle
    /// First pairing only: waiting for the other temple to go first.
    case waiting
    case connecting
    case discovering
    case subscribing
    case signingIn
    case signedIn
    case disconnected

    var isInProgress: Bool {
        switch self {
        case .waiting, .connecting, .discovering, .subscribing, .signingIn: return true
        case .idle, .signedIn, .disconnected: return false
        }
    }
}

/// The pair's link, as the rest of the app reads it. The glasses count as connected only when both
/// temples have signed in; one alone is its own state and draws nothing.
enum EvenLinkPhase: Equatable, Sendable {
    case idle
    case connecting
    /// Both temples have signed in; the role and the clock are going out.
    case preparing
    /// Pages can be drawn.
    case ready
    case oneSideConnected(missing: EvenSide)
    case disconnected

    var isConnected: Bool { self == .preparing || self == .ready }

    /// A stable name for the support report.
    var name: String {
        switch self {
        case .idle: return "idle"
        case .connecting: return "connecting"
        case .preparing: return "preparing"
        case .ready: return "ready"
        case .oneSideConnected(let missing): return "oneSideConnected, \(missing.rawValue) missing"
        case .disconnected: return "disconnected"
        }
    }
}

/// How one temple's sign-in ended, for the support report. The raw names are stable.
enum EvenSignInOutcome: String, CaseIterable, Equatable, Sendable {
    case notTried
    case inProgress
    case signedIn
    /// Neither the acknowledgement nor the push came.
    case noAnswer
    /// The command was acknowledged, and the push that says it is done never came.
    case acknowledgedOnly
    /// The push came without the acknowledgement.
    case pushedOnly
    /// The glasses answered with a failure code.
    case refused
    case writeFailed
    /// The link went down first.
    case dropped
}

/// Why the link is not what the wearer asked for.
struct EvenFailure: Equatable, Sendable {
    /// Stable raw names, for the report.
    enum Reason: String, CaseIterable, Equatable, Sendable {
        case connectTimedOut
        case couldNotConnect
        /// The device has no service this app can sign in on.
        case serviceMissing
        case discoveryTimedOut
        case subscribeFailed
        case writeFailed
        case signInTimedOut
        case signInRefused
        case linkDropped
        case roleTimedOut
        case displayTimedOut
        case commandRefused
    }

    let reason: Reason
    let side: EvenSide
}

/// What a command was for. The raw names are stable: the report prints them.
enum EvenCommandKind: Equatable, Hashable, Sendable {
    case role
    case timeSync
    case hub(EvenHubCommands.Kind)

    var name: String {
        switch self {
        case .role: return "role"
        case .timeSync: return "timeSync"
        case .hub(let kind): return kind.rawValue
        }
    }
}

/// One command after sign-in and what came of it.
struct EvenCommandRecord: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        /// Written; this command's answer is not waited for.
        case written
        case accepted
        /// The answer named a failure.
        case refused(code: UInt64)
        case timedOut
        case writeFailed

        var name: String {
            switch self {
            case .written: return "written"
            case .accepted: return "accepted"
            case .refused(let code): return "refused \(code)"
            case .timedOut: return "no answer"
            case .writeFailed: return "write failed"
            }
        }
    }

    let kind: EvenCommandKind
    let seconds: Double
    let outcome: Outcome
}

/// Packets for one temple, to be written in order, each after the last one's acknowledgement.
struct EvenWrite: Equatable, Sendable {
    /// Comes back in `.written` or `.writeFailed`, so a late answer cannot be taken for another's.
    let id: Int
    let side: EvenSide
    let packets: [[UInt8]]
}

enum EvenTimer: Hashable, Sendable {
    /// The step a temple is on.
    case temple(EvenSide)
    /// The one command in flight.
    case command
    /// The next sign of life a page needs.
    case heartbeat
    /// The next sign of life a temple's link needs.
    case keepAlive
    /// The lens has been blank for as long as a blank page is kept.
    case blankPage
    /// A page may be created again.
    case createPage
}

/// The session state machine for one pair of Even G2 glasses. Pure: the session feeds it Bluetooth
/// events with the time, and performs its effects.
///
/// # Order
///
/// Each temple connects, is searched for the service, is subscribed to, and signs in; signing in needs
/// both the acknowledgement and the push, in either order. When **both** have, the right temple gets
/// the role command, then the clock, and only then can a page be drawn. All later commands go to the
/// right temple, one at a time. A page is created by the first text, updated by the next, and kept
/// alive by a heartbeat 5 s after the last heartbeat's answer. Clearing the lens blanks the page and
/// keeps it for a minute.
///
/// Apart from all that, each temple's Bluetooth link is kept in use (``keepAliveInterval``). That is
/// for iOS, not for the page, and nothing waits for its answer or is decided by it.
///
/// # What it puts up with
///
/// - A command with no answer. Each kind has its own allowance (``unansweredLimit(_:)``), and only the
///   ones nothing can be drawn without end the link. A take-down with no answer never does.
/// - A page the glasses have closed. A refused or twice unanswered update means it is gone, and the
///   page is created again with what the lens should show (``pageGone(_:at:into:)``).
/// - The same gesture told by both temples.
///
/// # What it never does
///
/// - Reconnect by itself. One `connectRequested` is one attempt, and a lost temple stays lost here.
///   Whether and when to try again is `EvenReconnect`'s decision, which the session carries out by
///   asking for another attempt.
/// - Listen to an old attempt. Every event and timer carries the generation it was started under.
/// - Draw on one temple. If one goes, the page goes with it.
struct EvenSessionMachine: Sendable {

    /// The vendor allows 15 s for a connection. CoreBluetooth itself would wait for ever.
    static let connectTimeout: TimeInterval = 15
    /// Every other step, by the vendor's published command timeout.
    static let stepTimeout: TimeInterval = EvenHubCommands.commandTimeout
    /// Subscribing for the first time, when iOS may be asking the wearer to accept the pairing.
    static let firstPairingTimeout: TimeInterval = 30
    /// How many commands the report can look back on.
    static let recordCapacity = 20
    /// Our choice: a page is created again at most once in this time, and an exit that names no page
    /// is taken for the last one's this long after it went.
    static let pageGoneWindow: TimeInterval = 1.5
    /// Our choice: how many times a page is created again for one text before it is given up.
    static let maximumRecreations = 2
    /// Our choice: how long a blank page is kept, so that the next text is an update. Taking a page
    /// down and creating another, several times in a row, is reported to make the glasses drop the link.
    static let blankPageLifetime: TimeInterval = 60
    /// Our choice: the least time between taking a page down and creating the next.
    static let createAfterShutDown: TimeInterval = 0.3
    /// Our choice: the same gesture from the other temple within this time is the same gesture.
    static let sameGestureWindow: TimeInterval = 0.1

    /// Our choice: how often a temple that would otherwise hear nothing is sent a heartbeat. With the app in
    /// the background, iOS is reported to close a link that has carried nothing for about 50 s, and each
    /// temple has a link of its own.
    static let keepAliveInterval: TimeInterval = 10

    /// How many of one kind in a row may go unanswered before it matters (our choice). What happens
    /// then is `timedOut`'s.
    static func unansweredLimit(_ kind: EvenCommandKind) -> Int {
        switch kind {
        case .timeSync: return 1
        case .hub(.heartbeat): return 3
        case .role, .hub: return 2
        }
    }

    enum TempleEvent: Equatable, Sendable {
        case connected
        case couldNotConnect
        /// The service and both its characteristics are there. The length is what one write may hold:
        /// the smaller of the with-response and without-response lengths.
        case serviceFound(maximumWriteLength: Int)
        case serviceMissing
        case subscribed
        case subscribeFailed
        case received([UInt8])
        /// Every packet of the write was acknowledged by the link.
        case written(id: Int)
        case writeFailed(id: Int)
        case disconnected
    }

    enum Input: Equatable, Sendable {
        /// Make one attempt. With one temple already signed in, only the other is tried.
        /// - Parameter firstPairing: the pair is new to this phone: left first, then right, so that
        ///   iOS never has two pairing questions up at once.
        case connectRequested(firstPairing: Bool)
        case disconnectRequested
        /// The text the lens should show. Nil or empty blanks the lens. The latest wins.
        case show(String?)
        /// How bright the text is, as an `EvenTextBrightness` level. A page that is up changes at once.
        case setBrightness(Int)
        /// This app is done with the lens: take the page down now.
        case takePageDown
        case temple(EvenSide, TempleEvent, generation: Int)
        /// A timer ran out. The heartbeat's is the heartbeat tick.
        case timerFired(EvenTimer, generation: Int)
    }

    enum Effect: Equatable, Sendable {
        case connect(EvenSide, generation: Int)
        case discover(EvenSide)
        case subscribe(EvenSide)
        case write(EvenWrite, generation: Int)
        case disconnect(EvenSide)
        /// Starting a timer that is running replaces it.
        case startTimer(EvenTimer, seconds: TimeInterval, generation: Int)
        case cancelTimer(EvenTimer)
        case phaseChanged(EvenLinkPhase)
        /// A page is up and showing this text.
        case shown(String)
        /// The glasses refused the last text.
        case notShown
        case input(EvenInput)
        /// The glasses closed the page. It is not put back up until there is something new to show.
        case pageClosedByGlasses
    }

    struct Temple: Equatable, Sendable {
        fileprivate(set) var phase: EvenTemplePhase = .idle
        fileprivate(set) var signIn: EvenSignInOutcome = .notTried
        fileprivate(set) var maximumWriteLength: Int?
        /// The attempt that opened this link. Events from an older one are ignored.
        fileprivate(set) var generation = 0
        fileprivate var acknowledged = false
        fileprivate var pushed = false
        fileprivate var magic: UInt8 = 0
        fileprivate var sequence: UInt8 = 0
        fileprivate var writeID = 0
    }

    private struct Command: Equatable, Sendable {
        let kind: EvenCommandKind
        let magic: UInt8
        let sequence: UInt8
        let writeID: Int
        let sentAt: TimeInterval
        /// What the lens shows if this is accepted.
        let text: String?
        /// The brightness it asks for. Nil when it names none.
        let brightness: Int?
    }

    private enum Setup: Equatable, Sendable { case none, role, timeSync, done }

    private struct Page: Equatable, Sendable {
        let page: EvenHubPage
        /// The glasses have accepted its creation.
        var isUp = false
        /// Nil when it isn't known: nothing yet, or an update went unanswered.
        var text: String?
        /// Nil when it isn't known: an update that named one went unanswered.
        var brightness: Int? = EvenTextBrightness.standard
    }

    /// Reads the clock when the glasses are told the time.
    var clock: @Sendable () -> EvenClock = { .now() }

    private(set) var phase: EvenLinkPhase = .idle
    /// Counts attempts, the wearer's and the app's own.
    private(set) var attempt = 0
    /// Why the last attempt, or the link it made, ended. Cleared by the next one.
    private(set) var failure: EvenFailure?
    private(set) var left = Temple()
    private(set) var right = Temple()
    private(set) var firstPairing = false
    /// The latest commands after sign-in, oldest first.
    private(set) var records: [EvenCommandRecord] = []

    private var setup = Setup.none
    private var command: Command?
    private var page: Page?
    /// What the lens should show, as it will be sent. Whatever is wanted and not yet shown is still
    /// owed; once this lets go of a text, that text is not coming.
    private(set) var wanted: String?
    /// The level the wearer chose.
    private(set) var brightness = EvenTextBrightness.standard
    /// The glasses refused a command that named a brightness, so for the rest of this link none does:
    /// text at the glasses' own level is better than none.
    private(set) var brightnessRefused = false
    private var heartbeatDue = false
    /// The page is to come down, not be blanked.
    private var takingDown = false
    private var blankTimerRuns = false
    private var waitsToCreate = false
    /// How many of each kind have gone unanswered in a row.
    private var unanswered: [EvenCommandKind: Int] = [:]
    /// When a page was last taken down.
    private var shutDownAt: TimeInterval?
    /// When a page was last found gone, and when one was last created in its place.
    private var goneAt: TimeInterval?
    private var recreatedAt: TimeInterval?
    /// The next page replaces one that went.
    private var replacesLostPage = false
    /// Pages created again for the text that is wanted now.
    private var recreations = 0
    /// The last gesture of each kind that was passed on.
    private var gestures: [EvenInput: (side: EvenSide, at: TimeInterval)] = [:]
    private var reassembler = EvenReassembler()
    private var lastMagic: UInt8 = 0
    private var lastSequence: UInt8 = 0
    private var lastWriteID = 0
    private var nextPageSession: UInt32

    /// - Parameter pageSession: names the first page. Random by default, so that a page left over from
    ///   an earlier run is not taken for this one's.
    init(pageSession: UInt32 = .random(in: 1...0x3FFF_FFFF)) {
        nextPageSession = pageSession
    }

    func temple(_ side: EvenSide) -> Temple { side == .left ? left : right }

    /// A page is up on the lens.
    var isPageUp: Bool { page?.isUp == true }
    /// What the page that is up shows.
    var shownText: String? { isPageUp ? page?.text : nil }

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .connectRequested(let firstPairing):
            connect(firstPairing: firstPairing, into: &effects)
        case .disconnectRequested:
            // A page left up is assumed to close by itself once the heartbeat stops.
            end(failure: nil, into: &effects)
        case .show(let text):
            // Nothing is kept for a link the wearer has yet to ask for: it would be stale by then.
            guard phase == .connecting || phase.isConnected else { break }
            let next = EvenHubText.forLens(text)
            if next != wanted { recreations = 0 }
            wanted = next
            if next != nil {
                stopBlankTimer(into: &effects)
                // A page on its way down stays on its way; the text gets the next one.
                if command?.kind != .hub(.shutDownPage) { takingDown = false }
            }
            advance(at: now, into: &effects)
        case .setBrightness(let level):
            brightness = EvenTextBrightness.clamped(level)
            advance(at: now, into: &effects)
        case .takePageDown:
            wanted = nil
            takingDown = page != nil
            advance(at: now, into: &effects)
        case .temple(let side, let event, let generation):
            guard generation == temple(side).generation, temple(side).phase != .disconnected else { break }
            handle(event, from: side, at: now, into: &effects)
        case .timerFired(let timer, let generation):
            handle(timer, generation: generation, at: now, into: &effects)
        }
        updatePhase(into: &effects)
        return effects
    }

    // MARK: - Connecting

    private mutating func connect(firstPairing: Bool, into effects: inout [Effect]) {
        // One attempt at a time, and nothing to do for a pair that is connected.
        guard !left.phase.isInProgress, !right.phase.isInProgress else { return }
        let missing = EvenSide.allCases.filter { temple($0).phase != .signedIn }
        guard !missing.isEmpty else { return }
        attempt += 1
        failure = nil
        brightnessRefused = false
        self.firstPairing = firstPairing
        for side in missing {
            var temple = Temple()
            temple.generation = attempt
            temple.phase = .waiting
            set(temple, side)
        }
        if firstPairing, missing.count == 2 {
            open(.left, into: &effects)
        } else {
            missing.forEach { open($0, into: &effects) }
        }
    }

    private mutating func open(_ side: EvenSide, into effects: inout [Effect]) {
        guard temple(side).phase == .waiting else { return }
        update(side) { $0.phase = .connecting }
        effects.append(.connect(side, generation: temple(side).generation))
        startTimer(.temple(side), Self.connectTimeout, into: &effects)
    }

    private mutating func handle(_ event: TempleEvent, from side: EvenSide, at now: TimeInterval,
                                 into effects: inout [Effect]) {
        let current = temple(side)
        switch event {
        case .connected:
            guard current.phase == .connecting else { return }
            update(side) { $0.phase = .discovering }
            effects.append(.discover(side))
            startTimer(.temple(side), Self.stepTimeout, into: &effects)
        case .couldNotConnect:
            guard current.phase == .connecting else { return }
            lose(side, .couldNotConnect, at: now, into: &effects)
        case .serviceFound(let length):
            guard current.phase == .discovering else { return }
            update(side) {
                $0.phase = .subscribing
                $0.maximumWriteLength = length
            }
            effects.append(.subscribe(side))
            startTimer(.temple(side), firstPairing ? Self.firstPairingTimeout : Self.stepTimeout, into: &effects)
        case .serviceMissing:
            guard current.phase == .discovering else { return }
            lose(side, .serviceMissing, at: now, into: &effects)
        case .subscribed:
            guard current.phase == .subscribing else { return }
            signIn(side, at: now, into: &effects)
            // The first temple's pairing question is behind it.
            open(side.other, into: &effects)
        case .subscribeFailed:
            guard current.phase == .subscribing else { return }
            lose(side, .subscribeFailed, at: now, into: &effects)
        case .received(let bytes):
            guard let message = reassembler.append(bytes, from: side, at: now) else { return }
            receive(message, from: side, at: now, into: &effects)
        case .written(let id):
            // Only the role is done once written; everything else has an answer to wait for.
            guard let command, command.writeID == id, side == EvenRole.side, command.kind == .role else { return }
            finish(.written, at: now, into: &effects)
            unanswered[.role] = nil
            setup = .timeSync
            advance(at: now, into: &effects)
        case .writeFailed(let id):
            if current.phase == .signingIn, current.writeID == id {
                update(side) { $0.signIn = .writeFailed }
                lose(side, .writeFailed, at: now, into: &effects)
            } else if let command, command.writeID == id {
                finish(.writeFailed, at: now, into: &effects)
                end(failure: EvenFailure(reason: .writeFailed, side: side), into: &effects)
            }
        case .disconnected:
            guard current.phase != .idle, current.phase != .waiting else { return }
            if current.phase == .signingIn { update(side) { $0.signIn = .dropped } }
            lose(side, .linkDropped, at: now, into: &effects)
        }
    }

    private mutating func signIn(_ side: EvenSide, at now: TimeInterval, into effects: inout [Effect]) {
        let magic = takeMagic(), sequence = takeSequence()
        update(side) {
            $0.phase = .signingIn
            $0.signIn = .inProgress
            $0.magic = magic
            $0.sequence = sequence
        }
        guard let write = makeWrite(EvenSignIn.payload(magic: magic), service: EvenService.deviceSettings,
                                    flags: EvenSignIn.flags, sequence: sequence, to: side) else {
            update(side) { $0.signIn = .writeFailed }
            lose(side, .writeFailed, at: now, into: &effects)
            return
        }
        update(side) { $0.writeID = write.id }
        effects.append(.write(write, generation: temple(side).generation))
        startTimer(.temple(side), Self.stepTimeout, into: &effects)
    }

    // MARK: - What arrives

    private mutating func receive(_ message: EvenMessage, from side: EvenSide, at now: TimeInterval,
                                  into effects: inout [Effect]) {
        if temple(side).phase == .signingIn {
            receiveSignIn(message, from: side, at: now, into: &effects)
            return
        }
        guard temple(side).phase == .signedIn else { return }
        if let command, side == EvenHubCommands.side, let outcome = answer(message, to: command) {
            settle(command, outcome, at: now, into: &effects)
            return
        }
        // Input can come from either temple.
        guard let page, page.isUp, let event = EvenHubEvents.decode(message, page: page.page) else { return }
        switch event {
        case .input(let input):
            if !isEcho(input, from: side, at: now) { effects.append(.input(input)) }
        case .pageClosed(_, let namesPage):
            // One that names no page, right after a page went, is the news of that one again.
            if !namesPage, let goneAt, now - goneAt < Self.pageGoneWindow { return }
            // The wearer may have closed it, so it is not put back until there is something new.
            wanted = nil
            pageGone(at: now, into: &effects)
            effects.append(.pageClosedByGlasses)
        }
    }

    /// The other temple's word for a gesture already passed on. It is used up by the first match, so a
    /// second gesture that follows at once still counts.
    private mutating func isEcho(_ input: EvenInput, from side: EvenSide, at now: TimeInterval) -> Bool {
        if let last = gestures[input], last.side != side, now - last.at <= Self.sameGestureWindow {
            gestures[input] = nil
            return true
        }
        gestures[input] = (side, now)
        return false
    }

    private mutating func receiveSignIn(_ message: EvenMessage, from side: EvenSide, at now: TimeInterval,
                                        into effects: inout [Effect]) {
        let current = temple(side)
        if message.resultCode != 0, message.service == EvenService.deviceSettings,
           message.sequence == current.sequence {
            update(side) { $0.signIn = .refused }
            lose(side, .signInRefused, at: now, into: &effects)
            return
        }
        switch EvenSignIn.classify(message, magic: current.magic) {
        case .accepted: update(side) { $0.acknowledged = true }
        case .signedIn: update(side) { $0.pushed = true }
        case nil: return
        }
        guard temple(side).acknowledged, temple(side).pushed else { return }
        update(side) {
            $0.phase = .signedIn
            $0.signIn = .signedIn
        }
        effects.append(.cancelTimer(.temple(side)))
        if left.phase == .signedIn, right.phase == .signedIn {
            setup = .role
            advance(at: now, into: &effects)
        }
    }

    /// What `message` says about the command in flight, or nil when it is not its answer.
    private func answer(_ message: EvenMessage, to command: Command) -> EvenCommandRecord.Outcome? {
        if message.resultCode != 0 {
            let service: UInt8
            if case .hub = command.kind { service = EvenService.evenHub } else { service = EvenService.deviceSettings }
            // A transport failure repeats the request's own sequence number, and nothing else of it.
            guard message.service == service, message.sequence == command.sequence else { return nil }
            return .refused(code: UInt64(message.resultCode))
        }
        switch command.kind {
        case .role:
            return nil
        case .timeSync:
            switch EvenTimeSync.classify(message, magic: command.magic) {
            case .accepted: return .accepted
            case .refused(let code): return .refused(code: code)
            case nil: return nil
            }
        case .hub(let kind):
            switch EvenHubCommands.classify(message, kind: kind, magic: command.magic) {
            case .accepted: return .accepted
            case .refused(let code): return .refused(code: code)
            case nil: return nil
            }
        }
    }

    private mutating func settle(_ command: Command, _ outcome: EvenCommandRecord.Outcome, at now: TimeInterval,
                                 into effects: inout [Effect]) {
        finish(outcome, at: now, into: &effects)
        // An answer of any kind shows the link is alive.
        unanswered[.hub(.heartbeat)] = nil
        unanswered[command.kind] = nil
        let accepted = outcome == .accepted
        switch command.kind {
        case .role:
            end(failure: EvenFailure(reason: .commandRefused, side: EvenRole.side), into: &effects)
            return
        case .timeSync:
            // Refusing the clock is an answer: the link works, and a page needs no clock.
            finishSetup(into: &effects)
        case .hub(let kind):
            guard accepted else {
                // The link still answers, so it stays up.
                if command.brightness != nil {
                    brightnessRefused = true
                    if kind == .createPage {
                        // Once more without it, before giving the text up.
                        dropPage(into: &effects)
                        advance(at: now, into: &effects)
                        return
                    }
                }
                if kind == .updateText || kind == .rebuildPage {
                    pageGone(at: now, into: &effects)
                    giveUpIfRecreatedEnough(.commandRefused, into: &effects)
                } else {
                    // Not sent again until there is something new to show.
                    failure = EvenFailure(reason: .commandRefused, side: EvenHubCommands.side)
                    if kind == .shutDownPage { shutDownAt = now } else { wanted = nil }
                    dropPage(into: &effects)
                    if command.text != nil { effects.append(.notShown) }
                }
                advance(at: now, into: &effects)
                return
            }
            switch kind {
            case .createPage:
                page?.isUp = true
                show(command, into: &effects)
                scheduleHeartbeat(into: &effects)
            case .updateText, .rebuildPage:
                show(command, into: &effects)
            case .heartbeat:
                scheduleHeartbeat(into: &effects)
            case .shutDownPage:
                shutDownAt = now
                dropPage(into: &effects)
            }
        }
        advance(at: now, into: &effects)
    }

    // MARK: - A page that went

    /// The glasses have closed the page. What is still wanted gets another, by way of `advance`.
    private mutating func pageGone(at now: TimeInterval, into effects: inout [Effect]) {
        dropPage(into: &effects)
        goneAt = now
        replacesLostPage = true
    }

    /// Glasses that take every new page and refuse its text would otherwise be asked for ever.
    private mutating func giveUpIfRecreatedEnough(_ reason: EvenFailure.Reason, into effects: inout [Effect]) {
        guard wanted != nil, recreations >= Self.maximumRecreations else { return }
        wanted = nil
        failure = EvenFailure(reason: reason, side: EvenHubCommands.side)
        effects.append(.notShown)
    }

    /// How long to hold the next page back.
    private func createDelay(at now: TimeInterval) -> TimeInterval {
        var earliest = now
        if let shutDownAt { earliest = max(earliest, shutDownAt + Self.createAfterShutDown) }
        if replacesLostPage, let recreatedAt { earliest = max(earliest, recreatedAt + Self.pageGoneWindow) }
        return earliest - now
    }

    // MARK: - Sending

    /// Sends the next thing that is owed, if nothing is in flight.
    private mutating func advance(at now: TimeInterval, into effects: inout [Effect]) {
        guard command == nil else { return }
        let magic = nextMagic
        switch setup {
        case .none:
            return
        case .role:
            send(.role, EvenRole.payload(magic: magic), at: now, into: &effects)
        case .timeSync:
            send(.timeSync, EvenTimeSync.payload(clock: clock(), magic: magic), at: now, into: &effects)
        case .done:
            guard let page else {
                if wanted != nil { createPage(at: now, into: &effects) }
                return
            }
            let text = wanted ?? EvenHubText.blank
            // The page's life comes before what it says.
            if takingDown {
                send(.hub(.shutDownPage), EvenHubCommands.shutDownPage(magic: magic), at: now, into: &effects)
            } else if !page.isUp {
                // Its creation went unanswered.
                createPage(at: now, into: &effects)
            } else if heartbeatDue {
                heartbeatDue = false
                send(.hub(.heartbeat), EvenHubCommands.heartbeat(magic: magic), at: now, into: &effects)
            } else if text != page.text || (wanted != nil && level != page.brightness) {
                // A brightness has no command of its own: it goes with the text, and only when it changes.
                let change = level == page.brightness ? nil : level
                send(.hub(.updateText),
                     EvenHubCommands.updateText(page.page, text: text, brightness: change, magic: magic),
                     text: text, brightness: change, at: now, into: &effects)
            } else if wanted == nil {
                startBlankTimer(into: &effects)
            } else {
                // Shown in full: whatever trouble it took is over.
                recreations = 0
            }
        }
    }

    /// The brightness to draw at.
    private var level: Int { brightnessRefused ? EvenTextBrightness.standard : brightness }

    /// Creates a page with what is wanted, or sets a timer for when one may be created. Each has its
    /// own name, one sent again included, so that what the glasses say of the last is not taken for
    /// this one's.
    private mutating func createPage(at now: TimeInterval, into effects: inout [Effect]) {
        let delay = createDelay(at: now)
        if delay > 0 {
            guard !waitsToCreate else { return }
            waitsToCreate = true
            effects.append(.startTimer(.createPage, seconds: delay, generation: attempt))
            return
        }
        stopWaitingToCreate(into: &effects)
        if replacesLostPage {
            replacesLostPage = false
            recreatedAt = now
            recreations += 1
        }
        let next = EvenHubPage(session: nextPageSession)
        nextPageSession = nextPageSession == .max ? 1 : nextPageSession + 1
        page = Page(page: next)
        // A page holds less at first than an update can: the rest follows as an update.
        let first = EvenHubText.orBlank(EvenHubText.fitted(wanted ?? "", maximumBytes: EvenHubCommands.maximumPageTextBytes))
        let change = level == EvenTextBrightness.standard ? nil : level
        send(.hub(.createPage), EvenHubCommands.createPage(next, text: first, brightness: change, magic: nextMagic),
             text: first, brightness: change, at: now, into: &effects)
    }

    private mutating func stopWaitingToCreate(into effects: inout [Effect]) {
        guard waitsToCreate else { return }
        waitsToCreate = false
        effects.append(.cancelTimer(.createPage))
    }

    private mutating func startBlankTimer(into effects: inout [Effect]) {
        guard !blankTimerRuns else { return }
        blankTimerRuns = true
        effects.append(.startTimer(.blankPage, seconds: Self.blankPageLifetime, generation: attempt))
    }

    private mutating func stopBlankTimer(into effects: inout [Effect]) {
        guard blankTimerRuns else { return }
        blankTimerRuns = false
        effects.append(.cancelTimer(.blankPage))
    }

    private mutating func send(_ kind: EvenCommandKind, _ payload: [UInt8], text: String? = nil,
                               brightness: Int? = nil, at now: TimeInterval, into effects: inout [Effect]) {
        let service: UInt8, flags: UInt8, side: EvenSide
        switch kind {
        case .role: (service, flags, side) = (EvenService.deviceSettings, EvenRole.flags, EvenRole.side)
        case .timeSync: (service, flags, side) = (EvenService.deviceSettings, EvenTimeSync.flags, EvenTimeSync.side)
        case .hub: (service, flags, side) = (EvenService.evenHub, EvenHubCommands.flags, EvenHubCommands.side)
        }
        let magic = takeMagic(), sequence = takeSequence()
        guard let write = makeWrite(payload, service: service, flags: flags, sequence: sequence, to: side) else {
            record(EvenCommandRecord(kind: kind, seconds: 0, outcome: .writeFailed))
            end(failure: EvenFailure(reason: .writeFailed, side: side), into: &effects)
            return
        }
        command = Command(kind: kind, magic: magic, sequence: sequence, writeID: write.id, sentAt: now, text: text,
                          brightness: brightness)
        effects.append(.write(write, generation: temple(side).generation))
        effects.append(.startTimer(.command, seconds: Self.stepTimeout, generation: attempt))
    }

    private mutating func makeWrite(_ payload: [UInt8], service: UInt8, flags: UInt8, sequence: UInt8,
                                    to side: EvenSide) -> EvenWrite? {
        guard let length = temple(side).maximumWriteLength,
              let packets = EvenPacket.fragments(service: service, flags: flags, sequence: sequence,
                                                 payload: payload, maximumWriteLength: length) else { return nil }
        lastWriteID += 1
        return EvenWrite(id: lastWriteID, side: side, packets: packets.map { $0.encoded() })
    }

    private func scheduleHeartbeat(into effects: inout [Effect]) {
        effects.append(.startTimer(.heartbeat, seconds: EvenHubCommands.heartbeatInterval, generation: attempt))
    }

    /// Both temples are in, and pages can be drawn.
    private mutating func finishSetup(into effects: inout [Effect]) {
        setup = .done
        scheduleKeepAlive(into: &effects)
    }

    private func scheduleKeepAlive(into effects: inout [Effect]) {
        effects.append(.startTimer(.keepAlive, seconds: Self.keepAliveInterval, generation: attempt))
    }

    /// A heartbeat to each temple that has no other traffic. It isn't a `command`: it holds nothing up, and
    /// an answer, a refusal or a silence changes nothing.
    private mutating func keepLinksInUse(into effects: inout [Effect]) {
        for side in EvenSide.allCases {
            // A page's own heartbeats, or the command in flight, keep this one in use.
            if side == EvenHubCommands.side, page != nil || command != nil { continue }
            guard let write = makeWrite(EvenHubCommands.heartbeat(magic: takeMagic()), service: EvenService.evenHub,
                                        flags: EvenHubCommands.flags, sequence: takeSequence(), to: side) else { continue }
            effects.append(.write(write, generation: temple(side).generation))
        }
    }

    private mutating func show(_ command: Command, into effects: inout [Effect]) {
        if let brightness = command.brightness { page?.brightness = brightness }
        guard let text = command.text else { return }
        page?.text = text
        effects.append(.shown(text))
    }

    // MARK: - Timers

    private mutating func handle(_ timer: EvenTimer, generation: Int, at now: TimeInterval,
                                 into effects: inout [Effect]) {
        switch timer {
        case .temple(let side):
            let current = temple(side)
            guard generation == current.generation else { return }
            switch current.phase {
            case .connecting: lose(side, .connectTimedOut, at: now, into: &effects)
            case .discovering: lose(side, .discoveryTimedOut, at: now, into: &effects)
            case .subscribing: lose(side, .subscribeFailed, at: now, into: &effects)
            case .signingIn:
                let outcome: EvenSignInOutcome
                if current.acknowledged {
                    outcome = .acknowledgedOnly
                } else {
                    outcome = current.pushed ? .pushedOnly : .noAnswer
                }
                update(side) { $0.signIn = outcome }
                lose(side, .signInTimedOut, at: now, into: &effects)
            case .idle, .waiting, .signedIn, .disconnected: return
            }
        case .command:
            guard generation == attempt, let command else { return }
            timedOut(command, at: now, into: &effects)
        case .heartbeat:
            guard generation == attempt, isPageUp else { return }
            heartbeatDue = true
            advance(at: now, into: &effects)
        case .keepAlive:
            guard generation == attempt, setup == .done else { return }
            keepLinksInUse(into: &effects)
            scheduleKeepAlive(into: &effects)
        case .blankPage:
            guard generation == attempt, blankTimerRuns else { return }
            blankTimerRuns = false
            takingDown = page != nil
            advance(at: now, into: &effects)
        case .createPage:
            guard generation == attempt, waitsToCreate else { return }
            // The wait is over, whatever rounding makes of the time.
            waitsToCreate = false
            shutDownAt = nil
            recreatedAt = nil
            advance(at: now, into: &effects)
        }
    }

    /// No answer in time. It is always recorded; what else it means depends on the command and on how
    /// many of its kind went unanswered in a row. What is still owed is sent again by `advance`.
    private mutating func timedOut(_ command: Command, at now: TimeInterval, into effects: inout [Effect]) {
        finish(.timedOut, at: now, into: &effects)
        let count = (unanswered[command.kind] ?? 0) + 1
        unanswered[command.kind] = count
        let isLast = count >= Self.unansweredLimit(command.kind)
        switch command.kind {
        case .timeSync:
            // A page needs no clock.
            finishSetup(into: &effects)
        case .role:
            if isLast {
                end(failure: EvenFailure(reason: .roleTimedOut, side: EvenRole.side), into: &effects)
                return
            }
        case .hub(.updateText):
            // It may have been drawn or not, so whatever is wanted now has to be sent.
            page?.text = nil
            if command.brightness != nil { page?.brightness = nil }
            if isLast {
                pageGone(at: now, into: &effects)
                giveUpIfRecreatedEnough(.displayTimedOut, into: &effects)
            }
        case .hub(.shutDownPage):
            // Nothing is on show, so a take-down nobody answered costs nothing: the page counts as down
            // and the link stays. If the link is dead, the next page finds out.
            if isLast {
                unanswered[command.kind] = nil
                shutDownAt = now
                dropPage(into: &effects)
            }
        case .hub(let kind):
            if isLast {
                end(failure: EvenFailure(reason: .displayTimedOut, side: EvenHubCommands.side), into: &effects)
                return
            }
            if kind == .heartbeat { scheduleHeartbeat(into: &effects) }
        }
        advance(at: now, into: &effects)
    }

    // MARK: - Ending

    /// One temple is gone. The other keeps its link, with nothing on the lens.
    private mutating func lose(_ side: EvenSide, _ reason: EvenFailure.Reason, at now: TimeInterval,
                               into effects: inout [Effect]) {
        failure = EvenFailure(reason: reason, side: side)
        close(side, into: &effects)
        // Take the page off the lens that is left. Its answer is not waited for: the page is
        // assumed to close by itself once the heartbeat stops.
        if page != nil, temple(EvenHubCommands.side).phase == .signedIn,
           let write = makeWrite(EvenHubCommands.shutDownPage(magic: takeMagic()), service: EvenService.evenHub,
                                 flags: EvenHubCommands.flags, sequence: takeSequence(), to: EvenHubCommands.side) {
            effects.append(.write(write, generation: temple(EvenHubCommands.side).generation))
            shutDownAt = now
        }
        stopPair(into: &effects)
        // On a first pairing the other temple was waiting for this one. It still gets its turn.
        open(side.other, into: &effects)
    }

    /// The whole link is over: the wearer's wish, or a failure.
    private mutating func end(failure: EvenFailure?, into effects: inout [Effect]) {
        self.failure = failure
        for side in EvenSide.allCases where temple(side).phase != .idle && temple(side).phase != .disconnected {
            close(side, into: &effects)
        }
        stopPair(into: &effects)
        wanted = nil
    }

    private mutating func close(_ side: EvenSide, into effects: inout [Effect]) {
        let wasOpen = temple(side).phase != .waiting
        update(side) {
            $0.phase = .disconnected
            if $0.signIn == .inProgress { $0.signIn = .dropped }
        }
        reassembler.drop(side)
        effects.append(.cancelTimer(.temple(side)))
        if wasOpen { effects.append(.disconnect(side)) }
    }

    /// Everything that needs both temples stops.
    private mutating func stopPair(into effects: inout [Effect]) {
        guard setup != .none else { return }
        if setup == .done { effects.append(.cancelTimer(.keepAlive)) }
        setup = .none
        if command != nil {
            command = nil
            effects.append(.cancelTimer(.command))
        }
        dropPage(into: &effects)
        stopWaitingToCreate(into: &effects)
        unanswered = [:]
        replacesLostPage = false
        recreations = 0
        // What was on the lens is stale by the time the glasses are connected again.
        wanted = nil
    }

    private mutating func dropPage(into effects: inout [Effect]) {
        guard page != nil else { return }
        if let kind = command?.kind, case .hub = kind {
            command = nil
            effects.append(.cancelTimer(.command))
        }
        page = nil
        heartbeatDue = false
        takingDown = false
        unanswered[.hub(.updateText)] = nil
        stopBlankTimer(into: &effects)
        effects.append(.cancelTimer(.heartbeat))
    }

    // MARK: - Bookkeeping

    private mutating func finish(_ outcome: EvenCommandRecord.Outcome, at now: TimeInterval,
                                 into effects: inout [Effect]) {
        guard let command else { return }
        record(EvenCommandRecord(kind: command.kind, seconds: now - command.sentAt, outcome: outcome))
        self.command = nil
        effects.append(.cancelTimer(.command))
    }

    private mutating func record(_ record: EvenCommandRecord) {
        records.append(record)
        if records.count > Self.recordCapacity { records.removeFirst(records.count - Self.recordCapacity) }
    }

    private mutating func updatePhase(into effects: inout [Effect]) {
        let next: EvenLinkPhase
        if attempt == 0 {
            next = .idle
        } else if left.phase.isInProgress || right.phase.isInProgress {
            next = .connecting
        } else {
            switch (left.phase == .signedIn, right.phase == .signedIn) {
            case (true, true): next = setup == .done ? .ready : .preparing
            case (true, false): next = .oneSideConnected(missing: .right)
            case (false, true): next = .oneSideConnected(missing: .left)
            case (false, false): next = .disconnected
            }
        }
        guard next != phase else { return }
        phase = next
        // A text given while connecting is stale by the time the glasses are connected again.
        if next != .connecting, !next.isConnected { wanted = nil }
        effects.append(.phaseChanged(next))
    }

    private func startTimer(_ timer: EvenTimer, _ seconds: TimeInterval, into effects: inout [Effect]) {
        guard case .temple(let side) = timer else { return }
        effects.append(.startTimer(timer, seconds: seconds, generation: temple(side).generation))
    }

    private mutating func set(_ temple: Temple, _ side: EvenSide) {
        switch side {
        case .left: left = temple
        case .right: right = temple
        }
    }

    private mutating func update(_ side: EvenSide, _ change: (inout Temple) -> Void) {
        switch side {
        case .left: change(&left)
        case .right: change(&right)
        }
    }

    /// 1 to 255 and round again: the glasses repeat only the low byte, and 0 reads as absent.
    private var nextMagic: UInt8 { lastMagic == 255 ? 1 : lastMagic + 1 }

    private mutating func takeMagic() -> UInt8 {
        lastMagic = nextMagic
        return lastMagic
    }

    private mutating func takeSequence() -> UInt8 {
        lastSequence = lastSequence == 255 ? 1 : lastSequence + 1
        return lastSequence
    }
}
