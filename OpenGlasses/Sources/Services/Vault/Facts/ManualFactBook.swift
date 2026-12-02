import Foundation

/// Everything a vault's core gives the app to answer from itself (Plan MV P1): its facts and the
/// words they are read by, its tables as `table_lookup` searches them, the limits printed round
/// them, its prose as cards, and its safety cards. Pure over the files; built once for each vault
/// version, text and words ([[ManualFactCache]]).
///
/// Since Plan MV P2 its facts also hold those of the vault's imported manuals' stored tables, read
/// by the same rules. They are derived here, in memory, and never stored, packed or sent.
struct ManualFactBook {

    let facts: ManualFactSet
    /// The core's tables, in the order [[ManualFact]]'s `TableID` numbers them. A manual's tables
    /// aren't here: `table_lookup` by table and row reads them itself, before these.
    let tables: [TableLookup.Source]
    /// Cards of everything but the safety files, each whole by itself (`isWhole`).
    let cards: [ManualCard]
    let safetyCards: [ManualCard]
    private let limits: [ManualFact.TableID: FactLimits]

    var vocabulary: FactVocabulary { facts.vocabulary }
    var models: FactModelList { facts.models }

    /// `manuals` are the stored tables of the vault's imported manuals (Plan MV P2).
    init(vaultName: String, files: [(filename: String, contents: String)], template: TradeTemplate,
         vaultWords: VaultFactWords? = nil, companyWords: VaultFactWords? = nil, manuals: [TableLookup.Source] = []) {
        facts = ManualFactSet(vaultName: vaultName, files: files, template: template, vaultWords: vaultWords,
                              companyWords: companyWords, manualTables: manuals)
        let vocabulary = facts.vocabulary, models = facts.models
        let core = files.filter { !VaultChains.isChainsFile($0.filename) && !TableChecksFile.isChecksFile($0.filename) }
        var tables: [TableLookup.Source] = []
        var limits: [ManualFact.TableID: FactLimits] = [:]
        for file in core {
            let sections = CoreMarkdown.sections(in: file.contents)
            let document = ManualFactSet.documentID(file: file.filename)
            for (number, table) in CoreTableReader.tables(in: file.contents, file: file.filename).enumerated() {
                tables.append(.init(documentId: document, documentName: file.filename, table: table))
                guard case .vaultCore(_, let headings) = table.source else { continue }
                let round = sections.filter { headings.starts(with: $0.headings) }
                limits[.init(document: document, number: number)] = FactLimits.reading(round, vocabulary: vocabulary)
            }
        }
        self.tables = tables
        self.limits = limits
        let cut = CardBuilder.cards(in: core.filter { !$0.filename.lowercased().contains("safety") },
                                    vocabulary: vocabulary, models: models)
        cards = cut.enumerated().filter { Self.isWhole($0.element, after: cut[..<$0.offset]) }.map(\.element)
        safetyCards = SafetyCards.cards(in: core, vocabulary: vocabulary, models: models)
    }

    /// Whether a card means the same read by itself. Not one that is part of a sentence, nor one
    /// after a line in its own section that introduces a list: the list can run on into it, and
    /// "Never do these:" would be on the card before.
    static func isWhole(_ card: ManualCard, after earlier: ArraySlice<ManualCard>) -> Bool {
        guard !card.body.contains("\u{2026}") else { return false }
        return !earlier.contains { other in
            other.file == card.file && other.path == card.path && introducesList(other.body)
        }
    }

    /// Whether a line of `text` ends by introducing what comes next.
    static func introducesList(_ text: String) -> Bool {
        text.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasSuffix(":") }
    }

    // MARK: - Saying a fact

    /// What is said for one fact: the answer, then what the prose round its table says that could
    /// limit it, then every safety card that goes with it. A code's or a part's row is whole by
    /// itself, so only a value has limits.
    func reply(for fact: ManualFact, _ answer: FactAnswer) -> ManualReply {
        reply(for: [(fact: fact, answer: answer)])
    }

    /// The same for several, with each limit and each safety card said once.
    func reply(for facts: [(fact: ManualFact, answer: FactAnswer)]) -> ManualReply {
        var said = facts.map(\.answer.spoken)
        var safety: [ManualCard] = []
        for (fact, _) in facts {
            if let limit = limits(for: fact).spoken, !said.contains(limit) { said.append(limit) }
            for card in SafetyCards.cards(for: fact, in: safetyCards, vocabulary: vocabulary) where !safety.contains(card) {
                safety.append(card)
            }
        }
        return .joined([ManualReply(said.joined(separator: " ")), notes(safety)], separator: " ")
    }

    /// Safety cards as a reply has them, or nil when there are none. Their hazards are the ones
    /// their headings name, and none when a heading names nothing.
    func notes(_ cards: [ManualCard]) -> ManualReply? {
        guard !cards.isEmpty else { return nil }
        let named = cards.map { vocabulary.hazards(in: $0.path.last ?? "") }
        var hazards: [String] = []
        if !named.contains(where: \.isEmpty) {
            for hazard in named.joined() where !hazards.contains(hazard) { hazards.append(hazard) }
        }
        return ManualReply(notes: .init(cards: cards, hazards: hazards))
    }

    /// A manual's table has no prose read round it (Plan MV P2), so its values say so.
    func limits(for fact: ManualFact) -> FactLimits {
        guard fact.kind == .value else { return .nothing }
        guard ManualFactSet.isCore(document: fact.table.document) else { return .unread }
        return limits[fact.table] ?? FactLimits.nothing
    }

    // MARK: - Printed in more than one place (Plan MV P2)

    /// What is said when the same thing is printed differently in two places: that they differ,
    /// then each as printed with where it is, then each limit and safety card once. No value is
    /// given as the answer.
    func disputed(_ facts: [ManualFact]) -> ManualReply {
        var said = ["This is printed in more than one place, and they don't say the same thing, "
                    + "so I can't give you one answer."]
        var safety: [ManualCard] = []
        var limitsSaid: [String] = []
        for fact in facts {
            guard let answer = FactAnswer(fact, vocabulary: vocabulary) else {
                said.append("One of them can't be read clearly enough to give.")
                continue
            }
            said.append(FactText.sentence("From \(origin(of: fact)): " + answer.spoken))
            if let limit = limits(for: fact).spoken, !limitsSaid.contains(limit) { limitsSaid.append(limit) }
            for card in SafetyCards.cards(for: fact, in: safetyCards, vocabulary: vocabulary) where !safety.contains(card) {
                safety.append(card)
            }
        }
        said += limitsSaid
        said.append("Check the printed pages before you go by either.")
        // The owner, 2026-12-02: then ask which to use, after the limits and safety notes.
        return .joined([ManualReply(said.joined(separator: " ")), notes(safety), ManualReply(whichQuestion(facts))],
                       separator: " ")
    }

    /// "Which one should I use: the Invented Service Manual, or the vault's own notes?" Each place
    /// by the name a dispute says it by; by order when two have the same name.
    func whichQuestion(_ facts: [ManualFact]) -> String {
        let names = facts.map { fact in
            ManualFactSet.isCore(document: fact.table.document) ? "the vault's own notes" : "the " + fact.citation.source
        }
        let ordinals = ["the first", "the second", "the third", "the fourth"]
        let said = Set(names).count == names.count || names.count > ordinals.count ? names
            : Array(ordinals.prefix(names.count))
        let joined: String = said.dropLast().joined(separator: ", ") + ", or " + (said.last ?? "")
        return "Which one should I use: " + joined + "?"
    }

    /// The line a chosen value is said with (owner, 2026-12-02): where it is printed, and that the
    /// technician chose it.
    func choiceLine(_ fact: ManualFact) -> String {
        "You chose the value from \(origin(of: fact))."
    }

    /// Where a fact is from, in words: the imported manual's title, or the vault's own file.
    func origin(of fact: ManualFact) -> String {
        guard ManualFactSet.isCore(document: fact.table.document) else { return fact.citation.source }
        let file = (fact.citation.source as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        return "this vault's own notes, \(file)"
    }

    /// Every place the facts are printed, as said, each once. A manual's place names its book; the
    /// vault's own notes are named before the place they cite.
    func places(of facts: [ManualFact]) -> String {
        var places: [String] = []
        for fact in facts {
            var place: String = fact.citation.spoken(vocabulary)
            if ManualFactSet.isCore(document: fact.table.document) {
                let own: String = origin(of: fact)
                place = own + ", citing " + place
            }
            if !places.contains(place) { places.append(place) }
        }
        return places.joined(separator: "; ")
    }

    /// Safety cards read out: each section's heading once, then every word of its cards. Only the
    /// marks that start a list item are left out.
    static func spokenSafety(_ cards: [ManualCard]) -> String? {
        guard !cards.isEmpty else { return nil }
        var said: [String] = []
        var path: [String] = []
        for card in cards {
            let lines = card.body.split(separator: "\n").map { line -> String in
                line.hasPrefix("- ") ? String(line.dropFirst(2)) : String(line)
            }
            let body = lines.map(FactText.sentence).joined(separator: " ")
            if card.path != path, let heading = card.path.last {
                said.append(FactText.sentence(heading) + " " + body)
                path = card.path
            } else {
                said.append(body)
            }
        }
        return "Safety notes. " + said.joined(separator: " ")
    }

    /// Whether `fact` is certainly what `said` asks of this unit: printed for it, read in full, and
    /// with every condition it depends on in the technician's own words.
    func isCertain(_ fact: ManualFact, said: String, equipment: EquipmentIdentity) -> Bool {
        // A value read from a picture of a manual's table is never given without a model to say so
        // and a page to check (Plan MV P2). A vault's own text has none.
        // Nor is one whose row was read through an annotation: what the author wrote is the reading.
        guard let unit = models.model(of: equipment), fact.isRead, fact.quantityBasis == .known, fact.pictureNote == nil,
              !fact.isAnnotated, fact.scope.applies(to: equipment) == .applies else { return false }
        let heard = FactGrounding.hear(said, vocabulary: vocabulary, models: models)
        // A model named in the turn has to be the unit's own.
        guard heard.models.allSatisfy({ $0 == unit }) else { return false }
        return fact.conditions.allSatisfy { heard.values[$0.name] == [$0.value] }
    }

    /// Why a fact can't be given, in words for the technician, with where the manual prints what
    /// was asked for when it prints it.
    func miss(_ reason: FactResolver.Reason, quantity: String? = nil) -> String {
        // Not called `place`: Xcode 26 then can't compile the closure's call to `place(of:)`.
        let printedPlace = quantity.flatMap { place(of: $0) }
        let pointer = printedPlace.map { " The manual prints \($0.name) here: \($0.place)." } ?? ""
        switch reason {
        case .notForThisUnit: return "The manual prints that for other models, not this unit." + pointer
        case .conditionNotInManual: return "The manual doesn't print that value for those conditions." + pointer
        case .otherUnit: return "The manual doesn't print it in that unit, and I don't convert it." + pointer
        case .unclear: return "I can't read that value clearly enough to give it." + pointer
        case .unitNotCovered: return "This vault's manuals don't cover the unit on this job, so I can't give you its values."
        case .severalModels: return "That names more than one model. Ask me about one at a time."
        case .severalThings: return "That asks for more than one value. Ask me for one at a time."
        case .contradiction: return "I can't tell which conditions you mean. Say the value and its conditions again."
        case .noQuantity: return "I can't tell which value you want. Say its name, as the manual has it."
        case .notInManual: return "I can't find that value in the tables I can read."
        case .unknownWords:
            return "I can't match all of that to one printed value. Ask for one thing at a time, by its name." + pointer
        case .conflicting: return "I can't match that to one printed value." + pointer
        }
    }

    /// Where the first value of a quantity is printed, when the vault has one.
    private func place(of quantity: String) -> (name: String, place: String)? {
        let key = FactText.phraseKey(quantity)
        guard let fact = facts.facts.first(where: { $0.kind == .value && FactText.phraseKey($0.quantity) == key }) else {
            return nil
        }
        return (fact.quantity, fact.citation.spoken(vocabulary))
    }

    /// The quantities `text` names that the vault has values of.
    func quantitiesWithValues(in text: String) -> [String] {
        let heard = FactGrounding.hear(text, vocabulary: vocabulary, models: models).quantities
        let known = Set(facts.facts.filter { $0.kind == .value }.map { FactText.phraseKey($0.quantity) })
        return heard.filter { known.contains(FactText.phraseKey($0)) }
    }

    // MARK: - What it holds

    /// Counts for the job tier's line. Nothing from the vault's text.
    struct Holdings: Equatable {
        var values = 0
        var codes = 0
        var parts = 0
        var cards = 0
    }

    var holdings: Holdings {
        Holdings(values: facts.facts.filter { $0.kind == .value }.count,
                 codes: facts.facts.filter { $0.kind == .code }.count,
                 parts: facts.facts.filter { $0.kind == .part }.count, cards: cards.count)
    }
}

/// Keeps the book of the last vault text it was asked for (Plan MV P1), so it is read once for each
/// vault version, text, words and reader version, and not on every turn. In memory only.
@MainActor
final class ManualFactCache {

    struct Input {
        let vaultID: String
        let vaultName: String
        let version: String
        let template: TradeTemplate
        let files: [(filename: String, contents: String)]
        let vaultWords: Data?
        let companyWords: Data?
        /// The stored tables of the vault's imported manuals, checks applied (Plan MV P2).
        var manuals: [TableLookup.Source] = []
        /// What [[ManualTableCache]] numbered `manuals` when it read them. With it, the key holds
        /// this number and not the tables, so a turn encodes and hashes none of them. Without it,
        /// every table is encoded into the key, as before.
        var manualsRevision: Int?
    }

    /// The book, and what identifies it: a conversation about one book never carries into another.
    struct Entry {
        let key: String
        let book: ManualFactBook
    }

    private var entry: Entry?
    /// How many books have been built, for the tests.
    private(set) var builds = 0

    func entry(for input: Input) -> Entry {
        let key = Self.key(input)
        if let entry, entry.key == key { return entry }
        builds += 1
        // A file that can't be read as fact words, or is written for a newer version, is no words.
        func words(_ data: Data?) -> VaultFactWords? { data.flatMap { try? VaultFactWords.decode($0).get() } }
        let made = Entry(key: key, book: ManualFactBook(vaultName: input.vaultName, files: input.files,
                                                        template: input.template, vaultWords: words(input.vaultWords),
                                                        companyWords: words(input.companyWords),
                                                        manuals: input.manuals))
        entry = made
        return made
    }

    func removeAll() { entry = nil }

    private static func key(_ input: Input) -> String {
        var all = Data()
        func add(_ data: Data?) {
            // Each part's length goes first, so no two inputs run together into one.
            all.append(Data("\(data?.count ?? -1):".utf8))
            all.append(data ?? Data())
        }
        for text in [input.vaultID, input.vaultName, input.version, input.template.id.rawValue, "\(FactReader.version)"] {
            add(Data(text.utf8))
        }
        for file in input.files {
            add(Data(file.filename.utf8))
            add(Data(file.contents.utf8))
        }
        add(input.vaultWords)
        add(input.companyWords)
        // Each manual table as stored, so a table extracted again, reimported or checked differently
        // builds a new book (Plan MV P2). Whether it is withheld isn't stored, so it is added. The
        // table cache's number stands for them when there is one: it moves whenever they may have.
        add(Data("manuals \(input.manuals.count)".utf8))
        if let revision = input.manualsRevision {
            add(Data("revision \(revision)".utf8))
            return VaultDocumentLedger.hash(of: all)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for source in input.manuals {
            add(Data(source.documentId.utf8))
            add(Data(source.documentName.utf8))
            add(try? encoder.encode(source.table))
            add(Data((source.table.uncheckedWithheld ? "withheld" : "given").utf8))
        }
        return VaultDocumentLedger.hash(of: all)
    }
}

/// Everything a vault's manual tables for its facts depend on (Plan MV P2), each cheap to read and
/// none of it a table: when it is the same, the tables are. The store's number moves on every
/// write of a table or a document, the ledger and the list of documents still there move with
/// every manual added, removed, pending removal or re-read, and the checks, the organisation's
/// switch and the manifest's documents (its editions) are all here as they are.
struct ManualTableSignal: Equatable {
    let vaultID: String
    /// Which store the number is from.
    let store: ObjectIdentifier
    let tableGeneration: Int
    let ledger: VaultDocumentLedger
    /// The ledger's manuals still in the vault and the store, not photographed, sorted.
    let documentIds: [String]
    let checks: [TableCheck]
    let requireChecked: Bool
    let documents: [VaultDocument]
}

/// Keeps the active vault's manual tables as last read (Plan MV P2), so a turn neither queries the
/// store nor decodes, encodes or hashes a table when nothing they depend on has changed. When
/// anything in [[ManualTableSignal]] differs, they are read again. In memory only.
@MainActor
final class ManualTableCache {

    struct Entry: Equatable {
        let sources: [TableLookup.Source]
        /// Moves with every read, and never repeats in this cache, so [[ManualFactCache]]'s key can
        /// hold it in place of the tables. Zero is no manuals at all, which needs no read.
        let revision: Int

        static let noManuals = Entry(sources: [], revision: 0)
    }

    private var signal: ManualTableSignal?
    private var entry: Entry?
    private var revision = 0
    /// How many times the tables have been read, for the tests.
    private(set) var builds = 0

    /// The tables for `signal`: the last ones read when it is the same, otherwise `read()`'s.
    func entry(for signal: ManualTableSignal, read: () -> [TableLookup.Source]) -> Entry {
        if let entry, self.signal == signal { return entry }
        builds += 1
        revision += 1
        let made = Entry(sources: read(), revision: revision)
        self.signal = signal
        entry = made
        return made
    }

    /// The revision keeps counting, so no later read is mistaken for an earlier one.
    func removeAll() {
        signal = nil
        entry = nil
    }
}
