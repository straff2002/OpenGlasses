import Foundation

/// Where the watchers are kept (Plan JO).
///
/// One JSON file, `Application Support/Watching/watchers.json`, written whole on every change.
/// First-unlock protection, because a check can run with the phone locked and may be what starts the
/// app; excluded from backup. It opens on its own: nothing here needs `AppState`. Registered in
/// `DataStoreRegistry` as `watchers`.
///
/// A file that is there and cannot be read whole is refused and never written over: the store stays
/// empty and unwritable until the file reads or is deleted.
@MainActor
final class WatcherStore: ObservableObject {

    static let shared = WatcherStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    /// In the order they were set.
    @Published private(set) var watchers: [Watcher] = []
    /// The file exists and could not be read. Nothing is written while this is true.
    @Published private(set) var isUnreadable = false

    private let fileURL: URL
    private let backupDirectory: URL?
    /// Read, and not what it should be: reading it again in this process would find the same.
    private var isDamaged = false

    init(directory: URL? = nil, backupDirectory: URL? = nil) {
        let folder = directory ?? Self.defaultDirectory()
        self.backupDirectory = backupDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("watchers.json")
        reload()
    }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Watching", isDirectory: true)
    }

    /// Read the file again: after an unlock, when an unreadable one may have become readable.
    func reload() {
        guard !isDamaged else { return }
        switch JSONStore.loadArray(Watcher.self, at: fileURL, name: "watchers", backupDirectory: backupDirectory) {
        case .loaded(let stored):
            watchers = stored
            isUnreadable = false
        case .absent:
            watchers = []
            isUnreadable = false
        case .recovered, .corrupt:
            // Dropping one bad record and saving the rest would lose a watcher without a word.
            watchers = []
            isUnreadable = true
            isDamaged = true
        case .unreadable:
            watchers = []
            isUnreadable = true
        }
    }

    /// Keep `list` in place of what is held. False when it could not be kept.
    @discardableResult
    func replace(with list: [Watcher]) -> Bool {
        guard !isUnreadable else { return false }
        guard list != watchers else { return true }
        guard let data = try? JSONEncoder().encode(list) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: true, to: fileURL)
        watchers = list
        return true
    }

    /// Change one watcher, if it is still there. False when it isn't or could not be kept.
    @discardableResult
    func update(_ id: UUID, _ change: (inout Watcher) -> Void) -> Bool {
        guard let index = watchers.firstIndex(where: { $0.id == id }) else { return false }
        var list = watchers
        change(&list[index])
        return replace(with: list)
    }

    /// Drop the watchers whose words name `token`, and from the others what was found that does.
    /// Returns how many were changed or dropped.
    @discardableResult
    func forget(matching token: String) -> Int {
        let wanted = WatchWords.tokens(token).joined(separator: " ")
        guard !wanted.isEmpty else { return 0 }
        func names(_ text: String) -> Bool { " \(WatchWords.tokens(text).joined(separator: " ")) ".contains(" \(wanted) ") }
        var touched = 0
        let kept: [Watcher] = watchers.compactMap { watcher in
            guard !names(watcher.words) else { touched += 1; return nil }
            var watcher = watcher
            let findings = watcher.findings.filter { !names([$0.text, $0.publisher ?? ""].joined(separator: " ")) }
            if findings.count != watcher.findings.count { touched += 1 }
            watcher.findings = findings
            return watcher
        }
        return touched > 0 && replace(with: kept) ? touched : 0
    }

    /// Everything: the registry's "delete all", and the way out of an unreadable file.
    func deleteAll() {
        try? FileManager.default.removeItem(at: fileURL)
        watchers = []
        isUnreadable = false
        isDamaged = false
    }
}
