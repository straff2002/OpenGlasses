import XCTest
@testable import OpenGlasses

/// What a stream does when its picture stops coming: hold the last frame, tell a wearer whose
/// phone is in a pocket, and put a line in the log when frames go in and only sound comes out.
final class LiveStreamQuietPictureTests: XCTestCase {

    // MARK: - Holding the last frame

    private func repeats(after seconds: TimeInterval?, heldBlurred: Bool = false, blurOn: Bool = false) -> Bool {
        BroadcastFrameKeepAlive.shouldRepeat(secondsSinceLastFrame: seconds,
                                             heldFrameBlurred: heldBlurred, faceBlurOn: blurOn)
    }

    func testNothingIsRepeatedBeforeAFirstFrame() {
        XCTAssertFalse(repeats(after: nil))
    }

    func testAFlowingSourceIsNotRepeated() {
        XCTAssertFalse(repeats(after: 0.07))
        XCTAssertFalse(repeats(after: 0.9))
    }

    func testAQuietSourceRepeatsItsLastFrame() {
        XCTAssertTrue(repeats(after: 1))
        XCTAssertTrue(repeats(after: 240))
    }

    /// The blur on and unavailable off-screen is the common quiet source: its last frame was
    /// blurred, and is held.
    func testABlurredFrameIsHeldWhileTheBlurIsOn() {
        XCTAssertTrue(repeats(after: 5, heldBlurred: true, blurOn: true))
    }

    /// Sent unblurred, then the wearer turned the blur on: it is not shown again.
    func testAnUnblurredFrameIsNeverHeldOnceTheBlurIsOn() {
        XCTAssertFalse(repeats(after: 5, heldBlurred: false, blurOn: true))
    }

    func testABlurredFrameMayBeHeldAfterTheBlurIsTurnedOff() {
        XCTAssertTrue(repeats(after: 5, heldBlurred: true, blurOn: false))
    }

    // MARK: - Leaving the app while live

    func testOffAirThereIsNothingToSay() {
        XCTAssertNil(LiveStreamAwayNotice.reason(isBroadcasting: false, sourceIsPhone: true, faceBlurOn: true))
    }

    func testGlassesWithTheBlurOffKeepTheirPicture() {
        XCTAssertNil(LiveStreamAwayNotice.reason(isBroadcasting: true, sourceIsPhone: false, faceBlurOn: false))
    }

    func testGlassesWithTheBlurOnLoseTheirPicture() {
        XCTAssertEqual(LiveStreamAwayNotice.reason(isBroadcasting: true, sourceIsPhone: false, faceBlurOn: true),
                       .faceBlur)
    }

    func testThePhoneCameraLosesItsPicture() {
        XCTAssertEqual(LiveStreamAwayNotice.reason(isBroadcasting: true, sourceIsPhone: true, faceBlurOn: false),
                       .phoneCamera)
    }

    func testEachReasonSaysTheSoundIsStillLive() {
        for reason in [LiveStreamAwayNotice.Reason.phoneCamera, .faceBlur] {
            XCTAssertTrue(LiveStreamAwayNotice.body(for: reason).localizedCaseInsensitiveContains("sound"))
        }
        XCTAssertNotEqual(LiveStreamAwayNotice.body(for: .phoneCamera),
                          LiveStreamAwayNotice.body(for: .faceBlur))
    }

    // MARK: - Frames in, only sound out

    private let audio = 128_000

    /// The field report: 137 kbps leaving on 128 kbps audio, with frames still arriving.
    func testSoundOnlyBytesWithFramesFlowingIsReportedOnceAfterTenSeconds() {
        var policy = BroadcastVideoSilencePolicy()
        for _ in 1..<BroadcastVideoSilencePolicy.silentSeconds {
            XCTAssertFalse(policy.note(pushedFrameRate: 15, measuredBitrate: 137_000, audioBitrate: audio))
        }
        XCTAssertTrue(policy.note(pushedFrameRate: 15, measuredBitrate: 137_000, audioBitrate: audio))
        XCTAssertFalse(policy.note(pushedFrameRate: 15, measuredBitrate: 137_000, audioBitrate: audio),
                       "once per episode")
    }

    func testAWorkingStreamIsNeverReported() {
        var policy = BroadcastVideoSilencePolicy()
        for _ in 0..<60 {
            XCTAssertFalse(policy.note(pushedFrameRate: 15, measuredBitrate: 1_400_000, audioBitrate: audio))
        }
    }

    /// A held picture is sound only by design: no frames are being pushed.
    func testAQuietSourceIsNotAnEncoderFault() {
        var policy = BroadcastVideoSilencePolicy()
        for _ in 0..<60 {
            XCTAssertFalse(policy.note(pushedFrameRate: 0, measuredBitrate: 137_000, audioBitrate: audio))
        }
    }

    func testATransportThatHasNotReportedCountsForNothing() {
        var policy = BroadcastVideoSilencePolicy()
        for _ in 0..<60 {
            XCTAssertFalse(policy.note(pushedFrameRate: 15, measuredBitrate: 0, audioBitrate: audio))
        }
    }

    func testARecoveryStartsTheCountAgainAndASecondEpisodeIsReported() {
        var policy = BroadcastVideoSilencePolicy()
        for _ in 0..<BroadcastVideoSilencePolicy.silentSeconds {
            _ = policy.note(pushedFrameRate: 15, measuredBitrate: 137_000, audioBitrate: audio)
        }
        XCTAssertFalse(policy.note(pushedFrameRate: 15, measuredBitrate: 900_000, audioBitrate: audio))
        var reports = 0
        for _ in 0..<BroadcastVideoSilencePolicy.silentSeconds {
            if policy.note(pushedFrameRate: 15, measuredBitrate: 137_000, audioBitrate: audio) {
                reports += 1
            }
        }
        XCTAssertEqual(reports, 1)
    }
}
