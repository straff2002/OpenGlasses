import XCTest
@testable import OpenGlasses

/// Te reo Māori names and words handed to a voice as sounds, and everything else left alone.
///
/// These hold what the rules do. Whether a voice then says a word well is for a fluent speaker.
final class MaoriPronunciationTests: XCTestCase {

    private func respelled(_ text: String, app: String = "en") -> String {
        MaoriPronunciation.spokenForm(of: text, style: .respelled, appLanguage: app)
    }

    private func ipa(_ text: String) -> [String] {
        MaoriPronunciation.englishReplyWords(in: text, appLanguage: "en").map(\.ipa)
    }

    private func macrons(_ text: String) -> String {
        MaoriPronunciation.spokenForm(of: text, style: .macrons, appLanguage: "en")
    }

    // MARK: - Māori words

    func testOnlyTheLettersEnglishMisreadsChange() {
        for (word, spoken) in [
            ("Whangārei", "Fangāray"), ("Tāmaki Makaurau", "Tāmaki Makōrō"), ("Taupō", "Tōpō"),
            ("Ngāti Whātua", "Nāti Fātua"), ("whānau", "fānō"), ("Ngāi Tahu", "Nigh Tahu"),
            ("Whakatāne", "Fakatānay"), ("Ōhope", "Ōhopay"), ("Te Puke", "Teh Poo-kay"), ("takahē", "takahay"),
            ("marae", "ma-rye"), ("Haere mai", "Haeray migh"), ("Paraparaumu", "Paraparōmu"), ("Rotoiti", "Roto-iti"),
            ("Hemi", "Hemi"), ("Kia ora", "Kia ora"), ("Rotorua", "Rotorua"), ("Māori", "Māori"),
            ("Tongariro", "Tongariro"), ("Aotearoa", "Aotearoa"), ("Kāinga Ora", "Kāinga Ora"),
        ] {
            XCTAssertEqual(respelled(word), spoken)
        }
    }

    func testAMissingMacronMakesNoDifference() {
        for (with, without) in [("Whangārei", "Whangarei"), ("Taupō", "Taupo"), ("whānau", "whanau"),
                                ("Ngāti Whātua", "Ngati Whatua"), ("Tāmaki Makaurau", "Tamaki Makaurau"),
                                ("Māori", "Maori"), ("Ōtautahi", "Otautahi"), ("kōrero", "korero"),
                                ("Ngāi Tahu", "Ngai Tahu"), ("Paekākāriki", "Paekakariki")] {
            XCTAssertEqual(ipa(without), ipa(with), without)
            XCTAssertEqual(respelled(without), respelled(with), without)
            XCTAssertEqual(macrons(without), with)
        }
    }

    func testAMacronTypedAsASeparateMarkAndDoubledVowelsAreTheSameWord() {
        XCTAssertEqual(respelled("Taupo\u{0304} is calm."), "Tōpō is calm.")
        XCTAssertEqual(respelled("the whaanau"), respelled("the whānau"))
        XCTAssertEqual(macrons("Maaori and Ngaati Whaatua"), "Māori and Ngāti Whātua")
    }

    func testSoundsAsIPA() {
        XCTAssertEqual(ipa("Whangārei"), ["fʌˈŋɑːɹeɪ"])
        XCTAssertEqual(ipa("Taupō"), ["ˈtəʊpɔː"])
        XCTAssertEqual(ipa("Kaikōura"), ["kaɪˈkɔːuɹʌ"])
        XCTAssertEqual(ipa("Ngāti Porou"), ["ˈŋɑːti", "ˈpɔɹəʊ"])
        XCTAssertEqual(ipa("Te Anau"), ["tɛ", "ˈʌnəʊ"])
        XCTAssertEqual(ipa("Aotearoa"), ["aʊtɛʌˈɹɔʌ"])
    }

    func testWhanganuiIsSaidWithW() {
        XCTAssertEqual(ipa("Whanganui"), ["ˈwʌŋʌnui"])
        XCTAssertEqual(macrons("Whanganui"), "Whanganui")
        XCTAssertEqual(respelled("Whanganui"), "Wanganui")
    }

    func testWordsNotInTheListAreKnownByTheirMacronOrHowTheyStart() {
        XCTAssertEqual(ipa("the tāniko border").count, 1)
        XCTAssertEqual(ipa("Whakapara and Whangamomona").count, 2)
        XCTAssertEqual(ipa("from Ngāti Tamaterā and Ngati Haua").count, 4)
    }

    func testSmallWordsInsideAName() {
        XCTAssertEqual(ipa("Te Whanganui-a-Tara"), ["tɛ", "fʌŋʌˈnui", "ʌ", "ˈtʌɹʌ"])
        XCTAssertEqual(respelled("Te Papa"), "Teh Papa")
        XCTAssertEqual(respelled("Ask te whānau."), "Ask teh fānō.")
        XCTAssertEqual(respelled("the Taupo-Napier road"), "the Tōpō-Napier road")
        XCTAssertEqual(respelled("the Taupo-to-Rotorua road"), "the Tōpō-to-Rotorua road")
    }

    func testPossessivesAndPlurals() {
        XCTAssertEqual(respelled("Taupō's lake and Hemi’s boat"), "Tōpō's lake and Hemi’s boat")
        XCTAssertEqual(ipa("Taupō's lake"), ["ˈtəʊpɔːz"])
        XCTAssertEqual(ipa("both maraes"), ["ˈmʌɹaɪz"])
    }

    // MARK: - Everything else

    func testEnglishComesBackByteForByte() {
        for text in [
            "I hope we are here to take more home, and then we make a pie.",
            "Mere minutes later, hone the blade. Tame the mane, Pita. Kia makes cars; Maui is in Hawaii.",
            "Here, take one more; ten were there. Who ate the whole tuna? Note the rate.",
            "We hear the tone. Whole wheat, white, while, where, whose, whoopee.",
            "Manu and Kai met Ana. The kiwi, the mana and the pipi.",
            "Hone your skills, then rate the hike. Tui flies there; Hui is a surname.",
            "Porous rock holds water. Iris sees the hemis.",
            "  Two  spaces,\ttabs\nand “quotes” — café, naïve, e\u{0301}.  ",
            "Tōkyō and Ōsaka and Kōbe.", "taupo_1 taupo2 @taupo #taupo", "", " ",
        ] {
            for style in [MaoriPronunciation.Style.respelled, .slashedIPA, .quotedIPA, .macrons] {
                let spoken = MaoriPronunciation.spokenForm(of: text, style: style, appLanguage: "en")
                XCTAssertEqual(Array(spoken.utf8), Array(text.utf8), text)
            }
            XCTAssertTrue(ipa(text).isEmpty, text)
        }
    }

    func testOnlyTheMaoriWordsInAnEnglishSentenceChange() {
        XCTAssertEqual(respelled("Kia ora! It's 18 degrees in Whangarei, and more rain is on the way to Taupo."),
                       "Kia ora! It's 18 degrees in Fangāray, and more rain is on the way to Tōpō.")
    }

    func testNamesNeedTheirCapital() {
        XCTAssertEqual(ipa("Hemi met Kahu by the hemi engine").count, 1)
        XCTAssertEqual(ipa("the hui tomorrow").count, 1)
        XCTAssertTrue(ipa("Fly with Tui.").isEmpty)
    }

    func testRepliesInOtherLanguagesAreLeftAlone() {
        let spanish = "Mañana el tren sale de Rotorua a las nueve y llega a la ciudad por la tarde."
        XCTAssertEqual(respelled(spanish), spanish)
        XCTAssertEqual(respelled("Kia ora", app: "es"), "Kia ora")
        XCTAssertEqual(respelled("Qu'est-ce qu'il y a aujourd'hui à la maison ?"),
                       "Qu'est-ce qu'il y a aujourd'hui à la maison ?")
    }

    // MARK: - What each voice is handed

    func testEachVoiceGetsTheFormItTakes() {
        let text = "Drive to Taupo."
        func said(_ engine: TTSEngine) -> String {
            MaoriPronunciation.spokenForm(of: text, for: engine, appLanguage: "en")
        }
        XCTAssertEqual(said(.murf), "Drive to \"/ˈtəʊpɔː/\".")
        XCTAssertEqual(said(.inworld), "Drive to /ˈtəʊpɔː/.")
        XCTAssertEqual(said(.xai), "Drive to /ˈtəʊpɔː/.")
        XCTAssertEqual(said(.openAI), "Drive to Taupō.")
        for engine in [TTSEngine.system, .elevenLabs, .gemini, .neutts, .kokoro] {
            XCTAssertEqual(said(engine), "Drive to Tōpō.", engine.rawValue)
        }
    }

    /// A phrase is marked a word at a time: Inworld refuses several words between one pair of
    /// slashes, and a long text is cut at spaces.
    func testIPANeverHasASpaceInIt() {
        let spoken = MaoriPronunciation.spokenForm(of: "Tamaki Makaurau", style: .slashedIPA)
        XCTAssertEqual(spoken, "/ˈtɑːmʌki/ /mʌˈkəʊɹəʊ/")
    }

    func testEveryListedWordIsKnownAndKeepsItsSpelling() {
        let listed = [MaoriWordList.words, MaoriWordList.lowercaseWords, MaoriWordList.names]
            .flatMap { $0.split(separator: " ").map(String.init) } + MaoriWordList.phrases
        for entry in listed {
            let word = entry.replacingOccurrences(of: "·", with: "")
            XCTAssertEqual(ipa(word).count, word.split(whereSeparator: { " -".contains($0) }).count, word)
            XCTAssertEqual(macrons(word), word, "its own spelling, macrons included")
            let spoken = respelled(word).lowercased()
            XCTAssertFalse(spoken.contains("wh") || spoken.contains("·"), spoken)
            XCTAssertFalse(spoken.split(separator: " ").contains { $0.hasPrefix("ng") }, spoken)
        }
    }

    func testAnIOSVoiceOfAnotherLanguageGetsTheWrittenText() {
        let text = "Kia ora from Taupo."
        XCTAssertEqual(TextToSpeechService.systemVoiceText(text, voiceLanguage: "en-NZ"), "Kia ora from Tōpō.")
        XCTAssertEqual(TextToSpeechService.systemVoiceText(text, voiceLanguage: nil), "Kia ora from Tōpō.")
        XCTAssertEqual(TextToSpeechService.systemVoiceText(text, voiceLanguage: "fr-FR"), text)
    }

    /// The written reply goes to the transcript and the lens through the symbol rules' entry point;
    /// the Māori forms are made only where a voice's request is.
    func testTheSharedSpokenFormKeepsTheWrittenSpelling() {
        XCTAssertEqual(SpokenSymbolExpander.spokenForm(of: "Kia ora from Taupō."), "Kia ora from Taupō.")
    }
}
