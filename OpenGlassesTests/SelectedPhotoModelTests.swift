import XCTest
import UIKit
@testable import OpenGlasses

/// Exercise the real photo dispatcher over a recording transport, with a local model and
/// Claude available after a local model in saved order. A capable selection leads; cloud
/// vision must serve an unsupported selection before the automatic local fallback.
@MainActor
final class SelectedPhotoModelTests: XCTestCase {
    private var savedModels: [ModelConfig] = []
    private var activeID = ""
    private var cascade = false
    private var hipaa = false
    private var localOnly = false
    private var agent = false
    private var dailyCap: Double = 0
    private var monthlyCap: Double = 0

    override func setUp() {
        super.setUp()
        savedModels = Config.savedModels
        activeID = Config.activeModelId
        cascade = Config.modelCascadeEnabled
        hipaa = Config.hipaaMode
        localOnly = Config.hipaaLocalOnly
        agent = Config.agentModeEnabled
        dailyCap = Config.dailySpendCapUSD
        monthlyCap = Config.monthlySpendCapUSD
        Config.modelCascadeEnabled = true
        Config.hipaaMode = false
        Config.hipaaLocalOnly = false
        Config.setAgentModeEnabled(false)
        Config.dailySpendCapUSD = 0
        Config.monthlySpendCapUSD = 0
        // Apple's model is always on the saved list, and whether it sees here depends on the Mac.
        ApplePictureSupport.setForTesting(false)
        RecordingQueueProtocol.reset()
    }

    override func tearDown() {
        ApplePictureSupport.setForTesting(nil)
        Config.setSavedModels(savedModels)
        Config.setActiveModelId(activeID)
        Config.modelCascadeEnabled = cascade
        Config.hipaaMode = hipaa
        Config.hipaaLocalOnly = localOnly
        Config.setAgentModeEnabled(agent)
        Config.dailySpendCapUSD = dailyCap
        Config.monthlySpendCapUSD = monthlyCap
        RecordingQueueProtocol.reset()
        super.tearDown()
    }

    private func select(provider: LLMProvider = .openai, vision: Bool = true) {
        Config.setSavedModels([
            ModelConfig(id: "selected", name: "Selected", provider: provider.rawValue,
                        apiKey: "test", model: "selected-vision-model",
                        baseURL: "https://selected.example.test/v1", supportsVision: vision,
                        smallContext: true),
            ModelConfig(id: "local", name: "Local", provider: LLMProvider.local.rawValue,
                        apiKey: "", model: "mlx-community/gemma-4-E2B-it-4bit", baseURL: "",
                        supportsVision: true),
            ModelConfig(id: "claude", name: "Claude", provider: LLMProvider.anthropic.rawValue,
                        apiKey: "test", model: "claude-sonnet-4-6",
                        baseURL: LLMProvider.anthropic.defaultBaseURL, supportsVision: true,
                        smallContext: true)
        ])
        Config.setActiveModelId("selected")
        XCTAssertEqual(Config.activeModelId, "selected")
    }

    private func service() -> LLMService {
        let service = LLMService()
        service.processingConsent = CloudConsentFixture.conversation()
        let session = RecordingQueueProtocol.session()
        service.dataSession = session
        service.streamingSession = session
        return service
    }

    private var photo: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }.jpegData(compressionQuality: 0.8)!
    }

    func testPhotoRequestCarriesImageAndSelectedModelToSelectedEndpoint() async throws {
        select()
        RecordingQueueProtocol.queue = [(200, #"{"choices":[{"message":{"role":"assistant","content":"A blue image."}}]}"#)]
        var switches = 0
        let reply = try await service().sendMessageCascading("Describe this", imageData: photo,
            onModelSwitch: { _, _, _, _ in switches += 1 })
        XCTAssertEqual(reply, "A blue image.")
        XCTAssertEqual(switches, 0)
        let request = try XCTUnwrap(RecordingQueueProtocol.requests.first)
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
        XCTAssertTrue(request.url.hasPrefix("https://selected.example.test/"))
        XCTAssertEqual(request.json?["model"] as? String, "selected-vision-model")
        let messages = request.json?["messages"] as? [[String: Any]] ?? []
        let parts = messages.flatMap { $0["content"] as? [[String: Any]] ?? [] }
        let imageURL = parts.first { $0["type"] as? String == "image_url" }?["image_url"] as? [String: Any]
        XCTAssertTrue((imageURL?["url"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true)
        XCTAssertEqual(Config.activeModelId, "selected")
    }

    private var claudeAnswer: String {
        #"{"content":[{"type":"text","text":"A blue image."}],"stop_reason":"end_turn","usage":{"input_tokens":10,"output_tokens":4}}"#
    }

    private func assertClaudePhoto(_ request: RecordingQueueProtocol.Recorded,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(request.url, LLMProvider.anthropic.defaultBaseURL, file: file, line: line)
        XCTAssertEqual(request.json?["model"] as? String, "claude-sonnet-4-6", file: file, line: line)
        let messages = request.json?["messages"] as? [[String: Any]] ?? []
        let parts = messages.flatMap { $0["content"] as? [[String: Any]] ?? [] }
        let source = parts.first { $0["type"] as? String == "image" }?["source"] as? [String: Any]
        XCTAssertEqual(source?["media_type"] as? String, "image/jpeg", file: file, line: line)
        XCTAssertFalse((source?["data"] as? String ?? "").isEmpty, file: file, line: line)
    }

    func testPhotoAuthenticationFailureTriesClaudeBeforeLocal() async throws {
        select()
        RecordingQueueProtocol.queue = [(401, #"{"error":{"message":"test refusal"}}"#), (200, claudeAnswer)]
        var switches = 0
        let reply = try await service().sendMessageCascading("Describe this", imageData: photo,
            onModelSwitch: { _, to, _, error in
                XCTAssertEqual(to?.id, "claude")
                XCTAssertNotNil(error, "a hop after a refusal carries the refusal")
                switches += 1
            })
        XCTAssertEqual(reply, "A blue image.")
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 2)
        assertClaudePhoto(try XCTUnwrap(RecordingQueueProtocol.requests.last))
        XCTAssertEqual(switches, 1)
        XCTAssertEqual(Config.activeModelId, "selected")
    }

    func testChatGPTSubscriptionPhotoGoesToClaudeEvenWithVisionOverride() async throws {
        for vision in [false, true] {
            select(provider: .chatgpt, vision: vision)
            XCTAssertTrue(Config.hasVisionCapableModel, "photo controls remain available through Claude")
            RecordingQueueProtocol.reset()
            RecordingQueueProtocol.queue = [(200, claudeAnswer)]
            var switches = 0
            let reply = try await service().sendMessageCascading("Describe this", imageData: photo,
                onModelSwitch: { from, to, failure, error in
                    XCTAssertEqual(from?.id, "selected")
                    XCTAssertEqual(to?.id, "claude")
                    XCTAssertEqual(failure, .visionUnavailable)
                    XCTAssertNil(error, "the capability switch happens before anything is sent")
                    switches += 1
                })
            XCTAssertEqual(reply, "A blue image.")
            XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
            assertClaudePhoto(try XCTUnwrap(RecordingQueueProtocol.requests.first))
            XCTAssertEqual(switches, 1, "the initial capability switch must be announced")
            XCTAssertEqual(Config.activeModelId, "selected", "restore ChatGPT for subsequent text turns")
        }
    }

    func testVisionFallbackWorksWhenTextCascadeIsDisabled() async throws {
        select(vision: false)
        Config.modelCascadeEnabled = false
        RecordingQueueProtocol.queue = [(200, claudeAnswer)]
        let reply = try await service().sendMessageCascading("Describe this", imageData: photo)
        XCTAssertEqual(reply, "A blue image.")
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
        assertClaudePhoto(try XCTUnwrap(RecordingQueueProtocol.requests.first))
    }

    func testNoVisionCandidateReportsReasonWithoutSendingTextOnly() async {
        select(vision: false)
        Config.setSavedModels(Array(Config.savedModels.prefix(1)))
        XCTAssertFalse(Config.hasVisionCapableModel)
        do {
            _ = try await service().sendMessageCascading("Describe this", imageData: photo)
            XCTFail("must report that no vision model exists")
        } catch LLMError.noVisionModel {
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertTrue(RecordingQueueProtocol.requests.isEmpty)
        XCTAssertEqual(Config.activeModelId, "selected")
    }

    /// A saved local model that was never downloaded cannot answer. It was hopped to, announced, and
    /// its own failure was said in place of the refusal that ended the turn (support report,
    /// build 858).
    func testALocalModelThatIsNotOnThePhoneIsNotHoppedTo() async {
        select()
        Config.setSavedModels(Config.savedModels.filter { $0.id != "claude" }.map { model in
            var model = model
            if model.id == "local" { model.model = "test/never-downloaded" }
            return model
        })
        RecordingQueueProtocol.queue = [(403, #"{"error":{"message":"Forbidden"}}"#)]
        let llm = service()
        // Apple's model is always on the saved list; here it is one more that cannot answer.
        llm.appleModelAvailableForTesting = false
        var switches = 0
        do {
            _ = try await llm.sendMessageCascading("What's the weather?",
                onModelSwitch: { _, _, _, _ in switches += 1 })
            XCTFail("the only model that could answer refused")
        } catch let LLMError.apiError(_, status, _, _) {
            XCTAssertEqual(status, 403, "the refusal itself is what is reported")
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(switches, 0, "a model that cannot answer is not announced")
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
    }

    /// Plan KL P0: a photo turn that runs out of models on a missing key names the service whose
    /// key it was, not "working credentials for them".
    func testAPhotoTurnThatRunsOutOnAMissingKeyNamesTheService() async {
        Config.setSavedModels([
            ModelConfig(id: "groq", name: "My Groq", provider: LLMProvider.groq.rawValue,
                        apiKey: "", model: "groq-vision-model",
                        baseURL: LLMProvider.groq.defaultBaseURL, supportsVision: true, smallContext: true),
        ])
        Config.setActiveModelId("groq")
        let llm = service()
        do {
            _ = try await llm.sendMessageCascading("Describe this", imageData: photo)
            XCTFail("a model with no key cannot answer")
        } catch {
            XCTAssertEqual(llm.credentialGap(behind: error),
                           CredentialGap(provider: .groq, kind: .missing, credential: .key))
            XCTAssertEqual(SpokenErrorPolicy.photoFailureLine(
                for: error, photoCaptured: true, narrateModelFailures: true,
                gap: llm.credentialGap(behind: error)),
                           "I took the photo, but couldn't get an answer about it — there's no working key for Groq.")
            XCTAssertNil(llm.credentialGap(behind: LLMError.missingAPIKey("another failure")),
                         "a gap explains only the error it was read from")
        }
        XCTAssertTrue(RecordingQueueProtocol.requests.isEmpty, "nothing is sent without a key")
    }

    /// No model fitting the turn is not any one model's sign-in.
    func testNoEligibleCandidateIsNotACredentialGap() async {
        select(vision: false)
        Config.setSavedModels(Array(Config.savedModels.prefix(1)))
        let llm = service()
        do {
            _ = try await llm.sendMessageCascading("Describe this", imageData: photo)
            XCTFail("must report that no vision model exists")
        } catch {
            XCTAssertNil(llm.credentialGap(behind: error))
        }
    }
}
