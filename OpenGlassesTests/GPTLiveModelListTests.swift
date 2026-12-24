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
            XCTAssertFalse(ModelTransport.canUse(provider: .openai, id: id, for: .live, gptLive: false), id)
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
        XCTAssertEqual(ModelRoleCatalog.liveModelStatus(model, today: today, gptLive: false), .needsConnection)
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

    func testTheProtocolIsListedForOpenAIOnlyAndOnlyWhenOffered() {
        for provider in ["openai", "compatible", "gemini", "qwen"] {
            let off = RealtimeProviderCatalog.profiles(for: provider, gptLive: false)
            XCTAssertFalse(off.contains(.openAILiveV1), provider)
            let on = RealtimeProviderCatalog.profiles(for: provider, gptLive: true)
            XCTAssertEqual(on.contains(.openAILiveV1), provider == "openai", provider)
        }
    }

    // MARK: - What the form saves

    private func typed(_ model: String, profile: RealtimeProtocolProfile = .openAIRealtimeV1,
                       endpoint: String = RealtimeConnectionConfiguration.openAIEndpoint) -> RealtimeModelConfig {
        RealtimeModelConfig(id: "m", name: "OpenAI", providerID: "openai", profileID: profile.rawValue,
                            endpoint: endpoint, apiKey: "k", model: model, voice: "")
    }

    func testATypedLiveIDIsSavedOnTheLiveConnection() throws {
        for id in ["gpt-live-1.2", " gpt-live-1.1 ", "gpt-live-1.2-2026-12-01"] {
            let saved = try typed(id).validatedForSaving(isOffered: true)
            XCTAssertEqual(saved.profile, .openAILiveV1, id)
            XCTAssertEqual(saved.endpoint, "https://api.openai.com/v1/live/sessions", id)
        }
    }

    func testARealtimeIDGoesBackToTheSocket() throws {
        let live = typed("gpt-realtime-2.1", profile: .openAILiveV1, endpoint: GPTLiveSessionRequest.endpoint)
        let saved = try live.validatedForSaving(isOffered: true)
        XCTAssertEqual(saved.profile, .openAIRealtimeV1)
        XCTAssertEqual(saved.endpoint, RealtimeConnectionConfiguration.openAIEndpoint)
        let untouched = typed("gpt-realtime-2.1")
        XCTAssertEqual(untouched.matchingOpenAIConnection(), untouched)
    }

    func testAnotherProvidersModelIsLeftAlone() {
        var model = typed("gpt-live-1.2")
        model.providerID = "compatible"
        XCTAssertEqual(model.matchingOpenAIConnection(), model)
    }

    func testChoosingAProtocolBringsItsModelAndAddress() {
        let live = typed("gpt-realtime-2.1").choosingProtocol(RealtimeProtocolProfile.openAILiveV1.rawValue)
        XCTAssertEqual(live.model, "gpt-live-1.2")
        XCTAssertEqual(live.endpoint, GPTLiveSessionRequest.endpoint)
        let back = live.choosingProtocol(RealtimeProtocolProfile.openAIRealtimeV1.rawValue)
        XCTAssertEqual(back.profile, .openAIRealtimeV1)
        XCTAssertFalse(GPTLiveModel.isLiveSessionModel(back.model))
        XCTAssertEqual(back.endpoint, RealtimeConnectionConfiguration.openAIEndpoint)
    }

    func testSwitchedOffASavedLiveModelIsRefusedInPlainWords() {
        let live = typed("gpt-live-1.2").matchingOpenAIConnection()
        XCTAssertEqual(GPTLiveConnection.refusal(for: live, isOffered: false), .switchedOff)
        XCTAssertThrowsError(try live.validatedForSaving(isOffered: false))
        XCTAssertNil(GPTLiveConnection.refusal(for: live, isOffered: true))
        let first = typed("gpt-live-1").matchingOpenAIConnection()
        XCTAssertEqual(GPTLiveConnection.refusal(for: first, isOffered: true), .modelNotSupported)
        XCTAssertNil(GPTLiveConnection.refusal(for: typed("gpt-realtime-2.1"), isOffered: false))
    }

    func testAnOldSaveHasNoLookupModelAndANewOneKeepsIt() throws {
        let old = #"{"id":"m","name":"n","providerID":"openai","profileID":"openai.live.v1","endpoint":"e","apiKey":"k","model":"gpt-live-1.2","voice":""}"#
        var model = try JSONDecoder().decode(RealtimeModelConfig.self, from: Data(old.utf8))
        XCTAssertNil(model.backendModel)
        XCTAssertEqual(model.gptLiveBackendModel, "gpt-6-luna")
        model.backendModel = "gpt-6-sol"
        let copy = try JSONDecoder().decode(RealtimeModelConfig.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(copy, model)
        XCTAssertEqual(copy.gptLiveBackendModel, "gpt-6-sol")
    }

    /// GPT-Live is not a JSON socket, so the socket engine has nothing to run it with.
    func testTheSocketEngineHasNoAdapterForIt() throws {
        let model = try saved("openai", "gpt-live-1.2")
        XCTAssertThrowsError(try RealtimeAdapterRegistry.make(for: model))
    }
}
