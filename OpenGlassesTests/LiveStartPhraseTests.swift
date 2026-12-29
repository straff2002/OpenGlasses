import XCTest
@testable import OpenGlasses

/// "Start a live conversation" and "start <live mode>" (Plan OU P0). No native speaker has read the
/// phrases in any language but English.
final class LiveStartPhraseTests: XCTestCase {

    private let recognisers = CommandPhrases.shipped.rows.keys.sorted() + ["zh-HK", "sv-SE", ""]

    private func parse(_ text: String, _ language: String = "en-US") -> LiveStartVoiceCommand? {
        LiveStartVoiceCommand.parse(text, language: language)
    }

    // MARK: - English, whatever the recogniser's language

    func testTheEnglishPhrasesStartOneInEveryRecogniser() {
        for language in recognisers {
            for text in ["start a live conversation", "Start live conversation.", "begin a live conversation",
                         "start a live session", "start live mode", "Okay, start a live conversation please"] {
                XCTAssertEqual(parse(text, language), .start, "\(language): \(text)")
            }
        }
    }

    func testAnEnglishNameStartsThatMode() {
        let names = ["standard": "standard mode", "museum": "museum guide", "accessibility": "blind assistant",
                     "reading": "the reading assistant", "translator": "live translator",
                     "interpreter": "the interpreter", "tutor": "language tutor", "golf": "golf caddy",
                     "observation": "observation mode", "audioDescription": "audio description",
                     "findSomething": "find something", "silent": "silent mode"]
        XCTAssertEqual(Set(names.keys), Set(LiveModeStart.allModes.map(\.id)))
        for (id, name) in names {
            XCTAssertEqual(parse("start \(name)"), .startMode(id), name)
            XCTAssertEqual(parse("okay start \(name) please"), .startMode(id), name)
        }
    }

    func testASentenceAboutOneIsNoCommand() {
        for text in ["how do I start a live conversation", "can I start a live conversation",
                     "did you start a live conversation", "start a live conversation with my sister at six",
                     "don't start a live conversation", "a live conversation", "live mode",
                     "start the washing machine", "start a timer", "start", "start mode", "start over",
                     "start the interpreter in the next room", "how do I start the interpreter",
                     "what does the blind assistant do", "start blind", "start reading", "start golf"] {
            XCTAssertNil(parse(text), text)
        }
    }

    /// Each of these is somebody else's, in English.
    func testTheOtherFeaturesKeepTheirStarts() {
        for text in ["start captions", "start live captions", "start hints", "start narrating", "start describing",
                     "start a workout", "start again", "start fresh", "talk me through it", "new conversation"] {
            XCTAssertNil(parse(text), text)
        }
        XCTAssertEqual(AssistiveRouter.narrationCommand(in: "start a live conversation", language: "en"), nil)
    }

    // MARK: - Every language

    /// Every live mode has a name in every language that has a sheet, and none is shared.
    func testEveryModeHasANameOfItsOwnInEveryLanguage() {
        let ids = Set(LiveModeStart.allModes.map(\.id))
        for (language, modes) in LiveModeNames.byLanguage {
            XCTAssertEqual(Set(modes.keys), ids, language)
            let unspaced = CommandPhrases.shipped.rows[language]?.isUnspaced ?? false
            let written = modes.values.joined().map { PhraseMatcher.units($0, unspaced: unspaced) }
            XCTAssertFalse(written.contains(where: \.isEmpty), language)
            XCTAssertEqual(Set(written).count, written.count, language)
        }
    }

    /// Each mode can be started by some phrase the narration commands, which are read first, leave alone.
    func testEveryModeCanBeStartedInEveryLanguage() {
        for (language, modes) in LiveModeNames.byLanguage {
            let phrases = CommandPhrases.shipped.rows[language]?.groups[.liveStartMode]?.phrases ?? []
            XCTAssertFalse(phrases.isEmpty, language)
            for (id, names) in modes {
                let reached = phrases.contains { phrase in
                    names.contains { name in
                        let said = phrase.replacingOccurrences(of: "…", with: name)
                        return parse(said, language) == .startMode(id)
                            && AssistiveRouter.narrationCommand(in: said, language: language) == nil
                    }
                }
                XCTAssertTrue(reached, "\(language): \(id)")
            }
        }
    }

    /// None of the phrases is another feature's, or an everyday command.
    func testNoPhraseIsAnotherCommand() {
        for (language, row) in CommandPhrases.shipped.rows {
            let parser = VoiceCommandParser(language: language)
            for text in row.groups[.liveStart]?.phrases ?? [] {
                let place = "\(language): \(text)"
                XCTAssertNil(AssistiveRouter.narrationCommand(in: text, language: language), place)
                XCTAssertNil(CaptionsVoiceCommand.parse(text, language: language), place)
                XCTAssertNil(LiveHintsVoiceCommand.parse(text, language: language), place)
                XCTAssertNil(TalkThroughVoiceCommand.parse(text, language: language), place)
                XCTAssertFalse(parser.isGoodbye(text), place)
                XCTAssertFalse(parser.isPhoto(text), place)
                XCTAssertFalse(ConversationClassifier.isBareNewTopicCommand(text, language: language), place)
            }
            for group in [CommandPhrases.Group.captionsStart, .hintsStart, .talkThroughStart, .narrationStart,
                          .narrationStartNarrating, .newTopic] {
                for text in row.groups[group]?.phrases ?? [] where group != .narrationStart {
                    XCTAssertNil(parse(text, language), "\(language): \(text)")
                }
            }
        }
    }

    /// German puts the verb last as readily as first, and Polish declines the name after it.
    func testGermanAndPolishNamesInTheFormsTheyAreSaidIn() {
        for text in ["Starte den Dolmetscher", "Dolmetscher starten",
                     "Modus Dolmetscher starten"] {
            XCTAssertEqual(parse(text, "de-DE"), .startMode("interpreter"), text)
        }
        XCTAssertEqual(parse("Live-Gespräch starten", "de-DE"), .start)
        XCTAssertEqual(parse("Uruchom tłumacza głosowego", "pl-PL"), .startMode("interpreter"))
        XCTAssertEqual(parse("Włącz tryb obserwacji", "pl-PL"), .startMode("observation"))
        for text in ["starte die Waschmaschine", "Untertitel starten", "Anleitung starten"] {
            XCTAssertNil(parse(text, "de-DE"), text)
        }
    }

    func testALanguageWithoutASheetHearsEnglish() {
        for language in ["sv-SE", "da-DK"] {
            XCTAssertEqual(parse("start a live conversation", language), .start)
            XCTAssertEqual(parse("start the interpreter", language), .startMode("interpreter"))
        }
    }
}
