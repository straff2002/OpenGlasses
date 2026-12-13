import Foundation

/// The wearer's HeyCyan pairing flow, as a pure state machine (Plan OC P1): the notes before you
/// start, scan and pick, connect, what the glasses say, the lock, and a test photo.
///
/// The screen feeds it the wearer's presses and the session's readings and performs the effects it
/// returns. Every effect answers one press: nothing here retries, polls or loops. In particular a
/// lock is re-checked only by "Check again", once per press, and the flow never touches the
/// authorisation itself — it can only ask the glasses whether they are still locked.
struct HeyCyanPairingFlow: Equatable {

    enum Stage: Equatable, Sendable {
        /// The notes: close the HeyCyan app, pair the audio, what to expect.
        case beforeYouStart
        /// Scanning; the wearer picks the glasses from the list.
        case choosing
        case connecting
        case ready
        /// Connected, but the device is not this kind of glasses.
        case notThisFamily
        /// The link went down, or never came up.
        case disconnected
    }

    enum Photo: Equatable, Sendable {
        case none
        case taking
        case took(bytes: Int, seconds: Double)
        case failed(String)
    }

    enum Input: Equatable, Sendable {
        /// "Continue" on the notes.
        case begin
        case scanAgain
        case pick(UUID)
        case linkPhase(HeyCyanLinkPhase)
        case lock(HeyCyanLockState)
        case checkAgain
        /// The answer to a "Check again" did not change the lock within the screen's wait.
        case lockAnswerTimedOut
        case reconnect
        case takeTestPhoto
        case photoTaken(bytes: Int, seconds: Double)
        case photoFailed(String)
        case forget
    }

    enum Effect: Equatable, Sendable {
        case startScan
        case stopScan
        /// Store the chosen peripheral's identifier, the only thing the flow keeps.
        case remember(UUID)
        case connect(UUID)
        case disconnect
        /// Forget the stored identifier.
        case forget
        /// Ask the glasses once whether they are still locked.
        case reprobeLock
        case takePhoto
    }

    private(set) var stage: Stage = .beforeYouStart
    private(set) var chosen: UUID?
    private(set) var lock: HeyCyanLockState = .unknown
    /// A "Check again" is waiting for its answer; a second press sends nothing.
    private(set) var awaitingLockAnswer = false
    private(set) var photo: Photo = .none
    /// How many times the wearer pressed "Check again" — for the report, never a reason to retry.
    private(set) var lockChecks = 0

    /// - Parameter remembered: a pair chosen before, which "Continue" connects instead of scanning.
    init(remembered: UUID? = nil) {
        chosen = remembered
    }

    var canCheckAgain: Bool { stage == .ready && lock == .locked && !awaitingLockAnswer }
    var canTakeTestPhoto: Bool { stage == .ready && lock != .locked && photo != .taking }
    var canReconnect: Bool { chosen != nil && (stage == .disconnected || stage == .notThisFamily) }

    mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .begin:
            guard stage == .beforeYouStart else { return [] }
            if let chosen {
                stage = .connecting
                return [.connect(chosen)]
            }
            stage = .choosing
            return [.startScan]

        case .scanAgain:
            guard stage != .connecting else { return [] }
            stage = .choosing
            return [.startScan]

        case .pick(let id):
            guard stage == .choosing else { return [] }
            chosen = id
            stage = .connecting
            lock = .unknown
            photo = .none
            return [.stopScan, .remember(id), .connect(id)]

        case .linkPhase(let phase):
            // The notes and the list stay up until the wearer acts; only a connection in flight or
            // up follows the link.
            guard stage != .beforeYouStart, stage != .choosing else { return [] }
            switch phase {
            case .idle: break
            case .connecting, .discovering, .opening: stage = .connecting
            case .ready: stage = .ready
            case .notThisFamily: stage = .notThisFamily
            case .disconnected:
                stage = .disconnected
                awaitingLockAnswer = false
            }
            return []

        case .lock(let next):
            if next != lock { awaitingLockAnswer = false }
            lock = next
            return []

        case .checkAgain:
            guard canCheckAgain else { return [] }
            awaitingLockAnswer = true
            lockChecks += 1
            return [.reprobeLock]

        case .lockAnswerTimedOut:
            awaitingLockAnswer = false
            return []

        case .reconnect:
            guard canReconnect, let chosen else { return [] }
            stage = .connecting
            return [.connect(chosen)]

        case .takeTestPhoto:
            guard canTakeTestPhoto else { return [] }
            photo = .taking
            return [.takePhoto]

        case .photoTaken(let bytes, let seconds):
            guard photo == .taking else { return [] }
            photo = .took(bytes: bytes, seconds: seconds)
            return []

        case .photoFailed(let message):
            guard photo == .taking else { return [] }
            photo = .failed(message)
            return []

        case .forget:
            chosen = nil
            lock = .unknown
            photo = .none
            awaitingLockAnswer = false
            stage = .choosing
            return [.disconnect, .forget, .startScan]
        }
    }
}

// MARK: - Words

extension HeyCyanPairingFlow {

    /// The notes shown before anything is scanned, in order.
    static let beforeYouStartNotes: [String] = [
        String(localized: "Close the HeyCyan app fully: swipe it away in the app switcher. The glasses talk to one app at a time."),
        String(localized: "For sound, pair the glasses' audio in the phone's Bluetooth settings. That pairing is separate from this one."),
        String(localized: "Photos take a few seconds each and are small. These glasses have no live video."),
        String(localized: "Connecting happens only when you press it, and only while this app is open."),
    ]

    /// What the wearer is told after a "Check again" that did not unlock the glasses.
    static let stillLocked = String(localized: "Still locked. Open the HeyCyan app until it shows the glasses connected, close it fully, then check again.")

    /// The test photo's one-line summary: kilobytes and seconds, the measure testers send back.
    static func photoSummary(bytes: Int, seconds: Double, pixelSize: (width: Int, height: Int)?) -> String {
        let kilobytes = (Double(bytes) / 1024).formatted(.number.precision(.fractionLength(1)))
        let time = seconds.formatted(.number.precision(.fractionLength(1)))
        if let pixelSize {
            return String(localized: "\(pixelSize.width)×\(pixelSize.height), \(kilobytes) KB in \(time) s")
        }
        return String(localized: "\(kilobytes) KB in \(time) s")
    }
}
