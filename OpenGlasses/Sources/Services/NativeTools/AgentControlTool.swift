import Foundation

/// Voice control for a remote coding/agent session (Plan N): the on-device LLM calls this to start,
/// check, cancel, or confirm a run on the active `AgentHarness`. Gated behind `agentModeEnabled` —
/// the project convention for gateway/autonomous features — so it's inert unless the user opts in.
/// Dispatch + narration live in `AgentSessionService`; this is just the tool surface.
@MainActor
struct AgentControlTool: NativeTool {
    let name = "code_agent"

    let description = """
    Control a remote coding agent (e.g. via the OpenClaw gateway) hands-free. Use action "start" with \
    a "prompt" (and optional "project") to dispatch a task like adding a feature or fixing a bug; \
    "status" to hear how the current run is going; "cancel" to stop it; "confirm"/"deny" to answer a \
    safety confirmation the agent is waiting on (e.g. before pushing); "answer" with "text" when the \
    agent asked a question that wants words rather than permission ("only change the tests"); "retry" \
    if an answer did not reach the agent; "replay" to hear the last result again when it was cut \
    off, could not be read out at the time, or you just want it repeated. Confirming and answering both raise the user's own \
    on-screen/spoken prompt — this tool can ask, never decide. Only available when Agent Mode \
    is enabled in Settings. The result is spoken; the agent narrates progress and a final summary.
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

    func execute(args: [String: Any]) async throws -> String {
        guard Config.agentModeEnabled else {
            return "Agent Mode is off. Turn it on in Settings → Assistant → Agentic Features to dispatch or control a remote coding agent."
        }

        let session = AgentSessionService.shared
        let action = (args["action"] as? String ?? "start").lowercased()

        switch action {
        case "start":
            guard let prompt = (args["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !prompt.isEmpty else {
                return "What should the agent do? Give me a task to start."
            }
            let project = (args["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            // Plan LP §3: while a job runs, a new start is a follow-up to it or a question —
            // never a silent replacement.
            switch await session.startOrSteer(prompt: prompt,
                                              project: project?.isEmpty == false ? project : nil,
                                              explicitAttach: args["attach"] as? Bool) {
            case .started(let run):
                return "Started the agent on \(run.project ?? "your task"). I'll let you know when it's done."
            case .steered:
                return "Passed that on to the job that's already running."
            case .keptRunning:
                return "The user chose to keep the running job, so no new job was started."
            case .couldNotStop:
                return "The running job couldn't be stopped, so the new one wasn't started. It's still running."
            case .couldNotAsk:
                return "A job is already running, and there's no way to ask the user about replacing it right now, so no new job was started."
            case .confirmationBusy:
                return "A job is already running. The user wasn't asked about replacing it because another confirmation was already on screen, so no new job was started. Try again once that one is answered."
            case .failed(let error):
                return "Couldn't start the agent: \(error.localizedDescription)"
            }

        case "status":
            return session.currentStatusLine()

        case "cancel":
            return await session.cancel()
                ? "Cancelling the agent run."
                : AgentSummarizer.cancelUnconfirmedLine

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
            guard session.registry?.harness(for: kind)?.isConfigured == true else {
                return "\(kind.displayName) isn't configured. Set it up in Settings → Assistant → Agentic Features → Remote Agents."
            }
            Config.setDefaultAgentHarness(kind)
            return "Switched the agent backend to \(kind.displayName)."

        default:
            return "Unknown agent action '\(action)'. Try start, status, cancel, confirm, deny, answer, retry, or replay."
        }
    }
}
