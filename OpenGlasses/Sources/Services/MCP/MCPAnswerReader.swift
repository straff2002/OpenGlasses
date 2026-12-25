import Foundation

/// What a `tools/call` answer says.
enum MCPCallReading: Equatable {
    /// A result the tool did not mark as failed.
    case answered(text: String)
    /// `result.isError` is true. `text` may be empty.
    case toolFailed(text: String)
    /// A JSON-RPC `error` object: the server did not run the tool.
    case refused(code: Int?, message: String)
    /// Neither a result nor an error.
    case unreadable
}

/// One page of `tools/list`.
struct MCPToolsPage {
    let tools: [[String: Any]]
    /// What to send back for the next page; nil on the last one.
    let nextCursor: String?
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

    static let instructionsLimit = 16_384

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

        // MCP tools return a content array with text and image parts.
        let content = result["content"] as? [[String: Any]]
        let text = (content ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        if isTrue(result["isError"]) { return .toolFailed(text: text) }
        if content != nil { return .answered(text: text) }

        // Fallback: serialize the result.
        if let resultData = try? JSONSerialization.data(withJSONObject: result, options: .prettyPrinted) {
            return .answered(text: String(data: resultData, encoding: .utf8) ?? "Got result from MCP tool.")
        }
        return .answered(text: "Tool executed successfully.")
    }

    static func readToolsPage(_ data: Data) -> MCPToolsPage? {
        guard let result = object(data)?["result"] as? [String: Any],
              let tools = result["tools"] as? [[String: Any]] else { return nil }
        let cursor = result["nextCursor"] as? String
        return MCPToolsPage(tools: tools, nextCursor: cursor?.isEmpty == false ? cursor : nil)
    }

    static func readInitialize(_ data: Data) -> MCPInitializeAnswer? {
        guard let result = object(data)?["result"] as? [String: Any] else { return nil }
        let capabilities = result["capabilities"] as? [String: Any] ?? [:]
        let capabilitiesJSON = (try? JSONSerialization.data(withJSONObject: capabilities,
                                                            options: .sortedKeys)) ?? Data("{}".utf8)
        let instructions = (result["instructions"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MCPInitializeAnswer(
            protocolVersion: result["protocolVersion"] as? String,
            capabilitiesJSON: capabilitiesJSON,
            instructions: instructions.isEmpty
                ? nil : String(instructions.prefix(MCPInitializeAnswer.instructionsLimit)))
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
        case let other?: return "it answered with error code \(other)"
        case nil: return "it answered with an error"
        }
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// JSON `true` only: a plain `as? Bool` also accepts the number 1.
    private static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
}
