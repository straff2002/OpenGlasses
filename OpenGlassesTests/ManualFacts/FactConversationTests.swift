import XCTest
@testable import OpenGlasses

/// Plan MV P1: what a model's arguments may do to a lookup, and a question asked back across turns.
final class FactConversationTests: XCTestCase {

    private var set: ManualFactSet!

    override func setUpWithError() throws {
        try super.setUpWithError()
        set = try ManualFactSupport.lennox()
    }

    override func tearDown() {
        set = nil
        super.tearDown()
    }

    private func ground(_ what: String?, _ condition: String?, _ turn: String) -> FactGrounding.Arguments? {
        FactGrounding.arguments(what: what, condition: condition, turn: turn, vocabulary: set.vocabulary,
                                models: set.models)
    }

    // MARK: - Arguments

    func testAnArgumentAddsNothingTheTurnDoesNotSay() {
        XCTAssertEqual(ground("manifold pressure", "low fire, natural gas", "what's the manifold on low fire"),
                       .init(what: "manifold pressure", condition: nil))
        XCTAssertEqual(ground("manifold pressure", "low fire", "what should it be"), .init())
        XCTAssertEqual(ground("E223", nil, "what does that code mean"), .init())
        XCTAssertEqual(ground("manifold pressure for the 090XV60C", nil, "what's the manifold"),
                       .init(what: "manifold pressure", condition: nil))
        XCTAssertEqual(ground(nil, nil, "what's the manifold"), .init())
        XCTAssertEqual(ground("  ", "", "what's the manifold"), .init())
    }

    func testAnArgumentCanMakePlainWhatWasSaid() {
        XCTAssertEqual(ground("manifold", "low", "what's the manifold on low")?.condition, "low fire")
    }

    func testAnArgumentThatDisagreesStopsTheLookup() {
        XCTAssertNil(ground("line pressure", nil, "what's the manifold"))
        XCTAssertNil(ground("manifold pressure", "high fire", "what's the manifold on low fire"))
        XCTAssertNil(ground("manifold pressure", "LP", "what's the manifold on natural gas"))
        XCTAssertNil(ground("manifold pressure", "high", "what's the manifold on low"))
    }

    // MARK: - A lookup

    private let job = FactConversation.Place(job: "a", book: "b", unit: "090XV60C")

    private func outcome(_ conversation: inout FactConversation, what: String? = nil, condition: String? = nil,
                         _ said: String, turn: Int?, at place: FactConversation.Place? = nil,
                         on model: String? = "090XV60C") throws -> FactResolver.Outcome {
        conversation.resolve(what: what, condition: condition, said: said, turn: turn, place: place ?? job,
                             equipment: try model.map(ManualFactSupport.lennoxUnit), in: set)
    }

    private func printed(_ outcome: FactResolver.Outcome) -> String? {
        if case .fact(let fact, _) = outcome { return fact.printed }
        return nil
    }

    private func isQuestion(_ outcome: FactResolver.Outcome) -> Bool {
        if case .question = outcome { return true }
        return false
    }

    /// The main risk: a model that fills in the fuel nobody said.
    func testAConditionOnlyTheModelGaveIsAskedFor() throws {
        for condition in ["natural gas", "low fire, natural gas", "LP", "low fire LP"] {
            var conversation = FactConversation()
            let found = try outcome(&conversation, what: "manifold pressure", condition: condition,
                                    "what's the manifold on low fire", turn: 1)
            XCTAssertEqual(found, .question(.init(parts: [.condition("fuel", values: ["natural gas", "LP"])])), condition)
        }
        var conversation = FactConversation()
        XCTAssertEqual(try outcome(&conversation, what: "manifold pressure", condition: "low fire, natural gas",
                                   "what should it be", turn: 1), .nothing(.noQuantity))
    }

    func testTheNextTurnAnswersTheQuestion() throws {
        var conversation = FactConversation()
        XCTAssertTrue(isQuestion(try outcome(&conversation, "low fire manifold", turn: 4)))
        XCTAssertTrue(conversation.isWaiting)
        XCTAssertEqual(printed(try outcome(&conversation, "natural gas", turn: 5)), "0.30 \u{2013} 0.85")
        XCTAssertFalse(conversation.isWaiting)
        // Answered, so the same words a turn later name nothing.
        XCTAssertEqual(try outcome(&conversation, "natural gas", turn: 6), .nothing(.noQuantity))
    }

    func testTwoThingsCanBeAnsweredOneTurnEach() throws {
        var conversation = FactConversation()
        XCTAssertTrue(isQuestion(try outcome(&conversation, "manifold pressure", turn: 1, on: "070XV36B")))
        XCTAssertTrue(isQuestion(try outcome(&conversation, "low fire", turn: 2, on: "070XV36B")))
        XCTAssertEqual(printed(try outcome(&conversation, "propane", turn: 3, on: "070XV36B")), "1.2 \u{2013} 2.8")
    }

    func testAQuestionWaitsForTheVeryNextTurnOnly() throws {
        for later in [4, 6, 7, 3, nil] as [Int?] {
            var conversation = FactConversation()
            XCTAssertTrue(isQuestion(try outcome(&conversation, "low fire manifold", turn: 4)))
            XCTAssertEqual(try outcome(&conversation, "natural gas", turn: later), .nothing(.noQuantity), "\(later ?? 0)")
            XCTAssertFalse(conversation.isWaiting)
        }
        var unnumbered = FactConversation()
        XCTAssertTrue(isQuestion(try outcome(&unnumbered, "low fire manifold", turn: nil)))
        XCTAssertFalse(unnumbered.isWaiting, "with no turn number nothing is carried over")
    }

    func testAJobABookOrAUnitThatChangedStartsAfresh() throws {
        let places: [FactConversation.Place] = [
            .init(job: "other", book: "b", unit: "090XV60C"), .init(job: "a", book: "edited", unit: "090XV60C"),
            .init(job: "a", book: "b", unit: "070XV36B"), .init(job: "a", book: "b", unit: nil),
        ]
        for place in places {
            var conversation = FactConversation()
            XCTAssertTrue(isQuestion(try outcome(&conversation, "low fire manifold", turn: 4)))
            XCTAssertEqual(try outcome(&conversation, "natural gas", turn: 5, at: place), .nothing(.noQuantity))
        }
        // The unit being set is often the answer to "Which model is it?".
        var conversation = FactConversation()
        XCTAssertTrue(isQuestion(try outcome(&conversation, "low fire manifold on natural gas", turn: 1,
                                             at: .init(job: "a", book: "b", unit: nil), on: nil)))
        XCTAssertEqual(printed(try outcome(&conversation, "090XV60C", turn: 2)), "0.30 \u{2013} 0.85")
    }

    /// The unit the answer is for is the one on the job when it's answered.
    func testTheAnswerIsForTheUnitNow() throws {
        var conversation = FactConversation()
        _ = try outcome(&conversation, "low fire manifold", turn: 1, at: .init(job: "a", book: "b", unit: nil), on: nil)
        XCTAssertEqual(printed(try outcome(&conversation, "natural gas", turn: 2,
                                           at: .init(job: "a", book: "b", unit: "070XV36B"), on: "070XV36B")),
                       "0.40 \u{2013} 0.95")
    }

    func testATurnThatIsNotAnAnswerIsItsOwn() throws {
        var conversation = FactConversation()
        _ = try outcome(&conversation, "low fire manifold", turn: 1)
        XCTAssertEqual(try outcome(&conversation, "okay", turn: 2), .nothing(.noQuantity))
        XCTAssertFalse(conversation.isWaiting)
        _ = try outcome(&conversation, "low fire manifold", turn: 3)
        XCTAssertEqual(printed(try outcome(&conversation, "gas line pressure for natural gas", turn: 4)), "4.5 \u{2013} 10.5")
        _ = try outcome(&conversation, "low fire manifold", turn: 5)
        XCTAssertEqual(try outcome(&conversation, "is natural gas heavier than air", turn: 6), .nothing(.unknownWords))
    }

    func testForgetting() throws {
        var conversation = FactConversation()
        _ = try outcome(&conversation, "low fire manifold", turn: 1)
        conversation.forget()
        XCTAssertEqual(try outcome(&conversation, "natural gas", turn: 2), .nothing(.noQuantity))
    }

    /// The 090XV60C's low fire row and the other models', both ways, on natural gas.
    func testTheLowFireRowIsTheUnitsOwnBothWays() throws {
        for (model, value) in [("090XV60C", "0.30 \u{2013} 0.85"), ("070XV36B", "0.40 \u{2013} 0.95")] {
            var conversation = FactConversation()
            XCTAssertEqual(printed(try outcome(&conversation, what: "manifold pressure", condition: "low fire, natural gas",
                                               "what's the manifold on low fire, natural gas", turn: 1,
                                               at: .init(job: "a", book: "b", unit: model), on: model)), value)
        }
    }
}
