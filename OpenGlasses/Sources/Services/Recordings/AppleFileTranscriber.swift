import AVFoundation
import CoreMedia
import Foundation
import Speech

/// A recording read by Apple's long-form transcriber: on the phone, with the time of every line, and
/// with nothing for the wearer to download.
enum AppleFileTranscriber {

    /// The recording's lines, or nil when the transcriber can't take it: the file can't be opened,
    /// the language isn't one it has, or its model isn't on the phone. The model is asked for then,
    /// for next time, and nothing waits for it.
    static func lines(in url: URL) async throws -> [RecordedLine]? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let locale = SpeechLocaleResolver.current
        let (availability, supported) = await SpeechAnalyzerCaptionEngine.availability(for: locale)
        guard availability == .installed, let supported else {
            if availability == .supportedNotInstalled {
                await SpeechAnalyzerCaptionEngine.installAssetsInBackground(for: locale)
            }
            return nil
        }

        // Not the captions' transcriber, which gives up accuracy for speed: nobody is waiting on a line.
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            // Read from the start: the results are a stream, and it ends when the analyzer finishes.
            async let heard = pieces(from: transcriber)
            do {
                if let end = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                // Or the stream would never end, and the pieces would be waited for without end.
                await analyzer.cancelAndFinishNow()
                throw error
            }
            let found = try await heard
            return lines(from: found)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// One result: the text of a stretch of the audio, in seconds.
    struct Piece: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval
        var text: String
    }

    private static func pieces(from transcriber: SpeechTranscriber) async throws -> [Piece] {
        var pieces: [Piece] = []
        for try await result in transcriber.results {
            guard let start = seconds(result.range.start), let end = seconds(result.range.end) else { continue }
            add(Piece(start: start, end: end, text: String(result.text.characters)), to: &pieces)
        }
        return pieces
    }

    /// The transcriber sends a stretch again as it hears more of it, and needn't resend one it has
    /// settled on. So a result takes the place of what was there for the same audio, and whatever is
    /// left at the end is the transcript. (`CaptionSegmentAssembler` does this for live captions,
    /// which have no use for the times.)
    static func add(_ piece: Piece, to pieces: inout [Piece]) {
        pieces.removeAll { $0.start < piece.end - 0.001 && piece.start < $0.end - 0.001 }
        pieces.append(piece)
    }

    static func lines(from pieces: [Piece]) -> [RecordedLine] {
        pieces.sorted { $0.start < $1.start }.compactMap { piece in
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : RecordedLine(start: max(0, piece.start), end: max(0, piece.end), text: text)
        }
    }

    private static func seconds(_ time: CMTime) -> TimeInterval? {
        time.isValid && time.isNumeric ? time.seconds : nil
    }
}
