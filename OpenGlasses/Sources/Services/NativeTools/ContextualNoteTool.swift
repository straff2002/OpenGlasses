import Foundation

/// Contextual notes: saves notes auto-tagged with location, time, and optional camera context.
/// "Note: this restaurant has great ramen" → saves with GPS, timestamp, and place name.
struct ContextualNoteTool: NativeTool {
    let name = "contextual_note"
    let description = """
    Save a note with automatic location and time context. Actions: 'save' (create tagged note), \
    'search' (find notes by any words in them, their tags or their place, best match first), 'list' \
    (recent notes), 'delete' (remove one note; the user is asked to confirm), 'undo' (bring back a \
    note deleted in the last 7 days: the last one deleted, or the one 'query' describes). If several \
    notes fit a delete or undo, nothing changes and they are listed: ask the user which one, then \
    call again with its 'ref'. Never say a ref aloud.
    """

    let locationService: LocationService
    var store: ContextualNoteStore = .shared
    /// Ask the wearer to approve a delete, in words naming the one note. Absent → nothing is deleted.
    var confirm: (@MainActor (String) async -> ConfirmationOutcome)?

    /// Search results read out in full, up to `fullLength` characters; the rest are cut short.
    private static let fullResults = 3
    private static let fullLength = 500
    private static let shortLength = 60
    private static let listed = 5

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": ["type": "string", "description": "save, search, list, delete, or undo"],
                "content": ["type": "string", "description": "The note text (for save)"],
                "tags": ["type": "string", "description": "Comma-separated tags (for save, optional)"],
                "query": ["type": "string", "description": "Words from the note, its tags or its place (for search, delete and undo)"],
                "ref": ["type": "string", "description": "The ref of one listed note (for delete and undo)"],
            ],
            "required": ["action"],
        ]
    }

    func execute(args: [String: Any]) async throws -> String {
        let action = (args["action"] as? String ?? "list").lowercased()
        ActivityToolReporting.title("Didn't change your notes about places")

        switch action {
        case "save", "note", "remember":
            guard let content = args["content"] as? String, !content.isEmpty else {
                return "What should I note down?"
            }
            let tagsString = args["tags"] as? String ?? ""
            let tags = tagsString.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if await locationService.askIfNeeded() {
                _ = await locationService.awaitFix(timeout: LocationAsk.firstFixLimit)
            }
            let currentLoc = await MainActor.run { locationService.recentFix() }
            let locationContext = await MainActor.run { locationService.recentPlaceLabel }

            let note = ContextualNote(
                id: UUID().uuidString,
                content: content,
                tags: tags,
                latitude: currentLoc?.coordinate.latitude,
                longitude: currentLoc?.coordinate.longitude,
                locationName: locationContext,
                createdAt: Date()
            )
            store.save(note)
            ActivityToolReporting.title("Saved a note about where you are")

            var response = "Noted"
            if let loc = locationContext {
                response += " at \(loc)"
            }
            if !tags.isEmpty {
                response += " (tagged: \(tags.joined(separator: ", ")))"
            }
            return response + "."

        case "search", "find":
            ActivityToolReporting.noRow()
            let query = (args["query"] as? String ?? "").lowercased()
            if query.isEmpty {
                return "What should I search for in your notes?"
            }
            let results = store.search(query)
            if results.isEmpty {
                return "No notes found matching '\(query)'."
            }
            let list = results.prefix(Self.listed).enumerated().map { index, note in
                Self.line(note, length: index < Self.fullResults ? Self.fullLength : Self.shortLength)
            }.joined(separator: ". ")
            return "Found \(results.count) notes, best match first: \(list)"

        case "list", "recent":
            ActivityToolReporting.noRow()
            let notes = store.recent(10)
            if notes.isEmpty {
                return "No contextual notes saved yet."
            }
            let list = notes.prefix(5).map { note in
                var desc = "\(note.content.prefix(40))"
                if let loc = note.locationName { desc += " (at \(loc))" }
                desc += " — \(note.timeAgoString) ago"
                return desc
            }.joined(separator: ". ")
            return "\(notes.count) recent notes: \(list)"

        case "delete":
            return await delete(args)

        case "undo", "restore":
            return undo(args)

        default:
            return "Unknown action. Use: save, search, list, delete, or undo."
        }
    }

    // MARK: - Delete and undo

    private func delete(_ args: [String: Any]) async -> String {
        guard let request = Self.request(args) else {
            return "Which note should I delete? Give me a few words from it."
        }
        let matches = Self.resolve(request, in: store.all())
        guard let note = matches.first else {
            return "No note matches '\(request.words)' closely enough to delete. Nothing was deleted."
        }
        guard matches.count == 1 else { return Self.choices(matches, outcome: "nothing was deleted") }
        guard let confirm else {
            return "Deleting a note needs the user's confirmation, which isn't available right now. Nothing was deleted."
        }
        switch await confirm(Self.confirmationSummary(note)) {
        case .approved: break
        case .declined: return "Okay, I've kept it."
        case .busy: return ConfirmationOutcome.busyToolResult
        }
        guard store.delete(id: note.id) else { return "I couldn't delete that note. It may already be gone." }
        ActivityToolReporting.title("Deleted a note about a place")
        return "Deleted the note \(Self.quoted(note, length: Self.shortLength)). It can be brought back for 7 days."
    }

    private func undo(_ args: [String: Any]) -> String {
        let deleted = store.recentlyDeleted()
        guard let latest = deleted.first else { return "No note was deleted in the last 7 days." }
        let matches = Self.request(args).map { Self.resolve($0, in: deleted) } ?? [latest]
        guard let note = matches.first else {
            return "No note deleted in the last 7 days matches that. Nothing was brought back."
        }
        guard matches.count == 1 else { return Self.choices(matches, outcome: "nothing was brought back") }
        guard store.restore(id: note.id) else { return "I couldn't bring that note back." }
        ActivityToolReporting.title("Brought back a note about a place")
        return "Brought back the note \(Self.quoted(note, length: Self.shortLength))."
    }

    /// Which note a call names: a ref from an earlier list, or words.
    private struct Request {
        let ref: String?
        let words: String
    }

    private static func request(_ args: [String: Any]) -> Request? {
        func text(_ key: String) -> String {
            (args[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let ref = text("ref")
        let words = text("query").isEmpty ? text("content") : text("query")
        if ref.isEmpty && words.isEmpty { return nil }
        return Request(ref: ref.isEmpty ? nil : ref, words: words.isEmpty ? ref : words)
    }

    /// A ref that is given decides alone: when it fits nothing, the words are not tried instead.
    private static func resolve(_ request: Request, in notes: [ContextualNote]) -> [ContextualNote] {
        guard let ref = request.ref else { return PlaceNoteMatcher.candidates(request.words, in: notes) }
        return notes.filter { Self.ref($0) == ref.lowercased() }
    }

    static func ref(_ note: ContextualNote) -> String { String(note.id.prefix(8)).lowercased() }

    private static func choices(_ notes: [ContextualNote], outcome: String) -> String {
        let list = notes.prefix(listed).map { "[ref \(ref($0))] \(line($0, length: shortLength))" }
            .joined(separator: ". ")
        let more = notes.count > listed ? " And \(notes.count - listed) more." : ""
        return "\(notes.count) notes fit, so \(outcome). Ask the user which one they mean: \(list).\(more)"
    }

    /// The question the wearer is asked, with the note's own words.
    static func confirmationSummary(_ note: ContextualNote) -> String {
        let words = shortened(note.content, to: 120)
        guard let place = note.locationName, !place.isEmpty else {
            return String(localized: "Delete your note “\(words)”?")
        }
        return String(localized: "Delete your note “\(words)”, saved at \(place)?")
    }

    private static func line(_ note: ContextualNote, length: Int) -> String {
        var line = shortened(note.content, to: length)
        if let place = note.locationName { line += " (at \(place))" }
        return line + " — \(note.timeAgoString) ago"
    }

    private static func quoted(_ note: ContextualNote, length: Int) -> String {
        "“\(shortened(note.content, to: length))”"
    }

    private static func shortened(_ text: String, to length: Int) -> String {
        text.count > length ? text.prefix(length) + "…" : text
    }
}

// MARK: - Storage

struct ContextualNote: Codable, Identifiable {
    let id: String
    let content: String
    let tags: [String]
    let latitude: Double?
    let longitude: Double?
    let locationName: String?
    let createdAt: Date

    var timeAgoString: String {
        let seconds = Int(Date().timeIntervalSince(createdAt))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

/// A note the wearer deleted, kept for `ContextualNoteStore.undoWindow` so it can be brought back.
private struct DeletedContextualNote: Codable {
    let note: ContextualNote
    let deletedAt: Date
}

class ContextualNoteStore {
    static let shared = ContextualNoteStore()
    /// How long a deleted note can be brought back. After it the note is removed by the retention
    /// sweep (`RetentionTargetID.deletedPlaceNotes`), and is not offered even before that runs.
    static let undoWindow: TimeInterval = 7 * 86_400

    private let key = "contextualNotes"
    private let deletedKey = "contextualNotesDeleted"

    /// Injectable so an erasure test can seed and clear notes without touching the wearer's own
    /// preference domain.
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func all() -> [ContextualNote] { load([ContextualNote].self, key) ?? [] }

    func save(_ note: ContextualNote) {
        var notes = all()
        notes.append(note)
        persist(notes)
    }

    func recent(_ count: Int) -> [ContextualNote] {
        Array(all().sorted { $0.createdAt > $1.createdAt }.prefix(count))
    }

    /// Notes sharing any word with the query, best match first.
    func search(_ query: String) -> [ContextualNote] { PlaceNoteMatcher.search(query, in: all()) }

    // MARK: Delete and undo

    /// Deletes one note, keeping it for `undoWindow`. False when there is no such note or it could
    /// not be kept.
    func delete(id: String, now: Date = Date()) -> Bool {
        var notes = all()
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        let deleted = deletedNotes().filter { $0.note.id != id }
            + [DeletedContextualNote(note: notes.remove(at: index), deletedAt: now)]
        // Kept before it is removed, so an interruption leaves the note twice and never not at all.
        return persist(deleted, deletedKey) && persist(notes)
    }

    /// The notes that can still be brought back, last deleted first.
    func recentlyDeleted(now: Date = Date()) -> [ContextualNote] {
        deletedNotes().filter { now.timeIntervalSince($0.deletedAt) <= Self.undoWindow }
            .sorted { $0.deletedAt > $1.deletedAt }
            .map(\.note)
    }

    func restore(id: String, now: Date = Date()) -> Bool {
        guard let note = recentlyDeleted(now: now).first(where: { $0.id == id }) else { return false }
        guard persist(all().filter { $0.id != id } + [note]) else { return false }
        return persist(deletedNotes().filter { $0.note.id != id }, deletedKey)
    }

    /// Removes for good the notes deleted before `cutoff`; returns how many went.
    @discardableResult
    func purgeDeleted(before cutoff: Date) -> Int {
        let deleted = deletedNotes()
        let kept = deleted.filter { $0.deletedAt >= cutoff }
        guard kept.count != deleted.count, persist(kept, deletedKey) else { return 0 }
        return deleted.count - kept.count
    }

    // MARK: Erasure

    /// Removes for good every note that contains `query`, deleted ones that could still be brought
    /// back included. This is what erasing a person calls: it takes too many rather than too few,
    /// asks nothing and cannot be undone. A wearer's own delete is `delete(id:)`.
    func deleteMatching(_ query: String) -> Int {
        let q = query.lowercased()
        func holds(_ note: ContextualNote) -> Bool {
            note.content.lowercased().contains(q)
                || note.tags.contains { $0.lowercased().contains(q) }
                || (note.locationName?.lowercased().contains(q) ?? false)
        }
        let notes = all(), deleted = deletedNotes()
        let keptNotes = notes.filter { !holds($0) }
        let keptDeleted = deleted.filter { !holds($0.note) }
        if keptNotes.count != notes.count { persist(keptNotes) }
        if keptDeleted.count != deleted.count { persist(keptDeleted, deletedKey) }
        return (notes.count - keptNotes.count) + (deleted.count - keptDeleted.count)
    }

    // MARK: Preferences

    private func deletedNotes() -> [DeletedContextualNote] { load([DeletedContextualNote].self, deletedKey) ?? [] }

    private func load<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    @discardableResult
    private func persist<Value: Encodable>(_ value: Value, _ key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    @discardableResult
    private func persist(_ notes: [ContextualNote]) -> Bool { persist(notes, key) }
}
