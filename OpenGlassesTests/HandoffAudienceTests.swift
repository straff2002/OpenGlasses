import XCTest
@testable import OpenGlasses

/// Plan GE — the one rule every network announcement asks: is anyone likely to hear it?
@MainActor
final class HandoffAudienceTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 3_000_000)

    // MARK: - The rule

    func testBackgroundAndIdleIsNobody() {
        XCTAssertFalse(HandoffAudience().isSomeoneListening(at: now))
    }

    func testTheAppInFrontIsSomeone() {
        XCTAssertTrue(HandoffAudience(appInForeground: true).isSomeoneListening(at: now))
    }

    func testAConversationWithThePhoneLockedInAPocketIsSomeone() {
        XCTAssertTrue(HandoffAudience(appInForeground: false, inConversation: true).isSomeoneListening(at: now))
    }

    func testALiveSessionIsSomeone() {
        XCTAssertTrue(HandoffAudience(liveSessionActive: true).isSomeoneListening(at: now))
    }

    func testAConversationCountsForTwoMinutesAfterItEnds() {
        XCTAssertEqual(HandoffAudience.recentConversationWindow, 120)
        func audience(_ secondsAgo: TimeInterval) -> HandoffAudience {
            HandoffAudience(lastConversationAt: now.addingTimeInterval(-secondsAgo))
        }
        XCTAssertTrue(audience(0).isSomeoneListening(at: now))
        XCTAssertTrue(audience(119.9).isSomeoneListening(at: now))
        XCTAssertFalse(audience(120).isSomeoneListening(at: now))
        XCTAssertFalse(audience(-60).isSomeoneListening(at: now), "the clock was moved back")
    }

    func testOnlyConnectedGlassesKnownToBeWornCount() {
        func heard(connected: Bool, worn: Bool?) -> Bool {
            HandoffAudience(glassesConnected: connected, glassesWorn: worn).isSomeoneListening(at: now)
        }
        XCTAssertTrue(heard(connected: true, worn: true))
        XCTAssertFalse(heard(connected: true, worn: false))
        XCTAssertFalse(heard(connected: true, worn: nil), "unknown is not worn")
        XCTAssertFalse(heard(connected: false, worn: true))
    }

    // MARK: - What counts as a recent conversation

    func testNothingCountsUntilTheWearerSpeaks() {
        var recent = RecentConversation()
        XCTAssertNil(recent.lastAt, "a launch is not a conversation")
        // A wake word heard by mistake: the microphone opens, nobody speaks, it closes.
        recent.began()
        recent.ended(at: now)
        XCTAssertNil(recent.lastAt)
    }

    func testTheWindowRunsFromTheEndOfTheConversation() {
        var recent = RecentConversation()
        recent.began()
        recent.wearerSpoke(at: now)
        XCTAssertEqual(recent.lastAt, now)
        let end = now.addingTimeInterval(300)
        recent.ended(at: end)
        XCTAssertEqual(recent.lastAt, end)
    }

    func testAnEarlierTurnDoesNotMakeAMistakenWakeWordCount() {
        var recent = RecentConversation()
        recent.wearerSpoke(at: now)          // a typed turn, outside any conversation
        recent.began()
        recent.ended(at: now.addingTimeInterval(9_000))
        XCTAssertEqual(recent.lastAt, now)
    }

    func testALiveSessionThatEndedIsARecentConversation() {
        var recent = RecentConversation()
        recent.liveSessionEnded(at: now)
        XCTAssertEqual(recent.lastAt, now)
    }

    // MARK: - Nothing goes round the rule

    /// The sync line used to be spoken straight from the app's reachability callback, so a rule in
    /// the controller alone would have missed it. The network announcements are named only in the
    /// Handoff folder, where each one asks the rule.
    func testNoNetworkAnnouncementIsSpokenOutsideTheHandoff() throws {
        let sources = Self.repoRoot.appendingPathComponent("OpenGlasses/Sources")
        let names = ["lostSignalLine", "lostSignalPlainLine", "backOnlineLine", "workSavedSentence",
                     "syncLine", "liveHandoffLine", "heldExpiredLine"]
        let pattern = try NSRegularExpression(
            pattern: "\\bHandoffAnnouncer\\.(" + names.joined(separator: "|") + ")\\b")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            guard !file.path.contains("/Services/Offline/Handoff/") else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            scanned += 1
            if pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                offenders.append(file.lastPathComponent)
            }
        }
        XCTAssertGreaterThan(scanned, 500, "the scan found the sources")
        XCTAssertEqual(offenders, [])
    }

    func testTheAppHandsEveryPathEdgeToTheController() throws {
        let app = try String(contentsOf: Self.repoRoot.appendingPathComponent(
            "OpenGlasses/Sources/App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("connectivityHandoff.connectionEdge(online: online)"))
        XCTAssertFalse(app.contains("connectivityHandoff.pathChanged("),
                       "pathChanged alone would skip the sync line")
    }

    /// `#filePath` is the repo anchor: `<repo>/OpenGlassesTests/<thisfile>.swift`.
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }
}
