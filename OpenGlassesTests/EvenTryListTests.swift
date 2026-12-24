import XCTest
@testable import OpenGlasses

/// What an Even G2 tester is asked to try, and the ticks they keep.
final class EvenTryListTests: XCTestCase {

    func testTheChecksAreTheFirstPassInOrder() {
        XCTAssertEqual(EvenTryList.items.map(\.id),
                       ["find", "signIn", "testCard", "tap", "answer", "fiveMinutes", "theirApp", "wakeWord"])
        XCTAssertTrue(EvenTryList.items.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
    }

    func testTicksAreKeptInTheListsOrder() {
        let first = EvenTryList.toggled("tap", in: [])
        XCTAssertEqual(first, ["tap"])
        let both = EvenTryList.toggled("find", in: EvenTryList.ticked(from: first))
        XCTAssertEqual(both, ["find", "tap"])
        XCTAssertEqual(EvenTryList.toggled("tap", in: Set(both)), ["find"])
    }

    func testAnUnknownTickIsDropped() {
        XCTAssertEqual(EvenTryList.ticked(from: ["tap", "gone"]), ["tap"])
        XCTAssertEqual(EvenTryList.ticked(from: nil), [])
        XCTAssertEqual(EvenTryList.storageKey, "evenTriedItems")
    }

    func testTheWordsSayWhatToDoAndNotHowFinishedItIs() {
        for item in EvenTryList.items {
            let words = (item.title + " " + item.detail).lowercased()
            for label in ["beta", "experimental", "early", "untested", "not yet", "coming soon"] {
                XCTAssertFalse(words.contains(label), item.id)
            }
        }
    }
}
