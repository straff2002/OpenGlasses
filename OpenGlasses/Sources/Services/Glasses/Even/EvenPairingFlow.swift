import Foundation

/// The wearer's Even G2 pairing flow, as a pure state machine: the notes before you start, scan and
/// pick, connect both temples, the test card, and a tap to show input arrives.
///
/// The screen feeds it the wearer's presses and the session's readings, and performs the effects it
/// returns. Every effect answers one press: nothing here retries, polls or loops.
struct EvenPairingFlow: Equatable, Sendable {

    enum Problem: Equatable, Sendable {
        /// The scan ended with no Even G2 glasses in sight.
        case nothingFound
        /// The scan ended having seen one temple of a pair.
        case oneTempleFound(missing: EvenSide)
        /// One temple signed in and the other did not.
        case oneSideConnected(missing: EvenSide)
        /// The link failed or went down.
        case link(EvenFailure)
        /// The link is down with no reason given: it was disconnected from elsewhere.
        case disconnected
        case testCardNotShown
    }

    enum Stage: Equatable, Sendable {
        case beforeYouStart
        /// Scanning; the wearer picks a pair from the list.
        case scanning
        case connecting
        /// Both temples have signed in and pages can be drawn.
        case signedIn
        /// The test card is on its way to the lens.
        case showingTestCard
        /// The test card is up. A tap on a temple is waited for, and can be skipped.
        case testCardShown
        case done
        case failed(Problem)
    }

    enum Input: Equatable, Sendable {
        /// "Continue" on the notes.
        case begin
        case scanAgain
        case found([EvenFoundPair])
        /// The screen's scan time ran out.
        case scanEnded
        /// Pick a pair from the list, by `EvenFoundPair.id`.
        case pick(String)
        case link(EvenLinkPhase, failure: EvenFailure?)
        case reconnect
        case showTestCard
        case testCardShown
        case testCardNotShown
        case templeInput(EvenInput)
        case skipTap
        case forget
    }

    enum Effect: Equatable, Sendable {
        case startScan
        case stopScan
        /// Store the pair's two peripheral identifiers, the only things the flow keeps.
        case remember(left: UUID, right: UUID)
        /// Connect the stored pair, once.
        case connect(firstPairing: Bool)
        case disconnect
        /// Forget the stored identifiers.
        case forget
        case showTestCard
        case clearTestCard
    }

    private(set) var stage: Stage = .beforeYouStart
    /// Pairs seen in this scan, both complete and not.
    private(set) var pairs: [EvenFoundPair] = []
    private(set) var hasChosenGlasses: Bool
    /// A temple tap arrived while the test card was up. Nil until it did, or the wearer skipped it.
    private(set) var tapArrived: Bool?
    private var hasConnected: Bool

    /// - Parameter remembered: a pair was chosen before, which "Continue" connects instead of scanning.
    init(remembered: Bool = false) {
        hasChosenGlasses = remembered
        hasConnected = remembered
    }

    /// The pairs that can be picked.
    var choices: [EvenFoundPair] { pairs.filter(\.isComplete) }

    var canReconnect: Bool {
        guard hasChosenGlasses, case .failed(let problem) = stage else { return false }
        switch problem {
        case .oneSideConnected, .link, .disconnected: return true
        case .nothingFound, .oneTempleFound, .testCardNotShown: return false
        }
    }

    var canShowTestCard: Bool {
        stage == .signedIn || stage == .testCardShown || stage == .failed(.testCardNotShown)
    }

    mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .begin:
            guard stage == .beforeYouStart else { return [] }
            guard hasChosenGlasses else { return scan() }
            stage = .connecting
            return [.connect(firstPairing: false)]

        case .scanAgain:
            guard stage != .connecting, stage != .showingTestCard else { return [] }
            return scan()

        case .found(let seen):
            guard stage == .scanning else { return [] }
            pairs = seen
            return []

        case .scanEnded:
            guard stage == .scanning else { return [] }
            // With a pair to pick from, the list stays up.
            if choices.isEmpty {
                stage = .failed(pairs.first?.missingSide.map(Problem.oneTempleFound) ?? .nothingFound)
            }
            return [.stopScan]

        case .pick(let id):
            guard stage == .scanning, let pair = pairs.first(where: { $0.id == id }),
                  let left = pair.left, let right = pair.right else { return [] }
            hasChosenGlasses = true
            hasConnected = false
            stage = .connecting
            return [.stopScan, .remember(left: left, right: right), .connect(firstPairing: true)]

        case .link(let phase, let failure):
            follow(phase, failure: failure)
            return []

        case .reconnect:
            guard canReconnect else { return [] }
            stage = .connecting
            return [.connect(firstPairing: !hasConnected)]

        case .showTestCard:
            guard canShowTestCard else { return [] }
            stage = .showingTestCard
            tapArrived = nil
            return [.showTestCard]

        case .testCardShown:
            guard stage == .showingTestCard else { return [] }
            stage = .testCardShown
            return []

        case .testCardNotShown:
            guard stage == .showingTestCard else { return [] }
            stage = .failed(.testCardNotShown)
            return []

        case .templeInput:
            // Any of them shows that input arrives.
            return finish(tapArrived: true)

        case .skipTap:
            return finish(tapArrived: false)

        case .forget:
            hasChosenGlasses = false
            hasConnected = false
            return [.disconnect, .forget] + scan()
        }
    }

    private mutating func scan() -> [Effect] {
        pairs = []
        tapArrived = nil
        stage = .scanning
        return [.startScan]
    }

    private mutating func finish(tapArrived arrived: Bool) -> [Effect] {
        guard stage == .testCardShown else { return [] }
        tapArrived = arrived
        stage = .done
        return [.clearTestCard]
    }

    /// The notes, the list and the end stay up until the wearer acts; only a connection in flight or up
    /// follows the link.
    private mutating func follow(_ phase: EvenLinkPhase, failure: EvenFailure?) {
        switch stage {
        case .beforeYouStart, .scanning, .done: return
        case .failed(.nothingFound), .failed(.oneTempleFound): return
        case .connecting, .signedIn, .showingTestCard, .testCardShown, .failed: break
        }
        switch phase {
        case .idle: break
        case .connecting, .preparing: stage = .connecting
        case .ready:
            hasConnected = true
            // The link is said again at every change. Only arriving at ready moves the flow.
            if canMoveToSignedIn { stage = .signedIn }
        case .oneSideConnected(let missing): stage = .failed(.oneSideConnected(missing: missing))
        case .disconnected: stage = .failed(failure.map(Problem.link) ?? .disconnected)
        }
    }

    private var canMoveToSignedIn: Bool {
        switch stage {
        case .connecting, .failed(.link), .failed(.oneSideConnected), .failed(.disconnected): return true
        default: return false
        }
    }
}

// MARK: - Words

extension EvenPairingFlow {

    /// The notes shown before anything is scanned, in order.
    static let beforeYouStartNotes: [String] = [
        String(localized: "Close the Even app fully: swipe it away in the app switcher. The glasses talk to one app at a time."),
        String(localized: "Take the glasses out of their case, unfold them and keep them close to the phone. Each temple connects by itself, and both are needed."),
        String(localized: "These glasses have no camera and no speaker. Photos and video use this iPhone's camera, and you talk and listen through the phone or earbuds."),
        String(localized: "If the glasses' own assistant answers when you talk to this app, switch its wake word off in the Even app."),
        String(localized: "The glasses connect when you press Connect, or once by themselves when the app first has something to show, and only while this app is open."),
    ]

    /// A pair in the list: the last four characters of its serial number, never the whole of it.
    static func name(of pair: EvenFoundPair) -> String {
        String(localized: "Even G2 glasses ending in \(pair.ending)")
    }

    /// What the test card puts on the lens.
    static let testCardText = String(localized: "Test card\n\nIf you can read this in both lenses, the display works.\n\nTap a temple once.")

    /// What went wrong and what to do about it.
    static func message(for problem: Problem) -> String {
        switch problem {
        case .nothingFound:
            return String(localized: "No Even G2 glasses in sight. Take them out of their case, close the Even app fully, and look again.")
        case .oneTempleFound(.left), .oneSideConnected(.left):
            return leftMissing
        case .oneTempleFound(.right), .oneSideConnected(.right):
            return rightMissing
        case .link(let failure):
            return message(for: failure.reason)
        case .disconnected:
            return String(localized: "The glasses are disconnected.")
        case .testCardNotShown:
            return String(localized: "The glasses didn't show the test card. Try it again.")
        }
    }

    static let leftMissing = String(localized: "The left temple is missing. Bring both temples close to the phone, then try again.")
    static let rightMissing = String(localized: "The right temple is missing. Bring both temples close to the phone, then try again.")

    static func message(for reason: EvenFailure.Reason) -> String {
        switch reason {
        case .connectTimedOut, .couldNotConnect:
            return String(localized: "The glasses didn't connect. Close the Even app fully, bring both temples close to the phone, then try again.")
        case .serviceMissing, .discoveryTimedOut:
            return String(localized: "The glasses connected but don't answer the way Even G2 glasses do. Send a report so we can see what they said.")
        case .subscribeFailed:
            return String(localized: "The glasses connected but wouldn't talk to this app. If the iPhone asks to pair, accept it, then try again.")
        case .signInTimedOut, .signInRefused:
            return String(localized: "The glasses didn't finish signing in. Close the Even app fully, then try again.")
        case .roleTimedOut, .timeSyncTimedOut, .displayTimedOut, .writeFailed, .commandRefused:
            return String(localized: "The glasses stopped answering. Try again, and send a report if it keeps happening.")
        case .linkDropped:
            return String(localized: "The glasses disconnected. Bring both temples close to the phone, then try again.")
        }
    }
}
