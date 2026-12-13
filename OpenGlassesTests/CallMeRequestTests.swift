import XCTest
@testable import OpenGlasses

/// Plan NP P0: recognising "call me Sam" in English, and keeping it out of the memory nudge.
final class CallMeRequestTests: XCTestCase {

    func testSetName() {
        let cases: [(String, String)] = [
            ("call me Sam", "Sam"), ("Call me Sam.", "Sam"), ("please call me Sam", "Sam"),
            ("You can call me Sam", "Sam"), ("just call me Sammy!", "Sammy"),
            ("my name is Sam", "Sam"), ("My name's actually Sam", "Sam"), ("my name’s Sam", "Sam"),
            ("my name is actually Mary Jane", "Mary Jane"), ("I go by Sam", "Sam"),
            ("Actually, call me Sam from now on", "Sam"), ("Hey, call me Sam instead", "Sam"),
            ("ok call me Sam please", "Sam"), ("call me Sam, thanks", "Sam"),
            ("change my name to Sam", "Sam"), ("Actually my name's Alex, not Sam", "Alex"), ("I'd like to be called Sam", "Sam"),
        ]
        for (text, name) in cases {
            XCTAssertEqual(CallMeRequest.parse(text), .setName(name), text)
        }
    }

    func testTheNameKeepsItsCase() {
        XCTAssertEqual(CallMeRequest.parse("CALL ME McKenzie"), .setName("McKenzie"))
    }

    func testNotANameRequest() {
        for text in ["call me later", "Call me a taxi", "call me back tomorrow", "call me when you're done",
                     "call me at 5", "my name is not important", "call me", "what's my name?", "call me Sam?",
                     "can you call me Sam?", "My daughter's name is Mia", "remind me to call Sam",
                     "I prefer tea", "Call mum"] {
            XCTAssertNil(CallMeRequest.parse(text), text)
        }
    }

    func testClearAndAsk() {
        XCTAssertEqual(CallMeRequest.parse("stop calling me Sam"), .clearName)
        XCTAssertEqual(CallMeRequest.parse("Forget my name."), .clearName)
        XCTAssertEqual(CallMeRequest.parse("don't use my name"), .clearName)
        XCTAssertEqual(CallMeRequest.parse("change my name"), .askToChange)
        XCTAssertEqual(CallMeRequest.parse("Change what you call me"), .askToChange)
    }

    // MARK: - The memory nudge

    func testANameRequestIsNeverOfferedToMemory() {
        for text in ["call me Sam", "My name is Sam", "my name's actually Sam", "Remember that my name is Sam",
                     "remember my name is Sam", "stop calling me Sam"] {
            XCTAssertNil(MemoryNudgeAnalyzer.nudge(for: CompletedTurn(userText: text)), text)
        }
    }

    func testOtherFactsStillNudge() {
        XCTAssertNotNil(MemoryNudgeAnalyzer.nudge(for: CompletedTurn(userText: "My daughter's name is Mia")))
        XCTAssertNotNil(MemoryNudgeAnalyzer.nudge(for: CompletedTurn(userText: "Remember that the bins go out on Tuesday")))
    }
}
