import XCTest
@testable import OpenGlasses

/// Plan CU P2 — the last-word check behind `EndOfTurnPolicy` rule 5. A wrong "unfinished" costs the
/// wearer a longer wait, so half of these are endings that must not count.
final class UnfinishedSentenceTests: XCTestCase {

    private func assertUnfinished(_ phrases: [String], _ language: String?, line: UInt = #line) {
        for phrase in phrases {
            XCTAssertTrue(UnfinishedSentence.endsMidThought(phrase, language: language), phrase, line: line)
        }
    }

    private func assertNothingToSay(_ phrases: [String], _ language: String?, line: UInt = #line) {
        for phrase in phrases {
            XCTAssertFalse(UnfinishedSentence.endsMidThought(phrase, language: language), phrase, line: line)
        }
    }

    // MARK: - English

    func testEnglishConjunctionsArticlesPrepositionsAndFillers() {
        assertUnfinished(["Send this to Max and", "I'd like tea or", "I would but", "call him because",
                          "what's the", "take a", "order an", "open my", "message your",
                          "Send this to", "a photo of", "go with", "a note from", "look for", "remind me to um", "Uh"], "en-US")
    }

    func testATrailingCommaAndTrailingDots() {
        assertUnfinished(["Hey,", "Send this to Max, ", "Send this to Max and…", "Send this to Max and...",
                          "Send this to Max and."], "en-US")
    }

    func testOrdinaryEndingsAreLeftAlone() {
        assertNothingToSay(["", "   ", "Send this to Max", "what's the weather", "turn it on", "turn the lights off",
                            "I think so", "describe the thing I'm looking at", "stand by", "Yes.", "stop",
                            "Is this his", "call her", "rock and roll", "Anderson", "brand"], "en-US")
    }

    func testAQuestionMayEndOnItsPreposition() {
        assertNothingToSay(["what's this made of", "Who is it from", "who am I talking to", "where\u{2019}s this from",
                            "tell me who I should send this to", "Which one is it for"], "en-US")
        assertUnfinished(["what's the", "who sent the photo and"], "en-US")
        assertUnfinished(["What time is it? Send it to"], "en-US")
    }

    func testAQuestionOrExclamationMarkSettlesIt() {
        assertNothingToSay(["Is it tea or?", "Get it from!"], "en-US")
    }

    func testALetterOnItsOwnIsAName() {
        assertNothingToSay(["A", "vitamin A", "Option A."], "en-US")
        assertNothingToSay(["la opción Y"], "es-ES")
    }

    // MARK: - Other languages

    func testEachListedLanguage() {
        let phrases: [String: [String]] = [
            "fr-FR": ["envoie ça à Max et", "montre-moi la", "j'ai besoin de", "je cherche euh"],
            "es-MX": ["mándale esto a Max y", "abre el", "una foto de"],
            "de-DE": ["schick das an Max und", "ich gehe zum", "ein Foto von", "ähm"],
            "it-IT": ["mandalo a Max e", "apri il", "una foto della"],
            "pt-BR": ["manda isso para o Max e", "abre o", "uma foto do"],
            "nl-NL": ["stuur dit naar Max en", "open de", "ik ga met"],
        ]
        for (language, unfinished) in phrases { assertUnfinished(unfinished, language) }
    }

    func testEndingsOtherLanguagesUse() {
        assertNothingToSay(["tu vas où", "j'en veux un", "monte le son"], "fr-FR")
        assertNothingToSay(["música para", "dame una", "sí"], "es-ES")
        assertNothingToSay(["mach das Licht an", "mach das Licht aus", "das ist gut oder", "was ist das"], "de-DE")
        assertNothingToSay(["che ora è", "dammene una"], "it-IT")
        assertNothingToSay(["doe het licht uit", "wat is dat"], "nl-NL")
    }

    func testTheListFollowsTheLanguageNotTheWord() {
        assertNothingToSay(["Max et", "ouvre the"], "de-DE")
        assertUnfinished(["Send this to Max and"], "en")
        assertUnfinished(["Send this to Max and"], "en_NZ")
        assertNothingToSay(["Send this to Max and"], "fr-FR")
    }

    func testALanguageWithNoListChangesNothing() {
        for language in ["ja-JP", "ko-KR", "tr-TR", "hi-IN", "ar-SA", "zh-CN", "", nil] as [String?] {
            assertNothingToSay(["Send this to Max and", "Max,", "これと", "um"], language)
        }
    }

    /// Every word is compared lowercased, so a capital in a list would never match.
    func testTheListsAreLowercased() {
        for (language, words) in UnfinishedSentence.lists {
            for word in words.joining.union(words.joiningOutsideQuestions).union(words.questions) {
                XCTAssertEqual(word, word.lowercased(), language)
            }
            XCTAssertTrue(words.joining.isDisjoint(with: words.joiningOutsideQuestions), language)
        }
    }
}
