import XCTest
@testable import OpenGlasses

/// An approval is answered in the wearer's language or in English (Plan OV). A wrong yes lets
/// something happen that nobody agreed to, so an answer has to be all that was said.
final class ApprovalAnswersTests: XCTestCase {

    /// What a speaker of each language would say, by recogniser.
    private let said: [(language: String, yes: String, no: String, always: String, home: String)] = [
        ("ar-SA", "نعم من فضلك", "لا، شكرًا", "نعم، دائمًا", "دائمًا للبيت كله"),
        ("mi-NZ", "Āe, tēnā koa.", "Kāo, ngā mihi.", "Āe, i ngā wā katoa.", "I ngā wā katoa mō te whare katoa."),
        ("cs-CZ", "Ano, prosím.", "Ne, díky.", "Ano, vždy.", "Vždy pro celý dům."),
        ("de-DE", "Ja, bitte.", "Nein, danke.", "Ja, immer.", "Immer für das ganze Haus."),
        ("es-ES", "Sí, por favor.", "No, gracias.", "Sí, siempre.", "Siempre en toda la casa."),
        ("es-MX", "Claro que sí", "Mejor no", "Sí, no vuelvas a preguntar", "Sí, siempre para toda la casa"),
        ("fr-FR", "Oui, s’il vous plaît.", "Non merci", "Oui, toujours.", "Toujours, pour toute la maison."),
        ("fr-CA", "D’accord", "Pas question", "Oui, ne me demande plus", "Toujours dans toute la maison"),
        ("he-IL", "כן, בבקשה", "לא, תודה", "כן, תמיד", "תמיד לכל הבית"),
        ("hi-IN", "जी हाँ", "जी नहीं", "हाँ, हमेशा", "हमेशा पूरे घर के लिए"),
        ("hu-HU", "Igen, kérem.", "Nem, köszönöm.", "Igen, mindig.", "Mindig az egész házban."),
        ("it-IT", "Sì, grazie.", "No, grazie.", "Sì, sempre.", "Sempre, per tutta la casa."),
        ("ja-JP", "はい、お願いします。", "いいえ、結構です。", "はい、いつも。", "家全体でいつも許可して"),
        ("ko-KR", "네, 승인해 줘.", "아니요, 됐어요.", "네, 항상.", "집 전체에 항상 허용해 줘"),
        ("nl-NL", "Ja, graag.", "Nee, dank je.", "Ja, altijd.", "Altijd voor het hele huis."),
        ("pl-PL", "Tak, proszę.", "Nie, dziękuję.", "Tak, zawsze.", "Zawsze dla całego domu."),
        ("pt-BR", "Sim, por favor.", "Não, obrigado.", "Sim, sempre.", "Sempre, na casa toda."),
        ("ru-RU", "Да, пожалуйста.", "Нет, спасибо.", "Да, всегда.", "Всегда для всего дома."),
        ("uk-UA", "Так, будь ласка.", "Ні, дякую.", "Так, завжди.", "Завжди для всього дому."),
        ("ur-PK", "جی ہاں", "جی نہیں", "ہاں، ہمیشہ", "ہمیشہ پورے گھر کے لیے"),
        ("sv-SE", "ja tack", "nej tack", "ja alltid", "alltid för hela huset"),
        ("da-DK", "ja", "nej tak", "tillad altid", "altid for hele huset"),
        ("nb-NO", "ja takk", "nei takk", "ja alltid", "alltid tillat for hele huset"),
        ("fi-FI", "joo tee se", "ei kiitos", "kyllä älä kysy enää", "salli aina koko kodissa"),
        ("th-TH", "ใช่ครับ", "ไม่อนุญาตค่ะ", "อนุญาตตลอด", "อนุญาตตลอดทั้งบ้าน"),
        ("id-ID", "ya", "tidak boleh", "ya selalu izinkan", "selalu izinkan untuk seluruh rumah"),
        ("ms-MY", "ya", "tidak", "ya sentiasa benarkan", "sentiasa benarkan untuk seluruh rumah"),
        ("zh-CN", "好的，谢谢。", "不用了，谢谢。", "是，总是。", "总是允许整个家"),
        ("zh-TW", "好的，謝謝。", "不用了，謝謝。", "是，總是。", "總是允許整個家"),
        ("zh-HK", "好呀，唔該。", "唔使喇，唔該。", "係，永遠。", "永遠允許成間屋"),
    ]

    func testEveryLanguageAnswersInItsOwnWordsAndInEnglish() {
        for line in said {
            let language = line.language
            XCTAssertEqual(RemoteActionVoiceConsent.interpret(line.yes, language: language), true, "\(language): \(line.yes)")
            XCTAssertEqual(RemoteActionVoiceConsent.interpret(line.no, language: language), false, "\(language): \(line.no)")
            XCTAssertEqual(RemoteActionVoiceConsent.interpretAlways(line.always, language: language), .thisOne,
                           "\(language): \(line.always)")
            XCTAssertEqual(RemoteActionVoiceConsent.interpretAlways(line.home, language: language), .wholeHome,
                           "\(language): \(line.home)")
            XCTAssertEqual(RemoteActionVoiceConsent.interpret("Yes, please.", language: language), true, language)
            XCTAssertEqual(RemoteActionVoiceConsent.interpret("no", language: language), false, language)
            XCTAssertEqual(RemoteActionVoiceConsent.interpretAlways("yes, always", language: language), .thisOne, language)
        }
        XCTAssertEqual(Set(said.map { CommandPhrases.writesCantonese($0.language) ? "yue" : CommandPhrases.languageCode($0.language) }),
                       Set(ApprovalAnswerPhrases.byLanguage.keys), "every language has a line above")
        XCTAssertEqual(Set(ApprovalAnswerPhrases.byLanguage.keys).union(["en"]), Set(CommandPhrases.shipped.rows.keys))
    }

    /// An answer in one language is not one to a recogniser set to another.
    func testOnlyTheWearersLanguageIsHeard() {
        XCTAssertNil(RemoteActionVoiceConsent.interpret("sí", language: "en-NZ"))
        XCTAssertNil(RemoteActionVoiceConsent.interpret("oui", language: "de-DE"))
        XCTAssertNil(RemoteActionVoiceConsent.interpretAlways("siempre", language: "fr-FR"))
    }

    /// Talk with an answer in it, a yes beside a no, and a question answer nothing.
    func testOrdinaryTalkAnswersNothing() {
        for (language, text) in [
            ("es-ES", "sí pero mañana"), ("es-ES", "si llueve cierra la ventana"), ("es-ES", "no siempre"),
            ("fr-FR", "oui mais pas maintenant"), ("fr-FR", "pas toujours"), ("de-DE", "ja nein"),
            ("de-DE", "immer wieder dasselbe"), ("it-IT", "non sempre"), ("pt-BR", "nem sempre"),
            ("mi-NZ", "kāore i ngā wā katoa"), ("mi-NZ", "ngā mihi"),
            ("nl-NL", "ja maar niet nu"), ("pl-PL", "nie zawsze"), ("cs-CZ", "ne vždy"),
            ("ru-RU", "да нет"), ("ru-RU", "не всегда"), ("uk-UA", "так само"), ("hu-HU", "nem mindig"),
            ("ja-JP", "はいといいえ"), ("ja-JP", "いつもではない"), ("ko-KR", "항상 그런 건 아니야"),
            ("zh-CN", "是不是"), ("zh-CN", "好不好"), ("zh-CN", "可以吗"), ("zh-CN", "不总是"), ("zh-HK", "得唔得"),
            ("ar-SA", "ليس دائما"), ("he-IL", "לא תמיד"), ("hi-IN", "हमेशा नहीं"), ("ur-PK", "ہمیشہ نہیں"),
            ("sv-SE", "ja men inte nu"), ("sv-SE", "inte alltid"),
            ("da-DK", "ja men ikke nu"), ("da-DK", "ikke altid"),
            ("nb-NO", "ja men ikke nå"), ("nb-NO", "ikke alltid"),
            ("fi-FI", "kyllä mutta ei nyt"), ("fi-FI", "ei aina"),
            ("th-TH", "ได้แต่ยังไม่ใช่ตอนนี้"), ("th-TH", "ไม่ใช่ทุกครั้งหรอก"),
            ("id-ID", "ya tapi jangan sekarang"), ("id-ID", "tidak selalu"),
            ("ms-MY", "ya tetapi bukan sekarang"), ("ms-MY", "tidak selalu"),
            ("es-ES", ""), ("es-ES", "gracias"), ("es-ES", "toda la casa"), ("ja-JP", "家全体"),
        ] {
            XCTAssertNil(RemoteActionVoiceConsent.interpret(text, language: language), "\(language): \(text)")
            XCTAssertNil(RemoteActionVoiceConsent.interpretAlways(text, language: language), "\(language): \(text)")
        }
    }

    /// Said alone, these are as likely to come from someone tired of being asked.
    func testNotAgainIsAnAlwaysOnlyAfterAYes() {
        for (language, answers) in ApprovalAnswerPhrases.byLanguage {
            for phrase in answers.afterYes {
                for text in [phrase, "ok \(phrase)", "\(phrase) \(answers.around[0])", "\(phrase) \(answers.yes[0])",
                             "\(answers.no[0]) \(phrase)", "\(phrase) \(answers.wholeHome[0])"] {
                    XCTAssertNil(RemoteActionVoiceConsent.interpret(text, language: language), "\(language): \(text)")
                    XCTAssertNil(RemoteActionVoiceConsent.interpretAlways(text, language: language), "\(language): \(text)")
                }
                XCTAssertEqual(answers.answer(in: "\(answers.yes[0]) \(phrase)"), .always(.thisOne), "\(language): \(phrase)")
                XCTAssertEqual(answers.answer(in: "\(answers.yes[0]) \(phrase) \(answers.wholeHome[0])"),
                               .always(.wholeHome), "\(language): \(phrase)")
            }
        }
        for (language, text) in [
            ("mi-NZ", "kāti te pātai"),
            ("cs-CZ", "přestaň se ptát"), ("de-DE", "hör auf zu fragen"), ("es-ES", "deja de preguntar"),
            ("fr-FR", "arrête de demander"), ("he-IL", "תפסיק לשאול"), ("hi-IN", "पूछना बंद करो"),
            ("it-IT", "smetti di chiedere"), ("ko-KR", "그만 물어봐"), ("nl-NL", "stop met vragen"),
            ("pl-PL", "przestań pytać"), ("pt-BR", "para de perguntar"), ("ru-RU", "хватит спрашивать"),
            ("sv-SE", "sluta fråga"),
            ("da-DK", "stop med at spørge"),
            ("nb-NO", "slutt å spørre"),
            ("fi-FI", "lopeta kysyminen"),
            ("th-TH", "เลิกถามได้แล้ว"),
            ("id-ID", "berhenti bertanya"),
            ("ms-MY", "berhenti tanya"),
            ("uk-UA", "досить питати"), ("ur-PK", "پوچھنا بند کرو"), ("fr-FR", "stop asking me"),
        ] {
            XCTAssertNotEqual(RemoteActionVoiceConsent.interpret(text, language: language), true, "\(language): \(text)")
            XCTAssertNil(RemoteActionVoiceConsent.interpretAlways(text, language: language), "\(language): \(text)")
        }
    }

    /// Every phrase means what its list says, whatever stands beside it, and never the opposite.
    /// The sheets' checker says the same of the spellings before the app folds them.
    func testNoPhraseMeansTwoAnswers() {
        for (language, answers) in ApprovalAnswerPhrases.byLanguage {
            for (phrases, meaning) in [(answers.yes, ApprovalAnswers.Answer.yes), (answers.no, .no),
                                       (answers.always, .always(.thisOne))] {
                for phrase in phrases {
                    XCTAssertEqual(answers.answer(in: phrase), meaning, "\(language): \(phrase)")
                    for word in answers.around {
                        XCTAssertEqual(answers.answer(in: "\(phrase) \(word)"), meaning, "\(language): \(phrase) \(word)")
                    }
                }
            }
            for home in answers.wholeHome {
                XCTAssertNil(answers.answer(in: home), "\(language): \(home)")
                XCTAssertEqual(answers.answer(in: "\(answers.always[0]) \(home)"), .always(.wholeHome), "\(language): \(home)")
            }
            // What the app hears in English beside it says the same thing or nothing.
            for phrase in answers.yes { XCTAssertNotEqual(RemoteActionVoiceConsent.interpret(phrase), false, "\(language): \(phrase)") }
            for phrase in answers.no { XCTAssertNotEqual(RemoteActionVoiceConsent.interpret(phrase), true, "\(language): \(phrase)") }
        }
    }
}
