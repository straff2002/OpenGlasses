import Foundation

/// The protocol revisions this client speaks (Plan OY). A revision is named by its date, so two of
/// them compare as strings.
enum MCPProtocolVersion {
    /// No handshake and no sessions: every request says which revision it is in.
    static let modern = "2026-07-28"
    /// Revisions that open with `initialize`, newest first. The first is the one asked for.
    static let older = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// From this revision on, every request after `initialize` names its version in a header.
    private static let headerSince = "2025-06-18"

    static func sendsVersionHeader(_ version: String) -> Bool { version >= headerSince }
}

/// Which way of talking a server takes. A property of the server, so it is remembered for it.
enum MCPProtocolEra: Equatable, Sendable {
    case modern(version: String)
    /// `version` is what the server chose in the handshake. Nil is a server that answers requests
    /// but has no handshake. Empty session ids are never stored: no session is nil.
    case older(version: String?, sessionID: String?)

    var sessionID: String? {
        if case .older(_, let sessionID) = self { return sessionID }
        return nil
    }
}

/// Decides how to talk to a server from its answer to one modern request, `server/discover`. That
/// request has no side effects, so nothing is lost when an older server refuses it. Pure.
enum MCPProtocolProbe {

    enum Answer: Equatable {
        /// `instructions` are the server's own words: untrusted, and not for a prompt.
        case modern(supportedVersions: [String], instructions: String?)
        /// It knows the modern error for a version it does not speak, and says which it does.
        case modernOtherVersion(supported: [String])
        /// The era is still unknown.
        case signInNeeded
        case older
    }

    enum Choice: Equatable {
        case useModern
        case useOlderHandshake
        case noneInCommon
    }

    /// What `initialize` led to.
    enum Handshake: Equatable {
        case accepted(version: String, answer: MCPInitializeAnswer)
        /// The server chose a version this client does not know.
        case unsupportedVersion(String)
        /// It refused, or said nothing that reads as a handshake.
        case noHandshake
    }

    static let unsupportedVersionCode = -32022

    static func classify(status: Int, contentType: String?, body: Data) -> Answer {
        let json = MCPAnswerReader.object(MCPAnswerReader.message(contentType: contentType, body: body))
        if let error = json?["error"] as? [String: Any],
           error["code"] as? Int == unsupportedVersionCode,
           let supported = (error["data"] as? [String: Any])?["supported"] as? [String] {
            return .modernOtherVersion(supported: supported)
        }
        if status == 401 { return .signInNeeded }
        if (200..<300).contains(status), json?["error"] == nil,
           let result = json?["result"] as? [String: Any],
           let versions = result["supportedVersions"] as? [String] {
            return .modern(supportedVersions: versions,
                           instructions: MCPInitializeAnswer.keptInstructions(result["instructions"]))
        }
        return .older
    }

    static func chooseVersion(serverSupported: [String]) -> Choice {
        if serverSupported.contains(MCPProtocolVersion.modern) { return .useModern }
        return serverSupported.contains(where: MCPProtocolVersion.older.contains)
            ? .useOlderHandshake : .noneInCommon
    }

    static func readHandshake(status: Int, contentType: String?, body: Data) -> Handshake {
        guard status < 400,
              let answer = MCPAnswerReader.readInitialize(
                MCPAnswerReader.message(contentType: contentType, body: body)),
              let version = answer.protocolVersion else { return .noHandshake }
        return MCPProtocolVersion.older.contains(version)
            ? .accepted(version: version, answer: answer) : .unsupportedVersion(version)
    }
}
