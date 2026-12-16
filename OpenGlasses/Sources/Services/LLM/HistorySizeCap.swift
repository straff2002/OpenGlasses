import Foundation

/// Keeps one message from swamping the model's conversation history.
///
/// # Why
///
/// A build 846 conversation report: the newest 34 messages of a thread held about 815,000
/// characters of plain text. The count-based compactor kept them whatever their size. ChatGPT's
/// request budget refused the turn that carried the text (`contextTooLarge(beforeTools)`), and on
/// every later turn left out every older exchange, because a budget that drops the oldest exchange
/// first has to drop everything before an oversized message to get past it: the model answered
/// with no conversation at all. The cascade then sent Gemini an 825 KB request. Nothing between a
/// producer (a pasted or dictated turn, a tool result, a restored thread) and the history bounded
/// the size of one message.
///
/// # The rule
///
/// Every text a message carries is held to `messageLimitBytes` of UTF-8 where it enters the
/// history, and again when a saved thread is restored into it. A longer text keeps its beginning
/// and its end with a marker between them that says how much was left out, so the model knows the
/// message was shortened and does not take the gap for the whole. Inline image data written out as
/// text (a `data:…;base64,` URL, an unparsed capture marker) is replaced by a placeholder first: it
/// is never readable as text, and its head and tail would be noise.
///
/// The cap works on the model's in-memory history only. The saved conversation keeps what was said.
/// Pure and table-tested.
enum HistorySizeCap {

    /// The most UTF-8 one text in history may hold: about 8k tokens of English. Measured in bytes
    /// because that is what the ChatGPT request budget counts (`RequestContextBudget`), so a capped
    /// message in a script that takes three bytes a character still fits beside the tool schemas.
    static let messageLimitBytes = 32_000

    /// A run of base64 this long after a `;base64,` or capture marker is image data, not words.
    static let inlineDataMinimumRun = 1_024

    static let inlineDataPlaceholder = "[image data left out]"

    /// Where a text sits in a message, for the counts-only diagnostics.
    enum Kind: String, Equatable {
        /// The message's whole content is one string (a user or assistant turn).
        case text
        /// A text block or text part inside a content array or Gemini `parts`.
        case textBlock
        /// A tool's result: a `role: tool` message, an Anthropic `tool_result`, a Gemini
        /// `functionResponse`.
        case toolResult
    }

    /// One text that was shortened: its message's role, where it sat, and its size before and after.
    struct Shortened: Equatable {
        let role: String
        let kind: Kind
        let originalCharacters: Int
        let keptCharacters: Int
    }

    /// The largest text in a history, for the conversation report: never its words.
    struct Largest: Equatable {
        let role: String
        let kind: Kind
        let characters: Int
        let bytes: Int
    }

    /// The role and kind as one log token from a fixed vocabulary, e.g. `user-text`.
    static func logDetail(role: String, kind: Kind) -> String {
        let known: Set<String> = ["user", "assistant", "tool", "function", "model", "system"]
        return (known.contains(role) ? role : "other") + "-" + kind.rawValue
    }

    // MARK: - One text

    /// The marker left where a text was cut.
    static func marker(omittedCharacters: Int) -> String {
        "\n\n[… \(omittedCharacters) characters left out here: this message was too long to keep whole …]\n\n"
    }

    /// `text` held to `limitBytes` of UTF-8, or nil when it already fits.
    static func shortenedText(_ text: String, limitBytes: Int = messageLimitBytes) -> String? {
        guard text.utf8.count > limitBytes else { return nil }
        let withoutImages = strippingInlineData(text)
        if withoutImages.utf8.count <= limitBytes { return withoutImages }
        return headAndTail(withoutImages, limitBytes: limitBytes)
    }

    /// The beginning (three quarters of the room) and the end (one quarter) of `text`, cut on
    /// character boundaries, with the marker between them. The whole stays within `limitBytes`.
    static func headAndTail(_ text: String, limitBytes: Int) -> String {
        let reserve = marker(omittedCharacters: text.count).utf8.count
        let room = max(0, limitBytes - reserve)
        let headRoom = room * 3 / 4
        let tailRoom = room - headRoom

        var headEnd = text.startIndex
        var headBytes = 0
        var headCharacters = 0
        for character in text {
            let size = character.utf8.count
            if headBytes + size > headRoom { break }
            headBytes += size
            headCharacters += 1
            headEnd = text.index(after: headEnd)
        }

        var tailStart = text.endIndex
        var tailBytes = 0
        var tailCharacters = 0
        while tailStart > headEnd {
            let previous = text.index(before: tailStart)
            let size = text[previous].utf8.count
            if tailBytes + size > tailRoom { break }
            tailBytes += size
            tailCharacters += 1
            tailStart = previous
        }

        let omitted = text.count - headCharacters - tailCharacters
        return String(text[..<headEnd]) + marker(omittedCharacters: omitted) + String(text[tailStart...])
    }

    /// `text` with every long run of inline base64 image data replaced by the placeholder,
    /// including the `data:…` prefix or capture marker that introduced it.
    static func strippingInlineData(_ text: String) -> String {
        let introducers = [";base64,", ToolResultImage.marker]
        guard introducers.contains(where: { text.contains($0) }) else { return text }
        var out = ""
        var cursor = text.startIndex
        while let found = nextIntroducer(in: text, from: cursor, introducers: introducers) {
            let runEnd = endOfBase64Run(in: text, from: found.upperBound)
            let runLength = text.utf8.distance(from: found.upperBound, to: runEnd)
            guard runLength >= inlineDataMinimumRun else {
                out += text[cursor..<found.upperBound]
                cursor = found.upperBound
                continue
            }
            // A data URL starts at its `data:` a few bytes back; a capture marker at itself.
            var start = found.lowerBound
            if text[found] == ";base64,",
               let scheme = text.range(of: "data:", options: .backwards,
                                       range: (text.unicodeScalars.index(found.lowerBound, offsetBy: -64,
                                                                         limitedBy: cursor) ?? cursor)..<found.lowerBound) {
                start = scheme.lowerBound
            }
            var end = runEnd
            // A capture marker closes with `]`; take it with the payload.
            if text[found] == ToolResultImage.marker, end < text.endIndex, text[end] == "]" {
                end = text.index(after: end)
            }
            out += text[cursor..<start]
            out += inlineDataPlaceholder
            cursor = end
        }
        out += text[cursor...]
        return out
    }

    private static func nextIntroducer(in text: String, from start: String.Index,
                                       introducers: [String]) -> Range<String.Index>? {
        introducers
            .compactMap { text.range(of: $0, range: start..<text.endIndex) }
            .min { $0.lowerBound < $1.lowerBound }
    }

    private static func endOfBase64Run(in text: String, from start: String.Index) -> String.Index {
        var index = start
        let utf8 = text.utf8
        while index < utf8.endIndex {
            let byte = utf8[index]
            let isBase64 = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
                || (byte >= 48 && byte <= 57) || byte == 43 || byte == 47 || byte == 61
            guard isBase64 else { break }
            index = utf8.index(after: index)
        }
        return index
    }

    // MARK: - Messages

    /// Every text `message` carries, in a fixed order, offered to `transform`, which returns its
    /// replacement or nil to leave it. Returns the rewritten message, or nil when nothing changed.
    /// Image blocks, tool calls, thinking blocks and Responses replay items are never visited.
    static func rewritingTexts(_ message: [String: Any],
                               _ transform: (_ kind: Kind, _ text: String) -> String?) -> [String: Any]? {
        let role = message["role"] as? String
        var out = message
        var changed = false

        if let text = message["content"] as? String {
            if let replacement = transform(role == "tool" ? .toolResult : .text, text) {
                out["content"] = replacement
                changed = true
            }
        } else if let blocks = message["content"] as? [[String: Any]] {
            var newBlocks = blocks
            for (i, block) in blocks.enumerated() {
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String, let replacement = transform(.textBlock, text) {
                        newBlocks[i]["text"] = replacement
                        changed = true
                    }
                case "tool_result":
                    if let text = block["content"] as? String {
                        if let replacement = transform(.toolResult, text) {
                            newBlocks[i]["content"] = replacement
                            changed = true
                        }
                    } else if let nested = block["content"] as? [[String: Any]] {
                        var newNested = nested
                        for (j, inner) in nested.enumerated() where inner["type"] as? String == "text" {
                            if let text = inner["text"] as? String, let replacement = transform(.toolResult, text) {
                                newNested[j]["text"] = replacement
                                changed = true
                            }
                        }
                        newBlocks[i]["content"] = newNested
                    }
                default:
                    break
                }
            }
            if changed { out["content"] = newBlocks }
        }

        // Gemini keeps its turns under `parts`: text parts, and a tool's result inside
        // `functionResponse.response` as `result` or `error`.
        if let parts = message["parts"] as? [[String: Any]] {
            var newParts = parts
            var partsChanged = false
            for (i, part) in parts.enumerated() {
                if let text = part["text"] as? String {
                    if let replacement = transform(.textBlock, text) {
                        newParts[i]["text"] = replacement
                        partsChanged = true
                    }
                } else if var call = part["functionResponse"] as? [String: Any],
                          var response = call["response"] as? [String: Any] {
                    var responseChanged = false
                    for key in ["result", "error"] {
                        if let text = response[key] as? String, let replacement = transform(.toolResult, text) {
                            response[key] = replacement
                            responseChanged = true
                        }
                    }
                    if responseChanged {
                        call["response"] = response
                        newParts[i]["functionResponse"] = call
                        partsChanged = true
                    }
                }
            }
            if partsChanged {
                out["parts"] = newParts
                changed = true
            }
        }
        return changed ? out : nil
    }

    /// Every text in `message`, in `rewritingTexts` order.
    static func texts(in message: [String: Any]) -> [(kind: Kind, text: String)] {
        var found: [(kind: Kind, text: String)] = []
        _ = rewritingTexts(message) { kind, text in
            found.append((kind, text))
            return nil
        }
        return found
    }

    /// `message` with every text held to `limitBytes`, and what was shortened.
    static func capped(_ message: [String: Any],
                       limitBytes: Int = messageLimitBytes) -> (message: [String: Any], shortened: [Shortened]) {
        let role = message["role"] as? String ?? "unknown"
        var shortened: [Shortened] = []
        let rewritten = rewritingTexts(message) { kind, text in
            guard let replacement = shortenedText(text, limitBytes: limitBytes) else { return nil }
            shortened.append(Shortened(role: role, kind: kind, originalCharacters: text.count,
                                       keptCharacters: replacement.count))
            return replacement
        }
        return (rewritten ?? message, shortened)
    }

    /// `history` with every text held to `limitBytes`, and what was shortened. A history with
    /// nothing over the limit comes back as it was.
    static func capped(_ history: [[String: Any]],
                       limitBytes: Int = messageLimitBytes) -> (history: [[String: Any]], shortened: [Shortened]) {
        // The common case, nothing over the limit, allocates nothing.
        guard history.contains(where: { message in
            texts(in: message).contains { $0.text.utf8.count > limitBytes }
        }) else { return (history, []) }
        var out = history
        var shortened: [Shortened] = []
        for (i, message) in history.enumerated() {
            let result = capped(message, limitBytes: limitBytes)
            if !result.shortened.isEmpty {
                out[i] = result.message
                shortened += result.shortened
            }
        }
        return (out, shortened)
    }

    /// The largest text in `history` by UTF-8 size, or nil when it holds none.
    static func largest(in history: [[String: Any]]) -> Largest? {
        var best: (role: String, kind: Kind, text: String, bytes: Int)?
        for message in history {
            let role = message["role"] as? String ?? "unknown"
            for (kind, text) in texts(in: message) {
                let bytes = text.utf8.count
                if bytes > (best?.bytes ?? -1) { best = (role, kind, text, bytes) }
            }
        }
        return best.map { Largest(role: $0.role, kind: $0.kind, characters: $0.text.count, bytes: $0.bytes) }
    }

    // MARK: - A request copy's ceiling

    /// The most estimated tokens a non-ChatGPT request copy's history may carry, from the model's
    /// window when the app knows it: half the input allowance `RequestContextBudget` would leave
    /// (the other half is for the system prompt and the tool schemas), never above
    /// `absoluteCeilingTokens`. ChatGPT has its own budget over the whole request.
    static func requestCeilingTokens(contextWindow: Int?) -> Int {
        let fromWindow = contextWindow.map {
            RequestContextBudget.Limit(context: $0, provenance: "historySizeCap").inputAllowance / 2
        } ?? unknownWindowCeilingTokens
        return max(minimumCeilingTokens, min(fromWindow, absoluteCeilingTokens))
    }

    /// About 256 KB of text: no turn needs more history than this, whatever the window.
    static let absoluteCeilingTokens = 64_000
    static let unknownWindowCeilingTokens = 32_000
    static let minimumCeilingTokens = 4_000
    /// A text is never shortened below this by the ceiling.
    static let ceilingFloorBytes = 2_000

    struct Fitted {
        let history: [[String: Any]]
        let shortened: [Shortened]
        let tokensBefore: Int
        let tokensAfter: Int
    }

    /// A request copy within `ceilingTokens`: while it is over, its largest text is halved (never
    /// below `ceilingFloorBytes`), wherever it sits, the current turn included. `APIHistoryBudget`
    /// drops older exchanges but never touches the current turn, which is how one oversized turn
    /// reached Gemini whole. Shortening is used rather than refusing: the turn still goes, with a
    /// marker where text was left out. A copy already within the ceiling comes back unchanged.
    static func fitting(_ history: [[String: Any]], ceilingTokens: Int) -> Fitted {
        let before = HistoryHygiene.estimatedTokens(history)
        var out = history
        var estimate = before
        var shortened: [Shortened] = []
        while estimate > ceilingTokens {
            // The largest text: message index, its ordinal within the message, size.
            var target: (message: Int, ordinal: Int, bytes: Int)?
            for (i, message) in out.enumerated() {
                for (ordinal, entry) in texts(in: message).enumerated() {
                    let bytes = entry.text.utf8.count
                    if bytes > (target?.bytes ?? -1) { target = (i, ordinal, bytes) }
                }
            }
            guard let target, target.bytes > ceilingFloorBytes else { break }
            let limit = max(ceilingFloorBytes, target.bytes / 2)
            let role = out[target.message]["role"] as? String ?? "unknown"
            var ordinal = 0
            let rewritten = rewritingTexts(out[target.message]) { kind, text in
                defer { ordinal += 1 }
                guard ordinal == target.ordinal,
                      let replacement = shortenedText(text, limitBytes: limit) else { return nil }
                shortened.append(Shortened(role: role, kind: kind, originalCharacters: text.count,
                                           keptCharacters: replacement.count))
                return replacement
            }
            guard let rewritten else { break }
            out[target.message] = rewritten
            estimate = HistoryHygiene.estimatedTokens(out)
        }
        return Fitted(history: out, shortened: shortened, tokensBefore: before, tokensAfter: estimate)
    }
}
