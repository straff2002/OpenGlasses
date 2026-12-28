import XCTest
@testable import OpenGlasses

/// Tests for what the repeat rule may never swallow (Plan PA P1): a person, a hazard or something
/// in the way that newly appears in a scene already described. The other half matters as much: the
/// same rephrasings that were suppressed before must still be.
final class NarrationMustSayTests: XCTestCase {

    private let kitchen = "A kitchen with a table and two chairs."
    private let kitchenWithPerson = "A kitchen with a table and a person by the sink."
    private let corridor = "A long corridor with doors on both sides."

    /// A gate whose wearer has heard `lines`, in order.
    private func gate(heard lines: String...) -> NarrationGate {
        var gate = NarrationGate()
        for line in lines {
            _ = gate.evaluateSpeech(line)
            gate.noteSpoken(line)
        }
        return gate
    }

    // MARK: - The lines that were not said

    /// Each scores as a repeat, so the overlap rule alone drops it.
    func testANewPersonHazardOrObstacleIsSaidDespiteTheRepeatRule() {
        let additions = [
            (kitchen, kitchenWithPerson),
            (kitchen, "A kitchen with a table, and a chair on the floor in your way."),
            (corridor, "A long corridor with doors on both sides and a wet floor."),
            (corridor, "A long corridor with doors on both sides and stairs going down."),
        ]
        for (heard, next) in additions {
            XCTAssertGreaterThanOrEqual(NarrationGate.similarity(heard, next), NarrationGateRules().sameSceneSimilarity,
                                        "Fixture no longer reads as a repeat: \(next)")
            var gate = gate(heard: heard)
            XCTAssertTrue(gate.evaluateSpeech(next).isSpeak, "Not said: \(next)")
        }
    }

    func testAnAddedPieceOfFurnitureIsStillARepeat() {
        var gate = gate(heard: kitchen)
        XCTAssertFalse(gate.evaluateSpeech("A kitchen with a table, two chairs and a lamp.").isSpeak)
        XCTAssertFalse(gate.evaluateSpeech("A kitchen with a table, two chairs and a glass door.").isSpeak)
    }

    // MARK: - Said once while it stays true

    func testAHeardPersonIsNotAnnouncedOnEveryRephrase() {
        var gate = gate(heard: kitchen, kitchenWithPerson)
        XCTAssertFalse(gate.evaluateSpeech("A person stands by the sink in a kitchen with a table.").isSpeak)
        XCTAssertFalse(gate.evaluateSpeech("A man by the sink in a kitchen with a table.").isSpeak)
    }

    func testSomebodyWhoLeavesAndComesBackIsSaidAgain() {
        var gate = gate(heard: kitchen, kitchenWithPerson)
        XCTAssertFalse(gate.evaluateSpeech(kitchen).isSpeak, "Nobody there is not news")
        XCTAssertTrue(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
    }

    /// Steps don't move, so one description without them is the model leaving them out.
    func testAStillHazardLeftOutOnceIsNotSaidAgain() {
        let steps = "A long corridor with doors on both sides and stairs going down."
        var once = gate(heard: corridor, steps)
        XCTAssertFalse(once.evaluateSpeech(corridor).isSpeak)
        XCTAssertFalse(once.evaluateSpeech(steps).isSpeak)

        var twice = gate(heard: corridor, steps)
        XCTAssertFalse(twice.evaluateSpeech(corridor).isSpeak)
        XCTAssertFalse(twice.evaluateSpeech(corridor).isSpeak)
        XCTAssertTrue(twice.evaluateSpeech(steps).isSpeak)
    }

    func testAPersonNobodyHeardAboutIsStillOwed() {
        var gate = gate(heard: kitchen)
        XCTAssertTrue(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
        // The line was allowed and then dropped before it played: no `noteSpoken`.
        XCTAssertTrue(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
    }

    func testAPersonInAWaitingLineIsNotQueuedTwice() {
        var gate = gate(heard: kitchen)
        XCTAssertFalse(gate.evaluateSpeech("A person by the sink in a kitchen with a table.",
                                           pending: kitchenWithPerson).isSpeak)
    }

    /// What was heard in the last place says nothing about this one.
    func testANewSceneStartsAfresh() {
        let office = "An office with a desk, a computer and a bookcase."
        var gate = gate(heard: kitchen, kitchenWithPerson, office)
        XCTAssertTrue(gate.evaluateSpeech("An office with a desk, a computer and a person.").isSpeak)
    }

    func testResetForgetsWhatWasHeard() {
        var gate = gate(heard: kitchen, kitchenWithPerson)
        gate.reset()
        gate.noteSpoken(kitchen)
        XCTAssertTrue(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
    }

    // MARK: - One person, several people

    func testASecondPersonIsNews() {
        var gate = gate(heard: kitchenWithPerson)
        XCTAssertTrue(gate.evaluateSpeech("A kitchen with a table and two people by the sink.").isSpeak)
    }

    /// One of two left. Whoever is still there has been said.
    func testOnePersonAfterSeveralIsNotNews() {
        var gate = gate(heard: "A kitchen with a table and two people by the sink.")
        XCTAssertFalse(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
        XCTAssertFalse(gate.evaluateSpeech(kitchenWithPerson).isSpeak)
    }

    // MARK: - Reading a line

    func testReadsPeople() {
        XCTAssertEqual(NarrationMustSay.concerns(in: "Someone is at the counter."), [.person])
        XCTAssertEqual(NarrationMustSay.concerns(in: "A man and a woman at the counter."), [.people])
        XCTAssertEqual(NarrationMustSay.concerns(in: "Three people at the counter."), [.people])
        XCTAssertEqual(NarrationMustSay.concerns(in: "A mandolin on the wall."), [], "Whole words only")
    }

    func testReadsHazardsByKind() {
        XCTAssertEqual(NarrationMustSay.concerns(in: "A staircase."), NarrationMustSay.concerns(in: "Some steps."))
        XCTAssertNotEqual(NarrationMustSay.concerns(in: "A bus."), NarrationMustSay.concerns(in: "A car."))
        XCTAssertEqual(NarrationMustSay.concerns(in: "A sharp drop-off ahead."), [.hazard(.edge)])
    }

    func testADeniedThingIsNotNamed() {
        XCTAssertEqual(NarrationMustSay.concerns(in: "A hall with no steps."), [])
        XCTAssertEqual(NarrationMustSay.concerns(in: "There aren't any people."), [])
        XCTAssertEqual(NarrationMustSay.concerns(in: "Nothing special, no boxes on the floor."), [])
        XCTAssertEqual(NarrationMustSay.concerns(in: "There are no chairs, a man is standing."), [.person],
                       "A negation reaches no further than its own phrase")
    }

    func testReadsWhatIsInTheWay() {
        XCTAssertEqual(NarrationMustSay.concerns(in: "A table and a box on the floor."), [.inTheWay(["box"])])
        XCTAssertEqual(NarrationMustSay.concerns(in: "A bag is blocking the hallway."), [.inTheWay(["bag"])])
        XCTAssertEqual(NarrationMustSay.concerns(in: "A box on the shelf."), [])
    }

    func testADifferentThingInTheWayIsNews() {
        var gate = gate(heard: "A hall with a mirror, a coat rack and a large box on the floor.")
        XCTAssertFalse(gate.evaluateSpeech("A hall with a mirror, a coat rack and a box on the ground.").isSpeak)
        XCTAssertTrue(gate.evaluateSpeech("A hall with a mirror, a coat rack and a large bag on the floor.").isSpeak)
    }

    /// The reply guard's hazard words and these are separate lists on purpose, but a word added
    /// there has to be decided on here too.
    func testEveryHazardWordTheReplyGuardKnowsIsDecidedOnHere() {
        let known = NarrationMustSay.Hazard.allCases.reduce(into: Set<String>()) { $0.formUnion($1.words) }
        XCTAssertEqual(BlindReplyGuard.hazardWords.subtracting(known), NarrationMustSay.everydayWords)
        XCTAssertTrue(known.isDisjoint(with: NarrationMustSay.everydayWords))
    }

    func testNoWordBelongsToTwoHazards() {
        let all = NarrationMustSay.Hazard.allCases.flatMap { Array($0.words) }
        XCTAssertEqual(all.count, Set(all).count)
    }

    // MARK: - Grounding

    /// A line that is said has to be held, or the model is never told the wearer heard it.
    func testAnAddedPersonIsRecordedAsGrounding() {
        var context = NarrationContext()
        context.record(kitchen, at: 0, spoken: true)
        XCTAssertEqual(context.record(kitchenWithPerson, at: 10, spoken: false), .recorded)
        XCTAssertEqual(context.latest?.description, kitchenWithPerson)
    }
}
