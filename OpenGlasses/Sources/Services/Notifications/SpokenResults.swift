import Foundation

/// What Avenkin said without being asked (a scheduled task's result, a goal check-in, a gateway's
/// answer), kept for a few minutes so that what the wearer says next means something to the model.
///
/// It waits here instead of going straight into the model's history. The reply usually comes after
/// hours of quiet, and a turn after the idle gap starts a new conversation with an empty history
/// (`JobThreadPolicy`), which would take the result with it. So the turn adds it, once its
/// conversation is settled (`AppState.addSpokenResultsToConversation()`).
///
/// Pure, and in memory only.
struct SpokenResults {
    /// How long after it was said a turn may still be about it.
    static let lifetime: TimeInterval = 5 * 60
    /// The most said one after another when the glasses reconnect (`AgentNotificationQueue`).
    static let limit = 3

    /// The sources whose words Avenkin or its own model wrote. Anything else came from outside.
    static let ownSources: Set<String> = [
        agentTask, summary, AgentScheduler.warningSource, AgentScheduler.goalCheckInSource,
    ]
    static let agentTask = "Agent Task"
    static let summary = "summary"

    struct Result: Equatable {
        let message: String
        let isFromOutside: Bool
        let at: Date

        /// The result as one exchange of the conversation. The providers want a question before an
        /// answer, and nobody asked one, so the first half says so. Outside words stay in the
        /// untrusted envelope and are never put in the assistant's own mouth.
        var exchange: (user: String, assistant: String) {
            guard isFromOutside else {
                return ("[From the app, not the user: a task finished and you said its result aloud. "
                            + "What the user says next may be about it.]", message)
            }
            return ("[From the app, not the user: this came in for the user and was said aloud. "
                        + "What the user says next may be about it.]\n"
                        + PromptInjectionPolicy.wrap(toolName: "spoken_result", content: message),
                    "I passed that on.")
        }
    }

    private var waiting: [Result] = []

    mutating func said(_ message: String, source: String, at now: Date) {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        waiting.append(Result(message: message, isFromOutside: !Self.ownSources.contains(source), at: now))
        waiting = Array(waiting.suffix(Self.limit))
    }

    /// The results a turn starting now may be about, oldest first. Each is handed over once.
    mutating func take(at now: Date) -> [Result] {
        defer { waiting = [] }
        return waiting.filter { abs(now.timeIntervalSince($0.at)) < Self.lifetime }
    }
}
