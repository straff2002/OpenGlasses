import AVFoundation

/// Constructs `AVAudioFormat` values without force-unwrapping.
///
/// `AVAudioFormat`'s initializer is failable: it returns `nil` for parameter combinations the
/// OS can't represent. In practice this bites on unexpected native input formats from some
/// Bluetooth / iOS LE-Audio mic routes — exactly the routes these glasses use — where a
/// force-unwrap (`AVAudioFormat(...)!`) becomes a hard crash mid-call. This helper turns that
/// failure into a typed `AudioSessionError.invalidFormat(context:)` the caller can handle.
enum AudioFormatFactory {
    /// A PCM `AVAudioFormat`, or throw `AudioSessionError.invalidFormat(context:)`.
    ///
    /// - Parameter context: names the role (e.g. "playback", "capture resampling") for the
    ///   thrown error and any logging — purely diagnostic.
    static func pcm(
        _ commonFormat: AVAudioCommonFormat,
        sampleRate: Double,
        channels: AVAudioChannelCount,
        interleaved: Bool,
        context: String
    ) throws -> AVAudioFormat {
        // Guard the obviously-degenerate inputs up front: AVAudioFormat asserts (rather than
        // returning nil) on a zero channel count, so we must not reach its initializer with one.
        guard sampleRate > 0, channels > 0,
              let format = AVAudioFormat(
                commonFormat: commonFormat,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: interleaved
              )
        else {
            throw AudioSessionError.invalidFormat(context: context)
        }
        return format
    }

    /// Whether a node's reported format can carry a tap.
    ///
    /// `AVAudioNode.installTap(onBus:bufferSize:format:block:)` raises an Objective-C exception
    /// — not a Swift error, so no `catch` sees it — when handed a 0 Hz / 0-channel format. That
    /// is exactly what `inputNode.outputFormat(forBus: 0)` reports while the input is unavailable:
    /// backgrounded behind another app that holds the microphone, a Bluetooth route mid-change,
    /// or a session never activated for recording (TestFlight build 463, "in background with
    /// Meta AI open"). Check before installing; refuse with an error the caller can roll back.
    static func isUsableTapFormat(_ format: AVAudioFormat) -> Bool {
        isUsableTapFormat(sampleRate: format.sampleRate, channelCount: format.channelCount)
    }

    static func isUsableTapFormat(sampleRate: Double, channelCount: AVAudioChannelCount) -> Bool {
        sampleRate > 0 && channelCount > 0
    }

    /// Whether a tap format still describes the hardware it will be installed on.
    ///
    /// An input node keeps the output format it last negotiated. A graph reset re-activates the
    /// session — a new preferred rate, often a new Bluetooth route — under the same engine, and
    /// the node can go on reporting the old rate after the hardware has moved. `installTap` with
    /// that format fails AVFAudio's sample-rate condition and raises the same uncatchable
    /// exception as the empty format (TestFlight build 581, from the graph-reset path). An
    /// unknown hardware rate is not evidence of a mismatch; `isUsableTapFormat` covers that case.
    static func tapFormatMatchesHardware(tapSampleRate: Double, hardwareSampleRate: Double) -> Bool {
        guard hardwareSampleRate > 0 else { return true }
        return tapSampleRate == hardwareSampleRate
    }

    /// Why an input node's tap format would make `installTap` raise.
    enum InputTapRefusal: Equatable {
        /// 0 Hz or 0 channels: the input is unavailable (`isUsableTapFormat`).
        case unavailable
        /// The node still reports the rate of the route before the last change
        /// (`tapFormatMatchesHardware`).
        case staleRate

        /// A log token for the refusal.
        var token: String {
            switch self {
            case .unavailable: return "formatInvalid"
            case .staleRate: return "staleInputFormat"
            }
        }
    }

    /// Both tap checks in the order AVFAudio makes them, or nil when the tap is safe to install.
    ///
    /// A freshly built `AVAudioEngine` is not proof against the stale rate: right after a route
    /// change its input node can report the old route's rate while the hardware has moved, and the
    /// wake-word listener's rebuild after a configuration change crashed exactly so (TestFlight
    /// builds 770, 802 and 808, `AVAudioEngineGraph::InstallTapOnNode`). Every plain input-node tap
    /// asks this, with the hardware format from `inputNode.inputFormat(forBus: 0)`. Pass `nil` for
    /// the hardware format to skip the rate check, as a voice-processing input does: its IO unit
    /// runs at its own rate.
    static func inputTapRefusal(tapSampleRate: Double, tapChannelCount: AVAudioChannelCount,
                                hardwareSampleRate: Double?) -> InputTapRefusal? {
        guard isUsableTapFormat(sampleRate: tapSampleRate, channelCount: tapChannelCount) else {
            return .unavailable
        }
        if let hardwareSampleRate,
           !tapFormatMatchesHardware(tapSampleRate: tapSampleRate, hardwareSampleRate: hardwareSampleRate) {
            return .staleRate
        }
        return nil
    }

    static func inputTapRefusal(tap: AVAudioFormat, hardware: AVAudioFormat?) -> InputTapRefusal? {
        inputTapRefusal(tapSampleRate: tap.sampleRate, tapChannelCount: tap.channelCount,
                        hardwareSampleRate: hardware?.sampleRate)
    }
}
