import AVFoundation
import Foundation

/// Makes one audio file of a watch recording's pieces. Each piece is decoded and the whole encoded
/// once, so the silence an encoder adds to the ends of a file doesn't become a click every 30 seconds.
enum WatchRecordingJoiner {

    struct Joined: Equatable, Sendable {
        let duration: TimeInterval
        /// Pieces that couldn't be decoded, and were left out.
        let skipped: Int
    }

    enum Failure: Error, Equatable {
        /// A piece can't be opened now: in Medical Compliance mode none can be while the phone is
        /// locked. Nothing is wrong with it.
        case locked
        /// Not one piece holds any audio.
        case nothingPlayable
        case notWritten
    }

    /// Nothing is left at `destination` when it throws.
    static func join(_ pieces: [URL], to destination: URL, fileManager: FileManager = .default) async throws -> Joined {
        for piece in pieces {
            guard let handle = try? FileHandle(forReadingFrom: piece) else { throw Failure.locked }
            try? handle.close()
        }
        try? fileManager.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: WatchRecordingWire.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 48_000,   // as the phone's own recordings
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        // The watch's microphone hears the assistant when it is played aloud, as any would.
        RecordingProvenanceMetadata.apply(to: writer, assistantVoiceMayBeIncluded: true)
        guard writer.startWriting() else { throw Failure.notWritten }
        writer.startSession(atSourceTime: .zero)

        do {
            var frames: AVAudioFramePosition = 0
            var skipped = 0
            for piece in pieces {
                let added = try await append(piece, at: frames, to: input, of: writer)
                if added == 0 { skipped += 1 }
                frames += added
            }
            guard frames > 0 else { throw Failure.nothingPlayable }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw Failure.notWritten }
            return Joined(duration: Double(frames) / WatchRecordingWire.sampleRate, skipped: skipped)
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    /// Adds one piece and returns how many frames it held. 0 for one that isn't audio of ours.
    private static func append(_ piece: URL, at start: AVAudioFramePosition, to input: AVAssetWriterInput,
                               of writer: AVAssetWriter) async throws -> AVAudioFramePosition {
        guard let file = try? AVAudioFile(forReading: piece),
              file.processingFormat.sampleRate == WatchRecordingWire.sampleRate,
              file.processingFormat.channelCount == 1 else { return 0 }
        var written: AVAudioFramePosition = 0
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384),
                  (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 else { break }
            let time = CMTime(value: start + written, timescale: CMTimeScale(WatchRecordingWire.sampleRate))
            guard let sample = PCMSampleBuffer.make(from: buffer, presentationTime: time) else { break }
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw Failure.notWritten }
                try await Task.sleep(for: .milliseconds(2))
            }
            guard input.append(sample) else { throw Failure.notWritten }
            written += AVAudioFramePosition(buffer.frameLength)
        }
        return written
    }
}
