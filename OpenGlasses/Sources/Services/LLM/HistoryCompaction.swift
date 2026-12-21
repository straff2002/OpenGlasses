import Foundation

/// The legacy history compactor, by size as well as by count (build 846 report).
///
/// It runs on the non-ChatGPT routes when the history's estimate passes the service's
/// `maxEstimatedTokens`: the older messages are replaced by one message of preserved signals
/// (memory commands, short things the wearer said), and the newest part is kept as it was.
///
/// It used to keep the newest third of the messages whatever they weighed: 101 messages became 34
/// and about 207k estimated tokens became 204k, because the newest 34 held about 815,000
/// characters. Now the kept part is also held to `targetTokens` (half the trigger): whole older
/// exchanges leave it, oldest first, until it fits, cut at the seams `RequestContextBudget` uses
/// (a plain-text user turn), so no tool result is left without its call. The newest exchange is
/// always kept. Both figures in the log come from one estimator (`HistoryHygiene.estimatedTokens`);
/// the after figure used to count string content only, at a 50-token floor, so the two could not
/// be compared.
///
/// Pure: the service applies the result and logs it.
enum HistoryCompaction {

    struct Result {
        let history: [[String: Any]]
        /// Messages that left the history (into the summary, or dropped).
        let compressedMessages: Int
        /// Signals preserved in the summary message; 0 when no summary message was added.
        let signals: Int
        let tokensBefore: Int
        let tokensAfter: Int
        /// The count rule alone would have kept more: size took the rest.
        let trimmedForSize: Bool
        var insertedSummary: Int { signals > 0 ? 1 : 0 }
    }

    /// The compacted history, or nil when `history` is within `maxEstimatedTokens` or too short
    /// to compact.
    static func compact(_ history: [[String: Any]], maxEstimatedTokens: Int) -> Result? {
        let before = HistoryHygiene.estimatedTokens(history)
        guard before > maxEstimatedTokens, history.count > 6 else { return nil }

        let countRule = max(6, history.count / 3)
        let keep = keepCount(history, countRule: countRule, targetTokens: maxEstimatedTokens / 2)
        let messagesToCompress = Array(history.prefix(history.count - keep))
        let messagesToKeep = Array(history.suffix(keep))

        let signals = Self.signals(from: messagesToCompress)
        let compacted: [[String: Any]]
        if !signals.isEmpty {
            let summary = "[Earlier conversation context — \(messagesToCompress.count) messages compressed]\n"
                + signals.prefix(20).joined(separator: "\n")
            compacted = [["role": "user", "content": summary]] + messagesToKeep
        } else {
            compacted = messagesToKeep
        }
        return Result(history: compacted, compressedMessages: messagesToCompress.count,
                      signals: signals.count, tokensBefore: before,
                      tokensAfter: HistoryHygiene.estimatedTokens(compacted),
                      trimmedForSize: keep < countRule)
    }

    /// How many of the newest messages to keep: `countRule` of them, starting on an exchange's
    /// first message, then fewer while they weigh more than `targetTokens`. Never less than the
    /// newest exchange.
    static func keepCount(_ history: [[String: Any]], countRule: Int, targetTokens: Int) -> Int {
        var keep = min(max(1, countRule), history.count)
        while true {
            let kept = Array(history.suffix(keep))
            // Messages before the newest exchange: what may still leave.
            guard let lastSeam = kept.lastIndex(where: isExchangeStart), lastSeam > 0 else { break }
            let startsOnSeam = isExchangeStart(kept[0])
            if startsOnSeam, HistoryHygiene.estimatedTokens(kept) <= targetTokens { break }
            // Off a seam, the leading messages belong to an exchange whose question already left:
            // they go first. On one, the oldest whole exchange goes.
            let next = RequestContextBudget.nextExchangeBoundary(in: kept, remainingOld: lastSeam)
            guard next > 0 else { break }
            keep -= next
        }
        return keep
    }

    /// A real user turn: a user message whose content is plain text. The same seam
    /// `RequestContextBudget.nextExchangeBoundary` cuts at.
    static func isExchangeStart(_ message: [String: Any]) -> Bool {
        message["role"] as? String == "user" && message["content"] is String
    }

    /// What survives of the messages that leave: memory commands, short things the wearer said,
    /// and which tools an assistant mentioned calling.
    static func signals(from messages: [[String: Any]]) -> [String] {
        var signals: [String] = []
        for msg in messages {
            let role = msg["role"] as? String ?? ""
            let content: String
            if let text = msg["content"] as? String {
                content = text
            } else if let parts = msg["content"] as? [[String: Any]] {
                content = parts.compactMap { $0["text"] as? String }.joined(separator: " ")
            } else {
                continue
            }

            // Memory commands are decisions the agent made.
            if content.contains("[REMEMBER") || content.contains("[FORGET") {
                let memoryLines = content.components(separatedBy: "\n")
                    .filter { $0.contains("[REMEMBER") || $0.contains("[FORGET") }
                signals.append(contentsOf: memoryLines)
            }

            // Short user messages are often facts and decisions.
            if role == "user" && content.count < 200 {
                signals.append("User said: \(content)")
            }

            // Which tools were called, not what they returned.
            if role == "assistant" && content.contains("tool_use") {
                let toolMentions = content.components(separatedBy: "\n")
                    .filter { $0.contains("tool_use") || $0.contains("tool_call") }
                    .prefix(3)
                signals.append(contentsOf: toolMentions)
            }
        }
        return signals
    }
}
