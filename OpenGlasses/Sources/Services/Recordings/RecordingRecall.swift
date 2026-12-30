import Foundation

/// A place in a recording that an answer came from.
struct RecordingCitation: Codable, Equatable, Hashable, Identifiable, Sendable {
    let recording: UUID
    /// Nil when the transcript has no times to go by.
    let time: TimeInterval?

    var id: String { "\(recording.uuidString)@\(time ?? -1)" }
}

/// What a change to the recordings means for recall.
enum RecordedSessionChange: Equatable, Sendable {
    case saved(RecordedSession)
    case removed(UUID)
}

/// The rows a recording adds to the recall index: runs of its lines, each dated by when its first
/// line was said. They have an owner of their own in place of a conversation, so nothing takes one
/// for a thread.
enum RecordingRecallRows {
    static let role = "recording"
    /// The most characters in one row: about half a minute of talk, so a citation lands near the
    /// words it is for.
    static let rowLength = 500
    /// Nor does a row run on past this long after its first line began, however little was said.
    static let rowSpan: TimeInterval = 60

    private static let ownerPrefix = "recording:"

    /// What stands where a conversation's id would be.
    static func ownerID(of recording: UUID) -> String { ownerPrefix + recording.uuidString }

    static func rows(for session: RecordedSession, rowLength: Int = RecordingRecallRows.rowLength) -> [IndexedTurn] {
        let owner = ownerID(of: session.id)
        return runs(of: session, rowLength: rowLength).enumerated().map { index, run in
            let place = run.start.map { "@\($0)" } ?? ""
            return IndexedTurn(id: "\(owner)#\(index)\(place)", threadID: owner, role: role, text: run.text,
                               timestamp: session.startedAt.addingTimeInterval(run.start ?? 0))
        }
    }

    /// The place a row came from, or nil for a row of a conversation.
    static func citation(rowID: String, ownerID: String, role: String) -> RecordingCitation? {
        guard role == Self.role, ownerID.hasPrefix(ownerPrefix),
              let recording = UUID(uuidString: String(ownerID.dropFirst(ownerPrefix.count))) else { return nil }
        let time = rowID.lastIndex(of: "@").flatMap { TimeInterval(rowID[rowID.index(after: $0)...]) }
        return RecordingCitation(recording: recording, time: time)
    }

    private struct Run {
        var start: TimeInterval?
        var text: String
    }

    private static func runs(of session: RecordedSession, rowLength: Int) -> [Run] {
        // A transcript without lines was made before times were kept, or while recording.
        let said: [Run]
        if let lines = session.lines, !lines.isEmpty {
            said = lines.map { Run(start: $0.start, text: $0.labelledText) }
        } else {
            said = [Run(start: nil, text: session.transcript)]
        }
        var runs: [Run] = []
        for piece in said {
            for text in pieces(of: piece.text, rowLength: rowLength) {
                if let last = runs.last, last.text.count + 1 + text.count <= rowLength,
                   (piece.start ?? 0) - (last.start ?? 0) <= rowSpan {
                    runs[runs.count - 1].text += "\n" + text
                } else {
                    runs.append(Run(start: piece.start, text: text))
                }
            }
        }
        return runs
    }

    /// The text in pieces no longer than a row, broken between words.
    private static func pieces(of text: String, rowLength: Int) -> [String] {
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var pieces: [String] = []
        while !rest.isEmpty {
            guard rest.count > rowLength else {
                pieces.append(String(rest))
                break
            }
            let limit = rest.index(rest.startIndex, offsetBy: rowLength)
            let end = rest[..<limit].lastIndex(where: \.isWhitespace).flatMap { $0 > rest.startIndex ? $0 : nil } ?? limit
            pieces.append(String(rest[..<end]).trimmingCharacters(in: .whitespacesAndNewlines))
            rest = rest[end...].drop(while: \.isWhitespace)
        }
        return pieces
    }
}

extension RecallHit {
    /// The place in a recording this came from, or nil when it came from a conversation.
    var recording: RecordingCitation? {
        RecordingRecallRows.citation(rowID: id, ownerID: threadID, role: role)
    }
}
