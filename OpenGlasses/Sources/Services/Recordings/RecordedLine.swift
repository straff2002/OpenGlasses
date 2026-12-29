import Foundation

/// One line of a recording's transcript, in seconds from the start of the recording.
struct RecordedLine: Codable, Equatable, Sendable {
    var start: TimeInterval
    var end: TimeInterval
    var text: String
    /// Which voice it was, counted from 1, when more than one was told apart. Never a person.
    var speaker: Int? = nil

    /// The line with its speaker's number, where there is one.
    var labelledText: String {
        guard let speaker else { return text }
        return String(localized: "Speaker \(speaker): \(text)",
                      comment: "A line of a recording's transcript: which voice it was, counted from 1, then what was said.")
    }

    /// Longer than this, a line's start says little about where its words are, so its whole span is
    /// shown. A line from the on-device model is a whole piece of the recording, 30 seconds of it.
    static let spanShownBeyond: TimeInterval = 25

    var isCoarse: Bool { end - start > Self.spanShownBeyond }

    /// Turns from the diarizer as lines. A lone speaker isn't numbered.
    static func lines(from turns: [SpeakerTurn]) -> [RecordedLine] {
        let severalSpeakers = Set(turns.compactMap(\.speaker)).count > 1
        var lines: [RecordedLine] = []
        for turn in turns {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = turn.start ?? lines.last?.end ?? 0
            lines.append(RecordedLine(start: start, end: max(start, turn.end ?? start), text: text,
                                      speaker: severalSpeakers ? turn.speaker.map { $0 + 1 } : nil))
        }
        return lines
    }

    /// The line being said at `time`: the last one that has begun, or the first. Nil with no lines.
    static func index(at time: TimeInterval, in lines: [RecordedLine]) -> Int? {
        guard !lines.isEmpty else { return nil }
        // Playback lands a hair before the time it was sent to.
        return lines.lastIndex { $0.start <= time + 0.05 } ?? 0
    }
}

/// Where a recording came from. Text rather than a fixed list, so a list written by a later version
/// of the app, naming a source this one doesn't know, still opens.
struct RecordingSource: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String

    /// Recorded by the app, on the phone's or the glasses' microphone.
    static let microphone = RecordingSource(rawValue: "microphone")
    /// An audio file brought in.
    static let imported = RecordingSource(rawValue: "imported")
    /// Recorded on the watch, with its own microphone.
    static let watch = RecordingSource(rawValue: "watch")
}

enum RecordingTimeFormatter {
    static func string(from interval: TimeInterval) -> String {
        let totalSeconds = max(0, Int(interval.rounded()))
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func playbackTime(elapsed: TimeInterval, duration: TimeInterval) -> String {
        "\(string(from: elapsed)) / \(string(from: duration))"
    }

    /// When a line was said: its start, or its whole span when it is a long one.
    static func string(for line: RecordedLine) -> String {
        guard line.isCoarse else { return string(from: line.start) }
        return "\(string(from: line.start))–\(string(from: line.end))"
    }

    /// The same, as words to be read aloud.
    static func spoken(for line: RecordedLine) -> String {
        guard line.isCoarse else { return spoken(from: line.start) }
        return String(localized: "\(spoken(from: line.start)) to \(spoken(from: line.end))",
                      comment: "The part of a recording a line covers, read aloud, such as 30 seconds to 1 minute.")
    }

    static func spoken(from interval: TimeInterval) -> String {
        Duration.seconds(max(0, Int(interval.rounded())))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
