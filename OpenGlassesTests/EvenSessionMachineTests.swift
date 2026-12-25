import XCTest
@testable import OpenGlasses

/// The Even G2 session machine: both temples in, then the role, the clock and a page; and every way it
/// can stop short of that.
final class EvenSessionMachineTests: XCTestCase {

    // MARK: - A pretend pair of glasses

    /// Drives the machine and answers as the glasses would. It reads the magic and the kind of command
    /// out of the packets themselves, so the tests see what would go over the air.
    struct Bench {
        var machine = EvenSessionMachine(pageSession: 500)
        var now: TimeInterval = 100
        /// Everything written, in order.
        var writes: [EvenWrite] = []
        /// The effects of the last input.
        var last: [EvenSessionMachine.Effect] = []

        init() { machine.clock = { EvenFixture.contractClock } }

        @discardableResult
        mutating func handle(_ input: EvenSessionMachine.Input) -> [EvenSessionMachine.Effect] {
            last = machine.handle(input, at: now)
            for case .write(let write, _) in last { writes.append(write) }
            return last
        }

        @discardableResult
        mutating func temple(_ side: EvenSide, _ event: EvenSessionMachine.TempleEvent) -> [EvenSessionMachine.Effect] {
            handle(.temple(side, event, generation: machine.temple(side).generation))
        }

        @discardableResult
        mutating func timer(_ timer: EvenTimer) -> [EvenSessionMachine.Effect] {
            handle(.timerFired(timer, generation: machine.attempt))
        }

        /// Up to a sign-in that waits for its two answers.
        mutating func subscribe(_ side: EvenSide, length: Int = 244) {
            temple(side, .connected)
            temple(side, .serviceFound(maximumWriteLength: length))
            temple(side, .subscribed)
        }

        mutating func acknowledge(_ side: EvenSide) {
            guard let write = writes.last(where: { $0.side == side }) else { return }
            let payload = EvenFixture.signInAcceptedPayload(magic: Self.magic(of: write))
            temple(side, .received(EvenFixture.frame(service: EvenService.deviceSettings, payload: payload)))
        }

        mutating func push(_ side: EvenSide) {
            temple(side, .received(EvenFixture.frame(service: EvenService.deviceSettings, flags: 1,
                                                     payload: EvenFixture.signInPushPayload())))
        }

        mutating func signIn(_ side: EvenSide) {
            subscribe(side)
            acknowledge(side)
            push(side)
        }

        /// Answer the last command as the glasses would: success unless told otherwise.
        @discardableResult
        mutating func answer(result: UInt64? = nil) -> [EvenSessionMachine.Effect] {
            guard let write = writes.last else { return [] }
            let magic = Self.magic(of: write)
            switch Self.kind(of: write) {
            case .role?:
                return temple(write.side, .written(id: write.id))
            case .timeSync?:
                let payload = EvenFixture.timeSyncReplyPayload(magic: magic, result: result ?? 0)
                return temple(write.side, .received(EvenFixture.frame(service: EvenService.deviceSettings, payload: payload)))
            case .hub(let kind)?:
                let payload = EvenFixture.hubReplyPayload(kind, magic: magic, result: result)
                return temple(write.side, .received(EvenFixture.frame(service: EvenService.evenHub, payload: payload)))
            case nil:
                return []
            }
        }

        mutating func connectBoth() {
            handle(.connectRequested(firstPairing: false))
            signIn(.left)
            signIn(.right)
        }

        mutating func becomeReady() {
            connectBoth()
            answer()
            answer()
        }

        mutating func putUpPage(_ text: String = "Hello") {
            becomeReady()
            handle(.show(text))
            answer()
        }

        mutating func templeInput(_ side: EvenSide, type: UInt64) {
            temple(side, .received(EvenFixture.frame(service: EvenService.evenHub, flags: 1,
                                                     payload: EvenFixture.textEventPayload(type: type))))
        }

        static func root(of write: EvenWrite) -> EvenWire.Message? {
            EvenPacket.reassemble(write.packets.compactMap { EvenPacket.decode($0) }).flatMap { EvenWire.Message($0) }
        }

        static func magic(of write: EvenWrite) -> UInt8 {
            guard case .value(let magic)? = root(of: write)?.number(2) else { return 0 }
            return UInt8(truncatingIfNeeded: magic)
        }

        /// What a command after sign-in is, read from its service and its command number.
        static func kind(of write: EvenWrite) -> EvenCommandKind? {
            guard let packet = write.packets.first.flatMap({ EvenPacket.decode($0) }),
                  let command = root(of: write)?.numberOrZero(1) else { return nil }
            switch (packet.service, command) {
            case (EvenService.deviceSettings, 5): return .role
            case (EvenService.deviceSettings, 128): return .timeSync
            case (EvenService.evenHub, 0): return .hub(.createPage)
            case (EvenService.evenHub, 5): return .hub(.updateText)
            case (EvenService.evenHub, 9): return .hub(.shutDownPage)
            case (EvenService.evenHub, 12): return .hub(.heartbeat)
            default: return nil
            }
        }

        /// Every command after sign-in, in the order written.
        var commands: [EvenCommandKind] { writes.compactMap { Self.kind(of: $0) } }
        var lastCommand: EvenCommandKind? { writes.last.flatMap { Self.kind(of: $0) } }
    }

    private func timers(_ effects: [EvenSessionMachine.Effect]) -> [EvenTimer: TimeInterval] {
        var out: [EvenTimer: TimeInterval] = [:]
        for case .startTimer(let timer, let seconds, _) in effects { out[timer] = seconds }
        return out
    }

    // MARK: - All the way

    func testTheHappyPathToAPage() {
        var bench = Bench()
        XCTAssertEqual(bench.machine.phase, .idle)
        let start = bench.handle(.connectRequested(firstPairing: false))
        XCTAssertTrue(start.contains(.connect(.left, generation: 1)))
        XCTAssertTrue(start.contains(.connect(.right, generation: 1)))
        XCTAssertEqual(start.last, .phaseChanged(.connecting))

        XCTAssertTrue(bench.temple(.left, .connected).contains(.discover(.left)))
        XCTAssertTrue(bench.temple(.left, .serviceFound(maximumWriteLength: 244)).contains(.subscribe(.left)))
        XCTAssertTrue(bench.writes.isEmpty, "nothing is written before the temple is subscribed")
        bench.temple(.left, .subscribed)
        XCTAssertEqual(bench.machine.left.phase, .signingIn)
        XCTAssertEqual(bench.writes.count, 1)
        bench.acknowledge(.left)
        XCTAssertEqual(bench.machine.left.phase, .signingIn, "an acknowledgement alone is not signed in")
        bench.push(.left)
        XCTAssertEqual(bench.machine.left.phase, .signedIn)
        XCTAssertEqual(bench.machine.phase, .connecting)
        XCTAssertTrue(bench.commands.isEmpty, "nothing but sign-in until both are in")

        bench.signIn(.right)
        XCTAssertEqual(bench.last.last, .phaseChanged(.preparing))
        XCTAssertTrue(bench.machine.phase.isConnected)
        XCTAssertEqual(bench.commands, [.role])
        bench.answer()
        XCTAssertEqual(bench.commands, [.role, .timeSync])
        XCTAssertEqual(bench.answer().last, .phaseChanged(.ready))
        XCTAssertEqual(bench.commands.count, 2, "no page until there is something to show")

        bench.handle(.show("Hello"))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertTrue(bench.answer().contains(.shown("Hello")))
        XCTAssertTrue(bench.machine.isPageUp)
        bench.handle(.show("Hello again"))
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        bench.answer()
        XCTAssertEqual(bench.machine.shownText, "Hello again")
        XCTAssertNil(bench.machine.failure)
        XCTAssertEqual(bench.machine.records.map(\.outcome), [.written, .accepted, .accepted, .accepted])
    }

    func testThePushMayComeBeforeTheAcknowledgement() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.subscribe(.left)
        bench.push(.left)
        XCTAssertEqual(bench.machine.left.phase, .signingIn)
        bench.acknowledge(.left)
        XCTAssertEqual(bench.machine.left.phase, .signedIn)
        XCTAssertEqual(bench.machine.left.signIn, .signedIn)
        XCTAssertTrue(bench.last.contains(.cancelTimer(.temple(.left))))
    }

    func testOneTemplesAnswersNeverSignInTheOther() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.subscribe(.left)
        bench.subscribe(.right)
        bench.push(.left)
        bench.acknowledge(.right)
        XCTAssertEqual(bench.machine.left.phase, .signingIn)
        XCTAssertEqual(bench.machine.right.phase, .signingIn)
    }

    func testTheRoleGoesToTheRightTempleOnceAfterBothSignedIn() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.signIn(.right)
        XCTAssertTrue(bench.commands.isEmpty, "the right temple alone gets no role")
        bench.signIn(.left)
        XCTAssertEqual(bench.commands, [.role])
        XCTAssertEqual(bench.writes.last?.side, .right)
        bench.answer()
        bench.answer()
        bench.handle(.show("Hello"))
        bench.answer()
        XCTAssertEqual(bench.commands, [.role, .timeSync, .hub(.createPage)])
        XCTAssertTrue(bench.writes.suffix(3).allSatisfy { $0.side == .right }, "every command goes to the right temple")
    }

    func testAFirstPairingTakesTheLeftTempleFirst() {
        var bench = Bench()
        let start = bench.handle(.connectRequested(firstPairing: true))
        XCTAssertTrue(start.contains(.connect(.left, generation: 1)))
        XCTAssertFalse(start.contains(.connect(.right, generation: 1)))
        XCTAssertEqual(bench.machine.right.phase, .waiting)
        bench.temple(.left, .connected)
        let found = bench.temple(.left, .serviceFound(maximumWriteLength: 244))
        XCTAssertEqual(timers(found)[.temple(.left)], EvenSessionMachine.firstPairingTimeout,
                       "iOS may be asking the wearer to accept")
        XCTAssertTrue(bench.temple(.left, .subscribed).contains(.connect(.right, generation: 1)))
    }

    // MARK: - Falling short

    func testAnAcknowledgementWithoutThePushTimesOut() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.signIn(.right)
        bench.subscribe(.left)
        XCTAssertEqual(timers(bench.last)[.temple(.left)], 3)
        bench.acknowledge(.left)
        bench.now += 3
        let effects = bench.timer(.temple(.left))
        XCTAssertTrue(effects.contains(.disconnect(.left)))
        XCTAssertEqual(bench.machine.left.signIn, .acknowledgedOnly)
        XCTAssertEqual(bench.machine.failure, EvenFailure(reason: .signInTimedOut, side: .left))
        XCTAssertEqual(bench.machine.phase, .oneSideConnected(missing: .left))
    }

    func testHowASignInEndedIsKeptForEachTemple() {
        var silent = Bench()
        silent.handle(.connectRequested(firstPairing: false))
        silent.subscribe(.left)
        silent.subscribe(.right)
        silent.push(.right)
        silent.timer(.temple(.left))
        silent.timer(.temple(.right))
        XCTAssertEqual(silent.machine.left.signIn, .noAnswer)
        XCTAssertEqual(silent.machine.right.signIn, .pushedOnly)
        XCTAssertEqual(silent.machine.phase, .disconnected)

        var refused = Bench()
        refused.handle(.connectRequested(firstPairing: false))
        refused.subscribe(.left)
        let sequence = refused.writes.last.flatMap { EvenPacket.decode($0.packets[0]) }?.sequence ?? 0
        refused.temple(.left, .received(EvenFixture.refusal(service: 0x80, sequence: sequence &+ 1, code: 2)))
        XCTAssertEqual(refused.machine.left.phase, .signingIn, "another request's refusal")
        refused.temple(.left, .received(EvenFixture.refusal(service: 0x80, sequence: sequence, code: 2)))
        XCTAssertEqual(refused.machine.left.signIn, .refused)
        XCTAssertEqual(refused.machine.failure?.reason, .signInRefused)

        var failed = Bench()
        failed.handle(.connectRequested(firstPairing: false))
        failed.subscribe(.left)
        failed.temple(.left, .writeFailed(id: 999))
        XCTAssertEqual(failed.machine.left.phase, .signingIn, "another write's failure")
        failed.temple(.left, .writeFailed(id: failed.writes[0].id))
        XCTAssertEqual(failed.machine.left.signIn, .writeFailed)
    }

    func testOneTempleAloneDrawsNothing() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.signIn(.right)
        bench.temple(.left, .couldNotConnect)
        XCTAssertEqual(bench.last.last, .phaseChanged(.oneSideConnected(missing: .left)))
        XCTAssertFalse(bench.machine.phase.isConnected)
        XCTAssertTrue(bench.handle(.show("Hello")).isEmpty)
        XCTAssertTrue(bench.commands.isEmpty)
    }

    func testConnectWithOneSideUpTriesOnlyTheOther() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.signIn(.right)
        bench.temple(.left, .couldNotConnect)
        let again = bench.handle(.connectRequested(firstPairing: false))
        XCTAssertTrue(again.contains(.connect(.left, generation: 2)))
        XCTAssertFalse(again.contains(.connect(.right, generation: 2)))
        XCTAssertNil(bench.machine.failure)
        bench.signIn(.left)
        bench.answer()
        bench.answer()
        XCTAssertEqual(bench.machine.phase, .ready)
        bench.templeInput(.right, type: 0)
        XCTAssertEqual(bench.machine.phase, .ready, "the temple that stayed is still listened to")
    }

    func testEachStepThatFailsSaysWhich() {
        typealias Step = (inout Bench) -> Void
        let table: [(EvenFailure.Reason, Step)] = [
            (.connectTimedOut, { $0.timer(.temple(.left)) }),
            (.couldNotConnect, { $0.temple(.left, .couldNotConnect) }),
            (.discoveryTimedOut, { $0.temple(.left, .connected); $0.timer(.temple(.left)) }),
            (.serviceMissing, { $0.temple(.left, .connected); $0.temple(.left, .serviceMissing) }),
            (.subscribeFailed, {
                $0.temple(.left, .connected)
                $0.temple(.left, .serviceFound(maximumWriteLength: 244))
                $0.temple(.left, .subscribeFailed)
            }),
            (.writeFailed, { $0.subscribe(.left, length: 10) }),
            (.linkDropped, { $0.temple(.left, .connected); $0.temple(.left, .disconnected) }),
        ]
        for (reason, step) in table {
            var bench = Bench()
            bench.handle(.connectRequested(firstPairing: false))
            step(&bench)
            XCTAssertEqual(bench.machine.failure, EvenFailure(reason: reason, side: .left))
            XCTAssertEqual(bench.machine.left.phase, .disconnected, reason.rawValue)
            XCTAssertEqual(bench.machine.phase, .connecting, "the other temple still gets its turn")
        }
    }

    func testAFailedFirstTempleStillLetsTheSecondTry() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: true))
        XCTAssertTrue(bench.temple(.left, .couldNotConnect).contains(.connect(.right, generation: 1)))
        bench.signIn(.right)
        XCTAssertEqual(bench.machine.phase, .oneSideConnected(missing: .left))
    }

    func testDisconnectDuringSignIn() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.subscribe(.left)
        let effects = bench.handle(.disconnectRequested)
        XCTAssertTrue(effects.contains(.disconnect(.left)))
        XCTAssertTrue(effects.contains(.disconnect(.right)))
        XCTAssertTrue(effects.contains(.cancelTimer(.temple(.left))))
        XCTAssertEqual(effects.last, .phaseChanged(.disconnected))
        XCTAssertNil(bench.machine.failure, "the wearer asked for it")
        bench.push(.left)
        bench.acknowledge(.left)
        XCTAssertEqual(bench.machine.left.phase, .disconnected)
        XCTAssertEqual(bench.machine.left.signIn, .dropped)
    }

    func testALinkThatDropsDuringSignInIsRecorded() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.subscribe(.left)
        bench.temple(.left, .disconnected)
        XCTAssertEqual(bench.machine.left.signIn, .dropped)
        XCTAssertEqual(bench.machine.failure, EvenFailure(reason: .linkDropped, side: .left))
    }

    // MARK: - One attempt, and only its own events

    func testAnOldAttemptsEventsAndTimersAreIgnored() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.handle(.disconnectRequested)
        bench.handle(.connectRequested(firstPairing: false))
        XCTAssertEqual(bench.machine.attempt, 2)
        XCTAssertTrue(bench.handle(.temple(.left, .connected, generation: 1)).isEmpty)
        XCTAssertTrue(bench.handle(.temple(.left, .disconnected, generation: 1)).isEmpty)
        XCTAssertTrue(bench.handle(.timerFired(.temple(.left), generation: 1)).isEmpty)
        XCTAssertTrue(bench.handle(.timerFired(.command, generation: 1)).isEmpty)
        XCTAssertEqual(bench.machine.left.phase, .connecting)
        XCTAssertFalse(bench.handle(.temple(.left, .connected, generation: 2)).isEmpty)
    }

    func testAPressDuringAnAttemptOrOnAConnectedPairDoesNothing() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        XCTAssertTrue(bench.handle(.connectRequested(firstPairing: false)).isEmpty)
        bench.handle(.disconnectRequested)
        bench.becomeReady()
        XCTAssertTrue(bench.handle(.connectRequested(firstPairing: false)).isEmpty)
        XCTAssertEqual(bench.machine.attempt, 2)
    }

    /// Trying again is `EvenReconnect`'s decision, not the machine's.
    func testTheMachineNeverReconnectsByItself() {
        var bench = Bench()
        bench.putUpPage()
        for side in EvenSide.allCases {
            let effects = bench.temple(side, .disconnected)
            XCTAssertFalse(effects.contains { if case .connect = $0 { return true } else { return false } })
        }
        XCTAssertEqual(bench.machine.phase, .disconnected)
        XCTAssertEqual(bench.machine.attempt, 1)
    }

    // MARK: - The role and the clock

    func testARoleWithNoAnswerTwiceEndsTheAttempt() {
        var role = Bench()
        role.connectBoth()
        XCTAssertEqual(timers(role.last)[.command], 3)
        role.timer(.command)
        XCTAssertEqual(role.commands, [.role, .role])
        let effects = role.timer(.command)
        XCTAssertTrue(effects.contains(.disconnect(.left)))
        XCTAssertTrue(effects.contains(.disconnect(.right)))
        XCTAssertEqual(role.machine.failure, EvenFailure(reason: .roleTimedOut, side: .right))
        XCTAssertEqual(role.machine.phase, .disconnected)
        XCTAssertEqual(role.machine.records.map(\.outcome), [.timedOut, .timedOut])
    }

    func testAClockWithNoAnswerStillLeavesAWorkingLens() {
        var bench = Bench()
        bench.connectBoth()
        bench.answer()
        XCTAssertEqual(bench.timer(.command).last, .phaseChanged(.ready))
        XCTAssertNil(bench.machine.failure)
        XCTAssertEqual(bench.machine.records.last, EvenCommandRecord(kind: .timeSync, seconds: 0, outcome: .timedOut))
        XCTAssertEqual(bench.commands, [.role, .timeSync], "it is not sent again")
        bench.handle(.show("Hello"))
        XCTAssertTrue(bench.answer().contains(.shown("Hello")))
    }

    func testAClockThatIsRefusedStillLeavesAWorkingLens() {
        var bench = Bench()
        bench.connectBoth()
        bench.answer()
        bench.answer(result: 4)
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertEqual(bench.machine.records.last?.outcome, .refused(code: 4))
    }

    // MARK: - The page

    func testTheHeartbeatKeepsItsFiveSeconds() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show("Hello"))
        XCTAssertNil(timers(bench.last)[.heartbeat], "nothing to keep alive yet")
        XCTAssertEqual(timers(bench.answer())[.heartbeat], 5, "five seconds after the page is up")
        bench.handle(.show("Hello again"))
        XCTAssertNil(timers(bench.last)[.heartbeat])
        XCTAssertNil(timers(bench.answer())[.heartbeat], "an update does not put it off")
        bench.timer(.heartbeat)
        XCTAssertEqual(bench.lastCommand, .hub(.heartbeat))
        XCTAssertEqual(timers(bench.answer())[.heartbeat], 5, "and five after its answer")
        bench.timer(.heartbeat)
        XCTAssertEqual(bench.commands.filter { $0 == .hub(.heartbeat) }.count, 2)
    }

    func testAHeartbeatWaitsForTheCommandInFlightAndGoesBeforeTheNextText() {
        var bench = Bench()
        bench.putUpPage()
        bench.handle(.show("Two"))
        XCTAssertTrue(bench.timer(.heartbeat).isEmpty, "one command at a time")
        bench.handle(.show("Three"))
        bench.answer()
        XCTAssertEqual(bench.lastCommand, .hub(.heartbeat))
        bench.answer()
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        bench.answer()
        XCTAssertEqual(bench.machine.shownText, "Three")
    }

    func testTheThirdHeartbeatInARowWithNoAnswerEndsTheLink() {
        var bench = Bench()
        bench.putUpPage()
        for _ in 0..<2 {
            bench.timer(.heartbeat)
            bench.now += 3
            XCTAssertEqual(timers(bench.timer(.command))[.heartbeat], 5, "the next one keeps the schedule")
            XCTAssertEqual(bench.machine.phase, .ready)
        }
        bench.timer(.heartbeat)
        bench.now += 3
        bench.timer(.command)
        XCTAssertEqual(bench.machine.failure, EvenFailure(reason: .displayTimedOut, side: .right))
        XCTAssertEqual(bench.machine.phase, .disconnected)
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertTrue(bench.last.contains(.cancelTimer(.heartbeat)))
        XCTAssertEqual(bench.machine.records.last,
                       EvenCommandRecord(kind: .hub(.heartbeat), seconds: 3, outcome: .timedOut))
    }

    func testOnlyTheLatestTextIsSent() {
        var bench = Bench()
        bench.handle(.connectRequested(firstPairing: false))
        bench.handle(.show("Early"))
        XCTAssertTrue(bench.writes.isEmpty)
        bench.signIn(.left)
        bench.signIn(.right)
        bench.handle(.show("Later"))
        bench.answer()
        XCTAssertTrue(bench.answer().contains(.phaseChanged(.ready)))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage), "asked for while connecting, drawn once ready")
        for text in ["A", "B", "C"] { bench.handle(.show(text)) }
        XCTAssertTrue(bench.answer().contains(.shown("Later")))
        XCTAssertTrue(bench.answer().contains(.shown("C")))
        XCTAssertEqual(bench.commands, [.role, .timeSync, .hub(.createPage), .hub(.updateText)])
        XCTAssertTrue(bench.handle(.show("C")).isEmpty, "already there")
    }

    func testALongFirstTextIsFinishedByAnUpdate() {
        let text = String(repeating: "word ", count: 300)
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show(text))
        bench.answer()
        XCTAssertEqual(bench.lastCommand, .hub(.updateText))
        XCTAssertTrue(bench.answer().contains(.shown(text)))
        XCTAssertTrue(bench.writes.allSatisfy { $0.packets.allSatisfy { $0.count <= 244 } })
    }

    func testBeingDoneWithTheLensTakesThePageDownAndANewTextMakesAnother() {
        var bench = Bench()
        bench.putUpPage()
        bench.handle(.takePageDown)
        XCTAssertEqual(bench.lastCommand, .hub(.shutDownPage))
        XCTAssertTrue(bench.answer().contains(.cancelTimer(.heartbeat)))
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertTrue(bench.handle(.show("")).isEmpty)
        XCTAssertTrue(bench.handle(.takePageDown).isEmpty)
        XCTAssertTrue(bench.timer(.heartbeat).isEmpty, "a late tick")
        bench.now += 1
        bench.handle(.show("Next"))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        let sessions = bench.writes.filter { Bench.kind(of: $0) == .hub(.createPage) }
            .compactMap { Bench.root(of: $0)?.message(3)?.numberOrZero(7) }
        XCTAssertEqual(sessions, [500, 501], "each page has its own name")
    }

    func testARefusedPageIsNotTriedAgainUntilThereIsSomethingNew() {
        var bench = Bench()
        bench.becomeReady()
        bench.handle(.show("Hello"))
        let effects = bench.answer(result: 3)
        XCTAssertTrue(effects.contains(.notShown))
        XCTAssertEqual(bench.machine.phase, .ready, "the link still answers")
        XCTAssertEqual(bench.machine.failure?.reason, .commandRefused)
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertEqual(bench.commands.count, 3)
        bench.handle(.show("Hello again"))
        XCTAssertEqual(bench.commands.count, 4)
    }

    func testARefusedUpdateMakesThePageAgainWithTheNewText() {
        var bench = Bench()
        bench.putUpPage("One")
        bench.handle(.show("Two"))
        let effects = bench.answer(result: 9)
        XCTAssertFalse(effects.contains(.notShown), "it is still coming")
        XCTAssertTrue(effects.contains(.cancelTimer(.heartbeat)))
        XCTAssertEqual(bench.lastCommand, .hub(.createPage))
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertTrue(bench.answer().contains(.shown("Two")))
        XCTAssertEqual(timers(bench.last)[.heartbeat], 5, "and it is kept alive")
        XCTAssertNil(bench.machine.failure)
    }

    func testLosingOneTempleTakesThePageOffTheOther() {
        var bench = Bench()
        bench.putUpPage()
        let effects = bench.temple(.left, .disconnected)
        XCTAssertEqual(bench.lastCommand, .hub(.shutDownPage))
        XCTAssertEqual(effects.last, .phaseChanged(.oneSideConnected(missing: .left)))
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertTrue(bench.timer(.heartbeat).isEmpty)

        var right = Bench()
        right.putUpPage()
        let before = right.writes.count
        right.temple(.right, .disconnected)
        XCTAssertEqual(right.writes.count, before, "the page went with the temple that held it")
        XCTAssertEqual(right.machine.phase, .oneSideConnected(missing: .right))
    }

    // MARK: - Temple input

    func testInputFromEitherTempleIsReported() {
        var bench = Bench()
        bench.putUpPage()
        bench.templeInput(.left, type: 0)
        XCTAssertEqual(bench.last, [.input(.click)])
        bench.templeInput(.right, type: 2)
        XCTAssertEqual(bench.last, [.input(.scrollDown)])
    }

    func testInputWithNoPageIsNothing() {
        var bench = Bench()
        bench.becomeReady()
        bench.templeInput(.right, type: 0)
        XCTAssertTrue(bench.last.isEmpty)
    }

    func testAPageTheWearerClosesStaysClosed() {
        var bench = Bench()
        bench.putUpPage()
        let close = EvenFixture.systemEventPayload(type: 7, widget: EvenHubPage.widgetID, session: 500)
        let effects = bench.temple(.right, .received(EvenFixture.frame(service: EvenService.evenHub, flags: 1, payload: close)))
        XCTAssertTrue(effects.contains(.pageClosedByGlasses))
        XCTAssertFalse(bench.machine.isPageUp)
        XCTAssertEqual(bench.machine.phase, .ready)
        XCTAssertTrue(bench.timer(.heartbeat).isEmpty)
        XCTAssertEqual(bench.lastCommand, .hub(.createPage), "nothing was sent after it")
    }

    // MARK: - Numbers

    func testMagicsGoRoundWithoutZero() {
        var bench = Bench()
        bench.putUpPage()
        for index in 0..<300 {
            bench.handle(.show("Text \(index)"))
            bench.answer()
        }
        let magics = bench.writes.map { Bench.magic(of: $0) }
        XCTAssertFalse(magics.contains(0))
        XCTAssertEqual(Set(magics).count, 255)
        XCTAssertEqual(bench.machine.shownText, "Text 299")
        XCTAssertEqual(bench.machine.records.count, EvenSessionMachine.recordCapacity)
    }
}
