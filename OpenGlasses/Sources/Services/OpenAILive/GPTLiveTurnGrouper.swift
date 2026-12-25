import Foundation

enum GPTLiveTurn: Equatable, Sendable {
    case wearer(text: String, startMs: Int, endMs: Int)
    case model(text: String, startMs: Int, endMs: Int)

    var text: String {
        switch self {
        case .wearer(let text, _, _), .model(let text, _, _): return text
        }
    }

    var startMs: Int {
        switch self {
        case .wearer(_, let start, _), .model(_, let start, _): return start
        }
    }
}

/// Turns out of transcript fragments. The wire has no end-of-turn event, so a speaker's turn ends
/// when that speaker leaves a gap. Both can be mid-turn at once: the conversation is full duplex.
struct GPTLiveTurnGrouper {
    enum Speaker: CaseIterable, Sendable { case wearer, model }

    private struct Open {
        var text: String
        let startMs: Int
        var endMs: Int
    }

    let gapMs: Int
    private var open: [Speaker: Open] = [:]

    init(gapMs: Int = 1500) { self.gapMs = gapMs }

    var hasOpenTurn: Bool { !open.isEmpty }

    /// Adds a fragment, exactly as received, and returns the turn it ended, if any.
    mutating func add(_ speaker: Speaker, text: String, startMs: Int, endMs: Int) -> [GPTLiveTurn] {
        guard !text.isEmpty else { return [] }
        var ended: [GPTLiveTurn] = []
        if var turn = open[speaker] {
            if startMs - turn.endMs <= gapMs {
                turn.text += text
                turn.endMs = max(turn.endMs, endMs)
                open[speaker] = turn
                return []
            }
            ended = [Self.turn(speaker, turn)]
        }
        open[speaker] = Open(text: text, startMs: startMs, endMs: max(startMs, endMs))
        return ended
    }

    /// Ends every turn whose speaker has been quiet for longer than the gap at `nowMs`.
    mutating func flush(nowMs: Int) -> [GPTLiveTurn] {
        let gap = gapMs
        return close { nowMs - $0.endMs > gap }
    }

    mutating func finish() -> [GPTLiveTurn] {
        close { _ in true }
    }

    private mutating func close(where isOver: (Open) -> Bool) -> [GPTLiveTurn] {
        var ended: [GPTLiveTurn] = []
        for speaker in Speaker.allCases {
            guard let turn = open[speaker], isOver(turn) else { continue }
            open[speaker] = nil
            ended.append(Self.turn(speaker, turn))
        }
        return ended.sorted { $0.startMs < $1.startMs }
    }

    private static func turn(_ speaker: Speaker, _ open: Open) -> GPTLiveTurn {
        switch speaker {
        case .wearer: return .wearer(text: open.text, startMs: open.startMs, endMs: open.endMs)
        case .model: return .model(text: open.text, startMs: open.startMs, endMs: open.endMs)
        }
    }
}
