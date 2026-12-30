import Combine
import Foundation

enum SessionRecorderError: LocalizedError {
    case alreadyRecording

    var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return String(localized: "Another recording is already in progress.")
        }
    }
}

/// Lists every audio recording and transcribes it. `AudioRecordingService` hands over each one that
/// stops, whether the button, the voice tool, a remote agent or stop-all stopped it, and however it
/// was started, so each is added once. `start()` also brings up the shared engine when wake-word
/// listening is off. Transcription runs afterwards through `RecordingTranscriber`, as a pending →
/// transcribing → done/failed state machine persisted in `RecordedSessionStore`.
@MainActor
final class SessionRecorderController: ObservableObject {
    /// The recorder's own state, so a recording started by voice can be stopped on the screen.
    @Published private(set) var isRecording = false

    private let audioRecorder: AudioRecordingService
    private let wakeWordService: WakeWordService
    private let store: RecordedSessionStore
    private let transcriber: RecordingTranscriber

    /// Recordings made on the watch, joined and listed here once all of each has arrived.
    private(set) lazy var watchRecordings = WatchRecordingReceiver(
        inbox: store.watchInbox,
        isListed: { [store] id, startedAt in
            let name = AudioRecordingService.recordingFileName(now: startedAt, id: id)
            return store.sessions.contains { $0.id == id || $0.audioFileName == name }
        },
        file: { [weak self] id, startedAt, audio, duration in
            self?.addWatchRecording(id: id, startedAt: startedAt, audio: audio, duration: duration) ?? false
        })

    private var startedEngineForRecording = false
    private var transcriptionTasks: [UUID: Task<Void, Never>] = [:]

    init(
        audioRecorder: AudioRecordingService,
        wakeWordService: WakeWordService,
        store: RecordedSessionStore,
        transcriber: RecordingTranscriber
    ) {
        self.audioRecorder = audioRecorder
        self.wakeWordService = wakeWordService
        self.store = store
        self.transcriber = transcriber
        audioRecorder.$isRecording.assign(to: &$isRecording)
        audioRecorder.onStopped = { [weak self] finished in self?.recordingStopped(finished) }
    }

    func start() async throws {
        guard !audioRecorder.isRecording else {
            throw SessionRecorderError.alreadyRecording
        }

        let engineWasRunning = wakeWordService.getAudioEngine()?.isRunning == true
        try await wakeWordService.ensureAudioEngineRunningForConsumers()

        do {
            try audioRecorder.startRecording()
            // Still true when the last recording, not yet finished, is what started the engine.
            startedEngineForRecording = startedEngineForRecording
                || (!engineWasRunning && !wakeWordService.isListening)
        } catch {
            if !engineWasRunning, !wakeWordService.isListening {
                wakeWordService.stopListening()
            }
            throw error
        }
    }

    /// Stop the recording, however it was started. `recordingStopped` does the rest.
    func stop() async {
        _ = await audioRecorder.stopRecording()
    }

    private func recordingStopped(_ finished: FinishedAudioRecording?) {
        releaseEngine()
        guard let finished else { return }

        let session = RecordedSession(
            id: UUID(),
            title: RecordedSession.defaultTitle(at: finished.startedAt),
            startedAt: finished.startedAt,
            duration: finished.duration,
            audioFileName: finished.fileName,
            transcript: finished.liveTranscript,
            state: .pending,
            failureReason: nil,
            source: .microphone
        )
        store.add(session)
        beginTranscription(for: session)
    }

    /// Copy an audio file into Recordings, list it and transcribe it. Throws a
    /// `RecordingImporter.Refusal` to show when it can't be; the original is never changed.
    @discardableResult
    func importRecording(from url: URL) async throws -> RecordedSession {
        let imported = try await RecordingImporter.copy(url, into: store.recordingsDirectoryURL,
                                                        complianceMode: Config.hipaaMode)
        let session = RecordedSession(
            id: UUID(),
            title: imported.title,
            startedAt: imported.startedAt,
            duration: imported.duration,
            audioFileName: imported.fileName,
            transcript: "",
            state: .pending,
            failureReason: nil,
            source: .imported
        )
        store.add(session)
        beginTranscription(for: session)
        return session
    }

    /// Move a joined watch recording into Recordings, list it and transcribe it.
    private func addWatchRecording(id: UUID, startedAt: Date, audio: URL, duration: TimeInterval) -> Bool {
        let filed = AudioRecordingService.fileRecording(audio, into: store.recordingsDirectoryURL,
                                                        complianceMode: Config.hipaaMode)
        guard filed != audio else { return false }
        let session = RecordedSession(
            id: id,
            title: RecordedSession.defaultTitle(at: startedAt),
            startedAt: startedAt,
            duration: duration,
            audioFileName: filed.lastPathComponent,
            transcript: "",
            state: .pending,
            failureReason: nil,
            source: .watch
        )
        store.add(session)
        beginTranscription(for: session)
        return true
    }

    private func releaseEngine() {
        // Another recording began while this one was finishing: the engine is its now.
        guard !audioRecorder.isRecording else { return }
        if wakeWordService.turnUsesEngine {
            // Stopped by voice: the turn that asked is on this engine, and its end releases it.
        } else if startedEngineForRecording, !wakeWordService.isListening {
            wakeWordService.stopListening()
        } else {
            // Captions may have opened the engine and finished while the recording still needed it.
            wakeWordService.releaseConsumerEngineIfUnneeded()
        }
        startedEngineForRecording = false
    }

    func transcribeAgain(_ session: RecordedSession) {
        guard transcriptionTasks[session.id] == nil,
              let current = store.sessions.first(where: { $0.id == session.id }) else {
            return
        }
        beginTranscription(for: current)
    }

    func cancelTranscription(for sessionID: UUID) {
        transcriptionTasks.removeValue(forKey: sessionID)?.cancel()
    }

    private func beginTranscription(for session: RecordedSession) {
        let task = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            defer { self.transcriptionTasks[session.id] = nil }

            var inProgress = session
            inProgress.state = .transcribing
            inProgress.failureReason = nil
            self.store.update(inProgress)

            let outcome = await self.transcriber.transcribe(
                fileURL: self.store.audioURL(for: inProgress)
            )
            guard !Task.isCancelled else { return }

            let current = self.store.sessions.first(where: { $0.id == inProgress.id }) ?? inProgress
            let completed: RecordedSession
            switch outcome {
            case .success(let transcript, let lines):
                completed = current.applyingTranscription(transcript, state: .done, lines: lines)
            case .failure(let reason):
                completed = current.applyingTranscription(
                    "",
                    state: .failed,
                    failureReason: reason
                )
            case .unavailable(let reason):
                completed = current.applyingTranscription(
                    "",
                    state: .unavailable,
                    failureReason: reason
                )
            }
            self.store.update(completed)
        }
        transcriptionTasks[session.id] = task
    }
}
