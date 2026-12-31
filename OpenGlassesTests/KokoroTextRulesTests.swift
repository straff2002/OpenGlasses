import XCTest
@testable import OpenGlasses

/// Which text gets Kokoro's Chinese number rules, and the English it is read in.
final class KokoroTextRulesTests: XCTestCase {

    func testEnglishNumbersStayEnglish() {
        for text in ["It's 18 degrees Celsius.", "18", "", "Reminder set for October 12, quarter past 4.",
                     "The word 你好 means hello, said 3 times.", "Taupō is 380 km away."] {
            XCTAssertFalse(KokoroTextRules.readsNumbersInChinese(text), text)
        }
    }

    func testChineseNumbersStayChinese() {
        for text in ["今天是12月31日，气温18度。", "用iPhone拍3张照片。"] {
            XCTAssertTrue(KokoroTextRules.readsNumbersInChinese(text), text)
        }
    }

    /// `en-us` writes "er" as a sound the model doesn't have, and it is dropped.
    func testTheEnglishIsOneTheModelHasEverySoundFor() {
        XCTAssertEqual(KokoroTextRules.englishLanguage, "en")
    }
}
