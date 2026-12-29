import XCTest
@testable import OpenGlasses

/// Plan OU §6: every start and ending is told once, and one that didn't come from the screen is heard.
final class LiveCuePolicyTests: XCTestCase {

    private static let notTheScreen = LiveActivationSource.allCases.filter { $0 != .appUI }

    func testOnlyTheAppsOwnControlsAreTheScreen() {
        XCTAssertEqual(LiveActivationSource.allCases.filter(LiveCuePolicy.isScreen), [.appUI])
    }

    // MARK: - Endings

    func testAnEndingTheWearerAskedForIsHeardUnlessTheyAreLooking() {
        for source in Self.notTheScreen {
            XCTAssertEqual(LiveCuePolicy.tellsEnd(.wearer(source)), .app, source.rawValue)
        }
        XCTAssertEqual(LiveCuePolicy.tellsEnd(.wearer(.appUI)), .screenReader)
    }

    func testTheOtherEndings() {
        let expected: [(LiveCuePolicy.Ending, LiveCuePolicy.Teller)] = [
            (.goodbye, .app), (.idle, .app),
            // The yawn says it, and where there is no sleep it is a goodbye.
            (.sleep(yawns: true), .other), (.sleep(yawns: false), .app),
            (.saidAlready, .other),
            // The glasses' own cue, unless their link never went.
            (.glasses(linkUp: false), .other), (.glasses(linkUp: true), .app),
            (.restart, .other), (.modeSwitch, .screenReader),
            (.startFailed(spoken: true), .other), (.startFailed(spoken: false), .screenReader),
        ]
        for (ending, teller) in expected { XCTAssertEqual(LiveCuePolicy.tellsEnd(ending), teller, "\(ending)") }
    }

    /// One teller each: VoiceOver is quiet about an ending exactly when something else tells it.
    func testVoiceOverAndTheAppNeverBothTellAnEnding() {
        for teller in [LiveCuePolicy.Teller.app, .other, .screenReader] {
            for blind in [true, false] {
                let context = AnnouncementContext(voiceOverRunning: true, blindAssistantCuesActive: blind,
                                                  liveEndCueOwned: teller != .screenReader)
                let said = SessionAnnouncementPolicy.announcement(for: .liveSession(mode: "Live", active: false),
                                                                  context: context)
                XCTAssertEqual(said != nil, teller == .screenReader, "\(teller), Blind Assistant \(blind)")
            }
        }
    }

    // MARK: - Starts

    func testAStartIsToldOnce() {
        for source in Self.notTheScreen {
            XCTAssertEqual(LiveCuePolicy.tellsStart(source: source, blindAssistantCues: false, interpreting: false), .app)
        }
        for source in [LiveActivationSource?.none, .appUI] {
            XCTAssertEqual(LiveCuePolicy.tellsStart(source: source, blindAssistantCues: false, interpreting: false),
                           .screenReader)
        }
        for source in LiveActivationSource.allCases {
            XCTAssertEqual(LiveCuePolicy.tellsStart(source: source, blindAssistantCues: true, interpreting: false), .other)
            XCTAssertEqual(LiveCuePolicy.tellsStart(source: source, blindAssistantCues: false, interpreting: true), .other)
        }
    }

    func testVoiceOverIsQuietAboutAStartTheAppTells() {
        let owned = AnnouncementContext(voiceOverRunning: true, liveStartCueOwned: true)
        XCTAssertNil(SessionAnnouncementPolicy.announcement(for: .liveSession(mode: "Live", active: true), context: owned))
        XCTAssertNotNil(SessionAnnouncementPolicy.announcement(for: .liveSession(mode: "Live", active: false), context: owned))
    }

    func testAFailedStartIsSpokenOnceAndNotToSomeoneLooking() {
        for source in Self.notTheScreen {
            XCTAssertTrue(LiveCuePolicy.speaksFailure(source: source, saidAlready: false), source.rawValue)
            XCTAssertFalse(LiveCuePolicy.speaksFailure(source: source, saidAlready: true), source.rawValue)
        }
        XCTAssertFalse(LiveCuePolicy.speaksFailure(source: .appUI, saidAlready: false))
        XCTAssertFalse(LiveCuePolicy.speaksFailure(source: nil, saidAlready: false))
    }

    func testAFailureSaysWhyOnlyInWordsAPersonWouldUse() {
        let bare = LiveCuePolicy.startFailureLine(reason: nil)
        XCTAssertEqual(LiveCuePolicy.startFailureLine(reason: ""), bare)
        XCTAssertEqual(LiveCuePolicy.startFailureLine(reason: "Error Domain=NSURLErrorDomain Code=-1009"), bare)
        XCTAssertEqual(LiveCuePolicy.startFailureLine(reason: "The key was refused."), "\(bare) The key was refused.")
    }

    // MARK: - Tones only

    func testAnEndingIsNeverSilent() {
        XCTAssertTrue(LiveCuePolicy.speaksEndLine(tonesOnly: false, toneSeconds: 0.24))
        XCTAssertFalse(LiveCuePolicy.speaksEndLine(tonesOnly: true, toneSeconds: 0.24))
        XCTAssertTrue(LiveCuePolicy.speaksEndLine(tonesOnly: true, toneSeconds: 0), "no tone, so the words")
        XCTAssertTrue(LiveCuePolicy.speaksEndLine(tonesOnly: false, toneSeconds: 0))
    }
}
