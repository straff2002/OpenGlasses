import AVFoundation
import Foundation

/// Decodes single Opus packets, as the HeyCyan-family glasses send them on `0x59` (40-byte packets,
/// TOC `0x4B` = SILK wideband, 20 ms, mono), to 16 kHz mono signed 16-bit PCM with the system's own
/// Opus decoder (AudioToolbox through `AVAudioConverter`).
///
/// Separate from the stream on purpose: the microphone backend hands over encoded packets, and
/// decoding is the consumer's choice. Not wired into the voice loop in this change. The initializer
/// fails where the system has no Opus decoder; callers treat that as "no decode", not an error.
final class OpusPacketDecoder {

    static let sampleRate: Double = 16_000
    /// 20 ms at 16 kHz.
    static let samplesPerPacket: AVAudioFrameCount = 320

    private let converter: AVAudioConverter
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat

    init?() {
        var description = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: Self.samplesPerPacket, mBytesPerFrame: 0,
            mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0
        )
        guard let input = AVAudioFormat(streamDescription: &description),
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.sampleRate,
                                         channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        self.inputFormat = input
        self.outputFormat = output
        self.converter = converter
    }

    /// PCM16 little-endian samples for one packet, or nil when the decoder rejects it.
    func decode(_ packet: Data) -> Data? {
        guard !packet.isEmpty else { return nil }
        let compressed = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1,
                                                 maximumPacketSize: packet.count)
        packet.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            compressed.data.copyMemory(from: base, byteCount: packet.count)
        }
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        compressed.packetCount = 1
        compressed.byteLength = UInt32(packet.count)

        // Opus packets carry at most 120 ms; leave room for that rather than assume 20 ms.
        guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: Self.samplesPerPacket * 6) else {
            return nil
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: pcm, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return compressed
        }
        guard status != .error, error == nil, pcm.frameLength > 0,
              let samples = pcm.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(pcm.frameLength) * MemoryLayout<Int16>.size)
    }
}
