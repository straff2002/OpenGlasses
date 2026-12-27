import XCTest
@testable import OpenGlasses

/// The spoken commands that start and stop one feature, in each language of the phrase table
/// (Plan OV P5). Captions first. Each is a command only as everything that was said, bar the words a
/// language allows before and after it. No native speaker has read the phrases or these sentences.
final class FeaturePhraseTests: XCTestCase {

    private typealias Group = CommandPhrases.Group
    private typealias PhraseSet = CommandPhrases.PhraseSet
    private typealias Row = CommandPhrases.Row

    /// Every language with a row, Hong Kong Chinese, and two with no row.
    private let recognisers = CommandPhrases.shipped.rows.keys.sorted() + ["zh-HK", "sv-SE", ""]

    private func captions(_ text: String, _ language: String,
                          in table: CommandPhrases = .shipped) -> CaptionsVoiceCommand? {
        CaptionsVoiceCommand.parse(text, language: language, table: table)
    }

    // MARK: - English, whatever the recogniser's language

    /// What captions listened for before the table held it.
    private let englishStarts = [
        "start captions", "start the captions", "start live captions", "turn on captions",
        "turn captions on", "turn on the captions", "turn on live captions", "captions on", "show captions",
    ]
    private let englishStops = [
        "stop captions", "stop the captions", "stop live captions", "turn off captions",
        "turn captions off", "turn off the captions", "turn off live captions", "captions off", "hide captions",
    ]

    func testTheEnglishCaptionPhrasesAreTheOnesThereWere() {
        let english = CommandPhrases.shipped.rows["en"]
        XCTAssertEqual(english?.groups[.captionsStart]?.phrases, englishStarts)
        XCTAssertEqual(english?.groups[.captionsStop]?.phrases, englishStops)
        XCTAssertEqual(english?.wordsBefore, ["ok", "okay", "hey", "please", "uh", "um", "yeah", "yep", "now", "so"])
        XCTAssertEqual(english?.wordsAfter, ["please"])
        for language in recognisers {
            for phrase in englishStarts {
                for text in [phrase, "Okay, so, \(phrase) please."] {
                    XCTAssertEqual(captions(text, language), .start, "\(language): \(text)")
                }
            }
            for phrase in englishStops {
                for text in [phrase, "um, please \(phrase)!"] {
                    XCTAssertEqual(captions(text, language), .stop, "\(language): \(text)")
                }
            }
        }
    }

    func testEnglishSentencesAboutCaptionsAreNoCommand() {
        for language in recognisers {
            for text in ["how do I turn on captions", "write captions for this photo", "captions", "captions on now",
                         "captions on the telly", "captions on please please", "start captions captions on",
                         "stop", "please", ""] {
                XCTAssertNil(captions(text, language), "\(language): \(text)")
            }
        }
    }

    // MARK: - Each language

    private struct Speech {
        let language: String
        let on: [String], off: [String], neither: [String]
    }

    private static let speech: [Speech] = [
        Speech(language: "es-MX", on: ["Activa los subtítulos.", "Oye, pon los subtítulos, por favor"],
               off: ["quita los subtítulos", "Bueno, desactiva los subtítulos ya"],
               neither: ["cómo activo los subtítulos", "pon una película con subtítulos", "para los subtítulos",
                         "los subtítulos van muy rápido"]),
        Speech(language: "fr-CA", on: ["Active les sous-titres.", "Ok, mets les sous-titres s\u{2019}il te plaît"],
               off: ["enlève les sous-titres", "arrête les sous-titres, merci"],
               neither: ["comment on active les sous-titres", "je veux un film avec des sous-titres",
                         "plus de sous-titres"]),
        Speech(language: "it-IT", on: ["Attiva i sottotitoli", "Allora, metti i sottotitoli per favore"],
               off: ["togli i sottotitoli", "disattiva i sottotitoli, grazie"],
               neither: ["come si attivano i sottotitoli", "cerca un film con i sottotitoli"]),
        Speech(language: "pt-BR", on: ["Liga a legenda", "tá bom, ativa as legendas por favor"],
               off: ["tira a legenda", "desligue as legendas, por favor"],
               neither: ["como eu ligo a legenda", "escreve uma legenda para esta foto", "para as legendas"]),
        Speech(language: "nl-BE", on: ["Zet de ondertiteling aan.", "Oké, ondertiteling aan alsjeblieft"],
               off: ["zet de ondertitels uit", "stop de ondertiteling maar"],
               neither: ["hoe zet ik de ondertiteling aan", "zoek een film met ondertiteling",
                         "zet de ondertiteling aan op de televisie"]),
        Speech(language: "hu-HU", on: ["Kapcsold be a feliratokat!", "jó, kapcsold be a feliratot, kérlek"],
               off: ["kapcsold ki a feliratokat", "feliratok ki, kérlek"],
               neither: ["hogyan kapcsolom be a feliratokat", "mit ír a felirat", "felirat"]),
        Speech(language: "ru-RU", on: ["Включи субтитры", "Окей, покажи субтитры, пожалуйста"],
               off: ["выключи субтитры", "ну убери субтитры"],
               neither: ["как включить субтитры", "найди фильм с субтитрами"]),
        Speech(language: "uk-UA", on: ["Увімкни субтитри", "Добре, ввімкни субтитри, будь ласка"],
               off: ["вимкни субтитри", "ну прибери субтитри"],
               neither: ["як увімкнути субтитри", "знайди фільм із субтитрами"]),
        Speech(language: "ar-SA", on: ["شغل التسميات التوضيحية", "طيب، شغل الكابشن لو سمحت"],
               off: ["أوقف التسميات التوضيحية", "اوقف التسميات التوضيحيه من فضلك"],
               neither: ["كيف أشغل التسميات التوضيحية", "شغل الترجمة", "اكتب تسمية لهذه الصورة"]),
        Speech(language: "ur-PK", on: ["کیپشنز آن کرو", "ٹھیک ہے، سب ٹائٹلز لگا\u{0624} پلیز"],
               off: ["کیپشنز بند کریں", "اچھا کیپشنز بند کر دو"],
               neither: ["کیپشنز کیسے آن کروں", "اس تصویر کا کیپشن لکھو"]),
        Speech(language: "he-IL", on: ["תפעיל כתוביות", "טוב, תדליקי את הכתוביות בבקשה"],
               off: ["תכבה את הכתוביות", "אוקיי, תפסיקי את הכתוביות"],
               neither: ["איך מפעילים כתוביות", "תמצא סרט עם כתוביות"]),
        Speech(language: "ko-KR", on: ["자막 켜 줘", "오케이, 자막 켜줘.", "실시간 자막 시작"],
               off: ["자막 꺼 줘", "이제 자막 꺼 주세요"],
               neither: ["자막 어떻게 켜", "자막 있는 영화 찾아 줘", "자막"]),
        Speech(language: "ja-JP", on: ["字幕をオンにして", "じゃあ、字幕をつけてください。", "字幕を表示してくれる？"],
               off: ["字幕を消して", "字幕をオフにしてください"],
               neither: ["どうやって字幕をつけるの", "字幕付きの映画を探して", "字幕をオンにしました", "字幕"]),
        Speech(language: "zh-CN", on: ["打开字幕", "请帮我打开字幕，谢谢"], off: ["关闭字幕", "好的，把字幕关掉吧"],
               neither: ["怎么打开字幕", "找一部有字幕的电影", "字幕已开启。", "字幕"]),
        Speech(language: "zh-TW", on: ["打開字幕", "請開啟字幕"], off: ["關掉字幕", "把字幕關掉，謝謝"],
               neither: ["怎麼打開字幕", "字幕已關閉。"]),
    ]

    /// A row with a sheet has captions, and sentences here.
    func testEveryLanguageWithASheetIsHere() {
        let own = CommandPhrases.shipped.rows.filter { $0.key != "en" && $0.value.groups[.stop] != nil }
        XCTAssertEqual(Set(own.keys), Set(Self.speech.map { CommandPhrases.languageCode($0.language) }))
        for (language, row) in own {
            for group in [Group.captionsStart, .captionsStop] {
                XCTAssertFalse(row.groups[group]?.phrases.isEmpty ?? true, "\(language), \(group.name)")
            }
            XCTAssertFalse(row.wordsBefore.isEmpty, language)
            XCTAssertFalse(row.wordsAfter.isEmpty, language)
        }
    }

    func testCaptionsInEachLanguage() {
        for speech in Self.speech {
            for text in speech.on { XCTAssertEqual(captions(text, speech.language), .start, "\(speech.language): \(text)") }
            for text in speech.off { XCTAssertEqual(captions(text, speech.language), .stop, "\(speech.language): \(text)") }
            for text in speech.neither { XCTAssertNil(captions(text, speech.language), "\(speech.language): \(text)") }
            for text in speech.on + speech.off {
                XCTAssertNil(captions(text, "en-US"), "only that recogniser: \(text)")
            }
        }
    }

    /// Nothing the app reads before captions, or beside them, takes one of their phrases.
    func testNoPhraseIsAlsoAnotherFeaturesOrAnEverydayCommand() {
        for (language, row) in CommandPhrases.shipped.rows {
            let parser = VoiceCommandParser(language: language)
            for phrase in [Group.captionsStart, .captionsStop].flatMap({ row.groups[$0]?.phrases ?? [] }) {
                XCTAssertNil(AssistiveRouter.narrationCommand(in: phrase, language: language), "\(language): \(phrase)")
                XCTAssertNil(LiveHintsVoiceCommand.parse(phrase), "\(language): \(phrase)")
                XCTAssertNil(TalkThroughVoiceCommand.parse(phrase), "\(language): \(phrase)")
                XCTAssertFalse(parser.isGoodbye(phrase), "\(language): \(phrase)")
                XCTAssertFalse(parser.isPhoto(phrase), "\(language): \(phrase)")
                XCTAssertFalse(ConversationClassifier.isBareNewTopicCommand(phrase, language: language),
                               "\(language): \(phrase)")
            }
        }
    }

    /// "Stop captions" opens with the stop word, so the app has to ask about captions first.
    func testCaptionsAreReadBeforeStop() throws {
        XCTAssertTrue(VoiceCommandParser(language: "en").isStop("stop captions"))
        let app = try String(contentsOf: SourceTree.appSourcesRoot.appendingPathComponent("App/OpenGlassesApp.swift"),
                             encoding: .utf8)
        let first = try XCTUnwrap(app.range(of: "handlers: preLLMHandlers()"))
        let second = try XCTUnwrap(app.range(of: "handlers: postStoreHandlers("))
        XCTAssertLessThan(first.lowerBound, second.lowerBound)
        let before = try XCTUnwrap(app.range(of: "private func preLLMHandlers()"))
        let after = try XCTUnwrap(app.range(of: "private func postStoreHandlers("))
        XCTAssertTrue(app[before.upperBound..<after.lowerBound].contains("handleCaptionsVoiceCommand(text)"))
        XCTAssertTrue(app[after.upperBound...].contains("label: \"stop\""))
    }

    func testACantoneseRecogniserHearsTheEnglishAlone() {
        for language in ["zh-HK", "yue-HK", "zh-Hant-MO"] {
            XCTAssertNil(captions("打開字幕", language), language)
            XCTAssertEqual(captions("captions on", language), .start, language)
        }
    }

    // MARK: - The words around a command

    private func table(_ row: Row) -> CommandPhrases {
        CommandPhrases(rows: ["en": CommandPhrases.shipped.rows["en"] ?? Row(groups: [:]), "xx": row])
    }

    func testAnyNumberOfWordsBeforeAndOneAfter() {
        for unspaced in [false, true] {
            let table = table(Row(isUnspaced: unspaced, wordsBefore: ["nu", "bi ta"], wordsAfter: ["ples", "dan ku"],
                                  groups: [.captionsStart: PhraseSet(phrases: ["zop fel"])]))
            for text in ["zop fel", "Nu, nu, bi ta zop fel.", "zop fel dan ku", "nu zop fel ples!"] {
                XCTAssertEqual(captions(text, "xx", in: table), .start, text)
            }
            for text in ["zop fel ples ples", "ples zop fel", "zop fel nu", "zop fel zop fel", "zop", "nu", "",
                         "wer zop fel"] {
                XCTAssertNil(captions(text, "xx", in: table), text)
            }
            XCTAssertNil(captions("okay zop fel", "xx", in: table), "each language allows its own words")
            XCTAssertNil(captions("nu captions on", "xx", in: table))
        }
    }

    func testTheWordsAroundStayWithARowGivenMoreGroups() {
        let row = Row(wordsBefore: ["nu"], wordsAfter: ["ples"], groups: [:]).adding([.stop: PhraseSet(phrases: ["zop"])])
        XCTAssertEqual(row.wordsBefore, ["nu"])
        XCTAssertEqual(row.wordsAfter, ["ples"])
    }
}
