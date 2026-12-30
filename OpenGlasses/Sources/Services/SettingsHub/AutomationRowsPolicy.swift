import Foundation

/// How a row of Automation & Agents is drawn (Plan PL). Pure, so the page's one promise is asserted
/// headlessly: a row that cannot be used yet is dimmed, not hidden, and a row that never needed the
/// switch is never either.
struct AutomationRowsPolicy: Equatable, Sendable {
    enum RowState: Equatable, Sendable {
        /// Not drawn.
        case hidden
        /// Drawn, and it cannot be used until the switch is on.
        case dimmed
        case open
    }

    /// "Let Avenkin work on its own" is on (`Config.agentModeEnabled`).
    let switchOn: Bool
    /// An organisation's profile has not hidden the switch. Where it has, there is nothing to turn
    /// on, so the rows that need it are left out, on or off.
    let switchShown: Bool

    /// Scheduled Tasks, what it must ask first, quick questions and check-ins, sending a picture
    /// with a task, your computer, coding agents, letting other apps use this phone, the skills it
    /// suggests, the Shortcuts it can run, and the agent's own notes and data.
    var needingSwitch: RowState {
        guard switchShown else { return .hidden }
        return switchOn ? .open : .dimmed
    }

    /// Email and Message Checks, the digest and Describe Screenshots run from Shortcuts or by
    /// asking. Your own agent server, tool servers and the tools you made could be opened without
    /// the switch where they were before this page. None is ever dimmed or left out, whatever the
    /// switch says and whoever pinned it.
    var neverNeedingSwitch: RowState { .open }
}
