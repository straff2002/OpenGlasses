#if !AVENKIN_PHONE_ONLY
import XCTest
@testable import OpenGlasses

/// Plan NC §3: when a frame may open the lens.
@MainActor
final class LensOpenPolicyTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_000)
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

    private func verdict(_ frame: LensOpenPolicy.Frame, worn: Bool? = true, open: Bool = false,
                         photo: Bool = false, photoWaited: TimeInterval = 0,
                         _ policy: LensOpenPolicy = LensOpenPolicy(), at now: Date? = nil) -> LensOpenPolicy.Verdict {
        policy.verdict(for: frame, reading: .init(worn: worn, sessionOpen: open, photoOwed: photo,
                                                  photoWaited: photoWaited), at: now ?? start)
    }

    // MARK: - The rules

    func testOffTheFaceNothingOpensTheLens() {
        XCTAssertEqual(verdict(.held, worn: false), .holdUntilWorn)
        XCTAssertEqual(verdict(.transient(5), worn: false), .drop)
        XCTAssertEqual(verdict(.ambient, worn: false), .drop)
        XCTAssertEqual(verdict(.clear, worn: false), .send, "a clear opens nothing")
        XCTAssertEqual(verdict(.held, worn: nil), .send, "unknown is not taken off")
        XCTAssertEqual(verdict(.held, worn: false, open: true), .send, "the lens is already open")
    }

    func testAShortLineNeverOpensTheLens() {
        XCTAssertEqual(verdict(.transient(2)), .drop)
        XCTAssertEqual(verdict(.transient(2.5)), .send)
        XCTAssertEqual(verdict(.transient(2), open: true), .send)
    }

    func testFailedOpensBackOffAndASendResets() {
        var policy = LensOpenPolicy()
        for expected in [1.0, 2, 4, 8, 15, 15] {
            policy.openFailed(at: start)
            XCTAssertEqual(verdict(.held, policy), .wait(expected))
            XCTAssertEqual(verdict(.held, policy, at: start.addingTimeInterval(expected)), .send)
        }
        XCTAssertEqual(verdict(.clear, policy), .send, "a clear opens nothing, so it waits for nothing")
        XCTAssertEqual(verdict(.held, policy, at: start.addingTimeInterval(-3_600)), .wait(15),
                       "a clock set back never holds for longer than the step")
        policy.reset()
        XCTAssertEqual(verdict(.held, policy), .send)
    }

    func testFramesWaitForAPhotoButNotForEver() {
        XCTAssertEqual(verdict(.held, open: true, photo: true), .wait(LensOpenPolicy.photoPoll))
        XCTAssertEqual(verdict(.held, open: true, photo: true, photoWaited: 10), .send)
        XCTAssertEqual(verdict(.held, open: true), .send)
    }

    // MARK: - Through the display service

    private final class Frames { var frames: [GlassesDisplayService.HUDFrame] = [] }

    private func makeDisplay(worn: Bool, open: Bool) -> (GlassesDisplayService, Frames) {
        let display = GlassesDisplayService()
        display.testCapabilityOverride = true
        display.testLensOpen = open
        let frames = Frames()
        display.testRenderSink = { frames.frames.append($0) }
        display.updateGlassesLink(connected: true, worn: worn)
        display.applySessionReading(.init(state: .started))
        return (display, frames)
    }

    private func drain() async { for _ in 0..<30 { await Task.yield() } }

    private let card = HUDScreen(title: "Step 1", items: [HUDItem(id: "done", label: "Done") {}])

    func testAHeldCardIsDrawnOnceWhenTheGlassesGoBackOn() async {
        let (display, frames) = makeDisplay(worn: false, open: false)
        display.present(screen: card, onSelect: { _ in })
        display.showNotification(title: nil, body: "Call Sam", duration: 5)
        await drain()
        XCTAssertEqual(frames.frames, [])
        XCTAssertTrue(display.isInteractive, "the card is still held")
        display.updateGlassesLink(connected: true, worn: true)
        await drain()
        XCTAssertEqual(frames.frames, [.screen(renderKey: card.renderKey)], "the card, and not the line")
    }

    func testAnApprovalWaitsOnThePhoneWhileTheGlassesAreOff() {
        let (off, _) = makeDisplay(worn: false, open: false)
        XCTAssertFalse(off.acceptsApprovalCard, "a card nobody can see would only time out")
        let (on, _) = makeDisplay(worn: true, open: false)
        XCTAssertTrue(on.acceptsApprovalCard)
    }

    func testAShortLineShowsOnlyOnAnOpenLens() async {
        let (closed, none) = makeDisplay(worn: true, open: false)
        closed.flash("Again in 5 minutes", duration: 2)
        await drain()
        XCTAssertEqual(none.frames, [])
        let (open, shown) = makeDisplay(worn: true, open: true)
        open.flash("Again in 5 minutes", duration: 2)
        await drain()
        XCTAssertEqual(shown.frames, [.content(body: "Again in 5 minutes", title: nil, icon: .none)])
    }

    func testOnlyTheNewestFrameGoesOnceThePhotoLands() async {
        let (display, frames) = makeDisplay(worn: true, open: true)
        var owed = true
        display.isPhotoOwed = { owed }
        var polls = 0
        display.paceSleep = { _ in
            polls += 1
            if polls == 1 { display.showText("second") }
            if polls == 3 { owed = false }
            await Task.yield()
        }
        display.showText("first")
        await drain()
        XCTAssertEqual(polls, 3)
        XCTAssertEqual(frames.frames, [.content(body: "second", title: nil, icon: .none)])
    }
}
#endif
