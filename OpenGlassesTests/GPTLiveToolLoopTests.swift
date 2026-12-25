import XCTest
@testable import OpenGlasses

/// Plan OQ — delegated function calls: every call run once, one result each, one continue a round.
final class GPTLiveToolLoopTests: XCTestCase {

    private func call(_ id: String, delegation: String? = "d") -> GPTLiveEvent {
        .functionCall(GPTLiveFunctionCall(delegationID: delegation, callID: id, name: "tool", argumentsJSON: "{}"))
    }

    private func created(_ response: String, delegation: String? = "d") -> GPTLiveEvent {
        .responseCreated(delegationID: delegation, responseID: response)
    }

    private func completed(_ response: String, delegation: String? = "d") -> GPTLiveEvent {
        .responseCompleted(delegationID: delegation, responseID: response, inputTokens: nil, outputTokens: nil)
    }

    /// "run a", "result a", "continue": the outputs in a form that compares.
    private func describe(_ outputs: [GPTLiveToolLoop.Output]) -> [String] {
        outputs.map { output in
            switch output {
            case .run(let call): return "run \(call.callID)"
            case .send(.toolResult(let id, _, _)): return "result \(id)"
            case .send(.continueBackend): return "continue"
            case .send: return "other"
            }
        }
    }

    func testOneCallIsRunAnsweredAndContinued() {
        var loop = GPTLiveToolLoop()
        XCTAssertEqual(describe(loop.handle(created("r1"))), [])
        XCTAssertEqual(describe(loop.handle(call("a"))), ["run a"])
        XCTAssertEqual(describe(loop.handle(completed("r1"))), [])
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "ok")), ["result a", "continue"])
    }

    func testAResultBeforeTheResponseCompletesWaitsToContinue() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1"))
        _ = loop.handle(call("a"))
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "ok")), ["result a"])
        XCTAssertEqual(describe(loop.handle(call("b"))), ["run b"])
        XCTAssertEqual(describe(loop.handle(completed("r1"))), [])
        XCTAssertEqual(describe(loop.toolFinished(callID: "b", output: "ok")), ["result b", "continue"])
    }

    func testSeveralCallsContinueOnceAfterTheLast() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1"))
        for id in ["a", "b", "c"] { _ = loop.handle(call(id)) }
        _ = loop.handle(completed("r1"))
        XCTAssertEqual(describe(loop.toolFinished(callID: "c", output: "")), ["result c"])
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "")), ["result a"])
        XCTAssertEqual(describe(loop.toolFinished(callID: "b", output: "")), ["result b", "continue"])
        XCTAssertEqual(describe(loop.handle(completed("r1"))), [])
    }

    func testAResponseWithNoCallsNeedsNothing() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1"))
        XCTAssertEqual(describe(loop.handle(completed("r1"))), [])
    }

    func testTheNextRoundIsAnsweredTheSameWay() {
        var loop = GPTLiveToolLoop()
        for (response, id) in [("r1", "a"), ("r2", "b")] {
            _ = loop.handle(created(response))
            XCTAssertEqual(describe(loop.handle(call(id))), ["run \(id)"])
            _ = loop.handle(completed(response))
            XCTAssertEqual(describe(loop.toolFinished(callID: id, output: "")), ["result \(id)", "continue"])
        }
    }

    func testDuplicateCallsAndStrangeResultsAreIgnored() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1"))
        _ = loop.handle(call("a"))
        XCTAssertEqual(describe(loop.handle(call("a"))), [])
        XCTAssertEqual(describe(loop.toolFinished(callID: "zzz", output: "")), [])
        _ = loop.handle(completed("r1"))
        _ = loop.toolFinished(callID: "a", output: "")
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "again")), [])
        XCTAssertEqual(describe(loop.handle(call("a"))), [], "a redelivered call must not run again")
    }

    func testTwoDelegationsAtOnceAreKeptApart() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1", delegation: "d1"))
        _ = loop.handle(created("r2", delegation: "d2"))
        _ = loop.handle(call("a", delegation: "d1"))
        _ = loop.handle(call("b", delegation: "d2"))
        _ = loop.handle(completed("r2", delegation: "d2"))
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "")), ["result a"])
        XCTAssertEqual(describe(loop.toolFinished(callID: "b", output: "")), ["result b", "continue"])
        XCTAssertEqual(describe(loop.handle(completed("r1", delegation: "d1"))), ["continue"])
    }

    func testAFailedResponseIsNotContinued() {
        var loop = GPTLiveToolLoop()
        _ = loop.handle(created("r1"))
        _ = loop.handle(call("a"))
        _ = loop.handle(.otherResponseEvent(delegationID: "d", responseID: "r1", type: "response.failed"))
        XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "")), [])
    }

    func testNothingIsSentAfterClosing() {
        for viaEvent in [true, false] {
            var loop = GPTLiveToolLoop()
            _ = loop.handle(created("r1"))
            _ = loop.handle(call("a"))
            _ = loop.handle(completed("r1"))
            if viaEvent { _ = loop.handle(.closed(reason: .expired, usage: nil)) } else { loop.close() }
            XCTAssertEqual(describe(loop.toolFinished(callID: "a", output: "late")), [])
            XCTAssertEqual(describe(loop.handle(call("b"))), [])
        }
    }

    func testEventIDsAreDifferent() {
        var loop = GPTLiveToolLoop(idPrefix: "t")
        _ = loop.handle(created("r1"))
        _ = loop.handle(call("a"))
        _ = loop.handle(completed("r1"))
        let ids = loop.toolFinished(callID: "a", output: "").compactMap { output -> String? in
            guard case .send(let command) = output else { return nil }
            return command.json["event_id"] as? String
        }
        XCTAssertEqual(ids, ["t_result_1", "t_continue_2"])
    }
}

/// Plan OQ — turns out of transcript fragments, by speaker and gap.
final class GPTLiveTurnGrouperTests: XCTestCase {

    func testFragmentsWithinTheGapAreOneTurnExactlyAsReceived() {
        var grouper = GPTLiveTurnGrouper()
        XCTAssertEqual(grouper.add(.wearer, text: "What is", startMs: 1000, endMs: 1200), [])
        XCTAssertEqual(grouper.add(.wearer, text: "  that", startMs: 2700, endMs: 2900), [], "exactly the gap")
        XCTAssertEqual(grouper.add(.wearer, text: "?", startMs: 2900, endMs: 2950), [])
        XCTAssertEqual(grouper.finish(), [.wearer(text: "What is  that?", startMs: 1000, endMs: 2950)])
        XCTAssertFalse(grouper.hasOpenTurn)
    }

    func testALongerGapStartsANewTurn() {
        var grouper = GPTLiveTurnGrouper()
        _ = grouper.add(.wearer, text: "One.", startMs: 0, endMs: 500)
        XCTAssertEqual(grouper.add(.wearer, text: "Two.", startMs: 2001, endMs: 2500),
                       [.wearer(text: "One.", startMs: 0, endMs: 500)])
        XCTAssertEqual(grouper.finish(), [.wearer(text: "Two.", startMs: 2001, endMs: 2500)])
    }

    /// Full duplex: talking over the model ends neither turn.
    func testBothSpeakersCanBeMidTurn() {
        var grouper = GPTLiveTurnGrouper()
        XCTAssertEqual(grouper.add(.model, text: "It is ", startMs: 1000, endMs: 1400), [])
        XCTAssertEqual(grouper.add(.wearer, text: "Wait", startMs: 1200, endMs: 1500), [])
        XCTAssertEqual(grouper.add(.model, text: "a door.", startMs: 1400, endMs: 1900), [])
        XCTAssertEqual(grouper.finish(), [.model(text: "It is a door.", startMs: 1000, endMs: 1900),
                                          .wearer(text: "Wait", startMs: 1200, endMs: 1500)])
    }

    func testFlushEndsOnlyTheQuietSpeaker() {
        var grouper = GPTLiveTurnGrouper(gapMs: 1000)
        _ = grouper.add(.wearer, text: "Hello", startMs: 0, endMs: 400)
        _ = grouper.add(.model, text: "Hi", startMs: 900, endMs: 1200)
        XCTAssertEqual(grouper.flush(nowMs: 1400), [])
        XCTAssertEqual(grouper.flush(nowMs: 1401), [.wearer(text: "Hello", startMs: 0, endMs: 400)])
        XCTAssertTrue(grouper.hasOpenTurn)
        XCTAssertEqual(grouper.flush(nowMs: 9000), [.model(text: "Hi", startMs: 900, endMs: 1200)])
    }

    func testAnEmptyFragmentOpensNothing() {
        var grouper = GPTLiveTurnGrouper()
        _ = grouper.add(.wearer, text: "", startMs: 0, endMs: 100)
        XCTAssertEqual(grouper.finish(), [])
    }
}
