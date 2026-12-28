import XCTest
@testable import OpenGlasses

/// Skipping setup asked for Home data straight away, with nothing in the home asked for.
final class HomeDataAskTests: XCTestCase {

    private var store: UserDefaults!
    private let suite = "HomeDataAskTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        store = nil
        super.tearDown()
    }

    func testANewInstallHasNotBeenAskedOnItsFirstLaunchOrTheNext() {
        HomeDataAsk.noteLaunch(setupShowing: true, in: store)
        XCTAssertFalse(HomeDataAsk.hasAsked(in: store))
        HomeDataAsk.noteLaunch(setupShowing: false, in: store)   // setup done, app opened again
        XCTAssertFalse(HomeDataAsk.hasAsked(in: store), "the second launch must not be what asks")
    }

    /// Earlier builds asked at launch, so an install already past setup keeps loading its homes then.
    func testAnInstallAlreadyPastSetupCountsAsAsked() {
        HomeDataAsk.noteLaunch(setupShowing: false, in: store)
        XCTAssertTrue(HomeDataAsk.hasAsked(in: store))
    }

    func testAskedStaysAsked() {
        HomeDataAsk.noteLaunch(setupShowing: true, in: store)
        HomeDataAsk.markAsked(in: store)
        HomeDataAsk.noteLaunch(setupShowing: true, in: store)
        XCTAssertTrue(HomeDataAsk.hasAsked(in: store))
    }

    func testTheFirstRequestAsksOnlyWithTheAppInFront() {
        XCTAssertEqual(HomeDataAsk.step(asked: false, appInFront: true), .ask)
        XCTAssertEqual(HomeDataAsk.step(asked: false, appInFront: false), .needsPhone)
        XCTAssertEqual(HomeDataAsk.step(asked: true, appInFront: true), .proceed)
        XCTAssertEqual(HomeDataAsk.step(asked: true, appInFront: false), .proceed)
    }

    /// The wait for an answer has to end inside the tool's own time limit, or the wearer hears that
    /// the request timed out instead of what to do.
    @MainActor
    func testTheWaitForAnAnswerEndsBeforeTheToolTimesOut() {
        let limit = HomeKitTool().executionSemantics.timeout.resolved(default: 30)
        XCTAssertLessThan(HomeDataAsk.answerLimit, limit)
    }

    func testLaunchNeverCreatesTheManagerUnasked() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift")
        let source = try String(contentsOf: app, encoding: .utf8)
        XCTAssertTrue(source.contains("HomeKitTool.prepareSharedIfAsked()"))
        XCTAssertFalse(source.contains("HomeKitTool.prepareShared()"))
    }
}
