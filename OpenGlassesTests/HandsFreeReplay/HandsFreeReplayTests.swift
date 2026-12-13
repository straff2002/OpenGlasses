import XCTest
@testable import OpenGlasses

/// Plan NT P0 — the hands-free replay, run as it should go and with each known-bad twin.
///
/// The twins are the acceptance's other half: a scenario whose checks pass whatever the harness
/// does proves nothing, so each deliberately wrong fixture must be caught by `findings`.
@MainActor
final class HandsFreeReplayTests: XCTestCase {

    private typealias Replay = HandsFreeReplay
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = ProcedureAnswerFixtures.temporaryRoot("HandsFreeReplayTests")
    }

    override func tearDown() {
        TurnRecorder.reset()
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func replay(_ ending: Replay.Ending, fault: Replay.Fault = .none) async throws -> Replay.Outcome {
        let logger = ProcedureAnswerFixtures.makeLogger(root: root)
        return try await Replay(ending: ending, fault: fault, logger: logger).run()
    }

    /// The latency line the plan asks for, kept beside the test output.
    private func report(_ outcome: Replay.Outcome, _ name: String) {
        for (index, latency) in outcome.latencies.enumerated() {
            let answer = latency.speechToFirstAnswer.map { String(format: "%.2f s", $0) } ?? "none"
            let ack = latency.speechToAcknowledgement.map { String(format: "%.2f s", $0) } ?? "none"
            print("NT P0 \(name) turn \(index + 1): speech end → first audible answer \(answer); acknowledgement \(ack)")
        }
    }

    // MARK: - The scenario

    func testLabelBArrivesAndTheAnswerUsesIt() async throws {
        let outcome = try await replay(.photoArrives)
        report(outcome, "photo arrives")

        XCTAssertEqual(outcome.findings, [])
        XCTAssertEqual(outcome.events, Replay.expectedEvents(.photoArrives))
        XCTAssertEqual(outcome.spoken.filter { Replay.replies.values.contains($0) },
                       [Replay.replies[.a], Replay.replies[.b]].compactMap { $0 },
                       "the follow-up is answered from label B, never from label A")

        // Camera freshness: after the switch, turn 1's snapshot describes a camera that is gone, and
        // the follow-up was asked with no current picture at all.
        XCTAssertEqual(outcome.turnOneSnapshotStillCurrent, false)
        let first = try XCTUnwrap(outcome.records.first?.readinessAtCommit)
        let second = try XCTUnwrap(outcome.records.last?.readinessAtCommit)
        XCTAssertTrue(first.hasFreshVisualEvidence)
        XCTAssertFalse(second.hasFreshVisualEvidence)
        XCTAssertNotEqual(first.session, second.session)

        // Timing comes from the turn's own timeline; the acknowledgement is reported beside it.
        XCTAssertEqual(outcome.turns.count, 2)
        XCTAssertEqual(outcome.latencies[1].speechToFirstAnswer ?? .nan, 3.0, accuracy: 0.001)
        XCTAssertEqual(outcome.latencies[1].speechToAcknowledgement ?? .nan, 0.5, accuracy: 0.001)
        XCTAssertEqual(outcome.latencies[0].speechToFirstAnswer ?? .nan, 8.7, accuracy: 0.001)

        XCTAssertEqual(outcome.finalStepId, "check-current")
    }

    func testTheCameraTimesOutAndTheWearerIsAskedForAFreshView() async throws {
        let outcome = try await replay(.cameraTimesOut)
        report(outcome, "camera times out")

        XCTAssertEqual(outcome.findings, [])
        XCTAssertEqual(outcome.events, Replay.expectedEvents(.cameraTimesOut))
        XCTAssertTrue(outcome.spoken.contains(ReadingCaptureOutcome.spokenUnavailable(.noStill)),
                      "with no picture from this session, the wearer is told so rather than given label A")
        XCTAssertFalse(outcome.spoken.contains(Replay.replies[.b] ?? "-"))
        XCTAssertEqual(outcome.latencies[1].speechToFirstAnswer ?? .nan, 9.9, accuracy: 0.001)
        XCTAssertEqual(outcome.latencies[1].speechToAcknowledgement ?? .nan, 0.5, accuracy: 0.001)
        XCTAssertEqual(outcome.finalStepId, "check-current")
    }

    // MARK: - Known-bad twins: the checks must catch each one

    func testAFixtureThatReusesTheHeldStillIsCaught() async throws {
        for ending in [Replay.Ending.photoArrives, .cameraTimesOut] {
            let findings = try await replay(ending, fault: .reusesHeldStill).findings
            XCTAssertTrue(findings.contains(.acceptedStaleEvidence), "\(ending): \(findings)")
            XCTAssertTrue(findings.contains(.answerNotHeld), "\(ending): \(findings)")
            XCTAssertTrue(findings.contains(.eventOrder), "\(ending): \(findings)")
        }
    }

    func testAFixtureThatTakesALatePhotoIsCaught() async throws {
        for ending in [Replay.Ending.photoArrives, .cameraTimesOut] {
            let findings = try await replay(ending, fault: .takesLatePhoto).findings
            XCTAssertTrue(findings.contains(.acceptedStaleEvidence), "\(ending): \(findings)")
            XCTAssertTrue(findings.contains(.lateCallbackNotDiscarded), "\(ending): \(findings)")
        }
    }

    func testAFixtureThatDeliversEveryFinalIsCaughtAndTheProcedureStillMovesOnce() async throws {
        let outcome = try await replay(.photoArrives, fault: .deliversEveryFinal)
        XCTAssertEqual(outcome.findings, [.eventOrder], "the words were heard twice, which the order shows")
        XCTAssertEqual(outcome.finalStepId, "check-current",
                       "the voice loop takes the same \"next\" delivered twice as one move")
    }

    func testAFixtureThatLetsTheAcknowledgementClaimFirstAudioIsCaught() async throws {
        let outcome = try await replay(.photoArrives, fault: .acknowledgementCountsAsAnswer)
        XCTAssertEqual(outcome.findings, [.acknowledgementCountedAsAnswer])
        XCTAssertEqual(outcome.latencies[1].speechToFirstAnswer ?? .nan, 0.5, accuracy: 0.001,
                       "a quick 'One moment' made a three-second answer read as half a second")
    }
}
