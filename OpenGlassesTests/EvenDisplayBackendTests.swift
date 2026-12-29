#if !AVENKIN_PHONE_ONLY
import Combine
import XCTest
@testable import OpenGlasses

/// Plan AH — the deterministic EVEN G2 stack: the CRC (the frame codec is `EvenPacketTests`),
/// renderer mappings, the backend over the real session and a pretend pair of glasses, and the
/// decision-branch voice selection that replaces the Neural Band on EVEN.
@MainActor
final class EvenDisplayBackendTests: XCTestCase {

    // MARK: - CRC

    func testCRC16CCITTStandardVector() {
        // CCITT-FALSE published check value: "123456789" → 0x29B1. Fixture built from the
        // published algorithm parameters, not copied from community capture logs.
        XCTAssertEqual(CRC16CCITT.compute(Array("123456789".utf8)), 0x29B1)
        XCTAssertEqual(CRC16CCITT.compute([]), 0xFFFF)
    }

    // MARK: - Renderer

    func testContentRenderTitleIconAndWrap() {
        let frame = EvenScreenRenderer.render(
            title: "Reminder", body: "Standup starts in 10 minutes in the blue meeting room",
            icon: .calendar)
        guard case .lines(let lines) = frame else { return XCTFail() }
        XCTAssertEqual(lines.first, "[▤] Reminder")
        XCTAssertTrue(lines.count >= 2)
        XCTAssertTrue(lines.dropFirst().allSatisfy { $0.count <= EvenScreenRenderer.charBudget })
    }

    func testScreenRenderNumbersItemsAndMapsEmphasis() {
        let screen = HUDScreen(title: "Pump check", lines: [
            HUDLine("Close the valve", emphasis: .primary),
            HUDLine("Wear gloves", icon: .hazard, emphasis: .secondary),
            HUDLine("Step 2 of 5", emphasis: .meta),
        ], items: [
            HUDItem(id: "done", label: "Done") {},
            HUDItem(id: "skip", label: "Skip") {},
        ])
        guard case .lines(let lines) = EvenScreenRenderer.render(screen: screen) else { return XCTFail() }
        XCTAssertEqual(lines, [
            "Pump check",
            "Close the valve",
            "  [!] Wear gloves",
            "· Step 2 of 5",
            "1. Done",
            "2. Skip",
        ])
    }

    func testAllTenIconsHaveAMonoDecision() {
        // `.none` maps to nothing; every other semantic icon maps to a glyph.
        for icon in [HUDIcon.info, .success, .warning, .error, .navigation, .hazard,
                     .calendar, .location, .reminder, .message, .weather, .clock,
                     .microphone, .music, .video] {
            XCTAssertNotNil(EvenScreenRenderer.iconGlyph(icon), "\(icon)")
        }
        XCTAssertNil(EvenScreenRenderer.iconGlyph(.none))
    }

    /// A line with no words is an empty row in the frame, and a space by the time it is sent.
    func testAnEmptyLineInAScreenIsSentAsASpace() async throws {
        let screen = HUDScreen(title: "Pump check", lines: [HUDLine("Close the valve"), HUDLine(""), HUDLine("Wait")])
        let bench = EvenSessionBench(remembered: true)
        try await backend(bench).send(screen: screen)
        XCTAssertEqual(bench.glasses.texts, ["Pump check\nClose the valve\n \nWait"])
    }

    func testClearFrameIsEmpty() {
        XCTAssertEqual(EvenScreenRenderer.clearFrame(), .lines([]))
        XCTAssertEqual(EvenScreenRenderer.clearFrame().payloadBytes, [])
        XCTAssertEqual(EvenScreenRenderer.clearFrame().pageText, "")
    }

    func testAFullScreenOfLinesFitsAPage() {
        let lines = [String](repeating: String(repeating: "界", count: EvenScreenRenderer.charBudget),
                             count: EvenScreenRenderer.maxLines)
        let text = EvenFrame.lines(lines).pageText
        XCTAssertEqual(text, lines.joined(separator: "\n"), "three bytes a character still fits one update")
        XCTAssertLessThanOrEqual(text.utf8.count, EvenHubCommands.maximumUpdateTextBytes)
    }

    func testWrapIsHeadBiased() {
        let lines = EvenScreenRenderer.wrap("one two three four five six", width: 10, maxLines: 2)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], "one two")
        XCTAssertTrue(lines[1].hasPrefix("three"), "head of the message survives, tail is cut")
    }

    // MARK: - Backend over pretend glasses

    private func backend(_ bench: EvenSessionBench, inForeground: Bool = true) -> EvenDisplayBackend {
        EvenDisplayBackend(session: bench.session, isInForeground: { inForeground })
    }

    private let menu = HUDScreen(title: "Menu", items: [
        HUDItem(id: "a", label: "First") {},
        HUDItem(id: "b", label: "Second") {},
    ])

    /// How a send failed, or nil when it didn't.
    private func failure(_ send: () async throws -> Void) async -> GlassesDisplayError? {
        do {
            try await send()
            return nil
        } catch {
            return error as? GlassesDisplayError
        }
    }

    func testTheFirstScreenConnectsAndIsDrawn() async throws {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        XCTAssertTrue(backend.isAvailable)
        try await backend.send(screen: menu)
        XCTAssertEqual(bench.session.phase, .ready, "lazy connect on the first render")
        XCTAssertEqual(bench.glasses.texts, ["Menu\n1. First\n2. Second"])
        XCTAssertEqual(bench.glasses.packets.compactMap { EvenPacket.decode($0) }.count, bench.glasses.packets.count,
                       "every packet decodes")
    }

    func testWithNoPairNothingIsTried() async {
        let bench = EvenSessionBench(remembered: false)
        let backend = backend(bench)
        XCTAssertFalse(backend.isAvailable)
        let failed = await failure { try await backend.send(screen: self.menu) }
        guard case .noDisplay? = failed else { return XCTFail("\(String(describing: failed))") }
        XCTAssertTrue(bench.glasses.calls.isEmpty)
    }

    func testAnAppInTheBackgroundDoesNotSpendTheOneAttempt() async {
        let bench = EvenSessionBench(remembered: true)
        let failed = await failure { try await self.backend(bench, inForeground: false).send(screen: self.menu) }
        guard case .sessionUnavailable? = failed else { return XCTFail("\(String(describing: failed))") }
        XCTAssertEqual(bench.session.phase, .idle)
        XCTAssertTrue(bench.glasses.calls.isEmpty)
    }

    /// Every frame after a drop would otherwise be another attempt.
    func testALinkThatWentDownIsNotReconnectedByAFrame() async throws {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        var errors = 0
        backend.onTransportError = { _ in errors += 1 }
        try await backend.send(screen: menu)
        bench.glasses.drop(.right)
        XCTAssertEqual(errors, 1)
        let connects = bench.glasses.connects.count
        let failed = await failure { try await backend.send(screen: self.menu) }
        guard case .sessionUnavailable? = failed else { return XCTFail("\(String(describing: failed))") }
        XCTAssertEqual(bench.glasses.connects.count, connects)
        XCTAssertEqual(errors, 1, "the send says its own error")
    }

    func testARefusedTextIsAnErrorAndTheLinkIsKept() async {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        bench.glasses.refusals = [.createPage: 3]
        let failed = await failure { try await backend.showContent(title: nil, body: "hello", icon: .none) }
        guard case .displayDidNotStart? = failed else { return XCTFail("\(String(describing: failed))") }
        backend.resetAfterError()
        XCTAssertEqual(bench.session.phase, .ready)
    }

    func testReadyIsSaidOnlyWhenNothingIsOnItsWay() async throws {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        var readies = 0
        backend.onReady = { readies += 1 }
        try await backend.send(screen: menu)
        XCTAssertEqual(readies, 0, "a redraw now would replace the screen that connected")
        bench.session.disconnect()
        bench.session.connectRemembered()
        XCTAssertEqual(readies, 1)
    }

    func testSelectionRoundTripAndBounds() async throws {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        var selected: [String] = []
        backend.onItemSelected = { selected.append($0.itemID) }
        let screen = HUDScreen(items: [
            HUDItem(id: "low", label: "Below 20 psi") {},
            HUDItem(id: "ok", label: "20 psi or above") {},
        ])
        try await backend.send(screen: screen)

        backend.selectItem(index: 2)
        backend.selectItem(index: 0)   // out of range: 1-based
        backend.selectItem(index: 3)   // out of range
        XCTAssertEqual(selected, ["ok"])

        // Ambient content clears the selectable set.
        try await backend.showContent(title: nil, body: "hello", icon: .none)
        backend.selectItem(index: 1)
        XCTAssertEqual(selected, ["ok"])
    }

    func testClearBlanksTheLensAndShutdownTakesThePageDownAndBothKeepTheLink() async throws {
        let bench = EvenSessionBench(remembered: true)
        let backend = backend(bench)
        try await backend.clear()
        XCTAssertTrue(bench.glasses.calls.isEmpty, "nothing is connected to clear a lens with nothing on it")
        try await backend.send(screen: menu)
        try await backend.clear()
        XCTAssertEqual(bench.glasses.writes.last, "right updateText")
        XCTAssertEqual(bench.glasses.texts.last, " ")
        try await backend.send(screen: menu)
        await backend.shutdown()
        XCTAssertEqual(bench.glasses.writes.last, "right shutDownPage")
        XCTAssertEqual(bench.session.phase, .ready)
    }

    // MARK: - Service routing (regression)

    func testServiceSinkStillCapturesAboveTheBackend() async {
        let wasEnabled = Config.glassesDisplayEnabled
        Config.setGlassesDisplayEnabled(true)
        defer { Config.setGlassesDisplayEnabled(wasEnabled) }
        let service = GlassesDisplayService()
        service.testCapabilityOverride = true
        var frames: [GlassesDisplayService.HUDFrame] = []
        service.testRenderSink = { frames.append($0) }
        service.showText("hello world")
        // Async suspension lets the render queue's MainActor task drain.
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(frames, [.content(body: "hello world", title: nil, icon: .none)])
    }

    // MARK: - Decision-branch voice selection (Plan AH input gap)

    private final class FakeBranchSource: HUDTaskSource {
        let title = "Pump check"
        var current: HUDStep? = HUDStep(index: 0, total: nil, title: "Check pressure")
        var next: HUDStep? { nil }
        let choices = [HUDChoice(id: "low", label: "Below 20 psi"),
                       HUDChoice(id: "ok", label: "20 psi or above")]
        var changes: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
        var chosen: [String] = []
        var completed = 0
        func complete() async { completed += 1 }
        func skip() async {}
        func back() async {}
        func choose(_ id: String) async { chosen.append(id) }
    }

    func testSpokenBranchLabelSelectsChoice() async {
        let display = GlassesDisplayService()
        display.testCapabilityOverride = true
        display.testRenderSink = { _ in }
        let router = HUDRouter(display: display)
        let source = FakeBranchSource()
        router.startTask(source)

        let exact = await router.handleVoiceCommand("below 20 psi")
        XCTAssertTrue(exact, "exact label")
        XCTAssertEqual(source.chosen, ["low"])
        let substring = await router.handleVoiceCommand("or above")
        XCTAssertTrue(substring, "unique substring")
        XCTAssertEqual(source.chosen, ["low", "ok"])
        // Ambiguous ("psi" hits both) and unrelated speech are not consumed.
        let ambiguous = await router.handleVoiceCommand("psi")
        XCTAssertFalse(ambiguous)
        let unrelated = await router.handleVoiceCommand("what's the weather")
        XCTAssertFalse(unrelated)
        // The linear verbs still work on a branching card.
        let done = await router.handleVoiceCommand("done")
        XCTAssertTrue(done)
        XCTAssertEqual(source.completed, 1)
    }
}

#endif
