import Foundation

/// The models a fact's scope is read against (Plan MV P0): the vault's own (`VaultModelIndex`),
/// each with every spelling its heading lists. Pure.
///
/// A spelling counts only when it is **exactly** one a heading lists, hyphens, spaces and case
/// aside, and only one model lists it. A near spelling is another product, never this one.
struct FactModelList: Equatable {

    struct Model: Equatable, Hashable {
        /// The model section's short name.
        let name: String
        /// The whole headings it is listed under: usually one.
        let headings: [String]
        /// Every spelling, as `EquipmentRecognition.normalised` writes it.
        let spellings: [String]
    }

    let models: [Model]
    /// What every model's name begins with, up to the digits that tell them apart. Nil when they
    /// aren't all one series.
    let stem: String?

    /// The index lists some machine, a topic or a kit included: enough to say a unit isn't one of
    /// the vault's, though not to say which of them it is.
    private let namesMachines: Bool

    var isEmpty: Bool { models.isEmpty }

    /// Whether `heading` is a model's own: one model and nothing else before its brackets. The
    /// index also lists a topic that names one ("Pressures, QX4100A only") and a kit ("Conversion
    /// kit KT2088A"). Taken for a model, a topic would share its model's spellings, so neither could
    /// be told for certain, and a kit's values would be hidden from every unit that may have it.
    static func isModelsOwn(_ heading: String) -> Bool {
        let name = heading.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !name.contains(where: \.isWhitespace)
    }

    init(index: VaultModelIndex) {
        namesMachines = !index.models.isEmpty
        var models: [Model] = []
        for section in index.models where Self.isModelsOwn(section.heading) {
            let spellings = Set((section.tokens + [section.name]).map(EquipmentRecognition.normalised))
            let key = EquipmentRecognition.normalised(section.name)
            // The same model under a second heading is one model, not two that share a spelling.
            if let at = models.firstIndex(where: { EquipmentRecognition.normalised($0.name) == key }) {
                let known = models[at]
                models[at] = Model(name: known.name, headings: known.headings + [section.heading],
                                   spellings: Set(known.spellings).union(spellings).sorted())
            } else {
                models.append(Model(name: section.name, headings: [section.heading], spellings: spellings.sorted()))
            }
        }
        self.models = models

        var stem = index.seriesStem
        while let last = stem?.last, last.isNumber { stem?.removeLast() }
        let names = models.map { EquipmentRecognition.normalised($0.name) }
        self.stem = stem.flatMap { start in !start.isEmpty && names.allSatisfy { $0.hasPrefix(start) } ? start : nil }
    }

    // MARK: - Spellings in a heading

    /// The one model `token` is a listed spelling of.
    func model(spelled token: String) -> Model? {
        let wanted = EquipmentRecognition.normalised(token)
        guard !wanted.isEmpty else { return nil }
        let hits = models.filter { $0.spellings.contains(wanted) }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Whether `token` names the whole series and so limits nothing: every model lists it, or it is
    /// the series' start with no digits after it.
    func namesSeries(_ token: String) -> Bool {
        let wanted = EquipmentRecognition.normalised(token)
        guard !models.isEmpty, !wanted.isEmpty else { return false }
        if models.allSatisfy({ $0.spellings.contains(wanted) }) { return true }
        guard let stem, wanted.hasPrefix(stem) else { return false }
        return !wanted.dropFirst(stem.count).contains(where: \.isNumber)
    }

    /// The models of an input group written as its digits alone ("090"): those whose name has
    /// exactly those digits straight after the series' start. Empty when any model has the same
    /// digits anywhere else in its name, since the group could then be either.
    func group(_ digits: String) -> [Model] {
        guard let stem, digits.count >= 2, digits.allSatisfy(\.isNumber) else { return [] }
        var group: [Model] = []
        for model in models {
            let rest = EquipmentRecognition.normalised(model.name).dropFirst(stem.count)
            let runs = rest.split(whereSeparator: { !$0.isNumber }).map(String.init)
            if runs.dropFirst().contains(digits) { return [] }
            if rest.first?.isNumber == true, runs.first == digits { group.append(model) }
        }
        return group
    }

    /// The models one word of a heading names, and the names to say them by; nil when any part of
    /// it isn't certain. `groups` says the heading is a column of models, where digits alone are an
    /// input group; anywhere else they could be a temperature or a rate.
    func resolve(word: String, groups: Bool) -> (models: [Model], names: [String])? {
        var parts = word.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let written = parts.first else { return nil }
        let first = written.hasPrefix("-") ? String(written.dropFirst()) : written
        if parts.count == 1, first.allSatisfy(\.isNumber) {
            let found = groups ? group(first) : []
            return found.isEmpty ? nil : (found, [first])
        }
        guard let model = self.model(spelled: first) else { return nil }
        parts.removeFirst()
        var found = [model], names = [first]
        for part in parts {
            // "QX4236C/48C": the end of the first spelling, in the same digits and letters, replaced.
            guard let spelling = Self.replacingEnd(of: first, with: part), let other = self.model(spelled: spelling) else {
                return nil
            }
            if !found.contains(other) { found.append(other) }
            names.append(spelling)
        }
        return (found, names)
    }

    static func replacingEnd(of spelling: String, with end: String) -> String? {
        func shape(_ text: Substring) -> [Int] { text.map { $0.isNumber ? 0 : ($0.isLetter ? 1 : 2) } }
        guard !end.isEmpty, end.count < spelling.count, !shape(end[...]).contains(2),
              shape(spelling.suffix(end.count)) == shape(end[...]) else { return nil }
        return String(spelling.dropLast(end.count)) + end
    }

    // MARK: - The unit on the job

    /// The listed model `equipment` is, or nil when it can't be told for certain: a unit the vault
    /// doesn't list, a member of its series no size claims, or one whose model as stated isn't a
    /// listed spelling or part of exactly one model's.
    func model(of equipment: EquipmentIdentity) -> Model? {
        let underHeading = models.filter { $0.headings.contains(equipment.heading) }
        func unlessAnother(_ model: Model) -> Model? {
            underHeading.isEmpty || underHeading == [model] ? model : nil
        }
        guard let stated = equipment.statedModel else {
            if let exact = model(spelled: equipment.modelToken) { return unlessAnother(exact) }
            return underHeading.count == 1 ? underHeading[0] : nil
        }
        if let exact = model(spelled: stated) { return unlessAnother(exact) }
        // Said short: part of one model's spelling and no other's, and the section it was matched to.
        let said = EquipmentRecognition.normalised(stated)
        guard !equipment.isSeriesMember, said.count >= VaultModelIndex.headingMinimumLength else { return nil }
        let holders = models.filter { $0.spellings.contains { $0.contains(said) } }
        return holders.count == 1 && underHeading == holders ? holders[0] : nil
    }

    /// Whether the vault can't speak for this unit at all: a machine named that its models and its
    /// series don't cover. Never, for a vault that names no machines.
    func isUncovered(_ equipment: EquipmentIdentity) -> Bool {
        namesMachines && equipment.isOutOfVault && model(of: equipment) == nil
    }
}

/// Which models a fact is for, as its headings print it (Plan MV P0).
///
/// A fact sits under up to three headings: its table's, its row's and its column's. Each is read by
/// itself ([[FactHeadingReader]]), and a heading with a word in it that can't be placed is
/// **unread**, whatever else it says.
///
/// - **Excluded** needs a heading read in full that says so: a list the unit's model isn't on, or
///   an "all models except" it is named in. It holds for every spelling of the model.
/// - **Unread** is never hidden: a heading couldn't be read, or the unit isn't certainly one of the
///   vault's models. The fact is given with its headings as printed, or asked about.
/// - **Applies** needs every heading read.
struct FactScope: Equatable {

    /// What one heading says about models.
    enum Reading: Equatable {
        /// It was read in full and names no model.
        case unstated
        /// "All models".
        case all
        /// The models it lists, by the names printed.
        case only([String])
        /// "All models except" these, by the names printed.
        case allExcept([String])
        /// Not everything in it could be read, so nothing in it limits the fact.
        case unread
    }

    struct Part: Equatable {
        let reading: Reading
        /// The listed models it is for and not for. Both empty unless it names some.
        let covered: [FactModelList.Model]
        let excluded: [FactModelList.Model]

        static let unstated = Part(reading: .unstated, covered: [], excluded: [])
        static let all = Part(reading: .all, covered: [], excluded: [])
        static let unread = Part(reading: .unread, covered: [], excluded: [])

        /// A heading that lists `named`, or every model but them.
        static func naming(_ named: [FactModelList.Model], names: [String], except: Bool, in list: FactModelList) -> Part {
            let others = list.models.filter { !named.contains($0) }
            return except ? Part(reading: .allExcept(names), covered: others, excluded: named)
                : Part(reading: .only(names), covered: named, excluded: others)
        }

        /// Names some models, so it can be for one unit and not another.
        var isLimited: Bool {
            switch reading {
            case .only, .allExcept: return true
            case .unstated, .all, .unread: return false
            }
        }
    }

    enum Verdict: String, Equatable {
        case applies, excluded, unread
    }

    /// The headings' readings, outermost first.
    let parts: [Part]
    /// The vault's models, to find the unit among.
    let list: FactModelList

    /// Any heading couldn't be read in full.
    var isUnread: Bool { parts.contains { $0.reading == .unread } }
    /// Some heading names models, so whether the fact applies depends on the unit.
    var isLimited: Bool { parts.contains(where: \.isLimited) }

    /// Whether the fact is for the unit on the job. With no unit, a fact that names no models
    /// applies and one that does can't be told yet, so it is unread and never hidden.
    func applies(to equipment: EquipmentIdentity?) -> Verdict {
        guard let equipment else { return isUnread || isLimited ? .unread : .applies }
        if list.isUncovered(equipment) { return .unread }
        return verdict(for: list.model(of: equipment))
    }

    /// The same for a listed model; nil is a unit that can't be told for certain.
    func verdict(for model: FactModelList.Model?) -> Verdict {
        if let model, parts.contains(where: { $0.isLimited && $0.excluded.contains(model) }) { return .excluded }
        if isUnread { return .unread }
        guard isLimited else { return .applies }
        return model == nil ? .unread : .applies
    }

    /// The listed models the fact is for, when every heading was read.
    var coveredModels: [FactModelList.Model]? {
        isUnread ? nil : list.models.filter { verdict(for: $0) == .applies }
    }
}
