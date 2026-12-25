import XCTest
@testable import OpenGlasses

/// Plan OQ — the session's life as a pure reducer.
final class GPTLiveSessionMachineTests: XCTestCase {
    private typealias Machine = GPTLiveSessionMachine
    private typealias Fixture = GPTLiveSDPFixture

    /// Drives the reducer and keeps the effects as words that compare.
    private struct Driver {
        var state = Machine.State()

        mutating func send(_ input: Machine.Input) -> [String] {
            let (next, effects) = Machine.reduce(state, input)
            state = next
            return effects.map(Self.describe)
        }

        static func describe(_ effect: Machine.Effect) -> String {
            switch effect {
            case .makeOffer(let video): return "offer video=\(video)"
            case .postOffer: return "post"
            case .applyAnswer: return "answer"
            case .send(let command): return "send \(command.json["type"] as? String ?? "")"
            case .armTimeout(let timer, let seconds): return "arm \(timer.rawValue) \(Int(seconds))"
            case .cancelTimeout(let timer): return "cancel \(timer.rawValue)"
            case .report(.ended(let reason)): return "report ended \(reason)"
            case .report(let report): return "report \(report)"
            case .releaseTransport: return "release"
            }
        }
    }

    private static let cancelAll = ["cancel iceGathering", "cancel sessionStarted", "cancel sessionClosed"]

    private func connecting(video: Bool = true, answer: String = Fixture.answer) -> Driver {
        var driver = Driver()
        _ = driver.send(.start(.init(offersVideo: video)))
        _ = driver.send(.offerReady(sdp: Fixture.offer))
        _ = driver.send(.created(sessionID: "live_1", answerSDP: answer))
        return driver
    }

    private func ready() -> Driver {
        var driver = connecting()
        _ = driver.send(.event(.started(sessionID: "live_1", eagerness: "medium")))
        return driver
    }

    func testAStartRunsInOrder() {
        var driver = Driver()
        XCTAssertEqual(driver.send(.start(.init(offersVideo: true))), ["arm iceGathering 10", "offer video=true"])
        XCTAssertEqual(driver.send(.offerReady(sdp: Fixture.offer)), ["cancel iceGathering", "post"])
        XCTAssertEqual(driver.state.phase, .creating)
        XCTAssertEqual(driver.send(.created(sessionID: "live_1", answerSDP: Fixture.answer)),
                       ["arm sessionStarted 20", "answer"])
        XCTAssertEqual(driver.send(.channelOpened), [], "an open channel is not a started session")
        XCTAssertEqual(driver.state.phase, .connecting)
        XCTAssertEqual(driver.send(.event(.started(sessionID: "live_1", eagerness: nil))),
                       ["cancel sessionStarted", "report ready"])
        XCTAssertEqual(driver.state.phase, .ready(standby: false))
        XCTAssertEqual(driver.state.videoAccepted, true)
    }

    func testCommandsWaitForTheSessionAndKeepTheirOrder() {
        var driver = connecting()
        XCTAssertEqual(driver.send(.command(.thinkingAppend(content: "a", delegationID: nil, eventID: "1"))), [])
        XCTAssertEqual(driver.send(.command(.mute(eventID: "2"))), [])
        XCTAssertEqual(driver.send(.event(.started(sessionID: nil, eagerness: nil))),
                       ["cancel sessionStarted", "send session.thinking.append", "send session.input_audio.mute",
                        "report ready"])
        XCTAssertEqual(driver.send(.command(.unmute(eventID: "3"))), ["send session.input_audio.unmute"])
    }

    func testAnOfferWithoutH264StillConnectsForVoice() {
        var driver = Driver()
        _ = driver.send(.start(.init(offersVideo: true)))
        let sdp = Fixture.sdp(Fixture.audio, Fixture.vp8, Fixture.channel)
        XCTAssertEqual(driver.send(.offerReady(sdp: sdp)), ["cancel iceGathering", "report videoUnavailable", "post"])
        XCTAssertEqual(driver.send(.created(sessionID: "s", answerSDP: Fixture.answer)),
                       ["arm sessionStarted 20", "answer"], "said once")
        XCTAssertEqual(driver.state.videoAccepted, false)
    }

    func testAnAnswerThatRefusesVideoStillConnectsForVoice() {
        var driver = Driver()
        _ = driver.send(.start(.init(offersVideo: true)))
        _ = driver.send(.offerReady(sdp: Fixture.offer))
        XCTAssertEqual(driver.send(.created(sessionID: "s", answerSDP: Fixture.answerWithoutVideo)),
                       ["arm sessionStarted 20", "answer", "report videoUnavailable"])
        XCTAssertEqual(driver.state.phase, .connecting)
        XCTAssertEqual(driver.state.videoAccepted, false)
    }

    func testVideoIsNotMissedWhenItWasNotOffered() {
        let driver = connecting(video: false, answer: Fixture.sdp(Fixture.audio, Fixture.channel))
        XCTAssertNil(driver.state.videoAccepted)
        XCTAssertEqual(driver.state.phase, .connecting)
    }

    func testAnOfferWithNoAudioOrChannelEnds() {
        for sdp in [Fixture.sdp(Fixture.h264, Fixture.channel), Fixture.sdp(Fixture.audio, Fixture.h264)] {
            var driver = Driver()
            _ = driver.send(.start(.init(offersVideo: true)))
            _ = driver.send(.offerReady(sdp: sdp))
            XCTAssertEqual(driver.state.phase, .closed(.offerFailed))
        }
    }

    func testEachWayAStartFails() {
        var offer = Driver()
        _ = offer.send(.start(.init(offersVideo: false)))
        XCTAssertEqual(offer.send(.offerFailed),
                       Self.cancelAll + ["release", "report ended offerFailed"])
        XCTAssertEqual(offer.state.phase, .closed(.offerFailed))

        var refused = Driver()
        _ = refused.send(.start(.init(offersVideo: false)))
        _ = refused.send(.offerReady(sdp: Fixture.offer))
        _ = refused.send(.createFailed(.noAccess))
        XCTAssertEqual(refused.state.phase, .closed(.startFailed(.noAccess)))

        var startup = connecting()
        _ = startup.send(.event(.error(code: "invalid_model", message: "m", param: nil, clientEventID: nil)))
        XCTAssertEqual(startup.state.phase, .closed(.startFailed(.noAccess)))
    }

    func testTheTimeLimits() {
        var gathering = Driver()
        _ = gathering.send(.start(.init(offersVideo: false)))
        XCTAssertEqual(gathering.send(.timeout(.sessionStarted)), [], "not this phase's timer")
        _ = gathering.send(.timeout(.iceGathering))
        XCTAssertEqual(gathering.state.phase, .closed(.timedOut(.iceGathering)))

        var starting = connecting()
        _ = starting.send(.timeout(.sessionStarted))
        XCTAssertEqual(starting.state.phase, .closed(.timedOut(.sessionStarted)))
    }

    func testStandbyAndWaking() {
        var driver = ready()
        XCTAssertEqual(driver.send(.event(.paused)), ["report standby"])
        XCTAssertEqual(driver.state.phase, .ready(standby: true))
        XCTAssertEqual(driver.send(.event(.paused)), [])
        XCTAssertEqual(driver.send(.event(.resumed)), ["report awake"])
        XCTAssertEqual(driver.state.phase, .ready(standby: false))
    }

    func testStoppingWaitsForTheLastWordOnCost() {
        var driver = ready()
        XCTAssertEqual(driver.send(.stop), ["arm sessionClosed 15", "send session.close"])
        XCTAssertEqual(driver.send(.stop), [])
        XCTAssertEqual(driver.send(.command(.mute(eventID: "1"))), [], "nothing after the close")
        _ = driver.send(.event(.closed(reason: .closeRequested, usage: GPTLiveUsage(seconds: 20))))
        XCTAssertEqual(driver.state.phase, .closed(.ended))
        XCTAssertTrue(driver.state.finalUsageConfirmed)
    }

    func testAStopThatIsNeverAnsweredEndsUnconfirmed() {
        for input in [Machine.Input.timeout(.sessionClosed), .mediaDisconnected] {
            var driver = ready()
            _ = driver.send(.stop)
            XCTAssertTrue(driver.send(input).contains("release"))
            XCTAssertEqual(driver.state.phase, .closed(.ended))
            XCTAssertFalse(driver.state.finalUsageConfirmed)
        }
    }

    func testStoppingBeforeTheSessionStartedSendsNothing() {
        var driver = connecting()
        XCTAssertEqual(driver.send(.stop), Self.cancelAll + ["release", "report ended ended"])
        XCTAssertEqual(driver.state.phase, .closed(.ended))
    }

    func testEachFarEndClose() {
        let cases: [(GPTLiveEvent.CloseReason, Machine.EndReason, Bool)] = [
            (.connectionLost, .lost, true), (.expired, .expired, true), (.content, .content, false),
            (.remoteHangup, .ended, false), (.unknown, .ended, false),
        ]
        for (reason, end, recoverable) in cases {
            var driver = ready()
            _ = driver.send(.event(.closed(reason: reason, usage: nil)))
            XCTAssertEqual(driver.state.phase, .closed(end), reason.rawValue)
            XCTAssertEqual(end.isRecoverable, recoverable, reason.rawValue)
        }
    }

    func testALostConnectionIsReportedAsLost() {
        var driver = ready()
        XCTAssertEqual(driver.send(.mediaDisconnected), Self.cancelAll + ["release", "report lost"])
        XCTAssertEqual(driver.state.phase, .closed(.lost))
    }

    func testAnErrorInARunningSessionLeavesItOpen() {
        var driver = ready()
        XCTAssertEqual(driver.send(.event(.error(code: "unknown_parameter", message: nil, param: nil,
                                                 clientEventID: nil))), [])
        XCTAssertEqual(driver.state.phase, .ready(standby: false))
    }

    func testNothingMovesAClosedSession() {
        var driver = ready()
        _ = driver.send(.mediaDisconnected)
        let inputs: [Machine.Input] = [
            .start(.init(offersVideo: true)), .offerReady(sdp: Fixture.offer), .offerFailed,
            .created(sessionID: "s", answerSDP: Fixture.answer), .createFailed(.unreachable), .channelOpened,
            .event(.started(sessionID: nil, eagerness: nil)), .event(.closed(reason: .content, usage: nil)),
            .command(.close), .mediaDisconnected, .timeout(.sessionClosed), .stop,
        ]
        for input in inputs {
            XCTAssertEqual(driver.send(input), [])
            XCTAssertEqual(driver.state.phase, .closed(.lost))
        }
    }

    func testNoCommandStartsASession() {
        var driver = Driver()
        var sent = driver.send(.start(.init(offersVideo: true)))
        sent += driver.send(.offerReady(sdp: Fixture.offer))
        sent += driver.send(.created(sessionID: "s", answerSDP: Fixture.answer))
        sent += driver.send(.channelOpened)
        XCTAssertFalse(sent.contains { $0.hasPrefix("send") })
    }
}

/// Plan OQ — what a replacement session is told, and when to stop trying.
final class GPTLiveRecoveryTests: XCTestCase {

    private func turns(_ count: Int, length: Int = 5) -> [GPTLiveTurn] {
        (0..<count).map { index in
            let text = "\(index)" + String(repeating: "x", count: length)
            return index.isMultiple(of: 2) ? .wearer(text: text, startMs: index, endMs: index)
                : .model(text: text, startMs: index, endMs: index)
        }
    }

    func testTheHistoryStartsWithTheNoteThenTheTurnsInOrder() {
        let seed = GPTLiveRecovery.seed([.wearer(text: "Where is it?", startMs: 0, endMs: 1),
                                         .model(text: "On your left.", startMs: 2, endMs: 3)])
        XCTAssertEqual(seed, [
            .init(role: .developer, text: "This conversation was reconnected. The turns below happened before the "
                  + "break. You have no picture from before it: if the view matters, look again."),
            .init(role: .user, text: "Where is it?"),
            .init(role: .assistant, text: "On your left."),
        ])
    }

    func testNothingToCarryIsNoHistory() {
        XCTAssertEqual(GPTLiveRecovery.seed([]), [])
        XCTAssertEqual(GPTLiveRecovery.seed([.wearer(text: "  ", startMs: 0, endMs: 1)]), [])
    }

    func testTheNewestFortyMessagesAreKept() throws {
        let seed = GPTLiveRecovery.seed(turns(100))
        XCTAssertEqual(seed.count, 40)
        XCTAssertEqual(seed.first?.role, .developer)
        XCTAssertTrue(try XCTUnwrap(seed.last).text.hasPrefix("99"))
        XCTAssertTrue(seed[1].text.hasPrefix("61"))
    }

    func testLongTurnsAreKeptWholeWithinTheBudget() {
        let long = turns(20, length: 2999)
        let seed = GPTLiveRecovery.seed(long)
        let tokens = seed.map { GPTLiveTokens.estimate($0.text) }.reduce(0, +)
        XCTAssertLessThanOrEqual(tokens, GPTLiveRecovery.maxTokens)
        XCTAssertGreaterThan(seed.count, 2)
        let originals = Set(long.map(\.text))
        XCTAssertTrue(seed.dropFirst().allSatisfy { originals.contains($0.text) })
        XCTAssertEqual(seed.last?.text, long.last?.text)
    }

    func testTheLadderIsTheRealtimePathsAndContentNeverRetries() {
        XCTAssertEqual(GPTLiveRecovery.policy.maxAttempts, 10)
        XCTAssertEqual(GPTLiveRecovery.policy.maxBackoffSeconds, 30)
        for reason in [GPTLiveSessionMachine.EndReason.lost, .expired, .startFailed(.unreachable)] {
            XCTAssertTrue(GPTLiveRecovery.shouldRetry(attempt: 1, reason: reason))
            XCTAssertTrue(GPTLiveRecovery.shouldRetry(attempt: 10, reason: reason))
            XCTAssertFalse(GPTLiveRecovery.shouldRetry(attempt: 11, reason: reason))
        }
        for reason in [GPTLiveSessionMachine.EndReason.content, .ended, .startFailed(.keyRejected),
                       .startFailed(.noAccess), .offerFailed] {
            XCTAssertFalse(GPTLiveRecovery.shouldRetry(attempt: 1, reason: reason))
        }
    }
}
