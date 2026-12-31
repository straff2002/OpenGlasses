import XCTest
@testable import OpenGlasses

/// Mistral models that reason: the list-shaped `content` they answer with, and the effort and
/// output cap they are asked with. Fixtures follow Mistral's reasoning guide and model pages as
/// read 2027-01-01; not run against a live key.
final class MistralReasoningTests: XCTestCase {

    private static let answer = "It opens at nine."

    /// The guide's shape: the thinking first, then the answer.
    private let reasonedContent: [[String: Any]] = [
        ["type": "thinking", "thinking": [["type": "text", "text": "The user asks about hours."]]],
        ["type": "text", "text": "It opens at nine."],
    ]

    private func reply(_ content: Any, finish: String = "stop") -> [String: Any] {
        ["choices": [["finish_reason": finish, "message": ["role": "assistant", "content": content]] as [String: Any]]]
    }

    private func config(_ model: String, effort: ReasoningEffort? = nil) -> ModelConfig {
        var config = ModelConfig.defaultConfig(for: .mistral)
        config.model = model
        config.reasoningEffort = effort?.rawValue
        return config
    }

    private func resolve(_ model: String, tools: Bool = true, _ effort: ReasoningEffort? = nil,
                         learned: Bool = false) -> ReasoningPolicy.Resolution {
        ReasoningPolicy.resolve(provider: .mistral, model: model, route: .chatCompletions,
                                toolsAttached: tools, requested: effort?.rawValue,
                                learnedToolRejection: learned)
    }

    // MARK: - Reading the reply

    func testTextIsReadFromAStringOrAList() {
        XCTAssertEqual(ChatMessageContent.text("Hello"), "Hello")
        XCTAssertEqual(ChatMessageContent.text(reasonedContent), Self.answer)
        XCTAssertEqual(ChatMessageContent.text([["type": "text", "text": "Nine"], ["type": "reference", "reference_ids": [1]],
                                                ["type": "text", "text": " o'clock."]] as [[String: Any]]),
                       "Nine o'clock.")
        // It only thought: no answer, but not an unreadable reply either.
        XCTAssertEqual(ChatMessageContent.text([reasonedContent[0]]), "")
        XCTAssertNil(ChatMessageContent.text(nil))
        XCTAssertNil(ChatMessageContent.text(NSNull()))
    }

    func testFlattenedMessageKeepsToolCallsAndLeavesOtherShapesAlone() {
        let calls: [[String: Any]] = [["id": "abc123XYZ", "type": "function",
                                       "function": ["name": "get_weather", "arguments": "{}"]]]
        let flat = ChatMessageContent.flattened(["role": "assistant", "content": reasonedContent, "tool_calls": calls])
        XCTAssertEqual(flat["content"] as? String, Self.answer)
        XCTAssertEqual((flat["tool_calls"] as? [[String: Any]])?.first?["id"] as? String, "abc123XYZ")

        let plain: [String: Any] = ["role": "assistant", "content": "Hi"]
        XCTAssertTrue(NSDictionary(dictionary: ChatMessageContent.flattened(plain)).isEqual(to: plain))
        let empty: [String: Any] = ["role": "assistant", "content": NSNull(), "tool_calls": calls]
        XCTAssertTrue(NSDictionary(dictionary: ChatMessageContent.flattened(empty)).isEqual(to: empty))
    }

    /// Every reader of a buffered Chat Completions reply, given the list shape.
    func testEveryBufferedReaderFindsTheAnswer() throws {
        let summary = try TimelineSummaryReply.chatCompletions(reply(reasonedContent))
        XCTAssertEqual(summary.text, Self.answer)
        XCTAssertTrue(summary.finishedNormally)

        let data = try JSONSerialization.data(withJSONObject: reply(reasonedContent))
        XCTAssertEqual(try DraftCloudTransport.text(from: data, provider: .mistral), Self.answer)

        var structured = reasonedContent
        structured[1]["text"] = "{\"condition\":\"good\"}"
        let json = try JSONSerialization.data(withJSONObject: reply(structured))
        XCTAssertEqual(StructuredVisionParser.openAI(json)?["condition"] as? String, "good")
    }

    // MARK: - What is asked for

    /// These models reason at `high` when nothing is sent, inside the tool turn's 1024-token cap.
    func testAutomaticSendsLowAndRaisesTheCap() {
        for model in ["mistral-5-flash", "mistral-5-0-flash", "mistral-5-nano", "mistral-5-0-nano",
                      "mistral-large-4", "mistral-large-4-0", " Mistral-5-Flash "] {
            for tools in [true, false] {
                let r = resolve(model, tools: tools)
                XCTAssertEqual(r.wire, .reasoningEffort(.low), "\(model) tools=\(tools)")
                XCTAssertEqual(r.reason, .automaticThinkingModel, model)
                XCTAssertEqual(r.outputCap(base: 1024), ReasoningPolicy.reasoningOutputFloor, model)
                XCTAssertEqual(r.outputCap(base: 8000), 8000, model)
            }
        }
    }

    /// `none` is a 400 on these models, so no saved level and no learned refusal may produce it.
    func testAnExplicitLevelBecomesOneTheModelTakes() {
        typealias Row = (requested: ReasoningEffort, five: ReasoningEffort, large: ReasoningEffort)
        let rows: [Row] = [(.none, .low, .low), (.minimal, .low, .low), (.low, .low, .low),
                           (.medium, .low, .medium), (.high, .high, .high), (.xhigh, .high, .high)]
        for row in rows {
            for learned in [false, true] {
                XCTAssertEqual(resolve("mistral-5-flash", row.requested, learned: learned).wire,
                               .reasoningEffort(row.five), "\(row.requested)")
                XCTAssertEqual(resolve("mistral-large-4-0", row.requested, learned: learned).wire,
                               .reasoningEffort(row.large), "\(row.requested)")
            }
        }
        for model in ["mistral-5-flash", "mistral-5-nano", "mistral-large-4-0"] {
            XCTAssertFalse(ReasoningPolicy.chatModelAcceptsNone(provider: .mistral, model: model), model)
        }
    }

    /// Models that can answer without reasoning are sent what they were before: nothing, unless
    /// the wearer chose a level, which then brings room for the answer.
    func testOtherMistralModelsAndOtherHostsAreUntouched() {
        for model in ["mistral-medium-latest", "mistral-small-latest", "mistral-large-2512", "ministral-8b-2512"] {
            XCTAssertEqual(resolve(model).wire, .omit, model)
            XCTAssertEqual(resolve(model).outputCap(base: 1024), 1024, model)
            XCTAssertEqual(resolve(model, .high).wire, .reasoningEffort(.high), model)
            XCTAssertEqual(resolve(model, .high).outputCap(base: 1024), ReasoningPolicy.reasoningOutputFloor, model)
            XCTAssertTrue(ReasoningPolicy.chatModelAcceptsNone(provider: .mistral, model: model), model)
        }
        for provider in [LLMProvider.custom, .openrouter] {
            XCTAssertNil(ReasoningPolicy.alwaysReasoningFamily(provider: provider, model: "mistral-5-flash"))
        }
    }

    /// The intent classifier asks for five tokens; a level saved for conversation is not carried in.
    func testOneShotRequestsGetTheLowestEffortAndARaisedCap() {
        for cap in [5, 512, 1024] {
            var body: [String: Any] = ["model": "mistral-5-flash", "max_tokens": cap]
            LLMService.applyOneShotReasoning(to: &body, config: config("mistral-5-flash", effort: .high))
            XCTAssertEqual(body["max_tokens"] as? Int, ReasoningPolicy.reasoningOutputFloor, "cap \(cap)")
            XCTAssertEqual(body["reasoning_effort"] as? String, "low")
            XCTAssertNil(body["include_reasoning"], "Groq's own parameter")
        }
        var untouched: [String: Any] = ["model": "mistral-small-latest", "max_tokens": 5]
        LLMService.applyOneShotReasoning(to: &untouched, config: config("mistral-small-latest"))
        XCTAssertEqual(untouched["max_tokens"] as? Int, 5)
        XCTAssertNil(untouched["reasoning_effort"])
    }
}
