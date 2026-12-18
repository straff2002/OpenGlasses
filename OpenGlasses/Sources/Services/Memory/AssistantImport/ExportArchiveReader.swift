import Foundation

/// Reads a ChatGPT or Claude account export, on the phone, into candidate lines and a count of
/// conversations (Plan NZ § The inputs, B and C). No model, no network, nothing written to disk.
///
/// **The Claude layouts are third-party descriptions, not yet checked against a real export; the
/// ChatGPT one is seen in one real export (January 2026).** So the reader recognises a layout
/// from its entry names (and, where those do not settle it, the shape of the first
/// conversation), reads only the entries it needs through `ZipArchiveReader` with a size
/// limit, ignores every field it does not use, and returns a named `FailureReason` for anything it
/// does not recognise, never a guess.
///
/// What it takes from each:
/// - **ChatGPT** (`conversations.json`, or `conversations-000.json`… beside a manifest): the
///   custom instructions (`user_editable_context` messages' `user_profile` and
///   `user_instructions`), the newest version of each only, and the number of conversations. The saved-memory list is not in this export; the pasted list is its route.
/// - **Claude, one zip** (`conversations.json`, `users.json`, `projects.json`, `memories.json`):
///   the memory file's `conversations_memory` prose and each `memory_files[].content`, read like a
///   pasted list, and the number of conversations.
/// - **Claude, one zip per category** (`memories-000.zip`, `conversations-000.zip`, …): the
///   memories zip, picked on its own or inside the zip that holds them all. A conversations zip on
///   its own is answered with `conversationsOnlyMemoryElsewhere`.
///
/// Old conversations are counted and nothing more (decision 1). Their text is never kept.
enum ExportArchiveReader {

    enum Kind: String, Sendable {
        case chatGPT, claude
    }

    enum Layout: String, Sendable {
        /// ChatGPT, one `conversations.json`.
        case chatGPTSingleFile
        /// ChatGPT, numbered `conversations-000.json`… files.
        case chatGPTNumberedFiles
        /// Claude, everything in one zip.
        case claudeSingleZip
        /// Claude, the memories zip of an export split by category.
        case claudeMemoriesZip
    }

    /// Why a file could not be read as an export. P1 words each one; none is ever shown as-is.
    enum FailureReason: String, Error, CaseIterable, Sendable {
        /// Not a zip, or one `ZipArchiveReader` refuses (damaged, encrypted, ZIP64).
        case notAZip
        /// The file could not be opened.
        case unreadableFile
        /// A zip, but not a layout this reader knows.
        case unknownLayout
        /// Only the export's list of its files. The memory is in the file named memories.
        case manifestOnly
        /// Claude conversations without the memory file. The memory is in the file named memories.
        case conversationsOnlyMemoryElsewhere
        /// An entry the reader needs is larger than its limit.
        case entryTooLarge
        /// An entry the reader needs could not be decompressed.
        case unreadableEntry
        /// An entry the reader needs is not the JSON it should be.
        case malformedJSON
    }

    /// Size limits, in uncompressed bytes.
    struct Limits: Equatable, Sendable {
        /// One memory file.
        var memoryEntryBytes = 8 * 1_024 * 1_024
        /// One conversations file.
        var conversationEntryBytes = 256 * 1_024 * 1_024
        /// Every conversations file of a numbered set, together.
        var conversationTotalBytes = 512 * 1_024 * 1_024
        /// A zip inside the export's zip.
        var nestedZipBytes = 64 * 1_024 * 1_024
        /// A conversations zip inside the export's zip (Claude's split layout), read for the
        /// survey (P2). Its conversations files count toward `conversationTotalBytes` as well.
        var nestedConversationZipBytes = 512 * 1_024 * 1_024

        static let standard = Limits()
    }

    struct Reading: Equatable, Sendable {
        let kind: Kind
        let layout: Layout
        let candidates: [ImportCandidate]
        /// Candidates past the per-import limit (decision 5).
        let leftOut: Int
        /// How many conversations the export holds; nil when they were not in this file or could
        /// not be counted within the limits.
        let conversationCount: Int?
    }

    /// The categories custom instructions are filed under. They are fact keys, like any key the
    /// assistant writes, not interface text.
    static let profileCategory = "about you"
    static let instructionsCategory = "how you like answers"

    // MARK: - Entry points

    /// Reads the export at `url` where it is (mapped, not copied). The caller holds any
    /// security-scoped access.
    static func read(fileAt url: URL, limits: Limits = .standard) -> Result<Reading, FailureReason> {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            return logged(.failure(.unreadableFile))
        }
        return read(data: data, limits: limits)
    }

    static func read(data: Data, limits: Limits = .standard) -> Result<Reading, FailureReason> {
        let scanned = scan(data, limits: limits, nested: false)
        switch scanned {
        case .failure(let reason):
            return logged(.failure(reason))
        case .success(let found):
            let parsed = PastedMemoryParser.parse(found.pieces)
            return logged(.success(Reading(kind: found.kind, layout: found.layout,
                                           candidates: parsed.candidates, leftOut: parsed.leftOut,
                                           conversationCount: found.conversationCount)))
        }
    }

    private static func logged(_ result: Result<Reading, FailureReason>) -> Result<Reading, FailureReason> {
        switch result {
        case .success(let reading):
            PrivacyLog.transfer(.assistantImport, .imported,
                                operation: PrivacyToken(reading.layout.rawValue),
                                count: reading.candidates.count, total: reading.conversationCount)
        case .failure(let reason):
            PrivacyLog.transfer(.assistantImport, .fileFailed, operation: PrivacyToken(reason.rawValue))
        }
        return result
    }

    // MARK: - Recognition

    /// What one archive yielded before the pieces are parsed.
    private struct Scan {
        let kind: Kind
        let layout: Layout
        let pieces: [PastedMemoryParser.Piece]
        let conversationCount: Int?
    }

    /// The archive's entries by role, from their file names. Folders, dot-files and the
    /// `__MACOSX` copies an unzip-and-rezip leaves behind are not entries of the export.
    /// Shared with `ExportConversationReader`, which reads the conversations of the same layouts.
    struct Entries {
        var memoriesJSON: [ZipArchiveReader.EntryMetadata] = []
        var conversationsJSON: [ZipArchiveReader.EntryMetadata] = []
        var memoriesZips: [ZipArchiveReader.EntryMetadata] = []
        var conversationsZips: [ZipArchiveReader.EntryMetadata] = []
        var claudeMarkers = 0
        var chatGPTMarkers = 0
        var manifests = 0
        var numberedConversations = false

        init(_ metadata: [ZipArchiveReader.EntryMetadata]) {
            for entry in metadata.sorted(by: { $0.name < $1.name }) {
                let name = entry.name
                guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/"),
                      !name.contains("/__MACOSX/") else { continue }
                let base = (name as NSString).lastPathComponent.lowercased()
                guard !base.hasPrefix(".") else { continue }
                if base == "memories.json" || Self.isNumbered(base, stem: "memories", ext: "json") {
                    memoriesJSON.append(entry)
                } else if base == "conversations.json" {
                    conversationsJSON.append(entry)
                } else if Self.isNumbered(base, stem: "conversations", ext: "json") {
                    conversationsJSON.append(entry)
                    numberedConversations = true
                } else if base == "memories.zip" || Self.isNumbered(base, stem: "memories", ext: "zip") {
                    memoriesZips.append(entry)
                } else if base == "conversations.zip" || Self.isNumbered(base, stem: "conversations", ext: "zip") {
                    conversationsZips.append(entry)
                } else if ["users.json", "projects.json"].contains(base) {
                    claudeMarkers += 1
                } else if ["chat.html", "user.json", "message_feedback.json",
                           "shared_conversations.json", "model_comparisons.json"].contains(base) {
                    chatGPTMarkers += 1
                } else if base.contains("manifest") {
                    manifests += 1
                }
            }
        }

        /// `stem-NNN.ext`, one to six digits.
        static func isNumbered(_ base: String, stem: String, ext: String) -> Bool {
            let prefix = stem + "-"
            let suffix = "." + ext
            guard base.hasPrefix(prefix), base.hasSuffix(suffix),
                  base.count > prefix.count + suffix.count else { return false }
            let digits = base.dropFirst(prefix.count).dropLast(suffix.count)
            return (1...6).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }

    private static func scan(_ data: Data, limits: Limits, nested: Bool) -> Result<Scan, FailureReason> {
        guard let zip = ZipArchiveReader(data: data) else { return .failure(.notAZip) }
        let entries = Entries(zip.entryMetadata)

        if !entries.memoriesJSON.isEmpty {
            return readClaudeMemories(zip, entries: entries, limits: limits, nested: nested)
        }
        if !entries.memoriesZips.isEmpty, !nested {
            return readNestedMemories(zip, entries: entries, limits: limits)
        }
        if !entries.conversationsJSON.isEmpty {
            return readConversationsOnly(zip, entries: entries, limits: limits)
        }
        if !entries.conversationsZips.isEmpty { return .failure(.conversationsOnlyMemoryElsewhere) }
        if entries.manifests > 0 { return .failure(.manifestOnly) }
        return .failure(.unknownLayout)
    }

    // MARK: - Claude

    private static func readClaudeMemories(_ zip: ZipArchiveReader, entries: Entries, limits: Limits,
                                           nested: Bool) -> Result<Scan, FailureReason> {
        var pieces: [PastedMemoryParser.Piece] = []
        for entry in entries.memoriesJSON {
            switch json(entry, in: zip, limit: limits.memoryEntryBytes) {
            case .failure(let reason): return .failure(reason)
            case .success(let object):
                guard let memories = memoryObjects(object) else { return .failure(.malformedJSON) }
                pieces += memories.flatMap(claudeMemoryPieces)
            }
        }
        // The count is a courtesy: conversations too large to count do not stop the memory.
        let count = entries.conversationsJSON.isEmpty
            ? nil
            : countConversations(entries.conversationsJSON, in: zip, limits: limits)
        let single = !nested && (entries.claudeMarkers > 0 || !entries.conversationsJSON.isEmpty)
        return .success(Scan(kind: .claude, layout: single ? .claudeSingleZip : .claudeMemoriesZip,
                             pieces: pieces, conversationCount: count))
    }

    /// The memories zip inside the zip that holds every category.
    private static func readNestedMemories(_ zip: ZipArchiveReader, entries: Entries,
                                           limits: Limits) -> Result<Scan, FailureReason> {
        var pieces: [PastedMemoryParser.Piece] = []
        for entry in entries.memoriesZips {
            guard entry.uncompressedSize <= limits.nestedZipBytes else { return .failure(.entryTooLarge) }
            guard let inner = zip.entryData(named: entry.name,
                                            maximumUncompressedSize: limits.nestedZipBytes) else {
                return .failure(.unreadableEntry)
            }
            switch scan(inner, limits: limits, nested: true) {
            case .failure(let reason): return .failure(reason)
            case .success(let found):
                guard found.kind == .claude else { return .failure(.unknownLayout) }
                pieces += found.pieces
            }
        }
        return .success(Scan(kind: .claude, layout: .claudeMemoriesZip, pieces: pieces,
                             conversationCount: nil))
    }

    /// One memory object's text: the prose the old assistant wrote about the wearer, then each
    /// memory file, filed under the file's name.
    private static func claudeMemoryPieces(_ memory: [String: Any]) -> [PastedMemoryParser.Piece] {
        var pieces: [PastedMemoryParser.Piece] = []
        if let prose = memory["conversations_memory"] as? String, !prose.isEmpty {
            pieces.append(.init(text: prose, source: .claudeMemory))
        }
        for file in (memory["memory_files"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
            guard let content = file["content"] as? String, !content.isEmpty else { continue }
            let path = file["path"] as? String ?? ""
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            pieces.append(.init(text: content, source: .claudeMemory,
                                category: name.isEmpty ? nil : name))
        }
        return pieces
    }

    /// The memory file holds an array of memory objects; a single object, or one wrapped in
    /// `memories`, is read the same way.
    private static func memoryObjects(_ object: Any) -> [[String: Any]]? {
        if let array = object as? [Any] { return array.compactMap { $0 as? [String: Any] } }
        if let dictionary = object as? [String: Any] {
            if let wrapped = dictionary["memories"] as? [Any] {
                return wrapped.compactMap { $0 as? [String: Any] }
            }
            return [dictionary]
        }
        return nil
    }

    // MARK: - Conversations

    /// Conversations without a memory file: a ChatGPT export, an old Claude zip from an account
    /// with no memory, or a Claude conversations zip that was picked instead of the memories one.
    private static func readConversationsOnly(_ zip: ZipArchiveReader, entries: Entries,
                                              limits: Limits) -> Result<Scan, FailureReason> {
        let total = entries.conversationsJSON.reduce(0) { $0 + $1.uncompressedSize }
        var kind: Kind?
        if entries.chatGPTMarkers > 0 { kind = .chatGPT } else if entries.claudeMarkers > 0 { kind = .claude }

        var conversations: [[String: Any]] = []
        if kind != .claude {
            // ChatGPT keeps its custom instructions inside the conversations, so every file is read.
            guard total <= limits.conversationTotalBytes else { return .failure(.entryTooLarge) }
            for entry in entries.conversationsJSON {
                switch conversationArray(entry, in: zip, limit: limits.conversationEntryBytes) {
                case .failure(let reason): return .failure(reason)
                case .success(let array):
                    conversations += array
                }
            }
            if kind == nil { kind = shape(of: conversations) }
        }

        switch kind {
        case .chatGPT:
            let layout: Layout = entries.numberedConversations || entries.conversationsJSON.count > 1
                ? .chatGPTNumberedFiles : .chatGPTSingleFile
            return .success(Scan(kind: .chatGPT, layout: layout,
                                 pieces: customInstructionPieces(conversations),
                                 conversationCount: conversations.count))
        case .claude where entries.claudeMarkers > 0:
            // The single-zip layout from an account with no memory: recognised, nothing to bring.
            return .success(Scan(kind: .claude, layout: .claudeSingleZip, pieces: [],
                                 conversationCount: countConversations(entries.conversationsJSON,
                                                                       in: zip, limits: limits)))
        case .claude:
            return .failure(.conversationsOnlyMemoryElsewhere)
        case nil:
            return .failure(.unknownLayout)
        }
    }

    /// A conversation with a `mapping` is ChatGPT's; one with `chat_messages` is Claude's.
    private static func shape(of conversations: [[String: Any]]) -> Kind? {
        guard let first = conversations.first else { return nil }
        if first["mapping"] != nil { return .chatGPT }
        if first["chat_messages"] != nil { return .claude }
        return nil
    }

    /// The custom instructions as they stand now: for each field (`user_profile`,
    /// `user_instructions`), the wearer's words from the newest conversation that carries any, so at
    /// most one profile piece and one instructions piece.
    ///
    /// ChatGPT copies the custom instructions into every conversation they applied to, as they read
    /// at the time. One real export (January 2026) held nine versions across its conversations, so
    /// keeping every distinct text brought back wording the wearer had long since replaced. Newest
    /// is by the conversation's `create_time` (seconds), then `update_time`; a conversation with
    /// neither counts as the oldest, and of two equally new the later in the file wins. A field
    /// that is empty in a newer conversation (that export had some in the middle of its timeline)
    /// does not blank an older one that says something; each field is chosen on its own. Nodes are
    /// read in key order so the result does not depend on dictionary order; `children` is never
    /// needed.
    private static func customInstructionPieces(_ conversations: [[String: Any]]) -> [PastedMemoryParser.Piece] {
        var profile: (time: Double, text: String)?
        var instructions: (time: Double, text: String)?
        func newer(_ current: (time: Double, text: String)?, _ time: Double, _ text: String?)
            -> (time: Double, text: String)? {
            guard let text else { return current }
            guard let current else { return (time, text) }
            return time >= current.time ? (time, text) : current
        }
        for conversation in conversations {
            guard let mapping = conversation["mapping"] as? [String: Any] else { continue }
            let time = timestamp(conversation["create_time"]) ?? timestamp(conversation["update_time"])
                ?? -Double.infinity
            for nodeID in mapping.keys.sorted() {
                guard let node = mapping[nodeID] as? [String: Any],
                      let message = node["message"] as? [String: Any],
                      let content = message["content"] as? [String: Any],
                      content["content_type"] as? String == "user_editable_context" else { continue }
                profile = newer(profile, time, wearersWords(content["user_profile"]))
                instructions = newer(instructions, time, wearersWords(content["user_instructions"]))
            }
        }
        var pieces: [PastedMemoryParser.Piece] = []
        if let profile {
            pieces.append(.init(text: profile.text, source: .chatGPTCustomInstructions, category: profileCategory))
        }
        if let instructions {
            pieces.append(.init(text: instructions.text, source: .chatGPTCustomInstructions,
                                category: instructionsCategory))
        }
        return pieces
    }

    /// A conversation's time in seconds: a JSON number, or nil.
    static func timestamp(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let seconds = number.doubleValue
        return seconds.isFinite ? seconds : nil
    }

    /// The wearer's own words in a custom-instruction field. ChatGPT wraps them in a fenced block
    /// after its own framing text; when there is a fence, only what is inside it is the wearer's.
    /// The fence is seen in one real ChatGPT export (January 2026).
    static func wearersWords(_ field: Any?) -> String? {
        guard let text = field as? String else { return nil }
        let words: String
        if let open = text.range(of: "```"),
           let close = text.range(of: "```", options: .backwards),
           open.upperBound <= close.lowerBound {
            words = String(text[open.upperBound..<close.lowerBound])
        } else {
            words = text
        }
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// How many conversations, or nil when a file is too large or not the expected JSON.
    private static func countConversations(_ files: [ZipArchiveReader.EntryMetadata], in zip: ZipArchiveReader,
                                           limits: Limits) -> Int? {
        let total = files.reduce(0) { $0 + $1.uncompressedSize }
        guard total <= limits.conversationTotalBytes else { return nil }
        var count = 0
        for entry in files {
            guard case .success(let array) = conversationArray(entry, in: zip,
                                                               limit: limits.conversationEntryBytes) else {
                return nil
            }
            count += array.count
        }
        return count
    }

    /// A conversations file: an array of conversation objects, or one wrapped in `conversations`.
    static func conversationArray(_ entry: ZipArchiveReader.EntryMetadata, in zip: ZipArchiveReader,
                                  limit: Int) -> Result<[[String: Any]], FailureReason> {
        switch json(entry, in: zip, limit: limit) {
        case .failure(let reason):
            return .failure(reason)
        case .success(let object):
            if let array = object as? [Any] { return .success(array.compactMap { $0 as? [String: Any] }) }
            if let wrapped = (object as? [String: Any])?["conversations"] as? [Any] {
                return .success(wrapped.compactMap { $0 as? [String: Any] })
            }
            return .failure(.malformedJSON)
        }
    }

    // MARK: - Entries

    /// One entry, streamed out within `limit`, parsed as JSON.
    static func json(_ entry: ZipArchiveReader.EntryMetadata, in zip: ZipArchiveReader,
                     limit: Int) -> Result<Any, FailureReason> {
        guard entry.uncompressedSize <= limit else { return .failure(.entryTooLarge) }
        guard let data = zip.entryData(named: entry.name, maximumUncompressedSize: limit) else {
            return .failure(.unreadableEntry)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return .failure(.malformedJSON)
        }
        return .success(object)
    }
}
