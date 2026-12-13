import XCTest
@testable import OpenGlasses

/// The chat composer's round button: send when there is text, stop while the assistant is
/// thinking or speaking (so the audio can be stopped from the chat), greyed out otherwise.
final class ComposerActionTests: XCTestCase {
    func testSpeakingOffersStopWhateverIsTyped() {
        XCTAssertEqual(ComposerAction.decide(hasText: false, isProcessing: false, isSpeaking: true), .stop)
        XCTAssertEqual(ComposerAction.decide(hasText: true, isProcessing: false, isSpeaking: true), .stop)
    }
    func testThinkingOffersStop() {
        XCTAssertEqual(ComposerAction.decide(hasText: true, isProcessing: true, isSpeaking: false), .stop)
        XCTAssertEqual(ComposerAction.decide(hasText: false, isProcessing: true, isSpeaking: true), .stop)
    }
    func testIdleSendsWithTextAndIsDisabledWithout() {
        XCTAssertEqual(ComposerAction.decide(hasText: true, isProcessing: false, isSpeaking: false), .send)
        XCTAssertEqual(ComposerAction.decide(hasText: false, isProcessing: false, isSpeaking: false), .disabled)
    }
}
