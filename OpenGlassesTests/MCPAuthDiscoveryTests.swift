import XCTest
@testable import OpenGlasses

/// Plan OY P2: finding where a server wants its callers to sign in, and refusing what does not add up.
@MainActor
final class MCPAuthDiscoveryTests: XCTestCase {
    private typealias F = MCPAuthFixture
    private var party: MCPAuthParty!

    override func setUp() {
        super.setUp()
        party = MCPAuthParty()
    }

    private func find(_ server: String = F.serverURL, header: String? = nil, pinned: Set<String>? = nil) async throws -> MCPProtectedResource {
        try await MCPAuthDiscovery(network: party).resource(
            for: try XCTUnwrap(URL(string: server)), challenge: MCPAuthChallenge(header: header),
            rules: try F.rules(server, pinned: pinned))
    }

    private func fetch(_ issuer: String = F.issuer, server: String = F.serverURL, pinned: Set<String>? = nil) async throws -> MCPAuthServerMetadata {
        try await MCPAuthServerMetadata.fetch(.named(issuer), rules: try F.rules(server, pinned: pinned), network: party)
    }

    // MARK: - The refusal

    func testTheRefusalIsRead() {
        let read = MCPAuthChallenge(header: #"Bearer realm="a, b", resource_metadata="https://h.test/x", scope="read write", error="invalid_token""#)
        XCTAssertEqual(read, MCPAuthChallenge(resourceMetadata: "https://h.test/x", scope: "read write", error: "invalid_token"))
        XCTAssertEqual(MCPAuthChallenge(header: "bearer scope=read"), MCPAuthChallenge(scope: "read"))
        XCTAssertEqual(MCPAuthChallenge(header: "Bearer"), MCPAuthChallenge())
        XCTAssertEqual(MCPAuthChallenge(header: #"Basic realm="Bearer scope=no", Bearer scope="yes", Digest scope="no""#),
                       MCPAuthChallenge(scope: "yes"))
        XCTAssertNil(MCPAuthChallenge(header: #"Basic realm="x""#))
        XCTAssertNil(MCPAuthChallenge(header: nil))
        XCTAssertNil(MCPAuthChallenge(header: "Bearer scope=" + String(repeating: "a", count: 9000)))
    }

    // MARK: - Where the document is

    func testTheAddressInTheRefusalIsUsed() async throws {
        party.answer("https://mcp.example.test/about", .json(F.resource(["scopes_supported": ["read"], "resource_name": "Notes"])))
        let found = try await find(header: #"Bearer resource_metadata="https://mcp.example.test/about""#)
        XCTAssertEqual(found, MCPProtectedResource(resource: F.serverURL, signInServer: .named(F.issuer),
                                                   scopes: ["read"], name: "Notes"))
        XCTAssertEqual(party.addresses, ["https://mcp.example.test/about"])
    }

    func testTheAddressWithThePathIsTriedFirst() async throws {
        party.answer(F.resourceAtPath, .json(F.resource()))
        _ = try await find()
        XCTAssertEqual(party.addresses, [F.resourceAtPath])
    }

    func testTheRootAddressIsTriedSecond() async throws {
        party.answer(F.resourceAtRoot, .json(F.resource(["resource": "https://mcp.example.test"])))
        let found = try await find()
        XCTAssertEqual(found.resource, "https://mcp.example.test")
        XCTAssertEqual(party.addresses, [F.resourceAtPath, F.resourceAtRoot])
    }

    func testAWebPageAtAWellKnownAddressIsPassedOver() async throws {
        party.answer(F.resourceAtPath, MCPAuthParty.Reply(body: "<html>", type: "text/html"))
        party.answer(F.resourceAtRoot, .json(F.resource()))
        let found = try await find()
        XCTAssertEqual(found.signInServer, .named(F.issuer))
    }

    func testWithNoDocumentTheServersOwnHostIsAsked() async throws {
        let found = try await find()
        XCTAssertEqual(found.signInServer, .ownHost)
        XCTAssertEqual(found.resource, F.serverURL)

        let host = "https://mcp.example.test"
        party.answer(host + "/.well-known/oauth-authorization-server",
                     .json(F.metadata(["issuer": host + "/", "authorization_endpoint": host + "/a", "token_endpoint": host + "/t"])))
        let metadata = try await MCPAuthServerMetadata.fetch(.ownHost, rules: try F.rules(), network: party)
        XCTAssertEqual(metadata.tokenEndpoint.absoluteString, host + "/t")
    }

    func testWithNothingPublishedNoAddressIsGuessed() async throws {
        await assertStops(.noMetadata) {
            _ = try await MCPAuthServerMetadata.fetch(.ownHost, rules: try F.rules(), network: self.party)
        }
        XCTAssertTrue(party.addresses.allSatisfy { $0.contains("/.well-known/") })
    }

    // MARK: - Refused documents

    func testAMetadataAddressOnAnotherHostIsRefusedUnread() async {
        for other in ["https://evil.example.test/about", "https://mcp.example.test:8443/about"] {
            await assertStops(.metadataOnAnotherHost, other) {
                _ = try await self.find(header: "Bearer resource_metadata=\"\(other)\"")
            }
        }
        await assertStops(.addressNotSecure) {
            _ = try await self.find(header: #"Bearer resource_metadata="http://mcp.example.test/about""#)
        }
        XCTAssertTrue(party.calls.isEmpty)
    }

    func testAResourceThatIsNotThisServerIsRefused() async {
        for resource in ["https://other.example.test/mcp", "https://mcp.example.test/mc", "https://mcp.example.test/mcp/more",
                         "http://mcp.example.test/mcp", "https://mcp.example.test:8443/mcp"] {
            party.answer(F.resourceAtPath, .json(F.resource(["resource": resource])))
            await assertStops(.resourceMismatch, resource) { _ = try await self.find() }
        }
    }

    func testAResourceMayBeTheHostOrAnOuterPath() throws {
        let server = try XCTUnwrap(URL(string: "https://mcp.example.test/team/mcp"))
        for resource in ["https://mcp.example.test", "https://mcp.example.test/", "https://MCP.example.test/team",
                         "https://mcp.example.test/team/mcp/"] {
            XCTAssertTrue(MCPAuthDiscovery.covers(resource, server: server), resource)
        }
    }

    func testARedirectIsRefused() async {
        party.answer(F.resourceAtPath, MCPAuthParty.Reply(status: 302))
        await assertStops(.redirected) { _ = try await self.find() }
        XCTAssertEqual(party.calls.count, 1)
    }

    func testAnOversizedDocumentIsRefused() async {
        party.answer(F.resourceAtPath, .json(F.resource(["x": String(repeating: "a", count: MCPAuthLimits.maxBytes)])))
        await assertStops(.metadataTooLarge) { _ = try await self.find() }
    }

    func testAPageAtTheNamedAddressIsRefused() async {
        party.answer("https://mcp.example.test/about", MCPAuthParty.Reply(body: "<html>", type: "text/html"))
        await assertStops(.metadataNotJSON) {
            _ = try await self.find(header: #"Bearer resource_metadata="https://mcp.example.test/about""#)
        }
    }

    func testAFailingServerIsNotReadAsHavingNoDocument() async {
        party.answer(F.resourceAtPath, MCPAuthParty.Reply(status: 500))
        await assertStops(.metadataUnavailable) { _ = try await self.find() }
    }

    func testAServerWithoutHTTPSIsRefused() async {
        await assertStops(.addressNotSecure) { _ = try await self.find("http://192.168.1.20/mcp") }
        XCTAssertTrue(party.calls.isEmpty)
    }

    // MARK: - The sign-in server

    func testTheFirstSecureSignInServerIsTaken() async throws {
        party.answer(F.resourceAtPath, .json(F.resource(["authorization_servers": ["http://a.example.test", F.issuer, "https://b.example.test"]])))
        let found = try await find()
        XCTAssertEqual(found.signInServer, .named(F.issuer))
        party.answer(F.resourceAtPath, .json(F.resource(["authorization_servers": ["http://a.example.test"]])))
        await assertStops(.noSignInServer) { _ = try await self.find() }
    }

    func testAPrivateSignInServerIsRefusedForAPublicServer() async {
        for issuer in ["https://192.168.1.1", "https://router.local", "https://127.0.0.1", "https://[::1]", "https://169.254.169.254"] {
            party.answer(F.resourceAtPath, .json(F.resource(["authorization_servers": [issuer]])))
            await assertStops(.privateSignInAddress, issuer) { _ = try await self.find() }
        }
    }

    func testAPrivateServerMaySignInOnItsOwnHost() async throws {
        let server = "https://192.168.1.20:8123/mcp"
        party.answer("https://192.168.1.20:8123/.well-known/oauth-protected-resource/mcp",
                     .json(["resource": server, "authorization_servers": ["https://192.168.1.20:8123"]]))
        let found = try await find(server)
        XCTAssertEqual(found.signInServer, .named("https://192.168.1.20:8123"))
        party.answer("https://192.168.1.20:8123/.well-known/oauth-protected-resource/mcp",
                     .json(["resource": server, "authorization_servers": ["https://192.168.1.21"]]))
        await assertStops(.privateSignInAddress) { _ = try await self.find(server) }
    }

    func testTheMetadataAddressesAreInOrder() throws {
        let plain = try XCTUnwrap(URL(string: "https://a.example.test")), path = try XCTUnwrap(URL(string: "https://a.example.test/t1/"))
        XCTAssertEqual(MCPAuthServerMetadata.addresses(for: plain).map(\.absoluteString), [
            "https://a.example.test/.well-known/oauth-authorization-server",
            "https://a.example.test/.well-known/openid-configuration",
        ])
        XCTAssertEqual(MCPAuthServerMetadata.addresses(for: path).map(\.absoluteString), [
            "https://a.example.test/.well-known/oauth-authorization-server/t1",
            "https://a.example.test/.well-known/openid-configuration/t1",
            "https://a.example.test/t1/.well-known/openid-configuration",
        ])
    }

    func testTheSecondMetadataAddressIsTried() async throws {
        party.answer(F.issuer + "/.well-known/openid-configuration", .json(F.metadata()))
        let found = try await fetch()
        XCTAssertEqual(found.issuer, F.issuer)
        XCTAssertEqual(party.addresses, [F.metadataAddress, F.issuer + "/.well-known/openid-configuration"])
    }

    func testAnIssuerThatIsNotIdenticalIsRefused() async {
        for issuer in [F.issuer + "/", "https://LOGIN.example.test", "https://other.example.test"] {
            party.answer(F.metadataAddress, .json(F.metadata(["issuer": issuer])))
            await assertStops(.issuerMismatch, issuer) { _ = try await self.fetch() }
        }
    }

    func testAServerThatDoesNotListS256IsRefused() async {
        party.answer(F.metadataAddress, .json(F.metadata(without: "code_challenge_methods_supported")))
        await assertStops(.noS256, "absent") { _ = try await self.fetch() }
        party.answer(F.metadataAddress, .json(F.metadata(["code_challenge_methods_supported": ["plain"]])))
        await assertStops(.noS256, "plain only") { _ = try await self.fetch() }
    }

    func testEveryEndpointMustBeHTTPS() async {
        for key in ["authorization_endpoint", "token_endpoint", "registration_endpoint", "revocation_endpoint"] {
            party.answer(F.metadataAddress, .json(F.metadata([key: "http://login.example.test/x"])))
            await assertStops(.addressNotSecure, key) { _ = try await self.fetch() }
            party.answer(F.metadataAddress, .json(F.metadata([key: "https://192.168.1.1/x"])))
            await assertStops(.privateSignInAddress, key) { _ = try await self.fetch() }
        }
        party.answer(F.metadataAddress, .json(F.metadata(without: "token_endpoint")))
        await assertStops(.endpointMissing) { _ = try await self.fetch() }
    }

    func testAPinnedEntryRefusesAnyOtherHost() async throws {
        party.answer(F.metadataAddress, .json(F.metadata()))
        _ = try await fetch(pinned: ["login.example.test"])
        await assertStops(.unexpectedSignInHost, "issuer") { _ = try await self.fetch(pinned: ["mcp.example.test"]) }
        party.answer(F.metadataAddress, .json(F.metadata(["authorization_endpoint": "https://evil.example.test/a"])))
        await assertStops(.unexpectedSignInHost, "page") { _ = try await self.fetch(pinned: ["login.example.test"]) }
    }

    // MARK: - Addresses and names

    func testAddressesThatHideSomethingAreRefused() {
        for raw in ["https://user@a.example.test/", "https://a.example.test/#x", "https://a.example.test./", "ftp://a.example.test", "a.example.test", ""] {
            XCTAssertThrowsError(try MCPAuthAddress.secure(raw), raw) { XCTAssertEqual($0 as? MCPAuthError, .addressNotSecure, raw) }
        }
    }

    /// A Cyrillic letter in place of a Latin one must never read as the Latin name.
    func testALookAlikeHostIsShownAsWhatItIs() throws {
        guard let url = URL(string: "https://\u{0430}pple.example"), let host = MCPAuthAddress.asciiHost(of: url) else { return }
        XCTAssertNotEqual(host, "apple.example")
        XCTAssertTrue(host.hasPrefix("xn--"), host)
    }

    func testSitesAreOnlyTheSameWhenOneHostIsInsideTheOther() {
        XCTAssertTrue(MCPAuthAddress.sameSite("mcp.example.test", "mcp.example.test"))
        XCTAssertTrue(MCPAuthAddress.sameSite("mcp.example.test", "example.test"))
        XCTAssertFalse(MCPAuthAddress.sameSite("mcp.example.test", "login.example.test"))
        XCTAssertFalse(MCPAuthAddress.sameSite("example.test", "badexample.test"))
    }

    func testAServersNameForItselfIsOnePlainLine() throws {
        XCTAssertEqual(MCPServerWords.line("Your\nBank\u{202E}\u{200B}  Ltd"), "Your Bank Ltd")
        XCTAssertNil(MCPServerWords.line(" \u{200B}\n"))
        XCTAssertNil(MCPServerWords.line(nil))
        XCTAssertEqual(try XCTUnwrap(MCPServerWords.line(String(repeating: "a", count: 500))).count, MCPServerWords.maxLength)
    }

    func testTheScopeAskedFor() {
        XCTAssertEqual(MCPAuthScope.choose(challenge: "read write", supported: ["all"]), "read write")
        XCTAssertEqual(MCPAuthScope.choose(challenge: nil, supported: ["a", "b", "a", "c d", "e\""]), "a b")
        XCTAssertNil(MCPAuthScope.choose(challenge: nil, supported: []))
    }
}
