import Foundation

/// The answer to the session POST: the session's id and the SDP answer. Neither is ever logged.
struct GPTLiveSessionResponse: Equatable, Sendable {
    let sessionID: String
    let answerSDP: String

    static func parse(status: Int, data: Data) -> Result<GPTLiveSessionResponse, GPTLiveStartFailure> {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let error = json?["error"] as? [String: Any]
            return .failure(GPTLiveStartFailure(status: status, code: error?["code"] as? String))
        }
        let session = json?["session"] as? [String: Any]
        let transport = json?["transport"] as? [String: Any]
        guard let id = session?["id"] as? String, !id.isEmpty,
              let sdp = transport?["sdp"] as? String, !sdp.isEmpty else { return .failure(.malformed) }
        return .success(GPTLiveSessionResponse(sessionID: id, answerSDP: sdp))
    }
}

/// Why a session didn't start, in words for the wearer. Carries OpenAI's short error code at most,
/// never its message, the request or the SDP.
enum GPTLiveStartFailure: Error, Equatable, Sendable, LocalizedError {
    case keyRejected
    case noAccess
    case rateLimited
    case refused(code: String?)
    case serviceTrouble
    case unreachable
    case malformed

    init(status: Int, code: String?) {
        switch status {
        case 401: self = .keyRejected
        case 429: self = .rateLimited
        case 500...: self = .serviceTrouble
        default: self = status == 403 || status == 404 ? .noAccess : GPTLiveStartFailure(code: code)
        }
    }

    /// A startup error reported by code alone, as the data channel does.
    init(code: String?) {
        self = ["invalid_model", "model_not_found"].contains(code ?? "") ? .noAccess : .refused(code: code)
    }

    var spokenReason: String {
        switch self {
        case .keyRejected: return String(localized: "OpenAI didn't accept this API key.")
        case .noAccess: return String(localized: "This OpenAI key can't use GPT-Live.")
        case .rateLimited: return String(localized: "OpenAI is limiting this key right now. Try again in a minute.")
        case .refused: return String(localized: "OpenAI refused the session setup.")
        case .serviceTrouble: return String(localized: "OpenAI's service had a problem. Try again.")
        case .unreachable: return String(localized: "Couldn't reach OpenAI. Check the connection.")
        case .malformed: return String(localized: "OpenAI's reply to the session setup couldn't be read.")
        }
    }

    var errorDescription: String? { spokenReason }

    /// A fixed word for the log.
    var logName: String {
        switch self {
        case .keyRejected: return "keyRejected"
        case .noAccess: return "noAccess"
        case .rateLimited: return "rateLimited"
        case .refused: return "refused"
        case .serviceTrouble: return "serviceTrouble"
        case .unreachable: return "unreachable"
        case .malformed: return "malformed"
        }
    }
}
