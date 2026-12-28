import Foundation

/// The search box in Recordings: recordings whose title or transcript holds every word typed,
/// ignoring case and accents. On the phone, over the list already in memory, and never logged.
enum RecordingSearch {

    struct Hit: Equatable, Sendable {
        let sessionID: UUID
        /// The line to open at; nil when the match is in the title or in a transcript without times.
        let line: RecordedLine?
        /// The words around the match; nil when only the title matched.
        let excerpt: String?
    }

    /// Matches in the order given. Off the main actor, and stopping early when the search is
    /// cancelled: an hour of talk is a lot of text to read on every key.
    static func hits(for query: String, in sessions: [RecordedSession]) async -> [Hit] {
        let words = ConversationSearch.words(in: query)
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        for session in sessions {
            if Task.isCancelled { break }
            if let hit = hit(for: words, in: session) { hits.append(hit) }
        }
        return hits
    }

    static func hit(for words: [String], in session: RecordedSession) -> Hit? {
        // The transcript's words are its lines' words, so either place will do for the ones a single
        // line doesn't hold.
        let everything = session.title + "\n" + session.transcript
        guard words.allSatisfy({ ConversationSearch.contains($0, in: everything) }) else { return nil }

        // The line holding the most of the words, the first of equals: a recording is heard forwards.
        var best: (line: RecordedLine, count: Int)?
        for line in session.lines ?? [] {
            let count = words.filter { ConversationSearch.contains($0, in: line.text) }.count
            if count > best?.count ?? 0 { best = (line, count) }
        }
        if let best {
            return Hit(sessionID: session.id, line: best.line,
                       excerpt: ConversationSearch.excerpt(of: best.line.text, around: words))
        }
        let inTranscript = words.contains { ConversationSearch.contains($0, in: session.transcript) }
        return Hit(sessionID: session.id, line: nil,
                   excerpt: inTranscript ? ConversationSearch.excerpt(of: session.transcript, around: words) : nil)
    }
}
