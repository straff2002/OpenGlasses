import Foundation

/// Finds the one fact a question is about, asks for what would tell several apart, or gives nothing
/// (Plan MV P0). Pure: no model is involved, and there is no nearest match.
///
/// **Every word counts.** A question is answered only when each of its words is understood: a
/// quantity, a condition, a unit, a model, a code, a heading as printed, or a word that changes
/// nothing. "Nameplate manifold pressure", "the manifold on the low side", "manifold at 8,000 feet"
/// and "not low fire" each have a word this can't place, so each gets nothing rather than the value
/// for a different question. That holds for the technician's own turn when a model filled in the
/// arguments: a word the model dropped stops the answer.
///
/// **What is said must be printed.** A condition the question names has to be in the fact's own
/// headings. The one exception is a table that splits this quantity by that condition in other rows
/// or columns, where a heading that doesn't name it is for either. "Manifold pressure on propane"
/// never gets a value from a table that says nothing of fuel.
struct FactResolver {

    /// What a lookup asks. The arguments are the model's; `turn` is the technician's own words.
    struct Request: Equatable {
        var what: String?
        var condition: String?
        var turn: String?
        /// The unit on the job.
        var equipment: EquipmentIdentity?
    }

    enum Outcome: Equatable {
        case fact(ManualFact, FactAnswer)
        case question(Question)
        case nothing(Reason)
        /// The same thing printed in two places that don't say the same (Plan MV P2): a vault's own
        /// file and an imported manual, or two manuals. Neither is the answer, so each is given as
        /// printed with where it is, and nothing treats either as certain.
        case disputed([ManualFact])
    }

    /// What would tell the facts apart, and only that.
    struct Question: Equatable {
        enum Part: Equatable {
            /// Which model. `models` are the ones the facts are for.
            case model(models: [String])
            /// Which of a condition's values.
            case condition(String, values: [String])
            /// Which heading as printed, when nothing else tells the facts apart.
            case heading([String])

            var isHeading: Bool {
                if case .heading = self { return true }
                return false
            }
        }

        let parts: [Part]

        /// "Which model is it? Natural gas or LP?"
        var spoken: String {
            parts.map { part -> String in
                switch part {
                case .model: return "Which model is it?"
                case .condition(_, let values): return FactText.capitalised(FactText.list(values, joiner: "or")) + "?"
                case .heading(let headings):
                    guard headings.count > 1 else {
                        return "The manual has it only for \(headings.first ?? ""). Is that the one?"
                    }
                    return "Which is it: " + FactText.list(headings, joiner: "or") + "?"
                }
            }.joined(separator: " ")
        }
    }

    /// Why there is nothing to say. Carries none of the question's words.
    enum Reason: String, Equatable {
        /// Nothing was asked, or nothing a fact is of.
        case noQuantity
        /// More than one quantity or code, or both.
        case severalThings
        /// A word that can't be placed.
        case unknownWords
        /// The arguments and the turn say different things.
        case contradiction
        case severalModels
        /// The vault doesn't cover the unit on the job.
        case unitNotCovered
        /// The manual has no such fact.
        case notInManual
        /// It has, for other models.
        case notForThisUnit
        /// It has, but not for a condition that was said.
        case conditionNotInManual
        /// It isn't printed in the unit asked for. Nothing is converted.
        case otherUnit
        /// It is there and can't be read clearly.
        case unclear
        /// Facts differ, and nothing printed tells them apart.
        case conflicting
    }

    let facts: [ManualFact]
    let vocabulary: FactVocabulary
    let models: FactModelList

    // MARK: - Resolving

    func resolve(_ request: Request) -> Outcome {
        let arguments = [request.what, request.condition].compactMap { $0 }.map { understand($0, isArgument: true) }
        let turn = request.turn.map { understand($0, isArgument: false) }
        guard arguments.allSatisfy(\.unplaced.isEmpty) else { return .nothing(.unknownWords) }
        // A turn's word the arguments hold is one that was understood. A word that means something
        // only under its heading is one only after "on" or "at": "on low" can be low fire, and
        // "the pressure is low" can't.
        let explained = Set(arguments.flatMap(\.words))
        if let turn {
            guard turn.unplaced.allSatisfy({ explained.contains($0) && vocabulary.keyedValue($0) == nil }),
                  turn.keyedWords.allSatisfy(explained.contains) else { return .nothing(.unknownWords) }
        }

        var asked = Understood()
        for said in arguments + [turn].compactMap({ $0 }) {
            for (name, values) in said.values {
                guard let known = asked.values[name] else {
                    asked.values[name] = values
                    continue
                }
                let both = known.intersection(values)
                if both.isEmpty { return .nothing(.contradiction) }
                asked.values[name] = both
            }
            asked.quantities.formUnion(said.quantities)
            asked.keys.formUnion(said.keys)
            asked.units.formUnion(said.units)
            asked.headings.formUnion(said.headings)
            for model in said.models where !asked.models.contains(model) { asked.models.append(model) }
        }

        guard asked.models.count <= 1 else { return .nothing(.severalModels) }
        let unit: Unit
        if let model = asked.models.first {
            unit = .known(model)
        } else if let equipment = request.equipment {
            guard !models.isUncovered(equipment) else { return .nothing(.unitNotCovered) }
            unit = .known(models.model(of: equipment))
        } else {
            unit = .none
        }

        let found: [ManualFact]
        switch (asked.quantities.count, asked.keys.count) {
        case (0, 0): return .nothing(.noQuantity)
        case (1, 0):
            found = facts.filter { $0.kind == .value && asked.quantities.contains(FactText.phraseKey($0.quantity)) }
        case (0, 1):
            found = facts.filter { $0.key.map { asked.keys.contains(EquipmentRecognition.normalised($0)) } == true }
        default: return .nothing(.severalThings)
        }
        guard !found.isEmpty else { return .nothing(.notInManual) }
        return choose(among: found, asked: asked, unit: unit)
    }

    private enum Unit: Equatable {
        case none
        /// The unit is known. Nil is one that isn't certainly any model the vault lists.
        case known(FactModelList.Model?)

        var isKnown: Bool { self != .none }
    }

    private func choose(among found: [ManualFact], asked: Understood, unit: Unit) -> Outcome {
        // The models first. Only a fact a fully read heading excludes is dropped.
        var left = found
        if case .known(let model) = unit { left.removeAll { $0.scope.verdict(for: model) == .excluded } }
        guard !left.isEmpty else { return .nothing(.notForThisUnit) }

        // A heading nobody can be sure of could be any of them.
        if left.contains(where: \.hasUnclearHeadings) { return .nothing(.unclear) }

        left.removeAll { fact in asked.values.contains { !admits($0.value, of: $0.key, in: fact) } }
        guard !left.isEmpty else { return .nothing(.conditionNotInManual) }

        if !asked.units.isEmpty {
            left.removeAll { fact in
                !asked.units.allSatisfy { wanted in fact.unit.map { vocabulary.isSameUnit($0, wanted) } == true }
            }
            guard !left.isEmpty else { return .nothing(.otherUnit) }
        }

        let before = left
        for heading in asked.headings.sorted() {
            let named = left.filter { headingKeys(of: $0).contains(heading) }
            if !named.isEmpty {
                left = named
            } else if before.contains(where: { headingKeys(of: $0).contains(heading) }) {
                // Two rows, or two columns, named at once.
                return .nothing(.severalThings)
            }
        }
        left = withoutRepeats(left)
        left = withoutAgreeing(left, unit: unit)
        if let disputed = dispute(among: left, unit: unit) { return disputed }

        guard left.count == 1, let fact = left.first else { return question(between: left, unit: unit) }
        guard fact.value != .unclear else { return .nothing(.unclear) }
        // A code or a part is asked for by its own number, and its answer says what it is for.
        if fact.kind == .value, !unit.isKnown, fact.scope.isLimited {
            return .question(Question(parts: [.model(models: modelNames([fact]))]))
        }
        guard isCertain(fact, asked: asked, unit: unit) || isNamed(fact, asked: asked) else {
            return .question(Question(parts: [.heading([heading(of: fact, full: true)])]))
        }
        guard let answer = FactAnswer(fact, vocabulary: vocabulary) else { return .nothing(.unclear) }
        return .fact(fact, answer)
    }

    /// Whether the one fact left can be given without asking. Not when its quantity was only partly
    /// read, when a condition that was said isn't printed for it and its headings weren't all read,
    /// or when it is for certain models and the unit isn't certainly any the vault lists.
    private func isCertain(_ fact: ManualFact, asked: Understood, unit: Unit) -> Bool {
        if fact.quantityBasis == .partly { return false }
        if !fact.isRead, asked.values.keys.contains(where: { fact.value(of: $0) == nil }) { return false }
        if fact.kind == .value, unit == .known(nil), fact.scope.isLimited { return false }
        return true
    }

    /// Whether everything about the fact that couldn't be read was said word for word.
    private func isNamed(_ fact: ManualFact, asked: Understood) -> Bool {
        guard !headingKeys(of: fact).isEmpty else { return false }
        if asked.headings.contains(FactText.phraseKey(heading(of: fact, full: true))) { return true }
        func wasSaid(_ printed: [String]) -> Bool {
            asked.headings.contains(FactText.phraseKey(printed.joined(separator: " ")))
        }
        return fact.unreadTitles.isEmpty && (!fact.unreadRow || wasSaid(fact.row))
            && (!fact.unreadColumn || wasSaid(fact.column))
    }

    /// Whether `fact` can be what a question naming `values` for `condition` means.
    private func admits(_ values: Set<String>, of condition: String, in fact: ManualFact) -> Bool {
        if let value = fact.value(of: condition) { return values.contains(value) }
        // A heading that couldn't be read may name it, so the fact isn't dropped for that.
        if !fact.isRead { return true }
        return facts.contains { other in
            other.table == fact.table && other.kind == fact.kind && other.quantity == fact.quantity
                && other.value(of: condition) != nil
        }
    }

    /// The same value printed twice, for the same models under the same conditions, is one fact:
    /// the first. Two that differ in anything stay two.
    private func withoutRepeats(_ facts: [ManualFact]) -> [ManualFact] {
        var kept: [ManualFact] = []
        for fact in facts {
            let isRepeat = fact.isRead && kept.contains { other in
                other.isRead && other.kind == fact.kind && other.quantity == fact.quantity
                    && other.quantityBasis == fact.quantityBasis && other.conditions == fact.conditions
                    && other.value == fact.value && other.unit == fact.unit && other.notes == fact.notes
                    && other.hasMissingNote == fact.hasMissingNote && other.pictureNote == fact.pictureNote
                    && other.scope.coveredModels == fact.scope.coveredModels
            }
            if !isRepeat { kept.append(fact) }
        }
        return kept
    }

    // MARK: - Printed in more than one place (Plan MV P2)

    /// Whether two facts answer the same question, wherever they are printed: the same code or
    /// part, or the same quantity named in full under the same conditions, for models that can be
    /// the same. With the unit known, both are for it, since a fact it excludes is gone by now.
    private func isSameQuestion(_ one: ManualFact, _ other: ManualFact, unit: Unit) -> Bool {
        guard one.kind == other.kind else { return false }
        switch one.kind {
        case .value:
            guard one.quantityBasis == .known, other.quantityBasis == .known,
                  FactText.phraseKey(one.quantity) == FactText.phraseKey(other.quantity),
                  Set(one.conditions) == Set(other.conditions) else { return false }
        case .code, .part:
            guard let first = one.key, let second = other.key,
                  EquipmentRecognition.normalised(first) == EquipmentRecognition.normalised(second) else { return false }
        }
        if unit.isKnown { return true }
        guard let first = one.scope.coveredModels, let second = other.scope.coveredModels,
              !first.isEmpty, !second.isEmpty else { return true }
        return !Set(first).isDisjoint(with: second)
    }

    /// Whether two facts say the same thing: the same value ([[FactValue.isSame(as:)]]) in the
    /// same unit, or both with none.
    private func saysSameValue(_ one: ManualFact, _ other: ManualFact) -> Bool {
        guard one.value.isSame(as: other.value) else { return false }
        switch (one.unit, other.unit) {
        case (nil, nil): return true
        case (let first?, let second?): return vocabulary.isSameUnit(first, second)
        default: return false
        }
    }

    /// Whether `kept` says everything `dropped` adds to its value: each of its notes, a note that
    /// is missing, and that it was read from a picture.
    private func says(everythingOf dropped: ManualFact, in kept: ManualFact) -> Bool {
        let notes = Set(kept.notes.map(FactText.phraseKey))
        guard dropped.notes.allSatisfy({ notes.contains(FactText.phraseKey($0)) }) else { return false }
        if dropped.hasMissingNote, !kept.hasMissingNote { return false }
        return dropped.pictureNote == nil || dropped.pictureNote == kept.pictureNote
    }

    /// The same value printed in two documents, one of them an imported manual, is one fact when
    /// one of them says everything the other does. The one kept is the one read in full, then the
    /// imported manual's, whose page opens on the phone, then the first. Two that differ in value,
    /// unit or anything said with them stay two, for [[dispute(among:unit:)]].
    private func withoutAgreeing(_ facts: [ManualFact], unit: Unit) -> [ManualFact] {
        var kept: [ManualFact] = []
        for fact in facts {
            let match = kept.firstIndex { other in
                Self.areFromDifferentSources(other, fact) && isSameQuestion(other, fact, unit: unit)
                    && saysSameValue(other, fact)
            }
            guard let index = match else {
                kept.append(fact)
                continue
            }
            let other = kept[index]
            let otherSaysAll = says(everythingOf: fact, in: other)
            let factSaysAll = says(everythingOf: other, in: fact)
            if otherSaysAll, factSaysAll {
                if rank(fact) > rank(other) { kept[index] = fact }
            } else if otherSaysAll {
                continue
            } else if factSaysAll {
                kept[index] = fact
            } else {
                kept.append(fact)
            }
        }
        return kept
    }

    /// Two documents, one of them an imported manual. A vault's own files were written together,
    /// so two of them are read as they always were.
    private static func areFromDifferentSources(_ one: ManualFact, _ other: ManualFact) -> Bool {
        let oneIsCore = ManualFactSet.isCore(document: one.table.document)
        let otherIsCore = ManualFactSet.isCore(document: other.table.document)
        return one.table.document != other.table.document && !(oneIsCore && otherIsCore)
    }

    private func rank(_ fact: ManualFact) -> Int {
        let read = fact.isRead ? 2 : 0
        let manual = ManualFactSet.isCore(document: fact.table.document) ? 0 : 1
        return read + manual
    }

    /// The facts left when some of them are the same question printed differently in two
    /// documents, one of them an imported manual, or nil when none are. Nothing picks between
    /// them. When the rest can be told apart by the model or a condition, that is asked first, so
    /// the dispute is the next turn's.
    private func dispute(among facts: [ManualFact], unit: Unit) -> Outcome? {
        var groups: [[ManualFact]] = []
        for fact in facts {
            if let index = groups.firstIndex(where: { isSameQuestion($0[0], fact, unit: unit) }) {
                groups[index].append(fact)
            } else {
                groups.append([fact])
            }
        }
        let isDisputed = groups.contains { group in
            group.contains { one in group.contains { Self.areFromDifferentSources(one, $0) } }
        }
        guard isDisputed else { return nil }
        // One of them can't be read, and it may be the one that was wanted.
        if facts.contains(where: { $0.value == .unclear }) { return .nothing(.unclear) }
        guard groups.count > 1 else { return .disputed(facts) }
        if case .question(let asked) = question(between: groups.map { $0[0] }, unit: unit),
           !asked.parts.contains(where: \.isHeading) {
            return .question(asked)
        }
        return .disputed(facts)
    }

    // MARK: - Asking

    private enum Separator: Equatable {
        case model
        case condition(String)
    }

    /// The fewest of the model and the conditions that tell every pair of facts apart. When they
    /// can't, the headings as printed, and when those are the same too, nothing.
    private func question(between facts: [ManualFact], unit: Unit) -> Outcome {
        func separates(_ separator: Separator, _ one: ManualFact, _ other: ManualFact) -> Bool {
            switch separator {
            case .condition(let name):
                guard let first = one.value(of: name), let second = other.value(of: name) else { return false }
                return first != second
            case .model:
                guard !unit.isKnown, let first = one.scope.coveredModels, let second = other.scope.coveredModels else {
                    return false
                }
                return Set(first).isDisjoint(with: second)
            }
        }
        func areAllSeparated(by separators: [Separator]) -> Bool {
            for (index, one) in facts.enumerated() {
                for other in facts[(index + 1)...] where !separators.contains(where: { separates($0, one, other) }) {
                    return false
                }
            }
            return true
        }

        var separators: [Separator] = [.model]
        for condition in vocabulary.conditions { separators.append(.condition(condition.name)) }
        guard areAllSeparated(by: separators) else { return askForHeading(facts) }
        // Drop each one the rest can do without, the model last of all.
        for separator in separators.reversed() {
            let rest = separators.filter { $0 != separator }
            if areAllSeparated(by: rest) { separators = rest }
        }
        return .question(Question(parts: separators.map { separator -> Question.Part in
            switch separator {
            case .model: return .model(models: modelNames(facts))
            case .condition(let name):
                let held = Set(facts.compactMap { $0.value(of: name) })
                let all = vocabulary.condition(named: name)?.values.map(\.name) ?? []
                return .condition(name, values: all.filter(held.contains))
            }
        }))
    }

    private func askForHeading(_ facts: [ManualFact]) -> Outcome {
        for isFull in [false, true] {
            let headings = facts.map { heading(of: $0, full: isFull) }
            if Set(headings).count == headings.count, !headings.contains("") {
                return .question(Question(parts: [.heading(headings)]))
            }
        }
        return .nothing(.conflicting)
    }

    /// A fact's headings as printed: its row's, or all of them.
    private func heading(of fact: ManualFact, full: Bool) -> String {
        let row = fact.row.joined(separator: ", ")
        guard full else { return row }
        return (fact.unreadTitles.map { CoreCitation.read($0).title } + [row, fact.column.joined(separator: ", ")])
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The models any of the facts could be for.
    private func modelNames(_ facts: [ManualFact]) -> [String] {
        models.models.filter { model in facts.contains { $0.scope.verdict(for: model) != .excluded } }.map(\.name)
    }

    // MARK: - Understanding the words

    private struct Understood {
        /// Quantity names, as phrase keys.
        var quantities: Set<String> = []
        /// Codes and part numbers, as `EquipmentRecognition.normalised` writes them.
        var keys: Set<String> = []
        var values: [String: Set<String>] = [:]
        var units: Set<String> = []
        var models: [FactModelList.Model] = []
        /// Headings said word for word as printed.
        var headings: Set<String> = []
        /// Words that mean nothing here, as keys.
        var unplaced: [String] = []
        /// In a turn, words after "on" or "at" that mean something only under their heading.
        var keyedWords: [String] = []
        /// Every word, as keys.
        var words: [String] = []
    }

    /// The headings a fact can be asked for by: only the ones that couldn't be read. The others are
    /// asked for by what they say.
    private func headingKeys(of fact: ManualFact) -> Set<String> {
        var keys: Set<String> = []
        if fact.unreadRow { keys.insert(FactText.phraseKey(fact.row.joined(separator: " "))) }
        if fact.unreadColumn { keys.insert(FactText.phraseKey(fact.column.joined(separator: " "))) }
        if fact.unreadRow || fact.unreadColumn || !fact.unreadTitles.isEmpty {
            keys.insert(FactText.phraseKey(heading(of: fact, full: true)))
        }
        keys.remove("")
        return keys
    }

    private func understand(_ text: String, isArgument: Bool) -> Understood {
        let words = FactText.turnWords(text)
        var said = Understood()
        said.words = words.map(\.key)
        // A whole argument or a whole answer can be one word that means nothing in a sentence.
        if let keyed = vocabulary.keyedValue(text) {
            said.values[keyed.condition] = [keyed.value]
            return said
        }
        let printed = Set(facts.flatMap(headingKeys))
        if printed.contains(FactText.phraseKey(text)) {
            said.headings = [FactText.phraseKey(text)]
            if let quantity = self.quantity(headed: FactText.phraseKey(text)) { said.quantities = [quantity] }
            return said
        }
        let longestHeading = printed.map { $0.split(separator: " ").count }.max() ?? 0
        let keys = Set(facts.compactMap(\.key).map(EquipmentRecognition.normalised))
            .filter { $0.contains(where: \.isNumber) }

        var index = 0
        while index < words.count {
            if let (key, length) = findKey(in: words, at: index, among: keys, isAlone: isArgument) {
                said.keys.insert(key)
                index += length
                continue
            }
            if let (model, length) = findModel(in: words, at: index) {
                if !said.models.contains(model) { said.models.append(model) }
                index += length
                continue
            }
            let meaning = vocabulary.meaning(in: words, at: index)
            // In a sentence a heading counts only when it is several words, said in full.
            if let (heading, length) = findHeading(in: words, at: index, among: printed, longest: longestHeading),
               length > (meaning?.length ?? 0) {
                said.headings.insert(heading)
                if let quantity = self.quantity(headed: heading) { said.quantities.insert(quantity) }
                index += length
                continue
            }
            if meaning == nil, index > 0, Self.beforeKeyed.contains(words[index - 1].key),
               vocabulary.keyedValue(words[index].raw) != nil {
                said.keyedWords.append(words[index].key)
                index += 1
                continue
            }
            switch meaning?.meaning {
            case .quantity(let name): said.quantities.insert(FactText.phraseKey(name))
            case .value(let condition, let value): said.values[condition, default: []].insert(value)
            case .unit(let unit): said.units.insert(unit)
            case .held, nil:
                let length = meaning?.length ?? 1
                for word in words[index..<(index + length)] where meaning != nil || !Self.filler.contains(word.key) {
                    said.unplaced.append(word.key)
                }
            }
            index += meaning?.length ?? 1
        }
        return said
    }

    /// What a heading said word for word is of, as a phrase key: itself, when that's what its facts
    /// are called, else the one quantity of the column it heads. Nil for a row's name.
    private func quantity(headed heading: String) -> String? {
        if facts.contains(where: { $0.quantityBasis == .printed && FactText.phraseKey($0.quantity) == heading }) {
            return heading
        }
        let under = facts.filter { $0.unreadColumn && FactText.phraseKey($0.column.joined(separator: " ")) == heading }
        let quantities = Set(under.map { FactText.phraseKey($0.quantity) })
        return quantities.count == 1 ? quantities.first : nil
    }

    private func findHeading(in words: [FactText.Word], at index: Int, among printed: Set<String>,
                             longest: Int) -> (String, Int)? {
        let most = min(longest, words.count - index)
        guard most >= 2 else { return nil }
        for length in stride(from: most, through: 2, by: -1) {
            let key = words[index..<(index + length)].map(\.key).joined(separator: " ")
            if printed.contains(key) { return (key, length) }
        }
        return nil
    }

    /// A code or a part number, which speech may split: "E 223". One that is only digits could be
    /// any number, so it counts only after a word for a code, or as a whole argument.
    private func findKey(in words: [FactText.Word], at index: Int, among keys: Set<String>,
                         isAlone: Bool) -> (String, Int)? {
        for length in stride(from: min(3, words.count - index), through: 1, by: -1) {
            let run = words[index..<(index + length)]
            let joined = EquipmentRecognition.normalised(run.map(\.raw).joined())
            guard run.contains(where: \.hasDigit), keys.contains(joined) else { continue }
            if joined.allSatisfy(\.isNumber) {
                let isWhole = isAlone && words.count == length
                let followsCode = index > 0 && Self.codeWords.contains(words[index - 1].key)
                guard length == 1, isWhole || followsCode else { continue }
            }
            return (joined, length)
        }
        return nil
    }

    /// A model by a spelling the vault lists, which speech may split: "QX 4260C".
    private func findModel(in words: [FactText.Word], at index: Int) -> (FactModelList.Model, Int)? {
        for length in stride(from: min(3, words.count - index), through: 1, by: -1) {
            let run = words[index..<(index + length)]
            guard run.contains(where: \.hasDigit),
                  let model = models.model(spelled: run.map(\.raw).joined()) else { continue }
            return (model, length)
        }
        return nil
    }

    private static let beforeKeyed: Set<String> = ["on", "at"]
    private static let codeWords: Set<String> = Set(["code", "error", "fault", "alarm"].map(FactText.phraseKey))

    /// Words that change nothing about which value is meant. Never a word that could: no "not",
    /// "with" or "without", no number, no size, no name for a kind of equipment.
    private static let filler: Set<String> = Set([
        "a", "an", "the", "this", "that", "these", "it", "its", "here", "one",
        "what", "whats", "which", "is", "are", "was", "be", "should", "supposed", "does", "do", "can", "could", "would",
        "i", "im", "me", "my", "we", "you", "your", "please", "thanks", "hey", "ok", "okay", "so", "now", "and", "or",
        "on", "at", "for", "of", "in", "to", "from", "about",
        "tell", "give", "say", "read", "look", "up", "find", "get", "need", "want", "know", "check", "see",
        "value", "reading", "spec", "specs", "specification", "manual", "book", "says", "mean", "means", "meaning",
        "code", "error", "fault", "part", "model", "unit", "fit", "fits",
    ].map(FactText.phraseKey))
}
