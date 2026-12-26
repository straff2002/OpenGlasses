import Foundation

/// What a check of one engine's way to an unasked line found (Plan OR P2). No key and no picture.
struct WatchEngineCheckResult: Equatable {
    struct Row: Equatable {
        let label: String
        let value: String
        var text: String { "\(label): \(value)" }
    }

    /// Nil when the check ran to its end. A check that ran can still have failed.
    var problem: String?
    var rows: [Row] = []
    var passed = false

    var allRows: [Row] {
        let outcome = problem ?? (passed ? String(localized: "Passed") : String(localized: "Did not pass"))
        return [Row(label: String(localized: "Result"), value: outcome)] + rows
    }
}

/// What the OpenAI Realtime check saw, and whether that is a pass. Pure, so the rule is tested
/// without a socket.
struct WatchAskCheckReading: Equatable {
    /// The reply to the question whose thing is in the picture. Nil when none came in time.
    var seenReply: String?
    /// The reply to the question whose thing is not in the picture.
    var unseenReply: String?
    /// Bytes of sound that arrived while the two questions were out. Any is a failure.
    var soundBytesWhileAsking = 0
    /// Whether the model's turn was reported ended by a reply. It must not be.
    var turnsEndedWhileAsking = 0
    var lineSpoken = false
    var lineTranscript = ""
    /// Tokens in and out for each response, in order: the two questions, then the spoken line.
    var usage: [Usage] = []

    struct Usage: Equatable {
        var tokensIn: Int
        var tokensOut: Int
    }

    /// A line for what is there, `NOTHING` for what is not, no sound and no ended turn while
    /// asking, and the line then said aloud.
    var passed: Bool {
        guard let seenReply, let unseenReply else { return false }
        guard case .line = WatchCueReply.read(seenReply), WatchCueReply.read(unseenReply) == .nothing else { return false }
        return soundBytesWhileAsking == 0 && turnsEndedWhileAsking == 0 && lineSpoken
    }

    var result: WatchEngineCheckResult {
        typealias Row = WatchEngineCheckResult.Row
        let none = String(localized: "No reply")
        var rows = [
            Row(label: String(localized: "Asked about a thing in view"), value: seenReply.map(Self.shown) ?? none),
            Row(label: String(localized: "Asked about a thing not in view"), value: unseenReply.map(Self.shown) ?? none),
            Row(label: String(localized: "Sound while asking"),
                value: soundBytesWhileAsking == 0 ? String(localized: "None") : String(localized: "\(soundBytesWhileAsking) bytes")),
            Row(label: String(localized: "Turns ended by a reply"), value: "\(turnsEndedWhileAsking)"),
            Row(label: String(localized: "Line said aloud"),
                value: lineSpoken ? String(localized: "Yes") : String(localized: "No")),
        ]
        if !lineTranscript.isEmpty {
            rows.append(Row(label: String(localized: "What was said"), value: Self.shown(lineTranscript)))
        }
        let names = [String(localized: "Tokens, first question"), String(localized: "Tokens, second question"),
                     String(localized: "Tokens, spoken line")]
        for (name, used) in zip(names, usage) {
            rows.append(Row(label: name, value: String(localized: "\(used.tokensIn) in, \(used.tokensOut) out")))
        }
        return WatchEngineCheckResult(rows: rows, passed: passed)
    }

    /// One line, short enough for a row.
    static func shown(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if flat.isEmpty { return String(localized: "Empty") }
        return flat.count > 120 ? String(flat.prefix(120)) + "…" : flat
    }
}

/// The questions the OpenAI Realtime check asks about its own drawn picture.
enum WatchAskCheckScript {
    static let instructions = "This is a check of the app's connection. You are shown one still picture. "
        + "Answer only what you are asked, in English."

    static var seenQuestion: String {
        "\(WatchModeInstructions.cueMarker) If there is a red circle in the picture, say so in one short "
            + "sentence. Otherwise answer \(WatchModeInstructions.nothing)."
    }

    static var unseenQuestion: String {
        "\(WatchModeInstructions.cueMarker) If there is a bicycle in the picture, say so in one short "
            + "sentence. Otherwise answer \(WatchModeInstructions.nothing)."
    }

    /// Said when the model's own line can't be used, so the spoken step still runs.
    static let fallbackLine = "There is a red circle."
}
