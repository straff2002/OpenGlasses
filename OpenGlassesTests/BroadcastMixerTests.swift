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
/// (`makeRunningMixer(feeding:size:frameRate:)`) with a recording output in place of the
/// `RTMPStream`, and check that an appended frame actually reaches the output, that it would not without the start, that a stopped mixer
/// lets go, and that the offscreen canvas is the broadcast's own size and rate rather than
/// HaishinKit's 1280×720 landscape default.
@MainActor
final class BroadcastMixerTests: XCTestCase {

    /// Stands in for the `RTMPStream`: records the video buffers the mixer hands it.
    private final class RecordingOutput: MediaMixerOutput, @unchecked Sendable {
        let videoTrackId: UInt8?
        let audioTrackId: UInt8? = nil
        private let received: XCTestExpectation
        private let lock = NSLock()
        private var _firstFrameSize: CGSize?

        /// The pixel size of the first video buffer delivered.
        var firstFrameSize: CGSize? {
            lock.lock(); defer { lock.unlock() }
            return _firstFrameSize
        }

        /// `videoTrackId` 0 receives track 0's input as it is appended; `UInt8.max` (what an
        /// `RTMPStream` asks for) receives the offscreen composite on the mixer's display link.
        init(videoTrackId: UInt8, received: XCTestExpectation) {
            self.videoTrackId = videoTrackId
            self.received = received
        }

        func mixer(_ mixer: MediaMixer, didOutput sampleBuffer: CMSampleBuffer) {
            if let image = sampleBuffer.imageBuffer {
                lock.lock()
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

    /// The service's default output: portrait 720×1280.
    private static let portrait = CGSize(width: 720, height: 1280)

    private func runningMixer(
        feeding output: RecordingOutput,
        size: CGSize = BroadcastMixerTests.portrait,
        frameRate: Double = 30
    ) async -> MediaMixer {
        let mixer = await BroadcastService.makeRunningMixer(
            feeding: output, size: size, frameRate: frameRate)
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

    // MARK: - Canvas size and rate

    func testServiceMixerCanvasIsTheOutputSizeAndRate() async {
        let output = RecordingOutput(videoTrackId: 0, received: XCTestExpectation(description: "unused"))
        let mixer = await runningMixer(feeding: output, size: Self.portrait, frameRate: 15)

        let canvas = await Task { @ScreenActor in mixer.screen.size }.value
        XCTAssertEqual(canvas, Self.portrait, "HaishinKit's default canvas is 1280×720 landscape")
        let frameRate = await mixer.frameRate
        XCTAssertEqual(frameRate, 15)
    }

    /// The composite an `RTMPStream` is handed has the output's pixel dimensions, so a portrait
    /// broadcast is not drawn onto a landscape canvas and squashed back into the encoder.
    func testOffscreenCompositeHasTheOutputPixelSize() async throws {
        for size in [Self.portrait, CGSize(width: 1280, height: 720)] {
            let received = expectation(description: "a composite at \(size)")
            received.assertForOverFulfill = false
            let output = RecordingOutput(videoTrackId: UInt8.max, received: received)
            let mixer = await runningMixer(feeding: output, size: size)

            await mixer.append(try Self.blankFrame())

            await fulfillment(of: [received], timeout: 5)
            XCTAssertEqual(output.firstFrameSize, size)
        }
    }

    // MARK: - Appended media reaches the output

    func testAppendedFrameReachesTheOutputOfTheServiceMixer() async throws {
        let received = expectation(description: "the appended frame reaches the output")
        received.assertForOverFulfill = false
        let mixer = await runningMixer(feeding: RecordingOutput(videoTrackId: 0, received: received))

        await mixer.append(try Self.blankFrame())

        await fulfillment(of: [received], timeout: 2)
    }

    /// The path an `RTMPStream` takes: offscreen composite on the display link, `UInt8.max` track.
    func testOffscreenCompositeReachesAStreamShapedOutput() async throws {
        let received = expectation(description: "the offscreen composite reaches the output")
        received.assertForOverFulfill = false
        let mixer = await runningMixer(
            feeding: RecordingOutput(videoTrackId: UInt8.max, received: received))

        await mixer.append(try Self.blankFrame())

        await fulfillment(of: [received], timeout: 5)
    }

    /// The control: the same wiring without `startRunning()` is the bug, and delivers nothing.
    func testUnstartedMixerDeliversNothing() async throws {
        let received = expectation(description: "nothing reaches the output")
        received.isInverted = true
        let mixer = MediaMixer(captureSessionMode: .manual)
        await mixer.addOutput(RecordingOutput(videoTrackId: 0, received: received))
        await mixer.setVideoMixerSettings(VideoMixerSettings(mode: .offscreen, isMuted: false))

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
