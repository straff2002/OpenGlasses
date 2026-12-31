import Foundation

/// Voice control for a remote coding/agent session (Plan N): the on-device LLM calls this to start,
/// check, cancel, or confirm a run on the active `AgentHarness`. Gated behind `agentModeEnabled` —
/// the project convention for gateway/autonomous features — so it's inert unless the user opts in.
/// Dispatch + narration live in `AgentSessionService`; this is just the tool surface.
@MainActor
struct AgentControlTool: PreparingTool {
    let name = "code_agent"

    let description = """
    Ask the coding agent open on the user's own computer, or control a remote one (e.g. via OpenClaw). Use action "start" with \
    a "prompt" (and optional "project") to dispatch a task like adding a feature or fixing a bug; \
    "status" to hear how the current run is going; "cancel" to stop it; "confirm"/"deny" to answer a \
    safety confirmation the agent is waiting on (e.g. before pushing); "answer" with "text" when the \
    agent asked a question that wants words rather than permission ("only change the tests"); "retry" \
    if an answer did not reach the agent; "replay" to hear the last result again when it was cut \
    off, could not be read out at the time, or you just want it repeated. Confirming and answering both raise the user's own \
    on-screen/spoken prompt — this tool can ask, never decide. To ask the Claude Code or Codex session \
    open on the user's own computer ("ask my computer whether the tests pass"), use "start" with \
    "computer" and the question as "prompt". When they also want to hear how it goes ("fix the tests and \
    check in every 30 minutes"), add "check_in_minutes". For a past Claude Code conversation there, named by what it is about ("in the \
    tea conversation, add a green one"), add "conversation". Only available when the user \
    lets this app work on its own (Settings, Automation & Agents). The result is spoken; the agent narrates progress and a final summary.
    """

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": [
                    "type": "string",
                    "enum": ["start", "status", "cancel", "confirm", "deny", "answer", "retry",
                             "replay", "switch_harness"],
                    "description": "What to do. Defaults to start.",
                ],
                "prompt": [
                    "type": "string",
                    "description": "For action=start: the task for the agent, e.g. 'add a dark-mode toggle'.",
                ],
                "project": [
                    "type": "string",
                    "description": "Optional project/repo the agent should act on.",
                ],
                "computer": [
                    "type": "string",
                    "description": "For action=start: the user's own computer to ask, by the name they "
                        + "said, or 'computer' if they gave none. There, project is the open "
                        + "session's folder name; leave it out unless they named one.",
                ],
                "conversation": [
                    "type": "string",
                    "description": "For action=start on the user's own computer: the past conversation they "
                        + "mean, in their own words, such as 'tea'. Leave it out unless they spoke of a "
                        + "conversation or chat, and leave project out with it.",
                ],
                "check_in_minutes": [
                    "type": "integer",
                    "description": "For action=start on the user's own computer: how often they asked to "
                        + "hear how it is going, in minutes, 5 to 240. Leave it out unless they asked, and "
                        + "leave the words about checking in out of prompt.",
                ],
                "text": [
                    "type": "string",
                    "description": "For action=answer: the wearer's answer to the agent's question, "
                        + "in full. Pass what they actually said — it is shown to them for "
                        + "confirmation before anything is sent.",
                ],
                "harness": [
                    "type": "string",
                    "enum": AgentHarnessKind.allCases.map(\.rawValue),
                    "description": "For action=switch_harness: which configured backend to make the default.",
                ],
                "attach": [
                    "type": "boolean",
                    "description": "For action=start: attach what the camera is looking at. Set true "
                        + "for tasks about something physically present (a label, serial plate, "
                        + "receipt, form) so the agent reads it directly instead of your description "
                        + "of it; set false to keep the task text-only. Omit to decide automatically.",
                ],
            ],
            "required": [] as [String],
        ]
    }

    static let agentModeOffLine =
        "Avenkin isn't allowed to work on its own yet. The user can turn that on in Settings, Automation & Agents, and then ask a coding agent."

    /// Settles whether a `start` can start anything before the wearer is asked to approve it: they
    /// used to say yes and only then hear that Agent Mode was off, or that no agent was set up.
    func prepare(args: [String: Any]) -> ToolCallPreparation {
        if PromptInjectionPolicy.isDispatchingAgentRun(args), let line = Self.cannotStart(args, session: .shared) {
            return .answer(line)
        }
        return .ready(input: "", notes: [],
                      summary: PromptInjectionPolicy.actionSummary(toolName: name, args: args))
    }

    /// Why a `start` would start nothing, or nil when it can go ahead.
    static func cannotStart(_ args: [String: Any], session: AgentSessionService) -> String? {
        guard Config.agentModeEnabled else { return agentModeOffLine }
        let prompt = (args["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !prompt.isEmpty else { return "What should the agent do? Give me a task to start." }
        // A computer is looked up when the call runs, and a job in hand has its agent already.
        // Only a computer has past conversations, so asking for one is asking for it.
        let computer = ["computer", "conversation"].compactMap { args[$0] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = Config.defaultAgentHarness, paired = session.isReady(.computer)
        guard computer.isEmpty, !(chosen == .computer && paired), session.runPhase == .idle,
              session.activeHarness?.isConfigured != true else { return nil }
        return noAgentLine(chosen: chosen, computerPaired: paired)
    }

    /// No agent can be reached. Says what is missing without naming a service nobody chose: the
    /// error used to name OpenClaw, the default, to a wearer who had asked for Claude.
    static func noAgentLine(chosen: AgentHarnessKind, computerPaired: Bool) -> String {
        if computerPaired {
            return "No agent is set up under Coding agents, so nothing was started. A computer is paired: to ask the "
                + "Claude Code session open on it, use action \"start\" again with \"computer\"."
        }
        let picked = chosen == .openclaw ? "" : " \(chosen.displayName) is chosen there, but its details aren't saved."
        return "No remote agent is set up, so nothing was started.\(picked) The user sets one up in Settings → "
            + "Automation & Agents → Coding agents: OpenClaw, OpenAI Codex, Claude Code or a custom endpoint. "
            + "Any one is enough, and the others aren't needed. The AI model that answers in this app is separate "
            + "and doesn't count as one, even when it is Claude or ChatGPT."
    }

    func execute(args: [String: Any]) async throws -> String {
        let action = (args["action"] as? String ?? "start").lowercased()
        Self.titleUnchanged(action)
        // Nobody was asked about a call that would only answer, so it must not start anything now,
        // whatever has been set up since.
        if case .answer(let line)? = ToolPreparationScope.current { return line }
        guard Config.agentModeEnabled else { return Self.agentModeOffLine }

        let session = AgentSessionService.shared
        let delivered = session.deliveredReplies
        // Only an answer the agent took is one: the wearer may have said no at the prompt, and the
        // agent may not have been reached.
        defer { if session.deliveredReplies > delivered { Self.titleDelivered(action, session.lastDeliveredBody) } }

        switch action {
        case "start":
            if let line = Self.cannotStart(args, session: session) { return line }
            let prompt = (args["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let project = (args["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var checkIn: ComputerCheckIn?
            if let minutes = ComputerCheckIn.minutes(in: args) {
                guard ComputerCheckIn.allowed.contains(minutes) else {
                    return "Check-ins can be from 5 minutes to 4 hours apart. Nothing was started. Ask the user how often they want one."
                }
                checkIn = ComputerCheckIn(minutes: minutes)
            }
            let past = (args["conversation"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : PastConversation($0) }
            var target: AgentHarness?
            if let named = (args["computer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !named.isEmpty {
                switch session.computers?.find(named, checkIn: checkIn, past: past) ?? .none {
                case .one(let computer): target = computer
                case .ask(let names): return "Which computer? \(names.joined(separator: ", "))."
                case .none:
                    return "There's no paired computer by that name. Computers are added in Settings, Automation & Agents, Your computer."
                }
            } else if let past {
                // Only a computer has them, so it is one even when none was named.
                switch session.computers?.find(nil, checkIn: checkIn, past: past) ?? .none {
                case .one(let computer): target = computer
                case .ask(let names): return "Which computer? \(names.joined(separator: ", "))."
                case .none:
                    return "Past conversations are on the user's own computer, and none is paired. Computers are added in Settings, Automation & Agents, Your computer."
                }
            } else if Config.defaultAgentHarness == .computer, case .ask(let names)? = session.computers?.find(nil) {
                return "Which computer? \(names.joined(separator: ", "))."
            } else if let checkIn {
                guard Config.defaultAgentHarness == .computer, case .one(let computer)? = session.computers?.find(nil, checkIn: checkIn) else {
                    return "Check-ins are for something asked of the user's own computer. Nothing was started."
                }
                target = computer
            }
            // Plan LP §3: while a job runs, a new start is a follow-up to it or a question —
            // never a silent replacement.
            switch await session.startOrSteer(prompt: prompt,
                                              project: project?.isEmpty == false ? project : nil,
                                              explicitAttach: args["attach"] as? Bool, on: target) {
            case .started(let run):
                if run.harness == .computer {
                    ActivityToolReporting.title("Asked Claude Code on your computer")
                    let which = past?.told ?? ""
                    guard let checkIn else { return "Asked. \(which)The answer will be read out when it comes." }
                    return which + checkIn.told(messagesOn: Config.computerMessagesEnabled)
                }
                if run.status == .handedOver {
                    ActivityToolReporting.title("Handed a task to Claude")
                    return AgentSummarizer.handedOverLine
                }
                ActivityToolReporting.title("Started a coding-agent run")
                return "Started the agent on \(run.project ?? "your task"). I'll let you know when it's done."
            case .steered:
                ActivityToolReporting.title("Passed something on to your coding agent")
                return "Passed that on to the job that's already running."
            case .keptRunning:
                return "The user chose to keep the running job, so no new job was started."
            case .couldNotStop:
                return "The running job couldn't be stopped, so the new one wasn't started. It's still running."
            case .couldNotAsk:
                return "A job is already running, and there's no way to ask the user about replacing it right now, so no new job was started."
            case .confirmationBusy:
                return "A job is already running. The user wasn't asked about replacing it because another confirmation was already on screen, so no new job was started. Try again once that one is answered."
            case .failed(.startUncertain):
                ActivityToolReporting.title("Sent Claude a task, with no answer back")
                return AgentSummarizer.startUncertainLine
            case .failed(let error):
                return "Couldn't start the agent: \(error.localizedDescription)"
            }

        case "status":
            return ComputerAnswerNote.report(session)

        case "cancel":
            if session.activeRun?.status == .handedOver { return AgentSummarizer.handedOverCancelLine }
            let running = session.activeRun.map { !$0.status.isTerminal } ?? false
            guard await session.cancel() else { return AgentSummarizer.cancelUnconfirmedLine }
            // It may have finished by itself while the request was out.
            if running, session.activeRun?.status == .cancelled {
                ActivityToolReporting.title("Cancelled a coding-agent run")
            }
            return "Cancelling the agent run."

        case "confirm", "approve", "yes":
            // BN P1: the tool call only ASKS — approval comes from the user-distinct consent
            // prompt. A prompt-injected turn can reach this case; it must never self-approve.
            return await session.confirmPendingActionViaUserPrompt()

        case "deny", "decline", "no":
            // Same boundary as confirm: this only relays a decline the wearer gave. What it says
            // afterwards depends on whether the agent actually received it.
            return await session.respondToConfirmation(approved: false)

        case "answer", "reply":
            guard let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                return "What should I tell the agent?"
            }
            return await session.answerPendingQuestionViaUserPrompt(text: text)

        case "retry", "retry_answer", "resend":
            return await session.retryPendingReply()

        case "replay", "repeat", "again":
            // Plan FE P4: the surface that makes an interrupted or withheld result recoverable.
            // It reads the retained result out again and says which of those it was — never
            // claiming the wearer heard it the first time when the record cannot support that.
            return await session.replayLastResult()

        case "switch_harness", "switch":
            guard let raw = args["harness"] as? String,
                  let kind = AgentHarnessKind.matching(raw) else {
                let options = AgentHarnessKind.allCases.map(\.displayName).joined(separator: ", ")
                return "Which agent backend? Options: \(options)."
            }
            guard session.isReady(kind) else {
                if kind == .computer { return "No computer is paired. Add one in Settings, Automation & Agents, Your computer." }
                return "\(kind.displayName) isn't configured. Set it up in Settings → Automation & Agents → Coding agents."
            }
            Config.setDefaultAgentHarness(kind)
            ActivityToolReporting.title("Switched your coding agent")
            return "Switched the agent backend to \(kind.displayName)."

        default:
            return "Unknown agent action '\(action)'. Try start, status, cancel, confirm, deny, answer, retry, or replay."
        }
    }

    /// What the row says unless the call goes on to change something.
    private static func titleUnchanged(_ action: String) {
        switch action {
        case "start": ActivityToolReporting.title("Didn't start a coding-agent run")
        case "cancel": ActivityToolReporting.title("Didn't cancel a coding-agent run")
        case "confirm", "approve", "yes": ActivityToolReporting.title("Didn't approve a coding-agent step")
        case "deny", "decline", "no": ActivityToolReporting.title("Didn't decline a coding-agent step")
        case "answer", "reply": ActivityToolReporting.title("Didn't answer a coding agent's question")
        case "retry", "retry_answer", "resend": ActivityToolReporting.title("Didn't send a coding agent your answer again")
        case "switch_harness", "switch": ActivityToolReporting.title("Didn't switch your coding agent")
        case "status", "replay", "repeat", "again": ActivityToolReporting.noRow()
        default: ActivityToolReporting.title("Didn't change a coding-agent run")
        }
    }

    private static func titleDelivered(_ action: String, _ body: AgentReply.Body?) {
        switch (action, body) {
        case ("retry", _), ("retry_answer", _), ("resend", _):
            ActivityToolReporting.title("Sent a coding agent your answer again")
        case (_, .approve): ActivityToolReporting.title("Approved a coding-agent step")
        case (_, .deny): ActivityToolReporting.title("Declined a coding-agent step")
        case (_, .text): ActivityToolReporting.title("Answered a coding agent's question")
        case (_, nil): break
        }
    }
}
