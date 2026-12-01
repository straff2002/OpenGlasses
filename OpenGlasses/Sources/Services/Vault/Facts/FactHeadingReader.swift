import Foundation

/// What one heading says, when all of it can be read (Plan MV P0): the quantity, the conditions,
/// the unit and the models. Deterministic, and it never guesses.
///
/// **All or nothing.** Every word has to be one the vocabulary has, one the vault's model list has,
/// or one of the few that join them. One word that isn't, a footnote marker, two quantities, two
/// values of one condition ("natural and LP"), or a condition that could belong to only some of the models named
/// makes the whole heading unread. It then limits nothing, and is said as it is printed. A row
/// named "Low, all other models" must never be taken for all models, nor one named "Low, QX4260C
/// with the kit" for the QX4260C.
struct FactHeadingReader {

    let vocabulary: FactVocabulary
    let models: FactModelList

    struct Result: Equatable {
        var conditions: [FactCondition] = []
        var quantities: [String] = []
        var scope: FactScope.Part = .unstated
        /// The unit printed in the heading, when it prints exactly one.
        var unit: String?
        /// It prints a unit, or several.
        var printsUnit = false
        /// Every word was read.
        var isRead = true
        /// Nothing in the heading but its unit and a word that names nothing ("Value").
        var isPlain = false
    }

    enum Place: Equatable {
        /// A row's name, or a cell that says which row it is, under the column headed `label`.
        case row(label: String?)
        /// A value column's heading. `unit` is the one the table's reader found for it.
        case column(unit: String?)
        /// A cell of a "Fits" or "Models" column.
        case models
    }

    /// A word or a phrase of a heading, in the order printed.
    private enum Item: Equatable {
        case all, except, only
        case join
        case models([FactModelList.Model], names: [String])
        case value

        var isModels: Bool {
            if case .models = self { return true }
            return false
        }
    }

    func read(_ printed: String, at place: Place) -> Result {
        var result = Result()
        let stripped = TableExtractor.withoutMarkers(printed)
        var text = stripped.body
        // A marker points to a note that may say which models or conditions the heading leaves out.
        var isWhole = stripped.markers.isEmpty
        if case .column(let columnUnit) = place {
            let taken = vocabulary.takingUnits(from: text, columnUnit: columnUnit)
            text = taken.text
            result.printsUnit = !taken.units.isEmpty
            if taken.units.count == 1 { result.unit = taken.units[0] }
            if taken.units.count > 1 { isWhole = false }
            if vocabulary.plainHeadings.contains(FactText.phraseKey(text)) || FactText.words(text).isEmpty {
                result.isPlain = true
                result.isRead = isWhole
                result.scope = isWhole ? .unstated : .unread
                return result
            }
        }

        let words = FactText.words(text)
        var items: [Item] = []
        var values: [String: Set<String>] = [:]
        var order: [FactCondition] = []
        var hasModelWord = false
        var label: String?
        if case .row(let given) = place { label = given }
        let condition = label.flatMap(vocabulary.condition(headedBy:))
        let takesGroups = place == .models
            || label.map { vocabulary.modelHeadings.contains(FactText.phraseKey($0)) } == true

        func add(_ name: String, _ value: String) {
            items.append(.value)
            if values[name, default: []].insert(value).inserted { order.append(FactCondition(name: name, value: value)) }
        }

        var index = 0
        while index < words.count {
            if let (item, length) = Self.scopeWords(in: words, at: index) {
                items.append(item)
                index += length
                continue
            }
            if let (meaning, length) = vocabulary.meaning(in: words, at: index) {
                switch meaning {
                case .quantity(let name): if !result.quantities.contains(name) { result.quantities.append(name) }
                case .value(let name, let value): add(name, value)
                case .unit, .held: isWhole = false
                }
                index += length
                continue
            }
            let word = words[index]
            if let condition, let value = condition.values.first(where: { $0.keyedWords.contains(word.key) }) {
                add(condition.name, value.name)
            } else if word.hasDigit, let named = models.resolve(word: word.raw, groups: takesGroups) {
                items.append(.models(named.models, names: named.names))
            } else if Self.joiners.contains(word.key) {
                items.append(.join)
            } else if Self.modelWords.contains(word.key) {
                hasModelWord = true
            } else {
                isWhole = false
            }
            index += 1
        }

        if values.values.contains(where: { $0.count > 1 }) || result.quantities.count > 1 { isWhole = false }
        if hasModelWord, !items.contains(where: \.isModels) { isWhole = false }
        let scope = isWhole ? scopePart(items) : nil
        result.isRead = scope != nil
        result.scope = scope ?? .unread
        // A condition beside something that couldn't be read may not be the whole of it.
        result.conditions = scope == nil ? [] : order
        return result
    }

    // MARK: - The scope

    private static let joiners: Set<String> = ["and", "or", "&"]
    private static let modelWords: Set<String> = Set(["model", "models", "unit", "units"].map(FactText.phraseKey))
    private static let scopePhrases: [(words: [String], item: Item)] = [
        (["all", "model"], .all), (["all", "unit"], .all), (["all", "size"], .all),
        (["except", "for"], .except), (["other", "than"], .except),
        (["except"], .except), (["excluding"], .except), (["only"], .only),
    ]

    private static func scopeWords(in words: [FactText.Word], at index: Int) -> (Item, Int)? {
        for phrase in scopePhrases where index + phrase.words.count <= words.count {
            let keys = words[index..<(index + phrase.words.count)].map(\.key)
            if keys == phrase.words { return (phrase.item, phrase.words.count) }
        }
        return nil
    }

    /// The four things a heading can say about models, or nil for anything else: nothing, "all
    /// models", "all models except A, B", and "A, B" with or without "only".
    private func scopePart(_ items: [Item]) -> FactScope.Part? {
        var named: [FactModelList.Model] = []
        var names: [String] = []
        for case .models(let listed, let printed) in items {
            for model in listed where !named.contains(model) { named.append(model) }
            for name in printed where !names.contains(name) { names.append(name) }
        }
        // "and" joins two models, and nothing else.
        for (index, item) in items.enumerated() where item == .join {
            guard index > 0, index + 1 < items.count, items[index - 1].isModels, items[index + 1].isModels else {
                return nil
            }
        }
        let said = items.filter { $0 != .join }
        var shape: [Item] = []
        for item in said where item != .value {
            // A run of models is one list.
            if item.isModels, shape.last?.isModels == true { continue }
            shape.append(item)
        }
        if let first = said.firstIndex(where: \.isModels), let last = said.lastIndex(where: \.isModels) {
            // A condition after "except", or among or after several models, may be about only some
            // of them.
            let exceptAt = said.firstIndex(of: .except)
            for (index, item) in said.enumerated() where item == .value {
                if let exceptAt, index > exceptAt { return nil }
                if index > first, index < last || last > first { return nil }
            }
        }
        switch shape.count {
        case 0: return FactScope.Part.unstated
        case 1 where shape[0] == .all: return FactScope.Part.all
        case 1 where shape[0].isModels,
             2 where shape[0].isModels && shape[1] == .only,
             2 where shape[0] == .only && shape[1].isModels:
            return FactScope.Part.naming(named, names: names, except: false, in: models)
        case 3 where shape[0] == .all && shape[1] == .except && shape[2].isModels:
            return FactScope.Part.naming(named, names: names, except: true, in: models)
        default: return nil
        }
    }

    // MARK: - A table's title

    /// What the headings over a table say. A title is mostly prose, so it isn't read whole: each of
    /// its parts, between commas, dashes and brackets, is read by itself.
    struct Title: Equatable {
        var conditions: [FactCondition] = []
        /// Every quantity named anywhere in it.
        var quantities: [String] = []
        /// Units printed in it.
        var units: [String] = []
        var scope: FactScope.Part = .unstated
        var isRead = true
    }

    /// Read a table's title, or one of the headings over it.
    ///
    /// - A model's own heading (`FactModelList.isModelsOwn`) limits the table to that model. Any
    ///   other heading that names one is read as below, so it never limits by that alone.
    /// - A part that is only models or conditions ("Manifold pressure, LP") is read. Two parts that
    ///   both name models, or that disagree about a condition, leave the title unread.
    /// - A part of prose that mentions a model, a condition, or a word such as "except", "only" or
    ///   "not" could limit the table in a way this can't read, so it leaves the title unread. The
    ///   series' own name limits nothing.
    func readTitle(_ printed: String) -> Title {
        var title = Title()
        if let own = models.models.first(where: { $0.headings.contains(printed) }) {
            title.scope = .naming([own], names: [own.name], except: false, in: models)
            return title
        }
        let (text, markers) = TableExtractor.withoutMarkers(CoreCitation.read(printed).title)
        title.isRead = markers.isEmpty
        title.units = vocabulary.takingUnits(from: text).units
        // The words of the parts that couldn't be read. A part read in full says all it means, its
        // "only" or "except" included.
        var prose: [FactText.Word] = []
        for segment in text.components(separatedBy: CharacterSet(charactersIn: ",;:()[]\u{2013}\u{2014}")) {
            let words = FactText.words(segment)
            guard !words.isEmpty else { continue }
            let read = self.read(segment, at: .row(label: nil))
            for name in read.quantities where !title.quantities.contains(name) { title.quantities.append(name) }
            guard read.isRead else {
                prose += words
                if mentionsALimit(segment, words: words) { title.isRead = false }
                continue
            }
            for condition in read.conditions where !title.conditions.contains(condition) {
                title.conditions.append(condition)
            }
            if read.scope != .unstated {
                if title.scope != .unstated { title.isRead = false }
                title.scope = read.scope
            }
        }
        let names = title.conditions.map(\.name)
        if Set(names).count != names.count { title.isRead = false }
        // "Not for, QX4260C": a limit read beside prose that turns it round.
        let hasLimit = title.scope.isLimited || !title.conditions.isEmpty
        if hasLimit, prose.contains(where: { Self.turningWords.contains($0.key) }) {
            title.isRead = false
        }
        if !title.isRead {
            title.scope = .unread
            title.conditions = []
        }
        return title
    }

    private static let turningWords: Set<String> = Set([
        "not", "no", "non", "without", "except", "excluding", "excludes", "other", "than", "only", "unless", "from",
        "to", "through", "before", "after", "and", "or",
    ].map(FactText.phraseKey))
    private static let limitingWords: Set<String> = Set([
        "except", "excluding", "excludes", "only", "not", "without", "other", "unless",
    ].map(FactText.phraseKey))

    private func mentionsALimit(_ segment: String, words: [FactText.Word]) -> Bool {
        if words.contains(where: { Self.limitingWords.contains($0.key) }) { return true }
        if VaultModelIndex.modelLikeTokens(in: segment).contains(where: { !models.namesSeries($0) }) { return true }
        var index = 0
        while index < words.count {
            if let (meaning, length) = vocabulary.meaning(in: words, at: index) {
                if case .value = meaning { return true }
                index += length
                continue
            }
            // "090 models", "the 090 series", "-090".
            let digits = words[index].raw
            if digits.allSatisfy({ $0.isNumber || $0 == "-" }), digits.contains(where: \.isNumber) {
                let beside = [index - 1, index + 1].filter(words.indices.contains).map { words[$0].key }
                if digits.hasPrefix("-") || beside.contains(where: { Self.seriesWords.contains($0) }) { return true }
            }
            index += 1
        }
        return false
    }

    private static let seriesWords: Set<String> = Set(["model", "unit", "series", "size"].map(FactText.phraseKey))
}
