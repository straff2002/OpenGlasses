import AVFoundation

/// Writes the microphone's audio as one short file after another, none of it lost between them.
///
/// The engine's tap calls `write` on its own thread and the recorder ends it from the main actor,
/// so everything is behind a lock.
final class WatchPieceWriter: @unchecked Sendable {
    enum Failure: Error { case notStarted }

    private let lock = NSLock()
    private let pieceURL: (Int) -> URL
    /// A piece is whole. On the writing thread.
    private let onPiece: @Sendable (Int) -> Void
    /// Nothing more can be written: the watch is full, or the audio can't be converted. Once.
    private let onFailure: @Sendable () -> Void

    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var number = 0
    private var framesInPiece: AVAudioFramePosition = 0
    private var totalFrames: AVAudioFramePosition = 0
    private var hasFailed = false

    init(pieceURL: @escaping (Int) -> URL, onPiece: @escaping @Sendable (Int) -> Void,
         onFailure: @escaping @Sendable () -> Void) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: WatchRecordingWire.sampleRate, channels: 1) else {
            throw Failure.notStarted
        }
        self.format = format
        self.pieceURL = pieceURL
        self.onPiece = onPiece
        self.onFailure = onFailure
    }

    /// How much has been recorded, in seconds.
    var recorded: TimeInterval {
        lock.withLock { Double(totalFrames) / format.sampleRate }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        var finished: Int?
        var failed = false
        lock.withLock {
            guard !hasFailed else { return }
            do {
                guard let converted = try convert(buffer), converted.frameLength > 0 else { return }
                let file = try file ?? openPiece()
                self.file = file
                try file.write(from: converted)
                framesInPiece += AVAudioFramePosition(converted.frameLength)
                totalFrames += AVAudioFramePosition(converted.frameLength)
                if Double(framesInPiece) >= WatchRecordingWire.pieceSeconds * format.sampleRate {
                    finished = closePiece()
                }
            } catch {
                hasFailed = true
                failed = true
            }
        }
        if let finished { onPiece(finished) }
        if failed { onFailure() }
    }

    /// End the piece being written and return the number of the last whole one, which may have ended
    /// by itself a moment ago. Nil when nothing was written. What is written after this goes into the
    /// next.
    func endPiece() -> Int? {
        lock.withLock { closePiece() ?? (number > 0 ? number - 1 : nil) }
    }

    private func openPiece() throws -> AVAudioFile {
        framesInPiece = 0
        return try AVAudioFile(forWriting: pieceURL(number), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: WatchRecordingWire.bitRate,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    private func closePiece() -> Int? {
        guard let file else { return nil }
        // Closing writes the index the file can't be played without.
        file.close()
        self.file = nil
        defer { number += 1 }
        return number
    }

    /// The microphone may be at another rate, and changes when headphones are put on.
    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter else { throw Failure.notStarted }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw Failure.notStarted }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            // Once, then "no more for now": the converter keeps what it needs for the next buffer.
            guard !given else {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if let error { throw error }
        return output
    }
}
