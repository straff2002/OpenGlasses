import XCTest
@testable import OpenGlasses

/// Plan KR follow-up (build 808) — the page a reply cites, checked against the passages the model
/// was given that turn.
///
/// The model was given passages from several pages of a manual, the instruction on one of them,
/// and its answer was right but its `Source:` line named two other pages it had been given. The
/// manual, its pages and every sentence here are invented.
final class CitedPageCheckTests: XCTestCase {

    private static let widget = "Invented Widget Manual"
    private static let gadget = "Invented Gadget Guide"

    private func passage(_ document: String = widget, page: Int, chunk: Int, _ text: String,
                         breaks: [DocumentChunker.PageBreak] = []) -> AnswerSourceMemory.Retrieved {
        AnswerSourceMemory.Retrieved(documentId: "doc-" + document, documentName: document, chunkIndex: chunk,
                                     page: page, section: nil, text: text, pageBreaks: breaks)
    }

    private var givenThisTurn: [AnswerSourceMemory.Retrieved] {
        [
            passage(page: 14, chunk: 1, "The widget feeds the field bus. Check the terminal wiring before power is applied."),
            passage(page: 31, chunk: 2, "Display overview. The display shows the ready code while the widget is idle."),
            passage(page: 47, chunk: 3, "To change the widget link mode, hold ZEN for three seconds, choose QL42 with "
                    + "the arrow keys, then press ZEN again to store the choice."),
            passage(page: 32, chunk: 4, "Menu map. WBX opens the service menu; the ready code returns after one minute."),
        ]
    }

    private static let instruction = "Hold ZEN for three seconds, pick QL42 with the arrow keys, then press ZEN again to store it."

    // MARK: The reported shape

    func testTheInstructionsPageReplacesAnotherGivenPage() {
        let reply = Self.instruction + "\nSource: \(Self.widget), page 14; \(Self.widget), page 31"
        let result = CitedPageCheck.check(reply: reply, given: givenThisTurn)
        XCTAssertEqual(result.text, Self.instruction + "\nSource: \(Self.widget), page 47; \(Self.widget), page 31")
        XCTAssertEqual(result.corrections, [.init(title: Self.widget, from: 14, to: 47)])
        XCTAssertEqual(result.checked, 2)
        XCTAssertEqual(result.replacements.count, 1)
        XCTAssertEqual(CitationLineParser.parse(result.text).first?.page, 47, "the chip and the record read page 47")
    }

    func testACitationThatHoldsTheWordsIsLeftAlone() {
        let reply = Self.instruction + "\nSource: \(Self.widget), page 47"
        let result = CitedPageCheck.check(reply: reply, given: givenThisTurn)
        XCTAssertEqual(result.text, reply)
        XCTAssertTrue(result.corrections.isEmpty)
    }

    func testANearTieIsLeftAlone() {
        let given = [
            passage(page: 14, chunk: 1, "Hold ZEN to open the menu, then press ZEN to store the setting."),
            passage(page: 47, chunk: 2, "Hold ZEN for a moment, then press ZEN to store the choice."),
        ]
        let reply = "Hold ZEN, then press ZEN to store it.\nSource: \(Self.widget), page 14"
        XCTAssertEqual(CitedPageCheck.check(reply: reply, given: given).text, reply)
    }

    func testAnotherDocumentsPageIsNeverChosen() {
        let given = [
            passage(page: 14, chunk: 1, "The widget feeds the field bus. Check the terminal wiring before power is applied."),
            passage(page: 31, chunk: 2, "Display overview. The display shows the ready code while the widget is idle."),
            passage(Self.gadget, page: 9, chunk: 1, "Hold ZEN for three seconds, choose QL42 with the arrow keys, "
                    + "then press ZEN again to store the choice."),
        ]
        let reply = Self.instruction + "\nSource: \(Self.widget), page 14"
        let result = CitedPageCheck.check(reply: reply, given: given)
        XCTAssertEqual(result.text, reply)
        XCTAssertFalse(result.text.contains(Self.gadget))
    }

    func testAPageNeverGivenIsNeverChosen() {
        // The instruction is on page 47, but page 47 was not among the passages.
        let given = Array(givenThisTurn.filter { $0.page != 47 })
        let reply = Self.instruction + "\nSource: \(Self.widget), page 14"
        let result = CitedPageCheck.check(reply: reply, given: given)
        XCTAssertEqual(result.text, reply)
        XCTAssertFalse(result.text.contains("page 47"))
    }

    func testACitedPageThatWasNotGivenIsCorrectedToAStrongMatch() {
        let reply = Self.instruction + "\nSource: \(Self.widget), page 99"
        let result = CitedPageCheck.check(reply: reply, given: givenThisTurn)
        XCTAssertEqual(result.text, Self.instruction + "\nSource: \(Self.widget), page 47")
        XCTAssertEqual(result.corrections, [.init(title: Self.widget, from: 99, to: 47)])
    }

    func testOtherSourcesAndOtherDocumentsAreLeftAlone() {
        for source in ["safety.md", "Team learning · ready code · 2026-11-30 · approved by lead technician",
                       "\(Self.gadget), page 3", "\(Self.widget), Table 4", "\(Self.widget), pages 14\u{2013}15"] {
            let reply = Self.instruction + "\nSource: " + source
            XCTAssertEqual(CitedPageCheck.check(reply: reply, given: givenThisTurn).text, reply, source)
        }
        XCTAssertEqual(CitedPageCheck.check(reply: Self.instruction, given: givenThisTurn).text, Self.instruction)
        let nothingGiven = Self.instruction + "\nSource: \(Self.widget), page 14"
        XCTAssertEqual(CitedPageCheck.check(reply: nothingGiven, given: []).text, nothingGiven)
    }

    func testAPrintedLabelOfTheOldPageGoesWithIt() {
        let reply = Self.instruction + "\nSource: \(Self.widget), page 14 (printed 4-2)"
        XCTAssertEqual(CitedPageCheck.check(reply: reply, given: givenThisTurn).text,
                       Self.instruction + "\nSource: \(Self.widget), page 47")
    }

    func testEachSourceLineIsWeighedOnTheWordsItCovers() {
        let reply = "Check the terminal wiring before power is applied.\nSource: \(Self.widget), page 14\n\n"
            + Self.instruction + "\nSource: \(Self.widget), page 14"
        let result = CitedPageCheck.check(reply: reply, given: givenThisTurn)
        XCTAssertEqual(result.text, "Check the terminal wiring before power is applied.\nSource: \(Self.widget), page 14\n\n"
                       + Self.instruction + "\nSource: \(Self.widget), page 47")
    }

    // MARK: Passages across pages

    func testAPassageIsSplitByItsPageMarks() {
        let marked = "Bus terminal checks come first, then the torque. [page 71] To change the widget link mode, "
            + "hold ZEN for three seconds and press ZEN again to store it."
        let given = [
            passage(page: 70, chunk: 1, marked),
            passage(page: 70, chunk: 2, "Torque values are printed beside each bus terminal."),
        ]
        let reply = "Hold ZEN for three seconds, then press ZEN again to store it.\nSource: \(Self.widget), page 70"
        XCTAssertEqual(CitedPageCheck.check(reply: reply, given: given).text,
                       "Hold ZEN for three seconds, then press ZEN again to store it.\nSource: \(Self.widget), page 71")
        // The words before the mark are on page 70, and a citation of them stays.
        let before = "Check the bus terminals first, then the torque.\nSource: \(Self.widget), page 70"
        XCTAssertEqual(CitedPageCheck.check(reply: before, given: given).text, before)
    }

    func testAPassageIsSplitByItsPageBreaks() {
        let first = "Bus terminal checks come first, then the torque. "
        let text = first + "To change the widget link mode, hold ZEN for three seconds and press ZEN again to store it."
        let given = [
            passage(page: 70, chunk: 1, text, breaks: [.init(offset: 0, page: 70), .init(offset: first.count, page: 71)]),
            passage(page: 70, chunk: 2, "Torque values are printed beside each bus terminal."),
        ]
        let reply = "Hold ZEN for three seconds, then press ZEN again to store it.\nSource: \(Self.widget), page 70"
        XCTAssertEqual(CitedPageCheck.check(reply: reply, given: given).corrections,
                       [.init(title: Self.widget, from: 70, to: 71)])
    }

    func testSegmentsByMarks() {
        let found = CitedPageCheck.segments(text: "A [page 3] B [page 4 (printed 2-1)] C", page: 2, pageBreaks: [])
        XCTAssertEqual(found.map(\.page), [2, 3, 4])
        XCTAssertEqual(found.map { $0.text.trimmingCharacters(in: .whitespaces) }, ["A", "B", "C"])
        XCTAssertEqual(CitedPageCheck.segments(text: "plain", page: 7, pageBreaks: []).map(\.page), [7])
        XCTAssertTrue(CitedPageCheck.segments(text: "plain", page: nil, pageBreaks: []).isEmpty)
    }

    // MARK: What was said, and what is kept

    func testALineAlreadySaidAsWrittenIsRecognised() {
        let written = Self.instruction + "\nSource: \(Self.widget), page 14"
        let result = CitedPageCheck.check(reply: written, given: givenThisTurn)
        XCTAssertEqual(CitedPageCheck.undo(result.replacements, in: result.text), written)
        XCTAssertEqual(CitedPageCheck.apply(result.replacements, to: written), result.text)
        // The stream said the whole reply as the model wrote it: against the corrected reply that
        // reads as something else, against the reply as written it is all said.
        let said = [Self.instruction, "Source: \(Self.widget), page 14"]
        XCTAssertFalse(StreamSpeechGate.reconcile(reply: result.text, spoken: said).spokenIsPartOfReply)
        let asWritten = StreamSpeechGate.reconcile(reply: CitedPageCheck.undo(result.replacements, in: result.text), spoken: said)
        XCTAssertTrue(asWritten.spokenIsPartOfReply)
        XCTAssertEqual(asWritten.remainder, "")
    }
}

/// The wiring: what the turn was given is filed under the turn, and the session's check corrects
/// the reply it records, so "show me the page" opens the corrected page.
@MainActor
final class CitedPageCheckSessionTests: XCTestCase {

    private var tempRoot: URL!

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CitedPageCheckSessionTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func row(page: Int, chunk: Int, _ text: String) -> AnswerSourceMemory.Retrieved {
        AnswerSourceMemory.Retrieved(documentId: "doc-widget", documentName: "Invented Widget Manual", chunkIndex: chunk,
                                     page: page, section: nil, text: text)
    }

    func testPassagesAreFiledByTurn() {
        let center = ShowSourceCenter()
        center.noteTableLookup(rows: [row(page: 1, chunk: 1, "Unfiled.")], citations: [], sessionId: nil)
        XCTAssertTrue(center.passagesGiven(inTurn: nil).isEmpty, "with no turn in flight nothing is filed")
        center.enterTurn("turn-a")
        let first = row(page: 2, chunk: 2, "The ready code.")
        center.noteTableLookup(rows: [first, first], citations: [], sessionId: nil)
        XCTAssertEqual(center.passagesGiven(inTurn: "turn-a"), [first])
        center.enterTurn("turn-b")
        XCTAssertTrue(center.passagesGiven(inTurn: "turn-b").isEmpty)
        center.enterTurn("turn-a")
        XCTAssertEqual(center.passagesGiven(inTurn: "turn-a"), [first], "a turn handed back keeps what it was given")
        center.clearForAccessLoss()
        XCTAssertTrue(center.passagesGiven(inTurn: "turn-a").isEmpty)
    }

    func testTheSessionCorrectsTheReplyItRecordsAndShowMeOpensIt() {
        let service = FieldSessionService(sessionsRoot: tempRoot.appendingPathComponent("sessions"))
        service.sourceCenter = ShowSourceCenter()
        service.turnSourceID = "turn-808"
        service.sourceCenter.noteTableLookup(rows: [
            row(page: 14, chunk: 1, "The widget feeds the field bus. Check the terminal wiring before power is applied."),
            row(page: 31, chunk: 2, "Display overview. The display shows the ready code while the widget is idle."),
            row(page: 47, chunk: 3, "To change the widget link mode, hold ZEN for three seconds, choose QL42 with "
                + "the arrow keys, then press ZEN again to store the choice."),
        ], citations: [], sessionId: nil)
        var events: [String] = []
        let tap = PrivacyLog.addTap { _, line in events.append(line) }
        defer { PrivacyLog.removeTap(tap) }

        let reply = "Hold ZEN for three seconds, pick QL42 with the arrow keys, then press ZEN again to store it.\n"
            + "Source: Invented Widget Manual, page 14; Invented Widget Manual, page 31"
        let result = service.checkCitedPages(in: reply)
        XCTAssertTrue(result.text.hasSuffix("Source: Invented Widget Manual, page 47; Invented Widget Manual, page 31"),
                      result.text)
        let logged = events.filter { $0.contains("citationPageCorrected") }
        XCTAssertEqual(logged.count, 1, "\(events)")
        for line in logged {
            XCTAssertFalse(line.contains("Widget") || line.contains("ZEN") || line.contains("QL42"),
                           "counts only, never a title or a word: \(line)")
        }

        service.recordAssistantReply(result.text, sourceID: "turn-808")
        guard case .sources(let sources) = ShowSourceResolver.resolve(which: nil, document: nil,
                                                                      memory: service.sourceCenter.memory) else {
            return XCTFail("the answer's sources should resolve")
        }
        XCTAssertEqual(sources.first?.citation.page, 47, "show me the page opens the corrected page")

        // Another turn was given nothing: its reply is left as written.
        service.turnSourceID = "turn-809"
        XCTAssertEqual(service.checkCitedPages(in: reply).text, reply)
    }
}
