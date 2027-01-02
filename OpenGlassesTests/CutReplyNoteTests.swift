import XCTest
@testable import OpenGlasses

/// What the model is told about a reply the wearer cut off.
final class CutReplyNoteTests: XCTestCase {

    private let cut = ReplyHeard(before: "The first is red.", playing: "The second is blue.", fraction: 0, after: "")
    private let asked: [[String: Any]] = [["role": "user", "content": "which ones?"]]

    private func last(_ history: [[String: Any]]) -> String {
        history.last?["content"] as? String ?? ""
    }

    private func roles(_ history: [[String: Any]]) -> [String] { history.compactMap { $0["role"] as? String } }

    func testAFinishedReplyStaysWholeAndSaysHowFarItWasHeard() {
        let history = asked + [["role": "assistant", "content": "The first is red. The second is blue."]]
        let noted = CutReplyNote.noting(cut, in: history)
        XCTAssertEqual(roles(noted), ["user", "assistant"])
        XCTAssertTrue(last(noted).hasPrefix("The first is red. The second is blue."))
        XCTAssertTrue(last(noted).contains("as far as \"The first is red.\""))
    }

    func testAReplyHeardToItsEndHasNoNote() {
        let whole = ReplyHeard("All of it.", fraction: 1)
        XCTAssertNil(CutReplyNote.modelNote(whole))
        let history = asked + [["role": "assistant", "content": "All of it."]]
        XCTAssertEqual(last(CutReplyNote.noting(whole, in: history)), "All of it.")
    }

    func testAReplyStoppedBeforeItsFirstWordSaysSo() {
        XCTAssertEqual(CutReplyNote.modelNote(ReplyHeard("All of it.", fraction: 0))?.contains("before hearing any"), true)
    }

    func testALongReplyIsQuotedFromItsEnd() {
        let heard = (1...60).map { "word\($0)" }.joined(separator: " ")
        let quote = CutReplyNote.quote(heard)
        XCTAssertTrue(quote.hasPrefix("…word"))
        XCTAssertTrue(quote.hasSuffix("word60"))
        XCTAssertLessThanOrEqual(quote.count, CutReplyNote.quoteLength + 1)
    }

    /// A cancelled request takes its question back out of the history.
    func testAReplyCutWhileItWasWrittenPutsTheQuestionBack() {
        let history = CutReplyNote.adding(cut, question: "which ones?", to: [])
        XCTAssertEqual(roles(history), ["user", "assistant"])
        XCTAssertEqual(history.first?["content"] as? String, "which ones?")
        XCTAssertEqual(last(history), "The first is red.\n\n" + CutReplyNote.unfinishedNote)
    }

    func testAQuestionStillThereIsNotAskedTwice() {
        XCTAssertEqual(roles(CutReplyNote.adding(cut, question: "which ones?", to: asked)), ["user", "assistant"])
        let result: [[String: Any]] = asked + [
            ["role": "assistant", "content": [["type": "tool_use", "id": "a", "name": "list", "input": [:]]]],
            ["role": "user", "content": [["type": "tool_result", "tool_use_id": "a", "content": "red, blue"]]],
        ]
        XCTAssertEqual(roles(CutReplyNote.adding(cut, question: "which ones?", to: result)),
                       ["user", "assistant", "user", "assistant"])
    }

    /// Nothing may come between a tool call and its result.
    func testACallWaitingForItsResultIsLeftAlone() {
        let calls: [[String: Any]] = [
            ["role": "assistant", "content": [["type": "tool_use", "id": "a", "name": "list", "input": [:]]]],
            ["role": "assistant", "content": "", "tool_calls": [["id": "a"]]],
        ]
        for call in calls {
            XCTAssertEqual(CutReplyNote.adding(cut, question: "which ones?", to: asked + [call]).count, 2)
        }
    }

    /// The reply was saved a moment before the cancellation reached it.
    func testAReplySavedAfterAllIsNotedRatherThanSaidTwice() {
        let history = asked + [["role": "assistant", "content": "**The first** is red. The second is blue."]]
        let noted = CutReplyNote.adding(cut, question: "which ones?", to: history)
        XCTAssertEqual(roles(noted), ["user", "assistant"])
        XCTAssertTrue(last(noted).contains("have not heard the rest"))
    }

    func testAnEarlierReplyIsNotMistakenForThisOne() {
        let history = asked + [["role": "assistant", "content": "Something else."]]
        XCTAssertEqual(roles(CutReplyNote.adding(cut, question: "and now?", to: history)),
                       ["user", "assistant", "user", "assistant"])
    }
}
