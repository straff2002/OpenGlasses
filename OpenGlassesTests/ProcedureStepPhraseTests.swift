import XCTest
@testable import OpenGlasses

/// A running procedure's step words, and "what was that" after a quiet turn, in each language of the
/// phrase table (Plan OV). They move between steps and say things again, and record nothing. A
/// procedure's yes and no still take English alone. No native speaker has read the phrases.
final class ProcedureStepPhraseTests: XCTestCase {

    private func command(_ text: String, _ language: String) -> ProcedureVoiceIntent? {
        ProcedureVoiceDecider.command(text, language: language)
    }

    /// Next, back, repeat, and "what was that", as the app's own text quotes them.
    private let said: [(language: String, next: String, back: String, again: String, whatWasThat: String)] = [
        ("ar-SA", "التالي", "رجوع", "كرر", "ماذا كان ذلك؟"),
        ("cs-CZ", "Další.", "zpět", "zopakuj", "Co to bylo?"),
        ("de-DE", "Gut, mach weiter", "zurück", "noch mal", "Was war das?"),
        ("es-MX", "Siguiente", "atrás", "repite", "¿Qué fue eso?"),
        ("fr-CA", "Suivant", "retour", "répète", "C’était quoi ?"),
        ("he-IL", "הבא", "חזור", "שוב", "מה זה היה?"),
        ("hi-IN", "अगला", "वापस", "दोहराओ", "वह क्या था?"),
        ("hu-HU", "Következő", "vissza", "ismétlés", "Mi volt ez?"),
        ("it-IT", "Avanti", "indietro", "ripeti", "Cos’era?"),
        ("ja-JP", "次へ", "戻る", "もう一度", "今のは何？"),
        ("ko-KR", "다음", "이전", "다시", "방금 뭐였어?"),
        ("mi-NZ", "Ka pai, panuku", "hoki", "tāruatia", "He aha tērā?"),
        ("nl-NL", "Oké, volgende stap", "terug", "herhaal", "Wat was dat?"),
        ("pl-PL", "Okej, następny krok, proszę", "wróć", "powtórz", "Co to było?"),
        ("pt-BR", "Próximo", "voltar", "repetir", "O que foi isso?"),
        ("ru-RU", "Дальше", "назад", "повтори", "Что это было?"),
        ("uk-UA", "Далі", "назад", "повтори", "Що це було?"),
        ("ur-PK", "اگلا", "واپس", "دہرائیں", "وہ کیا تھا؟"),
        ("sv-SE", "nästa", "tillbaka", "upprepa", "vad var det"),
        ("da-DK", "næste", "tilbage", "gentag", "Hvad var det?"),
        ("nb-NO", "neste", "tilbake", "gjenta", "hva var det"),
        ("fi-FI", "seuraava vaihe", "takaisin", "toista", "mitä se oli"),
        ("th-TH", "ขั้นตอนถัดไป", "ย้อนกลับ", "ทวนอีกครั้ง", "เมื่อกี้ว่าอะไร"),
        ("id-ID", "lanjut", "kembali", "ulangi", "apa tadi"),
        ("ms-MY", "seterusnya", "balik", "ulang", "apa tadi"),
        ("zh-CN", "下一步", "返回", "重复", "刚才是什么？"),
        ("zh-TW", "下一步", "返回", "重複", "剛才是什麼？"),
        ("zh-HK", "下一步", "返去", "再講一次", "頭先係咩？"),
    ]

    func testTheStepWordsAreHeardInEachLanguageAndInEnglishBesideIt() {
        for line in said {
            XCTAssertEqual(command(line.next, line.language), .next, "\(line.language): \(line.next)")
            XCTAssertEqual(command(line.back, line.language), .back, "\(line.language): \(line.back)")
            XCTAssertEqual(command(line.again, line.language), .repeatStep, "\(line.language): \(line.again)")
            XCTAssertEqual(command("next", line.language), .next, line.language)
            XCTAssertEqual(command("go back", line.language), .back, line.language)
            XCTAssertEqual(command("say that again", line.language), .repeatStep, line.language)
        }
    }

    func testAnotherLanguagesStepWordsAreNotHeard() {
        for line in said {
            XCTAssertNil(command(line.next, "en-NZ"), "\(line.language): \(line.next)")
            XCTAssertNil(command(line.again, "en-NZ"), "\(line.language): \(line.again)")
        }
    }

    /// Only as everything that was said: a reading or a note may hold any of the words.
    func testAStepWordInsideASentenceIsNoCommand() {
        for (text, language) in [("de volgende meting is vier", "nl-NL"), ("el siguiente filtro está sucio", "es-ES"),
                                 ("следующий фильтр грязный", "ru-RU"), ("次のフィルターが汚れています", "ja-JP"),
                                 ("下一步我要检查过滤器", "zh-CN"),
                                 ("Der nächste Filter ist schmutzig", "de-DE"),
                                 ("następny filtr jest brudny", "pl-PL"), ("다음 필터가 더러워요", "ko-KR"),
                                 ("nästa vecka ska vi till göteborg", "sv-SE"),
                                 ("hvornår kører det næste tog", "da-DK"),
                                 ("når er neste møte", "nb-NO"),
                                 ("milloin seuraava bussi lähtee", "fi-FI"),
                                 ("สัปดาห์ถัดไปมีประชุมไหม", "th-TH"),
                                 ("kapan kereta berikutnya datang", "id-ID"),
                                 ("minggu seterusnya saya cuti", "ms-MY")] {
            XCTAssertNil(command(text, language), "\(language): \(text)")
        }
    }

    /// "Yeah, next" on a step that asks yes or no is its answer, so "yeah" is no word before "next".
    /// Nor is "ja", "tak" or "āe".
    func testYeahNextIsNotAPlainNext() {
        XCTAssertFalse(ProcedureVoiceDecider.isPlainNext("yeah, next", language: "en"))
        XCTAssertTrue(ProcedureVoiceDecider.isPlainNext("okay, next please", language: "en"))
        XCTAssertFalse(ProcedureVoiceDecider.isPlainNext("Ja, weiter", language: "de-DE"))
        XCTAssertTrue(ProcedureVoiceDecider.isPlainNext("Okay, weiter", language: "de-DE"))
        XCTAssertFalse(ProcedureVoiceDecider.isPlainNext("tak, dalej", language: "pl-PL"))
        XCTAssertTrue(ProcedureVoiceDecider.isPlainNext("dobra, dalej", language: "pl-PL"))
        XCTAssertFalse(ProcedureVoiceDecider.isPlainNext("āe, panuku", language: "mi-NZ"))
        XCTAssertTrue(ProcedureVoiceDecider.isPlainNext("ka pai, panuku", language: "mi-NZ"))
    }

    // MARK: - Yes and no

    /// A yes puts a reading on the record, so it waits for a native speaker's read (Plan OV, tier 3).
    func testYesAndNoAreReadInEnglishAlone() {
        let confirmation = StepAnswer(recordAs: "confirmation", kind: .yesNo, label: "confirmation")
        for yes in ["ja", "sí", "oui", "да", "はい", "是", "네", "כן", "نعم", "हाँ", "āe"] {
            if case .accepted = AnswerReader.read(yes, for: confirmation) { XCTFail("\(yes) was taken as an answer") }
        }
        guard case .accepted(let value) = AnswerReader.read("yes", for: confirmation) else { return XCTFail("yes") }
        XCTAssertEqual(value.option, "yes")
    }

    // MARK: - After a quiet turn

    func testWhatWasThatSaysTheReplyInEachLanguage() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for line in said {
            var window = QuietReplayWindow()
            window.noteQuietTurn(reply: "Lights off.", at: start)
            for text in [line.whatWasThat, "What was that?"] {
                XCTAssertEqual(window.replay(for: text, at: start.addingTimeInterval(5), language: line.language),
                               "Lights off.", "\(line.language): \(text)")
            }
            XCTAssertNil(window.replay(for: line.whatWasThat, at: start.addingTimeInterval(31), language: line.language),
                         "\(line.language): the half minute is over")
            XCTAssertNil(window.replay(for: line.whatWasThat, at: start.addingTimeInterval(5), language: "en-NZ"),
                         line.language)
        }
    }
}
