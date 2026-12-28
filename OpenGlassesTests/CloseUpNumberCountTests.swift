import XCTest
@testable import OpenGlasses

/// Numbers read from a close-up photo are compared with the phone's reading and only counted.
final class CloseUpNumberCountTests: XCTestCase {

    private func evidence(_ text: String, _ source: ReadingEvidence.Source = .closeUpCount) throws -> ReadingEvidence {
        try XCTUnwrap(ReadingEvidence(text: text, source: source))
    }

    func testAnUnmatchedDoseIsCountedAndStillSaid() throws {
        let shown = try evidence("Ibuprofen 200 mg tablets")
        for surface in [BlindReplyGuard.Surface.live, .direct] {
            var screen = BlindReplyScreen(surface: surface, scope: .init(phrases: true, numbers: true))
            let item = screen.screen("The box says 400 mg.", evidence: shown)
            XCTAssertEqual(item.result.findings.map(\.flag), [.closeUpNumberUnmatched])
            XCTAssertEqual(item.action, .count)
            XCTAssertEqual(item.output, ["The box says 400 mg."])
        }
    }

    func testAMatchedDoseIsCounted() throws {
        let result = BlindReplyCheck.check(.init(sentence: "The box says 200 mg.",
                                                 evidence: try evidence("Ibuprofen 200 mg tablets")))
        XCTAssertEqual(result.findings.map(\.flag), [.closeUpNumberMatched])
        XCTAssertFalse(result.acts)
    }

    func testASentenceWithNoNumberIsNotCounted() throws {
        let result = BlindReplyCheck.check(.init(sentence: "It's a box of painkillers.",
                                                 evidence: try evidence("Ibuprofen 200 mg tablets")))
        XCTAssertEqual(result.findings, [])
    }

    /// The reading tool's own check is unchanged: there, a dose the text does not show is held back.
    func testTheReadingToolStillWithholds() throws {
        let result = BlindReplyCheck.check(.init(sentence: "The box says 400 mg.",
                                                 evidence: try evidence("Ibuprofen 200 mg tablets", .readingTool)))
        XCTAssertEqual(result.acting.map(\.flag), [.ungroundedReadingNumber])
    }

    /// A safety assurance in the same answer still acts.
    func testAnAssuranceBesideAnUnmatchedNumberStillActs() throws {
        let result = BlindReplyCheck.check(.init(sentence: "It's safe to cross, and this is 400 mg.",
                                                 evidence: try evidence("Ibuprofen 200 mg tablets")))
        XCTAssertEqual(result.acting.map(\.flag), [.assertedSafety])
    }

    func testTheReportCountsPhotosAndNumbers() throws {
        var tally = BlindReplyCheckTally()
        tally.noteCloseUpPhoto(read: true)
        tally.noteCloseUpPhoto(read: false)
        var screen = BlindReplyScreen(surface: .live, scope: .init(phrases: false, numbers: true))
        let shown = try evidence("Ibuprofen 200 mg tablets")
        tally.record(screen.screen("The box says 200 mg.", evidence: shown), surface: .live)
        tally.record(screen.screen("Take 400 mg.", evidence: shown), surface: .live)
        XCTAssertEqual(tally.reportLines,
                       ["Reply check: 2 sentences checked · closeUpNumberMatched 1 (counted 1) · closeUpNumberUnmatched 1 (counted 1) · close-up photos the phone could read 1 of 2 · not English 0 replies"])
    }
}

@MainActor
final class CloseUpNumberBoardTests: XCTestCase {

    func testAReadingThatFinishesAfterItsTurnIsDropped() {
        let board = ReadingEvidenceBoard()
        let turn = board.turn
        board.clear()
        board.publishCloseUpCount("200 mg", turn: turn)
        XCTAssertNil(board.current)
    }

    func testItNeverReplacesAReadingAReplyCanBeHeldTo() {
        let board = ReadingEvidenceBoard()
        board.publish("200 mg", source: .readingTool)
        board.publishCloseUpCount("400 mg", turn: board.turn)
        XCTAssertEqual(board.current?.source, .readingTool)
        board.publish("500 mg", source: .lookClosely)
        XCTAssertEqual(board.current?.source, .lookClosely)
    }

    /// The photo goes to the model without waiting for the phone, whose reading arrives after.
    func testAUsablePhotoIsReadBesideTheModel() async throws {
        ReadingEvidenceBoard.shared.clear()
        defer { ReadingEvidenceBoard.shared.clear() }
        let injector = LookCloselyToolTests.FakeInjector(recorder: .init())
        let tool = LookCloselyTool(
            captureSharpStill: { identity in
                .captured(jpeg: Data(count: 1024),
                          report: LookCloselyToolTests.usableReport(bytes: 1024, identity: identity))
            },
            injectorProvider: { injector }, cameraSession: { 0 }, posture: { .normal },
            recognizeText: { _ in
                OCRService.Result(text: "Ibuprofen 200 mg",
                                  blocks: [.init(text: "Ibuprofen 200 mg", confidence: 0.9, boundingBox: .zero)])
            },
            manualPageContext: { .init() }, utterance: { nil })
        let reply = try await tool.execute(args: ["reason": "read this box"])
        XCTAssertEqual(reply, LookCloselyPolicy.sharpFrameInstruction)
        for _ in 0..<200 where ReadingEvidenceBoard.shared.current == nil {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(ReadingEvidenceBoard.shared.current?.source, .closeUpCount)
        XCTAssertEqual(ReadingEvidenceBoard.shared.current?.contains(200), true)
    }
}
