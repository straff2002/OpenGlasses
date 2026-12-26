import Foundation

/// Why a call was refused outright — recorded on the security event, never shown to the user.
enum ToolRefusalReason: String, Sendable, Equatable {
    case packChaining
    case parentCycle
    case depthLimit
    case restrictedTarget
    /// The tool belongs to an AI feature that is switched off (`AIFeatureGate`, Plan HR P2 item 6).
    /// Applied by the router before the policy runs, on every seam and every origin.
    case featureDisabled
    /// A job on a vault-only vault seals this tool (`VaultOnlyPolicy`, Plan KE). Applied at the same
    /// place, for the same reach.
    case vaultOnlySealed
    /// A turn whose words asked for nobody tried to page an expert (Plan KE P1).
    case expertNotRequested
}

/// What the authority decided about one resolved call. Carrying the model-facing text here (rather
/// than building it at the dispatch site) is what lets a test assert a verdict without executing a
/// tool or presenting a confirmation.
enum ToolAuthorizationDecision: Equatable {
    case allow
    /// The composition floor refused it: nothing executes, nothing is confirmed.
    case refuse(reason: ToolRefusalReason, message: String)
    /// A deterministic safety rule vetoed it.
    case block(message: String)
    /// The presence autonomy ceiling held an acting call for re-engagement.
    case hold(summary: String, message: String)
    /// Requires human approval before it runs; `summary` is the confirmation copy.
    case confirm(summary: String)
}

/// The single policy evaluation behind every tool call, split out from dispatch so a decision can
/// be asserted in isolation — no registry, no confirmation UI, no global `Config`.
///
/// Order matches the ladder the router has always applied: the composition floor first (a
/// user-authored binding replayed by a machine), then the agent-mode-off actuation floor
/// ([[HighImpactToolPolicy]]), then the deterministic supervisor ([[SafetySupervisor]]) when agent
/// mode is on. The two build-mode halves stay mutually exclusive so a high-impact call is never
/// confirmed twice.
enum ToolAuthorizationPolicy {

    struct Input {
        let call: ResolvedToolCall
        let agentModeEnabled: Bool
        /// Supervisor context; only consulted when agent mode is on.
        let safetyContext: SafetyContext
        /// How a composition whose resolved target the router would gate is handled.
        let composedTargets: ComposedToolPolicy.Mode
        /// Which side of the app this call is about to be dispatched on.
        let seam: ToolDispatchSeam
        /// What running this call does that a person would want to have been asked about.
        let effectClass: ToolEffectClass
        /// The turn has read web pages through the provider's own search (Plan KZ §5), which no
        /// envelope framed: a high-impact call needs a yes even with agent mode off.
        let turnReadWeb: Bool
        /// Plan LT §2: the outbound arguments copy a span of the wearer's private data, on a turn
        /// that also read outside content (`PrivateSpanCheck`), with the ask already worded. Only
        /// ever strengthens the verdict: an `allow` becomes a bound confirmation, and an ask
        /// already being made says where the copied part is from.
        let privateSpan: PrivateSpanAsk?
        /// The line a `PreparingTool` worded for this call once it had settled who and what it is
        /// about. Used wherever the call would otherwise be described from its raw arguments.
        let preparedSummary: String?
        /// The call is to a ready-made Shortcut that sends in the wearer's name. The rules below
        /// go by tool name and cannot know one, so the router says so, and it is treated as
        /// `send_message` is.
        let sendingShortcut: Bool

        /// The default context has no rules enabled and reads no settings — the router always
        /// passes a live one, so this keeps a policy assertion free of global state. `seam` and
        /// `effectClass` follow the same convention: the router resolves the real values, and the
        /// defaults here describe the one call shape that needs no authorization at all.
        init(call: ResolvedToolCall, agentModeEnabled: Bool,
             safetyContext: SafetyContext = SafetyContext(
                now: Date(), location: nil, homeRegion: nil, enabledRules: [],
                quietHoursStart: 0, quietHoursEnd: 0),
             composedTargets: ComposedToolPolicy.Mode = .refuse,
             seam: ToolDispatchSeam = .native,
             effectClass: ToolEffectClass = .readOnly,
             turnReadWeb: Bool = false,
             privateSpan: PrivateSpanAsk? = nil,
             preparedSummary: String? = nil,
             sendingShortcut: Bool = false) {
            self.call = call
            self.agentModeEnabled = agentModeEnabled
            self.safetyContext = safetyContext
            self.composedTargets = composedTargets
            self.seam = seam
            self.effectClass = effectClass
            self.turnReadWeb = turnReadWeb
            self.privateSpan = privateSpan
            self.preparedSummary = preparedSummary
            self.sendingShortcut = sendingShortcut
        }

        /// Whether the call takes a real-world action (`PromptInjectionPolicy.isHighImpact`).
        fileprivate var isHighImpact: Bool {
            sendingShortcut || PromptInjectionPolicy.isHighImpact(toolName: call.name,
                                                                  args: call.arguments.rawValues)
        }

        /// What the call will do, in the words the wearer is shown.
        fileprivate var actionSummary: String {
            preparedSummary ?? PromptInjectionPolicy.actionSummary(toolName: call.name,
                                                                   args: call.arguments.rawValues)
        }
    }

    static func evaluate(_ input: Input) -> ToolAuthorizationDecision {
        // The effect-class floor can only ever *strengthen* the ladder's verdict, so it is applied
        // to the result rather than spliced into the middle: a refusal, a safety block and a
        // presence hold all still win, and only an `allow` can be raised to a confirmation.
        var decision = ladder(input)
        if case .allow = decision, input.effectClass.requiresBoundApproval(on: input.seam) {
            let summary = input.preparedSummary ?? ToolEffectClassifier.approvalSummary(
                tool: input.call.name, args: input.call.arguments.rawValues,
                effectClass: input.effectClass, seam: input.seam)
            decision = .confirm(summary: attributed(summary, call: input.call))
        }
        // Plan LT §2: the private-span rule, last, and like the floor above it only strengthens.
        guard let span = input.privateSpan else { return decision }
        switch decision {
        case .allow:
            return .confirm(summary: attributed(span.summary, call: input.call))
        case .confirm(let summary):
            let ended = summary.last.map { ".?!".contains($0) } ?? false
            return .confirm(summary: summary + (ended ? " " : ". ") + span.note)
        case .refuse, .block, .hold:
            return decision
        }
    }

    private static func ladder(_ input: Input) -> ToolAuthorizationDecision {
        let call = input.call
        let name = call.name
        let args = call.arguments.rawValues
        let context = call.context

        // 0. Composition floor. A binding is authored once and replayed by a machine, so the
        //    structural limits apply before any argument is looked at.
        if context.depth > 0, name.hasPrefix(SkillPackToolWrapper.namePrefix)
            || name.hasPrefix(AddOnToolWrapper.namePrefix) {
            // A pack action or an add-on skill is never a composition target: neither may chain
            // into another installed capability (Plan GF joins the BX floor).
            return .refuse(reason: .packChaining, message: ComposedToolPolicy.chainingRefusal(target: name))
        }
        if context.depth > 0, context.wouldCycle(name) {
            return .refuse(reason: .parentCycle, message: ComposedToolPolicy.cycleRefusal(target: name))
        }
        if context.depth > ToolInvocationContext.maxDepth {
            return .refuse(reason: .depthLimit, message: ComposedToolPolicy.depthRefusal(target: name))
        }
        if context.origin.isComposition, input.composedTargets == .refuse,
           ComposedToolPolicy.isRestrictedTarget(name) {
            return .refuse(reason: .restrictedTarget, message: ComposedToolPolicy.refusalMessage(target: name))
        }

        // 0b. Actions the person confirms whatever the mode (Plan MN decision 3): overriding a
        //    procedure's rule changes a recorded route, so the person says yes to it, never the
        //    model alone. Agent mode's supervisor does not cover it, so this applies in both modes.
        if let summary = personConfirmedSummary(tool: name, args: args) {
            return .confirm(summary: attributed(summary, call: call))
        }

        // 1. Actuation floor (Plan BC): confirmation before irreversible, security-relevant physical
        //    actions even when agent mode is OFF, so a prompt-injected sign or web result can't
        //    silently actuate. With agent mode on, the supervisor below already covers these tools
        //    and this floor would only double-prompt.
        if !input.agentModeEnabled, HighImpactToolPolicy.mayRequireConfirmation(tool: name),
           case .requiresConfirmation(let summary) = HighImpactToolPolicy.evaluate(tool: name, args: args) {
            return .confirm(summary: attributed(summary, call: call))
        }

        // 1b. A turn that read the web through the provider's own search (Plan KZ, Decision 8):
        //    a page the model read is not framed as data the way our tool's results are, so every
        //    high-impact call asks first. With agent mode on the supervisor below already does.
        if !input.agentModeEnabled, input.turnReadWeb, input.isHighImpact {
            return .confirm(summary: attributed(input.actionSummary, call: call))
        }

        // 2. Deterministic safety supervisor (Plan S) — the single pre-execution gate when agent
        //    mode is on. Even if untrusted content talked the model into a destructive tool, nothing
        //    runs without this.
        guard input.agentModeEnabled else { return .allow }
        switch SafetySupervisor.evaluate(tool: name, args: args, context: input.safetyContext,
                                         sendingShortcut: input.sendingShortcut) {
        case .allow:
            return .allow
        case .block(let reason):
            // Plan W: when the block is the presence autonomy ceiling on an acting tool (the user
            // is idle or away), the action was deferred, not forbidden — hold it for re-engagement.
            if input.safetyContext.autonomy != .autoAct, input.isHighImpact {
                let summary = input.actionSummary
                return .hold(summary: summary, message: holdMessage(name, held: summary))
            }
            return .block(message: blockMessage(name, reason: reason))
        case .confirm(let reason):
            // High-impact tools get the richer action summary; other rules speak their reason.
            let summary = input.isHighImpact ? input.actionSummary : reason
            return .confirm(summary: attributed(summary, call: call))
        }
    }

    /// The confirmation line for a call the person must confirm in every mode, or nil. Today that
    /// is `procedure_runner` `override` (Plan MN decision 3): the route the technician takes
    /// instead of the rule's, with their reason, so the record's override is theirs. And
    /// `memory_rewind` `start`: it keeps the last minutes of everything the microphone hears,
    /// other people included, so the wearer says yes to it, never the model alone.
    static func personConfirmedSummary(tool: String, args: [String: Any]) -> String? {
        if tool == "memory_rewind",
           (args["action"] as? String)?.lowercased().trimmingCharacters(in: .whitespaces) == "start" {
            return "Start memory rewind: keep the last 10 minutes of what the microphone hears, on this phone"
        }
        guard tool == "procedure_runner",
              (args["action"] as? String)?.lowercased().trimmingCharacters(in: .whitespaces) == "override" else { return nil }
        let branch = (args["branch"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "another route"
        let reason = (args["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "Override the procedure's rule and take '\(branch)'"
            + (reason.isEmpty ? "" : " because \"\(reason)\"")
    }

    // MARK: - Model-facing copy

    /// Confirmation copy names the real action; a composed call also names what asked for it, so
    /// approving is a decision about the action *and* its source.
    private static func attributed(_ summary: String, call: ResolvedToolCall) -> String {
        guard let composer = call.context.parent?.composerID else { return summary }
        return "\(summary) — requested by the ‘\(composer)’ skill"
    }

    static func declineMessage(_ name: String) -> String {
        // Declining a page is declining a person, not the job (Plan KE P1): "tell the user it was
        // cancelled" ended a diagnosis there.
        if name == "escalate_to_expert" {
            return "The technician said no to paging an expert, so nobody was paged. Keep helping with what the manuals support; do not stop, and do not offer an expert again unless something changes."
        }
        return "The user did NOT approve this action, so '\(name)' was not performed. Do not retry it; tell the user it was cancelled unless they explicitly ask again."
    }

    static func unavailableConfirmationMessage(_ name: String) -> String {
        "'\(name)' requires user confirmation, which isn't available right now, so it was not performed. Tell the user to try again with the app in the foreground."
    }

    static func blockMessage(_ name: String, reason: String) -> String {
        "'\(name)' was blocked by a safety rule (\(reason)). Do not retry; tell the user it was blocked for safety."
    }

    /// Away is not using the app at all — neither the glasses nor the open phone app — so the
    /// copy no longer names the glasses (presence stopped reading their link as the person).
    ///
    /// `holdMessage(name)` alone is the fixed opening a plan's stop is recognised by
    /// (`PlanStop.kind`); `held` adds what was held, in the summary the wearer sees, so the model
    /// can name it. Without it the model knew only the tool's name, and asked later "which
    /// Shortcut?" it could only say `run_shortcut` was an internal label (field report).
    static func holdMessage(_ name: String, held: String? = nil) -> String {
        let opening = "'\(name)' wasn't run because you've been away; I've held it to raise when you're back. Do not retry automatically."
        guard let held = held?.trimmingCharacters(in: .whitespacesAndNewlines), !held.isEmpty else {
            return opening
        }
        return opening + " " + heldDetail(held)
    }

    /// What a held or unasked call was, and what the model is to say about it: the action by
    /// name, that it has not run, and how the user gets it run.
    static func heldDetail(_ held: String) -> String {
        "The action, which has NOT run: \(held). Tell the user plainly, naming it, that it has not run, and that they can ask for it again or approve it when it's put to them."
    }

    /// Another approval was already on screen, so this one was never put to the user. Not a no:
    /// the call simply was not asked about (`ApprovalDecision.busy`).
    static func busyConfirmationMessage(_ name: String, held: String? = nil) -> String {
        let opening = "'\(name)' needs the user's OK, but another approval was already waiting on their screen, so it was not asked about and was NOT performed. Do not retry automatically."
        guard let held = held?.trimmingCharacters(in: .whitespacesAndNewlines), !held.isEmpty else {
            return opening
        }
        return opening + " " + heldDetail(held)
    }
}

/// The private-span rule's finding, worded for the ask (Plan LT §2).
struct PrivateSpanAsk: Equatable {
    /// The whole ask, when nothing else was going to ask: what would be sent, where, and where the
    /// copied part is from.
    let summary: String
    /// The sentence added to an ask that was being made anyway.
    let note: String

    init(finding: PrivateSpanCheck.Finding, destination: PrivateSpanCheck.Destination) {
        summary = PrivateSpanCheck.approvalSummary(for: finding, destination: destination)
        note = PrivateSpanCheck.note(for: finding.source)
    }
}
