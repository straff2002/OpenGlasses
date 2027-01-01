import XCTest
@testable import OpenGlasses

/// A Traditional Chinese phone gets Traditional prompts, and an on-device turn in another language
/// ends with a line, in that language, saying to answer in it.
///
/// Measured on Gemma 4 E2B on an iPhone with 14 Traditional Chinese questions, three times each:
/// under a mode's English prompt 27 of 42 replies were English; under the Simplified default 37 of
/// 42 were Simplified; a Traditional default that also said to answer in Traditional kept 42 of 42.
final class ChineseReplyLanguageTests: XCTestCase {

    /// Characters that exist only in Simplified Chinese; none belongs in a Traditional prompt.
    private let simplifiedOnly = Array("这们个说时会么为来对发过还没让点动种样应经问题学实现开关长门间车话语认识读写节体记议饭质营养练习绍观览艺术画华历区场买卖价钱选择适运帮务员报单户录诊疗药医两从进远边离号铁备确尔设计线网页视频软爱广达带无与听见觉头盖际")

    // MARK: - Which Chinese

    func testTheScriptFollowsTheAppsChinese() {
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hant-TW", regionCode: "TW"), .traditionalTaiwan)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-TW", regionCode: nil), .traditionalTaiwan)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hant", regionCode: "TW"), .traditionalTaiwan)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hant-HK", regionCode: "HK"), .traditional)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh_HK", regionCode: nil), .traditional)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hant", regionCode: "MO"), .traditional)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hans-CN", regionCode: "CN"), .simplified)
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hans-SG", regionCode: "SG"), .simplified)
        // A Simplified app in Taiwan stays Simplified: the script was chosen.
        XCTAssertEqual(Config.chineseScript(languageIdentifier: "zh-Hans", regionCode: "TW"), .simplified)
    }

    // MARK: - The Traditional prompts

    func testATraditionalPhoneGetsTraditionalPrompts() {
        let simplified = Config.builtInPresets(languageCode: "zh", chineseScript: .simplified)
        for script in [Config.ChineseScript.traditionalTaiwan, .traditional] {
            let traditional = Config.builtInPresets(languageCode: "zh", chineseScript: script)
            XCTAssertEqual(traditional.map(\.id), simplified.map(\.id), "the same presets, in the same order")
            for preset in Config.traditionalChineseBuiltInPresets(taiwan: script == .traditionalTaiwan) {
                let shipped = try? XCTUnwrap(traditional.first { $0.id == preset.id })
                XCTAssertEqual(shipped?.prompt, preset.prompt, preset.id)
                let leftovers = preset.prompt.filter { simplifiedOnly.contains($0) }
                XCTAssertTrue(leftovers.isEmpty, "\(preset.id) has Simplified characters: \(leftovers)")
                XCTAssertTrue(preset.prompt.contains("一律用繁體中文回覆"), "\(preset.id) says to answer in Traditional")
                XCTAssertEqual(preset.prompt.contains("台灣"), script == .traditionalTaiwan, preset.id)
            }
        }
        let museum = Config.builtInPresets(languageCode: "zh", chineseScript: .traditionalTaiwan)
            .first { $0.id == "preset-museum-guide" }
        XCTAssertNotNil(museum, "a mode's preset is still there, in English")
    }

    func testTheTraditionalOpeningNamesTheDevice() {
        let phone = Config.traditionalChineseBuiltInPresets(device: .phone)
        XCTAssertTrue(phone[0].prompt.hasPrefix("你是 Avenkin，一個在使用者的手機上執行的語音助理。"), phone[0].prompt)
        XCTAssertTrue(Config.traditionalChineseBuiltInPresets(device: .glasses)[0].prompt.contains("智慧眼鏡上"))
        XCTAssertTrue(Config.traditionalChineseBuiltInPresets(device: .watch)[0].prompt.contains("使用者的手錶上"))
        for preset in phone {
            XCTAssertFalse(preset.prompt.contains("眼鏡"), "\(preset.id) speaks of glasses on a phone")
            XCTAssertFalse(preset.prompt.contains("Ray-Ban"), "\(preset.id) names a vendor")
        }
    }

    // MARK: - The turn's own line

    func testATurnInAnotherLanguageGetsItsOwnLine() {
        let taiwan = Config.ChineseScript.traditionalTaiwan
        XCTAssertEqual(TurnReplyLanguage.line(for: "印象派和後印象派有什麼不同？", clause: .followUser, appChineseScript: taiwan),
                       "請一律用繁體中文回覆，使用台灣慣用的說法。")
        XCTAssertEqual(TurnReplyLanguage.line(for: "请帮我记一下明天开会", clause: .followUser, appChineseScript: taiwan),
                       "请一律用简体中文回复。")
        // Traditional spoken in a Simplified app is answered in Traditional, without Taiwan's wording.
        XCTAssertEqual(TurnReplyLanguage.line(for: "一碗白飯大概有多少熱量？", clause: .followUser, appChineseScript: .simplified),
                       "請一律用繁體中文回覆。")
        XCTAssertEqual(TurnReplyLanguage.line(for: "これは何ですか", clause: .followUser, appChineseScript: taiwan),
                       "日本語で答えてください。")
        XCTAssertEqual(TurnReplyLanguage.line(for: "오늘 날씨 어때요?", clause: .followUser, appChineseScript: taiwan),
                       "한국어로 답하세요.")
        XCTAssertEqual(TurnReplyLanguage.line(for: "Hola, ¿qué tal el tiempo hoy?", clause: .followUser, appChineseScript: taiwan),
                       "Responde en español.")
        XCTAssertEqual(TurnReplyLanguage.line(for: "מה מזג האוויר היום?", clause: .followUser, appChineseScript: taiwan),
                       "יש לענות בעברית.")
        XCTAssertEqual(TurnReplyLanguage.line(for: "Jaké bude zítra počasí?", clause: .followUser, appChineseScript: taiwan),
                       "Odpovídej česky.")
        XCTAssertEqual(TurnReplyLanguage.line(for: "कल मौसम कैसा रहेगा?", clause: .followUser, appChineseScript: taiwan),
                       "हिन्दी में जवाब दें।")
    }

    func testAShortHebrewTurnIsReadAndAVoiceWithoutHebrewAddsNoLine() {
        let taiwan = Config.ChineseScript.traditionalTaiwan
        XCTAssertEqual(TurnReplyLanguage.line(for: "מה זה?", clause: .followUser, appChineseScript: taiwan),
                       "יש לענות בעברית.")
        XCTAssertNil(TurnReplyLanguage.line(for: "כן", clause: .followUser, appChineseScript: taiwan), "two letters")
        let withoutHebrew = ReplyLanguagePolicy.Clause.limited(speaks: ["en", "zh"], fallback: "en")
        XCTAssertNil(TurnReplyLanguage.line(for: "מה מזג האוויר היום?", clause: withoutHebrew, appChineseScript: taiwan))
    }

    /// The recogniser reads Malay as Indonesian, so the wearer's languages decide.
    func testMalayIsAnsweredInMalayAndIndonesianInIndonesian() {
        func line(_ languages: [String]) -> String? {
            TurnReplyLanguage.line(for: "bagaimana cuaca esok di sini", clause: .followUser,
                                   appChineseScript: .simplified, preferredLanguages: languages)
        }
        XCTAssertEqual(line(["ms-MY", "en-MY"]), TurnReplyLanguage.sentences["ms"])
        XCTAssertEqual(line(["id-ID"]), TurnReplyLanguage.sentences["id"])
        XCTAssertEqual(line(["en-NZ"]), TurnReplyLanguage.sentences["id"])
        XCTAssertEqual(RecognisedLanguage.settled("id", preferred: ["ms-MY", "id-ID"]), "id", "both are used")
        XCTAssertEqual(RecognisedLanguage.settled("sv", preferred: ["ms-MY"]), "sv")
    }

    func testEnglishAndUnclearTurnsLeaveThePromptAlone() {
        for turn in ["What is the weather today?", "hello", "the drier looked wet", "where's the fuse", "ok", "好", "", "   "] {
            XCTAssertNil(TurnReplyLanguage.line(for: turn, clause: .followUser, appChineseScript: .traditionalTaiwan), turn)
        }
    }

    func testAVoiceThatCannotSayItAddsNoLine() {
        let englishOnly = ReplyLanguagePolicy.Clause.limited(speaks: ["en"], fallback: "en")
        XCTAssertNil(TurnReplyLanguage.line(for: "番茄炒蛋要怎麼做？", clause: englishOnly, appChineseScript: .traditionalTaiwan))
        let withChinese = ReplyLanguagePolicy.Clause.limited(speaks: ["en", "zh"], fallback: "en")
        XCTAssertNotNil(TurnReplyLanguage.line(for: "番茄炒蛋要怎麼做？", clause: withChinese, appChineseScript: .traditionalTaiwan))
    }

    func testEveryLineIsWrittenInItsOwnLanguage() {
        XCTAssertEqual(Set(TurnReplyLanguage.sentences.keys),
                       ["ja", "ko", "es", "fr", "de", "it", "pt", "nl", "ru", "uk", "pl", "hu", "ar", "ur", "he", "cs", "hi",
                        "sv", "da", "nb", "fi", "th", "id", "ms", "mi"])
        for (code, sentence) in TurnReplyLanguage.sentences {
            let detected = TurnReplyLanguage.detect(sentence + " " + sentence, appChineseScript: .simplified,
                                                    preferredLanguages: [code])
            XCTAssertEqual(detected.map(TurnReplyLanguage.code(of:)), code, sentence)
        }
    }

    /// The line ends the prompt a downloaded model is given, after the speaker line.
    @MainActor
    func testTheOnDevicePromptEndsWithTheLine() async {
        let clause = ReplyLanguagePolicy.clause(for: ReplyLanguagePolicy.directModeVoice())
        let turn = "番茄炒蛋要怎麼做？"
        let prompt = await LLMService.leanOnDevicePrompt(locationContext: nil, memoryContext: nil, hasImage: false,
                                                         turn: turn, localModelID: "mlx-community/gemma-4-e2b-it-4bit")
        if let line = TurnReplyLanguage.line(for: turn, clause: clause) {
            XCTAssertTrue(prompt.hasSuffix("\n\n" + line), String(prompt.suffix(200)))
        }
        let english = await LLMService.leanOnDevicePrompt(locationContext: nil, memoryContext: nil, hasImage: false,
                                                          turn: "How do I scramble eggs?",
                                                          localModelID: "mlx-community/gemma-4-e2b-it-4bit")
        XCTAssertTrue(english.hasSuffix("that is your own name."), String(english.suffix(200)))
    }
}
