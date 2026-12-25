import Foundation

/// Where the price watches are kept (Plan IZ P2).
///
/// One JSON file, `Application Support/Shopping/price-watches.json`, read at construction and
/// written on every change. First-unlock protection, because a watch is set by voice with the
/// phone locked, and excluded from backup: it is a list of what the wearer is thinking of buying.
/// Registered in `DataStoreRegistry` as `priceWatches`.
///
/// At most `PriceWatch.limit` running watches; the newest `PriceWatchBook.finishedLimit` finished
/// ones stay so the Shopping screen can say what became of them. The list's rules are
/// `PriceWatchBook`'s; this type only keeps what it is handed.
///
/// A file that is there and cannot be read, or that a later build wrote, is refused and not
/// overwritten: the store stays empty and unwritable until the file reads or is deleted.
@MainActor
final class PriceWatchStore: ObservableObject {

    static let shared = PriceWatchStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    /// In the order they were set.
    @Published private(set) var watches: [PriceWatch]
    /// The file exists and could not be read. Nothing is written while this is true.
    @Published private(set) var isUnreadable: Bool

    private let fileURL: URL

    init(directory: URL? = nil) {
        let folder = directory ?? Self.defaultDirectory()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("price-watches.json")
        watches = []
        isUnreadable = false
        reload()
    }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Shopping", isDirectory: true)
    }

    /// Read the file again: after an unlock, when an unreadable file may have become readable.
    func reload() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            watches = []
            isUnreadable = false
            return
        }
        guard let data = try? Data(contentsOf: fileURL), let stored = try? PriceWatchCodec.decode(data) else {
            watches = []
            isUnreadable = true
            return
        }
        watches = stored
        isUnreadable = false
    }

    /// The watches still being checked.
    var active: [PriceWatch] { PriceWatchBook.active(watches) }

    /// Keep `list` in place of what is held. False when it could not be kept: the file on disk is
    /// unreadable, or the write failed.
    @discardableResult
    func replace(with list: [PriceWatch]) -> Bool {
        guard !isUnreadable else { return false }
        guard list != watches else { return true }
        guard let data = try? PriceWatchCodec.encode(list) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: true, to: fileURL)
        watches = list
        return true
    }

    /// Stop one running watch: the Shopping screen's "Stop Watching".
    @discardableResult
    func stop(_ id: UUID) -> Bool {
        replace(with: PriceWatchBook.stopping([id], in: watches))
    }

    /// Take one watch off the list altogether.
    @discardableResult
    func remove(_ id: UUID) -> Bool {
        replace(with: watches.filter { $0.id != id })
    }

    /// Everything: the registry's "delete all", and the way out of an unreadable file.
    func deleteAll() {
        try? FileManager.default.removeItem(at: fileURL)
        watches = []
        isUnreadable = false
    }
}

// MARK: - Settings

extension Config {
    /// Whether running watches are checked. On by default: a watch is only ever set because the
    /// wearer asked for one, and a watch that is never checked tells them nothing.
    static var priceChecksEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "priceChecksEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "priceChecksEnabled") }
    }

    /// What the checks have spent today: the day, the searches made and the slots run.
    static var priceCheckLedger: PriceCheckLedger {
        get {
            let defaults = UserDefaults.standard
            let slots = defaults.integer(forKey: "priceCheckSlotsRun")
            return PriceCheckLedger(day: defaults.string(forKey: "priceCheckDay") ?? "",
                                    searches: max(0, defaults.integer(forKey: "priceCheckSearches")),
                                    slotsRun: Set(PriceCheckSlot.allCases.filter { slots & (1 << $0.rawValue) != 0 }))
        }
        set {
            let defaults = UserDefaults.standard
            defaults.set(newValue.day, forKey: "priceCheckDay")
            defaults.set(newValue.searches, forKey: "priceCheckSearches")
            defaults.set(newValue.slotsRun.reduce(0) { $0 | (1 << $1.rawValue) }, forKey: "priceCheckSlotsRun")
        }
    }
}
