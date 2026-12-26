import XCTest
@testable import OpenGlasses

/// Plan OY P2: a whole sign-in against a scripted server, and proof that nothing secret in it is
/// logged, described or left in an error.
@MainActor
final class MCPSignInCoordinatorTests: XCTestCase {
    private typealias F = MCPAuthFixture

    private var party: MCPAuthParty!
    private var items: MCPAuthMemoryItems!
    private var store: MCPTokenStore!
    private var asked: [MCPSignInConfirmation] = []
    private var opened: [URL] = []
    private var mayContinue = true
    private var isUnchanged = true
    private var query = ""
    private var pageError: Error?
    private var whileAsked: (@MainActor () async -> Void)?

    override func setUp() {
        super.setUp()
        party = MCPAuthParty()
        items = MCPAuthMemoryItems()
        store = MCPTokenStore(storage: items.storage)
        (asked, opened, mayContinue, isUnchanged, pageError) = ([], [], true, true, nil)
        whileAsked = nil
        query = "code=\(F.code)&state=\(F.secrets.state)"
        party.answer(F.resourceAtPath, .json(F.resource(["scopes_supported": ["read", "write"], "resource_name": "Big\nBank"])))
        party.answer(F.metadataAddress, .json(F.metadata(["registration_endpoint": F.register, "revocation_endpoint": F.revoke])))
        party.answer(F.register, .json(["client_id": "given"], status: 201))
        party.answer(F.tokenAddress, .json(F.tokens()))
    }

    private func makeCoordinator(challenge: MCPAuthChallenge = MCPAuthChallenge(),
                                 flights: SingleFlightRefresher = SingleFlightRefresher()) -> MCPSignInCoordinator {
        MCPSignInCoordinator(
            seams: MCPSignInCoordinator.Seams(
                ask: { _ in challenge },
                confirm: { question in
                    self.asked.append(question)
                    await self.whileAsked?()
                    return self.mayContinue
                },
                openSignInPage: { address, redirect in
                    self.opened.append(address)
                    if let error = self.pageError { throw error }
                    return try F.callback(self.query, base: redirect.absoluteString)
                },
                isUnchanged: { _ in self.isUnchanged },
                makeSecrets: { F.secrets },
                now: { F.start }),
            store: store, network: party, flights: flights)
    }

    private func signIn(_ origin: MCPSignInOrigin = .addedByWearer) async throws {
        try await makeCoordinator().signIn(to: F.server(), origin: origin)
    }

    // MARK: - The flow

    func testAWholeSignIn() async throws {
        try await signIn()
        XCTAssertEqual(party.addresses, [F.resourceAtPath, F.metadataAddress, F.register, F.tokenAddress])
        XCTAssertEqual(opened.count, 1)
        let kept = try XCTUnwrap(store.record(for: F.server()))
        XCTAssertEqual(kept.accessToken, F.access)
        XCTAssertEqual(kept.refreshToken, F.refresh)
        XCTAssertEqual(kept.clientID, "given")
        XCTAssertEqual(kept.issuer, F.issuer)
        XCTAssertEqual(kept.scope, "read write")
        XCTAssertEqual(kept.expiresAt, F.start.addingTimeInterval(3600))
        XCTAssertEqual(kept.revocationEndpoint?.absoluteString, F.revoke)
        XCTAssertEqual(party.form(F.tokenAddress)["code_verifier"], F.secrets.verifier)
        XCTAssertEqual(party.form(F.tokenAddress)["resource"], F.serverURL)
    }

    func testAServerTheWearerAddedIsConfirmedInTheAppsWords() async throws {
        try await signIn()
        XCTAssertEqual(asked, [MCPSignInConfirmation(serverLabel: "Notes", serverHost: "mcp.example.test",
                                                     signInHost: "login.example.test", isDifferentSite: true,
                                                     serverCallsItself: "Big Bank",
                                                     requestedScopes: ["read", "write"])])
    }

    private func scopeSent() -> String? {
        opened.last.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "scope" }?.value
    }

    func testTheWearerIsShownTheAccessThatIsThenAskedFor() async throws {
        try await signIn()
        XCTAssertEqual(scopeSent(), "read write")
        XCTAssertEqual(asked.last?.requestedScopes.joined(separator: " "), scopeSent())

        try await makeCoordinator(challenge: MCPAuthChallenge(scope: "read"))
            .signIn(to: F.server(), origin: .addedByWearer, scope: "read admin")
        XCTAssertEqual(scopeSent(), "read admin")
        XCTAssertEqual(asked.last?.requestedScopes, ["read", "admin"])
    }

    /// A name past the most that are shown would otherwise be asked for without the wearer seeing it.
    func testAccessThatCannotBeShownIsNotAskedFor() async throws {
        let many = (1...40).map { "s\($0)" }
        let long = String(repeating: "x", count: 200)
        try await makeCoordinator(challenge: MCPAuthChallenge(scope: ([long] + many).joined(separator: " ")))
            .signIn(to: F.server(), origin: .addedByWearer)
        let shown = try XCTUnwrap(asked.last).requestedScopes
        XCTAssertEqual(shown, Array(many.prefix(32)))
        XCTAssertEqual(scopeSent(), shown.joined(separator: " "))
    }

    func testNoAccessNamedIsShownAndSentAsNone() async throws {
        party.answer(F.resourceAtPath, .json(F.resource()))
        try await signIn()
        XCTAssertEqual(asked.last?.requestedScopes, [])
        XCTAssertNil(scopeSent())
    }

    func testTheSignInServerOfTheLastTryIsKnownOnceItsDetailsAreRead() async throws {
        let coordinator = makeCoordinator()
        XCTAssertNil(coordinator.lastIssuer)
        pageError = MCPAuthError.signInPageClosed
        await assertStops(.signInPageClosed) { try await coordinator.signIn(to: F.server(), origin: .addedByWearer) }
        XCTAssertEqual(coordinator.lastIssuer, F.issuer)

        party.answer(F.metadataAddress, .json(F.metadata(["issuer": "https://evil.example.test"])))
        await assertStops(.issuerMismatch) { try await coordinator.signIn(to: F.server(), origin: .addedByWearer) }
        XCTAssertNil(coordinator.lastIssuer)
    }

    func testASecondTapWhileSigningInIsRefused() async throws {
        let coordinator = makeCoordinator()
        whileAsked = {
            await assertStops(.alreadySigningIn) { try await coordinator.signIn(to: F.server(), origin: .addedByWearer) }
        }
        try await coordinator.signIn(to: F.server(), origin: .addedByWearer)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(opened.count, 1)

        whileAsked = nil
        try await coordinator.signIn(to: F.server(), origin: .addedByWearer)
        XCTAssertEqual(opened.count, 2, "and it is free again afterwards")
    }

    /// A renewal of the sign-in before this one is running when the new tokens are kept.
    func testANewSignInEndsTheRenewalOfTheOneBefore() async throws {
        let earlier = try F.record()
        try store.save(earlier)
        let flights = SingleFlightRefresher()
        let coordinator = makeCoordinator(flights: flights)
        let isCommitted = await flights.refresh(earlier.refreshKey, fetch: {
            try await coordinator.signIn(to: F.server(), origin: .addedByWearer)
        }, commit: { _ in })
        XCTAssertFalse(isCommitted)
        XCTAssertEqual(store.record(for: F.server())?.clientID, "given")
    }

    func testDecliningOpensNothingAndSendsNothing() async {
        mayContinue = false
        await assertStops(.notConfirmed) { try await self.signIn() }
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(party.calls(to: F.register).isEmpty, "not even a registration")
        XCTAssertEqual(items.accounts, [])
    }

    func testACatalogueEntryIsNotAskedAboutAndIsHeldToItsHosts() async throws {
        try await signIn(.catalogue(signInHosts: ["Login.Example.Test"]))
        XCTAssertTrue(asked.isEmpty)
        await assertStops(.unexpectedSignInHost) { try await self.signIn(.catalogue(signInHosts: ["mcp.example.test"])) }
        XCTAssertEqual(opened.count, 1)
    }

    func testThePageOpensOnceForOneTap() async {
        query = "code=\(F.code)&state=wrong"
        await assertStops(.stateMismatch) { try await self.signIn() }
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(party.calls(to: F.tokenAddress).isEmpty, "the code went nowhere")
        XCTAssertNil(store.record(for: F.server()))
    }

    func testACodeFromAnotherIssuerGoesNowhere() async {
        query += "&iss=https%3A%2F%2Fevil.example.test"
        await assertStops(.wrongIssuer) { try await self.signIn() }
        XCTAssertTrue(party.calls(to: F.tokenAddress).isEmpty)
    }

    func testAnErrorFromThePageIsNotPassedOn() async {
        pageError = NSError(domain: "page", code: 1, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://x.test/?code=" + F.code])
        await assertStops(.signInPageClosed) { try await self.signIn() }
    }

    func testAServerRemovedMeanwhileKeepsNothing() async {
        isUnchanged = false
        await assertStops(.serverChanged) { try await self.signIn() }
        XCTAssertNil(store.record(serverID: F.server().id))
    }

    func testTokensThatCannotBeKeptAreAFailure() async {
        items.refuseWrites()
        await assertStops(.couldNotStore) { try await self.signIn() }
    }

    func testAForgottenRegistrationIsMadeAgainNextTime() async throws {
        party.answer(F.tokenAddress, .refusal("invalid_client", status: 401), .json(F.tokens()))
        do {
            try await signIn()
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? OAuthTokenEndpointError, OAuthTokenEndpointError(status: 401, code: .invalidClient)) }
        XCTAssertNil(store.registration(for: F.issuer))
        try await signIn()
        XCTAssertEqual(party.calls(to: F.register).count, 2)
    }

    func testMoreAccessAsksForWhatTheServerNamed() async throws {
        try await makeCoordinator(challenge: MCPAuthChallenge(scope: "read"))
            .signIn(to: F.server(), origin: .addedByWearer, scope: "read admin")
        XCTAssertTrue(try XCTUnwrap(opened.first?.absoluteString).contains("scope=read%20admin"))
    }

    // MARK: - Nothing secret is written down

    private static let secrets = [F.access, F.accessTwo, F.refresh, F.refreshTwo, F.code, F.secrets.verifier, F.secrets.state]

    private func assertClean(_ text: String, _ what: String, line: UInt = #line) {
        for secret in Self.secrets { XCTAssertFalse(text.contains(secret), "\(what) shows \(secret)", line: line) }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        var all: [String] { lock.withLock { kept } }
        func add(_ text: String) { lock.withLock { kept.append(text) } }
    }

    func testNothingSecretReachesTheLog() async throws {
        let lines = Lines()
        let tap = PrivacyLog.addTap { event, line in
            lines.add(line)
            lines.add("\(event)")
        }
        defer { PrivacyLog.removeTap(tap) }

        try await signIn()
        let kept = try XCTUnwrap(store.record(for: F.server()))
        let refresher = MCPTokenRefresher(store: store, network: party, flights: SingleFlightRefresher(), clock: { F.start })
        party.answer(F.tokenAddress, .json(["error": F.refresh], status: 400), .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        _ = await refresher.renew(kept)
        _ = await refresher.renew(kept)
        party.answer(F.revoke, MCPAuthParty.Reply(status: 200))
        _ = await MCPSignOut(store: store, network: party, flights: SingleFlightRefresher()).signOut(F.server())
        query = "code=\(F.code)&state=\(F.secrets.state)&iss=\(F.code)"
        await assertStops(.wrongIssuer) { try await self.signIn() }

        let text = lines.all.joined(separator: "\n")
        for step in PrivacyLog.MCPSignInStep.allCases { XCTAssertTrue(text.contains(step.rawValue), "\(step.rawValue) was logged") }
        assertClean(text, "the log")
        for address in [F.issuer, "login.example.test", "mcp.example.test", "Big"] { XCTAssertFalse(text.contains(address), address) }
    }

    func testNothingSecretIsInADescription() async throws {
        let request = try F.request()
        let record = try F.record()
        let answer = MCPTokenAnswer(accessToken: F.access, refreshToken: F.refresh, lifetime: 1, scope: nil)
        // Not the scripted party: it holds the answers it was given.
        let coordinator = MCPSignInCoordinator(
            seams: MCPSignInCoordinator.Seams(confirm: { _ in true }, openSignInPage: { address, _ in address },
                                              isUnchanged: { _ in true }),
            store: store)
        let values: [Any] = [
            F.secrets, request, answer, record, request.exchange(code: F.code), record.renewal(with: F.refresh),
            try XCTUnwrap(record.revocation()), MCPTokenRefresher.Outcome.current(record),
            MCPSignOut.Local(record: record, isDeleted: true), store as Any, coordinator,
            MCPAuthAnswer(status: 200, contentType: nil, body: Data(F.access.utf8)),
        ]
        for value in values {
            let name = "\(type(of: value))"
            assertClean(String(describing: value), name)
            assertClean(String(reflecting: value), name)
            var dumped = ""
            dump(value, to: &dumped)
            assertClean(dumped, name + " dumped")
        }
    }

    /// `MCPAuthError` itself is not looped over: its cases carry nothing, so there is nothing in them
    /// to find. What can carry something is an error made from an answer, or one from the system.
    func testNothingSecretIsInAnError() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["error": F.refresh, "error_description": F.access])
        let refusal = OAuthTokenEndpointError(status: 400, body: body)
        assertClean("\(refusal) \(refusal.localizedDescription) \(MCPAuthError.summary(of: refusal))", "a refusal's body")
        let failing = URLError(.timedOut, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://x.test/?code=" + F.code,
                                                     NSLocalizedDescriptionKey: F.secrets.state])
        assertClean("\(MCPAuthError.summary(of: failing))", "the summary of a system error")
        pageError = failing
        do {
            try await signIn()
            XCTFail("expected a failure")
        } catch { assertClean("\(error) \(String(reflecting: error)) \(error.localizedDescription)", "an error from the page") }
        pageError = nil

        party.answer(F.tokenAddress, .json(["error": F.code, "error_description": F.secrets.verifier], status: 400))
        do {
            try await signIn()
            XCTFail("expected a refusal")
        } catch {
            assertClean("\(error) \(String(reflecting: error)) \(error.localizedDescription) \(MCPAuthError.summary(of: error))",
                        "a refused exchange")
        }
    }
}
