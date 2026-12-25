import XCTest
@testable import OpenGlasses

/// Plan OY P2: who the app says it is, the trip to the sign-in page, and what comes back from it.
@MainActor
final class MCPAuthRequestTests: XCTestCase {
    private typealias F = MCPAuthFixture
    private var party: MCPAuthParty!
    private var store: MCPTokenStore!

    override func setUp() {
        super.setUp()
        party = MCPAuthParty()
        store = MCPTokenStore(storage: MCPAuthMemoryItems().storage)
    }

    private func identity(_ changes: [String: Any], supplied: MCPSuppliedClientID? = nil) async throws -> MCPClientIdentity {
        try await MCPClientIdentity.resolve(for: try F.read(changes), supplied: supplied, store: store, network: party)
    }

    // MARK: - The four identities

    func testTheAddressesThatNeverMove() {
        XCTAssertEqual(MCPAuthClient.metadataDocument, "https://avenkin.com/oauth/mcp-client.json")
        XCTAssertEqual(MCPAuthClient.redirect, "https://avenkin.com/mcp/signed-in")
        XCTAssertEqual(MCPAuthClient.name, "Avenkin")
    }

    private let everything: [String: Any] = ["client_id_metadata_document_supported": true, "registration_endpoint": F.register]

    func testASuppliedIDComesFirst() async throws {
        let found = try await identity(everything, supplied: MCPSuppliedClientID(clientID: "mine"))
        XCTAssertEqual(found, MCPClientIdentity(clientID: "mine", source: .supplied, issuer: F.issuer))
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testAnIDSuppliedForAnotherSignInServerIsNotUsed() async throws {
        let found = try await identity(everything, supplied: MCPSuppliedClientID(clientID: "mine", issuer: "https://b.example.test"))
        XCTAssertEqual(found.source, .metadataDocument)
    }

    func testTheMetadataDocumentComesBeforeRegistration() async throws {
        let found = try await identity(everything)
        XCTAssertEqual(found.clientID, MCPAuthClient.metadataDocument)
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testRegistrationSaysItIsANativeAppWithNoSecret() async throws {
        party.answer(F.register, .json(["client_id": "given"], status: 201))
        let found = try await identity(["registration_endpoint": F.register])
        XCTAssertEqual(found, MCPClientIdentity(clientID: "given", source: .registered, issuer: F.issuer))
        let body = try XCTUnwrap(party.calls.first?.body)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(sent["application_type"] as? String, "native")
        XCTAssertEqual(sent["token_endpoint_auth_method"] as? String, "none")
        XCTAssertEqual(sent["client_name"] as? String, "Avenkin")
        XCTAssertEqual(sent["redirect_uris"] as? [String], [MCPAuthClient.redirect])
        XCTAssertEqual(sent["grant_types"] as? [String], ["authorization_code", "refresh_token"])
    }

    func testARegistrationIsReusedOnlyAtItsOwnIssuer() async throws {
        party.answer(F.register, .json(["client_id": "given"]))
        _ = try await identity(["registration_endpoint": F.register])
        _ = try await identity(["registration_endpoint": F.register])
        XCTAssertEqual(party.calls.count, 1)
        XCTAssertNil(store.registration(for: "https://b.example.test"))
    }

    func testARefusedRegistrationHasItsOwnReason() async {
        party.answer(F.register, .refusal("invalid_redirect_uri"))
        await assertStops(.registrationRefused) { _ = try await self.identity(["registration_endpoint": F.register]) }
    }

    func testWithNoWayInTheWearerHasToSupplyAnID() async {
        await assertStops(.clientIDNeeded) { _ = try await self.identity([:]) }
    }

    func testAnIdentityFromAnotherIssuerCannotBeUsed() throws {
        XCTAssertThrowsError(try MCPAuthRequest(
            metadata: try F.read(), identity: MCPClientIdentity(clientID: "x", source: .registered, issuer: "https://b.example.test"),
            resource: F.serverURL, scope: nil, secrets: F.secrets)) { XCTAssertEqual($0 as? MCPAuthError, .issuerMismatch) }
    }

    // MARK: - The address

    func testTheAuthorizationAddress() throws {
        let request = try F.request(["authorization_endpoint": F.authorize + "?tenant=a"], scope: "read write")
        let parts = try XCTUnwrap(URLComponents(url: request.address, resolvingAgainstBaseURL: false))
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] { query[item.name] = item.value }
        XCTAssertEqual(query, [
            "tenant": "a", "response_type": "code", "client_id": "client-1", "redirect_uri": MCPAuthClient.redirect,
            "code_challenge": PKCE.challenge(for: F.secrets.verifier), "code_challenge_method": "S256",
            "state": F.secrets.state, "resource": F.serverURL, "scope": "read write",
        ])
        XCTAssertFalse(request.address.absoluteString.contains(F.secrets.verifier))
        XCTAssertFalse(try F.request().address.absoluteString.contains("scope="))
    }

    private func assertReserved(_ query: String, line: UInt = #line) {
        XCTAssertThrowsError(try F.request(["authorization_endpoint": F.authorize + "?" + query]), query, line: line) {
            XCTAssertEqual($0 as? MCPAuthError, .reservedQueryItem, query, line: line)
        }
    }

    func testThePagesAddressMayNotSetANameOfOurs() {
        for name in ["response_type", "client_id", "redirect_uri", "code_challenge", "code_challenge_method", "state",
                     "resource", "scope"] {
            assertReserved(name + "=x")
            assertReserved("tenant=a&" + name + "=x")
        }
    }

    func testAnotherCaseOrEncodingOfANameIsTheSameName() {
        for query in ["Client_ID=x", "STATE=x", "redirect%5Furi=x", "%73tate=x", "state", "a=1;state=x"] { assertReserved(query) }
    }

    func testAHarmlessItemStaysAndOursGoInOnce() throws {
        let address = try F.request(["authorization_endpoint": F.authorize + "?tenant=a&statement=b"], scope: "read").address
        let names = try XCTUnwrap(URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems).map(\.name)
        XCTAssertEqual(names.sorted(), (["tenant", "statement"] + MCPAuthRequest.reservedNames).sorted())
    }

    func testEachSignInHasItsOwnSecrets() {
        let one = MCPAuthSecrets.fresh(), two = MCPAuthSecrets.fresh()
        XCTAssertNotEqual(one.state, two.state)
        XCTAssertNotEqual(one.verifier, two.verifier)
        XCTAssertNotEqual(one.state, one.verifier)
    }

    // MARK: - What comes back

    private func stops(_ expected: MCPAuthError, _ query: String, base: String = MCPAuthClient.redirect,
                       metadata: [String: Any] = [:], line: UInt = #line) throws {
        let request = try F.request(metadata)
        XCTAssertThrowsError(try request.code(from: try F.callback(query, base: base)), line: line) {
            XCTAssertEqual($0 as? MCPAuthError, expected, line: line)
        }
    }

    private let good = "code=\(F.code)&state=\(F.secrets.state)"

    func testAGoodAnswerGivesTheCode() throws {
        XCTAssertEqual(try F.request().code(from: try F.callback(good)), F.code)
        let named = good + "&iss=https%3A%2F%2Flogin.example.test"
        XCTAssertEqual(try F.request(["authorization_response_iss_parameter_supported": true]).code(from: try F.callback(named)), F.code)
    }

    func testOnlyTheExactRedirectIsTaken() throws {
        for base in ["https://avenkin.com/mcp/signed-in/", "https://avenkin.com/mcp", "http://avenkin.com/mcp/signed-in",
                     "https://evil.example.test/mcp/signed-in", "https://avenkin.com:8443/mcp/signed-in", "avenkin://mcp/signed-in"] {
            try stops(.wrongRedirect, good, base: base)
        }
        try stops(.wrongRedirect, good + "#x")
        try stops(.wrongRedirect, good + "&code=other")
    }

    func testAWrongStateIsRefused() throws {
        try stops(.stateMismatch, "code=\(F.code)&state=fake-state-2")
        try stops(.stateMismatch, "code=\(F.code)&state=")
        try stops(.stateMismatch, "code=\(F.code)")
    }

    func testAStateIsGoodOnce() throws {
        let request = try F.request()
        XCTAssertThrowsError(try request.code(from: try F.callback("code=x&state=wrong")))
        XCTAssertEqual(try request.code(from: try F.callback(good)), F.code, "a wrong answer does not spend it")
        XCTAssertThrowsError(try request.code(from: try F.callback(good))) { XCTAssertEqual($0 as? MCPAuthError, .stateReused) }
    }

    func testAnAnswerFromAnotherIssuerIsRefused() throws {
        try stops(.wrongIssuer, good + "&iss=https%3A%2F%2Fevil.example.test")
        try stops(.wrongIssuer, good + "&iss=")
    }

    func testAMissingIssuerIsRefusedWhenTheServerSaysItSendsOne() throws {
        try stops(.issuerMissing, good, metadata: ["authorization_response_iss_parameter_supported": true])
    }

    func testARefusalOnThePage() throws {
        try stops(.accessDenied, "error=access_denied&state=\(F.secrets.state)")
        try stops(.authorizationRefused, "error=anything%20at%20all&state=\(F.secrets.state)")
        try stops(.stateMismatch, "error=access_denied")
        try stops(.wrongIssuer, "error=access_denied&state=\(F.secrets.state)&iss=x")
        try stops(.codeMissing, "state=\(F.secrets.state)")
    }

    func testTheExchangeCarriesTheVerifierAndTheResource() async throws {
        let call = try F.request().exchange(code: F.code)
        XCTAssertEqual(call.url.absoluteString, F.tokenAddress)
        _ = try await party.send(call)
        XCTAssertEqual(party.form(F.tokenAddress), [
            "grant_type": "authorization_code", "code": F.code, "redirect_uri": MCPAuthClient.redirect,
            "client_id": "client-1", "code_verifier": F.secrets.verifier, "resource": F.serverURL,
        ])
    }

    func testStatesAreComparedWhole() {
        XCTAssertTrue(MCPAuthRequest.areEqual("abc", "abc"))
        for other in ["abd", "xbc", "ab", "abcd", ""] { XCTAssertFalse(MCPAuthRequest.areEqual("abc", other), other) }
    }

    // MARK: - The token answer

    private func read(_ object: [String: Any], status: Int = 200) throws -> MCPTokenAnswer {
        try MCPTokenAnswer.read(MCPAuthAnswer(status: status, contentType: "application/json",
                                              body: try JSONSerialization.data(withJSONObject: object)))
    }

    func testATokenAnswerIsRead() throws {
        XCTAssertEqual(try read(F.tokens()), MCPTokenAnswer(accessToken: F.access, refreshToken: F.refresh, lifetime: 3600, scope: nil))
        XCTAssertEqual(try read(["access_token": "a", "expires_in": "60"]).lifetime, 60)
        XCTAssertNil(try read(["access_token": "a", "refresh_token": ""]).refreshToken)
    }

    func testAnAnswerThatIsNotABearerTokenIsRefused() {
        for object: [String: Any] in [[:], ["access_token": ""], ["access_token": "a\r\nX-Other: b"],
                                      ["access_token": "a", "token_type": "mac"]] {
            XCTAssertThrowsError(try read(object)) { XCTAssertEqual($0 as? MCPAuthError, .tokenAnswerUnreadable) }
        }
    }

    func testARefusedExchangeKeepsOnlyAListedWord() {
        XCTAssertThrowsError(try read(["error": "invalid_grant", "error_description": F.code], status: 400)) {
            XCTAssertEqual($0 as? OAuthTokenEndpointError, OAuthTokenEndpointError(status: 400, code: .invalidGrant))
            XCTAssertEqual(MCPAuthError.summary(of: $0).detail?.description, "invalid_grant")
        }
        XCTAssertThrowsError(try read(["error": "made_up"], status: 400)) {
            XCTAssertEqual(MCPAuthError.summary(of: $0).detail?.description, "other")
        }
    }
}
