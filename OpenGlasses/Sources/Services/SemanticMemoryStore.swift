import Foundation
import NaturalLanguage
import SQLite3

/// Semantic memory store — the app's persistent user memory (the live `userMemory` instance).
///
/// Supersedes an earlier flat key-value JSON store (whose `user_memories.json` it still migrates on
/// first run via `migrateFromLegacyJSONIfNeeded`). Upgrades over that flat store:
/// - SQLite backing with full history (nothing is truly deleted — tombstoned)
/// - On-device NLEmbedding vectors for semantic search (NLEmbedding, iOS 13+)
/// - Topics auto-detected from content (health, work, people, places, preferences…)
/// - Timestamps on every entry; optional expiry
/// - Agent diary: separate append-only log of agent observations
///
/// Public API mirrors the legacy key-value store it replaced, so all call sites work unchanged.
/// New capabilities exposed via `semanticSearch()`, `relevantContext()`,
/// `writeDiary()`, and `readDiary()`.
@MainActor
class SemanticMemoryStore: ObservableObject {

    // MARK: - Types

    struct MemoryEntry: Identifiable {
        let id: String
        let keyName: String
        let value: String
        let topic: String
        let namespace: String  // "global" or personaId
        let createdAt: Date
        let expiresAt: Date?
        /// Where the fact came from (Plan GG). `legacyUnknown` for a row written before the column
        /// existed — never guessed.
        var origin: MemoryOrigin = .legacyUnknown
        /// The conversation thread (or other source) the fact was taken from, when known.
        var sourceRef: String? = nil
    }

    struct DiaryEntry: Identifiable {
        let id: String
        let text: String
        let createdAt: Date
    }

    struct SearchResult {
        let keyName: String
        let value: String
        let topic: String
        let namespace: String
        let createdAt: Date
        let similarity: Float
    }

    // MARK: - Published (legacy key-value compat — in-memory caches)

    @Published var memories: [String: String] = [:]
    @Published var personaMemories: [String: String] = [:]
    @Published var gatewayMemories: [String] = []

    /// Last-write time per key, kept alongside the key→value caches and refreshed with them, so
    /// the prompt render can order by recency without a second store read (Plan FI).
    private var globalWrittenAt: [String: Date] = [:]
    private var personaWrittenAt: [String: Date] = [:]

    // MARK: - Configuration

    var activePersonaId: String? {
        didSet {
            if oldValue != activePersonaId { refreshPersonaCache() }
        }
    }

    /// The active persona is a tour in use (Plan OK P3): its facts are the trip's, and a reply's
    /// tags say whether each fact is for the trip or for everything.
    var isTripActive = false

    /// Whether a namespace is a tour's, in use or not. Set by the app, which knows its personas.
    var isTrip: (String) -> Bool = { _ in false }

    weak var openClawBridge: OpenClawBridge?

    private(set) var turnsSinceLastNudge = 0
    let nudgeInterval = 8

    // MARK: - Private

    /// False when the database did not open, so nothing the wearer saved can be read this launch
    /// (Plan FC P3).
    ///
    /// Without this, an unreadable store and an empty one are the same observation — both leave
    /// every cache empty — and the wearer whose facts have vanished is told there is nothing saved.
    /// Read by `renderedContext(query:enabled:now:)` only when a render came back empty, so it
    /// costs nothing on the path that works.
    private(set) var isStorageAvailable = true

    private var db: OpaquePointer?
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let docsDir: URL
    /// Storage caps, in characters of key + value summed across a namespace (Plan FI).
    ///
    /// These bound what the store *keeps on disk*, not what reaches a prompt: prompt injection is
    /// bounded separately by `maxMemoryLines` entries per section and `maxValueChars` per value,
    /// so raising these does not grow the prompt budget. When a write pushes a namespace past its
    /// cap, the least-recently-written rows are evicted first (see `trim`).
    let maxGlobalChars: Int
    let maxPersonaChars: Int
    private let maxGatewayResults = 10

    /// Routed through the shared [[Embedder]] seam (sentence model preferred over the old word-average,
    /// and the transformer `NLContextualEmbedding` when enabled) instead of a raw `NLEmbedding`. Stored
    /// vectors carry a version stamp ([[EmbeddingVersion]]) so a model change re-embeds on access.
    ///
    /// **Stays on the Latin model for every script (Plan JY P1, deliberately).** Memories don't take
    /// a script model the way documents do: a memory is a sentence or two, too short for
    /// `DocumentLanguageProfile` to settle a script (it wants 20 weighted letters); one search ranks
    /// every memory in a single list, and two models' cosines live on different scales (measured:
    /// Latin 0.81–0.93, CJK 0.48–0.86), so a list mixing them would rank by model, not by meaning;
    /// and the lazy re-embed path re-stamps a mismatched vector with this one embedder. Per-row
    /// models would need all three changed together. Lexical recall is unaffected.
    private let embedder = Embedder()

    /// Clock for write stamps. Injectable so eviction-order tests control recency without sleeping.
    private let now: () -> Date

    // MARK: - Init

    /// `directory` is injectable so tests can point at a temp folder instead of the app's documents;
    /// the caps and the clock are injectable so eviction can be tested at a small scale.
    init(directory: URL? = nil,
         maxGlobalChars: Int = 20_000,
         maxPersonaChars: Int = 10_000,
         now: @escaping () -> Date = Date.init) {
        docsDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.maxGlobalChars = maxGlobalChars
        self.maxPersonaChars = maxPersonaChars
        self.now = now
        openDatabase()
        createTables()
        migrateFromLegacyJSONIfNeeded()
        refreshGlobalCache()
        // W03.3: pin the at-rest class and keep the database out of backups. Applied after the
        // schema and migration writes so SQLite's `-wal`/`-shm` siblings exist to be covered too,
        // and idempotent, so a database already on a device is migrated by being opened.
        StoreProtection.applyDatabase(at: dbURL)
        PrivacyLog.store(.semanticMemory, .opened, scope: .global, count: memories.count)
    }

    deinit { sqlite3_close(db) }

    // MARK: - Public API (legacy key-value compatible)

    /// Returns false when the fact was not kept — the write did not reach the database, or the
    /// fact alone is larger than its namespace's storage cap. Callers at a tool/spoken boundary
    /// should say so rather than claim the fact was saved.
    ///
    /// `origin` records where the fact came from (Plan GG); a direct call is the wearer's own
    /// request unless the caller says otherwise. An inferred write of a fact the wearer asked to
    /// forget is dropped — and still returns true, because nothing failed: it was declined.
    ///
    /// Every write goes through `MemoryWriteGate` first (Plan LN): a fact the gate declines is not
    /// saved and returns true — declined, like a tombstoned one, not failed. Use
    /// `storeFact(_:value:origin:sourceRef:global:turnReadUntrustedOutput:confirmedByWearer:)` to
    /// learn which.
    @discardableResult
    func remember(_ key: String, value: String, origin: MemoryOrigin = .toldMe,
                  sourceRef: String? = nil) -> Bool {
        storeFact(key, value: value, origin: origin, sourceRef: sourceRef, global: false) != .failed
    }

    @discardableResult
    func rememberGlobal(_ key: String, value: String, origin: MemoryOrigin = .toldMe,
                        sourceRef: String? = nil) -> Bool {
        storeFact(key, value: value, origin: origin, sourceRef: sourceRef, global: true) != .failed
    }

    /// What one gated fact write did (Plan LN).
    enum FactWriteOutcome: Equatable {
        /// Saved, or already saved with this value.
        case saved
        /// The write gate would not keep it; nothing was written.
        case declined(MemoryWritePolicy.Decision)
        /// The write did not reach the database, or could never fit its namespace.
        case failed
    }

    /// The gated write behind `remember` / `rememberGlobal` / the reply's tags.
    ///
    /// `turnReadUntrustedOutput` is whether the turn this write came from ran a tool whose output
    /// is untrusted (`AttemptToolLedger.readUntrustedOutput`): an inferred fact from such a turn is
    /// dropped. A fact the gate keeps "local only" — the wearer's own sensitive fact, asked for —
    /// is saved and never pushed to the gateway.
    ///
    /// A captured scene (`fromScan`) is the wearer's own deliberate record, like a note or a
    /// document, and is out of the gate's scope (Plan LN, out of scope); it is still never pushed
    /// to the gateway when its words would make it local only.
    ///
    /// `confirmedByWearer` is the wearer's tick on an import review row (Plan NZ decision 3),
    /// passed straight to the gate, which honours it only for origin `.imported`.
    func storeFact(_ key: String, value: String, origin: MemoryOrigin, sourceRef: String? = nil,
                   global: Bool, turnReadUntrustedOutput: Bool = false,
                   confirmedByWearer: Bool = false) -> FactWriteOutcome {
        let k = normalise(key)
        guard !k.isEmpty, !value.isEmpty else { return .failed }
        let onTrip = isTripActive && activePersonaId != nil
        let everything = global || (onTrip && origin.isAddOnOrImport)
        let namespace = everything ? "global" : (activePersonaId ?? "global")
        let isGlobal = namespace == "global"
        let decision = MemoryWriteGate.decide(key: key, value: value, origin: origin,
                                              destination: .memory,
                                              turnReadUntrustedOutput: turnReadUntrustedOutput,
                                              confirmedByWearer: confirmedByWearer)
        if origin != .fromScan, let category = decision.declinedCategory {
            PrivacyLog.store(.semanticMemory, .declined, scope: isGlobal ? .global : .persona,
                             detail: PrivacyToken(category.rawValue))
            return .declined(decision)
        }
        if (isGlobal ? memories[k] : personaMemories[k]) == value { return .saved }
        let outcome = write(key: k, value: value, namespace: namespace,
                            maxChars: isGlobal ? maxGlobalChars : maxPersonaChars,
                            origin: origin, sourceRef: sourceRef,
                            // A trip's fact stays on this phone (Plan OK P3): the gateway would hand
                            // it back in every conversation, and can't be made to let it go.
                            syncsToGateway: decision == .keep && (isGlobal || !onTrip))
        return outcome == .failed ? .failed : .saved
    }

    /// One fact from a reply's tag. During a trip `TripMemoryScope` settles where it goes; at any
    /// other time the tag does. Returns where it was kept, for the line that says so.
    ///
    /// `keptForEverything` is the keys kept for everything, and not for the trip, before this reply's
    /// own forgets ran.
    private func storeTagged(_ key: String, value: String, global: Bool, said: TripMemoryScope?,
                             keptForEverything: Set<String>, origin: MemoryOrigin, sourceRef: String?,
                             readUntrustedOutput: Bool) -> (outcome: FactWriteOutcome, scope: TripMemoryScope) {
        var scope: TripMemoryScope = global ? .everything : .trip
        let k = normalise(key)
        if isTripActive {
            scope = TripMemoryScope.decide(tagged: scope, said: said, key: key, value: value, origin: origin,
                                           keptForEverythingOnly: keptForEverything.contains(k))
        }
        let outcome = storeFact(key, value: value, origin: origin, sourceRef: sourceRef,
                                global: scope == .everything, turnReadUntrustedOutput: readUntrustedOutput)
        // Now kept for everything: the trip's older copy would answer first.
        if isTripActive, outcome == .saved, scope == .everything, personaMemories[k] != nil,
           let trip = activePersonaId {
            forget(key: k, namespace: trip)
        }
        return (outcome, scope)
    }

    /// How many saved facts this store has offered to the gateway since it opened — whether or not
    /// a gateway was connected to take them. Lets a test see that a local-only fact never is.
    private(set) var gatewayPushesOffered = 0

    /// What one write did. `suppressed` is a forgotten fact the assistant tried to learn again
    /// on its own (Plan GG decision 2) — not a failure, and not saved.
    private enum WriteOutcome { case saved, suppressed, failed }

    /// The shared write path: size check, upsert, evict to fit, then log and sync.
    ///
    /// A fact that could never fit its namespace's cap on its own is refused *before* the upsert,
    /// so it neither overwrites an earlier value for the same key nor evicts anything to make room
    /// it could not use.
    private func write(key k: String, value: String, namespace ns: String, maxChars: Int,
                       origin: MemoryOrigin, sourceRef: String?,
                       syncsToGateway: Bool = true) -> WriteOutcome {
        let scope: PrivacyLog.StoreScope = ns == "global" ? .global : .persona
        // Plan GG tombstones: the wearer forgot this fact. Only the wearer saying it again brings
        // it back; the assistant inferring it again does not.
        if isTombstoned(key: k, value: value) {
            guard origin == .toldMe else {
                PrivacyLog.store(.semanticMemory, .writeFailed, scope: scope,
                                 detail: PrivacyToken("tombstoned"))
                return .suppressed
            }
            clearTombstone(key: k, value: value)
        }
        guard k.count + value.count <= maxChars else {
            PrivacyLog.store(.semanticMemory, .writeFailed, scope: scope,
                             characters: value.count, detail: PrivacyToken("overCap"))
            return .failed
        }
        guard upsert(key: k, value: value, namespace: ns, origin: origin, sourceRef: sourceRef) else {
            PrivacyLog.store(.semanticMemory, .writeFailed, scope: scope)
            return .failed
        }
        guard trim(namespace: ns, maxChars: maxChars, keeping: k) else {
            PrivacyLog.store(.semanticMemory, .writeFailed, scope: scope,
                             characters: value.count, detail: PrivacyToken("overCap"))
            return .failed
        }
        PrivacyLog.store(.semanticMemory, .recordWritten, scope: scope, characters: value.count,
                         detail: syncsToGateway ? nil : PrivacyToken("localOnly"))
        if syncsToGateway {
            gatewayPushesOffered += 1
            pushToGateway(key: k, value: value)
        }
        return .saved
    }

    @discardableResult
    func forget(_ key: String) -> Bool {
        let k = normalise(key)
        let ok: Bool
        // During a trip a fact may be in either place, and "forget that" means the one there is.
        let onlyForEverything = isTripActive && personaMemories[k] == nil && memories[k] != nil
        if let pid = activePersonaId, !onlyForEverything {
            ok = deleteMemory(key: k, namespace: pid)
            refreshPersonaCache()
        } else {
            ok = deleteMemory(key: k, namespace: "global")
            refreshGlobalCache()
        }
        return ok
    }

    /// Delete one fact from one namespace, whichever persona is active. The subject erasure and
    /// the per-fact forget both need this: `forget(_:)` only ever reaches the active namespace.
    @discardableResult
    func forget(key: String, namespace: String) -> Bool {
        let ok = deleteMemory(key: normalise(key), namespace: namespace)
        if namespace == "global" { refreshGlobalCache() } else { refreshPersonaCache() }
        return ok
    }

    // MARK: - Per-fact access (Plan GG)

    /// Every live fact in every namespace — shared and each persona's. For the wearer's own Memory
    /// screen; prompt assembly and the model's tools keep their own namespace scoping.
    func allEntries() -> [MemoryEntry] {
        fetchAllMemories(namespace: nil)
    }

    /// One namespace's facts, newest first. A tour's own are the trip's memory (Plan OK P3).
    func entries(namespace: String) -> [MemoryEntry] {
        fetchAllMemories(namespace: namespace).sorted { ($1.createdAt, $0.id) < ($0.createdAt, $1.id) }
    }

    /// Let go of everything kept for one trip, or with a tour that is being removed. Returns how
    /// many facts went. Never the shared facts.
    ///
    /// No tombstone is left: the wearer is done with the trip, not saying these must not be learned
    /// again, and the next hotel may well have a room 412.
    @discardableResult
    func forgetAll(namespace: String) -> Int {
        guard !namespace.isEmpty, namespace != "global" else { return 0 }
        for row in fetchAllMemories(namespace: namespace) { dropGatewayEcho(key: row.keyName, value: row.value) }
        guard run("DELETE FROM memories WHERE namespace = ?", [.text(namespace)]) else { return 0 }
        let removed = Int(sqlite3_changes(db))
        refreshPersonaCache()
        PrivacyLog.store(.semanticMemory, .cleared, scope: .persona, count: removed)
        return removed
    }

    /// One fact by its row id (`"<namespace>:<key>"`).
    func entry(id: String) -> MemoryEntry? {
        fetchAllMemories(namespace: nil).first { $0.id == id }
    }

    /// Facts in any namespace whose key or value mentions `token`, case-insensitively.
    func entries(mentioning token: String) -> [MemoryEntry] {
        let needle = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return fetchAllMemories(namespace: nil).filter {
            $0.keyName.lowercased().contains(needle) || $0.value.lowercased().contains(needle)
        }
    }

    /// Forget one fact as the wearer asked: delete the row (its embedding is in the same row),
    /// drop any gateway echo of it from the prompt cache, and leave a content-free tombstone so the
    /// assistant does not learn it again on its own. Returns whether the row is gone.
    @discardableResult
    func forgetFact(entryID: String) -> Bool {
        guard let found = entry(id: entryID) else { return true }
        tombstone(key: found.keyName, value: found.value)
        dropGatewayEcho(key: found.keyName, value: found.value)
        forget(key: found.keyName, namespace: found.namespace)
        return entry(id: entryID) == nil
    }

    /// Take one import back (Plan NZ): delete exactly the rows that import wrote, origin
    /// `.imported` with `sourceRef` `import:<id>`, in any namespace, and drop any gateway echo of
    /// them. Returns how many rows went.
    ///
    /// No tombstone is left. This is an undo of something the wearer did a moment ago, not the
    /// wearer saying "forget this": a tombstone would stop the wearer telling the assistant the
    /// same fact later, and would make a corrected re-import show its rows as forgotten. A fact
    /// with the same key written by any other origin, or by another import, is not touched; and
    /// an imported row the wearer since corrected carries origin `.toldMe`, so it stays as theirs.
    @discardableResult
    func removeImport(id: String) -> Int {
        guard !id.isEmpty else { return 0 }
        let ref = "import:\(id)"
        let rows = fetchAllMemories(namespace: nil).filter { $0.origin == .imported && $0.sourceRef == ref }
        for row in rows { dropGatewayEcho(key: row.keyName, value: row.value) }
        guard run("DELETE FROM memories WHERE origin = ? AND source_ref = ?",
                  [.optionalText(MemoryOrigin.imported.storageValue), .text(ref)]) else { return 0 }
        let removed = Int(sqlite3_changes(db))
        refreshGlobalCache()
        refreshPersonaCache()
        PrivacyLog.store(.semanticMemory, .importRemoved, count: removed)
        return removed
    }

    /// Replace a fact's value in place — same key, same namespace — re-embedded, and marked as the
    /// wearer's own word. The old value is not kept anywhere.
    @discardableResult
    func correct(entryID: String, newValue: String) -> Bool {
        let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let found = entry(id: entryID) else { return false }
        dropGatewayEcho(key: found.keyName, value: found.value)
        let cap = found.namespace == "global" ? maxGlobalChars : maxPersonaChars
        // The wearer's own edit on the phone is kept as they typed it, but goes to the gateway only
        // when the gate would keep it there too (Plan LN decision 1).
        // A trip's fact is never sent (Plan OK P3).
        let syncs = !isTrip(found.namespace)
            && MemoryWriteGate.decide(key: found.keyName, value: value, origin: .toldMe,
                                      destination: .memory) == .keep
        return write(key: found.keyName, value: value, namespace: found.namespace, maxChars: cap,
                     origin: .toldMe, sourceRef: nil, syncsToGateway: syncs) == .saved
    }

    func diaryEntry(id: String) -> DiaryEntry? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, text, created_at FROM diary WHERE id = ?", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return DiaryEntry(id: String(cString: sqlite3_column_text(stmt, 0)),
                          text: String(cString: sqlite3_column_text(stmt, 1)),
                          createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)))
    }

    /// Delete one diary observation (and the embedding stored with it).
    @discardableResult
    func deleteDiary(id: String) -> Bool {
        run("DELETE FROM diary WHERE id = ?", [.text(id)])
        return diaryEntry(id: id) == nil
    }

    @discardableResult
    func correctDiary(id: String, text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, diaryEntry(id: id) != nil,
              run("UPDATE diary SET text = ?, embedding = NULL, embedding_version = NULL WHERE id = ?",
                  [.text(trimmed), .text(id)]) else { return false }
        if let vec = embed(trimmed) { writeDiaryEmbedding(id: id, vec: vec) }
        return true
    }

    // MARK: - Tombstones (Plan GG decision 2)

    func isTombstoned(key: String, value: String) -> Bool {
        isTombstoned(digest: MemoryTombstone.digest(key, value))
    }

    private func isTombstoned(digest: String) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM forgotten WHERE digest = ?", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, digest, -1, SQLITE_TRANSIENT)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func tombstone(key: String, value: String) {
        run("INSERT OR REPLACE INTO forgotten (digest, created_at) VALUES (?, ?)",
            [.text(MemoryTombstone.digest(key, value)), .real(now().timeIntervalSince1970)])
    }

    private func clearTombstone(key: String, value: String) {
        run("DELETE FROM forgotten WHERE digest = ?", [.text(MemoryTombstone.digest(key, value))])
    }

    /// The gateway hands back what this store pushed as `"key: value"`. A forgotten or corrected
    /// fact's echo must not keep reaching the prompt through that cache.
    private func dropGatewayEcho(key: String, value: String) {
        let echo = MemoryTombstone.digest(key, value)
        gatewayMemories.removeAll { Self.gatewayLineDigest($0) == echo }
    }

    private static func gatewayLineDigest(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        return MemoryTombstone.digest(String(line[..<colon]), String(line[line.index(after: colon)...]))
    }

    func recall(_ key: String) -> String? {
        let k = normalise(key)
        return personaMemories[k] ?? memories[k]
    }

    func clearAll() {
        memories.removeAll()
        personaMemories.removeAll()
        globalWrittenAt.removeAll()
        personaWrittenAt.removeAll()
        exec("DELETE FROM memories")
        exec("DELETE FROM diary")
        exec("DELETE FROM forgotten")
        PrivacyLog.store(.semanticMemory, .cleared)
    }

    /// W03.3 — delete the rows whose own `expires_at` has passed. Returns how many went.
    ///
    /// The store has promised expiry since it was written, but it kept that promise by *skipping*
    /// expired rows on read: the row stayed on the disk, in the WAL, and in every backup, and a
    /// query that forgot the guard would have found it again. This is the promise kept properly.
    @discardableResult
    func purgeExpired(now: Date = Date()) -> Int {
        run("DELETE FROM memories WHERE expires_at IS NOT NULL AND expires_at < ?",
            [.real(now.timeIntervalSince1970)])
        let removed = Int(sqlite3_changes(db))
        if removed > 0 {
            refreshGlobalCache()
            refreshPersonaCache()
            PrivacyLog.store(.semanticMemory, .evicted, count: removed)
        }
        return removed
    }

    /// W03.3 — delete memories older than `cutoff`. Driven by the wearer's history retention
    /// setting, which is off unless they turned it on.
    @discardableResult
    func purge(olderThan cutoff: Date) -> Int {
        run("DELETE FROM memories WHERE created_at < ?", [.real(cutoff.timeIntervalSince1970)])
        let removed = Int(sqlite3_changes(db))
        if removed > 0 {
            refreshGlobalCache()
            refreshPersonaCache()
            PrivacyLog.store(.semanticMemory, .evicted, count: removed)
        }
        return removed
    }

    func clearPersonaMemories() {
        guard let pid = activePersonaId else { return }
        personaMemories.removeAll()
        personaWrittenAt.removeAll()
        run("DELETE FROM memories WHERE namespace = ?", [.text(pid)])
        PrivacyLog.store(.semanticMemory, .cleared, scope: .persona)
    }

    // MARK: - System Prompt Context

    func systemPromptContext() -> String? {
        systemPromptContext(query: nil)
    }

    /// BK P2 — bound the memory block so it can't silently balloon the prompt past the on-device
    /// budget as the store grows. Every branch is capped: at most `maxMemoryLines` entries per
    /// section (the semantic-hit path was already limited to 8; these caps extend the same
    /// discipline to the recent-first global fallback, persona, and gateway paths, which previously
    /// dumped the *entire* store), and each value is clamped to `maxValueChars`. Where no semantic
    /// ranking applies, the kept entries are the most recently written (see `recentFirst`).
    static let maxMemoryLines = 8
    static let maxValueChars = 300

    private static func clampValue(_ value: String) -> String {
        guard value.count > maxValueChars else { return value }
        return String(value.prefix(maxValueChars)) + "…"
    }

    /// Returns a formatted memory context for injection into the system prompt.
    /// When `query` is provided, global memories are filtered to the most relevant
    /// via semantic search, keeping token usage lean.
    func systemPromptContext(query: String? = nil) -> String? {
        render(query: query).text
    }

    /// The rendered block plus the measurement of it (Plan FC P3).
    ///
    /// Counted here rather than re-derived by a caller from the returned string: the caps and the
    /// clamp are applied in `render`, and a second parse of the finished text could only guess at
    /// what was dropped before it was written.
    struct Rendered {
        /// Exactly what `systemPromptContext(query:)` returns, byte for byte.
        let text: String?
        /// Entries held across every section, whether or not this render used them.
        let stored: Int
        /// Entries retrieval offered to rendering, before the per-section cap.
        let retrieved: Int
        /// Entries that reached `text`.
        let included: Int
        /// Values written in `text` that were cut to `maxValueChars`.
        let clampedValues: Int
    }

    /// The memory block for a prompt, with the diagnostic counts that describe it.
    ///
    /// `enabled` is the wearer's memory switch, passed in rather than read here so the store stays
    /// free of `Config` and so "off" is reported as `disabled` instead of arriving at the backend
    /// as the same `nil` that "nothing saved" produces. Retrieval is untouched: `query` is what the
    /// caller already passed, ranking and caps are unchanged, and nothing here reads the store a
    /// second time.
    func renderedContext(query: String? = nil,
                         enabled: Bool = true,
                         now: Date = Date()) -> (text: String?, snapshot: MemoryContextSnapshot) {
        guard enabled else { return (nil, .disabled(at: now)) }

        let rendered = render(query: query)
        guard let text = rendered.text else {
            // Order matters: a store that failed to open still renders gateway memory, which lives
            // in memory rather than in the database. Only an empty *result* can be attributed to
            // unreadable storage, and only then when storage is in fact unreadable.
            if !isStorageAvailable { return (nil, .unavailable(.storageUnreadable, at: now)) }
            return (nil, .empty(at: now, stored: rendered.stored))
        }

        return (text, MemoryContextSnapshot(
            availability: .available,
            stored: rendered.stored,
            retrieved: rendered.retrieved,
            included: rendered.included,
            renderedCharacters: text.count,
            truncation: .init(droppedEntries: rendered.retrieved - rendered.included,
                              clampedValues: rendered.clampedValues),
            assembledAt: now,
            freshness: .perTurn))
    }

    private func render(query: String? = nil) -> Rendered {
        let hasGlobal = !memories.isEmpty
        let hasPersona = !personaMemories.isEmpty
        let hasGateway = !gatewayMemories.isEmpty
        let stored = memories.count + personaMemories.count + gatewayMemories.count
        // A trip with nothing kept still says so: the tags' instructions travel with this block, and
        // the first thing worth keeping on a trip is said before anything has been.
        guard hasGlobal || hasPersona || hasGateway || (isTripActive && isStorageAvailable) else {
            return Rendered(text: nil, stored: stored, retrieved: 0, included: 0, clampedValues: 0)
        }

        var sections: [String] = []
        var retrieved = 0
        var included = 0
        var clamped = 0

        /// Clamp and count in one place, so a clamped value can never be written without being
        /// counted.
        func clampValue(_ value: String) -> String {
            let result = Self.clampValue(value)
            if result != value { clamped += 1 }
            return result
        }

        if hasGlobal {
            let pairs: [(String, String)]
            if let q = query, !q.isEmpty, embedder.isAvailable {
                let results = semanticSearch(query: q, limit: Self.maxMemoryLines, namespace: "global")
                pairs = results.isEmpty
                    ? Self.recentFirst(memories, writtenAt: globalWrittenAt)
                    : results.map { ($0.keyName, $0.value) }
            } else {
                // No query / embedder unavailable / retrieval off: previously dumped the whole
                // store. Clamp to the same cap so a large global store can't overflow the budget,
                // keeping the most recently written facts rather than the alphabetically first.
                pairs = Self.recentFirst(memories, writtenAt: globalWrittenAt)
            }
            let kept = pairs.prefix(Self.maxMemoryLines)
            retrieved += pairs.count
            included += kept.count
            let lines = kept.map { "- \($0.0): \(clampValue($0.1))" }
            sections.append("SHARED MEMORY (facts about the user; use one only when it changes the answer):\n\(lines.joined(separator: "\n"))")
        }

        if hasPersona, let pid = activePersonaId {
            let sorted = Self.recentFirst(personaMemories, writtenAt: personaWrittenAt)
            let kept = sorted.prefix(Self.maxMemoryLines)
            retrieved += sorted.count
            included += kept.count
            let lines = kept.map { "- \($0.key): \(clampValue($0.value))" }
            let title = isTripActive ? "TRIP MEMORY (kept for this trip only)" : "PERSONA MEMORY (\(pid))"
            sections.append("\(title):\n\(lines.joined(separator: "\n"))")
        } else if isTripActive {
            sections.append("TRIP MEMORY (kept for this trip only): nothing yet.")
        }

        if hasGateway {
            let kept = gatewayMemories.prefix(Self.maxMemoryLines)
            retrieved += gatewayMemories.count
            included += kept.count
            let lines = kept.map { "- \(clampValue($0))" }
            sections.append("GATEWAY MEMORY (other devices):\n\(lines.joined(separator: "\n"))")
        }

        // Saved scans can include instructions printed in the physical world. Memory is
        // reference data even when injected automatically rather than returned by a tool.
        return Rendered(text: PromptInjectionPolicy.wrap(toolName: "saved_memory",
                                                       content: sections.joined(separator: "\n\n")),
                        stored: stored,
                        retrieved: retrieved,
                        included: included,
                        clampedValues: clamped)
    }

    /// Entries newest-written first; ties (and keys with no recorded time) broken by key ascending,
    /// so the order never depends on dictionary iteration.
    private static func recentFirst(_ entries: [String: String],
                                    writtenAt: [String: Date]) -> [(key: String, value: String)] {
        entries.map { (key: $0.key, value: $0.value) }.sorted { a, b in
            let ta = writtenAt[a.key] ?? .distantPast
            let tb = writtenAt[b.key] ?? .distantPast
            if ta != tb { return ta > tb }
            return a.key < b.key
        }
    }

    // MARK: - Semantic Search (new)

    /// Whether a query can be ranked by embeddings here; when false, `render` uses recency.
    var isSemanticRankingAvailable: Bool { embedder.isAvailable }

    /// Search memories by meaning. Falls back to keyword scoring if no embedding model.
    /// `namespace: nil` searches EVERY namespace — including other personas' scoped memory —
    /// so callers at a chat boundary must pass an explicit scope (see the `namespaces:` overload).
    func semanticSearch(query: String, limit: Int = 5, namespace: String? = nil) -> [SearchResult] {
        scoreSearch(query: query, limit: limit, rows: fetchAllMemories(namespace: namespace))
    }

    /// Search memories restricted to an explicit set of namespaces (project scope, Plan AN).
    /// A scoped chat passes `["global", activePersonaId]` so it sees shared memory plus its own
    /// persona, but never another persona's remembered facts.
    func semanticSearch(query: String, limit: Int = 5, namespaces: [String]) -> [SearchResult] {
        scoreSearch(query: query, limit: limit, rows: fetchAllMemories(namespaces: namespaces))
    }

    private func scoreSearch(query: String, limit: Int, rows: [MemoryEntry]) -> [SearchResult] {
        let queryVec = embed(query)
        let current = embedder.version

        let scored: [(MemoryEntry, Float)] = rows.map { row in
            if let qv = queryVec, let stored = fetchEmbedding(key: row.keyName, namespace: row.namespace) {
                // Re-embed a memory left by an older model (or unstamped legacy word-average) and
                // persist the result, so memory recall self-heals after a model swap.
                let vec: [Float]?
                switch EmbeddingMigrationPolicy.action(stored: EmbeddingVersion(tag: stored.version), current: current) {
                case .reuse:
                    vec = stored.vec
                case .reembed:
                    if let fresh = embed("\(row.keyName) \(row.value)") {
                        writeMemoryEmbedding(id: row.id, vec: fresh)
                        vec = fresh
                    } else { vec = nil }
                }
                if let v = vec { return (row, cosineSimilarity(qv, v)) }
            }
            // Keyword fallback
            let text = "\(row.keyName) \(row.value)".lowercased()
            let words = query.lowercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            let hits = words.filter { text.contains($0) }.count
            return (row, Float(hits) / Float(max(words.count, 1)))
        }

        return scored
            .filter { $0.1 > 0.05 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { SearchResult(keyName: $0.0.keyName, value: $0.0.value, topic: $0.0.topic,
                                namespace: $0.0.namespace, createdAt: $0.0.createdAt, similarity: $0.1) }
    }

    // MARK: - Agent Diary (new)

    func writeDiary(_ text: String) {
        guard !text.isEmpty else { return }
        let id = UUID().uuidString
        let now = Date().timeIntervalSince1970
        run("INSERT INTO diary (id, text, created_at) VALUES (?, ?, ?)",
            [.text(id), .text(text), .real(now)])
        // Store embedding (+ version stamp) for later search
        if let vec = embed(text) {
            writeDiaryEmbedding(id: id, vec: vec)
        }
        PrivacyLog.store(.semanticMemory, .appended, characters: text.count,
                         detail: PrivacyToken("diary"))
    }

    func readDiary(limit: Int = 10) -> [DiaryEntry] {
        var entries: [DiaryEntry] = []
        var stmt: OpaquePointer?
        let sql = "SELECT id, text, created_at FROM diary ORDER BY created_at DESC LIMIT \(limit)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return entries }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(stmt, 0))
            let text = String(cString: sqlite3_column_text(stmt, 1))
            let ts = sqlite3_column_double(stmt, 2)
            entries.append(DiaryEntry(id: id, text: text, createdAt: Date(timeIntervalSince1970: ts)))
        }
        return entries
    }

    func relevantDiary(for query: String, limit: Int = 3) -> [DiaryEntry] {
        guard let qv = embed(query) else {
            return readDiary(limit: limit)
        }
        let current = embedder.version
        var all: [(DiaryEntry, Float)] = []
        var pending: [(id: String, vec: [Float])] = []   // re-embeds to persist after the read finalizes
        var stmt: OpaquePointer?
        let sql = "SELECT id, text, created_at, embedding, embedding_version FROM diary ORDER BY created_at DESC LIMIT 200"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(stmt, 0))
            let text = String(cString: sqlite3_column_text(stmt, 1))
            let ts = sqlite3_column_double(stmt, 2)
            let entry = DiaryEntry(id: id, text: text, createdAt: Date(timeIntervalSince1970: ts))
            let storedVersion = sqlite3_column_type(stmt, 4) != SQLITE_NULL ? String(cString: sqlite3_column_text(stmt, 4)) : nil
            var sim: Float = 0
            if let ptr = sqlite3_column_blob(stmt, 3) {
                let len = sqlite3_column_bytes(stmt, 3)
                let data = Data(bytes: ptr, count: Int(len))
                switch EmbeddingMigrationPolicy.action(stored: EmbeddingVersion(tag: storedVersion), current: current) {
                case .reuse:
                    sim = cosineSimilarity(qv, dataToVec(data))
                case .reembed:
                    // Recompute against the active model; defer the write-back until the read statement
                    // is finalized (don't mutate the table while iterating this cursor).
                    if let fresh = embed(text) {
                        sim = cosineSimilarity(qv, fresh)
                        pending.append((id, fresh))
                    }
                }
            }
            all.append((entry, sim))
        }
        sqlite3_finalize(stmt)
        for p in pending { writeDiaryEmbedding(id: p.id, vec: p.vec) }
        return all.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
    }

    // MARK: - AI Response Parsing (legacy key-value compat)

    /// Said once, appended to the cleaned reply, when any `[REMEMBER…]` tag in it was not saved —
    /// so a refused save (over the storage cap, or a failed write) never reads as a success.
    static var saveFailedNotice: String {
        String(localized: "I couldn't save that to memory.",
               comment: "Appended to a spoken reply when a fact the assistant tried to remember was not saved.")
    }

    /// - Parameters:
    ///   - userUtterance: what the wearer said that this reply answers. It decides the origin of
    ///     the reply's `[REMEMBER…]` tags (Plan GG): an explicit request to keep something is
    ///     `toldMe`, anything else — or no utterance at all — is `inferred`.
    ///   - threadID: the conversation the reply belongs to, recorded as the facts' source.
    ///   - readUntrustedOutput: whether the turn ran a tool whose output is untrusted (Plan LN §3);
    ///     the reply's inferred tags are then dropped. False keeps every older caller unchanged.
    ///
    /// A tag the write gate refuses for a told-me request adds one sentence to the reply ("I don't
    /// keep card or ID numbers in memory."), said once however many tags it refused.
    ///
    /// **A private conversation** (Plan LU §3): every tag is still stripped from the reply, but
    /// `[REMEMBER…]`, `[REMEMBER_GLOBAL…]` and `[DIARY…]` save nothing, whatever the model wrote.
    /// `[FORGET…]` still forgets — forgetting is never blocked. A tag skipped for a told-me request
    /// adds "This conversation is private, so I won't remember that. Want a reminder instead?"
    func parseAndExecuteCommands(in response: String, userUtterance: String? = nil,
                                 threadID: String? = nil,
                                 readUntrustedOutput: Bool = false) -> String {
        var cleaned = response
        var anySaveFailed = false
        var refusalNotice: String?
        let skipsRemember = PrivateConversationGate.skips(.rememberTag)
        let skipsRememberGlobal = PrivateConversationGate.skips(.rememberGlobalTag)
        let skipsDiary = PrivateConversationGate.skips(.diaryTag)
        var skippedPrivately = 0
        // Plan OK P3: where each fact went, when the wearer is on a trip and didn't say.
        let said = isTripActive ? TripMemoryScope.said(in: userUtterance) : nil
        let keptForEverything = isTripActive ? Set(memories.keys).subtracting(personaMemories.keys) : []
        var keptIn: Set<TripMemoryScope> = []
        func note(_ result: (outcome: FactWriteOutcome, scope: TripMemoryScope)) {
            switch result.outcome {
            case .saved: keptIn.insert(result.scope)
            case .failed: anySaveFailed = true
            case .declined(let decision):
                if refusalNotice == nil { refusalNotice = decision.spokenNotice }
            }
        }
        let origin = MemoryOriginClassifier.originForReplyTags(userUtterance: userUtterance)
        // Each pass matches against the text as it stands after the previous pass, so its ranges
        // are valid for the string they are removed from. (Matching the original response and
        // removing from the already-shortened text cut at the wrong offsets when a reply mixed
        // tag kinds.) Removal runs in reverse so earlier ranges stay valid within a pass.

        // Forgets first: a correction is written as "[FORGET: room] [REMEMBER: room = 415]", and
        // forgetting last would drop the value just saved.
        let forgetPattern = #"\[FORGET:\s*(.+?)\]"#
        if let regex = try? NSRegularExpression(pattern: forgetPattern) {
            let source = cleaned
            let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
            for match in matches.reversed() {
                if let kr = Range(match.range(at: 1), in: source) { forget(String(source[kr])) }
                if let fr = Range(match.range, in: cleaned) { cleaned.removeSubrange(fr) }
            }
        }

        let globalPattern = #"\[REMEMBER_GLOBAL:\s*(.+?)\s*=\s*(.+?)\]"#
        if let regex = try? NSRegularExpression(pattern: globalPattern) {
            let source = cleaned
            let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
            for match in matches.reversed() {
                if skipsRememberGlobal {
                    skippedPrivately += 1
                } else if let kr = Range(match.range(at: 1), in: source),
                   let vr = Range(match.range(at: 2), in: source) {
                    note(storeTagged(String(source[kr]), value: String(source[vr]), global: true, said: said,
                                     keptForEverything: keptForEverything, origin: origin, sourceRef: threadID,
                                     readUntrustedOutput: readUntrustedOutput))
                }
                if let fr = Range(match.range, in: cleaned) { cleaned.removeSubrange(fr) }
            }
        }

        let rememberPattern = #"\[REMEMBER:\s*(.+?)\s*=\s*(.+?)\]"#
        if let regex = try? NSRegularExpression(pattern: rememberPattern) {
            let source = cleaned
            let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
            for match in matches.reversed() {
                if skipsRemember {
                    skippedPrivately += 1
                } else if let kr = Range(match.range(at: 1), in: source),
                   let vr = Range(match.range(at: 2), in: source) {
                    note(storeTagged(String(source[kr]), value: String(source[vr]), global: false, said: said,
                                     keptForEverything: keptForEverything, origin: origin, sourceRef: threadID,
                                     readUntrustedOutput: readUntrustedOutput))
                }
                if let fr = Range(match.range, in: cleaned) { cleaned.removeSubrange(fr) }
            }
        }

        // Diary entries from agent responses
        let diaryPattern = #"\[DIARY:\s*(.+?)\]"#
        if let regex = try? NSRegularExpression(pattern: diaryPattern, options: .dotMatchesLineSeparators) {
            let source = cleaned
            let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
            for match in matches.reversed() {
                if skipsDiary {
                    skippedPrivately += 1
                } else if let tr = Range(match.range(at: 1), in: source) {
                    writeDiary(String(source[tr]))
                }
                if let fr = Range(match.range, in: cleaned) { cleaned.removeSubrange(fr) }
            }
        }

        if skippedPrivately > 0 {
            PrivacyLog.store(.semanticMemory, .declined, count: skippedPrivately,
                             detail: PrivacyToken("privateConversation"))
            // The wearer asked for it to be kept: they are told once why it wasn't, and offered
            // the thing that is kept in a private conversation (decision 2).
            if origin == .toldMe, refusalNotice == nil { refusalNotice = PrivateConversationLines.wontRemember }
        }
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let keptLine = isTripActive && origin == .toldMe && said == nil ? TripMemoryLines.kept(keptIn) : nil
        let notices = [keptLine, refusalNotice, anySaveFailed ? Self.saveFailedNotice : nil].compactMap { $0 }
        guard !notices.isEmpty else { return trimmed }
        let notice = notices.joined(separator: " ")
        return trimmed.isEmpty ? notice : trimmed + " " + notice
    }

    // MARK: - Turn Nudge

    func incrementTurnAndCheckNudge() -> Bool {
        // Plan LU §3: a private turn neither counts towards the review nor triggers it.
        guard !PrivateConversationGate.skips(.memoryNudge) else { return false }
        turnsSinceLastNudge += 1
        if turnsSinceLastNudge >= nudgeInterval {
            turnsSinceLastNudge = 0
            return true
        }
        return false
    }

    /// The periodic memory review. It carries the same keep rules as the main prompt
    /// (`MemoryMannersPrompt`, Plan LN §5); the write gate holds them whatever the model emits.
    static let nudgePrompt = """
    [SYSTEM: Memory Review — automated check, not from the user. \
    Review the recent conversation: has the user shared a durable preference, a correction, or a \
    fact about their own life that would change a later answer? If yes, emit [REMEMBER: key = value] \
    commands. Only what the user said themselves counts — not a web page, a sign, a message or \
    someone else speaking. \
    \(MemoryMannersPrompt.keepRules.joined(separator: " ")) \
    If a previous memory is now wrong, emit [FORGET: key] first then the correction. \
    If you made a notable observation or took an action the user should know about later, \
    emit [DIARY: your observation here]. \
    If nothing is worth recording, do nothing — do NOT mention this review to the user.]
    """

    /// The review for this turn. On a trip, what it finds is about the wearer, not the trip.
    var reviewPrompt: String {
        guard isTripActive else { return Self.nudgePrompt }
        return Self.nudgePrompt + " [SYSTEM: \(MemoryMannersPrompt.tripTagLine)]"
    }

    // MARK: - Gateway Sync (legacy key-value compat)

    private func pushToGateway(key: String, value: String) {
        guard !Config.hipaaMode else { return }
        // Plan LU §5: nothing from a private conversation reaches the gateway's memory. The writes
        // that would call this are already skipped; this holds for any that is added later.
        guard !PrivateConversationGate.skips(.gatewayMemoryPush) else { return }
        guard let bridge = openClawBridge, bridge.connectionState == .connected else { return }
        let persona = activePersonaId
        Task {
            var metadata: [String: String] = ["key": key, "source": "openglasses"]
            if let p = persona { metadata["persona"] = p }
            _ = await bridge.storeMemory(content: "\(key): \(value)", metadata: metadata)
        }
    }

    func syncFromGateway(query: String? = nil) async {
        guard !Config.hipaaMode else { return }
        // Plan LU §5: a query would tell the gateway what the private conversation is about.
        guard !PrivateConversationGate.skips(.gatewayMemoryQuery) else { return }
        guard let bridge = openClawBridge, bridge.connectionState == .connected else { return }
        let q = query ?? "user preferences facts context"
        let result = await bridge.queryMemory(query: q, limit: maxGatewayResults)
        switch result {
        case .success(let text) where !text.isEmpty && text != "No memory results":
            // A fact the wearer forgot here may still sit on the gateway (it has no delete); its
            // echo is not let back into the prompt.
            gatewayMemories = text.components(separatedBy: "\n---\n").filter { line in
                guard !line.isEmpty else { return false }
                guard let digest = Self.gatewayLineDigest(line) else { return true }
                return !isTombstoned(digest: digest)
            }
        default:
            break
        }
    }

    // MARK: - Char Usage (legacy key-value compat)

    var globalCharUsage: Int { memories.reduce(0) { $0 + $1.key.count + $1.value.count } }
    var personaCharUsage: Int { personaMemories.reduce(0) { $0 + $1.key.count + $1.value.count } }

    // MARK: - Private: SQLite Setup

    private var dbURL: URL { docsDir.appendingPathComponent("semantic_memory.sqlite") }

    private func openDatabase() {
        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            isStorageAvailable = false
            PrivacyLog.store(.semanticMemory, .openFailed,
                             error: .sqlite(code: sqlite3_errcode(db),
                                            extended: sqlite3_extended_errcode(db)))
        }
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA synchronous=NORMAL")
    }

    private func createTables() {
        exec("""
        CREATE TABLE IF NOT EXISTS memories (
            id TEXT PRIMARY KEY,
            key_name TEXT NOT NULL,
            value TEXT NOT NULL,
            topic TEXT NOT NULL DEFAULT 'general',
            namespace TEXT NOT NULL,
            created_at REAL NOT NULL,
            expires_at REAL,
            embedding BLOB,
            UNIQUE(key_name, namespace) ON CONFLICT REPLACE
        )
        """)
        exec("CREATE INDEX IF NOT EXISTS idx_mem_ns ON memories(namespace)")
        exec("""
        CREATE TABLE IF NOT EXISTS diary (
            id TEXT PRIMARY KEY,
            text TEXT NOT NULL,
            created_at REAL NOT NULL,
            embedding BLOB
        )
        """)
        exec("CREATE INDEX IF NOT EXISTS idx_diary_ts ON diary(created_at)")
        // Embedding version stamp (see [[EmbeddingVersion]]). Deliberately NOT backfilled: existing
        // vectors were produced by the old raw word-average `NLEmbedding`, which differs from the
        // `Embedder` seam now in use — so they read as outdated (NULL) and re-embed on next access.
        exec("ALTER TABLE memories ADD COLUMN embedding_version TEXT")
        exec("ALTER TABLE diary ADD COLUMN embedding_version TEXT")
        // Provenance (Plan GG). Additive and idempotent like the stamp above (the ALTER fails
        // harmlessly once the column exists). Deliberately not backfilled: an older row's origin
        // is unknown, NULL reads back as `legacyUnknown`, and nothing guesses otherwise.
        exec("ALTER TABLE memories ADD COLUMN origin TEXT")
        exec("ALTER TABLE memories ADD COLUMN source_ref TEXT")
        // Content-free tombstones of forgotten facts (Plan GG decision 2): a digest, never words.
        exec("CREATE TABLE IF NOT EXISTS forgotten (digest TEXT PRIMARY KEY, created_at REAL NOT NULL)")
    }

    // MARK: - Private: CRUD

    @discardableResult
    private func upsert(key: String, value: String, namespace: String,
                        origin: MemoryOrigin = .legacyUnknown, sourceRef: String? = nil) -> Bool {
        let id = "\(namespace):\(key)"
        let topic = detectTopic(key: key, value: value)
        let now = self.now().timeIntervalSince1970
        // A rewrite replaces the provenance with the new write's: the value changed, so where the
        // old one came from no longer describes it.
        let ok = run("""
        INSERT INTO memories (id, key_name, value, topic, namespace, created_at, origin, source_ref)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(key_name, namespace) DO UPDATE SET
            value = excluded.value,
            topic = excluded.topic,
            created_at = excluded.created_at,
            origin = excluded.origin,
            source_ref = excluded.source_ref,
            embedding = NULL
        """, [.text(id), .text(key), .text(value), .text(topic), .text(namespace), .real(now),
              .optionalText(origin.storageValue), .optionalText(sourceRef)])
        guard ok else { return false }
        // Compute and store embedding (+ version stamp) synchronously (fast for short texts).
        if let vec = embed("\(key) \(value)") {
            writeMemoryEmbedding(id: id, vec: vec)
        }
        return true
    }

    @discardableResult
    private func deleteMemory(key: String, namespace: String) -> Bool {
        run("DELETE FROM memories WHERE key_name = ? AND namespace = ?",
            [.text(key), .text(namespace)])
    }

    private func fetchAllMemories(namespace: String? = nil) -> [MemoryEntry] {
        var entries: [MemoryEntry] = []
        var stmt: OpaquePointer?
        let sql: String
        if namespace != nil {
            sql = "SELECT \(Self.entryColumns) FROM memories WHERE namespace = ?"
        } else {
            sql = "SELECT \(Self.entryColumns) FROM memories"
        }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return entries }
        defer { sqlite3_finalize(stmt) }
        if let ns = namespace {
            sqlite3_bind_text(stmt, 1, ns, -1, SQLITE_TRANSIENT)
        }
        let now = Date().timeIntervalSince1970
        while sqlite3_step(stmt) == SQLITE_ROW {
            let expiresAt = sqlite3_column_type(stmt, 6) != SQLITE_NULL ? sqlite3_column_double(stmt, 6) : nil
            if let exp = expiresAt, exp < now { continue }  // skip expired
            entries.append(Self.entry(from: stmt, expiresAt: expiresAt))
        }
        return entries
    }

    /// Fetch memories across an explicit set of namespaces (deduped). An empty set matches nothing,
    /// which is the safe default — never fall through to "all namespaces" here.
    private func fetchAllMemories(namespaces: [String]) -> [MemoryEntry] {
        let unique = Array(Set(namespaces))
        guard !unique.isEmpty else { return [] }
        var entries: [MemoryEntry] = []
        var stmt: OpaquePointer?
        let placeholders = unique.map { _ in "?" }.joined(separator: ", ")
        let sql = "SELECT \(Self.entryColumns) FROM memories WHERE namespace IN (\(placeholders))"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return entries }
        defer { sqlite3_finalize(stmt) }
        for (i, ns) in unique.enumerated() {
            sqlite3_bind_text(stmt, Int32(i + 1), ns, -1, SQLITE_TRANSIENT)
        }
        let now = Date().timeIntervalSince1970
        while sqlite3_step(stmt) == SQLITE_ROW {
            let expiresAt = sqlite3_column_type(stmt, 6) != SQLITE_NULL ? sqlite3_column_double(stmt, 6) : nil
            if let exp = expiresAt, exp < now { continue }  // skip expired
            entries.append(Self.entry(from: stmt, expiresAt: expiresAt))
        }
        return entries
    }

    /// The column list every entry read shares, so the provenance columns are read in one place.
    private static let entryColumns =
        "id, key_name, value, topic, namespace, created_at, expires_at, origin, source_ref"

    private static func entry(from stmt: OpaquePointer?, expiresAt: Double?) -> MemoryEntry {
        func optionalText(_ i: Int32) -> String? {
            sqlite3_column_type(stmt, i) != SQLITE_NULL ? String(cString: sqlite3_column_text(stmt, i)) : nil
        }
        return MemoryEntry(
            id: String(cString: sqlite3_column_text(stmt, 0)),
            keyName: String(cString: sqlite3_column_text(stmt, 1)),
            value: String(cString: sqlite3_column_text(stmt, 2)),
            topic: String(cString: sqlite3_column_text(stmt, 3)),
            namespace: String(cString: sqlite3_column_text(stmt, 4)),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
            expiresAt: expiresAt.map { Date(timeIntervalSince1970: $0) },
            origin: MemoryOrigin(storageValue: optionalText(7)),
            sourceRef: optionalText(8))
    }

    private func fetchEmbedding(key: String, namespace: String) -> (vec: [Float], version: String?)? {
        var stmt: OpaquePointer?
        let sql = "SELECT embedding, embedding_version FROM memories WHERE key_name = ? AND namespace = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, namespace, -1, SQLITE_TRANSIENT)
        guard sqlite3_step(stmt) == SQLITE_ROW,
              sqlite3_column_type(stmt, 0) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, 0) else { return nil }
        let len = sqlite3_column_bytes(stmt, 0)
        let version = sqlite3_column_type(stmt, 1) != SQLITE_NULL ? String(cString: sqlite3_column_text(stmt, 1)) : nil
        return (dataToVec(Data(bytes: ptr, count: Int(len))), version)
    }

    /// Persist a memory's embedding + current version stamp (initial write or lazy re-embed).
    private func writeMemoryEmbedding(id: String, vec: [Float]) {
        let sql = "UPDATE memories SET embedding = ?, embedding_version = ? WHERE id = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let data = vecToData(vec)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32(data.count), SQLITE_TRANSIENT) }
        sqlite3_bind_text(stmt, 2, embedder.version.tag, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, id, -1, SQLITE_TRANSIENT)
        _ = sqlite3_step(stmt)
    }

    /// Persist a diary entry's embedding + current version stamp.
    private func writeDiaryEmbedding(id: String, vec: [Float]) {
        let sql = "UPDATE diary SET embedding = ?, embedding_version = ? WHERE id = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let data = vecToData(vec)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32(data.count), SQLITE_TRANSIENT) }
        sqlite3_bind_text(stmt, 2, embedder.version.tag, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, id, -1, SQLITE_TRANSIENT)
        _ = sqlite3_step(stmt)
    }

    // MARK: - Embedding migration

    /// Stored memories embedded by a model other than the active one (or unstamped legacy
    /// word-average vectors). They re-embed on next search; this is for diagnostics / tests.
    var outdatedMemoryCount: Int {
        let current = embedder.version
        var stmt: OpaquePointer?
        let sql = "SELECT embedding_version FROM memories WHERE embedding IS NOT NULL"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        var n = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let v = sqlite3_column_type(stmt, 0) != SQLITE_NULL ? String(cString: sqlite3_column_text(stmt, 0)) : nil
            if EmbeddingMigrationPolicy.action(stored: EmbeddingVersion(tag: v), current: current) == .reembed { n += 1 }
        }
        return n
    }

    /// Force every stored vector (memories + diary) to be treated as outdated by clearing its stamp,
    /// so the next search re-embeds it with the active model. The honest way to invalidate after a
    /// model change.
    func invalidateEmbeddings() {
        exec("UPDATE memories SET embedding_version = NULL")
        exec("UPDATE diary SET embedding_version = NULL")
    }

    // MARK: - Private: Cache Refresh

    private func refreshGlobalCache() {
        let rows = fetchAllMemories(namespace: "global")
        globalWrittenAt = Dictionary(uniqueKeysWithValues: rows.map { ($0.keyName, $0.createdAt) })
        memories = Dictionary(uniqueKeysWithValues: rows.map { ($0.keyName, $0.value) })
    }

    private func refreshPersonaCache() {
        guard let pid = activePersonaId else {
            personaWrittenAt.removeAll()
            personaMemories.removeAll()
            return
        }
        let rows = fetchAllMemories(namespace: pid)
        personaWrittenAt = Dictionary(uniqueKeysWithValues: rows.map { ($0.keyName, $0.createdAt) })
        personaMemories = Dictionary(uniqueKeysWithValues: rows.map { ($0.keyName, $0.value) })
    }

    // MARK: - Private: Trim

    /// Evict until `namespace` fits `maxChars`, never evicting the row keyed `kept` (the one the
    /// current write just produced). Returns whether that row survived.
    ///
    /// Policy (Plan FI): least-recently-written first — `created_at` ascending, which `upsert`
    /// restamps on every write so it is effectively last-write time — with ties broken by `id`
    /// ascending so the order is deterministic. The earlier policy evicted the *shortest* rows
    /// first, which threw away short, high-value facts ("parking = lot B, level 3") before long
    /// ones and could evict the row just written while `remember` still reported success.
    ///
    /// If the kept row alone exceeds the cap, it is deleted and nothing else is evicted for it.
    /// Always refreshes the namespace's cache, whether or not anything was evicted.
    @discardableResult
    private func trim(namespace: String, maxChars: Int, keeping kept: String) -> Bool {
        // The pool, not the persona: a namespace is a persona id, which is a small wearer-visible
        // set that a hash would not anonymise.
        let isGlobal = namespace == "global"
        defer {
            if isGlobal { refreshGlobalCache() } else { refreshPersonaCache() }
        }
        let rows = fetchAllMemories(namespace: namespace)
        let size: (MemoryEntry) -> Int = { $0.keyName.count + $0.value.count }
        var total = rows.reduce(0) { $0 + size($1) }
        guard total > maxChars else { return true }

        if let keptRow = rows.first(where: { $0.keyName == kept }), size(keptRow) > maxChars {
            deleteMemory(key: kept, namespace: namespace)
            return false
        }

        let candidates = rows
            .filter { $0.keyName != kept }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        for row in candidates {
            guard total > maxChars else { break }
            total -= size(row)
            deleteMemory(key: row.keyName, namespace: namespace)
            PrivacyLog.store(.semanticMemory, .evicted, scope: isGlobal ? .global : .persona,
                             characters: size(row))
        }
        return true
    }

    // MARK: - Private: Migration

    private func migrateFromLegacyJSONIfNeeded() {
        let legacyURL = docsDir.appendingPathComponent("user_memories.json")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return }
        guard let data = try? Data(contentsOf: legacyURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            // Transient read/decode failure — leave the file for a later attempt.
            return
        }

        // Migrate only into an empty semantic DB; either way, retire the legacy file so it can
        // never re-import. (It used to linger forever: `clearAll()` + relaunch resurrected every
        // "forgotten" memory from it.)
        if !dict.isEmpty, fetchAllMemories(namespace: "global").isEmpty {
            PrivacyLog.store(.semanticMemory, .migrated, scope: .global, count: dict.count)
            for (key, value) in dict { upsert(key: key, value: value, namespace: "global") }
            refreshGlobalCache()
        }
        let retired = legacyURL.appendingPathExtension("migrated")
        try? FileManager.default.removeItem(at: retired)
        do {
            try FileManager.default.moveItem(at: legacyURL, to: retired)
            PrivacyLog.store(.semanticMemory, .legacyRetired)
        } catch {
            PrivacyLog.store(.semanticMemory, .legacyRetireFailed,
                             error: SafeErrorSummary(error))
        }
    }

    // MARK: - Private: Embedding

    private func embed(_ text: String) -> [Float]? { embedder.embed(text) }

    private func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        let denom = sqrt(na) * sqrt(nb)
        return denom > 0 ? dot / denom : 0
    }

    private func vecToData(_ vec: [Float]) -> Data {
        vec.withUnsafeBytes { Data($0) }
    }

    private func dataToVec(_ data: Data) -> [Float] {
        data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    // MARK: - Private: Topic Detection

    private func detectTopic(key: String, value: String) -> String {
        let text = "\(key) \(value)".lowercased()
        let topics: [(String, [String])] = [
            ("health",      ["health", "pain", "doctor", "medical", "medication", "exercise", "weight",
                             "sleep", "knee", "back", "headache", "symptom", "diet", "injury", "hospital"]),
            ("work",        ["work", "job", "project", "meeting", "deadline", "client", "code", "app",
                             "office", "colleague", "boss", "task", "career", "business", "startup"]),
            ("people",      ["friend", "family", "partner", "husband", "wife", "son", "daughter",
                             "parent", "colleague", "person", "birthday", "relationship"]),
            ("places",      ["home", "office", "city", "address", "location", "country", "place",
                             "restaurant", "gym", "store", "neighbourhood", "street"]),
            ("preferences", ["prefer", "like", "dislike", "hate", "love", "favourite", "favorite",
                             "enjoy", "avoid", "always", "never"]),
            ("finance",     ["money", "budget", "cost", "price", "payment", "bank", "invest",
                             "spend", "save", "subscription", "salary", "expense"]),
            ("learning",    ["learn", "study", "read", "book", "course", "skill", "language",
                             "topic", "research", "understand", "practice"]),
        ]
        for (topic, keywords) in topics {
            if keywords.contains(where: { text.contains($0) }) { return topic }
        }
        return "general"
    }

    // MARK: - Private: SQLite Helpers

    @discardableResult
    private func exec(_ sql: String, blob: Data? = nil) -> Bool {
        if let data = blob {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            _ = data.withUnsafeBytes { ptr in
                sqlite3_bind_blob(stmt, 1, ptr.baseAddress, Int32(data.count), nil)
            }
            return sqlite3_step(stmt) == SQLITE_DONE
        }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    /// A value bound into a parameterized statement — the only safe way to put user/LLM text
    /// into SQL. (Interpolating escaped strings broke on apostrophes in memory *keys*, which
    /// were never escaped: `[REMEMBER: daughter's birthday = …]` silently failed to save.)
    private enum SQLValue {
        case text(String)
        case real(Double)
        /// NULL when nil.
        case optionalText(String?)
    }

    /// Run a parameterized (non-query) statement with positional `?` binds.
    @discardableResult
    private func run(_ sql: String, _ binds: [SQLValue]) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            PrivacyLog.store(.semanticMemory, .queryFailed, detail: PrivacyToken("prepare"),
                             error: .sqlite(code: sqlite3_errcode(db),
                                            extended: sqlite3_extended_errcode(db)))
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (i, bind) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch bind {
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .real(let d): sqlite3_bind_double(stmt, idx, d)
            case .optionalText(let s?): sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .optionalText(nil): sqlite3_bind_null(stmt, idx)
            }
        }
        let ok = sqlite3_step(stmt) == SQLITE_DONE
        if !ok {
            PrivacyLog.store(.semanticMemory, .queryFailed, detail: PrivacyToken("step"),
                             error: .sqlite(code: sqlite3_errcode(db),
                                            extended: sqlite3_extended_errcode(db)))
        }
        return ok
    }

    private func normalise(_ key: String) -> String {
        key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
