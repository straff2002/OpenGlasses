import XCTest
@testable import OpenGlasses

/// Plan MV P2: facts from the tables stored for a vault's imported manuals, beside its own files'.
///
/// The core is the example vault, as every fact test has it. Every imported table here is made up:
/// its models and words are the example vault's, and its values are invented.
final class ManualTableFactsTests: XCTestCase {

    static let manualID = "doc-invented-service-manual"
    static let manualName = "Invented Service Manual"

    /// An imported manual's manifold table, as stored: low fire and high fire on natural gas. The low
    /// row prints its page's label, which isn't the PDF's own page; the high row's page prints none.
    static func manifoldTable(title: String = "Manifold pressure", low: String = "0.35\u{2013}0.85",
                              high: String = "3.00\u{2013}3.80", id: String = manualID) -> TableLookup.Source {
        let lowPage = ManualTable.Page(physical: 71, printed: "67")
        let highPage = ManualTable.Page(physical: 72)
        let table = ManualTable(
            label: "Table 7", title: title, page: lowPage, rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"])],
            rows: [.init(path: ["Low"], cells: [.init(text: low)], page: lowPage),
                   .init(path: ["High"], cells: [.init(text: high)], page: highPage)])
        return TableLookup.Source(documentId: id, documentName: manualName, table: table)
    }

    static func makeBook(_ manuals: [TableLookup.Source] = [manifoldTable()]) throws -> ManualFactBook {
        ManualFactBook(vaultName: "Lennox SLP99 Furnace Service", files: try ManualFactSupport.lennoxFiles(),
                       template: .hvacR, vaultWords: try ManualFactSupport.lennoxWords(), manuals: manuals)
    }

    private func manualFacts(_ book: ManualFactBook, id: String = manualID) -> [ManualFact] {
        book.facts.facts.filter { $0.table.document == id }
    }

    private func resolve(_ turn: String, on model: String?, in book: ManualFactBook) throws -> FactResolver.Outcome {
        let unit = try model.map { try ManualFactSupport.lennoxUnit($0) }
        return book.facts.resolver.resolve(.init(turn: turn, equipment: unit))
    }

    // MARK: - Facts from a manual's table

    func testAManualsTableGivesFactsByTheSameRulesAfterTheCores() throws {
        let book = try Self.makeBook()
        let facts = manualFacts(book)
        XCTAssertEqual(facts.map(\.conditionText), ["firing rate=low fire fuel=natural gas",
                                                    "firing rate=high fire fuel=natural gas"])
        XCTAssertTrue(facts.allSatisfy { $0.kind == .value && $0.quantity == "manifold pressure" })
        XCTAssertTrue(facts.allSatisfy { $0.quantityBasis == .known && $0.isRead })
        // Nothing in the table prints a unit, so the vault's own word for this quantity gives one.
        XCTAssertEqual(facts.map(\.unit), ["in. w.c.", "in. w.c."])
        XCTAssertEqual(facts.map(\.scope.summary), ["unstated", "unstated"])
        // The core's own facts are exactly what they were, and first.
        let core = try ManualFactSupport.lennoxBook().facts.facts
        XCTAssertEqual(Array(book.facts.facts.prefix(core.count)), core)
        XCTAssertEqual(book.facts.facts.count, core.count + 2)
        XCTAssertEqual(book.tables, try ManualFactSupport.lennoxBook().tables, "table_lookup's core tables are unchanged")
    }

    /// A table limited to one model is limited the same way, and never hides another unit's value.
    func testAManualsScopedTableIsScopedAndExcludedForOtherUnits() throws {
        let scoped = Self.manifoldTable(title: "Manifold pressure, 090XV60C only", low: "0.30\u{2013}0.85")
        let book = try Self.makeBook([scoped])
        XCTAssertEqual(manualFacts(book).map(\.scope.summary), ["only 090XV60C", "only 090XV60C"])
        // On another model it is excluded, so the core's own row is the answer, and no dispute.
        guard case .fact(let fact, _) = try resolve("low fire manifold on natural gas", on: "070XV36B", in: book) else {
            return XCTFail("the other models' row")
        }
        XCTAssertTrue(ManualFactSet.isCore(document: fact.table.document))
        XCTAssertTrue(fact.value.isSame(as: .range(low: "0.40", high: "0.95")))
    }

    /// The page a manual's fact names is its printed one; the page it opens is the PDF's own.
    func testTheCitationSaysThePrintedPageAndKeepsThePDFsPageToOpen() throws {
        let book = try Self.makeBook()
        let facts = manualFacts(book)
        let low = try XCTUnwrap(facts.first?.citation.references.first)
        XCTAssertEqual(low.page, "67")
        XCTAssertFalse(low.isPDFPage)
        XCTAssertEqual(low.physicalPage, 71)
        XCTAssertEqual(low.documentId, Self.manualID)
        let spoken = try XCTUnwrap(facts.first).citation.spoken(book.vocabulary)
        XCTAssertEqual(spoken, "Table 7, Invented Service Manual page 67")
        XCTAssertFalse(spoken.contains("71"))
        // A page that prints no number is said as the PDF's own, and says so.
        let high = try XCTUnwrap(facts.last?.citation.references.first)
        XCTAssertTrue(high.isPDFPage)
        XCTAssertEqual(high.physicalPage, 72)
        XCTAssertEqual(try XCTUnwrap(facts.last).citation.spoken(book.vocabulary),
                       "Table 7, Invented Service Manual PDF page 72")
        // A vault's own file still cites only what its headings print.
        XCTAssertTrue(book.facts.facts.filter { ManualFactSet.isCore(document: $0.table.document) }
            .allSatisfy { $0.citation.references.allSatisfy { $0.documentId == nil && $0.physicalPage == nil } })
    }

    // MARK: - Limits

    /// The prose round a manual's table isn't read, so its value never sounds as if it had none.
    func testAManualsValueSaysItsLimitsWereNotRead() throws {
        let book = try Self.makeBook([Self.manifoldTable(title: "Manifold pressure, 090XV60C only", low: "0.30\u{2013}0.85")])
        let manual = try XCTUnwrap(manualFacts(book).first)
        XCTAssertEqual(book.limits(for: manual), .unread)
        XCTAssertFalse(book.limits(for: manual).isEmpty)
        XCTAssertEqual(book.limits(for: manual).spoken, FactLimits.unreadLine)
        let said = book.reply(for: manual, try XCTUnwrap(FactAnswer(manual, vocabulary: book.vocabulary))).text
        XCTAssertTrue(said.contains(FactLimits.unreadLine), said)
        XCTAssertNil(FactLimits.unreadLine.rangeOfCharacter(from: .decimalDigits))
        // A core value's limits are its section's, as before.
        let core = try XCTUnwrap(book.facts.facts.first { $0.kind == .value && ManualFactSet.isCore(document: $0.table.document) })
        XCTAssertNotEqual(book.limits(for: core), .unread)
    }

    // MARK: - Printed in two places

    /// The same value is one fact, whichever way its digits are printed.
    func testTheSameValueInTwoPlacesIsOneFact() throws {
        let book = try Self.makeBook()
        guard case .fact(let fact, let answer) = try resolve("high fire manifold on natural gas", on: "070XV36B", in: book)
        else { return XCTFail("one value") }
        XCTAssertTrue(fact.value.isSame(as: .range(low: "3.0", high: "3.8")), answer.spoken)
        XCTAssertTrue(book.facts.facts.filter { $0.conditionText == "firing rate=high fire fuel=natural gas" }.count > 1,
                      "sanity: both places print it")
    }

    func testWhatCountsAsTheSameValue() {
        XCTAssertTrue(FactValue.number("3.0").isSame(as: .number("3")))
        XCTAssertTrue(FactValue.number(".5").isSame(as: .number("0.50")))
        XCTAssertFalse(FactValue.number("3.0").isSame(as: .number("3.05")))
        XCTAssertFalse(FactValue.number("-3").isSame(as: .number("3")))
        XCTAssertTrue(FactValue.range(low: "0.30", high: "0.85").isSame(as: .range(low: "0.3", high: "0.850")))
        XCTAssertFalse(FactValue.range(low: "0.30", high: "0.85").isSame(as: .range(low: "0.35", high: "0.85")))
        XCTAssertFalse(FactValue.range(low: "3", high: "3").isSame(as: .number("3")))
        XCTAssertTrue(FactValue.words("Manual reset").isSame(as: .words("manual  reset")))
        XCTAssertFalse(FactValue.words("manual reset").isSame(as: .words("auto reset")))
        XCTAssertFalse(FactValue.unclear.isSame(as: .unclear))
    }

    /// Two places that differ: neither value is given as the answer, both are said with where they
    /// are, and nothing that needs one certain value can use either.
    func testTwoPlacesThatDifferGiveNoValueAsTheAnswer() throws {
        let book = try Self.makeBook()
        let turn = "low fire manifold on natural gas"
        guard case .disputed(let facts) = try resolve(turn, on: "090XV60C", in: book) else {
            return XCTFail("a dispute")
        }
        XCTAssertEqual(facts.count, 2)
        XCTAssertTrue(facts.contains { ManualFactSet.isCore(document: $0.table.document) })
        XCTAssertTrue(facts.contains { $0.table.document == Self.manualID })

        let said = book.disputed(facts).text
        XCTAssertTrue(said.hasPrefix("This is printed in more than one place, and they don't say the same thing, "
                                     + "so I can't give you one answer."), said)
        XCTAssertTrue(said.contains("0.30 to 0.85 inches of water column"), said)
        XCTAssertTrue(said.contains("0.35 to 0.85 inches of water column"), said)
        XCTAssertTrue(said.contains("From Invented Service Manual: "), said)
        XCTAssertTrue(said.contains("Table 7, Invented Service Manual page 67."), said)
        XCTAssertTrue(said.contains("From this vault's own notes, service values: "), said)
        XCTAssertTrue(said.contains("Table 39, service manual page 67."), said)
        XCTAssertTrue(said.contains(FactLimits.unreadLine), said)
        XCTAssertTrue(said.contains("Valid 0\u{2013}7,500"), "the core's limits are said too")
        XCTAssertTrue(said.contains("Check the printed pages before you go by either."), said)
        XCTAssertTrue(said.contains("Safety notes."), "gas brings its cards")
        XCTAssertLessThan(try XCTUnwrap(said.range(of: "0.30 to 0.85")).lowerBound,
                          try XCTUnwrap(said.range(of: "Safety notes.")).lowerBound)

        // The no-signal route and a reading's comparison need one certain fact, and get none.
        let comparison = "log manifold pressure 0.6 inches of water column on low fire, natural gas"
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        XCTAssertNil(ReadingComparison.comparison(said: comparison, quantity: "manifold pressure", value: "0.6",
                                                  unit: "in. w.c.", equipment: unit, book: book))
        XCTAssertNotNil(ReadingComparison.comparison(said: comparison, quantity: "manifold pressure", value: "0.6",
                                                     unit: "in. w.c.", equipment: unit,
                                                     book: try ManualFactSupport.lennoxBook()),
                        "sanity: without the manual it compares")
        if case .fact = try resolve(turn, on: "090XV60C", in: book) { XCTFail("no one fact") }
    }

    /// With no unit, the model is asked first, as it was, and the dispute is the next turn's.
    func testWithNoUnitTheModelIsAskedFirst() throws {
        let book = try Self.makeBook()
        guard case .question(let question) = try resolve("low fire manifold on natural gas", on: nil, in: book) else {
            return XCTFail("a question")
        }
        XCTAssertEqual(question.spoken, "Which model is it?")
    }

    /// A value that can't be read clearly may be the one that was wanted.
    func testADisputeWithAnUnclearValueIsUnclear() throws {
        var source = Self.manifoldTable()
        var table = source.table
        table.rows[0].cells[0].uncertain = true
        source = TableLookup.Source(documentId: source.documentId, documentName: source.documentName, table: table)
        let outcome = try resolve("low fire manifold on natural gas", on: "090XV60C", in: try Self.makeBook([source]))
        XCTAssertEqual(outcome, .nothing(.unclear))
    }

    /// Two of a vault's own files are read as they always were: only a manual can dispute.
    func testWithNoManualsNothingChanges() throws {
        let before = try ManualFactSupport.lennoxBook()
        let after = try Self.makeBook([])
        XCTAssertEqual(after.facts, before.facts)
        XCTAssertEqual(after.holdings, before.holdings)
        XCTAssertEqual(after.cards, before.cards)
        let turns = ["low fire manifold on natural gas", "high fire manifold on propane", "what does E223 mean",
                     "low fire manifold"]
        for turn in turns {
            for model in ["090XV60C", "070XV36B", nil] as [String?] {
                XCTAssertEqual(try resolve(turn, on: model, in: after), try resolve(turn, on: model, in: before), turn)
            }
        }
    }
}

// MARK: - The book's cache

/// Plan MV P2: a book is built again when any stored table it was read from changes.
@MainActor
final class ManualTableFactCacheTests: XCTestCase {

    private func input(_ manuals: [TableLookup.Source]) -> ManualFactCache.Input {
        .init(vaultID: "v", vaultName: "V", version: "1", template: .hvacR, files: [("a.md", "## A\nText.\n")],
              vaultWords: nil, companyWords: nil, manuals: manuals)
    }

    func testAChangedStoredTableBuildsANewBook() {
        let cache = ManualFactCache()
        let table = ManualTableFactsTests.manifoldTable()
        let first = cache.entry(for: input([table]))
        for _ in 0..<3 { XCTAssertEqual(cache.entry(for: input([table])).key, first.key) }
        XCTAssertEqual(cache.builds, 1)

        var withheld = table.table
        withheld.uncheckedWithheld = true
        let changes: [[TableLookup.Source]] = [
            [ManualTableFactsTests.manifoldTable(low: "0.36\u{2013}0.85")],
            [TableLookup.Source(documentId: table.documentId, documentName: table.documentName, table: withheld)],
            [ManualTableFactsTests.manifoldTable(id: "another-document")],
            [table, ManualTableFactsTests.manifoldTable(id: "another-document")],
            [],
        ]
        var keys: Set<String> = [first.key]
        for (count, change) in changes.enumerated() {
            XCTAssertTrue(keys.insert(cache.entry(for: input(change)).key).inserted, "\(count)")
            XCTAssertEqual(cache.builds, count + 2)
        }
        // The new book has the new value.
        let changed = cache.entry(for: input(changes[0])).book
        XCTAssertTrue(changed.facts.facts.contains { $0.value.isSame(as: .range(low: "0.36", high: "0.85")) })
    }
}

/// Plan MV P2: a vault's manual tables are read again only when something they depend on changes,
/// and the book's key then holds the read's number, not the tables.
@MainActor
final class ManualTableCacheTests: XCTestCase {

    /// Stands for the document store the number is from.
    private let store = NSObject()

    private func signal(generation: Int = 1, ledger: VaultDocumentLedger = .init(), ids: [String] = ["doc-a"],
                        checks: [TableCheck] = [], required: Bool = false,
                        documents: [VaultDocument] = [.init(file: "a.pdf", title: "Invented Manual")],
                        vault: String = "v") -> ManualTableSignal {
        ManualTableSignal(vaultID: vault, store: ObjectIdentifier(store), tableGeneration: generation, ledger: ledger,
                          documentIds: ids, checks: checks, requireChecked: required, documents: documents)
    }

    func testTheSameSignalReadsNothing() {
        let cache = ManualTableCache()
        var reads = 0
        let table = ManualTableFactsTests.manifoldTable()
        let first = cache.entry(for: signal()) { reads += 1; return [table] }
        for _ in 0..<5 {
            XCTAssertEqual(cache.entry(for: signal()) { reads += 1; return [] }, first)
        }
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(cache.builds, 1)
        XCTAssertEqual(first.sources, [table])
    }

    func testAnyChangeReadsAgainWithANewNumber() {
        let cache = ManualTableCache()
        let check = TableCheck(documentHash: "abc", table: "Table 7", row: ["Low"], column: ["Natural gas"],
                               kind: .confirmed, value: "1", by: "Vault author", at: Date(timeIntervalSince1970: 0),
                               origin: .phone)
        let changes = [
            signal(generation: 2),
            signal(generation: 2, ledger: .init(entries: [])),
            signal(generation: 2, ids: ["doc-a", "doc-b"]),
            signal(generation: 2, ids: ["doc-a", "doc-b"], checks: [check]),
            signal(generation: 2, ids: ["doc-a", "doc-b"], checks: [check], required: true),
            signal(generation: 2, ids: ["doc-a", "doc-b"], checks: [check], required: true,
                   documents: [.init(file: "a.pdf", title: "Invented Manual", edition: "2025")]),
            signal(generation: 2, ids: ["doc-a", "doc-b"], checks: [check], required: true, vault: "w"),
        ]
        var numbers: Set<Int> = [cache.entry(for: signal()) { [] }.revision]
        for (count, change) in changes.enumerated() {
            let entry = cache.entry(for: change) { [] }
            if count == 1 {
                // An empty ledger is what `.init()` is: the same signal, nothing read.
                XCTAssertFalse(numbers.insert(entry.revision).inserted)
                continue
            }
            XCTAssertTrue(numbers.insert(entry.revision).inserted, "\(count)")
        }
        XCTAssertEqual(cache.builds, changes.count)
        // Forgotten, the next read never reuses a number.
        cache.removeAll()
        XCTAssertTrue(numbers.insert(cache.entry(for: signal()) { [] }.revision).inserted)
        XCTAssertFalse(numbers.contains(ManualTableCache.Entry.noManuals.revision))
    }

    /// With the read's number, the book's key holds it and not the tables: the same number is the same
    /// book, and a new one builds a new book.
    func testTheBooksKeyHoldsTheNumber() {
        let cache = ManualFactCache()
        func input(_ manuals: [TableLookup.Source], revision: Int) -> ManualFactCache.Input {
            var input = ManualFactCache.Input(vaultID: "v", vaultName: "V", version: "1", template: .hvacR,
                                              files: [("a.md", "## A\nText.\n")], vaultWords: nil, companyWords: nil,
                                              manuals: manuals)
            input.manualsRevision = revision
            return input
        }
        let table = ManualTableFactsTests.manifoldTable()
        let first = cache.entry(for: input([table], revision: 1))
        XCTAssertEqual(cache.entry(for: input([table], revision: 1)).key, first.key)
        XCTAssertEqual(cache.builds, 1)
        let next = cache.entry(for: input([ManualTableFactsTests.manifoldTable(low: "0.36\u{2013}0.85")], revision: 2))
        XCTAssertNotEqual(next.key, first.key)
        XCTAssertEqual(cache.builds, 2)
        XCTAssertTrue(next.book.facts.facts.contains { $0.value.isSame(as: .range(low: "0.36", high: "0.85")) })
    }
}

// MARK: - Cards from a manual's chunks

/// Plan MV P2: a retrieved chunk that is whole by itself is read as a card.
final class ManualPassageCardTests: XCTestCase {

    private func passage(_ text: String, section: String? = "Gas valve", kind: DocumentChunker.Kind = .prose)
        -> VaultRetriever.Passage {
        var passage = VaultRetriever.Passage(documentId: "doc-a", documentName: "Invented Service Manual", chunkIndex: 3,
                                             text: text, page: 14, section: section, similarity: 1, score: 1,
                                             matchedTokens: [])
        passage.printedPage = 12
        passage.kind = kind
        return passage
    }

    private let whole = "Measure in. w.c. across the valve. Do not adjust the outlet screw."

    func testAWholeChunkIsACardWithItsSectionInFrontAndTheWordsWrittenOut() throws {
        let book = try ManualFactSupport.lennoxBook()
        let card = try XCTUnwrap(ManualCard.card(from: passage(whole), vocabulary: book.vocabulary))
        XCTAssertEqual(card.path, ["Gas valve"])
        XCTAssertEqual(card.body, "Measure inches of water column across the valve. Do not adjust the outlet screw.")
        XCTAssertEqual(card.text, "Gas valve\n" + card.body)
        XCTAssertLessThanOrEqual(card.tokens, ManualCard.maximumTokens)
        XCTAssertEqual(card.passage, passage(whole))
        // Its place is the printed page, and the PDF's own is kept to open.
        let place = try XCTUnwrap(card.citation.references.first)
        XCTAssertEqual(place.page, "12")
        XCTAssertFalse(place.isPDFPage)
        XCTAssertEqual(place.physicalPage, 14)
        XCTAssertEqual(LocalManualReader.Source.card(card).place(book.vocabulary), "Invented Service Manual, page 12")
        // No section: no path, and nothing else changes.
        XCTAssertEqual(try XCTUnwrap(ManualCard.card(from: passage(whole, section: nil), vocabulary: book.vocabulary)).path, [])
    }

    func testAChunkThatIsNotWholeByItselfStaysAPassage() throws {
        let vocabulary = try ManualFactSupport.lennoxBook().vocabulary
        let long = Array(repeating: "Check the burner face for soot and lint before the next firing.", count: 14)
            .joined(separator: " ")
        let notCards = [
            "the outlet screw. Measure across the valve.",          // starts inside a sentence
            "- Measure across the valve.\n- Close it.",             // a list item, introduced before it
            "3. Measure across the valve.",                         // a numbered step
            "Measure across the valve. Then",                       // ends inside one
            "Never do these:",                                      // introduces what was cut off
            "Measure across the valve\u{2026} then close it.",      // an ellipsis
            long,                                                   // longer than a card
        ]
        for text in notCards { XCTAssertNil(ManualCard.card(from: passage(text), vocabulary: vocabulary), text) }
        XCTAssertGreaterThan(LocalJobContext.estimatedTokens(long), ManualCard.maximumTokens, "sanity")
        XCTAssertNil(ManualCard.card(from: passage(whole, kind: .tableRow), vocabulary: vocabulary), "a table's row")
        XCTAssertNil(ManualCard.card(from: passage(whole, kind: .chart), vocabulary: vocabulary), "a chart")
    }

    func testTheReaderOffersWholeChunksAsCardsOnlyWithTheVaultsWords() throws {
        let book = try ManualFactSupport.lennoxBook()
        let passages = [passage(whole), passage("the outlet screw. Measure across the valve.")]
        guard case .sources(let offered) = LocalManualReader.candidates(
            cards: [], passages: passages, unit: nil, models: book.models, vocabulary: book.vocabulary) else {
            return XCTFail("sources")
        }
        XCTAssertEqual(offered.count, 2)
        guard case .card(let card) = offered[0], case .passage = offered[1] else { return XCTFail("a card, then a passage") }
        XCTAssertEqual(card.passage, passages[0])
        // Without the words, as P1 had it.
        XCTAssertEqual(LocalManualReader.candidates(cards: [], passages: passages, unit: nil, models: book.models),
                       .sources(passages.map { LocalManualReader.Source.passage($0) }))
    }

    /// A card made from a chunk is checked as a passage is: its edges are where the page was cut.
    func testACardFromAChunkIsCheckedAsAPassageIs() throws {
        let book = try ManualFactSupport.lennoxBook()
        let card = try XCTUnwrap(ManualCard.card(from: passage(whole), vocabulary: book.vocabulary))
        XCTAssertTrue(LocalManualReader.Source.card(card).hasCutEdges)
        XCTAssertTrue(LocalManualReader.Source.passage(passage(whole)).hasCutEdges)
        let own = ManualCard(file: "a.md", path: ["A"], body: "Text.", citation: FactCitation(references: [], source: "a.md",
                                                                                               heading: "A"))
        XCTAssertFalse(LocalManualReader.Source.card(own).hasCutEdges)

        func answer(_ said: String, quote: String) throws -> String? {
            let question = "what does it say?"
            let prompt = try XCTUnwrap(LocalManualReader.prompt(question: question, sources: [.card(card)], book: book,
                                                                rules: [], unit: nil, budgetTokens: 10_000))
            return LocalManualReader.answer(in: ManualFactSupport.reading(said, quote: quote), to: question,
                                            prompt: prompt, book: book, unit: nil)?.text
        }
        XCTAssertEqual(try answer("Measure inches of water column across the valve.",
                                  quote: "Measure inches of water column across the valve."),
                       "Measure inches of water column across the valve.")
        // Its limit can't be left out, and no number can be added.
        XCTAssertNil(try answer("Adjust the outlet screw.", quote: "adjust the outlet screw"))
        XCTAssertNil(try answer("Measure 3 inches of water column across the valve.",
                                quote: "Measure inches of water column across the valve."))
    }
}

// MARK: - Never leaves the phone

/// Plan MV P2 (JJ decision 1, Plan FS): facts, cards and limits are derived in memory and never
/// stored, packed, sealed, linked, exported or reported.
final class ManualFactsStayOnThePhoneTests: XCTestCase {

    func testNothingDerivedCanBeEncoded() {
        let types: [Any.Type] = [ManualFact.self, ManualFactSet.self, ManualFactBook.self, ManualCard.self,
                                 FactCitation.self, FactLimits.self, FactAnswer.self]
        for type in types { XCTAssertFalse(type is Encodable.Type, "\(type)") }
        // A core table can't be stored by mistake either.
        let core = ManualTable(label: "", title: "", page: .unpaged, columns: [], rows: [],
                               source: .vaultCore(file: "a.md", headings: ["A"]))
        XCTAssertThrowsError(try JSONEncoder().encode(core))
    }

    /// The ways a vault, a job or a report leaves the phone never name what is derived from a manual.
    func testNoWayOffThePhoneNamesThem() throws {
        let sources = ManualFactSupport.repoRoot.appendingPathComponent("OpenGlasses/Sources", isDirectory: true)
        let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        let files = (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
        let vaultExits = ["VaultExporter", "VaultPack", "VaultLink", "VaultArchive", "VaultPublisher", "VaultCompanyLayer",
                          "VaultLayerMerge", "VaultDocumentCarry"]
        let exits = files.filter { url in
            let name = url.lastPathComponent
            return vaultExits.contains { name.hasPrefix($0) } || name.contains("Export") || name.contains("SupportReport")
        }
        let names = Set(exits.map(\.lastPathComponent))
        for expected in ["VaultExporter.swift", "VaultPack.swift", "VaultCompanyLayer.swift", "VaultDocumentCarry.swift",
                         "VaultPublisher.swift", "SessionExporter.swift", "SupportReporting.swift"] {
            XCTAssertTrue(names.contains(expected), "sanity: the scan finds \(expected)")
        }
        let markers = ["ManualFact", "manualFacts", "ManualCard", "FactReader", "FactLimits", "FactAnswer",
                       "FactCitation", "manualFactTables"]
        for url in exits {
            let text = try String(contentsOf: url, encoding: .utf8)
            for marker in markers {
                XCTAssertFalse(text.contains(marker), "\(url.lastPathComponent) names \(marker)")
            }
        }
    }
}
