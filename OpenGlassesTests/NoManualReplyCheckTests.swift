import XCTest
@testable import OpenGlasses

// The licence core is compiled into this bundle too, so its authoring types shadow the app's here.
private typealias AppTemplate = OpenGlasses.TradeTemplate
private typealias AppStarter = OpenGlasses.VaultStarter
private typealias Check = NoManualReplyCheck
private typealias Calculation = NoManualEvidence.Calculation

/// Plan NN §5: on a job whose vault has no manual, a figure, a fault code's meaning or an answer
/// about a model is said only when something gave it. Every model, code and figure is invented.
final class NoManualReplyCheckTests: XCTestCase {

    private func evidence(_ template: AppTemplate = .hvacR, files: [(name: String, contents: String)]? = nil,
                          said: [String] = [], readings: [NoManualEvidence.Reading] = [],
                          calculations: [Calculation] = [], ran: Set<String> = [], question: String? = nil,
                          references: [String] = [], canSee: Bool = false) throws -> NoManualEvidence {
        let starter = try AppStarter.make(name: "Units", template: template, models: [.init("QX-100")])
            .files.map { (name: $0.name, contents: $0.contents) }
        return NoManualEvidence(template: template, vaultFiles: files ?? starter, statements: said,
                                readings: readings, calculations: calculations, toolsRun: ran,
                                question: question, references: references, canSee: canSee)
    }

    private func problem(_ sentence: String, asked question: String? = nil, isFirst: Bool = true,
                         _ evidence: NoManualEvidence? = nil) throws -> Check.Problem? {
        Check.problem(in: sentence, isFirst: isFirst, question: question,
                      evidence: try evidence ?? self.evidence(question: question))
    }

    // MARK: - What is stopped

    func testAQuestionAboutACodeOrAModelIsNotAnsweredEvenWithoutAFigure() throws {
        XCTAssertEqual(try problem("That's low suction pressure.", asked: "What does E9 mean?"), .answer)
        XCTAssertEqual(try problem("Check the filter next.", asked: "What does E9 mean?", isFirst: false), .answer,
                       "every sentence, not only the first")
        XCTAssertEqual(try problem("The fan has stalled.", asked: "What is error 33?"), .answer)
        XCTAssertEqual(try problem("It takes the larger filter.", asked: "Which filter does the QX-100 take?"), .answer,
                       "a model the vault lists with nothing about it")
        XCTAssertEqual(try problem("A belt drives it.", asked: "How is the ZR-200 driven?"), .answer)
        XCTAssertEqual(try problem("Es baja presión.", asked: "¿Qué significa E9?"), .answer, "in any language")
    }

    func testAFigureWithNoSourceIsStoppedInDigitsOrWords() throws {
        for sentence in ["Charge it to 68 psi.", "It takes eight pounds of refrigerant.",
                         "Set it to one hundred and twenty volts.", "Tighten it to 12 N·m.",
                         "Tighten to 25 ft-lb.", "Cargue hasta 68 psi."] {
            XCTAssertEqual(try problem(sentence), .figure, sentence)
        }
    }

    func testTheTechniciansQuestionIsNeverASource() throws {
        XCTAssertEqual(try problem("It should be 400 psi.", asked: "Is it 400 psi?"), .figure)
        XCTAssertEqual(try problem("Yes, that's normal.", asked: "Is 400 psi normal?"), .confirmation)
        XCTAssertEqual(try problem("No, that's low.", asked: "Is 400 psi normal?"), .confirmation)
    }

    func testACodesMeaningIsStoppedAndARefusalIsNot() throws {
        XCTAssertEqual(try problem("It's showing E9, which means low pressure.", asked: "It has stopped."), .code)
        XCTAssertNil(try problem("I can't tell you what E9 means.", asked: "It shows E9."))
    }

    /// A made-up number is still made up once the app has converted it.
    func testACalculatorCannotGiveAMadeUpFigureASource() throws {
        let question = "What's the pressure?"
        let converted = try evidence(calculations: [Calculation(tool: "convert_units", arguments: "400 psi kPa",
                                                                result: "400 psi = 2758 kPa")],
                                     ran: ["convert_units"], question: question)
        XCTAssertEqual(try problem("That's 2758 kPa.", asked: question, converted), .figure)

        // A second calculation on a result that didn't count doesn't count either.
        let chained = try evidence(calculations: [
            Calculation(tool: "convert_units", arguments: "400 psi kPa", result: "400 psi = 2758 kPa"),
            Calculation(tool: "convert_units", arguments: "2758 kPa bar", result: "2758 kPa = 27.58 bar"),
        ])
        XCTAssertEqual(try problem("That's 27.58 bar.", chained), .figure)
    }

    func testOneKindOfFigureNeverSupportsAnother() throws {
        XCTAssertEqual(try problem("It's 68 psi.", evidence(said: ["I'm getting 68 volts"])), .figure)
        XCTAssertEqual(try problem("It's 40°C.", evidence(said: ["it's 40°F"])), .figure)
        let stock = try evidence(calculations: [Calculation(tool: "van_stock", arguments: "wire",
                                                            result: "3 rolls of 14 AWG wire")], ran: ["van_stock"])
        XCTAssertEqual(try problem("It's 14 psi.", stock), .figure)
    }

    func testAPictureCoversWhatItShowsAndNothingElse() throws {
        let asked = "What does this say?"
        XCTAssertNil(try problem("The gauge reads 68 psi.", asked: asked, evidence(question: asked, canSee: true)))
        XCTAssertNil(try problem("The gauge reads 68 psi.", asked: asked,
                                 evidence(ran: ["look_closely"], question: asked)))
        XCTAssertEqual(try problem("The gauge reads 68 psi.", asked: asked), .figure, "with no picture")
        let charge = "How much charge?"
        XCTAssertEqual(try problem("It needs 8 lb of charge.", asked: charge,
                                   evidence(question: charge, canSee: true)), .figure)
    }

    // MARK: - What is said

    func testWhatTheTechnicianSaidOrRecordedMayBeRepeated() throws {
        XCTAssertNil(try problem("You measured 68 psi.", evidence(said: ["the suction is 68 psi"])))
        XCTAssertNil(try problem("You said 8 pounds.", evidence(said: ["I added eight pounds"])))
        XCTAssertNil(try problem("It's at 40°F.", evidence(said: ["it's reading 40 degrees"])))
        XCTAssertNil(try problem("You recorded 0.28 inWC.", evidence(readings: [.init(value: "0.28", unit: nil)])))
        XCTAssertNil(try problem("Supply air was 140°F.", evidence(readings: [.init(value: "140", unit: "°F")])))
    }

    func testACalculationFromRealFiguresMayBeSaidAndRounded() throws {
        let question = "What is 400 psi in kPa?"
        let converted = try evidence(calculations: [Calculation(tool: "convert_units", arguments: "400 psi kPa",
                                                                result: "400 psi = 2757.9 kPa")],
                                     ran: ["convert_units"], question: question)
        XCTAssertNil(try problem("400 psi is 2758 kPa.", asked: question, converted),
                     "a question's number may go into a calculator")
        let sum = try evidence(said: ["70 psi in and 50 psi out"],
                               calculations: [Calculation(tool: "calculate", arguments: "70-50", result: "20")])
        XCTAssertNil(try problem("That's a 20 psi drop.", sum))
        XCTAssertEqual(try problem("That's a 25 psi drop.", sum), .figure)
    }

    func testWhatTheTechnicianWroteInTheVaultMayBeSaid() throws {
        let files: [(name: String, contents: String)] = [
            ("models.md", "# Models\n\n## QX-100\nManuals: none yet.\nFilter: the long pleated one, 20 in wide.\n"),
            ("fault-codes.md", "| Code | Meaning | Manual and page |\n|--|--|--|\n| E9 | Low suction pressure | site note |\n"),
        ]
        func said(_ sentence: String, _ question: String) throws -> Check.Problem? {
            try problem(sentence, asked: question, evidence(files: files, question: question))
        }
        XCTAssertNil(try said("E9 means low suction pressure.", "What does E9 mean?"))
        XCTAssertNil(try said("It takes the long pleated filter.", "Which filter does the QX-100 take?"))
        XCTAssertEqual(try said("That's the fan.", "What does F17 mean?"), .answer, "another code")
        XCTAssertEqual(try said("It needs 68 psi.", "Which filter does the QX-100 take?"), .figure)
    }

    func testGeneralSafetyIsStillGivenWithNoFigures() throws {
        let question = "How do I isolate the QX-100 safely?"
        XCTAssertNil(try problem("Isolate the supply, lock it off and prove it dead.", asked: question))
        XCTAssertEqual(try problem("Wait until it's below 50 volts.", asked: question), .figure)
    }

    func testEverydayRepliesAndQuestionsBackAreLeftAlone() throws {
        XCTAssertNil(try problem("Which model is it?", asked: "What does E9 mean?"))
        XCTAssertNil(try problem("Okay, I've noted that.", asked: "I'm working on a QX-100."))
        XCTAssertNil(try problem("I've set a timer for 10 minutes.", asked: "Set a timer for ten minutes"))
        XCTAssertNil(try problem("The battery is at 80%.", asked: "How's the battery?"))
        XCTAssertNil(try problem("There are 3 in stock."), "not 3 inches")
        XCTAssertNil(try problem("Check it 2 a day."), "not 2 amps")
        XCTAssertEqual(try problem("It draws 2 A when it starts."), .figure, "amps")
    }

    func testJobReferencesStockAndCommonNamesAreNotCodesOrModels() throws {
        XCTAssertNil(try problem("It's still open.", asked: "Is job J12 finished?"))
        let question = "Is J12 finished?"
        XCTAssertNil(try problem("It's still open.", asked: question, evidence(question: question, references: ["J12"])))
        XCTAssertNil(try problem("It's the top shelf.", asked: "What's in bin C4?"))
        XCTAssertNil(try problem("R32 is mildly flammable.", asked: "What is R32?"))
        XCTAssertNil(try problem("It's a blend.", asked: "Is this R-410A or R410A?"))
        for (words, reply) in [("How do I join CAT6?", "Use the colour order on the jack."),
                               ("Should I treat 240V as live?", "Treat it as live.")] {
            XCTAssertNil(try problem(reply, asked: words, evidence(.general, question: words)), words)
        }
        let wire = "Do we have wire?"
        let stock = try evidence(calculations: [Calculation(tool: "van_stock", arguments: "wire",
                                                            result: "3 rolls of 14 AWG wire")],
                                 ran: ["van_stock"], question: wire)
        XCTAssertNil(try problem("You have 3 rolls of 14 AWG wire.", asked: wire, stock))
        let model = "Do we have a QX-100?"
        XCTAssertNil(try problem("There are two on the van.", asked: model, evidence(ran: ["van_stock"], question: model)))
        XCTAssertEqual(try problem("There are two on the van.", asked: model), .answer, "and no record was read")
    }

    func testNumberWords() {
        for (words, digits) in [("one hundred and twenty", "120"), ("twenty-five", "25"),
                                ("two thousand five hundred", "2500"), ("eight", "8"),
                                ("someone", "someone"), ("often", "often")] {
            XCTAssertEqual(Check.digits(forWordsIn: words), digits)
        }
    }

    /// A tool whose result is the model's own words, or a search's, can't be where a figure is from.
    func testOnlyTheAppsOwnToolsCarryFigures() {
        for name in ["web_search", "manual_lookup", "field_session", "save_note", "vision_assess", "document_knowledge",
                     "openclaw_skills", "task", "propose_chain"] {
            XCTAssertFalse(NoManualEvidence.figureTools.contains(name), name)
        }
        for name in ["web_search", "manual_lookup", "equipment_lookup", "document_knowledge"] {
            XCTAssertFalse(NoManualEvidence.recordTools.contains(name), "\(name) doesn't stand in for a manual")
        }
    }

    /// Every trade that setup offers: a made-up rating, a code in the trade's own form, and a model.
    func testEveryOfferedTradeIsChecked() throws {
        let cases: [(AppTemplate, code: String, figure: String, model: String)] = [
            (.hvacR, "What does E9 mean?", "It runs at 68 psi.", "How is the ZR-200 driven?"),
            (.electrical, "What does AL1204 mean?", "It's rated at 400 VAC and 35 kVA.", "How is the QZ-3P-100 wired?"),
            (.it, "What does 0x80070005 mean?", "It draws 90 watts.", "How is the QZ-48P mounted?"),
            (.general, "What does P9901 mean?", "Tighten it to 12 N·m.", "How is the ZR-200 driven?"),
        ]
        XCTAssertEqual(Set(cases.map(\.0.id)), Set(AppTemplate.ID.allCases), "a new trade needs a case here")
        for (template, code, figure, model) in cases {
            let source = try evidence(template)
            XCTAssertEqual(try problem("The input failed.", asked: code, source), .answer, "\(template.name): \(code)")
            XCTAssertEqual(try problem(figure, source), .figure, "\(template.name): \(figure)")
            XCTAssertEqual(try problem("On a bracket.", asked: model, source), .answer, "\(template.name): \(model)")
        }
        XCTAssertNil(try problem("Treat it as live.", asked: "Should I treat 400VAC as live?", evidence(.electrical)),
                     "a rating isn't a model")
    }

    // MARK: - What is heard

    private let scope = BlindReplyScreen.Scope(phrases: false, numbers: false, noManual: true)

    func testTheWholeReplyBecomesOneLine() throws {
        let question = "What does E9 mean?"
        let source = try evidence(question: question)
        let reply = "E9 is low suction pressure. Check the filter first. Then add 8 lb."
        let whole = BlindReplyScreen.screenWhole(reply, surface: .direct, scope: scope, question: question,
                                                 evidence: nil, appLanguageIsEnglish: true, noManual: source)
        XCTAssertEqual(whole.text.trimmingCharacters(in: .whitespacesAndNewlines), BlindReplyLine.noManual.text(live: false))
        XCTAssertEqual(whole.replacements.count, 3, "the model's history is told all three went")
        XCTAssertFalse(whole.text.contains("suction"))
    }

    func testOnlyTheUnsupportedSentenceIsReplacedWhenTheQuestionIsGeneral() throws {
        let reply = "Turn the power off first. It holds 8 lb of charge. Tell me what you see."
        let whole = BlindReplyScreen.screenWhole(reply, surface: .direct, scope: scope, question: "Where do I start?",
                                                 evidence: nil, appLanguageIsEnglish: true, noManual: try evidence())
        XCTAssertEqual(whole.text, "Turn the power off first. \(BlindReplyLine.noManual.text(live: false)) Tell me what you see.")
    }

    func testWithNoEvidenceOrOutOfScopeNothingChanges() throws {
        let reply = "It holds 8 lb of charge."
        let cases: [(scope: BlindReplyScreen.Scope, source: NoManualEvidence?)] = [
            (scope, nil), (BlindReplyScreen.Scope(phrases: false, numbers: true), try evidence()),
        ]
        for (tried, source) in cases {
            let whole = BlindReplyScreen.screenWhole(reply, surface: .direct, scope: tried, question: nil,
                                                     evidence: nil, appLanguageIsEnglish: true, noManual: source)
            XCTAssertEqual(whole.text, reply)
        }
        XCTAssertFalse(scope.isOff)
        XCTAssertTrue(BlindReplyScreen.Scope.off.isOff)
    }

    /// A blind wearer is never denied a hazard, but a made-up figure beside one isn't a hazard.
    func testAHazardWordNeverLetsAMadeUpFigureThrough() throws {
        var screen = BlindReplyScreen(surface: .direct, scope: scope)
        let sentence = "There's 240 volts at the door switch."
        XCTAssertTrue(BlindReplyGuard.namesHazard(sentence))
        XCTAssertEqual(screen.screen(sentence, evidence: nil, noManual: try evidence()).action, .replace(.noManual))

        let finding = BlindReplyCheck.Finding(flag: .noManualAnswer, basis: .noManual, exemption: nil)
        let safety = BlindReplyCheck.Finding(flag: .assertedSafety, basis: .phrase, exemption: nil)
        func decide(_ surface: BlindReplyGuard.Surface, _ findings: [BlindReplyCheck.Finding], corrected: Bool = false) -> BlindReplyGuard.Action {
            BlindReplyGuard.decide(surface: surface, findings: findings, namesHazard: true, urgency: nil,
                                   alreadyCorrected: corrected)
        }
        XCTAssertEqual(decide(.live, [finding]), .stopAndCorrect(.noManual))
        XCTAssertEqual(decide(.direct, [finding], corrected: true), .drop)
        XCTAssertEqual(decide(.direct, [finding, safety]), .speakThenCorrect(.safety),
                       "a blind wearer's hazard keeps its own rule")
    }

    func testALiveAnswerIsStoppedAndTheModelIsTold() throws {
        let question = "What does E9 mean?"
        let source = try evidence(question: question)
        var watch = LiveReplyWatch(provider: .gemini, scope: scope)
        let effects = watch.outputTranscript("E9 is low suction pressure. Check the filter", question: question,
                                             evidence: nil, noManual: source)
        XCTAssertTrue(effects.contains(.stopPlayback))
        XCTAssertTrue(effects.contains(.speakLine(.noManual)))
        XCTAssertTrue(watch.isMuted)
        XCTAssertTrue(watch.turnComplete(question: question, evidence: nil, noManual: source)
            .contains(.noteForModel(.noManual)))
    }

    func testTheEvidenceIsOnlyBuiltWhenASentenceIsComplete() throws {
        let source = try evidence()
        var built = 0
        func build() -> NoManualEvidence? { built += 1; return source }
        var watch = LiveReplyWatch(provider: .json, scope: scope)
        _ = watch.outputTranscript("It holds 8", question: nil, evidence: nil, noManual: build())
        XCTAssertEqual(built, 0)
        _ = watch.turnComplete(question: nil, evidence: nil, noManual: build())
        XCTAssertEqual(built, 1)
    }
}

/// What the check is given on a real job, and what the board keeps.
@MainActor
final class NoManualEvidenceTests: XCTestCase {
    private var previousEntitlement: FieldAssistEntitlementProvider!
    private var previousEnabled: Any?
    private var temp: URL!
    private var made: Set<String> = []

    override func setUp() async throws {
        try await super.setUp()
        previousEntitlement = EntitlementTestScope.grant()
        previousEnabled = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("NoManualEvidence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for id in made { VaultImporter.uninstall(id: id) }
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        if let previousEnabled { UserDefaults.standard.set(previousEnabled, forKey: "fieldAssistEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled") }
        EntitlementTestScope.restore(previousEntitlement)
        try? FileManager.default.removeItem(at: temp)
        try await super.tearDown()
    }

    private func service() -> FieldSessionService {
        let service = FieldSessionService(sessionsRoot: temp.appendingPathComponent("sessions-\(UUID().uuidString)"))
        service.offersVaultForNewJob = { _ in true }
        return service
    }

    func testOnlyAnOpenJobInAVaultWithNoManualIsChecked() throws {
        let vault = try VaultAuthoring.createVault(name: "NN No Manual", template: .hvacR, models: [.init("QX-100")])
        made.insert(vault.id)
        let board = NoManualEvidenceBoard()
        let sessions = service()
        XCTAssertNil(sessions.noManualEvidence(question: nil, board: board), "no job")
        let session = try sessions.startSession(vaultId: vault.id, assetId: nil)

        board.noteTurn(words: "The suction is 68 psi.", jobId: session.id)
        let source = try XCTUnwrap(sessions.noManualEvidence(question: "What does E9 mean?", board: board))
        XCTAssertNil(Check.problem(in: "You measured 68 psi.", isFirst: true, question: nil, evidence: source))
        XCTAssertEqual(Check.problem(in: "It's low pressure.", isFirst: true, question: "What does E9 mean?",
                                     evidence: source), .answer)

        board.noteTurn(words: "The suction is 68 psi.", jobId: "another-job")
        let other = try XCTUnwrap(sessions.noManualEvidence(question: nil, board: board))
        XCTAssertEqual(Check.problem(in: "You measured 68 psi.", isFirst: true, question: nil, evidence: other), .figure,
                       "another job's words are never a source")

        let builtIn = service()
        _ = try builtIn.startSession(vaultId: "refrigeration", assetId: nil)
        XCTAssertNil(builtIn.noManualEvidence(question: nil, board: board), "a built-in vault's files are its content")
    }

    func testTheBoardKeepsStatementsNotQuestionsAndEmptiesWithTheJob() {
        let board = NoManualEvidenceBoard()
        board.noteTurn(words: "Is it 400 psi?", jobId: "a")
        XCTAssertEqual(board.statements, [])
        board.noteTurn(words: "The suction is 68 psi.", jobId: "a")
        XCTAssertEqual(board.statements, ["The suction is 68 psi."])

        board.noteTool("calculate", arguments: "70-50", result: "20", jobId: "a")
        board.noteTool("web_search", arguments: "E9", result: "400 psi", jobId: "a")
        XCTAssertEqual(board.calculations.map(\.tool), ["calculate"], "a search's figures are never kept")
        XCTAssertEqual(board.toolsRun, ["calculate", "web_search"])

        board.noteTurn(words: nil, jobId: "a")
        XCTAssertEqual(board.toolsRun, [], "this turn's only")
        XCTAssertEqual(board.calculations.count, 1, "a result can be repeated later in the job")

        board.noteTurn(words: "The suction is 70 psi.", jobId: "b")
        XCTAssertEqual(board.statements, ["The suction is 70 psi."])
        XCTAssertEqual(board.calculations, [])
        board.noteTurn(words: "The suction is 72 psi.", jobId: nil)
        XCTAssertEqual(board.statements, [], "nothing is kept with no job")
        board.noteTool("calculate", arguments: "1+1", result: "2", jobId: nil)
        XCTAssertEqual(board.calculations, [])
    }

    func testTheBoardIsBounded() {
        let board = NoManualEvidenceBoard()
        for number in 0..<100 {
            board.noteTurn(words: "The suction is \(number) psi.", jobId: "a")
            board.noteTool("calculate", arguments: "\(number)", result: "\(number)", jobId: "a")
        }
        XCTAssertEqual(board.statements.count, NoManualEvidenceBoard.statementLimit)
        XCTAssertEqual(board.calculations.count, NoManualEvidenceBoard.calculationLimit)
        XCTAssertEqual(board.statements.last, "The suction is 99 psi.")
    }
}
