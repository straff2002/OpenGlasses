import XCTest
@testable import OpenGlasses

/// What the Even G2 session machine puts up with: commands with no answer, a page the glasses closed,
/// a lens cleared again and again, and one gesture told by both temples.
final class EvenLinkToleranceTests: XCTestCase {

    private typealias Bench = EvenSessionMachineTests.Bench
    private typealias Effect = EvenSessionMachine.Effect

    private func timers(_ effects: [Effect]) -> [EvenTimer: TimeInterval] {
        var out: [EvenTimer: TimeInterval] = [:]
        for case .startTimer(let timer, let seconds, _) in effects { out[timer] = seconds }
        return out
    }

    private func count(_ kind: EvenHubCommands.Kind, in bench: Bench) -> Int {
        bench.commands.filter { $0 == .hub(kind) }.count
    }

    private func text(of write: EvenWrite?) -> String? {
        guard let write, let root = Bench.root(of: write) else { return nil }
        let field = root.message(9)?.bytes(5) ?? root.message(3)?.message(3)?.bytes(12)
        guard case .value(let bytes)? = field else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The glasses say the page closed, naming it or not.
    @discardableResult
    private func exit(_ bench: inout Bench, session: UInt64? = nil, type: UInt64 = 7) -> [Effect] {
        let payload = EvenFixture.systemEventPayload(type: type, widget: session.map { _ in EvenHubPage.widgetID },
                                                     session: session)
        return bench.temple(.right, .received(EvenFixture.frame(service: EvenService.evenHub, flags: 1, payload: payload)))
    }

    // MARK: - Keeping each temple's link in use

    private func sides(_ effects: [Effect]) -> [EvenSide] {
        effects.compactMap { if case .write(let write, _) = $0 { return write.side } else { return nil } }
    }

    func testBothTemplesAreKeptInUseWhileNothingIsOnTheLens() {
        var bench = Bench()
        bench.connectBoth()
        bench.answer()
        XCTAssertNil(timers(bench.last)[.keepAlive], "not before the pair is ready")
        bench.answer()
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertEqual(timers(bench.last)[.keepAlive], 10)
        for _ in 0..<2 {
            bench.timer(.keepAlive)
            XCTAssertEqual(sides(bench.last), [.left, .right])
            XCTAssertEqual(bench.commands.suffix(2), [.hub(.heartbeat), .hub(.heartbeat)])
            XCTAssertEqual(timers(bench.last), [.keepAlive: 10], "and no answer is waited for")
        }
    }

    func testAPageKeepsTheRightTempleInUseByItself() {
        var bench = Bench()
        bench.putUpPage()
        bench.timer(.keepAlive)
        XCTAssertEqual(sides(bench.last), [.left])
        XCTAssertEqual(timers(bench.last), [.keepAlive: 10], "the page's own heartbeat keeps its time")
    }

    func testAKeepAliveHoldsUpNothingAndMeansNothing() {
        var bench = Bench()
        bench.becomeReady()
        let records = bench.machine.records
        bench.timer(.keepAlive)
        let sent = bench.writes.suffix(2)
        bench.handle(.show("Hello"))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage), "sent at once")
        for write in sent {
            bench.temple(write.side, .written(id: write.id))
            bench.temple(write.side, .writeFailed(id: write.id))
            let sequence = write.packets.first.flatMap { EvenPacket.decode($0) }?.sequence ?? 0
            bench.temple(write.side, .received(EvenFixture.refusal(service: EvenService.evenHub, sequence: sequence,
                                                                   code: 2)))
            XCTAssertTrue(bench.last.isEmpty)
            bench.temple(write.side, .received(EvenFixture.frame(
                service: EvenService.evenHub,
                payload: EvenFixture.hubReplyPayload(.heartbeat, magic: Bench.magic(of: write), result: nil))))
            XCTAssertTrue(bench.last.isEmpty)
        }
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertEqual(bench.machine.records, records)
        bench.answer()
        XCTAssertEqual(bench.machine.shownText, "Hello")
    }

    func testTheKeepAliveEndsWithTheLink() {
        var bench = Bench()
        bench.becomeReady()
        bench.temple(.left, .disconnected)
        XCTAssertTrue(bench.last.contains(.cancelTimer(.keepAlive)))
        XCTAssertTrue(bench.timer(.keepAlive).isEmpty, "a late tick")
    }

    // MARK: - Brightness

    /// The brightness the last write names, or nil when it names none.
    private func brightness(in bench: Bench) -> UInt64? {
        guard let root = bench.writes.last.flatMap(Bench.root(of:)) else { return nil }
        let field = root.message(9)?.number(6) ?? root.message(3)?.message(3)?.number(14)
        if case .value(let level)? = field { return level } else { return nil }
    }

    func testTheStandardBrightnessIsNeverNamed() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show("One"))
        XCTAssertNil(brightness(in: bench))
        bench.answer()
        bench.handle(.show("Two"))
        XCTAssertNil(brightness(in: bench))
        bench.timer(.command)
        XCTAssertEqual(text(of: bench.writes.last), "Two")
        XCTAssertNil(brightness(in: bench), "nor after a silence")
    }

    func testAChangeIsSentOnceWithTheTextThatIsUp() {
        var bench = Bench()
        bench.putUpPage("One")
        for level in [1, 0, 4] {
            bench.handle(.setBrightness(level))
            XCTAssertEqual(bench.lastCommand, .hub(.updateText))
            XCTAssertEqual(text(of: bench.writes.last), "One")
            XCTAssertEqual(brightness(in: bench), UInt64(level))
            bench.answer()
        }
        let sent = bench.writes.count
        bench.handle(.setBrightness(4))
        XCTAssertEqual(bench.writes.count, sent, "no change")
        bench.handle(.show("Two"))
        XCTAssertNil(brightness(in: bench), "the page keeps it")
    }

    func testOnlyTheLastOfSeveralChangesIsSent() {
        var bench = Bench()
        bench.putUpPage("One")
        for level in [3, 2, 1] { bench.handle(.setBrightness(level)) }
        XCTAssertEqual(brightness(in: bench), 3)
        bench.answer()
        XCTAssertEqual(brightness(in: bench), 1)
        let sent = bench.writes.count
        bench.answer()
        XCTAssertEqual(bench.writes.count, sent)
    }

    func testANewPageIsDrawnAtTheChosenBrightness() {
        var bench = Bench()
        bench.handle(.setBrightness(1))
        bench.becomeReady()
        bench.handle(.show("One"))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertEqual(brightness(in: bench), 1)
        let sent = bench.writes.count
        bench.answer()
        XCTAssertEqual(bench.writes.count, sent, "and needs no update for it")
    }

    func testABlankLensIsLeftAlone() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show(nil))
        bench.answer()
        let sent = bench.writes.count
        bench.handle(.setBrightness(2))
        XCTAssertEqual(bench.writes.count, sent)
        bench.handle(.show("Two"))
        XCTAssertEqual(brightness(in: bench), 2)
    }

    func testAChangeWithNoAnswerIsSentAgain() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.setBrightness(2))
        bench.timer(.command)
        XCTAssertEqual(text(of: bench.writes.last), "One")
        XCTAssertEqual(brightness(in: bench), 2)
    }

    /// Glasses that won't take a brightness still show the text, at their own.
    func testARefusedBrightnessCostsNoText() {
        var bench = Bench()
        bench.handle(.setBrightness(1))
        bench.becomeReady()
        bench.handle(.show("One"))
        bench.answer(result: 1)
        XCTAssertFalse(bench.last.contains(.notShown))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertNil(brightness(in: bench))
        bench.answer()
        XCTAssertEqual(bench.machine.shownText, "One")
        XCTAssertTrue(bench.machine.brightnessRefused)
        XCTAssertNil(bench.machine.failure)
        let sent = bench.writes.count
        bench.handle(.setBrightness(3))
        XCTAssertEqual(bench.writes.count, sent, "not asked again on this link")
        bench.handle(.disconnectRequested)
        bench.handle(.connectRequested(firstPairing: false))
        XCTAssertFalse(bench.machine.brightnessRefused)
    }

    func testAPageRefusedWithoutABrightnessIsStillGivenUp() {
        var bench = Bench()
        bench.handle(.setBrightness(1))
        bench.becomeReady()
        bench.handle(.show("One"))
        bench.answer(result: 1)
        bench.answer(result: 1)
        XCTAssertTrue(bench.last.contains(.notShown))
        XCTAssertEqual(count(.createPage, in: bench), 2)
    }

    func testARefusedChangePutsTheTextBackWithoutIt() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.setBrightness(1))
        bench.answer(result: 1)
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertNil(brightness(in: bench))
        bench.answer()
        XCTAssertEqual(bench.machine.shownText, "One")
    }

    // MARK: - No answer

    func testARoleThatIsAnsweredTheSecondTimeCarriesOn() {
        var bench = Bench()
        bench.connectBoth()
        let first = bench.writes.last
        bench.timer(.command)
        XCTAssertEqual(bench.lastCommand, .role)
        XCTAssertNotEqual(bench.writes.last?.id, first?.id)
        bench.temple(.right, .written(id: first?.id ?? 0))
        XCTAssertEqual(bench.lastCommand, .role, "the first one's acknowledgement is too late")
        bench.answer()
        bench.answer()
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertEqual(bench.machine.records.map(\.outcome), [.timedOut, .written, .accepted])
    }

    func testAnUpdateWithNoAnswerIsSentOnceMoreWithTheLatestText() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        let first = bench.writes.last
        bench.handle(.show("Three"))
        bench.timer(.command)
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        XCTAssertEqual(text(of: bench.writes.last), "Three")
        XCTAssertNotEqual(bench.writes.last.map { Bench.magic(of: $0) }, first.map { Bench.magic(of: $0) })
        XCTAssertNotEqual(bench.writes.last?.packets.first?[2], first?.packets.first?[2], "a fresh sequence number")
        XCTAssertTrue(bench.answer().contains(.shown("Three")))
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertEqual(bench.machine.records.suffix(2).map(\.outcome), [.timedOut, .accepted])
    }

    /// Nobody knows which text an unanswered update left on the lens.
    func testGoingBackToTheOldTextIsStillSentAfterAnUnansweredUpdate() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        bench.handle(.show("One"))
        bench.timer(.command)
        XCTAssertEqual(text(of: bench.writes.last), "One")
    }

    func testAnUpdateUnansweredTwiceMeansThePageIsGoneAndNotTheLink() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        bench.timer(.command)
        bench.timer(.command)
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertEqual(text(of: bench.writes.last), "Two")
        XCTAssertTrue(bench.answer().contains(.shown("Two")))
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertNil(bench.machine.failure)
    }

    /// Heartbeats that are answered in between don't hide an update that never is.
    func testAHeartbeatBetweenTwoUnansweredUpdatesDoesNotStartTheCountAgain() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        bench.timer(.heartbeat)
        bench.timer(.command)
        XCTAssertEqual(bench.lastCommand, .hub(.heartbeat))
        bench.answer()
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        bench.timer(.command)
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
    }

    func testAnAnswerStartsTheHeartbeatCountAgain() {
        var bench = Bench()
        bench.putUpPage("One")
        func missOne(_ bench: inout Bench) {
            bench.timer(.heartbeat)
            XCTAssertEqual(bench.lastCommand, .hub(.heartbeat))
            bench.timer(.command)
        }
        missOne(&bench)
        missOne(&bench)
        bench.handle(.show("Two"))
        bench.answer()
        missOne(&bench)
        missOne(&bench)
        XCTAssertEqual(bench.machine.phase, .ready, "an update's answer counts")
        bench.timer(.heartbeat)
        bench.answer()
        missOne(&bench)
        missOne(&bench)
        XCTAssertEqual(bench.machine.phase, .ready, "and so does a heartbeat's")
        missOne(&bench)
        XCTAssertEqual(bench.machine.phase, .disconnected)
        XCTAssertEqual(bench.machine.failure, EvenFailure(reason: .displayTimedOut, side: .right))
    }

    func testCreatingAndShuttingDownAreEachTriedTwiceAndOnlyCreatingEndsTheLink() {
        var create = Bench()
        create.becomeReady()
        create.handle(.show("Hello"))
        create.timer(.command)
        XCTAssertEqual(create.lastCommand, .hub(.createPage))
        XCTAssertEqual(count(.createPage, in: create), 2)
        XCTAssertEqual(create.machine.phase, .ready)
        create.timer(.command)
        XCTAssertEqual(create.machine.phase, .disconnected)
        XCTAssertEqual(create.machine.failure?.reason, .displayTimedOut)

        var shut = Bench()
        shut.putUpPage()
        shut.handle(.takePageDown)
        shut.timer(.command)
        XCTAssertEqual(count(.shutDownPage, in: shut), 2)
        shut.timer(.command)
        XCTAssertEqual(count(.shutDownPage, in: shut), 2, "it is not asked a third time")
        XCTAssertEqual(shut.machine.phase, .ready, "a take-down nobody answered leaves the link up")
        XCTAssertNil(shut.machine.failure)
        XCTAssertFalse(shut.machine.isPageUp, "and the page counts as down")
    }

    func testACreationAnsweredTheSecondTimeShowsTheLatestText() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show("One"))
        bench.handle(.show("Two"))
        bench.timer(.command)
        XCTAssertTrue(bench.answer().contains(.shown("Two")))
        XCTAssertEqual(timers(bench.last)[.heartbeat], 5)
    }

    // MARK: - The page is gone

    func testARefusalInsideTheWindowWaitsForItToEndAndThenGivesUp() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show(String(repeating: "word ", count: 300)))
        bench.answer(result: 9)
        XCTAssertEqual(count(.createPage, in: bench), 2, "the first is made again at once")
        bench.now += 0.5
        bench.answer()
        XCTAssertEqual(bench.lastCommand, .hub(.updateText), "the rest of a long text")
        let refused = bench.answer(result: 9)
        XCTAssertEqual(timers(refused)[.createPage] ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(count(.createPage, in: bench), 2)
        XCTAssertTrue(bench.handle(.show("Two")).isEmpty, "nothing goes until the window ends")
        bench.now += 1
        bench.timer(.createPage)
        XCTAssertEqual(count(.createPage, in: bench), 3)
        XCTAssertEqual(text(of: bench.writes.last), "Two")
        XCTAssertTrue(bench.answer().contains(.shown("Two")))
    }

    func testGlassesThatRefuseEveryUpdateAreNotAskedForEver() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show(String(repeating: "word ", count: 300)))
        var ended = false
        for _ in 0..<20 where !ended {
            bench.now += 2
            switch bench.lastCommand {
            case .hub(.createPage)?: bench.answer()
            default: ended = bench.answer(result: 9).contains(.notShown)
            }
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(count(.createPage, in: bench), 1 + EvenSessionMachine.maximumRecreations)
        XCTAssertEqual(bench.machine.failure?.reason, .commandRefused)
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertNil(bench.machine.wanted)
        bench.now += 2
        bench.handle(.show("Something new"))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
    }

    func testAPageMadeAgainThatIsRefusedWaitsForNewText() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        bench.answer(result: 9)
        XCTAssertTrue(bench.answer(result: 3).contains(.notShown))
        XCTAssertEqual(bench.machine.failure?.reason, .commandRefused)
        XCTAssertEqual(count(.createPage, in: bench), 2)
        XCTAssertNil(timers(bench.last)[.createPage])
    }

    func testABareExitClosesThePage() {
        for type in [UInt64(6), 7] {
            var bench = Bench()
            bench.putUpPage()
            XCTAssertTrue(exit(&bench, type: type).contains(.pageClosedByGlasses))
            XCTAssertFalse(bench.machine.isPageUp)
            XCTAssertNil(bench.machine.wanted, "the wearer may have closed it")
            XCTAssertEqual(bench.lastCommand, .hub(.createPage), "nothing was sent after it")
            XCTAssertTrue(exit(&bench, type: type).isEmpty, "said again")
            bench.handle(.show("Next"))
            XCTAssertEqual(count(.createPage, in: bench), 2)
        }
    }

    func testARepeatedExitDoesNotCloseThePageMadeSince() {
        var bench = Bench()
        bench.putUpPage()
        exit(&bench)
        bench.handle(.show("Next"))
        bench.answer()
        XCTAssertTrue(bench.machine.isPageUp)
        bench.now += 1
        XCTAssertTrue(exit(&bench).isEmpty)
        XCTAssertTrue(exit(&bench, session: 500).isEmpty, "the page before")
        XCTAssertTrue(bench.machine.isPageUp)
        bench.now += 1
        XCTAssertTrue(exit(&bench).contains(.pageClosedByGlasses), "long after, it is this page's")
    }

    func testAnExitThatNamesTheNewPageIsAlwaysHeard() {
        var bench = Bench()
        bench.putUpPage()
        exit(&bench)
        bench.handle(.show("Next"))
        bench.answer()
        XCTAssertTrue(exit(&bench, session: 501).contains(.pageClosedByGlasses))
        bench.now += 0.5
        bench.handle(.show("And next"))
        XCTAssertEqual(timers(bench.last)[.createPage] ?? 0, 1, accuracy: 0.001, "one page in its place at a time")
    }

    // MARK: - Clearing the lens

    func testClearingSendsASpaceAndKeepsThePageAlive() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show(nil))
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        XCTAssertEqual(text(of: bench.writes.last), " ")
        XCTAssertEqual(timers(bench.answer())[.blankPage], 60)
        XCTAssertTrue(bench.machine.isPageUp)
        XCTAssertTrue(bench.handle(.show("")).isEmpty, "blank already")
        bench.timer(.heartbeat)
        XCTAssertEqual(bench.lastCommand, .hub(.heartbeat))
        XCTAssertNil(timers(bench.answer())[.blankPage], "a heartbeat does not put it off")
        XCTAssertTrue(bench.handle(.show("Two")).contains(.cancelTimer(.blankPage)))
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        bench.answer()
        XCTAssertTrue(bench.timer(.blankPage).isEmpty, "a late timer")
        XCTAssertEqual(count(.createPage, in: bench), 1)
        XCTAssertEqual(count(.shutDownPage, in: bench), 0)
    }

    func testAPageThatStaysBlankIsTakenDown() {
        var bench = Bench()
        bench.putUpPage()
        bench.handle(.show(nil))
        bench.answer()
        bench.now += 60
        bench.timer(.blankPage)
        XCTAssertEqual(bench.lastCommand, .hub(.shutDownPage))
        bench.answer()
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertEqual(bench.machine.phase, .ready)
    }

    func testTheNextPageWaitsAfterAShutDown() {
        var bench = Bench()
        bench.putUpPage()
        bench.handle(.takePageDown)
        bench.handle(.show("Next"))
        XCTAssertEqual(bench.lastCommand, .hub(.shutDownPage))
        let down = bench.answer()
        XCTAssertEqual(timers(down)[.createPage] ?? 0, 0.3, accuracy: 0.001)
        XCTAssertEqual(count(.createPage, in: bench), 1)
        bench.timer(.createPage)
        XCTAssertEqual(count(.createPage, in: bench), 2)
        XCTAssertEqual(text(of: bench.writes.last), "Next")
    }

    func testClearingBeforeThePageIsUpBlanksItOnceItIs() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show("One"))
        bench.handle(.show(nil))
        bench.answer()
        XCTAssertEqual(text(of: bench.writes.last), " ")
    }

    func testTheNewTimersOfAnOldAttemptDoNothing() {
        var bench = Bench()
        bench.putUpPage()
        bench.handle(.show(nil))
        bench.answer()
        XCTAssertTrue(bench.handle(.timerFired(.blankPage, generation: 0)).isEmpty)
        XCTAssertTrue(bench.handle(.timerFired(.createPage, generation: 1)).isEmpty, "not waiting for it")
        XCTAssertTrue(bench.handle(.disconnectRequested).contains(.cancelTimer(.blankPage)))
        XCTAssertTrue(bench.timer(.blankPage).isEmpty)
    }

    // MARK: - One gesture

    func testAGestureToldByBothTemplesIsOneInEitherOrder() {
        for first in EvenSide.allCases {
            var bench = Bench()
            bench.putUpPage()
            bench.templeInput(first, type: 0)
            XCTAssertEqual(bench.last, [.input(.click)])
            bench.now += 0.05
            bench.templeInput(first.other, type: 0)
            XCTAssertTrue(bench.last.isEmpty)
            bench.now += 0.2
            bench.templeInput(first.other, type: 0)
            XCTAssertEqual(bench.last, [.input(.click)], "a gesture of its own by now")
        }
    }

    func testOnlyTheSameGestureFromTheOtherTempleIsDropped() {
        var bench = Bench()
        bench.putUpPage()
        bench.templeInput(.left, type: 1)
        bench.now += 0.05
        bench.templeInput(.left, type: 1)
        XCTAssertEqual(bench.last, [.input(.scrollUp)], "the same temple again")
        bench.templeInput(.right, type: 2)
        XCTAssertEqual(bench.last, [.input(.scrollDown)], "another gesture")
        bench.templeInput(.right, type: 1)
        XCTAssertTrue(bench.last.isEmpty, "with another in between")
    }
}
