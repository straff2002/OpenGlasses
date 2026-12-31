import Foundation

/// Where the keep-asking reminders are kept (Plan LG).
///
/// One JSON file, `Application Support/KeepAsking/keep-asking.json`, written whole on every change.
/// First-unlock protection, because Done is pressed with the phone locked and may be what starts the
/// app; excluded from backup. It opens on its own: nothing here needs `AppState`. Registered in
/// `DataStoreRegistry` as `keepAsking`.
///
/// A file that is there and cannot be read whole is refused and never written over: the store stays
/// empty and unwritable until the file reads or is deleted.
@MainActor
final class KeepAskingStore: ObservableObject {

    static let shared = KeepAskingStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    /// In the order they were set.
    @Published private(set) var reminders: [KeepAskingReminder] = []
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
        fileURL = folder.appendingPathComponent("keep-asking.json")
        reload()
    }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("KeepAsking", isDirectory: true)
    }

    /// Read the file again: after an unlock, when an unreadable one may have become readable.
    func reload() {
        guard !isDamaged else { return }
        switch JSONStore.loadArray(KeepAskingReminder.self, at: fileURL, name: "keep_asking",
                                   backupDirectory: backupDirectory) {
        case .loaded(let stored):
            reminders = stored
            isUnreadable = false
        case .absent:
            reminders = []
            isUnreadable = false
        case .recovered, .corrupt:
            // One bad record means the file is not what this version wrote. Dropping it and saving
            // the rest would lose a reminder without a word.
            reminders = []
            isUnreadable = true
            isDamaged = true
        case .unreadable:
            reminders = []
            isUnreadable = true
        }
    }

    /// Keep `list` in place of what is held. False when it could not be kept.
    @discardableResult
    func replace(with list: [KeepAskingReminder]) -> Bool {
        guard !isUnreadable else { return false }
        guard list != reminders else { return true }
        guard let data = try? JSONEncoder().encode(list) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: true, to: fileURL)
        reminders = list
        return true
    }

    /// Drop the reminders whose words name `token`. Returns how many.
    @discardableResult
    func forget(matching token: String) -> Int {
        let wanted = KeepAskingReminder.folded(token)
        guard !wanted.isEmpty else { return 0 }
        let kept = reminders.filter { !" \(KeepAskingReminder.folded($0.title)) ".contains(" \(wanted) ") }
        let gone = reminders.count - kept.count
        return gone > 0 && replace(with: kept) ? gone : 0
    }

    /// Everything: the registry's "delete all", and the way out of an unreadable file.
    func deleteAll() {
        try? FileManager.default.removeItem(at: fileURL)
        reminders = []
        isUnreadable = false
        isDamaged = false
    }
}
