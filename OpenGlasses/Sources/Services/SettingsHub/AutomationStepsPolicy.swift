import Foundation

/// How each step of Automation & Agents is drawn (Plan PL P2). Pure, so the page's one promise is
/// asserted headlessly: a step that cannot be used yet is dimmed, not hidden.
struct AutomationStepsPolicy: Equatable, Sendable {
    enum StepState: Equatable, Sendable {
        /// Not drawn.
        case hidden
        /// Drawn, and none of it can be used until step 2's switch is on.
        case dimmed
        case open
    }

    /// Step 2's switch is on (`Config.agentModeEnabled`).
    let switchOn: Bool
    /// An organisation's profile has not hidden the switch. Where it has, there is nothing to turn
    /// on, so the steps that need it are left out, on or off.
    let switchShown: Bool

    /// Step 1: runs from Shortcuts or by asking, and never needs the switch.
    var hearWhatNeedsYou: StepState { .open }
    /// Step 2's rows below the switch. The switch itself is never dimmed by this.
    var workOnItsOwn: StepState { needsSwitch }
    var connectAgents: StepState { needsSwitch }
    /// Step 4's rows that need the switch: letting other apps use this phone, the skills it suggests,
    /// the agent's own notes and its data.
    var runYourOwn: StepState { needsSwitch }
    /// Step 4's rows that never needed the switch: your own agent server, tool servers and the tools
    /// you made. Moving them onto this page takes nothing away, so they are always drawn and never
    /// dimmed, whatever the switch says and whoever pinned it.
    var ownServersAndTools: StepState { .open }

    private var needsSwitch: StepState {
        guard switchShown else { return .hidden }
        return switchOn ? .open : .dimmed
    }
}
