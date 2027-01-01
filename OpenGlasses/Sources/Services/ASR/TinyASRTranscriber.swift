import Dispatch
import Foundation
import TinyASR

enum TinyASRError: LocalizedError, Equatable {
    case couldNotOpenModel
    case couldNotReadRecording
    case engineFailed

    var errorDescription: String? {
        switch self {
        case .couldNotOpenModel:
            return String(localized: "The speech recognition model could not be opened. Remove it and download it again.")
        case .couldNotReadRecording:
            return String(localized: "The recording could not be decoded.")
        case .engineFailed:
            return String(localized: "Speech recognition stopped because of an error.")
        }
    }
}

/// Transcribes a saved recording with a downloaded TinyASR model (Plan PX).
enum TinyASRTranscriber {

    /// The recording's lines, or nil when no model for the language is on the phone.
    static func lines(in url: URL, locale: Locale = SpeechLocaleResolver.current,
                      modelDirectory: URL? = nil) async throws -> [RecordedLine]? {
        guard let bundle = TinyASRModelBundle.bundle(for: locale),
              let language = TinyASRModelBundle.languageCode(of: locale) else { return nil }
        let store = TinyASRModelStore(bundle: bundle, directory: modelDirectory)
        guard store.isModelPresent else { return nil }
        guard let reader = await RecordedPartAudioReader(file: url) else { throw TinyASRError.couldNotReadRecording }

        let engine = TinyASREngine()
        try await engine.open(model: store.fileURL(bundle.model.name),
                              voiceDetector: store.fileURL(TinyASRModelBundle.voiceDetector.name),
                              language: language)
        var words: [Word] = []
        // Ten seconds at a time, so a cancelled transcription stops soon.
        while let window = await reader.next(seconds: 10) {
            try Task.checkCancellation()
            words += try await engine.add(window.samples)
        }
        try Task.checkCancellation()
        words += try await engine.finish()
        return lines(from: words).compactMap { line in
            guard let text = TranscriptGuard.filter(line.text, expectedLocaleIdentifier: locale.identifier) else { return nil }
            return RecordedLine(start: line.start, end: line.end, text: text)
        }
    }

    /// A word and when it was said, in seconds from the start of the recording.
    struct Word: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval
        /// Written onto the word before it, with no space.
        var joins: Bool
        var text: String
    }

    /// Reads what the engine hands back: one word per line, its parts separated by tabs.
    static func words(from output: String) -> [Word] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let start = TimeInterval(parts[0]), let end = TimeInterval(parts[1]),
                  !parts[3].isEmpty else { return nil }
            return Word(start: start, end: max(start, end), joins: parts[2] == "1", text: String(parts[3]))
        }
    }

    /// A line ends with a sentence once it is this long, and anywhere once it is `longestLine`.
    private static let shortestLine: TimeInterval = 5
    private static let longestLine: TimeInterval = 20
    /// A silence this long starts a new line, so a line's time is when its words were said.
    private static let pause: TimeInterval = 2
    private static let sentenceEnds: Set<Character> = [".", "?", "!", "…", "؟", "۔"]

    static func lines(from words: [Word]) -> [RecordedLine] {
        var lines: [RecordedLine] = []
        for word in words {
            guard var line = lines.last, !startsLine(word, after: line) else {
                lines.append(RecordedLine(start: word.start, end: word.end, text: word.text))
                continue
            }
            line.text += (word.joins ? "" : " ") + word.text
            line.end = max(line.end, word.end)
            lines[lines.count - 1] = line
        }
        return lines
    }

    private static func startsLine(_ word: Word, after line: RecordedLine) -> Bool {
        if word.joins { return false }
        let length = line.end - line.start
        return word.start - line.end >= pause || length >= longestLine
            || (length >= shortestLine && line.text.last.map(sentenceEnds.contains) == true)
    }
}

/// The engine, for one recording. It works on its own queue: each call keeps a processor core busy,
/// which Swift's shared threads are not for.
private actor TinyASREngine {
    private let queue = DispatchSerialQueue(label: "com.openglasses.tinyasr", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Closes the engine when the actor goes, whichever thread that is on.
    private final class Handle {
        let asr: OpaquePointer
        init(_ asr: OpaquePointer) { self.asr = asr }
        deinit { avk_asr_close(asr) }
    }

    private var handle: Handle?

    func open(model: URL, voiceDetector: URL, language: String) throws {
        guard let asr = avk_asr_open(model.path, voiceDetector.path, language, nil, 0) else {
            throw TinyASRError.couldNotOpenModel
        }
        handle = Handle(asr)
    }

    func add(_ samples: [Float]) throws -> [TinyASRTranscriber.Word] {
        guard let asr = handle?.asr, avk_asr_push(asr, samples, samples.count) == 0 else {
            throw TinyASRError.engineFailed
        }
        return try ready(asr)
    }

    func finish() throws -> [TinyASRTranscriber.Word] {
        guard let asr = handle?.asr, avk_asr_finish(asr) == 0 else { throw TinyASRError.engineFailed }
        return try ready(asr)
    }

    private func ready(_ asr: OpaquePointer) throws -> [TinyASRTranscriber.Word] {
        var words: [TinyASRTranscriber.Word] = []
        while let output = avk_asr_next(asr) {
            words += TinyASRTranscriber.words(from: String(cString: output))
        }
        // The engine also hands back nothing when it has failed.
        guard avk_asr_failed(asr) == 0 else { throw TinyASRError.engineFailed }
        return words
    }
}
