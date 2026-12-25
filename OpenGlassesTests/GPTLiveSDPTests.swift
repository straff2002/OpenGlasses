import XCTest
@testable import OpenGlasses

/// Session descriptions for the GPT-Live tests, in the shape WebRTC writes them.
enum GPTLiveSDPFixture {
    static let audio = ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=rtpmap:111 opus/48000/2", "a=sendrecv"]
    static let h264 = ["m=video 9 UDP/TLS/RTP/SAVPF 96 97", "a=rtpmap:96 H264/90000", "a=rtpmap:97 rtx/90000",
                       "a=sendonly"]
    static let vp8 = ["m=video 9 UDP/TLS/RTP/SAVPF 98", "a=rtpmap:98 VP8/90000", "a=sendonly"]
    static let channel = ["m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "a=sctp-port:5000"]
    static let refusedVideo = ["m=video 0 UDP/TLS/RTP/SAVPF 96", "a=rtpmap:96 H264/90000", "a=inactive"]
    static let inactiveVideo = ["m=video 9 UDP/TLS/RTP/SAVPF 96", "a=rtpmap:96 H264/90000", "a=inactive"]

    static func sdp(_ sections: [String]..., ending: String = "\r\n") -> String {
        let session = ["v=0", "o=- 1 2 IN IP4 127.0.0.1", "s=-", "t=0 0"]
        return (session + sections.flatMap { $0 }).joined(separator: ending) + ending
    }

    static let offer = sdp(audio, h264, channel)
    static let answer = sdp(audio, h264, channel)
    static let answerWithoutVideo = sdp(audio, refusedVideo, channel)
}

final class GPTLiveSDPTests: XCTestCase {
    private typealias Fixture = GPTLiveSDPFixture

    func testACompleteOfferMissesNothingWithEitherLineEnding() {
        for ending in ["\r\n", "\n"] {
            let sdp = Fixture.sdp(Fixture.audio, Fixture.h264, Fixture.channel, ending: ending)
            XCTAssertEqual(GPTLiveSDP.missing(fromOffer: sdp), [])
        }
    }

    func testEachMissingPartIsNamed() {
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: Fixture.sdp(Fixture.audio, Fixture.channel)), [.h264Video])
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: Fixture.sdp(Fixture.audio, Fixture.vp8, Fixture.channel)),
                       [.h264Video], "a video section without H.264 is no use")
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: Fixture.sdp(Fixture.audio, Fixture.h264)), [.dataChannel])
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: ""), [.audio, .h264Video, .dataChannel])
    }

    /// The codec has to be in the video section, for a payload type that section lists.
    func testAStrayH264LineDoesNotCount() {
        let inAudio = Fixture.audio + ["a=rtpmap:96 H264/90000"]
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: Fixture.sdp(inAudio, Fixture.vp8, Fixture.channel)), [.h264Video])
        let unlisted = ["m=video 9 UDP/TLS/RTP/SAVPF 98", "a=rtpmap:96 H264/90000"]
        XCTAssertEqual(GPTLiveSDP.missing(fromOffer: Fixture.sdp(Fixture.audio, unlisted, Fixture.channel)),
                       [.h264Video])
    }

    func testAnAnswerTakesTheVideoOnlyWhenItIsLive() {
        for ending in ["\r\n", "\n"] {
            XCTAssertTrue(GPTLiveSDP.videoAccepted(inAnswer: Fixture.sdp(Fixture.audio, Fixture.h264, ending: ending)))
            XCTAssertFalse(GPTLiveSDP.videoAccepted(
                inAnswer: Fixture.sdp(Fixture.audio, Fixture.inactiveVideo, ending: ending)))
        }
        XCTAssertFalse(GPTLiveSDP.videoAccepted(inAnswer: Fixture.answerWithoutVideo))
        XCTAssertFalse(GPTLiveSDP.videoAccepted(inAnswer: Fixture.sdp(Fixture.audio, Fixture.vp8)))
        XCTAssertFalse(GPTLiveSDP.videoAccepted(inAnswer: Fixture.sdp(Fixture.audio)))
    }

    /// Another section's `inactive` says nothing about the video.
    func testOnlyTheVideoSectionsDirectionCounts() {
        let quietAudio = ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=inactive"]
        XCTAssertTrue(GPTLiveSDP.videoAccepted(inAnswer: Fixture.sdp(quietAudio, Fixture.h264)))
    }
}
