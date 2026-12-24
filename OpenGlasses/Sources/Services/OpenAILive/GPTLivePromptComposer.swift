import Foundation

/// The two prompts of a GPT-Live session: a short one for the model that talks, and the app's tool
/// rules for the backend model that does the work.
enum GPTLivePromptComposer {
    static let maxInstructionTokens = 16_384
    static let maxCapabilityCharacters = 120

    struct Capability: Equatable, Sendable {
        let name: String
        let detail: String

        var line: String {
            let text = "- \(name): \(BlindAssistanceContract.flatten(detail))"
            guard text.count > maxCapabilityCharacters else { return text }
            return text.prefix(maxCapabilityCharacters - 1).trimmingCharacters(in: .whitespaces) + "…"
        }
    }

    struct Result: Equatable, Sendable {
        let text: String
        /// Still over OpenAI's limit with every capability line gone.
        let isOverBudget: Bool
        let droppedCapabilities: Int
    }

    static let backchannelPolicy = "Backchannel policy: Use few backchannels. Never talk over the wearer."
    static let interruptionPolicy = "Interruption policy: Stop speaking the moment the wearer speaks, even "
        + "mid-sentence. Answer their latest request, not the one they replaced. If they say stop or wait, stop "
        + "without acknowledging."
    static let delegationRule = "Delegate to the backend when the request needs one of these tools, a lookup, or "
        + "careful reasoning. Do not delegate what you can answer from the conversation or from what you see. "
        + "Delegate before giving an answer that depends on backend work, and do not guess the result while waiting."
    static let cameraOffLine = "The camera is off for this conversation. You cannot see."
    static let cameraOffNowLine = "The camera is off right now. You cannot see until you are told it is on."
    static let liveVideoLine = "You receive the glasses camera as live video, not one picture a second. What is on "
        + "screen now is the current view."
    static let voiceContext = "Voice context: The request comes from a live conversation, and its transcript can "
        + "contain mistakes. If a name or a number looks wrong, check it before acting on it. Your result will be "
        + "spoken: return short facts, with no markdown, lists or links."

    /// What the session's first instructions say about the view.
    enum Camera: Equatable, Sendable {
        case on
        /// Off, and may be turned on later in the conversation.
        case off
        /// A model that takes no video.
        case none

        var line: String {
            switch self {
            case .on: return liveVideoLine
            case .off: return cameraOffNowLine
            case .none: return cameraOffLine
            }
        }
    }

    struct Start: Equatable, Sendable {
        let text: String
        /// What didn't fit, to be sent once the session has started.
        let overflow: [String]
        let droppedCapabilities: Int
    }

    /// The Live model's instructions. Over the budget, capability lines are dropped from the end.
    static func conversation(basePrompt: String, modePrefix: String, modeID: String,
                             capabilities: [Capability], hasVideo: Bool,
                             maxTokens: Int = maxInstructionTokens) -> Result {
        let composed = BlindAssistanceContract.composeLiveInstruction(modePrefix: modePrefix, basePrompt: basePrompt,
                                                                      modeID: modeID)
        let base = needsContract(modeID: modeID, instruction: composed) ? underContract(composed) : composed
        var kept = capabilities
        while true {
            let policies = policySections(modeID: modeID, capabilities: kept, cameraLine: hasVideo ? "" : cameraOffLine)
            let text = base.isEmpty ? policies : base + "\n\n" + policies
            let isOver = GPTLiveTokens.estimate(text) > maxTokens
            guard isOver, !kept.isEmpty else {
                return Result(text: text, isOverBudget: isOver,
                              droppedCapabilities: capabilities.count - kept.count)
            }
            kept.removeLast()
        }
    }

    /// The live session manager adds the contract for Blind Assistant only.
    private static func needsContract(modeID: String, instruction: String) -> Bool {
        LiveWatchPolicy.carriesBlindAssistance(modeID) && !instruction.contains(BlindAssistanceContract.heading)
    }

    /// `instruction` laid out as Blind Assistant's is: the contract first, the precedence note last.
    private static func underContract(_ instruction: String) -> String {
        BlindAssistanceContract.composeLiveInstruction(modePrefix: BlindAssistanceContract.presetPrefix,
                                                       basePrompt: instruction,
                                                       modeID: BlindAssistanceContract.presetID)
    }

    /// The instructions a session starts with, from the instruction the live session manager has
    /// already composed. The policies here, a watch preset's blind-assistance contract and the
    /// injection policy that closes the instruction are always in; the instruction gives way to them, and what it loses is sent afterwards.
    static func start(instruction: String, modeID: String, capabilities: [Capability], camera: Camera,
                      closingPolicy: String = PromptInjectionPolicy.systemPromptPolicy,
                      maxTokens: Int = maxInstructionTokens) -> Start {
        var kept = capabilities
        var policies = policySections(modeID: modeID, capabilities: kept, cameraLine: camera.line)
        while !kept.isEmpty, GPTLiveTokens.estimate(policies) > maxTokens / 2 {
            kept.removeLast()
            policies = policySections(modeID: modeID, capabilities: kept, cameraLine: camera.line)
        }
        let (body, hadPolicy) = GPTLiveInstructionBudget.removing(suffix: closingPolicy, from: instruction)
        let closing = hadPolicy ? closingPolicy.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let tail = [policies, closing].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let addsContract = needsContract(modeID: modeID, instruction: body)
        let contractTokens = addsContract ? GPTLiveTokens.estimate(underContract("")) : 0
        let room = maxTokens - GPTLiveTokens.estimate("\n\n" + tail) - contractTokens
        let fit = GPTLiveInstructionBudget.fit(body, maxTokens: room)
        let keptBody = addsContract ? underContract(fit.kept) : fit.kept
        return Start(text: [keptBody, tail].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                     overflow: fit.overflow, droppedCapabilities: capabilities.count - kept.count)
    }

    /// The name and first sentence of each declared tool.
    static func capabilities(from declarations: [[String: Any]]) -> [Capability] {
        declarations.compactMap { declaration in
            guard let name = declaration["name"] as? String, !name.isEmpty else { return nil }
            let detail = declaration["description"] as? String ?? ""
            return Capability(name: name, detail: firstSentence(detail))
        }
    }

    private static func firstSentence(_ text: String) -> String {
        let flat = BlindAssistanceContract.flatten(text)
        guard let end = flat.range(of: ". ") else { return flat }
        return String(flat[..<end.lowerBound]) + "."
    }

    private static func policySections(modeID: String, capabilities: [Capability], cameraLine: String) -> String {
        var sections = [backchannelPolicy, interruptionPolicy]
        if !capabilities.isEmpty { sections.append(delegationPolicy(capabilities)) }
        sections.append(LiveWatchPolicy.watchBlock(modeID))
        sections.append(cameraLine)
        return sections.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func backend(toolRules: String) -> String {
        [toolRules.trimmingCharacters(in: .whitespacesAndNewlines), voiceContext]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func delegationPolicy(_ capabilities: [Capability]) -> String {
        let lines = capabilities.map(\.line).joined(separator: "\n")
        return "Delegation policy:\nBackend tools:\n\(lines)\n\(delegationRule)"
    }
}
