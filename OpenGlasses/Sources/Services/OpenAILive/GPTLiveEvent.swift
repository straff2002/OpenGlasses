import Foundation

/// A session's running time as OpenAI reports it. `seconds` is cumulative: a later reading replaces
/// an earlier one. Video time overlaps the rest.
struct GPTLiveUsage: Equatable, Sendable {
    var seconds: Double
    var activeSeconds: Double?
    var pausedSeconds: Double?
    var videoSeconds: Double?
    /// How full the model's context window is, 0 to 1.
    var contextRatio: Double?
}

struct GPTLiveFunctionCall: Equatable, Sendable {
    let delegationID: String?
    let callID: String
    let name: String
    let argumentsJSON: String
}

/// One message from the `oai-events` data channel. A missing optional field never fails a decode,
/// and an event the app doesn't know is `unknown`, never an error.
enum GPTLiveEvent: Equatable, Sendable {
    enum CloseReason: String, Sendable {
        case closeRequested = "close_requested"
        case expired
        case content
        case remoteHangup = "remote_hangup"
        case connectionLost = "connection_lost"
        case unknown
    }

    enum Acknowledgement: String, Sendable {
        case instructions = "session.instructions.appended"
        case thinking = "session.thinking.appended"
        case commentary = "session.commentary.appended"
    }

    case started(sessionID: String?, eagerness: String?)
    case inputTranscript(text: String, startMs: Int, endMs: Int)
    case outputTranscript(text: String, startMs: Int, endMs: Int)
    case usage(GPTLiveUsage)
    case paused
    case resumed
    case delegationCreated(id: String, target: String?, responseID: String?)
    /// A camera frame that went with a delegation. The picture itself is dropped here.
    case delegationVideoFrame(delegationID: String?)
    case responseCreated(delegationID: String?, responseID: String?)
    case functionCall(GPTLiveFunctionCall)
    case responseCompleted(delegationID: String?, responseID: String?, inputTokens: Int?, outputTokens: Int?)
    case otherResponseEvent(delegationID: String?, responseID: String?, type: String)
    case acknowledged(Acknowledgement, clientEventID: String?)
    case muted(clientEventID: String?)
    case unmuted(clientEventID: String?)
    case updated(clientEventID: String?)
    case error(code: String?, message: String?, param: String?, clientEventID: String?)
    case closed(reason: CloseReason, usage: GPTLiveUsage?)
    case unknown(type: String)

    static func decode(_ json: [String: Any]) -> GPTLiveEvent {
        let type = json["type"] as? String ?? ""
        let clientEventID = json["client_event_id"] as? String
        switch type {
        case "session.started":
            let session = json["session"] as? [String: Any]
            return .started(sessionID: session?["id"] as? String,
                            eagerness: session?["speech_eagerness"] as? String)
        case "session.input_transcript.delta":
            let start = int(json["start_ms"]) ?? 0
            return .inputTranscript(text: json["delta"] as? String ?? "", startMs: start,
                                    endMs: int(json["end_ms"]) ?? start)
        case "session.output_transcript.delta":
            let start = int(json["start_ms"]) ?? 0
            return .outputTranscript(text: json["delta"] as? String ?? "", startMs: start,
                                     endMs: int(json["end_ms"]) ?? start)
        case "session.usage.updated":
            guard let usage = usage(in: json) else { return .unknown(type: type) }
            return .usage(usage)
        case "session.paused": return .paused
        case "session.resumed": return .resumed
        case "session.delegation.created":
            let delegation = json["delegation"] as? [String: Any]
            guard let id = delegation?["id"] as? String else { return .unknown(type: type) }
            // The documentation doesn't show which side of the object carries the response id.
            let responseID = delegation?["response_id"] as? String ?? json["response_id"] as? String
            return .delegationCreated(id: id, target: delegation?["target"] as? String, responseID: responseID)
        case "session.delegation.video.delta":
            return .delegationVideoFrame(delegationID: json["delegation_id"] as? String)
        case "response.event":
            return decodeResponse(json["event"] as? [String: Any] ?? [:],
                                  delegationID: json["delegation_id"] as? String)
        case "session.input_audio.muted": return .muted(clientEventID: clientEventID)
        case "session.input_audio.unmuted": return .unmuted(clientEventID: clientEventID)
        case "session.updated": return .updated(clientEventID: clientEventID)
        case "error":
            let error = json["error"] as? [String: Any]
            return .error(code: error?["code"] as? String, message: error?["message"] as? String,
                          param: error?["param"] as? String,
                          clientEventID: error?["client_event_id"] as? String ?? clientEventID)
        case "session.closed":
            let reason = CloseReason(rawValue: json["reason"] as? String ?? "") ?? .unknown
            return .closed(reason: reason, usage: usage(in: json))
        default:
            if let kind = Acknowledgement(rawValue: type) {
                return .acknowledged(kind, clientEventID: clientEventID)
            }
            return .unknown(type: type)
        }
    }

    private static func decodeResponse(_ event: [String: Any], delegationID: String?) -> GPTLiveEvent {
        let type = event["type"] as? String ?? ""
        let response = event["response"] as? [String: Any]
        let responseID = response?["id"] as? String
        switch type {
        case "response.created":
            return .responseCreated(delegationID: delegationID, responseID: responseID)
        case "response.completed":
            let usage = response?["usage"] as? [String: Any]
            return .responseCompleted(delegationID: delegationID, responseID: responseID,
                                      inputTokens: int(usage?["input_tokens"]),
                                      outputTokens: int(usage?["output_tokens"]))
        case "response.output_item.done":
            if let item = event["item"] as? [String: Any], item["type"] as? String == "function_call",
               let callID = item["call_id"] as? String, let name = item["name"] as? String {
                return .functionCall(GPTLiveFunctionCall(delegationID: delegationID, callID: callID, name: name,
                                                         argumentsJSON: item["arguments"] as? String ?? "{}"))
            }
        default: break
        }
        return .otherResponseEvent(delegationID: delegationID, responseID: responseID, type: type)
    }

    private static func usage(in json: [String: Any]) -> GPTLiveUsage? {
        guard let usage = json["usage"] as? [String: Any], let seconds = double(usage["seconds"]) else { return nil }
        let context = json["context_window"] as? [String: Any]
        return GPTLiveUsage(seconds: seconds, activeSeconds: double(usage["active_seconds"]),
                            pausedSeconds: double(usage["paused_seconds"]),
                            videoSeconds: double(usage["video_seconds"]),
                            contextRatio: double(context?["usage_ratio"]))
    }

    private static func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private static func int(_ value: Any?) -> Int? {
        guard let number = double(value), number.isFinite, abs(number) < 1e15 else { return nil }
        return Int(number)
    }
}
