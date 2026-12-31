import Foundation

/// One remote agent backend, behind a uniform interface (Plan N). Mirrors how `LLMProvider`
/// abstracts LLM backends: the rest of the app dispatches/cancels/streams against this protocol and
/// never knows which harness ran. Adapters own the native protocol translation; everything above
/// them works in `AgentEvent`/`AgentRunResult`.
protocol AgentHarness {
    var kind: AgentHarnessKind { get }
    var displayName: String { get }

    /// Whether the credentials/endpoint needed to run are present. The registry lists only
    /// configured harnesses, and the tool refuses to dispatch to an unconfigured one.
    var isConfigured: Bool { get }

    /// Dispatch a task. Returns the created run (typically `.queued`/`.running`).
    func start(prompt: String, project: String?) async throws -> AgentRun

    /// Dispatch a task with an optional camera still (Plan CN). Defaulted below so adapters that
    /// have no image channel — and every existing test — keep working untouched.
    func start(prompt: String, project: String?, attachment: AgentTaskAttachment?) async throws -> AgentRun

    /// Whether `start` can carry a picture. When it can't, the task must not say one is attached.
    var takesPictures: Bool { get }

    /// Normalized event stream for a run — stream- or poll-backed by the adapter.
    func events(for run: AgentRun) -> AsyncStream<AgentEvent>

    /// Current status (for an explicit "agent status" query).
    func status(_ run: AgentRun) async throws -> AgentRunStatus

    /// Request cancellation of a run.
    func cancel(_ run: AgentRun) async throws

    /// Answer the question a run is waiting on (Plan FE P1).
    ///
    /// The reply is typed — approve, deny, or the wearer's own words — and it carries the identity
    /// of the question it answers, so an adapter can refuse an answer to a question that has since
    /// been replaced. A harness that cannot carry a given body must throw
    /// `AgentHarnessError.replyUnsupported`; the default below does exactly that, because the
    /// previous default — a silent no-op — meant "declined" and "delivered" looked identical from
    /// the outside.
    func respondToInput(_ run: AgentRun, reply: AgentReply) async throws

    /// Tell the endpoint that a result revision finished playing to the wearer (Plan FE P4).
    ///
    /// Optional, and honest about what it means: the acknowledgement says audio for that revision
    /// ran to its end on this device. It is not a claim that the wearer heard or understood it,
    /// and an endpoint is free to do nothing with it. A harness with no ack channel throws
    /// `ackUnsupported`, which is recorded against the delivery and **never** fails the run —
    /// a completed task does not become incomplete because a POST did not land.
    func acknowledgeDelivery(_ run: AgentRun, ack: AgentDeliveryAck) async throws

    /// Whether a run that is working can be handed a follow-up message (Plan LP §3).
    var followUpSupport: AgentFollowUpSupport { get }

    /// Hand the running job a follow-up — the wearer's correction or addition. Only called when
    /// `followUpSupport` is `.accepts`.
    func sendFollowUp(_ run: AgentRun, text: String) async throws
}

extension AgentHarness {
    var takesPictures: Bool { true }

    /// Nothing is relayed unless an adapter says how. Reporting that is the whole point: a harness
    /// with no reply channel used to swallow the answer and let the session announce success.
    func respondToInput(_ run: AgentRun, reply: AgentReply) async throws {
        throw AgentHarnessError.replyUnsupported(reply.body)
    }

    /// Back-compatible boolean wrapper (Plan N's original contract). Approve/deny only — there is
    /// no question identity to attach here, so it is for callers that hold no question, and a
    /// harness that checks identity will refuse it.
    func respondToInput(_ run: AgentRun, approved: Bool) async throws {
        try await respondToInput(run, reply: AgentReply(questionID: "", revision: 0,
                                                        body: approved ? .approve : .deny,
                                                        runID: run.id))
    }

    /// Nothing is acknowledged unless an adapter says how (Plan FE P4). Throwing rather than
    /// succeeding silently keeps "the endpoint was told" distinguishable from "there was nobody to
    /// tell" — the same lesson as the reply default above.
    func acknowledgeDelivery(_ run: AgentRun, ack: AgentDeliveryAck) async throws {
        throw AgentHarnessError.ackUnsupported
    }

    /// Nobody has said a harness takes follow-ups, so a new job while one runs is asked about.
    var followUpSupport: AgentFollowUpSupport { .unknown }

    func sendFollowUp(_ run: AgentRun, text: String) async throws {
        throw AgentHarnessError.unsupported(String(localized: "Follow-up messages", comment: "The subject of a sentence: \u{201C}… isn't supported by this harness yet.\u{201D}"))
    }

    /// Plan CN default: an adapter with no image channel simply ignores the attachment rather than
    /// failing the dispatch. Losing the picture degrades the task; refusing it loses the task.
    func start(prompt: String, project: String?, attachment: AgentTaskAttachment?) async throws -> AgentRun {
        try await start(prompt: prompt, project: project)
    }
}

/// Errors an adapter surfaces to `AgentSessionService` (mapped to spoken/tool failures).
enum AgentHarnessError: LocalizedError, Equatable {
    case notConfigured(AgentHarnessKind)
    case transport(String)
    /// An HTTP error answer from the endpoint. The **code only** — the response body is endpoint
    /// content and never reaches a spoken line (Plan FE P0 payload hygiene); it is counted in the
    /// privacy log instead.
    case http(Int)
    /// The endpoint answered with a status value we do not recognise (raw label, bounded).
    case unknownStatus(String)
    case unsupported(String)
    /// The harness has no way to relay a reply of this shape (Plan FE P1). Named separately from
    /// `unsupported` so the wearer hears which half is missing — a typed answer, or a decline.
    case replyUnsupported(AgentReply.Body)
    /// The reply left the device but we never learned whether it was applied (a timeout after the
    /// send). Not a failure and not a success: the caller must reconcile rather than resend blindly.
    case uncertainDelivery
    /// The start left the device and no answer came back, so a run may be going (Plan PJ). Starting
    /// again could start a second one.
    case startUncertain
    /// The harness has no way to acknowledge a delivered result (Plan FE P4). Recorded against the
    /// delivery record; never spoken and never allowed to change the run's outcome.
    case ackUnsupported
    case agentModeOff   // BK P0: dispatch is an autonomous action — gated at the service layer
    /// A job is still running (Plan LP §3). `dispatch` refuses rather than silently replace it;
    /// replacing one is the wearer's decision, made at `startOrSteer`.
    case runInFlight
    /// The question was answered somewhere else first, or has expired. Sending again can't help.
    case questionSettled
    /// What would be allowed is too long to show in full on the phone, so only the computer can allow it.
    /// The question is still open, and a decline is still taken.
    case needsComputer

    var errorDescription: String? {
        switch self {
        case .notConfigured(let kind):
            return String(localized: "\(kind.displayName) isn't configured yet.", comment: "The value is an agent service, such as Codex.")
        case .transport(let message):
            return message
        case .http(let code):
            return String(localized: "The agent endpoint returned HTTP \(code).", comment: "The value is an HTTP status number.")
        case .unknownStatus(let raw):
            return raw.isEmpty
                ? String(localized: "The agent endpoint didn't report a status I recognise.")
                : String(localized: "The agent endpoint reported a status I don't recognise: \(raw).", comment: "The value is the server's own word.")
        case .unsupported(let what):
            return String(localized: "\(what) isn't supported by this harness yet.", comment: "The value is what was asked for, such as Cancel. A harness runs a coding agent.")
        case .replyUnsupported(let body):
            switch body {
            case .text:    return String(localized: "This agent can't take a typed answer.")
            case .approve: return String(localized: "This agent has no way to relay an approval.")
            case .deny:    return String(localized: "This agent has no way to relay a decline.")
            }
        case .questionSettled:
            return "That was already answered, or has expired."
        case .needsComputer:
            return String(localized: "This one is too long to allow from your phone. It's waiting at your computer: allow it there, or say no here.", comment: "Spoken and shown when the wearer allows something a coding agent asked to do, but the phone couldn't show all of it. Nothing was allowed, and the request is still open.")
        case .uncertainDelivery:
            return String(localized: "I couldn't tell whether the agent received your answer.")
        case .startUncertain:
            return String(localized: "I couldn't tell whether the agent got the task.")
        case .ackUnsupported:
            return String(localized: "This agent has no way to be told a result was read out.")
        case .agentModeOff:
            return String(localized: "Avenkin isn't allowed to work on its own yet. Turn that on in Settings, Automation & Agents.")
        case .runInFlight:
            return String(localized: "A job is already running.")
        }
    }
}
