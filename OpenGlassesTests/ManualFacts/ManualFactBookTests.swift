import XCTest
@testable import OpenGlasses

/// Plan MV P1: what is said with a fact, and when a vault's book is built.
final class ManualFactBookTests: XCTestCase {

    private func reply(_ turn: String, on model: String, book: ManualFactBook) throws -> String {
        let unit = try ManualFactSupport.lennoxUnit(model)
        guard case .fact(let fact, let answer) = book.facts.resolver.resolve(.init(turn: turn, equipment: unit)) else {
            XCTFail("no fact: \(turn)")
            return ""
        }
        return book.reply(for: fact, answer).text
    }

    // MARK: - Limits

    func testTheManifoldSectionsLimitIsSaidWithItsValue() throws {
        let said = try reply("low fire manifold on natural gas", on: "090XV60C", book: ManualFactSupport.lennoxBook())
        XCTAssertTrue(said.hasPrefix("Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85 inches of "
                                     + "water column. Table 39, service manual page 67. The manual also says: "), said)
        XCTAssertTrue(said.contains("Valid 0\u{2013}7,500 "), said)
        // The file's own opening covers every table under it.
        XCTAssertTrue(said.contains("must not be adjusted"), said)
        XCTAssertTrue(said.contains("5 minutes"), said)
        // A value printed for reference is said as that, with its own words.
        XCTAssertTrue(said.contains("Nameplate values for reference: 3.5"), said)
        XCTAssertLessThan(try XCTUnwrap(said.range(of: "0.30 to 0.85")).lowerBound,
                          try XCTUnwrap(said.range(of: "Nameplate")).lowerBound)
    }

    func testEverySentenceWithANumberOrALimitIsSaidAndAnythingElseIsMentioned() throws {
        func limits(_ prose: String) throws -> FactLimits {
            let sections = CoreMarkdown.sections(in: "## Values\n\(prose)\n")
            return FactLimits.reading(sections, vocabulary: try ManualFactSupport.lennox().vocabulary)
        }
        let altitude = try limits("Valid 0\u{2013}4,000 ft.")
        XCTAssertEqual(altitude.sentences.count, 1)
        XCTAssertTrue(try XCTUnwrap(altitude.sentences.first).hasPrefix("Valid 0\u{2013}4,000 "))
        XCTAssertFalse(altitude.hasMore)
        XCTAssertEqual(try limits("Only with the kit fitted.").sentences, ["Only with the kit fitted."])
        XCTAssertEqual(try limits("Not for outdoor units").sentences, ["Not for outdoor units."])
        let plain = try limits("The tap is on the left.")
        XCTAssertEqual(plain, .init(sentences: [], hasMore: true))
        XCTAssertEqual(plain.spoken, "That section has notes I haven't read out.")
        XCTAssertTrue(try limits("").isEmpty)
        XCTAssertNil(FactLimits.nothing.spoken)
        // A page is where something is printed, not a limit.
        XCTAssertEqual(try limits("See page 12."), .init(sentences: [], hasMore: true))
    }

    func testACodesRowHasNoLimits() throws {
        let book = try ManualFactSupport.lennoxBook()
        let code = try XCTUnwrap(book.facts.facts.first { $0.key == "E223" })
        XCTAssertTrue(book.limits(for: code).isEmpty)
    }

    // MARK: - Safety

    /// Every word of every gas card, after the value.
    func testAGasPressureIsSaidWithEveryGasCard() throws {
        let book = try ManualFactSupport.lennoxBook()
        let said = try reply("high fire manifold on propane", on: "070XV36B", book: book)
        let cards = SafetyCards.cards(for: "gas", in: book.safetyCards, vocabulary: book.vocabulary)
        XCTAssertGreaterThan(cards.count, 2)
        for line in cards.flatMap({ $0.body.split(separator: "\n") }) {
            let words = line.hasPrefix("- ") ? line.dropFirst(2) : line
            XCTAssertTrue(said.contains(words), String(words))
        }
        XCTAssertLessThan(try XCTUnwrap(said.range(of: "9.1 to 10.5")).lowerBound,
                          try XCTUnwrap(said.range(of: "Safety notes.")).lowerBound)
        XCTAssertNil(ManualFactBook.spokenSafety([]))
    }

    func testSeveralFactsSayEachLimitAndCardOnce() throws {
        let book = try ManualFactSupport.lennoxBook()
        let facts: [(fact: ManualFact, answer: FactAnswer)] = book.facts.facts.filter { $0.quantity == "manifold pressure" }
            .compactMap { fact in FactAnswer(fact, vocabulary: book.vocabulary).map { (fact: fact, answer: $0) } }
        XCTAssertGreaterThan(facts.count, 2)
        let said = book.reply(for: facts).text
        XCTAssertEqual(said.components(separatedBy: "Safety notes.").count, 2)
        XCTAssertEqual(said.components(separatedBy: "The manual also says:").count, 2)
        for (_, answer) in facts { XCTAssertTrue(said.contains(answer.spoken)) }
    }

    // MARK: - No value

    func testAMissSaysWhereTheManualPrintsItAndNoValue() throws {
        let book = try ManualFactSupport.lennoxBook()
        let said = book.miss(.unknownWords, quantity: "manifold pressure")
        XCTAssertTrue(said.hasSuffix("The manual prints manifold pressure here: Table 39, service manual page 67."), said)
        XCTAssertFalse(said.contains("0.4"))
        XCTAssertFalse(book.miss(.notInManual, quantity: "superheat").contains("prints"))
        XCTAssertEqual(book.quantitiesWithValues(in: "why is the manifold pressure high"), ["manifold pressure"])
        XCTAssertEqual(book.quantitiesWithValues(in: "what's the superheat"), [])
    }

    func testAMissHasNoPlanWordsAndNoAdvice() throws {
        let book = try ManualFactSupport.lennoxBook()
        let reasons: [FactResolver.Reason] = [
            .noQuantity, .severalThings, .unknownWords, .contradiction, .severalModels, .unitNotCovered, .notInManual,
            .notForThisUnit, .conditionNotInManual, .otherUnit, .unclear, .conflicting,
        ]
        for reason in reasons {
            let said = book.miss(reason)
            XCTAssertTrue(said.hasSuffix("."), reason.rawValue)
            XCTAssertNil(said.rangeOfCharacter(from: .decimalDigits), reason.rawValue)
            XCTAssertFalse(said.lowercased().contains("adjust"), reason.rawValue)
        }
    }

    // MARK: - Cards

    /// A card that could mean something else by itself is never a source.
    func testACardThatRunsOnFromAListsIntroductionIsLeftOut() throws {
        let items = (1...40).map { "- Open the left service port number \($0) and leave it standing open." }
        let text = "# Notes\n\n## Ports\n\nNever do these:\n" + items.joined(separator: "\n") + "\n"
        let book = try ManualFactSupport.book([("notes.md", text)])
        XCTAssertEqual(book.cards.count, 1)
        XCTAssertTrue(try XCTUnwrap(book.cards.first).body.hasPrefix("Never do these:"))
        let cut = ManualCard(file: "a.md", path: ["A"], body: "\u{2026}open the valve.",
                             citation: FactCitation(references: [], source: "a.md", heading: "A"))
        XCTAssertFalse(ManualFactBook.isWhole(cut, after: []))
    }

    func testSafetyChainsAndTableChecksAreNeverCards() throws {
        let book = try ManualFactSupport.lennoxBook()
        XCTAssertFalse(book.cards.contains { $0.file.lowercased().contains("safety") })
        XCTAssertFalse(book.cards.isEmpty)
        let held = book.holdings
        XCTAssertGreaterThan(held.values, 20)
        XCTAssertGreaterThan(held.codes, 20)
        XCTAssertGreaterThan(held.parts, 0)
        XCTAssertEqual(held.cards, book.cards.count)
    }

    func testAVaultWithNoTablesHasNoFactsAndStillHasCards() throws {
        let book = try ManualFactSupport.book([("notes.md", "# Notes\n\n## Filter\n\nThe filter slides out to the left.\n")])
        XCTAssertEqual(book.holdings, .init(values: 0, codes: 0, parts: 0, cards: 1))
        XCTAssertTrue(book.tables.isEmpty)
    }
}

/// Plan MV P1: the book is built once for each vault version, text and words.
@MainActor
final class ManualFactCacheTests: XCTestCase {

    private func input(id: String = "v", version: String = "1", text: String = "## A\nText.\n", words: Data? = nil,
                       company: Data? = nil) -> ManualFactCache.Input {
        .init(vaultID: id, vaultName: "V", version: version, template: .hvacR, files: [("a.md", text)],
              vaultWords: words, companyWords: company)
    }

    func testItIsBuiltOnceAndAgainOnlyWhenSomethingChanges() {
        let cache = ManualFactCache()
        let first = cache.entry(for: input())
        for _ in 0..<5 { XCTAssertEqual(cache.entry(for: input()).key, first.key) }
        XCTAssertEqual(cache.builds, 1)
        let words = Data(#"{"schema_version": "1.0"}"#.utf8)
        let changes: [ManualFactCache.Input] = [
            input(id: "w"), input(version: "2"), input(text: "## A\nOther text.\n"), input(words: words),
            input(company: words),
        ]
        var keys: Set<String> = [first.key]
        for (count, change) in changes.enumerated() {
            XCTAssertTrue(keys.insert(cache.entry(for: change).key).inserted, "\(count)")
            XCTAssertEqual(cache.builds, count + 2)
        }
        cache.removeAll()
        _ = cache.entry(for: input())
        XCTAssertEqual(cache.builds, changes.count + 2)
    }

    /// The words go no further than their own file, and a file that can't be used is no words.
    func testWordsThatCannotBeReadAreNone() {
        let cache = ManualFactCache()
        let newer = Data(#"{"schema_version": "9.0", "quantities": [{"name": "flue draft"}]}"#.utf8)
        let usable = Data(#"{"schema_version": "1.0", "quantities": [{"name": "flue draft"}]}"#.utf8)
        for data in [nil, Data("not json".utf8), newer] as [Data?] {
            let vocabulary = cache.entry(for: input(words: data)).book.vocabulary
            XCTAssertNil(vocabulary.meaning(in: FactText.turnWords("flue draft"), at: 0))
        }
        XCTAssertNotNil(cache.entry(for: input(words: usable)).book.vocabulary
            .meaning(in: FactText.turnWords("flue draft"), at: 0))
    }
}
