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
    static let voiceContext = "Voice context: The request comes from a live conversation, and its transcript can "
        + "contain mistakes. If a name or a number looks wrong, check it before acting on it. Your result will be "
        + "spoken: return short facts, with no markdown, lists or links."

    /// The Live model's instructions. Over the budget, capability lines are dropped from the end.
    static func conversation(basePrompt: String, modePrefix: String, modeID: String,
                             capabilities: [Capability], hasVideo: Bool,
                             maxTokens: Int = maxInstructionTokens) -> Result {
        let base = BlindAssistanceContract.composeLiveInstruction(modePrefix: modePrefix, basePrompt: basePrompt,
                                                                  modeID: modeID)
        var kept = capabilities
        while true {
            var sections = [base, backchannelPolicy, interruptionPolicy]
            if !kept.isEmpty { sections.append(delegationPolicy(kept)) }
            sections.append(LiveWatchPolicy.watchBlock(modeID))
            if !hasVideo { sections.append(cameraOffLine) }
            let text = sections.filter { !$0.isEmpty }.joined(separator: "\n\n")
            let isOver = GPTLiveTokens.estimate(text) > maxTokens
            guard isOver, !kept.isEmpty else {
                return Result(text: text, isOverBudget: isOver,
                              droppedCapabilities: capabilities.count - kept.count)
            }
            kept.removeLast()
        }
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
