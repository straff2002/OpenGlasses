import Foundation

/// The moments of a conversation whose sound the wearer can choose (Plan OO).
///
/// Every other sound the app makes is fixed (`FixedSound`, the temple-tap sounds, the photo and
/// agent-message chimes): a wearer who finds their way by sound has learned them, so nothing here
/// ever stands in for one, and none of them reads the wearer's choices.
enum ConversationSound: String, CaseIterable, Identifiable, Sendable {
    /// The microphone is live: talk now.
    case listening
    /// The wearer's words have been taken.
    case heard
    /// The assistant is working. Repeats until the answer is ready.
    case working
    /// The spoken answer is about to start. Silent unless the wearer chooses a sound.
    case answer
    /// The conversation is over.
    case ended
    /// The assistant has gone to sleep (Plan ON).
    case asleep

    var id: String { rawValue }

    /// The longest sound this moment can bear, seconds. The wearer is about to speak over
    /// `listening`, with the microphone already open; the reply waits for `answer`; `working` stops
    /// the instant the reply is ready; nothing follows the last two.
    var longest: TimeInterval {
        switch self {
        case .listening: return 0.6
        case .heard, .answer: return 1
        case .working: return 8
        case .ended, .asleep: return 3
        }
    }

    /// Whether the moment makes a sound when the wearer has chosen nothing for it.
    var soundsByDefault: Bool { self != .answer }

    var title: String {
        switch self {
        case .listening: return String(localized: "Listening")
        case .heard: return String(localized: "Heard You")
        case .working: return String(localized: "Working")
        case .answer: return String(localized: "Answer")
        case .ended: return String(localized: "Conversation Over")
        case .asleep: return String(localized: "Asleep")
        }
    }

    var explanation: String {
        switch self {
        case .listening: return String(localized: "The microphone is on. Start talking.")
        case .heard: return String(localized: "Your words have been taken.")
        case .working: return String(localized: "Repeats while the assistant works on your request.")
        case .answer: return String(localized: "Plays just before a spoken answer.")
        case .ended: return String(localized: "The conversation has finished.")
        case .asleep: return String(localized: "The assistant has gone to sleep.")
        }
    }
}

/// A family of built-in sounds, one for each moment. All are made in code (`SoundSetCatalog`).
enum SoundSet: String, CaseIterable, Identifiable, Sendable {
    case standard, soft, bright, wood

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .soft: return String(localized: "Soft")
        case .bright: return String(localized: "Bright")
        case .wood: return String(localized: "Wood")
        }
    }

    /// How the set sounds, in words.
    var explanation: String {
        switch self {
        case .standard: return String(localized: "Clear tones, and a yawn at bedtime.")
        case .soft: return String(localized: "Lower tones that start and stop gently.")
        case .bright: return String(localized: "Higher tones, and shorter.")
        case .wood: return String(localized: "Short knocks, like tapping on wood.")
        }
    }
}

/// What the wearer chose for one moment. No choice follows the set.
enum SoundChoice: String, CaseIterable, Sendable {
    case off, own, standard, soft, bright, wood

    init(_ set: SoundSet) {
        switch set {
        case .standard: self = .standard
        case .soft: self = .soft
        case .bright: self = .bright
        case .wood: self = .wood
        }
    }

    var set: SoundSet? { SoundSet(rawValue: rawValue) }
}

/// A sound the wearer brought, already cut, levelled and saved by the app.
struct OwnSound: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let seconds: Double
    /// How much of its energy sits in 300–3400 Hz, 0 to 1 (`SoundBand`).
    let bandShare: Double

    /// Whether a call-quality link carries enough of it to be heard.
    var carriesOverCallLink: Bool { bandShare >= SoundBand.leastShare }
}

/// Everything the wearer chose. Keyed by raw values, so a file from a newer build with a moment or a
/// set this one doesn't know still opens, and keeps it.
struct SoundProfile: Codable, Equatable, Sendable {
    var set: String = SoundSet.standard.rawValue
    var choices: [String: String] = [:]
    var own: [String: OwnSound] = [:]

    var soundSet: SoundSet { SoundSet(rawValue: set) ?? .standard }
    func choice(for moment: ConversationSound) -> SoundChoice? { choices[moment.rawValue].flatMap(SoundChoice.init) }
    func ownSound(for moment: ConversationSound) -> OwnSound? { own[moment.rawValue] }
    /// Nothing chosen: every moment plays what it always has.
    var isStandard: Bool { self == SoundProfile() }
}
