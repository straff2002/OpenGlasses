import XCTest
@testable import OpenGlasses

/// Sign-in, tool confirmation and local-server rules that have no suite of their own.
@MainActor
final class SessionAndGatewayHardeningTests: XCTestCase {

    private var savedMode: (() -> MedicalEgressGuard.Mode)!

    override func setUp() {
        super.setUp()
        savedMode = MedicalEgressGuard.currentMode
        MedicalEgressGuard.currentMode = { .off }
        CloudConsentFixture.approveShared(["https://auth.openai.com", "https://console.anthropic.com",
                                           "https://platform.claude.com"])
    }

    override func tearDown() {
        CloudConsentFixture.restoreShared()
        MedicalEgressGuard.currentMode = savedMode
        HoldingTokenProtocol.beforeReply = nil
        super.tearDown()
    }

    // MARK: - openclaw_skills

    func testSkillCallsThatCarryTheModelsWordsNeedConfirmation() {
        func needsConfirmation(_ args: [String: Any]) -> Bool {
            PromptInjectionPolicy.isHighImpact(toolName: "openclaw_skills", args: args)
        }
        XCTAssertTrue(needsConfirmation(["action": "skill_info", "skill_name": "x"]))
        XCTAssertTrue(needsConfirmation(["action": "search_skills", "query": "x"]))
        XCTAssertTrue(needsConfirmation([:]))
        XCTAssertFalse(needsConfirmation(["action": "list_skills"]))
        XCTAssertFalse(needsConfirmation(["action": "gateway_status"]))
        XCTAssertTrue(PromptInjectionPolicy.isUntrustedOutput(toolName: "openclaw_skills",
                                                              isKnownNativeTool: true))
    }

    // MARK: - Sign-in

    func testDeviceCodeSignInSendsNothingInLocalOnlyMode() async {
        MedicalEgressGuard.currentMode = { .localOnly }
        OfflineURLProtocol.reset()
        let service = ChatGPTOAuthService(store: InMemoryCredentialStore().store,
                                          session: OfflineURLProtocol.session(),
                                          refresher: SingleFlightRefresher())

        await service.beginDeviceCodeSignIn()

        XCTAssertEqual(OfflineURLProtocol.attempts, 0)
        XCTAssertFalse(service.isDeviceCodeSigningIn)
        XCTAssertNotNil(service.lastError)
    }

    func testASignInStillExchangingWhenSignedOutIsDiscarded() async {
        let holder = InMemoryCredentialStore()
        let service = ClaudeOAuthService(store: holder.store, session: HoldingTokenProtocol.session(),
                                         refresher: SingleFlightRefresher())
        _ = service.beginSignIn()
        HoldingTokenProtocol.beforeReply = { service.signOut() }

        let completed = await service.completeSignIn(pastedCode: "code-fixture")

        XCTAssertFalse(completed)
        XCTAssertFalse(service.isConnected)
        XCTAssertNil(holder.data)
    }

    // MARK: - MCP server

    func testSwitchingTheServerOffRetiresItsToken() {
        let server = MCPGlassesServer()
        let before = server.accessToken
        server.disable()
        XCTAssertNotEqual(server.accessToken, before)
    }
}

/// Answers a token request with a good response, after running `beforeReply` on the main actor.
private final class HoldingTokenProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var beforeReply: (() -> Void)?

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HoldingTokenProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Task { @MainActor in
            Self.beforeReply?()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(OAuthRefreshFixture.tokenBody(access: "sk-ant-oat-fixture").utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
