import XCTest
@testable import OpenGlasses

/// Plan MV P0: one fact, a question back, or nothing.
final class FactResolverTests: XCTestCase {

    private var resolver: FactResolver!

    override func setUpWithError() throws {
        try super.setUpWithError()
        resolver = try ManualFactSupport.lennox().resolver
    }

    override func tearDown() {
        resolver = nil
        super.tearDown()
    }

    private func ask(_ turn: String, on model: String? = nil) throws -> FactResolver.Outcome {
        resolver.resolve(.init(turn: turn, equipment: try model.map(ManualFactSupport.lennoxUnit)))
    }

    private func spoken(_ outcome: FactResolver.Outcome) -> String? {
        switch outcome {
        case .fact(_, let answer): return answer.spoken
        case .question(let question): return question.spoken
        case .nothing, .disputed: return nil
        }
    }

    private func printed(_ outcome: FactResolver.Outcome) -> String? {
        if case .fact(let fact, _) = outcome { return fact.printed }
        return nil
    }

    private let fuels = FactResolver.Question.Part.condition("fuel", values: ["natural gas", "LP"])
    private let rates = FactResolver.Question.Part.condition("firing rate", values: ["low fire", "high fire"])

    // MARK: - One fact

    func testTheManifoldValueIsTheUnitsOwn() throws {
        let turn = "What should the manifold be on low fire, natural gas?"
        XCTAssertEqual(spoken(try ask(turn, on: "090XV60C")), "Low fire, natural gas, on the 090XV60C: manifold pressure "
            + "0.30 to 0.85 inches of water column. Table 39, service manual page 67.")
        for model in ["-090-060C", "SLP99UHXV-090-60C", "SLP99UH090V60CK", "SLP99UH090XV60C", "SLP99UH090XV60CK"] {
            XCTAssertEqual(printed(try ask(turn, on: model)), "0.30 \u{2013} 0.85", model)
        }
        for model in ["070XV36B", "090XV36C", "090XV48C", "SLP99UHXV-110-60C", "SLP99UH135V60DK", "SLP99UH090XV48C"] {
            XCTAssertEqual(printed(try ask(turn, on: model)), "0.40 \u{2013} 0.95", model)
        }
        XCTAssertEqual(printed(try ask("high fire manifold pressure on propane")), "9.1 \u{2013} 10.5",
                       "every model has the one value, so no unit is needed")
    }

    func testTheOtherTablesResolve() throws {
        XCTAssertEqual(spoken(try ask("what's the gas line pressure for natural gas")),
                       "Natural gas: line pressure 4.5 to 10.5 inches of water column. Table 34, service manual page 64.")
        XCTAssertEqual(printed(try ask("meter clocking, natural gas, 2 cu ft dial", on: "070XV36B")), "110 s")
        XCTAssertEqual(printed(try ask("CO2 at high fire on LP", on: "090XV60C")), "8.0 \u{2013} 10.5")
        XCTAssertEqual(printed(try ask("what's the size code", on: "090XV48C")), "C")
        XCTAssertEqual(spoken(try ask("what's the expected VAC at power on, idle")),
                       "Row \"Power on, idle\", column \"Expected VAC\": 0.3 volts AC. Table 40, service manual page 68.")
    }

    /// The high fire row is one for both fuels, in a table that splits low fire by fuel.
    func testAHeadingThatDoesNotSplitIsForEither() throws {
        XCTAssertEqual(printed(try ask("delta P on high fire, natural gas", on: "090XV60C")), "0.95 \u{2013} 1.25")
        XCTAssertEqual(printed(try ask("delta P on low fire, LP", on: "090XV60C")), "0.20 \u{2013} 0.40")
        XCTAssertEqual(printed(try ask("delta P on low fire, natural gas", on: "090XV60C")), "0.15 \u{2013} 0.35")
    }

    func testCodesAndParts() throws {
        for turn in ["What does E223 mean?", "e223", "what's code E 223"] {
            XCTAssertTrue(try XCTUnwrap(spoken(try ask(turn)), turn).hasPrefix("E223: Low pressure switch failed open."))
        }
        XCTAssertTrue(try XCTUnwrap(spoken(try ask("what is part 20A87"))).contains("High-altitude pressure switch"))
        XCTAssertEqual(try ask("what is part 20A87", on: "070XV36B"), .nothing(.notForThisUnit))
        XCTAssertEqual(try ask("what does E999 mean"), .nothing(.unknownWords))
        XCTAssertEqual(try ask("E223 and E224"), .nothing(.severalThings))
    }

    /// A model named in the question is the one it's about, whatever unit the job is on.
    func testAModelInTheQuestionWins() throws {
        XCTAssertEqual(printed(try ask("low fire manifold natural gas on the 070XV36B", on: "090XV60C")), "0.40 \u{2013} 0.95")
        XCTAssertEqual(printed(try ask("low fire manifold natural gas on the 090 XV60C", on: "070XV36B")), "0.30 \u{2013} 0.85")
        XCTAssertEqual(try ask("low fire manifold natural gas on the 070XV36B or the 090XV60C"), .nothing(.severalModels))
    }

    // MARK: - A question back

    func testLowFireManifoldWithNoUnitAsksForTheModel() throws {
        guard case .question(let question) = try ask("low fire manifold") else { return XCTFail("no question") }
        XCTAssertEqual(question.parts.last, fuels)
        guard question.parts.count == 2, case .model(let models) = question.parts[0] else { return XCTFail("no model") }
        XCTAssertEqual(models.count, 6)
        XCTAssertEqual(question.spoken, "Which model is it? Natural gas or LP?")
        // With the fuel said, only the model tells them apart.
        XCTAssertEqual(spoken(try ask("low fire manifold on natural gas")), "Which model is it?")
    }

    func testOnlyWhatSeparatesIsAsked() throws {
        XCTAssertEqual(try ask("low fire manifold", on: "090XV60C"), .question(.init(parts: [fuels])))
        XCTAssertEqual(try ask("manifold pressure on natural gas", on: "070XV36B"), .question(.init(parts: [rates])))
        XCTAssertEqual(try ask("manifold pressure", on: "070XV36B"), .question(.init(parts: [rates, fuels])))
        XCTAssertEqual(spoken(try ask("manifold pressure", on: "070XV36B")), "Low fire or high fire? Natural gas or LP?")
        XCTAssertEqual(try ask("manifold on low fire and high fire, LP", on: "070XV36B"), .question(.init(parts: [rates])))
        XCTAssertEqual(spoken(try ask("what's the expected VAC")), "Which is it: Power on, idle, Inducer / ignitor energised "
            + "or Indoor blower energised?")
    }

    /// One fact, for certain models, with no unit: it isn't known to be for this one. That holds
    /// when another of its headings can't be read, too.
    func testAFactForSomeModelsIsNotGivenWithNoUnit() throws {
        XCTAssertEqual(spoken(try ask("low fire CO2 on LP")), "Which model is it?")
        let values = "## Values\n| Model | Draft at the flue, psi |\n|---|---|\n| QX4100A | 0.1 |\n"
        XCTAssertEqual(try ask("draft at the flue, psi", of: values), .question(.init(parts: [.model(models: ["QX4100A"])])))
        XCTAssertEqual(try ask("draft at the flue, psi", of: values, on: "ZT5200B"), .nothing(.notForThisUnit))
        XCTAssertEqual(printed(try ask("draft at the flue, psi", of: values, on: "QX4100A")), "0.1")
    }

    /// A look-alike of the 090XV60C, or a member of the series no size claims, isn't certainly any
    /// listed model. Neither row is taken for it.
    func testALookAlikeUnitGetsNoModelsRow() throws {
        for model in ["SLP99UH090XV60DK", "SLP99UH090XV36BK"] {
            XCTAssertEqual(try ask("low fire manifold on natural gas", on: model), .question(.init(parts: [
                .heading(["Low, all models except 090XV60C", "Low, 090XV60C natural gas"]),
            ])), model)
            XCTAssertNil(printed(try ask("low fire CO2 on LP", on: model)), model)
            XCTAssertEqual(printed(try ask("high fire manifold on natural gas", on: model)), "3.0 \u{2013} 3.8")
        }
    }

    // MARK: - Nothing

    /// The 090XV60C's cell is a dash. The other models' value is never given for it.
    func testAMissingCellGivesNothing() throws {
        XCTAssertEqual(try ask("low fire CO2 on LP", on: "090XV60C"), .nothing(.conditionNotInManual))
    }

    func testAMachineTheVaultDoesNotCoverGetsNothing() {
        let unit = EquipmentRecognition.identity(stated: "58MVB080", resolution: .unmatched, source: .spoken)
        XCTAssertEqual(resolver.resolve(.init(turn: "high fire manifold on natural gas", equipment: unit)),
                       .nothing(.unitNotCovered))
    }

    func testAWordThatCannotBePlacedGivesNothing() throws {
        let turns = [
            "what's the nameplate manifold pressure on high fire, natural gas",
            "high fire manifold on natural gas at 8,000 feet", "high fire manifold on natural gas at minimum input",
            "not high fire manifold, natural gas", "high fire manifold without the kit, natural gas",
            "the manifold reads 0.6 on high fire, natural gas", "manifold gauge on high fire, natural gas",
            "high fire manifold on natural gas for the 090XV60D", "high fire manifold on natural gas for the 090",
            "high fire manifold on natural gas for the boiler",
        ]
        for turn in turns { XCTAssertEqual(try ask(turn, on: "070XV36B"), .nothing(.unknownWords), turn) }
        XCTAssertEqual(try ask("what's the line voltage", on: "070XV36B"), .nothing(.unknownWords))
        XCTAssertEqual(try ask("what is it", on: "070XV36B"), .nothing(.noQuantity))
        XCTAssertEqual(try ask("manifold and line pressure", on: "070XV36B"), .nothing(.severalThings))
        XCTAssertEqual(try ask("superheat"), .nothing(.notInManual))
        XCTAssertEqual(resolver.resolve(.init()), .nothing(.noQuantity))
    }

    func testLowSideIsNeverLowFire() throws {
        XCTAssertEqual(try ask("what's the manifold on the low side, natural gas", on: "090XV60C"), .nothing(.unknownWords))
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        // Nor when a model fills the argument in as low fire, or as low.
        for condition in ["low fire", "low", "low side", "low fire natural gas"] {
            let request = FactResolver.Request(what: "manifold pressure", condition: condition,
                                               turn: "what's it on the low side, natural gas", equipment: unit)
            XCTAssertEqual(resolver.resolve(request), .nothing(.unknownWords), condition)
        }
    }

    func testAnotherUnitIsNeverConvertedTo() throws {
        let turn = "high fire manifold on natural gas in "
        XCTAssertEqual(printed(try ask(turn + "inches of water")), "3.0 \u{2013} 3.8")
        for unit in ["psi", "millibars", "kilopascals"] {
            XCTAssertEqual(try ask(turn + unit), .nothing(.otherUnit), unit)
        }
    }

    // MARK: - Arguments and the turn

    func testArgumentsAndTheTurnAreReadTogether() throws {
        let unit = try ManualFactSupport.lennoxUnit("090XV60C")
        func resolve(_ what: String?, _ condition: String?, _ turn: String?) -> FactResolver.Outcome {
            resolver.resolve(.init(what: what, condition: condition, turn: turn, equipment: unit))
        }
        // The turn's own condition counts, and a whole argument may be a word from under a heading.
        XCTAssertEqual(printed(resolve("manifold pressure", "low", "what's the manifold on low, natural gas")),
                       "0.30 \u{2013} 0.85")
        XCTAssertEqual(printed(resolve("manifold", "high fire, propane", nil)), "9.1 \u{2013} 10.5")
        XCTAssertEqual(resolve("manifold pressure", "low", nil), .question(.init(parts: [fuels])))
        // The argument drops a word the technician said.
        XCTAssertEqual(resolve("manifold pressure", "high fire, natural gas",
                               "what's the nameplate manifold pressure on high fire, natural gas"), .nothing(.unknownWords))
        // "The pressure is low" isn't low fire, whatever the argument says.
        XCTAssertEqual(resolve("manifold pressure", "low", "the pressure is low, natural gas, what should it be"),
                       .nothing(.unknownWords))
        XCTAssertEqual(resolve("manifold pressure", "high fire", "manifold on low fire, natural gas"),
                       .nothing(.contradiction))
        XCTAssertEqual(resolve("flue draft", "high fire", nil), .nothing(.unknownWords))
        XCTAssertEqual(resolve("Expected VAC", "Power on, idle", nil), try ask("expected VAC at power on, idle", on: "090XV60C"))
    }

    // MARK: - Invented tables

    private func ask(_ turn: String, of values: String, on model: String? = nil) throws -> FactResolver.Outcome {
        let set = try ManualFactSupport.invented(values)
        let index = VaultModelIndex(vaultName: "Invented", files: [("models.md", ManualFactSupport.inventedModels)])
        return set.resolver.resolve(.init(turn: turn, equipment: model.map { ManualFactSupport.identity($0, in: index) }))
    }

    /// A table that says nothing of fuel has no value for propane.
    func testAConditionTheManualNeverPrintsGetsNothing() throws {
        let values = "## Values\n| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | 0.1 |\n"
        XCTAssertEqual(printed(try ask("manifold pressure on high fire", of: values)), "0.1")
        XCTAssertEqual(try ask("manifold pressure on high fire, propane", of: values), .nothing(.conditionNotInManual))
    }

    /// The same for a row that can't be read: it is asked about, since it may say so.
    func testAnUnreadRowIsAskedAboutWhenAConditionIsNotPrinted() throws {
        let values = "## Values\n| Setup | Manifold pressure, psi |\n|---|---|\n| With the kit | 0.1 |\n"
        XCTAssertEqual(spoken(try ask("manifold pressure", of: values)),
                       "Row \"With the kit\": manifold pressure 0.1 psi. Values, Values.")
        XCTAssertEqual(try ask("manifold pressure on propane", of: values),
                       .question(.init(parts: [.heading(["With the kit, Manifold pressure, psi"])])))
        XCTAssertEqual(spoken(try ask("manifold pressure on propane", of: values)),
                       "The manual has it only for With the kit, Manifold pressure, psi. Is that the one?")
    }

    func testAColumnThatMayBeNarrowerIsAskedAbout() throws {
        let values = "## Values\n| Firing rate | Manifold, high altitude |\n|---|---|\n| High | 0.1 |\n"
        XCTAssertEqual(try ask("manifold on high fire", of: values),
                       .question(.init(parts: [.heading(["High, Manifold, high altitude"])])))
        XCTAssertEqual(spoken(try ask("manifold, high altitude", of: values)),
                       "High fire, column \"Manifold, high altitude\": 0.1. Values, Values.")
    }

    /// An unread row stays beside a read one, so neither is given for the other.
    func testAnUnreadRowIsNeverDropped() throws {
        let values = """
        ## Values
        | Setup | Manifold pressure, psi |
        |---|---|
        | All models | 0.1 |
        | With the kit | 0.2 |
        """
        for model in [nil, "QX4100A"] {
            XCTAssertEqual(try ask("manifold pressure", of: values, on: model),
                           .question(.init(parts: [.heading(["All models", "With the kit"])])))
        }
    }

    func testAGeneralRowIsNotTakenOverANarrowerOne() throws {
        let values = """
        ## Values
        | Firing rate | Manifold pressure, psi |
        |---|---|
        | High | 0.1 |
        | High, LP | 0.2 |
        """
        for turn in ["manifold on high fire", "manifold on high fire, propane"] {
            XCTAssertEqual(try ask(turn, of: values), .question(.init(parts: [.heading(["High", "High, LP"])])), turn)
        }
    }

    func testTwoValuesNothingTellsApartAreNeitherGiven() throws {
        let row = "## Values\n| Firing rate | Manifold pressure, psi |\n|---|---|\n| High | "
        XCTAssertEqual(try ask("manifold on high fire", of: row + "0.1 |\n\n" + row + "0.2 |\n"), .nothing(.conflicting))
        // Printed twice alike is one fact.
        XCTAssertEqual(printed(try ask("manifold on high fire", of: row + "0.1 |\n\n" + row + "0.1 |\n")), "0.1")
    }

    func testAnUnclearTableGivesNothing() throws {
        let values = """
        ## Values
        | Firing rate | Natural gas manifold pressure, psi | LP manifold pressure, psi |
        |---|---|---|
        | Low | 0.1 | 0.2 |
        | High | 0.3 |
        """
        XCTAssertEqual(try ask("manifold pressure on low fire, natural gas", of: values), .nothing(.unclear),
                       "the row that doesn't line up could be any of them")
    }

    /// An uncertain cell is asked about like any other, and gives nothing when it's the one.
    func testAnUncertainCellIsNeverSpoken() throws {
        let set = try ManualFactSupport.lennox()
        var table = ManualTable(
            label: "Table Q7", title: "Manifold pressure", page: .init(physical: 12), rowHeaders: ["Firing rate"],
            columns: [.init(path: ["Natural gas"]), .init(path: ["LP"])],
            rows: [.init(path: ["Low"], cells: [.init(text: "0.1"), .init(text: "0.2")], page: .init(physical: 12))])
        table.rows[0].cells[1].uncertain = true
        let facts = FactReader(vocabulary: set.vocabulary, models: set.models)
            .facts(in: [.init(documentId: "doc", documentName: "Invented Book", table: table)])
        let unclear = FactResolver(facts: facts, vocabulary: set.vocabulary, models: set.models)
        XCTAssertEqual(unclear.resolve(.init(turn: "manifold pressure")), .question(.init(parts: [fuels])))
        XCTAssertEqual(unclear.resolve(.init(turn: "manifold pressure on LP")), .nothing(.unclear))
        XCTAssertEqual(printed(unclear.resolve(.init(turn: "manifold pressure on natural gas"))), "0.1")
    }

    func testACodeThatDependsOnTheModelAsksForIt() throws {
        let values = """
        ## Codes
        | Code | Model | Meaning |
        |---|---|---|
        | F5 | QX4100A | Fan fault |
        | F5 | ZT5200B | Door open |
        | 12 | All models | Sensor fault |
        """
        XCTAssertEqual(spoken(try ask("what does F5 mean", of: values)), "Which model is it?")
        XCTAssertTrue(try XCTUnwrap(spoken(try ask("what does F5 mean", of: values, on: "ZT5200B"))).contains("Door open."))
        // A code that's only digits is one only when it's said to be.
        XCTAssertTrue(try XCTUnwrap(spoken(try ask("what's code 12", of: values))).contains("Sensor fault."))
        XCTAssertEqual(try ask("wait 12", of: values), .nothing(.unknownWords))
    }
}
