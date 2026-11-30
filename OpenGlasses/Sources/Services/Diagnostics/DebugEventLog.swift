import Foundation

/// `Documents/debug-events.log`, where `AppState.addDebugEvent` keeps its lines between launches.
/// Live console attaches need an unlocked phone at the exact launch moment; this file can be pulled
/// off the device at leisure (`devicectl device copy from … Documents/debug-events.log`).
///
/// Earlier builds wrote names, part numbers, server addresses and error text into it, and it's
/// included in backups. So the old file is removed once, before the first new line. That counts as
/// done only when the file is gone or was never there: until then nothing is added to it, and the
/// next launch tries again. One serial queue does the removal and the writes, so a line can't be
/// written ahead of the removal, and lines keep their order.
final class DebugEventLog: @unchecked Sendable {

    /// Set once the old file is gone.
    static let clearedKey = "debugEventLogOldLinesCleared"
    /// The newest half is kept when the file outgrows this.
    static let maxBytes: UInt64 = 200_000

    struct Seams: Sendable {
        /// Before the first unlock after a restart, the file is there but can't be opened — and the
        /// preferences can't be read either, so a done mark can look missing. Removing the file then
        /// could remove new lines.
        var canOpen: @Sendable (URL) -> Bool = { url in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            try? handle.close()
            return true
        }
        var remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    }

    static let shared = DebugEventLog(
        url: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("debug-events.log"),
        defaults: .standard)

    private let queue = DispatchQueue(label: "openglasses.debug-event-log", qos: .utility)
    private let url: URL?
    private let defaults: UserDefaults
    private let seams: Seams
    /// Whether this launch may write. Nil until the first line asks. Only touched on `queue`.
    private var mayWrite: Bool?

    init(url: URL?, defaults: UserDefaults, seams: Seams = Seams()) {
        self.url = url
        self.defaults = defaults
        self.seams = seams
    }

    func append(_ line: String) {
        queue.async { [self] in
            guard let url else { return }
            if mayWrite == nil { mayWrite = clearOldFileOnce(url) }
            guard mayWrite == true else { return }
            write(Data((line + "\n").utf8), to: url)
        }
    }

    /// Returns once every line appended so far has been dealt with. Tests read the file after it.
    ///
    /// It never blocks a thread. Saving the mark posts `UserDefaults.didChangeNotification`, which
    /// waits for the app's main-queue observers: a main thread blocked on this queue would never
    /// let them run, and both would wait for good.
    func pendingWrites() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    private func clearOldFileOnce(_ url: URL) -> Bool {
        if defaults.bool(forKey: Self.clearedKey) { return true }
        switch presence(of: url) {
        case .absent:
            break
        case .unknown:
            return false
        case .present:
            guard seams.canOpen(url), (try? seams.remove(url)) != nil,
                  presence(of: url) == .absent else { return false }
        }
        defaults.set(true, forKey: Self.clearedKey)
        return true
    }

    private enum Presence { case present, absent, unknown }

    private func presence(of url: URL) -> Presence {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return .present
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .absent
        } catch {
            return .unknown
        }
    }

    private func write(_ data: Data, to url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? data.write(to: url)
            return
        }
        defer { try? handle.close() }
        if (try? handle.seekToEnd()) ?? 0 > Self.maxBytes {
            if let all = try? Data(contentsOf: url) {
                try? all.suffix(Int(Self.maxBytes / 2)).write(to: url)
            }
            _ = try? handle.seekToEnd()
        }
        try? handle.write(contentsOf: data)
    }
}
