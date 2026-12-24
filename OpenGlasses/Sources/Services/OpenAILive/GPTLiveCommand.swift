import Foundation

/// One message the app sends on the data channel. There is no `session.start`: the POST already
/// started the session.
enum GPTLiveCommand {
    /// How the model should behave from now on. Can interrupt speech in progress.
    case instructionsAppend(content: String, delegationID: String?, eventID: String)
    /// A quiet fact.
    case thinkingAppend(content: String, delegationID: String?, eventID: String)
    /// Something to be said, in the model's own words.
    case commentaryAppend(content: String, delegationID: String?, eventID: String)
    case mute(eventID: String)
    case unmute(eventID: String)
    case toolResult(callID: String, output: String, eventID: String)
    /// Lets the backend model carry on once its calls are answered.
    case continueBackend(eventID: String)
    /// Only the values given are changed.
    case updateBackend(instructions: String?, tools: [[String: Any]]?, model: String?, eventID: String)
    case close

    var json: [String: Any] {
        switch self {
        case .instructionsAppend(let content, let delegationID, let eventID):
            return Self.append("session.instructions.append", content, delegationID, eventID)
        case .thinkingAppend(let content, let delegationID, let eventID):
            return Self.append("session.thinking.append", content, delegationID, eventID)
        case .commentaryAppend(let content, let delegationID, let eventID):
            return Self.append("session.commentary.append", content, delegationID, eventID)
        case .mute(let eventID): return ["type": "session.input_audio.mute", "event_id": eventID]
        case .unmute(let eventID): return ["type": "session.input_audio.unmute", "event_id": eventID]
        case .toolResult(let callID, let output, let eventID):
            let item: [String: Any] = ["type": "function_call_output", "call_id": callID, "output": output]
            return ["type": "response.item.create", "event_id": eventID, "item": item]
        case .continueBackend(let eventID): return ["type": "response.create", "event_id": eventID]
        case .updateBackend(let instructions, let tools, let model, let eventID):
            var responses: [String: Any] = [:]
            if let instructions { responses["instructions"] = instructions }
            if let tools { responses["tools"] = tools }
            if let model { responses["model"] = model }
            let session: [String: Any] = ["delegation": ["responses": responses]]
            return ["type": "session.update", "event_id": eventID, "session": session]
        case .close: return ["type": "session.close"]
        }
    }

    /// `delegation_id` is required, and null means the whole session.
    private static func append(_ type: String, _ content: String, _ delegationID: String?,
                               _ eventID: String) -> [String: Any] {
        let delegation: Any = delegationID ?? NSNull()
        return ["type": type, "event_id": eventID, "delegation_id": delegation, "content": content]
    }
}

/// Splits text that is over the append limit, on line and sentence ends where there are any.
enum GPTLiveContextChunker {
    static let maxTokensPerAppend = 500

    /// Tokens are `GPTLiveTokens`' estimate.
    static func chunks(_ text: String, maxTokens: Int = maxTokensPerAppend) -> [String] {
        let limit = max(1, maxTokens)
        var chunks: [String] = []
        var current = ""
        func close() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current = ""
        }
        for piece in pieces(of: text) {
            if GPTLiveTokens.estimate(current + piece) > limit { close() }
            var rest = Substring(piece)
            // One sentence longer than the limit: break it at a word, or anywhere if it has none.
            while true {
                let head = GPTLiveTokens.prefix(of: rest, maxTokens: limit)
                guard head.endIndex < rest.endIndex else { break }
                let cut = head.lastIndex(where: \.isWhitespace).flatMap { $0 > head.startIndex ? $0 : nil }
                    ?? head.endIndex
                current = String(rest[..<cut])
                close()
                rest = rest[cut...]
            }
            current += rest
        }
        close()
        return chunks
    }

    /// Sentences and lines, each with the whitespace that follows it.
    private static func pieces(of text: String) -> [String] {
        var pieces: [String] = []
        var piece = ""
        var previous: Character = " "
        for character in text {
            piece.append(character)
            let endsSentence = character.isWhitespace && ".!?".contains(previous)
            if character.isNewline || endsSentence || "。！？".contains(character) {
                pieces.append(piece)
                piece = ""
            }
            previous = character
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }
}
