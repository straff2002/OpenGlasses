import Foundation

/// Starts a live conversation from an ordinary one, however the wearer put it (Plan OU P1). The fixed
/// phrases (`LiveStartVoiceCommand`) never reach the model; this is for "can you watch what I'm doing".
struct LiveConversationTool: NativeTool {
    static let toolName = "live_conversation"

    let name = "live_conversation"
    let description = "Start a live conversation: continuous, hands-free talk that can also see through the glasses camera. Use when the wearer asks to start one, to talk without the wake phrase, or for you to keep watching or keep them company while they do something. Not for a single question or one photo. Leave out mode unless they ask for a particular one."

    /// Asks for the start, and returns what the model is told.
    var start: (@MainActor (String?) -> String)?

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "mode": [
                    "type": "string",
                    "enum": LiveModeStart.allModes.map(\.id),
                    "description": "The live mode. " + LiveModeStart.allModes.map { "\($0.id): \($0.name)" }
                        .joined(separator: "; ") + ". Default: the one the wearer has chosen.",
                ],
            ],
            "required": [] as [String],
        ]
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't start a live conversation")
        guard let start else { return "Live conversations aren't available." }
        // A scheduled run has no wearer in it, and this opens the microphone.
        guard !TurnRecorder.isOffTurnWork else {
            return "Not started. Only the wearer can ask for a live conversation, and this work runs on its own."
        }
        let mode = (args["mode"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased()
        let answer = start(mode?.isEmpty == false ? mode : nil)
        // It starts after the reply, so all that is known here is that it was asked for.
        if answer.hasPrefix("Asked for") { ActivityToolReporting.title("Asked for a live conversation") }
        return answer
    }

    /// Declarations for a live session, which is already one.
    static func removed(from declarations: [[String: Any]]) -> [[String: Any]] {
        declarations.filter { $0["name"] as? String != toolName }
    }
}
