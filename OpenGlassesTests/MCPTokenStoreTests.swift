import XCTest
@testable import OpenGlasses

/// Plan OY P2: where a sign-in is kept, how it is renewed, and how it ends.
@MainActor
final class MCPTokenStoreTests: XCTestCase {
    private typealias F = MCPAuthFixture
    private var party: MCPAuthParty!
    private var items: MCPAuthMemoryItems!
    private var store: MCPTokenStore!
    private var flights: SingleFlightRefresher!
    private var clock: MCPAuthTestClock!

    override func setUp() {
        super.setUp()
        party = MCPAuthParty()
        items = MCPAuthMemoryItems()
        flights = SingleFlightRefresher()
        store = MCPTokenStore(storage: items.storage, flights: flights)
        clock = MCPAuthTestClock()
    }

    private func makeRefresher() -> MCPTokenRefresher {
        let clock = self.clock!
        return MCPTokenRefresher(store: store, network: party, flights: flights, clock: { clock.now })
    }

    private func makeSignOut() -> MCPSignOut { MCPSignOut(store: store, network: party, flights: flights) }

    // MARK: - Keeping

    func testOneItemPerServerBoundToItsAddress() throws {
        let one = F.server("one"), two = F.server("two")
        try store.save(try F.record(for: one))
        try store.save(try F.record(for: two, access: F.accessTwo))
        XCTAssertEqual(items.accounts, ["mcpSignIn.servers", "mcpSignIn.tokens.one", "mcpSignIn.tokens.two"])
        XCTAssertEqual(store.record(for: one)?.accessToken, F.access)
        XCTAssertEqual(store.record(for: two)?.accessToken, F.accessTwo)
        XCTAssertNil(store.record(for: F.server("one", url: "https://mcp.example.test/other")))
        XCTAssertNil(store.record(for: F.server("three")))
    }

    func testARecordComesBackAsItWas() throws {
        let record = try F.record()
        try store.save(record)
        XCTAssertEqual(MCPTokenStore(storage: items.storage).record(serverID: record.serverID), record)
        XCTAssertEqual(record.issuer, F.issuer)
        XCTAssertEqual(record.resource, F.serverURL)
        XCTAssertEqual(record.clientID, "client-1")
    }

    func testRemovingOneLeavesTheOthers() throws {
        try store.save(try F.record(for: F.server("one")))
        try store.save(try F.record(for: F.server("two")))
        XCTAssertTrue(store.remove(serverID: "one"))
        XCTAssertNil(store.record(serverID: "one"))
        XCTAssertNotNil(store.record(serverID: "two"))
    }

    func testRemovingEverythingLeavesNothing() throws {
        try store.save(try F.record(for: F.server("one")))
        try store.saveRegistration(MCPClientIdentity(clientID: "given", source: .registered, issuer: F.issuer))
        store.removeAll()
        XCTAssertEqual(items.accounts, [])
    }

    func testTheRedactorIsGivenEveryToken() throws {
        try store.save(try F.record(for: F.server("one")))
        try store.save(try F.record(for: F.server("two"), access: F.accessTwo, refresh: nil))
        XCTAssertEqual(Set(store.knownTokens()), [F.access, F.refresh, F.accessTwo])
        let (text, _) = DiagnosticsRedactor.redact("sent \(F.access) and \(F.refresh)", extraSecrets: store.knownTokens())
        XCTAssertFalse(text.contains(F.access) || text.contains(F.refresh), text)
    }

    /// The report's list of credentials reads this store.
    func testTheReportsRedactorReadsTheStore() throws {
        XCTAssertTrue(try XCTUnwrap(SourceTree.appSource("Utils/Config.swift")).text
            .contains("values.append(contentsOf: MCPTokenStore.shared.knownTokens())"))
    }

    func testAKeychainThatCannotBeReadIsNoSignIn() {
        struct Locked: Error {}
        let locked = MCPTokenStore(storage: MCPTokenStore.Storage(
            read: { _ in throw Locked() }, write: { _, _ in throw Locked() }, erase: { _ in throw Locked() }))
        XCTAssertNil(locked.record(for: F.server()))
        XCTAssertEqual(locked.knownTokens(), [])
        XCTAssertFalse(locked.remove(serverID: "one"))
        XCTAssertThrowsError(try locked.save(try F.record())) { XCTAssertEqual($0 as? MCPAuthError, .couldNotStore) }
    }

    // MARK: - When to renew

    func testARenewalIsDueFiveMinutesBeforeTheEnd() throws {
        let record = try F.record()
        XCTAssertFalse(record.needsRenewal(now: F.start.addingTimeInterval(3299)))
        XCTAssertTrue(record.needsRenewal(now: F.start.addingTimeInterval(3300)))
        XCTAssertFalse(record.hasExpired(now: F.start.addingTimeInterval(3599)))
        XCTAssertTrue(record.hasExpired(now: F.start.addingTimeInterval(3600)))
        XCTAssertFalse(try F.record(lifetime: nil).needsRenewal(now: .distantFuture))
    }

    func testAShortTokenIsNotRenewedOnEveryCall() throws {
        let record = try F.record(lifetime: 60)
        XCTAssertFalse(record.needsRenewal(now: F.start.addingTimeInterval(29)))
        XCTAssertTrue(record.needsRenewal(now: F.start.addingTimeInterval(30)))
    }

    // MARK: - Renewing

    func testARenewalReplacesBothTokens() async throws {
        let record = try F.record()
        try store.save(record)
        clock.advance(3400)
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        guard case .current(let renewed) = await makeRefresher().renew(record) else { return XCTFail("not renewed") }
        XCTAssertEqual(renewed.accessToken, F.accessTwo)
        XCTAssertEqual(renewed.refreshToken, F.refreshTwo)
        XCTAssertEqual(renewed.expiresAt, clock.now.addingTimeInterval(3600))
        XCTAssertEqual(renewed.signedInAt, record.signedInAt)
        XCTAssertEqual(store.record(serverID: record.serverID), renewed)
        XCTAssertEqual(party.form(F.tokenAddress), [
            "grant_type": "refresh_token", "refresh_token": F.refresh, "client_id": "client-1", "resource": F.serverURL,
        ])
    }

    func testAServerThatSendsNoNewRefreshTokenLeavesTheOldOne() async throws {
        let record = try F.record()
        try store.save(record)
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: nil)))
        _ = await makeRefresher().renew(record)
        XCTAssertEqual(store.record(serverID: record.serverID)?.refreshToken, F.refresh)
    }

    func testTwoCallsAtOnceMakeOneRenewal() async throws {
        let record = try F.record()
        try store.save(record)
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)), .refusal("invalid_grant"))
        let flights = self.flights!, key = record.refreshKey
        // The answer waits until both callers are in.
        party.hold {
            for _ in 0..<10_000 {
                if await flights.callers(for: key) == 2 { return }
                await Task.yield()
            }
        }
        let refresher = makeRefresher()
        async let first = refresher.renew(record)
        async let second = refresher.renew(record)
        let outcomes = await [first, second]
        let kept = try XCTUnwrap(store.record(serverID: record.serverID))
        XCTAssertEqual(outcomes, [.current(kept), .current(kept)])
        XCTAssertEqual(kept.refreshToken, F.refreshTwo)
        XCTAssertEqual(party.calls(to: F.tokenAddress).count, 1)
    }

    func testALateCallerWithTheOldTokenAsksNoOne() async throws {
        let old = try F.record()
        let renewed = old.renewed(with: MCPTokenAnswer(accessToken: F.accessTwo, refreshToken: F.refreshTwo, lifetime: 3600, scope: nil),
                                  now: F.start)
        try store.save(renewed)
        let outcome = await makeRefresher().renew(old)
        XCTAssertEqual(outcome, .current(renewed))
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testADeadCredentialIsDeleted() async throws {
        let record = try F.record()
        try store.save(record)
        party.answer(F.tokenAddress, .refusal("invalid_grant"))
        let outcome = await makeRefresher().renew(record)
        XCTAssertEqual(outcome, .ended)
        XCTAssertNil(store.record(serverID: record.serverID))
    }

    func testANetworkFaultKeepsTheSignIn() async throws {
        let record = try F.record()
        try store.save(record)
        for reply in [MCPAuthParty.Reply.offline, MCPAuthParty.Reply(status: 503), .refusal("invalid_request"),
                      MCPAuthParty.Reply(status: 307), MCPAuthParty.Reply(body: "not json")] {
            party.answer(F.tokenAddress, reply)
            let outcome = await makeRefresher().renew(record)
            XCTAssertEqual(outcome, .kept)
            XCTAssertEqual(store.record(serverID: record.serverID), record)
        }
    }

    func testARenewalThatCannotBeWrittenIsNotUsed() async throws {
        let record = try F.record()
        try store.save(record)
        items.refuseWrites()
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        let outcome = await makeRefresher().renew(record)
        XCTAssertEqual(outcome, .kept)
    }

    func testARenewalThatFinishesAfterASignOutIsNotKept() async throws {
        let record = try F.record()
        try store.save(record)
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        let signOut = makeSignOut()
        party.hold { await MainActor.run { _ = signOut.deleteTokens(serverID: record.serverID) } }
        let outcome = await makeRefresher().renew(record)
        XCTAssertEqual(outcome, .ended)
        XCTAssertNil(store.record(serverID: record.serverID))
    }

    // MARK: - A renewal that finishes too late

    /// Renews while `change` happens before the answer. The renewal runs where nothing ends it, so
    /// what is asserted is the check at the moment of writing.
    private func renew(_ record: MCPTokenRecord, while change: @escaping @MainActor @Sendable () -> Void) async -> MCPTokenRefresher.Outcome {
        party.answer(F.tokenAddress, .json(F.tokens(F.accessTwo, refresh: F.refreshTwo)))
        party.hold { await change() }
        return await MCPTokenRefresher(store: store, network: party, flights: SingleFlightRefresher(), clock: { F.start }).renew(record)
    }

    func testALateRenewalDoesNotUndoASignOut() async throws {
        let record = try F.record()
        try store.save(record)
        let signOut = makeSignOut()
        let outcome = await renew(record) { signOut.deleteTokens(serverID: record.serverID) }
        XCTAssertEqual(outcome, .ended)
        XCTAssertEqual(store.knownTokens(), [])
        XCTAssertFalse(items.accounts.contains(MCPTokenStore.tokensAccount(record.serverID)))
    }

    func testALateRenewalDoesNotUndoAnErasure() async throws {
        let record = try F.record(), store = self.store!
        try store.save(record)
        let outcome = await renew(record) { store.removeAll() }
        XCTAssertEqual(outcome, .ended)
        XCTAssertEqual(items.accounts, [])
    }

    func testALateRenewalDoesNotUndoAChangeOfAddress() async throws {
        let record = try F.record(revocable: false)
        try store.save(record)
        let client = makeClient(F.server())
        let outcome = await renew(record) { client.updateServer(F.server(url: "https://mcp.example.test/other")) }
        XCTAssertEqual(outcome, .ended)
        XCTAssertFalse(items.accounts.contains(MCPTokenStore.tokensAccount(record.serverID)))
    }

    func testALateRenewalIsNotWrittenOverANewerSignIn() async throws {
        let record = try F.record(), store = self.store!
        let newer = try F.record(access: "fake-access-3", refresh: "fake-refresh-3")
        try store.save(record)
        let outcome = await renew(record) { try? store.save(newer) }
        XCTAssertEqual(outcome, .current(newer))
        XCTAssertEqual(store.record(serverID: record.serverID), newer)
    }

    /// The refusal is about the old sign-in, so the new one stays.
    func testALateRefusalDoesNotDeleteANewerSignIn() async throws {
        let record = try F.record(), store = self.store!
        let newer = try F.record(access: "fake-access-3", refresh: "fake-refresh-3")
        try store.save(record)
        party.answer(F.tokenAddress, .refusal("invalid_grant"))
        party.hold { try? store.save(newer) }
        let outcome = await MCPTokenRefresher(store: store, network: party, flights: SingleFlightRefresher(), clock: { F.start }).renew(record)
        XCTAssertEqual(outcome, .current(newer))
    }

    func testErasingEverythingEndsTheRenewalsRunning() async throws {
        let record = try F.record(), store = self.store!
        try store.save(record)
        let isCommitted = await flights.refresh(record.refreshKey, fetch: { store.removeAll() }, commit: { _ in })
        XCTAssertFalse(isCommitted)
    }

    // MARK: - A Keychain that cannot be read

    func testAKeychainThatCannotBeReadDoesNotEndASignIn() async throws {
        let record = try F.record()
        try store.save(record)
        items.refuseReads()
        let before = await makeRefresher().renew(record)
        XCTAssertEqual(before, .kept)
        XCTAssertTrue(party.calls.isEmpty, "nothing was spent")

        items.refuseReads(false)
        let keychain = self.items!
        party.answer(F.tokenAddress, .offline)
        party.hold { keychain.refuseReads() }
        let during = await makeRefresher().renew(record)
        XCTAssertEqual(during, .kept)
        items.refuseReads(false)
        XCTAssertEqual(store.record(serverID: record.serverID), record)
    }

    // MARK: - A registration the sign-in server forgot

    private func register(_ clientID: String) throws {
        try store.saveRegistration(MCPClientIdentity(clientID: clientID, source: .registered, issuer: F.issuer))
    }

    func testARenewalRefusedForItsClientForgetsTheRegistration() async throws {
        let record = try F.record()
        try store.save(record)
        party.answer(F.tokenAddress, .refusal("invalid_client", status: 401))
        try register("client-1")
        let outcome = await makeRefresher().renew(record)
        XCTAssertEqual(outcome, .kept)
        XCTAssertNil(store.registration(for: F.issuer))

        try register("newer")
        _ = await makeRefresher().renew(record)
        XCTAssertEqual(store.registration(for: F.issuer)?.clientID, "newer", "another id was refused")
    }

    func testAScreenCanForgetARegistration() throws {
        let other = MCPClientIdentity(clientID: "other", source: .registered, issuer: "https://b.example.test")
        try register("given")
        try store.saveRegistration(other)
        store.forgetRegistration(issuer: F.issuer)
        XCTAssertNil(store.registration(for: F.issuer))
        XCTAssertEqual(store.registration(for: other.issuer), other)
    }

    // MARK: - What the Keychain is asked for

    func testTheKeychainIsAskedToKeepItOnThisDeviceAfterTheFirstUnlock() throws {
        final class Added: @unchecked Sendable { var items: [[String: Any]] = [] }
        let added = Added()
        KeychainService.replaceItemCalls(with: KeychainService.ItemCalls(
            copyMatching: { _, _ in errSecItemNotFound },
            add: { query, _ in
                added.items.append((query as NSDictionary) as? [String: Any] ?? [:])
                return errSecSuccess
            },
            update: { _, _ in errSecItemNotFound },
            delete: { _ in errSecSuccess }))
        defer { KeychainService.replaceItemCalls(with: .system) }

        let store = MCPTokenStore(flights: flights)
        try store.save(try F.record())
        try store.saveRegistration(MCPClientIdentity(clientID: "given", source: .registered, issuer: F.issuer))
        let ours = added.items.filter { ($0[kSecAttrAccount as String] as? String)?.hasPrefix("mcpSignIn.") == true }
        XCTAssertEqual(ours.count, 3, "the index, the tokens and the registrations")
        for item in ours {
            XCTAssertEqual(item[kSecAttrAccessible as String] as? String,
                           kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
            XCTAssertNil(item[kSecAttrSynchronizable as String])
        }
    }

    // MARK: - Signing out

    private func signOut(_ server: MCPServerConfig = F.server()) async -> MCPSignOut.Outcome {
        await makeSignOut().signOut(server)
    }

    func testSigningOutRevokesTheRefreshToken() async throws {
        try store.save(try F.record())
        party.answer(F.revoke, MCPAuthParty.Reply(status: 200))
        let outcome = await signOut()
        XCTAssertEqual(outcome, .revoked)
        XCTAssertNil(store.record(serverID: F.server().id))
        XCTAssertEqual(party.form(F.revoke), ["token": F.refresh, "token_type_hint": "refresh_token", "client_id": "client-1"])
    }

    func testSigningOutWithNoRevocationAddress() async throws {
        try store.save(try F.record(revocable: false))
        let outcome = await signOut()
        XCTAssertEqual(outcome, .onThisPhoneOnly)
        XCTAssertNil(store.record(serverID: F.server().id))
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testTheTokensAreGoneBeforeAnyoneIsTold() async throws {
        try store.save(try F.record())
        let store = self.store!, id = F.server().id
        let seen = MCPAuthMemoryItems()
        party.answer(F.revoke, .offline)
        party.hold { try? seen.storage.write(Data(), store.record(serverID: id) == nil ? "gone" : "kept") }
        let outcome = await signOut()
        XCTAssertEqual(outcome, .onThisPhoneOnly)
        XCTAssertEqual(seen.accounts, ["gone"])
    }

    func testSigningOutWhenNotSignedIn() async {
        let outcome = await signOut()
        XCTAssertEqual(outcome, .notSignedIn)
        XCTAssertTrue(party.calls.isEmpty)
    }

    // MARK: - A server that is removed or changed

    private struct EmptyTools: MCPTransport {
        func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
            Data(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#.utf8)
        }
    }

    private func makeClient(_ server: MCPServerConfig) -> MCPClient {
        let client = MCPClient()
        client.transportOverride = EmptyTools()
        client.signOut = makeSignOut()
        client.servers = [server]
        return client
    }

    func testRemovingAServerDeletesItsTokensAtOnceAndRevokesThem() async throws {
        try store.save(try F.record())
        let told = expectation(description: "the sign-in server was told")
        party.answer(F.revoke, MCPAuthParty.Reply(status: 200))
        party.hold { told.fulfill() }
        makeClient(F.server()).removeServer(id: F.server().id)
        XCTAssertNil(store.record(serverID: F.server().id))
        await fulfillment(of: [told], timeout: 5)
        XCTAssertEqual(party.addresses, [F.revoke])
    }

    func testChangingAServersAddressDeletesItsTokens() throws {
        try store.save(try F.record(revocable: false))
        makeClient(F.server()).updateServer(F.server(url: "https://mcp.example.test/other"))
        XCTAssertNil(store.record(serverID: F.server().id))
    }

    func testAnyOtherChangeKeepsThem() throws {
        try store.save(try F.record())
        var changed = F.server(headers: ["X-Team": "a"])
        changed.label = "Renamed"
        makeClient(F.server()).updateServer(changed)
        XCTAssertNotNil(store.record(for: changed))
    }
}
