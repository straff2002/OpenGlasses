import Foundation

/// What the wearer's character can show (Plan OJ). Each mood is a fact about the app, never a
/// reading of how the wearer feels.
enum CharacterMood: String, Codable, CaseIterable, Identifiable, Sendable {
    // Always listed.
    case ready, listening, thinking, speaking, needsOK, offline
    // Added from a list when the wearer wants them.
    case goodMorning, wentWrong, onTheWay, muted, resting

    var id: String { rawValue }

    /// The six every character has a place for.
    static let core: [CharacterMood] = [.ready, .listening, .thinking, .speaking, .needsOK, .offline]
    /// The rest, in the order the list offers them.
    static let extras: [CharacterMood] = allCases.filter { !core.contains($0) }

    var isCore: Bool { Self.core.contains(self) }

    var title: String {
        switch self {
        case .ready: String(localized: "Ready", comment: "Character mood")
        case .listening: String(localized: "Listening", comment: "Character mood")
        case .thinking: String(localized: "Thinking", comment: "Character mood")
        case .speaking: String(localized: "Speaking", comment: "Character mood")
        case .needsOK: String(localized: "Needs your OK", comment: "Character mood")
        case .offline: String(localized: "Offline", comment: "Character mood")
        case .goodMorning: String(localized: "Good morning", comment: "Character mood")
        case .wentWrong: String(localized: "Something went wrong", comment: "Character mood")
        case .onTheWay: String(localized: "On the way", comment: "Character mood")
        case .muted: String(localized: "Muted", comment: "Character mood")
        case .resting: String(localized: "Resting", comment: "Character mood")
        }
    }

    /// When it shows, in the words the Character screen uses.
    var explanation: String {
        switch self {
        case .ready: String(localized: "Waiting for you")
        case .listening: String(localized: "The microphone is open for you")
        case .thinking: String(localized: "Working on a reply")
        case .speaking: String(localized: "A reply is playing")
        case .needsOK: String(localized: "Something is waiting for your yes or no")
        case .offline: String(localized: "No connection, and the chosen model needs one")
        case .goodMorning: String(localized: "The first few minutes of your day, before noon")
        case .wentWrong: String(localized: "The app is showing a problem")
        case .onTheWay: String(localized: "Walking directions are running")
        case .muted: String(localized: "The microphone is muted")
        case .resting: String(localized: "Paused while your glasses are off")
        }
    }
}

/// What the app knows now, as the character needs it.
struct CharacterSignals: Equatable, Sendable {
    var needsOK = false
    var speaking = false
    var thinking = false
    var listening = false
    var problem = false
    /// No connection, and the chosen model can't answer without one.
    var cannotAnswer = false
    var muted = false
    var walking = false
    var resting = false
    var greeting = false
}

enum CharacterMoodResolver {
    /// One mood for the moment. What needs the wearer comes first, then the turn, then the rest. An
    /// extra mood the wearer never added is passed over, so it can't hide one they did.
    static func mood(_ now: CharacterSignals, isAdded: (CharacterMood) -> Bool) -> CharacterMood {
        let order: [(Bool, CharacterMood)] = [
            (now.needsOK, .needsOK), (now.speaking, .speaking), (now.thinking, .thinking),
            (now.listening, .listening), (now.problem, .wentWrong), (now.cannotAnswer, .offline),
            (now.muted, .muted), (now.resting, .resting), (now.walking, .onTheWay),
            (now.greeting, .goodMorning),
        ]
        return order.first { $0.0 && ($0.1.isCore || isAdded($0.1)) }?.1 ?? .ready
    }
}

/// When "Good morning" shows: the first few minutes of the day's first use, before noon.
enum CharacterGreeting {
    static let length: TimeInterval = 10 * 60

    /// When today's first use began, given the last one noted. The earlier time stands while it is
    /// still the same day; a time from the future (the clock was set back) is replaced.
    static func firstUse(noted: Date?, now: Date, calendar: Calendar) -> Date {
        guard let noted, noted <= now, calendar.isDate(noted, inSameDayAs: now) else { return now }
        return noted
    }

    static func shows(firstUse: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let firstUse, calendar.isDate(firstUse, inSameDayAs: now),
              calendar.component(.hour, from: now) < 12 else { return false }
        let passed = now.timeIntervalSince(firstUse)
        return passed >= 0 && passed < length
    }
}

/// Where the character steps aside for the app's own symbols: at work, and in Medical Compliance.
enum CharacterVisibility {
    static func shows(on: Bool, hasSticker: Bool, fieldAssistOn: Bool, jobOpen: Bool, medical: Bool) -> Bool {
        on && hasSticker && !fieldAssistOn && !jobOpen && !medical
    }
}
