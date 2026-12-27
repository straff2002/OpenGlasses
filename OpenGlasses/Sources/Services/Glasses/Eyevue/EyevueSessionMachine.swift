import Foundation

// These say how far any one Bluetooth link has come, and nothing about HeyCyan.
typealias EyevueLinkPhase = HeyCyanLinkPhase
typealias EyevueConnectOutcome = HeyCyanConnectOutcome
typealias EyevueBluetoothState = HeyCyanBluetoothState

/// The session state machine for one pair of EYEVUE glasses (Plan OZ). Pure: the session object feeds it
/// transport events, replies and ticks with the time, and performs its effects.
///
/// Once the channel is ready the opening requests go out, ``openingPace`` apart: the clock (the glasses date
/// their own photos with it), the versions, the maker's codes, the abilities and the battery. Replies are not waited
/// for, so one that never comes holds nothing up.
struct EyevueSessionMachine {

    static let openingPace: TimeInterval = 0.15
    /// From the request to the channel being ready. Longer than HeyCyan's because iOS may put up its
    /// pairing alert on the way, and somebody has to read it.
    static let connectTimeout: TimeInterval = 30

    enum Input: Equatable {
        case connectRequested
        case linkConnected
        case channelReady
        case serviceMissing
        case notification(EyevueNotification)
        case disconnected
        case tick
    }

    enum Effect: Equatable {
        case send(EyevueCommand)
        case phaseChanged(EyevueLinkPhase)
        /// The connect took too long. Drop the link and say `disconnected`.
        case connectTimedOut
    }

    enum OpeningStep: String, CaseIterable, Equatable {
        case clock, versions, project, abilities, battery
    }

    var makeClock: () -> EyevueClock = { EyevueClock(date: Date()) }

    private(set) var phase: EyevueLinkPhase = .idle
    private var pendingOpening: [OpeningStep] = []
    private var nextOpeningAt: TimeInterval = 0
    private var connectDeadline: TimeInterval?
    /// The opening requests sent, and those answered, the last time a link opened. Kept after the link
    /// goes, because that is when a report is made.
    private(set) var openingSent: Set<OpeningStep> = []
    private(set) var openingAnswered: Set<OpeningStep> = []

    private(set) var battery: EyevueBattery?
    private(set) var versions: EyevueVersions?
    private(set) var project: String?
    private(set) var abilities: UInt32?

    var isReady: Bool { phase == .ready }

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Effect] {
        switch input {
        case .connectRequested:
            connectDeadline = now + Self.connectTimeout
            pendingOpening = []
            openingSent = []
            openingAnswered = []
            battery = nil
            versions = nil
            project = nil
            abilities = nil
            return move(to: .connecting)

        case .linkConnected:
            guard phase == .connecting else { return [] }
            return move(to: .discovering)

        case .channelReady:
            guard phase == .discovering else { return [] }
            connectDeadline = nil
            pendingOpening = OpeningStep.allCases
            nextOpeningAt = now
            return move(to: .opening) + sendOpening(at: now)

        case .serviceMissing:
            guard phase == .connecting || phase == .discovering else { return [] }
            connectDeadline = nil
            return move(to: .notThisFamily)

        case .notification(let notification):
            note(notification)
            return []

        case .disconnected:
            connectDeadline = nil
            pendingOpening = []
            // "Not these glasses" stays the answer after they have been let go.
            guard phase != .idle, phase != .notThisFamily else { return [] }
            return move(to: .disconnected)

        case .tick:
            if let deadline = connectDeadline, now >= deadline {
                connectDeadline = nil
                return [.connectTimedOut]
            }
            return sendOpening(at: now)
        }
    }

    private mutating func sendOpening(at now: TimeInterval) -> [Effect] {
        guard phase == .opening, now >= nextOpeningAt, let step = pendingOpening.first else { return [] }
        pendingOpening.removeFirst()
        nextOpeningAt = now + Self.openingPace
        openingSent.insert(step)
        let command: EyevueCommand
        switch step {
        case .clock: command = .clock(makeClock())
        case .versions: command = .versions
        case .project: command = .project
        case .abilities: command = .abilities
        case .battery: command = .battery
        }
        return [.send(command)] + (pendingOpening.isEmpty ? move(to: .ready) : [])
    }

    private mutating func note(_ notification: EyevueNotification) {
        switch notification {
        case .battery(let reading):
            battery = reading
            answered(.battery)
        case .versions(let reading):
            versions = reading
            answered(.versions)
        case .project(let name, let customer):
            project = "\(name) \(customer)"
            answered(.project)
        case .abilities(let mask):
            abilities = mask
            answered(.abilities)
        case .clockAccepted:
            answered(.clock)
        case .photoAnswered, .audio, .other:
            break
        }
    }

    private mutating func answered(_ step: OpeningStep) {
        if openingSent.contains(step) { openingAnswered.insert(step) }
    }

    private mutating func move(to next: EyevueLinkPhase) -> [Effect] {
        guard phase != next else { return [] }
        phase = next
        return [.phaseChanged(next)]
    }
}
