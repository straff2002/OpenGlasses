import Foundation
import SQLite3

/// Durable, append-only FIFO of `QueuedOp`, backed by SQLite (Plan T) — the same storage family
/// as `SemanticMemoryStore`. Survives app kills: everything a technician does offline is written
/// here synchronously, so a dropped connection mid-procedure never loses work. Ops are inserted
/// once and only their `state`/`attempts` mutate; `done` rows are tombstones until `purgeDone`.
@MainActor
final class OfflineQueue: ConflictBaselineStore {
    private var db: OpaquePointer?

    /// `path` is injectable so tests can use a throwaway file (and reopen it to prove survival).
    init(path: URL? = nil) {
        let url = path ?? FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("offline_queue.sqlite")
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            PrivacyLog.store(.offlineQueue, .openFailed,
                             error: .sqlite(code: sqlite3_errcode(db),
                                            extended: sqlite3_extended_errcode(db)))
        }
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA synchronous=NORMAL")
        exec("""
        CREATE TABLE IF NOT EXISTS ops (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            session_id TEXT NOT NULL,
            payload BLOB,
            created_at REAL NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            state TEXT NOT NULL DEFAULT 'pending',
            seq INTEGER,
            last_wait TEXT
        )
        """)
        // A queue made before `last_wait`: its rows keep everything they had. An older build names
        // its columns, so it can still open a queue that has this one.
        if !hasColumn("last_wait") { exec("ALTER TABLE ops ADD COLUMN last_wait TEXT") }
        exec("CREATE INDEX IF NOT EXISTS idx_ops_state ON ops(state)")
        exec("""
        CREATE TABLE IF NOT EXISTS conflict_baselines (
            session_id TEXT PRIMARY KEY,
            version INTEGER NOT NULL
        )
        """)
        recoverInFlight()
        // W03.3: first-unlock protection and backup exclusion, siblings included. The queue is the
        // sharpest of the seven: a restored copy would re-send work the wearer already saw done.
        StoreProtection.applyDatabase(at: url)
    }

    // MARK: - Startup recovery

    /// Re-arm ops stranded `inFlight` by a process killed mid-delivery. Only one process ever owns
    /// this file, so any `inFlight` row seen at open time is a strand — `pending()` would never
    /// surface it again, silently losing the work. Runs once on open; returns rows recovered.
    @discardableResult
    func recoverInFlight() -> Int {
        exec("UPDATE ops SET state = 'pending' WHERE state = 'inFlight'")
        return Int(sqlite3_changes(db))
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    // MARK: - Mutations

    /// Append an op. Stable, monotonic `seq` (rowid) gives a deterministic FIFO tie-break when two
    /// ops share a `created_at`.
    func enqueue(_ op: QueuedOp) {
        let sql = "INSERT OR REPLACE INTO ops (id, kind, session_id, payload, created_at, attempts, state, seq) " +
                  "VALUES (?, ?, ?, ?, ?, ?, ?, (SELECT COALESCE(MAX(seq), 0) + 1 FROM ops))"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, op.id)
        bindText(stmt, 2, op.kind.rawValue)
        bindText(stmt, 3, op.sessionId)
        op.payload.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, 4, raw.baseAddress, Int32(op.payload.count), Self.transient)
        }
        sqlite3_bind_double(stmt, 5, op.createdAt.timeIntervalSince1970)
        sqlite3_bind_int(stmt, 6, Int32(op.attempts))
        bindText(stmt, 7, op.state.rawValue)
        _ = sqlite3_step(stmt)
    }

    /// Update an op's state (and optionally its attempt count).
    func mark(_ id: String, state: OpState, attempts: Int? = nil) {
        let sql = attempts == nil
            ? "UPDATE ops SET state = ? WHERE id = ?"
            : "UPDATE ops SET state = ?, attempts = ? WHERE id = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, state.rawValue)
        if let attempts {
            sqlite3_bind_int(stmt, 2, Int32(attempts))
            bindText(stmt, 3, id)
        } else {
            bindText(stmt, 2, id)
        }
        _ = sqlite3_step(stmt)
    }

    /// Delete delivered (tombstone) ops to reclaim DB space. Excludes `photoUpload` — those keep
    /// their delivered tombstone so `prunePhotoEvidence` can bound the on-disk photo cache and
    /// evict the actual files; dropping their rows here would orphan the images on disk. Workiz
    /// report tombstones also stay: their marker and note receipt prevent duplicate client notes.
    func purgeDone() {
        exec("DELETE FROM ops WHERE state = 'done' AND kind NOT IN ('photoUpload', 'workizReport')")
    }

    @discardableResult
    func replacePayload(_ id: String, data: Data) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE ops SET payload = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        data.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, 1, raw.baseAddress, Int32(data.count), Self.transient)
        }
        bindText(stmt, 2, id)
        return sqlite3_step(stmt) == SQLITE_DONE && sqlite3_changes(db) == 1
    }

    /// Keep why an op was left waiting, or forget it (`QueuedWork`). State and attempts don't change.
    func setLastWait(_ reason: String?, id: String) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE ops SET last_wait = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        if let reason { bindText(stmt, 1, reason) } else { sqlite3_bind_null(stmt, 1) }
        bindText(stmt, 2, id)
        _ = sqlite3_step(stmt)
    }

    /// Delete a single op by id.
    func delete(id: String) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM ops WHERE id = ?", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        _ = sqlite3_step(stmt)
    }

    /// Evict the oldest **delivered** (`done`) photo evidence from disk when it exceeds `maxBytes`,
    /// then drop those tombstones. Pending/in-flight photos are never touched. Returns bytes freed.
    @discardableResult
    func prunePhotoEvidence(maxBytes: Int) -> Int {
        let fm = FileManager.default
        let candidates = all().filter { $0.kind == .photoUpload && $0.state == .done }
            .compactMap { op -> (op: QueuedOp, url: URL, size: Int)? in
                guard let path = op.payloadJSON["path"] as? String else { return nil }
                let size = (try? fm.attributesOfItem(atPath: path)[.size]) as? Int ?? 0
                return (op, URL(fileURLWithPath: path), size)
            }
        let entries = candidates.map { PhotoCachePolicy.Entry(id: $0.op.id, sizeBytes: $0.size, createdAt: $0.op.createdAt) }
        let evict = Set(PhotoCachePolicy.evictions(entries, maxBytes: maxBytes))
        guard !evict.isEmpty else { return 0 }

        var freed = 0
        for item in candidates where evict.contains(item.op.id) {
            freed += item.size
            try? fm.removeItem(at: item.url)
            delete(id: item.op.id)
        }
        return freed
    }

    /// Test helper: wipe everything.
    func deleteAll() {
        exec("DELETE FROM ops")
    }

    // MARK: - Queries

    /// Pending ops in strict FIFO order (by `created_at`, then insert order).
    func pending(limit: Int = 500) -> [QueuedOp] {
        query("SELECT id, kind, session_id, payload, created_at, attempts, state, last_wait FROM ops " +
              "WHERE state = 'pending' ORDER BY created_at ASC, seq ASC LIMIT \(limit)")
    }

    /// Every op still on its way, in the same order: pending, and being delivered now. `pending()`
    /// leaves out an op for as long as its delivery takes, and one that will be offered again until
    /// the flush ends, so use this to ask what has yet to go.
    func undelivered() -> [QueuedOp] {
        query("SELECT id, kind, session_id, payload, created_at, attempts, state, last_wait FROM ops " +
              "WHERE state IN ('pending', 'inFlight') ORDER BY created_at ASC, seq ASC")
    }

    /// Every op, newest first — for the status UI.
    func all(limit: Int = 500) -> [QueuedOp] {
        query("SELECT id, kind, session_id, payload, created_at, attempts, state, last_wait FROM ops " +
              "ORDER BY created_at DESC, seq DESC LIMIT \(limit)")
    }

    /// One op as it stands now.
    func op(id: String) -> QueuedOp? {
        query("SELECT id, kind, session_id, payload, created_at, attempts, state, last_wait FROM ops " +
              "WHERE id = ?", binding: id).first
    }

    /// Every pending op, the ones waiting for something included. This is what there is to try:
    /// use it to decide whether to flush. For what a connection would send, use
    /// `SyncEngine.sendableCount`; for what goes before a job recording,
    /// `SyncEngine.hasWorkAheadOfRecordings`.
    var pendingCount: Int { count(where: "state = 'pending'") }

    /// Includes accepted tombstones: retrying departure must not resubmit an accepted report.
    func containsWorkRecord(sessionId: String) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM ops WHERE session_id = ? AND kind = 'workRecord' LIMIT 1",
                                -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, sessionId)
        return sqlite3_step(statement) == SQLITE_ROW
    }
    var conflictCount: Int { count(where: "state = 'conflict'") }

    // MARK: - Conflict baselines

    /// Durable per-session sync baselines for `ConflictResolver`, kept in this same file so they
    /// can't drift from the ops they gate — and so a relaunch mid-outage doesn't reset every
    /// session to version 0 and manufacture conflicts on the first flush after restart.
    func baseline(for sessionId: String) -> Int? {
        var stmt: OpaquePointer?
        let sql = "SELECT version FROM conflict_baselines WHERE session_id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, sessionId)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int(stmt, 0))
    }

    func setBaseline(_ version: Int, for sessionId: String) {
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO conflict_baselines (session_id, version) VALUES (?, ?)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, sessionId)
        sqlite3_bind_int(stmt, 2, Int32(version))
        _ = sqlite3_step(stmt)
    }

    // MARK: - SQLite plumbing

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // SQLITE_TRANSIENT

    private func hasColumn(_ name: String) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM pragma_table_info('ops') WHERE name = ?",
                                 -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, name)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func query(_ sql: String, binding: String? = nil) -> [QueuedOp] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        if let binding { bindText(stmt, 1, binding) }
        var ops: [QueuedOp] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(stmt, 0))
            let kind = OpKind(rawValue: String(cString: sqlite3_column_text(stmt, 1))) ?? .logEntry
            let sessionId = String(cString: sqlite3_column_text(stmt, 2))
            var payload = Data()
            if let blob = sqlite3_column_blob(stmt, 3) {
                payload = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 3)))
            }
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            let attempts = Int(sqlite3_column_int(stmt, 5))
            let state = OpState(rawValue: String(cString: sqlite3_column_text(stmt, 6))) ?? .pending
            let lastWait = sqlite3_column_text(stmt, 7).map { String(cString: $0) }
            ops.append(QueuedOp(id: id, kind: kind, sessionId: sessionId, payload: payload,
                                createdAt: createdAt, attempts: attempts, state: state,
                                lastWait: lastWait))
        }
        return ops
    }

    private func count(where clause: String) -> Int {
        var stmt: OpaquePointer?
        let sql = "SELECT COUNT(*) FROM ops WHERE \(clause)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, Self.transient)
    }
}
