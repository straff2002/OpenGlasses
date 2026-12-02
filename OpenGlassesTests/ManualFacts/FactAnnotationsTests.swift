import XCTest
@testable import OpenGlasses

/// Plan MV P2: `facts.json` annotations, read and used. The core is the example vault, as every fact
/// test has it; every imported table here is made up, with its values invented.
final class FactAnnotationsTests: XCTestCase {

    static let manualID = "doc-invented-annotated-manual"
    static let manualName = "Invented Service Manual"

    /// An imported manifold table: a low-fire row whose own words can't be read (it says "with kit"),
    /// and a high-fire row that reads in full.
    static func table(title: String = "Manifold pressure", low: String = "Low, 090XV60C with kit") -> TableLookup.Source {
        let page = ManualTable.Page(physical: 71, printed: "67")
        let table = ManualTable(
            label: "Table 7", title: title, page: page, rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"])],
            rows: [.init(path: [low], cells: [.init(text: "0.35\u{2013}0.85")], page: page),
                   .init(path: ["High"], cells: [.init(text: "3.00\u{2013}3.80")], page: page)])
        return TableLookup.Source(documentId: manualID, documentName: manualName, table: table)
    }

    static func note(_ row: String = "Low, 090XV60C with kit", table: String = "Table 7", models: String? = "090XV60C",
                     conditions: String? = "low fire", document: String? = nil) -> VaultFactWords.Annotation {
        VaultFactWords.Annotation(table: table, row: row, models: models, conditions: conditions, page: "67",
                                  document: document)
    }

    private func set(_ notes: [VaultFactWords.Annotation], company: [VaultFactWords.Annotation] = [],
                     table: TableLookup.Source = table()) throws -> ManualFactSet {
        var words = try ManualFactSupport.lennoxWords()
        words.annotations = notes
        var companyWords: VaultFactWords?
        if !company.isEmpty {
            companyWords = VaultFactWords()
            companyWords?.annotations = company
        }
        return ManualFactSet(vaultName: "Lennox SLP99 Furnace Service", files: try ManualFactSupport.lennoxFiles(),
                             template: .hvacR, vaultWords: words, companyWords: companyWords, manualTables: [table])
    }

    private func outcomes(_ notes: [VaultFactWords.Annotation], company: [VaultFactWords.Annotation] = [],
                          table: TableLookup.Source = table()) throws -> [FactAnnotations.Outcome] {
        let lennox = try ManualFactSupport.lennox()
        return FactReader(vocabulary: lennox.vocabulary, models: lennox.models, annotations: notes,
                          companyAnnotations: company).annotationOutcomes(in: [table])
    }

    private func manualFacts(_ set: ManualFactSet) -> [ManualFact] {
        set.facts.filter { $0.table.document == Self.manualID }
    }

    // MARK: - Used where the row can't be read

    func testAnAnnotationGivesAnUnreadRowItsModelsAndConditions() throws {
        let before = manualFacts(try set([]))
        XCTAssertTrue(before[0].unreadRow, "sanity: the row's own words can't be read")

        let facts = manualFacts(try set([Self.note()]))
        let low = try XCTUnwrap(facts.first)
        XCTAssertTrue(low.isRead)
        XCTAssertTrue(low.isAnnotated)
        XCTAssertEqual(low.conditionText, "firing rate=low fire fuel=natural gas")
        XCTAssertEqual(low.scope.summary, "only 090XV60C")
        XCTAssertEqual(low.scope.applies(to: try ManualFactSupport.lennoxUnit("090XV60C")), .applies)
        XCTAssertEqual(low.scope.applies(to: try ManualFactSupport.lennoxUnit("070XV36B")), .excluded)
        // Its value is the table's, as printed; the row is still said as printed.
        XCTAssertTrue(low.value.isSame(as: .range(low: "0.35", high: "0.85")))
        XCTAssertEqual(low.row, ["Low, 090XV60C with kit"])
        // The row that reads is as it was.
        XCTAssertEqual(facts[1], before[1])
        XCTAssertEqual(try outcomes([Self.note()]), [.used])
    }

    /// A label and a row are matched as a table check and `table_lookup` match them: case, spacing
    /// and punctuation aside.
    func testTheTableAndRowAreMatchedAsPrintedWithSpacingAndCaseAside() throws {
        XCTAssertEqual(try outcomes([Self.note("low 090XV60C with  KIT", table: "table  7")]), [.used])
        XCTAssertEqual(try outcomes([Self.note(document: "invented service manual")]), [.used])
        XCTAssertEqual(try outcomes([Self.note(document: "Another Manual")]), [.noTable])
    }

    /// The value is never given without a model, and never compared: the reading is the author's.
    func testAnAnnotatedValueIsNeverCertain() throws {
        var words = try ManualFactSupport.lennoxWords()
        words.annotations = [Self.note()]
        let annotated = ManualFactBook(vaultName: "Lennox SLP99 Furnace Service", files: try ManualFactSupport.lennoxFiles(),
                                       template: .hvacR, vaultWords: words, manuals: [Self.table()])
        let read = ManualFactBook(vaultName: "Lennox SLP99 Furnace Service", files: try ManualFactSupport.lennoxFiles(),
                                  template: .hvacR, vaultWords: try ManualFactSupport.lennoxWords(),
                                  manuals: [Self.table(low: "Low, 090XV60C")])
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        let said = "manifold pressure on low fire, natural gas"
        let byNote = try XCTUnwrap(annotated.facts.facts.first { $0.table.document == Self.manualID })
        let byRow = try XCTUnwrap(read.facts.facts.first { $0.table.document == Self.manualID })
        XCTAssertFalse(byRow.isAnnotated)
        XCTAssertTrue(read.isCertain(byRow, said: said, equipment: unit), "sanity: the same row read from its own words")
        XCTAssertFalse(annotated.isCertain(byNote, said: said, equipment: unit))
    }

    // MARK: - Never over a reading

    func testARowReadInFullKeepsItsReading() throws {
        let plain = manualFacts(try set([]))
        let other = Self.note("High", models: nil, conditions: "low fire")
        XCTAssertEqual(manualFacts(try set([other])), plain, "the row's own reading stands")
        XCTAssertEqual(try outcomes([other]), [.differs])
        XCTAssertEqual(try outcomes([Self.note("High", models: nil, conditions: "high fire")]), [.agrees])
        // A row read in full names no model: an annotation can't add one.
        XCTAssertEqual(try outcomes([Self.note("High", models: "090XV60C", conditions: nil)]), [.differs])
    }

    /// The column prints natural gas: an annotation that says propane changes nothing, and the row
    /// stays unread rather than either.
    func testAColumnThatSaysOtherwiseWins() throws {
        let note = Self.note(conditions: "low fire, propane")
        let low = try XCTUnwrap(manualFacts(try set([note])).first)
        XCTAssertTrue(low.unreadRow)
        XCTAssertFalse(low.isAnnotated)
        XCTAssertEqual(try outcomes([note]), [.differs])
    }

    /// The table's title limits it to one model: an annotation naming another can't hide its values.
    func testATitleThatLeavesTheModelOutWins() throws {
        let titled = Self.table(title: "Manifold pressure, 090XV60C only")
        XCTAssertEqual(try outcomes([Self.note(models: "070XV36B")], table: titled), [.differs])
        XCTAssertEqual(try outcomes([Self.note(models: "090XV60C")], table: titled), [.used])
    }

    // MARK: - What changes nothing

    func testWhatNamesNothingIsReportedAndChangesNothing() throws {
        let plain = manualFacts(try set([]))
        let notes = [Self.note(table: "Table 99"), Self.note("Medium"), Self.note(models: "QX9999Z"),
                     Self.note(models: nil, conditions: "3.5 in. w.c."), Self.note(models: nil, conditions: nil)]
        XCTAssertEqual(try outcomes(notes), [.noTable, .noRow, .unreadable, .unreadable, .unreadable])
        XCTAssertEqual(manualFacts(try set(notes)), plain)
    }

    func testTwoThatDisagreeGetNeitherAndACompanyNeverChangesTheVaults() throws {
        let one = Self.note(models: "090XV60C"), other = Self.note(models: "070XV36B")
        XCTAssertEqual(try outcomes([one, other]), [.contradicted, .contradicted])
        XCTAssertEqual(try outcomes([one, one]), [.used, .used])
        XCTAssertTrue(try XCTUnwrap(manualFacts(try set([one, other])).first).unreadRow)
        // The company's agrees, or is contradicted; the vault's is used either way.
        XCTAssertEqual(try outcomes([one], company: [other]), [.used, .contradicted])
        XCTAssertEqual(try outcomes([one], company: [one]), [.used, .used])
        let low = try XCTUnwrap(manualFacts(try set([one], company: [other])).first)
        XCTAssertEqual(low.scope.summary, "only 090XV60C")
        // A row only the company annotates takes its annotation.
        XCTAssertEqual(try outcomes([], company: [one]), [.used])
        // Nor does a company settle a row the vault's own disagree about.
        XCTAssertEqual(try outcomes([one, other], company: [one]), [.contradicted, .contradicted, .contradicted])
    }

    /// An annotation of a vault's own file is never used: the file is the author's to rewrite.
    func testAVaultsOwnTablesAreNeverAnnotated() throws {
        let core = TableLookup.Source(documentId: ManualFactSet.documentID(file: "values.md"), documentName: "values.md",
                                      table: ManualTable(label: "Table 7", title: "", page: .unpaged, columns: [],
                                                         rows: [], source: .vaultCore(file: "values.md", headings: ["A"])))
        XCTAssertEqual(try outcomes([Self.note()], table: core), [.noTable])
    }

    // MARK: - The file

    func testAnnotationsAreReadAndNothingElseOfAnEntry() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.1", "annotations": [
          {"table": "Table 7", "row": "Low, 090XV60C with kit", "models": ["090XV60C"], "conditions": "low fire",
           "page": 67, "future": "ignored"},
          {"table": "Table 7", "row": "High", "models": "-", "conditions": "high fire"}
        ]}
        """)
        XCTAssertEqual(words.annotations, [
            Self.note(),
            VaultFactWords.Annotation(table: "Table 7", row: "High", conditions: "high fire"),
        ])
        XCTAssertTrue(words.droppedAnnotations.isEmpty)
    }

    /// An entry with a field a value could be in is dropped whole, and counted.
    func testAnEntryWithAValueIsDroppedWhole() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.1", "quantities": [{"name": "outlet pressure"}], "annotations": [
          {"table": "Table 7", "row": "Low", "value": "0.35"},
          {"table": "Table 7", "row": "Low", "models": "090XV60C", "Range": "0.35-0.85"},
          {"table": "Table 7", "row": "Low", "cells": ["0.35"]},
          {"table": "Table 7", "models": "090XV60C"},
          "Table 7 | Low",
          {"table": "Table 7", "row": "Low", "models": 5},
          {"table": "Table 7", "row": "High", "conditions": "high fire"}
        ]}
        """)
        XCTAssertEqual(words.annotations, [VaultFactWords.Annotation(table: "Table 7", row: "High", conditions: "high fire")])
        XCTAssertEqual(words.droppedAnnotations.withValue, 3)
        XCTAssertEqual(words.droppedAnnotations.unreadable, 3)
        XCTAssertEqual(words.quantities.map(\.name), ["outlet pressure"], "the rest of the file is used")
        // An annotation has nowhere to keep a value.
        let fields = Set(Mirror(reflecting: Self.note()).children.compactMap(\.label))
        XCTAssertEqual(fields, ["table", "row", "models", "conditions", "page", "document"])
        XCTAssertTrue(fields.isDisjoint(with: VaultFactWords.valueFields))
    }

    func testAListThatIsntOneDropsOnlyTheAnnotations() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [{"name": "outlet pressure"}], "annotations": "Table 7"}
        """)
        XCTAssertTrue(words.droppedAnnotations.listUnreadable)
        XCTAssertEqual(words.annotations, [])
        XCTAssertEqual(words.quantities.count, 1)
        // A newer major version is still refused whole.
        guard case .failure(.newerVersion(2)) = VaultFactWords.decode(Data("""
        {"schema_version": "2.0", "annotations": []}
        """.utf8)) else { return XCTFail("refused") }
    }

    /// The example vault's file carries words only.
    func testTheExampleVaultsFileHasNoAnnotations() throws {
        let words = try ManualFactSupport.lennoxWords()
        XCTAssertEqual(words.annotations, [])
        XCTAssertTrue(words.droppedAnnotations.isEmpty)
    }

    // MARK: - The validator

    func testTheValidatorWarnsAndTheVaultInstalls() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FactAnnotations-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: ManualFactSupport.lennoxDirectory, to: folder)
        // The example vault's manuals aren't in the repository, so its copy lists none: the validator
        // refuses a listed manual that isn't there, which is not what this test is about.
        let manifestURL = folder.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest.removeValue(forKey: "documents")
        manifest.removeValue(forKey: "documents_dir")
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        let url = folder.appendingPathComponent(VaultFactWords.fileName)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["schema_version"] = "1.1"
        object["annotations"] = [
            ["table": "Table 7", "row": "Low, 090XV60C with kit", "models": "090XV60C", "page": "67"],
            ["table": "Table 7", "row": "Low", "value": "0.35"],
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: url)

        let result = VaultValidator.validate(directory: folder)
        XCTAssertTrue(result.isValid, "\(result.issues)")
        let warnings = result.warnings.filter { $0.hasPrefix(VaultFactWords.fileName) }
        XCTAssertEqual(warnings.count, 2, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.contains("1 annotation(s) have a field that could hold a value") })
        // The example vault holds no manuals, so the row is kept until one that prints it is loaded.
        XCTAssertTrue(warnings.contains { $0.contains("Table 7, row 'Low, 090XV60C with kit'") && $0.contains("it is kept") })
        XCTAssertFalse(warnings.joined().contains("0.35"), "a warning never says a value")
    }

    func testEveryOutcomeButAUsedOneIsSaid() {
        let note = Self.note()
        XCTAssertNil(VaultValidator.annotationWarning(note, .used, file: "facts.json"))
        XCTAssertNil(VaultValidator.annotationWarning(note, .agrees, file: "facts.json"))
        let said: [FactAnnotations.Outcome] = [.differs, .noTable, .noRow, .ambiguous, .unreadable, .notAValueRow,
                                               .tableUnclear, .contradicted]
        for outcome in said {
            let warning = VaultValidator.annotationWarning(note, outcome, file: "facts.json")
            XCTAssertEqual(warning?.hasPrefix("facts.json: the annotation of Table 7, row 'Low, 090XV60C with kit'"), true,
                           "\(outcome)")
        }
    }
}
