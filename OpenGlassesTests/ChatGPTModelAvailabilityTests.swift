import CryptoKit
import XCTest
@testable import OpenGlasses

/// A ChatGPT model the account's catalog does not list: the backend's refusal is classified, the
/// stored catalog keeps what the account offers, and a turn sends the catalog's default instead of
/// a model that would be refused again.
@MainActor
final class ChatGPTModelAvailabilityTests: XCTestCase {

    /// The subscription backend's refusal, byte for byte as a tester's support report measured it
    /// (94 bytes): a model outside the account's catalog.
    static let codexRefusal = #"{"detail":"The 'gpt-5.6-sol' model is not supported when using Codex with a ChatGPT account."}"#

    private var suite = ""
    private var originalStore: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        suite = "ChatGPTModelAvailabilityTests.\(UUID().uuidString)"
        originalStore = ChatGPTContextCatalog.store
        ChatGPTContextCatalog.store = UserDefaults(suiteName: suite)!
    }

    override func tearDown() async throws {
        // Signed out: clears a stale mark a test left, so no other suite inherits it.
        ChatGPTContextCatalog.update(data: Data(), accountID: nil)
        ChatGPTContextCatalog.store.removePersistentDomain(forName: suite)
        ChatGPTContextCatalog.store = originalStore
        try await super.tearDown()
    }

    private func catalog(ids: [String], pickable: [String]? = nil, defaultID: String? = nil)
        -> ChatGPTModelAvailability.Catalog {
        .init(ids: ids, pickable: pickable ?? ids, defaultID: defaultID)
    }

    // MARK: - The refusal

    func testTheBackendsRefusalIsAModelTheAccountDoesNotOffer() {
        XCTAssertEqual(Data(Self.codexRefusal.utf8).count, 94, "the fixture is the reported body")
        let rejection = ProviderRejection(status: 400, body: Data(Self.codexRefusal.utf8), provider: .chatgpt)
        XCTAssertEqual(rejection.reason, .modelNotAvailable)
        XCTAssertTrue(rejection.reason.endsOnlyThisCandidate)
        XCTAssertFalse(rejection.reason.isModelContract, "not a parameter the model refuses")

        let error = LLMError.apiError(provider: "ChatGPT", statusCode: 400, message: Self.codexRefusal,
                                      rejection: rejection)
        XCTAssertEqual(ModelFallbackChain.classify(error), .terminalForCandidate,
                       "another model may answer the very same request")
    }

    func testTheRefusalIsLoggedWithItsReasonAndMarksTheCatalogStale() async throws {
        let fetched = Date()
        ChatGPTContextCatalog.update(data: Data(#"{"models":[{"slug":"gpt-5.5"}]}"#.utf8),
                                     accountID: "account-a", now: fetched)
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched))

        RecordingQueueProtocol.reset()
        defer { RecordingQueueProtocol.reset() }
        RecordingQueueProtocol.queue = [(400, Self.codexRefusal)]
        let llm = LLMService()
        llm.streamingSession = RecordingQueueProtocol.session()
        llm.processingConsent = CloudConsentFixture.conversation(origins: ["https://chatgpt.com"])
        var lines: [String] = []
        let lock = NSLock()
        let tap = PrivacyLog.addTap { _, line in
            guard line.contains("event=apiError") else { return }
            lock.lock(); lines.append(line); lock.unlock()
        }
        defer { PrivacyLog.removeTap(tap) }

        do {
            _ = try await llm.streamResponsesTurn(
                request: URLRequest(url: URL(string: ChatGPTOAuth.backendResponsesURL)!), onToken: nil)
            XCTFail("a refused model must not answer")
        } catch LLMError.apiError(_, let status, _, let rejection?) {
            XCTAssertEqual(status, 400)
            XCTAssertEqual(rejection.reason, .modelNotAvailable)
        }

        let logged = lock.withLock { lines }
        XCTAssertEqual(logged.count, 1)
        XCTAssertTrue(logged.first?.contains("reason=modelNotAvailable") ?? false, "\(logged)")
        XCTAssertTrue(logged.first?.contains("detail=limitHeadersAbsent") ?? false,
                      "the stub sends no usage headers: \(logged)")
        XCTAssertFalse(logged.first?.contains("gpt-5.6-sol") ?? true, "the body never reaches the log")
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched),
                      "a catalog known to be wrong is fetched again on the next turn")
    }

    // MARK: - The decision

    func testAListedModelIsSentAsSaved() {
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.5", catalog: catalog(ids: ["gpt-5.5", "gpt-6-astra"])),
                       .send)
    }

    func testWithNoCatalogToJudgeByTheSavedModelIsSent() {
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: nil), .send)
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: catalog(ids: [])), .send,
                       "an empty catalog is a failed fetch, not an account with no models")
    }

    func testAnUnlistedModelTakesTheCatalogsDefault() {
        let offered = catalog(ids: ["gpt-5.5", "gpt-6-astra"], defaultID: "gpt-6-astra")
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: offered),
                       .substitute("gpt-6-astra"))
    }

    func testWithNoDefaultTheFirstPickableModelIsTaken() {
        let offered = catalog(ids: ["codex-internal", "gpt-5.5"], pickable: ["gpt-5.5"])
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: offered),
                       .substitute("gpt-5.5"))
    }

    func testAHiddenModelIsStillServed() {
        let offered = catalog(ids: ["gpt-5.5", "codex-internal"], pickable: ["gpt-5.5"], defaultID: "gpt-5.5")
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "codex-internal", catalog: offered), .send)
    }

    func testWithNothingPickableTheSavedModelIsSent() {
        let offered = catalog(ids: ["codex-internal"], pickable: [])
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: offered), .send)
    }

    func testTheNoticeNamesNoModelAndPointsAtSettings() {
        let notice = ChatGPTModelAvailability.substitutionNotice
        XCTAssertTrue(notice.contains("isn't available on your ChatGPT account right now"))
        XCTAssertTrue(notice.contains("usage limit"), "a used-up allowance is the likelier cause")
        XCTAssertTrue(notice.contains("Settings"))
        XCTAssertFalse(notice.lowercased().contains("gpt-"))
    }

    // MARK: - The usage headers on a refusal

    func testAUsageHeaderAtItsLimitReadsAsExhausted() {
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: [
            "x-codex-primary-used-percent": "100", "x-codex-secondary-used-percent": "12"]), .exhausted)
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: [
            "X-Codex-Secondary-Used-Percent": "100.0"]), .exhausted, "names are matched without case")
        // A separately metered limit carries its own prefix.
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: [
            "x-codex-sol-primary-used-percent": "100", "x-codex-primary-used-percent": "40"]), .exhausted)
    }

    func testUsageHeadersBelowTheirLimitReadAsBelow() {
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: [
            "x-codex-primary-used-percent": "99.5", "x-codex-secondary-used-percent": " 40 "]), .belowLimit)
    }

    func testWithNoReadableUsageHeaderTheReadingIsAbsent() {
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: ["Content-Type": "application/json"]), .absent)
        XCTAssertEqual(ChatGPTModelAvailability.limitReading(headers: [
            "x-codex-primary-used-percent": "lots", "x-codex-primary-window-minutes": "300"]), .absent,
            "a value that is not a number, or a header that is not a percentage, is not a reading")
    }

    // MARK: - A turn

    func testATurnOnAnUnlistedModelSubstitutesAndAsksForAFreshCatalog() {
        let fetched = Date()
        ChatGPTContextCatalog.update(data: payload, accountID: "account-a", now: fetched)
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched))

        XCTAssertNil(ChatGPTModelAvailability.modelForTurn("gpt-5.5", accountID: "account-a", now: fetched))
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched),
                       "a listed model leaves the catalog alone")

        XCTAssertEqual(ChatGPTModelAvailability.modelForTurn("gpt-5.6-sol", accountID: "account-a", now: fetched),
                       "gpt-6-astra")
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched),
                      "the saved model may come back when its allowance does")

        // Listed again: the saved model is sent as saved.
        let restored = Data(#"{"models":[{"slug":"gpt-6-astra","is_default":true},{"slug":"gpt-5.6-sol"}]}"#.utf8)
        ChatGPTContextCatalog.update(data: restored, accountID: "account-a", now: fetched)
        XCTAssertNil(ChatGPTModelAvailability.modelForTurn("gpt-5.6-sol", accountID: "account-a", now: fetched))
    }

    // MARK: - A call outside the conversation

    /// Conversation notes on a saved model the account does not list were refused every time (400),
    /// while the turns beside them went out on the account's default (support report, build 858).
    func testACallOutsideTheConversationAlsoSendsAModelTheAccountOffers() async throws {
        let savedModels = Config.savedModels
        let activeID = Config.activeModelId
        let hipaa = Config.hipaaMode
        defer {
            Config.setSavedModels(savedModels)
            Config.setActiveModelId(activeID)
            Config.hipaaMode = hipaa
            RecordingQueueProtocol.reset()
        }
        Config.hipaaMode = false
        Config.setSavedModels([ModelConfig(id: "sub", name: "ChatGPT", provider: LLMProvider.chatgpt.rawValue,
                                           apiKey: "", model: "gpt-5.6-sol", baseURL: "")])
        Config.setActiveModelId("sub")
        ChatGPTContextCatalog.update(data: payload, accountID: "account-a")

        RecordingQueueProtocol.reset()
        RecordingQueueProtocol.queue = [(200, OAuthRefreshFixture.responsesReply)]
        let response = try OAuthRefreshFixture.decode(ChatGPTOAuth.TokenResponse.self,
                                                      OAuthRefreshFixture.tokenBody(access: "access-fixture"))
        let holder = InMemoryCredentialStore(
            holding: ChatGPTOAuth.Credentials(response: response, previousAccountID: "account-a"))
        let llm = LLMService()
        llm.chatGPTAccountOverride = ChatGPTOAuthService(store: holder.store, session: RecordingQueueProtocol.session(),
                                                         refresher: SingleFlightRefresher())
        llm.streamingSession = RecordingQueueProtocol.session()
        llm.processingConsent = CloudConsentFixture.conversation(origins: ["https://chatgpt.com"])

        let note = try await llm.completeStateless("Write a note.", system: "Be brief.")

        XCTAssertEqual(note, "It is sunny.", "and nothing is said about the model: nobody asked a question")
        XCTAssertEqual(RecordingQueueProtocol.requests.first?.json?["model"] as? String, "gpt-6-astra")
    }

    // MARK: - A model that is refused although the catalog lists it

    func testTheReplacementIsTheDefaultOrTheNextPickableNeverTheRefusedModel() {
        let offered = catalog(ids: ["gpt-a", "gpt-b", "gpt-c"], defaultID: "gpt-b")
        XCTAssertEqual(ChatGPTModelAvailability.replacement(forRefused: "gpt-a", catalog: offered, needsImages: false),
                       "gpt-b")
        XCTAssertEqual(ChatGPTModelAvailability.replacement(forRefused: "gpt-b", catalog: offered, needsImages: false),
                       "gpt-a", "the default itself was refused")
        XCTAssertNil(ChatGPTModelAvailability.replacement(
            forRefused: "gpt-a", catalog: catalog(ids: ["gpt-a", "hidden"], pickable: ["gpt-a"]), needsImages: false),
            "a hidden model is not offered in its place")
        XCTAssertNil(ChatGPTModelAvailability.replacement(forRefused: "gpt-a", catalog: nil, needsImages: false))
    }

    /// A small account's catalog: a model that reviews code is listed to the client but hidden from
    /// people, and must never answer a question. A saved hidden model is still sent as saved.
    func testAnInternalModelNeverReplacesTheRefusedOne() throws {
        let body = Data(#"""
        {"models":[
          {"slug":"codex-auto-review","visibility":"hide","priority":43},
          {"slug":"gpt-small","visibility":"list","priority":11}
        ]}
        """#.utf8)
        let offered = try XCTUnwrap(ChatGPTModelAvailability.Catalog(data: body))
        XCTAssertEqual(offered.defaultID, "gpt-small")
        XCTAssertNil(ChatGPTModelAvailability.replacement(forRefused: "gpt-small", catalog: offered, needsImages: false))
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-gone", catalog: offered), .substitute("gpt-small"))
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "codex-auto-review", catalog: offered), .send)
    }

    /// `gpt-reserve` first in the account's list, `gpt-5.6-sol` saved: Luna answers, whether the
    /// saved model is missing from the list or refused. The reserve model is the last one left.
    func testTheReserveModelIsOnlyTheLastResort() throws {
        let body = Data(#"""
        {"models":[
          {"slug":"gpt-reserve","visibility":"list"},
          {"slug":"gpt-5.6-luna","visibility":"list"},
          {"slug":"codex-auto-review","visibility":"hide"}
        ]}
        """#.utf8)
        let offered = try XCTUnwrap(ChatGPTModelAvailability.Catalog(data: body))
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: offered),
                       .substitute("gpt-5.6-luna"))
        XCTAssertEqual(ChatGPTModelAvailability.replacement(forRefused: "gpt-5.6-sol", catalog: offered,
                                                            needsImages: false), "gpt-5.6-luna")
        XCTAssertEqual(ChatGPTModelAvailability.replacement(forRefused: "gpt-5.6-luna", catalog: offered,
                                                            needsImages: false), "gpt-reserve")
    }

    func testWithImagesOnlyAModelThatTakesThemReplacesIt() {
        let offered = ChatGPTModelAvailability.Catalog(ids: ["gpt-a", "gpt-text", "gpt-sees"],
                                                       pickable: ["gpt-a", "gpt-text", "gpt-sees"],
                                                       defaultID: "gpt-text", imageInput: ["gpt-a", "gpt-sees"])
        XCTAssertEqual(ChatGPTModelAvailability.replacement(forRefused: "gpt-a", catalog: offered, needsImages: true),
                       "gpt-sees")
        XCTAssertNil(ChatGPTModelAvailability.replacement(forRefused: "gpt-sees", catalog: catalog(ids: ["gpt-text", "gpt-sees"]),
                                                          needsImages: true),
                     "a catalog that says nothing about images is not a yes")
    }

    /// The code a tester's report recorded for a model their stored catalog listed (build 858). The
    /// report never carries the message, so this one is invented.
    private static let refusedModel =
        #"{"error":{"message":"The requested model was not found.","type":"invalid_request_error","param":"model","code":"model_not_found"}}"#

    /// A ChatGPT service on account-a over the recording transport, with `catalogBody` stored.
    private func signedInService(catalogBody: String) throws -> LLMService {
        ChatGPTContextCatalog.update(data: Data(catalogBody.utf8), accountID: "account-a")
        let response = try OAuthRefreshFixture.decode(ChatGPTOAuth.TokenResponse.self,
                                                      OAuthRefreshFixture.tokenBody(access: "access-fixture"))
        let holder = InMemoryCredentialStore(
            holding: ChatGPTOAuth.Credentials(response: response, previousAccountID: "account-a"))
        let llm = LLMService()
        let session = RecordingQueueProtocol.session()
        llm.chatGPTAccountOverride = ChatGPTOAuthService(store: holder.store, session: session,
                                                         refresher: SingleFlightRefresher())
        llm.streamingSession = session
        llm.dataSession = session
        llm.processingConsent = CloudConsentFixture.conversation(origins: ["https://chatgpt.com"])
        return llm
    }

    private func savedConfig(_ model: String) -> ModelConfig {
        ModelConfig(id: "sub", name: "ChatGPT", provider: LLMProvider.chatgpt.rawValue,
                    apiKey: "", model: model, baseURL: "")
    }

    private var sentModels: [String] {
        RecordingQueueProtocol.requests.compactMap { $0.json?["model"] as? String }
    }

    private static let twoModels = #"{"models":[{"slug":"gpt-listed"},{"slug":"gpt-default","is_default":true}]}"#

    private func withRemoteModelsAllowed(_ body: () async throws -> Void) async rethrows {
        let hipaa = Config.hipaaMode
        Config.hipaaMode = false
        RecordingQueueProtocol.reset()
        defer {
            Config.hipaaMode = hipaa
            RecordingQueueProtocol.reset()
        }
        try await body()
    }

    func testARefusedListedModelIsAnsweredByAnotherInTheSameTurn() async throws {
        try await withRemoteModelsAllowed {
            let llm = try signedInService(catalogBody: Self.twoModels)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, OAuthRefreshFixture.responsesReply)]

            let reply = try await llm.sendChatGPT("Can you hear this?", systemPrompt: "Be brief.",
                                                  config: savedConfig("gpt-listed"), includeTools: false, imageData: nil)

            XCTAssertEqual(reply, "It is sunny.")
            XCTAssertEqual(sentModels, ["gpt-listed", "gpt-default"])
            let retried = try XCTUnwrap(RecordingQueueProtocol.requests.last)
            XCTAssertEqual(retried.bodyText.components(separatedBy: "Can you hear this?").count, 2,
                           "the question is in the second request once")
        }
    }

    func testASecondRefusalEndsTheAttempt() async throws {
        try await withRemoteModelsAllowed {
            let llm = try signedInService(
                catalogBody: #"{"models":[{"slug":"gpt-listed"},{"slug":"gpt-default","is_default":true},{"slug":"gpt-third"}]}"#)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (400, Self.refusedModel),
                                            (200, OAuthRefreshFixture.responsesReply)]
            do {
                _ = try await llm.sendChatGPT("Hello", systemPrompt: "Be brief.", config: savedConfig("gpt-listed"),
                                              includeTools: false, imageData: nil)
                XCTFail("one retry, not one per model")
            } catch LLMError.apiError(_, _, _, let rejection?) {
                XCTAssertEqual(rejection.reason, .modelNotAvailable)
            }
            XCTAssertEqual(sentModels, ["gpt-listed", "gpt-default"])
        }
    }

    func testAnyOtherRefusalIsNotAnsweredByAnotherModel() async throws {
        try await withRemoteModelsAllowed {
            let llm = try signedInService(catalogBody: Self.twoModels)
            RecordingQueueProtocol.queue = [(403, #"{"detail":"Forbidden"}"#), (200, OAuthRefreshFixture.responsesReply)]
            do {
                _ = try await llm.sendChatGPT("Hello", systemPrompt: "Be brief.", config: savedConfig("gpt-listed"),
                                              includeTools: false, imageData: nil)
                XCTFail("a refused request is not a refused model")
            } catch LLMError.apiError(_, let status, _, _) {
                XCTAssertEqual(status, 403)
            }
            XCTAssertEqual(sentModels, ["gpt-listed"])
        }
    }

    func testARefusedModelWithNothingElseOfferedKeepsItsRefusal() async throws {
        try await withRemoteModelsAllowed {
            let llm = try signedInService(catalogBody: #"{"models":[{"slug":"gpt-listed","is_default":true}]}"#)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel)]
            do {
                _ = try await llm.sendChatGPT("Hello", systemPrompt: "Be brief.", config: savedConfig("gpt-listed"),
                                              includeTools: false, imageData: nil)
                XCTFail("there was no other model to answer")
            } catch LLMError.apiError(_, _, _, let rejection?) {
                XCTAssertEqual(rejection.reason, .modelNotAvailable)
            }
            XCTAssertEqual(sentModels, ["gpt-listed"])
        }
    }

    /// Once replaced, the turn stays on the model that answers: a later round does not go back to
    /// the refused one, and the tool that already ran is not run again.
    func testLaterRoundsStayOnTheModelThatAnswers() async throws {
        try await withRemoteModelsAllowed {
            let llm = try signedInService(catalogBody: Self.twoModels)
            let toolCall = """
            event: response.completed
            data: {"type":"response.completed","response":{"id":"resp_tool","output":[{"type":"function_call","id":"fc_1","call_id":"call_1","name":"get_time","arguments":"{}"}],"usage":{"input_tokens":3,"output_tokens":4}}}

            """
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, toolCall),
                                            (200, OAuthRefreshFixture.responsesReply)]
            _ = try await llm.sendChatGPT("What time is it?", systemPrompt: "Be brief.",
                                          config: savedConfig("gpt-listed"), includeTools: false, imageData: nil)
            XCTAssertEqual(sentModels, ["gpt-listed", "gpt-default", "gpt-default"])
        }
    }

    /// Through `sendMessage`: the reply says why once, and the saved model is left as it was. The
    /// ids are this test's own, because the notice is said once per model in a process.
    func testTheReplySaysOnceThatAnotherModelAnsweredAndTheSettingStays() async throws {
        let savedModels = Config.savedModels
        let activeID = Config.activeModelId
        defer {
            Config.setSavedModels(savedModels)
            Config.setActiveModelId(activeID)
        }
        try await withRemoteModelsAllowed {
            Config.setSavedModels([savedConfig("gpt-notice-listed")])
            Config.setActiveModelId("sub")
            let body = #"{"models":[{"slug":"gpt-notice-listed"},{"slug":"gpt-default","is_default":true}]}"#
            let llm = try signedInService(catalogBody: body)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, OAuthRefreshFixture.responsesReply)]

            let ledger = TurnLedger()
            TurnRecorder.reset(ledger: ledger)
            defer { TurnRecorder.reset() }
            TurnRecorder.beginTurn()
            let first = try await llm.sendMessage("Can you hear this?")
            TurnRecorder.endTurn()
            let trace = try XCTUnwrap(ledger.sealed.last)
            XCTAssertEqual(trace.model, "gpt-default", "the report names the model that answered")
            XCTAssertEqual(trace.earlierAttempts.map(\.model), ["gpt-notice-listed"], "and the one that was refused")
            XCTAssertEqual(first, ChatGPTModelAvailability.substitutionNotice + " It is sunny.")
            XCTAssertEqual(sentModels, ["gpt-notice-listed", "gpt-default"])
            XCTAssertEqual(Config.activeModel?.model, "gpt-notice-listed", "the setting is the wearer's")

            // The refusal marked the catalog stale; a fresh one that still lists the model.
            ChatGPTContextCatalog.update(data: Data(body.utf8), accountID: "account-a")
            RecordingQueueProtocol.reset()
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, OAuthRefreshFixture.responsesReply)]
            let second = try await llm.sendMessage("And now?")
            XCTAssertEqual(second, "It is sunny.", "said once")
        }
    }

    /// A summary or a note is answered the same way, and leaves nothing behind for the
    /// conversation: no notice on the wearer's next reply.
    func testACallOutsideTheConversationIsRetriedAndSaysNothing() async throws {
        let savedModels = Config.savedModels
        let activeID = Config.activeModelId
        defer {
            Config.setSavedModels(savedModels)
            Config.setActiveModelId(activeID)
        }
        try await withRemoteModelsAllowed {
            Config.setSavedModels([savedConfig("gpt-stateless-listed")])
            Config.setActiveModelId("sub")
            let body = #"{"models":[{"slug":"gpt-stateless-listed"},{"slug":"gpt-default","is_default":true}]}"#
            let llm = try signedInService(catalogBody: body)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, OAuthRefreshFixture.responsesReply)]

            let note = try await llm.completeStateless("Write a note.", system: "Be brief.")
            XCTAssertEqual(note, "It is sunny.")
            XCTAssertEqual(sentModels, ["gpt-stateless-listed", "gpt-default"])

            ChatGPTContextCatalog.update(data: Data(body.utf8), accountID: "account-a")
            RecordingQueueProtocol.reset()
            RecordingQueueProtocol.queue = [(200, OAuthRefreshFixture.responsesReply)]
            let reply = try await llm.sendMessage("Can you hear this?")
            XCTAssertEqual(reply, "It is sunny.")
            XCTAssertEqual(sentModels, ["gpt-stateless-listed"])
        }
    }

    func testARefusedDefaultIsNotDescribedAsReplacedByTheDefault() async throws {
        let savedModels = Config.savedModels
        let activeID = Config.activeModelId
        defer {
            Config.setSavedModels(savedModels)
            Config.setActiveModelId(activeID)
        }
        try await withRemoteModelsAllowed {
            Config.setSavedModels([savedConfig("gpt-notice-default")])
            Config.setActiveModelId("sub")
            let llm = try signedInService(
                catalogBody: #"{"models":[{"slug":"gpt-notice-default","is_default":true},{"slug":"gpt-other"}]}"#)
            RecordingQueueProtocol.queue = [(400, Self.refusedModel), (200, OAuthRefreshFixture.responsesReply)]
            let reply = try await llm.sendMessage("Can you hear this?")
            XCTAssertEqual(reply, ChatGPTModelAvailability.anotherModelNotice + " It is sunny.")
            XCTAssertEqual(sentModels, ["gpt-notice-default", "gpt-other"])
        }
    }

    // MARK: - The stored catalog

    private let payload = Data(#"""
    {"models":[
      {"slug":"gpt-6-astra","display_name":"GPT-6 Astra","context_window":272000,"is_default":true},
      {"slug":"gpt-5.5","display_name":"GPT-5.5","context_window":272000},
      {"slug":"codex-internal","hidden":true}
    ]}
    """#.utf8)

    func testTheCatalogIsReadFromThePayloadThePickerReads() throws {
        let offered = try XCTUnwrap(ChatGPTModelAvailability.Catalog(data: payload))
        XCTAssertEqual(offered.ids, ["gpt-6-astra", "gpt-5.5", "codex-internal"])
        XCTAssertEqual(offered.pickable, ["gpt-6-astra", "gpt-5.5"])
        XCTAssertEqual(offered.defaultID, "gpt-6-astra")
        XCTAssertNil(ChatGPTModelAvailability.Catalog(data: Data("not json".utf8)))
    }

    func testTheStoredCatalogSaysWhatThisAccountOffers() throws {
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        ChatGPTContextCatalog.update(data: payload, accountID: "account-a", now: fetched)

        let offered = try XCTUnwrap(ChatGPTContextCatalog.offered(accountID: "account-a", now: fetched))
        XCTAssertEqual(ChatGPTModelAvailability.decide(model: "gpt-5.6-sol", catalog: offered),
                       .substitute("gpt-6-astra"))
        XCTAssertNil(ChatGPTContextCatalog.offered(accountID: "account-b", now: fetched), "never another account's")
        XCTAssertNil(ChatGPTContextCatalog.offered(accountID: "account-a",
                                                   now: fetched.addingTimeInterval(ChatGPTContextCatalog.maxAge)),
                     "too old to judge by")
    }

    func testASnapshotStoredBeforeAvailabilityWasKeptStillReadsItsWindows() throws {
        // The shape an earlier build wrote: no `offered`.
        let earlier = #"{"accountDigest":"\#(digest("account-a"))","updatedAt":0,"windows":{"gpt-5.5":272000}}"#
        ChatGPTContextCatalog.store.set(Data(earlier.utf8), forKey: ChatGPTContextCatalog.storeKey)
        let now = Date(timeIntervalSinceReferenceDate: 60)
        XCTAssertEqual(ChatGPTContextCatalog.context(model: "gpt-5.5", accountID: "account-a", now: now), 272_000)
        XCTAssertNil(ChatGPTContextCatalog.offered(accountID: "account-a", now: now),
                     "an old snapshot says nothing about availability, so nothing is replaced")
    }

    func testMarkingStaleAsksForAFetchUntilTheNextOneArrives() {
        let fetched = Date(timeIntervalSince1970: 1_800_000_000)
        ChatGPTContextCatalog.update(data: payload, accountID: "account-a", now: fetched)
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched))
        ChatGPTContextCatalog.markStale()
        XCTAssertTrue(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched))
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: nil, now: fetched), "no account, no fetch")
        ChatGPTContextCatalog.update(data: payload, accountID: "account-a", now: fetched)
        XCTAssertFalse(ChatGPTContextCatalog.needsRefresh(accountID: "account-a", now: fetched))
    }

    private func digest(_ accountID: String) -> String {
        SHA256.hash(data: Data(accountID.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
