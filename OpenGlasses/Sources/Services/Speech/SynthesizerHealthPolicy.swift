import AVFoundation
import Foundation

/// Plan GB P4 — is the system speech synthesizer still doing anything?
///
/// # The failure this catches
///
/// In the field tester's earlier run the app spoke five answers with the system voice and none of
/// them finished or was cancelled: the one `AVSpeechSynthesizer` had wedged. `speakWithiOS` awaits a
/// continuation that only `didFinish`/`didCancel` resume, so each turn waited for ever, the next
/// utterance was held behind it and later dropped as stale. After a relaunch, nine of nine finished.
/// What wedged it is unproven (a device question); this policy is the recovery, not the cause.
///
/// # The rule
///
/// An utterance that has not started within `startTimeout` **never started**. One that started
/// but has gone quiet — no word boundary for `boundarySilence` — *and* has run past its expected
/// length (`spokenLength` ÷ speaking rate, plus slack) has **stalled**. Either way the caller rebuilds
/// the synthesizer, records the failure, releases the waiting turn and tries the utterance once
/// more. Pure: times in, verdict out.
enum SynthesizerHealthPolicy {

    enum Verdict: String, Equatable {
        case healthy, neverStarted, stalled
    }

    struct Timing: Equatable {
        /// How long `speak` may take to produce `didStart`.
        var startTimeout: TimeInterval
        /// How long a started utterance may go without a word boundary before it can be stalled.
        var boundarySilence: TimeInterval
        /// Added to the expected spoken length.
        var slack: TimeInterval
        /// How often the watchdog looks.
        var pollInterval: TimeInterval

        static let `default` = Timing(startTimeout: 4, boundarySilence: 4, slack: 5, pollInterval: 0.5)
    }

    /// Characters per second at the system default rate (≈ 150 words a minute of English).
    static let charactersPerSecondAtDefaultRate: Double = 14

    /// How long `text` is to say, counted in letters of an alphabet. A Hangul syllable, a kana, a Han
    /// character, a Thai letter or a digit takes several letters' time. Counted as one each, a
    /// Korean answer was given ten seconds, cut off while it was still being said, started again and
    /// cut off again, and the wearer never heard the end of it (2027-01-02).
    ///
    /// The weights put each script at or under the slowest speed the system voices were measured at
    /// on a Mac that day, in characters a second: Han 4.3, kana 5.7, Hangul 5.4, Thai 6.8, Arabic
    /// 8.5, Devanagari 9.5, Hebrew 10.6. Too long only finds a stalled voice later; too short cuts
    /// off a working one.
    static func spokenLength(of text: String) -> Int {
        Int(text.unicodeScalars.reduce(0.0) { $0 + weight(of: $1) }.rounded(.up))
    }

    private static func weight(of scalar: Unicode.Scalar) -> Double {
        switch scalar.value {
        case 0x30...0x39, 0x660...0x669, 0x6F0...0x6F9, 0x966...0x96F: return 3.5   // digits
        case 0x3005, 0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return 3.5   // Han
        case 0x3040...0x30FF, 0xFF66...0xFF9F: return 3   // kana
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return 3   // Hangul
        case 0x0E00...0x0E7F: return 2.5   // Thai
        case 0x590...0x6FF, 0x750...0x77F, 0x900...0x97F, 0xFB1D...0xFDFF, 0xFE70...0xFEFC: return 1.75   // Hebrew, Arabic, Devanagari
        default: return 1
        }
    }

    /// How long an utterance of `characters` (`spokenLength`) should take at `rate` (an `AVSpeechUtterance` rate).
    static func expectedDuration(characters: Int, rate: Float) -> TimeInterval {
        let scale = Double(rate) / Double(AVSpeechUtteranceDefaultSpeechRate)
        let perSecond = max(1, charactersPerSecondAtDefaultRate * max(0.1, scale))
        return Double(max(0, characters)) / perSecond
    }

    static func assess(speakAt: Date, didStartAt: Date?, lastBoundaryAt: Date?,
                       characters: Int, rate: Float, now: Date,
                       timing: Timing = .default) -> Verdict {
        guard let didStartAt else {
            return now.timeIntervalSince(speakAt) > timing.startTimeout ? .neverStarted : .healthy
        }
        let quietSince = max(lastBoundaryAt ?? didStartAt, didStartAt)
        let overran = now.timeIntervalSince(didStartAt)
            > expectedDuration(characters: characters, rate: rate) + timing.slack
        let quiet = now.timeIntervalSince(quietSince) > timing.boundarySilence
        return overran && quiet ? .stalled : .healthy
    }
}

/// What the text-to-speech service drives. `AVSpeechSynthesizer` is the only production
/// conformer; the seam lets a test hand in one that never calls back (Plan GB P4).
@MainActor
protocol SpeechSynthesizing: AnyObject {
    var delegate: (any AVSpeechSynthesizerDelegate)? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func continueSpeaking() -> Bool
}

/// A synthesizer that cannot pause says so; only a test's has reason to.
extension SpeechSynthesizing {
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool { false }
    func continueSpeaking() -> Bool { false }
}

extension AVSpeechSynthesizer: SpeechSynthesizing {}
