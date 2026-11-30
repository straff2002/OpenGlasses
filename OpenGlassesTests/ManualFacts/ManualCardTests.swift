import XCTest
@testable import OpenGlasses

/// Plan MV P0: the example vault's prose as cards, the safety card that goes with one, and the room
/// they have in a 4K window.
final class ManualCardTests: XCTestCase {

    private var lennox: ManualFactSet!
    private var files: [(filename: String, contents: String)] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        lennox = try ManualFactSupport.lennox()
        files = try ManualFactSupport.lennoxFiles()
    }

    override func tearDown() {
        lennox = nil
        files = []
        super.tearDown()
    }

    private func cards(_ filename: String? = nil) -> [ManualCard] {
        CardBuilder.cards(in: files.filter { filename == nil || $0.filename == filename },
                          vocabulary: lennox.vocabulary, models: lennox.models)
    }

    private func squeezed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Cards

    func testEveryCardIsShortAndStartsWithItsHeadings() {
        let all = cards()
        XCTAssertFalse(all.isEmpty)
        for card in all {
            XCTAssertLessThanOrEqual(card.tokens, ManualCard.maximumTokens, card.text)
            XCTAssertLessThanOrEqual(card.text.count, 800, card.text)
            XCTAssertFalse(card.path.isEmpty)
            XCTAssertTrue(card.text.hasPrefix(ManualCard.line(card.path) + "\n"))
            XCTAssertFalse(card.body.isEmpty)
            XCTAssertFalse(card.body.contains("|"), "a table's values are facts: \(card.text)")
            XCTAssertFalse(card.body.contains("\u{2026}"), "no sentence of the vault is longer than a card")
        }
    }

    func testAHeadingIsItsTitleAndNotItsReferences() throws {
        let flame = try XCTUnwrap(cards("service_values.md").first { $0.text.contains("drop-out") })
        XCTAssertEqual(flame.path, ["Service values", "Flame signal"])
        XCTAssertTrue(flame.text.hasPrefix("Service values \u{203A} Flame signal\nRead in Field Test mode"))
        XCTAssertEqual(flame.citation.display, "Table 39, II p.64")
        let model = try XCTUnwrap(cards("models.md").first { $0.text.contains("AFUE 99 percent") })
        XCTAssertTrue(try XCTUnwrap(model.path.last).hasPrefix("SLP99UH090XV60CK (090XV60C, "))
    }

    /// Too long for one card by itself, so it is cut, between sentences.
    func testTheHeatingSequenceIsTwoCards() {
        let sequence = cards("service_values.md").filter { $0.path.last == "Heating sequence timings" }
        XCTAssertEqual(sequence.count, 2)
        XCTAssertTrue(sequence[0].body.hasPrefix("Pressure switch calibration"))
        XCTAssertTrue(sequence.allSatisfy { $0.body.hasSuffix(".") })
        XCTAssertTrue(sequence[1].body.first?.isUppercase == true)
    }

    func testUnitsAndAbbreviationsAreWrittenOut() throws {
        let manifold = try XCTUnwrap(cards("service_values.md").first { $0.text.contains("Nameplate values") })
        XCTAssertTrue(manifold.body.contains("3.5 inches of water gauge natural / 10.0 LP at maximum input, 0.5 / 1.5 "
                                             + "at minimum input (Service Manual page 2)."))
        for card in cards() {
            XCTAssertFalse(card.body.contains("in. w."), card.body)
            XCTAssertNil(card.body.range(of: #"\b(SM|II) p"#, options: .regularExpression), card.body)
        }
    }

    /// Put back together, the cards are the prose: nothing twice, nothing left out, in order.
    func testTheCardsAreTheProseOnceOver() {
        for file in files {
            let prose = CoreMarkdown.sections(in: file.contents).flatMap(\.prose).joined(separator: "\n")
            // One card to a section, so nothing is cut.
            let whole = CardBuilder.cards(in: [file], vocabulary: lennox.vocabulary, models: lennox.models, maximumTokens: 10_000)
            let cut = cards(file.filename)
            XCTAssertEqual(squeezed(cut.map(\.body).joined(separator: " ")),
                           squeezed(whole.map(\.body).joined(separator: " ")), file.filename)
            XCTAssertEqual(squeezed(whole.map(\.body).joined(separator: " ")),
                           squeezed(prose.components(separatedBy: "\n").map(lennox.vocabulary.spelledOut).joined(separator: " ")),
                           file.filename)
        }
    }

    func testAListItemIsNotSeparatedFromItsSecondSentence() {
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        let card = safety.first { $0.body.contains("They are factory set") }
        XCTAssertTrue(card?.body.contains("Do not attempt to adjust the gas valve") == true)
    }

    func testASentenceLongerThanACardIsCutWithAnEllipsis() throws {
        let long = (1...200).map { "word\($0)" }.joined(separator: " ")
        let built = CardBuilder.cards(in: [("a.md", "# A\n## B\n\(long)\n\nShort one.")], vocabulary: lennox.vocabulary,
                                      models: lennox.models)
        XCTAssertGreaterThan(built.count, 1)
        XCTAssertTrue(built.allSatisfy { $0.tokens <= ManualCard.maximumTokens })
        XCTAssertTrue(built[0].body.hasSuffix("\u{2026}"))
        XCTAssertTrue(built[1].body.hasPrefix("\u{2026}"))
        XCTAssertTrue(try XCTUnwrap(built.last).body.hasSuffix("Short one."))
        for number in 1...200 {
            XCTAssertEqual(built.filter { squeezed($0.body).split(whereSeparator: { " \u{2026}".contains($0) })
                .contains("word\(number)") }.count, 1, "word\(number) is in one card, whole")
        }
        let heading = String(repeating: "Heading ", count: 150)
        let deep = CardBuilder.cards(in: [("a.md", "# A\n## \(heading)\nText.")], vocabulary: lennox.vocabulary, models: lennox.models)
        XCTAssertEqual(deep.map(\.body), ["Text."])
        XCTAssertTrue(deep.allSatisfy { $0.tokens <= ManualCard.maximumTokens })
    }

    func testSentences() {
        XCTAssertEqual(CardBuilder.sentences("Use a No. 4 screw. It is short (II page 3). \"Wait!\" Then go."),
                       ["Use a No. 4 screw.", "It is short (II page 3).", "\"Wait!\"", "Then go."])
        XCTAssertEqual(CardBuilder.sentences(""), [])
    }

    /// What a reader quotes from a card, with its number and its written-out unit, passes the check
    /// the reader's answers are held to, and a number the card doesn't hold doesn't.
    func testAReadingOfACardPassesTheReadingCheck() throws {
        let card = try XCTUnwrap(cards("service_values.md").first { $0.path.last == "Gas supply (line) pressure" })
        func verdict(_ answer: String) -> ManualReadingCheck.Verdict {
            ManualReadingCheck.check(ManualReading(found: true, answer: answer, passage: "p1",
                                                   quote: "0.5 inches of water column between meter and unit"),
                                     passages: ["p1": card.text])
        }
        XCTAssertEqual(verdict("No more than 0.5 inches of water column."), .accepted)
        XCTAssertEqual(verdict("No more than 5 inches of water column."), .declined(.numberNotInPassage))
    }

    // MARK: - Safety cards

    private func safetyHeading(_ text: String) -> String? {
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        return SafetyCards.cards(for: text, in: safety, vocabulary: lennox.vocabulary).first?.path.last
    }

    func testTheSafetyCardIsTheHazards() {
        let gas = "Before opening the gas train or burner box \u{2014} gas"
        XCTAssertEqual(safetyHeading("What's the manifold pressure on propane?"), gas)
        XCTAssertEqual(safetyHeading("Line pressure at the gas valve"), gas)
        XCTAssertEqual(safetyHeading("What's the line voltage at the control board?"),
                       "Before opening any panel \u{2014} electrical")
        XCTAssertEqual(safetyHeading("What's the suction pressure?"), "R-454B (A2L) refrigerant detection")
        XCTAssertNil(safetyHeading("How often is the filter changed?"))
        XCTAssertEqual(SafetyCards.cards(for: "gas", in: [], vocabulary: lennox.vocabulary), [])
    }

    func testSafetyCardsAreShorterAndOnlyFromTheSafetyFile() {
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        XCTAssertFalse(safety.isEmpty)
        XCTAssertTrue(safety.allSatisfy { $0.file == "safety.md" && $0.tokens <= ManualCard.maximumSafetyTokens })
    }

    /// The sections that are about gas, named here rather than by the word list that picks them.
    private let gasSections: Set<String> = [
        "Before opening the gas train or burner box \u{2014} gas", "Emergency and shutdown", "Flame rollout and lockouts",
    ]

    func testEveryGasPressureBringsEveryGasCard() {
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        let gas = safety.filter { card in card.path.last.map(gasSections.contains) == true }
        XCTAssertEqual(Set(gas.compactMap { $0.path.last }), gasSections)
        XCTAssertGreaterThan(gas.filter { $0.path.last?.hasSuffix("gas") == true }.count, 1, "more than one card long")
        // One line from the start and the end of the gas section, and one from each of the others.
        let text = gas.map(\.body).joined(separator: "\n")
        for line in ["Never use an open flame", "Do not attempt to adjust the gas valve", "smell all around the furnace",
                     "If the gas supply fails to shut off", "close the manual and main gas valves",
                     "rollout switches are manual reset"] {
            XCTAssertTrue(text.contains(line), line)
        }
        let facts = lennox.facts.filter { ["manifold pressure", "line pressure"].contains($0.quantity) }
        XCTAssertFalse(facts.isEmpty)
        for fact in facts {
            XCTAssertEqual(SafetyCards.cards(for: fact, in: safety, vocabulary: lennox.vocabulary), gas, fact.printed)
        }
        XCTAssertEqual(SafetyCards.cards(for: "Is there gas here?", in: safety, vocabulary: lennox.vocabulary), gas)
    }

    func testGasCardsComeWithTheCardOfTheHazardNamedMost() {
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        let gas = safety.filter { card in card.path.last.map(gasSections.contains) == true }
        let both = SafetyCards.cards(for: "Power and voltage at the panel, then the gas", in: safety,
                                     vocabulary: lennox.vocabulary)
        XCTAssertEqual(Array(both.prefix(gas.count)), gas)
        XCTAssertEqual(both.dropFirst(gas.count).compactMap { $0.path.last }, ["Before opening any panel \u{2014} electrical"])
        // Any other hazard still brings one card.
        XCTAssertEqual(SafetyCards.cards(for: "What's the line voltage at the control board?", in: safety,
                                         vocabulary: lennox.vocabulary).count, 1)
    }

    // MARK: - What a 4K window holds

    /// The plan's table, with the numbers the app has. The prompts are the ones the app builds for
    /// Gemma 4 E2B with the example vault's job open, from the committed qualification fixture: the
    /// vault's rules are part of the job tier there, not of the persona. The job tier may take up
    /// to `jobContextBudget`, and a reader turn offers no tools.
    func testTheReaderTurnFitsAFourKWindow() throws {
        let id = "mlx-community/gemma-4-e2b-it-4bit"
        XCTAssertEqual(LocalModelBudget.contextWindow(for: id), 4096)
        let budget = LocalModelBudget.promptBudget(for: id)
        XCTAssertEqual(budget, 3456)
        XCTAssertEqual(LocalModelBudget.jobContextBudget(for: id), 864)
        XCTAssertEqual(LocalModelBudget.toolDefinitionBudget(for: id), 864)
        XCTAssertEqual(ManualCard.count(contextWindow: 4096), 2)
        XCTAssertEqual(ManualCard.count(contextWindow: 8192), 3)

        let url = ManualFactSupport.repoRoot.appendingPathComponent("Scripts/local-model-qualification/Fixture")
            .appendingPathComponent(LocalModelQualificationFixture.fileName)
        let fixture = try XCTUnwrap(LocalModelQualificationFixture.decode(Data(contentsOf: url)))
        let prompts = try XCTUnwrap(fixture.prompts[id])
        let persona = LocalJobContext.estimatedTokens(prompts.everyday)
        let withJob = LocalJobContext.estimatedTokens(prompts.job)
        let withLongJob = LocalJobContext.estimatedTokens(prompts.longJob)

        // The most safety any of the vault's facts brings: every gas card, and another hazard's.
        let safety = SafetyCards.cards(in: files, vocabulary: lennox.vocabulary, models: lennox.models)
        let safetyTokens = lennox.facts.map { fact in
            SafetyCards.cards(for: fact, in: safety, vocabulary: lennox.vocabulary).map(\.tokens).reduce(0, +)
        }.max() ?? 0
        XCTAssertGreaterThan(safetyTokens, ManualCard.maximumSafetyTokens, "more than one safety card")
        let reading = ManualCard.count(contextWindow: 4096) * ManualCard.maximumTokens + safetyTokens
        // Three exchanges and the turn, which `FieldAssistContextAuditTests` keeps free on every model.
        let floor = 400
        for (name, prompt) in [("job", withJob), ("long job", withLongJob),
                               ("job tier at its limit", persona + LocalModelBudget.jobContextBudget(for: id))] {
            let left = budget - prompt - reading
            print("reader turn, \(name): prompt \(prompt), cards \(reading) (safety \(safetyTokens)), left \(left) of \(budget)")
            XCTAssertGreaterThanOrEqual(left, floor, name)
        }
    }

    /// Decision 6: how many of today's chunks would already fit a card, with their section in
    /// front. Counts only, over the example vault's own text, since its manuals aren't committed.
    func testHowManyOfTodaysChunksAlreadyFitACard() {
        var total = 0, fit = 0
        for file in files {
            for chunk in DocumentChunker().chunk(file.contents) {
                total += 1
                let text = [chunk.section, chunk.text].compactMap { $0 }.joined(separator: "\n")
                if LocalJobContext.estimatedTokens(lennox.vocabulary.spelledOut(text)) <= ManualCard.maximumTokens { fit += 1 }
            }
        }
        print("today's chunks that fit a card: \(fit) of \(total)")
        XCTAssertGreaterThan(total, 0)
    }
}
