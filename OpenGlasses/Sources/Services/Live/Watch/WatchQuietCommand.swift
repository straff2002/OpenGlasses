import Foundation

/// What the wearer says to a watch mode to silence it, let it carry on, or steer a search
/// (Plan OR §3).
///
/// Strict, as "go to sleep" is: the line must be the command, with nothing around it but a polite
/// word or the assistant's name. "Tell him to be quiet" and "why did it stop" go to the model.
/// English only. Other languages reach the same effects through the model's session tool.
///
/// Only read while a watch mode is running: "stop" and "continue" mean other things elsewhere.
enum WatchQuietCommand: Equatable, CaseIterable {
    /// Cut the line off and say nothing unasked until resumed.
    case quiet
    case resume
    /// Find Something: give up the search.
    case stopLooking
    /// Find Something: the wearer has the thing.
    case haveIt
    /// Find Something: that was not it, look again.
    case keepLooking

    var phrases: Set<String> {
        switch self {
        case .quiet:
            return ["stop", "quiet", "be quiet", "stop talking", "stop describing", "hush", "shush",
                    "silence", "enough", "thats enough", "that is enough", "no more", "shut up"]
        case .resume:
            return ["carry on", "keep going", "go on", "continue", "resume", "start describing again",
                    "keep describing", "you can talk", "you can talk again", "start again"]
        case .stopLooking:
            return ["stop looking", "stop searching", "never mind", "nevermind", "forget it", "cancel"]
        case .haveIt:
            return ["ive got it", "i have got it", "i have it", "i got it", "got it", "found it",
                    "ive found it", "i found it", "ive got them", "i have them", "got them", "found them"]
        case .keepLooking:
            return ["keep looking", "look again", "thats not it", "that is not it", "that isnt it",
                    "not that one", "wrong one"]
        }
    }

    /// Words allowed around a command.
    static let fillers: Set<String> = ["please", "okay", "ok", "now", "thanks", "thank", "you", "hey"]

    /// The command a finished line of the wearer's is, or nil. `names` are the words of the
    /// assistant's name, which may come before or after.
    static func read(_ transcript: String, names: [String] = []) -> WatchQuietCommand? {
        var words = normalised(transcript)
        let ignorable = fillers.union(names.flatMap(normalised))
        // "you" is a filler only as the tail of "thank you": a command never starts with it.
        while let first = words.first, ignorable.contains(first), first != "you" { words.removeFirst() }
        while let last = words.last, ignorable.contains(last), !isCommand(words) { words.removeLast() }
        return command(for: words)
    }

    private static func isCommand(_ words: [String]) -> Bool { command(for: words) != nil }

    private static func command(for words: [String]) -> WatchQuietCommand? {
        guard !words.isEmpty else { return nil }
        let phrase = words.joined(separator: " ")
        return allCases.first { $0.phrases.contains(phrase) }
    }

    /// Lowercased words, apostrophes dropped ("that's" is "thats"), other punctuation a space.
    static func normalised(_ text: String) -> [String] {
        let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{2018}"]
        let kept = text.lowercased().filter { !apostrophes.contains($0) }
        let spaced = kept.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(spaced).split(separator: " ").map(String.init)
    }

    // MARK: - What a command does

    enum Effect: Equatable {
        /// Stop whatever the assistant is saying, asked for or not.
        case cutSpeech
        /// `UnaskedSpeechGate.quiet()`.
        case holdUnasked
        /// `UnaskedSpeechGate.resume()`.
        case releaseUnasked
        /// One short sound, so the wearer knows it was heard without another spoken line.
        case confirmSound
        /// Quiet context for an engine that speaks by itself.
        case noteForModel(String)
        case search(ObjectSearch.Event)
    }

    func effects(assistantSpeaking: Bool) -> [Effect] {
        let cut: [Effect] = assistantSpeaking ? [.cutSpeech] : []
        let rest: [Effect]
        switch self {
        case .quiet:
            // A search that can never report is worse than none, so quiet ends it, without a line.
            rest = [.holdUnasked, .search(.silenced), .noteForModel(WatchModeInstructions.quietNote), .confirmSound]
        case .resume:
            return [.releaseUnasked, .noteForModel(WatchModeInstructions.resumeNote), .confirmSound]
        case .stopLooking:
            rest = [.search(.stopAsked)]
        case .haveIt:
            rest = [.search(.haveIt), .confirmSound]
        case .keepLooking:
            rest = [.search(.keepLooking)]
        }
        return cut + rest
    }

    /// The wearer started to speak while a line nobody asked for was being said: it stops. An
    /// answer the wearer asked for is the engine's own barge-in to handle.
    static func wearerBeganSpeaking(unaskedLinePlaying: Bool) -> [Effect] {
        unaskedLinePlaying ? [.cutSpeech] : []
    }
}
