import Foundation

/// Turns a transcriber's results into caption events without losing text (pure, headless-tested).
///
/// A `SpeechTranscriber` result covers a range of the audio and carries the time up to which the
/// transcriber's results are final. Two things follow from Apple's contract that a
/// "volatile replaces the live line, final commits" reading gets wrong:
///
/// - **A volatile result can become final without being sent again.** The transcriber need not
///   reissue a result it did not change; a later result's finalization time passing the end of
///   an earlier range is all the notice there is. Text that waited for a result marked final
///   would never be committed, and the next volatile result would overwrite it.
/// - **A volatile result is the text of its own range, not of everything unfinalised.** Two
///   volatile results over different ranges are two pieces of the live line.
///
/// So the unfinalised results are kept by range. A new result replaces the ones its range
/// overlaps; anything the finalization time has passed is committed, in audio order; what is left
/// is the live line.
struct CaptionSegmentAssembler {

    /// One transcriber result, in seconds of audio. `range` is nil when the result carried no
    /// usable range; `finalizedThrough` is nil when it carried no usable finalization time.
    struct Result: Equatable {
        var range: ClosedRange<Double>?
        var text: String
        var isFinal: Bool
        var finalizedThrough: Double?

        init(start: Double? = nil, end: Double? = nil, text: String, isFinal: Bool,
             finalizedThrough: Double? = nil) {
            if let start, let end, start.isFinite, end.isFinite, end >= start {
                range = start...end
            } else {
                range = nil
            }
            self.text = text
            self.isFinal = isFinal
            self.finalizedThrough = finalizedThrough.flatMap { $0.isFinite ? $0 : nil }
        }
    }

    typealias Event = SpeechAnalyzerCaptionEngine.Event

    private struct Segment: Equatable {
        var range: ClosedRange<Double>
        var text: String
    }

    /// Ranges are compared in seconds made from rational times; this absorbs the rounding.
    private static let epsilon = 1e-6

    /// Unfinalised results, in audio order, none overlapping another.
    private var pending: [Segment] = []
    /// The latest finalization time seen. Nothing ending at or before it is accepted again.
    private var finalizedThrough = -Double.infinity

    /// The live line: every unfinalised piece, in audio order.
    var liveText: String {
        pending.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The events one result produces: committed captions first, in audio order, then the live
    /// line. A volatile result always reports the live line, so an empty one clears it; a final
    /// result reports it only when something is still unfinalised behind it.
    mutating func apply(_ result: Result) -> [Event] {
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = result.range else { return applyWithoutRange(text: text, isFinal: result.isFinal) }

        // Already final: the transcriber said it would send nothing more for this audio, and
        // whatever was there has been committed. Accepting it would commit the audio twice.
        if range.upperBound <= finalizedThrough + Self.epsilon, range.lowerBound < finalizedThrough - Self.epsilon {
            return result.isFinal ? [] : [.volatile(liveText)]
        }

        pending.removeAll { Self.overlaps($0.range, range) }
        let through = max(finalizedThrough, result.finalizedThrough ?? -.infinity,
                          result.isFinal ? range.upperBound : -.infinity)
        let index = pending.firstIndex { $0.range.lowerBound > range.lowerBound } ?? pending.endIndex
        pending.insert(Segment(range: range, text: text), at: index)

        var events = commit(through: through)
        let live = liveText
        if !result.isFinal || !live.isEmpty { events.append(.volatile(live)) }
        return events
    }

    /// A result with no range cannot be placed, so it is read the old way: a volatile one is the
    /// whole live line, and a final one commits and clears it.
    private mutating func applyWithoutRange(text: String, isFinal: Bool) -> [Event] {
        pending.removeAll()
        if isFinal { return text.isEmpty ? [] : [.final(text)] }
        if !text.isEmpty {
            // Placed after everything finalised so far, so a later ranged result can replace it.
            let start = max(finalizedThrough, 0)
            pending = [Segment(range: start...Double.greatestFiniteMagnitude, text: text)]
        }
        return [.volatile(text)]
    }

    private mutating func commit(through: Double) -> [Event] {
        finalizedThrough = max(finalizedThrough, through)
        var events: [Event] = []
        while let first = pending.first, first.range.upperBound <= finalizedThrough + Self.epsilon {
            pending.removeFirst()
            if !first.text.isEmpty { events.append(.final(first.text)) }
        }
        return events
    }

    /// Two ranges share audio. Touching at an end is not sharing, except for a range of no
    /// length, which overlaps whatever starts where it sits.
    private static func overlaps(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> Bool {
        if a.lowerBound == b.lowerBound { return true }
        return a.lowerBound < b.upperBound - epsilon && b.lowerBound < a.upperBound - epsilon
    }
}
