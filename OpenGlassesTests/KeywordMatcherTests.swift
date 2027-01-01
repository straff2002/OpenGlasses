import XCTest
@testable import OpenGlasses

/// Plan MO §2: the on-keyword mode's whole-word, case- and diacritic-blind matcher and its hold.
final class KeywordMatcherTests: XCTestCase {

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func testWholeWordsOnly() {
        var matcher = KeywordMatcher(keywords: ["cart"])
        XCTAssertEqual(matcher.match("Replace the cartridge first.", at: t0), [], "not inside a word")
        XCTAssertEqual(matcher.match("Bring the carts round.", at: t0), [], "a plural is another word")
        XCTAssertEqual(matcher.match("Put it in the cart.", at: t0), ["cart"])
    }

    func testCaseAndDiacriticsAreIgnored() {
        var matcher = KeywordMatcher(keywords: ["Müller", "café"])
        XCTAssertEqual(matcher.match("I spoke to MULLER yesterday", at: t0), ["Müller"])
        XCTAssertEqual(matcher.match("the Cafe on the corner", at: t0), ["café"])
    }

    func testPunctuationNextToTheWordStillMatches() {
        var matcher = KeywordMatcher(keywords: ["invoice"])
        XCTAssertEqual(matcher.match("Where's the invoice?", at: t0), ["invoice"])
        var quoted = KeywordMatcher(keywords: ["invoice"])
        XCTAssertEqual(quoted.match("\"Invoice,\" he said.", at: t0), ["invoice"])
        var dashed = KeywordMatcher(keywords: ["invoice"])
        XCTAssertEqual(dashed.match("—invoice—", at: t0), ["invoice"])
    }

    func testMultiWordTriggers() {
        var matcher = KeywordMatcher(keywords: ["price list"])
        XCTAssertEqual(matcher.match("The price is on the list.", at: t0), [], "not together")
        XCTAssertEqual(matcher.match("Is that the list price?", at: t0), [], "not in order")
        XCTAssertEqual(matcher.match("Send me the Price-List, please.", at: t0), ["price list"])
    }

    func testSeveralKeywordsInTheOrderTheyAreSaid() {
        var matcher = KeywordMatcher(keywords: ["warranty", "delivery", "refund"])
        XCTAssertEqual(matcher.match("After delivery, what about the warranty?", at: t0), ["delivery", "warranty"])
    }

    func testAKeywordIsHeldForSixtySeconds() {
        var matcher = KeywordMatcher(keywords: ["warranty"])
        XCTAssertEqual(matcher.match("the warranty", at: t0), ["warranty"])
        XCTAssertEqual(matcher.match("the warranty again", at: t0.addingTimeInterval(1)), [])
        XCTAssertEqual(matcher.match("the warranty again", at: t0.addingTimeInterval(59.99)), [])
        XCTAssertEqual(matcher.match("the warranty again", at: t0.addingTimeInterval(60)), ["warranty"])
        XCTAssertEqual(matcher.match("the warranty again", at: t0.addingTimeInterval(61)), [],
                       "held again from the second firing")
    }

    func testAHeldKeywordDoesNotHoldTheOthers() {
        var matcher = KeywordMatcher(keywords: ["warranty", "refund"])
        _ = matcher.match("the warranty", at: t0)
        XCTAssertEqual(matcher.match("warranty or refund", at: t0.addingTimeInterval(5)), ["refund"])
    }

    func testBlanksAndRepeatsAreDropped() {
        let matcher = KeywordMatcher(keywords: ["  ", "Price List", "price list", "", "  refund "])
        XCTAssertEqual(matcher.keywords, ["Price List", "refund"])
        XCTAssertTrue(KeywordMatcher(keywords: ["", " , "]).isEmpty)
    }

    func testResetForgetsTheHolds() {
        var matcher = KeywordMatcher(keywords: ["warranty"])
        _ = matcher.match("the warranty", at: t0)
        matcher.reset()
        XCTAssertEqual(matcher.match("the warranty", at: t0.addingTimeInterval(1)), ["warranty"])
    }

    // MARK: - Languages written without spaces, and Korean

    /// What a new matcher for `keywords` fires on `text`.
    private func fired(_ keywords: [String], on text: String) -> [String] {
        var matcher = KeywordMatcher(keywords: keywords)
        return matcher.match(text, at: t0)
    }

    func testAJapaneseKeywordFiresInsideASentence() {
        XCTAssertEqual(fired(["保証"], on: "保証期間はどうですか"), ["保証"], "at the start")
        XCTAssertEqual(fired(["保証"], on: "この製品の保証はありますか。"), ["保証"], "in the middle")
        XCTAssertEqual(fired(["見積もり"], on: "昨日の見積もりを送ってください"), ["見積もり"], "Han and hiragana")
        XCTAssertEqual(fired(["保証"], on: "保険の証明書です"), [], "both characters, not together")
        XCTAssertEqual(fired(["保証"], on: "これは担保、証明は後で"), [], "not across punctuation")
    }

    func testAChineseKeywordFiresInsideASentenceInBothScripts() {
        XCTAssertEqual(fired(["保修"], on: "这台机器的保修期是多久？"), ["保修"], "simplified")
        XCTAssertEqual(fired(["压缩机"], on: "压缩机坏了怎么办"), ["压缩机"], "simplified")
        XCTAssertEqual(fired(["保固"], on: "這台機器的保固期是多久？"), ["保固"], "traditional")
        XCTAssertEqual(fired(["壓縮機"], on: "請問壓縮機壞了怎麼辦"), ["壓縮機"], "traditional")
        XCTAssertEqual(fired(["价格表"], on: "价格在这张表上"), [], "not together")
    }

    /// Thai is written without spaces as well. A vowel or tone mark belongs to its consonant.
    func testAThaiKeywordFiresInsideASentence() {
        XCTAssertEqual(fired(["ประกัน"], on: "สินค้านี้มีประกันไหมครับ"), ["ประกัน"], "in the middle")
        XCTAssertEqual(fired(["ราคา"], on: "ราคาเท่าไหร่"), ["ราคา"], "at the start")
        XCTAssertEqual(fired(["ประกัน"], on: "ราคาเท่าไหร่"), [])
        XCTAssertEqual(fired(["R-410A"], on: "ใช้R-410Aครับ"), ["R-410A"], "a change of script ends a word")
    }

    /// "Cart must not fire inside cartridge" in Japanese: カート is the start of カートリッジ. A
    /// katakana word runs from one change of script to the next, so that is where it must sit.
    func testAKatakanaKeywordIsAWholeKatakanaWord() {
        XCTAssertEqual(fired(["カート"], on: "先にカートリッジを交換します"), [])
        XCTAssertEqual(fired(["テスト"], on: "コンテストに出ます"), [])
        XCTAssertEqual(fired(["カート"], on: "それをカートに入れて"), ["カート"])
        XCTAssertEqual(fired(["カート"], on: "えーカートはどこ"), ["カート"], "a drawn-out えー is not katakana")
        XCTAssertEqual(fired(["バス"], on: "ハスの花"), [], "a voicing mark is a different letter")
        XCTAssertEqual(fired(["保証カード"], on: "保証カードはどこですか"), ["保証カード"])
    }

    func testALatinKeywordInsideAJapaneseOrChineseSentence() {
        XCTAssertEqual(fired(["R-410A"], on: "冷媒はR-410Aを使います"), ["R-410A"])
        XCTAssertEqual(fired(["R-410A"], on: "冷媒はＲ－４１０Ａを使います"), ["R-410A"], "full-width letters")
        XCTAssertEqual(fired(["Tecumseh"], on: "このTecumsehのコンプレッサー"), ["Tecumseh"])
        XCTAssertEqual(fired(["Tecumseh"], on: "这是tecumseh压缩机"), ["Tecumseh"])
        XCTAssertEqual(fired(["R-410A冷媒"], on: "R-410A 冷媒を足します"), ["R-410A冷媒"],
                       "a space between the scripts is only typography")
        XCTAssertEqual(fired(["cart"], on: "先にcartridgeを交換します"), [], "still a whole word")
        XCTAssertEqual(fired(["410"], on: "型番は2410です"), [], "still a whole number")
    }

    func testAKeywordOfSeveralWordsWithoutSpaces() {
        XCTAssertEqual(fired(["価格 表"], on: "価格表を送ってください"), ["価格 表"], "said together, written together")
        XCTAssertEqual(fired(["価格 表"], on: "価格 表を送ってください"), ["価格 表"])
        XCTAssertEqual(fired(["価格 表"], on: "価格はこの表です"), [], "not together")
    }

    func testAKoreanKeywordFiresWithItsParticle() {
        for said in ["보증이 있나요?", "보증은 어떻게 되나요?", "보증을 받고 싶어요", "보증에 대해 알려 주세요",
                     "보증에서는 뭐가 빠지나요?", "이거 보증도 돼요?", "그건 보증입니다", "보증이에요?", "보증 기간은요?"] {
            XCTAssertEqual(fired(["보증"], on: said), ["보증"], said)
        }
        XCTAssertEqual(fired(["컴프레서"], on: "컴프레서가 고장 났어요"), ["컴프레서"])
        XCTAssertEqual(fired(["필터"], on: "새 필터로 바꿨어요"), ["필터"])
        XCTAssertEqual(fired(["가격 표"], on: "가격 표를 보내 주세요"), ["가격 표"], "on the last word of several")
    }

    func testAKoreanKeywordDoesNotFireInsideAnotherWord() {
        XCTAssertEqual(fired(["보증"], on: "보증서를 보여 주세요"), [], "a certificate")
        XCTAssertEqual(fired(["보증"], on: "보증금이 얼마예요?"), [], "a deposit")
        XCTAssertEqual(fired(["보증"], on: "무보증이에요"), [], "not the end of a word")
        XCTAssertEqual(fired(["차"], on: "차이가 뭐예요?"), [], "이 follows a consonant, so 차이 is another word")
        XCTAssertEqual(fired(["차"], on: "차가 고장 났어요"), ["차"])
        XCTAssertEqual(fired(["가격 표"], on: "가격은 표에 있어요"), [], "a particle between the words")
    }

    func testALatinKeywordInsideAKoreanSentence() {
        XCTAssertEqual(fired(["R-410A"], on: "냉매는 R-410A를 씁니다"), ["R-410A"])
        XCTAssertEqual(fired(["Tecumseh"], on: "Tecumseh가 만든 거예요"), ["Tecumseh"])
        XCTAssertEqual(fired(["cart"], on: "cartridge를 바꾸세요"), [])
    }

    func testHoldsOrderAndRepeatsWithoutSpaces() {
        var matcher = KeywordMatcher(keywords: ["保証", "返品", "보증", "保証 "])
        XCTAssertEqual(matcher.keywords, ["保証", "返品", "보증"], "a repeat is dropped")
        XCTAssertEqual(matcher.match("返品と保証について", at: t0), ["返品", "保証"], "in the order said")
        XCTAssertEqual(matcher.match("保証期間は", at: t0.addingTimeInterval(30)), [], "held")
        XCTAssertEqual(matcher.match("보증이", at: t0.addingTimeInterval(30)), ["보증"], "the others are not")
        XCTAssertEqual(matcher.match("보증은", at: t0.addingTimeInterval(31)), [], "held whatever the particle")
        XCTAssertEqual(matcher.match("保証期間は", at: t0.addingTimeInterval(60)), ["保証"])
    }
}
