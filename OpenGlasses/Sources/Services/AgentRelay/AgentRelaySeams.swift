import Foundation

/// What `AgentRelayCoordinator` needs from the rest of the app (Plan OB P2), as protocols so it runs
/// headless in tests.

/// The clock, and one wake-up. A later `wake` replaces the one before it.
@MainActor
protocol AgentRelayClock: AnyObject {
    var now: Date { get }
    /// Runs `perform` once at `date`. nil cancels.
    func wake(at date: Date?, perform: @escaping @MainActor () async -> Void)
}

/// What covers the wearer now, already verified by `StoreKitService` and `LicenseService`.
struct AgentRelaySubscription: Equatable, Sendable {
    var store: AgentRelayEligibility.StoreSubscription?
    var licence: AgentRelayEligibility.TeamLicence?
    /// What the relay is sent. Never logged.
    var proof: AgentRelayWire.Proof?

    static let none = AgentRelaySubscription()
}

/// Facts about this moment, read each time a decision is made.
@MainActor
protocol AgentRelayEnvironment: AnyObject {
    var agentModeOn: Bool { get }
    var medicalMode: Bool { get }
    /// `Config.agentRelayHost`: the build's relay, unless a developer changed or cleared it.
    var relayHost: String { get }
    var testRelayOn: Bool { get }
    /// `Config.agentAddressesEnabled`: on until the wearer turns it off.
    var switchedOn: Bool { get }
    /// nil: not connected, or not known.
    var glassesWorn: Bool? { get }
    /// Whether the app may speak at all: it is in front, or a voice session is running.
    var canSpeak: Bool { get }
    /// `AgentSpeechRoute`: false when an agent would be heard from the phone's own speaker.
    var routeAllowsSpeech: Bool { get }
    var inQuietHours: Bool { get }
    /// Someone is speaking, or the assistant is mid-turn.
    var conversationBusy: Bool { get }
    /// The app has just come forward, or the glasses have just connected, and the microphone and the
    /// audio route are still being set up (`AgentSpeechSettling`). A line started now can be cut off.
    var audioSettling: Bool { get }
    var phoneLocked: Bool { get }
    var fieldAssistOn: Bool { get }
    func subscription() async -> AgentRelaySubscription
}

extension AgentRelayEnvironment {
    /// Whether words that aren't the wearer's or the app's may be said now: an agent's, or a paired
    /// computer's (`ComputerMessages`). The one place the moment is read into the policy.
    func delivery(of id: String, urgency: AgentRelayMessage.Urgency, createdAt: Date, receivedAt: Date, busy: Bool,
                  deliveredIDs: Set<String>, now: Date) -> AgentRelayDeliveryPolicy.Decision {
        AgentRelayDeliveryPolicy.decide(.init(
            messageID: id, urgency: urgency, createdAt: createdAt, receivedAt: receivedAt,
            // Known to be worn, and the app is able to speak into them.
            glassesWorn: canSpeak ? glassesWorn : nil, inQuietHours: inQuietHours,
            routeAllowsSpeech: routeAllowsSpeech, conversationBusy: busy, deliveredIDs: deliveredIDs, now: now))
    }
}

/// How a spoken question ended.
enum AgentVoiceAnswer: Equatable, Sendable {
    case allowed
    case refused
    /// Another question was open, so this one was never asked. Try again later.
    case notAsked
    /// Taken back by `withdrawVoiceAsk`.
    case withdrawn
}

/// How a line said in the wearer's ear ended.
enum AgentSpokenResult: Equatable, Sendable {
    /// Played to its end. Not proof that it was heard.
    case said
    /// Stopped before its end: by the wearer, another line, or the audio going away.
    case cutShort
    /// Never said, or the voice failed: muted, the route refused it, or no engine could speak it.
    case notSaid

    init(_ outcome: SpeechDeliveryOutcome) {
        switch outcome {
        case .completed: self = .said
        case .interrupted: self = .cutShort
        case .suppressed, .failed: self = .notSaid
        }
    }
}

/// Whether the audio is still being set up after the app came forward or the glasses connected. Pure.
///
/// Both start the wake word again, and that sets the audio session up for listening. A line that is
/// already playing when it happens can lose its route and stop after a word or two.
enum AgentSpeechSettling {
    /// The same wait the notification queue makes after the glasses reconnect.
    static let quietPeriod: TimeInterval = 3
    /// Settling never holds a message longer than this, whatever the audio is doing.
    static let longest: TimeInterval = 10

    /// - Parameters:
    ///   - since: when the app last came forward or the glasses last connected; nil if neither has.
    ///   - audioChanging: the listener is starting, or the app is switching the audio route.
    static func isSettling(since: Date?, audioChanging: Bool, now: Date) -> Bool {
        guard let since else { return false }
        let elapsed = now.timeIntervalSince(since)
        guard elapsed >= 0, elapsed < longest else { return false }
        return elapsed < quietPeriod || audioChanging
    }
}

/// What the coordinator can make happen. The text in these is the agent's: said, shown or stored,
/// never read as an instruction.
@MainActor
protocol AgentRelayActions: AnyObject {
    /// Says a line in the wearer's ear, and how that ended.
    func say(_ line: String) async -> AgentSpokenResult
    /// Puts a line on the notification list, without saying it.
    func list(_ line: String) async
    /// Posts a delivered message as a notification, under the agent's name.
    func postMessage(_ text: String, from addressName: String)
    /// Adds a delivered message to the conversation on screen and to History, under the agent's name.
    /// Shown only: it is never sent to a model.
    func showInConversation(_ text: String, from addressName: String)
    /// Adds a note marked as from the agent.
    func addNote(_ text: String, from addressName: String) async -> Bool
    func setReminder(_ text: String, when: Date, from addressName: String) async -> Bool
    /// Asks through the spoken-consent path and waits for the answer.
    func askByVoice(_ ask: AgentRelayAsk) async -> AgentVoiceAnswer
    func withdrawVoiceAsk(_ id: String)
    /// Posts a notification with Allow and Don't allow. False when notifications are off.
    func postApproval(_ ask: AgentRelayAsk) async -> Bool
    func withdrawApproval(_ id: String)
}

/// Something an agent wants that the wearer has not answered yet.
struct AgentRelayAsk: Equatable, Identifiable, Sendable {

    enum Stage: Equatable, Sendable {
        /// Glasses worn, conversation busy.
        case waitingForPause
        case waitingForQuietHoursToEnd
        case askingByVoice
        /// A notification is up.
        case notificationPosted
        /// Notifications are off, so only the screen asks.
        case onScreenOnly
    }

    /// Opaque: the same for the same message after a relaunch, and says nothing about it.
    let id: String
    let addressID: UUID
    /// The wearer's name for the address.
    let addressName: String
    let tool: AgentTool
    /// The agent's words.
    let text: String
    /// A reminder's time.
    let when: Date?
    let receivedAt: Date
    var stage: Stage

    var expiresAt: Date { receivedAt.addingTimeInterval(AgentRelayLimits.requestLifetime) }

    /// Longest stretch of the agent's text read out in a question.
    static let maxSpokenText = 300

    /// "Claude wants to set a reminder: Water the plants, at 9:00 AM. Allow?"
    var question: String {
        switch tool {
        case .addReminder:
            let time = when.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            return String(localized: "\(addressName) wants to set a reminder: \(spokenText), \(time). Allow?")
        case .addNote:
            return String(localized: "\(addressName) wants to add a note: \(spokenText). Allow?")
        case .tellWearer:
            return String(localized: "\(addressName) wants to tell you something. Allow?")
        default:
            return String(localized: "\(addressName) wants to use Avenkin. Allow?")
        }
    }

    /// What the consent card shows after "Claude wants: ".
    var summary: String {
        switch tool {
        case .addReminder:
            let time = when.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            return String(localized: "set a reminder: \(text), \(time)", comment: "Follows 'Claude wants: '. The reminder's words, then its time.")
        case .addNote: return String(localized: "add a note: \(text)", comment: "Follows 'Claude wants: '.")
        case .tellWearer: return String(localized: "tell you something", comment: "Follows 'Claude wants: '.")
        default: return String(localized: "use Avenkin", comment: "Follows 'Claude wants: '.")
        }
    }

    private var spokenText: String {
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
        guard line.count > Self.maxSpokenText else { return line }
        return String(localized: "\(String(line.prefix(Self.maxSpokenText))), and more on your phone")
    }
}
