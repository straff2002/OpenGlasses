import AVFoundation
import Combine
import XCTest
@testable import OpenGlasses

@MainActor
final class TwoCameraRecordingTests: XCTestCase {

    private final class FakePhone: RecordingPhoneFrames {
        var position: AVCaptureDevice.Position?
        var send: (@Sendable (UIImage) -> Void)?
        func claimRecordingFrames(position: AVCaptureDevice.Position, onFrame: @escaping @Sendable (UIImage) -> Void) {
            self.position = position
            send = onFrame
        }
        func releaseRecordingFrames() { position = nil }
    }

    private final class Recorder { @Published var isRecording = false }

    private let phone = FakePhone()
    private let glasses = PassthroughSubject<UIImage, Never>()
    private var choice = TwoCameraRecordingFeed.Choice(camera: .back, layout: .half)
    private var blurOn = false
    private var authorized = true
    private nonisolated(unsafe) var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeFeed() -> TwoCameraRecordingFeed {
        TwoCameraRecordingFeed(phone: phone, choice: { self.choice }, isBlurOn: { self.blurOn },
                               isCameraAuthorized: { self.authorized }, now: { self.clock })
    }

    private func image(_ color: UIColor, _ size: CGSize = CGSize(width: 72, height: 128)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Whether the picture is light at a point given as fractions of its size.
    private func isLight(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> Bool {
        var pixel: UInt8 = 0
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        let size = image.size
        context.draw(image.cgImage!, in: CGRect(x: -x * size.width, y: -(1 - y) * size.height,
                                                width: size.width, height: size.height))
        return pixel > 128
    }

    /// The recording's next picture after the glasses send one.
    private func next(_ output: PassthroughSubject<UIImage, Never>) async -> UIImage? {
        let arrived = expectation(description: "a frame")
        nonisolated(unsafe) var got: UIImage?
        let listening = output.first().sink { got = $0; arrived.fulfill() }
        glasses.send(image(.black))
        await fulfillment(of: [arrived], timeout: 5)
        listening.cancel()
        return got
    }

    // MARK: Layout

    func testHalfAndHalfSplitsTheLongerSide() {
        let upright = TwoCameraLayout.half.frames(canvas: CGSize(width: 720, height: 1280), phone: CGSize(width: 9, height: 16))
        XCTAssertEqual(upright?.glasses, CGRect(x: 0, y: 0, width: 720, height: 640))
        XCTAssertEqual(upright?.phone, CGRect(x: 0, y: 640, width: 720, height: 640))
        let wide = TwoCameraLayout.half.frames(canvas: CGSize(width: 1280, height: 720), phone: CGSize(width: 9, height: 16))
        XCTAssertEqual(wide?.phone, CGRect(x: 640, y: 0, width: 640, height: 720))
    }

    func testCornersKeepThePhonesWholePictureInsideTheCanvas() throws {
        for canvas in [CGSize(width: 720, height: 1280), CGSize(width: 1280, height: 720)] {
            for phone in [CGSize(width: 720, height: 1280), CGSize(width: 1280, height: 720)] {
                for layout in TwoCameraLayout.allCases where layout != .half {
                    let frames = try XCTUnwrap(layout.frames(canvas: canvas, phone: phone))
                    let bounds = CGRect(origin: .zero, size: canvas)
                    XCTAssertEqual(frames.glasses, bounds)
                    XCTAssertTrue(bounds.contains(frames.phone))
                    XCTAssertEqual(frames.phone.width / frames.phone.height, phone.width / phone.height, accuracy: 0.001)
                    XCTAssertEqual(frames.phone.midX < bounds.midX, layout == .topLeft || layout == .bottomLeft)
                    XCTAssertEqual(frames.phone.midY < bounds.midY, layout == .topLeft || layout == .topRight)
                }
            }
        }
    }

    func testComposingKeepsTheGlassesSize() {
        let composed = TwoCameraLayout.half.compose(glasses: image(.black), phone: image(.white, CGSize(width: 128, height: 72)))
        XCTAssertEqual(composed.size, CGSize(width: 72, height: 128))
        XCTAssertFalse(isLight(composed, 0.5, 0.25))
        XCTAssertTrue(isLight(composed, 0.5, 0.75))
    }

    // MARK: The feed

    func testRecordsBothCamerasAndTheGlassesAloneWithoutAPhonePicture() async throws {
        let feed = makeFeed()
        let output = feed.frames(from: glasses)
        XCTAssertFalse(output === glasses)
        XCTAssertEqual(phone.position, .back)
        let before = await next(output)
        XCTAssertFalse(isLight(try XCTUnwrap(before), 0.5, 0.75))
        phone.send?(image(.white))
        let both = await next(output)
        XCTAssertTrue(isLight(try XCTUnwrap(both), 0.5, 0.75))
        // The phone was locked: its last picture is not held in the recording.
        clock.addTimeInterval(1.5)
        let after = await next(output)
        XCTAssertFalse(isLight(try XCTUnwrap(after), 0.5, 0.75))
    }

    func testOffBlurOrNoPermissionLeavesTheGlassesFramesAlone() {
        for set in [{ self.choice.camera = .off }, { self.blurOn = true }, { self.authorized = false }] {
            (choice.camera, blurOn, authorized) = (.back, false, true)
            set()
            XCTAssertTrue(makeFeed().frames(from: glasses) === glasses)
            XCTAssertNil(phone.position)
        }
    }

    func testTurningTheBlurOnTakesThePhoneOutAtOnce() async throws {
        let feed = makeFeed()
        let output = feed.frames(from: glasses)
        phone.send?(image(.white))
        blurOn = true
        let blurred = await next(output)
        XCTAssertFalse(isLight(try XCTUnwrap(blurred), 0.5, 0.75))
        XCTAssertNil(phone.position)
        // One already on its way from the phone camera is not kept for later.
        phone.send?(image(.white))
        let later = await next(output)
        XCTAssertFalse(isLight(try XCTUnwrap(later), 0.5, 0.75))
    }

    func testTheCameraIsGivenBackWhenTheRecordingEnds() {
        let recorder = Recorder()
        let feed = makeFeed()
        feed.follow(recording: recorder.$isRecording)
        _ = feed.frames(from: glasses)
        recorder.isRecording = true
        XCTAssertEqual(phone.position, .back)
        // Asked again while recording, it leaves the running recording's cameras alone.
        XCTAssertTrue(feed.frames(from: glasses) === glasses)
        XCTAssertEqual(phone.position, .back)
        recorder.isRecording = false
        XCTAssertNil(phone.position)
    }

    // MARK: Sharing the phone camera

    func testAStreamsCameraWinsOverARecordings() {
        var claims = PhoneCaptureClaims(preview: .back, recording: .front)
        XCTAssertEqual(claims.wanted, .front)
        claims.stream = .back
        XCTAssertEqual(claims.wanted, .back)
        claims.stream = nil
        XCTAssertEqual(claims.step(from: .back), .switchCamera(.front))
        claims.recording = nil
        claims.preview = nil
        XCTAssertEqual(claims.step(from: .front), .stop)
    }
}
