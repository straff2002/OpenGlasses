import Foundation
import XCTest
@testable import OpenGlasses

/// Plan IG P2/P4 — the session state machine (phases, opening order, lock, voice, transfer mode)
/// and the session class over a recording fake transport.
final class HeyCyanSessionMachineTests: XCTestCase {

    private func machine() -> HeyCyanSessionMachine {
        var machine = HeyCyanSessionMachine()
        machine.makeTimeSync = {
            HeyCyanTimeSync(date: Date(timeIntervalSince1970: 0), timeZone: .gmt, languageCode: "en", regionCode: nil)
        }
        return machine
    }

    private func sends(_ effects: [HeyCyanSessionMachine.Effect]) -> [CaptureCommand] {
        effects.compactMap { if case .send(let command) = $0 { return command }; return nil }
    }

    private func opened() -> HeyCyanSessionMachine {
        var machine = machine()
        _ = machine.handle(.connectRequested, at: 0)
        _ = machine.handle(.linkConnected, at: 1)
        _ = machine.handle(.serialChannelReady, at: 5)
        for step in 1...6 { _ = machine.handle(.tick, at: 5 + Double(step) * 0.2) }
        return machine
    }

    func testOpeningOrderAndPacing() {
        var machine = machine()
        XCTAssertEqual(machine.handle(.connectRequested, at: 0), [.phaseChanged(.connecting)])
        XCTAssertEqual(machine.handle(.linkConnected, at: 1), [.phaseChanged(.discovering)])
        XCTAssertTrue(sends(machine.handle(.tick, at: 2)).isEmpty, "nothing is written before the channel is ready")

        var sent = sends(machine.handle(.serialChannelReady, at: 5))
        XCTAssertEqual(machine.phase, .opening)
        XCTAssertTrue(sends(machine.handle(.tick, at: 5.1)).isEmpty, "150 ms between requests")
        sent += sends(machine.handle(.tick, at: 5.16))
        sent += sends(machine.handle(.tick, at: 5.32))
        sent += sends(machine.handle(.tick, at: 5.48))
        let last = machine.handle(.tick, at: 5.64)
        sent += sends(last)
        XCTAssertEqual(sent, [.version(.sdk), .timeSync(machine.makeTimeSync()), .capability(.sdk),
                              .control(.readMediaCounts), .battery(.sdk)])
        XCTAssertTrue(last.contains(.phaseChanged(.ready)))
        XCTAssertTrue(machine.isReady)
        XCTAssertTrue(sends(machine.handle(.tick, at: 9)).isEmpty, "the opening runs once")
    }

    func testShortFormsWhenChosen() {
        var machine = machine()
        machine.requestForm = .short
        _ = machine.handle(.connectRequested, at: 0)
        _ = machine.handle(.linkConnected, at: 0)
        XCTAssertEqual(sends(machine.handle(.serialChannelReady, at: 0)), [.version(.short)])
    }

    func testNoSerialServiceIsNotThisFamily() {
        var machine = machine()
        _ = machine.handle(.connectRequested, at: 0)
        _ = machine.handle(.linkConnected, at: 0)
        XCTAssertEqual(machine.handle(.serialServiceMissing, at: 4), [.phaseChanged(.notThisFamily)])
        XCTAssertTrue(sends(machine.handle(.serialChannelReady, at: 5)).isEmpty)
    }

    func testReadingsAreKept() {
        var machine = opened()
        _ = machine.handle(.notification(.battery(HeyCyanBattery(level: 80, isCharging: false))), at: 7)
        _ = machine.handle(.notification(.event(.battery(level: 79, isCharging: nil))), at: 8)
        _ = machine.handle(.notification(.control(.mediaCounts(photos: 3, videos: 0, audio: 1))), at: 8)
        XCTAssertEqual(machine.battery, HeyCyanBattery(level: 79, isCharging: nil))
        XCTAssertEqual(machine.mediaCounts?.photos, 3)
    }

    func testLockIsReadFromControlRepliesAndReportedOncePerConnection() {
        var machine = opened()
        XCTAssertEqual(machine.lock, .unknown)
        let first = machine.handle(.notification(.control(.locked)), at: 7)
        XCTAssertEqual(first, [.lockChanged(.locked), .reportLock(HeyCyanLockState.instruction)])
        XCTAssertTrue(machine.handle(.notification(.control(.locked)), at: 8).isEmpty, "said once")

        // Re-probe once, with the harmless media-count read, never the photo command.
        XCTAssertEqual(sends(machine.handle(.reprobeLock, at: 9)), [.control(.readMediaCounts)])
        XCTAssertTrue(sends(machine.handle(.reprobeLock, at: 9.1)).isEmpty, "one outstanding")
        XCTAssertEqual(machine.handle(.notification(.control(.mediaCounts(photos: 0, videos: 0, audio: 0))), at: 10),
                       [.lockChanged(.open)])

        // A fresh connection may say it again.
        _ = machine.handle(.disconnected, at: 11)
        XCTAssertEqual(machine.lock, .unknown)
        var again = machine
        _ = again.handle(.connectRequested, at: 12)
        XCTAssertTrue(again.handle(.notification(.control(.locked)), at: 13).contains(.reportLock(HeyCyanLockState.instruction)))
    }

    func testAnUnreadableReplySaysNothingAboutTheLock() {
        var machine = opened()
        XCTAssertTrue(machine.handle(.notification(.control(.unreadable(payload: [0x02]))), at: 7).isEmpty)
        XCTAssertEqual(machine.lock, .unknown)
    }

    func testReprobeOnlyWhenLocked() {
        var machine = opened()
        XCTAssertTrue(sends(machine.handle(.reprobeLock, at: 7)).isEmpty)
    }

    func testVoiceModeAndItsEnd() {
        var machine = opened()
        XCTAssertEqual(machine.handle(.notification(.event(.voiceActivated(active: true))), at: 7), [.voiceActivated])
        XCTAssertTrue(machine.glassesVoiceActive)
        XCTAssertEqual(machine.handle(.notification(.event(.voiceWindowEnded)), at: 12), [.voiceWindowEnded])
        XCTAssertFalse(machine.glassesVoiceActive)
        _ = machine.handle(.notification(.event(.voiceActivated(active: nil))), at: 13)
        machine.noteVoiceReleased()
        XCTAssertFalse(machine.glassesVoiceActive)
    }

    func testTransferModeFollowsItsAcknowledgements() {
        var machine = opened()
        _ = machine.handle(.notification(.control(.mode(.init(mode: 0x04, status: 0xFF, currentMode: 0xFF)))), at: 7)
        XCTAssertTrue(machine.transferMode)
        _ = machine.handle(.notification(.control(.mode(.init(mode: 0x09, status: nil, currentMode: nil)))), at: 8)
        XCTAssertFalse(machine.transferMode)
    }

    func testPhotoTakenIsPassedOn() {
        var machine = opened()
        XCTAssertEqual(machine.handle(.notification(.event(.photoTaken(raw: [0x02]))), at: 7), [.photoTaken])
    }

    func testDisconnectClearsEverything() {
        var machine = opened()
        _ = machine.handle(.notification(.battery(HeyCyanBattery(level: 50, isCharging: nil))), at: 7)
        XCTAssertEqual(machine.handle(.disconnected, at: 8), [.phaseChanged(.disconnected)])
        XCTAssertNil(machine.battery)
        XCTAssertFalse(machine.isReady)
    }
}

// The session class is left out of the phone-only build; its machine (above) is not.
#if !AVENKIN_PHONE_ONLY
/// A transport that records what the session writes and lets a test play the glasses.
@MainActor
final class RecordingHeyCyanTransport: HeyCyanTransport {
    var onEvent: ((HeyCyanTransportEvent) -> Void)?
    var onNotify: (([UInt8]) -> Void)?
    private(set) var written: [[UInt8]] = []
    private(set) var connects: [UUID] = []
    private(set) var disconnects = 0

    func connect(peripheralID: UUID) { connects.append(peripheralID) }
    func disconnect() { disconnects += 1 }
    func write(frame: [UInt8]) { written.append(frame) }

    /// Decoded frames written so far.
    var commands: [CapturePacket] { written.compactMap { CapturePacket.decode($0)?.packet } }

    func reply(_ command: UInt8, _ payload: [UInt8], chunk: Int = 244) {
        for piece in CapturePacket(command: command, payload: payload).chunked(size: chunk) { onNotify?(piece) }
    }

    func clear() { written.removeAll() }
}

@MainActor
final class HeyCyanGlassesSessionTests: XCTestCase {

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

    private func connectAndOpen() {
        session.connect(to: UUID())
        transport.onEvent?(.connected)
        transport.onEvent?(.serialChannelReady(writeType: .withoutResponse, maximumWriteLength: 244))
        advance(to: 1)
        XCTAssertTrue(session.isConnected)
        transport.clear()
    }

    func testConnectWritesTheOpeningSequenceOnlyAfterTheChannelIsReady() {
        session.connect(to: UUID())
        XCTAssertEqual(transport.connects.count, 1)
        transport.onEvent?(.connected)
        advance(to: 2)
        XCTAssertTrue(transport.written.isEmpty)
        transport.onEvent?(.serialChannelReady(writeType: .withResponse, maximumWriteLength: 106))
        advance(to: 3)
        XCTAssertEqual(transport.commands.map(\.command), [0x43, 0x40, 0x47, 0x41, 0x42])
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.maximumWriteLength, 106)
    }

    func testRepliesArriveFragmentedAndArePublished() {
        connectAndOpen()
        transport.reply(0x42, [0x55, 0x01], chunk: 6) // header in one notify, payload in the next
        XCTAssertEqual(session.battery, HeyCyanBattery(level: 85, isCharging: true))
        transport.reply(0x41, [0x03])
        XCTAssertEqual(session.lock, .locked)
        XCTAssertEqual(session.lockNotice, HeyCyanLockState.instruction)
    }

    func testATestPhotoEndToEnd() async throws {
        connectAndOpen()
        let blocks = HeyCyanPhotoAssemblerTests.blocks()
        let task = Task { try await session.capturePhoto() }
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(transport.commands.last?.payload, [0x02, 0x01, 0x06, 0x02, 0x02])
        transport.reply(0x41, [0x02, 0x01, 0x06, 0xFF, 0xFF])
        transport.reply(0x73, [0x02, 0x00, 0x03, 0x01, 0x00])
        advance(to: now + 0.3)
        for block in blocks {
            XCTAssertEqual(transport.commands.last?.command, 0xFD)
            XCTAssertEqual(transport.commands.last?.payload, [0x01, UInt8(block.index), 0x00])
            transport.reply(0xFD, [0x01, UInt8(block.total), 0x00, UInt8(block.index), 0x00] + block.data)
        }
        let data = try await task.value
        XCTAssertEqual(data.count, 2500)
    }

    func testCaptureRefusedWhileLocked() async {
        connectAndOpen()
        transport.reply(0x41, [0x03])
        do {
            _ = try await session.capturePhoto()
            XCTFail("a locked pair takes no photo")
        } catch {
            XCTAssertEqual(error as? HeyCyanCaptureError, .locked)
        }
        XCTAssertTrue(transport.written.isEmpty, "nothing sent")
    }

    func testCameraAndMicrophoneAreExclusive() async throws {
        connectAndOpen()
        try session.startMicrophone()
        XCTAssertEqual(transport.commands.first?.payload, [0x02, 0x01, 0x07])
        XCTAssertEqual(transport.commands.last?.command, 0x45)
        do {
            _ = try await session.capturePhoto()
            XCTFail("the microphone holds the camera")
        } catch {
            XCTAssertEqual(error as? HeyCyanCaptureError, .microphoneOpen)
        }

        var packets: [Data] = []
        session.onMicrophonePackets = { packets += $0 }
        transport.reply(0x59, [UInt8](repeating: 0x4B, count: 80))
        XCTAssertEqual(packets.count, 2)
        XCTAssertEqual(session.microphonePackets, 2)

        session.stopMicrophone()
        XCTAssertEqual(transport.commands.last?.payload, [0x02, 0x01, 0x0B])
        XCTAssertFalse(session.microphoneOpen)
    }

    func testMicrophoneRefusedWhileAPhotoIsUnderWay() async throws {
        connectAndOpen()
        let task = Task { try? await session.capturePhoto() }
        await Task.yield()
        await Task.yield()
        XCTAssertThrowsError(try session.startMicrophone()) { error in
            XCTAssertEqual(error as? HeyCyanGlassesSession.MicrophoneError, .cameraBusy)
        }
        session.disconnect()
        _ = await task.value
    }

    func testDisconnectFailsAPendingCaptureAndIsReportedOnce() async {
        connectAndOpen()
        var reasons: [String?] = []
        session.onDisconnect = { reasons.append($0) }
        let task = Task { () -> Error? in
            do { _ = try await session.capturePhoto(); return nil } catch { return error }
        }
        await Task.yield()
        await Task.yield()
        transport.onEvent?(.disconnected(reason: "link lost"))
        session.disconnect()
        let error = await task.value
        XCTAssertEqual(error as? HeyCyanCaptureError, .notConnected)
        XCTAssertEqual(reasons.count, 1)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isConnected)
    }

    func testEveryWriteIsADecodableFrameAndNoneIsOnTheDoNotSendList() async throws {
        connectAndOpen()
        transport.reply(0x41, [0x03])
        session.reprobeLock()
        transport.reply(0x41, [0x02, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        try session.startMicrophone()
        advance(to: now + 4)
        session.stopMicrophone()
        for frame in transport.written {
            let packet = try XCTUnwrap(CapturePacket.decode(frame)?.packet)
            XCTAssertNil(CaptureCommand.refusal(for: packet), "\(packet)")
        }
    }

    func testTheFrameLogWithholdsPhotoBytes() async throws {
        connectAndOpen()
        transport.reply(0xFD, [0x01, 0x01, 0x00, 0x00, 0x00, 0xFF, 0xD8, 0xAB, 0xCD, 0xFF, 0xD9])
        let text = session.log.entries.map(\.text).joined(separator: "\n")
        XCTAssertFalse(text.contains("ab cd"), text)
    }
}
#endif
