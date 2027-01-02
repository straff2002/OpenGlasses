import XCTest
@testable import OpenGlasses

/// A few words said over a reply: which of them leave it going, pause it or pick it up again, and
/// which are the wearer's turn.
final class ReplyInterjectionTests: XCTestCase {

    private func reading(_ text: String, _ language: String = "en", held: Bool = false,
                         asking: Bool = false) -> ReplyInterjection {
        ReplyInterjection.reading(text, language: language, moment: .init(isHeld: held, isAsking: asking))
    }

    func testAgreeingIsNotATurn() {
        for said in ["yeah", "Okay.", "okay, got it", "oh right, I see", "Mm hmm", "yeah yeah yeah"] {
            XCTAssertEqual(reading(said), .nod, said)
        }
    }

    func testAskingItToWait() {
        for said in ["wait", "Hold on.", "no, wait", "hold on a second please", "okay, hold on", "pause"] {
            XCTAssertEqual(reading(said), .wait, said)
        }
    }

    func testAskingItToCarryOn() {
        for said in ["go on", "okay, go on", "carry on, sorry", "You were saying"] {
            XCTAssertEqual(reading(said), .goOn, said)
        }
    }

    /// The phrase has to be all that was said.
    func testAnythingMoreIsATurn() {
        for said in ["hold on, which one was that", "okay, got it, what about Tuesday", "wait for the bus",
                     "yeah but not today", "go on to the next one", "no", "thanks"] {
            XCTAssertEqual(reading(said), .turn, said)
        }
    }

    func testAQuestionMarkMakesItAQuestion() {
        for said in ["right?", "okay？", "hold on?"] { XCTAssertEqual(reading(said), .turn, said) }
    }

    /// Words arrive one at a time, and the first of them is not a turn yet.
    func testTheStartOfAPhraseIsUnfinished() {
        for said in ["give me a", "go", "okay keep", "you were"] {
            XCTAssertEqual(reading(said), .unfinished, said)
        }
        XCTAssertEqual(reading(""), .turn)
    }

    /// "Shall I book it?" "Yes." The model is waiting for that answer.
    func testYesToAQuestionIsAnAnswer() {
        XCTAssertEqual(reading("yes", asking: true), .turn)
        XCTAssertEqual(reading("go ahead", asking: true), .turn)
        XCTAssertEqual(reading("hold on", asking: true), .wait)
    }

    func testEachLanguageHasItsOwnWordsAndEnglishBesideThem() {
        let said: [(String, String, ReplyInterjection)] = [
            ("de-DE", "ja, genau", .nod), ("de-DE", "Moment mal", .wait), ("de-DE", "mach weiter", .goOn),
            ("fr-FR", "d'accord", .nod), ("fr-FR", "attendez une seconde", .wait), ("fr-FR", "vas-y", .goOn),
            ("ja-JP", "なるほど", .nod), ("ja-JP", "ちょっと待って", .wait), ("ja-JP", "続けてください", .goOn),
            ("zh-CN", "好的", .nod), ("zh-CN", "等一下", .wait), ("zh-CN", "继续说", .goOn),
            ("ko-KR", "알겠어요", .nod), ("ko-KR", "잠깐만요", .wait), ("ko-KR", "계속해 줘", .goOn),
            ("ko-KR", "hold on", .wait), ("de-DE", "okay go on", .goOn),
            ("ja-JP", "明日の天気は", .turn), ("de-DE", "was ist mit morgen", .turn),
        ]
        for (language, text, meaning) in said { XCTAssertEqual(reading(text, language), meaning, "\(language) \(text)") }
    }

    /// A language whose words are missing would end the reply at every "okay" in it.
    /// "Okay, goodbye" hangs up and "ya basta" stops, though each opens with a word that alone does
    /// nothing. Only a procedure's "carry on" and "just carry on" are the same words, and the app keeps
    /// them apart (`AppState.replyMoment`).
    func testACommandThatOpensWithAReplyWordIsNotReadAsOne() {
        let ours: [CommandPhrases.Group] = [.replyNod, .replyWait, .replyGoOn]
        let table = CommandPhrases.shipped
        var checked = 0
        for (language, row) in table.rows {
            func units(_ phrase: String) -> [String] { PhraseMatcher.units(phrase, unspaced: row.isUnspaced) }
            let words = ours.compactMap { row.groups[$0] }.flatMap { $0.phrases + $0.around }
            let openings = Set(words.compactMap { units($0).first })
            for (group, set) in row.groups where group.view == nil
                && !(ours + [.stepNext, .talkThroughJustGo]).contains(group) {
                for phrase in set.phrases where units(phrase).first.map(openings.contains) == true {
                    checked += 1
                    let read = ReplyInterjection.reading(phrase, language: language, moment: .init())
                    XCTAssertTrue(read == .turn || read == .unfinished, "\(language): \(phrase) (\(group.name)) is \(read)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 100)
    }

    func testEveryLanguageTheAppListensInHasAllThree() {
        for language in CommandPhrases.shipped.rows.keys {
            for group in [CommandPhrases.Group.replyNod, .replyWait, .replyGoOn] {
                XCTAssertNotNil(CommandPhrases.shipped.own(group, language: language), "\(language) \(group.name)")
            }
        }
    }

    // MARK: - How much was heard

    func testHeardStopsAtAWholeWord() {
        let cut = ReplyHeard("The first is red. The second is blue.", fraction: 0.5)
        XCTAssertEqual(cut.heard, "The first is red.")
        XCTAssertEqual(cut.rest, "The second is blue.")
        XCTAssertEqual(ReplyHeard("One two", fraction: 0).heard, "")
        XCTAssertEqual(ReplyHeard("One two", fraction: 0.2).heard, "", "half of the first word is none of it")
        XCTAssertEqual(ReplyHeard("One two", fraction: 1).rest, "")
        XCTAssertEqual(ReplyHeard("One two", fraction: 7).rest, "")
    }

    func testAScriptWithoutSpacesIsCutWhereItStopped() {
        let cut = ReplyHeard("今日は晴れです。明日は雨です。", fraction: 0.5)
        XCTAssertEqual(cut.heard + cut.rest, "今日は晴れです。明日は雨です。")
        XCTAssertEqual(cut.heard.count, 7)
    }

    func testAReplySaidInPartsIsJoined() {
        let cut = ReplyHeard(before: "One is red.", playing: "Two is blue.", fraction: 0, after: "Three is green.")
        XCTAssertEqual(cut.heard, "One is red.")
        XCTAssertEqual(cut.rest, "Two is blue. Three is green.")
        XCTAssertEqual(cut.whole, "One is red. Two is blue. Three is green.")
    }

    func testAReplyIsAskingOnlyAsItsQuestionIsSaid() {
        let reply = "Your bus is at four. It leaves from stop B. Shall I set a reminder?"
        XCTAssertFalse(ReplyHeard(reply, fraction: 0.1).isAsking)
        XCTAssertTrue(ReplyHeard(reply, fraction: 0.8).isAsking)
        XCTAssertTrue(ReplyHeard(reply, fraction: 1).isAsking)
        XCTAssertFalse(ReplyHeard("Your bus is at four.", fraction: 0.9).isAsking)
        let japanese = "バスは四時です。三番から出ます。予約しますか？"
        XCTAssertFalse(ReplyHeard(japanese, fraction: 0.1).isAsking)
        XCTAssertTrue(ReplyHeard(japanese, fraction: 0.8).isAsking)
    }
}
