import XCTest
@testable import OpenGlasses

/// The spoken commands that start and stop one feature, in each language of the phrase table
/// (Plan OV P5): captions, live hints and talk-through. Each is a command only as everything that was said, bar the words a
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
        Speech(language: "pt-PT", on: ["Liga as legendas", "está bem, mostra as legendas por favor"],
               off: ["desliga as legendas", "esconde as legendas, se faz favor"],
               neither: ["como ligo as legendas", "o filme tem legendas"]),
        Speech(language: "nl-BE", on: ["Zet de ondertiteling aan.", "Oké, ondertiteling aan alsjeblieft"],
               off: ["zet de ondertitels uit", "stop de ondertiteling maar"],
               neither: ["hoe zet ik de ondertiteling aan", "zoek een film met ondertiteling",
                         "zet de ondertiteling aan op de televisie"]),
        Speech(language: "hu-HU", on: ["Kapcsold be a feliratokat!", "jó, kapcsold be a feliratot, kérlek"],
               off: ["kapcsold ki a feliratokat", "feliratok ki, kérlek"],
               neither: ["hogyan kapcsolom be a feliratokat", "mit ír a felirat", "felirat"]),
        Speech(language: "de-DE", on: ["Okay, Untertitel an, bitte", "Jetzt schalte bitte die Untertitel ein",
                                       "Live-Untertitel einschalten, danke"],
               off: ["So, Untertitel aus", "Gut, mach die Untertitel aus, danke", "Bitte die Live-Untertitel ausschalten"],
               neither: ["Wie schalte ich die Untertitel ein?", "Gibt es den Film mit Untertiteln?", "Untertitel",
                         "Schalte die Untertitel am Fernseher ein", "Warum gehen die Untertitel aus?",
                         "Untertitel aus dem Film übersetzen"]),
        Speech(language: "pl-PL", on: ["Włącz napisy.", "Dobra, pokaż napisy, proszę", "możesz włączyć napisy"],
               off: ["wyłącz napisy", "no to ukryj napisy, dzięki", "możesz już wyłączyć napisy"],
               neither: ["jak włączyć napisy", "czy włączyć napisy", "znajdź film z napisami", "napisy",
                         "włącz napisy w telewizorze", "dlaczego napisy znikają", "ten film jest bez napisów"]),
        Speech(language: "mi-NZ", on: ["Tīmata ngā kupu hauraro.", "Ka pai, whakaaturia ngā kupu hauraro, tēnā koa"],
               off: ["whakawetohia ngā kupu hauraro", "kāti ngā kupu hauraro, ngā mihi"],
               neither: ["me pēhea te whakakā i ngā kupu hauraro", "rapua he kiriata whai kupu hauraro", "ngā kupu hauraro"]),
        Speech(language: "cs-CZ", on: ["Zapni titulky.", "Dobře, ukaž titulky, prosím"],
               off: ["vypni titulky", "tak skryj titulky, děkuju"],
               neither: ["jak zapnu titulky", "najdi film s titulky", "titulky", "zapni titulky v televizi"]),
        Speech(language: "sv-SE", on: ["starta textning", "okej sätt på textningen tack", "visa undertexter"],
               off: ["stäng av textningen", "dölj undertexterna tack"],
               neither: ["hur stänger man av textningen på teven", "jag gillar filmer med textning",
                         "starta textningen på teven i vardagsrummet", "textningen var väldigt dålig",
                         "kan du skicka ett sms till mamma"]),
        Speech(language: "da-DK", on: ["slå undertekster til", "okay tænd for underteksterne tak", "vis undertekster"],
               off: ["slå underteksterne fra", "stop underteksterne nu"],
               neither: ["hvordan slår jeg undertekster til", "filmen har danske undertekster",
                         "kan man få undertekster på fjernsynet", "jeg kan ikke lide undertekster",
                         "undertekster til filmen driller"]),
        Speech(language: "nb-NO", on: ["slå på teksting", "okei kan du skru på tekstingen", "start tekstingen takk"],
               off: ["slå av teksting", "stopp tekstingen nå"],
               neither: ["hvordan slår jeg på teksting", "filmen har norsk teksting", "jeg liker ikke teksting på tv",
                         "kan du slå av lyset", "hva er teksting"]),
        Speech(language: "fi-FI", on: ["tekstitys päälle", "ok laita tekstitys päälle kiitos", "näytä tekstitys"],
               off: ["tekstitys pois", "sammuta tekstitys nyt"],
               neither: ["miten laitan tekstityksen päälle", "onko elokuvassa tekstitys",
                         "laita tekstitys päälle televisiosta", "käännä tekstitys suomeksi",
                         "en näe tekstitystä kunnolla"]),
        Speech(language: "th-TH", on: ["เปิดคำบรรยายหน่อย", "โอเคเปิดคำบรรยายสดครับ", "ช่วยขึ้นซับให้หน่อย"],
               off: ["ปิดคำบรรยายได้เลย", "ช่วยหยุดคำบรรยายที"],
               neither: ["เปิดคำบรรยายยังไง", "ทีวีเปิดคำบรรยายอยู่หรือเปล่า", "ฉันไม่ชอบอ่านคำบรรยายตอนดูหนัง",
                         "คำบรรยายใต้ภาพเขียนว่าอะไร", "ช่วยปิดไฟหน่อย"]),
        Speech(language: "id-ID", on: ["nyalakan teks langsung", "oke tampilkan subtitle dong",
                                      "tolong aktifkan teks langsung"],
               off: ["matikan teks langsung", "sembunyikan subtitle ya"],
               neither: ["bagaimana cara menyalakan teks langsung", "subtitle film ini jelek sekali",
                         "kenapa teks langsungnya mati", "kirim teks ke ibu",
                         "aku mau nyalakan teks langsung nanti malam"]),
        Speech(language: "ms-MY", on: ["hidupkan kapsyen", "okey pasang sari kata", "tolong buka kapsyen langsung"],
               off: ["matikan kapsyen", "tutup sari kata tolong"],
               neither: ["macam mana nak hidupkan kapsyen", "kapsyen gambar itu kelakar", "tolong buka pintu",
                         "saya suka tengok filem dengan sari kata", "matikan lampu dapur"]),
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
        Speech(language: "hi-IN", on: ["कैप्शन ऑन करो", "ठीक है, सबटाइटल लगाओ प्लीज़"],
               off: ["कैप्शन बंद करें", "अच्छा कैप्शन बंद कर दो"],
               neither: ["कैप्शन कैसे ऑन करूँ", "इस तस्वीर का कैप्शन लिखो", "कैप्शन"]),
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
        Speech(language: "zh-HK", on: ["開字幕", "唔該幫我開字幕吖", "好，顯示字幕，唔該"], off: ["熄咗字幕", "咁閂咗字幕啦"],
               neither: ["點樣開字幕", "搵套有字幕嘅戲", "字幕開咗", "字幕"]),
    ]

    /// A row with a sheet has captions, and sentences here.
    func testEveryLanguageWithASheetIsHere() {
        let own = CommandPhrases.shipped.rows.filter { $0.key != "en" && $0.value.groups[.stop] != nil }
        XCTAssertEqual(Set(own.keys), Set(Self.speech.map {
            CommandPhrases.writesCantonese($0.language) ? CommandPhrases.cantoneseRow : CommandPhrases.languageCode($0.language)
        }))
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

    // MARK: - Live hints and talk-through

    private func hints(_ text: String, _ language: String,
                       in table: CommandPhrases = .shipped) -> LiveHintsVoiceCommand? {
        LiveHintsVoiceCommand.parse(text, language: language, table: table)
    }

    private func talkThrough(_ text: String, _ language: String) -> TalkThroughVoiceCommand? {
        TalkThroughVoiceCommand.parse(text, language: language)
    }

    /// What the two listened for before the table held it.
    func testTheEnglishHintAndTalkThroughPhrasesAreTheOnesThereWere() {
        let were: [Group: [String]] = [
            .hintsStart: ["start live hints", "start hints", "start the hints", "turn on live hints",
                          "turn live hints on", "live hints on", "hint me in this meeting", "start hinting"],
            .hintsStop: ["stop hints", "stop live hints", "stop the hints", "turn off live hints",
                         "turn live hints off", "live hints off", "end live hints", "stop hinting"],
            .hintsShow: ["show hints", "show the hints", "show hints again", "show the hint", "show me the hint",
                         "show the hint again", "show me the hints", "bring the hints back"],
            .hintsAbout: ["hint me about …", "give me hints about …", "hint me on …"],
            .talkThroughStart: ["talk me through it", "talk me through this", "talk me through the job",
                                "talk me through the procedure", "talk me through", "talk me through this job"],
            .talkThroughStop: ["stop talking me through", "stop talking me through it", "stop talking me through this",
                               "stop the talk through", "stop talk through", "stop talking me through the job"],
            .talkThroughJustGo: ["just go", "just go ahead", "just keep going", "just move me on"],
        ]
        let english = CommandPhrases.shipped.rows["en"]
        for (group, phrases) in were { XCTAssertEqual(english?.groups[group]?.phrases, phrases, group.name) }
        for language in recognisers {
            XCTAssertEqual(hints("Okay, so, start live hints please.", language), .start, language)
            XCTAssertEqual(hints("um, yeah, stop hints!", language), .stop, language)
            XCTAssertEqual(hints("show me the hint", language), .show, language)
            XCTAssertEqual(talkThrough("okay, talk me through this please", language), .start, language)
            XCTAssertEqual(talkThrough("Stop the talk-through.", language), .stop, language)
            XCTAssertEqual(talkThrough("so just go", language), .justGo, language)
            // Talk-through never allowed these before it in English.
            for text in ["yeah just go", "yep, talk me through it", "please just go"] {
                XCTAssertNil(talkThrough(text, "en-US"), text)
                XCTAssertNil(talkThrough(text, language), "\(language): \(text)")
            }
        }
    }

    func testAnEnglishKeywordIsWhatItWas() {
        for language in recognisers {
            for (text, keyword) in [("Hint me about the Tecumseh compressor.", "Tecumseh compressor"),
                                    ("hey, hint me about warranty please", "warranty"),
                                    ("give me hints about R-410A", "R-410A"),
                                    ("Hint me on O\u{2019}Brien, please", "O'Brien"),
                                    ("hint me about one two three four five", "one two three four five")] {
                XCTAssertEqual(hints(text, language), .addKeyword(keyword), "\(language): \(text)")
            }
            for text in ["hint me about", "hint me about the", "hint me about please", "hint me", "about warranty",
                         "can you hint me about warranty", "hint me about one two three four five six"] {
                XCTAssertNil(hints(text, language), "\(language): \(text)")
            }
        }
    }

    private struct HintSpeech {
        let language: String
        let start, stop, show: String
        /// What asks for hints about something, and the word it names.
        let about: [String: String]
        let guide, stopGuiding, justGo: String
        let neither: [String]
    }

    private static let hintSpeech: [HintSpeech] = [
        HintSpeech(language: "es-MX", start: "Bueno, activa las pistas en vivo.", stop: "quita las pistas, por favor",
                   show: "muéstrame la pista otra vez",
                   about: ["Dame pistas sobre la garantía, por favor": "garantía", "dame pistas sobre Tecumseh": "Tecumseh"],
                   guide: "guíame paso a paso", stopGuiding: "deja de guiarme", justGo: "avanza sin preguntar",
                   neither: ["cómo activo las pistas", "dame pistas", "sigue", "siguiente", "guíame a la farmacia"]),
        HintSpeech(language: "fr-CA", start: "Active les indices en direct.", stop: "arrête les indices, merci",
                   show: "remontre-moi l\u{2019}indice",
                   about: ["Donne-moi des indices sur la garantie": "garantie",
                           "donne-moi des indices sur l\u{2019}Assurance s\u{2019}il te plaît": "Assurance"],
                   guide: "Ok, guide-moi étape par étape", stopGuiding: "arrête de me guider",
                   justGo: "avance sans demander",
                   neither: ["comment on active les indices", "donne-moi des indices sur", "continue", "suivant",
                             "guide-moi vers la gare"]),
        HintSpeech(language: "it-IT", start: "attiva i suggerimenti dal vivo", stop: "ferma i suggerimenti",
                   show: "mostrami di nuovo il suggerimento",
                   about: ["dammi suggerimenti sulla garanzia": "garanzia",
                           "Dammi suggerimenti sull\u{2019}Assicurazione, grazie": "Assicurazione"],
                   guide: "guidami passo passo", stopGuiding: "smetti di guidarmi", justGo: "vai avanti senza chiedere",
                   neither: ["come si attivano i suggerimenti", "vai avanti", "avanti", "guidami alla stazione"]),
        HintSpeech(language: "pt-BR", start: "liga as dicas ao vivo", stop: "Chega de dicas.",
                   show: "mostra a dica de novo",
                   about: ["me dá dicas sobre a garantia, por favor": "garantia", "fica atento à palavra Tecumseh": "Tecumseh"],
                   guide: "me guia passo a passo", stopGuiding: "para de me guiar", justGo: "avança sem perguntar",
                   neither: ["como eu ligo as dicas", "me dá dicas", "continua", "próximo", "me guia até a farmácia"]),
        HintSpeech(language: "pt-PT", start: "dá-me dicas nesta reunião", stop: "desliga as dicas",
                   show: "mostra a dica outra vez",
                   about: ["dá-me dicas sobre a garantia, por favor": "garantia"],
                   guide: "guia-me passo a passo", stopGuiding: "para de me guiar", justGo: "continua sem perguntar",
                   neither: ["como ligo as dicas", "seguinte", "guia-me até à farmácia"]),
        HintSpeech(language: "nl-BE", start: "Oké, zet live hints aan alsjeblieft", stop: "zet de hints uit",
                   show: "laat de hint nog eens zien",
                   about: ["geef me hints over de garantie": "garantie", "Let op het woord Tecumseh, alsjeblieft": "Tecumseh"],
                   guide: "begeleid me erdoorheen", stopGuiding: "stop met begeleiden", justGo: "ga door zonder te vragen",
                   neither: ["hoe zet ik live hints aan", "ga door", "ga verder", "volgende", "begeleid me naar huis"]),
        HintSpeech(language: "hu-HU", start: "Kapcsold be az élő tippeket!", stop: "kapcsold ki a tippeket, kérlek",
                   show: "mutasd meg újra a tippet",
                   about: ["Figyelj erre a szóra: garancia": "garancia", "adj tippeket erről: Tecumseh kompresszor": "Tecumseh kompresszor"],
                   guide: "vezess végig rajta", stopGuiding: "hagyd abba a végigvezetést",
                   justGo: "lépj tovább kérdezés nélkül",
                   neither: ["hogyan kapcsolom be az élő tippeket", "folytasd", "tovább", "tippek"]),
        HintSpeech(language: "de-DE", start: "Live-Hinweise starten, bitte", stop: "Okay, schalte die Hinweise aus, bitte",
                   show: "zeig den Hinweis noch mal",
                   about: ["Achte auf das Wort Garantie, bitte": "Garantie", "gib mir Hinweise zur Garantie": "Garantie",
                           "gib mir Hinweise zu Tecumseh": "Tecumseh"],
                   guide: "Gut, dann führ mich Schritt für Schritt durch", stopGuiding: "hör auf, mich anzuleiten",
                   justGo: "mach weiter, ohne zu fragen",
                   neither: ["Was sind Live-Hinweise?", "Zeig mir die Hinweise an der Tür", "achte auf das Wort",
                             "mach weiter", "weiter", "Führ mich durch die Altstadt", "Wo finde ich die Anleitung?"]),
        HintSpeech(language: "pl-PL", start: "Włącz podpowiedzi na żywo", stop: "dobra, wyłącz podpowiedzi, proszę",
                   show: "pokaż podpowiedź jeszcze raz",
                   about: ["Uważaj na słowo gwarancja, proszę": "gwarancja",
                           "podpowiadaj mi na hasło Tecumseh": "Tecumseh"],
                   guide: "Dobrze, poprowadź mnie krok po kroku", stopGuiding: "przestań mnie prowadzić",
                   justGo: "idź dalej bez pytania",
                   neither: ["jak włączyć podpowiedzi", "uważaj na słowo", "kontynuuj", "dalej",
                             "poprowadź mnie na dworzec", "podpowiedz mi, co ugotować"]),
        HintSpeech(language: "mi-NZ", start: "Tīmata ngā tīwhiri mataora", stop: "ka pai, whakamutua ngā tīwhiri, tēnā koa",
                   show: "whakaaturia anō ngā tīwhiri",
                   about: ["Homai he tīwhiri mō te pūtea, tēnā koa": "pūtea", "whakarongo mō te kupu Tecumseh": "Tecumseh"],
                   guide: "Ka pai, ārahina au i ia tūāoma", stopGuiding: "kāti te ārahi i a au",
                   justGo: "haere tonu kaua e pātai",
                   neither: ["me pēhea te whakakā i ngā tīwhiri", "whakarongo mō te kupu", "haere tonu", "panuku",
                             "ārahina au ki te tāone"]),
        HintSpeech(language: "cs-CZ", start: "Zapni živé nápovědy", stop: "tak vypni nápovědy, prosím",
                   show: "ukaž nápovědu znovu",
                   about: ["Sleduj slovo záruka, prosím": "záruka", "napovídej mi na slovo Tecumseh": "Tecumseh"],
                   guide: "Dobře, proveď mě postupem krok za krokem", stopGuiding: "přestaň mě provádět",
                   justGo: "pokračuj bez ptaní",
                   neither: ["jak zapnu nápovědy", "sleduj slovo", "pokračuj", "další", "proveď mě městem"]),
        HintSpeech(language: "sv-SE", start: "starta livetips", stop: "stäng av livetips",
                   show: "visa tipset igen",
                   about: ["lyssna efter ordet garanti": "garanti",
                           "bevaka ordet budget tack": "budget"],
                   guide: "vägled mig genom det här", stopGuiding: "sluta vägleda mig",
                   justGo: "fortsätt utan att fråga",
                   neither: ["har du några tips på en bra restaurang", "jag fick ett bra tips av grannen",
                             "sluta ge mig dåliga råd om aktier", "visa mig vägen till stationen",
                             "vi måste starta bilen nu"]),
        HintSpeech(language: "da-DK", start: "slå livetip til", stop: "slå livetip fra",
                   show: "vis tippet igen",
                   about: ["giv mig tip om garantien": "garantien",
                           "hold øje med ordet kølemiddel": "kølemiddel"],
                   guide: "guid mig igennem det", stopGuiding: "stop guidningen",
                   justGo: "bare fortsæt uden at spørge",
                   neither: ["jeg har brug for et godt råd", "har du et tip til at sove bedre",
                             "hvor mange drikkepenge giver man", "giv mig en god opskrift", "hjælp mig igennem dagen"]),
        HintSpeech(language: "nb-NO", start: "slå på direktetips", stop: "slå av direktetips",
                   show: "vis tipset igjen",
                   about: ["gi meg tips om garantien": "garantien",
                           "okei lytt etter ordet pris takk": "pris"],
                   guide: "veiled meg gjennom det", stopGuiding: "stopp veiledningen",
                   justGo: "bare gå videre",
                   neither: ["har du noen tips til middag", "hvordan slår jeg på direktetips", "gi meg noen gode råd",
                             "slå på lyset i stua", "hva er direktetips"]),
        HintSpeech(language: "fi-FI", start: "aloita livevihjeet", stop: "lopeta vihjeet",
                   show: "näytä vihje uudestaan",
                   about: ["kuuntele sanaa takuu": "takuu",
                           "no vihjaa sanasta hinta kiitos": "hinta"],
                   guide: "opasta mua tämän työn läpi", stopGuiding: "lopeta ääniopastus",
                   justGo: "jatka kysymättä",
                   neither: ["anna vihjeitä ristisanatehtävään", "miten saan vihjeet pois",
                             "oliko siinä mitään vihjeitä", "opasta turisteja vanhassakaupungissa",
                             "milloin palaveri alkaa"]),
        HintSpeech(language: "th-TH", start: "ช่วยเปิดคำใบ้สดหน่อย", stop: "ปิดคำใบ้ได้เลย",
                   show: "ขอดูคำใบ้หน่อยครับ",
                   about: ["ใบ้เรื่องการรับประกันหน่อย": "การรับประกัน",
                           "คอยฟังคำว่าประกัน": "ประกัน"],
                   guide: "ช่วยแนะนำทีละขั้นหน่อย", stopGuiding: "หยุดแนะนำทีละขั้นเลย",
                   justGo: "ไปต่อได้เลยไม่ต้องถาม",
                   neither: ["ขอคำแนะนำร้านอาหารหน่อย", "คำใบ้ปริศนาข้อนี้คืออะไร", "เปิดคำใบ้ในเกมนี้ยังไง",
                             "ช่วยปิดแอร์หน่อย", "ใบเสร็จอยู่ในกระเป๋า"]),
        HintSpeech(language: "id-ID", start: "nyalakan petunjuk langsung", stop: "matikan petunjuk langsung",
                   show: "tampilkan petunjuk lagi",
                   about: ["beri petunjuk tentang garansi": "garansi",
                           "oke pantau kata anggaran": "anggaran"],
                   guide: "pandu saya langkah demi langkah", stopGuiding: "berhenti memandu saya",
                   justGo: "lanjut tanpa tanya",
                   neither: ["beri aku petunjuk arah ke stasiun", "bagaimana cara mematikan petunjuk",
                             "apakah ada petunjuk di kotaknya", "mulai besok aku mau olahraga",
                             "tampilkan petunjuk arah ke rumah"]),
        HintSpeech(language: "ms-MY", start: "mulakan petunjuk langsung", stop: "hentikan petunjuk langsung",
                   show: "tunjukkan petunjuk",
                   about: ["beri saya petunjuk tentang bajet": "bajet",
                           "tolong bagi petunjuk pasal kontrak": "kontrak"],
                   guide: "pandu saya", stopGuiding: "berhenti pandu saya",
                   justGo: "teruskan tanpa tanya",
                   neither: ["beri saya petunjuk", "macam mana nak matikan petunjuk",
                             "dia tunjukkan petunjuk jalan kepada saya", "ada petunjuk tentang kes itu dalam berita",
                             "polis sedang cari petunjuk baharu"]),
        HintSpeech(language: "ru-RU", start: "Включи живые подсказки", stop: "ну хватит подсказок",
                   show: "покажи подсказку ещё раз",
                   about: ["Следи за словом гарантия, пожалуйста": "гарантия", "следи за словом Tecumseh": "Tecumseh"],
                   guide: "проведи меня по шагам", stopGuiding: "перестань меня вести", justGo: "переходи без вопросов",
                   neither: ["как включить подсказки", "продолжай", "дальше", "подскажи про гарантию", "веди меня домой"]),
        HintSpeech(language: "uk-UA", start: "Увімкни підказки наживо", stop: "вимкни підказки, будь ласка",
                   show: "покажи підказку ще раз",
                   about: ["Стеж за словом гарантія": "гарантія", "стеж за словом Tecumseh, будь ласка": "Tecumseh"],
                   guide: "проведи мене по кроках", stopGuiding: "перестань мене вести", justGo: "переходь без запитань",
                   neither: ["як увімкнути підказки", "продовжуй", "далі", "підкажи про гарантію", "веди мене додому"]),
        HintSpeech(language: "ar-SA", start: "شغل التلميحات المباشرة", stop: "أوقف التلميحات من فضلك",
                   show: "أظهر التلميح مرة أخرى",
                   about: ["أعطني تلميحات عن الضمان": "الضمان", "انتبه لكلمة الضمان لو سمحت": "الضمان"],
                   guide: "طيب، أرشدني خطوة بخطوة", stopGuiding: "توقف عن إرشادي", justGo: "تابع دون سؤال",
                   neither: ["كيف أشغل التلميحات", "تابع", "التالي", "أرشدني إلى المحطة"]),
        HintSpeech(language: "ur-PK", start: "لائیو ہنٹس آن کرو", stop: "ہنٹس بند کریں پلیز",
                   show: "ہنٹ دوبارہ دکھاؤ",
                   about: ["مجھے وارنٹی کے بارے میں ہنٹس دو": "وارنٹی", "اچھا، وارنٹی کے بارے میں ہنٹس دیں پلیز": "وارنٹی"],
                   guide: "قدم بہ قدم میری رہنمائی کریں", stopGuiding: "رہنمائی بند کر دو",
                   justGo: "پوچھے بغیر آگے بڑھو",
                   neither: ["ہنٹس کیسے آن کروں", "کے بارے میں ہنٹس دو", "آگے بڑھو", "اگلا"]),
        HintSpeech(language: "hi-IN", start: "लाइव हिंट्स ऑन करो", stop: "संकेत बंद करें प्लीज़",
                   show: "हिंट फिर से दिखाओ",
                   about: ["मुझे वारंटी के बारे में हिंट्स दो": "वारंटी", "अच्छा, वारंटी के बारे में संकेत दें प्लीज़": "वारंटी",
                           "Tecumseh के बारे में हिंट दो": "Tecumseh"],
                   guide: "मुझे स्टेप बाय स्टेप गाइड करो", stopGuiding: "मार्गदर्शन बंद कर दो",
                   justGo: "बिना पूछे आगे बढ़ो",
                   neither: ["हिंट्स कैसे ऑन करूँ", "के बारे में हिंट्स दो", "आगे बढ़ो", "अगला"]),
        HintSpeech(language: "he-IL", start: "תפעיל רמזים בזמן אמת", stop: "טוב, תפסיקי את הרמזים",
                   show: "תראה לי שוב את הרמז",
                   about: ["תן לי רמזים על האחריות": "האחריות", "שימי לב למילה אחריות בבקשה": "אחריות"],
                   guide: "תדריכי אותי צעד צעד", stopGuiding: "תפסיק להדריך אותי", justGo: "תמשיך בלי לשאול",
                   neither: ["איך מפעילים רמזים", "תמשיך", "הבא", "תדריך אותי לתחנה"]),
        HintSpeech(language: "ko-KR", start: "라이브 힌트 켜 줘", stop: "오케이, 힌트 꺼 주세요", show: "힌트 다시 보여 줘",
                   about: ["보증에 대해 힌트 줘": "보증", "그럼 보증 기간에 대한 힌트 주세요": "보증 기간",
                           "Tecumseh에 대해서 힌트를 줘": "Tecumseh"],
                   guide: "단계별로 안내해 줘", stopGuiding: "이제 안내 그만해 줘", justGo: "묻지 말고 넘어가 줘",
                   neither: ["힌트 어떻게 켜", "에 대해 힌트 줘", "계속해", "다음", "힌트"]),
        HintSpeech(language: "ja-JP", start: "ライブヒントをオンにしてください", stop: "ヒントを消して",
                   show: "もう一度ヒントを見せて",
                   about: ["保証についてヒントをください": "保証", "じゃあ、Tecumsehについてのヒントを出して。": "Tecumseh",
                           "今日の会議についてヒントをお願いします": "今日の会議"],
                   guide: "ひとつずつ案内してください", stopGuiding: "案内をやめて", justGo: "確認せずに次へ進んで",
                   neither: ["ヒントはどうやってつけるの", "についてヒントをください", "次へ", "進めて", "駅まで案内して"]),
        HintSpeech(language: "zh-CN", start: "请打开实时提示", stop: "把提示关掉吧", show: "再给我看一次提示",
                   about: ["给我关于保修期的提示": "保修期", "帮我留意关键词Tecumseh，谢谢": "Tecumseh",
                           "提示我关于酒吧": "酒吧"],
                   guide: "一步一步引导我", stopGuiding: "不用引导了", justGo: "不用每次都问我",
                   neither: ["怎么打开提示", "给我关于的提示", "继续", "下一步", "提示"]),
        HintSpeech(language: "zh-TW", start: "打開即時提示", stop: "關掉提示，謝謝", show: "顯示提示",
                   about: ["給我關於保固的提示": "保固"],
                   guide: "帶我一步一步做", stopGuiding: "停止引導", justGo: "不用問直接繼續",
                   neither: ["怎麼打開提示", "繼續", "下一步"]),
        HintSpeech(language: "zh-HK", start: "唔該開即時提示", stop: "熄咗提示啦", show: "再俾我睇一次提示",
                   about: ["俾我關於保養期嘅提示": "保養期", "幫我留意關鍵字Tecumseh，唔該": "Tecumseh"],
                   guide: "一步一步帶我做", stopGuiding: "唔使再帶我做喇", justGo: "唔使次次都問我",
                   neither: ["點樣開提示", "俾我關於嘅提示", "繼續", "下一步", "提示"]),
    ]

    func testHintsAndTalkThroughInEachLanguage() {
        XCTAssertEqual(Set(Self.hintSpeech.map(\.language)), Set(Self.speech.map(\.language)))
        for speech in Self.hintSpeech {
            let language = speech.language
            XCTAssertEqual(hints(speech.start, language), .start, "\(language): \(speech.start)")
            XCTAssertEqual(hints(speech.stop, language), .stop, "\(language): \(speech.stop)")
            XCTAssertEqual(hints(speech.show, language), .show, "\(language): \(speech.show)")
            for (said, keyword) in speech.about {
                XCTAssertEqual(hints(said, language), .addKeyword(keyword), "\(language): \(said)")
            }
            XCTAssertEqual(talkThrough(speech.guide, language), .start, "\(language): \(speech.guide)")
            XCTAssertEqual(talkThrough(speech.stopGuiding, language), .stop, "\(language): \(speech.stopGuiding)")
            XCTAssertEqual(talkThrough(speech.justGo, language), .justGo, "\(language): \(speech.justGo)")
            for text in speech.neither {
                XCTAssertNil(hints(text, language), "\(language): \(text)")
                XCTAssertNil(talkThrough(text, language), "\(language): \(text)")
            }
            for text in [speech.guide, speech.stopGuiding, speech.justGo, speech.start] + speech.about.keys {
                XCTAssertNil(hints(text, "en-US"), "only that recogniser: \(text)")
                XCTAssertNil(talkThrough(text, "en-US"), "only that recogniser: \(text)")
            }
        }
    }

    // MARK: - The gap in a phrase

    func testWhatIsNamedInTheGap() {
        func named(_ text: String, _ phrases: [String], unspaced: Bool = false) -> String? {
            let row = Row(isUnspaced: unspaced, wordsBefore: ["nu"], wordsAfter: ["ples"],
                          groups: [.hintsAbout: PhraseSet(phrases: phrases, articles: ["ze"])])
            return table(row).own(.hintsAbout, language: "xx")?.named(in: text)
        }
        XCTAssertEqual(named("Nu, nu, zop over ze Kap-2 ples.", ["zop over …"]), "Kap-2")
        XCTAssertEqual(named("nu Kap Fel zop ples", ["… zop"]), "Kap Fel", "the gap may come first")
        XCTAssertEqual(named("zop Kap fel", ["zop … fel"]), "Kap", "or between")
        XCTAssertEqual(named("Kapta zop", ["…ta zop"]), "Kap", "a piece written against the gap comes off")
        XCTAssertEqual(named("zop sul'Kap", ["zop sul'…"]), "Kap")
        XCTAssertNil(named("ta zop", ["…ta zop"]), "with nothing named")
        XCTAssertNil(named("zop over ze", ["zop over …"]))
        XCTAssertNil(named("wer zop over Kap", ["zop over …"]), "it is all that was said")
        XCTAssertNil(named("Kap zop wer", ["… zop"]))
        XCTAssertEqual(named("Kap op zop", ["… zop", "… op zop"]), "Kap", "the phrase that says more")
        XCTAssertEqual(named("nu, Kap 2zop", ["…zop"], unspaced: true), "Kap 2")
        XCTAssertEqual(named("nuKapzop", ["…zop"], unspaced: true), "nuKap", "not known to be apart from the name")
        XCTAssertEqual(named("zopKapples", ["zop…"], unspaced: true), "Kapples")
        XCTAssertEqual(named("zopKap, ples", ["zop…"], unspaced: true), "Kap")
        XCTAssertNil(named("", ["zop …"]))
        XCTAssertNil(named("zop", ["zop"]), "no gap, nothing named")
    }

    func testAKeywordWithoutSpacesHasALimitToo() {
        let limit = LiveHintsVoiceCommand.maximumKeywordCharacters
        let word = String(repeating: "保", count: limit)
        XCTAssertEqual(hints("\(word)についてヒントをください", "ja-JP"), .addKeyword(word))
        XCTAssertNil(hints("\(word)保についてヒントをください", "ja-JP"))
    }

    // MARK: - Beside the other commands

    /// Nothing the app reads before a feature's command, or beside it, takes one of its phrases.
    func testNoPhraseIsAlsoAnotherFeaturesOrAnEverydayCommand() {
        let captionGroups: [Group] = [.captionsStart, .captionsStop]
        let hintGroups: [Group] = [.hintsStart, .hintsStop, .hintsShow, .hintsAbout]
        let talkThroughGroups: [Group] = [.talkThroughStart, .talkThroughStop, .talkThroughJustGo]
        for (language, row) in CommandPhrases.shipped.rows {
            let parser = VoiceCommandParser(language: language)
            for group in captionGroups + hintGroups + talkThroughGroups {
                for written in row.groups[group]?.phrases ?? [] {
                    let phrase = written.replacingOccurrences(of: "…", with: "Tecumseh"), place = "\(language): \(phrase)"
                    XCTAssertNil(AssistiveRouter.narrationCommand(in: phrase, language: language), place)
                    if !captionGroups.contains(group) { XCTAssertNil(captions(phrase, language), place) }
                    if !hintGroups.contains(group) { XCTAssertNil(hints(phrase, language), place) }
                    if !talkThroughGroups.contains(group) { XCTAssertNil(talkThrough(phrase, language), place) }
                    XCTAssertFalse(parser.isGoodbye(phrase), place)
                    XCTAssertFalse(parser.isPhoto(phrase), place)
                    XCTAssertFalse(ConversationClassifier.isBareNewTopicCommand(phrase, language: language), place)
                }
            }
        }
    }

    /// "Stop captions" opens with the stop word, so the app has to ask about the features first.
    func testTheFeaturesAreReadBeforeStop() throws {
        XCTAssertTrue(VoiceCommandParser(language: "en").isStop("stop captions"))
        let app = try String(contentsOf: SourceTree.appSourcesRoot.appendingPathComponent("App/OpenGlassesApp.swift"),
                             encoding: .utf8)
        let first = try XCTUnwrap(app.range(of: "handlers: preLLMHandlers()"))
        let second = try XCTUnwrap(app.range(of: "handlers: postStoreHandlers("))
        XCTAssertLessThan(first.lowerBound, second.lowerBound)
        let before = try XCTUnwrap(app.range(of: "private func preLLMHandlers()"))
        let after = try XCTUnwrap(app.range(of: "private func postStoreHandlers("))
        for call in ["handleCaptionsVoiceCommand(text)", "handleLiveHintsVoiceCommand(text)", "handleTalkThroughVoice(text)",
                     "LiveStartVoiceCommand.parse(text)"] {
            XCTAssertTrue(app[before.upperBound..<after.lowerBound].contains(call), call)
        }
        XCTAssertTrue(app[after.upperBound...].contains("label: \"stop\""))
    }

    /// In either script, and never the Mandarin row's own words.
    func testEveryCantoneseRecogniserHearsTheCantoneseRow() {
        for language in ["zh-HK", "yue-HK", "zh-Hant-MO", "yue-CN"] {
            for text in ["開字幕", "开字幕", "captions on"] {
                XCTAssertEqual(captions(text, language), .start, "\(language): \(text)")
            }
            XCTAssertEqual(captions("熄咗字幕", language), .stop, language)
            XCTAssertNil(captions("把字幕關掉", language), language)
        }
        XCTAssertNil(captions("熄咗字幕", "zh-TW"))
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
