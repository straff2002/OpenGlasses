import Foundation

/// Reads a GPT-Live model id (Plan OQ). Only the ids OpenAI serves from `v1/live/sessions` count:
/// `gpt-live-transcribe` and the realtime models speak other protocols.
enum GPTLiveModel {
    struct Version: Comparable, Sendable {
        let major: Int
        let minor: Int

        static func < (lhs: Version, rhs: Version) -> Bool {
            (lhs.major, lhs.minor) < (rhs.major, rhs.minor)
        }
    }

    /// The newest model the app is built against, and the one the connection check opens.
    static let preferred = "gpt-live-1.2"

    static func isLiveSessionModel(_ id: String) -> Bool { version(id) != nil }

    /// The version in `gpt-live-<version>`, optionally followed by a date or snapshot number.
    static func version(_ id: String) -> Version? {
        let name = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefix = "gpt-live-"
        guard name.hasPrefix(prefix) else { return nil }
        let parts = name.dropFirst(prefix.count).split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, parts.dropFirst().allSatisfy(isDigits) else { return nil }
        let numbers = first.split(separator: ".", omittingEmptySubsequences: false)
        // Two digits at most, so a bare date is not read as a version.
        guard (1...2).contains(numbers.count), numbers.allSatisfy({ isDigits($0) && $0.count <= 2 }),
              let major = Int(numbers[0]) else { return nil }
        let minor = numbers.count == 2 ? Int(numbers[1]) ?? 0 : 0
        return Version(major: major, minor: minor)
    }

    /// `gpt-live-1` is left out: it follows an older prompt convention and is not in OpenAI's
    /// reference list for the endpoint.
    static func isReachable(_ id: String) -> Bool {
        guard let version = version(id) else { return false }
        return version >= Version(major: 1, minor: 1)
    }

    static func takesVideo(_ id: String) -> Bool {
        guard let version = version(id) else { return false }
        return version >= Version(major: 1, minor: 2)
    }

    private static func isDigits(_ text: Substring) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// Whether a wearer can choose the GPT-Live connection.
enum GPTLiveConnection {
    /// False in every build: nothing wires a session to audio yet. Plan OQ P1 replaces the body
    /// with the Experimental switch (Plan OI) once a session has a microphone and a speaker.
    static var isOffered: Bool { false }
}

/// Token counts are estimated at three characters each, which over-counts English and so errs
/// towards staying inside OpenAI's limits.
enum GPTLiveTokens {
    static let charactersPerToken = 3

    static func estimate(_ text: String) -> Int {
        (text.count + charactersPerToken - 1) / charactersPerToken
    }
}
