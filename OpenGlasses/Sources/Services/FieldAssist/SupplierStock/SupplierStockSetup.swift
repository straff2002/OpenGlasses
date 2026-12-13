import Foundation

/// One supplier this phone reads (Plan NS §5–§6): from the company's profile, or — on a phone with
/// no company (decision 6) — the one link its owner pasted.
struct SupplierDefinition: Equatable, Sendable, Identifiable {
    enum Origin: Equatable, Sendable {
        /// The company's profile; each sheet's link is sealed under its slot.
        case company
        /// Pasted on this phone, kept device-only in the Keychain. Link way only.
        case personal
        /// Added on this phone from the supplier's in-store card (Plan NS P5), by the card's id; its
        /// links are kept device-only in the Keychain. Link way only.
        case card(String)
    }

    let id: String
    let name: String
    /// What it supplies, in the partner's words, for the tool's description. Nil when not given.
    var supplies: String? = nil
    let access: SupplierContract.Access
    /// The sheets this phone reads for the supplier: one per sealed link (the owner's change of
    /// 2026-12-03). A pasted supplier has one, in slot 0.
    let sheets: [SupplierContract.Sheet]
    /// The branches the company was given, each with what the partner gave of it. The phone ignores
    /// every row for another branch. Empty: every row.
    let branches: [SupplierContract.Branch]
    /// The company's own branch, answered first when there is no location (decision 5).
    let defaultBranch: String?
    let columns: SupplierColumnNames
    let origin: Origin

    var isCompany: Bool { if case .company = origin { return true } else { return false } }

    /// The card it was added from, for a supplier added on this phone from an in-store code.
    var cardId: String? { if case .card(let id) = origin { return id } else { return nil } }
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

    /// The suppliers in force. A phone in a company reads the company's (the profile's valid
    /// entries, at most ten, each id and sheet slot once); a phone with no company reads the one it
    /// pasted, by link. Then, on either (Plan NS P5), the suppliers added on this phone from their
    /// in-store cards, in the order they were added, while the whole stays within ten and, on a
    /// company phone, while the company allows them.
    static func resolve(profile: ConfigProfile?, personal: PersonalSupplier?, cards: [CardSupplier] = [],
                        cardsAllowed: Bool = true) -> Resolved {
        var resolved = resolveOwn(profile: profile, personal: personal)
        guard !cards.isEmpty else { return resolved }
        guard profile == nil || cardsAllowed else {
            resolved.dropped += cards.map { notUsed($0.name, String(localized: "your company has turned off suppliers added on this phone",
                                                                     comment: "Supplier stock settings: why a supplier added from its code is not read. Lower case, part of a sentence.")) }
            return resolved
        }
        var ids = Set(resolved.suppliers.map(\.id))
        for card in cards {
            guard let definition = card.definition(), ids.insert(definition.id).inserted else {
                resolved.dropped.append(notUsed(card.name, String(localized: "its card names no sheet for the branches chosen",
                                                                  comment: "Supplier stock settings: why a supplier added from its code is not read. Lower case, part of a sentence.")))
                continue
            }
            guard resolved.suppliers.count < SupplierContract.maximumSuppliers else {
                resolved.dropped.append(notUsed(card.name, String(localized: "this phone already reads ten suppliers' lists",
                                                                  comment: "Supplier stock settings: why a supplier added from its code is not read. Lower case, part of a sentence.")))
                continue
            }
            resolved.suppliers.append(definition)
        }
        return resolved
    }

    /// "Northside Supply: <why>", for Settings' "Not used on this phone".
    private static func notUsed(_ name: String, _ why: String) -> String { "\(name): \(why)" }

    /// The company's suppliers, or the pasted one.
    private static func resolveOwn(profile: ConfigProfile?, personal: PersonalSupplier?) -> Resolved {
        guard let profile else {
            guard let personal, personal.problem == nil else { return Resolved(suppliers: [], dropped: []) }
            let branch = personal.branch.flatMap { $0.isEmpty ? nil : $0 }
            return Resolved(suppliers: [SupplierDefinition(id: PersonalSupplier.id, name: personal.name, access: .link,
                                                          sheets: [.init(slot: 0)], branches: [], defaultBranch: branch,
                                                          columns: SupplierColumnNames(), origin: .personal)],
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
            let entrySlots = entry.sheets.map(\.slot)
            guard !ids.contains(entry.id), slots.isDisjoint(with: entrySlots), Set(entrySlots).count == entrySlots.count else {
                dropped.append("suppliers.\(entry.id): its id or a sheet's slot is used twice")
                continue
            }
            ids.insert(entry.id)
            slots.formUnion(entrySlots)
            kept.append(SupplierDefinition(id: entry.id, name: entry.name, supplies: entry.supplies, access: entry.access,
                                           sheets: entry.sheets, branches: entry.branches ?? [],
                                           defaultBranch: entry.defaultBranch,
                                           columns: SupplierColumnNames(entry.columns), origin: .company))
        }
        return Resolved(suppliers: kept, dropped: dropped)
    }

    /// Which supplier a question means: the one it names (or the words mention), the only one, or
    /// nil, when every supplier is read (the owner's change of 2026-12-03).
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

extension SupplierDefinition {
    /// What the partner gave of `branch`, matched without regard to case or spacing.
    func branch(named name: String) -> SupplierContract.Branch? {
        let key = SupplierContract.branchKey(name)
        return branches.first { SupplierContract.branchKey($0.name) == key }
    }

    /// The address the partner gave for `branch`.
    func address(of branch: String) -> String? { self.branch(named: branch)?.address }

    /// The city of `branch`, when the partner gave one that isn't the branch's own name.
    func city(of branch: String) -> String? {
        guard let city = self.branch(named: branch)?.city,
              SupplierContract.branchKey(city) != SupplierContract.branchKey(branch) else { return nil }
        return city
    }

    /// Each branch's city by `SupplierContract.branchKey`, for the sentences.
    var cities: [String: String] {
        var cities: [String: String] = [:]
        for branch in branches { if let city = city(of: branch.name) { cities[SupplierContract.branchKey(branch.name)] = city } }
        return cities
    }

    /// Only the rows for the company's branches (the owner's change of 2026-12-03). Pure.
    func companyRows(_ lines: [SupplierStockSnapshot.Line]) -> [SupplierStockSnapshot.Line] {
        lines.filter { SupplierContract.isCompanyBranch($0.branch, branches: branches) }
    }

    /// Every address this supplier's branches give.
    var addresses: [String] { branches.compactMap(\.address) }
}
