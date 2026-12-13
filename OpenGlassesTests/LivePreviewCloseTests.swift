import XCTest
@testable import OpenGlasses

/// A field report: the preview's close button left a stream on air, and the sound went on for
/// three minutes after the wearer thought they had stopped. Off air the button closes; on air it
/// asks first.
final class LivePreviewCloseTests: XCTestCase {

    func testOffAirTheButtonJustCloses() {
        XCTAssertEqual(LivePreviewClose.decision(isBroadcasting: false), .close)
    }

    func testOnAirTheButtonAsksAboutTheStream() {
        XCTAssertEqual(LivePreviewClose.decision(isBroadcasting: true), .askAboutStream)
    }

    func testTheQuestionSaysTheStreamCarriesOn() {
        XCTAssertFalse(LivePreviewClose.title.isEmpty)
        XCTAssertTrue(LivePreviewClose.message.localizedCaseInsensitiveContains("microphone"))
    }
}
