import XCTest
@testable import OpenGlasses

/// Every recording that stops joins the Recordings list once, whoever started and stopped it, and
/// the ones saved before that was so are found at launch (Plan PH P0).
@MainActor
final class RecordingFilingTests: XCTestCase {

    private var documents: URL!
    private var recorder: AudioRecordingService!
    private var wakeWord: WakeWordService!
    private var store: RecordedSessionStore!
    private var controller: SessionRecorderController!

    override func setUpWithError() throws {
        documents = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-filing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        store = RecordedSessionStore(documentsDirectory: documents, complianceMode: { false })
        recorder = AudioRecordingService()
        recorder.filingDirectory = store.recordingsDirectoryURL
        recorder.capturedFileOverride = { [documents] in Self.capture(in: documents!) }
        wakeWord = WakeWordService()
        wakeWord.consumerEngineStartOverride = {}
        // No model and no network: a recording ends `unavailable`, which is enough here.
        let engine = OnDeviceASREngine(modelStore: ASRModelStore(directory: documents.appendingPathComponent("models")))
        controller = SessionRecorderController(
            audioRecorder: recorder, wakeWordService: wakeWord, store: store,
            transcriber: RecordingTranscriber(onDeviceEngine: engine, deepgramAllowed: { false }))
    }

    override func tearDownWithError() throws {
        controller = nil
        recorder = nil
        wakeWord = nil
        store = nil
        try? FileManager.default.removeItem(at: documents)
    }

    /// A finished capture outside Recordings, large enough not to be taken for an empty one.
    private static func capture(in directory: URL) -> URL {
        let url = directory.appendingPathComponent(AudioRecordingService.recordingFileName())
        try? Data(count: 8_192).write(to: url)
        return url
    }

    private func filedNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: store.recordingsDirectoryURL.path)) ?? []).sorted()
    }

    // MARK: - Each stop lists the recording once

    func testTheButtonListsItOnce() async throws {
        try await controller.start()
        XCTAssertTrue(controller.isRecording)
        await controller.stop()
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.sessions.map(\.audioFileName), filedNames())
    }

    func testAVoiceRecordingIsListedOnceAndTheReplyNamesNoFile() async throws {
        let tool = AudioRecordingTool(audioRecorder: recorder)
        _ = try await tool.execute(args: ["action": "start"])
        let reply = try await tool.execute(args: ["action": "stop"])
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertTrue(reply.contains("It's in Recordings."), reply)
        XCTAssertFalse(reply.contains("OG_Audio"), reply)
    }

    func testStartedByVoiceItStopsFromTheScreen() async throws {
        _ = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "start"])
        XCTAssertTrue(controller.isRecording, "the screen shows Stop for a recording started by voice")
        await controller.stop()
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(store.sessions.count, 1)
        // Nothing left to stop, by either route.
        await controller.stop()
        let reply = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "stop"])
        XCTAssertEqual(reply, "No audio recording in progress.")
        XCTAssertEqual(store.sessions.count, 1)
    }

    func testStartedFromTheScreenItStopsByVoice() async throws {
        try await controller.start()
        _ = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "stop"])
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(store.sessions.count, 1)
    }

    /// "Stop recording" is said in a turn that is using the same engine. Stopping the listener there
    /// would close the microphone on the rest of the conversation.
    func testStoppedByVoiceItLeavesTheMicrophoneToTheTurn() async throws {
        wakeWord.graphSnapshotOverride = {
            ListenerGraphSnapshot(engineRunning: true, tapInstalled: true, recognition: .none)
        }
        try await controller.start()
        wakeWord.pauseRecognitionForSharedEngine()
        XCTAssertTrue(wakeWord.turnUsesEngine)
        _ = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "stop"])
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(wakeWord.deliberatePause, .sharedEngine, "the turn keeps its claim")
    }

    /// What the remote agent's stop and stop-all call.
    func testAStopStraightOnTheRecorderListsItOnce() async throws {
        try recorder.startRecording()
        let url = await recorder.stopRecording()
        XCTAssertEqual(store.sessions.map(\.audioFileName), [url?.lastPathComponent].compactMap { $0 })
        XCTAssertEqual(store.sessions.count, 1)
    }

    func testTwoStopsAtOnceListItOnce() async throws {
        try await controller.start()
        async let first: Void = controller.stop()
        async let second = recorder.stopRecording()
        _ = await (first, second)
        XCTAssertEqual(store.sessions.count, 1)
    }

    /// Remote stop and stop-all have no test seam of their own in `AppState`, so this holds them to
    /// the recorder's own stop, and holds the app to making the controller at launch.
    func testTheAppStopsThroughTheRecorderAndMakesTheControllerAtLaunch() throws {
        let app = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("return await self.audioRecorder.stopRecording()?.lastPathComponent"))
        XCTAssertTrue(app.contains("if self.audioRecorder.isRecording { _ = await self.audioRecorder.stopRecording() }"))
        XCTAssertTrue(app.contains("_ = sessionRecorder\n        recordedSessionStore.addUnlistedRecordings()"))
    }

    // MARK: - A recording that wasn't saved

    func testARecordingWithNoAudioIsNotListed() async throws {
        recorder.capturedFileOverride = { nil }
        try await controller.start()
        let reply = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "stop"])
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertTrue(reply.contains("could not be saved"), reply)
        XCTAssertFalse(reply.contains("Recordings"), reply)
        XCTAssertFalse(controller.isRecording)
    }

    func testARecordingThatCannotBeMovedIsNotListedOrClaimed() async throws {
        // A file where the folder should be: the move has nowhere to go.
        let blocked = documents.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocked)
        recorder.filingDirectory = blocked
        try await controller.start()
        let reply = try await AudioRecordingTool(audioRecorder: recorder).execute(args: ["action": "stop"])
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertTrue(reply.contains("could not be saved"), reply)
    }

    // MARK: - Found at launch

    private func file(_ name: String, bytes: Int = 8_192) throws {
        try FileManager.default.createDirectory(at: store.recordingsDirectoryURL, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: store.recordingsDirectoryURL.appendingPathComponent(name))
    }

    func testUnlistedRecordingsAreAddedOnceDatedFromTheirNames() throws {
        let when = Date(timeIntervalSince1970: 1_790_000_000)
        let lost = AudioRecordingService.recordingFileName(now: when)
        try file(lost)
        XCTAssertEqual(store.addUnlistedRecordings(duration: { _ in 90 }), 1)
        let session = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(session.audioFileName, lost)
        XCTAssertEqual(session.startedAt, when)
        XCTAssertEqual(session.duration, 90)
        XCTAssertEqual(session.state, .pending, "untranscribed until asked")
        XCTAssertEqual(session.transcript, "")

        XCTAssertEqual(store.addUnlistedRecordings(duration: { _ in 90 }), 0)
        let relaunched = RecordedSessionStore(documentsDirectory: documents, complianceMode: { false })
        XCTAssertEqual(relaunched.addUnlistedRecordings(duration: { _ in 90 }), 0)
        XCTAssertEqual(relaunched.sessions, [session])
    }

    func testOtherFilesAreLeftAlone() throws {
        let id = UUID().uuidString
        for name in ["Recording_2026-08-24_143012.mp4", "Replay_2026-08-24_143012.mp4", "OG_Audio_12.m4a",
                     "OG_Audio_x_\(id).m4a", "OG_Audio_12_notanid.m4a", "OG_Audio_12_\(id).txt", "voice memo.m4a"] {
            try file(name)
        }
        // One of ours, but the capture held no audio.
        try file(AudioRecordingService.recordingFileName(), bytes: AudioRecordingService.emptyCaptureByteCeiling)
        XCTAssertEqual(store.addUnlistedRecordings(duration: { _ in 1 }), 0)
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(filedNames().count, 8, "nothing is moved or deleted")
    }

    /// Without the list, every file in the folder looks unlisted, and saving that guess would
    /// replace the transcripts already in it.
    func testAListThatCannotBeUnderstoodIsNotWrittenOver() throws {
        let listURL = documents.appendingPathComponent(RecordedSessionStore.storageFileName)
        try Data("not-json".utf8).write(to: listURL)
        try file(AudioRecordingService.recordingFileName())
        let reopened = RecordedSessionStore(documentsDirectory: documents, complianceMode: { false })
        XCTAssertEqual(reopened.addUnlistedRecordings(duration: { _ in 1 }), 0)
        XCTAssertEqual(try Data(contentsOf: listURL), Data("not-json".utf8))
    }

    /// The phone was locked when the app opened, so the list couldn't be read; it is read before
    /// anything is written over it.
    func testAListThatCouldNotBeOpenedIsReadBeforeItIsWritten() throws {
        let earlier = RecordedSession(id: UUID(), title: "Earlier", startedAt: Date(timeIntervalSince1970: 10),
                                      duration: 5, audioFileName: "earlier.m4a", transcript: "kept", state: .done,
                                      failureReason: nil)
        store.add(earlier)
        let listURL = store.storageURL
        let saved = try Data(contentsOf: listURL)
        // A folder in the list's place exists but can't be read as a file.
        try FileManager.default.removeItem(at: listURL)
        try FileManager.default.createDirectory(at: listURL, withIntermediateDirectories: true)
        let locked = RecordedSessionStore(documentsDirectory: documents, complianceMode: { false })
        XCTAssertTrue(locked.sessions.isEmpty)
        var added = earlier
        added.id = UUID()
        added.startedAt = Date(timeIntervalSince1970: 20)
        locked.add(added)
        XCTAssertEqual(locked.sessions, [added])

        try FileManager.default.removeItem(at: listURL)
        try saved.write(to: listURL)
        locked.addUnlistedRecordings(duration: { _ in 1 })
        XCTAssertEqual(locked.sessions, [added, earlier])
        locked.update(added)
        XCTAssertEqual(RecordedSessionStore(documentsDirectory: documents, complianceMode: { false }).sessions,
                       [added, earlier])
    }

    func testATranscriptionCutShortCanBeAskedForAgain() {
        store.add(RecordedSession(id: UUID(), title: "Cut short", startedAt: Date(timeIntervalSince1970: 10),
                                  duration: 5, audioFileName: "a.m4a", transcript: "", state: .transcribing,
                                  failureReason: nil))
        let relaunched = RecordedSessionStore(documentsDirectory: documents, complianceMode: { false })
        XCTAssertEqual(relaunched.sessions.first?.state, .pending)
    }
}
