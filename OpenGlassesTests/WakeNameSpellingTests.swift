import XCTest
@testable import OpenGlasses

/// Waking on the app's name however it is said, and not on ordinary sentences that are close to it.
final class WakeNameSpellingTests: XCTestCase {

    private func candidates(_ phrase: String, alternatives: [String]? = nil) -> [WakePhraseMatcher.Candidate] {
        let persona = Persona(id: "p", name: "p", wakePhrase: phrase,
                              alternativeWakePhrases: alternatives ?? Config.defaultAlternativesForPhrase(phrase),
                              modelId: "", presetId: "", enabled: true)
        // Every real word an ordinary one: the strictest position rule there is.
        return WakeAlternativePosition.marked(
            persona.phrases(heardIn: "en-US").map { .init(phrase: $0, primary: phrase) }) { $0 != "avenkins" }
    }

    private let heardAsTheName = [
        "avenkin", "a venkin", "venkin", "a venken", "ahvenkin", "ah ven kin", "ah, van kin", "aven kin",
        "avan kin", "avin kin", "evan kin", "avon ken", "aven keen", "haven king", "avonkin",
        "avankin", "evankin", "evenkin", "ovenkin", "avenkins", "avim kin", "ivan kin", "a ben kin",
    ]

    func testTheNameWakesHoweverItIsSaid() {
        for name in heardAsTheName {
            for said in ["\(name) what's the time", "hey \(name) what's the time", "what's on my list \(name)"] {
                XCTAssertEqual(WakePhraseMatcher.match(transcript: said, candidates: candidates("avenkin")),
                               "avenkin", said)
            }
            let said = "hey \(name) what's the time"
            XCTAssertEqual(WakePhraseMatcher.match(transcript: said, candidates: candidates("hey avenkin")),
                           "hey avenkin", said)
        }
    }

    /// People say "even kin" and "have kin", so those count only where a request starts.
    func testTheSpellingsPeopleAlsoSayCountOnlyAtTheStart() {
        for name in ["even kin", "have kin"] {
            for said in ["\(name) what's the time", "hey \(name) what's the time"] {
                XCTAssertEqual(WakePhraseMatcher.match(transcript: said, candidates: candidates("avenkin")),
                               "avenkin", said)
            }
            XCTAssertEqual(WakePhraseMatcher.match(transcript: "hey \(name) stop", candidates: candidates("hey avenkin")),
                           "hey avenkin", name)
        }
        for said in ["they're not even kin", "are they even kin or just friends", "we are kin", "we have kin in town",
                     "they have kin up north", "we've been kin for years", "her own kin", "he told his next of kin"] {
            for phrase in ["avenkin", "hey avenkin"] {
                XCTAssertNil(WakePhraseMatcher.match(transcript: said, candidates: candidates(phrase)), "\(phrase): \(said)")
            }
        }
    }

    /// An edited list is the wearer's, and still hears the name every way.
    func testAnEditedListHearsTheNameTheSameWays() {
        let edited = candidates("avenkin", alternatives: ["my spelling"])
        for said in ["my spelling stop", "venkin stop", "ah ven kin stop", "avan kin stop"] {
            XCTAssertEqual(WakePhraseMatcher.match(transcript: said, candidates: edited), "avenkin", said)
        }
    }

    func testOrdinarySentencesCloseToTheNameDoNotWake() {
        for said in ["it was cold even in the sun", "a van in the driveway", "there's a pen in my bag",
                     "an oven in the kitchen", "heaven in a cup", "a hen in the yard", "where is a vending machine",
                     "the van Ken drives", "even King Charles", "seven in the morning", "the evening news",
                     "she gave her a pen in class", "do they have in summer", "what kind of oven kind is it"] {
            for phrase in ["avenkin", "hey avenkin"] {
                XCTAssertNil(WakePhraseMatcher.match(transcript: said, candidates: candidates(phrase)), said)
            }
        }
    }

    func testAnotherPhraseKeepsItsSlackAndGainsNothing() {
        XCTAssertEqual(WakePhraseAlternatives.heardSpellings(for: "hey claude"), [])
        XCTAssertTrue(WakePhraseAlternatives.mayMatchLoosely("hey claude", words: ["hey", "cloud"]))
        XCTAssertEqual(WakePhraseMatcher.match(transcript: "small three stop", candidates: candidates(
            "avenkin", alternatives: ["small tree"])), "avenkin", "one a wearer typed for the name")
    }

    func testTheHeardSpellingsAreNotSpelledInOtherScripts() {
        let heard = WakePhraseAlternatives.heardSpellings(for: "avenkin")
            .map { WakePhraseMatcher.Candidate(phrase: $0, primary: "avenkin") }
        XCTAssertEqual(WakeWordService.withTransliterations(heard, scriptCode: "Hebr"), heard)
    }
}
