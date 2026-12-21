import AVFoundation
import CoreMedia

/// Wraps an `AVAudioPCMBuffer` in a `CMSampleBuffer` an `AVAssetWriterInput` will take.
///
/// The three recorders built this by hand and each got the timing wrong the same way: one timing
/// entry whose duration was the *whole buffer* (frameLength / rate). For linear PCM, Core Media
/// reads a single timing entry as the duration of *each* sample, so the buffer claimed to last
/// frameLength² / rate. `CMSampleBufferSetDataBufferFromAudioBufferList` then refuses to attach the
/// audio (−12731, `kCMSampleBufferError_RequiredParameterMissing`), its result was ignored, and the
/// empty sample buffer was appended. The writer rejects it and moves to `.failed` (−11800, with
/// −16122 underneath), which takes the video track down with it. Every video recording with a live
/// mic failed this way on the first audio buffer, whatever the route or sample rate.
///
/// So: one sample's duration in the timing entry, every Core Media status checked, and nil for a
/// buffer that could not be built — a caller drops it rather than handing the writer something it
/// will refuse.
enum PCMSampleBuffer {

    /// The sample buffer for `buffer` starting at `presentationTime`, or nil when it cannot be
    /// built (empty buffer, no sample rate, or Core Media refused a step).
    ///
    /// - Parameter formatDescription: a description already made for this buffer's format, so a
    ///   recorder that checks every buffer against one locked format need not rebuild it each time.
    static func make(from buffer: AVAudioPCMBuffer, presentationTime: CMTime,
                     formatDescription: CMAudioFormatDescription? = nil) -> CMSampleBuffer? {
        let frames = buffer.frameLength
        let sampleRate = buffer.format.sampleRate
        guard frames > 0, sampleRate > 0, presentationTime.isValid else { return nil }

        guard let description = formatDescription ?? Self.formatDescription(for: buffer.format) else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate.rounded())),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let created = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: description,
            sampleCount: CMItemCount(frames),
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard created == noErr, let sampleBuffer else { return nil }

        let attached = CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: buffer.audioBufferList
        )
        guard attached == noErr, CMSampleBufferDataIsReady(sampleBuffer) else { return nil }
        return sampleBuffer
    }

    /// The Core Media description of `format`, or nil if Core Media will not make one.
    static func formatDescription(for format: AVAudioFormat) -> CMAudioFormatDescription? {
        var description: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: format.streamDescription,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &description
        )
        return status == noErr ? description : nil
    }

    /// How long `buffer` lasts — where the next buffer on a sample-count clock would start.
    static func duration(of buffer: AVAudioPCMBuffer) -> CMTime {
        guard buffer.format.sampleRate > 0 else { return .zero }
        return CMTime(value: CMTimeValue(buffer.frameLength), timescale: CMTimeScale(buffer.format.sampleRate.rounded()))
    }
}
