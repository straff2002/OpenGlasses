import XCTest
@testable import OpenGlasses

/// Where a Claude turn carries the time, memory and passages, and which of its blocks are marked for
/// the cache.
final class AnthropicConversationLayoutTests: XCTestCase {

    private let model = "claude-opus-5-6"
    private let tools: [[String: Any]] = [["name": "get_weather", "input_schema": ["type": "object"]]]
    private let earlier: [[String: Any]] = [["role": "user", "content": "hello"],
                                            ["role": "assistant", "content": "Hi."]]
    private let call: [String: Any] = ["role": "assistant", "content": [
        ["type": "tool_use", "id": "a", "name": "get_weather", "input": [:] as [String: Any]]]]
    private let result: [String: Any] = ["role": "user", "content": [
        ["type": "tool_result", "tool_use_id": "a", "content": "18 degrees"]]]

    private func ask(_ text: String) -> [String: Any] { ["role": "user", "content": text] }

    private func layout(_ history: [[String: Any]], time: String? = "\n\nDATE: 10:41",
                        model: String? = nil) -> AnthropicConversationLayout {
        AnthropicConversationLayout(stable: "HEAD", volatile: time, history: history, model: model ?? self.model)
    }

    private func roles(_ messages: [[String: Any]]) -> [String] { messages.compactMap { $0["role"] as? String } }

    private func marks(_ messages: [[String: Any]]) -> [Int] {
        messages.indices.filter { index in
            (messages[index]["content"] as? [[String: Any]] ?? []).contains { $0["cache_control"] != nil }
        }
    }

    /// Without the marks, and a lone text block as the string it is short for.
    private func unmarked(_ messages: [[String: Any]]) -> NSArray {
        CacheMarks.removed(from: messages).map { message -> [String: Any] in
            guard let blocks = message["content"] as? [[String: Any]], blocks.count == 1,
                  let text = blocks[0]["text"] as? String else { return message }
            return ["role": message["role"] ?? "", "content": text]
        } as NSArray
    }

    func testWhatChangesGoesAfterTheQuestion() {
        let turn = layout(earlier + [ask("and now?")])
        XCTAssertEqual(turn.system.count, 1)
        XCTAssertEqual(turn.system[0]["text"] as? String, "HEAD")
        XCTAssertEqual(roles(turn.messages), ["user", "assistant", "user", "system"])
        XCTAssertEqual(turn.messages.last?["content"] as? String, "DATE: 10:41")
        XCTAssertEqual(marks(turn.marked(since: nil, tools: tools)), [2])
    }

    /// Thinking is only good over exactly what it was done over, so nothing before it may move.
    func testItStaysThereWhileToolsRun() {
        let first = layout(earlier + [ask("weather?")])
        let second = layout(earlier + [ask("weather?"), call, result])
        XCTAssertEqual(roles(second.messages), ["user", "assistant", "user", "system", "assistant", "user"])
        XCTAssertEqual(first.messages as NSArray, Array(second.messages.prefix(4)) as NSArray)
        XCTAssertEqual(marks(second.marked(since: first.start(tools: tools), tools: tools)), [2, 5])
    }

    /// What one turn writes to the cache is what the next one starts with, whatever the time is.
    func testTheNextTurnRepeatsTheLastOneUpToItsQuestion() {
        let first = layout(earlier + [ask("one")])
        let next = layout(earlier + [ask("one"), ["role": "assistant", "content": "1."], ask("two")],
                          time: "\n\nDATE: 10:42")
        XCTAssertEqual(first.system as NSArray, next.system as NSArray)
        let sent = first.marked(since: nil, tools: tools), again = next.marked(since: first.start(tools: tools), tools: tools)
        XCTAssertEqual(unmarked(Array(sent.prefix(3))), unmarked(Array(again.prefix(3))))
        XCTAssertEqual(marks(again), [4])
    }

    /// A conversation over its allowance starts later every turn. Marked, each turn would pay to write
    /// what none reads.
    func testAConversationThatStartsElsewhereIsNotMarked() {
        let first = layout(earlier + [ask("one")])
        let cut = layout([ask("one"), ["role": "assistant", "content": "1."], ask("two")])
        XCTAssertEqual(marks(cut.marked(since: first.start(tools: tools), tools: tools)), [])
        XCTAssertEqual(marks(layout(earlier + [ask("one")]).marked(since: first.start(tools: []), tools: tools)), [],
                       "nor one whose tools changed")
        // It steadies, and is marked again.
        let steady = layout([ask("one"), ["role": "assistant", "content": "1."], ask("two"), call, result])
        XCTAssertEqual(marks(steady.marked(since: cut.start(tools: tools), tools: tools)), [2, 5])
    }

    /// The question's photo is not sent again, which must not read as a changed conversation.
    func testAPhotoInTheQuestionDoesNotCountAsAChange() {
        let photo: [String: Any] = ["role": "user", "content": [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": "AA=="]],
            ["type": "text", "text": "what is this?"]]]
        let first = layout(earlier + [photo])
        XCTAssertEqual(marks(first.marked(since: nil, tools: tools)), [2])
        let next = layout(earlier + [ask("what is this?"), ["role": "assistant", "content": "A cat."], ask("sure?")])
        XCTAssertEqual(marks(next.marked(since: first.start(tools: tools), tools: tools)), [4])
    }

    func testAModelThatRefusesASystemMessageKeepsTheOldShape() {
        for model in ["claude-sonnet-5", "claude-haiku-4-5", "claude-opus-4-7", "claude-something-9"] {
            let turn = layout(earlier + [ask("and now?")], model: model)
            XCTAssertEqual(turn.system.count, 2, model)
            XCTAssertEqual(roles(turn.messages), ["user", "assistant", "user"], model)
            XCTAssertEqual(marks(turn.marked(since: nil, tools: tools)), [], model)
            XCTAssertNil(turn.start(tools: tools), model)
        }
    }

    func testTheModelsThatTakeOne() {
        for model in ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2",
                      "claude-opus-5-5-20260901", "anthropic.claude-opus-4-8", "claude-opus-5"] {
            XCTAssertTrue(AnthropicModelContract.takesSystemMessages(model), model)
        }
        XCTAssertFalse(AnthropicModelContract.takesSystemMessages("claude-sonnet-5"))
        XCTAssertFalse(AnthropicModelContract.takesSystemMessages("claude-opus-5-7"))
    }

    func testNothingToSayAndNothingAsked() {
        XCTAssertEqual(roles(layout([ask("hi")], time: " \n").messages), ["user"])
        XCTAssertEqual(roles(layout([ask("hi")], time: nil).messages), ["user"])
        XCTAssertEqual(layout([call, result]).system.count, 2, "no question to put it after")
        XCTAssertEqual(marks(layout([ask("")]).marked(since: nil, tools: tools)), [], "empty text can't be marked")
    }
}

/// The cache marks move from one request to the next, and change nothing the model reads.
enum CacheMarks {
    static func removed(from messages: [[String: Any]]) -> [[String: Any]] {
        messages.map { message in
            guard var blocks = message["content"] as? [[String: Any]] else { return message }
            for index in blocks.indices { blocks[index]["cache_control"] = nil }
            var message = message
            message["content"] = blocks
            return message
        }
    }
}
