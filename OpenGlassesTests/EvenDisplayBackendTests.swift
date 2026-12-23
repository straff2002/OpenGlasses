#if !AVENKIN_PHONE_ONLY
import Combine
import XCTest
@testable import OpenGlasses

/// Plan AH — the deterministic EVEN G2 stack: the CRC (the frame codec is `EvenPacketTests`),
/// renderer mappings, the backend over a packet-recording mock transport, and the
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

    // MARK: - Backend over a mock transport

    private final class MockTransport: EvenTransporting {
        var isConnected = false
        var sent: [[UInt8]] = []
        var onEvent: (([UInt8]) -> Void)?
        var onDisconnect: ((Error?) -> Void)?
        func connect() async throws { isConnected = true }
        func disconnect() { isConnected = false }
        func sendRenderPacket(_ bytes: [UInt8]) async throws { sent.append(bytes) }
    }

    func testScreenSendProducesDecodablePacketStream() async throws {
        let transport = MockTransport()
        let backend = EvenDisplayBackend(transport: transport)
        let screen = HUDScreen(title: "Menu", items: [
            HUDItem(id: "a", label: "First") {},
            HUDItem(id: "b", label: "Second") {},
        ])
        try await backend.send(screen: screen)

        XCTAssertTrue(transport.isConnected, "lazy connect on first render")
        let packets = transport.sent.compactMap { EvenPacket.decode($0) }
        XCTAssertEqual(packets.count, transport.sent.count, "every packet decodes")
        XCTAssertTrue(packets.allSatisfy { $0.service == EvenService.evenHub })
        let payload = try XCTUnwrap(EvenPacket.reassemble(packets))
        let update = try XCTUnwrap(EvenWire.Message(payload)?.message(9), "an update of the page's text")
        XCTAssertEqual(update.bytes(5), .value(Array("Menu\n1. First\n2. Second".utf8)))
    }

    func testSelectionRoundTripAndBounds() async throws {
        let transport = MockTransport()
        let backend = EvenDisplayBackend(transport: transport)
        var selected: [String] = []
        backend.onItemSelected = { selected.append($0) }
        let screen = HUDScreen(items: [
            HUDItem(id: "low", label: "Below 20 psi") {},
            HUDItem(id: "ok", label: "20 psi or above") {},
        ])
        try await backend.send(screen: screen)

        backend.selectItem(index: 2)
        backend.selectItem(index: 0)   // out of range — 1-based
        backend.selectItem(index: 3)   // out of range
        XCTAssertEqual(selected, ["ok"])

        // Ambient content clears the selectable set.
        try await backend.showContent(title: nil, body: "hello", icon: .none)
        backend.selectItem(index: 1)
        XCTAssertEqual(selected, ["ok"])
    }

    func testClearTakesThePageDown() async throws {
        let transport = MockTransport()
        let backend = EvenDisplayBackend(transport: transport)
        try await backend.clear()
        let packets = transport.sent.compactMap { EvenPacket.decode($0) }
        XCTAssertEqual(packets.count, 1)
        XCTAssertEqual(EvenWire.Message(packets[0].body)?.number(1), .value(9))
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
