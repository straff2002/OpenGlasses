import XCTest
@testable import OpenGlasses

/// The everyday groups read outside `VoiceCommandParser` (questions that need the camera, a new
/// topic, scene narration), and the matching rules a language other than English needs (Plan OV).
///
/// The languages here are fixtures: made-up words, or the few real ones a rule is about. The rows the
/// app ships are in `CommandPhraseRowsTests`.
final class CommandPhraseGroupsTests: XCTestCase {

    private typealias Group = CommandPhrases.Group
    private typealias PhraseSet = CommandPhrases.PhraseSet
    private typealias Row = CommandPhrases.Row

    private let recognisers = CommandPhrases.shipped.rows.keys.sorted() + ["zh-HK", "sv-SE", ""]

    /// `row` as the language "xx", beside the English the app ships.
    private func table(_ row: Row) -> CommandPhrases {
        CommandPhrases(rows: ["en": CommandPhrases.shipped.rows["en"] ?? Row(groups: [:]), "xx": row])
    }

    private func looks(_ text: String, language: String = "en", in table: CommandPhrases = .shipped) -> Bool {
        VisionIntentDetector.classify(text, language: language, table: table) == .vision
    }

    private func phrases(_ groups: [Group]) -> [String] {
        groups.flatMap { CommandPhrases.shipped.rows["en"]?.groups[$0]?.phrases ?? [] }
    }

    // MARK: - English, whatever the recogniser's language

    func testEveryEnglishPhraseIsHeardWhateverTheRecognisersLanguage() {
        for language in recognisers {
            for phrase in phrases([.cameraQuestion, .cameraPointing, .cameraShort]) {
                XCTAssertTrue(looks(phrase, language: language), "\(language): \(phrase)")
            }
            for phrase in phrases([.newTopic]) {
                XCTAssertTrue(ConversationClassifier.isBareNewTopicCommand(phrase, language: language),
                              "\(language): \(phrase)")
            }
            for (group, command) in Self.narration {
                for phrase in phrases([group]) {
                    XCTAssertEqual(AssistiveRouter.narrationCommand(in: phrase, language: language), command,
                                   "\(language): \(phrase)")
                }
            }
        }
    }

    private static let narration: [(Group, AssistiveRouter.NarrationCommand)] = [
        (.narrationStopNarrating, .stopNarrating), (.narrationStop, .stop),
        (.narrationStartNarrating, .startNarrating), (.narrationStart, .start),
    ]

    func testOrdinaryTalkNeedsNoCamera() {
        for text in ["what's the weather tomorrow", "set a timer for ten minutes", "tell me a joke about cats",
                     "who won the game last night", "remind me to call the plumber"] {
            for language in recognisers { XCTAssertFalse(looks(text, language: language), "\(language): \(text)") }
        }
    }

    /// A camera phrase inside a longer word is not that phrase. All of these took a picture before.
    func testCameraPhrasesAreWholeWords() {
        for text in ["there is a meeting at noon today", "spread the word about the party",
                     "already done", "looks good", "I'm ready"] {
            XCTAssertFalse(looks(text), text)
        }
        // What only adds a plural or a contraction to a phrase is listed, and so is "where is", which
        // counted because it holds "here is". They still look.
        for text in ["what birds live in this forest", "what colours are on the flag by the door",
                     "where is the light switch", "describe what's on the table",
                     "can you read these numbers out loud", "this isn't working like it should", "that's nice"] {
            XCTAssertTrue(looks(text), text)
        }
    }

    /// Punctuation a recogniser puts in, or its typographic apostrophe, no longer hides a phrase.
    func testCameraPhrasesAreFoundThroughPunctuation() {
        for text in ["Tell me please, what\u{2019}s written on the wall of the shop",
                     "so what, is this the one we were after yesterday", "can you scan-that box on the table for me"] {
            XCTAssertTrue(looks(text), text)
        }
    }

    func testAShortEnglishTurnIsStillThreeWords() {
        XCTAssertTrue(looks("describe the T-shirt"), "a hyphen joins one word")
        XCTAssertTrue(looks("please look there"))
        XCTAssertFalse(looks("please look up my sister"))
    }

    func testAReadingIsNoRequestToLookInAnyRecognisersLanguage() {
        for language in recognisers {
            XCTAssertFalse(looks("the voltage show me 125 V", language: language), language)
            XCTAssertTrue(looks("show me the page", language: language), language)
        }
    }

    // MARK: - Questions that need the camera, in another language

    private let dutchLook = Row(groups: [
        .cameraQuestion: PhraseSet(phrases: ["wat is dit", "lees dit", "voor me"]),
        .cameraPointing: PhraseSet(phrases: ["is dat"]),
        .cameraShort: PhraseSet(phrases: ["dit", "kijk"], longestUtterance: 3),
    ])

    func testAQuestionInTheRecognisersLanguageBringsTheCamera() {
        let table = table(dutchLook)
        for text in ["Wat is dit?", "zeg eens, wat is dit voor een ding", "lees dit bord eens voor", "Kijk, dit"] {
            XCTAssertTrue(looks(text, language: "xx", in: table), text)
            XCTAssertFalse(looks(text, language: "en", in: table), "only that recogniser: \(text)")
        }
        for text in ["wat is het weer morgen", "ik vind dit een goed idee", "zet een wekker om zeven uur"] {
            XCTAssertFalse(looks(text, language: "xx", in: table), text)
        }
        XCTAssertTrue(looks("what is this", language: "xx", in: table))
        XCTAssertEqual(SmartCameraPolicy.intent(for: "wat is dit", context: .init(), language: "xx", table: table),
                       .vision)
        XCTAssertEqual(SmartCameraPolicy.intent(for: "wat is dit", context: .init(), language: "en", table: table),
                       .textOnly)
    }

    /// The prompt keeps its camera instructions for a question in the recogniser's language, and for
    /// the words it always did whatever that language is: a typed turn need not be in it.
    func testTheCameraInstructionsFollowTheLanguage() {
        let table = table(dutchLook)
        let classifier = ConversationClassifier()
        func keeps(_ text: String, _ language: String, _ table: CommandPhrases = .shipped) -> Bool {
            classifier.classify(text, language: language, table: table).relevantSections.contains(.vision)
        }
        XCTAssertTrue(keeps("wat is dit", "xx", table))
        XCTAssertFalse(keeps("wat is dit", "en", table))
        for language in recognisers {
            for text in ["identify the part", "scan the barcode", "这是什么", "帮我扫描", "二维码"] {
                XCTAssertTrue(keeps(text, language), "\(language): \(text)")
            }
            XCTAssertFalse(keeps("over there", language), "the wider list is the only English one read here")
        }
    }

    /// Three words mean nothing in a script without spaces: about five characters of Japanese, four
    /// of Chinese.
    func testAShortTurnIsCountedInCharactersWithoutSpaces() {
        for (longest, short, long) in [(5, "これは何", "これは明日の予定です"), (4, "看看吧", "我明天要去看看朋友")] {
            let table = table(Row(isUnspaced: true, groups: [
                .cameraShort: PhraseSet(phrases: ["これ", "看看"], longestUtterance: longest),
            ]))
            XCTAssertTrue(looks(short, language: "xx", in: table), short)
            XCTAssertFalse(looks(long, language: "xx", in: table), long)
        }
    }

    func testEveryShortCameraListSaysHowShort() {
        for (language, row) in CommandPhrases.shipped.rows {
            guard let short = row.groups[.cameraShort] else { continue }
            XCTAssertNotNil(short.longestUtterance, language)
        }
        XCTAssertEqual(CommandPhrases.shipped.rows["en"]?.groups[.cameraShort]?.longestUtterance, 3)
    }

    // MARK: - New topic

    func testANewTopicInAnotherLanguageIsTheWholeCommand() {
        let table = table(Row(groups: [
            .newTopic: PhraseSet(phrases: ["nieuw onderwerp"], around: ["een", "graag", "s'il te plaît"]),
        ]))
        func resets(_ text: String, _ language: String = "xx") -> Bool {
            ConversationClassifier.isBareNewTopicCommand(text, language: language, table: table)
        }
        for text in ["Nieuw onderwerp.", "een nieuw onderwerp graag", "nieuw onderwerp, s\u{2019}il te plaît"] {
            XCTAssertTrue(resets(text), text)
            XCTAssertFalse(resets(text, "en"), text)
        }
        XCTAssertFalse(resets("schrijf over een nieuw onderwerp"))
        XCTAssertTrue(resets("let's start a new topic"), "English beside it, with the English words around it")
        XCTAssertFalse(resets("new topic graag"), "each language allows its own words")

        let classifier = ConversationClassifier()
        XCTAssertEqual(classifier.classify("nieuw onderwerp", language: "xx", table: table).directToolCall?.toolName,
                       "new_topic")
        XCTAssertNil(classifier.classify("nieuw onderwerp", language: "en", table: table).directToolCall)
        XCTAssertTrue(classifier.isBareResetRequest("nieuw onderwerp", language: "xx", table: table))
        XCTAssertTrue(classifier.isBareResetRequest("wipe the conversation", language: "xx", table: table))
    }

    func testANewTopicIsFoundWithoutSpaces() {
        let table = table(Row(isUnspaced: true, groups: [
            .newTopic: PhraseSet(phrases: ["新话题"], around: ["吧", "请"]),
        ]))
        XCTAssertTrue(ConversationClassifier.isBareNewTopicCommand("请 新话题吧。", language: "xx", table: table))
        XCTAssertFalse(ConversationClassifier.isBareNewTopicCommand("给我一个新话题", language: "xx", table: table))
    }

    func testANewTopicIsWholeWords() {
        XCTAssertTrue(ConversationClassifier.isBareNewTopicCommand("Let\u{2019}s start a new topic", language: "en"))
        XCTAssertTrue(ConversationClassifier.isBareNewTopicCommand("new topic, new topic", language: "en"))
        XCTAssertFalse(ConversationClassifier.isBareNewTopicCommand("new topics", language: "en"))
    }

    // MARK: - Narration

    func testNarrationInAnotherLanguage() {
        let table = table(Row(groups: [
            .narrationStopNarrating: PhraseSet(phrases: ["arrête de décrire", "arrête d'expliquer"]),
            .narrationStartNarrating: PhraseSet(phrases: ["décrire", "décris ce qu'il y a"]),
        ]))
        func command(_ text: String, _ language: String = "xx") -> AssistiveRouter.NarrationCommand? {
            AssistiveRouter.narrationCommand(in: text, language: language, table: table)
        }
        XCTAssertEqual(command("décris ce qu\u{2019}il y a, merci"), .startNarrating, "an apostrophe is kept")
        XCTAssertEqual(command("arrête d'expliquer"), .stopNarrating)
        XCTAssertEqual(command("Arrête de décrire !"), .stopNarrating, "a stop form that holds a start form")
        XCTAssertEqual(command("stop watching"), .stop)
        XCTAssertNil(command("décris ce qu'il y a", "en"))
    }

    /// An English stop is still a stop beside another language's start in the same words.
    func testAStopFormInOneLanguageBeatsAStartFormInAnother() {
        let table = table(Row(groups: [.narrationStartNarrating: PhraseSet(phrases: ["narrating"])]))
        XCTAssertEqual(AssistiveRouter.narrationCommand(in: "stop narrating", language: "xx", table: table),
                       .stopNarrating)
    }

    func testNarrationPhrasesAreWholeWords() {
        XCTAssertNil(AssistiveRouter.narrationCommand(in: "watch the scenery go by", language: "en"))
        XCTAssertEqual(AssistiveRouter.narrationCommand(in: "restart narration", language: "en"), .startNarrating)
        XCTAssertEqual(AssistiveRouter.narrationCommand(in: "restart watching", language: "en"), .start)
    }

    /// "Stop narrating" opens with the stop word, so narration has to be asked first: the app asks it
    /// before a transcript becomes a turn, and `VoiceCommandParser` is asked during the turn.
    func testNarrationIsReadBeforeStop() throws {
        let parser = VoiceCommandParser(language: "en")
        for phrase in ["stop narrating", "stop watching", "stop the narration"] {
            XCTAssertTrue(parser.isStop(phrase), phrase)
            XCTAssertNotNil(AssistiveRouter.narrationCommand(in: phrase, language: "en"), phrase)
        }
        let app = try String(contentsOf: SourceTree.appSourcesRoot.appendingPathComponent("App/OpenGlassesApp.swift"),
                             encoding: .utf8)
        let heard = try XCTUnwrap(app.range(of: "transcriptionService.onTranscriptionComplete = {"))
        let rest = app[heard.upperBound...]
        let narration = try XCTUnwrap(rest.range(of: "self.handleNarrationCommand(text)"))
        let turn = try XCTUnwrap(rest.range(of: "self.runSpokenTurn(text)"))
        XCTAssertLessThan(narration.lowerBound, turn.lowerBound)
    }

    // MARK: - Commands that are only safe as everything that was said

    /// "Para" is stop, and "for". It opens and closes ordinary sentences, so it counts alone.
    private var spanish: CommandPhrases {
        table(Row(groups: [
            .stop: PhraseSet(phrases: ["detente"], whole: ["para", "basta"]),
            .interrupt: PhraseSet(phrases: ["detente"], whole: ["para"]),
            .goodbye: PhraseSet(phrases: ["adiós"], whole: ["listo"]),
            .photo: PhraseSet(phrases: ["toma una foto"], whole: ["foto"]),
            .narrationStop: PhraseSet(phrases: ["deja de mirar"], whole: ["ya no mires"]),
        ]))
    }

    func testAWholePhraseCountsOnlyAsAllThatWasSaid() {
        let parser = VoiceCommandParser(language: "xx", table: spanish).named("Juno")
        for text in ["Para.", "para, para", "Juno, para", "para Juno", "basta"] {
            XCTAssertTrue(parser.isStop(text), text)
        }
        for text in ["para mañana quiero una alarma", "¿esto es para", "Juno", "pará"] {
            XCTAssertFalse(parser.isStop(text), text)
        }
        XCTAssertTrue(parser.isGoodbye("listo"))
        XCTAssertFalse(parser.isGoodbye("ya está listo"))
        XCTAssertTrue(parser.isPhoto("foto"))
        XCTAssertFalse(parser.isPhoto("la foto de ayer"))
        XCTAssertFalse(VoiceCommandParser(language: "en", table: spanish).isStop("para"))
        func narration(_ text: String) -> AssistiveRouter.NarrationCommand? {
            AssistiveRouter.narrationCommand(in: text, language: "xx", table: spanish)
        }
        XCTAssertEqual(narration("ya no mires"), .stop)
        XCTAssertNil(narration("ya no mires la tele"))
    }

    func testAWholePhraseStopsTheAssistantWhileItSpeaks() {
        func interrupts(_ text: String) -> Bool {
            VoiceCommandParser.interrupts(text, language: "xx", wakePhrases: ["hey claude"], table: spanish)
        }
        for text in ["para", "para para", "hey claude para", "claude, para"] {
            XCTAssertTrue(interrupts(text), text)
        }
        for text in ["una mesa para dos", "claude", "hey claude"] { XCTAssertFalse(interrupts(text), text) }
    }

    func testAWholePhraseWithoutSpaces() {
        let parser = VoiceCommandParser(language: "xx", table: table(Row(isUnspaced: true, groups: [
            .stop: PhraseSet(phrases: ["停下"], whole: ["停"]),
        ])))
        for text in ["停", "停停停", "停。"] { XCTAssertTrue(parser.isStop(text), text) }
        XCTAssertFalse(parser.isStop("公交车在哪里停"))
    }

    // MARK: - One spelling

    func testApostrophesAreOneCharacterInEveryGroup() {
        for apostrophe in ["'", "\u{2019}", "\u{2018}", "\u{02BC}"] {
            XCTAssertEqual(PhraseMatcher.tokenize("That\(apostrophe)s all"), ["that's", "all"])
            XCTAssertTrue(VoiceCommandParser(language: "en").isGoodbye("that\(apostrophe)s all"), apostrophe)
        }
        XCTAssertEqual(PhraseMatcher.tokenize("say \u{2018}stop\u{2019} or 'stop' '"), ["say", "stop", "or", "stop"],
                       "a quotation mark is not part of the word")
        // So a stop a recogniser put in quotation marks is a stop, where it was missed before.
        XCTAssertTrue(VoiceCommandParser(language: "en").isStop("please 'stop'"))
    }

    func testLettersWrittenTwoWaysAreOneSpelling() {
        for (one, other) in [("إلغاء", "الغاء"), ("أذهب", "اذهب"), ("آسف", "اسف"), ("محادثة", "محادثه"),
                             ("انسى", "انسي"), ("شُكْرًا", "شكرا"), ("всё", "все"), ("пошёл", "пошел"),
                             ("вс\u{0435}\u{0308}", "все"),
                             ("שָׁלוֹם", "שלום"), ("צ\u{05F3}אט", "צ'אט"),
                             ("फ़ोटो", "फोटो"), ("ज\u{093C}रा", "जरा"), ("हाँ", "हां"), ("जाएँ", "जाएं")] {
            XCTAssertEqual(PhraseMatcher.tokenize(one), PhraseMatcher.tokenize(other), one)
        }
        // Accents that tell two words apart stay.
        XCTAssertNotEqual(PhraseMatcher.tokenize("pará"), PhraseMatcher.tokenize("para"))
        XCTAssertNotEqual(PhraseMatcher.tokenize("мой"), PhraseMatcher.tokenize("мои"))

        let table = table(Row(groups: [
            .stop: PhraseSet(phrases: ["إلغاء"]),
            .cameraQuestion: PhraseSet(phrases: ["что ещё там"]),
        ]))
        XCTAssertTrue(VoiceCommandParser(language: "xx", table: table).isStop("الغاء"))
        XCTAssertTrue(looks("скажи, что еще там", language: "xx", in: table))
    }

    // MARK: - Thanks, and the assistant's name

    func testThanksMayFollowTheNameWhereALanguageSaysSo() {
        func parser(_ mayFollow: Bool) -> VoiceCommandParser {
            VoiceCommandParser(language: "xx", table: table(Row(groups: [
                .goodbye: PhraseSet(phrases: ["안녕"], thanks: ["고마워"], thanksMayFollowName: mayFollow),
            ]))).named("Juno")
        }
        XCTAssertTrue(parser(true).isGoodbye("Juno 고마워"))
        XCTAssertTrue(parser(true).isGoodbye("고마워 Juno"))
        XCTAssertFalse(parser(false).isGoodbye("Juno 고마워"))
        XCTAssertTrue(parser(false).isGoodbye("고마워 Juno"))
        XCTAssertFalse(parser(true).isGoodbye("고마워"), "thanks alone ends nothing")
        XCTAssertFalse(parser(true).isGoodbye("Juno thanks"), "English says it the one way round")
    }

    // MARK: - Hong Kong Chinese

    func testACantoneseRecogniserIsNotServedByTheMandarinRow() {
        let table = CommandPhrases(rows: [
            "en": CommandPhrases.shipped.rows["en"] ?? Row(groups: [:]),
            "zh": Row(isUnspaced: true, groups: [.stop: PhraseSet(phrases: ["停下"]),
                                                 .sleep: PhraseSet(phrases: ["去睡觉"]),
                                                 .wakeUp: PhraseSet(phrases: ["醒醒"])]),
        ])
        for language in ["zh-HK", "zh_HK", "zh-Hant-HK", "yue-HK", "yue", "zh-MO"] {
            XCTAssertEqual(table.heard(.stop, language: language).map(\.language), ["en"], language)
            XCTAssertFalse(VoiceCommandParser(language: language, table: table).isStop("停下"), language)
            XCTAssertTrue(VoiceCommandParser(language: language, table: table).isStop("stop"), language)
            // Sleep and wake-up were already served by it there.
            XCTAssertNotNil(table.own(.sleep, language: language), language)
            XCTAssertNotNil(table.own(.wakeUp, language: language), language)
        }
        for language in ["zh-CN", "zh-TW", "zh-Hant-TW", "cmn-Hans-CN", "zh"] {
            XCTAssertEqual(table.heard(.stop, language: language).map(\.language), ["zh", "en"], language)
        }
    }

    // MARK: - Commands inside a question

    /// "Kun je stoppen met roken" asks about smoking. A stop is never demoted by the ordinary
    /// lead-ins, so a language lists the openings that make one a question.
    func testAStopInsideAQuestionIsNotAStopWhereALanguageListsTheOpening() {
        let table = table(Row(questionLeadIns: ["waarom"], groups: [
            .stop: PhraseSet(phrases: ["stoppen", "stop", "kun je stoppen", "stoppen met praten"],
                             questionOpenings: ["kun je stoppen met", "hoe kan ik"]),
            .interrupt: PhraseSet(phrases: ["stoppen"]),
        ]))
        let parser = VoiceCommandParser(language: "xx", table: table)
        for text in ["Kun je stoppen met roken?", "hoe kan ik stoppen", "hoe kan ik de timer stoppen"] {
            XCTAssertFalse(parser.isStop(text), text)
            XCTAssertEqual(parser.match(.stop, in: text)?.demotedBy, .interrogativeFrame, text)
        }
        for text in ["kun je stoppen", "stoppen", "stop de timer", "waarom stoppen", "kun je stoppen met praten"] {
            XCTAssertTrue(parser.isStop(text), text)
        }
        XCTAssertTrue(VoiceCommandParser.interrupts("kun je stoppen met praten", language: "xx", wakePhrases: [],
                                                    table: table), "while it speaks, a stop is a stop")
    }

    func testEnglishStopIsStillNeverDemoted() {
        XCTAssertEqual(CommandPhrases.shipped.rows["en"]?.groups[.stop]?.questionOpenings, [])
        for text in ["how do i stop", "why do we stop", "what does it mean to stop"] {
            XCTAssertTrue(VoiceCommandParser(language: "en").isStop(text), text)
        }
    }

    /// Someone learning the language asks about its goodbye in English.
    func testAnEnglishQuestionAboutAnotherLanguagesPhraseIsNotTheCommand() {
        let table = table(Row(questionLeadIns: ["hoe"], groups: [
            .goodbye: PhraseSet(phrases: ["tot ziens"], around: ["hoor"]),
            .photo: PhraseSet(phrases: ["maak een foto"]),
        ]))
        let parser = VoiceCommandParser(language: "xx", table: table)
        for text in ["how do I say tot ziens", "What does tot ziens mean?", "hoe zeg je tot ziens"] {
            XCTAssertEqual(parser.match(.goodbye, in: text)?.demotedBy, .interrogativeFrame, text)
        }
        XCTAssertFalse(parser.isPhoto("how do I say maak een foto"))
        for text in ["tot ziens", "bedankt voor de hulp, tot ziens hoor"] {
            XCTAssertTrue(parser.isGoodbye(text), text)
        }
        XCTAssertFalse(parser.isGoodbye("tot ziens zeggen is lastig"), "a sign-off ends the sentence")
        // Never the other way round: the language's own lead-ins leave the English phrases alone.
        XCTAssertTrue(parser.isGoodbye("hoe dan ook, goodbye"))
    }

    func testAnEnglishLeadInIsReadInAScriptWithoutSpaces() {
        let parser = VoiceCommandParser(language: "xx", table: table(Row(isUnspaced: true, groups: [
            .goodbye: PhraseSet(phrases: ["再见"]),
        ])))
        XCTAssertTrue(parser.isGoodbye("再见"))
        XCTAssertFalse(parser.isGoodbye("how do I say 再见"))
    }
}
