import XCTest
@testable import OpenGlasses

/// The table of what a wearer can say to the app, and the parser reading it: English is the same
/// whatever the recogniser's language, and a row added for a language follows the table's rules.
final class CommandPhrasesTests: XCTestCase {

    private typealias Group = CommandPhrases.Group
    private typealias PhraseSet = CommandPhrases.PhraseSet
    private typealias Row = CommandPhrases.Row

    private let commands: [VoiceCommandParser.Command] = [.stop, .goodbye, .photo, .sleep]

    /// Every language with a row, Hong Kong Chinese, and two with no row.
    private let recognisers = CommandPhrases.shipped.rows.keys.sorted() + ["zh-HK", "sv-SE", ""]

    // MARK: - English

    /// What the parser listened for before the table held it.
    private let english: [(command: VoiceCommandParser.Command, phrases: [String])] = [
        (.stop, ["stop", "nevermind", "never mind", "cancel", "shut up", "be quiet", "quiet"]),
        (.goodbye, ["goodbye", "good bye", "bye", "that's all", "thats all", "i'm done", "im done",
                    "end conversation", "got to go", "gotta go", "i have to go", "talk to you later",
                    "talk later"]),
        (.photo, ["take a picture", "take a photo", "take photo", "take picture", "capture photo",
                  "snap a photo", "snap a picture", "take a snap",
                  "take a landscape photo", "take a landscape picture", "take landscape photo",
                  "snap a landscape photo"]),
        (.sleep, ["go to sleep", "go back to sleep"]),
    ]

    /// Commands and near misses, each with what English alone makes of it.
    private let sentences: [String] = [
        "stop the timer", "please stop", "stopit", "nonstop music", "it stopped working yesterday",
        "I need peace and quiet to concentrate on this", "cancel my alarm",
        "okay, thanks Claude, bye", "that's all, thanks for the help", "that's all for now",
        "that's all i wanted to ask about the weather",
        "that's all i wanted to ask about the weather, goodbye",
        "how do i end conversation on these glasses", "bye is such a strange word to end on",
        "how far do i have to go", "I have to go to the store", "OK, I've got to go now, thanks",
        "thanks juno", "thanks claude", "can you take a photo", "take a photo of the sunset",
        "how do i take a photo with these glasses", "what happens if i take a photo while streaming",
        "Okay, go to sleep now.", "my son won't go to sleep", "what's the weather", "",
    ]

    func testTheEnglishPhrasesAreTheOnesThereWere() {
        let parser = VoiceCommandParser(language: "en-NZ")
        XCTAssertEqual(parser.stopPhrases, english[0].phrases)
        XCTAssertEqual(parser.goodbyePhrases, english[1].phrases)
        XCTAssertEqual(parser.photoPhrases, english[2].phrases)
        XCTAssertEqual(parser.named("Juno").goodbyePhrases,
                       english[1].phrases + ["thanks juno", "thank you juno"])
    }

    func testEnglishIsHeardWhateverTheRecognisersLanguage() {
        for language in recognisers {
            let parser = VoiceCommandParser(language: language)
                .hearingSleep(language: language, names: [])
            for (command, phrases) in english {
                for phrase in phrases {
                    XCTAssertEqual(parser.match(command, in: phrase)?.authorises, true,
                                   "\(language): \(phrase)")
                }
            }
        }
    }

    func testEnglishSentencesMatchTheSameInEveryLanguage() {
        assertSentencesMatchAsEnglish(table: .shipped, languages: recognisers)
    }

    /// Each row keeps its own rules, so even a careless one leaves the English phrases alone.
    func testARowBesideEnglishChangesNothingInEnglish() {
        let table = CommandPhrases(rows: [
            "en": CommandPhrases.shipped.rows["en"] ?? Row(groups: [:]),
            "xx": Row(questionLeadIns: ["can you", "please"], groups: [
                .goodbye: PhraseSet(phrases: ["dag"], around: ["i", "wanted", "to", "ask", "about",
                                                               "the", "weather", "store"],
                                    questionWords: ["now", "ok"]),
            ]),
        ])
        assertSentencesMatchAsEnglish(table: table, languages: ["xx"])
        XCTAssertTrue(VoiceCommandParser(language: "xx", table: table).isGoodbye("dag"))
        XCTAssertFalse(VoiceCommandParser(language: "en", table: table).isGoodbye("dag"))
    }

    private func assertSentencesMatchAsEnglish(table: CommandPhrases, languages: [String],
                                               line: UInt = #line) {
        let reference = VoiceCommandParser(language: "en").named("Juno")
        for language in languages {
            let parser = VoiceCommandParser(language: language, table: table).named("Juno")
            for command in commands {
                for sentence in sentences {
                    XCTAssertEqual(parser.match(command, in: sentence), reference.match(command, in: sentence),
                                   "\(language), \(command.rawValue): \(sentence)", line: line)
                }
            }
        }
    }

    func testTheDefaultParserFollowsTheRecogniser() {
        XCTAssertEqual(VoiceCommandParser.default.language, SpeechLocaleResolver.current.identifier)
        XCTAssertEqual(VoiceCommandParser.wearers.language, SpeechLocaleResolver.current.identifier)
    }

    // MARK: - Stop, while the assistant is speaking

    func testStopWhileSpeakingIsTheSameInEveryLanguage() {
        for language in recognisers {
            func interrupts(_ text: String) -> Bool {
                VoiceCommandParser.interrupts(text, language: language, wakePhrases: ["hey claude"])
            }
            for text in ["stop", "stopit", "stop stop", "hey claude stop", "claude stop",
                         "wait, stop, that's wrong"] {
                XCTAssertTrue(interrupts(text), "\(language): \(text)")
            }
            for text in ["nonstop music", "the bus stops here", "quiet", "cancel", "hey claude"] {
                XCTAssertFalse(interrupts(text), "\(language): \(text)")
            }
        }
    }

    // MARK: - Sleep and wake

    func testTheSleepPhrasesAreTheOnesThereWere() {
        XCTAssertEqual(AssistantSleepPhrases.set(forLanguage: "nl-BE"), AssistantSleepPhrases.PhraseSet(
            sleep: ["ga slapen", "ga maar slapen", "ga nu slapen", "ga weer slapen"],
            wake: ["word wakker", "wakker worden"],
            polite: ["alsjeblieft", "alstublieft", "nu", "oké", "hé", "hoi", "dank je", "bedankt",
                     "welterusten"]))
        XCTAssertEqual(AssistantSleepPhrases.set(forLanguage: "en-US"), AssistantSleepPhrases.PhraseSet(
            sleep: ["go to sleep", "go back to sleep"],
            wake: ["wake up", "wakeup"],
            polite: ["okay", "ok", "now", "please", "hey", "hi", "then", "alright", "all right",
                     "thanks", "thank you", "good night", "goodnight", "goodbye", "bye",
                     "that's all"]))
        XCTAssertEqual(AssistantSleepPhrases.set(forLanguage: "yue-HK"), AssistantSleepPhrases.PhraseSet(
            sleep: ["去瞓覺", "去瞓觉", "瞓覺", "瞓觉", "去瞓", "瞓啦", "休眠", "进入休眠", "進入休眠",
                    "去睡觉", "去睡覺", "睡觉", "睡覺", "去睡", "睡吧"],
            wake: ["醒啦", "醒喇", "醒返", "醒翻", "起身", "醒醒", "醒一醒", "醒来", "醒來", "醒过来", "醒過來",
                   "快醒醒"],
            polite: ["好嘅", "好的", "好了", "好", "而家", "现在", "現在", "唔該", "唔该", "请", "請", "你", "可以", "快", "快啲", "嗯",
                     "吧", "了", "啦", "喇", "先", "多謝", "多谢", "谢谢", "謝謝", "早唞", "晚安"],
            unspaced: true))
        // Cantonese keeps every phrase the Chinese row gave it before it had its own.
        let mandarin = AssistantSleepPhrases.set(forLanguage: "zh-TW")
        let cantonese = AssistantSleepPhrases.set(forLanguage: "zh-HK")
        XCTAssertEqual(Set(mandarin?.sleep ?? ["-"]).subtracting(cantonese?.sleep ?? []), [])
        XCTAssertEqual(Set(mandarin?.wake ?? ["-"]).subtracting(cantonese?.wake ?? []), [])
        XCTAssertEqual(Set(mandarin?.polite ?? ["-"]).subtracting(cantonese?.polite ?? []), [])
        XCTAssertEqual(AssistantSleepPhrases.wakePhrases(forLanguage: "nl-NL"),
                       ["word wakker", "wakker worden", "wake up", "wakeup"])
        XCTAssertEqual(AssistantSleepPhrases.spokenWakePhrase(forLanguage: "nl-NL"), "word wakker")
    }

    /// Phrases to sleep, to wake, and words allowed around them, per language.
    func testNoLanguageLostASleepPhrase() {
        let counts: [String: [Int]] = [
            "en": [2, 2, 16], "es": [5, 3, 8], "fr": [5, 2, 8], "it": [4, 1, 8], "pt": [4, 2, 9],
            "nl": [4, 2, 9], "de": [11, 6, 16], "pl": [6, 5, 14], "cs": [5, 3, 12], "hu": [4, 3, 7], "ru": [4, 2, 10],
            "uk": [5, 2, 10], "ar": [5, 4, 8], "ur": [3, 4, 8], "hi": [3, 6, 15], "he": [6, 6, 9], "ko": [6, 3, 7], "ja": [6, 3, 12],
            "sv": [8, 5, 8], "da": [8, 5, 16], "nb": [6, 4, 11], "fi": [8, 5, 11], "th": [8, 5, 15], "id": [8, 5, 15], "ms": [8, 5, 13],
            "yue": [15, 12, 27], "zh": [9, 7, 17], "mi": [4, 4, 9],
        ]
        XCTAssertEqual(AssistantSleepPhrases.sets.mapValues { [$0.sleep.count, $0.wake.count, $0.polite.count] },
                       counts)
        XCTAssertEqual(Set(AssistantSleepPhrases.sets.filter { $0.value.unspaced }.keys), ["ja", "th", "yue", "zh"])
    }

    // MARK: - Every row

    /// `stop` and `interrupt` are the same command at two moments, so they may share phrases. So are
    /// the camera groups, one question read four ways.
    private func commandName(_ group: Group) -> String {
        if group == .interrupt { return Group.stop.name }
        // One request, for whatever was said last: the answer on the lens, the step, or the reply not
        // said. The lens's is read first.
        if group == .whatWasThat || group == .readSayAgain { return Group.stepRepeat.name }
        return cameraGroups.contains(group) ? Group.cameraQuestion.name : group.name
    }

    private let cameraGroups: [Group] = [.cameraQuestion, .cameraPointing, .cameraShort, .cameraPrompt]
    private let narrationStops: [Group] = [.narrationStopNarrating, .narrationStop]
    private let narrationStarts: [Group] = [.narrationStartNarrating, .narrationStart]
    private let features: [Group] = [.captionsStart, .captionsStop, .hintsStart, .hintsStop, .hintsShow, .hintsAbout,
                                     .talkThroughStart, .talkThroughStop, .talkThroughJustGo,
                                     .liveStart, .liveStartMode, .stepNext, .stepRepeat, .whatWasThat]

    /// The lens's commands that are listened for whatever is on it. The others share words with these
    /// commands and with each other on purpose, and `LensPhraseTests` holds them to their views.
    private let lens = CommandPhrases.lensRecipe.keys.filter { $0.view == .anywhere }

    /// The pairs the app already tells apart, and how.
    private func mayOpen(_ command: String, _ other: String) -> Bool {
        // The lens's words are everything that was said, and are read before the everyday commands.
        if lens.contains(where: { $0.name == command || $0.name == other }) { return true }
        // "Stop" opens "stop narrating", and narration is read before stop
        // (`CommandPhraseGroupsTests.testNarrationIsReadBeforeStop`).
        // So it does "stop captions" and "stop hints", and the features are read before stop too
        // (`FeaturePhraseTests.testTheFeaturesAreReadBeforeStop`).
        if command == Group.stop.name {
            return (narrationStops + [.captionsStop, .hintsStop, .talkThroughStop]).contains { $0.name == other }
        }
        // A feature's command is everything that was said, so it opens nothing.
        if features.contains(where: { $0.name == command }) { return true }
        // The words that save a photo are only looked for in a photo command, which has to be made of
        // them and nothing else: Spanish "guarda" is never heard in "guarda silencio"
        // (`PhotoToSaveCommandTests.testAStopThatOpensWithASaveWordStillStops`).
        if command == Group.photoSave.name { return true }
        // What is said over a reply is everything that was said too, so "okay" opens nothing in "okay,
        // goodbye" (`ReplyInterjectionTests.testACommandThatOpensWithAReplyWordIsNotReadAsOne`).
        if [Group.replyNod, .replyWait, .replyGoOn].contains(where: { $0.name == command }) { return true }
        // "Look" opens nothing the app acts on: a camera question is no command and takes no turn, so
        // whatever command the words also are is still read.
        return command == Group.cameraQuestion.name
    }

    /// A landscape photo is a photo command that also says landscape, and one to save also says save.
    /// Both are only looked for in a photo command (`VoiceCommandParser.isLandscapePhoto`,
    /// `isPhotoToSave`), so they share whole phrases on purpose.
    private func areOnePhoto(_ command: String, _ other: String) -> Bool {
        [Group.photo, .photoLandscape, .photoSave].map(\.name).filter { $0 == command || $0 == other }.count == 2
    }

    /// "Carry on" is a procedure's next step, and picks up a paused reply. The app listens for the
    /// second only while no procedure or playbook is running (`AppState.replyMoment`).
    private func areOneCarryOn(_ command: String, _ other: String) -> Bool {
        Set([command, other]) == [Group.stepNext.name, Group.replyGoOn.name]
    }

    /// Nothing else in the table needs an exception.
    func testNoPhraseIsOrOpensAnotherCommandsPhrase() {
        let table = CommandPhrases.shipped
        XCTAssertEqual(table.rows.count, 28)
        let englishGroups = table.rows["en"]?.groups ?? [:]
        for (language, row) in table.rows {
            var said: [(command: String, phrase: String, units: [String])] = []
            let heard: [[Group: PhraseSet]] = language == "en" ? [row.groups] : [row.groups, englishGroups]
            for groups in heard {
                for (group, set) in groups where group.view == nil || group.view == .anywhere {
                    for phrase in set.phrases {
                        said.append((commandName(group), phrase,
                                     PhraseMatcher.units(phrase, unspaced: row.isUnspaced)))
                    }
                }
            }
            // Only a phrase with the same first word can open with it. Every pair took two minutes on CI.
            let byFirst = Dictionary(grouping: said) { $0.units.first ?? "" }
            for one in said {
                XCTAssertFalse(one.units.isEmpty, "\(language): \(one.phrase)")
                for other in byFirst[one.units.first ?? ""] ?? [] where other.command != one.command
                    && other.units.starts(with: one.units) && !areOnePhoto(one.command, other.command)
                    && !areOneCarryOn(one.command, other.command) {
                    XCTAssertNotEqual(other.units, one.units, "\(language): \(one.command) and \(other.command)")
                    XCTAssertTrue(mayOpen(one.command, other.command),
                                  "\(language): \(one.phrase) (\(one.command)) opens \(other.phrase) (\(other.command))")
                }
            }
        }
    }

    /// Narration is looked for anywhere in what was said, stop forms first, so no stop form may sit
    /// inside a start form.
    func testNoNarrationStopIsInsideANarrationStart() {
        for (language, row) in CommandPhrases.shipped.rows {
            for start in narrationStarts.flatMap({ row.groups[$0]?.phrases ?? [] }) {
                let units = PhraseMatcher.units(start, unspaced: row.isUnspaced)
                for set in narrationStops.compactMap({ row.groups[$0] }) {
                    for stop in set.phrases {
                        XCTAssertTrue(PhraseMatcher.ranges(of: stop, in: units, unspaced: row.isUnspaced,
                                                           lastWordMayGoOn: set.lastWordMayGoOn).isEmpty,
                                      "\(language): \(stop) is inside \(start)")
                    }
                }
            }
        }
    }

    /// The app asks about stop first, so a sentence with a stop phrase at its edge stops whatever
    /// else it holds, and nothing else the table lists reads as a stop.
    func testStopBeatsEverythingElse() {
        for language in CommandPhrases.shipped.rows.keys {
            let parser = VoiceCommandParser(language: language).hearingSleep(language: language, names: [])
            let others = parser.photoPhrases + parser.goodbyePhrases
                + (AssistantSleepPhrases.set(forLanguage: language)?.sleep ?? [])
            for stop in parser.stopPhrases {
                for command in [VoiceCommandParser.Command.goodbye, .photo, .sleep] {
                    XCTAssertNil(parser.match(command, in: stop), "\(language): \(stop)")
                }
                for other in others {
                    XCTAssertTrue(parser.isStop("\(stop) \(other)"), "\(language): \(stop) \(other)")
                }
            }
            for other in others { XCTAssertFalse(parser.isStop(other), "\(language): \(other)") }
        }
    }

    func testTheRowsAreKeyedByLanguageCode() {
        for language in CommandPhrases.shipped.rows.keys where language != CommandPhrases.cantoneseRow {
            XCTAssertEqual(CommandPhrases.languageCode(language), language)
        }
        XCTAssertEqual(CommandPhrases.languageCode("zh_CN"), "zh")
        XCTAssertEqual(CommandPhrases.languageCode("yue-HK"), "zh")
        XCTAssertEqual(CommandPhrases.languageCode("nl-BE"), "nl")
        XCTAssertEqual(CommandPhrases.languageCode("no-NO"), "nb")
    }

    // MARK: - Consent

    func testAConsentGroupWaitsForTheNativeRead() {
        let approve = Group(name: "approve", tier: .consent)
        let groups: [Group: PhraseSet] = [approve: PhraseSet(phrases: ["ja"]),
                                          .stop: PhraseSet(phrases: ["halt"])]
        let table = CommandPhrases(rows: [
            "en": Row(groups: [approve: PhraseSet(phrases: ["yes"])]),
            "xx": Row(groups: groups),
            "yy": Row(nativeReadOn: "2027-01-31", groups: groups),
        ])
        XCTAssertNil(table.own(approve, language: "xx-XX"))
        XCTAssertEqual(table.heard(approve, language: "xx-XX").map(\.language), ["en"])
        XCTAssertEqual(table.heard(approve, language: "yy").map(\.language), ["yy", "en"])
        XCTAssertEqual(table.heard(approve, language: "en-GB").map(\.language), ["en"],
                       "English needs no read")
        XCTAssertNotNil(table.own(.stop, language: "xx"), "an everyday command does not wait")
    }

    func testNoNativeReadIsRecordedYet() {
        XCTAssertEqual(CommandPhrases.shipped.rows.filter { $0.value.nativeReadOn != nil }.map(\.key), [])
    }

    // MARK: - A script without spaces

    /// Made-up words, in a language that is no one's.
    private func madeUp(unspaced: Bool) -> VoiceCommandParser {
        VoiceCommandParser(language: "xx", table: madeUpTable(unspaced: unspaced)).named("Juno")
    }

    private func madeUpTable(unspaced: Bool) -> CommandPhrases {
        CommandPhrases(rows: ["xx": Row(isUnspaced: unspaced, questionLeadIns: ["hoq"], groups: [
            .stop: PhraseSet(phrases: ["zop"]),
            .interrupt: PhraseSet(phrases: ["zop"]),
            .goodbye: PhraseSet(phrases: ["vla", "gat"], around: ["mi", "mimo"], thanks: ["dan"],
                                ambiguous: ["gat"], questionWords: ["wer"]),
            .photo: PhraseSet(phrases: ["fot"]),
        ])])
    }

    func testWithoutSpacesPhrasesAreFoundByCharacter() {
        let parser = madeUp(unspaced: true)
        for text in ["zop", "zopnuri", "nurizop", "z op nuri"] { XCTAssertTrue(parser.isStop(text), text) }
        XCTAssertFalse(parser.isStop("nurizopnuri"), "not at an edge")
        for text in ["vla", "nurivla", "vlamimo", "vlamimomi", "gat", "danjuno"] {
            XCTAssertTrue(parser.isGoodbye(text), text)
        }
        XCTAssertTrue(parser.isPhoto("nurifotnuri"))
        XCTAssertEqual(parser.match(.goodbye, in: "vlanuri")?.demotedBy, .nonFinalClose)
        XCTAssertEqual(parser.match(.goodbye, in: "hoqvla")?.demotedBy, .interrogativeFrame)
        XCTAssertEqual(parser.match(.goodbye, in: "werigat")?.demotedBy, .questionAboutGoing)
        XCTAssertEqual(parser.match(.photo, in: "hoqnurifot")?.demotedBy, .interrogativeFrame)
        XCTAssertTrue(VoiceCommandParser.interrupts("nurizopnuri", language: "xx", wakePhrases: [],
                                                    table: madeUpTable(unspaced: true)))
    }

    func testWithSpacesTheSameWordsMustStandAlone() {
        let parser = madeUp(unspaced: false)
        for text in ["zop", "zop nuri"] { XCTAssertTrue(parser.isStop(text), text) }
        XCTAssertFalse(parser.isStop("zopnuri"))
        XCTAssertTrue(parser.isGoodbye("vla mimo mi"))
        XCTAssertNil(parser.match(.goodbye, in: "nurivla"))
        XCTAssertNil(parser.match(.photo, in: "nurifotnuri"))
        XCTAssertFalse(VoiceCommandParser.interrupts("nurizopnuri", language: "xx", wakePhrases: [],
                                                     table: madeUpTable(unspaced: false)))
    }
}
