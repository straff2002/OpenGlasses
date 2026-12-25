import XCTest
@testable import OpenGlasses

/// The test answer is the only evidence that an entry is installed.
final class ShortcutEntryTestAnswerTests: XCTestCase {

    func testTheTestInputIsFixed() {
        XCTAssertEqual(ShortcutEntryTestAnswer.testInput, "avenkin-test")
    }

    func testEverySpellingOfTheVersionIsRead() {
        for text in ["Avenkin Example Read 3", "Avenkin Example Read v3", "Avenkin Example Read V3",
                     "Avenkin Example Read version 3", "Avenkin Example Read Version 3",
                     "  \n Avenkin Example Read 3 \n", "Avenkin Example Read\n3", "Avenkin Example Read\r\nversion 3"] {
            let answer = ShortcutEntryTestAnswer.parse(text)
            XCTAssertEqual(answer?.name, "Avenkin Example Read", text)
            XCTAssertEqual(answer?.version, 3, text)
        }
        XCTAssertEqual(ShortcutEntryTestAnswer.parse("Avenkin Example Read 12")?.version, 12)
    }

    func testANameThatEndsInANumberKeepsIt() {
        let answer = ShortcutEntryTestAnswer.parse("Avenkin Example 2 5")
        XCTAssertEqual(answer?.name, "Avenkin Example 2")
        XCTAssertEqual(answer?.version, 5)
    }

    func testAnythingElseIsNotATestAnswer() {
        for text in ["", " \n ", "Avenkin Example Read", "Avenkin Example Read 0", "Avenkin Example Read v0",
                     "Avenkin Example Read -1", "Avenkin Example Read +1", "Avenkin Example Read 1.5",
                     "Avenkin Example Read v", "3", "v3", "version 3", "Avenkin Example Read 3 now",
                     "Avenkin Example Read 99999999999999999999"] {
            XCTAssertNil(ShortcutEntryTestAnswer.parse(text), text)
        }
    }
}
