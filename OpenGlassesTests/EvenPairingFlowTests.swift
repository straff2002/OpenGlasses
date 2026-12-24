import XCTest
@testable import OpenGlasses

/// The Even G2 pairing screen's state machine.
final class EvenPairingFlowTests: XCTestCase {

    private let pair = EvenFoundPair(serial: "TESTSERIAL0042", left: UUID(), right: UUID())

    private func signedIn() -> EvenPairingFlow {
        var flow = EvenPairingFlow()
        _ = flow.handle(.begin)
        _ = flow.handle(.found([pair]))
        _ = flow.handle(.pick(pair.id))
        _ = flow.handle(.link(.connecting, failure: nil))
        _ = flow.handle(.link(.ready, failure: nil))
        return flow
    }

    private func cardUp() -> EvenPairingFlow {
        var flow = signedIn()
        _ = flow.handle(.showTestCard)
        _ = flow.handle(.testCardShown)
        return flow
    }

    func testFromTheNotesToATapOnATemple() throws {
        var flow = EvenPairingFlow()
        XCTAssertEqual(flow.stage, .beforeYouStart)
        XCTAssertEqual(flow.handle(.begin), [.startScan])
        XCTAssertEqual(flow.handle(.found([pair])), [])
        XCTAssertEqual(flow.choices, [pair])
        let left = try XCTUnwrap(pair.left), right = try XCTUnwrap(pair.right)
        XCTAssertEqual(flow.handle(.pick(pair.id)),
                       [.stopScan, .remember(left: left, right: right), .connect(firstPairing: true)])
        _ = flow.handle(.link(.connecting, failure: nil))
        _ = flow.handle(.link(.preparing, failure: nil))
        XCTAssertEqual(flow.stage, .connecting)
        _ = flow.handle(.link(.ready, failure: nil))
        XCTAssertEqual(flow.stage, .signedIn)
        XCTAssertEqual(flow.handle(.showTestCard), [.showTestCard])
        XCTAssertEqual(flow.handle(.showTestCard), [], "one press, one card")
        _ = flow.handle(.testCardShown)
        XCTAssertEqual(flow.stage, .testCardShown)
        XCTAssertEqual(flow.handle(.templeInput(.click)), [.clearTestCard])
        XCTAssertEqual(flow.stage, .done)
        XCTAssertEqual(flow.tapArrived, true)
    }

    func testTheTapCanBeSkipped() {
        var flow = cardUp()
        XCTAssertEqual(flow.handle(.skipTap), [.clearTestCard])
        XCTAssertEqual(flow.stage, .done)
        XCTAssertEqual(flow.tapArrived, false)
    }

    func testATapCountsOnlyWhileTheCardIsUp() {
        var flow = signedIn()
        XCTAssertEqual(flow.handle(.templeInput(.click)), [])
        XCTAssertNil(flow.tapArrived)
        XCTAssertEqual(flow.stage, .signedIn)
    }

    func testAnUnfinishedPairCannotBePicked() {
        let half = EvenFoundPair(serial: "TESTSERIAL0099", left: UUID())
        var flow = EvenPairingFlow()
        _ = flow.handle(.begin)
        _ = flow.handle(.found([half]))
        XCTAssertEqual(flow.choices, [])
        XCTAssertEqual(flow.handle(.pick(half.id)), [])
        XCTAssertEqual(flow.handle(.scanEnded), [.stopScan])
        XCTAssertEqual(flow.stage, .failed(.oneTempleFound(missing: .right)))
        XCTAssertFalse(flow.canReconnect, "nothing was chosen")
        XCTAssertEqual(flow.handle(.scanAgain), [.startScan])
        XCTAssertEqual(flow.pairs, [])
    }

    func testAScanThatFindsNothingSaysSo() {
        var flow = EvenPairingFlow()
        _ = flow.handle(.begin)
        XCTAssertEqual(flow.handle(.scanEnded), [.stopScan])
        XCTAssertEqual(flow.stage, .failed(.nothingFound))
    }

    func testAListWithAPairStaysUpWhenTheScanEnds() {
        var flow = EvenPairingFlow()
        _ = flow.handle(.begin)
        _ = flow.handle(.found([pair]))
        _ = flow.handle(.scanEnded)
        XCTAssertEqual(flow.stage, .scanning)
        XCTAssertFalse(flow.handle(.pick(pair.id)).isEmpty)
    }

    func testARememberedPairIsConnectedWithoutAScan() {
        var flow = EvenPairingFlow(remembered: true)
        XCTAssertEqual(flow.handle(.begin), [.connect(firstPairing: false)])
        XCTAssertEqual(flow.stage, .connecting)
    }

    func testAFailedConnectionWaitsForAPress() {
        let failure = EvenFailure(reason: .signInTimedOut, side: .left)
        var flow = EvenPairingFlow()
        _ = flow.handle(.begin)
        _ = flow.handle(.found([pair]))
        _ = flow.handle(.pick(pair.id))
        XCTAssertEqual(flow.handle(.link(.disconnected, failure: failure)), [])
        XCTAssertEqual(flow.stage, .failed(.link(failure)))
        XCTAssertTrue(flow.canReconnect)
        XCTAssertEqual(flow.handle(.reconnect), [.connect(firstPairing: true)], "still never connected")
        XCTAssertEqual(flow.handle(.reconnect), [])
    }

    func testOneSideConnectedIsItsOwnFailure() {
        var flow = signedIn()
        _ = flow.handle(.link(.oneSideConnected(missing: .right), failure: EvenFailure(reason: .linkDropped, side: .right)))
        XCTAssertEqual(flow.stage, .failed(.oneSideConnected(missing: .right)))
        XCTAssertFalse(flow.canShowTestCard)
        XCTAssertEqual(flow.handle(.reconnect), [.connect(firstPairing: false)])
        _ = flow.handle(.link(.ready, failure: nil))
        XCTAssertEqual(flow.stage, .signedIn)
    }

    func testATestCardThatIsRefusedCanBeTriedAgain() {
        var flow = signedIn()
        _ = flow.handle(.showTestCard)
        _ = flow.handle(.testCardNotShown)
        XCTAssertEqual(flow.stage, .failed(.testCardNotShown))
        XCTAssertEqual(flow.handle(.showTestCard), [.showTestCard])
    }

    func testForgettingStartsAgain() {
        var flow = cardUp()
        XCTAssertEqual(flow.handle(.forget), [.disconnect, .forget, .startScan])
        XCTAssertFalse(flow.hasChosenGlasses)
        XCTAssertEqual(flow.stage, .scanning)
        _ = flow.handle(.link(.disconnected, failure: nil))
        XCTAssertEqual(flow.stage, .scanning, "the list is not taken away by the old link going")
    }

    // MARK: - Words

    func testTheNotesSayWhatATesterNeedsBeforeStarting() {
        let notes = EvenPairingFlow.beforeYouStartNotes.joined(separator: " ")
        XCTAssertTrue(notes.contains("Close the Even app fully"))
        XCTAssertTrue(notes.contains("no camera and no speaker"))
        XCTAssertTrue(notes.contains("wake word"))
        XCTAssertTrue(notes.contains("when you press Connect") && notes.contains("only while this app is open"))
        XCTAssertFalse(notes.lowercased().contains("beta"))
    }

    func testEveryProblemHasWordsAndTheMissingTempleIsNamed() {
        for reason in EvenFailure.Reason.allCases {
            XCTAssertFalse(EvenPairingFlow.message(for: reason).isEmpty)
        }
        XCTAssertTrue(EvenPairingFlow.message(for: .oneSideConnected(missing: .left)).contains("left temple"))
        XCTAssertTrue(EvenPairingFlow.message(for: .oneTempleFound(missing: .right)).contains("right temple"))
        XCTAssertFalse(EvenPairingFlow.message(for: .nothingFound).isEmpty)
    }

    func testTheTestCardFitsAPage() {
        XCTAssertEqual(EvenHubText.fitted(EvenPairingFlow.testCardText, maximumBytes: EvenHubCommands.maximumPageTextBytes),
                       EvenPairingFlow.testCardText)
    }
}
