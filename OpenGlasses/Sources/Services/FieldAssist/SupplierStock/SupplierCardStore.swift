import Foundation

/// Plan NS P5 — a supplier added on this phone from the supplier's in-store card (§8, decision 12).
///
/// What the phone keeps of a card, without its links: the card's id, the supplier's name, supplies
/// line, branches, sheets (tab and branches covered, in the card's order) and columns, when the card
/// was signed, when it was added and last checked, and the branches the person chose. The links live
/// apart, in the Keychain (`SupplierCardStore.keychainAccount`), device-only.
struct CardSupplier: Codable, Equatable, Sendable, Identifiable {
    /// The card's id (`SupplierCardContract.isCardId`), fixed for its life.
    let cardId: String
    var name: String
    var supplies: String?
    var branches: [SupplierContract.Branch]
    /// The card's sheets without their links: slot `n` is the card's `n`th sheet (from 1), and the
    /// Keychain keeps the links in the same order.
    var sheets: [SupplierContract.Sheet]
    var columns: [String: String]?
    /// When the card held was signed (whole seconds since 1970): a card is replaced only by a newer one.
    var issuedAt: Int64
    var addedAt: Date
    /// When the licence host last answered for the card (a card, or one that wouldn't verify).
    var checkedAt: Date?
    /// The branch names the person chose when adding it; nil for every branch, including any a later
    /// card adds.
    var chosenBranches: [String]?

    var id: String { cardId }

    /// The id the supplier goes by on this phone (its copy's file name, the tool's reads). Never a
    /// company supplier's: a profile id can't start with `card-` and also be a card's 31 characters.
    var supplierId: String { Self.supplierId(cardId: cardId) }

    static func supplierId(cardId: String) -> String { "card-" + cardId }

    /// What the phone keeps of a verified card, and the card's links in the same order.
    init(card: SupplierCard, chosenBranches: [String]?, addedAt: Date) {
        cardId = card.cardId
        name = card.name
        supplies = card.supplies
        branches = card.branches
        sheets = card.sheets.enumerated().map { index, sheet in
            SupplierContract.Sheet(slot: index + 1, tab: sheet.tab, branches: sheet.branches)
        }
        columns = card.columns
        issuedAt = card.issuedAt
        self.addedAt = addedAt
        checkedAt = addedAt
        self.chosenBranches = SupplierCardChoice.normalised(chosenBranches, of: card.branches)
    }

    /// A newer card in place of `old`: the same card id and added time, the person's choice of
    /// branches kept where those branches are still on it, and checked now.
    init(replacing old: CardSupplier, with card: SupplierCard, chosenBranches: [String]?, now: Date) {
        self.init(card: card, chosenBranches: chosenBranches, addedAt: old.addedAt)
        checkedAt = now
    }

    /// The supplier this phone reads: only the chosen branches (all when none were chosen, or none of
    /// the chosen are on the card any more), and only the sheets that cover one of them. Nil when no
    /// sheet is left. A single branch is answered first when there is no location.
    func definition() -> SupplierDefinition? {
        let chosen = SupplierCardChoice.branches(chosenBranches, of: branches)
        let keys = Set(chosen.map { SupplierContract.branchKey($0.name) })
        let read = sheets.filter { sheet in
            guard !keys.isEmpty, let covered = sheet.branches else { return true }
            return covered.contains { keys.contains(SupplierContract.branchKey($0)) }
        }
        guard !read.isEmpty else { return nil }
        return SupplierDefinition(id: supplierId, name: name, supplies: supplies, access: .link, sheets: read,
                                  branches: chosen, defaultBranch: chosen.count == 1 ? chosen[0].name : nil,
                                  columns: SupplierColumnNames(columns), origin: .card(cardId))
    }
}

/// Which of a card's branches the person reads. Pure.
enum SupplierCardChoice {
    /// The chosen names that are on the card, in the card's order; nil when that is every branch or
    /// none (both mean every branch).
    static func normalised(_ chosen: [String]?, of branches: [SupplierContract.Branch]) -> [String]? {
        guard let chosen else { return nil }
        let keys = Set(chosen.map(SupplierContract.branchKey))
        let kept = branches.filter { keys.contains(SupplierContract.branchKey($0.name)) }.map(\.name)
        return kept.isEmpty || kept.count == branches.count ? nil : kept
    }

    /// The branches read: the chosen ones still on the card, or every branch.
    static func branches(_ chosen: [String]?, of branches: [SupplierContract.Branch]) -> [SupplierContract.Branch] {
        guard let kept = normalised(chosen, of: branches) else { return branches }
        let keys = Set(kept.map(SupplierContract.branchKey))
        return branches.filter { keys.contains(SupplierContract.branchKey($0.name)) }
    }
}

/// Everything the phone keeps of its card suppliers, in one file.
struct SupplierCardFile: Codable, Equatable, Sendable {
    var version = 1
    var suppliers: [CardSupplier] = []
    /// Withdrawals still to be said once: "<name>'s stock list was withdrawn …". Names only.
    var withdrawnNames: [String] = []
}

/// The card suppliers' store (Plan NS P5): `Application Support/FieldAssist/supplier-cards/cards.v1.json`
/// (first-unlock protection, excluded from backup) for what is kept of each card, and one device-only
/// Keychain item, `supplierStock.cards`, for their links by card id, so a link reaches no backup and no
/// file. The links are written first and the file second, and both are read together: a link with no
/// card in the file is never read, and is dropped at the next save. Registered in `DataStoreRegistry`
/// as `supplierCardSuppliers` and `supplierCardLinks`.
struct SupplierCardStore {
    static let keychainAccount = "supplierStock.cards"
    static let folderName = "supplier-cards"
    static let fileName = "cards.v1.json"
    static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    var readFile: () -> Data?
    var writeFile: (Data?) throws -> Void
    var readLinks: () -> Data?
    var writeLinks: (Data?) throws -> Void

    /// The phone's own: the protected container and the Keychain. `directory` is for tests.
    static func device(directory: URL? = nil) -> SupplierCardStore {
        let folder = (directory ?? DeliveryQueueStore.defaultDirectory()).appendingPathComponent(folderName, isDirectory: true)
        let url = folder.appendingPathComponent(fileName)
        return SupplierCardStore(
            readFile: { try? Data(contentsOf: url) },
            writeFile: { data in
                guard let data else {
                    try? FileManager.default.removeItem(at: folder)
                    return
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: SupplierCardStore.fileProtection])
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                for target in [folder, url] {
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    var item = target
                    try? item.setResourceValues(values)
                }
            },
            readLinks: { try? KeychainService.readData(for: SupplierCardStore.keychainAccount) },
            writeLinks: { data in
                guard let data else {
                    try? KeychainService.deleteItem(SupplierCardStore.keychainAccount)
                    return
                }
                try KeychainService.upsertDataAtomically(data, for: SupplierCardStore.keychainAccount, accessibility: .afterFirstUnlockThisDeviceOnly)
            })
    }

    func load() -> SupplierCardFile {
        guard let data = readFile(), let file = try? JSONDecoder().decode(SupplierCardFile.self, from: data) else {
            return SupplierCardFile()
        }
        // Only cards this app could have kept: a card id, and one entry per card.
        var seen = Set<String>()
        let suppliers = file.suppliers.filter { SupplierCardContract.isCardId($0.cardId) && seen.insert($0.cardId).inserted }
        return SupplierCardFile(version: file.version, suppliers: suppliers, withdrawnNames: file.withdrawnNames)
    }

    /// Each kept card's links, in its sheets' order. Never shown or logged.
    func links() -> [String: [String]] {
        guard let data = readLinks(), let links = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return links
    }

    /// Keep `file`, with `links` for its cards only. Links first, so a card in the file always has
    /// its links; nothing at all deletes both.
    func save(_ file: SupplierCardFile, links: [String: [String]]) throws {
        let ids = Set(file.suppliers.map(\.cardId))
        let kept = links.filter { ids.contains($0.key) }
        try writeLinks(kept.isEmpty ? nil : JSONEncoder().encode(kept))
        if file.suppliers.isEmpty, file.withdrawnNames.isEmpty {
            try writeFile(nil)
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try writeFile(encoder.encode(file))
        }
    }

    /// Delete every card supplier and its links (Settings' erase, a forgotten phone).
    func removeEverything() {
        try? writeLinks(nil)
        try? writeFile(nil)
    }

    static func removeAll() { device().removeEverything() }
}
