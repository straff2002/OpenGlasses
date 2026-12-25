import Foundation

/// What a `tools/call` answer says.
enum MCPCallReading: Equatable {
    /// A result the tool did not mark as failed.
    case answered(text: String)
    /// `result.isError` is true. `text` may be empty.
    case toolFailed(text: String)
    /// A JSON-RPC `error` object: the server did not run the tool.
    case refused(code: Int?, message: String)
    /// The server wants something from the wearer before it finishes (`input_required`).
    case inputRequired
    /// A result of a kind the protocol does not have.
    case invalid
    /// Neither a result nor an error.
    case unreadable
}

/// One page of `tools/list`.
struct MCPToolsPage {
    let tools: [[String: Any]]
    /// What to send back for the next page; nil on the last one.
    let nextCursor: String?
    /// How long the server says the list stays fresh, in milliseconds.
    let ttlMs: Int?
}

/// What a server said in answer to `initialize`.
struct MCPInitializeAnswer: Equatable, Sendable {
    /// The version the server answered with.
    let protocolVersion: String?
    /// The `capabilities` object as JSON with sorted keys; `{}` when absent.
    let capabilitiesJSON: Data
    /// The server's own words, so untrusted: never shown as the app's text and never given to the
    /// model. Nil when absent or empty; cut to `instructionsLimit` characters.
    let instructions: String?

    static let instructionsLimit = 4_000

    /// The text kept from an `instructions` field: trimmed and cut, nil when there is none.
    static func keptInstructions(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : String(text.prefix(instructionsLimit))
    }

    /// The top-level capability names, sorted.
    var capabilityNames: [String] {
        let object = try? JSONSerialization.jsonObject(with: capabilitiesJSON) as? [String: Any]
        return (object ?? [:]).keys.sorted()
    }
}

/// Reads what an MCP server answered (Plan OY). Pure: bytes in, a value out, nothing logged.
enum MCPAnswerReader {

    static func readCall(_ data: Data) -> MCPCallReading {
        guard let json = object(data) else { return .unreadable }
        if let error = json["error"] as? [String: Any] {
            return .refused(code: error["code"] as? Int, message: error["message"] as? String ?? "")
        }
        guard let result = json["result"] as? [String: Any] else { return .unreadable }

        switch resultKind(result) {
        case .complete: break
        case .inputRequired: return .inputRequired
        case .unknown: return .invalid
        }

        let content = result["content"] as? [[String: Any]]
        var lines = (content ?? []).compactMap { $0["text"] as? String }
        if lines.isEmpty, let structured = result["structuredContent"] as? [String: Any],
           let json = try? JSONSerialization.data(withJSONObject: structured, options: .sortedKeys) {
            lines = [String(decoding: json, as: UTF8.self)]
        }
        if let leftOut = leftOutLine(for: content ?? []) { lines.append(leftOut) }
        let text = lines.joined(separator: "\n")
        if isTrue(result["isError"]) { return .toolFailed(text: text) }
        if content != nil || !lines.isEmpty { return .answered(text: text) }

        // Fallback: serialize the result.
        if let resultData = try? JSONSerialization.data(withJSONObject: result, options: .prettyPrinted) {
            return .answered(text: String(data: resultData, encoding: .utf8) ?? "Got result from MCP tool.")
        }
        return .answered(text: "Tool executed successfully.")
    }

    /// The parts that are not text, counted by kind. They are named and never fetched.
    private static func leftOutLine(for content: [[String: Any]]) -> String? {
        let kinds = content.filter { !($0["text"] is String) }.map { $0["type"] as? String }
        guard !kinds.isEmpty else { return nil }
        let known: [(type: String, one: String, many: String)] = [
            ("image", "image", "images"), ("audio", "audio clip", "audio clips"),
            ("resource_link", "link", "links"), ("resource", "attached resource", "attached resources"),
        ]
        var named = known.compactMap { kind -> String? in
            let count = kinds.filter { $0 == kind.type }.count
            return count == 0 ? nil : "\(count) \(count == 1 ? kind.one : kind.many)"
        }
        let other = kinds.filter { type in !known.contains { $0.type == type } }.count
        if other > 0 { named.append("\(other) other \(other == 1 ? "part" : "parts")") }
        let list = named.count == 1
            ? named[0] : named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1]
        return "The server also sent \(list), which \(kinds.count == 1 ? "was" : "were") left out."
    }

    private enum ResultKind { case complete, inputRequired, unknown }

    /// Older servers send no `resultType`: absent means complete.
    private static func resultKind(_ result: [String: Any]) -> ResultKind {
        guard let type = result["resultType"] else { return .complete }
        switch type as? String {
        case "complete": return .complete
        case "input_required": return .inputRequired
        default: return .unknown
        }
    }

    static func readToolsPage(_ data: Data) -> MCPToolsPage? {
        guard let result = object(data)?["result"] as? [String: Any],
              resultKind(result) == .complete,
              let tools = result["tools"] as? [[String: Any]] else { return nil }
        let cursor = result["nextCursor"] as? String
        return MCPToolsPage(tools: tools, nextCursor: cursor?.isEmpty == false ? cursor : nil,
                            ttlMs: (result["ttlMs"] as? Int).flatMap { $0 >= 0 ? $0 : nil })
    }

    static func readInitialize(_ data: Data) -> MCPInitializeAnswer? {
        guard let result = object(data)?["result"] as? [String: Any] else { return nil }
        let capabilities = result["capabilities"] as? [String: Any] ?? [:]
        let capabilitiesJSON = (try? JSONSerialization.data(withJSONObject: capabilities,
                                                            options: .sortedKeys)) ?? Data("{}".utf8)
        return MCPInitializeAnswer(
            protocolVersion: result["protocolVersion"] as? String,
            capabilitiesJSON: capabilitiesJSON,
            instructions: MCPInitializeAnswer.keptInstructions(result["instructions"]))
    }

    /// A JSON-RPC error code in the app's words, as the end of a sentence
    /// "… did not run 'x': <meaning>."
    static func meaning(ofErrorCode code: Int?) -> String {
        switch code {
        case -32700: return "it could not read the request"
        case -32600: return "it did not accept the request"
        case -32601: return "it has no tool or method by that name"
        case -32602: return "it did not accept the arguments"
        case -32603: return "it had an internal error"
        case -32020: return "the request's headers did not match its body"
        case -32022: return "it has no protocol version in common with this app"
        case let other?: return "it answered with error code \(other)"
        case nil: return "it answered with an error"
        }
    }

    /// The code of a JSON-RPC `error`; nil when the answer is not one.
    static func errorCode(_ data: Data) -> Int? {
        (object(data)?["error"] as? [String: Any])?["code"] as? Int
    }

    /// The JSON-RPC message in an answer's body: the body itself, or the first response in it when
    /// it is framed as an event stream.
    static func message(contentType: String?, body: Data) -> Data {
        guard contentType?.lowercased().contains("text/event-stream") == true,
              let text = String(data: body, encoding: .utf8) else { return body }
        return SSEEventParser.firstJSONRPCResponse(in: SSEEventParser.parse(text)) ?? body
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// JSON `true` only: a plain `as? Bool` also accepts the number 1.
    private static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
}
