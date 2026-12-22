import AVFoundation

/// Reads a sound file into the samples `SoundPreparation` works on: mono, at its rate.
enum SoundDecoder {

    /// How much of a file is read. The longest moment takes eight seconds, and the wearer chooses
    /// which part, so there is no use in holding an album.
    static let longest: TimeInterval = 120

    struct Decoded: Equatable, Sendable {
        let samples: [Float]
        /// The file went on past `longest`.
        let truncated: Bool
        var seconds: Double { Double(samples.count) / SoundPreparation.sampleRate }
    }

    enum Failure: Error { case unreadable }

    /// Anything the phone can play. Call it off the main thread.
    static func decode(_ url: URL) throws -> Decoded {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.sampleRate > 0, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { throw Failure.unreadable }
        let most = Int(longest * format.sampleRate)
        var samples: [Float] = []
        while samples.count < most, file.framePosition < file.length {
            do {
                try file.read(into: buffer)
            } catch {
                // Damaged part way through: what was read is still a sound.
                if samples.isEmpty { throw error }
                break
            }
            guard buffer.frameLength > 0 else { break }
            samples += mono(buffer)
        }
        guard !samples.isEmpty else { throw Failure.unreadable }
        let truncated = samples.count >= most && file.framePosition < file.length
        return Decoded(samples: try resampled(Array(samples.prefix(most)), from: format.sampleRate), truncated: truncated)
    }

    /// A buffer's samples as one channel, whichever way the buffer is laid out.
    static func mono(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let stride = buffer.stride
        guard frames > 0, channels > 0 else { return [] }
        if let data = buffer.floatChannelData {
            return SoundPreparation.mono((0..<channels).map { c in (0..<frames).map { data[c][$0 * stride] } })
        }
        if let data = buffer.int16ChannelData {
            return SoundPreparation.mono((0..<channels).map { c in (0..<frames).map { Float(data[c][$0 * stride]) / 32_768 } })
        }
        return []
    }

    /// Mono samples at `rate`, at the rate the app keeps its sounds in.
    static func resampled(_ samples: [Float], from rate: Double) throws -> [Float] {
        let target = SoundPreparation.sampleRate
        guard rate != target, !samples.isEmpty else { return samples }
        guard let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: target, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output),
              let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
              let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(
                (Double(samples.count) * target / rate).rounded(.up)) + 4_096),
              let from = source.floatChannelData else { throw Failure.unreadable }
        source.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { from[0].update(from: $0.baseAddress!, count: samples.count) }

        let feed = OneBuffer(source)
        var problem: NSError?
        let status = converter.convert(to: result, error: &problem) { _, state in
            guard let next = feed.take() else {
                state.pointee = .endOfStream
                return nil
            }
            state.pointee = .haveData
            return next
        }
        guard status != .error, let to = result.floatChannelData else { throw problem ?? Failure.unreadable }
        return Array(UnsafeBufferPointer(start: to[0], count: Int(result.frameLength)))
    }

    /// Hands the converter its one buffer, then nothing. The converter asks on the calling thread.
    private final class OneBuffer: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        func take() -> AVAudioPCMBuffer? {
            defer { buffer = nil }
            return buffer
        }
    }
}
