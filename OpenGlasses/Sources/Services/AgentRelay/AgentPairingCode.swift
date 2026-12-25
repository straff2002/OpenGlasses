import Foundation

/// The one-time code that ties an agent to one mailbox (Plan OB P2b).
///
/// The phone makes it and the wearer types it into the relay's sign-in page, never the other way
/// round: a code shown by a page would let a stranger's page tie their agent to the wearer's phone.
///
/// - 8 characters from an alphabet with no look-alikes (no I, L, O, U, 0 or 1).
/// - Good for `AgentRelayLimits.pairingCodeLifetime`, once.
/// - Held in memory only. `description`, `debugDescription` and the mirror are redacted, so it
///   reaches a log or an assertion message only if someone asks for `wireText` by name.
struct AgentPairingCode: Equatable, Sendable {

    static let alphabet = Array("ABCDEFGHJKMNPQRSTVWXYZ23456789")

    /// The 8 characters with no separator, as the relay is sent them. Treat as a password.
    let wireText: String
    /// When its ten minutes started.
    let validFrom: Date
    private(set) var isUsed = false

    private init(unchecked text: String, validFrom: Date) {
        wireText = text
        self.validFrom = validFrom
    }

    /// A code as a relay receives one: nil for anything but 8 characters of the alphabet.
    init?(wireText: String, validFrom: Date) {
        guard wireText.count == AgentRelayLimits.pairingCodeLength,
              wireText.allSatisfy(Self.alphabet.contains) else { return nil }
        self.init(unchecked: wireText, validFrom: validFrom)
    }

    /// A new code. A byte past the last whole multiple of the alphabet is thrown away, so every
    /// character is as likely as every other.
    static func make(at now: Date,
                     random: AgentRelayAddress.RandomBytes = AgentRelayAddress.systemRandom) -> AgentPairingCode {
        let ceiling = 256 - 256 % alphabet.count
        var characters: [Character] = []
        var draws = 0
        while characters.count < AgentRelayLimits.pairingCodeLength {
            // A source that keeps giving nothing usable is broken: finish with the system's.
            let source = draws < maximumDraws ? random : AgentRelayAddress.systemRandom
            draws += 1
            for byte in source(AgentRelayLimits.pairingCodeLength) where Int(byte) < ceiling {
                characters.append(alphabet[Int(byte) % alphabet.count])
                if characters.count == AgentRelayLimits.pairingCodeLength { break }
            }
        }
        return AgentPairingCode(unchecked: String(characters), validFrom: now)
    }

    private static let maximumDraws = 16

    // MARK: - Showing it

    /// "ABCD-EFGH".
    var displayText: String { halves.joined(separator: "-") }

    /// The two halves, for a screen too narrow for one line.
    var halves: [String] {
        let half = AgentRelayLimits.pairingCodeLength / 2
        return [String(wireText.prefix(half)), String(wireText.dropFirst(half))]
    }

    /// "A, B, C, D, E, F, G, H": read out one character at a time.
    var spokenText: String { wireText.map(String.init).joined(separator: ", ") }

    // MARK: - Comparing

    /// What was typed, in capitals, with everything that is not A–Z or 0–9 left out, so
    /// "abcd efgh" and "ABCD-EFGH" are the same code.
    static func normalise(_ typed: String) -> String {
        String(String.UnicodeScalarView(typed.uppercased().unicodeScalars.filter {
            ("A"..."Z").contains($0) || ("0"..."9").contains($0)
        }))
    }

    /// Whether `typed` is this code. Says nothing about its time or whether it was used.
    func matches(typed: String) -> Bool { Self.normalise(typed) == wireText }

    // MARK: - Ten minutes, once

    var expiresAt: Date { validFrom.addingTimeInterval(AgentRelayLimits.pairingCodeLifetime) }

    /// Seconds left: never negative, and never more than the whole life if the clock was put back.
    func timeLeft(at now: Date) -> TimeInterval {
        min(max(0, expiresAt.timeIntervalSince(now)), AgentRelayLimits.pairingCodeLifetime)
    }

    func isUsable(at now: Date) -> Bool { !isUsed && timeLeft(at: now) > 0 }

    /// Takes the code if `typed` is it and it still can be taken. True once.
    mutating func use(typed: String, at now: Date) -> Bool {
        guard isUsable(at: now), matches(typed: typed) else { return false }
        isUsed = true
        return true
    }
}

extension AgentPairingCode: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "AgentPairingCode(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror {
        Mirror(self, children: ["wireText": "<redacted>", "validFrom": validFrom, "isUsed": isUsed], displayStyle: .struct)
    }
}
