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
    /// The Experimental switch: off until the wearer turns it on, and always off in a build without
    /// our unfinished features.
    static var isOffered: Bool { ExperimentalFeaturePolicy.isOn(.openAIGPTLive) }

    enum Refusal: LocalizedError, Equatable {
        case switchedOff, modelNotSupported

        var errorDescription: String? {
            switch self {
            case .switchedOff:
                return String(localized: "OpenAI GPT-Live models are switched off. Turn them on in Settings, or choose another realtime model.")
            case .modelNotSupported:
                return String(localized: "The app can't use this GPT-Live model. Choose gpt-live-1.2 or gpt-live-1.1.")
            }
        }
    }

    /// Why this model may not start or be saved, or nil. Any other protocol is none of its business.
    static func refusal(for model: RealtimeModelConfig, isOffered: Bool = GPTLiveConnection.isOffered) -> Refusal? {
        guard model.profile == .openAILiveV1 else { return nil }
        guard isOffered else { return .switchedOff }
        return GPTLiveModel.isReachable(model.model) ? nil : .modelNotSupported
    }

    static func check(_ model: RealtimeModelConfig, isOffered: Bool = GPTLiveConnection.isOffered) throws {
        if let refusal = refusal(for: model, isOffered: isOffered) { throw refusal }
    }
}

/// Token counts are estimated: one for each character outside ASCII, since Chinese, Japanese,
/// Korean and Arabic run close to that, and one for every three ASCII characters. Both over-count,
/// which errs towards staying inside OpenAI's limits.
enum GPTLiveTokens {
    /// Thirds of a token, so a running total has nothing to round.
    static let thirdsPerToken = 3

    static func estimate(_ text: String) -> Int {
        let total = text.reduce(0) { $0 + thirds($1) }
        return (total + thirdsPerToken - 1) / thirdsPerToken
    }

    static func thirds(_ character: Character) -> Int {
        character.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : thirdsPerToken) }
    }

    /// As much of the start of `text` as fits in `maxTokens`, and never less than one character.
    static func prefix(of text: Substring, maxTokens: Int) -> Substring {
        let limit = max(1, maxTokens) * thirdsPerToken
        var total = 0
        var end = text.startIndex
        while end < text.endIndex {
            total += thirds(text[end])
            guard total <= limit || end == text.startIndex else { break }
            end = text.index(after: end)
        }
        return text[..<end]
    }
}
