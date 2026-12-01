import Foundation

/// The words the fact reader reads headings by and the fact resolver matches a question with
/// (Plan MV P0): the trade's (`TradeTemplate.FactWords`), then the vault's, then the company's
/// (`VaultFactWords`). Pure.
///
/// **Add-only.** A layer may add words. It never changes what a word already means: an addition
/// that would is left out and reported, and the rest of the layer is used. One thing only a vault
/// may do is give a meaning to a held phrase ("second stage"), which the trade keeps unread because
/// it means something different from vault to vault. A company layer may not, nor may it put one of
/// the base's phrases inside a longer one of its own, which would change how the longer one reads.
struct FactVocabulary: Equatable {

    /// What a phrase means.
    enum Meaning: Equatable {
        case quantity(String)
        case value(condition: String, value: String)
        /// A unit, by its usual printed form.
        case unit(String)
        /// Not to be read as the words in it.
        case held
    }

    struct Value: Equatable {
        let name: String
        /// Phrase keys that mean the value only under the condition's own heading.
        var keyedWords: Set<String>
    }

    struct Condition: Equatable {
        let name: String
        /// Heading keys that name the condition.
        var headings: Set<String>
        var values: [Value]
    }

    struct Named: Equatable {
        let name: String
        /// Phrase keys, its own name's included.
        var phrases: Set<String>
    }

    enum Layer: String, Equatable {
        case vault, company
    }

    /// Something a layer asked for that was left out. It carries the layer's own word, for the
    /// person who wrote it.
    enum Issue: Equatable {
        /// The phrase already means something else.
        case alreadyMeans(Layer, phrase: String)
        /// The phrase holds one that already means something else.
        case containsAnotherMeaning(Layer, phrase: String)
        /// The quantity's unit is already set, or is not this layer's to set.
        case unitNotAdded(Layer, quantity: String)
        /// The abbreviation already stands for something else.
        case abbreviationAlreadySet(Layer, short: String)
        /// Empty, too long, or a word headings are read by ("all", "except", "only").
        case unusable(Layer, phrase: String)
    }

    /// The longest phrase looked for, in words.
    static let maximumPhraseWords = 8

    /// Words the heading reader reads a scope by. No layer may give one a meaning.
    static let structuralWords: Set<String> = Set([
        "all", "except", "excluding", "only", "not", "other", "than",
    ].map(FactText.phraseKey))

    private(set) var meanings: [String: Meaning] = [:]
    /// In the order a fact's conditions are said.
    private(set) var conditions: [Condition] = []
    private(set) var terms: [Named] = []
    private(set) var hazards: [Named] = []
    /// Names of the hazards that bring every card of their safety sections. The trade's to say: a
    /// vault or a company adds words to a hazard and can't make it bring fewer cards.
    private(set) var hazardsBringingEveryCard: Set<String> = []
    let units: [TradeTemplate.FactWords.Unit]
    /// Heading keys.
    let modelHeadings: Set<String>
    let codeHeadings: Set<String>
    let plainHeadings: Set<String>
    /// What a quantity is printed in, where a table leaves its unit out. The vault's word for it.
    private(set) var quantityUnits: [String: String] = [:]
    /// What an abbreviation stands for ("SM"): as `facts.json` or the vault's own text says.
    private(set) var abbreviations: [String: String] = [:]
    /// Quantities only the company layer named, whose unit is its own to say.
    private var companyQuantities: Set<String> = []
    private(set) var issues: [Issue] = []

    init(template: TradeTemplate, vault: VaultFactWords? = nil, company: VaultFactWords? = nil) {
        let words = template.factWords
        units = words.units
        modelHeadings = Set(words.modelHeadings.map(FactText.phraseKey))
        codeHeadings = Set(words.codeHeadings.map(FactText.phraseKey))
        plainHeadings = Set(words.plainHeadings.map(FactText.phraseKey))

        // Held first: a held phrase is longer than the word it holds, so the order decides nothing
        // but which meaning a repeated phrase would keep.
        for phrase in words.heldPhrases { meanings[FactText.phraseKey(phrase)] = .held }
        for quantity in words.quantities {
            for phrase in [quantity.name] + quantity.phrases { addTradePhrase(phrase, .quantity(quantity.name)) }
        }
        for condition in words.conditions {
            conditions.append(Condition(
                name: condition.name, headings: Set(condition.headings.map(FactText.phraseKey)),
                values: condition.values.map {
                    Value(name: $0.name, keyedWords: Set($0.keyedWords.map(FactText.phraseKey)))
                }))
            for value in condition.values {
                for phrase in [value.name] + value.phrases {
                    addTradePhrase(phrase, .value(condition: condition.name, value: value.name))
                }
            }
        }
        for unit in words.units {
            for phrase in unit.said { addTradePhrase(phrase, .unit(unit.written)) }
        }
        terms = words.terms.map { Named(name: $0.name, phrases: Set(([$0.name] + $0.phrases).map(FactText.phraseKey))) }
        hazards = words.hazards.map { Named(name: $0.name, phrases: Set($0.phrases.map(FactText.phraseKey))) }
        hazardsBringingEveryCard = Set(words.hazards.filter(\.bringsEveryCard).map(\.name))

        if let vault { add(vault, layer: .vault) }
        if let company { add(company, layer: .company) }
    }

    private mutating func addTradePhrase(_ phrase: String, _ meaning: Meaning) {
        let key = FactText.phraseKey(phrase)
        if !key.isEmpty, meanings[key] == nil { meanings[key] = meaning }
    }

    // MARK: - Adding a layer

    private mutating func add(_ words: VaultFactWords, layer: Layer) {
        for quantity in words.quantities {
            let key = FactText.phraseKey(quantity.name)
            guard let name = quantityName(adding: quantity.name, key: key, layer: layer) else { continue }
            for phrase in quantity.words { addPhrase(phrase, .quantity(name), layer: layer) }
            if let unit = quantity.unit?.trimmingCharacters(in: .whitespaces), !unit.isEmpty {
                let nameKey = FactText.phraseKey(name)
                let mayAdd = layer == .vault || companyQuantities.contains(nameKey)
                if mayAdd, unit.count <= 24, quantityUnits[nameKey] == nil || quantityUnits[nameKey] == unit {
                    quantityUnits[nameKey] = unit
                } else if quantityUnits[nameKey] != unit {
                    issues.append(.unitNotAdded(layer, quantity: quantity.name))
                }
            }
        }
        for condition in words.conditions { add(condition, layer: layer) }
        for term in words.terms { Self.add(term, to: &terms, ownName: true) }
        for hazard in words.hazards { Self.add(hazard, to: &hazards, ownName: false) }
        for abbreviation in words.abbreviations {
            let long = abbreviation.long.trimmingCharacters(in: .whitespaces)
            guard !abbreviation.short.isEmpty, !long.isEmpty else {
                issues.append(.unusable(layer, phrase: abbreviation.short))
                continue
            }
            if let known = abbreviations[abbreviation.short], known != long {
                issues.append(.abbreviationAlreadySet(layer, short: abbreviation.short))
            } else {
                abbreviations[abbreviation.short] = long
            }
        }
    }

    /// The name an added quantity goes by: the existing one it names, by any of its phrases, or its
    /// own when it is new. Nil when the phrase means something else.
    private mutating func quantityName(adding name: String, key: String, layer: Layer) -> String? {
        if case .quantity(let known)? = meanings[key] { return known }
        guard addPhrase(name, .quantity(name), layer: layer) else { return nil }
        if layer == .company { companyQuantities.insert(key) }
        return name
    }

    private mutating func add(_ condition: VaultFactWords.Condition, layer: Layer) {
        let conditionKey = FactText.phraseKey(condition.name)
        guard !conditionKey.isEmpty else {
            issues.append(.unusable(layer, phrase: condition.name))
            return
        }
        let index: Int
        if let known = conditions.firstIndex(where: { FactText.phraseKey($0.name) == conditionKey }) {
            index = known
        } else {
            conditions.append(Condition(name: condition.name, headings: [], values: []))
            index = conditions.count - 1
        }
        let name = conditions[index].name
        for heading in condition.headings {
            let key = FactText.phraseKey(heading)
            let taken = modelHeadings.contains(key) || codeHeadings.contains(key)
                || conditions.contains { $0.name != name && $0.headings.contains(key) }
            if key.isEmpty || taken {
                issues.append(.alreadyMeans(layer, phrase: heading))
            } else {
                conditions[index].headings.insert(key)
            }
        }
        for value in condition.values {
            let valueKey = FactText.phraseKey(value.name)
            let valueName: String
            if let known = conditions[index].values.first(where: { FactText.phraseKey($0.name) == valueKey }) {
                valueName = known.name
            } else {
                guard addPhrase(value.name, .value(condition: name, value: value.name), layer: layer) else { continue }
                valueName = value.name
                conditions[index].values.append(Value(name: valueName, keyedWords: []))
            }
            for phrase in value.words { addPhrase(phrase, .value(condition: name, value: valueName), layer: layer) }
            for word in value.tableWords {
                let key = FactText.phraseKey(word)
                let others = conditions[index].values.filter { $0.name != valueName }
                let meansAnother = meanings[key].map { $0 != .value(condition: name, value: valueName) } ?? false
                if key.isEmpty || meansAnother || others.contains(where: { $0.keyedWords.contains(key) }) {
                    issues.append(.alreadyMeans(layer, phrase: word))
                } else if let at = conditions[index].values.firstIndex(where: { $0.name == valueName }) {
                    conditions[index].values[at].keyedWords.insert(key)
                }
            }
        }
    }

    /// Give `phrase` a meaning, unless that would change one. Says whether it has that meaning now.
    @discardableResult
    private mutating func addPhrase(_ phrase: String, _ meaning: Meaning, layer: Layer) -> Bool {
        let key = FactText.phraseKey(phrase)
        let words = key.split(separator: " ").map(String.init)
        guard !words.isEmpty, words.count <= Self.maximumPhraseWords,
              !words.contains(where: Self.structuralWords.contains) else {
            issues.append(.unusable(layer, phrase: phrase))
            return false
        }
        let known = meanings[key]
        if let known {
            if known == meaning { return true }
            guard known == .held, layer == .vault else {
                issues.append(.alreadyMeans(layer, phrase: phrase))
                return false
            }
        }
        // A word that means a value only under its heading may not mean anything in a sentence, not
        // even that value: "the pressure is low" would be low fire.
        if conditions.contains(where: { $0.values.contains { $0.keyedWords.contains(key) } }) {
            issues.append(.alreadyMeans(layer, phrase: phrase))
            return false
        }
        // A held phrase already keeps its words from being read one by one ("second" in "second
        // stage" is never the unit), so giving it a meaning takes nothing more from them.
        guard known == .held || !swallowsAnotherMeaning(words, meaning, layer: layer) else {
            issues.append(.containsAnotherMeaning(layer, phrase: phrase))
            return false
        }
        meanings[key] = meaning
        return true
    }

    /// Whether a phrase inside `words`, shorter than all of them, already means something `meaning`
    /// would take away from it. A vault may name a more exact quantity ("nameplate manifold
    /// pressure"), or a phrase round a held one; otherwise no phrase swallows another.
    private func swallowsAnotherMeaning(_ words: [String], _ meaning: Meaning, layer: Layer) -> Bool {
        for start in words.indices {
            for end in start..<words.count where end - start + 1 < words.count {
                guard let inner = meanings[words[start...end].joined(separator: " ")], inner != meaning else { continue }
                guard layer == .vault else { return true }
                switch (inner, meaning) {
                case (.quantity, .quantity), (.held, _): continue
                default: return true
                }
            }
        }
        return false
    }

    private static func add(_ entry: VaultFactWords.Named, to list: inout [Named], ownName: Bool) {
        let key = FactText.phraseKey(entry.name)
        guard !key.isEmpty else { return }
        let phrases = Set(((ownName ? [entry.name] : []) + entry.words).map(FactText.phraseKey).filter { !$0.isEmpty })
        if let at = list.firstIndex(where: { FactText.phraseKey($0.name) == key }) {
            // A term's phrase that already names another term stays that term's.
            let others = ownName ? list.filter { FactText.phraseKey($0.name) != key }.reduce(into: Set<String>()) {
                $0.formUnion($1.phrases)
            } : []
            list[at].phrases.formUnion(phrases.subtracting(others))
        } else {
            let taken = ownName ? list.reduce(into: Set<String>()) { $0.formUnion($1.phrases) } : []
            list.append(Named(name: entry.name, phrases: phrases.subtracting(taken)))
        }
    }

    // MARK: - Abbreviations the vault's own text defines

    private static let definition = try! NSRegularExpression(pattern: #"\(([A-Z]{2,6})\)"#)

    /// Learn what the vault's text says an abbreviation stands for: "Service Manual (SM)", where
    /// the words before the bracket begin with its letters. One the files give two meanings is
    /// learnt from neither, and one `facts.json` gives keeps it.
    mutating func learnAbbreviations(from texts: [String]) {
        var found: [String: Set<String>] = [:]
        for text in texts {
            let ns = text as NSString
            for match in Self.definition.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let short = ns.substring(with: match.range(at: 1))
                let before = ns.substring(to: match.range.location)
                let line = before.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
                let words = line.split(whereSeparator: \.isWhitespace).suffix(short.count).map(String.init)
                guard words.count == short.count,
                      zip(words, short).allSatisfy({ $0.first?.uppercased() == String($1) }) else { continue }
                found[short, default: []].insert(words.joined(separator: " "))
            }
        }
        for (short, longs) in found where abbreviations[short] == nil {
            let distinct = Set(longs.map { $0.lowercased() })
            if distinct.count == 1, let long = longs.min() { abbreviations[short] = long }
        }
    }

    // MARK: - Looking up

    /// The longest phrase starting at `index`, what it means and how many words it is.
    func meaning(in words: [FactText.Word], at index: Int) -> (meaning: Meaning, length: Int)? {
        let longest = min(Self.maximumPhraseWords, words.count - index)
        guard longest > 0 else { return nil }
        for length in stride(from: longest, through: 1, by: -1) {
            let key = words[index..<(index + length)].map(\.key).joined(separator: " ")
            if let meaning = meanings[key] { return (meaning, length) }
        }
        return nil
    }

    func condition(named name: String) -> Condition? { conditions.first { $0.name == name } }

    /// The condition whose own heading `text` is.
    func condition(headedBy text: String) -> Condition? {
        let key = FactText.phraseKey(text)
        return key.isEmpty ? nil : conditions.first { $0.headings.contains(key) }
    }

    /// The value a whole answer such as "low" names: exactly one condition's keyed word.
    func keyedValue(_ text: String) -> (condition: String, value: String)? {
        let key = FactText.phraseKey(text)
        let hits = conditions.flatMap { condition in
            condition.values.filter { $0.keyedWords.contains(key) }.map { (condition: condition.name, value: $0.name) }
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The parts of the equipment `text` names, by the names the manuals use: "the board" is the
    /// integrated control.
    func terms(in text: String) -> [String] { Self.named(in: text, among: terms) }

    /// The hazards `text` touches, the one it names most often first, then the trade's order.
    func hazards(in text: String) -> [String] {
        let counts = hazards.map { hazard in (hazard.name, Self.count(of: hazard.phrases, in: FactText.turnWords(text))) }
        return counts.enumerated().filter { $0.element.1 > 0 }
            .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }
            .map(\.element.0)
    }

    private static func named(in text: String, among list: [Named]) -> [String] {
        let words = FactText.turnWords(text)
        return list.filter { count(of: $0.phrases, in: words) > 0 }.map(\.name)
    }

    private static func count(of phrases: Set<String>, in words: [FactText.Word]) -> Int {
        var count = 0
        for phrase in phrases {
            let length = phrase.split(separator: " ").count
            guard length > 0, length <= words.count else { continue }
            for start in 0...(words.count - length)
            where words[start..<(start + length)].map(\.key).joined(separator: " ") == phrase {
                count += 1
            }
        }
        return count
    }
}

// MARK: - Units

extension FactVocabulary {

    /// The unit printed as `text` after a number in a table cell, or alone in a heading's brackets.
    func unit(written text: String) -> TradeTemplate.FactWords.Unit? {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        return units.first { unit in
            unit.written == wanted || unit.spellings.contains(wanted) || unit.afterNumber.contains(wanted)
                || unit.cellOnly.contains(wanted)
        }
    }

    /// How `unit` is said after `number`: the trade's words, or as printed when it has none.
    func spokenUnit(_ unit: String, after number: String) -> String {
        guard let known = self.unit(written: unit) else { return unit }
        return number == "1" ? known.one : known.many
    }

    /// Whether two printed units measure in the same thing. Only for telling whether a unit asked
    /// for is the one printed: nothing is ever converted.
    func isSameUnit(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if let one = unit(written: a), let other = unit(written: b), one.written == other.written { return true }
        guard let one = ManualReadingCheck.canonicalUnit(a), let other = ManualReadingCheck.canonicalUnit(b) else {
            return false
        }
        return one == other
    }

    /// The units a heading prints, and the heading without them. A unit straight after a number
    /// ("at 35%") is part of what the heading says, not the column's unit, and stays. A unit this
    /// trade has no word for is found only in brackets at the heading's end, as `columnUnit`.
    func takingUnits(from heading: String, columnUnit: String? = nil) -> (text: String, units: [String]) {
        var text = heading
        var found: [String] = []
        let forms = units.flatMap(\.spellings).sorted { $0.count > $1.count }
        for form in forms {
            while let range = Self.standalone(form, in: text) {
                found.append(form)
                text.replaceSubrange(range, with: ", ")
            }
        }
        // A single letter or a short form counts only alone in brackets: "(A)", "(min)".
        if let regex = try? NSRegularExpression(pattern: #"[\(\[]\s*([^()\[\]]{1,10}?)\s*[\)\]]"#) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                let inner = ns.substring(with: match.range(at: 1))
                guard unit(written: inner) != nil || inner == columnUnit, let range = Range(match.range, in: text) else {
                    continue
                }
                found.append(inner)
                text.replaceSubrange(range, with: ", ")
            }
        }
        return (text, found)
    }

    /// `form` in `text` with no letter or digit either side, not straight after a plain number.
    private static func standalone(_ form: String, in text: String) -> Range<String.Index>? {
        var from = text.startIndex
        while let range = text.range(of: form, range: from..<text.endIndex) {
            from = range.upperBound
            let before = text[..<range.lowerBound]
            if let last = before.last, last.isLetter || last.isNumber { continue }
            if range.upperBound < text.endIndex, form.last?.isLetter == true {
                let next = text[range.upperBound]
                if next.isLetter || next.isNumber || next == "/" { continue }
            }
            let word = before.split(whereSeparator: \.isWhitespace).last ?? ""
            if !word.isEmpty, word.allSatisfy({ $0.isNumber || ".,+-\u{2013}\u{2212}".contains($0) }),
               word.contains(where: \.isNumber) { continue }
            return range
        }
        return nil
    }

    private static func alternatives(_ forms: [String]) -> String {
        forms.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    }

    /// `text` with its units, its page references and the vault's abbreviations written out, for a
    /// card the model reads and the app may say. Numbers are never touched.
    func spelledOut(_ text: String) -> String {
        var out = Self.replacing(#"\bp\.\s?(?=\d+[\x{2013}-]\d)"#, in: text) { _ in "pages " }
        out = Self.replacing(#"\bp\.\s?(?=\d)"#, in: out) { _ in "page " }
        let afterNumber = Self.alternatives(units.flatMap { $0.spellings + $0.afterNumber })
        out = Self.replacing(#"(?<![\p{L}\p{N}.,])(\d[\d,]*(?:\.\d+)?)\s?("# + afterNumber + #")(?![\p{L}\p{N}])"#,
                             in: out) { groups in
            "\(groups[1]) \(spokenUnit(groups[2], after: groups[1]))"
        }
        let alone = Self.alternatives(units.flatMap(\.spellings))
        out = Self.replacing(#"(?<![\p{L}\p{N}])("# + alone + #")(?![\p{L}\p{N}])"#, in: out) { groups in
            spokenUnit(groups[1], after: "")
        }
        for (written, long) in abbreviations.sorted(by: { $0.key < $1.key }) {
            let short = NSRegularExpression.escapedPattern(for: written)
            // "II" is a number as well as a book: such letters are the abbreviation only before a page.
            let isNumeral = written.allSatisfy { "IVXLC".contains($0) }
            let after = isNumeral ? #"(?=\s+pages?\s)"# : #"(?![\p{L}\p{N}])"#
            // Where the text defines it, "Service Manual (SM)", it stays as it is.
            let definition = #"(?!(?<=\()"# + short + #"\))"#
            out = Self.replacing(#"(?<![\p{L}\p{N}])"# + definition + short + after, in: out) { _ in long }
        }
        return out
    }

    private static func replacing(_ pattern: String, in text: String, with replacement: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = ""
        var at = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: match.range.location - at))
            out += replacement((0..<match.numberOfRanges).map { group in
                let range = match.range(at: group)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            })
            at = NSMaxRange(match.range)
        }
        return out + ns.substring(from: at)
    }
}
