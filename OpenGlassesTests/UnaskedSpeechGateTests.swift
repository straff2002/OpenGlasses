import XCTest
@testable import OpenGlasses

/// When a watch mode may say a line nobody asked for (Plan OR §2).
final class UnaskedSpeechGateTests: XCTestCase {

    private typealias Session = UnaskedSpeechGate.Session

    /// Two views far apart, and one a hair from the first.
    private let room: UInt64 = 0
    private let street: UInt64 = 0xFFFF_FFFF
    private let roomNudged: UInt64 = 0b1

    private let open = Session()

    /// A gate that has seen one settled view and been asked about it at `t = 2`.
    private func settledGate(_ mode: WatchMode = .observation) -> UnaskedSpeechGate {
        var gate = UnaskedSpeechGate(mode: mode)
        gate.noteFrame(hash: room, at: 0)
        gate.noteFrame(hash: room, at: 1)
        gate.noteAsked(at: 2)
        return gate
    }

    // MARK: - The view

    func testNothingIsSaidBeforeAnyViewArrives() {
        let gate = UnaskedSpeechGate(mode: .observation)
        XCTAssertEqual(gate.decide(at: 5, session: open), .hold(.noView))
    }

    func testTheFirstViewIsDescribedOnceItHoldsStill() {
        var gate = UnaskedSpeechGate(mode: .observation)
        gate.noteFrame(hash: room, at: 0)
        XCTAssertEqual(gate.decide(at: 0.4, session: open), .hold(.settling(remaining: 0.6)))
        XCTAssertEqual(gate.decide(at: 1, session: open), .ask(.firstView))
    }

    func testAnUnchangedViewIsNeverDescribedAgain() {
        var gate = settledGate()
        for second in 3...600 {
            gate.noteFrame(hash: second.isMultiple(of: 2) ? room : roomNudged, at: TimeInterval(second))
        }
        XCTAssertEqual(gate.decide(at: 600, session: open), .hold(.noChange))
    }

    func testAChangeBelowTheThresholdIsNotAChange() {
        var gate = settledGate()
        let nineBits: UInt64 = 0b1_1111_1111
        gate.noteFrame(hash: nineBits, at: 20)
        gate.noteFrame(hash: nineBits, at: 22)
        XCTAssertEqual(gate.decide(at: 30, session: open), .hold(.noChange))

        let tenBits: UInt64 = 0b11_1111_1111
        gate.noteFrame(hash: tenBits, at: 31)
        gate.noteFrame(hash: tenBits, at: 33)
        XCTAssertEqual(gate.decide(at: 33, session: open), .ask(.viewChanged))
    }

    func testAChangedViewWaitsToHoldStill() {
        var gate = settledGate()
        gate.noteFrame(hash: street, at: 20)
        XCTAssertEqual(gate.decide(at: 20.25, session: open), .hold(.settling(remaining: 0.75)))
        gate.noteFrame(hash: street, at: 21)
        XCTAssertEqual(gate.decide(at: 21, session: open), .ask(.viewChanged))
    }

    /// Someone walking never holds still. Past the ceiling the moving view is described anyway.
    func testAViewThatNeverSettlesIsDescribedAtTheCeiling() {
        var gate = settledGate()
        let walking: [UInt64] = [0xFFFF_0000, 0xFFFF_FF00_0000, 0xFF00_FFFF_0000_0000, 0xFFFF_0000_FFFF_0000,
                                 0x0F0F_0F0F_0F0F_0F0F, 0xFFFF_FFFF_0000_0000, 0x00FF_00FF_00FF_00FF,
                                 0xFFFF_0000_0000_FFFF, 0xF0F0_F0F0_F0F0_F0F0]
        var now: TimeInterval = 20
        for hash in walking.prefix(8) {
            gate.noteFrame(hash: hash, at: now)
            if now < 23.5 {
                XCTAssertFalse(gate.decide(at: now, session: open).isAsk, "still moving at \(now)")
            }
            now += 0.5
        }
        XCTAssertEqual(gate.decide(at: 24, session: open), .ask(.stillMoving))
    }

    func testAGlanceAwayAndBackIsNotAChange() {
        var gate = settledGate()
        gate.noteFrame(hash: street, at: 20)
        gate.noteFrame(hash: room, at: 20.5)
        XCTAssertEqual(gate.decide(at: 30, session: open), .hold(.noChange))
    }

    func testAnAskMakesTheCurrentViewTheOneSpokenAbout() {
        var gate = settledGate()
        gate.noteFrame(hash: street, at: 20)
        gate.noteFrame(hash: street, at: 21)
        gate.noteAsked(at: 21)
        gate.noteFrame(hash: street, at: 40)
        XCTAssertEqual(gate.decide(at: 40, session: open), .hold(.noChange))
        gate.noteFrame(hash: room, at: 41)
        gate.noteFrame(hash: room, at: 42)
        XCTAssertEqual(gate.decide(at: 42, session: open), .ask(.viewChanged))
    }

    func testAfterTheCameraComesBackTheViewIsNew() {
        var gate = settledGate()
        gate.noteCameraLost()
        XCTAssertEqual(gate.decide(at: 20, session: open), .hold(.noView))
        gate.noteFrame(hash: room, at: 30)
        XCTAssertEqual(gate.decide(at: 31, session: open), .ask(.firstView))
    }

    // MARK: - The gap and the hour

    func testTwoUnaskedLinesAreAtLeastTheGapApart() {
        var gate = settledGate()
        gate.noteFrame(hash: street, at: 3)
        gate.noteFrame(hash: street, at: 5)
        XCTAssertEqual(gate.decide(at: 5, session: open), .hold(.tooSoon(remaining: 5)))
        XCTAssertEqual(gate.decide(at: 10, session: open), .ask(.viewChanged))
    }

    func testTheHourlyLimitHoldsAndThenRollsOff() {
        var rules = UnaskedSpeechRules.rules(for: .observation)
        rules.asksPerHour = 2
        var gate = UnaskedSpeechGate(mode: .observation, rules: rules)
        gate.noteFrame(hash: room, at: 0)
        gate.noteAsked(at: 1)
        gate.noteFrame(hash: street, at: 100)
        gate.noteAsked(at: 101)
        gate.noteFrame(hash: room, at: 200)
        gate.noteFrame(hash: room, at: 202)
        XCTAssertEqual(gate.decide(at: 202, session: open), .hold(.hourSpent))
        // The first ask is an hour old at 3601.
        XCTAssertEqual(gate.decide(at: 3600, session: open), .hold(.hourSpent))
        XCTAssertEqual(gate.decide(at: 3601, session: open), .ask(.viewChanged))
    }

    func testBatteryOrHeatStretchesTheGapAndCutsTheHour() {
        let normal = UnaskedSpeechRules.rules(for: .observation)
        XCTAssertEqual(normal.stretched(by: 1), normal)
        XCTAssertEqual(normal.stretched(by: 0.5), normal)

        let conserving = normal.stretched(by: 2)
        XCTAssertEqual(conserving.minGap, 16)
        XCTAssertEqual(conserving.asksPerHour, 60)
        XCTAssertEqual(conserving.changeThreshold, normal.changeThreshold)

        let search = UnaskedSpeechRules.rules(for: .findSomething).stretched(by: 4)
        XCTAssertEqual(search.searchInterval, 16)
        XCTAssertEqual(search.minGap, 12)
        XCTAssertEqual(search.asksPerHour, 75)

        var tiny = normal
        tiny.asksPerHour = 1
        XCTAssertEqual(tiny.stretched(by: 4).asksPerHour, 1, "a limit is cut, never to nothing")
        XCTAssertEqual(UnaskedSpeechRules.rules(for: .silent).stretched(by: 4).asksPerHour, 0)
    }

    // MARK: - Never over anyone

    /// A changed, settled view with nothing else in the way.
    private func readyGate() -> UnaskedSpeechGate {
        var gate = settledGate()
        gate.noteFrame(hash: street, at: 20)
        gate.noteFrame(hash: street, at: 22)
        return gate
    }

    func testNeverOverTheWearer() {
        let gate = readyGate()
        XCTAssertEqual(gate.decide(at: 22, session: open), .ask(.viewChanged))
        XCTAssertEqual(gate.decide(at: 22, session: Session(wearerSpeaking: true)), .hold(.wearerSpeaking))
    }

    func testNeverOverItsOwnSpeechOrARunningTool() {
        let gate = readyGate()
        XCTAssertEqual(gate.decide(at: 22, session: Session(assistantSpeaking: true)), .hold(.assistantSpeaking))
        XCTAssertEqual(gate.decide(at: 22, session: Session(toolRunning: true)), .hold(.toolRunning))
    }

    func testItWaitsAMomentAfterTheWearerStops() {
        var gate = readyGate()
        gate.noteWearerSpoke(at: 22)
        XCTAssertEqual(gate.decide(at: 23, session: open), .hold(.afterWearer(remaining: 2)))
        XCTAssertEqual(gate.decide(at: 25, session: open), .ask(.viewChanged))
    }

    func testItWaitsAMomentAfterItsOwnSpeechEnds() {
        var gate = readyGate()
        gate.noteAssistantSpoke(at: 22)
        XCTAssertEqual(gate.decide(at: 23, session: open), .hold(.afterAssistant(remaining: 1)))
        XCTAssertEqual(gate.decide(at: 24, session: open), .ask(.viewChanged))
    }

    func testNothingWithTheCameraOff() {
        let gate = readyGate()
        XCTAssertEqual(gate.decide(at: 22, session: Session(cameraOn: false)), .hold(.cameraOff))
    }

    // MARK: - Quiet

    func testQuietHoldsUntilResumed() {
        var gate = readyGate()
        gate.quiet()
        XCTAssertTrue(gate.isQuiet)
        XCTAssertEqual(gate.decide(at: 22, session: open), .hold(.quietAsked))
        XCTAssertEqual(gate.decide(at: 5000, session: open), .hold(.quietAsked), "quiet does not wear off")
        gate.noteFrame(hash: room, at: 5001)
        XCTAssertEqual(gate.decide(at: 5003, session: open), .hold(.quietAsked), "a new view does not end it")
        gate.resume()
        XCTAssertFalse(gate.isQuiet)
        gate.noteFrame(hash: street, at: 5004)
        gate.noteFrame(hash: street, at: 5006)
        XCTAssertEqual(gate.decide(at: 5006, session: open), .ask(.viewChanged))
    }

    func testSilentNeverSpeaks() {
        var gate = UnaskedSpeechGate(mode: .silent)
        gate.noteFrame(hash: room, at: 0)
        gate.noteFrame(hash: street, at: 10)
        gate.noteFrame(hash: street, at: 20)
        XCTAssertEqual(gate.decide(at: 20, session: open), .hold(.silentMode))
        XCTAssertEqual(gate.decide(at: 20, session: Session(searching: true)), .hold(.silentMode))
    }

    // MARK: - The order of the reasons

    /// Each reason is reported ahead of every one after it, so the log names the first thing in
    /// the way and a later change to the order shows up here.
    func testTheReasonsAreCheckedInOrder() {
        var gate = UnaskedSpeechGate(mode: .findSomething)
        gate.noteFrame(hash: room, at: 0)
        gate.noteAsked(at: 100)
        gate.noteWearerSpoke(at: 100)
        gate.noteAssistantSpoke(at: 100)
        gate.quiet()

        var session = Session(cameraOn: false, wearerSpeaking: true, assistantSpeaking: true,
                              toolRunning: true, searching: false)
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.quietAsked))
        gate.resume()
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.cameraOff))
        session.cameraOn = true
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.wearerSpeaking))
        session.wearerSpeaking = false
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.assistantSpeaking))
        session.assistantSpeaking = false
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.toolRunning))
        session.toolRunning = false
        XCTAssertEqual(gate.decide(at: 100.5, session: session), .hold(.afterWearer(remaining: 2.5)))
        XCTAssertEqual(gate.decide(at: 103, session: session), .hold(.nothingToFind),
                       "past both pauses, with the gap still running")
        session.searching = true
        XCTAssertEqual(gate.decide(at: 101.5, session: session), .hold(.afterWearer(remaining: 1.5)))
        XCTAssertEqual(gate.decide(at: 102.5, session: session), .hold(.afterWearer(remaining: 0.5)))
        gate.noteWearerSpoke(at: 90)
        XCTAssertEqual(gate.decide(at: 101.5, session: session), .hold(.afterAssistant(remaining: 0.5)))
        XCTAssertEqual(gate.decide(at: 102.5, session: session), .hold(.tooSoon(remaining: 0.5)))
    }

    // MARK: - Find Something

    func testFindSomethingSaysNothingUntilThereIsSomethingToFind() {
        var gate = UnaskedSpeechGate(mode: .findSomething)
        gate.noteFrame(hash: room, at: 0)
        gate.noteFrame(hash: street, at: 10)
        XCTAssertEqual(gate.decide(at: 20, session: open), .hold(.nothingToFind))
    }

    func testWhileLookingItAsksAtOnceThenOnAnyChangeOrEveryFewSeconds() {
        let looking = Session(searching: true)
        var gate = UnaskedSpeechGate(mode: .findSomething)
        gate.noteFrame(hash: room, at: 0)
        XCTAssertEqual(gate.decide(at: 0, session: looking), .ask(.firstView), "no wait for stillness")
        gate.noteAsked(at: 0)

        XCTAssertEqual(gate.decide(at: 2, session: looking), .hold(.tooSoon(remaining: 1)))
        XCTAssertEqual(gate.decide(at: 3, session: looking), .hold(.noChange))
        XCTAssertEqual(gate.decide(at: 4, session: looking), .ask(.searching))
        gate.noteAsked(at: 4)

        gate.noteFrame(hash: 0b1111, at: 7)
        XCTAssertEqual(gate.decide(at: 7, session: looking), .ask(.viewChanged))
    }

    func testObservationIgnoresTheSearchFlag() {
        let gate = settledGate()
        XCTAssertEqual(gate.decide(at: 60, session: Session(searching: true)), .hold(.noChange))
    }

    // MARK: - The shipped numbers

    func testTheRulesPerMode() {
        let observation = UnaskedSpeechRules.rules(for: .observation)
        XCTAssertEqual(observation.changeThreshold, 10)
        XCTAssertEqual(observation.minGap, 8)
        XCTAssertEqual(observation.asksPerHour, 120)
        XCTAssertNil(observation.searchInterval)

        let description = UnaskedSpeechRules.rules(for: .audioDescription)
        XCTAssertLessThan(description.minGap, observation.minGap)
        XCTAssertLessThan(description.changeThreshold, observation.changeThreshold)

        XCTAssertEqual(UnaskedSpeechRules.rules(for: .findSomething).searchInterval, 4)
        XCTAssertEqual(UnaskedSpeechRules.rules(for: .silent).asksPerHour, 0)
        for mode in WatchMode.allCases {
            let rules = UnaskedSpeechRules.rules(for: mode)
            XCTAssertEqual(rules.afterWearer, 3, "\(mode)")
            XCTAssertEqual(rules.afterAssistant, 2, "\(mode)")
        }
    }
}
