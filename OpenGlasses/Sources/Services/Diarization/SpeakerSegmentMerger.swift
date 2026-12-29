import Foundation

/// Coalesces diarized output into readable, per-speaker turns. Pure — no I/O.
///
/// Two entry points, one for each Deepgram path:
/// - `mergeFinals` collapses a stream of **final** segments (live captions) so that consecutive
///   segments from the same speaker read as one turn.
/// - `groupWords` turns a flat list of batch words into turns, splitting whenever the speaker
///   changes.
enum SpeakerSegmentMerger {

    /// Collapse consecutive same-speaker **final** segments into turns. Non-final (interim)
    /// segments are ignored — they're superseded by their finals. A `nil`-speaker segment only
    /// merges with an adjacent `nil`-speaker one.
    static func mergeFinals(_ segments: [DiarizedSegment]) -> [SpeakerTurn] {
        var turns: [SpeakerTurn] = []
        for segment in segments where segment.isFinal {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            if let last = turns.last, last.speaker == segment.speaker {
                turns[turns.count - 1] = SpeakerTurn(
                    speaker: last.speaker,
                    text: last.text + " " + text,
                    start: last.start,
                    end: segment.end ?? last.end
                )
            } else {
                turns.append(SpeakerTurn(
                    speaker: segment.speaker,
                    text: text,
                    start: segment.start,
                    end: segment.end
                ))
            }
        }
        return turns
    }

    /// Group ordered batch words into turns, starting a new turn each time the speaker changes.
    ///
    /// - Parameter maxSeconds: also start a new turn once this one is that long, or at the end of a
    ///   sentence once it is a third of it. One person talking for an hour is otherwise one turn,
    ///   with one time for all of it.
    static func groupWords(_ words: [DiarizedWord], maxSeconds: Double? = nil) -> [SpeakerTurn] {
        guard let first = words.first else { return [] }

        var turns: [SpeakerTurn] = []
        var speaker = first.speaker
        var pending = [first]

        func flush() {
            turns.append(SpeakerTurn(
                speaker: speaker,
                text: pending.map(\.word).joined(separator: " "),
                start: pending.first?.start,
                end: pending.last?.end
            ))
        }

        for word in words.dropFirst() {
            if word.speaker == speaker, !isLongEnough(pending, maxSeconds: maxSeconds) {
                pending.append(word)
            } else {
                flush()
                speaker = word.speaker
                pending = [word]
            }
        }
        flush()
        return turns
    }

    private static func isLongEnough(_ words: [DiarizedWord], maxSeconds: Double?) -> Bool {
        guard let maxSeconds, let first = words.first, let last = words.last else { return false }
        let length = last.end - first.start
        if length >= maxSeconds { return true }
        return length >= maxSeconds / 3 && last.word.last.map { ".?!。？！".contains($0) } == true
    }
}
