import Foundation

/// Whether "Your agents" works in this build and mode (Plan OB P2). Pure.
///
/// Unavailable means nothing checks in and nothing is said. It deletes nothing: the addresses stay
/// on the phone and work again when the reason goes away.
enum AgentRelayAvailability: Equatable, Sendable {
    case available(Relay)
    case unavailable(Reason)

    /// Where a new address is made.
    enum Relay: Equatable, Sendable {
        case hosted(host: String)
        /// The developer switch: `InMemoryAgentRelay`, in this process.
        case onPhoneTest

        var host: String {
            switch self {
            case .hosted(let host): return host
            case .onPhoneTest: return AgentRelayAvailability.testRelayHost
            }
        }
    }

    enum Reason: String, CaseIterable, Equatable, Sendable {
        case agentModeOff
        /// Medical Compliance (HIPAA mode).
        case medicalMode
        /// No relay host (a developer cleared it), and the test relay is off.
        case noRelay
        /// "Connect your own agents" is off (`ExperimentalFeature.ownAgents`), as it is until the wearer
        /// turns it on.
        case switchedOff
    }

    /// The host written into an address made on the test relay. `.invalid` is reserved and never
    /// resolves, so a test address pasted somewhere reaches nothing.
    static let testRelayHost = "on-phone-test.invalid"

    static func decide(agentModeOn: Bool, medicalMode: Bool, host: String, testRelayOn: Bool,
                       switchedOn: Bool) -> AgentRelayAvailability {
        guard agentModeOn else { return .unavailable(.agentModeOff) }
        guard !medicalMode else { return .unavailable(.medicalMode) }
        guard let relay = relay(host: host, testRelayOn: testRelayOn) else { return .unavailable(.noRelay) }
        guard switchedOn else { return .unavailable(.switchedOff) }
        return .available(relay)
    }

    /// Where an address would be made, whatever the mode or the switch: nil when this build has no
    /// relay, and then the feature isn't shown at all.
    static func relay(host: String, testRelayOn: Bool) -> Relay? {
        if testRelayOn { return .onPhoneTest }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let valid = try? AgentRelayAddress.validHost(trimmed), valid != testRelayHost else { return nil }
        return .hosted(host: valid)
    }

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}
