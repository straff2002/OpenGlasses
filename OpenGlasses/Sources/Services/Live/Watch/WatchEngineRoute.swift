import Foundation

/// A way to an unasked line that an engine doesn't have by itself (Plan OR P2). Each has its own
/// Experimental switch, which starts on since 2026-12-27 (owner), before either was run against its
/// live service; `shipped` is for the ones that have passed.
enum WatchEngineRoute: String, CaseIterable, Equatable {
    /// OpenAI Realtime: a text-only question kept out of the conversation, then the line said.
    case openAIRealtimeAsk
    /// Gemini Live: the setup's proactive video switch, on the models that have it.
    case geminiProactiveVideo

    /// The routes every phone has. Empty until each has passed its check against the live service.
    static let shipped: Set<WatchEngineRoute> = []

    /// Which routes are on: the shipped ones, and any switched on here.
    struct Switches: Equatable {
        var on: Set<WatchEngineRoute>

        static let none = Switches(on: [], shipped: [])

        init(on: Set<WatchEngineRoute>, shipped: Set<WatchEngineRoute> = WatchEngineRoute.shipped) {
            self.on = on.union(shipped)
        }

        func isOn(_ route: WatchEngineRoute) -> Bool { on.contains(route) }
    }
}

/// The question a watch mode puts to a model without the wearer hearing it asked or answered.
///
/// It is a response the service is asked for outside the conversation, in text only. The reply
/// comes back carrying the tag it was sent with, so it is never taken for the model's turn.
enum WatchSilentAsk {
    /// The metadata key the question is sent under and its reply comes back with.
    static let metadataKey = "watch_ask"

    static func tag(_ serial: Int) -> String { "watch-\(serial)" }

    /// A response's own instructions stand in for the session's, so the session's are sent again
    /// with the question after them: the mode, the rules about people and the wearer's language
    /// all still hold for the answer.
    static func instructions(session: String, question: String) -> String {
        session.isEmpty ? question : session + "\n\n" + question
    }

    /// The tag of a finished response, when it is the reply to a question of ours.
    static func tag(ofResponse response: [String: Any]) -> String? {
        (response["metadata"] as? [String: Any])?[metadataKey] as? String
    }

    /// Every piece of text a finished response carries, in order. Empty for a response that was
    /// cancelled or failed, which reads as nothing to say.
    static func text(ofResponse response: [String: Any]) -> String {
        guard response["status"] as? String ?? "completed" == "completed",
              let output = response["output"] as? [[String: Any]] else { return "" }
        let parts = output.flatMap { $0["content"] as? [[String: Any]] ?? [] }
        return parts.compactMap { $0["text"] as? String }.joined()
    }
}
