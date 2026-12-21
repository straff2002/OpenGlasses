import AVFoundation
import CoreML
import CoreMedia
import Foundation
import ParakeetKit
import Speech

struct Partial: Codable, Sendable {
    /// Seconds from the first sample fed.
    var at: Double
    var text: String
}

struct Outcome: Codable, Sendable {
    var text: String
    /// From the last sample of speech being handed over to the final text.
    var finalSeconds: Double
    /// Every change of the running text. Only a paced run's times mean anything.
    var partials: [Partial] = []
    var error: String?
}

/// One recogniser under test. `paced` feeds the audio at the speed it was spoken, as a microphone
/// would; without it the clip goes in as fast as the recogniser takes it.
protocol BenchEngine: AnyObject {
    var name: String { get }
    func load() async throws
    func run(_ samples: [Float], paced: Bool) async throws -> Outcome
    func unload() async
}

enum BenchError: LocalizedError {
    case missing(String)
    var errorDescription: String? {
        switch self { case .missing(let what): return what }
    }
}

/// Hands `samples` over in 100 ms pieces. Paced, each piece arrives when it would have been spoken.
func feed(_ samples: [Float], paced: Bool, piece: Int = 1600, _ give: (ArraySlice<Float>) async throws -> Void) async throws {
    let clock = ContinuousClock(), began = clock.now
    var at = 0
    while at < samples.count {
        let end = min(at + piece, samples.count)
        if paced { try await clock.sleep(until: began + .seconds(Double(end) / 16000)) }
        try await give(samples[at..<end])
        at = end
    }
}

final class Timeline: @unchecked Sendable {
    private let lock = NSLock()
    private let began = Date()
    private var items: [Partial] = []
    func note(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        if items.last?.text != text { items.append(Partial(at: Date().timeIntervalSince(began), text: text)) }
    }
    var partials: [Partial] { lock.lock(); defer { lock.unlock() }; return items }
}

// MARK: - Parakeet, whole utterance

final class ParakeetBatchEngine: BenchEngine {
    let name: String
    private let folder: String, version: AsrModelVersion, units: MLComputeUnits?, vocabulary: [String]
    private var manager: AsrManager?

    init(name: String, folder: String, version: AsrModelVersion, encoderUnits: MLComputeUnits? = nil, vocabulary: [String] = []) {
        self.name = name; self.folder = folder; self.version = version; units = encoderUnits; self.vocabulary = vocabulary
    }

    static func directory(_ folder: String) -> URL {
        ClipStore.documents.appendingPathComponent("models/\(folder)", isDirectory: true)
    }

    func load() async throws {
        // `loadLocal` never touches the network: a missing file fails here.
        let models = try AsrModels.loadLocal(from: Self.directory(folder), version: version, encoderComputeUnits: units)
        let manager = AsrManager(config: .default, models: models)
        if !vocabulary.isEmpty { await manager.setCustomVocabulary(vocabulary.map { CustomVocabularyTerm(text: $0) }) }
        self.manager = manager
    }

    func run(_ samples: [Float], paced: Bool) async throws -> Outcome {
        guard let manager else { throw BenchError.missing("not loaded") }
        if paced { try await Task.sleep(for: .seconds(Double(samples.count) / 16000)) }
        let began = Date()
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return Outcome(text: result.text, finalSeconds: Date().timeIntervalSince(began))
    }

    func unload() async { await manager?.cleanup(); manager = nil }
}

// MARK: - Parakeet EOU, streaming

final class ParakeetEouEngine: BenchEngine {
    let name: String
    private let chunk: StreamingChunkSize, debounceMs: Int
    private var manager: StreamingEouAsrManager?
    static func folder(_ chunk: StreamingChunkSize) -> String { "parakeet-realtime-eou-120m-coreml/\(chunk.modelSubdirectory)" }

    /// `debounceMs` defaults to far past any clip, so text runs read every word whatever the
    /// end-of-utterance token does.
    init(chunk: StreamingChunkSize, debounceMs: Int = 3_600_000) {
        name = "parakeet-eou-\(chunk.modelSubdirectory)"
        self.chunk = chunk; self.debounceMs = debounceMs
    }

    func load() async throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let manager = StreamingEouAsrManager(configuration: configuration, chunkSize: chunk, eouDebounceMs: debounceMs)
        try await manager.loadModels(from: ParakeetBatchEngine.directory(Self.folder(chunk)))
        self.manager = manager
    }

    func run(_ samples: [Float], paced: Bool) async throws -> Outcome {
        guard let manager else { throw BenchError.missing("not loaded") }
        await manager.reset()
        let line = Timeline()
        await manager.setPartialCallback { line.note($0) }
        try await feed(samples, paced: paced) { _ = try await manager.process(audioBuffer: ClipStore.buffer($0)) }
        let ended = Date()
        let text = try await manager.finish()
        return Outcome(text: text, finalSeconds: Date().timeIntervalSince(ended), partials: paced ? line.partials : [])
    }

    struct Turn: Codable, Sendable {
        /// When the turn was called over, in seconds of audio, with the time spent computing added
        /// as it would fall on a live microphone. Nil when it never was.
        var endedAt: Double?
        var textAtEnd: String?
        var audioSeconds: Double
        var computeSeconds: Double
        var slowestPieceSeconds: Double
    }

    /// Plays the speech and then what followed it, and notes when the model calls the turn over.
    func turn(_ clip: LoadedClip) async throws -> Turn {
        guard let manager else { throw BenchError.missing("not loaded") }
        await manager.reset()
        let heard = Timeline()
        await manager.setEouCallback { heard.note($0) }
        let samples = clip.body + clip.tail
        var ready = 0.0, fed = 0, compute = 0.0, slowest = 0.0
        var turn = Turn(audioSeconds: Double(samples.count) / 16000, computeSeconds: 0, slowestPieceSeconds: 0)
        // 80 ms pieces, the shortest shift, so no call does more than one chunk's work at 160 ms.
        try await feed(samples, paced: false, piece: 1280) { piece in
            let began = Date()
            _ = try await manager.process(audioBuffer: ClipStore.buffer(piece))
            let took = Date().timeIntervalSince(began)
            fed += piece.count
            compute += took
            slowest = max(slowest, took)
            ready = max(ready, Double(fed) / 16000) + took
            if turn.endedAt == nil, let end = heard.partials.first { turn.endedAt = ready; turn.textAtEnd = end.text }
        }
        turn.computeSeconds = compute
        turn.slowestPieceSeconds = slowest
        return turn
    }

    func unload() async { await manager?.cleanup(); manager = nil }
}

// MARK: - Apple

/// `SpeechAnalyzer` set up as the app's captions set it up (`SpeechAnalyzerCaptionEngine`).
final class AnalyzerEngine: BenchEngine {
    let name: String
    private let words: [String]
    private var locale = Locale(identifier: "en-US")

    init(name: String, words: [String] = []) { self.name = name; self.words = words }

    private func make() -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    func load() async throws {
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw BenchError.missing("SpeechTranscriber is not available for en-US")
        }
        locale = supported
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [make()]) {
            try await request.downloadAndInstall()
        }
    }

    func run(_ samples: [Float], paced: Bool) async throws -> Outcome {
        let transcriber = make()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let converter = AVAudioConverter(from: ClipStore.format16k, to: format) else {
            throw BenchError.missing("no analyzer audio format")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        let line = Timeline()
        let results = Task { () -> String in
            var done = ""
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal { done += text; line.note(done) } else { line.note(done + text) }
            }
            return done
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        try await feed(samples, paced: paced) { piece in
            let source = ClipStore.buffer(piece)
            let capacity = Double(piece.count) * format.sampleRate / 16000 + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : source
            }
            continuation.yield(AnalyzerInput(buffer: out))
        }
        let ended = Date()
        continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let text = try await results.value
        return Outcome(text: text.trimmingCharacters(in: .whitespaces), finalSeconds: Date().timeIntervalSince(ended),
                       partials: paced ? line.partials : [])
    }

    func unload() async {}
}

/// `SFSpeechRecognizer` forced on-device, fed buffers as the app's dictation feeds it.
final class LegacySpeechEngine: BenchEngine {
    let name: String
    private let words: [String]
    private var recognizer: SFSpeechRecognizer?

    init(name: String, words: [String] = []) { self.name = name; self.words = words }

    func load() async throws {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw BenchError.missing("Speech recognition was not allowed") }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard recognizer?.supportsOnDeviceRecognition == true else {
            throw BenchError.missing("No on-device en-US model for SFSpeechRecognizer")
        }
    }

    private final class Run: @unchecked Sendable {
        let lock = NSLock()
        var committed = "", live = "", finished = false
        var continuation: CheckedContinuation<Void, Never>?
        /// The closed stretches and the live one. Some results repeat what was closed; count it once.
        var all: String {
            if live.isEmpty || committed.hasSuffix(live) { return committed }
            if live.hasPrefix(committed) { return live }
            return committed + " " + live
        }
        func finish() {
            lock.lock()
            let waiting = finished ? nil : continuation
            finished = true; continuation = nil
            lock.unlock()
            waiting?.resume()
        }
    }

    func run(_ samples: [Float], paced: Bool) async throws -> Outcome {
        guard let recognizer else { throw BenchError.missing("not loaded") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = words
        let line = Timeline(), run = Run()
        let failure = Timeline()
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                run.lock.lock()
                run.live = result.bestTranscription.formattedString
                let all = run.all
                // On-device, a pause can close one stretch of speech and start the text afresh. The
                // metadata marks the close; keep that stretch so a pause costs the engine nothing.
                if result.speechRecognitionMetadata != nil, !result.isFinal { run.committed = all; run.live = "" }
                run.lock.unlock()
                line.note(all)
                if result.isFinal { run.finish() }
            }
            if let error { failure.note(error.localizedDescription); run.finish() }
        }
        try await feed(samples, paced: paced) { request.append(ClipStore.buffer($0)) }
        let ended = Date()
        request.endAudio()
        let guardTask = Task { try await Task.sleep(for: .seconds(15)); failure.note("no final in 15 s"); run.finish() }
        await withCheckedContinuation { c in
            run.lock.lock()
            if run.finished { run.lock.unlock(); c.resume() } else { run.continuation = c; run.lock.unlock() }
        }
        guardTask.cancel()
        let took = Date().timeIntervalSince(ended)
        task.cancel()
        return Outcome(text: run.all, finalSeconds: took, partials: paced ? line.partials : [], error: failure.partials.first?.text)
    }

    func unload() async { recognizer = nil }
}
