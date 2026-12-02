import XCTest
@testable import OpenGlasses

/// Plan MV P1: a tool's own reply ends a local turn, word for word, and goes no further than its
/// call.
final class LocalToolLoopExactReplyTests: XCTestCase {

    private typealias Result = LocalToolLoop.ExecutionResult

    private func call(_ name: String, _ arguments: [String: Any] = [:]) -> LocalToolCallEvent {
        LocalToolCallEvent(name: name, arguments: arguments)
    }

    /// Runs a turn over scripted generations and results, and counts the generations.
    private func run(_ generations: [LocalToolLoop.Generation], history: [LocalToolLoop.Message] = [],
                     turn: String = "what's the manifold", results: [String: Result]) async throws
        -> (outcome: LocalToolLoop.Outcome, generated: Int) {
        var left = generations
        var generated = 0
        var configuration = LocalToolLoop.Configuration()
        configuration.missText = "missed"
        configuration.assistantName = "Avenkin"
        let outcome = try await LocalToolLoop.run(
            history: history, userMessage: turn, configuration: configuration,
            generateTurn: { _ in
                generated += 1
                return left.isEmpty ? LocalToolLoop.Generation(text: "nothing left") : left.removeFirst()
            },
            execute: { results[$0.name] ?? Result(text: "no such tool", isError: true) })
        return (outcome, generated)
    }

    private let value = LocalToolLoop.ExactReply(text: "Manifold pressure 0.30 to 0.85.", isRequired: true)

    func testARequiredReplyEndsTheTurnWithNothingGeneratedAfterIt() async throws {
        let (outcome, generated) = try await run(
            [.init(text: "It's 3.5, and I have logged it.", toolCalls: [call("table_lookup")]), .init(text: "It's 9.")],
            results: ["table_lookup": Result(text: "the model's copy", exact: value)])
        XCTAssertEqual(outcome.text, value.text)
        XCTAssertEqual(outcome.endReason, .exactAnswer)
        XCTAssertEqual(generated, 1)
        XCTAssertEqual(outcome.transcript.last, .assistant(value.text))
        XCTAssertFalse(outcome.text.contains("3.5"), "the words beside the call are never said")
    }

    func testAResultWithNoReplyOrThatFailedGoesToTheModel() async throws {
        for result in [Result(text: "a result"), Result(text: "Error: no", isError: true, exact: value)] {
            let (outcome, generated) = try await run(
                [.init(text: "", toolCalls: [call("table_lookup")]), .init(text: "I couldn't find it.")],
                results: ["table_lookup": result])
            XCTAssertEqual(outcome.text, "I couldn't find it.")
            XCTAssertEqual(outcome.endReason, .answered)
            XCTAssertEqual(generated, 2)
        }
    }

    /// The claim check still reads a reply the model wrote.
    func testAFalseClaimWithNoExactReplyIsStillNeverSaid() async throws {
        let claim = "I have logged the reading."
        let (outcome, _) = try await run(
            [.init(text: "", toolCalls: [call("table_lookup")]), .init(text: claim), .init(text: claim)],
            results: ["table_lookup": Result(text: "a result")])
        XCTAssertEqual(outcome.text, "missed")
        XCTAssertEqual(outcome.endReason, .unbackedClaim)
    }

    /// And a printed value that happens to read like one isn't one.
    func testAnExactReplyIsNotTakenForAClaim() async throws {
        let printed = LocalToolLoop.ExactReply(text: "E9: Fault recorded. I will calculate it.", isRequired: true)
        let (outcome, _) = try await run([.init(text: "", toolCalls: [call("table_lookup")])],
                                         results: ["table_lookup": Result(text: "x", exact: printed)])
        XCTAssertEqual(outcome.text, printed.text)
    }

    func testEveryCallOfTheTurnIsSaidInOrder() async throws {
        let recorded = Result(text: "Recorded line pressure 7.0.")
        let (outcome, _) = try await run(
            [.init(text: "", toolCalls: [call("reading", ["action": "record_reading", "value": "7.0"]),
                                         call("table_lookup")])],
            turn: "log line pressure 7.0 and look up the manifold",
            results: ["reading": recorded, "table_lookup": Result(text: "x", exact: value)])
        XCTAssertEqual(outcome.text, recorded.text + "\n\n" + value.text)
    }

    func testACallThatCannotBeSaidIsMentioned() {
        func executed(_ name: String, _ result: Result) -> LocalToolLoop.Executed {
            .init(call: .init(id: "1", name: name, arguments: [:]), result: result)
        }
        let found = executed("table_lookup", Result(text: "x", exact: value))
        for other in [Result(text: "line one\nline two"), Result(text: "Error: no", isError: true)] {
            XCTAssertEqual(LocalToolLoop.exactReply(for: [found, executed("manual_lookup", other)]),
                           value.text + "\n\n" + LocalToolLoop.restNotSaid)
        }
        XCTAssertEqual(LocalToolLoop.exactReply(for: [found, found]), value.text, "said once")
        XCTAssertNil(LocalToolLoop.exactReply(for: []))
        XCTAssertNil(LocalToolLoop.exactReply(for: [executed("reading", Result(text: "Recorded."))]))
    }

    /// A reading's comparison is extra: it is dropped when the model has more to say.
    func testAnOptionalReplyGivesWayToTheModel() {
        func executed(_ name: String, _ result: Result) -> LocalToolLoop.Executed {
            .init(call: .init(id: "1", name: name, arguments: [:]), result: result)
        }
        let compared = LocalToolLoop.ExactReply(text: "Recorded. That's inside the manual's printed range.", isRequired: false)
        let reading = executed("reading", Result(text: "Recorded.", exact: compared))
        XCTAssertEqual(LocalToolLoop.exactReply(for: [reading]), compared.text)
        XCTAssertNil(LocalToolLoop.exactReply(for: [reading, executed("manual_lookup", Result(text: "one\ntwo"))]))
        XCTAssertEqual(LocalToolLoop.exactReply(for: [reading, executed("table_lookup", Result(text: "x", exact: value))]),
                       compared.text + "\n\n" + value.text)
    }

    /// The next turn starts with nothing of the last one's but what was said.
    func testTheNextTurnHasNoneOfIt() async throws {
        let (first, _) = try await run([.init(text: "", toolCalls: [call("table_lookup")])],
                                       results: ["table_lookup": Result(text: "x", exact: value)])
        XCTAssertEqual(first.endReason, .exactAnswer)
        let (next, _) = try await run([.init(text: "You're welcome.")], history: first.transcript, turn: "thanks", results: [:])
        XCTAssertEqual(next.text, "You're welcome.")
        XCTAssertEqual(next.endReason, .answered)
    }

    // MARK: - The slot

    func testAReplyIsReadOnlyByItsOwnCall() async {
        ExactToolReply.record(.init("outside"), isRequired: true)
        let (first, reply) = await ExactToolReply.collect(for: "table_lookup") { () async -> Int in
            ExactToolReply.record(.init("inside"), isRequired: true)
            return 1
        }
        XCTAssertEqual(first, 1)
        XCTAssertEqual(reply?.exact, .init(text: "inside", isRequired: true))
        let (_, next) = await ExactToolReply.collect(for: "table_lookup") { () async -> Int in 2 }
        XCTAssertNil(next, "nothing is left for the next call")
        XCTAssertNil(ExactToolReply.slot)
    }

    func testOnlyTheNamedToolsCanGiveOne() async {
        for tool in ["web_search", "manual_lookup", "a_custom_tool"] {
            let (_, reply) = await ExactToolReply.collect(for: tool) { () async -> Int in
                ExactToolReply.record(.init("text"), isRequired: true)
                return 1
            }
            XCTAssertNil(reply, tool)
        }
    }

    /// A call that outlives its timeout writes into a slot nobody reads.
    func testALateReplyGoesNowhere() async {
        let late = AsyncStream<Void>.makeStream()
        let (task, reply) = await ExactToolReply.collect(for: "table_lookup") { () async -> Task<Void, Never> in
            Task {
                for await _ in late.stream { break }
                ExactToolReply.record(.init("late"), isRequired: true)
            }
        }
        XCTAssertNil(reply)
        let (_, next) = await ExactToolReply.collect(for: "table_lookup") { () async -> Int in
            late.continuation.yield()
            await task.value
            return 1
        }
        XCTAssertNil(next)
    }
}
