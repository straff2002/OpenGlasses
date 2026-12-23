import XCTest
@testable import OpenGlasses

/// GLM on z.ai thinks before every answer unless told not to, and the thinking comes out of
/// `max_tokens`. Run against the subscription endpoint on 2026-12-21: glm-5.3 spent 470 to 1,200
/// thinking tokens on one short spoken question inside the 1,024 cap (once leaving one character);
/// with `thinking: {"type": "disabled"}` it spent none.
final class ZaiThinkingTests: XCTestCase {

    private func config(_ provider: LLMProvider, _ model: String, effort: ReasoningEffort? = nil) -> ModelConfig {
        var config = ModelConfig.defaultConfig(for: provider)
        config.model = model
        config.reasoningEffort = effort?.rawValue
        return config
    }

    func testAnAutomaticTurnHasItsThinkingSwitchedOff() {
        var body: [String: Any] = ["model": "glm-5.4", "max_tokens": 1024]
        LLMService.applyZaiThinking(to: &body, provider: .zai)
        XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertEqual(body["max_tokens"] as? Int, 1024)
    }

    func testNoneBecomesZaisOwnSwitch() {
        var body: [String: Any] = ["model": "glm-5.3", "reasoning_effort": "none"]
        LLMService.applyZaiThinking(to: &body, provider: .zai)
        XCTAssertNil(body["reasoning_effort"], "z.ai is told in its own words")
        XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
    }

    func testALevelTheUserChoseIsLeftAlone() {
        var body: [String: Any] = ["model": "glm-5.3", "reasoning_effort": "high"]
        LLMService.applyZaiThinking(to: &body, provider: .zai)
        XCTAssertEqual(body["reasoning_effort"] as? String, "high")
        XCTAssertNil(body["thinking"])
    }

    func testOtherProvidersAreNotSentZaisParameter() {
        for provider in [LLMProvider.openai, .groq, .qwen, .openrouter, .custom, .deepseek] {
            var body: [String: Any] = ["model": "glm-5.4"]
            LLMService.applyZaiThinking(to: &body, provider: provider)
            XCTAssertNil(body["thinking"], "\(provider)")
        }
    }

    /// Summaries, frame analysis and the classifier ask for small answers: thinking first would
    /// use them up.
    func testOneShotRequestsHaveItOffToo() {
        var body: [String: Any] = ["model": "glm-5.3-flash", "max_tokens": 200]
        LLMService.applyOneShotReasoning(to: &body, config: config(.zai, "glm-5.3-flash"))
        XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertEqual(body["max_tokens"] as? Int, 200)
    }
}
