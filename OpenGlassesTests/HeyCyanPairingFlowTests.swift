import Foundation
import XCTest
@testable import OpenGlasses

/// Plan OC P1 — the HeyCyan pairing flow: notes, scan, pick, connect, the lock and a test photo.
/// Every effect answers one press; nothing loops, retries or touches the authorisation.
final class HeyCyanPairingFlowTests: XCTestCase {

    private let glasses = UUID()

    private func connected(lock: HeyCyanLockState = .open) -> HeyCyanPairingFlow {
        var flow = HeyCyanPairingFlow()
        _ = flow.handle(.begin)
        _ = flow.handle(.pick(glasses))
        _ = flow.handle(.linkPhase(.connecting))
        _ = flow.handle(.linkPhase(.ready))
        _ = flow.handle(.lock(lock))
        return flow
    }

    func testTheNotesComeFirstThenAScan() {
        var flow = HeyCyanPairingFlow()
        XCTAssertEqual(flow.stage, .beforeYouStart)
        XCTAssertTrue(flow.handle(.linkPhase(.ready)).isEmpty, "the notes stay up until the wearer continues")
        XCTAssertEqual(flow.stage, .beforeYouStart)
        XCTAssertEqual(flow.handle(.begin), [.startScan])
        XCTAssertEqual(flow.stage, .choosing)
        XCTAssertTrue(flow.handle(.begin).isEmpty, "Continue once")
    }

    func testARememberedPairConnectsInsteadOfScanning() {
        var flow = HeyCyanPairingFlow(remembered: glasses)
        XCTAssertEqual(flow.handle(.begin), [.connect(glasses)])
        XCTAssertEqual(flow.stage, .connecting)
    }

    func testPickingStopsTheScanRemembersOnlyTheIdentifierAndConnectsOnce() {
        var flow = HeyCyanPairingFlow()
        _ = flow.handle(.begin)
        XCTAssertEqual(flow.handle(.pick(glasses)), [.stopScan, .remember(glasses), .connect(glasses)])
        XCTAssertEqual(flow.chosen, glasses)
        XCTAssertTrue(flow.handle(.pick(UUID())).isEmpty, "no second connect while one is under way")
    }

    func testTheStageFollowsTheLink() {
        var flow = connected()
        XCTAssertEqual(flow.stage, .ready)
        _ = flow.handle(.linkPhase(.disconnected))
        XCTAssertEqual(flow.stage, .disconnected)
        XCTAssertTrue(flow.canReconnect)
        XCTAssertEqual(flow.handle(.reconnect), [.connect(glasses)], "one connect per press")
        XCTAssertTrue(flow.handle(.reconnect).isEmpty)
        _ = flow.handle(.linkPhase(.notThisFamily))
        XCTAssertEqual(flow.stage, .notThisFamily)
    }

    func testCheckAgainAsksOncePerPressAndNeverLoops() {
        var flow = connected(lock: .locked)
        XCTAssertTrue(flow.canCheckAgain)
        XCTAssertEqual(flow.handle(.checkAgain), [.reprobeLock])
        XCTAssertTrue(flow.handle(.checkAgain).isEmpty, "a second press while the first waits sends nothing")
        // No answer changes the lock: the screen's one wait ends, and nothing is sent by itself.
        XCTAssertTrue(flow.handle(.lockAnswerTimedOut).isEmpty)
        XCTAssertTrue(flow.canCheckAgain)
        XCTAssertEqual(flow.handle(.checkAgain), [.reprobeLock], "the next press asks again, once")
        XCTAssertEqual(flow.lockChecks, 2)
        _ = flow.handle(.lock(.open))
        XCTAssertFalse(flow.canCheckAgain, "nothing to check on open glasses")
        XCTAssertTrue(flow.handle(.checkAgain).isEmpty)
    }

    func testNoEffectEverTouchesTheAuthorisation() {
        var flow = HeyCyanPairingFlow()
        var effects: [HeyCyanPairingFlow.Effect] = []
        let inputs: [HeyCyanPairingFlow.Input] = [
            .begin, .pick(glasses), .linkPhase(.ready), .lock(.locked), .checkAgain, .lockAnswerTimedOut,
            .checkAgain, .lock(.open), .takeTestPhoto, .photoFailed("x"), .takeTestPhoto,
            .photoTaken(bytes: 1, seconds: 1), .linkPhase(.disconnected), .reconnect, .forget,
        ]
        for input in inputs { effects += flow.handle(input) }
        // The only things the flow can ask of the glasses: connect, disconnect, a lock re-check and
        // a photo. The type has no case for anything else.
        for effect in effects {
            switch effect {
            case .startScan, .stopScan, .remember, .connect, .disconnect, .forget, .reprobeLock, .takePhoto: break
            }
        }
        XCTAssertEqual(effects.filter { $0 == .reprobeLock }.count, 2, "exactly the two presses")
    }

    func testATestPhotoOnlyWhenConnectedAndNotLockedAndOneAtATime() {
        var locked = connected(lock: .locked)
        XCTAssertTrue(locked.handle(.takeTestPhoto).isEmpty)

        var flow = connected(lock: .unknown)
        XCTAssertTrue(flow.canTakeTestPhoto, "an unknown lock is found out by the first photo")
        XCTAssertEqual(flow.handle(.takeTestPhoto), [.takePhoto])
        XCTAssertEqual(flow.photo, .taking)
        XCTAssertTrue(flow.handle(.takeTestPhoto).isEmpty)
        _ = flow.handle(.photoTaken(bytes: 22_528, seconds: 5.1))
        XCTAssertEqual(flow.photo, .took(bytes: 22_528, seconds: 5.1))
        XCTAssertTrue(flow.handle(.photoFailed("late")).isEmpty, "a result with no photo in flight is ignored")
        XCTAssertEqual(flow.handle(.takeTestPhoto), [.takePhoto])
        _ = flow.handle(.photoFailed("The glasses never said a photo was taken."))
        XCTAssertEqual(flow.photo, .failed("The glasses never said a photo was taken."))
    }

    func testForgettingDisconnectsForgetsAndScans() {
        var flow = connected()
        XCTAssertEqual(flow.handle(.forget), [.disconnect, .forget, .startScan])
        XCTAssertNil(flow.chosen)
        XCTAssertEqual(flow.stage, .choosing)
        XCTAssertEqual(flow.lock, .unknown)
    }

    func testThePhotoSummaryGivesSizeKilobytesAndSeconds() {
        let summary = HeyCyanPairingFlow.photoSummary(bytes: 22_528, seconds: 5.12, pixelSize: (512, 384))
        XCTAssertTrue(summary.contains("512"), summary)
        XCTAssertTrue(summary.contains("384"), summary)
        XCTAssertTrue(summary.contains("KB"), summary)
        XCTAssertTrue(summary.contains("s"), summary)
        XCTAssertFalse(HeyCyanPairingFlow.photoSummary(bytes: 1024, seconds: 1, pixelSize: nil).contains("×"))
    }

    func testTheNotesSayWhatATesterNeedsBeforeStarting() {
        let notes = HeyCyanPairingFlow.beforeYouStartNotes.joined(separator: " ")
        XCTAssertTrue(notes.contains("Close the HeyCyan app fully"))
        XCTAssertTrue(notes.contains("Bluetooth settings"))
        XCTAssertTrue(notes.contains("few seconds"))
        XCTAssertTrue(notes.contains("no live video"))
        XCTAssertFalse(notes.lowercased().contains("beta"))
    }
}

#if !AVENKIN_PHONE_ONLY
/// The flow driven by the real session over a fake transport: the readings the screen feeds it
/// come from the session, and its effects reach the transport once each.
@MainActor
final class HeyCyanPairingFlowSessionTests: XCTestCase {

    private var now: TimeInterval = 0
    private var transport: RecordingHeyCyanTransport!
    private var session: HeyCyanGlassesSession!

    override func setUp() async throws {
        now = 0
        transport = RecordingHeyCyanTransport()
        session = HeyCyanGlassesSession(transport: transport, clock: { [unowned self] in self.now }, autoTick: false)
    }

    private func advance(to time: TimeInterval) {
        while now < time - 0.0001 {
            now = min(now + 0.05, time)
            session.tick()
        }
    }

    private func perform(_ effects: [HeyCyanPairingFlow.Effect]) {
        for effect in effects {
            switch effect {
            case .connect(let id): session.connect(to: id)
            case .reprobeLock: session.reprobeLock()
            case .disconnect: session.disconnect()
            default: break
            }
        }
    }

    /// Opening pairing again on a pair that is already connected must not reset the link: the
    /// transport ignores a connect to the pair it holds, so nothing would bring it back to ready.
    func testContinuingWithAPairThatIsAlreadyConnectedKeepsTheLink() {
        let id = UUID()
        session.connect(to: id)
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        advance(to: 1)
        XCTAssertEqual(session.phase, .ready)

        var flow = HeyCyanPairingFlow(remembered: id)
        perform(flow.handle(.begin))
        XCTAssertEqual(transport.connects, [id], "no second connect")
        XCTAssertEqual(session.phase, .ready, "and the link is not reset to connecting")
        _ = flow.handle(.linkPhase(session.phase))
        XCTAssertEqual(flow.stage, .ready)

        // After a drop the same pair connects again.
        transport.onEvent?(.disconnected(reason: nil))
        session.connect(to: id)
        XCTAssertEqual(transport.connects, [id, id])
    }

    func testPairingALockedPairAndCheckingAgain() {
        var flow = HeyCyanPairingFlow()
        let id = UUID()
        _ = flow.handle(.begin)
        perform(flow.handle(.pick(id)))
        XCTAssertEqual(transport.connects, [id], "one connect")
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        advance(to: 1)
        _ = flow.handle(.linkPhase(session.phase))
        XCTAssertEqual(flow.stage, .ready)
        XCTAssertEqual(session.lastConnect, .ready)

        transport.reply(0x41, [0x03])
        _ = flow.handle(.lock(session.lock))
        XCTAssertEqual(session.lock, .locked)
        XCTAssertEqual(session.lockSource, .reply)

        transport.clear()
        perform(flow.handle(.checkAgain))
        XCTAssertEqual(transport.commands.count, 1, "one request per press")
        perform(flow.handle(.checkAgain))
        XCTAssertEqual(transport.commands.count, 1, "nothing while it waits")
        advance(to: 10)
        XCTAssertEqual(transport.commands.filter { $0.command == 0x41 }.count, 1, "and nothing by itself, ever")

        // The wearer unlocked them in the HeyCyan app: the answer to the check opens the lock.
        transport.reply(0x41, [0x02, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) // media counts
        _ = flow.handle(.lock(session.lock))
        XCTAssertEqual(session.lock, .open)
        XCTAssertEqual(session.lockSource, .checkAgain)
        XCTAssertEqual(session.lockChecks, 1)
        XCTAssertTrue(flow.canTakeTestPhoto)
    }

    func testTheReportRecordsConnectOutcomesAndPhotoAttempts() async {
        session.connect(to: UUID())
        transport.onEvent?(.connected)
        transport.onEvent?(.disconnected(reason: nil))
        XCTAssertEqual(session.lastConnect, .droppedBeforeReady)

        session.connect(to: UUID())
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        advance(to: now + 1)
        transport.reply(0x41, [0x03])
        do { _ = try await session.capturePhoto() } catch {}
        let record = session.reportRecord(cameraIsTheseGlasses: false)
        XCTAssertEqual(record.captures.count, 1)
        XCTAssertEqual(record.captures.first?.outcome, .failed(reason: "locked"))
        XCTAssertEqual(record.maximumWriteLength, 244)
        XCTAssertEqual(record.lastConnect, .ready)
        session.disconnect()
        XCTAssertEqual(session.lastConnect, .disconnectedByWearer)
        for line in HeyCyanReport.lines(for: session.reportRecord(cameraIsTheseGlasses: false)) {
            XCTAssertFalse(HeyCyanReport.holdsIdentifier(line), line)
        }
    }
}
#endif
