import Foundation

/// GPT-Live's overlapping turns as the one-at-a-time events the live session manager reads.
///
/// The manager takes the wearer's words as one finished text and clears the reply under way when
/// they arrive. So what the model says while the wearer's turn is still open is held until that text
/// has gone out, and a wearer who speaks over the model starts a new turn only once their own has
/// been heard in full.
struct GPTLiveTurnMapper {
    enum Output: Equatable, Sendable {
        case speechStarted
        case input(String)
        case output(String)
        case interrupted
        case turnComplete
    }

    private(set) var isWearerSpeaking = false
    private(set) var isModelSpeaking = false
    /// The wearer began while the model's words were going out.
    private var spokeOver = false
    private var held: [String] = []
    /// The model finished a reply that is still held.
    private var heldTurnEnded = false

    mutating func fragment(_ speaker: GPTLiveTurnGrouper.Speaker, _ text: String) -> [Output] {
        switch speaker {
        case .wearer:
            guard !isWearerSpeaking else { return [] }
            isWearerSpeaking = true
            if isModelSpeaking {
                spokeOver = true
                return []
            }
            return [.speechStarted]
        case .model:
            isModelSpeaking = true
            guard isWearerSpeaking, !spokeOver else { return [.output(text)] }
            held.append(text)
            heldTurnEnded = false
            return []
        }
    }

    mutating func ended(_ turn: GPTLiveTurn) -> [Output] {
        switch turn {
        case .wearer(let text, _, _):
            isWearerSpeaking = false
            if spokeOver {
                spokeOver = false
                // The model is still going: what it says from here answers these words.
                return [.turnComplete, .speechStarted, .input(text)]
            }
            var outputs: [Output] = [.input(text)]
            outputs += held.map { Output.output($0) }
            if heldTurnEnded { outputs.append(.turnComplete) }
            held = []
            heldTurnEnded = false
            return outputs
        case .model:
            isModelSpeaking = false
            if spokeOver {
                spokeOver = false
                return [.interrupted, .turnComplete, .speechStarted]
            }
            guard isWearerSpeaking else { return [.turnComplete] }
            heldTurnEnded = !held.isEmpty
            return []
        }
    }
}
