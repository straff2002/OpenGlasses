import Foundation

/// Routes Gemini WebSocket tool calls to native tools first, then OpenClaw bridge.
/// Used in Gemini Live mode when Gemini issues function calls over the WebSocket.
@MainActor
class ToolCallRouter {
    private let bridge: OpenClawBridge
    var nativeToolRouter: NativeToolRouter?
    private var inFlightTasks: [String: Task<Void, Never>] = [:]

    /// Two-phase response support (`Config.geminiNonBlockingToolsEnabled`): calls still
    /// running at `ackDelay` get an immediate ack (`willContinue` + SILENT scheduling) so
    /// the model's open transaction closes fast; their final result is then delivered
    /// WHEN_IDLE so the announcement never barges into the user. Fast calls keep the
    /// plain single-response shape.
    private var ackTimers: [String: Task<Void, Never>] = [:]
    private var ackedCallIds: Set<String> = []
    var supportsNonBlockingResponses = true
    static let ackDelay: Duration = .seconds(1)

    /// Plan BR P1: per-session circuit breaker — bounds runaway tool loops. The session
    /// manager resets its user-turn window and reads `suspendedToolNames` when re-declaring
    /// tools on reconnect.
    private var breaker = ToolCallBreaker()
    var suspendedToolNames: Set<String> { breaker.suspendedTools }

    /// `LiveVoiceEndPolicy.toolName` was called. Not a tool the registry knows: the session owns it.
    var onEndLiveSession: (() -> Void)?
    /// Puts a photo a tool handed back into the live model's view, the way `look_closely` puts its
    /// still there. False when this session cannot take a picture. The session sets it; without it
    /// no photo is shown, and none is sent as text either (see `liveResult`).
    var showResultPhoto: ((Data) -> Bool)?
    /// A tool the session itself declared and answers, such as a watch mode's (Plan OR). Returns
    /// the result for the model, or nil when the name is not one of the session's.
    var onSessionTool: ((_ name: String, _ args: [String: Any]) -> String?)?
    /// The only tools this session may run, when it is restricted. The declarations alone don't
    /// hold that: the model is listening to someone who isn't the wearer, and a name it invents
    /// still arrives here.
    var allowedToolNames: Set<String>?
    var hasInFlightCalls: Bool { !inFlightTasks.isEmpty }

    /// Callback to pause/resume camera streaming during tool execution (prevents instability).
    var onToolExecutionStarted: (() -> Void)?
    var onToolExecutionFinished: (() -> Void)?

    init(bridge: OpenClawBridge) {
        self.bridge = bridge
    }

    /// A user turn breaks the consecutive-call window (wired to input transcription).
    func noteUserTurn() {
        breaker.recordUserTurn()
    }

    func handleToolCall(
        _ call: GeminiFunctionCall,
        appHelpTurn: Bool = false,
        sendResponse: @escaping ([String: Any]) -> Void
    ) {
        let callId = call.id
        let callName = call.name

        // Metadata only: which tool, correlated by a fingerprint of the call id. The arguments are
        // the actual message being sent / note being saved / address being navigated to.
        PrivacyLog.toolCallReceived(name: callName, invocation: callId)

        if appHelpTurn, callName != AppHelpTool.toolName {
            PrivacyLog.toolCallRefused(name: callName, invocation: callId)
            sendResponse(buildToolResponse(callId: callId, name: callName, result: .failure(
                "This is a question about using Avenkin. Use app_help to explain the steps without taking action.")))
            return
        }

        if callName == LiveVoiceEndPolicy.toolName, let onEndLiveSession {
            onEndLiveSession()
            sendResponse(Self.toolResponse(callId: callId, name: callName,
                                           payload: ["result": LiveVoiceEndPolicy.toolResult],
                                           phase: .direct))
            return
        }

        if let result = onSessionTool?(callName, call.args) {
            sendResponse(Self.toolResponse(callId: callId, name: callName, payload: ["result": result],
                                           phase: .direct))
            return
        }

        if let allowedToolNames, !allowedToolNames.contains(callName) {
            PrivacyLog.toolCallRefused(name: callName, invocation: callId)
            sendResponse(buildToolResponse(callId: callId, name: callName,
                                           result: .failure("That tool isn't available in this session.")))
            return
        }

        // Plan BR P1: refuse suspended/runaway calls without executing — the message rides
        // back as the tool error so the model learns in-band and informs the user.
        if case .suspended(let message) = breaker.admit(toolName: callName) {
            PrivacyLog.toolCallRefused(name: callName, invocation: callId)
            sendResponse(buildToolResponse(callId: callId, name: callName, result: .failure(message)))
            return
        }

        // Pause camera/audio streaming during tool execution to prevent instability
        onToolExecutionStarted?()

        if supportsNonBlockingResponses && Config.geminiNonBlockingToolsEnabled {
            ackTimers[callId] = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.ackDelay)
                guard let self, !Task.isCancelled, self.inFlightTasks[callId] != nil else { return }
                self.ackedCallIds.insert(callId)
                PrivacyLog.toolCallAcked(name: callName, invocation: callId)
                sendResponse(Self.toolResponse(
                    callId: callId, name: callName,
                    payload: ["result": "Still working — the result will follow."],
                    phase: .ack))
            }
        }

        let argsKey = ToolCallBreaker.argsKey(call.args)
        let startedAt = Date()
        let task = Task { @MainActor in
            // Route through NativeToolRouter first (handles native → MCP → OpenClaw cascade)
            var outcome: ToolExecutionOutcome
            if let router = nativeToolRouter {
                // The live session's own id for this function call: a reconnect that redelivers it
                // resolves to the operation that already ran rather than running it twice.
                outcome = await router.executeRoot(name: callName, args: call.args,
                                                   origin: .model, invocationID: callId)
            } else if Config.isOpenClawAgentActive, !VaultOnlyPolicy.jobIsSealed {
                // Fallback: direct OpenClaw delegation (legacy path). BK P0: only as an active
                // agentic capability — delegateTask itself now fails closed otherwise, but don't
                // route here at all with Agent Mode off. Plan KE: nor on a vault-only job.
                let taskDesc = call.args["task"] as? String ?? String(describing: call.args)
                outcome = ToolExecutionOutcome(
                    await bridge.delegateTask(task: taskDesc, toolName: callName))
            } else {
                outcome = .failedBeforeExecution(reason: "Unknown tool '\(callName)'")
            }

            // Resume streaming after tool execution
            self.onToolExecutionFinished?()

            guard !Task.isCancelled else {
                PrivacyLog.toolCallCancelled(invocation: callId)
                return
            }

            // Identical-failure tracking: a tripped breaker appends its notice to the error
            // so the model stops retrying instead of hammering the same broken call. An unresolved
            // outcome is left alone — its own copy already forbids the retry, and counting it as a
            // failure would let a slow tool trip the breaker on work that is actually succeeding.
            if let notice = self.breaker.recordOutcome(
                toolName: callName, argsKey: argsKey, success: outcome.isCompleted) {
                switch outcome {
                case .rejected(let reason):
                    outcome = .rejected(reason: "\(reason)\n\(notice)")
                case .failedBeforeExecution(let reason):
                    outcome = .failedBeforeExecution(reason: "\(reason)\n\(notice)")
                case .completed, .outcomeUnknown:
                    break
                }
            }

            // Shape of the call, not its answer: the outcome's own text is the tool's output.
            PrivacyLog.toolCallCompleted(
                name: callName, invocation: callId, outcome: outcome.privacyOutcome,
                durationMs: Int(Date().timeIntervalSince(startedAt) * 1000))

            let response = self.buildToolResponse(callId: callId, name: callName,
                                                  result: outcome.toolResult)
            sendResponse(response)

            self.inFlightTasks.removeValue(forKey: callId)
            self.ackTimers.removeValue(forKey: callId)?.cancel()
        }

        inFlightTasks[callId] = task
    }

    func cancelToolCalls(ids: [String]) {
        for id in ids {
            if let task = inFlightTasks[id] {
                PrivacyLog.toolCallCancelled(invocation: id)
                task.cancel()
                inFlightTasks.removeValue(forKey: id)
            }
            ackTimers.removeValue(forKey: id)?.cancel()
            ackedCallIds.remove(id)
        }
        bridge.lastToolCallStatus = .cancelled(ids.first ?? "unknown")
    }

    func cancelAll() {
        for (id, task) in inFlightTasks {
            PrivacyLog.toolCallCancelled(invocation: id)
            task.cancel()
        }
        inFlightTasks.removeAll()
        for (_, timer) in ackTimers { timer.cancel() }
        ackTimers.removeAll()
        ackedCallIds.removeAll()
    }

    // MARK: - Private

    private func buildToolResponse(
        callId: String,
        name: String,
        result: ToolResult
    ) -> [String: Any] {
        // Frame untrusted external content (web, OCR, captions, gateway, MCP, …) as data so
        // injected instructions inside it are visibly bounded, not treated as commands.
        let responseValue: [String: Any]
        switch result {
        case .success(let result):
            let isKnownNative = nativeToolRouter?.registry.isKnownNativeTool(named: name) == true
            // Only this app's own tools take a picture through the privacy chokepoint. A photo
            // marker in anything else's result stays text, framed as untrusted below: it is never
            // put in front of the model as the wearer's camera.
            let text = isKnownNative
                ? Self.liveResult(result, toolName: name, show: showResultPhoto)
                : result
            let framed = PromptInjectionPolicy.isUntrustedOutput(toolName: name, isKnownNativeTool: isKnownNative)
                ? PromptInjectionPolicy.wrap(toolName: name, content: text)
                : text
            responseValue = ["result": framed]
        case .failure(let error):
            responseValue = ["error": error]
        }
        let phase: ResponsePhase = ackedCallIds.remove(callId) != nil ? .finalAfterAck : .direct
        return Self.toolResponse(callId: callId, name: name, payload: responseValue, phase: phase)
    }

    // MARK: - A tool's photo (pure, testable)

    /// A tool's result as a live model should get it.
    ///
    /// `capture_photo`, `photo_log` and `identify_money` hand their photo back inside the result
    /// text, as a marker holding its base64. The Direct-mode clients take the marker out and attach
    /// the picture (`ToolResultImage`); a live session sent the result as it came, so the model got
    /// some 130,000 characters of base64 to read and no picture to look at. Here the picture goes
    /// into the model's view first and the result that follows carries only the tool's words, which
    /// is the order `look_closely` keeps. When the session cannot take a picture the result says
    /// one was left out. The base64 is never sent as text.
    static func liveResult(_ text: String, toolName: String, show: ((Data) -> Bool)?) -> String {
        let split = ToolResultImage.extract(from: text)
        guard let photo = split.image else { return text }
        guard let show, show(photo) else { return ToolResultImage.textWithImageOmitted(split.text) }
        return split.text.isEmpty ? ToolResultImage.attachmentCaption(toolName: toolName) : split.text
    }

    // MARK: - Response shape (pure, testable)

    /// Which leg of the (possibly two-phase) exchange a response is.
    enum ResponsePhase {
        /// The only response for a call that finished fast — plain shape, model handles
        /// delivery normally. Also used whenever the non-blocking flag is off.
        case direct
        /// Early ack for a still-running NON_BLOCKING call: `willContinue` keeps the call
        /// open, SILENT scheduling stops the model narrating the ack.
        case ack
        /// The real result after an ack: WHEN_IDLE scheduling so the announcement waits
        /// for the user's turn to finish instead of interrupting.
        case finalAfterAck
    }

    /// Build the wire shape for one function response. Static + value-in/value-out so
    /// tests can pin the exact payload per phase.
    nonisolated static func toolResponse(
        callId: String,
        name: String,
        payload: [String: Any],
        phase: ResponsePhase
    ) -> [String: Any] {
        var functionResponse: [String: Any] = [
            "id": callId,
            "name": name,
            "response": payload
        ]
        switch phase {
        case .direct:
            break
        case .ack:
            functionResponse["willContinue"] = true
            functionResponse["scheduling"] = "SILENT"
        case .finalAfterAck:
            functionResponse["scheduling"] = "WHEN_IDLE"
        }
        return [
            "toolResponse": [
                "functionResponses": [functionResponse]
            ]
        ]
    }
}

// MARK: - Logging adapter

extension ToolExecutionOutcome {
    /// The outcome's class with its reason/value text left behind — the text is the tool's own
    /// output, which never reaches a log.
    var privacyOutcome: PrivacyLog.ToolOutcome {
        switch self {
        case .completed: return .completed
        case .rejected: return .rejected
        case .failedBeforeExecution: return .failedBeforeExecution
        case .outcomeUnknown: return .outcomeUnknown
        }
    }
}
