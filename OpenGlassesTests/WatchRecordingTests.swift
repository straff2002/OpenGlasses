import AVFoundation
import XCTest
@testable import OpenGlasses

/// A recording made on the watch: kept there in pieces until the phone has each one, then joined and
/// listed in Recordings once, whatever order the pieces came in (Plan PH P3).
@MainActor
final class WatchRecordingTests: XCTestCase {

    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private let startedAt = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        suite = "watch-recording-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - What the two say to each other

    func testEveryMessageReadsBackAsItself() throws {
        let id = UUID()
        let piece = WatchRecordingWire.Piece(recording: id, startedAt: startedAt, number: 3)
        XCTAssertEqual(WatchRecordingWire.piece(from: try throughWatchConnectivity(WatchRecordingWire.message(piece))), piece)
        let finish = WatchRecordingWire.Finish(recording: id, startedAt: startedAt, pieceCount: 4)
        XCTAssertEqual(WatchRecordingWire.finish(from: try throughWatchConnectivity(WatchRecordingWire.message(finish))), finish)
        for receipt: WatchRecordingWire.Receipt in [.piece(recording: id, number: 0), .finish(recording: id)] {
            XCTAssertEqual(WatchRecordingWire.receipt(from: try throughWatchConnectivity(WatchRecordingWire.message(receipt))), receipt)
        }
    }

    func testAMessageThatIsNotOneOfTheseIsNotRead() {
        let piece = WatchRecordingWire.message(WatchRecordingWire.Piece(recording: UUID(), startedAt: startedAt, number: 0))
        for (key, value) in [("recording", "../../secrets"), ("number", -1), ("number", 20_000), ("started", 0), ("event", "other")] as [(String, Any)] {
            var changed = piece
            changed[key] = value
            XCTAssertNil(WatchRecordingWire.piece(from: changed), "\(key) \(value)")
        }
        XCTAssertNil(WatchRecordingWire.piece(from: nil))
        XCTAssertNil(WatchRecordingWire.finish(from: ["command": "photo"]))
        var none = WatchRecordingWire.message(WatchRecordingWire.Finish(recording: UUID(), startedAt: startedAt, pieceCount: 1))
        none["count"] = 0
        XCTAssertNil(WatchRecordingWire.finish(from: none), "a recording of no pieces is never sent")
        var unreadable = WatchRecordingWire.message(.piece(recording: UUID(), number: 1))
        unreadable["number"] = "one"
        XCTAssertNil(WatchRecordingWire.receipt(from: unreadable), "never taken for a receipt for all of it")
    }

    /// WatchConnectivity carries property lists only.
    private func throughWatchConnectivity(_ message: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: message, format: .binary, options: 0)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    // MARK: - On the watch

    private var outboxFolder: URL { folder.appendingPathComponent("watch", isDirectory: true) }

    private func outboxFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: outboxFolder.path)) ?? []).sorted()
    }

    private func record(_ pieces: Int, in outbox: WatchRecordingOutbox) throws -> UUID {
        let id = try outbox.begin(at: startedAt)
        for number in 0..<pieces {
            try Data([1]).write(to: outbox.openPieceURL(id, number: number))
            XCTAssertTrue(outbox.closePiece(id, number: number))
        }
        return id
    }

    /// The watch looks for a piece among the transfers already waiting. One that isn't equal to its
    /// own copy there is sent again.
    func testAPieceIsFoundAmongTheTransfersAlreadyWaiting() throws {
        let outbox = WatchRecordingOutbox(directory: outboxFolder)
        let id = try outbox.begin(at: startedAt.addingTimeInterval(0.73))
        try Data([1]).write(to: outbox.openPieceURL(id, number: 0))
        XCTAssertTrue(outbox.closePiece(id, number: 0))
        XCTAssertTrue(outbox.finish(id))
        let piece = try XCTUnwrap(outbox.unconfirmedPieces().first?.piece)
        XCTAssertEqual(WatchRecordingWire.piece(from: WatchRecordingWire.message(piece)), piece)
        let finish = try XCTUnwrap(outbox.unconfirmedFinishes().first)
        XCTAssertEqual(WatchRecordingWire.finish(from: WatchRecordingWire.message(finish)), finish)
    }

    func testAPieceLeavesTheWatchOnlyWhenThePhoneHasIt() throws {
        let outbox = WatchRecordingOutbox(directory: outboxFolder)
        let id = try record(2, in: outbox)
        XCTAssertEqual(outbox.unconfirmedPieces().map(\.piece.number), [0, 1], "sent while it is still recording")
        XCTAssertTrue(outbox.unconfirmedFinishes().isEmpty)
        XCTAssertTrue(outbox.finish(id))
        XCTAssertEqual(outbox.unconfirmedFinishes().map(\.pieceCount), [2])
        XCTAssertEqual(outbox.waitingCount, 1)

        outbox.confirm(.piece(recording: id, number: 1))
        outbox.confirm(.piece(recording: id, number: 1))
        outbox.confirm(.piece(recording: UUID(), number: 0))
        XCTAssertEqual(outbox.unconfirmedPieces().map(\.piece.number), [0])
        outbox.confirm(.finish(recording: id))
        XCTAssertEqual(outbox.waitingCount, 1, "a piece is still to go")
        outbox.confirm(.piece(recording: id, number: 0))
        XCTAssertEqual(outbox.waitingCount, 0)
        XCTAssertEqual(outboxFiles(), [])
    }

    func testARecordingWithEveryPieceConfirmedStillSaysHowManyThereWere() throws {
        let outbox = WatchRecordingOutbox(directory: outboxFolder)
        let id = try record(1, in: outbox)
        outbox.confirm(.piece(recording: id, number: 0))
        XCTAssertTrue(outbox.finish(id))
        XCTAssertEqual(WatchRecordingOutbox(directory: outboxFolder).unconfirmedFinishes().map(\.pieceCount), [1])
    }

    func testAfterACrashTheWholePiecesAreKept() throws {
        let before = WatchRecordingOutbox(directory: outboxFolder)
        let id = try record(2, in: before)
        try Data([1]).write(to: before.openPieceURL(id, number: 2))

        let after = WatchRecordingOutbox(directory: outboxFolder)
        XCTAssertEqual(after.recover(), 1)
        XCTAssertEqual(after.unconfirmedPieces().map(\.piece.number), [0, 1])
        XCTAssertEqual(after.unconfirmedPieces().map(\.piece.startedAt), [startedAt, startedAt])
        XCTAssertEqual(after.unconfirmedFinishes().map(\.pieceCount), [2])
        XCTAssertFalse(outboxFiles().contains { $0.contains(".open.") })
        XCTAssertEqual(after.recover(), 0)
    }

    func testARecordingWithNothingInItIsForgotten() throws {
        let outbox = WatchRecordingOutbox(directory: outboxFolder)
        XCTAssertFalse(outbox.finish(try record(0, in: outbox)))
        XCTAssertEqual(outboxFiles(), [])
        _ = try record(0, in: outbox)
        XCTAssertEqual(WatchRecordingOutbox(directory: outboxFolder).recover(), 0)
        XCTAssertEqual(outboxFiles(), [])
    }

    // MARK: - Arriving on the phone

    private var inboxFolder: URL { folder.appendingPathComponent("inbox", isDirectory: true) }

    private func makeInbox(at directory: URL? = nil) -> WatchRecordingInbox {
        WatchRecordingInbox(directory: directory ?? inboxFolder, defaults: defaults, complianceMode: { false })
    }

    private func piece(_ id: UUID, _ number: Int) -> WatchRecordingWire.Piece {
        WatchRecordingWire.Piece(recording: id, startedAt: startedAt, number: number)
    }

    private func finish(_ id: UUID, _ count: Int) -> WatchRecordingWire.Finish {
        WatchRecordingWire.Finish(recording: id, startedAt: startedAt, pieceCount: count)
    }

    private func sent(_ bytes: Data = Data([1])) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: url)
        return url
    }

    func testPiecesInAnyOrderAndTwiceMakeOneWholeRecording() throws {
        let inbox = makeInbox()
        let id = UUID()
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 2)))
        XCTAssertTrue(inbox.take(finish(id, 3)))
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 0)))
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 0)), "already here is as good as stored")
        XCTAssertEqual(inbox.arrivals().map(\.isComplete), [false])
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 1)))

        // Read again from the folder, as after a restart.
        let arrival = try XCTUnwrap(makeInbox().arrivals().first)
        XCTAssertTrue(arrival.isComplete)
        XCTAssertEqual(arrival.startedAt, startedAt)
        XCTAssertEqual(makeInbox().pieces(of: id).map { $0.deletingPathExtension().lastPathComponent.suffix(2) }, ["_0", "_1", "_2"])
    }

    func testAPieceThatCannotBeStoredIsNotConfirmed() throws {
        // A file where the folder should be.
        try Data([1]).write(to: inboxFolder)
        let inbox = makeInbox()
        XCTAssertFalse(inbox.take(try sent(), as: piece(UUID(), 0)))
        XCTAssertFalse(inbox.take(finish(UUID(), 1)))
    }

    func testADeletedRecordingDoesNotComeBackWithItsNextPiece() throws {
        let inbox = makeInbox()
        let id = UUID()
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 0)))
        inbox.close(id)
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 1)), "received, so the watch lets go of it")
        XCTAssertTrue(inbox.take(finish(id, 2)))
        XCTAssertEqual(makeInbox().arrivals(), [])
    }

    func testItHasStalledOnlyAnHourAfterTheLastPiece() throws {
        let inbox = makeInbox()
        let id = UUID()
        XCTAssertTrue(inbox.take(finish(id, 2)))
        XCTAssertEqual(inbox.arrivals().map { $0.hasStalled(at: Date()) }, [false], "nothing to add yet")
        XCTAssertTrue(inbox.take(try sent(), as: piece(id, 0), now: startedAt))
        let arrival = try XCTUnwrap(inbox.arrivals().first)
        XCTAssertFalse(arrival.hasStalled(at: startedAt.addingTimeInterval(3_500)))
        XCTAssertTrue(arrival.hasStalled(at: startedAt.addingTimeInterval(3_700)))
    }

    func testErasingEveryRecordingErasesWhatIsArriving() throws {
        let store = RecordedSessionStore(documentsDirectory: folder, complianceMode: { false })
        let id = UUID()
        XCTAssertTrue(store.watchInbox.take(try sent(), as: piece(id, 0)))
        XCTAssertEqual(store.deleteAll(), 1)
        XCTAssertEqual(store.watchInbox.arrivals(), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.watchInbox.directory.path), [])
    }

    // MARK: - Joining

    /// A piece as the watch writes it.
    private func audioPiece(seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".m4a")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: WatchRecordingWire.sampleRate, channels: 1))
        let frames = AVAudioFrameCount(seconds * WatchRecordingWire.sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) { samples[frame] = 0.2 * sin(Float(frame) * 0.2) }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: WatchRecordingWire.sampleRate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: WatchRecordingWire.bitRate,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        file.close()
        return url
    }

    func testThePiecesBecomeOneFileAsLongAsAllOfThem() async throws {
        let pieces = [try audioPiece(seconds: 2), try audioPiece(seconds: 2), try audioPiece(seconds: 1)]
        let whole = folder.appendingPathComponent("whole.m4a")
        let joined = try await WatchRecordingJoiner.join(pieces, to: whole)
        XCTAssertEqual(joined.skipped, 0)
        XCTAssertEqual(joined.duration, 5, accuracy: 0.3)
        let file = try AVAudioFile(forReading: whole)
        XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, 5, accuracy: 0.3)
    }

    func testAPieceThatIsNotAudioIsLeftOut() async throws {
        let whole = folder.appendingPathComponent("whole.m4a")
        let joined = try await WatchRecordingJoiner.join([try audioPiece(seconds: 1), try sent(Data(count: 900))], to: whole)
        XCTAssertEqual(joined.skipped, 1)
        XCTAssertEqual(joined.duration, 1, accuracy: 0.2)

        try FileManager.default.removeItem(at: whole)
        do {
            _ = try await WatchRecordingJoiner.join([try sent(Data(count: 900))], to: whole)
            XCTFail("there was nothing to play")
        } catch {
            XCTAssertEqual(error as? WatchRecordingJoiner.Failure, .nothingPlayable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: whole.path))
    }

    func testAPieceThatCannotBeOpenedYetIsNotLeftOut() async throws {
        do {
            _ = try await WatchRecordingJoiner.join([try audioPiece(seconds: 1), folder.appendingPathComponent("gone.m4a")],
                                                    to: folder.appendingPathComponent("whole.m4a"))
            XCTFail("joined without a piece it couldn't open")
        } catch {
            XCTAssertEqual(error as? WatchRecordingJoiner.Failure, .locked)
        }
    }

    // MARK: - Into Recordings

    private final class NoBackgroundTime: BackgroundTaskRunning {
        func begin(name: String) -> Int { 0 }
        func end(_ token: Int) {}
    }

    private struct Filed: Equatable {
        let id: UUID
        let startedAt: Date
    }

    private func makeReceiver(_ inbox: WatchRecordingInbox, listed: Set<UUID> = [],
                          file: @escaping (Filed, URL) -> Bool) -> WatchRecordingReceiver {
        WatchRecordingReceiver(inbox: inbox, complianceMode: { false }, backgroundTasks: NoBackgroundTime(),
                               isListed: { id, _ in listed.contains(id) },
                               file: { id, startedAt, audio, _ in file(Filed(id: id, startedAt: startedAt), audio) })
    }

    func testAWholeRecordingIsFiledOnceAndAnUnfinishedOneWaits() async throws {
        let inbox = makeInbox()
        let (whole, unfinished) = (UUID(), UUID())
        XCTAssertTrue(inbox.take(try audioPiece(seconds: 1), as: piece(whole, 0)))
        XCTAssertTrue(inbox.take(finish(whole, 1)))
        XCTAssertTrue(inbox.take(try audioPiece(seconds: 1), as: piece(unfinished, 0)))
        XCTAssertTrue(inbox.take(finish(unfinished, 2)))
        var filed: [Filed] = []
        let receiver = makeReceiver(inbox) { recording, audio in
            filed.append(recording)
            return (try? FileManager.default.removeItem(at: audio)) != nil
        }
        receiver.refresh()
        receiver.refresh()
        await receiver.waitUntilFiled()
        XCTAssertEqual(filed, [Filed(id: whole, startedAt: startedAt)])
        XCTAssertEqual(receiver.arrivals.map(\.id), [unfinished])

        await receiver.fileWithoutTheRest(unfinished)
        XCTAssertEqual(filed.map(\.id), [whole, unfinished])
        XCTAssertEqual(receiver.arrivals, [])
    }

    func testARecordingThatCouldNotBeFiledIsKeptAndTriedAgain() async throws {
        let inbox = makeInbox()
        let id = UUID()
        XCTAssertTrue(inbox.take(try audioPiece(seconds: 1), as: piece(id, 0)))
        XCTAssertTrue(inbox.take(finish(id, 1)))
        var works = false
        let receiver = makeReceiver(inbox) { _, audio in
            try? FileManager.default.removeItem(at: audio)
            return works
        }
        receiver.refresh()
        await receiver.waitUntilFiled()
        XCTAssertEqual(receiver.arrivals.map(\.id), [id])
        works = true
        receiver.refresh()
        await receiver.waitUntilFiled()
        XCTAssertEqual(receiver.arrivals, [])
    }

    func testOneAlreadyListedIsNotListedAgain() async throws {
        let inbox = makeInbox()
        let id = UUID()
        XCTAssertTrue(inbox.take(try audioPiece(seconds: 1), as: piece(id, 0)))
        XCTAssertTrue(inbox.take(finish(id, 1)))
        let receiver = makeReceiver(inbox, listed: [id]) { _, _ in
            XCTFail("filed twice")
            return true
        }
        receiver.refresh()
        await receiver.waitUntilFiled()
        XCTAssertEqual(receiver.arrivals, [])
    }

    func testTheRecordingIsListedWithItsStartAndWhereItWasMade() async throws {
        let store = RecordedSessionStore(documentsDirectory: folder, complianceMode: { false })
        let engine = OnDeviceASREngine(modelStore: ASRModelStore(directory: folder.appendingPathComponent("models")))
        let controller = SessionRecorderController(
            audioRecorder: AudioRecordingService(), wakeWordService: WakeWordService(), store: store,
            transcriber: RecordingTranscriber(onDeviceEngine: engine, deepgramAllowed: { false }))
        let id = UUID()
        XCTAssertTrue(store.watchInbox.take(try audioPiece(seconds: 1), as: piece(id, 0)))
        XCTAssertTrue(store.watchInbox.take(finish(id, 1)))
        controller.watchRecordings.refresh()
        await controller.watchRecordings.waitUntilFiled()

        let session = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.startedAt, startedAt)
        XCTAssertEqual(session.source, .watch)
        XCTAssertEqual(session.duration, 1, accuracy: 0.2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.recordingsDirectoryURL.path),
                       [session.audioFileName])
        store.addUnlistedRecordings()
        XCTAssertEqual(store.sessions.count, 1)
    }

    // MARK: - What the watch app needs to record at all

    func testTheWatchAppSaysWhyItRecordsAndMayCarryOnWithTheWristDown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("OpenGlassesWatch/Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertFalse(try XCTUnwrap(info["NSMicrophoneUsageDescription"] as? String).isEmpty)
        XCTAssertEqual(info["UIBackgroundModes"] as? [String], ["audio"])
    }
}
