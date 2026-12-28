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

    func testAReadingThatFinishesAfterItsTurnIsDropped() throws {
        let board = ReadingEvidenceBoard()
        let turn = try XCTUnwrap(board.beginCloseUpCount())
        board.clear()
        board.finishCloseUpCount("200 mg", turn: turn)
        XCTAssertNil(board.current)
        XCTAssertNotNil(board.beginCloseUpCount(), "a dropped reading must still free the slot")
    }

    /// A turn ending does not let a second reading start beside one still running.
    func testOnlyOneCloseUpIsReadAtATime() throws {
        let board = ReadingEvidenceBoard()
        let turn = try XCTUnwrap(board.beginCloseUpCount())
        XCTAssertNil(board.beginCloseUpCount())
        board.clear()
        XCTAssertNil(board.beginCloseUpCount())
        board.finishCloseUpCount(nil, turn: turn)
        XCTAssertNotNil(board.beginCloseUpCount(), "a reading that found nothing must free the slot")
    }

    /// The answer is about the newer photo, so the older one's numbers must not be counted for it.
    func testAnOlderPhotosReadingIsNotComparedWithANewerPhotosAnswer() throws {
        let board = ReadingEvidenceBoard()
        let first = try XCTUnwrap(board.beginCloseUpCount())
        XCTAssertNil(board.beginCloseUpCount())
        board.finishCloseUpCount("200 mg", turn: first)
        XCTAssertNil(board.current, "a newer photo arrived while this one was being read")

        let third = try XCTUnwrap(board.beginCloseUpCount())
        board.finishCloseUpCount("300 mg", turn: third)
        XCTAssertEqual(board.current?.contains(300), true)
        XCTAssertNotNil(board.beginCloseUpCount())
        XCTAssertNil(board.current, "a newer photo arrived after this one was read")
    }

    func testItNeverReplacesAReadingAReplyCanBeHeldTo() throws {
        let board = ReadingEvidenceBoard()
        board.publish("200 mg", source: .readingTool)
        board.finishCloseUpCount("400 mg", turn: try XCTUnwrap(board.beginCloseUpCount()))
        XCTAssertEqual(board.current?.source, .readingTool)
        board.publish("500 mg", source: .lookClosely)
        XCTAssertEqual(board.current?.source, .lookClosely)
    }

    /// The photo goes to the model without waiting for the phone, whose reading arrives after.
    func testAUsablePhotoIsReadBesideTheModel() async throws {
        await waitForEarlierReading()
        ReadingEvidenceBoard.shared.clear()
        defer { ReadingEvidenceBoard.shared.clear() }
        let reply = try await tool { _ in Self.reading }.execute(args: ["reason": "read this box"])
        XCTAssertEqual(reply, LookCloselyPolicy.sharpFrameInstruction)
        for _ in 0..<200 where ReadingEvidenceBoard.shared.current == nil {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(ReadingEvidenceBoard.shared.current?.source, .closeUpCount)
        XCTAssertEqual(ReadingEvidenceBoard.shared.current?.contains(200), true)
    }

    /// Photos taken back to back all reach the model, and the phone reads one of them at a time.
    func testPhotosTakenBackToBackAreNotReadTogether() async throws {
        await waitForEarlierReading()
        ReadingEvidenceBoard.shared.clear()
        defer { ReadingEvidenceBoard.shared.clear() }
        let gate = ReadingGate()
        for _ in 0..<5 {
            let reply = try await tool { _ in await gate.read() }.execute(args: ["reason": "read this box"])
            XCTAssertEqual(reply, LookCloselyPolicy.sharpFrameInstruction)
        }
        for _ in 0..<200 where await gate.started == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        // Time for a second reading to start, were it allowed to.
        try await Task.sleep(nanoseconds: 50_000_000)
        let started = await gate.started
        XCTAssertEqual(started, 1)
        await gate.open()
        await waitForEarlierReading()
        XCTAssertFalse(ReadingEvidenceBoard.shared.isReadingCloseUp)
        XCTAssertNil(ReadingEvidenceBoard.shared.current, "the photo that was read is not the latest")
    }

    private nonisolated static let reading = OCRService.Result(
        text: "Ibuprofen 200 mg", blocks: [.init(text: "Ibuprofen 200 mg", confidence: 0.9, boundingBox: .zero)])

    /// The board is shared, so a reading another test started may still be running.
    private func waitForEarlierReading() async {
        for _ in 0..<2_000 where ReadingEvidenceBoard.shared.isReadingCloseUp {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func tool(reading: @escaping (Data) async -> OCRService.Result) -> LookCloselyTool {
        let injector = LookCloselyToolTests.FakeInjector(recorder: .init())
        return LookCloselyTool(
            captureSharpStill: { identity in
                .captured(jpeg: Data(count: 1024),
                          report: LookCloselyToolTests.usableReport(bytes: 1024, identity: identity))
            },
            injectorProvider: { injector }, cameraSession: { 0 }, posture: { .normal },
            recognizeText: reading, manualPageContext: { .init() }, utterance: { nil })
    }

    /// Holds every reading until it is opened, and counts how many began.
    private actor ReadingGate {
        private(set) var started = 0
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func read() async -> OCRService.Result {
            started += 1
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
            return CloseUpNumberBoardTests.reading
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }
}
