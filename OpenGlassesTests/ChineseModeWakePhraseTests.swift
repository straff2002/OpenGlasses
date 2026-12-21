import XCTest
@testable import OpenGlasses

/// A Chinese speaker starts a shipped mode by saying "… 模式" or its Chinese name.
///
/// The wake listener runs a recogniser in the wearer's language, and a Chinese one writes Han:
/// "hey museum" only matches when it happens to come out in Latin letters with a space after it.
final class ChineseModeWakePhraseTests: XCTestCase {

    private func mode(_ id: String) throws -> Persona {
        try XCTUnwrap(Config.builtInPersonaTemplates().first { $0.id == id })
    }

    func testEveryShippedModeHasPhrasesInBothScripts() {
        let modeIds = Set(Config.builtInPersonaTemplates().map(\.id))
        XCTAssertEqual(Set(ShippedNames.chineseModePhrases.keys), modeIds)
        var owner: [String: String] = [:]
        for (id, phrases) in ShippedNames.chineseModePhrases {
            XCTAssertFalse(phrases.traditional.isEmpty, id)
            XCTAssertEqual(phrases.traditional.count, phrases.simplified.count, id)
            for phrase in phrases.traditional + phrases.simplified {
                XCTAssertGreaterThanOrEqual(phrase.count, 4, "\(id): \(phrase) is too short to match inside a sentence")
                if let other = owner[phrase], other != id {
                    XCTFail("\(phrase) belongs to both \(other) and \(id)")
                }
                owner[phrase] = id
            }
        }
    }

    func testAShippedModeAnswersToItsChinesePhrases() throws {
        let museum = try mode("mode-museum-guide")
        XCTAssertTrue(museum.allPhrases.contains("博物館模式"))
        XCTAssertTrue(museum.allPhrases.contains("博物馆模式"))
        XCTAssertEqual(museum.allPhrases.first, "hey museum", "the wake phrase stays first")
        XCTAssertTrue(museum.allPhrases.contains("museum mode"), "the English ones stay")
        XCTAssertEqual(museum.alternativeWakePhrases, ["hey museum guide", "museum mode"], "nothing is stored")
    }

    func testAPersonaTheWearerMadeGetsNone() {
        let own = Persona(id: "mode-museum-guide-copy", name: "Gallery", wakePhrase: "hey gallery",
                          alternativeWakePhrases: [], modelId: "", presetId: "", enabled: true)
        XCTAssertEqual(own.allPhrases, ["hey gallery"])
        var renamed = own
        renamed.id = "mode-museum-guide" // a shipped id, but not marked built in
        XCTAssertEqual(renamed.allPhrases, ["hey gallery"])
    }

    func testAModeWithNoWakePhraseGetsNone() throws {
        var museum = try mode("mode-museum-guide")
        museum.wakePhrase = ""
        XCTAssertEqual(museum.allPhrases, museum.alternativeWakePhrases)
    }

    func testThePhrasesMatchWhatAChineseRecogniserWrites() throws {
        let museum = try mode("mode-museum-guide")
        let candidates = museum.allPhrases.map { WakePhraseMatcher.Candidate(phrase: $0, primary: museum.wakePhrase) }
        for transcript in ["博物館模式", "博物館模式這幅畫是誰畫的", "博物館模式 這幅畫是誰畫的",
                           "博物馆模式这幅画是谁画的", "博物館導覽"] {
            XCTAssertEqual(WakePhraseMatcher.match(transcript: transcript, candidates: candidates),
                           "hey museum", transcript)
        }
        for transcript in ["我昨天去了博物館", "這個模式怎麼用", "博物館幾點開門"] {
            XCTAssertNil(WakePhraseMatcher.match(transcript: transcript, candidates: candidates), transcript)
        }
    }

    func testAChinesePhoneListsThemFirstInItsScript() throws {
        let museum = try mode("mode-museum-guide")
        XCTAssertEqual(museum.listedAlternatives(languageCode: "zh", script: .traditionalTaiwan),
                       ["博物館模式", "博物館導覽", "hey museum guide", "museum mode"])
        XCTAssertEqual(museum.listedAlternatives(languageCode: "zh", script: .simplified),
                       ["博物馆模式", "博物馆导览", "hey museum guide", "museum mode"])
        XCTAssertEqual(museum.listedAlternatives(languageCode: "en", script: .simplified),
                       ["hey museum guide", "museum mode"])
    }

    func testAlternativesTypedOnAChineseKeyboardAreSeparated() {
        XCTAssertEqual(Persona.alternativePhrases(from: "博物館模式，看展覽、Museum Mode; 展覽模式"),
                       ["博物館模式", "看展覽", "museum mode", "展覽模式"])
        XCTAssertEqual(Persona.alternativePhrases(from: "reading mode, read this,, "),
                       ["reading mode", "read this"])
    }
}
