import Foundation

/// The wearer's pairing flow for EYEVUE glasses, as a pure state machine (Plan OZ): the notes, scan and
/// pick, connect, and a test photo. The screen feeds it presses and the link's phase, and performs what it
/// returns. Every effect answers one press; nothing here retries.
struct EyevuePairingFlow: Equatable {

    enum Stage: Equatable, Sendable {
        case beforeYouStart
        case choosing
        case connecting
        case ready
        case notThisFamily
        case disconnected
    }

    enum Photo: Equatable, Sendable {
        case none
        case taking
        case took(bytes: Int, seconds: Double)
        case failed(String)
    }

    enum Input: Equatable, Sendable {
        case begin
        case scanAgain
        case pick(UUID, name: String)
        case linkPhase(EyevueLinkPhase)
        case reconnect
        case takeTestPhoto
        case photoTaken(bytes: Int, seconds: Double)
        case photoFailed(String)
        case forget
    }

    enum Effect: Equatable, Sendable {
        case startScan
        case stopScan
        case remember(UUID, name: String)
        case connect(UUID)
        case disconnect
        case forget
        case takePhoto
    }

    private(set) var stage: Stage = .beforeYouStart
    private(set) var chosen: UUID?
    private(set) var photo: Photo = .none

    /// - Parameter remembered: a pair chosen before, which "Continue" connects instead of scanning.
    init(remembered: UUID? = nil) { chosen = remembered }

    var canTakeTestPhoto: Bool { stage == .ready && photo != .taking }
    var canReconnect: Bool { chosen != nil && (stage == .disconnected || stage == .notThisFamily) }

    mutating func handle(_ input: Input) -> [Effect] {
        switch input {
        case .begin:
            guard stage == .beforeYouStart else { return [] }
            guard let chosen else {
                stage = .choosing
                return [.startScan]
            }
            stage = .connecting
            return [.connect(chosen)]

        case .scanAgain:
            guard stage == .choosing else { return [] }
            return [.startScan]

        case .pick(let id, let name):
            guard stage == .choosing else { return [] }
            chosen = id
            stage = .connecting
            photo = .none
            return [.stopScan, .remember(id, name: name), .connect(id)]

        case .linkPhase(let phase):
            // The notes and the list stay up until the wearer acts.
            guard stage != .beforeYouStart, stage != .choosing else { return [] }
            switch phase {
            case .idle: break
            case .connecting, .discovering, .opening: stage = .connecting
            case .ready: stage = .ready
            case .notThisFamily: stage = .notThisFamily
            case .disconnected: stage = .disconnected
            }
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
            photo = .none
            stage = .choosing
            return [.disconnect, .forget, .startScan]
        }
    }

    // MARK: Words

    static let beforeYouStartNotes: [String] = [
        String(localized: "Close the EYEVUE app fully: swipe it away in the app switcher. The glasses talk to one app at a time."),
        String(localized: "To talk and listen through the glasses, pair them in the iPhone's Settings › Bluetooth too. That pairing is separate from this one."),
        String(localized: "Photos take about three seconds each and are small, so fine print can't be read from them. There is no live video from these glasses."),
        String(localized: "Connecting happens only when you press it, and only while this app is open."),
    ]
}
