#if NEUTTS_ENABLED
import Foundation
import NeuTTS

/// The NeuTTS C library, one model and one voice open at a time. Every call into it runs on a
/// private serial queue, because calls on one model must not overlap. Compiled only when
/// `NEUTTS_ENABLED` links the vendored library (`Vendor/NeuTTS`).
final class NeuTTSSynthesizer: @unchecked Sendable {

    private let modelDirectory: URL
    private let queue = DispatchQueue(label: "com.openglasses.neutts.synthesizer", qos: .userInitiated)
    // Touched only on `queue`, and in `deinit`, when nothing else can hold this.
    private var model: OpaquePointer?
    private var voice: OpaquePointer?
    private var openVoiceID: String?

    init(modelDirectory: URL) {
        self.modelDirectory = modelDirectory
    }

    deinit {
        // Voices close before their model.
        if let voice { neutts_voice_close(voice) }
        if let model { neutts_model_close(model) }
    }

    /// Whether the linked library could send usage reports. False: it is built without (Plan PP), and a test holds it there.
    static var canReportUsage: Bool {
        neutts_telemetry_enabled() != 0 || !String(cString: neutts_telemetry_url()).isEmpty
    }

    /// The text front-end's data, which ships inside the library's own bundle.
    static var frontEndData: URL? {
        Bundle(identifier: "com.neuphonic.NeuTTS")?.url(forResource: "neutts-data", withExtension: nil)
    }

    /// The pieces said one after another, as one 16-bit mono WAV. Stops between pieces when cancelled.
    func synthesizeWAV(_ pieces: [String], voice: NeuTTSVoice, readingCode: String) async throws -> Data {
        var pcm = Data()
        for piece in pieces {
            try Task.checkCancellation()
            pcm.append(try await onQueue { try self.pcmSamples(for: piece, voice: voice, readingCode: readingCode) })
        }
        guard !pcm.isEmpty else { throw NeuTTSError.inferenceFailed }
        return GeminiSpeechAudio.wav(pcm16Mono: pcm, sampleRate: Int(NEUTTS_SAMPLE_RATE))
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    // MARK: On the queue

    /// One piece as 16-bit samples. A piece that would run past the engine's 30 seconds is cut in
    /// two and tried again, so no words are lost.
    private func pcmSamples(for text: String, voice: NeuTTSVoice, readingCode: String) throws -> Data {
        let model = try openModel()
        let handle = try open(voice, on: model)
        var audio: OpaquePointer?
        let status = neutts_synthesize(model, handle, text, readingCode, 0, &audio)
        defer { if let audio { neutts_audio_free(audio) } }

        if status == NEUTTS_ERR_INVALID_ARG || (status == NEUTTS_OK && neutts_audio_cut_short(audio) == 1) {
            let halves = KeyedVoiceRequests.pieces(of: text, limit: text.utf16.count / 2)
            guard halves.count > 1, text.utf16.count > 20 else { throw NeuTTSError.inferenceFailed }
            return try halves.reduce(into: Data()) { joined, half in
                joined.append(try pcmSamples(for: half, voice: voice, readingCode: readingCode))
            }
        }
        guard status == NEUTTS_OK, let audio else { throw NeuTTSError.inferenceFailed }
        var count = 0
        guard let samples = neutts_audio_samples(audio, &count), count > 0 else { throw NeuTTSError.inferenceFailed }
        return Self.pcm16(UnsafeBufferPointer(start: samples, count: count))
    }

    private func openModel() throws -> OpaquePointer {
        if let model { return model }
        guard let data = Self.frontEndData else { throw NeuTTSError.modelLoadFailed }
        var options = neutts_options_default()
        options.neural_engine = Int32(NEUTTS_NEURAL_ENGINE_OFF.rawValue)
        // Built without anywhere to report to; said here as well (Plan PP).
        options.telemetry = 0
        var opened: OpaquePointer?
        let status = data.path.withCString { directory in
            options.data_dir = directory
            return neutts_model_open(modelDirectory.appendingPathComponent(NeuTTSModelBundle.backboneFile).path,
                                     modelDirectory.appendingPathComponent(NeuTTSModelBundle.decoderFile).path,
                                     &options, &opened)
        }
        guard status == NEUTTS_OK, let opened else { throw NeuTTSError.modelLoadFailed }
        model = opened
        return opened
    }

    private func open(_ wanted: NeuTTSVoice, on model: OpaquePointer) throws -> OpaquePointer {
        if let voice, openVoiceID == wanted.id { return voice }
        guard let file = NeuTTSVoiceCatalog.file(for: wanted) else { throw NeuTTSError.modelLoadFailed }
        var opened: OpaquePointer?
        guard neutts_voice_open(model, file.path, wanted.transcript, wanted.language, &opened) == NEUTTS_OK,
              let opened else { throw NeuTTSError.modelLoadFailed }
        if let voice { neutts_voice_close(voice) }
        voice = opened
        openVoiceID = wanted.id
        return opened
    }

    private static func pcm16(_ samples: UnsafeBufferPointer<Float>) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            withUnsafeBytes(of: Int16(max(-1, min(1, sample)) * 32767).littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}
#endif
