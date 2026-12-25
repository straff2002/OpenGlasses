import Foundation

/// What a replacement session starts with, and when to stop trying. GPT-Live has no resumption: a
/// new session is seeded with the recent turns as text.
enum GPTLiveRecovery {
    /// The same ladder as the OpenAI realtime path (`RealtimeJSONSessionService`).
    static let policy = RealtimeReconnect.Policy(maxAttempts: 10, maxBackoffSeconds: 30)
    static let maxMessages = 40
    static let maxTokens = 6000

    /// Told to the model, so never localized.
    static let note = "This conversation was reconnected. The turns below happened before the break. "
        + "You have no picture from before it: if the view matters, look again."

    /// Empty when there is nothing to carry over. A turn is taken whole or not at all, and the
    /// first one that doesn't fit ends the list, so the history has no hole in it.
    static func seed(_ turns: [GPTLiveTurn]) -> [GPTLiveHistoryMessage] {
        var kept: [GPTLiveHistoryMessage] = []
        var tokens = GPTLiveTokens.estimate(note)
        for turn in turns.reversed() {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let cost = GPTLiveTokens.estimate(text)
            guard kept.count < maxMessages - 1, tokens + cost <= maxTokens else { break }
            tokens += cost
            kept.append(GPTLiveHistoryMessage(role: role(of: turn), text: text))
        }
        guard !kept.isEmpty else { return [] }
        return [GPTLiveHistoryMessage(role: .developer, text: note)] + kept.reversed()
    }

    /// `attempt` counts from 1. A replacement that failed for a passing reason counts as another try.
    static func shouldRetry(attempt: Int, reason: GPTLiveSessionMachine.EndReason) -> Bool {
        guard policy.delay(forAttempt: attempt) != nil else { return false }
        switch reason {
        case .lost, .expired, .timedOut: return true
        case .startFailed(.unreachable), .startFailed(.serviceTrouble), .startFailed(.rateLimited): return true
        case .startFailed, .offerFailed, .content, .ended: return false
        }
    }

    private static func role(of turn: GPTLiveTurn) -> GPTLiveHistoryMessage.Role {
        switch turn {
        case .wearer: return .user
        case .model: return .assistant
        }
    }
}
