import Foundation
import os.lock

/// The one object allowed to dispatch an acting tool. Composition surfaces (a skill pack's `.tool`
/// binding, a Siri Action) hold this rather than a `NativeTool` instance, so there is no shape in
/// which they can resolve a target and execute it themselves.
@MainActor
protocol ToolExecutionAuthority: AnyObject {
    func execute(_ call: ResolvedToolCall) async -> ToolExecutionOutcome
}

/// Routes tool calls: native tools → MCP servers → OpenClaw fallback.
@MainActor
final class NativeToolRouter: ToolExecutionAuthority {
    let registry: NativeToolRegistry
    var openClawBridge: OpenClawBridge?
    var mcpClient: MCPClient?

    /// Callback for periodic "still working" updates during long tool executions.
    /// Set by AppState to speak progress updates via TTS.
    /// Fires every 10 s while a tool runs, with the elapsed seconds. The *consumer* decides how to
    /// surface it (Plan CB): Direct mode speaks a deterministic phrase; live modes stay silent here
    /// because the two-phase ack in `ToolCallRouter` already covers them in the model's own voice.
    var onLongRunningUpdate: ((Int) -> Void)?

    /// Human-in-the-loop gate for high-impact / irreversible tool calls. Set by AppState.
    /// When agent mode is on, destructive actions are confirmed by the user before running —
    /// the backstop against a prompt-injected instruction driving the model to act unprompted.
    var confirmationCoordinator: ToolConfirmationCoordinator?
    /// The plain-language card for a call that has one (the job report's), built by the app from
    /// what it knows of the job. Nil for every other call, which keeps the shared card.
    var approvalCardProvider: ((_ tool: String, _ args: [String: Any]) -> ApprovalCard?)?
    /// "Choose another way…" was picked on a card: the app opens where-it-goes and says what it did.
    var onChooseAnotherWay: ((_ tool: String) -> String)?

    /// Builds the live `SafetyContext` for the deterministic supervisor (Plan S). Injected by
    /// AppState from current location + clock + persisted rules. When nil, the router falls back
    /// to settings-only context (no location), so the rules still apply headlessly.
    var safetyContextProvider: (() -> SafetyContext)?

    /// Called when an acting (high-impact) tool is held because presence lowered the autonomy
    /// ceiling (Plan W) — AppState records it for surfacing when the user re-engages. The string is
    /// a human-readable action summary.
    var onActionHeld: ((String) -> Void)?
    /// Told the name of every tool as it is dispatched, before anything is decided about it. A
    /// recorded job's timeline writes down that a tool was called and when (Plan HE); the name is
    /// all it is given.
    var onToolDispatched: ((String) -> Void)?

    /// Tool execution timeout in seconds (prevents hung tools from blocking forever).
    var toolTimeoutSeconds: TimeInterval = 30

    /// Whether the glasses camera is connected. Plan GV: with it away, a camera tool may wait on
    /// the user taking a photo on the phone, and its budget grows by that wait. Wired by
    /// `AppState`; the default leaves every budget as declared.
    var glassesCameraConnected: () -> Bool = { true }

    /// A tool's declared semantics with its timeout widened for a phone photo when that can happen.
    nonisolated static func semantics(_ declared: ToolExecutionSemantics, toolName: String,
                                      glassesConnected: Bool,
                                      routerDefault: TimeInterval) -> ToolExecutionSemantics {
        let base = declared.timeout.resolved(default: routerDefault)
        let budget = PhoneCapturePolicy.timeoutBudget(base: base, toolName: toolName,
                                                      glassesConnected: glassesConnected)
        guard budget != base else { return declared }
        return ToolExecutionSemantics(effect: declared.effect, cancellation: declared.cancellation,
                                      idempotency: declared.idempotency, timeout: .seconds(budget))
    }

    /// What a composition may reach. Defaults to refusing any target the router would have gated —
    /// admission and merge-time quarantine already keep such bindings out of the registry, so the
    /// routed confirmation path is proven by tests before it is anything's default.
    var composedTargetPolicy: ComposedToolPolicy.Mode = .refuse

    /// Content-free record of refusals, for diagnostics and for tests to assert against.
    let authorizationEvents = ToolAuthorizationEventLog()

    /// Durable at-most-once record for operations that cannot safely be repeated. Injected so a
    /// test writes to its own directory; the app-wide protected store is the default because
    /// durability here is the safety property, not a wiring detail somebody might forget.
    var operationJournal: any OperationJournal = ProtectedOperationJournal.shared

    /// One operation at a time per logical resource, for the adapters that can't de-duplicate for
    /// themselves.
    private let resourceSerializer = OperationResourceSerializer()

    /// An operation's journal state changed. The one case that matters is a record arriving with
    /// `resolvedLate` set: the caller was already told the outcome was unknown and the turn has
    /// moved on, so the answer belongs to operation status and diagnostics — never to a second
    /// spoken success after the fact.
    var onOperationStatusChange: ((OperationRecord) -> Void)?

    /// The activity trail (Plan IW P1). Every side-effecting call that runs, and every call the
    /// ladder confirms, refuses or holds, becomes one entry; reads make none. Nil — record nothing
    /// — until AppState wires it, so a headless router writes to no store.
    var activityRecorder: ActivityRecording?
    /// The conversation thread of the Field Assist job in progress, so a job's actions link to the
    /// job rather than being copied out of its work record. Wired by AppState.
    var activityJobThread: () -> String? = { nil }

    /// Calls the presence ceiling held (Plan W), by `ActivityHoldKey`, so the Evening Check-in's
    /// row can put one back in front of the wearer through its own confirmation (Plan LE P1).
    /// **In memory only**, like `HeldRecommendationStore`: the arguments are the wearer's words and
    /// never reach the trail or the disk. Gone after a relaunch, after `ActivityHoldPolicy.lifetime`,
    /// and once the same call has been answered.
    private(set) var heldCalls: [String: HeldCall] = [:]
    /// The most held calls kept at once (the held-recommendation store's own cap).
    static let heldCallCap = 10

    struct HeldCall {
        let name: String
        let arguments: [String: Any]
        let heldAt: Date
    }

    /// Names of tools routed since the last `takeTurnToolNames()` — lets the memory loop
    /// (Memory & Recall Phase 3) see which tools a turn used, to spot repeated multi-step
    /// requests worth saving as a skill.
    private(set) var turnToolNames: [String] = []

    /// Return and clear the tools routed this turn.
    func takeTurnToolNames() -> [String] {
        let names = turnToolNames
        turnToolNames = []
        return names
    }

    /// Actions this turn asked for that did not run and are waiting on the wearer — held while
    /// they were away, or never asked about because another approval was on screen — in the
    /// summary the wearer sees ("Run the Shortcut “Log Water”"). The turn's saved reply carries
    /// them, so the thread shows what was held and the model, which keeps none of a turn's tool
    /// calls once it ends, can still say which Shortcut it was.
    private(set) var turnUnrunActions: [String] = []
    static let turnUnrunActionCap = 10

    /// Return and clear what this turn held.
    func takeTurnUnrunActions() -> [String] {
        let held = turnUnrunActions
        turnUnrunActions = []
        return held
    }

    /// Only the model's own calls in a conversation turn: a scheduled run's hold, Siri's or a
    /// skill pack's belongs to no reply, and would otherwise turn up under the next one.
    private func noteUnrun(_ summary: String, for call: ResolvedToolCall) {
        guard call.context.origin == .model, !LLMService.OffConversationScope.isActive else { return }
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !turnUnrunActions.contains(trimmed) else { return }
        turnUnrunActions.append(trimmed)
        if turnUnrunActions.count > Self.turnUnrunActionCap {
            turnUnrunActions.removeFirst(turnUnrunActions.count - Self.turnUnrunActionCap)
        }
    }

    /// The Field Assist trades in force, for the trade gate. A seam so a test states them.
    var activeTrades: @MainActor () -> [FieldTrade] = { FieldTradeGate.currentActiveTrades }
    /// Whether the job open right now is sealed to its vault (`VaultOnlyPolicy`, Plan KE). A seam so
    /// the gate is testable without a session on a sealed vault.
    var vaultOnlySealed: @MainActor () -> Bool = { VaultOnlyPolicy.jobIsSealed }
    /// What the technician said this turn and what the assistant said before it, for the gate on
    /// paging an expert (Plan KE P1). Seams so the gate is testable without a turn in flight.
    var technicianWords: @MainActor () -> String? = { TechnicianWords.current() }
    var previousReply: @MainActor () -> String? = { TechnicianWords.previousReply() }
    /// The turn's tool ledger, for the private-span rule (Plan LT §2). Wired by AppState to the
    /// Direct-mode turn's ledger; nil — no rule — for a router nothing has wired, and the rule is
    /// only applied to a call the ledger shows in flight, so a call from a session that keeps no
    /// ledger is never judged against an earlier turn.
    var turnLedger: @MainActor () -> AttemptToolLedger? = { nil }
    /// Whether the HomeKit scene of this name would touch a lock, a door or an alarm; nil when the
    /// home can't be read, which is treated as yes. Wired by AppState.
    var sceneTouchesSecurity: @MainActor (String) -> Bool? = { _ in nil }
    /// What the home calls the Home Assistant device a call names; nil when it isn't known, and then
    /// the call asks. Wired by AppState.
    var homeDeviceName: @MainActor (String) -> String? = { _ in nil }
    /// Whether a private conversation is open (Plan LU §4). A seam so the refusal is testable
    /// without one; the app reads the process-wide gate.
    var isPrivateConversation: @MainActor () -> Bool = { PrivateConversationGate.isActive }

    init(registry: NativeToolRegistry, openClawBridge: OpenClawBridge? = nil) {
        self.registry = registry
        self.openClawBridge = openClawBridge
        // Plan IU: `lookup_tools` may describe the MCP tools this router offers, never others.
        registry.mcpClientSource = { [weak self] in self?.mcpClient }
    }

    // MARK: - Private conversation (Plan LU §4)

    /// The refusal for a memory-like native call while a private conversation is open, or nil.
    /// MCP, custom and gateway tools are not classified (`PrivateToolRule`) and are not judged here.
    private func privateConversationRefusal(_ call: ResolvedToolCall,
                                            profile: DispatchProfile) -> ToolExecutionOutcome? {
        guard case .native = profile.seam, isPrivateConversation() else { return nil }
        guard case .refuse(let reason) = PrivateToolRule.decision(tool: call.name,
                                                                  args: call.arguments.rawValues) else {
            return nil
        }
        PrivacyLog.toolGate(.privateConversation, tool: call.name)
        return .rejected(reason: reason)
    }

    // MARK: - Dispatch profile (W04.4)

    /// What a resolved call is about to be dispatched *on*, what that does to the world, and the
    /// fingerprint of the definition it will run against.
    struct DispatchProfile: Equatable {
        let seam: ToolDispatchSeam
        let effectClass: ToolEffectClass
        /// Empty only when nothing will dispatch — there is no definition to bind to.
        let definitionDigest: String

        /// Nothing will dispatch: the call fails below with its own message, and holding a
        /// confirmation in front of a tool that does not exist teaches a wearer nothing.
        static let unrouted = DispatchProfile(seam: .native, effectClass: .readOnly,
                                              definitionDigest: "")
    }

    /// Resolve the seam, effect class and definition digest for a call, using the same routing
    /// order `execute(_:)` itself uses.
    ///
    /// Deliberately re-derivable rather than cached: it is called once before the policy runs and
    /// again before an approval is spent, and the second call is what notices that the definition
    /// or the routing moved while a person was being asked.
    ///
    /// A tool whose AI feature is switched off is `.unrouted`, on every seam (Plan HR P2 item 6):
    /// `execute(_:)` refuses it before anything dispatches, so the profile says the same — nothing
    /// will run, and there is nothing to hold a confirmation in front of or bind an approval to.
    func dispatchProfile(for call: ResolvedToolCall) -> DispatchProfile {
        let name = call.name
        let args = call.arguments.rawValues

        if AIFeatureGate.disabledFeature(forTool: name) != nil { return .unrouted }

        if let tool = registry.tool(named: name) {
            let digest = ToolDefinitionDigest.digest(name: tool.name, description: tool.description,
                                                     schema: tool.parametersSchema)
            // A user-authored HTTP tool is native only in the sense that the registry holds it:
            // what it does lives at the far end of a URL the app has never reviewed.
            if tool is CustomToolWrapper {
                return DispatchProfile(seam: .custom(id: tool.name), effectClass: .unknown,
                                       definitionDigest: digest)
            }
            // An add-on's skill runs inside the app's sandbox, but what it asks of the hosts it
            // names was written outside this repository (Plan GF).
            if let addOn = tool as? AddOnToolWrapper {
                return DispatchProfile(seam: .addOn(id: addOn.addOnID), effectClass: addOn.effectClass,
                                       definitionDigest: digest)
            }
            // A ready-made Shortcut's class is its manifest's: the table by name cannot know an entry.
            if let entry = tool as? ShortcutEntryTool {
                return DispatchProfile(seam: .native, effectClass: entry.effectClass, definitionDigest: digest)
            }
            return DispatchProfile(
                seam: .native,
                effectClass: ToolEffectClassifier.nativeClass(name: name, args: args,
                                                              semantics: tool.executionSemantics),
                definitionDigest: digest)
        }

        // A composition binds a native tool by name and nothing else, so it never reaches the
        // seams below and must not be classified as if it might.
        guard !call.context.origin.isComposition else { return .unrouted }

        // An add-on name the registry did not vend (switched off, or withheld under Medical
        // Compliance) is not anybody else's tool: it never falls through to a server or the gateway.
        guard !name.hasPrefix(AddOnToolWrapper.namePrefix) else { return .unrouted }
        // Nor is a ready-made Shortcut that is withheld right now.
        guard !registry.isShortcutEntry(named: name) else { return .unrouted }
        // Nor is this one, whose last notification ran out between being offered and being called.
        guard name != SpokenNotificationTool.toolName else { return .unrouted }
        // Nor is an accessibility tool while Reading Accessibility is off.
        guard !registry.isWithheldAccessibilityTool(named: name) else { return .unrouted }

        if let mcp = mcpClient, let tool = mcp.offeredTool(matching: name),
           let server = mcp.server(id: tool.serverId), server.enabled {
            return DispatchProfile(
                seam: .mcpServer(id: server.id),
                effectClass: ToolEffectClassifier.externalClass(name: tool.name,
                                                                description: tool.description,
                                                                annotations: tool.annotations),
                definitionDigest: ToolDefinitionDigest.digest(name: tool.name,
                                                              description: tool.description,
                                                              schema: tool.inputSchema))
        }

        if openClawBridge != nil, Config.isOpenClawAgentActive {
            return DispatchProfile(seam: .gateway, effectClass: .unknown,
                                   definitionDigest: ToolDefinitionDigest.digest(
                                       name: name, description: "gateway delegation", schema: [:]))
        }

        return .unrouted
    }

    /// Handle a root tool call from a model turn. A thin adapter over `execute(_:)` so the provider
    /// integrations keep one signature; everything below the adapter sees the same resolved call a
    /// composed child does.
    func handleToolCall(name: String, args: [String: Any]) async -> ToolResult {
        await executeRoot(name: name, args: args).toolResult
    }

    /// The same root adapter, keeping the typed outcome. Callers that can act on the retry
    /// disposition (the tool-loop driver, the live-session router) use this one; the `ToolResult`
    /// adapter above stays for the provider wires, which only ever needed the text.
    ///
    /// `invocationID` is the caller's own identifier for the delivery — a provider's `tool_use` /
    /// `tool_call` id, or a live-session function-call id. Supplying it is what lets a redelivery of
    /// the same call be recognised as the same operation instead of executed a second time; where a
    /// caller has no stable id, the default fresh UUID keeps every delivery distinct.
    func executeRoot(name: String, args: [String: Any],
                     origin: ToolInvocationOrigin = .model,
                     invocationID: String = UUID().uuidString) async -> ToolExecutionOutcome {
        await execute(.root(name: name, arguments: ToolArguments(args), origin: origin,
                            invocationID: invocationID))
    }

    /// Authorize and dispatch one resolved call. Routing order: native → MCP → OpenClaw → error.
    ///
    /// Every acting path in the app funnels through here — a model tool call, a deterministically
    /// classified utterance, a Siri Action, and a skill pack's `.tool` binding — so the policy
    /// ladder is evaluated exactly once against the *real* target and its final arguments.
    func execute(_ call: ResolvedToolCall) async -> ToolExecutionOutcome {
        var gate: ActivityGateRecord?
        let outcome = await authorizeAndDispatch(call, gate: &gate)
        recordActivity(call, gate: gate, outcome: outcome)
        // Plan NN §5: what the app worked out may be said on a job whose vault has no manual.
        if outcome.isCompleted {
            NoManualEvidenceBoard.shared.noteTool(
                call.name, arguments: call.arguments.rawValues.values.map { "\($0)" }.joined(separator: " "),
                result: outcome.text, jobId: FieldSessionService.shared.activeSession?.id)
        }
        return outcome
    }

    /// How the ladder treated a call, captured for the trail as the call goes through. Nil when
    /// nothing was decided about it — a switched-off feature, a withheld egress, an unknown tool,
    /// a call cancelled before dispatch.
    private struct ActivityGateRecord {
        var gate: ActivityToolGate
        let effectClass: ToolEffectClass
        /// What a held call was held for (Plan LE P1); nil for every other gate.
        var holdKey: String? = nil
        /// Where a native tool said what its call came to; nil for every other seam.
        var toolReport: ActivityToolReporting.Slot? = nil
    }

    private func authorizeAndDispatch(_ call: ResolvedToolCall,
                                      gate: inout ActivityGateRecord?) async -> ToolExecutionOutcome {
        let name = call.name
        let args = call.arguments.rawValues
        // Phase 3: track tools used this turn for skill detection. A composed child records its
        // resolved target *and* keeps the pack action its parent already recorded — the pair is the
        // useful signal; only the user-visible progress reporting below is de-duplicated.
        turnToolNames.append(name)
        onToolDispatched?(name)

        // A switched-off AI feature is unreachable, whatever reached for it (Plan HR P2 item 6).
        // Checked first — ahead of the egress screen, the policy and every seam — so a model turn
        // in any mode, Siri, a skill pack and a composed child are all refused the same way, with
        // the same words the tool's own inline check gives. The inline checks stay as a second line.
        if let refusal = featureGateRefusal(call) { return refusal }
        // A page nobody asked for stops here, ahead of the policy, so no approval card goes up.
        if let refusal = expertRequestRefusal(call) { return refusal }

        let safetyContext = safetyContextProvider?() ?? SafetyContext.live(now: Date(), location: nil)
        // Resolved before the policy runs, because both the effect-class floor and the binding an
        // approval is issued against need to know what will actually be dispatched — a native tool,
        // a named server's tool, a user-authored HTTP call, or the gateway.
        let profile = dispatchProfile(for: call)

        // Plan LU §4: in a private conversation a memory-like native tool is refused before
        // anything is asked or run, so no approval card goes up for something that would keep what
        // the wearer asked not to be kept. A wearer-directed tool runs as usual (decision 2).
        if let refusal = privateConversationRefusal(call, profile: profile) { return refusal }

        // Outbound egress screen (Plan R), hoisted ahead of authorization. A call whose arguments
        // carry secrets or PII is withheld whatever anyone would have said about it, so screening
        // first means a person is never asked to approve something that was never going to leave
        // the device — and an approval is never obtained for a call that then does not happen.
        var screenedArgs: [String: Any]?
        if case .mcpServer = profile.seam, let mcp = mcpClient,
           let tool = mcp.offeredTool(matching: name),
           let server = mcp.server(id: tool.serverId), server.enabled {
            let verdict = EgressScreen.evaluate(args, policy: server.policy)
            if !verdict.hits.isEmpty {
                mcp.recordEgress(serverLabel: server.label, toolName: tool.name, verdict: verdict)
            }
            if let reason = verdict.blockReason {
                // The screen's reason names the patterns it matched *in the arguments*.
                PrivacyLog.toolGate(.egressWithheld, tool: name)
                return .rejected(reason: "The arguments to '\(name)' contained sensitive data, so the call to \(server.label) was withheld for safety (\(reason)). Do not retry; tell the user it was blocked.")
            }
            screenedArgs = verdict.redactedArgs ?? args
        } else if let refusal = nativeEgressRefusal(call, profile: profile) {
            // Plan LT §2: a native tool that sends model-written text to a third party is screened
            // the same way, with `.block`: a secret never goes into a search query.
            PrivacyLog.toolGate(.egressWithheld, tool: name)
            return refusal
        }

        // Plan LT §2: after the screen, so it reads what would actually leave.
        let privateSpan = privateSpanAsk(call, profile: profile, outboundArgs: screenedArgs ?? args)
        if privateSpan != nil { PrivacyLog.toolGate(.privateSpanCopied, tool: name) }
        // Who and what the call is about is settled once, here, before anyone is asked: the
        // question names it, and the run below uses it as it was shown.
        let preparation = settle(call)
        var decision = authorizationDecision(call, profile: profile, safetyContext: safetyContext,
                                             privateSpan: privateSpan, preparation: preparation)
        // Plan LE P1: a held call put back in front of the wearer from the check-in always asks,
        // even where the ladder would now let it run by itself. This only ever adds a question; it
        // never lets through anything the ladder stopped.
        // A call that will only say what it still needs has nothing to ask about.
        if HeldCallReplay.asksFirst, preparation?.onlyAnswers != true, case .allow = decision {
            decision = .confirm(summary: preparation?.summary
                                ?? PromptInjectionPolicy.actionSummary(toolName: name, args: args))
        }
        if case .hold = decision, privateSpan == nil,
           let present = homeDecisionIfPresent(call, profile: profile, safetyContext: safetyContext,
                                               preparation: preparation) {
            decision = present
        }
        // What a hold is filed under, and what an answer to the same call finds it by.
        let holdKey = ActivityHoldKey.make(seamIdentity: profile.seam.identity, toolName: name,
                                           definitionDigest: profile.definitionDigest,
                                           argumentsDigest: CanonicalArgumentDigest.digest(args))

        // What the trail records if the call goes on to dispatch (Plan IW P1).
        var dispatchGate = ActivityGateRecord(gate: .ran(approvalSummary: nil),
                                              effectClass: profile.effectClass)
        func stopped(_ stop: ActivityToolGate) -> ActivityGateRecord {
            ActivityGateRecord(gate: stop, effectClass: profile.effectClass)
        }

        // Let through by something the wearer always allows, rather than asked about.
        var ranOnStandingYes = false

        switch decision {
        case .allow:
            // The same call held earlier ran now: what it was waiting on has happened. Not when it
            // only says what it still needs: then nothing ran, and it is still waiting.
            if preparation?.onlyAnswers != true { answerHold(holdKey, .approved) }

        // Every verdict below stopped the call before it ran, so they are all `rejected`: nothing
        // happened, and repeating the call reaches the same answer.
        case .refuse(let reason, let message):
            authorizationEvents.record(call: call, verdict: reason.rawValue)
            gate = stopped(.refused(code: reason.rawValue))
            return .rejected(reason: message)

        case .block(let message):
            PrivacyLog.toolGate(.blockedBySafety, tool: name)
            gate = stopped(.refused(code: ActivityFeed.RefusalCode.blockedBySafety))
            return .rejected(reason: message)

        case .hold(let summary, let message):
            onActionHeld?(summary)
            noteUnrun(summary, for: call)
            // The same moment `onActionHeld` feeds the held-recommendation store: one trail entry
            // per held action, written here where the tool is known.
            gate = stopped(.held)
            gate?.holdKey = holdKey
            keepHeldCall(holdKey, name: name, arguments: args)
            PrivacyLog.toolGate(.heldForReengagement, tool: name,
                                detail: PrivacyToken(safetyContext.autonomy.rawValue))
            return .rejected(reason: message)

        case .confirm(let summary):
            guard let coordinator = confirmationCoordinator else {
                // No confirmation UI wired (e.g. headless): fail closed rather than actuate blind.
                PrivacyLog.toolGate(.noConfirmationCoordinator, tool: name)
                gate = stopped(.refused(code: ActivityFeed.RefusalCode.noConfirmation))
                return .rejected(reason: ToolAuthorizationPolicy.unavailableConfirmationMessage(name))
            }
            // The confirmation summary quotes the arguments back ("send \'meet at 8\' to …"),
            // which is the very thing the gate is holding — so the tool name is all that is kept.
            PrivacyLog.toolGate(.confirmationRequired, tool: name)
            // Consulted only where the answer would have been to ask: a refusal and a block above
            // stand whatever has been allowed, and so does a hold on anything but the home.
            let alwaysOptions = privateSpan == nil
                ? standingOptions(call, profile: profile, preparation: preparation) : []
            if standingYesCovers(call, options: alwaysOptions, safetyContext: safetyContext) {
                PrivacyLog.toolGate(.standingApprovalUsed, tool: name)
                dispatchGate.gate = .ranAlwaysAllowed(summary: summary)
                ranOnStandingYes = true
                answerHold(holdKey, .approved)
                break
            }
            // Plan LP §1: a step of a plan the wearer approved as a whole carries its grant. It is
            // spent here, against the call as it stands now, exactly as an answer to the prompt
            // below would be; anything that no longer matches — changed arguments, a moved
            // definition, another plan's grant — spends nothing and the call asks on its own.
            // A copied private span was not on the plan the wearer approved, so it asks on its own.
            // Nor does a grant pay when the person settled now is not the one the plan named.
            if let planned = PlanApprovalScope.stepGrant, call.context.depth == 0, privateSpan == nil,
               preparation == nil || planned.summary == summary {
                let atDispatch = dispatchProfile(for: call)
                let spending = coordinator.approvalGrants.binding(
                    seam: atDispatch.seam, toolName: name,
                    definitionDigest: atDispatch.definitionDigest, args: args)
                let verdict = coordinator.approvalGrants.redeem(nonce: planned.nonce, against: spending,
                                                                scope: planned.scope)
                if case .consumed = verdict {
                    PrivacyLog.toolGate(.planApprovalSpent, tool: name)
                    dispatchGate.gate = .ran(approvalSummary: summary)
                    answerHold(holdKey, .approved)
                    break
                }
                if let refusal = verdict.refusal {
                    authorizationEvents.record(call: call, verdict: refusal.rawValue)
                }
                PrivacyLog.toolGate(.approvalNotBound, tool: name)
            }
            // What the wearer is being asked about, fixed at the moment of asking.
            let asked = coordinator.approvalGrants.binding(
                seam: profile.seam, toolName: name, definitionDigest: profile.definitionDigest,
                args: args)
            let card = approvalCardProvider?(name, args)
            let decision = await coordinator.requestApproval(
                toolName: name, summary: summary, binding: asked, card: card,
                reversibility: ApprovalReversibility.classify(toolName: name, args: args),
                alwaysOptions: alwaysOptions)
            switch decision {
            case .chooseAnother:
                PrivacyLog.toolGate(.declinedByUser, tool: name)
                gate = stopped(.declined)
                answerHold(holdKey, .declined)
                guard card == approvalCardProvider?(name, args) else {
                    return .rejected(reason: "The job report changed. Open the current job to choose how to send it.")
                }
                let said = onChooseAnotherWay?(name) ?? "The technician chose another way."
                return .rejected(reason: said + " Nothing was sent by this call. Do not retry it.")
            case .consentWithdrawn:
                gate = stopped(.refused(code: ActivityFeed.RefusalCode.consentWithdrawn))
                return .rejected(reason: RemoteActionConsentGate.withdrawnMessage(tool: name))
            case .busy:
                // Another card was up, so this one was never shown. It used to come back as a
                // decline, and the model told the wearer they had said no to something they
                // never saw; now it is named, as a hold is.
                PrivacyLog.toolGate(.approvalBusy, tool: name)
                gate = stopped(.refused(code: ActivityFeed.RefusalCode.noConfirmation))
                noteUnrun(summary, for: call)
                return .rejected(reason: ToolAuthorizationPolicy.busyConfirmationMessage(name, held: summary))
            case .denied:
                PrivacyLog.toolGate(.declinedByUser, tool: name)
                gate = stopped(.declined)
                answerHold(holdKey, .declined)
                return .rejected(reason: ToolAuthorizationPolicy.declineMessage(name))
            case .approved(let nonce):
                // Switched off while the wearer was being asked: the feature's own refusal, not a
                // binding mismatch, because that is what actually changed.
                if let refusal = featureGateRefusal(call) { return refusal }
                // Spend the grant against the call as it stands *now*, re-derived rather than
                // reused. A yes given for one recipient, one body, one server or one definition
                // cannot pay for a different call that arrives behind it, and it cannot pay twice.
                let atDispatch = dispatchProfile(for: call)
                let spending = coordinator.approvalGrants.binding(
                    seam: atDispatch.seam, toolName: name,
                    definitionDigest: atDispatch.definitionDigest, args: args)
                let verdict = coordinator.approvalGrants.redeem(nonce: nonce, against: spending)
                if let refusal = verdict.refusal {
                    authorizationEvents.record(call: call, verdict: refusal.rawValue)
                    PrivacyLog.toolGate(.approvalNotBound, tool: name)
                    gate = stopped(.refused(code: refusal.rawValue))
                    return .rejected(reason: ApprovalGrantStore.refusalMessage(refusal, tool: name))
                }
                guard card == approvalCardProvider?(name, args) else {
                    gate = stopped(.refused(code: ActivityFeed.RefusalCode.noConfirmation))
                    return .rejected(reason: "The job report or its destination changed. Confirm the current report before sending.")
                }
                dispatchGate.gate = .ran(approvalSummary: summary)
                answerHold(holdKey, .approved)
            }
        }

        // Only a model's own root call speaks "still working" — a composed child runs inside its
        // parent's execution, which is already reporting, and the non-model origins have no turn to
        // narrate.
        let reportProgress = call.context.origin == .model && call.context.depth == 0

        // Cancelled while it was being authorized — the turn was abandoned, the session torn down.
        // Nothing has been dispatched and nothing is journaled: this is the one place where "it did
        // not happen" is something we actually know.
        if Task.isCancelled {
            return .failedBeforeExecution(reason: Self.cancelledBeforeDispatch(name))
        }

        // 1. Check native tools first.
        if let tool = registry.tool(named: name) {
            PrivacyLog.toolDispatch(.native, tool: name)
            let onStandingYes = ranOnStandingYes
            let toolReport = ActivityToolReporting.Slot()
            dispatchGate.toolReport = toolReport
            gate = dispatchGate
            let semantics = Self.semantics(tool.executionSemantics, toolName: name,
                                           glassesConnected: glassesCameraConnected(),
                                           routerDefault: toolTimeoutSeconds)
            return await dispatch(call, semantics: semantics,
                                  reportProgress: reportProgress) { key in
                // The executing call is task-local so a tool that composes another one names its
                // own invocation as the parent instead of inventing a fresh root; the operation's
                // idempotency key rides alongside for any adapter that can put one on the wire.
                // Plan GV: a phone-photo ledger rides too, so a photo the user cancelled reaches
                // the model as a plain sentence whatever the tool itself says about it.
                //
                // Plan LA: the tool's own word on whether the request landed rides beside its
                // string (`ActionCompletionReport`). Only a native tool's call has a slot to write
                // to, and only a root call's report reaches the caller.
                try await ToolInvocationScope.$current.withValue(call) {
                    try await OperationScope.$idempotencyKey.withValue(key) {
                        try await ActionCompletionReport.capture(isRoot: call.context.depth == 0) {
                            try await ActivityToolReporting.$slot.withValue(toolReport) {
                                // Set for every tool, so one that prepares nothing never passes
                                // on what was settled for a call above it.
                                try await ToolPreparationScope.$current.withValue(preparation) {
                                    // Set for every tool, so a call the wearer approved is
                                    // never held to its parent's standing yes.
                                    try await StandingApprovalScope.$isActive.withValue(onStandingYes) {
                                        try await PhoneCaptureScope.run { try await tool.execute(args: args) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // A composition binds a native tool by name and nothing else. Falling through to MCP or the
        // gateway here would let an authored binding reach a third-party server the user never
        // pointed it at.
        guard !call.context.origin.isComposition else {
            return .failedBeforeExecution(
                reason: "This skill's underlying tool '\(name)' isn't available on this device.")
        }

        // An add-on skill the registry did not vend is withheld, not unknown: handing its name and
        // arguments to an MCP server or the gateway would send them somewhere the add-on's sheet
        // never named (Plan GF).
        guard !name.hasPrefix(AddOnToolWrapper.namePrefix) else {
            return .failedBeforeExecution(reason: "That add-on isn't available right now.")
        }
        // Nor may a withheld ready-made Shortcut's arguments go to a server or the gateway: the
        // message a send was withheld with in Medical Compliance would leave by another door.
        guard !registry.isShortcutEntry(named: name) else {
            return .failedBeforeExecution(reason: "That Shortcut isn't available right now.")
        }
        guard name != SpokenNotificationTool.toolName else {
            return .failedBeforeExecution(reason: SpokenNotificationTool.nothingRecent)
        }
        // An accessibility tool called after its switch went off, from earlier in the conversation or
        // by a live session that declared it, is refused here rather than sent on to the gateway.
        guard !registry.isWithheldAccessibilityTool(named: name) else {
            return .failedBeforeExecution(
                reason: "Reading Accessibility is off. It can be turned on in Settings → Accessibility.")
        }

        // 2. Check MCP servers for the tool (matched on its fully-qualified, namespace-isolated
        //    name so a server can't shadow a native tool). Blocked (tool-poisoned) tools are
        //    never matched here, so the model can't reach them.
        if let mcp = mcpClient, let tool = mcp.offeredTool(matching: name),
           let server = mcp.server(id: tool.serverId), server.enabled {
            // Already screened above, before anybody was asked to approve anything.
            let outboundArgs = screenedArgs ?? args
            PrivacyLog.toolDispatch(.mcp, tool: name)
            gate = dispatchGate
            // A third-party server's tool declares nothing about itself, so it gets the same
            // assumption an unclassified native tool gets: it reached outside, we can't stop it,
            // and we don't know what a timeout left behind.
            return await dispatch(call, semantics: .conservativeDefault,
                                  reportProgress: reportProgress) { key in
                switch await mcp.performCall(tool: tool, server: server, arguments: outboundArgs,
                                             idempotencyKey: key) {
                case .answered(let text):
                    return text
                case .failed(let reason):
                    // The server answered that the call failed, so it is recorded as a failure the
                    // model may correct and try again. The reason carries the server's words inside
                    // the untrusted envelope, because the failure paths do not wrap.
                    throw RelayedToolOutcome(outcome: .failedBeforeExecution(reason: reason))
                }
            }
        }

        // 3. Fall through to OpenClaw for "execute" or unknown tools (BK P0: gateway delegation is
        // an autonomous action, so it needs Agent Mode on, not just a configured gateway).
        if let bridge = openClawBridge, Config.isOpenClawAgentActive {
            let taskDesc = args["task"] as? String ?? String(describing: args)
            // The task description is the request being handed to the gateway agent — the
            // wearer's instruction in full.
            PrivacyLog.toolDispatch(.gateway, tool: name)
            gate = dispatchGate
            // The bridge answers authoritatively or not at all — it has no timeout race of its own.
            return ToolExecutionOutcome(await bridge.delegateTask(task: taskDesc, toolName: name))
        }

        return .failedBeforeExecution(reason: "Unknown tool: \(name)")
    }

    // MARK: - Activity trail (Plan IW P1)

    /// Write the trail entry for a call the ladder decided about. Reads make none (the titler
    /// returns nil for them); a plan step is recorded as a planned step with the plan's goal, and
    /// a call inside a scheduled run as scheduled.
    private func recordActivity(_ call: ResolvedToolCall, gate: ActivityGateRecord?,
                                outcome: ToolExecutionOutcome) {
        guard let activityRecorder, let gate else { return }
        let actionKey = call.arguments.rawValues["action"] as? String
        // Only the plan step itself: a call it composes is recorded as an ordinary action.
        let plannedStep = call.context.depth == 0 ? ActivityScope.plannedStep : nil
        guard let entry = ActivityFeed.toolCall(
            tool: call.name, actionKey: actionKey, effectClass: gate.effectClass, gate: gate.gate,
            outcome: outcome, invocationOrigin: call.context.origin,
            scheduledTask: ActivityScope.scheduledTask, plannedStep: plannedStep,
            operationID: call.context.invocationID, jobThreadID: activityJobThread(),
            goalStep: call.context.depth == 0 ? ActivityScope.goalStep : nil,
            holdKey: gate.holdKey, report: gate.toolReport?.report,
            at: Date()) else { return }
        activityRecorder.record(entry)
    }

    // MARK: - Held calls (Plan LE P1)

    /// A call the wearer answered at the boundary: the trail entry it was held under, if any,
    /// takes the answer, and the kept copy goes.
    private func answerHold(_ key: String, _ resolution: ActivityResolution) {
        heldCalls[key] = nil
        activityRecorder?.resolveHold(key: key, resolution: resolution, at: Date())
    }

    private func keepHeldCall(_ key: String, name: String, arguments: [String: Any], at now: Date = Date()) {
        heldCalls = heldCalls.filter { now.timeIntervalSince($0.value.heldAt) < ActivityHoldPolicy.lifetime }
        heldCalls[key] = HeldCall(name: name, arguments: arguments, heldAt: now)
        while heldCalls.count > Self.heldCallCap,
              let oldest = heldCalls.min(by: { $0.value.heldAt < $1.value.heldAt })?.key {
            heldCalls[oldest] = nil
        }
    }

    /// Whether a held call can still be put back in front of the wearer.
    func canReplayHeld(key: String, now: Date = Date()) -> Bool {
        guard let held = heldCalls[key] else { return false }
        return now.timeIntervalSince(held.heldAt) < ActivityHoldPolicy.lifetime
    }

    /// Put a held call back through the ladder, as the wearer's own request, asking first whatever
    /// the ladder would now say (`HeldCallReplay`). The approval card is the call's own; nothing is
    /// approved here. Nil when the call is no longer kept — after a relaunch, or past its lifetime.
    func replayHeld(key: String, now: Date = Date()) async -> ToolExecutionOutcome? {
        guard canReplayHeld(key: key, now: now), let held = heldCalls[key] else { return nil }
        // Plan LE P2: a replay can run inside another call (`activity` `deal_with_first`). No plan
        // step's grant it might be nested under can pay for it: the wearer answers it themselves.
        return await PlanApprovalScope.$stepGrant.withValue(nil) {
            await HeldCallReplay.$asksFirst.withValue(true) {
                await self.executeRoot(name: held.name, args: held.arguments, origin: .user)
            }
        }
    }

    /// A journal state change, passed on to the trail entry for the same operation.
    private func settleActivity(_ record: OperationRecord) {
        guard let outcome = ActivityFeed.outcome(of: record.state) else { return }
        activityRecorder?.settle(operationID: record.operationID, outcome: outcome)
    }

    /// What a `PreparingTool` settles about this call, or nil for any other tool.
    private func settle(_ call: ResolvedToolCall) -> ToolCallPreparation? {
        (registry.tool(named: call.name) as? any PreparingTool)?.prepare(args: call.arguments.rawValues)
    }

    /// Whether a call would run nothing and only answer what it still needs.
    func onlyAnswers(name: String, args: [String: Any]) -> Bool {
        settle(.root(name: name, arguments: ToolArguments(args), origin: .model))?.onlyAnswers == true
    }

    /// The policy ladder's verdict for a call on its resolved profile. One function, so the
    /// dispatch point and a plan's preflight (Plan LP) can never disagree about what asks.
    ///
    /// A call that will only answer what it still needs runs nothing, so nobody is asked about it.
    /// A refusal, a block and a hold stand as they are.
    private func authorizationDecision(_ call: ResolvedToolCall, profile: DispatchProfile,
                                       safetyContext: SafetyContext,
                                       privateSpan: PrivateSpanAsk? = nil,
                                       preparation: ToolCallPreparation?) -> ToolAuthorizationDecision {
        let entry = registry.tool(named: call.name) as? ShortcutEntryTool
        let decision = ToolAuthorizationPolicy.evaluate(.init(
            call: call,
            agentModeEnabled: Config.agentModeEnabled,
            safetyContext: safetyContext,
            composedTargets: composedTargetPolicy,
            seam: profile.seam,
            effectClass: profile.effectClass,
            turnReadWeb: TurnWebExposure.turnReadWeb,
            privateSpan: privateSpan,
            preparedSummary: preparation?.summary,
            sendingShortcut: entry?.entry.effect == .sends))
        if preparation?.onlyAnswers == true, case .confirm = decision { return .allow }
        return decision
    }

    // MARK: - Native egress (Plan LT §2)

    /// The refusal for a native call whose profiled arguments carry a secret or PII, or
    /// nil. Screened with `.block` whatever any MCP server's policy is: a search query has no
    /// legitimate use for an API key, and redacting one would send a query nobody wrote.
    private func nativeEgressRefusal(_ call: ResolvedToolCall, profile: DispatchProfile) -> ToolExecutionOutcome? {
        guard case .native = profile.seam, let egress = registry.tool(named: call.name)?.egressProfile else {
            return nil
        }
        let outbound = egress.outboundArguments(from: call.arguments.rawValues)
        guard let reason = EgressScreen.evaluate(outbound, policy: .block).blockReason else { return nil }
        return .rejected(reason: Self.nativeEgressWithheldMessage(call.name, reason: reason))
    }

    /// The model-facing reason, the same shape as the MCP one.
    static func nativeEgressWithheldMessage(_ name: String, reason: String) -> String {
        "The text '\(name)' would have sent contained sensitive data, so it was not sent (\(reason)). Do not retry; tell the user it was blocked."
    }

    /// The private-span rule's ask for this call, or nil (`PrivateSpanCheck`). Applies to a native
    /// tool with an egress profile, an MCP server's tool, a user-authored HTTP tool and the gateway
    /// — every seam that sends model-written text off the device — and only to a call the turn's
    /// ledger shows in flight.
    private func privateSpanAsk(_ call: ResolvedToolCall, profile: DispatchProfile,
                                outboundArgs: [String: Any]) -> PrivateSpanAsk? {
        guard let ledger = turnLedger() else { return nil }
        // A composed child runs inside its parent's ledger entry, under the parent's name.
        guard ledger.hasCallInFlight(tool: call.context.depth == 0 ? call.name : nil) else { return nil }
        let outbound: [String]
        let destination: PrivateSpanCheck.Destination
        switch profile.seam {
        case .native:
            guard let egress = registry.tool(named: call.name)?.egressProfile else { return nil }
            outbound = egress.outboundText(from: outboundArgs)
            destination = .native(askVerb: egress.askVerb)
        case .mcpServer(let id):
            outbound = NativeEgressProfile.strings(in: outboundArgs)
            destination = .server(label: mcpClient?.server(id: id)?.label
                                  ?? ActionDataSummary.serverLabel(fromQualifiedName: call.name)
                                  ?? String(localized: "an external tool"))
        case .gateway:
            outbound = NativeEgressProfile.strings(in: outboundArgs)
            destination = .gateway
        case .custom:
            outbound = NativeEgressProfile.strings(in: outboundArgs)
            destination = .customTool(name: call.name)
        case .addOn:
            guard let addOn = registry.tool(named: call.name) as? AddOnToolWrapper,
                  let egress = addOn.egressProfile else { return nil }
            outbound = egress.outboundText(from: outboundArgs)
            destination = .customTool(name: addOn.addOnName)
        }
        guard let finding = PrivateSpanCheck.check(outbound: outbound,
                                                   reads: ledger.privateSpanReads) else { return nil }
        return PrivateSpanAsk(finding: finding, destination: destination)
    }

    // MARK: - Always allowed

    /// What the wearer could say "always" to for this call. A tool running inside another is the
    /// inner half of something else, so it has none and is asked about on its own.
    private func standingOptions(_ call: ResolvedToolCall, profile: DispatchProfile,
                                 preparation: ToolCallPreparation?) -> [StandingApprovalOption] {
        guard call.context.depth == 0, !call.context.origin.isComposition else { return [] }
        let args = call.arguments.rawValues
        var asked = StandingApprovalCall(tool: call.name, args: args, seam: profile.seam,
                                         definitionDigest: profile.definitionDigest)
        if case .mcpServer(let id) = profile.seam { asked.serverLabel = mcpClient?.server(id: id)?.label }
        asked.shortcutEntry = (registry.tool(named: call.name) as? ShortcutEntryTool)?.entry
        if case .ready(let input, _, _)? = preparation { asked.settledInput = input }
        if call.name == "smart_home", let scene = StandingApprovalPolicy.sceneName(in: args) {
            asked.sceneTouchesSecurity = sceneTouchesSecurity(scene)
        }
        if call.name == "home_assistant", let entity = args["entity_id"] as? String {
            asked.homeDeviceName = homeDeviceName(entity)
        }
        return StandingApprovalPolicy.options(for: asked)
    }

    /// Whether something the wearer always allows covers this call, now.
    ///
    /// Not every time, even then. An action that can't be undone asks on a turn that read a web
    /// page, a sign or a message, because the request may be theirs rather than the wearer's. A
    /// message asks in quiet hours while that rule is on. A held call put back asks, because that
    /// is what putting it back is for.
    private func standingYesCovers(_ call: ResolvedToolCall, options: [StandingApprovalOption],
                                   safetyContext: SafetyContext) -> Bool {
        guard !options.isEmpty, !HeldCallReplay.asksFirst,
              confirmationCoordinator?.standingYesCovers(options) == true else { return false }
        let sends = (registry.tool(named: call.name) as? ShortcutEntryTool)?.entry.effect == .sends
            || SafetySupervisor.messagingTools.contains(call.name)
        if sends, Config.agentModeEnabled, safetyContext.enabledRules.contains(.timeOfDay),
           SafetySupervisor.isQuietHour(safetyContext) { return false }
        return !turnReadOutsideText
            || ApprovalReversibility.classify(toolName: call.name, args: call.arguments.rawValues) == .reversible
    }

    /// Whether this turn read a web page, a sign or a message, whose words may be what is asking.
    private var turnReadOutsideText: Bool {
        let ledger = turnLedger()
        return TurnWebExposure.turnReadWeb
            || (ledger?.hasCallInFlight(tool: nil) == true && ledger?.readExternalUntrusted == true)
    }

    /// The same for a question a running tool asks by itself, about something that can't be undone:
    /// never on a turn that read outside text, and never for a held call put back.
    func standingYesCoversQuestion(_ option: StandingApprovalOption) -> Bool {
        !HeldCallReplay.asksFirst && !turnReadOutsideText
            && confirmationCoordinator?.standingYesCovers([option]) == true
    }

    /// What a held home call would get if the wearer were at the phone, when they always allow it.
    ///
    /// A locked phone counts as away, and an acting tool is held then because nobody is there to
    /// answer. Nobody needs to answer for a light that is always allowed, and a phone locked by the
    /// bed is when a light is most wanted. Only the presence rule is set aside: the ladder runs
    /// again with every other one, so the home region still blocks.
    private func homeDecisionIfPresent(_ call: ResolvedToolCall, profile: DispatchProfile,
                                       safetyContext: SafetyContext,
                                       preparation: ToolCallPreparation?) -> ToolAuthorizationDecision? {
        guard SafetySupervisor.actuationTools.contains(call.name),
              standingYesCovers(call, options: standingOptions(call, profile: profile, preparation: preparation),
                                safetyContext: safetyContext) else { return nil }
        var present = safetyContext
        present.autonomy = .autoAct
        return authorizationDecision(call, profile: profile, safetyContext: present, preparation: preparation)
    }

    // MARK: - Plan approval (Plan LP §1)

    /// What dispatching this plan step would decide, worked out in the order `authorizeAndDispatch`
    /// uses — feature and expert gates, the egress screen, then the ladder with the step's exact
    /// arguments — and nothing recorded, because nothing is being dispatched.
    func planPreflight(name: String, args: [String: Any]) -> PlanStepPreflight {
        let call = ResolvedToolCall.root(name: name, arguments: ToolArguments(args), origin: .model)
        guard let coordinator = confirmationCoordinator,
              featureGateRefusal(call, recording: false) == nil,
              expertRequestRefusal(call, recording: false) == nil else { return .noAsk }
        let profile = dispatchProfile(for: call)
        let raw = call.arguments.rawValues
        if case .mcpServer = profile.seam, let mcp = mcpClient,
           let tool = mcp.offeredTool(matching: name),
           let server = mcp.server(id: tool.serverId), server.enabled,
           EgressScreen.evaluate(raw, policy: server.policy).blockReason != nil {
            return .noAsk   // withheld at dispatch whatever anyone says; nothing to ask about
        }
        if nativeEgressRefusal(call, profile: profile) != nil { return .noAsk }   // Plan LT §2
        let safetyContext = safetyContextProvider?() ?? SafetyContext.live(now: Date(), location: nil)
        let preparation = settle(call)
        guard case .confirm(let summary) = authorizationDecision(
            call, profile: profile, safetyContext: safetyContext, preparation: preparation) else {
            return .noAsk
        }
        // A step the wearer always allows needs no place on the plan's card.
        let always = standingOptions(call, profile: profile, preparation: preparation)
        if standingYesCovers(call, options: always, safetyContext: safetyContext) { return .noAsk }
        return .confirm(summary: summary,
                        binding: coordinator.approvalGrants.binding(
                            seam: profile.seam, toolName: name,
                            definitionDigest: profile.definitionDigest, args: raw))
    }

    func requestPlanApproval(_ approval: PlanApproval, scope: String,
                             ttl: TimeInterval) async -> PlanApprovalOutcome {
        guard let coordinator = confirmationCoordinator else { return .unavailable }
        return await coordinator.requestPlanApproval(approval, scope: scope, ttl: ttl)
    }

    @discardableResult
    func revokePlanGrants(scope: String) -> Int {
        confirmationCoordinator?.approvalGrants.revoke(scope: scope) ?? 0
    }

    // MARK: - AI feature gate (Plan HR P2 item 6)

    /// The refusal for a call whose AI feature is switched off, or nil when it may proceed.
    ///
    /// `rejected` because policy stopped it before anything ran and repeating it reaches the same
    /// answer until the wearer turns the feature back on; the text is `AIFeatureGate.disabledMessage`,
    /// exactly what the tool's own inline check returns, so the model hears one sentence whichever
    /// gate caught the call. Recorded as a content-free security event like every other refusal.
    /// `recording: false` asks the same question without writing a refusal down — a plan's
    /// preflight (Plan LP), which only wants to know whether a step would stop here.
    private func featureGateRefusal(_ call: ResolvedToolCall, recording: Bool = true) -> ToolExecutionOutcome? {
        // A vault-only job (Plan KE). First, because no other answer here may lead round the seal.
        // A name the registry does not answer for is shut as well: it would fall through to MCP or
        // the gateway, which a sealed job does not reach, whichever name it arrived under.
        if vaultOnlySealed(), VaultOnlyPolicy.isSealed(tool: call.name) || registry.tool(named: call.name) == nil {
            if recording {
                authorizationEvents.record(call: call, verdict: ToolRefusalReason.vaultOnlySealed.rawValue)
                PrivacyLog.toolGate(.vaultOnlySealed, tool: call.name)
            }
            return .rejected(reason: VaultOnlyPolicy.refusal(tool: call.name))
        }
        // A tool of a trade the technician has not turned on is not declared (`FieldTradeGate`);
        // a call that reaches it anyway — a remembered name, a skill pack — gets the redirect,
        // never silence and never a guess.
        // A tool split by operation (`domain_calc`) is redirected by the operation asked for.
        var operation: String?
        if case .string(let value)? = call.arguments["operation"] { operation = value }
        if let redirect = FieldTradeGate.redirect(forTool: call.name, operation: operation,
                                                  activeTrades: activeTrades()) {
            if recording {
                authorizationEvents.record(call: call, verdict: ToolRefusalReason.featureDisabled.rawValue)
            }
            return .rejected(reason: redirect)
        }
        guard let feature = AIFeatureGate.disabledFeature(forTool: call.name) else { return nil }
        if recording {
            authorizationEvents.record(call: call, verdict: ToolRefusalReason.featureDisabled.rawValue)
        }
        return .rejected(reason: AIFeatureGate.disabledMessage(feature))
    }

    /// The refusal for paging an expert on a turn that did not ask for one (Plan KE P1), or nil.
    private func expertRequestRefusal(_ call: ResolvedToolCall, recording: Bool = true) -> ToolExecutionOutcome? {
        guard EscalateToExpertTool.pagesAnExpert(tool: call.name, args: call.arguments.rawValues),
              let refusal = EscalateToExpertTool.refusal(said: technicianWords(), previousReply: previousReply(),
                                                         expertName: call.arguments.rawValues["expert_name"] as? String,
                                                         action: call.arguments.rawValues["action"] as? String)
        else { return nil }
        if recording {
            authorizationEvents.record(call: call, verdict: ToolRefusalReason.expertNotRequested.rawValue)
            PrivacyLog.toolGate(.expertNotRequested, tool: call.name)
        }
        return .rejected(reason: refusal)
    }

    // MARK: - At-most-once dispatch

    /// Take one authorized call to the tool, at most once.
    ///
    /// Operations whose repetition is harmless — every read, and everything that converges on the
    /// same world state — go straight through: journaling them would buy nothing and would fill a
    /// security store with noise. Everything else is admitted against the journal first, so a second
    /// delivery of a call already recorded is answered from the record instead of being run again,
    /// across a process restart as well as within a session.
    private func dispatch(_ call: ResolvedToolCall, semantics: ToolExecutionSemantics,
                          reportProgress: Bool,
                          work: @escaping (String) async throws -> String) async -> ToolExecutionOutcome {
        let key = OperationIdempotencyKey.derive(call)
        let name = call.name

        guard !semantics.isSafeToRepeat else {
            return await executeWithTimeout(name: name, semantics: semantics,
                                            operationID: call.context.invocationID,
                                            reportProgress: reportProgress) { try await work(key) }
        }

        let journal = operationJournal
        switch journal.admit(call: call, semantics: semantics, key: key, at: Date()) {
        case .storageUnavailable:
            PrivacyLog.toolGate(.operationJournalUnavailable, tool: name,
                                detail: PrivacyToken("operation-journal-unavailable"))
            return .failedBeforeExecution(
                reason: "'\(name)' was not run because its safety record could not be saved. "
                    + "Unlock storage or try again after restarting; no action was taken.")

        case .duplicate(let existing):
            let advice = OperationRetryPolicy.advice(for: existing, semantics: semantics)
            PrivacyLog.toolGate(.alreadyJournaled, tool: name,
                                detail: PrivacyToken(existing.state.rawValue
                                                     + (advice.allowsAutomaticRetry ? "-repeatable" : "-needsReconcile")))
            return journal.replayOutcome(for: existing)

        case .proceed(let record):
            let sink = journalSink(operationID: record.operationID)
            return await resourceSerializer.withResource(name) {
                await executeWithTimeout(name: name, semantics: semantics,
                                         operationID: record.operationID,
                                         reportProgress: reportProgress,
                                         journalSink: sink) { try await work(key) }
            }
        }
    }

    /// Writes an operation's fate to the journal at the moment it is decided — including when it is
    /// decided *after* the router stopped waiting, which is the whole reason the sink exists rather
    /// than a return-value update: by then nobody is awaiting anything to update.
    private func journalSink(operationID: String) -> (ToolExecutionOutcome) -> Void {
        { [weak self] outcome in
            guard let self else { return }
            let resolution = self.operationJournal.resolve(operationID: operationID,
                                                           outcome: outcome, at: Date())
            switch resolution {
            case .recorded(let record):
                self.onOperationStatusChange?(record)
                self.settleActivity(record)
            case .late(let record):
                PrivacyLog.toolRun(.resolvedLate, tool: record.toolName,
                                   detail: PrivacyToken(record.state.rawValue))
                self.onOperationStatusChange?(record)
                self.settleActivity(record)
            case .unknownOperation:
                break
            }
        }
    }

    /// Ask tools that can answer what became of operations a previous process left in flight.
    ///
    /// Records nothing can answer for stay `unknown` — that is the honest state, and converting them
    /// to failures is exactly the lie this phase exists to stop.
    @discardableResult
    func reconcileRecoveredOperations(at now: Date = Date()) async -> Int {
        var settled = 0
        for record in operationJournal.recoveredOperations {
            guard let reconciler = registry.tool(named: record.toolName) as? OperationReconciling,
                  let outcome = await reconciler.reconcile(operationID: record.operationID,
                                                           idempotencyKey: record.idempotencyKey)
            else { continue }
            if case .recorded(let settledRecord) = operationJournal.resolve(
                operationID: record.operationID, outcome: outcome, at: now) {
                settleActivity(settledRecord)
            }
            settled += 1
        }
        if settled > 0 {
            PrivacyLog.toolRun(.reconciled, count: settled)
        }
        return settled
    }

    static func cancelledBeforeDispatch(_ tool: String) -> String {
        "'\(tool)' was cancelled before it ran, so it had no effect."
    }

    // MARK: - Timeout + "Still Working" Updates

    /// Execute a tool with a timeout and periodic "still working" TTS updates.
    ///
    /// The tool's own semantics decide three things here: how long the wait is, whether cancelling
    /// the abandoned work is worth asking for, and what a lost race *means*. Only a read yields an
    /// authoritative failure; anything that writes, sends, or actuates yields `outcomeUnknown`
    /// instead, because its effect may land in the moment after we stopped listening.
    private func executeWithTimeout(name: String, semantics: ToolExecutionSemantics,
                                    operationID: String, reportProgress: Bool = true,
                                    journalSink: ((ToolExecutionOutcome) -> Void)? = nil,
                                    work: @escaping () async throws -> String) async -> ToolExecutionOutcome {
        let startTime = Date()
        let timeoutSeconds = semantics.timeout.resolved(default: toolTimeoutSeconds)

        // "Still working" timer: fires every 10 seconds during long operations
        let stillWorkingTask = Task { @MainActor [weak self] in
            var elapsed = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000) // 10 seconds
                guard !Task.isCancelled else { break }
                elapsed += 10
                PrivacyLog.toolRun(.stillRunning, tool: name, seconds: Double(elapsed))
                // Plan LP §2: a plan that opened with a sentence has already said what is going
                // on, so its first "still working" is not said again.
                if reportProgress, PlanNarrationScope.current?.absorbsStillWorking() == true { continue }
                // A scheduled run is nobody's turn: there is no one waiting to be told it's still
                // going. (This task inherits the run's task-locals.)
                if LLMService.OffConversationScope.isActive { continue }
                if reportProgress { self?.onLongRunningUpdate?(elapsed) }
            }
        }

        // Race: tool execution vs timeout.
        //
        // Deliberately *not* a task group. A group implicitly awaits all of its children before
        // returning, so when the timeout sentinel won the race the group still blocked until the
        // real work finished — `cancelAll()` only signals cooperative cancellation, and most tools
        // here (HomeKit writes, URL-scheme launches, third-party SDK calls) never check it. The
        // "timeout" therefore bounded nothing.
        //
        // Instead the two racers resume a single continuation and `resolved` decides the winner, so
        // the caller returns on time. Cancellation is still requested, but work that ignores it is
        // abandoned rather than waited on — and logged if it lands late, since its side effect will
        // have happened after the model was told the call timed out.
        let resolved = OSAllocatedUnfairLock(initialState: false)
        /// Returns true for the first caller only.
        func claim() -> Bool {
            resolved.withLock { alreadyResolved in
                if alreadyResolved { return false }
                alreadyResolved = true
                return true
            }
        }

        let outcome: ToolExecutionOutcome = await withCheckedContinuation { continuation in
            let workTask = Task {
                let finished: ToolExecutionOutcome
                do {
                    finished = .completed(try await work())
                } catch let relayed as RelayedToolOutcome {
                    // A composing tool handing back the child outcome it can't answer for.
                    finished = relayed.outcome
                } catch {
                    finished = .failedBeforeExecution(
                        reason: "Tool error: \(error.localizedDescription)")
                }
                // Both branches journal, and both journal *here*, at the instant the fate is
                // decided. The late branch is the one that could not be done by returning a value:
                // nobody is awaiting this call any more, so the record is the only place the truth
                // can still land.
                if claim() {
                    journalSink?(finished)
                    continuation.resume(returning: finished)
                } else {
                    PrivacyLog.toolRun(.lateCompletion, tool: name)
                    journalSink?(finished)
                }
            }

            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                guard claim() else { return }
                // Asking a tool that never checks for cancellation to stop tells the caller nothing
                // and hides that the work is still in flight; only ask when it can answer.
                if semantics.cancellation.respondsToCancellation { workTask.cancel() }
                let seconds = Int(timeoutSeconds)
                let timedOut: ToolExecutionOutcome = semantics.timeoutIsAuthoritative
                    ? .failedBeforeExecution(
                        reason: ToolExecutionOutcome.timedOutRead(tool: name, seconds: seconds))
                    : .outcomeUnknown(
                        operationID: operationID,
                        message: ToolExecutionOutcome.timedOutUnknown(tool: name, seconds: seconds))
                journalSink?(timedOut)
                continuation.resume(returning: timedOut)
            }
        }

        stillWorkingTask.cancel()

        let duration = Date().timeIntervalSince(startTime)
        switch outcome {
        case .completed(let text):
            // A tool result describes the wearer's world back to them — a message body, a
            // health reading, a home entity's state. Length only.
            PrivacyLog.toolRun(.succeeded, tool: name, seconds: duration, characters: text.count)
        case .outcomeUnknown:
            // Not a failure and not a success: the effect may still be in flight. Nothing is fed to
            // the skill-gap signal, and nothing may retry it automatically.
            PrivacyLog.toolRun(.outcomeUnknown, tool: name, seconds: duration,
                               detail: PrivacyToken(semantics.effect.rawValue + "-"
                                                    + semantics.cancellation.rawValue))
        case .rejected(let reason), .failedBeforeExecution(let reason):
            PrivacyLog.toolRun(.failed, tool: name, seconds: duration,
                               characters: reason.count)
            // Skill Self-Evolution (Plan AW): a genuine tool-execution error is a skill-gap signal.
            // Record it off the critical path; the service is Agent-Mode-gated and re-checks. Timeouts
            // and intentional outcomes are filtered out so the proposal bank stays clean.
            if Config.agentModeEnabled, ToolFailureFilter.shouldRecord(reason) {
                let sample = FailureSample(kind: .toolError, prompt: "tool: \(name)", response: reason,
                                          toolName: name, at: Date())
                Task { @MainActor in
                    SkillEvolutionService.shared.record(sample)
                    _ = await SkillEvolutionService.shared.evolveIfNeeded()
                }
            }
        }

        return outcome
    }
}

/// Plan LE P1 — a held call put back in front of the wearer from the Evening Check-in asks first,
/// whatever the ladder would now say about it. A task-local, like `ActivityScope`, so the provider
/// wires and `NativeTool.execute(args:)` keep their shape. It only ever adds a confirmation.
enum HeldCallReplay {
    @TaskLocal static var asksFirst = false
}
