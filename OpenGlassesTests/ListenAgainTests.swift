import AppIntents
import XCTest
@testable import OpenGlasses

/// Plan PE: the action a "when my glasses connect" automation runs. Which of the wearer's choices
/// leave it alone, what the history keeps, and how often a failure is shown.
@MainActor
final class ListenAgainTests: XCTestCase {

    private func log() -> ListenAgainLog {
        let name = "ListenAgainTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return ListenAgainLog(defaults: defaults)
    }

    // MARK: - The decision

    func testItListensWhenNothingStandsInTheWay() {
        XCTAssertEqual(ListenAgainPolicy.decide(.init()), .start)
        XCTAssertEqual(ListenAgainPolicy.decide(.init(holdsAudio: true)), .start,
                       "a listener that is already up is checked, not assumed")
    }

    func testItNeverUndoesTheWearersChoice() {
        XCTAssertEqual(ListenAgainPolicy.decide(.init(listeningEnabled: false)), .finish(.switchedOff))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(asleep: true)), .finish(.asleep))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(pushToTalk: true)), .finish(.pushToTalk))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(micMuted: true)), .finish(.muted))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(voiceInputAvailable: false)), .finish(.disconnected))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(busy: true)), .finish(.busy))
    }

    func testAChoiceIsTheReasonGivenEvenWhenLiveActivitiesAreOffToo() {
        XCTAssertEqual(ListenAgainPolicy.decide(.init(listeningEnabled: false, activitiesEnabled: false)),
                       .finish(.switchedOff))
        XCTAssertEqual(ListenAgainPolicy.decide(.init(activitiesEnabled: false)), .finish(.liveActivitiesOff))
    }

    /// iOS ends an app whose recording action returns with audio held and no Live Activity.
    func testHoldingAudioWithoutLiveActivitiesEndsItFirst() {
        XCTAssertEqual(ListenAgainPolicy.decide(.init(busy: true, activitiesEnabled: false, holdsAudio: true)),
                       .finish(.liveActivitiesOff))
    }

    // MARK: - The history

    func testTheHistoryKeepsTheLastRunsNewestFirst() {
        let log = log()
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertTrue(log.reportLines.isEmpty, "a report says nothing about an action never used")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for minute in 0..<(ListenAgainLog.limit + 5) {
            log.record(minute.isMultiple(of: 2) ? .listening : .muted, at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertEqual(log.entries.count, ListenAgainLog.limit)
        XCTAssertEqual(log.entries.first?.outcome, .listening)
        XCTAssertEqual(log.entries.first?.at, start.addingTimeInterval(24 * 60))
        XCTAssertEqual(log.entries.map(\.at), log.entries.map(\.at).sorted(by: >))
        XCTAssertEqual(log.reportLines.count, 1)
    }

    func testAFailureIsShownAtMostOnceInAQuarterOfAnHour() {
        let log = log()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(log.shouldAlert(.muted, at: start), "a choice is not a failure")
        XCTAssertTrue(log.shouldAlert(.microphoneUnavailable, at: start))
        XCTAssertFalse(log.shouldAlert(.appNotReady, at: start.addingTimeInterval(60)))
        XCTAssertFalse(log.shouldAlert(.microphoneUnavailable, at: start.addingTimeInterval(899)))
        XCTAssertTrue(log.shouldAlert(.microphoneUnavailable, at: start.addingTimeInterval(900)))
    }

    func testEveryOutcomeSaysSomethingOfItsOwn() {
        let texts = ListenAgainOutcome.allCases.map(\.text)
        XCTAssertEqual(Set(texts).count, texts.count)
        XCTAssertFalse(texts.contains(""))
    }

    // MARK: - The action

    func testTheActionRunsInTheBackground() {
        XCTAssertFalse(ListenAgainIntent.openAppWhenRun, "it runs while the phone is in a pocket")
        XCTAssertTrue(ListenAgainIntent.isDiscoverable)
    }
}
