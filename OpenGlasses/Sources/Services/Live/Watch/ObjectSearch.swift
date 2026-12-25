import Foundation

/// What Find Something may look for (Plan OR §4).
///
/// A thing, never a person: Meta's Acceptable Use Policy forbids identifying people and analysing
/// them to enable unwanted approaches, and "tell me when you see her" is both. The check is a
/// word list over the head of the phrase, so "the man in the red jacket" is refused and "a child
/// seat" is not. A bare first name cannot be told from a thing this way; the mode's instruction
/// to the model carries the same refusal.
enum ObjectSearchTarget {

    enum Screened: Equatable {
        case thing(String)
        case person
        case empty
    }

    static let maxLength = 60

    static let personWords: Set<String> = NarrationGate.personWords.union([
        "wife", "husband", "partner", "spouse", "girlfriend", "boyfriend", "mother", "mum", "mom",
        "father", "dad", "parent", "parents", "son", "daughter", "brother", "sister", "friend",
        "friends", "toddler", "teenager", "neighbour", "neighbor", "boss", "colleague", "stranger",
        "doctor", "nurse", "officer", "waiter", "waitress", "cashier", "teacher", "anyone",
        "anybody", "everyone", "everybody", "him", "her", "them", "he", "she",
    ])

    /// Where a description of the head noun begins: "the man | in the red jacket".
    private static let qualifiers: Set<String> = [
        "in", "with", "wearing", "who", "that", "at", "on", "by", "near", "from", "holding", "carrying",
    ]

    /// Clean a named target and say what it is. The cleaned text is the only form that may reach
    /// a prompt or a spoken line: one line, no brackets or quotes, at most `maxLength` characters.
    static func screen(_ raw: String) -> Screened {
        let cleaned = clean(raw)
        guard !cleaned.isEmpty else { return .empty }
        return namesPerson(cleaned) ? .person : .thing(cleaned)
    }

    static func clean(_ raw: String) -> String {
        let dropped: Set<Character> = ["[", "]", "{", "}", "<", ">", "\"", "`", "\u{201C}", "\u{201D}"]
        let spaced = raw.map { character -> Character in
            character.isNewline || character == "\t" ? " " : character
        }
        let words = String(spaced.filter { !dropped.contains($0) }).split(separator: " ")
        var kept: [Substring] = []
        var length = 0
        for word in words {
            let next = length + word.count + (kept.isEmpty ? 0 : 1)
            guard next <= maxLength else { break }
            kept.append(word)
            length = next
        }
        return kept.joined(separator: " ")
    }

    /// Whether the head of the phrase is a person. A possessive ("my wife's keys") is not a head.
    static func namesPerson(_ cleaned: String) -> Bool {
        let apostrophes: Set<Character> = ["'", "\u{2019}"]
        var head: String?
        for raw in cleaned.lowercased().split(separator: " ") {
            let possessive = raw.hasSuffix("'s") || raw.hasSuffix("\u{2019}s") || raw.hasSuffix("s'")
                || raw.hasSuffix("s\u{2019}")
            let word = String(raw.filter { $0.isLetter || apostrophes.contains($0) })
            guard !word.isEmpty else { continue }
            if head != nil, qualifiers.contains(word) { break }
            if possessive { head = nil; continue }
            head = word
        }
        guard let head else { return false }
        return personWords.contains(head)
    }
}

/// Find Something as a state machine (Plan OR §4): nothing named, looking, found, and back.
///
/// Pure: time is passed in, and what should happen comes back as effects for the session to carry
/// out. The sentence that says where the thing is comes from the model; every other line is here.
struct ObjectSearch: Equatable {

    struct Rules: Equatable {
        /// For a blind wearer, silence that is not explained is the same as broken.
        var reminderEvery: TimeInterval = 45
        /// Looking costs a question every few seconds, so it ends.
        var limit: TimeInterval = 300
        /// How long after a sighting "that's not it" still means the same thing.
        var keepLookingWindow: TimeInterval = 60
    }

    enum State: Equatable {
        case waiting
        case looking(target: String, since: TimeInterval, lastSaidAt: TimeInterval)
        case found(target: String, at: TimeInterval)
    }

    enum Event: Equatable {
        /// The wearer named something to look for.
        case named(String)
        /// The model reported the thing in view. Its own sentence said where.
        case sighted
        case haveIt
        case stopAsked
        /// "Stop" or "quiet": the search ends without another word.
        case silenced
        case keepLooking
        case cameraLost
        /// Time passing. `clearToSpeak` is false while anyone is speaking or quiet was asked for.
        case tick(clearToSpeak: Bool)
    }

    enum Line: Equatable {
        case askWhat
        case looking(String)
        case stillLooking
        case notSeen(String)
        case stopped
        case noPeople
        case cantSee

        var text: String {
            switch self {
            case .askWhat: return String(localized: "What should I look for?")
            case .looking(let target): return String(localized: "Looking for \(target).")
            case .stillLooking: return String(localized: "Still looking.")
            case .notSeen(let target): return String(localized: "I haven't seen \(target). I've stopped looking.")
            case .stopped: return String(localized: "Stopped looking.")
            case .noPeople: return String(localized: "I can't look for people.")
            case .cantSee: return String(localized: "I can't see right now, so I've stopped looking.")
            }
        }
    }

    enum Effect: Equatable {
        case say(Line)
        /// Begin asking the model about this target (`WatchCue.lookFor`).
        case startLooking(String)
        case stopLooking
    }

    var rules = Rules()
    private(set) var state: State = .waiting

    /// What is being looked for now, if anything.
    var target: String? {
        if case .looking(let target, _, _) = state { return target }
        return nil
    }

    var isLooking: Bool { target != nil }

    mutating func handle(_ event: Event, at now: TimeInterval) -> [Effect] {
        switch event {
        case .named(let raw):
            switch ObjectSearchTarget.screen(raw) {
            case .empty: return [.say(.askWhat)]
            // A search already running for a thing carries on.
            case .person: return [.say(.noPeople)]
            case .thing(let target): return begin(target, at: now)
            }

        case .sighted:
            guard case .looking(let target, _, _) = state else { return [] }
            state = .found(target: target, at: now)
            return [.stopLooking]

        case .haveIt, .silenced:
            let wasLooking = isLooking
            state = .waiting
            return wasLooking ? [.stopLooking] : []

        case .stopAsked:
            let wasLooking = isLooking
            state = .waiting
            return wasLooking ? [.stopLooking, .say(.stopped)] : []

        case .keepLooking:
            switch state {
            case .looking: return []
            case .found(let target, let at) where now - at <= rules.keepLookingWindow:
                return begin(target, at: now)
            case .found, .waiting:
                state = .waiting
                return [.say(.askWhat)]
            }

        case .cameraLost:
            guard isLooking else { return [] }
            state = .waiting
            return [.stopLooking, .say(.cantSee)]

        case .tick(let clearToSpeak):
            return tick(at: now, clearToSpeak: clearToSpeak)
        }
    }

    private mutating func begin(_ target: String, at now: TimeInterval) -> [Effect] {
        state = .looking(target: target, since: now, lastSaidAt: now)
        return [.startLooking(target), .say(.looking(target))]
    }

    private mutating func tick(at now: TimeInterval, clearToSpeak: Bool) -> [Effect] {
        switch state {
        case .waiting:
            return []
        case .found(_, let at):
            if now - at > rules.keepLookingWindow { state = .waiting }
            return []
        case .looking(let target, let since, let lastSaidAt):
            if now - since >= rules.limit {
                state = .waiting
                return [.stopLooking, .say(.notSeen(target))]
            }
            // Held, not dropped, while someone is speaking: it is said at the next clear tick.
            guard clearToSpeak, now - lastSaidAt >= rules.reminderEvery else { return [] }
            state = .looking(target: target, since: since, lastSaidAt: now)
            return [.say(.stillLooking)]
        }
    }
}
