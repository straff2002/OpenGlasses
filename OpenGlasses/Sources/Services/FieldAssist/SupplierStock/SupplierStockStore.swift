import Foundation

/// The last copy of each supplier's list (Plan NS §3): one JSON file per supplier in
/// `Application Support/FieldAssist/supplier-stock/`, with the first-unlock protection class and
/// **excluded from backup** (a restored phone reads fresh figures rather than trusting old ones).
/// Written beside the current one and checked before it takes its place. Deleted when the supplier
/// leaves the profile or the profile is forgotten. Holds part numbers, descriptions, branches and
/// figures, and a digest of the sheet — never its link. Registered in `DataStoreRegistry` as
/// `supplierStockSnapshot`.
@MainActor
final class SupplierStockSnapshotStore: ObservableObject {

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    nonisolated static let folderName = "supplier-stock"

    @Published private(set) var snapshots: [String: SupplierStockSnapshot] = [:]

    let folder: URL

    init(directory: URL? = nil) {
        folder = (directory ?? DeliveryQueueStore.defaultDirectory()).appendingPathComponent(Self.folderName, isDirectory: true)
        prepareFolder()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasSuffix(".json") && !name.hasSuffix(".incoming.json") {
            let id = String(name.dropLast(".json".count))
            guard SupplierContract.isSupplierId(id), let data = try? Data(contentsOf: fileURL(id)),
                  let snapshot = try? JSONDecoder().decode(SupplierStockSnapshot.self, from: data),
                  snapshot.supplierId == id else { continue }
            snapshots[id] = snapshot
        }
    }

    func snapshot(for supplierId: String) -> SupplierStockSnapshot? { snapshots[supplierId] }

    /// Keep `snapshot` as its supplier's copy. False, and nothing changed, when it can't be written.
    @discardableResult
    func replace(_ snapshot: SupplierStockSnapshot) -> Bool {
        let id = snapshot.supplierId
        guard SupplierContract.isSupplierId(id) else { return false }
        prepareFolder()
        let current = fileURL(id), incoming = folder.appendingPathComponent("\(id).incoming.json")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            guard (try? JSONDecoder().decode(SupplierStockSnapshot.self, from: data)) == snapshot else { return false }
            try data.write(to: incoming, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if FileManager.default.fileExists(atPath: current.path) {
                _ = try FileManager.default.replaceItemAt(current, withItemAt: incoming)
            } else {
                try FileManager.default.moveItem(at: incoming, to: current)
            }
            try? FileManager.default.setAttributes([.protectionKey: Self.fileProtection], ofItemAtPath: current.path)
            Self.excludeFromBackup(current)
        } catch {
            try? FileManager.default.removeItem(at: incoming)
            return false
        }
        snapshots[id] = snapshot
        return true
    }

    /// Delete one supplier's copy.
    func retire(_ supplierId: String) {
        snapshots[supplierId] = nil
        guard SupplierContract.isSupplierId(supplierId) else { return }
        try? FileManager.default.removeItem(at: fileURL(supplierId))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(supplierId).incoming.json"))
    }

    /// Delete every copy except those of `ids`: the suppliers still in force.
    func retain(only ids: Set<String>) {
        for id in Set(snapshots.keys).subtracting(ids) { retire(id) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            let id = name.replacingOccurrences(of: ".incoming.json", with: "").replacingOccurrences(of: ".json", with: "")
            if !ids.contains(id) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
    }

    /// Delete every copy and the folder.
    func retireAll() {
        snapshots = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    func fileURL(_ supplierId: String) -> URL { folder.appendingPathComponent("\(supplierId).json") }

    private func prepareFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: Self.fileProtection])
        Self.excludeFromBackup(folder)
    }

    nonisolated private static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
    }
}

/// The supplier a phone with no company pasted (decision 6): its name, link and branch in one
/// device-only Keychain item, so the link reaches no backup and no profile. Registered in
/// `DataStoreRegistry` as `supplierStockPersonalLink`.
struct SupplierPersonalLinkStore {
    static let keychainAccount = "supplierStock.personal"

    var read: () -> Data? = { try? KeychainService.readData(for: keychainAccount) }
    var write: (Data) throws -> Void = {
        try KeychainService.upsertDataAtomically($0, for: keychainAccount, accessibility: .afterFirstUnlockThisDeviceOnly)
    }
    var erase: () -> Void = { try? KeychainService.deleteItem(keychainAccount) }

    static var device: SupplierPersonalLinkStore { SupplierPersonalLinkStore() }

    func load() -> PersonalSupplier? {
        read().flatMap { try? JSONDecoder().decode(PersonalSupplier.self, from: $0) }
    }

    func save(_ supplier: PersonalSupplier) throws {
        try write(try JSONEncoder().encode(supplier))
    }

    static func removeAll() { device.erase() }
}
