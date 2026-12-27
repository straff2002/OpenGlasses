import XCTest
@testable import OpenGlasses

/// Plan NY P6: a symptom with nothing to search by asks one question, or offers the matching
/// procedure, before the manuals are searched. The pure classifier, the once-only rule, the block
/// the model is given and the switch. Every turn, model, code and procedure here is invented.
final class SymptomClarifierTests: XCTestCase {

    private func decide(_ turn: String, unit: Bool = true,
                        procedures: [SymptomClarifier.ProcedureEntry] = []) -> SymptomClarifier.Decision {
        SymptomClarifier.decide(turn: turn, unitKnown: unit, procedures: procedures)
    }

    // MARK: - A symptom with nothing to search by asks

    func testASymptomNamingNothingAsks() {
        for turn in [
            "it isn't cooling at all",
            "customer says the unit won't start",
            "the freezer side is warm but the fridge is fine",
            "there's water all over the floor, where do I start",
            "it's making a loud noise",
            "the whole thing keeps tripping",
            "nothing comes out when you press it",
            "it's not heating properly, what should I check first",
            "it smells funny",
            "the house isn't warm enough",
        ] {
            XCTAssertTrue(decide(turn).isClarifying, turn)
        }
    }

    func testAPartCodeModelOrReadingIsSearchedAsBefore() {
        for turn in [
            "the condenser fan isn't running",
            "the blower motor is making a loud noise",
            "frost all over the evaporator coil",
            "water leaking from the drain pan",
            "it's not cooling and showing E7",
            "the ZX4410 isn't cooling",
            "it isn't cooling, supply air is 68",
            "the igniter glows but it won't light",
            "no ice coming out",
        ] {
            XCTAssertEqual(decide(turn), .search, turn)
        }
    }

    func testANonSymptomQuestionIsSearched() {
        for turn in [
            "what temperature should the freezer be set to",
            "how do I reverse the doors",
            "what's the torque for the blower wheel set screw",
            "show me the wiring diagram",
            "how loud is it in decibels",
            "",
        ] {
            XCTAssertEqual(decide(turn), .search, turn)
        }
    }

    func testAPageRequestIsNeverClarified() {
        XCTAssertEqual(decide("it isn't cooling, show me the page for that"), .search)
    }

    // MARK: - The job's unit

    func testAKnownUnitIsNeverAReasonToAsk() {
        // With a unit on the job, a part named is searched with no model in the words.
        XCTAssertEqual(decide("the condenser fan isn't running", unit: true), .search)
        XCTAssertEqual(decide("the condenser fan isn't running", unit: false), .search,
                       "a missing model alone never asks")
        // And the question never asks for the model the job already has.
        XCTAssertEqual(decide("it isn't cooling", unit: true), .ask(.init(asksForModel: false, asksForCode: false)))
        XCTAssertEqual(decide("it isn't cooling", unit: false), .ask(.init(asksForModel: true, asksForCode: false)))
    }

    func testACodeMentionedWithoutItsValueAsksForTheCode() {
        XCTAssertEqual(decide("it's not working and there's an error code flashing"),
                       .ask(.init(asksForModel: false, asksForCode: true)))
        XCTAssertEqual(decide("it's not working and the display shows code 7"), .search, "the code is given")
    }

    func testFoodIsNotAPart() {
        XCTAssertTrue(decide("the freezer is warm and the ice cream has gone soft").isClarifying)
    }

    // MARK: - The matching procedure

    func testOneProcedureWhoseTitleCarriesTheSymptomIsOffered() {
        let procedures = [
            SymptomClarifier.ProcedureEntry(id: "leak_hunt", title: "Coolant Leak Hunt"),
            SymptomClarifier.ProcedureEntry(id: "startup", title: "Seasonal Start-up"),
        ]
        XCTAssertEqual(decide("it's leaking", procedures: procedures), .procedure(id: "leak_hunt", title: "Coolant Leak Hunt"))
        XCTAssertEqual(decide("it isn't cooling", procedures: procedures), .ask(.init(asksForModel: false, asksForCode: false)),
                       "no title carries the symptom")
    }

    func testTwoMatchingProceduresAreAQuestionNotAGuess() {
        let procedures = [
            SymptomClarifier.ProcedureEntry(id: "a", title: "Leak Search, Indoor"),
            SymptomClarifier.ProcedureEntry(id: "b", title: "Leak Search, Outdoor"),
        ]
        XCTAssertEqual(decide("it's leaking", procedures: procedures), .ask(.init(asksForModel: false, asksForCode: false)))
    }

    func testAProcedureIsNeverOfferedForATurnThatNamesAPart() {
        let procedures = [SymptomClarifier.ProcedureEntry(id: "leak_hunt", title: "Coolant Leak Hunt")]
        XCTAssertEqual(decide("the drain pan is leaking", procedures: procedures), .search)
    }

    // MARK: - One question, not a loop

    func testTheTurnAfterAQuestionIsSearched() {
        let ask = SymptomClarifier.Decision.ask(.init(asksForModel: false, asksForCode: false))
        let first = SymptomClarifier.asks(ask, askedOn: nil, thisTurn: "t1")
        XCTAssertTrue(first.ask)
        XCTAssertEqual(first.hold, "t1")
        let rebuild = SymptomClarifier.asks(ask, askedOn: first.hold, thisTurn: "t1")
        XCTAssertTrue(rebuild.ask, "a tool round's rebuild of the same turn asks again")
        let answer = SymptomClarifier.asks(ask, askedOn: first.hold, thisTurn: "t2")
        XCTAssertFalse(answer.ask, "the answer is searched whatever it says")
        XCTAssertNil(answer.hold)
        XCTAssertTrue(SymptomClarifier.asks(ask, askedOn: answer.hold, thisTurn: "t3").ask, "a later symptom may ask again")
        XCTAssertEqual(SymptomClarifier.asks(.search, askedOn: "t1", thisTurn: "t2").ask, false)
    }

    // MARK: - What the model is told

    func testTheBlockAsksOneQuestionAndOnlyForWhatIsMissing() throws {
        let withUnit = try XCTUnwrap(FieldSessionService.symptomClarificationBlock(.ask(.init(asksForModel: false, asksForCode: false))))
        XCTAssertTrue(withUnit.contains("Ask one short question"))
        XCTAssertFalse(withUnit.contains("nameplate"), "the job's unit is not asked for")
        let noUnit = try XCTUnwrap(FieldSessionService.symptomClarificationBlock(.ask(.init(asksForModel: true, asksForCode: true))))
        XCTAssertTrue(noUnit.contains("nameplate"))
        XCTAssertTrue(noUnit.contains("fault code exactly"))
        let procedure = try XCTUnwrap(FieldSessionService.symptomClarificationBlock(.procedure(id: "leak_hunt", title: "Coolant Leak Hunt")))
        XCTAssertTrue(procedure.contains("procedure_runner"))
        XCTAssertTrue(procedure.contains("leak_hunt"))
        XCTAssertNil(FieldSessionService.symptomClarificationBlock(.search))
    }

    // MARK: - The switch

    @MainActor
    func testOnByDefaultAndOffChangesNothing() {
        let key = "manualSymptomClarify"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(Config.manualSymptomClarify)
        UserDefaults.standard.set(false, forKey: key)
        let service = FieldSessionService(sessionsRoot: FileManager.default.temporaryDirectory
            .appendingPathComponent("symptom-\(UUID().uuidString)", isDirectory: true))
        XCTAssertNil(service.symptomClarification(turn: "it isn't cooling at all"), "off: searched as before")
        UserDefaults.standard.removeObject(forKey: key)
        service.turnSourceID = "turn-1"
        XCTAssertNotNil(service.symptomClarification(turn: "it isn't cooling at all"))
        XCTAssertNotNil(service.symptomClarification(turn: "it isn't cooling at all"), "the same turn rebuilt asks again")
        service.turnSourceID = "turn-2"
        XCTAssertNil(service.symptomClarification(turn: "it's just not cold"), "the answer is searched, symptom or not")
        service.turnSourceID = "turn-3"
        XCTAssertNil(service.symptomClarification(turn: "the condenser fan isn't running"))
        service.turnSourceID = "turn-4"
        XCTAssertNotNil(service.symptomClarification(turn: "it's leaking everywhere"), "a later symptom may ask again")
        service.turnSourceID = nil
    }
}
