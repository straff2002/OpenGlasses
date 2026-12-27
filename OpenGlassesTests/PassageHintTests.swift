import XCTest
@testable import OpenGlasses

/// Plan MO §5 step 4: the no-model card, the passage sentence that holds the query's words.
final class PassageHintTests: XCTestCase {

    private func passage(_ text: String, name: String, id: String, chunk: Int) -> HintPassage {
        HintPassage(documentId: id, documentName: name, chunkIndex: chunk, text: text)
    }

    func testTheSentenceWithMostOfTheQueryWins() {
        let passages = [
            passage("Our offices are in Leeds. Delivery is free on orders over 200.", name: "Terms", id: "t", chunk: 2),
            passage("Standard delivery takes 3 days. Express delivery to Leeds takes 1 day.", name: "Shipping", id: "s", chunk: 7),
        ]
        let hint = PassageHint.pick(from: passages, for: "How long does express delivery to Leeds take?")
        XCTAssertEqual(hint, PassageHint(text: "Express delivery to Leeds takes 1 day.", documentName: "Shipping",
                                         documentId: "s", chunkIndex: 7))
    }

    func testTiesGoToTheEarlierPassageThenTheEarlierSentence() {
        let passages = [
            passage("Intro text here. The warranty lasts five years. The warranty covers parts.", name: "A", id: "a", chunk: 0),
            passage("The warranty is transferable.", name: "B", id: "b", chunk: 1),
        ]
        let hint = PassageHint.pick(from: passages, for: "warranty")
        XCTAssertEqual(hint?.text, "The warranty lasts five years.")
        XCTAssertEqual(hint?.documentId, "a")
        XCTAssertEqual(hint?.chunkIndex, 0)
    }

    func testAKeywordFindsItsSentence() {
        let passages = [passage("Prices change in March. The price list is on page 4.", name: "Sales", id: "p", chunk: 3)]
        XCTAssertEqual(PassageHint.pick(from: passages, for: "price list")?.text, "The price list is on page 4.")
    }

    func testPluralsMatch() {
        let passages = [passage("All prices include tax.", name: "Sales", id: "p", chunk: 0)]
        XCTAssertEqual(PassageHint.pick(from: passages, for: "What is the price?")?.text, "All prices include tax.")
    }

    func testNoMatchIsNoCard() {
        let passages = [passage("Our offices are in Leeds.", name: "Terms", id: "t", chunk: 0)]
        XCTAssertNil(PassageHint.pick(from: passages, for: "What is the warranty?"))
        XCTAssertNil(PassageHint.pick(from: [], for: "What is the warranty?"))
        XCTAssertNil(PassageHint.pick(from: passages, for: "what is it"), "a query of stop words matches nothing")
    }

    // MARK: - A keyword where spaces don't set the word off

    private func card(_ keyword: String, in text: String) -> String? {
        PassageHint.pick(from: [passage(text, name: "D", id: "d", chunk: 0)], for: keyword, isKeyword: true)?.text
    }

    func testAKeywordFindsItsSentenceInJapaneseAndChinese() {
        XCTAssertEqual(card("保証", in: "営業時間は9時からです。保証期間は2年です。返品は30日以内です。"), "保証期間は2年です。")
        XCTAssertEqual(card("保修", in: "我们九点开门。保修期是两年。"), "保修期是两年。", "simplified")
        XCTAssertEqual(card("保固", in: "我們九點開門。保固期是兩年。"), "保固期是兩年。", "traditional")
        XCTAssertEqual(card("R-410A", in: "点検は年1回です。冷媒はR-410Aを使います。"), "冷媒はR-410Aを使います。")
        XCTAssertNil(card("カート", in: "カートリッジは半年ごとに交換します。"), "cart is not in cartridge on the card either")
    }

    func testAKeywordFindsItsSentenceInKorean() {
        XCTAssertEqual(card("보증", in: "영업은 9시에 시작합니다. 보증은 2년입니다."), "보증은 2년입니다.")
        XCTAssertNil(card("보증", in: "보증금은 없습니다."), "a deposit is another word")
    }

    func testAnEnglishKeywordPicksWhatItAlwaysDid() {
        let texts = ["Prices change in March. The price list is on page 4.", "The cartridge is new. Put it in the cart.",
                     "All prices include tax. The price is fixed.", "The list has a price. The price list is long."]
        for text in texts {
            for keyword in ["price list", "price", "cart", "warranty", "it"] {
                XCTAssertEqual(card(keyword, in: text),
                               PassageHint.pick(from: [passage(text, name: "D", id: "d", chunk: 0)], for: keyword)?.text,
                               "\(keyword): \(text)")
            }
        }
    }

    func testALongSentenceIsTrimmedToTheCardAtAWord() {
        let long = "The warranty covers the compressor, the fan motor, the control board, the expansion valve and the reversing valve for five years from installation."
        let hint = PassageHint.pick(from: [passage(long, name: "W", id: "w", chunk: 0)], for: "warranty")
        let text = hint?.text ?? ""
        XCTAssertLessThanOrEqual(text.count, HintLimits.passageCardMaxCharacters)
        XCTAssertTrue(long.hasPrefix(text))
        XCTAssertFalse(text.hasSuffix(","), "no dangling comma")
        XCTAssertEqual(text, "The warranty covers the compressor, the fan motor, the control board, the expansion valve")
    }
}
