import XCTest
@testable import OpenGlasses

private typealias Row = OpenGlasses.DraftRow
private typealias AnnotationRow = OpenGlasses.FactAnnotationRow
private typealias Page = OpenGlasses.DraftPage
private typealias Parser = OpenGlasses.PastedDraftParser

/// Plan MV P2 — `facts.json` annotations authored as LW's fourth layer: the prompt kit, the paste
/// parser, the check against the page, the proposal cards, keeping them into the file, and the vault
/// check's value questions. The manual's page text and tables are made up; the models are the
/// example vault's, and every value is invented.
final class FactAnnotationAuthoringTests: XCTestCase {

    typealias Mark = DraftRowCheck.Outcome.Mark

    /// PDF page 71 prints 67.
    static let manual = ManualPageText(
        texts: [
            1: "Service manual\nSLP99UH090XV60CK and SLP99UH070XV36BK furnaces",
            71: "Table 7 Manifold pressure\nFiring rate Natural gas\nLow, 090XV60C with kit 0.35-0.85\nHigh 3.00-3.80",
            72: "Table 8 Temperature rise\nAll models 30-60",
        ],
        labels: PageLabelMap([PageLabel(page: 71, label: "67", source: .printed)]))

    private func annotation(_ row: String = "Low, 090XV60C with kit", table: String = "Table 7",
                            models: String? = "090XV60C", conditions: String? = "low fire",
                            page: String = "67") -> AnnotationRow {
        AnnotationRow(table: table, row: row, models: models, conditions: conditions, page: Page(cited: page))
    }

    // MARK: - The kit and the parser

    func testTheKitStatesItsFormatAndAsksForNoValue() {
        let prompt = PromptKit.prompt(for: .factAnnotations, template: .hvacR, manualTitle: "Service manual")
        XCTAssertEqual(prompt.components(separatedBy: "\n").last, "table | row as printed | models | conditions | page")
        XCTAssertTrue(prompt.contains("Never give a value"))
        XCTAssertTrue(prompt.contains("exactly as the manual prints them"))
        XCTAssertTrue(prompt.contains("Never guess"))
        XCTAssertTrue(prompt.contains("\"Service manual\""))
        XCTAssertEqual(Parser.parse(PromptKit.format(.factAnnotations), layer: .factAnnotations).rows, [])
    }

    func testAPastedReplyParsesAndWhatSaysNothingIsShown() {
        let parsed = Parser.parse("""
        Here are the rows:
        | table | row as printed | models | conditions | page |
        |---|---|---|---|---|
        | Table 7 | Low, 090XV60C with kit | 090XV60C | low fire | 67 |
        | Table 7 | High | - | high fire | p. 67 |
        | Table 8 | All models | - | - | 68 |
        | Table 7 | Low | 0.35 |
        """, layer: .factAnnotations)
        XCTAssertEqual(parsed.rows, [
            .factAnnotation(annotation()),
            .factAnnotation(annotation("High", models: nil, conditions: "high fire")),
        ])
        XCTAssertEqual(parsed.unparsed.map(\.line), [1, 6, 7], "prose, a row that says nothing, and one out of shape")
    }

    // MARK: - The check against the page

    func testTheTableAndRowMustBeOnThePageAndTheModelsInTheManual() {
        XCTAssertEqual(DraftRowCheck.check(.factAnnotation(annotation()), in: Self.manual).mark, .checked)
        XCTAssertEqual(DraftRowCheck.check(.factAnnotation(annotation()), in: Self.manual).page, 71)
        // Read as the PDF's own page when nothing prints it, and found on another page when cited wrong.
        XCTAssertEqual(DraftRowCheck.check(.factAnnotation(annotation(page: "71")), in: Self.manual).mark, .checked)
        XCTAssertEqual(DraftRowCheck.check(.factAnnotation(annotation(page: "72")), in: Self.manual).mark,
                       .foundOnAnotherPage(71))
        XCTAssertEqual(DraftRowCheck.check(.factAnnotation(annotation("Medium")), in: Self.manual).mark, .notFound)
        let misspelt = DraftRowCheck.check(.factAnnotation(annotation(models: "090XV61C")), in: Self.manual)
        XCTAssertEqual(misspelt.mark, .notFound)
        XCTAssertEqual(misspelt.missingSpellings, ["090XV61C"])
        XCTAssertFalse(DraftRowCheck.check(.factAnnotation(annotation()), in: Self.manual).inManualsWords,
                       "a row as printed is a heading, not the manual's sentences")
        XCTAssertEqual(DraftRowCheck.modelSpellings(in: "all models except 090XV60C and 070XV36B"),
                       ["090XV60C", "070XV36B"])
    }

    // MARK: - The review

    /// A proposal is the phone's guess: it is kept only once edited, and Keep all checked passes it by.
    func testAProposalWaitsForTheAuthorAndAPastedRowForItsWords() {
        let proposed = DraftReview.items([(.factAnnotation(annotation()), false)], origin: .proposal, in: Self.manual)
        XCTAssertEqual(proposed[0].outcome.mark, .needsAuthor)
        XCTAssertNil(proposed[0].keepPage)
        XCTAssertEqual(DraftReview.keepAllChecked(proposed), [])
        let edited = DraftReview.editing(proposed[0], to: .factAnnotation(annotation()), in: Self.manual)
        XCTAssertEqual(edited.outcome.mark, .checked)
        XCTAssertEqual(edited.keepPage, 71)

        let unknown = DraftReview.items([(.factAnnotation(annotation()), false)], origin: .pasted, in: Self.manual,
                                        words: { _ in false })
        XCTAssertEqual(unknown[0].outcome.mark, .wordsNotKnown)
        XCTAssertEqual(DraftReview.keepAllChecked(unknown), [])
        let known = DraftReview.items([(.factAnnotation(annotation()), false)], origin: .pasted, in: Self.manual,
                                      words: { _ in true })
        XCTAssertEqual(DraftReview.keepAllChecked(known), [known[0].id])
    }

    func testOneCardPerTableOfRowsTheAppCannotRead() throws {
        let lennox = try ManualFactSupport.lennox()
        let page = ManualTable.Page(physical: 71, printed: "67")
        let table = ManualTable(
            label: "Table 7", title: "Manifold pressure", page: page, rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"])],
            rows: [.init(path: ["Low, 090XV60C with kit"], cells: [.init(text: "0.35\u{2013}0.85")], page: page),
                   .init(path: ["Low, all models except 090XV60C with kit"], cells: [.init(text: "0.40\u{2013}0.95")], page: page),
                   .init(path: ["High"], cells: [.init(text: "3.00\u{2013}3.80")], page: page)])
        let read = ManualTable(label: "Table 8", title: "Manifold pressure", page: page, rowHeaders: ["Firing rate"],
                               columns: [.init(path: ["Natural gas"])],
                               rows: [.init(path: ["High"], cells: [.init(text: "3.00\u{2013}3.80")], page: page)])
        let cards = FactAnnotationProposals.propose(tables: [table, read], manualTitle: "Service manual",
                                                    vocabulary: lennox.vocabulary, models: lennox.models)
        XCTAssertEqual(cards.map(\.table), ["Table 7"], "a table whose rows all read has no card")
        let rows = cards[0].rows.map(\.row)
        XCTAssertEqual(rows, [
            .factAnnotation(AnnotationRow(table: "Table 7", row: "Low, 090XV60C with kit", models: "090XV60C",
                                          conditions: "low fire", page: Page(cited: "67", physical: 71))),
            // "except": the models it prints may be the ones it leaves out, so none is guessed.
            .factAnnotation(AnnotationRow(table: "Table 7", row: "Low, all models except 090XV60C with kit", models: nil,
                                          conditions: "low fire", page: Page(cited: "67", physical: 71))),
        ])
        XCTAssertFalse(cards[0].rows.contains(where: \.copiedFromManual))
    }

    // MARK: - Keeping

    func testAKeptAnnotationIsWrittenIntoTheFileWithItsWordsOnly() throws {
        let first = try XCTUnwrap(DraftKeeper.keepingAnnotations([annotation()], document: "Service manual", in: ""))
        let words = try VaultFactWords.decode(Data(first.text.utf8)).get()
        XCTAssertEqual(words.version, .init(major: 1, minor: 1))
        XCTAssertEqual(words.annotations, [VaultFactWords.Annotation(table: "Table 7", row: "Low, 090XV60C with kit",
                                                                     models: "090XV60C", conditions: "low fire",
                                                                     page: "67", document: "Service manual")])
        let keys = Set(DraftKeeper.annotationEntry(annotation(), document: "Service manual").keys)
        XCTAssertTrue(keys.isDisjoint(with: VaultFactWords.valueFields))

        // An existing file keeps its words; the same row is replaced, another added.
        let existing = try String(contentsOf: ManualFactSupport.lennoxDirectory.appendingPathComponent("facts.json"),
                                  encoding: .utf8)
        let once = try XCTUnwrap(DraftKeeper.keepingAnnotations([annotation()], document: "Service manual", in: existing))
        let twice = try XCTUnwrap(DraftKeeper.keepingAnnotations(
            [annotation("low  090XV60C WITH kit", conditions: "high fire"), annotation("High", models: nil, conditions: "high fire")],
            document: "Service manual", in: once.text))
        let read = try VaultFactWords.decode(Data(twice.text.utf8)).get()
        XCTAssertEqual(read.quantities, try ManualFactSupport.lennoxWords().quantities)
        XCTAssertEqual(read.annotations.map(\.row), ["low  090XV60C WITH kit", "High"])
        XCTAssertEqual(read.annotations.first?.conditions, "high fire")

        // A file this build can't read is never written into.
        XCTAssertNil(DraftKeeper.keepingAnnotations([annotation()], document: nil, in: #"{"schema_version": "2.0"}"#))
        XCTAssertNil(DraftKeeper.keepingAnnotations([annotation()], document: nil, in: "not json"))
        XCTAssertEqual(DraftKeeper.annotationsVersion("1.4"), "1.4")
        XCTAssertEqual(DraftKeeper.annotationsVersion("1.0"), "1.1")
    }

    func testThePublishingCheckSaysAValueIsThere() {
        let file = Data(#"{"schema_version": "1.1", "annotations": [{"table": "Table 7", "row": "Low", "min": "0.3"}]}"#.utf8)
        XCTAssertEqual(PublishingCheck.warnings(files: [:], record: nil, privateExport: false, factWords: file),
                       [.annotationsWithValues(1)])
        XCTAssertEqual(PublishingCheck.warnings(files: [:], record: nil, privateExport: true, factWords: file), [])
    }

    // MARK: - The vault check

    func testAValueQuestionIsRightOnlyForOneValueFromThatPage() throws {
        let book = try ManualFactSupport.lennoxBook()
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        let outcome = book.facts.resolver.resolve(.init(turn: "manifold pressure on high fire, natural gas", equipment: unit))
        let answer = VaultFactCheck.answer(outcome, keyForDocument: { _ in "service-manual" })
        guard case .value(_, let place) = answer else { return XCTFail("one value: \(answer)") }
        XCTAssertNil(place, "the vault's own notes have no manual page")

        let page = VaultCheck.PageRef(key: "service-manual", page: 71)
        let questions = [VaultFactCheck.Question(text: "a", model: nil, expected: page),
                         VaultFactCheck.Question(text: "b", model: nil, expected: page),
                         VaultFactCheck.Question(text: "c", model: nil, expected: nil)]
        let score = VaultFactCheck.score(questions, answers: [.value(display: "x", place: page), .disputed(places: 2),
                                                              .value(display: "y", place: page)])
        XCTAssertEqual(score.asked, 2)
        XCTAssertEqual(score.right, 1)
    }

    func testAnOldAuthoringRecordStillReads() throws {
        let old = Data(#"{"template": "hvac_r", "threshold": 0.8, "starterAnswers": {}, "questions": [], "copiedLines": []}"#.utf8)
        let record = try JSONDecoder().decode(VaultAuthoringRecord.self, from: old)
        XCTAssertNil(record.factQuestions)
    }
}
