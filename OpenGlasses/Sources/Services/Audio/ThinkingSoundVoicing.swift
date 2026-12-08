import AVFoundation

/// Which pitch the thinking pad (`TextToSpeechService.startThinkingSound()`) is voiced at, chosen
/// from where the sound is about to come out.
///
/// The pad is a soft chord with a slow swell, played every 2 seconds while the assistant works.
/// Its usual voicing sits at 120/180/240 Hz. A Bluetooth hands-free (HFP) link carries call-quality
/// audio: the speech codec and the filtering around it pass roughly 300–3400 Hz (narrowband) or a
/// little wider (wideband), so almost none of a 120–240 Hz chord gets through and what does arrive
/// is codec distortion, heard as a buzz (a support report, Ray-Ban Meta Gen 1, wake word on the
/// glasses mic). Replies use HFP on the glasses by default (`Config.replyAudioMode` is
/// `.callQuality`), so this is the common case there, not a corner.
///
/// On a call link the same chord is played two octaves up (480/720/960 Hz), inside the speech
/// band, with the same envelope and cadence. It is played quieter, because the ear is about 8 dB
/// more sensitive at 480 Hz than at 120 Hz at a quiet level (equal-loudness contours): the aim is
/// the same soft pad, not a louder one.
///
/// Only `.bluetoothHFP` is a call link. LE audio (`.bluetoothLE`) and A2DP carry full-band media
/// and keep the usual voicing; so do the built-in speaker, the receiver and wired outputs.
enum ThinkingSoundVoicing: Equatable, Sendable {
    /// Full-band output: the phone, A2DP, LE audio, wired.
    case wideband
    /// A Bluetooth hands-free (call-quality) link.
    case callLink

    static let sampleRate: Double = 44_100
    /// Length of one swell, seconds. It is re-played every 2 seconds.
    static let duration: Double = 1.2
    /// The player's volume, the same for both voicings.
    static let playerVolume: Float = 0.35

    /// The voicing for the current output route. Read at each start: the route can change between
    /// turns.
    static func voicing(outputPorts: [AVAudioSession.Port]) -> ThinkingSoundVoicing {
        outputPorts.contains(.bluetoothHFP) ? .callLink : .wideband
    }

    /// The voicing for the route the audio session has now.
    static var current: ThinkingSoundVoicing {
        voicing(outputPorts: AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
    }

    /// The chord: a fundamental, a soft fifth and a quiet octave, each with its relative level.
    var partials: [(frequency: Double, level: Float)] {
        switch self {
        case .wideband:
            return [(120, 1.0), (180, 0.4), (240, 0.15)]
        case .callLink:
            // The same chord two octaves up: inside the band a call link carries.
            return [(480, 1.0), (720, 0.4), (960, 0.15)]
        }
    }

    /// Peak level of the fundamental before the envelope, as a fraction of full scale.
    var amplitude: Float {
        switch self {
        case .wideband: return 0.02
        case .callLink: return 0.008   // about 8 dB down, for the ear's higher sensitivity at 480 Hz
        }
    }

    /// One swell as samples in -1...1: the chord under a half-sine envelope, so it fades in and out
    /// with no sharp attack.
    func samples() -> [Float] {
        let frameCount = Int(Self.sampleRate * Self.duration)
        var samples = [Float](repeating: 0, count: frameCount)
        let chord = partials
        for i in 0..<frameCount {
            let t = Float(i) / Float(Self.sampleRate)
            let envelope = sin(Float.pi * t / Float(Self.duration))
            var mix: Float = 0
            for (frequency, level) in chord {
                mix += level * sin(2 * Float.pi * Float(frequency) * t)
            }
            samples[i] = amplitude * envelope * mix
        }
        return samples
    }

    /// One swell as a mono 16-bit PCM WAV file, for `AVAudioPlayer(data:)`.
    func wavData() -> Data {
        Self.wav(samples(), sampleRate: Self.sampleRate)
    }

    static func wav(_ samples: [Float], sampleRate: Double) -> Data {
        func le<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
            withUnsafeBytes(of: value.littleEndian) { Array($0) }
        }
        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        data.reserveCapacity(44 + samples.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: le(UInt32(36) + dataSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: le(UInt32(16)))                    // chunk size
        data.append(contentsOf: le(UInt16(1)))                     // PCM
        data.append(contentsOf: le(UInt16(1)))                     // mono
        data.append(contentsOf: le(UInt32(sampleRate)))
        data.append(contentsOf: le(UInt32(sampleRate) * 2))        // byte rate
        data.append(contentsOf: le(UInt16(2)))                     // block align
        data.append(contentsOf: le(UInt16(16)))                    // bits per sample
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: le(dataSize))
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            data.append(contentsOf: le(Int16(clamped * 32767)))
        }
        return data
    }
}
