import XCTest
@testable import OpenGlasses

/// "Sign in with Claude" was removed on 2026-12-21: Anthropic does not let other developers' apps
/// offer it. What it left on a phone goes once at launch, Claude is reached with an API key only,
/// and the sign-in's own constants must not come back. Every case runs against its own defaults
/// suite and a stand-in for the Keychain.
final class RetiredClaudeSignInCleanupTests: XCTestCase {

    private typealias Cleanup = RetiredClaudeSignInCleanup

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var keychain: Set<String> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "RetiredClaudeSignInCleanupTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        keychain = []
        CloudConsentFixture.approveShared(["https://api.anthropic.com"])
    }

    override func tearDownWithError() throws {
        CloudConsentFixture.restoreShared()
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        try super.tearDownWithError()
    }

    private func runCleanup(keychainReachable: Bool = true) -> Cleanup.Outcome {
        Cleanup.run(defaults: defaults,
                    hasKeychainItem: { keychainReachable && self.keychain.contains($0) },
                    deleteKeychainItem: { account in
                        guard keychainReachable else { return false }
                        self.keychain.remove(account)
                        return true
                    })
    }

    // MARK: - The stored tokens

    func testTheTokensGoAndNoOtherSignInDoes() {
        keychain = ["claudeOAuthCredentials", "chatgptOAuthCredentials", "xaiOAuthCredentials"]

        XCTAssertEqual(runCleanup(), .removed)
        XCTAssertEqual(keychain, ["chatgptOAuthCredentials", "xaiOAuthCredentials"])
        XCTAssertEqual(runCleanup(), .alreadyDone)
    }

    func testAnUnreachableKeychainIsTriedAgainNextLaunch() {
        keychain = ["claudeOAuthCredentials"]

        XCTAssertEqual(runCleanup(keychainReachable: false), .incomplete)
        XCTAssertFalse(defaults.bool(forKey: Cleanup.doneKey))
        XCTAssertEqual(runCleanup(), .removed)
        XCTAssertTrue(keychain.isEmpty)
        XCTAssertTrue(Cleanup.needsKeyNotice(apiKey: "", defaults: defaults), "the retry still saw the sign-in")
    }

    func testOnlySomeoneWhoHadSignedInAndHasNoKeyIsTold() {
        XCTAssertEqual(runCleanup(), .removed)
        XCTAssertFalse(Cleanup.needsKeyNotice(apiKey: "", defaults: defaults), "never signed in")

        defaults.removeObject(forKey: Cleanup.doneKey)
        keychain = ["claudeOAuthCredentials"]
        XCTAssertEqual(runCleanup(), .removed)
        XCTAssertTrue(Cleanup.needsKeyNotice(apiKey: " \n", defaults: defaults))
        XCTAssertFalse(Cleanup.needsKeyNotice(apiKey: "key-fixture", defaults: defaults))
    }

    func testASignInTokenSavedAsTheKeyIsToldToo() {
        XCTAssertEqual(runCleanup(), .removed)
        XCTAssertTrue(Cleanup.needsKeyNotice(apiKey: " sk-ant-oat01-fixture\n", defaults: defaults),
                      "pasted into the key field, never signed in through the app")
        XCTAssertFalse(Cleanup.needsKeyNotice(apiKey: "sk-ant-api03-fixture", defaults: defaults))
    }

    // MARK: - API key only

    func testAKeyRidesItsOwnHeaderAndNothingElse() {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        AnthropicAuth.apply(credential: "key-fixture", to: &request)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "key-fixture")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "anthropic-beta"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    }

    func testASubscriptionTokenIsNotAKey() {
        XCTAssertNil(AnthropicAuth.keyProblem("sk-ant-abc"))
        XCTAssertEqual(AnthropicAuth.keyProblem("sk-proj-abc"), "Anthropic keys start with sk-ant-")
        XCTAssertEqual(AnthropicAuth.keyProblem("sk-ant-oat-abc"),
                       "That's a Claude sign-in token, not an API key. Create a key at console.anthropic.com.")
    }

    @MainActor
    private func send(apiKey: String) async throws -> String {
        let llm = LLMService()
        let session = RecordingQueueProtocol.session()
        llm.dataSession = session
        llm.streamingSession = session
        let config = ModelConfig(id: "claude", name: "claude", provider: LLMProvider.anthropic.rawValue,
                                 apiKey: apiKey, model: "claude-sonnet-5-5", baseURL: "")
        return try await llm.sendAnthropic("What's the weather?", systemPrompt: "Be brief.", config: config,
                                           includeTools: false, imageData: nil)
    }

    @MainActor
    func testATurnIsSentWithTheTrimmedKey() async throws {
        RecordingQueueProtocol.reset()
        defer { RecordingQueueProtocol.reset() }
        RecordingQueueProtocol.queue = [(200, OAuthRefreshFixture.anthropicReply)]

        let reply = try await send(apiKey: " key-fixture\n")

        XCTAssertEqual(reply, "It is sunny.")
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
        XCTAssertEqual(RecordingQueueProtocol.requests.first?.headers["x-api-key"], "key-fixture")
        XCTAssertNil(RecordingQueueProtocol.requests.first?.headers["Authorization"])
    }

    @MainActor
    func testARefusedKeySurfacesAfterOneRequest() async {
        RecordingQueueProtocol.reset()
        defer { RecordingQueueProtocol.reset() }
        RecordingQueueProtocol.queue = [(401, OAuthRefreshFixture.anthropicUnauthorized)]

        do {
            _ = try await send(apiKey: "key-fixture")
            XCTFail("a refused key should surface")
        } catch {
            XCTAssertTrue(SubscriptionAuthRetry.isUnauthorized(error), "\(error)")
        }
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 1)
    }

    @MainActor
    func testNoKeySendsNothing() async {
        RecordingQueueProtocol.reset()
        defer { RecordingQueueProtocol.reset() }

        do {
            _ = try await send(apiKey: "  ")
            XCTFail("a model with no key should not answer")
        } catch {
            guard case LLMError.missingAPIKey = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 0)
    }

    @MainActor
    func testASavedSignInTokenIsNeverSent() async {
        RecordingQueueProtocol.reset()
        defer { RecordingQueueProtocol.reset() }

        do {
            _ = try await send(apiKey: "sk-ant-oat01-fixture")
            XCTFail("a sign-in token should not be sent")
        } catch {
            guard case LLMError.missingAPIKey(let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, AnthropicAuth.signInTokenProblem)
        }
        XCTAssertEqual(RecordingQueueProtocol.requests.count, 0)
    }

    // MARK: - It stays out

    func testNothingInTheAppSignsInToClaudeAndLaunchRunsTheCleanup() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("OpenGlasses/Sources")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        // Claude Code's client id, its sign-in pages, and the header a subscription token needs.
        let signIn = ["9d1c250a-e61b-44d9-88ed-5944d1962f5e", "claude.ai/oauth", "anthropic.com/oauth",
                      "anthropic.com/v1/oauth", "oauth-2025-04-20", "claudeOAuthCredentials"]
        var scanned = 0
        var found: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scanned += 1
            guard url.lastPathComponent != "RetiredClaudeSignInCleanup.swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for mark in signIn where text.contains(mark) { found.append("\(url.lastPathComponent): \(mark)") }
        }
        XCTAssertGreaterThan(scanned, 500, "the scan found the sources")
        XCTAssertEqual(found, [], "Claude is reached with an API key only")

        let app = try String(contentsOf: sources.appendingPathComponent("App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("RetiredClaudeSignInCleanup.run()"), "it runs at launch")
    }
}
