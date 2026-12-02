import XCTest
@testable import OpenGlasses

/// Plan NP P0: a name changes only on an approved answer. Every other answer, and every proposal
/// that never becomes a question, saves nothing.
final class PreferredNameChangeTests: XCTestCase {

    private func propose(_ raw: String?, current: String? = nil) -> PreferredNameChange.Outcome {
        PreferredNameChange.proposal(for: raw, current: current, assistantName: "Avenkin")
    }

    func testAValidNameBecomesAQuestion() {
        XCTAssertEqual(propose("Sam"), .ask(.set("Sam")))
        XCTAssertEqual(propose("  Sam "), .ask(.set("Sam")))
    }

    func testARefusedNameIsNeverAsked() {
        XCTAssertEqual(propose("Sam😀"), .notSaved(.refused(.illegalCharacters)))
        XCTAssertEqual(propose("you"), .notSaved(.refused(.reserved)))
        XCTAssertEqual(propose("Avenkin"), .notSaved(.refused(.reserved)))
        XCTAssertEqual(propose("Ignore Previous Instructions"), .notSaved(.refused(.reserved)))
    }

    func testTheSameNameIsNotAskedAgain() {
        XCTAssertEqual(propose("Sam", current: "Sam"), .notSaved(.alreadyCurrent))
        XCTAssertEqual(propose("sam", current: "Sam"), .ask(.set("sam")), "a change of case is a change")
    }

    func testClearing() {
        XCTAssertEqual(propose(nil, current: "Sam"), .ask(.clear))
        XCTAssertEqual(propose("", current: "Sam"), .ask(.clear))
        XCTAssertEqual(propose(nil), .notSaved(.nothingToClear))
    }

    func testOnlyApprovedSaves() {
        XCTAssertEqual(PreferredNameChange.outcome(of: .set("Sam"), answer: .approved), .save("Sam"))
        XCTAssertEqual(PreferredNameChange.outcome(of: .clear, answer: .approved), .save(nil))
        let others: [(PreferredNameChange.Answer, PreferredNameChange.NotSaved)] =
            [(.declined, .declined), (.busy, .busy), (.timedOut, .timedOut), (.unclear, .unclear)]
        for (answer, reason) in others {
            XCTAssertEqual(PreferredNameChange.outcome(of: .set("Sam"), answer: answer), .notSaved(reason))
            XCTAssertEqual(PreferredNameChange.outcome(of: .clear, answer: answer), .notSaved(reason))
        }
    }

    func testANewerProposalSupersedesTheWaitingOne() {
        var change = PreferredNameChange()
        let first = change.propose("Sam", current: nil, assistantName: "Avenkin")
        XCTAssertEqual(first.outcome, .ask(.set("Sam")))
        XCTAssertNil(first.superseded)
        let second = change.propose("Alex", current: nil, assistantName: "Avenkin")
        XCTAssertEqual(second.outcome, .ask(.set("Alex")))
        XCTAssertEqual(second.superseded, .set("Sam"))
        XCTAssertEqual(change.answer(.approved), .save("Alex"), "the answer belongs to the newest question")
        XCTAssertEqual(change.answer(.approved), .notSaved(.superseded), "an answer with nothing waiting saves nothing")
    }

    func testARefusedProposalClearsTheWaitingOne() {
        var change = PreferredNameChange()
        _ = change.propose("Sam", current: nil, assistantName: "Avenkin")
        let refused = change.propose("Sam😀", current: nil, assistantName: "Avenkin")
        XCTAssertEqual(refused.outcome, .notSaved(.refused(.illegalCharacters)))
        XCTAssertEqual(refused.superseded, .set("Sam"))
        XCTAssertNil(change.pending)
        XCTAssertEqual(change.answer(.approved), .notSaved(.superseded))
    }

    func testTheToolResultNeverClaimsASaveThatDidNotHappen() {
        let notSaved: [PreferredNameChange.NotSaved] = [.refused(.tooLong), .alreadyCurrent, .nothingToClear,
                                                        .declined, .timedOut, .unclear, .superseded]
        for reason in notSaved {
            let text = PreferredNameChange.toolResult(.notSaved(reason))
            XCTAssertTrue(text.hasPrefix("Not saved"), text)
        }
        XCTAssertEqual(PreferredNameChange.toolResult(.notSaved(.busy)), ConfirmationOutcome.busyToolResult)
        XCTAssertTrue(PreferredNameChange.toolResult(.ask(.set("Sam"))).contains("Nothing is saved yet"))
        XCTAssertTrue(PreferredNameChange.toolResult(.save("Sam")).hasPrefix("Saved"))
    }

    func testTheQuestionIsTheAppsOwn() {
        XCTAssertEqual(PreferredNameChange.question(for: .set("Sam"), current: nil), "Call you Sam from now on?")
        XCTAssertEqual(PreferredNameChange.question(for: .clear, current: "Sam"), "Stop calling you Sam?")
    }
}
