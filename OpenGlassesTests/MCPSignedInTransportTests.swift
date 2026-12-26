import XCTest
@testable import OpenGlasses

/// Plan OY P2: what the MCP transport does with a sign-in, over the real transport with scripted
/// replies. The first request to a server is the question that finds out how it talks.
@MainActor
final class MCPSignedInTransportTests: XCTestCase {
    private typealias F = MCPAuthFixture
    private typealias Scripted = MockURLProtocol.Scripted

    private var party: MCPAuthParty!
    private var store: MCPTokenStore!
    private var clock: MCPAuthTestClock!

    private let modern = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"supportedVersions":["2026-07-28"]}}"#)
    private let ok = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#)
    private let list: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": [String: Any]()]

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        HTTPTransport.startOver(with: F.server())
        party = MCPAuthParty()
        store = MCPTokenStore(storage: MCPAuthMemoryItems().storage)
        clock = MCPAuthTestClock()
    }

    override func tearDown() {
        HTTPTransport.startOver(with: F.server())
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeTransport() -> HTTPTransport {
        let clock = self.clock!
        return HTTPTransport(
            session: MockURLProtocol.session(),
            processingConsent: CloudConsentFixture.conversation(origins: ["https://mcp.example.test", "https://other.example.test",
                                                                          "http://192.168.1.20"]),
            signIns: MCPTokenRefresher(store: store, network: party, flights: SingleFlightRefresher(), clock: { clock.now }))
    }

    private func refusal(_ status: Int, _ challenge: String, body: String = "") -> Scripted {
        var answer = Scripted.http(status, body)
        answer.headers = ["WWW-Authenticate": challenge]
        return answer
    }

    private func sent(_ header: String = "Authorization") -> [String?] {
        MockURLProtocol.requests.map { $0.request.value(forHTTPHeaderField: header) }
    }

    private func ask(_ server: MCPServerConfig = F.server()) async throws {
        _ = try await makeTransport().request(list, server: server)
    }

    // MARK: - Carrying the token

    func testTheTokenReplacesASavedOne() async throws {
        let server = F.server(headers: ["authorization": "Bearer pasted", "X-Team": "a"])
        try store.save(try F.record(for: server))
        MockURLProtocol.script = [modern, ok]
        try await ask(server)
        XCTAssertEqual(sent(), ["Bearer " + F.access, "Bearer " + F.access])
        XCTAssertEqual(sent("X-Team"), ["a", "a"])
        for request in MockURLProtocol.requests {
            XCTAssertFalse(try XCTUnwrap(request.request.url?.absoluteString).contains(F.access))
            XCTAssertFalse(String(decoding: request.body ?? Data(), as: UTF8.self).contains(F.access))
        }
    }

    func testTheTokenGoesToNoOtherServerOrAddress() async throws {
        try store.save(try F.record())
        for other in [F.server("another"), F.server(url: "https://other.example.test/mcp"),
                      F.server(url: "https://mcp.example.test/other")] {
            MockURLProtocol.reset()
            MockURLProtocol.script = [modern, ok]
            try await ask(other)
            XCTAssertEqual(sent(), [nil, nil], other.url)
            HTTPTransport.startOver(with: other)
        }
    }

    func testTheTokenIsNeverSentUnencrypted() async throws {
        let server = F.server(url: "http://192.168.1.20/mcp")
        try store.save(try F.record(for: server))
        await assertStops(.addressNotSecure) { try await self.ask(server) }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testARequestWithATokenIsNotRedirected() async throws {
        try store.save(try F.record())
        let elsewhere = try XCTUnwrap(URL(string: "https://mcp.example.test/elsewhere"))
        MockURLProtocol.script = [.redirect(to: elsewhere), modern, ok]
        await assertStops(.redirected) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    /// The mock does offer a redirect, and one with no token is followed on the same host. Without
    /// this the test above could pass because nothing was ever offered.
    func testARequestWithNoTokenIsRedirectedOnTheSameHost() async throws {
        let elsewhere = try XCTUnwrap(URL(string: "https://mcp.example.test/elsewhere"))
        MockURLProtocol.script = [.redirect(to: elsewhere), modern, ok]
        try await ask()
        XCTAssertEqual(MockURLProtocol.requests.map { $0.request.url?.path }, ["/mcp", "/elsewhere", "/mcp"])
    }

    /// The piece that refuses the redirect when the system offers one.
    func testARedirectIsRefusedEvenOnTheSameHost() throws {
        let url = try XCTUnwrap(URL(string: F.serverURL))
        let lease = try CloudConsentFixture.conversation(origins: ["https://mcp.example.test"]).existingLease(url: url, scope: .conversation)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        var followed: URLRequest?
        CloudProcessingTransferDelegate(lease: lease, session: session, url: url, allowSameOriginRedirects: false)
            .urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: url)) { followed = $0 }
        XCTAssertNil(followed)
    }

    // MARK: - Renewing

    func testATokenAboutToRunOutIsRenewedFirst() async throws {
        try store.save(try F.record())
        clock.advance(3400)
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        MockURLProtocol.script = [modern, ok]
        try await ask()
        XCTAssertEqual(sent(), ["Bearer " + F.accessTwo, "Bearer " + F.accessTwo])
    }

    func testATokenWithMinutesLeftIsUsedWhenItCannotBeRenewed() async throws {
        try store.save(try F.record())
        clock.advance(3400)
        party.answer(F.tokenAddress, .offline)
        MockURLProtocol.script = [modern, ok]
        try await ask()
        XCTAssertEqual(sent(), ["Bearer " + F.access, "Bearer " + F.access])
    }

    func testARunOutTokenThatCannotBeRenewedIsNotSent() async throws {
        try store.save(try F.record())
        clock.advance(3700)
        party.answer(F.tokenAddress, .offline)
        await assertStops(.renewalFailed) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .notRenewed)
        XCTAssertNotNil(store.record(for: F.server()))
    }

    func testARefusedTokenIsRenewedAndTheRequestSentAgain() async throws {
        try store.save(try F.record())
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        MockURLProtocol.script = [modern, .http(401), ok]
        try await ask()
        XCTAssertEqual(sent(), ["Bearer " + F.access, "Bearer " + F.access, "Bearer " + F.accessTwo])
        XCTAssertNil(HTTPTransport.signInReading(for: F.server()))
    }

    func testAServerThatKeepsRefusingIsAskedTwiceAndNoMore() async throws {
        try store.save(try F.record())
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        MockURLProtocol.script = [.http(401)]
        await assertStops(.tokenRefused) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
        XCTAssertEqual(party.calls.count, 1)
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .refused)
    }

    /// One renewal covers every request a call makes, not one for each.
    func testTheRenewalIsCountedOverTheWholeCall() async throws {
        try store.save(try F.record())
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        MockURLProtocol.script = [.http(401), modern, .http(401)]
        await assertStops(.tokenRefused) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 3)
        XCTAssertEqual(party.calls.count, 1)
    }

    func testADeadSignInEnds() async throws {
        try store.save(try F.record())
        party.answer(F.tokenAddress, .refusal("invalid_grant"))
        MockURLProtocol.script = [.http(401)]
        await assertStops(.signInEnded) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertNil(store.record(for: F.server()))
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .ended)

        // The next call has no token, and the reason is still the sign-in that ended.
        do {
            try await ask()
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MCPTransportError, .http(status: 401, body: "")) }
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .ended)
    }

    func testAnOlderServersHandshakeDoesNotHideARefusal() async throws {
        try store.save(try F.record())
        party.answer(F.tokenAddress, .refusal("invalid_grant"))
        MockURLProtocol.script = [.http(400, "no session"), .http(401)]
        await assertStops(.signInEnded) { try await self.ask() }
        XCTAssertNil(HTTPTransport.rememberedEra(for: F.server()))
    }

    // MARK: - More access

    func testAServerThatWantsMoreAccessWaitsForTheWearer() async throws {
        try store.save(try F.record())
        MockURLProtocol.script = [modern, refusal(403, #"Bearer error="insufficient_scope", scope="read write""#), ok]
        await assertStops(.moreAccessNeeded) { try await self.ask() }
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
        XCTAssertTrue(party.calls.isEmpty)
        XCTAssertNotNil(store.record(for: F.server()))
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .moreAccess(["read", "write"]))

        try await ask()
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .moreAccess(["read", "write"]), "still wanted")
    }

    /// A sign-in the wearer starts and then cancels asks the server without a token.
    func testAskingWhereToSignInKeepsWhatWasSaidBefore() async throws {
        try store.save(try F.record())
        MockURLProtocol.script = [modern, refusal(403, #"Bearer error="insufficient_scope", scope="read write""#), refusal(401, "Bearer")]
        await assertStops(.moreAccessNeeded) { try await self.ask() }
        _ = try await makeTransport().signInChallenge(of: F.server())
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .moreAccess(["read", "write"]))
    }

    func testATokenEchoedAsAScopeIsNotInTheReading() async throws {
        try store.save(try F.record())
        MockURLProtocol.script = [modern, refusal(403, "Bearer error=\"insufficient_scope\", scope=\"read \(F.access)\"")]
        await assertStops(.moreAccessNeeded) { try await self.ask() }
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()), .moreAccess(["read"]))
    }

    func testAnyOtherRefusalKeepsItsStatusAndLosesItsBody() async throws {
        try store.save(try F.record())
        MockURLProtocol.script = [modern, .http(403, "you sent Bearer " + F.access)]
        do {
            try await ask()
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? MCPTransportError, .http(status: 403, body: ""))
            XCTAssertFalse(error.localizedDescription.contains(F.access))
        }
    }

    // MARK: - Without a sign-in

    func testARefusalWithNoTokenIsTheSameFailureAndSaysASignInIsNeeded() async throws {
        MockURLProtocol.script = [refusal(401, #"Bearer resource_metadata="https://mcp.example.test/about", scope="read""#, body: "who?")]
        do {
            try await ask()
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MCPTransportError, .http(status: 401, body: "who?")) }
        XCTAssertEqual(HTTPTransport.signInReading(for: F.server()),
                       .needed(MCPAuthChallenge(resourceMetadata: "https://mcp.example.test/about", scope: "read")))
        XCTAssertNil(HTTPTransport.signInReading(for: F.server(url: "https://other.example.test/mcp")))
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testASavedTokenEchoedInARefusalIsNotInTheReading() async throws {
        let server = F.server(headers: ["Authorization": "Bearer pasted-1"])
        MockURLProtocol.script = [refusal(401, "Bearer resource_metadata=\"https://mcp.example.test/pasted-1\", scope=\"read pasted-1\", error=\"pasted-1\"")]
        do {
            try await ask(server)
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MCPTransportError, .http(status: 401, body: "")) }
        XCTAssertEqual(HTTPTransport.signInReading(for: server), .needed(MCPAuthChallenge(scope: "read")))
    }

    func testAskingWhereToSignInCarriesNoCredential() async throws {
        let server = F.server(headers: ["Authorization": "Bearer pasted", "X-API-Key": "pasted"])
        try store.save(try F.record(for: server))
        MockURLProtocol.script = [refusal(401, "Bearer")]
        let challenge = try await makeTransport().signInChallenge(of: server)
        XCTAssertEqual(challenge, MCPAuthChallenge())
        XCTAssertEqual(sent(), [nil])
        XCTAssertEqual(sent("X-API-Key"), [nil])
        MockURLProtocol.reset()
        MockURLProtocol.script = [modern]
        await assertStops(.signInNotAsked) { _ = try await self.makeTransport().signInChallenge(of: server) }
    }

    // MARK: - Ending a session

    func testSigningOutEndsTheSessionWithTheTokenThatWasDeleted() async throws {
        try store.save(try F.record(revocable: false))
        var accepted = Scripted.json(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        accepted.headers = ["mcp-session-id": "s-1"]
        MockURLProtocol.script = [.http(400, "older"), accepted, .http(202), ok]
        let transport = makeTransport()
        _ = try await transport.request(list, server: F.server())
        let before = MockURLProtocol.requestCount
        let outcome = await MCPSignOut(store: store, network: party, flights: SingleFlightRefresher())
            .signOut(F.server(), transport: transport)
        XCTAssertEqual(outcome, .onThisPhoneOnly)
        XCTAssertEqual(MockURLProtocol.requestCount, before + 1)
        XCTAssertEqual(MockURLProtocol.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(MockURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer " + F.access)
        XCTAssertNil(HTTPTransport.rememberedEra(for: F.server()))
    }

    // MARK: - The real network behind a sign-in

    private func makeNetwork() -> URLSessionMCPAuthNetwork {
        URLSessionMCPAuthNetwork(session: MockURLProtocol.session(),
                                 processingConsent: CloudConsentFixture.conversation(origins: [F.issuer, "http://login.example.test"]))
    }

    func testAMetadataFetchIsAPlainGet() async throws {
        MockURLProtocol.script = [.json("{}")]
        let answer = try await makeNetwork().send(.metadata(try XCTUnwrap(URL(string: F.metadataAddress))))
        XCTAssertEqual(answer.status, 200)
        XCTAssertEqual(answer.body, Data("{}".utf8))
        let request = try XCTUnwrap(MockURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(request.timeoutInterval, MCPAuthLimits.timeout)
    }

    func testAMetadataFetchIsNotRedirected() async throws {
        let elsewhere = try XCTUnwrap(URL(string: F.issuer + "/elsewhere"))
        MockURLProtocol.script = [.redirect(to: elsewhere, status: 302), .json("{}")]
        let answer = try await makeNetwork().send(.metadata(try XCTUnwrap(URL(string: F.metadataAddress))))
        XCTAssertEqual(answer.status, 302)
        XCTAssertTrue(answer.isRedirect)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    /// The session the app uses, not the one the tests put in its place.
    func testTheAppsOwnSessionKeepsNothingAndHasATotalLimit() {
        let session = URLSessionMCPAuthNetwork.isolated
        XCTAssertTrue(URLSessionMCPAuthNetwork().session === session)
        let configuration = session.configuration
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertNil(configuration.urlCache)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 15)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 30)
    }

    func testAFormIsPosted() async throws {
        MockURLProtocol.script = [.json("{}")]
        _ = try await makeNetwork().send(try F.request().exchange(code: "a b&c"))
        XCTAssertEqual(MockURLProtocol.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(MockURLProtocol.lastRequest?.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertTrue(String(decoding: try XCTUnwrap(MockURLProtocol.lastBody), as: UTF8.self).contains("code=a%20b%26c"))
    }

    func testReadingStopsAtTheSizeLimit() async throws {
        MockURLProtocol.script = [Scripted(body: Data(count: MCPAuthLimits.maxBytes + 1))]
        let url = try XCTUnwrap(URL(string: F.metadataAddress))
        await assertStops(.metadataTooLarge) { _ = try await self.makeNetwork().send(.metadata(url)) }
    }

    func testAnUnencryptedAddressIsNotOpened() async throws {
        let url = try XCTUnwrap(URL(string: "http://login.example.test/x"))
        await assertStops(.addressNotSecure) { _ = try await self.makeNetwork().send(.metadata(url)) }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testMedicalLocalOnlyRefusesASignIn() async throws {
        let mode = MedicalEgressGuard.currentMode
        MedicalEgressGuard.currentMode = { .localOnly }
        defer { MedicalEgressGuard.currentMode = mode }
        do {
            _ = try await makeNetwork().send(.metadata(try XCTUnwrap(URL(string: F.metadataAddress))))
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? MedicalEgressRefusal, MedicalEgressRefusal(route: .mcpSignIn)) }
        XCTAssertEqual(MockURLProtocol.requestCount, 0)
    }

    func testTheRouteCarriesACredentialAndNothingElse() {
        XCTAssertEqual(NetworkRoute.mcpSignIn.dataClasses, [.credential])
        XCTAssertTrue(NetworkRoute.mcpSignIn.medicalPolicy.blocksLocalOnly)
    }
}
