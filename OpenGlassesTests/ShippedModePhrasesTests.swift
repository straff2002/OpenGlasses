import XCTest
@testable import OpenGlasses

/// A shipped mode answers to its phrases in the recogniser's language ("modo museo"), as it already
/// did to its Chinese ones (Plan OV P2).
final class ShippedModePhrasesTests: XCTestCase {

    private let modes = Config.builtInPersonaTemplates()

    /// Chinese keeps its own table, which a Cantonese recogniser hears too.
    func testEveryLanguageHasPhrasesForEveryMode() {
        let withRows = CommandPhrases.shipped.rows.filter { $0.value.groups[.stop] != nil }.keys
        XCTAssertEqual(Set(ShippedModePhrases.byLanguage.keys), Set(withRows).subtracting(["en", "zh", "yue"]))
        for (language, phrases) in ShippedModePhrases.byLanguage {
            XCTAssertEqual(Set(phrases.keys), Set(modes.map(\.id)), language)
            for (mode, said) in phrases { XCTAssertFalse(said.isEmpty, "\(language): \(mode)") }
        }
    }

    /// With every mode installed, each phrase starts its own, alone or with a question after it.
    func testAPhraseStartsItsOwnMode() {
        for (language, phrases) in ShippedModePhrases.byLanguage {
            let candidates = modes.flatMap { mode in
                mode.phrases(heardIn: language).map { WakePhraseMatcher.Candidate(phrase: $0, primary: mode.wakePhrase) }
            }
            for mode in modes {
                for phrase in phrases[mode.id] ?? [] {
                    for said in [phrase, "\(phrase) 123"] {
                        XCTAssertEqual(WakePhraseMatcher.match(transcript: said, candidates: candidates), mode.wakePhrase,
                                       "\(language): \(said)")
                    }
                }
            }
        }
    }

    /// None of them is or opens a command: a mode's phrase would stop the assistant, or a "stop"
    /// would start a mode.
    func testAModePhraseIsNoCommand() {
        for (language, phrases) in ShippedModePhrases.byLanguage {
            let parser = VoiceCommandParser(language: language)
            for phrase in phrases.values.joined() {
                XCTAssertFalse(parser.isStop(phrase) || parser.isGoodbye(phrase) || parser.isPhoto(phrase),
                               "\(language): \(phrase)")
                XCTAssertNil(AssistiveRouter.narrationCommand(in: phrase, language: language), "\(language): \(phrase)")
            }
        }
    }

    func testAModeAnswersInTheRecognisersLanguageOnly() throws {
        let museum = try XCTUnwrap(modes.first { $0.id == "mode-museum-guide" })
        XCTAssertEqual(Array(museum.phrases(heardIn: "es-MX").prefix(5)),
                       ["hey museum", "hey museum guide", "museum mode", "modo museo", "guía de museo"])
        XCTAssertFalse(museum.phrases(heardIn: "en-US").contains("modo museo"))
        XCTAssertFalse(museum.phrases(heardIn: "pt-BR").contains("modo museo"))
        for language in ["es-MX", "en-US", "zh-TW"] {
            XCTAssertTrue(museum.phrases(heardIn: language).contains("博物館模式"), language)
        }
        XCTAssertEqual(museum.allPhrases, museum.phrases(heardIn: SpeechLocaleResolver.current.identifier))
        var own = museum
        own.isBuiltIn = nil
        XCTAssertEqual(own.phrases(heardIn: "es-MX"), ["hey museum", "hey museum guide", "museum mode"])
    }

    func testAPhoneListsItsLanguagesPhrasesFirst() throws {
        let museum = try XCTUnwrap(modes.first { $0.id == "mode-museum-guide" })
        XCTAssertEqual(museum.listedAlternatives(languageCode: "pt", script: .simplified),
                       ["modo museu", "guia do museu", "hey museum guide", "museum mode"])
        // A language with no phrases of its own.
        XCTAssertEqual(museum.listedAlternatives(languageCode: "sv", script: .simplified),
                       ["hey museum guide", "museum mode"])
    }
}
