import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P4 — every path through the capture state machine, with a hand-driven clock.
final class HeyCyanCaptureMachineTests: XCTestCase {

    typealias Machine = HeyCyanCaptureMachine

    private func ready(_ strategy: Machine.Strategy = .aiPhotoOnly) -> Machine {
        var machine = Machine(strategy: strategy, quality: .smooth)
        machine.conditions = .init(isConnected: true)
        return machine
    }

    private func sends(_ effects: [Machine.Effect]) -> [CaptureCommand] {
        effects.compactMap { if case .send(let command) = $0 { return command }; return nil }
    }

    private func results(_ effects: [Machine.Effect]) -> [Machine.RequestID: Result<Data, HeyCyanCaptureError>] {
        var out: [Machine.RequestID: Result<Data, HeyCyanCaptureError>] = [:]
        for case .finished(let id, let result) in effects { out[id] = result }
        return out
    }

    private let blocks = HeyCyanPhotoAssemblerTests.blocks()

    /// Shoot → photo-taken → settle → blocks 0, 1, 2 → JPEG.
    func testTheHappyPathOnTheDefaultStrategy() {
        var machine = ready()
        var effects = machine.handle(.request(1), at: 0)
        XCTAssertEqual(sends(effects), [.control(.aiPhoto(quality: .smooth))], "AI photo only: no plain shutter")
        XCTAssertTrue(machine.isBusy)

        // An acknowledgement of FF FF is logged, nothing more.
        effects = machine.handle(.controlReply(.mode(.init(mode: 0x06, status: 0xFF, currentMode: 0xFF))), at: 0.1)
        XCTAssertTrue(sends(effects).isEmpty)
        XCTAssertTrue(results(effects).isEmpty)

        XCTAssertTrue(sends(machine.handle(.tick, at: 2)).isEmpty)
        XCTAssertTrue(sends(machine.handle(.photoTaken, at: 2.5)).isEmpty, "settle before block 0")
        XCTAssertTrue(sends(machine.handle(.tick, at: 2.6)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: 2.76)), [.photoBlock(index: 0)])
        XCTAssertEqual(sends(machine.handle(.block(blocks[0]), at: 2.9)), [.photoBlock(index: 1)])
        XCTAssertEqual(sends(machine.handle(.block(blocks[1]), at: 3.0)), [.photoBlock(index: 2)])
        effects = machine.handle(.block(blocks[2]), at: 3.1)
        guard case .success(let data)? = results(effects)[1] else { return XCTFail("expected a photo") }
        XCTAssertEqual(data.count, 2500)
        XCTAssertFalse(machine.isBusy)
        XCTAssertEqual(machine.phase, .idle)
    }

    func testQualityThenShutterSendsTheShutterAfterTheDelay() {
        var machine = ready(.qualityThenShutter)
        XCTAssertEqual(sends(machine.handle(.request(1), at: 0)), [.control(.aiPhoto(quality: .smooth))])
        XCTAssertTrue(sends(machine.handle(.tick, at: 0.2)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: 0.26)), [.control(.setMode(.photo))])
        _ = machine.handle(.photoTaken, at: 1)
        XCTAssertEqual(sends(machine.handle(.tick, at: 1.3)), [.photoBlock(index: 0)])
    }

    func testQualityThenShutterSkipsTheShutterWhenThePhotoAlreadyCame() {
        var machine = ready(.qualityThenShutter)
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.photoTaken, at: 0.1)
        XCTAssertEqual(sends(machine.handle(.tick, at: 0.36)), [.photoBlock(index: 0)], "no second shutter")
    }

    func testRefusalsBeforeAnythingIsSent() {
        let cases: [(Machine.Conditions, HeyCyanCaptureError)] = [
            (.init(isConnected: false), .notConnected),
            (.init(isConnected: true, isLocked: true), .locked),
            (.init(isConnected: true, microphoneStreamOpen: true), .microphoneOpen),
            (.init(isConnected: true, transferMode: true), .transferMode),
        ]
        for (conditions, expected) in cases {
            var machine = Machine()
            machine.conditions = conditions
            let effects = machine.handle(.request(7), at: 0)
            XCTAssertTrue(sends(effects).isEmpty, "\(expected)")
            XCTAssertEqual(results(effects)[7], .failure(expected))
        }
    }

    func testEveryErrorReadsAsASentence() {
        let all: [HeyCyanCaptureError] = [.locked, .microphoneOpen, .transferMode, .notConnected, .busy,
                                          .photoNotTaken, .transferFailed, .cancelled]
        for error in all {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }

    func testWaitsForTheMicrophoneToCloseBeforeShooting() {
        var machine = ready()
        machine.conditions.photoBlockedUntil = 0.7
        XCTAssertTrue(sends(machine.handle(.request(1), at: 0)).isEmpty)
        XCTAssertTrue(sends(machine.handle(.tick, at: 0.5)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: 0.7)), [.control(.aiPhoto(quality: .smooth))])
    }

    func testReleasesTheGlassesVoiceModeFirst() {
        var machine = ready()
        machine.conditions.glassesVoiceActive = true
        XCTAssertEqual(sends(machine.handle(.request(1), at: 0)), [.control(.setMode(.speechRecognitionStop))])
        XCTAssertTrue(sends(machine.handle(.tick, at: 0.5)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: 0.7)), [.control(.aiPhoto(quality: .smooth))])
    }

    func testNoPhotoTakenWithinSixSecondsFailsAndOwesThePhoto() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        XCTAssertTrue(results(machine.handle(.tick, at: 5.9)).isEmpty)
        let effects = machine.handle(.tick, at: 6)
        XCTAssertEqual(results(effects)[1], .failure(.photoNotTaken))
        XCTAssertNotNil(machine.owedPhotoUntil)

        // The next capture waits; the late event for the first is dropped, then the next one shoots.
        XCTAssertTrue(sends(machine.handle(.request(2), at: 7)).isEmpty, "a photo is still owed")
        // The stale event settles the debt and is not read as the new capture's; only then does it shoot.
        XCTAssertEqual(sends(machine.handle(.photoTaken, at: 9)), [.control(.aiPhoto(quality: .smooth))])
        guard case .awaitingPhotoTaken = machine.phase else { return XCTFail("\(machine.phase)") }
    }

    func testTheOwedWindowExpiresOnItsOwn() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.tick, at: 6)
        _ = machine.handle(.request(2), at: 6.5)
        XCTAssertTrue(sends(machine.handle(.tick, at: 17.9)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: 18.1)), [.control(.aiPhoto(quality: .smooth))])
    }

    func testAMissingBlockIsReRequestedThreeTimesThenRetriedOnce() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.photoTaken, at: 1)
        XCTAssertEqual(sends(machine.handle(.tick, at: 1.25)), [.photoBlock(index: 0)])
        XCTAssertEqual(sends(machine.handle(.block(blocks[0]), at: 1.3)), [.photoBlock(index: 1)])
        var now = 1.3
        for _ in 1...3 {
            now += 1.5
            XCTAssertEqual(sends(machine.handle(.tick, at: now)), [.photoBlock(index: 1)], "same index again")
        }
        now += 1.5
        XCTAssertTrue(sends(machine.handle(.tick, at: now)).isEmpty, "attempt 1 gave up: quiet window")
        guard case .quietBeforeRetry = machine.phase else { return XCTFail("\(machine.phase)") }

        // A late block of attempt 1 stretches the quiet window.
        _ = machine.handle(.block(blocks[1]), at: now + 0.9)
        XCTAssertTrue(sends(machine.handle(.tick, at: now + 1.1)).isEmpty)
        XCTAssertEqual(sends(machine.handle(.tick, at: now + 2.0)), [.photoBlock(index: 0)], "attempt 2 from block 0")
        now += 2.0

        // Attempt 2 completes into a fresh buffer.
        _ = machine.handle(.block(blocks[0]), at: now + 0.1)
        _ = machine.handle(.block(blocks[1]), at: now + 0.2)
        guard case .success? = results(machine.handle(.block(blocks[2]), at: now + 0.3))[1] else {
            return XCTFail("attempt 2 should complete")
        }
    }

    func testTwoFailedAttemptsFailTheCapture() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.photoTaken, at: 0)
        _ = machine.handle(.tick, at: 0.25)
        _ = machine.handle(.block(HeyCyanPhotoBlock(total: 0, index: 0, data: [1])), at: 0.3)
        _ = machine.handle(.tick, at: 1.3)
        XCTAssertEqual(sends(machine.handle(.tick, at: 1.31)), [])
        guard case .fetching = machine.phase else { return XCTFail("\(machine.phase)") }
        let effects = machine.handle(.block(HeyCyanPhotoBlock(total: 0, index: 0, data: [1])), at: 1.4)
        XCTAssertEqual(results(effects)[1], .failure(.transferFailed))
    }

    func testTheAttemptCap() {
        XCTAssertEqual(Machine.attemptCap(total: nil), 10)
        XCTAssertEqual(Machine.attemptCap(total: 5), 10)
        XCTAssertEqual(Machine.attemptCap(total: 20), 15, accuracy: 0.001)
        XCTAssertEqual(Machine.attemptCap(total: 200), 30)
    }

    func testOneAtATimeWithAFifteenSecondQueue() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        XCTAssertTrue(sends(machine.handle(.request(2), at: 0.1)).isEmpty, "queued, not sent")
        XCTAssertEqual(machine.queuedCount, 1)
        // The first never resolves its photo; the second waits out the owed window past the queue cap.
        let effects = machine.handle(.tick, at: 15.2)
        XCTAssertEqual(results(effects)[2], .failure(.busy))
    }

    func testTheNextQueuedCaptureStartsWhenTheFirstFinishes() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.request(2), at: 0)
        _ = machine.handle(.photoTaken, at: 1)
        _ = machine.handle(.tick, at: 1.25)
        _ = machine.handle(.block(blocks[0]), at: 1.3)
        _ = machine.handle(.block(blocks[1]), at: 1.4)
        let effects = machine.handle(.block(blocks[2]), at: 1.5)
        XCTAssertNotNil(results(effects)[1])
        XCTAssertEqual(sends(effects).last, .control(.aiPhoto(quality: .smooth)), "the second shoots at once")
        XCTAssertTrue(machine.isBusy)
    }

    func testLockedFailsTheCaptureAndTheQueue() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.request(2), at: 0)
        let effects = machine.handle(.controlReply(.locked), at: 0.2)
        XCTAssertEqual(results(effects)[1], .failure(.locked))
        XCTAssertEqual(results(effects)[2], .failure(.locked))
        XCTAssertFalse(machine.isBusy)
        XCTAssertEqual(machine.queuedCount, 0)
    }

    func testDisconnectFailsEverything() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.request(2), at: 0)
        machine.conditions.isConnected = false
        let effects = machine.handle(.disconnected, at: 1)
        XCTAssertEqual(results(effects)[1], .failure(.notConnected))
        XCTAssertEqual(results(effects)[2], .failure(.notConnected))
        XCTAssertNil(machine.owedPhotoUntil)
    }

    func testCancellingTheCurrentAndAQueuedCapture() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.request(2), at: 0)
        _ = machine.handle(.request(3), at: 0)
        var effects = machine.handle(.cancel(3), at: 0.1)
        XCTAssertEqual(results(effects)[3], .failure(.cancelled))
        effects = machine.handle(.cancel(1), at: 0.2)
        XCTAssertEqual(results(effects)[1], .failure(.cancelled))
        XCTAssertNotNil(machine.owedPhotoUntil, "the shutter went out, so a photo is owed")
        XCTAssertTrue(sends(effects).isEmpty, "the queued capture waits for the owed photo")
    }

    func testPhotoTakenWithNoCaptureAndStrayBlocksAreIgnored() {
        var machine = ready()
        XCTAssertTrue(sends(machine.handle(.photoTaken, at: 0)).isEmpty)
        XCTAssertTrue(sends(machine.handle(.block(blocks[0]), at: 0)).isEmpty)
        XCTAssertEqual(machine.phase, .idle)
    }

    func testOnlyOneBlockRequestIsEverOutstanding() {
        var machine = ready()
        _ = machine.handle(.request(1), at: 0)
        _ = machine.handle(.photoTaken, at: 0)
        _ = machine.handle(.tick, at: 0.25)
        _ = machine.handle(.block(blocks[0]), at: 0.3)
        // A duplicate of block 0 asks for nothing more.
        XCTAssertTrue(sends(machine.handle(.block(blocks[0]), at: 0.35)).isEmpty)
    }
}
