import XCTest
@testable import OpenGlasses

/// The ChatGPT sign-in is for personal phones (Plan MH P3, 2026-12-29). A phone a company manages reaches
/// ChatGPT with an OpenAI API key, and a sign-in made before is kept but not used.
@MainActor
final class ChatGPTSignInOnCompanyPhonesTests: XCTestCase {

    override func setUp() async throws { PolicyEnvelope.clear() }
    override func tearDown() async throws { PolicyEnvelope.clear() }

    private func manage() { PolicyEnvelope.install(ProfileApplier.Result(), organizationName: "Northbridge Mechanical") }

    private func signedInService() throws -> ChatGPTOAuthService {
        let stored = try JSONEncoder().encode(ChatGPTOAuth.Credentials(
            response: JSONDecoder().decode(ChatGPTOAuth.TokenResponse.self, from: Data(
                #"{"access_token":"token-fixture","refresh_token":"refresh-fixture","expires_in":864000}"#.utf8))))
        return ChatGPTOAuthService(store: OAuthCredentialStore(load: { stored }, save: { _ in }, remove: {}))
    }

    func testASignInIsUsedOnAPersonalPhoneAndNotOnACompanyOne() async throws {
        let service = try signedInService()
        XCTAssertTrue(service.isConnected)
        let personal = await service.validAccessToken()
        XCTAssertEqual(personal, "token-fixture")

        manage()
        let managed = await service.validAccessToken()
        XCTAssertNil(managed)
        let refreshed = await service.accessToken(afterRejecting: "token-fixture")
        XCTAssertNil(refreshed)
        XCTAssertFalse(try signedInService().isConnected, "nor after a relaunch")

        PolicyEnvelope.clear()
        let back = await service.validAccessToken()
        XCTAssertEqual(back, "token-fixture", "it was kept, and works again when the company leaves the phone")
    }

    func testACompanyPhoneIsNotAskedToSignIn() {
        let gap = CredentialGap(provider: .chatgpt, kind: .missing, credential: .account)
        let model = ModelConfig(id: "chatgpt", name: "ChatGPT", provider: LLMProvider.chatgpt.rawValue,
                                apiKey: "", model: "gpt-fixture", baseURL: "")
        func title() -> String? {
            CredentialSignInPrompt.resolve(model: model, chatgptConnected: false, googleConnected: false,
                                           xaiConnected: false)?.title
        }
        XCTAssertEqual(title(), "Sign in to ChatGPT")

        manage()
        XCTAssertEqual(title(), "Choose another AI model")
        XCTAssertEqual(gap.reason, "signing in with ChatGPT isn't available on your company's phone")
    }
}
