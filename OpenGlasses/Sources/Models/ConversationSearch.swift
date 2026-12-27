import Foundation

/// The Chat tab's search: conversations whose title, note or messages hold every word typed.
///
/// All on the phone, over the threads already in memory. No index and no log: the words someone
/// searches their conversations for are as private as the conversations.
enum ConversationSearch {

    struct Hit: Equatable, Sendable {
        let threadID: String
        /// The message to open at; nil when only the title or the note matched.
        let messageID: String?
        /// The part of that message around the match.
        let excerpt: String?
    }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    static func words(in query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Matches in the order given. Off the main actor, because a long history is a lot of text to
    /// read on every key; stops early, with what it has, when the search is cancelled.
    nonisolated static func hits(for query: String, in threads: [ConversationThread]) async -> [Hit] {
        let words = words(in: query)
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        for thread in threads {
            if Task.isCancelled { break }
            if let hit = hit(for: words, in: thread) { hits.append(hit) }
        }
        return hits
    }

    nonisolated static func hit(for words: [String], in thread: ConversationThread) -> Hit? {
        let heading = [thread.title, thread.digest?.searchableText ?? thread.summary ?? ""].joined(separator: "\n")
        var missing = Set(words.filter { !contains($0, in: heading) })

        // The message holding the most of the words, the newest of equals.
        var best: (message: ConversationMessage, count: Int)?
        for message in thread.messages
            where message.role == "user" || message.role == "assistant" || message.isFromAgent {
            let found = words.filter { contains($0, in: message.content) }
            guard !found.isEmpty else { continue }
            missing.subtract(found)
            if found.count >= best?.count ?? 0 { best = (message, found.count) }
        }
        guard missing.isEmpty else { return nil }
        return Hit(threadID: thread.id, messageID: best?.message.id,
                   excerpt: best.map { excerpt(of: $0.message.content, around: words) })
    }

    /// One line of `text` from a little before the first match, cut at spaces where there are any.
    nonisolated static func excerpt(of text: String, around words: [String],
                                    before: Int = 40, length: Int = 160) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let match = words.compactMap { line.range(of: $0, options: options)?.lowerBound }.min() ?? line.startIndex
        var start = line.index(match, offsetBy: -before, limitedBy: line.startIndex) ?? line.startIndex
        if start > line.startIndex, let space = line[start..<match].firstIndex(of: " ") {
            start = line.index(after: space)
        }
        let end = line.index(start, offsetBy: length, limitedBy: line.endIndex) ?? line.endIndex
        return (start > line.startIndex ? "…" : "") + line[start..<end] + (end < line.endIndex ? "…" : "")
    }

    /// `text` with every match in bold.
    nonisolated static func emphasized(_ text: String, words: [String]) -> AttributedString {
        var result = AttributedString(text)
        for word in words {
            var from = text.startIndex
            while from < text.endIndex, let match = text.range(of: word, options: options, range: from..<text.endIndex),
                  !match.isEmpty {
                if let range = Range(match, in: result) {
                    result[range].inlinePresentationIntent = .stronglyEmphasized
                }
                from = match.upperBound
            }
        }
        return result
    }

    private nonisolated static func contains(_ word: String, in text: String) -> Bool {
        text.range(of: word, options: options) != nil
    }
}
