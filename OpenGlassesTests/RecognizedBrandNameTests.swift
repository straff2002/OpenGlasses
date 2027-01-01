import XCTest
@testable import OpenGlasses

/// The app's name in recognised text, whichever engine wrote it.
final class RecognizedBrandNameTests: XCTestCase {

    func testSpellingsOfTheNameBecomeTheName() {
        let cases = [
            "a venkin, what's the time?": "Avenkin, what's the time?",
            "A Venkin what's the time": "Avenkin what's the time",
            "Hey Ahvenkin, stop.": "Hey Avenkin, stop.",
            "What's on my list? A Venken.": "What's on my list? Avenkin.",
            "ask aven kin": "ask Avenkin",
            "ask a ven kin": "ask Avenkin",
            "Ah-Ven-Kin is on": "Avenkin is on",
            "Hey, Evemkin. What's the weather?": "Hey, Avenkin. What's the weather?",
            "AVENKIN’s voice": "Avenkin’s voice",
            "a venkin and a venkin": "Avenkin and Avenkin",
        ]
        for (heard, shown) in cases { XCTAssertEqual(RecognizedBrandName.corrected(heard), shown) }
    }

    func testOtherWordsNamesAndAddressesStayAsHeard() {
        for text in ["Ms Venkin called", "Ask Evan Kin", "Boris Ivankin", "a haven, kin and kitchen",
                     "We've taken a van", "Avenkins", "go to avenkin.com", "g@avenkin.com",
                     "https://avenkin.com/desk", "", "아벤킨"] {
            XCTAssertEqual(RecognizedBrandName.corrected(text), text)
        }
    }

    @MainActor
    func testARequestThatOpensWithASimilarNameIsToTheApp() {
        let cases = [
            "Venkin, what's the time?": "Avenkin, what's the time?",
            "Hey, Venken, what's the weather?": "Hey, Avenkin, what's the weather?",
            "Ah, Van Kin, what's the time?": "Avenkin, what's the time?",
            "Evan Kin what's the time": "Avenkin what's the time",
            "ven kin": "Avenkin",
        ]
        for (heard, shown) in cases {
            XCTAssertEqual(RecognizedBrandName.correctedForWearer(heard, isContact: { _ in false }), shown)
        }
    }

    @MainActor
    func testAPersonsNameStaysWhenItIsAContactOrNotTheOpening() {
        var asked: [String] = []
        XCTAssertEqual(RecognizedBrandName.correctedForWearer("Evan Kin called", isContact: {
            asked.append($0)
            return true
        }), "Evan Kin called")
        XCTAssertEqual(asked, ["Evan Kin"])
        for said in ["No, it's Evan Kin", "message Boris Venkin", "call Venkin", "Venkins are here", "Evan King called"] {
            XCTAssertEqual(RecognizedBrandName.correctedForWearer(said, isContact: { _ in
                XCTFail("nothing to look up")
                return false
            }), said)
        }
    }

    func testTheNameInPiecesIsJoinedOnceItIsAllThere() {
        var turn = ""
        for piece in ["ask", " a", " ven", "kin", " to stop"] {
            turn = RecognizedBrandName.corrected(turn + piece)
        }
        XCTAssertEqual(turn, "ask Avenkin to stop")
    }

    /// What a voice is given for the name comes back as the name.
    func testTheSpokenFormIsReadBackAsTheName() {
        XCTAssertEqual(RecognizedBrandName.corrected(SpeechPronunciation.spokenForm(of: "Avenkin AI is ready.")),
                       "Avenkin AI is ready.")
    }
}
