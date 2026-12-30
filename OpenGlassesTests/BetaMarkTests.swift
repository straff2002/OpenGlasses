import XCTest
@testable import OpenGlasses

/// "(Beta)" is on the names people read, and never on a value the app stores or matches.
final class BetaMarkTests: XCTestCase {

    func testTheMarkFollowsTheName() {
        XCTAssertEqual(BetaMark.name("Direction Sounds"), "Direction Sounds (Beta)")
    }

    @MainActor
    func testTheScreensAndTheirSearchEntriesCarryTheSameMarkedName() {
        let screens = [("describe-screenshots", DescribeScreenshotsView.screenTitle),
                       ("your-agents", YourAgentsView.screenTitle),
                       ("your-computer", YourComputerView.screenTitle),
                       (ExperimentalFeature.ownAgents.indexID, ExperimentalFeature.ownAgents.title)]
        for (id, title) in screens {
            XCTAssertTrue(title.hasSuffix(" (Beta)"), title)
            XCTAssertEqual(SettingsIndex.entry(id)?.title, title, id)
        }
    }

    /// One heading over the watch modes carries it, so their names, which are said and stored, don't.
    func testStoredAndSpokenNamesAreUnmarked() {
        XCTAssertTrue(LiveModeOptions.watchHeading.hasSuffix(" (Beta)"))
        for mode in LiveAIMode.watchModes {
            XCTAssertFalse((mode.id + mode.name + mode.displayName).contains("Beta"), mode.id)
        }
        XCTAssertEqual(DescribeScreenshotShortcut.name, "Avenkin Describe Screenshot")
        XCTAssertFalse(ExperimentalFeature.ownAgents.indexID.contains("beta"))
        XCTAssertFalse(ExperimentalFeature.ownAgents.rawValue.lowercased().contains("beta"))
    }
}
