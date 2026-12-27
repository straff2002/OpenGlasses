import Foundation

/// Which rows of "Your agents" are drawn (Plan OB P2). Pure.
///
/// It asks whether there is a relay rather than reading `AgentRelayAvailability`'s reason, because a
/// mode that comes first in that order would hide that there is none. In Medical Compliance the rows
/// stay, as the gateways' do: the screen says agents can't be connected, and an agent can still be
/// deleted.
struct AgentRelayPlacement: Equatable, Sendable {
    /// Connect your own agents, and with it the Experimental section it is in.
    let showsSwitch: Bool
    /// Your agents and Agent activity.
    let showsScreens: Bool

    init(agentModeOn: Bool, hasRelay: Bool, switchedOn: Bool) {
        showsSwitch = agentModeOn && hasRelay
        showsScreens = showsSwitch && switchedOn
    }
}

/// What the One-time code section shows for an agent that has not signed in (Plan OB P2b). Pure.
///
/// A new code can be made from every case, the first included. The relay takes a code once, at its
/// page. An agent that then fails to finish leaves the code on the phone dead, and a check-in says
/// "not signed in" exactly as it did before the code was typed. The phone cannot tell the two apart,
/// so the wearer is never left to wait out a code's ten minutes.
enum AgentCodeSection: Equatable, Sendable {
    /// A code is out and can still be typed. Another can be made under it.
    case showing(AgentPairingCode)
    /// The last code's ten minutes are over.
    case ranOut
    /// A code is out by the clock, but a code is kept in memory only and Avenkin has closed since.
    case forgotten
    /// No code is out: the agent was signed in and is not any more.
    case signedOut

    /// - Parameter code: the code that can still be used, as `AgentRelayCoordinator.pairingCode(for:)`
    ///   gives it. It wins over what the record says: the record only knows when a code runs out.
    init(code: AgentPairingCode?, signIn: AgentRelayRecord.SignInState) {
        if let code {
            self = .showing(code)
            return
        }
        switch signIn {
        case .codeRanOut: self = .ranOut
        case .waiting: self = .forgotten
        case .signedOut, .connected: self = .signedOut
        }
    }

    var code: AgentPairingCode? {
        if case .showing(let code) = self { return code }
        return nil
    }
}

/// The words on the "Your agents" and "Agent activity" screens that depend on something (Plan OB P2).
enum AgentRelayWording {

    // MARK: - Tools

    /// The tools with a picker. Shortcuts and what an agent may read are not offered yet.
    static let settableTools: [AgentTool] = [.tellWearer, .addNote, .addReminder, .mailboxStatus, .seePicture]

    /// What the tool does, in the wearer's words. nil for one that isn't offered.
    static func words(for tool: AgentTool) -> String? { words(forWireName: tool.wireName) }

    static func words(forWireName name: String) -> String? {
        switch name {
        case AgentTool.tellWearer.wireName: return String(localized: "Say something through your glasses", comment: "What an agent may do.")
        case AgentTool.addNote.wireName: return String(localized: "Add a note", comment: "What an agent may do.")
        case AgentTool.addReminder.wireName: return String(localized: "Set a reminder", comment: "What an agent may do.")
        case AgentTool.mailboxStatus.wireName:
            return String(localized: "Check whether you got its last message", comment: "What an agent may do.")
        case AgentTool.seePicture.wireName:
            return String(localized: "See pictures you send it", comment: "What an agent may do.")
        default: return nil
        }
    }

    /// The relay answers these by itself, so there is no moment at which the wearer could be asked.
    /// A picture is there to be seen only because the wearer sent it.
    private static func isAnsweredByTheRelay(_ tool: AgentTool) -> Bool { tool == .mailboxStatus || tool == .seePicture }

    /// What the picker offers. Ask first is not offered for what the relay answers.
    static func levels(for tool: AgentTool) -> [AgentGrant.Level] {
        isAnsweredByTheRelay(tool) ? [.always, .never] : [.askFirst, .always, .never]
    }

    /// The level the picker shows: for what the relay answers, asking first is the same as Always.
    static func shownLevel(_ grant: AgentGrant, for tool: AgentTool) -> AgentGrant.Level {
        let level = grant.level(for: tool)
        return levels(for: tool).contains(level) ? level : .always
    }

    static func label(for level: AgentGrant.Level) -> String {
        switch level {
        case .askFirst: return String(localized: "Ask first", comment: "How an agent's requests are handled: the wearer is asked every time.")
        case .always: return String(localized: "Always")
        case .never: return String(localized: "Never")
        }
    }

    /// Said under a tool set to Always that is still asked about once, because it was Never before.
    static func firstRunNote(_ grant: AgentGrant, for tool: AgentTool) -> String? {
        guard !isAnsweredByTheRelay(tool), grant.level(for: tool) == .always, !grant.hasRun(tool) else { return nil }
        return String(localized: "You'll be asked the first time.", comment: "Under a tool an agent may always use, until it has been used once.")
    }

    // MARK: - Signing in

    static func signIn(_ state: AgentRelayRecord.SignInState) -> String {
        switch state {
        case .waiting: return String(localized: "Waiting for the agent to sign in")
        case .codeRanOut: return String(localized: "The code ran out before the agent signed in")
        case .connected: return String(localized: "Connected", comment: "An agent has signed in and can reach the wearer.")
        case .signedOut: return String(localized: "The agent has to sign in again")
        }
    }

    /// The line above New code: when to make one.
    static func newCodeAdvice(_ section: AgentCodeSection) -> String {
        switch section {
        case .showing:
            return String(localized: "If the agent didn't finish signing in, or the sign-in page said the code wasn't right, make a new code. This one then stops working.")
        case .ranOut:
            return String(localized: "A code works for ten minutes. Make a new one when you're ready to sign in.")
        case .forgotten:
            return String(localized: "The code was forgotten when Avenkin closed. If the agent hasn't signed in, make a new one.")
        case .signedOut:
            return String(localized: "Make a new code and sign the agent in again.")
        }
    }

    /// The agent's own name for itself, said as that. nil when it gave none.
    static func claim(_ name: String?) -> String? {
        name.map { String(localized: "Calls itself “\($0)”", comment: "The name an agent registered under. It is the agent's own claim.") }
    }

    /// "Runs out in 9:41"
    static func timeLeft(_ seconds: TimeInterval) -> String {
        let clock = whole(seconds).formatted(.time(pattern: .minuteSecond))
        return String(localized: "Runs out in \(clock)", comment: "A one-time code. The value is minutes and seconds, such as 9:41.")
    }

    /// The same, for VoiceOver: "Runs out in 9 minutes, 41 seconds".
    static func spokenTimeLeft(_ seconds: TimeInterval) -> String {
        let words = whole(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        return String(localized: "Runs out in \(words)", comment: "A one-time code. The value is a length of time in words.")
    }

    /// Rounded up, so a code that can still be used never says 0:00.
    private static func whole(_ seconds: TimeInterval) -> Duration { .seconds(Int(seconds.rounded(.up))) }

    // MARK: - A mailbox

    /// In a list row. nil while it works.
    static func standing(_ standing: AgentRelayWire.Standing) -> String? {
        switch standing {
        case .active: return nil
        case .paused: return String(localized: "Paused: your subscription has ended")
        case .gone: return String(localized: "This agent can no longer reach you")
        }
    }

    /// On the agent's own screen. nil while it works.
    static func standingDetail(_ standing: AgentRelayWire.Standing) -> String? {
        switch standing {
        case .active: return nil
        case .paused:
            return String(localized: "Paused because your subscription has ended. Messages already waiting can still be read. The agent's mailbox is deleted 30 days after the subscription ended.")
        case .gone:
            return String(localized: "The relay no longer has this agent's mailbox, so the agent can't reach you. Delete the agent and add it again.")
        }
    }

    static func lastMessage(_ date: Date?) -> String {
        guard let date else { return String(localized: "No messages yet") }
        return relative(date)
    }

    static func lastCheckIn(_ date: Date?) -> String {
        guard let date else { return String(localized: "Not checked in yet") }
        return relative(date)
    }

    /// Under the agent's name in the list.
    static func lastMessageLine(_ date: Date?) -> String {
        guard let date else { return String(localized: "No messages yet") }
        return String(localized: "Last message \(relative(date))", comment: "The value is a relative time, such as '5 minutes ago'.")
    }

    private static func relative(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }

    // MARK: - Checking in

    /// nil when there was nothing to check.
    static func outcome(of result: AgentRelayCoordinator.CheckInResult) -> String? {
        switch result {
        case .skipped: return nil
        case .done(let count) where count > 0: return String(localized: "New messages: \(count)")
        case .done: return String(localized: "No new messages")
        case .failed: return String(localized: "The relay couldn't be reached. Try again in a moment.")
        }
    }

    // MARK: - Agent activity

    static func dayName(_ day: AgentActivityRules.Day) -> String {
        switch day.name {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .date: return day.start.formatted(date: .complete, time: .omitted)
        }
    }

    /// What the agent tried to do. nil when the message could not be read, or none was.
    static func tool(of entry: AgentActivityEntry) -> String? {
        guard let name = entry.tool else { return nil }
        return words(forWireName: name) ?? name
    }

    /// How it was decided.
    static func decision(of entry: AgentActivityEntry) -> String {
        if entry.decision == .droppedOverLimit, let count = entry.count {
            return String(localized: "Messages dropped because too many were waiting: \(count)")
        }
        return entry.decision.label
    }

    /// "Allowed · 3:04 PM"
    static func decisionLine(of entry: AgentActivityEntry) -> String {
        "\(decision(of: entry)) · \(entry.at.formatted(date: .omitted, time: .shortened))"
    }
}
