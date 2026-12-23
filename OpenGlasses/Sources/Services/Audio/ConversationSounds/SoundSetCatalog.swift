import Foundation

/// The built-in sets, made in code (Plan OO). The app ships no files for them.
///
/// Rules every set keeps, checked by `SoundSetTests`: listening rises and heard falls, as in
/// `ListeningCuePolicy`; every note sits inside the 300–3400 Hz a hands-free call carries, so no set
/// needs a second voicing; each sound is inside its moment's limit; and none could be taken for one
/// of the fixed sounds (`QuietDoneCue.isDistinct`).
///
/// `.standard` is only described here for its answer sound, which is new. Its other sounds are
/// played by the code that always played them (`TextToSpeechService.playStandardSound`).
enum SoundSetCatalog {

    typealias Note = GlassesLinkCuePolicy.Note

    static let sampleRate = ThinkingSoundVoicing.sampleRate

    /// How a set's notes begin, end and colour.
    struct Voice: Equatable {
        /// Seconds to full level.
        let attack: Double
        /// Seconds from full level to silence at the end of the note.
        let release: Double
        /// Zero for a held tone; otherwise the note dies away as if struck, falling to 1/e in this
        /// many seconds.
        let decay: Double
        /// The overtones: how many times the note's pitch, and how loud beside it.
        let overtones: [(ratio: Double, level: Double)]
        /// The loudest the sound gets, as a fraction of full scale.
        let peak: Double

        static func == (a: Voice, b: Voice) -> Bool {
            a.attack == b.attack && a.release == b.release && a.decay == b.decay && a.peak == b.peak
                && a.overtones.map(\.ratio) == b.overtones.map(\.ratio)
                && a.overtones.map(\.level) == b.overtones.map(\.level)
        }
    }

    static func voice(of set: SoundSet) -> Voice {
        switch set {
        case .standard: return Voice(attack: 0.008, release: 0.03, decay: 0, overtones: [], peak: 0.8)
        case .soft: return Voice(attack: 0.035, release: 0.07, decay: 0, overtones: [(2, 0.12)], peak: 0.7)
        case .bright: return Voice(attack: 0.004, release: 0.025, decay: 0, overtones: [(1.5, 0.1)], peak: 0.55)
        // A struck bar: the overtone near three times the note is what makes it wooden.
        case .wood: return Voice(attack: 0.002, release: 0.02, decay: 0.035, overtones: [(2.76, 0.3)], peak: 0.8)
        }
    }

    private static func run(_ pitches: [Double], each seconds: Double, gap: Double) -> [Note] {
        pitches.enumerated().map { index, pitch in
            Note(start: Double(index) * (seconds + gap), frequency: pitch, duration: seconds)
        }
    }

    /// The notes of a set's sound. Nil for the sounds `.standard` plays elsewhere.
    static func notes(_ moment: ConversationSound, in set: SoundSet) -> [Note]? {
        switch (set, moment) {
        case (.standard, .answer): return run([587, 880, 740], each: 0.07, gap: 0.01)
        case (.standard, _): return nil

        case (.soft, .listening): return run([392, 523], each: 0.13, gap: 0)
        case (.soft, .heard): return run([523, 415], each: 0.13, gap: 0)
        case (.soft, .working): return run([392, 494], each: 0.7, gap: -0.2)
        case (.soft, .answer): return run([440, 587, 494], each: 0.12, gap: 0)
        case (.soft, .ended): return run([440, 370, 311], each: 0.2, gap: -0.02)
        case (.soft, .asleep): return run([523, 440, 370, 311], each: 0.42, gap: -0.06)

        case (.bright, .listening): return run([1319, 1760], each: 0.05, gap: 0.01)
        case (.bright, .heard): return run([1568, 1175], each: 0.05, gap: 0.01)
        case (.bright, .working): return run([1175, 1319, 1175], each: 0.12, gap: 0.12)
        case (.bright, .answer): return run([1319, 1760, 1568], each: 0.05, gap: 0.01)
        case (.bright, .ended): return run([1397, 1175, 880], each: 0.06, gap: 0.02)
        case (.bright, .asleep): return run([1175, 988, 784, 587], each: 0.22, gap: 0)

        case (.wood, .listening): return run([440, 880], each: 0.1, gap: 0)
        case (.wood, .heard): return run([880, 440], each: 0.1, gap: 0)
        case (.wood, .working): return run([587, 587, 494], each: 0.12, gap: 0.14)
        case (.wood, .answer): return run([587, 880, 740], each: 0.09, gap: 0)
        case (.wood, .ended): return run([880, 587, 392], each: 0.12, gap: 0.02)
        case (.wood, .asleep): return run([784, 587, 494, 349], each: 0.16, gap: 0.2)
        }
    }

    /// The working sounds sit far below the rest, as the standard pad does. This is the level of
    /// its call-link voicing with a little more for a sound that isn't one long chord.
    static let workingPeak = 0.014

    /// A set's sound, rendered. Nil for the sounds `.standard` plays elsewhere.
    static func samples(_ moment: ConversationSound, in set: SoundSet) -> [Float]? {
        guard let notes = notes(moment, in: set) else { return nil }
        let usual = voice(of: set)
        guard moment == .working else { return render(notes, voice: usual, peak: usual.peak) }
        // The soft set's working sound is a pad like the standard one: it swells rather than starts.
        let voice = set == .soft
            ? Voice(attack: 0.35, release: 0.35, decay: 0, overtones: usual.overtones, peak: usual.peak) : usual
        return render(notes, voice: voice, peak: workingPeak)
    }

    static func render(_ notes: [Note], voice: Voice, peak: Double) -> [Float] {
        let total = Int(sampleRate * (notes.map(\.end).max() ?? 0))
        var mix = [Double](repeating: 0, count: total)
        for note in notes {
            let first = Int(sampleRate * note.start)
            let count = Int(sampleRate * note.duration)
            let attack = min(voice.attack, note.duration / 2)
            let release = min(voice.release, note.duration / 2)
            for i in 0..<count where first + i < total {
                let t = Double(i) / sampleRate
                var level = 1.0
                if t < attack { level = t / attack }
                if t > note.duration - release { level = min(level, (note.duration - t) / release) }
                if voice.decay > 0 { level *= exp(-t / voice.decay) }
                var wave = sin(2 * .pi * note.frequency * t)
                for overtone in voice.overtones {
                    wave += overtone.level * sin(2 * .pi * note.frequency * overtone.ratio * t)
                }
                mix[first + i] += wave * max(0, level)
            }
        }
        // Notes overlap and overtones add, so the level is set from what came out.
        let loudest = mix.map(abs).max() ?? 0
        guard loudest > 0 else { return mix.map { Float($0) } }
        return mix.map { Float($0 / loudest * peak) }
    }
}
