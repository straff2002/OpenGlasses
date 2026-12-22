import XCTest
@testable import OpenGlasses

final class ConversationSearchTests: XCTestCase {

    private func thread(_ title: String, _ messages: [(String, String)] = []) -> ConversationThread {
        var thread = ConversationThread(mode: "direct", title: title)
        thread.messages = messages.map { ConversationMessage(role: $0.0, content: $0.1) }
        return thread
    }

    func testFindsByTitleWithNoMessageToOpenAt() async {
        let boiler = thread("Boiler service", [("user", "When is it due?")])
        let hits = await ConversationSearch.hits(for: "boiler", in: [boiler, thread("Fence")])
        XCTAssertEqual(hits, [.init(threadID: boiler.id, messageID: nil, excerpt: nil)])
    }

    func testFindsWhatWasSaidAndPointsAtTheMessage() async {
        let trip = thread("Trip", [("user", "Where shall we eat?"), ("assistant", "Try the tram stop café in Lisbon.")])
        let hits = await ConversationSearch.hits(for: "lisbon", in: [trip])
        XCTAssertEqual(hits.first?.messageID, trip.messages[1].id)
        XCTAssertEqual(hits.first?.excerpt, "Try the tram stop café in Lisbon.")
    }

    func testEveryWordMustBeSomewhereInTheConversation() async {
        let trip = thread("Lisbon", [("user", "Book the tram")])
        let both = await ConversationSearch.hits(for: "tram lisbon", in: [trip])
        XCTAssertEqual(both.count, 1)
        let one = await ConversationSearch.hits(for: "tram porto", in: [trip])
        XCTAssertEqual(one, [])
    }

    func testIgnoresCaseAndAccentsAndFindsTextWithoutSpaces() async {
        let accents = thread("A", [("user", "Un CAFÉ, s'il vous plaît")])
        let chinese = thread("B", [("user", "明天去里斯本坐电车")])
        let accentHits = await ConversationSearch.hits(for: "cafe plait", in: [accents, chinese])
        XCTAssertEqual(accentHits.map(\.threadID), [accents.id])
        let chineseHits = await ConversationSearch.hits(for: "里斯本", in: [accents, chinese])
        XCTAssertEqual(chineseHits.map(\.threadID), [chinese.id])
    }

    func testPicksTheMessageWithMostWordsThenTheNewest() async {
        let t = thread("A", [("user", "tram"), ("assistant", "the tram to Lisbon"), ("user", "tram again")])
        let both = await ConversationSearch.hits(for: "tram lisbon", in: [t])
        XCTAssertEqual(both.first?.messageID, t.messages[1].id)
        let one = await ConversationSearch.hits(for: "tram", in: [t])
        XCTAssertEqual(one.first?.messageID, t.messages[2].id)
    }

    func testBlankQueryAndSystemMessagesFindNothing() async {
        let t = thread("A", [("system", "hidden instructions")])
        let blank = await ConversationSearch.hits(for: "  \n ", in: [t])
        XCTAssertEqual(blank, [])
        let system = await ConversationSearch.hits(for: "hidden", in: [t])
        XCTAssertEqual(system, [])
    }

    func testKeepsTheOrderGiven() async {
        let threads = (1...3).map { thread("Boiler \($0)") }
        let hits = await ConversationSearch.hits(for: "boiler", in: threads)
        XCTAssertEqual(hits.map(\.threadID), threads.map(\.id))
    }

    func testExcerptOfALongMessageIsCutAroundTheMatch() {
        let text = String(repeating: "before ", count: 50) + "Lisbon\n\n" + String(repeating: "after ", count: 50)
        let excerpt = ConversationSearch.excerpt(of: text, around: ["lisbon"])
        XCTAssertTrue(excerpt.hasPrefix("…before "), excerpt)
        XCTAssertTrue(excerpt.contains("before Lisbon after"), excerpt)
        XCTAssertTrue(excerpt.hasSuffix("…"), excerpt)
        XCTAssertLessThanOrEqual(excerpt.count, 162)
    }

    func testEmphasisMarksEveryMatchAndLeavesTheWordsAlone() {
        let marked = ConversationSearch.emphasized("Tram, then a tram", words: ["tram"])
        XCTAssertEqual(String(marked.characters), "Tram, then a tram")
        let bold = marked.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
            .map { String(marked[$0.range].characters) }
        XCTAssertEqual(bold, ["Tram", "tram"])
    }
}
