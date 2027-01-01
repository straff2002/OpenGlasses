import AVFoundation
import NaturalLanguage
import XCTest
@testable import OpenGlasses

/// Apple's recogniser doesn't know te reo Māori and names another language instead, so a Māori
/// reply was given an Indonesian voice and a small model was told to answer in Dutch.
@MainActor
final class MaoriTextTests: XCTestCase {

    private let maori = [
        "Kia ora",
        "Kei te pēhea koe?",
        "Kei te pehea koe i tenei ra?",
        "He aha te huarere āpōpō?",
        "Kei hea te wharepaku?",
        "Waea atu ki a Hemi",
        "Kua tukuna tō karere ki a Sarah.",
        "Kua tautuhia tō whakamaumahara mō te whā karaka i te ahiahi nei.",
        "Ka taea e koe te haere mā te pahi, ā, tekau meneti te roa.",
        "Kia ora! Ko te huarere i Tāmaki Makaurau i tēnei rā he paki, ā, e rua tekau mā rua te mahana.",
    ]

    /// Lines the recogniser is confident about, and wrong: what the bug looked like.
    private let misread = [
        "Kei te pēhea koe?",
        "Ka taea e koe te haere mā te pahi, ā, tekau meneti te roa.",
        "Kia ora! Ko te huarere i Tāmaki Makaurau i tēnei rā he paki, ā, e rua tekau mā rua te mahana.",
    ]

    func testMaoriIsRecognised() {
        for line in maori { XCTAssertTrue(MaoriText.isMaori(line), line) }
    }

    func testAMacronTypedAsTwoCharactersIsOneLetter() {
        XCTAssertTrue(MaoriText.isMaori("Kei te pēhea koe?".decomposedStringWithCanonicalMapping))
    }

    func testOtherLanguagesAreNot() {
        for line in [
            "", "Kia", "22°C", "天気はどうですか",
            // English that fits the spelling, and English with Māori words in it.
            "I hope we are here to take more time at home",
            "The hui is at the marae in Whangārei tomorrow at nine.",
            "Kia ora, your meeting with Hemi is at the marae at ten.",
            "Navigate to Te Atatū Peninsula",
            // "Te" and "ora" are words elsewhere too.
            "Te amo, mi amor", "Te ne pare? Io amo te e tu ami me", "Ora nota",
            "Wat te doen in Amsterdam met de kinderen?",
            "Aku mau makan nasi di rumah ibu",
            "Watashi wa Tōkyō ni ikitai to omoimasu",
            "Ninataka kwenda nyumbani kwa mama yangu",
            "Minä en tiedä, mutta me menemme kotiin",
        ] { XCTAssertFalse(MaoriText.isMaori(line), line) }
    }

    func testSpelling() {
        for word in ["whakamaumahara", "ngā", "aotearoa", "ā", "tāmaki"] {
            XCTAssertTrue(MaoriText.fitsSpelling(Substring(word)), word)
        }
        for word in ["hemis", "sarah", "the", "nhā", "kapal", "tn", "hwa"] {
            XCTAssertFalse(MaoriText.fitsSpelling(Substring(word)), word)
        }
    }

    // MARK: - Where the wrong answer was acted on

    func testAMaoriTurnIsToldToBeAnsweredInMaori() {
        for line in maori {
            XCTAssertEqual(TurnReplyLanguage.line(for: line, clause: .followUser, appChineseScript: .simplified),
                           "Whakautua mai i roto i te reo Māori.", line)
        }
        XCTAssertEqual(TurnReplyLanguage.line(for: "Hoe gaat het vandaag met je, en wat ga je doen?",
                                              clause: .followUser, appChineseScript: .simplified),
                       "Antwoord in het Nederlands.", "Dutch still is")
    }

    func testAMaoriReplyKeepsTheChosenVoice() throws {
        let english = try XCTUnwrap(AVSpeechSynthesisVoice(language: "en-US"))
        for line in maori {
            XCTAssertEqual(TextToSpeechService.replyVoice(for: line, chosen: english)?.identifier,
                           english.identifier, line)
        }
    }

    func testTheCodeIsMaoris() {
        for line in misread {
            XCTAssertEqual(TextToSpeechService.confidentLanguage(of: line), "mi", line)
            XCTAssertEqual(MaoriText.dominantLanguageCode(of: line), "mi", line)
            XCTAssertEqual(SpokenSymbolExpander.languageCode(of: line, fallback: "en"), "mi", line)
            XCTAssertEqual(OnDeviceTranslationProvider.detectLanguage(line), "mi", line)
        }
        XCTAssertEqual(MaoriText.dominantLanguageCode(of: "The pharmacy closes at six tonight."), "en")
        XCTAssertEqual(MaoriText.dominantLanguageCode(of: "La farmacia cierra a las seis esta noche."), "es")
    }
}
