#if !AVENKIN_PHONE_ONLY
import XCTest
@testable import OpenGlasses

/// Plan NC §2: a press acts only on the screen it was made on.
@MainActor
final class LensPressTokenTests: XCTestCase {

    private var savedDisplayEnabled = false
    private var savedBackend: String?

    override func setUp() async throws {
        try await super.setUp()
        savedDisplayEnabled = Config.glassesDisplayEnabled
        savedBackend = UserDefaults.standard.string(forKey: "displayBackend")
        Config.glassesDisplayEnabled = true
        Config.displayBackend = .metaRayBan
    }

    override func tearDown() async throws {
        Config.glassesDisplayEnabled = savedDisplayEnabled
        UserDefaults.standard.set(savedBackend, forKey: "displayBackend")
        LensMicPolicy.metaDisplayPresent = false
        try await super.tearDown()
    }

    // MARK: - The ledger

    func testAPressOnAReplacedScreenIsNotCurrent() {
        var ledger = LensPressLedger()
        ledger.enqueuedScreen(key: "A", revision: 1)
        ledger.drew(revision: 1)
        XCTAssertTrue(ledger.accepts(revision: 1, heldKey: "A"))
        ledger.enqueuedScreen(key: "B", revision: 2)
        XCTAssertFalse(ledger.accepts(revision: 1, heldKey: "B"))
        XCTAssertTrue(ledger.accepts(revision: 2, heldKey: "B"))
    }

    func testTheSameScreenAgainKeepsItsButtons() {
        var ledger = LensPressLedger()
        ledger.enqueuedScreen(key: "A", revision: 1)
        ledger.drew(revision: 1)
        ledger.enqueuedScreen(key: "A", revision: 2)
        XCTAssertTrue(ledger.accepts(revision: 1, heldKey: "A"), "before the queue has looked at it")
        ledger.skippedAsDrawn(revision: 2)
        XCTAssertTrue(ledger.accepts(revision: 1, heldKey: "A"), "never sent again, so the first buttons stand")
    }

    func testAScreenDrawnAgainAfterALineHasNewButtons() {
        var ledger = LensPressLedger()
        ledger.enqueuedScreen(key: "A", revision: 1)
        ledger.drew(revision: 1)
        ledger.enqueuedOther()
        ledger.enqueuedScreen(key: "A", revision: 3)
        XCTAssertFalse(ledger.accepts(revision: 1, heldKey: "A"))
        ledger.skippedAsDrawn(revision: 3)
        XCTAssertTrue(ledger.accepts(revision: 1, heldKey: "A"), "the line was replaced before it was sent")
    }

    func testAScreenChangedWithoutBeingSentTakesNoPress() {
        var ledger = LensPressLedger()
        ledger.enqueuedScreen(key: "A", revision: 1)
        XCTAssertFalse(ledger.accepts(revision: 1, heldKey: "B"))
    }

    // MARK: - Through the service

    private func makeDisplay() -> GlassesDisplayService {
        let display = GlassesDisplayService()
        display.testCapabilityOverride = true
        display.testRenderSink = { _ in }
        display.updateGlassesLink(connected: true, worn: true)
        display.applySessionReading(.init(state: .started))
        return display
    }

    private func drain() async { for _ in 0..<12 { await Task.yield() } }

    private func screen(_ title: String) -> HUDScreen {
        HUDScreen(title: title, items: [HUDItem(id: "back", label: "Back") {}])
    }

    func testAPressFromOneScreenNeverReachesTheNext() async {
        let display = makeDisplay()
        var pressed: [String] = []
        var stale: [String] = []
        let watch = display.stalePresses.sink { stale.append($0) }
        defer { watch.cancel() }
        display.present(screen: screen("A"), onSelect: { _ in pressed.append("A") })
        await drain()
        let onA = display.testInteractiveButtonActions(for: screen("A"))[0]
        display.present(screen: screen("B"), onSelect: { _ in pressed.append("B") })
        await drain()
        onA()
        await drain()
        XCTAssertEqual(pressed, [], "the id is on both screens; the press was made on the first")
        XCTAssertEqual(stale, ["back"])
        display.testInteractiveButtonActions(for: screen("B"))[0]()
        await drain()
        XCTAssertEqual(pressed, ["B"])
    }

    func testTwoAsksInTheSameWordsAreTwoCards() async {
        let display = makeDisplay()
        let coordinator = ToolConfirmationCoordinator()
        let card = HUDApprovalCard(display: display, coordinator: coordinator)
        card.scheduleTimeout = { _, _ in }
        card.start()

        let first = Task { await coordinator.requestConfirmation(toolName: "send_message", summary: "Call Sam") }
        for _ in 0..<50 where coordinator.pending == nil { await Task.yield() }
        await drain()
        let firstScreen = try? XCTUnwrap(card.screenOnLens)
        guard let firstScreen else { return }
        XCTAssertEqual(firstScreen.resolvedFocusItemID, HUDApprovalCardBuilder.ItemID.deny)
        let approveFirst = display.testInteractiveButtonActions(for: firstScreen)[0]
        coordinator.resolve(false)
        _ = await first.value

        let second = Task { await coordinator.requestConfirmation(toolName: "send_message", summary: "Call Sam") }
        for _ in 0..<50 where coordinator.pending == nil { await Task.yield() }
        await drain()
        approveFirst()
        await drain()
        XCTAssertNotNil(coordinator.pending, "a late press on the first card doesn't approve the second")
        coordinator.resolve(false)
        _ = await second.value
    }

    func testAnUndoableAskOpensOnApprove() async {
        let display = makeDisplay()
        let coordinator = ToolConfirmationCoordinator()
        let card = HUDApprovalCard(display: display, coordinator: coordinator)
        card.scheduleTimeout = { _, _ in }
        card.start()
        let ask = Task {
            await coordinator.requestConfirmation(toolName: "smart_home", summary: "Turn on the lamp",
                                                  reversibility: .reversible)
        }
        for _ in 0..<50 where coordinator.pending == nil { await Task.yield() }
        XCTAssertEqual(card.screenOnLens?.resolvedFocusItemID, HUDApprovalCardBuilder.ItemID.approve)
        coordinator.resolve(false)
        _ = await ask.value
    }
}

/// Every lens press goes through the one check. Read from the sources, so a new backend or surface
/// can't go round it.
final class SharedLensPressGuardTests: XCTestCase {

    private func sources() throws -> [(name: String, code: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map { url in
            let code = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            return (url.lastPathComponent, code)
        }
    }

    func testOnlyTheServiceListensAndOnlyOneLineHandlesAPress() throws {
        let files = try sources()
        XCTAssertEqual(files.filter { $0.code.contains(".onItemSelected = ") }.map(\.name),
                       ["GlassesDisplayService.swift"])
        let service = try XCTUnwrap(files.first { $0.name == "GlassesDisplayService.swift" }).code
        XCTAssertFalse(service.contains("screenSelectionHandler?("), "handle a press in lensPressed only")
        XCTAssertEqual(service.components(separatedBy: "screenSelectionHandler(").count - 1, 1)
    }

    func testEveryBackendReportsTheScreensOwnRevision() throws {
        let reporting = try sources().filter { $0.code.contains("onItemSelected?(") }
        XCTAssertEqual(Set(reporting.map(\.name)),
                       ["MetaDisplayBackend.swift", "EvenDisplayBackend.swift", "RokidDisplayBackend.swift"])
        for file in reporting {
            XCTAssertTrue(file.code.contains("onItemSelected?(LensPressToken(revision: "), file.name)
            XCTAssertTrue(file.code.contains("screen.pressRevision"), file.name)
        }
    }
}
#endif
