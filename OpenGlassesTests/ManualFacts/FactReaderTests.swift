import XCTest
@testable import OpenGlasses

/// Plan MV P0: a table's cells as facts, on the Lennox example vault and on small invented tables,
/// and the words each is said in.
final class FactReaderTests: XCTestCase {

    private var lennox: ManualFactSet!

    override func setUpWithError() throws {
        try super.setUpWithError()
        lennox = try ManualFactSupport.lennox()
    }

    override func tearDown() {
        lennox = nil
        super.tearDown()
    }

    private func values(_ quantity: String) -> [ManualFact] {
        lennox.facts.filter { $0.kind == .value && $0.quantity == quantity }
    }

    private func spoken(_ fact: ManualFact, _ set: ManualFactSet? = nil) -> String? {
        FactAnswer(fact, vocabulary: (set ?? lennox).vocabulary)?.spoken
    }

    // MARK: - Every value, code and part

    /// Counted from the markdown here, without the reader: a cell past a row's first that holds a
    /// digit. The manifold table's and the combustion table's three dashes hold none.
    func testEveryNumericCellOfTheServiceValuesIsAFact() throws {
        let file = try XCTUnwrap(try ManualFactSupport.lennoxFiles().first { $0.filename == "service_values.md" })
        var printed: [String] = []
        var isBody = false
        for line in file.contents.components(separatedBy: "\n") {
            guard line.hasPrefix("|") else { isBody = false; continue }
            if line.hasPrefix("|---") { isBody = true; continue }
            guard isBody else { continue }
            let cells = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            printed += cells.dropFirst(2).filter { $0.contains(where: \.isNumber) }
        }
        XCTAssertEqual(printed.count, 41)
        let facts = lennox.facts.filter { $0.table.document == ManualFactSet.documentID(file: "service_values.md") }
        XCTAssertEqual(facts.map(\.printed), printed)
        XCTAssertTrue(facts.allSatisfy { $0.kind == .value && $0.value != .unclear })
        XCTAssertTrue(facts.allSatisfy { $0.unit != nil }, "each is printed with a unit, or the vault says it")
        XCTAssertTrue(facts.allSatisfy { !$0.printed.contains("\u{2014}") })
    }

    func testEveryCodeAndPartIsAFact() throws {
        let files = Dictionary(uniqueKeysWithValues: try ManualFactSupport.lennoxFiles().map { ($0.filename, $0.contents) })
        let markdown = try XCTUnwrap(files["error_codes.md"])
        let written = markdown.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.hasPrefix("| E") else { return nil }
            return line.components(separatedBy: "|")[1].trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(written.count, 62)
        let codes = lennox.facts.filter { $0.kind == .code }
        XCTAssertEqual(codes.compactMap(\.key).filter(written.contains), written)
        XCTAssertEqual(codes.count, 72, "and the ten status characters")

        let parts = VaultPartsIndex(files: try ManualFactSupport.lennoxFiles()).parts
        XCTAssertEqual(parts.count, 37)
        XCTAssertEqual(lennox.facts.filter { $0.kind == .part }.compactMap(\.key), parts.map(\.number))
        XCTAssertEqual(lennox.facts.count, 41 + 72 + 37 + 6, "and the six size codes")
    }

    func testACodeIsSaidAsWritten() throws {
        let code = try XCTUnwrap(lennox.facts.first { $0.key == "E228" })
        XCTAssertEqual(spoken(code), "E228: Unable to complete pressure switch calibration. "
            + "Action: Retry after 300 s; check vent system and pressure switch wiring. "
            + "Error codes, Ignition, pressure switches, flame and limit (E207\u{2013}E252).")
    }

    func testAPartsFitsIsItsScope() throws {
        func part(_ number: String) throws -> ManualFact { try XCTUnwrap(lennox.facts.first { $0.key == number }) }
        XCTAssertEqual(try part("65W77").scope.summary, "only 070, 110, 135")
        XCTAssertEqual(try part("20A87").scope.summary, "only 090XV60C")
        XCTAssertEqual(try part("10L34").scope.summary, "all")
        // "B width" isn't something the model list says, so the fits is said and limits nothing.
        XCTAssertEqual(try part("50W98").scope.summary, "unread")
        XCTAssertTrue(try XCTUnwrap(spoken(try part("50W98"))).contains("Fits: 070 (B width)."))
    }

    // MARK: - The manifold table

    func testTheFourManifoldRows() throws {
        let found = values("manifold pressure").map { fact in
            [fact.conditionText, fact.scope.summary, fact.printed, fact.unit ?? ""]
        }
        XCTAssertEqual(found, [
            ["firing rate=low fire fuel=natural gas", "all except 090XV60C", "0.40 \u{2013} 0.95", "in. w.c."],
            ["firing rate=low fire fuel=LP", "all except 090XV60C", "1.2 \u{2013} 2.8", "in. w.c."],
            ["firing rate=low fire fuel=natural gas", "only 090XV60C", "0.30 \u{2013} 0.85", "in. w.c."],
            ["firing rate=low fire fuel=LP", "only 090XV60C", "1.2 \u{2013} 2.8", "in. w.c."],
            ["firing rate=high fire fuel=natural gas", "all", "3.0 \u{2013} 3.8", "in. w.c."],
            ["firing rate=high fire fuel=LP", "all", "9.1 \u{2013} 10.5", "in. w.c."],
        ])
        XCTAssertTrue(values("manifold pressure").allSatisfy(\.isRead))
        XCTAssertEqual(values("manifold pressure").map(\.value)[2], .range(low: "0.30", high: "0.85"))
        XCTAssertTrue(values("manifold pressure").allSatisfy { $0.citation.display == "Table 39, SM p.67; Table 35, II p.64" })
    }

    func testTheManifoldRowsAreSaidAsPrinted() throws {
        let facts = values("manifold pressure")
        XCTAssertEqual(spoken(facts[2]), "Low fire, natural gas, on the 090XV60C: manifold pressure 0.30 to 0.85 inches "
            + "of water column. Table 39, service manual page 67.")
        XCTAssertEqual(spoken(facts[0]), "Low fire, natural gas, all models except the 090XV60C: manifold pressure 0.40 "
            + "to 0.95 inches of water column. Table 39, service manual page 67.")
        XCTAssertEqual(spoken(facts[4]), "High fire, natural gas, all models: manifold pressure 3.0 to 3.8 inches of "
            + "water column. Table 39, service manual page 67.")
        let answer = try XCTUnwrap(FactAnswer(facts[3], vocabulary: lennox.vocabulary))
        XCTAssertEqual(answer.display, "Low fire \u{00B7} LP \u{00B7} 090XV60C: manifold pressure 1.2 \u{2013} 2.8 in. w.c.")
        XCTAssertEqual(answer.citation, "Table 39, SM p.67; Table 35, II p.64")
    }

    /// The nameplate's 3.5 is prose under the table, so it's on a card and never a value here.
    func testTheNameplateLineIsNotAFact() {
        XCTAssertFalse(lennox.facts.contains { $0.kind == .value && $0.printed.contains("3.5") })
    }

    /// Without the vault's word for it, the table prints no unit and none is made up.
    func testAUnitNobodyPrintsIsNotMadeUp() throws {
        let plain = try lennoxWithoutItsWords()
        let facts = plain.facts.filter { $0.quantity == "manifold pressure" && $0.quantityBasis == .known }
        XCTAssertEqual(facts.count, 6)
        XCTAssertTrue(facts.allSatisfy { $0.unit == nil })
        XCTAssertEqual(spoken(facts[4], plain), "High fire, natural gas, all models: manifold pressure 3.0 to 3.8. "
            + "Table 39, service manual page 67.")
    }

    /// The trade has no word for Delta P, and the table's title names manifold pressure. The Delta P
    /// column could be a kind of it, so its values are kept, and are never said to be it or given
    /// as it.
    func testAColumnTheTradeHasNoWordForIsNotSaidToBeTheTitlesQuantity() throws {
        let plain = try lennoxWithoutItsWords()
        let column = "Operating pressure signal (Delta P)"
        let signal = plain.facts.filter { $0.column == [column] }
        XCTAssertEqual(signal.count, 4)
        for fact in signal {
            XCTAssertEqual(fact.quantityBasis, .partly, fact.printed)
            XCTAssertNil(fact.unit, fact.printed)
            let said = try XCTUnwrap(spoken(fact, plain))
            XCTAssertTrue(said.contains("column \"\(column)\""), said)
            XCTAssertFalse(said.lowercased().contains("manifold"), said)
        }
        for rate in ["", " on low fire", " on high fire"] {
            for fuel in ["", ", natural gas", ", propane"] {
                for model in [nil, "090XV60C", "070XV36B"] {
                    let turn = "What's the manifold pressure\(rate)\(fuel)?"
                    let unit = try model.map(ManualFactSupport.lennoxUnit)
                    if case .fact(let fact, _) = plain.resolver.resolve(.init(turn: turn, equipment: unit)) {
                        XCTAssertEqual(fact.quantityBasis, .known, turn)
                        XCTAssertNotEqual(fact.column, [column], turn)
                    }
                }
            }
        }
    }

    private func lennoxWithoutItsWords() throws -> ManualFactSet {
        ManualFactSet(vaultName: "Lennox", files: try ManualFactSupport.lennoxFiles(), template: .hvacR)
    }

    // MARK: - The other tables

    func testScopesOfTheUnitTables() {
        let clocking = values("meter clocking time")
        XCTAssertEqual(clocking.count, 16)
        XCTAssertEqual(clocking.map(\.scope.summary), ["070", "090", "110", "135"].flatMap {
            Array(repeating: "only \($0)", count: 4)
        })
        XCTAssertEqual(clocking[5].conditionText, "fuel=natural gas meter dial=2 cubic foot dial")
        XCTAssertEqual(spoken(clocking[5]), "Natural gas, 2 cubic foot dial, on the 090: meter clocking time 82 seconds. "
            + "Table 35, service manual page 65.")

        let combustion = values("carbon dioxide")
        XCTAssertEqual(combustion.count, 7, "the 090XV60C's low fire LP cell is a dash")
        XCTAssertEqual(combustion[0].scope.summary, "only 070, 090XV36C, 090XV48C, 110, 135")
        XCTAssertEqual(combustion[4].scope.summary, "only 090XV60C")
        XCTAssertFalse(combustion.contains { $0.scope.summary == "only 090XV60C" && $0.conditionText.contains("low fire fuel=LP") })
    }

    func testARowNobodyCanReadIsSaidAsPrinted() throws {
        let facts = lennox.facts.filter { $0.quantity == "Maximum VAC" }
        XCTAssertEqual(facts.map(\.printed), ["2", "5", "10"])
        XCTAssertTrue(facts.allSatisfy { $0.scope.isUnread && $0.conditions.isEmpty && $0.quantityBasis == .printed })
        XCTAssertEqual(spoken(facts[0]), "Row \"Power on, idle\", column \"Maximum VAC\": 2 volts AC. "
            + "Table 40, service manual page 68.")
        let under = try XCTUnwrap(lennox.facts.first { $0.printed == "under 2" })
        XCTAssertTrue(try XCTUnwrap(spoken(under)).contains(": under 2 volts AC."))
    }

    func testSizeCodes() throws {
        let facts = values("unit size code")
        XCTAssertEqual(facts.map(\.printed), ["A", "b", "C", "d", "E", "F"])
        XCTAssertEqual(facts[3].scope.summary, "only SLP99UHXV-090-60C")
        XCTAssertEqual(spoken(facts[3]), "On the SLP99UHXV-090-60C: unit size code d. Installation instructions page 70.")
    }

    // MARK: - On the job's unit

    func testNoExcludedFactSurvivesA090XV60CJobAndNoUnreadOneIsDropped() throws {
        let is60C: (FactModelList.Model) -> Bool = { $0.name == "SLP99UH090XV60CK" }
        for stated in ["090XV60C", "-090-060C", "SLP99UH090XV60CK", "SLP99UHXV-090-60C", "SLP99UH090V60CK", "slp99uh090xv60c"] {
            let unit = try ManualFactSupport.lennoxUnit(stated)
            let kept = lennox.facts.filter { $0.scope.applies(to: unit) != .excluded }
            for fact in kept {
                XCTAssertFalse(fact.scope.parts.contains { $0.excluded.contains(where: is60C) }, stated)
            }
            XCTAssertEqual(kept.filter(\.scope.isUnread), lennox.facts.filter(\.scope.isUnread), stated)
            XCTAssertFalse(kept.contains { $0.scope.summary == "all except 090XV60C" }, stated)
            XCTAssertEqual(kept.filter { $0.quantity == "manifold pressure" }.map(\.printed),
                           ["0.30 \u{2013} 0.85", "1.2 \u{2013} 2.8", "3.0 \u{2013} 3.8", "9.1 \u{2013} 10.5"], stated)
        }
        let other = try ManualFactSupport.lennoxUnit("090XV48C")
        XCTAssertFalse(lennox.facts.contains { $0.scope.applies(to: other) != .excluded && $0.scope.summary == "only 090XV60C" })
    }

    // MARK: - Values

    func testCellsAreReadAsPrinted() {
        let expected: [(String, FactValue, String?)] = [
            ("3.50", .number("3.50"), nil),
            ("55 s", .number("55"), "s"),
            ("60\u{00B0}F", .number("60"), "\u{00B0}F"),
            ("-5", .number("-5"), nil),
            ("1,365", .number("1,365"), nil),
            ("0.30 \u{2013} 0.85", .range(low: "0.30", high: "0.85"), nil),
            ("0.30-0.85", .range(low: "0.30", high: "0.85"), nil),
            ("0.30 to 0.85 psi", .range(low: "0.30", high: "0.85"), "psi"),
            ("60 - 90 \u{00B0}F", .range(low: "60", high: "90"), "\u{00B0}F"),
            ("0\u{2013}7,500 ft", .range(low: "0", high: "7,500"), "ft"),
            // Not a range: a screw size, the wrong way round, and more than two numbers.
            ("10-32", .words("10-32"), nil),
            ("0.85 \u{2013} 0.30", .words("0.85 \u{2013} 0.30"), nil),
            ("1 \u{2013} 2 \u{2013} 3", .words("1 \u{2013} 2 \u{2013} 3"), nil),
            ("3.5 (8.7 mbar)", .words("3.5 (8.7 mbar)"), nil),
            ("14T65", .words("14T65"), nil),
            ("1-1/2", .words("1-1/2"), nil),
            ("manual reset", .words("manual reset"), nil),
        ]
        let vocabulary = lennox.vocabulary
        for (cell, value, unit) in expected {
            let read = FactValue.read(cell, vocabulary: vocabulary)
            XCTAssertEqual(read.value, value, cell)
            XCTAssertEqual(read.unit, unit, cell)
        }
        for text in ["under 2", "1-1/2", "1/2", "\u{2264} 0.5", "up to 3"] {
            XCTAssertTrue(FactValue.words(text).takesColumnUnit, text)
        }
        for text in ["see note 3", "10-32", "3.5 (8.7 mbar)", "manual reset"] {
            XCTAssertFalse(FactValue.words(text).takesColumnUnit, text)
        }
        XCTAssertEqual(FactValue.number("-1").spoken(unit: "psi", vocabulary: vocabulary), "minus 1 psi")
        XCTAssertEqual(FactValue.number("1").spoken(unit: "in. w.c.", vocabulary: vocabulary), "1 inch of water column")
        XCTAssertEqual(FactValue.number("3").spoken(unit: "furlongs", vocabulary: vocabulary), "3 furlongs")
        XCTAssertNil(FactValue.unclear.spoken(unit: "psi", vocabulary: vocabulary))
    }

    // MARK: - Units

    /// The vault says manifold pressure is in inches of water. A table that prints its own unit
    /// keeps it, wherever it prints it, and one that prints two gets neither.
    func testAPrintedUnitAlwaysWins() throws {
        let words = #"{"schema_version": 1, "quantities": [{"name": "manifold pressure", "unit": "in. w.c."}]}"#
        func unit(_ header: String, title: String = "Pressures", cell: String = "8.7") throws -> String? {
            let markdown = "## \(title)\n| Firing rate | \(header) |\n|---|---|\n| High | \(cell) |\n"
            let facts = try ManualFactSupport.invented(markdown, words: words).facts
            XCTAssertEqual(facts.map(\.printed), [cell], header)
            return facts.first?.unit
        }
        XCTAssertEqual(try unit("Manifold"), "in. w.c.")
        XCTAssertEqual(try unit("Manifold, mbar"), "mbar")
        XCTAssertEqual(try unit("Manifold (kPa)"), "kPa")
        XCTAssertEqual(try unit("Manifold", cell: "8.7 mbar"), "mbar")
        XCTAssertNil(try unit("Manifold, mbar (kPa)"))
        XCTAssertNil(try unit("Manifold", title: "Manifold pressure, mbar"), "the title's unit isn't the vault's")
        XCTAssertNil(try unit("Manifold, high altitude"), "it may not be the same quantity")
        XCTAssertNil(try unit("Manifold", cell: "see note 3"))
    }

    func testAColumnOfUnitsIsAUnitAndNotAModel() throws {
        let markdown = """
        ## Values
        | Reading | Value | Unit |
        |---|---|---|
        | Manifold pressure | 3.5 | psi |
        | Superheat | 12 | °F |
        """
        let facts = try ManualFactSupport.invented(markdown).facts
        XCTAssertEqual(facts.map(\.quantity), ["manifold pressure", "superheat"])
        XCTAssertEqual(facts.map(\.unit), ["psi", "\u{00B0}F"])
        XCTAssertTrue(facts.allSatisfy(\.isRead))
    }

    // MARK: - Cells that say which row it is

    func testAModelsOrAConditionColumnLimitsItsRow() throws {
        let markdown = """
        ## Values
        | Firing rate | Manifold pressure, psi | Fuel | Models |
        |---|---|---|---|
        | High | 0.1 | Natural | QX4100A |
        | High | 0.2 | LP | All models except QX4100A |
        | High | 0.3 | | QX4100A or so |
        """
        let facts = try ManualFactSupport.invented(markdown).facts
        XCTAssertEqual(facts.map(\.printed), ["0.1", "0.2", "0.3"], "no facts from the cells that say which row it is")
        XCTAssertEqual(facts.map(\.conditionText), ["firing rate=high fire fuel=natural gas",
                                                    "firing rate=high fire fuel=LP", ""])
        XCTAssertEqual(facts.map(\.scope.summary), ["only QX4100A", "all except QX4100A", "unread"])
    }

    /// Nothing printed in a row's name may mean "as above".
    func testABlankRowNameIsUnread() throws {
        let markdown = """
        ## Values
        | Firing rate | Fuel | Manifold pressure, psi |
        |---|---|---|
        | High | Natural | 0.1 |
        | | LP | 0.2 |
        | \u{2014} | LP | 0.3 |
        """
        let facts = try ManualFactSupport.invented(markdown).facts
        XCTAssertEqual(facts.map(\.conditionText), ["firing rate=high fire fuel=natural gas", "", ""])
        XCTAssertEqual(facts.map(\.unreadRow), [false, true, true])
    }

    func testARowAndAColumnThatDisagreeSayNeither() throws {
        let markdown = "## Values\n| Fuel | Manifold pressure, LP |\n|---|---|\n| Natural | 0.1 |\n"
        let fact = try XCTUnwrap(try ManualFactSupport.invented(markdown).facts.first)
        XCTAssertEqual(fact.conditions, [])
        XCTAssertTrue(fact.unreadRow && fact.unreadColumn && fact.scope.isUnread)
    }

    func testATitleLimitsItsTableOrIsSaid() throws {
        func fact(_ title: String) throws -> ManualFact {
            let markdown = "## \(title)\n| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | 0.1 |\n"
            return try XCTUnwrap(try ManualFactSupport.invented(markdown).facts.first)
        }
        XCTAssertEqual(try fact("Pressures, QX4100A only").scope.summary, "only QX4100A")
        XCTAssertEqual(try fact("Pressures, LP").conditionText, "firing rate=high fire fuel=LP")
        let unread = try fact("Converting to LP")
        XCTAssertEqual(unread.conditionText, "firing rate=high fire", "the title's fuel isn't taken for the table's")
        XCTAssertTrue(unread.scope.isUnread)
        XCTAssertTrue(try XCTUnwrap(FactAnswer(unread, vocabulary: lennox.vocabulary)).spoken
            .hasPrefix("High fire, under \"Converting to LP\": manifold pressure 0.1 psi."))
        // A model's own section, and a file that is all one model's.
        XCTAssertEqual(try fact("Notes\n# QX4100A pressures").scope.summary, "unread")
    }

    /// A title names a table's quantity only for rows and columns that can be read.
    func testATitlesQuantityIsNotGivenToARowThatCannotBeRead() throws {
        let markdown = """
        ## Manifold pressure
        | Item | Value |
        |---|---|
        | Low fire | 0.1 |
        | Test port size | 1/8 |
        """
        let facts = try ManualFactSupport.invented(markdown).facts
        XCTAssertEqual(facts.map(\.quantityBasis), [.known, .partly])
        XCTAssertEqual(spoken(facts[1]), "Row \"Test port size\": 1/8. Values, Manifold pressure.")
    }

    // MARK: - Read from a picture, and what can't be read

    private func table(_ change: (inout ManualTable) -> Void = { _ in }) -> TableLookup.Source {
        var table = ManualTable(
            label: "Table Q7", title: "Manifold pressure", page: .init(physical: 12, printed: "10"),
            rowHeaders: ["Firing rate"], columns: [.init(path: ["Natural gas"]), .init(path: ["LP"])],
            rows: [.init(path: ["Low"], cells: [.init(text: "0.1"), .init(text: "0.2")], page: .init(physical: 12, printed: "10")),
                   .init(path: ["High"], cells: [.init(text: "0.3"), .init(text: "0.4")], page: .init(physical: 13))])
        change(&table)
        return TableLookup.Source(documentId: "doc", documentName: "Invented Book", table: table)
    }

    private func facts(_ sources: [TableLookup.Source]) -> [ManualFact] {
        FactReader(vocabulary: lennox.vocabulary, models: lennox.models).facts(in: sources)
    }

    func testAnExtractedTableReadsByTheSameRules() throws {
        let found = facts([table()])
        XCTAssertEqual(found.map(\.conditionText), ["firing rate=low fire fuel=natural gas", "firing rate=low fire fuel=LP",
                                                    "firing rate=high fire fuel=natural gas", "firing rate=high fire fuel=LP"])
        XCTAssertEqual(spoken(found[0]), "Low fire, natural gas: manifold pressure 0.1 inches of water column. "
            + "Table Q7, Invented Book page 10.")
        XCTAssertEqual(found[2].citation.display, "Table Q7, Invented Book PDF p.13")
    }

    func testAnUncertainCellIsNeverAValue() {
        let found = facts([table { $0.rows[0].cells[1].uncertain = true }])
        XCTAssertEqual(found.map { $0.value == .unclear }, [false, true, false, false])
        XCTAssertEqual(found[1].printed, "", "its text isn't kept")
        XCTAssertNil(FactAnswer(found[1], vocabulary: lennox.vocabulary))
        // A cell read as empty may have held a value.
        let blank = facts([table { $0.rows[0].cells[1] = .init(text: "", uncertain: true) }])
        XCTAssertEqual(blank.count, 4)
        XCTAssertEqual(blank[1].value, .unclear)
    }

    func testAnUncertainHeadingMakesTheWholeTableUnclear() {
        let changes: [(inout ManualTable) -> Void] = [
            { $0.rows[1].keyUncertain = true },
            { $0.columns[0].uncertain = true },
            { $0.continues = true },
        ]
        for change in changes {
            let found = facts([table(change)])
            XCTAssertEqual(found.count, 4)
            XCTAssertTrue(found.allSatisfy { $0.value == .unclear && $0.hasUnclearHeadings && $0.printed.isEmpty })
            XCTAssertTrue(found.allSatisfy { $0.conditions.isEmpty && $0.scope.isUnread })
            XCTAssertTrue(found.allSatisfy { FactAnswer($0, vocabulary: lennox.vocabulary) == nil })
        }
        // A page of the same table that couldn't be read may hold the row that was asked for.
        let missing = TableLookup.Source(
            documentId: "doc", documentName: "Invented Book",
            table: .unextracted(.init(label: "Table Q7", title: "", continues: true), page: .init(physical: 14),
                                failure: .mergedCells))
        XCTAssertTrue(facts([table(), missing]).allSatisfy { $0.value == .unclear })
    }

    /// A misread cell in a "Models" column would put its row's value on another model.
    func testAnUncertainModelsCellMakesTheWholeTableUnclear() {
        let found = facts([table {
            $0.columns.append(.init(path: ["Models"]))
            $0.rows[0].cells.append(.init(text: "090XV60C", uncertain: true))
            $0.rows[1].cells.append(.init(text: "All models"))
        }])
        XCTAssertEqual(found.count, 4)
        XCTAssertTrue(found.allSatisfy { $0.value == .unclear && $0.hasUnclearHeadings })
    }

    func testATableWaitingForItsCheckGivesNothing() {
        XCTAssertEqual(facts([table { $0.uncheckedWithheld = true }]), [])
        XCTAssertEqual(facts([table { $0.failure = .mergedCells }]), [])
    }

    func testAValueReadFromAPictureSaysSo() throws {
        let found = facts([table { $0.source = .recognised(reader: .documentGrid, meanConfidence: 0.9) }])
        XCTAssertEqual(spoken(found[0]), "Low fire, natural gas: manifold pressure 0.1 inches of water column. "
            + "It was read from a picture of the table on page 10 of Invented Book. Any note printed with it wasn't read. "
            + "Table Q7, Invented Book page 10.")
    }

    func testNotesAreSaidAndAMissingOneIsSaidToBeMissing() throws {
        let noted = facts([table {
            $0.rows[0].cells[0] = .init(text: "0.1*", markers: ["*"])
            $0.notes = [.init(marker: "*", text: "At sea level"), .init(marker: "1", text: "Another row's")]
        }])
        XCTAssertEqual(noted[0].value, .number("0.1"))
        XCTAssertEqual(noted[0].notes, ["At sea level"])
        XCTAssertFalse(noted[0].hasMissingNote)
        XCTAssertTrue(try XCTUnwrap(spoken(noted[0])).contains("Note: At sea level."))
        XCTAssertEqual(noted[1].notes, [])

        let missing = facts([table { $0.rows[0].cells[0] = .init(text: "0.1*", markers: ["*"]) }])
        XCTAssertTrue(missing[0].hasMissingNote)
        XCTAssertTrue(try XCTUnwrap(spoken(missing[0])).contains("It is marked with a note that isn't with the table."))
        // A marker on a heading: its note may limit the row, so the heading isn't read.
        let marked = facts([table { $0.rows[0].path = ["Low*"] }])
        XCTAssertTrue(marked[0].unreadRow && marked[0].hasMissingNote)
        XCTAssertEqual(marked[0].conditionText, "fuel=natural gas")
    }

    /// The words of an answer come from the fact and these templates. None of them judges a
    /// reading or says to change anything.
    func testNoAnswerAdvises() throws {
        let advice = ["adjust", "set it", "turn it", "you should", "too high", "too low", "is ok", "in range", "normal"]
        for fact in lennox.facts where fact.kind == .value {
            let said = try XCTUnwrap(spoken(fact)).lowercased()
            for word in advice { XCTAssertFalse(said.contains(word), said) }
            // Every digit said is printed in the value, its headings or its citation.
            let printed = ([fact.printed, fact.citation.display] + fact.row + fact.column).joined(separator: " ")
            for number in ManualReadingCheck.numbers(in: said) {
                XCTAssertTrue(ManualReadingCheck.numbers(in: printed).contains(number)
                              || printed.contains("\(number)"), said)
            }
        }
    }
}
