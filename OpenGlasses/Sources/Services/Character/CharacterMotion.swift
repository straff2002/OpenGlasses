import Foundation

/// How much the character moves (Plan OJ §3).
enum CharacterStrength: String, Codable, CaseIterable, Identifiable, Sendable {
    case still, gentle, lively
    var id: String { rawValue }

    var title: String {
        switch self {
        case .still: String(localized: "Still", comment: "How much the character moves")
        case .gentle: String(localized: "Gentle", comment: "How much the character moves")
        case .lively: String(localized: "Lively", comment: "How much the character moves")
        }
    }
}

/// One way of moving, which the wearer can choose for a single mood.
enum CharacterMovement: String, Codable, CaseIterable, Identifiable, Sendable {
    case breathe, lean, bob, hop, sway, still
    var id: String { rawValue }

    var title: String {
        switch self {
        case .breathe: String(localized: "Breathe", comment: "A way the character moves")
        case .lean: String(localized: "Lean", comment: "A way the character moves")
        case .bob: String(localized: "Bob", comment: "A way the character moves")
        case .hop: String(localized: "Hop", comment: "A way the character moves")
        case .sway: String(localized: "Sway", comment: "A way the character moves")
        case .still: String(localized: "Still", comment: "A way the character moves")
        }
    }
}

/// Where one moment of movement puts the picture. `rise` is a share of the picture's own height.
struct CharacterFrame: Equatable, Sendable {
    var scaleX = 1.0
    var scaleY = 1.0
    var degrees = 0.0
    var rise = 0.0

    static let rest = CharacterFrame()
}

enum CharacterMotion {
    /// The movement a mood has when the wearer chose none for it.
    static func standard(for mood: CharacterMood, strength: CharacterStrength) -> CharacterMovement {
        guard strength != .still else { return .still }
        switch mood {
        case .ready, .resting, .wentWrong: return .breathe
        case .listening: return .lean
        case .thinking, .onTheWay: return .sway
        case .speaking: return .bob
        case .needsOK, .goodMorning: return strength == .lively ? .hop : .sway
        case .offline, .muted: return .still
        }
    }

    /// The movement to draw. A choice made for one mood counts even when the character is
    /// otherwise still; Reduce Motion and Low Power Mode always win.
    static func movement(for mood: CharacterMood, chosen: CharacterMovement?, strength: CharacterStrength,
                         reduceMotion: Bool, lowPower: Bool) -> CharacterMovement {
        if reduceMotion || lowPower { return .still }
        return chosen ?? standard(for: mood, strength: strength)
    }

    /// The picture's place at `time`. `level` is the playback level (0…1) while a reply plays, or
    /// nil when there is none to follow. Every value is finite and bounded, whatever comes in.
    static func frame(_ movement: CharacterMovement, strength: CharacterStrength,
                      at time: TimeInterval, level: Double? = nil) -> CharacterFrame {
        guard movement != .still, time.isFinite else { return .rest }
        let size = strength == .lively ? 1.0 : 0.5
        func wave(_ perSecond: Double) -> Double { sin(time * perSecond * 2 * .pi) }

        switch movement {
        case .still:
            return .rest
        case .breathe:
            let breath = 0.04 * size * wave(0.28)
            return CharacterFrame(scaleX: 1 - breath, scaleY: 1 + breath)
        case .lean:
            return CharacterFrame(degrees: size * (10 + 2 * wave(0.35)))
        case .sway:
            return CharacterFrame(degrees: size * 8 * wave(0.4))
        case .bob:
            let talk: Double
            if let level, level.isFinite { talk = min(1, max(0, level)) }
            else { talk = abs(wave(1.4) * wave(0.5)) }
            let stretch = 0.12 * size * talk
            return CharacterFrame(scaleX: 1 - stretch / 2, scaleY: 1 + stretch, degrees: size * 2 * wave(0.45))
        case .hop:
            // Two hops, then a rest, so it asks without nagging.
            let within = time.truncatingRemainder(dividingBy: 3)
            guard within >= 0, within < 1 else { return .rest }
            return CharacterFrame(rise: 0.16 * size * abs(sin(within * 2 * .pi)))
        }
    }
}
