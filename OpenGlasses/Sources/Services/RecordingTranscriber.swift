@preconcurrency import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum RecordingTranscriptionOutcome: Equatable, Sendable {
    /// The transcript, and its lines with their times.
    case success(String, lines: [RecordedLine])
    case failure(String)
    case unavailable(String)
}

/// Transcribes a saved recording, keeping the time of each line. Cloud diarization goes first when
/// the wearer opted in (and not in Medical Compliance mode), then Apple's on-device long-form
/// transcriber, then the downloaded TinyASR model for the language (Plan PX), then the downloaded
/// SenseVoice model. Each takes over when the one before can't run, fails or hears nothing.
@MainActor
final class RecordingTranscriber {

    /// The transcribers, as functions so a test can stand in for each.
    struct Engines {
        var cloud: @MainActor (URL) async throws -> [SpeakerTurn]
        /// Nil when it can't run for this language or this file.
        var apple: @MainActor (URL) async throws -> [RecordedLine]?
        /// Nil when no model for this language is on the phone.
        var tinyASR: @MainActor (URL) async throws -> [RecordedLine]?
        /// False too for a language it doesn't have: it would write that down as one it does.
        var senseVoiceIsReady: @MainActor () -> Bool
        var senseVoice: @MainActor (_ samples: [Float], _ sampleRate: Double) async throws -> String
    }

    private let engines: Engines
    private let locale: () -> Locale
    private let chunkDuration: TimeInterval
    /// Whether a saved recording may be uploaded to Deepgram. The cloud-diarization opt-in, a key,
    /// and HIPAA mode off — `Config.isDiarizationConfigured`, the gate every diarization path takes.
    /// It used to be key-and-not-HIPAA alone, so a recording went to Deepgram with the diarization
    /// switch off (Plan HP P1 item 5). Injectable so a test can show the upload is attempted or not
    /// without a Keychain key.
    private let deepgramAllowed: () -> Bool

    init(
        engines: Engines,
        locale: @escaping () -> Locale = { SpeechLocaleResolver.current },
        chunkDuration: TimeInterval = 30,
        deepgramAllowed: @escaping () -> Bool = { Config.isDiarizationConfigured }
    ) {
        self.engines = engines
        self.locale = locale
        self.chunkDuration = chunkDuration
        self.deepgramAllowed = deepgramAllowed
    }

    convenience init(
        deepgram: DeepgramBatchService = DeepgramBatchService(),
        onDeviceEngine: OnDeviceASREngine? = nil,
        chunkDuration: TimeInterval = 30,
        deepgramAllowed: @escaping () -> Bool = { Config.isDiarizationConfigured }
    ) {
        let senseVoice = onDeviceEngine ?? OnDeviceASREngine()
        self.init(
            engines: Engines(
                cloud: { try await deepgram.diarize(fileURL: $0, mimeType: RecordingTranscriber.mimeType(for: $0)) },
                apple: { try await AppleFileTranscriber.lines(in: $0) },
                tinyASR: { try await TinyASRTranscriber.lines(in: $0) },
                senseVoiceIsReady: {
                    senseVoice.isReady && ASRModelBundle.hears(SpeechLocaleResolver.current)
                },
                senseVoice: { try await senseVoice.transcribe(samples: $0, sampleRate: $1) }),
            chunkDuration: chunkDuration,
            deepgramAllowed: deepgramAllowed)
    }

    func transcribe(fileURL: URL) async -> RecordingTranscriptionOutcome {
        var providerFailures: [String] = []

        if deepgramAllowed() {
            do {
                let turns = try await engines.cloud(fileURL).map {
                    SpeakerTurn(speaker: $0.speaker, text: RecognizedBrandName.corrected($0.text),
                                start: $0.start, end: $0.end)
                }
                let transcript = Self.join(turns: turns)
                if !transcript.isEmpty {
                    return .success(transcript, lines: RecordedLine.lines(from: turns))
                }
                providerFailures.append("Deepgram returned no transcript.")
            } catch {
                providerFailures.append(error.localizedDescription)
            }
        }

        var heardNothing = false
        for transcribe in [engines.apple, engines.tinyASR] {
            do {
                if let lines = try await transcribe(fileURL) {
                    if !lines.isEmpty { return Self.success(lines) }
                    heardNothing = true
                }
            } catch is CancellationError {
                return .failure("Transcription was cancelled.")
            } catch {
                providerFailures.append(error.localizedDescription)
            }
            guard !Task.isCancelled else { return .failure("Transcription was cancelled.") }
        }

        guard engines.senseVoiceIsReady() else {
            // It was listened to and there was no speech in it: finished, not failed.
            if heardNothing { return Self.success([]) }
            if providerFailures.isEmpty {
                return .unavailable(Self.whatIsNeeded(for: locale()))
            }
            return .failure(providerFailures.joined(separator: " "))
        }

        do {
            let reader = try RecordingAudioChunkReader(
                fileURL: fileURL,
                chunkDuration: chunkDuration
            )
            var lines: [RecordedLine] = []

            while let chunk = try await reader.nextChunk() {
                try Task.checkCancellation()
                let text = try await engines.senseVoice(chunk.samples, chunk.sampleRate)
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    // This model gives no times, so a line covers the whole piece it was read from.
                    lines.append(RecordedLine(start: chunk.start, end: chunk.end, text: cleaned))
                }
            }

            return Self.success(lines)
        } catch is CancellationError {
            return .failure("Transcription was cancelled.")
        } catch {
            providerFailures.append(error.localizedDescription)
            return .failure(providerFailures.joined(separator: " "))
        }
    }

    /// What would make a recording in this language possible to transcribe.
    static func whatIsNeeded(for locale: Locale) -> String {
        if let bundle = TinyASRModelBundle.bundle(for: locale) {
            return String(localized: "Download \(bundle.displayName) to transcribe on this phone.",
                          comment: "Why a recording has no transcript. The placeholder is one or two languages, such as Czech and Polish.")
        }
        guard !ASRModelBundle.hears(locale) else {
            return String(localized: "Configure Deepgram or download the on-device speech recognition model.")
        }
        let language = locale.language.languageCode.flatMap { Locale.current.localizedString(forLanguageCode: $0.identifier) }
        return String(localized: "Transcribing \(language ?? locale.identifier) isn't ready on this phone. Try again later, or configure Deepgram.",
                      comment: "Why a recording has no transcript. The placeholder is a language.")
    }

    private static func success(_ heard: [RecordedLine]) -> RecordingTranscriptionOutcome {
        let lines = heard.map { line in
            var line = line
            line.text = RecognizedBrandName.corrected(line.text)
            return line
        }
        return .success(lines.map(\.text).joined(separator: "\n"), lines: lines)
    }

    /// What the upload says the file is. An imported one may be any kind of audio.
    nonisolated static func mimeType(for url: URL) -> String {
        let fileExtension = url.pathExtension.lowercased()
        guard fileExtension != "m4a" else { return "audio/m4a" }
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "audio/m4a"
    }

    static func join(turns: [SpeakerTurn]) -> String {
        let usableTurns = turns.compactMap { turn -> SpeakerTurn? in
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return SpeakerTurn(
                speaker: turn.speaker,
                text: text,
                start: turn.start,
                end: turn.end
            )
        }
        let hasMultipleSpeakers = Set(usableTurns.compactMap(\.speaker)).count > 1
        guard hasMultipleSpeakers else { return usableTurns.map(\.text).joined(separator: " ") }

        // One person's long turn comes in several pieces; the speaker is named once for them all.
        var transcript = ""
        for (index, turn) in usableTurns.enumerated() {
            if index > 0, usableTurns[index - 1].speaker == turn.speaker {
                transcript += " " + turn.text
                continue
            }
            if index > 0 { transcript += "\n" }
            transcript += turn.speaker.map { "Speaker \($0 + 1): \(turn.text)" } ?? turn.text
        }
        return transcript
    }
}

private struct RecordingAudioChunk: Sendable {
    let samples: [Float]
    let sampleRate: Double
    /// Where the piece begins in the recording, in seconds.
    let start: TimeInterval

    var end: TimeInterval { start + Double(samples.count) / sampleRate }
}

/// Owns the decoder off the main actor and yields only one bounded PCM window at a time. A long
/// recording therefore never accumulates its decoded audio in memory while ASR is running.
private actor RecordingAudioChunkReader {
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private let frameCapacity: AVAudioFrameCount

    init(fileURL: URL, chunkDuration: TimeInterval) throws {
        guard chunkDuration > 0 else {
            throw RecordingTranscriberError.invalidAudioFormat
        }

        let file = try AVAudioFile(
            forReading: fileURL,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let format = file.processingFormat
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecordingTranscriberError.invalidAudioFormat
        }

        let requestedFrames = max(1, Int(format.sampleRate * chunkDuration))
        self.file = file
        self.format = format
        self.frameCapacity = AVAudioFrameCount(min(requestedFrames, Int(UInt32.max)))
    }

    func nextChunk() throws -> RecordingAudioChunk? {
        try Task.checkCancellation()
        guard file.framePosition < file.length else { return nil }
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: frameCapacity
        ) else {
            throw RecordingTranscriberError.couldNotAllocateBuffer
        }

        let start = Double(file.framePosition) / format.sampleRate
        try file.read(into: buffer, frameCount: frameCapacity)
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return nil }
        guard let channelData = buffer.floatChannelData else {
            throw RecordingTranscriberError.unsupportedPCMFormat
        }

        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frameCount)
        if channelCount == 1 {
            mono.withUnsafeMutableBufferPointer { destination in
                destination.baseAddress?.update(from: channelData[0], count: frameCount)
            }
        } else {
            let scale = 1 / Float(channelCount)
            for channel in 0..<channelCount {
                let source = channelData[channel]
                for frame in 0..<frameCount {
                    mono[frame] += source[frame] * scale
                }
            }
        }

        return RecordingAudioChunk(samples: mono, sampleRate: format.sampleRate, start: start)
    }
}

private enum RecordingTranscriberError: LocalizedError {
    case invalidAudioFormat
    case couldNotAllocateBuffer
    case unsupportedPCMFormat

    var errorDescription: String? {
        switch self {
        case .invalidAudioFormat:
            return String(localized: "The recording has an invalid audio format.")
        case .couldNotAllocateBuffer:
            return String(localized: "The recording could not be decoded.")
        case .unsupportedPCMFormat:
            return String(localized: "The recording's decoded PCM format is unsupported.")
        }
    }
}
