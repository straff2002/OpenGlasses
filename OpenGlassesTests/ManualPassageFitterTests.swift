import XCTest
@testable import OpenGlasses

/// Which manual passages a small model is given, and where one may be cut (Plan MP P0).
final class ManualPassageFitterTests: XCTestCase {

    private typealias Passage = ManualPassageFitter.Passage

    /// One token a word, and one for each passage's label.
    private func words(_ passages: [Passage]) -> Int {
        passages.reduce(0) { $0 + 1 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    private func fitted(_ passages: [Passage], _ budget: Int) -> ManualPassageFitter.Fit {
        ManualPassageFitter.fit(passages, budget: budget, count: words)
    }

    /// `text` up to each place it may be cut.
    private func cuts(_ text: String) -> [String] {
        ManualPassageFitter.sentenceEnds(in: text).map { String(text[..<$0]) }
    }

    // MARK: - What is kept

    func testEverythingThatFitsIsKeptWholeAndInOrder() {
        let passages = [Passage(id: "p1", text: "One two."), Passage(id: "p2", text: "Three four.")]
        let fit = fitted(passages, 6)
        XCTAssertEqual(fit.passages, passages)
        XCTAssertEqual(fit.tokens, 6)
        XCTAssertTrue(fit.isComplete)
    }

    func testTheFirstThatDoesNotFitIsCutAtASentenceAndTheRestAreDropped() {
        let fit = fitted([Passage(id: "p1", text: "One two."),
                       Passage(id: "p2", text: "Three four. Five six. Seven eight nine."),
                       Passage(id: "p3", text: "Ten.")], 9)
        XCTAssertEqual(fit.passages.map(\.text), ["One two.", "Three four. Five six. \u{2026}"])
        XCTAssertEqual(fit.cutID, "p2")
        XCTAssertEqual(fit.droppedIDs, ["p3"])
        XCTAssertEqual(fit.tokens, 9, "the ellipsis is counted")
        XCTAssertFalse(fit.isComplete)
    }

    func testAShorterPassageNeverTakesABetterOnesPlace() {
        let fit = fitted([Passage(id: "p1", text: "One sentence that is far too long to fit here."),
                       Passage(id: "p2", text: "Short.")], 5)
        XCTAssertEqual(fit, .init(passages: [], cutID: nil, droppedIDs: ["p1", "p2"], tokens: 0))
    }

    func testAPassageKeptWholeIsNeverCut() {
        let fit = fitted([Passage(id: "p1", text: "One two."),
                       Passage(id: "row", text: "Three four. Five six.", keepsWhole: true),
                       Passage(id: "p3", text: "Seven.")], 7)
        XCTAssertEqual(fit.passages.map(\.id), ["p1"])
        XCTAssertNil(fit.cutID)
        XCTAssertEqual(fit.droppedIDs, ["row", "p3"])
        XCTAssertEqual(fit.tokens, 3)
    }

    func testNoPassagesAndNoRoom() {
        XCTAssertTrue(fitted([], 10).isComplete)
        XCTAssertEqual(fitted([], 10).tokens, 0)
        XCTAssertEqual(fitted([Passage(id: "p1", text: "One. Two.")], 0).droppedIDs, ["p1"])
    }

    /// Two passages can take more together than the sum of their own counts, so the sum can't be
    /// what is checked against the budget.
    func testPassagesAreCountedTogether() {
        let passages = [Passage(id: "p1", text: "One."), Passage(id: "p2", text: "Two.")]
        let fit = ManualPassageFitter.fit(passages, budget: 7) { $0.count * $0.count * 2 }
        XCTAssertEqual(fit.passages.map(\.id), ["p1"], "2 each, but 8 together")
        XCTAssertEqual(fit.tokens, 2)
    }

    func testACounterThatFailsStopsTheFit() {
        struct Failed: Error {}
        XCTAssertThrowsError(try ManualPassageFitter.fit([Passage(id: "p1", text: "One.")], budget: 7) { _ in throw Failed() })
    }

    // MARK: - Where one may be cut

    func testSentencesEndBeforeACapital() {
        XCTAssertEqual(cuts("Turn it off. Wait! Is it out? (See below.) Then go on."),
                       ["Turn it off.", "Turn it off. Wait!", "Turn it off. Wait! Is it out?",
                        "Turn it off. Wait! Is it out? (See below.)"])
        XCTAssertEqual(cuts("Turn it off.\nWait five minutes."), ["Turn it off."])
        XCTAssertEqual(cuts("断开电源。等待五分钟。"), ["断开电源。"])
    }

    func testAShortFormANumberOrALineBreakIsNotTheEnd() {
        for text in ["The drop is 0.5 in. Maximum at full rate.", "Set to 3.5 in. w.c. Natural gas only.",
                     "Use a No. 4 screw", "See Fig. A for the tap.", "Between 0.40 and 0.95",
                     "Check the pressure at\nHigh fire only", "Fit kit no. A12 first", "one. two. three."] {
            XCTAssertEqual(cuts(text), [], text)
        }
    }

    func testATableIsNeverCut() {
        let table = "| Code | Action |\n|---|---|\n| E1 | Check voltage. Reset it. |\n| E2 | Call. Wait. |"
        XCTAssertEqual(cuts(table), [])
        XCTAssertEqual(cuts("Read this first. Then look.\n" + table + "\nAfter it. The end."),
                       ["Read this first.", "Read this first. Then look.\n" + table + "\nAfter it."])
        XCTAssertEqual(cuts("Before it.\n| A | B |"), [], "its last line may be the table's title")
    }

    /// What is left of a cut passage is still read by the check that decides what may be said.
    func testAReadingFromWhatWasCutOffIsDeclined() {
        let text = "Low fire is 0.40 in. w.c. on the tap, as printed. High fire is 3.0 in. w.c. on the tap, as printed."
        let fit = fitted([Passage(id: "p1", text: text)], 13)
        XCTAssertEqual(fit.cutID, "p1")
        let given = Dictionary(uniqueKeysWithValues: fit.passages.map { ($0.id, $0.text) })
        func reading(_ value: String, _ quote: String) -> ManualReading {
            ManualReading(found: true, answer: value, passage: "p1", quote: quote)
        }
        XCTAssertTrue(ManualReadingCheck.check(reading("0.40 in. w.c.", "Low fire is 0.40 in. w.c."), passages: given).isAccepted)
        XCTAssertFalse(ManualReadingCheck.check(reading("3.0 in. w.c.", "High fire is 3.0 in. w.c."), passages: given).isAccepted)
    }
}
