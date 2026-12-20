import AVFoundation
import Foundation

/// One clip to play to every recogniser: a line of `manifest.json` (make-clips.py) or one of the
/// owner's recordings (`Recorder`). All times are seconds from the start of the file.
struct Clip: Codable, Sendable {
    var id: String
    var part: String
    var voice: String
    var cond: String
    var path: String
    /// What follows the speech, in its own file; nil when the recording carries its own.
    var tail: String?
    /// Where the body ends inside a recording that carries its own tail (the moment Stop was tapped).
    var split: Double?
    var ref: String
    var speechStart: Double?
    var speechEnd: Double?
    var seconds: Double
    var pauseMs: Int?

    var key: String { path }
}

struct LoadedClip: Sendable {
    let clip: Clip
    /// The speech, 16 kHz mono.
    let body: [Float]
    /// What came after it.
    let tail: [Float]
}

enum ClipStore {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static var synthetic: URL { documents.appendingPathComponent("clips", isDirectory: true) }
    static var recordings: URL { documents.appendingPathComponent("recordings", isDirectory: true) }

    static func load(from directory: URL) throws -> [LoadedClip] {
        let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        return try JSONDecoder().decode([Clip].self, from: data).map { clip in
            let all = try samples(directory.appendingPathComponent(clip.path))
            if let split = clip.split {
                let cut = min(all.count, Int(split * 16000))
                return LoadedClip(clip: clip, body: Array(all[..<cut]), tail: Array(all[cut...]))
            }
            let tail = try clip.tail.map { try samples(directory.appendingPathComponent($0)) } ?? []
            return LoadedClip(clip: clip, body: all, tail: tail)
        }
    }

    /// A sound file as 16 kHz mono floats, resampled if it was recorded at another rate.
    static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buffer)
        guard file.processingFormat.sampleRate != 16000 || file.processingFormat.channelCount != 1 else {
            return floats(buffer)
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format16k) else { return [] }
        let capacity = Double(file.length) * 16000 / file.processingFormat.sampleRate + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format16k, frameCapacity: AVAudioFrameCount(capacity)) else { return [] }
        var given = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if let failure { throw failure }
        return floats(out)
    }

    static let format16k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1,
                                         interleaved: false)!

    static func buffer(_ samples: ArraySlice<Float>) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format16k, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { buffer.floatChannelData![0].update(from: base, count: source.count) }
        }
        return buffer
    }

    private static func floats(_ buffer: AVAudioPCMBuffer) -> [Float] {
        Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}
