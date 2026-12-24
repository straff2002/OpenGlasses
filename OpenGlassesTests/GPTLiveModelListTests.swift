import XCTest
@testable import OpenGlasses

/// Plan OQ — GPT-Live models in the pickers and in a saved live model, with the connection offered
/// and not.
final class GPTLiveModelListTests: XCTestCase {
    private let today = ModelShutdown(year: 2026, month: 12, day: 24).date

    private func status(_ id: String, gptLive: Bool) -> ModelChoiceStatus {
        ModelChoiceStatus.of(provider: .openai, id: id, kind: ModelKindClassifier.kind(provider: .openai, id: id),
                             for: .live, today: today, gptLive: gptLive)
    }

    private func saved(_ provider: String, _ model: String) throws -> RealtimeModelConfig {
        try XCTUnwrap(ModelRoleCatalog.liveModel(providerID: provider, model: model, apiKey: "k", id: "live"))
    }

    func testNoGPTLiveModelIsChoosableWhileTheConnectionIsNotOffered() {
        for id in ["gpt-live-1", "gpt-live-1.1", "gpt-live-1.2", "gpt-live-2"] {
            XCTAssertEqual(status(id, gptLive: false), .needsConnection, id)
            XCTAssertFalse(ModelTransport.canUse(provider: .openai, id: id, for: .live), "the default, \(id)")
        }
    }

    func testWithTheConnectionTheReachableOnesAreChoosable() {
        for id in ["gpt-live-1.1", "gpt-live-1.2", "gpt-live-1.2-2026-12-01"] {
            XCTAssertTrue(status(id, gptLive: true).isChoosable, id)
        }
        XCTAssertEqual(status("gpt-live-1", gptLive: true), .needsConnection)
        XCTAssertEqual(status("gpt-realtime-translate", gptLive: true), .needsConnection)
        XCTAssertEqual(status("gpt-live-transcribe", gptLive: true), status("gpt-live-transcribe", gptLive: false))
        XCTAssertFalse(status("gpt-live-transcribe", gptLive: true).isChoosable)
        XCTAssertTrue(status("gpt-realtime-2.1", gptLive: true).isChoosable)
        XCTAssertFalse(ModelTransport.canUse(provider: .openai, id: "gpt-live-1.2", for: .dictation, gptLive: true))
    }

    func testTheChatPickersLabelFollowsTheConnection() {
        func label(_ gptLive: Bool) -> String {
            ModelChoiceStatus.assistantSectionLabel(provider: .openai, id: "gpt-live-1.2", kind: .realtime,
                                                    today: today, gptLive: gptLive)
        }
        XCTAssertEqual(label(true), ModelKind.realtime.label)
        XCTAssertEqual(label(false), "\(ModelKind.realtime.label) · Needs a connection the app doesn't have yet")
    }

    func testASavedModelIsDimmedUntilTheConnectionIsOffered() throws {
        let model = try saved("openai", "gpt-live-1.2")
        XCTAssertEqual(ModelRoleCatalog.liveModelStatus(model, today: today), .needsConnection)
        XCTAssertTrue(ModelRoleCatalog.liveModelStatus(model, today: today, gptLive: true).isChoosable)
    }

    func testASavedModelGetsTheConnectionItsIDNeeds() throws {
        let live = try saved("openai", "gpt-live-1.2")
        XCTAssertEqual(live.profile, .openAILiveV1)
        XCTAssertEqual(live.endpoint, "https://api.openai.com/v1/live/sessions")
        XCTAssertEqual(live.route, .openAILiveSession)
        let request = try live.request(build: .release)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, live.endpoint)

        let realtime = try saved("openai", "gpt-realtime-2.1")
        XCTAssertEqual(realtime.profile, .openAIRealtimeV1)
        XCTAssertEqual(realtime.endpoint, RealtimeConnectionConfiguration.openAIEndpoint)
        XCTAssertEqual(realtime.route, .openAIRealtimeSession)
    }

    func testTheKeyIsNotSentToAnotherAddress() throws {
        var live = try saved("openai", "gpt-live-1.2")
        live.endpoint = "https://api.example.com/v1/live/sessions"
        XCTAssertThrowsError(try live.request(build: .release))
    }

    func testVisionFollowsTheModel() throws {
        XCTAssertEqual(try saved("openai", "gpt-live-1.2").capabilities?.vision, true)
        XCTAssertEqual(try saved("openai", "gpt-live-1.1").capabilities?.vision, false)
    }

    func testTheProfileIsNotOfferedAnywhereYet() {
        for provider in ["openai", "compatible", "gemini", "qwen"] {
            XCTAssertFalse(RealtimeProviderCatalog.profiles(for: provider).contains(.openAILiveV1), provider)
        }
    }

    /// GPT-Live is not a JSON socket, so the socket engine has nothing to run it with.
    func testTheSocketEngineHasNoAdapterForIt() throws {
        let model = try saved("openai", "gpt-live-1.2")
        XCTAssertThrowsError(try RealtimeAdapterRegistry.make(for: model))
    }
}
