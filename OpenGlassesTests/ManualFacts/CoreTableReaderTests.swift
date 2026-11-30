import XCTest
@testable import OpenGlasses

/// Plan MV P0: the pipe tables in a vault's core files as `ManualTable`s, and the places their
/// headings cite.
final class CoreTableReaderTests: XCTestCase {

    // MARK: - The example vault

    func testEveryTableOfTheExampleVaultIsRead() throws {
        let tables = CoreTableReader.tables(in: try ManualFactSupport.lennoxFiles())
        var byFile: [String: Int] = [:]
        for table in tables {
            guard case .vaultCore(let file, _) = table.source else { return XCTFail("\(table.label) has another source") }
            byFile[file, default: 0] += 1
        }
        XCTAssertEqual(byFile, ["error_codes.md": 8, "models.md": 1, "service_values.md": 5, "parts.md": 6])
        XCTAssertTrue(tables.allSatisfy { $0.rowHeaders.count == 1 }, "each names its rows by its first column")
        XCTAssertTrue(tables.allSatisfy { table in table.rows.allSatisfy { !$0.keyUncertain } })
        XCTAssertTrue(tables.allSatisfy { table in table.rows.allSatisfy { $0.cells.count == table.columns.count } })
        XCTAssertTrue(tables.allSatisfy { $0.page == .unpaged })
    }

    func testTheManifoldTableIsReadAsPrinted() throws {
        let tables = CoreTableReader.tables(in: try ManualFactSupport.lennoxFiles())
        let table = try XCTUnwrap(tables.first { $0.label == "Table 39" })
        XCTAssertEqual(table.title, "Manifold pressure and operating pressure signal (Delta P)")
        XCTAssertEqual(table.rowHeaders, ["Firing rate"])
        XCTAssertEqual(table.columns.map(\.path), [["Manifold, natural gas"], ["Manifold, LP/propane"],
                                                   ["Operating pressure signal (Delta P)"]])
        XCTAssertEqual(table.rows.map(\.path), [["Low, all models except 090XV60C"], ["Low, 090XV60C natural gas"],
                                                ["Low, 090XV60C LP"], ["High, all models"]])
        XCTAssertEqual(table.rows[1].cells.map(\.text), ["0.30 \u{2013} 0.85", "\u{2014}", "0.15 \u{2013} 0.35"])
    }

    // MARK: - Reading a table

    func testATableIsNeverStored() throws {
        let table = try XCTUnwrap(CoreTableReader.tables(in: "## A\n| Row | Value |\n|---|---|\n| x | 1 |", file: "a.md").first)
        XCTAssertThrowsError(try JSONEncoder().encode(table))
        var extracted = table
        extracted.source = .textLayer
        XCTAssertNoThrow(try JSONEncoder().encode(extracted))
    }

    func testARowThatDoesNotLineUpWithItsHeaderIsUncertain() throws {
        let markdown = """
        ## Values
        | Firing rate | Natural | LP |
        |---|---|---|
        | Low | 0.5 | 1.5 |
        | High | 3.5 |
        | Medium | 1 | 2 | 3 |
        """
        let table = try XCTUnwrap(CoreTableReader.tables(in: markdown, file: "a.md").first)
        XCTAssertEqual(table.rows.map(\.keyUncertain), [false, true, true])
        XCTAssertEqual(table.rows.map { $0.cells.count }, [2, 2, 2])
        XCTAssertTrue(table.rows[1].cells.allSatisfy(\.uncertain))
        XCTAssertTrue(table.rows[2].cells.allSatisfy(\.uncertain))
        XCTAssertFalse(table.rows[0].cells.contains(where: \.uncertain))
    }

    func testWhatIsAndIsNotATable() {
        // A fence, a delimiter with the wrong number of cells, and no delimiter: all prose.
        let fenced = "## A\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n```"
        let mismatched = "## A\n| a | b |\n|---|\n| 1 | 2 |"
        let bare = "## A\n| a | b |\n| 1 | 2 |"
        for markdown in [fenced, mismatched, bare] {
            XCTAssertEqual(CoreTableReader.tables(in: markdown, file: "a.md"), [])
            let prose = CoreMarkdown.sections(in: markdown).flatMap(\.prose)
            XCTAssertTrue(prose.contains("| 1 | 2 |"), "a table that can't be read is still there to read")
        }
        let windows = "## A\r\n| a | b |\r\n|---|---|\r\n| x | 2 |\r\n"
        XCTAssertEqual(CoreTableReader.tables(in: windows, file: "a.md").first?.rows.count, 1)
    }

    func testCellMarksAndEscapedBars() {
        XCTAssertEqual(CoreMarkdown.cells(#"| `A` then 1 | **3.5** | a \| b | 0.5* |"#),
                       ["A then 1", "3.5", "a | b", "0.5*"])
        XCTAssertEqual(CoreMarkdown.cells("| x | |"), ["x", ""])
    }

    func testWordColumnsBeforeTheNumbersNameTheRows() throws {
        let markdown = """
        ## Values
        | Fuel | Firing rate | Manifold pressure, psi |
        |---|---|---|
        | Natural | Low | 0.1 - 0.2 |
        | Natural | High | 0.3 - 0.4 |
        """
        let table = try XCTUnwrap(CoreTableReader.tables(in: markdown, file: "a.md").first)
        XCTAssertEqual(table.rowHeaders, ["Fuel", "Firing rate"])
        XCTAssertEqual(table.rows.map(\.path), [["Natural", "Low"], ["Natural", "High"]])
    }

    func testANameAloneIsSaidOverTheRowsUnderItAndNotRead() throws {
        let markdown = """
        ## Values
        | Firing rate | Manifold pressure, psi |
        |---|---|
        | High | 0.1 |
        | **LP** | |
        | High | 0.2 |
        | With the kit | |
        | High | 0.3 |
        """
        let table = try XCTUnwrap(CoreTableReader.tables(in: markdown, file: "a.md").first)
        XCTAssertEqual(table.rows.map(\.path), [["High"], ["LP"], ["LP", "High"], ["With the kit"], ["With the kit", "High"]])
        let facts = try ManualFactSupport.invented(markdown).facts
        XCTAssertEqual(facts.map(\.printed), ["0.1", "0.2", "0.3"])
        XCTAssertEqual(facts.map(\.conditionText), ["firing rate=high fire", "", ""])
        XCTAssertEqual(facts.map(\.unreadRow), [false, true, true])
        XCTAssertEqual(facts.map(\.row), [["High"], ["LP", "High"], ["With the kit", "High"]])
    }

    func testSeveralTablesInASectionHaveTheirOwnLabels() {
        let one = "| a | b |\n|---|---|\n| x | 1 |\n"
        let tables = CoreTableReader.tables(in: "## Values \u{2014} TABLE 9 SM p.3\n" + one + "\n" + one, file: "a.md")
        XCTAssertEqual(tables.map(\.label), ["Values, table 1", "Values, table 2"], "Table 9 could be either")
        XCTAssertEqual(CoreTableReader.tables(in: "## Values\n" + one, file: "a.md").map(\.label), ["Values"])
    }

    // MARK: - Citations

    private func display(_ heading: String) -> String {
        let read = CoreCitation.read(heading)
        return FactCitation(references: read.references, source: "file.md", heading: read.title).display
    }

    func testTheExampleVaultsCitationsReadAsWritten() {
        let expected: [(String, String)] = [
            ("Gas supply (line) pressure \u{2014} TABLE 34, SM p.64", "Table 34, SM p.64"),
            ("Manifold pressure \u{2014} TABLE 39 SM p.67, TABLE 35 II p.64", "Table 39, SM p.67; Table 35, II p.64"),
            ("Combustion \u{2014} TABLES 36\u{2013}37, SM p.67", "Tables 36\u{2013}37, SM p.67"),
            ("Voltage and ground \u{2014} SM p.68, TABLE 40", "Table 40, SM p.68"),
            ("Start-up \u{2014} II p.61, SM p.63", "II p.61; SM p.63"),
            ("Timings \u{2014} II p.65\u{2013}66, flowchart p.71\u{2013}72", "II p.65\u{2013}66"),
            ("Tubing \u{2014} FIGURE 65, II p.65", "Figure 65, II p.65"),
            ("Unit size codes (integrated control, II p.70)", "II p.70"),
            ("Filter kits", "file.md \u{00A7} Filter kits"),
            ("Before opening any panel \u{2014} electrical", "file.md \u{00A7} Before opening any panel \u{2014} electrical"),
            ("Ignition, pressure switches, flame and limit (E207\u{2013}E252)",
             "file.md \u{00A7} Ignition, pressure switches, flame and limit (E207\u{2013}E252)"),
        ]
        for (heading, shown) in expected { XCTAssertEqual(display(heading), shown, heading) }
    }

    func testATableIsNeverPutOnAnotherBooksPage() {
        // Table 35 could be on either page.
        XCTAssertEqual(display("A \u{2014} SM p.64, TABLE 35, II p.3"), "SM p.64; Table 35; II p.3")
        XCTAssertEqual(display("A \u{2014} SM p.68, TABLE 40 II p.60"), "SM p.68; Table 40, II p.60")
        XCTAssertEqual(display("A \u{2014} TABLE 5 SM p.1, II p.3"), "Table 5, SM p.1; II p.3")
        XCTAssertEqual(display("A \u{2014} TABLE 5, see the chart, SM p.1"), "Table 5; SM p.1")
    }
}
