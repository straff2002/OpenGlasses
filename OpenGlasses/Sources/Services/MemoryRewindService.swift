import Foundation
import Speech
import AVFoundation

/// Rolling audio buffer that stores the last N minutes of ambient audio.
/// On demand, transcribes the buffer and provides an AI-summarized recap.
/// "What did they just say?" → transcribes recent audio → summarizes.
@MainActor
class MemoryRewindService: ObservableObject {
    @Published var isActive = false
    @Published var bufferDurationMinutes: Double = 0

    /// How many minutes of audio to keep (configurable)
    var maxBufferMinutes: Double = 10.0

    /// All rolling-buffer state is confined to `ingestQueue` — the audio thread writes and the main
    /// actor reads only by hopping here, so the lazily-sized ring is never accessed concurrently.
    private let ingestQueue = DispatchQueue(label: "memory.rewind.ingest", qos: .utility)
    private nonisolated(unsafe) var ring: RewindRingBuffer?      // ingestQueue only
    private nonisolated(unsafe) var bufferSampleRate: Double = 16000   // ingestQueue only
    private nonisolated(unsafe) var ringMaxMinutes: Double = 10        // ingestQueue only
    private var bufferStartTime: Date?
    /// Periodically refreshes the published duration off the audio hot path.
    private var durationTimer: Timer?

    // Pure (no main-actor state) — nonisolated so the ingest-queue paths can call it.
    private nonisolated static func bytesPerMinute(at rate: Double) -> Int { Int(rate) * 2 * 60 }

    /// Reference to wake word service for audio tap
    weak var wakeWordService: WakeWordService?

    private let recognizer = SFSpeechRecognizer(locale: SpeechLocaleResolver.current)

    /// Read at every start and on every duration tick, so the buffer neither starts nor keeps
    /// running while either is on. Injected so a test can say yes without changing settings.
    var medicalCompliance: () -> Bool = { Config.hipaaMode }
    var privateConversation: () -> Bool = { PrivateConversationGate.isActive }

    /// Why the room may not be buffered right now.
    enum StartRefusal: Equatable {
        /// Medical Compliance mode is on: the room can hold a patient.
        case medicalCompliance
        /// A private conversation is open: nothing is kept.
        case privateConversation
    }

    /// Why the buffer may not run now, or nil when it may. Pure.
    nonisolated static func startRefusal(medicalCompliance: Bool,
                                         privateConversation: Bool) -> StartRefusal? {
        if medicalCompliance { return .medicalCompliance }
        if privateConversation { return .privateConversation }
        return nil
    }

    // MARK: - Public API

    /// Start buffering, unless Medical Compliance mode or a private conversation refuses it.
    /// Returns the refusal, or nil when the buffer is running (or already was).
    @discardableResult
    func start() -> StartRefusal? {
        if let refusal = Self.startRefusal(medicalCompliance: medicalCompliance(),
                                           privateConversation: privateConversation()) {
            if isActive { stop() }
            return refusal
        }
        guard !isActive else { return nil }
        isActive = true
        bufferStartTime = Date()

        let maxMinutes = maxBufferMinutes
        ingestQueue.async { [weak self] in
            self?.ring = nil                 // (re)created on the first buffer, sized to its rate
            self?.ringMaxMinutes = maxMinutes
        }

        // Ingest directly on the audio thread — no per-buffer main-actor hop. Conversion is bulk
        // (PCMConverter) and the ring append is O(bytes appended); the published duration is
        // refreshed on a 1s timer instead of once per buffer.
        wakeWordService?.addAudioBufferConsumer(id: "memory_rewind") { [weak self] buffer in
            self?.ingest(buffer)
        }

        durationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshDuration()
        }

        PrivacyLog.speech(.memoryRewind, .started, count: Int(maxBufferMinutes))
        return nil
    }

    /// Stops and clears a running buffer once Medical Compliance mode or a private conversation
    /// has begun. Called from the duration tick, so it takes effect within a second.
    private func stopIfNoLongerAllowed() {
        guard isActive, Self.startRefusal(medicalCompliance: medicalCompliance(),
                                          privateConversation: privateConversation()) != nil else { return }
        stop()
    }

    func stop() {
        isActive = false
        wakeWordService?.removeAudioBufferConsumer(id: "memory_rewind")
        durationTimer?.invalidate()
        durationTimer = nil
        ingestQueue.async { [weak self] in
            self?.ring?.reset()
            self?.ring = nil
        }
        bufferStartTime = nil
        bufferDurationMinutes = 0
        PrivacyLog.speech(.memoryRewind, .stopped)
    }

    // nonisolated: only touches ingest-queue state and hops to @MainActor for the UI update,
    // so it's safe to call from the nonisolated duration timer.
    private nonisolated func refreshDuration() {
        Task { @MainActor [weak self] in self?.stopIfNoLongerAllowed() }
        ingestQueue.async { [weak self] in
            guard let self, let ring = self.ring else { return }
            let minutes = Double(ring.count) / Double(Self.bytesPerMinute(at: self.bufferSampleRate))
            Task { @MainActor in self.bufferDurationMinutes = minutes }
        }
    }

    /// Transcribe the last N minutes (or all buffered audio) and return text
    func rewind(lastMinutes: Double = 2.0) async -> String {
        guard isActive else {
            return "Memory rewind is not active. Enable it in settings first."
        }

        let minutesToTranscribe = min(lastMinutes, max(bufferDurationMinutes, 0))

        // Read the most recent window off the ingest queue (where the ring lives).
        let (recentAudio, rate): (Data, Double) = await withCheckedContinuation { continuation in
            ingestQueue.async { [weak self] in
                guard let self, let ring = self.ring else {
                    continuation.resume(returning: (Data(), 16000))
                    return
                }
                let bytesPerMin = Self.bytesPerMinute(at: self.bufferSampleRate)
                // `minutesToTranscribe` is 0 when the fraction is < 1 min; fall back to the whole ring.
                let requested = minutesToTranscribe >= 1 ? Int(minutesToTranscribe) * bytesPerMin : ring.count
                continuation.resume(returning: (ring.snapshotSuffix(requested), self.bufferSampleRate))
            }
        }

        guard !recentAudio.isEmpty else {
            return "No audio buffered yet. Keep it running for a bit."
        }

        // The buffered room is transcribed on this phone or not at all: never sent to a server.
        guard recognizer?.supportsOnDeviceRecognition == true else {
            return Self.onDeviceUnavailableMessage
        }

        PrivacyLog.speech(.memoryRewind, .started, count: Int(minutesToTranscribe),
                          bytes: recentAudio.count, detail: PrivacyToken("transcribe"))

        // Convert raw PCM data to a WAV file for speech recognition
        let wavData = createWAV(from: recentAudio, sampleRate: rate)

        do {
            let transcript = try await transcribeAudio(wavData)
            if transcript.isEmpty {
                return "I couldn't make out any speech in the last \(Int(minutesToTranscribe)) minutes of audio."
            }
            return "Here's what was said in the last \(Int(minutesToTranscribe)) minutes:\n\n\(transcript)\n\nThe LLM should now summarize this for the user in a natural, conversational way."
        } catch RewindError.onDeviceRecognitionUnavailable {
            return Self.onDeviceUnavailableMessage
        } catch {
            return "Transcription failed: \(error.localizedDescription)"
        }
    }

    /// What the model is told when this phone cannot transcribe the buffer itself.
    nonisolated static let onDeviceUnavailableMessage = "This phone can't transcribe the buffered audio on the phone itself for the current speech language, and the buffer is never sent anywhere to be transcribed, so there is no recap. Tell the user plainly."

    /// The recognition request for a buffered window: on the phone only. Nil when the recogniser
    /// cannot recognise on-device, so the caller never falls back to server recognition.
    nonisolated static func recognitionRequest(for url: URL,
                                               supportsOnDeviceRecognition: Bool) -> SFSpeechURLRecognitionRequest? {
        guard supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        return request
    }

    // MARK: - Audio Buffer Management

    /// Called on the audio-render thread. Bulk-converts float32 → linear16 (one allocation) and
    /// appends into the ring on `ingestQueue`; the whole-buffer memmove of the old design is gone.
    private nonisolated func ingest(_ buffer: AVAudioPCMBuffer) {
        let rate = buffer.format.sampleRate
        let pcm = PCMConverter.linear16Mono(from: buffer)
        guard !pcm.isEmpty else { return }
        ingestQueue.async { [weak self] in
            guard let self else { return }
            self.bufferSampleRate = rate
            if self.ring == nil {
                let capacity = max(1, Int(self.ringMaxMinutes * Double(Self.bytesPerMinute(at: rate))))
                self.ring = RewindRingBuffer(capacity: capacity)
            }
            self.ring?.append(pcm)
        }
    }

    // MARK: - Transcription

    private func transcribeAudio(_ wavData: Data) async throws -> String {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw RewindError.recognizerUnavailable
        }

        // Write to temp file (SFSpeechURLRecognitionRequest needs a file URL)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("rewind_\(UUID().uuidString).wav")
        // Rolling-buffer audio is sensitive — encrypt the on-disk temp file at rest. It is
        // deleted as soon as recognition finishes (see `defer`). First-unlock rather than
        // `.complete`: "what did they just say?" is asked from the glasses with the phone locked,
        // and a `.complete` file cannot be written (or read back by the recogniser) while locked.
        try wavData.write(to: tempURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard let request = Self.recognitionRequest(
            for: tempURL, supportsOnDeviceRecognition: recognizer.supportsOnDeviceRecognition) else {
            throw RewindError.onDeviceRecognitionUnavailable
        }

        return try await withCheckedThrowingContinuation { continuation in
            recognizer.recognitionTask(with: request) { result, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                if let result = result, result.isFinal {
                    // BS P1: rolling-buffer audio is mostly ambience — drop unmistakable
                    // silence-decode artifacts before they read back as "what was said".
                    let text = TranscriptGuard.filter(
                        RecognizedBrandName.corrected(result.bestTranscription.formattedString),
                        expectedLocaleIdentifier: Config.speechRecognitionLocale) ?? ""
                    continuation.resume(returning: text)
                }
            }
        }
    }

    // MARK: - WAV Creation

    private func createWAV(from pcmData: Data, sampleRate: Double) -> Data {
        var data = Data()
        let dataSize = UInt32(pcmData.count)
        let fileSize = UInt32(36 + dataSize)

        // RIFF header
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: fileSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)

        // fmt chunk
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })   // PCM
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })   // mono
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate * 2).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })   // block align
        data.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })  // bits/sample

        // data chunk
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian) { Array($0) })
        data.append(pcmData)

        return data
    }
}

enum RewindError: LocalizedError {
    case recognizerUnavailable
    case onDeviceRecognitionUnavailable

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable: return "Speech recognizer not available"
        case .onDeviceRecognitionUnavailable: return "On-device speech recognition not available"
        }
    }
}
