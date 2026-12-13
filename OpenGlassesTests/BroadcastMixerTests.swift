import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
import HaishinKit
@testable import OpenGlasses

/// A custom RTMP broadcast once published and then sent nothing: the ingest accepted the publish
/// and received only a duration-only `onMetaData`, from the glasses and the phone camera alike
/// (a support report). The service built a HaishinKit `MediaMixer`, wired it to the stream and
/// appended every frame and mic buffer to it, but never started it, and a `MediaMixer` hands
/// appended media to its outputs only from loops that `startRunning()` opens.
///
/// These drive the mixer exactly as `BroadcastService` builds it
/// (`makeRunningMixer(feeding:)`) with a recording output in place of the `RTMPStream`, and
/// check that an appended frame actually reaches the output, that it would not without the start,
/// and that a stopped mixer lets go.
///
/// A later report: the picture stopped whenever the app left the screen, while the sound carried
/// on. The mixer was compositing offscreen, which draws on a display link with the GPU, and iOS
/// gives a backgrounded app neither. The mixer now passes frames straight through, and these
/// check that the frame a stream receives is the appended frame itself, handed over as it is
/// appended and not on a display link.
@MainActor
final class BroadcastMixerTests: XCTestCase {

    /// Stands in for the `RTMPStream`: records the video buffers the mixer hands it.
    private final class RecordingOutput: MediaMixerOutput, @unchecked Sendable {
        let videoTrackId: UInt8?
        let audioTrackId: UInt8? = nil
        private let received: XCTestExpectation
        private let lock = NSLock()
        private var _firstFrameSize: CGSize?
        private var _buffers: [CVPixelBuffer] = []

        /// Every video buffer delivered, in order.
        var buffers: [CVPixelBuffer] {
            lock.lock(); defer { lock.unlock() }
            return _buffers
        }

        /// The pixel size of the first video buffer delivered.
        var firstFrameSize: CGSize? {
            lock.lock(); defer { lock.unlock() }
            return _firstFrameSize
        }

        /// `videoTrackId` 0 receives track 0's input as it is appended; `UInt8.max` (what an
        /// `RTMPStream` asks for) receives the mixer's output, which in passthrough is that
        /// same buffer.
        init(videoTrackId: UInt8, received: XCTestExpectation) {
            self.videoTrackId = videoTrackId
            self.received = received
        }

        func mixer(_ mixer: MediaMixer, didOutput sampleBuffer: CMSampleBuffer) {
            if let image = sampleBuffer.imageBuffer {
                lock.lock()
                _buffers.append(image)
                if _firstFrameSize == nil {
                    _firstFrameSize = CGSize(width: CVPixelBufferGetWidth(image),
                                             height: CVPixelBufferGetHeight(image))
                }
                lock.unlock()
            }
            received.fulfill()
        }

        func mixer(_ mixer: MediaMixer, didOutput buffer: AVAudioPCMBuffer, when: AVAudioTime) {}

        func selectTrack(_ id: UInt8?, mediaType: CMFormatDescription.MediaType) async {}
    }

    private var mixers: [MediaMixer] = []

    override func tearDown() async throws {
        for mixer in mixers {
            await mixer.stopRunning()
        }
        mixers.removeAll()
        try await super.tearDown()
    }

    private func runningMixer(feeding output: RecordingOutput) async -> MediaMixer {
        let mixer = await BroadcastService.makeRunningMixer(feeding: output)
        mixers.append(mixer)
        return mixer
    }

    // MARK: - How the service builds it

    func testServiceMixerIsRunningOnManualCapture() async {
        let output = RecordingOutput(videoTrackId: 0, received: XCTestExpectation(description: "unused"))
        let mixer = await runningMixer(feeding: output)

        let isRunning = await mixer.isRunning
        XCTAssertTrue(isRunning, "an unstarted mixer drops every append")
        // The service feeds the mixer itself; the default `.single` mode would start an empty
        // AVCaptureSession of HaishinKit's own when the mixer starts.
        let mode = await mixer.captureSessionMode
        XCTAssertEqual(mode, .manual)
    }

    // MARK: - Nothing that needs the screen

    /// Offscreen mode draws on a display link with the GPU. A backgrounded app has neither, so a
    /// broadcast mixer in that mode sends sound and no picture once the wearer switches apps.
    func testServiceMixerPassesFramesThrough() async {
        let output = RecordingOutput(videoTrackId: 0, received: XCTestExpectation(description: "unused"))
        let mixer = await runningMixer(feeding: output)

        let mode = await mixer.videoMixerSettings.mode
        XCTAssertEqual(mode, .passthrough)
    }

    /// What a stream is handed is the appended buffer itself, at the size the service drew it:
    /// not a redraw onto a canvas of some other size, and not a repeat on a timer.
    func testStreamShapedOutputReceivesTheAppendedBufferItself() async throws {
        let received = expectation(description: "the appended frame reaches the stream's track")
        let output = RecordingOutput(videoTrackId: UInt8.max, received: received)
        let mixer = await runningMixer(feeding: output)
        let frame = try Self.blankFrame()

        await mixer.append(frame)

        await fulfillment(of: [received], timeout: 2)
        XCTAssertEqual(output.firstFrameSize, CGSize(width: 64, height: 64))
        XCTAssertTrue(output.buffers.first === frame.imageBuffer)
        // A display link would have gone on delivering the last frame; passthrough delivers one
        // buffer per append.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(output.buffers.count, 1)
    }

    // MARK: - Appended media reaches the output

    func testAppendedFrameReachesTheOutputOfTheServiceMixer() async throws {
        let received = expectation(description: "the appended frame reaches the output")
        received.assertForOverFulfill = false
        let mixer = await runningMixer(feeding: RecordingOutput(videoTrackId: 0, received: received))

        await mixer.append(try Self.blankFrame())

        await fulfillment(of: [received], timeout: 2)
    }

    /// The control: the same wiring without `startRunning()` is the bug, and delivers nothing.
    func testUnstartedMixerDeliversNothing() async throws {
        let received = expectation(description: "nothing reaches the output")
        received.isInverted = true
        let mixer = MediaMixer(captureSessionMode: .manual)
        await mixer.addOutput(RecordingOutput(videoTrackId: 0, received: received))
        await mixer.setVideoMixerSettings(VideoMixerSettings(mode: .passthrough, isMuted: false))

        await mixer.append(try Self.blankFrame())

        await fulfillment(of: [received], timeout: 1)
    }

    // MARK: - Teardown

    func testStoppedMixerDeliversNothing() async throws {
        let received = expectation(description: "nothing reaches the output after the stop")
        received.isInverted = true
        let mixer = await runningMixer(feeding: RecordingOutput(videoTrackId: 0, received: received))

        await mixer.stopRunning()
        let isRunning = await mixer.isRunning
        XCTAssertFalse(isRunning)
        await mixer.append(try Self.blankFrame())

        await fulfillment(of: [received], timeout: 1)
    }

    // MARK: - Fixture

    private struct FrameError: Error {}

    /// A small black BGRA frame stamped on the host clock, shaped like the service's own frames.
    private static func blankFrame() throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        guard let pixelBuffer else { throw FrameError() }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(base, 0, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard let format else { throw FrameError() }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 15),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sampleBuffer)
        guard let sampleBuffer else { throw FrameError() }
        return sampleBuffer
    }
}
