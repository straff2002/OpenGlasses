import Foundation

/// One supplier this phone reads (Plan NS §5–§6): from the company's profile, or — on a phone with
/// no company (decision 6) — the one link its owner pasted.
struct SupplierDefinition: Equatable, Sendable, Identifiable {
    enum Origin: Equatable, Sendable {
        /// The company's profile; the link is sealed under `slot`.
        case company(slot: Int)
        /// Pasted on this phone, kept device-only in the Keychain. Link way only.
        case personal
    }

    let id: String
    let name: String
    let access: SupplierContract.Access
    let branches: [String]
    /// The company's own branch, answered first (decision 5).
    let defaultBranch: String?
    let tab: String?
    let columns: SupplierColumnNames
    let origin: Origin

    var isCompany: Bool { if case .company = origin { return true } else { return false } }
}

/// The supplier a phone with no company pasted (decision 6): a name, the link, and a branch.
struct PersonalSupplier: Codable, Equatable, Sendable {
    static let id = "personal"

    var name: String
    var link: String
    var branch: String?

    /// Nil unless the name is plain text and the link one this app reads.
    var problem: String? {
        if !SupplierContract.isPlainText(name, limit: SupplierContract.nameLimit) {
            return String(localized: "Give the supplier a name of up to 60 characters.",
                          comment: "Supplier stock settings: why a pasted supplier was not saved.")
        }
        if let branch, !SupplierContract.isPlainText(branch, limit: SupplierContract.nameLimit) {
            return String(localized: "A branch name is up to 60 characters.",
                          comment: "Supplier stock settings: why a pasted supplier was not saved.")
        }
        if SupplierSheetReference(link: link) == nil {
            return String(localized: "That isn't a Google Sheets link. Copy the link from the sheet's Share button.",
                          comment: "Supplier stock settings: why a pasted supplier was not saved.")
        }
        return nil
    }
}

enum SupplierStockSetup {

    struct Resolved: Equatable, Sendable {
        var suppliers: [SupplierDefinition]
        /// Each profile entry that was dropped, with why: for the profile report and Settings.
        var dropped: [String]
    }

    /// The suppliers in force. A phone in a company reads only the company's (the profile's valid
    /// entries, at most three, each id and slot once); a phone with no company reads the one it
    /// pasted, by link.
    static func resolve(profile: ConfigProfile?, personal: PersonalSupplier?) -> Resolved {
        guard let profile else {
            guard let personal, personal.problem == nil else { return Resolved(suppliers: [], dropped: []) }
            let branch = personal.branch.flatMap { $0.isEmpty ? nil : $0 }
            return Resolved(suppliers: [SupplierDefinition(id: PersonalSupplier.id, name: personal.name, access: .link,
                                                          branches: branch.map { [$0] } ?? [], defaultBranch: branch,
                                                          tab: nil, columns: SupplierColumnNames(), origin: .personal)],
                            dropped: [])
        }
        var kept: [SupplierDefinition] = []
        var dropped: [String] = []
        var ids = Set<String>(), slots = Set<Int>()
        for entry in profile.suppliers?.entries ?? [] {
            guard let entry else {
                dropped.append("suppliers: an entry this app can't read")
                continue
            }
            if let problem = SupplierContract.entryProblem(entry) {
                dropped.append(problem)
                continue
            }
            guard kept.count < SupplierContract.maximumSuppliers else {
                dropped.append("suppliers.\(entry.id): more than \(SupplierContract.maximumSuppliers) suppliers")
                continue
            }
            guard ids.insert(entry.id).inserted, slots.insert(entry.slot).inserted else {
                dropped.append("suppliers.\(entry.id): its id or slot is used twice")
                continue
            }
            kept.append(SupplierDefinition(id: entry.id, name: entry.name, access: entry.access, branches: entry.branches ?? [],
                                           defaultBranch: entry.defaultBranch, tab: entry.tab,
                                           columns: SupplierColumnNames(entry.columns), origin: .company(slot: entry.slot)))
        }
        return Resolved(suppliers: kept, dropped: dropped)
    }

    /// Which supplier a question means: the one it names, the only one, or nil to ask.
    static func pick(_ suppliers: [SupplierDefinition], named: String?, words: String) -> SupplierDefinition? {
        if let named = named?.trimmingCharacters(in: .whitespacesAndNewlines), !named.isEmpty {
            let wanted = named.lowercased()
            if let exact = suppliers.first(where: { $0.id == wanted || $0.name.lowercased() == wanted }) { return exact }
            let found = suppliers.filter { $0.name.lowercased().contains(wanted) || wanted.contains($0.name.lowercased())
                || firstWord($0.name).map(wanted.contains) == true }
            if found.count == 1 { return found[0] }
        }
        if suppliers.count == 1 { return suppliers[0] }
        let text = words.lowercased()
        let mentioned = suppliers.filter { supplier in
            text.contains(supplier.name.lowercased()) || firstWord(supplier.name).map(text.contains) == true
        }
        return mentioned.count == 1 ? mentioned[0] : nil
    }

    /// "northside" of "Northside Supply": how a technician usually says it.
    private static func firstWord(_ name: String) -> String? {
        name.lowercased().split(separator: " ").first.map(String.init).flatMap { $0.count >= 4 ? $0 : nil }
    }
}
