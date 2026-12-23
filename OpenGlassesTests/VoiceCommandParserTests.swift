import XCTest
@testable import OpenGlasses

/// Plan BG P2 groundwork (docs/plans/BG-spine-refactor.md): the pure pre-LLM command recognition
/// lifted out of `AppState.handleTranscription`. These are the first tests over the flow's decision
/// logic — the state machine's side effects stay in AppState and are device-verified.
final class VoiceCommandParserTests: XCTestCase {

    private let parser = VoiceCommandParser.default

    // MARK: - Stop (whole-word)

    func testStopMatchesWholeWordAndLeadingToken() {
        XCTAssertTrue(parser.isStop("stop"))
        XCTAssertTrue(parser.isStop("Stop"))
        XCTAssertTrue(parser.isStop("stop the timer"))
        XCTAssertTrue(parser.isStop("cancel"))
        XCTAssertTrue(parser.isStop("never mind"))
        // Now tokenised, so ASR punctuation no longer defeats the match (Plan CD P2).
        XCTAssertTrue(parser.isStop("stop."))
        XCTAssertTrue(parser.isStop("please stop"))
    }

    func testStopDoesNotMatchInsideAnotherWord() {
        XCTAssertFalse(parser.isStop("nonstop music"), "'stop' inside a word must not trigger")
        XCTAssertFalse(parser.isStop("what's the weather"))
    }

    // MARK: - Goodbye

    func testGoodbyeMatchesPaddedPhrases() {
        XCTAssertTrue(parser.isGoodbye("goodbye"))
        XCTAssertTrue(parser.isGoodbye("okay, thanks Claude, bye"))
        XCTAssertTrue(parser.isGoodbye("I'm done"))
    }

    // MARK: - Go to sleep (Plan ON)

    func testGoToSleepIsItsOwnCommandAndNotAGoodbye() {
        let parser = VoiceCommandParser.default.named("Avenkin")
            .hearingSleep(language: "en-NZ", names: ["hey avenkin"])
        for text in ["go to sleep", "Okay, go to sleep now.", "Avenkin, go to sleep", "Go to sleep, please",
                     "Hey Avenkin, go to sleep"] {
            XCTAssertTrue(parser.isSleep(text), text)
            XCTAssertFalse(parser.isGoodbye(text), text)
        }
        for text in ["my son won't go to sleep", "why won't he go to sleep", "what time should I go to sleep",
                     "tell me a story to go to sleep", "don't go to sleep", "goodbye", ""] {
            XCTAssertFalse(parser.isSleep(text), text)
        }
        XCTAssertFalse(parser.isGoodbye("my son won't go to sleep"))
    }

    func testGoodbyeDoesNotMatchUnrelated() {
        XCTAssertFalse(parser.isGoodbye("what time is it"))
    }

    /// A sign-off has to end the utterance (Plan CD P2, Rule B). This inverts the earlier
    /// characterization of the substring matcher — same input, opposite expectation — rather than
    /// weakening it. Detail and positive controls live in `PhraseMatchingTests`.
    func testGoodbyeDoesNotMatchWhenTheSignOffIsNotFinal() {
        XCTAssertFalse(parser.isGoodbye("that's all i wanted to ask about the weather"))
    }

    // MARK: - Photo

    func testPhotoMatchesVariants() {
        for phrase in ["take a picture", "take a photo", "snap a picture", "capture photo"] {
            XCTAssertTrue(parser.isPhoto(phrase), phrase)
        }
        XCTAssertTrue(parser.isPhoto("hey, take a photo of this"))
    }

    func testPhotoDoesNotMatchUnrelated() {
        XCTAssertFalse(parser.isPhoto("what do you see"))
    }

    /// Asking how the camera works must not fire it (Plan CD P2, Rule A).
    func testPhotoDoesNotMatchAQuestionAboutTakingPhotos() {
        XCTAssertFalse(parser.isPhoto("how do i take a photo with these glasses"))
    }

    // MARK: - Persona wake-prefix

    private let personas = [
        VoiceCommandParser.PersonaPhrases(id: "claude", phrases: ["hey claude", "claude"]),
        VoiceCommandParser.PersonaPhrases(id: "chef", phrases: ["hey chef", "chef"]),
    ]

    func testDetectPersonaStripsPrefix() {
        let match = parser.detectPersona(in: "Hey Claude, what's the weather", personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: "what's the weather"))
    }

    func testDetectPersonaKeepsOriginalWhenPhraseIsWholeUtterance() {
        // "Claude" alone leaves no query — fall back to the original text rather than empty.
        let match = parser.detectPersona(in: "Claude", personas: personas)
        XCTAssertEqual(match?.personaId, "claude")
        XCTAssertEqual(match?.query, "Claude")
    }

    func testDetectPersonaStripsPrefixAfterLeadingWhitespace() {
        let match = parser.detectPersona(in: " \n\tHey Claude, what's the weather", personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: "what's the weather"))
    }

    func testDetectPersonaKeepsOriginalWhenUnicodeCaseExpansionPrecedesFinalPhrase() {
        // U+0130 lowercases to two scalars. Reusing the lowercased string's end index in
        // the original transcript trapped in build 562.
        let text = "\u{0130} hey claude"
        let match = parser.detectPersona(in: text, personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: text))
    }

    func testDetectPersonaPreservesQueryAfterUnicodeCaseExpansion() {
        let match = parser.detectPersona(in: "\u{0130} hey claude Read This", personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: "Read This"))
    }

    func testDetectPersonaPreservesUnicodeQueryAndCase() {
        let match = parser.detectPersona(in: "🛠️ HEY CLAUDE, Read Café 👩🏽‍🔧", personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: "Read Café 👩🏽‍🔧"))
    }

    func testDetectPersonaKeepsOriginalWhenPaddedPhraseIsWholeUtterance() {
        let text = " \tHey Claude, \n"
        let match = parser.detectPersona(in: text, personas: personas)
        XCTAssertEqual(match, .init(personaId: "claude", query: text))
    }

    func testDetectPersonaPicksFirstMatchInOrder() {
        let match = parser.detectPersona(in: "hey chef, what's for dinner", personas: personas)
        XCTAssertEqual(match?.personaId, "chef")
        XCTAssertEqual(match?.query, "what's for dinner")
    }

    func testDetectPersonaReturnsNilWhenNoneMatch() {
        XCTAssertNil(parser.detectPersona(in: "what's the weather", personas: personas))
    }

    func testDefaultPhrasesArePresent() {
        // Guard against an accidental empty phrase list silently disabling recognition.
        XCTAssertFalse(VoiceCommandParser.default.stopPhrases.isEmpty)
        XCTAssertFalse(VoiceCommandParser.default.goodbyePhrases.isEmpty)
        XCTAssertFalse(VoiceCommandParser.default.photoPhrases.isEmpty)
    }
}
