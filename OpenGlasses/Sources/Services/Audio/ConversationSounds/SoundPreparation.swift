import Accelerate
import Foundation

/// How much of a sound a call-quality link carries (Plan OO §6).
enum SoundBand {
    static let low = 300.0
    static let high = 3400.0

    /// Below this share of its energy inside the band, a sound is more than 7 dB down on a
    /// hands-free link, on top of losing its character: the built-in sound plays there instead.
    static let leastShare = 0.2

    /// The share of a sound's energy between 300 and 3400 Hz, 0 to 1. Zero for silence.
    static func share(_ samples: [Float], sampleRate: Double) -> Double {
        let size = 4096
        let log2n = vDSP_Length(12)
        guard !samples.isEmpty, sampleRate > 0,
              let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return 0 }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))

        var inside = 0.0
        var all = 0.0
        var real = [Float](repeating: 0, count: size / 2)
        var imaginary = [Float](repeating: 0, count: size / 2)
        var power = [Float](repeating: 0, count: size / 2)
        // Half-overlapping frames, starting half a frame early so the first moments count in full.
        var start = -size / 2
        while start < samples.count {
            var frame = [Float](repeating: 0, count: size)
            for i in max(0, -start)..<size where start + i < samples.count { frame[i] = samples[start + i] * window[i] }
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                    frame.withUnsafeBufferPointer { f in
                        f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(size / 2))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(size / 2))
                }
            }
            // Bin 0 holds the two ends of the spectrum packed together: neither is in the band, and
            // a constant offset is not a sound.
            for bin in 1..<(size / 2) {
                let energy = Double(power[bin])
                all += energy
                let frequency = Double(bin) * sampleRate / Double(size)
                if frequency >= low, frequency <= high { inside += energy }
            }
            start += size / 2
        }
        return all > 0 ? inside / all : 0
    }
}

/// Turns samples from a file or the microphone into the sound a moment plays (Plan OO §5): cut to
/// the moment's length, faded at both ends, set to the level of the built-in sound, measured, and
/// written in the app's own format. Pure.
enum SoundPreparation {

    static let sampleRate = ThinkingSoundVoicing.sampleRate

    /// Shorter than this is a click, not a sound.
    static let shortest: TimeInterval = 0.05

    struct Prepared: Equatable, Sendable {
        /// Mono, 16-bit, `sampleRate`.
        let wav: Data
        let seconds: Double
        let bandShare: Double
    }

    enum Refusal: Error, Equatable {
        case tooShort
        case silent
    }

    /// `samples` are mono at `sampleRate`. `start` is where the part to keep begins, in seconds.
    static func prepare(_ samples: [Float], from start: TimeInterval, for moment: ConversationSound) throws -> Prepared {
        let kept = cut(samples, from: start, longest: moment.longest)
        guard Double(kept.count) / sampleRate >= shortest else { throw Refusal.tooShort }
        guard (kept.map(abs).max() ?? 0) >= 0.001 else { throw Refusal.silent }
        let finished = levelled(faded(kept), to: targetLevel(for: moment))
        return Prepared(wav: ThinkingSoundVoicing.wav(finished, sampleRate: sampleRate),
                        seconds: Double(finished.count) / sampleRate,
                        bandShare: SoundBand.share(finished, sampleRate: sampleRate))
    }

    /// Several channels as one, each counted equally.
    static func mono(_ channels: [[Float]]) -> [Float] {
        guard channels.count > 1 else { return channels.first ?? [] }
        let count = channels.map(\.count).min() ?? 0
        return (0..<count).map { i in channels.reduce(Float(0)) { $0 + $1[i] } / Float(channels.count) }
    }

    static func cut(_ samples: [Float], from start: TimeInterval, longest: TimeInterval) -> [Float] {
        let length = Int((longest * sampleRate).rounded())
        let first = min(max(0, Int(start * sampleRate)), samples.count)
        return Array(samples[first..<min(samples.count, first + length)])
    }

    /// Where the sound itself begins: the first sample within 30 dB of the loudest, less a hair.
    static func suggestedStart(_ samples: [Float], longest: TimeInterval) -> TimeInterval {
        let loudest = samples.map(abs).max() ?? 0
        guard loudest > 0, let first = samples.firstIndex(where: { abs($0) >= loudest * 0.0316 }) else { return 0 }
        let last = max(0, Double(samples.count) / sampleRate - longest)
        return min(max(0, Double(first) / sampleRate - 0.01), last)
    }

    /// In over 8 ms and out over 30 ms, or a quarter of the sound each when it is very short.
    static func faded(_ samples: [Float]) -> [Float] {
        var out = samples
        let fadeIn = min(Int(0.008 * sampleRate), out.count / 4)
        let fadeOut = min(Int(0.03 * sampleRate), out.count / 4)
        for i in 0..<fadeIn { out[i] *= Float(i) / Float(fadeIn) }
        for i in 0..<fadeOut { out[out.count - 1 - i] *= Float(i) / Float(fadeOut) }
        return out
    }

    /// How loud a sound is while it is sounding: the RMS of its 20 ms windows, leaving out those
    /// more than 20 dB below the loudest, so a pause doesn't make the rest seem quiet.
    static func level(_ samples: [Float]) -> Float {
        let size = Int(0.02 * sampleRate)
        var powers: [Float] = []
        var i = 0
        while i < samples.count {
            let window = samples[i..<min(samples.count, i + size)]
            powers.append(window.reduce(0) { $0 + $1 * $1 } / Float(window.count))
            i += size
        }
        let loudest = powers.max() ?? 0
        let sounding = powers.filter { $0 >= loudest * 0.01 }
        return sounding.isEmpty ? 0 : (sounding.reduce(0, +) / Float(sounding.count)).squareRoot()
    }

    /// Set to `target`, short of clipping: a sound with sharp peaks ends up a little quieter.
    static func levelled(_ samples: [Float], to target: Float) -> [Float] {
        let now = level(samples)
        let peak = samples.map(abs).max() ?? 0
        guard now > 0, peak > 0 else { return samples }
        let gain = min(target / now, 0.97 / peak)
        return samples.map { $0 * gain }
    }

    // MARK: - Levels

    /// A short built-in tone while it sounds: a sine at 0.8.
    private static let toneLevel = Float(0.8 / 2.0.squareRoot())
    /// The working sound is kept well above 16-bit noise in its file, and turned down by the player.
    private static let workingLevel: Float = 0.1
    private static let standardWorkingLevel = level(ThinkingSoundVoicing.wideband.samples())

    /// The level a wearer's sound is saved at.
    static func targetLevel(for moment: ConversationSound) -> Float {
        moment == .working ? workingLevel : toneLevel
    }

    /// The player's volume for a wearer's sound: with `targetLevel`, the built-in sound's level.
    static func playerVolume(for moment: ConversationSound) -> Float {
        switch moment {
        case .working: return ThinkingSoundVoicing.playerVolume * standardWorkingLevel / workingLevel
        case .listening, .heard, .answer, .ended, .asleep: return 0.7
        }
    }

    // MARK: - On screen and by ear

    /// The loudest sample of each of `count` equal stretches, 0 to 1 against the loudest of all.
    static func bars(_ samples: [Float], count: Int) -> [Float] {
        guard count > 0, !samples.isEmpty else { return [] }
        let peaks = (0..<count).map { bar -> Float in
            let first = bar * samples.count / count
            let last = max(first + 1, (bar + 1) * samples.count / count)
            return samples[first..<min(last, samples.count)].reduce(0) { max($0, abs($1)) }
        }
        let loudest = peaks.max() ?? 0
        return loudest > 0 ? peaks.map { $0 / loudest } : peaks
    }

    /// The samples of a sound the app saved (`ThinkingSoundVoicing.wav`: 16-bit mono after 44 bytes).
    static func samples(ofSaved wav: Data) -> [Float] {
        let bytes = [UInt8](wav.dropFirst(44))
        return stride(from: 0, to: bytes.count - 1, by: 2).map {
            Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32_767
        }
    }

    /// Whether two sounds are the same for as long as the shorter lasts, whatever their levels: one
    /// file used for two moments, cut to two lengths.
    static func alike(_ a: [Float], _ b: [Float]) -> Bool {
        // The shorter one's fade out is left out of the comparison.
        let count = min(a.count, b.count) - Int(0.03 * sampleRate)
        guard count > 0 else { return false }
        var together = 0.0, aa = 0.0, bb = 0.0
        for i in 0..<count {
            together += Double(a[i]) * Double(b[i])
            aa += Double(a[i]) * Double(a[i])
            bb += Double(b[i]) * Double(b[i])
        }
        guard aa > 0, bb > 0 else { return false }
        return together / (aa * bb).squareRoot() > 0.95
    }
}
