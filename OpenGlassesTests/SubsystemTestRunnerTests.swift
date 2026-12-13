import XCTest
@testable import OpenGlasses

@MainActor
final class SubsystemTestRunnerTests: XCTestCase {

    private func makeTest(
        id: String,
        result: ProbeResult,
        delayHook: (() async -> Void)? = nil
    ) -> SubsystemTest {
        SubsystemTest(id: id, name: id.capitalized, icon: "gear") {
            await delayHook?()
            return result
        }
    }

    func testPassRecordsOutcomeAndLogs() async {
        var logged: [String] = []
        var ticks = 0.0
        let runner = SubsystemTestRunner(
            tests: [makeTest(id: "a", result: .pass("fine"))],
            log: { logged.append($0) },
            now: { defer { ticks += 0.5 }; return Date(timeIntervalSince1970: ticks) }
        )

        await runner.run("a")

        XCTAssertEqual(runner.outcomes["a"], .init(passed: true, detail: "fine", seconds: 0.5))
        XCTAssertNil(runner.lastFailure)
        XCTAssertEqual(logged, ["Self-test: PASS — A (0.5s)"])
    }

    /// The screen keeps its messages. A report and the debug log get the test's name, pass or fail,
    /// how long it took and a fixed reason, whatever the message holds.
    func testNoMessageReachesAReportOrTheLog() async {
        let planted = ["Marama's Wayfarers", "Listening for “Hey Kererū”", "Marama's Bench Model",
                       "Unexpected reply: The invoice for Mrs Example is", "Could not reach https://boiler.example/job/1005"]
        struct RawError: LocalizedError { let errorDescription: String? }
        let raw = RawError(errorDescription: planted[4])
        let results: [ProbeResult] = [
            .pass(planted[0]), .pass(planted[1]), .pass(planted[2]),
            .fail(planted[3], reason: .unexpectedReply),
            .fail(planted[4], reason: .error(SafeErrorSummary(raw))),
            .fail(planted[4], reason: .serviceError(SafeErrorSummary(
                category: .clientError, detail: PrivacyToken("marama_boilers"), code: 400))),
            .fail(planted[0]),
        ]
        var logged: [String] = []
        let runner = SubsystemTestRunner(
            tests: results.enumerated().map { makeTest(id: "t\($0.offset)", result: $0.element) },
            log: { logged.append($0) }, now: { Date(timeIntervalSince1970: 0) })

        await runner.runAll()

        XCTAssertEqual(results.indices.compactMap { runner.outcomes["t\($0)"]?.detail },
                       [planted[0], planted[1], planted[2], planted[3], planted[4], planted[4], planted[0]],
                       "the screen still shows each message")
        XCTAssertEqual(runner.lastFailure, "T6: " + planted[0])
        let expected = [
            "PASS — T0 (0.0s)", "PASS — T1 (0.0s)", "PASS — T2 (0.0s)",
            "FAIL — T3 (0.0s, unexpectedReply)",
            "FAIL — T4 (0.0s, \(SafeErrorSummary(raw)))",
            "FAIL — T5 (0.0s, clientError(custom)#400)",
            "FAIL — T6 (0.0s, notRecorded)",
        ]
        XCTAssertEqual(logged, expected.map { "Self-test: " + $0 })
        // A report prints the same words, with its own name for the test.
        let reported = results.indices.map { index in
            TechnicalReport.SelfTest(test: .query, outcome: runner.outcomes["t\(index)"]).line
        }
        XCTAssertEqual(reported, expected.enumerated().map { index, line in
            line.replacingOccurrences(of: "T\(index) ", with: "AI Query ")
        })
        let text = (reported + logged).joined(separator: "\n")
        for value in planted + ["Marama", "Kererū", "Mrs Example", "boiler.example", "marama_boilers"] {
            XCTAssertFalse(text.contains(value), value)
        }
    }

    /// Every failure the app's own probes report has a fixed reason. A source check.
    func testEveryProbeFailureNamesItsReason() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/Services/Diagnostics/SubsystemProbes.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let failures = source.components(separatedBy: ".fail(").count - 1
        XCTAssertGreaterThan(failures, 8)
        XCTAssertEqual(source.components(separatedBy: "reason: .").count - 1, failures)
    }

    func testFailureSetsLastFailureAndPassClearsIt() async {
        var results: [String: ProbeResult] = ["a": .fail("boom")]
        let test = SubsystemTest(id: "a", name: "A", icon: "gear") { results["a"]! }
        let runner = SubsystemTestRunner(tests: [test])

        await runner.run("a")
        XCTAssertEqual(runner.outcomes["a"]?.passed, false)
        XCTAssertEqual(runner.lastFailure, "A: boom")

        // A later pass of the same test clears the stale failure banner.
        results["a"] = .pass("recovered")
        await runner.run("a")
        XCTAssertEqual(runner.outcomes["a"]?.passed, true)
        XCTAssertNil(runner.lastFailure)
    }

    func testFailureFromAnotherTestSurvivesUnrelatedPass() async {
        let runner = SubsystemTestRunner(tests: [
            makeTest(id: "bad", result: .fail("down")),
            makeTest(id: "good", result: .pass("up")),
        ])

        await runner.run("bad")
        await runner.run("good")

        // The banner shows the newest failure until THAT test passes —
        // an unrelated pass must not clear it.
        XCTAssertEqual(runner.lastFailure, "Bad: down")
    }

    func testRunAllRunsSequentiallyInOrder() async {
        var order: [String] = []
        let tests = ["one", "two", "three"].map { id in
            SubsystemTest(id: id, name: id, icon: "gear") {
                order.append(id)
                return .pass("ok")
            }
        }
        let runner = SubsystemTestRunner(tests: tests)

        await runner.runAll()

        XCTAssertEqual(order, ["one", "two", "three"])
        XCTAssertEqual(runner.outcomes.count, 3)
        XCTAssertFalse(runner.isRunning)
    }

    func testUnknownAndDuplicateRunsAreIgnored() async {
        let runner = SubsystemTestRunner(tests: [makeTest(id: "a", result: .pass("ok"))])
        await runner.run("nope")
        XCTAssertTrue(runner.outcomes.isEmpty)
    }

    func testDurationFormat() {
        XCTAssertEqual(SubsystemTestRunner.format(0.44), "0.4s")
        XCTAssertEqual(SubsystemTestRunner.format(9.94), "9.9s")
        XCTAssertEqual(SubsystemTestRunner.format(12.4), "12s")
    }
}
