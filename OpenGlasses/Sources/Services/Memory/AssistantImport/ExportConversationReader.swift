import Foundation

/// One old conversation from an export, in one shape whichever assistant it came from (Plan NZ P2).
///
/// Held in process memory only, for the survey and its screen, and gone when the wearer leaves
/// the screen: never written to disk, never logged, never shown to a model (decision 1: old
/// conversations are not history).
struct ExportConversation: Equatable, Sendable, Identifiable {

    struct Turn: Equatable, Sendable {
        enum Role: String, Sendable {
            /// The person who held the conversation (ChatGPT `user`, Claude `human`).
            case wearer
            /// The old assistant's reply.
            case assistant
        }

        let role: Role
        /// The turn's text parts, joined by line breaks, at most
        /// `ExportConversationReader.Limits.turnCharacters` long. Empty when the conversation had
        /// already used its whole text allowance (`conversationCharacters`); the turn is kept so
        /// its role and time still count.
        let text: String
        let time: Date?
        /// Whether the text was cut to the limit or left out.
        let wasCut: Bool
    }

    /// The conversation's place in the export, from 0, across every conversations file in the
    /// order read. Stable for one reading of one file: a suggestion names its conversations by it,
    /// and P3 builds a tour or a project from the conversation it names.
    let id: Int
    /// The title as the export has it; empty when it had none.
    let title: String
    let created: Date?
    let updated: Date?
    /// The thread the wearer saw, in order. Tool output, system text and anything that is not
    /// text are not turns.
    let turns: [Turn]
    /// The conversation's own id in the export (ChatGPT `conversation_id`, Claude `uuid`), which
    /// stays the same from one export to the next (Plan NZ P6). A tour made or joined from it
    /// records it, so a later import knows the conversation is already in. Nil when the export
    /// gives none: such a conversation is never taken for one already in.
    var exportId: String? = nil

    /// The latest moment the export gives for this conversation: its update time, its last turn,
    /// or its creation, whichever is latest.
    var lastActivity: Date? {
        ([updated, created] + turns.map(\.time)).compactMap { $0 }.max()
    }
}

/// Reads every conversation out of a ChatGPT or Claude export into `ExportConversation`s (Plan NZ
/// P2), on the phone, with no model and no network, and writes nothing.
///
/// It reads the same layouts as `ExportArchiveReader`, from a zip or a folder, and shares its entry
/// handling (`Entries`, `conversationArray`) and its `Limits`: ChatGPT's `conversations.json` or
/// numbered `conversations-000.json`…; Claude's single zip, its conversations zip picked on its own, and the
/// zip or folder that holds every category's zip. Each conversations file is read within its limit,
/// parsed, reduced to the compact shape and let go before the next, so at most one file's JSON is
/// held at a time.
///
/// **ChatGPT** (seen in one real export, January 2026): a conversation is a tree (`mapping`). The
/// thread the wearer saw is the walk from `current_node` up through each `parent`, so a reply the
/// wearer regenerated away is never read. Without a usable `current_node`, the walk starts at the
/// message with the latest time. Only `text` and `multimodal_text` content is read, and of it only
/// the string parts; `user_editable_context` (custom instructions), code, tool output, browsing,
/// reasoning and every other type are skipped, as are system and tool messages and anything
/// marked hidden.
///
/// **Claude** (third-party descriptions, *not yet checked against a real export*): a conversation
/// is `chat_messages` in order, `sender` `human` or `assistant`, text from the `content` blocks of
/// type `text`, or the message's `text` when it has no `content`. Times are ISO 8601.
///
/// A conversation of neither shape is skipped and counted, never guessed at. A file that is not
/// the JSON it should be, or too large, is a named `FailureReason` for the whole reading, as in
/// `ExportArchiveReader`.
enum ExportConversationReader {

    typealias FailureReason = ExportArchiveReader.FailureReason

    struct Limits: Equatable, Sendable {
        /// The archive's own limits, shared with the memory reader.
        var archive = ExportArchiveReader.Limits.standard
        /// One turn's text: an itinerary reply for a week fits. Longer text is cut.
        var turnCharacters = 8_000
        /// One conversation's text in all; later turns keep their role and time but no text.
        var conversationCharacters = 80_000

        static let standard = Limits()
    }

    struct Reading: Equatable, Sendable {
        /// Whose export: from the conversations' shape, else from the export's other files. Nil
        /// when neither says.
        let kind: ExportArchiveReader.Kind?
        let conversations: [ExportConversation]
        /// Conversation objects of no shape this reader knows, skipped.
        let skipped: Int
        /// Turns whose text was cut or left out under the limits.
        let cutTurns: Int
    }

    // MARK: - Entry points

    /// Reads the export at `url`, a zip or a folder, where it is (mapped, not copied). Off the main
    /// thread: a file in iCloud Drive may have to download first. The caller holds any
    /// security-scoped access.
    static func read(fileAt url: URL, limits: Limits = .standard) -> Result<Reading, FailureReason> {
        read(ExportEntries.open(url), limits: limits)
    }

    static func read(data: Data, limits: Limits = .standard) -> Result<Reading, FailureReason> {
        read(ExportEntries.open(data), limits: limits)
    }

    static func read(_ opened: Result<any ExportEntrySource, FailureReason>,
                     limits: Limits = .standard) -> Result<Reading, FailureReason> {
        let source: any ExportEntrySource
        switch opened {
        case .failure(let reason): return logged(.failure(reason))
        case .success(let found): source = found
        }
        var builder = Builder(limits: limits)
        let entries = ExportArchiveReader.Entries(source.exportEntries)
        if let failure = collect(source, entries: entries, nested: false, into: &builder) {
            return logged(.failure(failure))
        }
        if !builder.sawConversations {
            // No conversations here: an export all the same when it is one by its other
            // files (a Claude memories zip, say), and named as P0 names it otherwise.
            if !entries.memoriesJSON.isEmpty || !entries.memoriesZips.isEmpty {
                return logged(.success(builder.reading(markerKind: .claude)))
            }
            if entries.chatGPTMarkers > 0 { return logged(.success(builder.reading(markerKind: .chatGPT))) }
            if entries.claudeMarkers > 0 { return logged(.success(builder.reading(markerKind: .claude))) }
            return logged(.failure(entries.manifests > 0 ? .manifestOnly : .unknownLayout))
        }
        let markerKind: ExportArchiveReader.Kind? = entries.chatGPTMarkers > 0
            ? .chatGPT : (entries.claudeMarkers > 0 ? .claude : nil)
        return logged(.success(builder.reading(markerKind: markerKind)))
    }

    private static func logged(_ result: Result<Reading, FailureReason>) -> Result<Reading, FailureReason> {
        switch result {
        case .success(let reading):
            PrivacyLog.transfer(.assistantImport, .conversationsRead,
                                operation: PrivacyToken(reading.kind?.rawValue ?? "unknown"),
                                count: reading.conversations.count, total: reading.skipped)
        case .failure(let reason):
            PrivacyLog.transfer(.assistantImport, .conversationsFailed, operation: PrivacyToken(reason.rawValue))
        }
        return result
    }

    // MARK: - Layouts

    /// Every conversations file of `source`, and of each conversations zip inside it (one level).
    private static func collect(_ source: any ExportEntrySource, entries: ExportArchiveReader.Entries,
                                nested: Bool, into builder: inout Builder) -> FailureReason? {
        let limits = builder.limits.archive
        for entry in entries.conversationsJSON {
            let room = limits.conversationTotalBytes - builder.bytes
            switch ExportArchiveReader.conversationArray(entry, in: source,
                                                         limit: min(limits.conversationEntryBytes, room)) {
            case .failure(let reason): return reason
            case .success(let file):
                builder.bytes += file.bytes
                builder.add(file.conversations)
            }
        }
        guard !nested else { return nil }
        for entry in entries.conversationsZips {
            let inner: Data
            switch source.contents(of: entry, limit: limits.nestedConversationZipBytes) {
            case .failure(let reason): return reason
            case .success(let data): inner = data
            }
            guard let innerZip = ZipArchiveReader(data: inner) else { return .unreadableEntry }
            let innerEntries = ExportArchiveReader.Entries(innerZip.exportEntries)
            if let failure = collect(innerZip, entries: innerEntries, nested: true, into: &builder) {
                return failure
            }
        }
        return nil
    }

    /// The conversations read so far, and what the limits did to them.
    private struct Builder {
        let limits: Limits
        var conversations: [ExportConversation] = []
        var skipped = 0
        var cutTurns = 0
        var bytes = 0
        var sawConversations = false
        var chatGPTShaped = 0
        var claudeShaped = 0

        init(limits: Limits) { self.limits = limits }

        mutating func add(_ array: [[String: Any]]) {
            sawConversations = true
            for object in array {
                let id = conversations.count
                if object["mapping"] is [String: Any] {
                    let read = ExportConversationReader.chatGPT(object, id: id, limits: limits)
                    conversations.append(read.conversation)
                    cutTurns += read.cut
                    chatGPTShaped += 1
                } else if object["chat_messages"] is [Any] {
                    let read = ExportConversationReader.claude(object, id: id, limits: limits)
                    conversations.append(read.conversation)
                    cutTurns += read.cut
                    claudeShaped += 1
                } else {
                    skipped += 1
                }
            }
        }

        func reading(markerKind: ExportArchiveReader.Kind?) -> Reading {
            let shapeKind: ExportArchiveReader.Kind? = chatGPTShaped == 0 && claudeShaped == 0
                ? nil : (chatGPTShaped >= claudeShaped ? .chatGPT : .claude)
            return Reading(kind: shapeKind ?? markerKind, conversations: conversations,
                           skipped: skipped, cutTurns: cutTurns)
        }
    }

    // MARK: - ChatGPT

    /// The content types whose string parts are what the wearer and the assistant wrote.
    static let chatGPTTextTypes: Set<String> = ["text", "multimodal_text"]

    private static func chatGPT(_ object: [String: Any], id: Int,
                                limits: Limits) -> (conversation: ExportConversation, cut: Int) {
        let mapping = object["mapping"] as? [String: Any] ?? [:]
        var turns = TurnBuilder(limits: limits)
        for nodeID in visiblePath(mapping, current: object["current_node"] as? String) {
            guard let node = mapping[nodeID] as? [String: Any],
                  let message = node["message"] as? [String: Any],
                  let role = chatGPTRole(message),
                  let content = message["content"] as? [String: Any],
                  let type = content["content_type"] as? String, chatGPTTextTypes.contains(type) else { continue }
            if let metadata = message["metadata"] as? [String: Any],
               metadata["is_visually_hidden_from_conversation"] as? Bool == true { continue }
            let parts = (content["parts"] as? [Any] ?? []).compactMap { $0 as? String }
            turns.append(role, text: parts.joined(separator: "\n"), time: seconds(message["create_time"]))
        }
        let conversation = ExportConversation(id: id, title: object["title"] as? String ?? "",
                                              created: seconds(object["create_time"]),
                                              updated: seconds(object["update_time"]),
                                              turns: turns.turns,
                                              exportId: ownId(object["conversation_id"]) ?? ownId(object["id"]))
        return (conversation, turns.cut)
    }

    /// An id as the export writes it: a string with something in it, one line, at most 200
    /// characters. Anything else is no id.
    static func ownId(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= 200, !text.contains(where: \.isNewline) else { return nil }
        return text
    }

    private static func chatGPTRole(_ message: [String: Any]) -> ExportConversation.Turn.Role? {
        switch (message["author"] as? [String: Any])?["role"] as? String {
        case "user": return .wearer
        case "assistant": return .assistant
        default: return nil
        }
    }

    /// The node ids from the root to `current`, following `parent` only (recent exports may leave
    /// `children` out). A missing or unknown `current` starts at the message with the latest time
    /// (ties: the greatest id), so the reading does not depend on dictionary order. A cycle stops
    /// the walk.
    static func visiblePath(_ mapping: [String: Any], current: String?) -> [String] {
        var start = current.flatMap { mapping[$0] is [String: Any] ? $0 : nil }
        if start == nil {
            var latest: (time: Double, id: String)?
            for (nodeID, value) in mapping {
                guard let node = value as? [String: Any], let message = node["message"] as? [String: Any],
                      let time = ExportArchiveReader.timestamp(message["create_time"]) else { continue }
                if let found = latest, (time, nodeID) <= (found.time, found.id) { continue }
                latest = (time, nodeID)
            }
            start = latest?.id
        }
        var path: [String] = []
        var seen = Set<String>()
        var next = start
        while let nodeID = next, seen.insert(nodeID).inserted, let node = mapping[nodeID] as? [String: Any] {
            path.append(nodeID)
            next = node["parent"] as? String
        }
        return path.reversed()
    }

    // MARK: - Claude

    private static func claude(_ object: [String: Any], id: Int,
                               limits: Limits) -> (conversation: ExportConversation, cut: Int) {
        var turns = TurnBuilder(limits: limits)
        for message in (object["chat_messages"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
            let role: ExportConversation.Turn.Role
            switch message["sender"] as? String {
            case "human": role = .wearer
            case "assistant": role = .assistant
            default: continue
            }
            let text: String
            if let blocks = message["content"] as? [Any] {
                // Only the text blocks: thinking, tool use and tool results are not what was said.
                text = blocks.compactMap { block -> String? in
                    guard let block = block as? [String: Any], block["type"] as? String == "text" else { return nil }
                    return block["text"] as? String
                }.joined(separator: "\n")
            } else {
                text = message["text"] as? String ?? ""
            }
            turns.append(role, text: text, time: isoDate(message["created_at"]))
        }
        let conversation = ExportConversation(id: id, title: object["name"] as? String ?? "",
                                              created: isoDate(object["created_at"]),
                                              updated: isoDate(object["updated_at"]),
                                              turns: turns.turns, exportId: ownId(object["uuid"]))
        return (conversation, turns.cut)
    }

    // MARK: - Turns and times

    /// Turns with the per-turn and per-conversation text limits applied. Empty text is no turn.
    private struct TurnBuilder {
        let limits: Limits
        var turns: [ExportConversation.Turn] = []
        var used = 0
        var cut = 0

        init(limits: Limits) { self.limits = limits }

        mutating func append(_ role: ExportConversation.Turn.Role, text raw: String, time: Date?) {
            // Hidden characters go here, before anything is counted or kept: a model is sent the text
            // without them, and the words it quotes back are looked for in this one.
            let trimmed = HiddenCharacters.removed(from: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let room = max(0, min(limits.turnCharacters, limits.conversationCharacters - used))
            let text = trimmed.count > room ? String(trimmed.prefix(room)) : trimmed
            let wasCut = text.count < trimmed.count
            used += text.count
            if wasCut { cut += 1 }
            turns.append(.init(role: role, text: text, time: time, wasCut: wasCut))
        }
    }

    /// A ChatGPT time: Unix seconds as a JSON number.
    static func seconds(_ value: Any?) -> Date? {
        guard let seconds = ExportArchiveReader.timestamp(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static let isoPattern = try? NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})?$"#)

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// A Claude time: ISO 8601 with any number of fractional digits and an optional zone (none
    /// is read as UTC). Anything else is nil.
    static func isoDate(_ value: Any?) -> Date? {
        guard let text = value as? String, let pattern = isoPattern,
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        let numbers = (1...6).compactMap { group($0).flatMap(Int.init) }
        guard numbers.count == 6 else { return nil }
        let components = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2],
                                        hour: numbers[3], minute: numbers[4], second: numbers[5])
        guard components.isValidDate(in: utc), var date = utc.date(from: components) else { return nil }
        if let fraction = group(7).flatMap({ Double("0" + $0) }) { date += fraction }
        if let zone = group(8), zone != "Z" {
            let digits = zone.dropFirst().filter(\.isNumber)
            guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else {
                return nil
            }
            let offset = TimeInterval(hours * 3_600 + minutes * 60)
            date -= zone.hasPrefix("-") ? -offset : offset
        }
        return date
    }
}
