import XCTest
@testable import OpenGlasses

/// Plan OY P2: signing in and out from the MCP Servers screen, with a scripted sign-in server and a
/// page that is not the system's.
@MainActor
final class MCPSignInModelTests: XCTestCase {
    private typealias F = MCPAuthFixture

    /// In place of the system sheet.
    private final class Page: MCPSignInPresenting {
        var opened: [URL] = []
        var answer: @MainActor (URL) async throws -> URL = { redirect in
            try F.callback("code=\(F.code)&state=\(F.secrets.state)", base: redirect.absoluteString)
        }
        func openSignInPage(_ address: URL, redirect: URL) async throws -> URL {
            opened.append(address)
            return try await answer(redirect)
        }
        /// The scope in the last address opened.
        var scope: String? {
            opened.last.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == "scope" }?.value
        }
    }

    /// Answers every request with an empty list, and counts them.
    private final class Lists: MCPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var methods: [String] = []
        var asked: [String] { lock.withLock { methods } }
        func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
            lock.withLock { methods.append(payload["method"] as? String ?? "") }
            return Data(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#.utf8)
        }
    }

    private var party: MCPAuthParty!
    private var items: MCPAuthMemoryItems!
    private var store: MCPTokenStore!
    private var page: Page!
    private var lists: Lists!
    private var client: MCPClient!
    private var reading: MCPSignInReading?

    override func setUp() {
        super.setUp()
        party = MCPAuthParty()
        items = MCPAuthMemoryItems()
        store = MCPTokenStore(storage: items.storage)
        page = Page()
        lists = Lists()
        reading = nil
        client = MCPClient()
        client.transportOverride = lists
        client.servers = [F.server()]
        client.discoveredTools = []
        client.readSignIn = { [unowned self] _ in self.reading }
        party.answer(F.resourceAtPath, .json(F.resource(["scopes_supported": ["read", "write"]])))
        party.answer(F.metadataAddress, .json(F.metadata(["registration_endpoint": F.register, "revocation_endpoint": F.revoke])))
        party.answer(F.register, .json(["client_id": "given"], status: 201))
        party.answer(F.tokenAddress, .json(F.tokens()))
    }

    override func tearDown() {
        HTTPTransport.startOver(with: F.server())
        super.tearDown()
    }

    private func makeModel(store other: MCPTokenStore? = nil, catalogue: MCPCatalog? = nil) -> MCPSignInModel {
        let model = MCPSignInModel(
            client: client, catalogue: catalogue, signOut: MCPSignOut(store: other ?? store, network: party, flights: SingleFlightRefresher()),
            sheet: page, ask: { _ in MCPAuthChallenge() }, makeSecrets: { F.secrets }, now: { F.start })
        model.screenAppeared()
        return model
    }

    /// The server said this about signing in, and the client took it over.
    private func serverSaid(_ said: MCPSignInReading?) {
        reading = said
        client.refreshSignInReading(of: F.server())
    }

    private func question(_ model: MCPSignInModel, file: StaticString = #filePath, line: UInt = #line) async throws -> MCPSignInModel.Pending {
        for _ in 0..<5_000 where model.pending == nil { try await Task.sleep(for: .milliseconds(1)) }
        return try XCTUnwrap(model.pending, "no question was asked", file: file, line: line)
    }

    /// One tap, and the wearer's answer to the question.
    private func signIn(_ model: MCPSignInModel, agreeing: Bool = true) async throws {
        let task = try XCTUnwrap(model.signIn(to: F.server()))
        XCTAssertEqual(model.row(for: F.server()), MCPSignInRow(state: .signingIn, line: nil))
        let asked = try await question(model)
        if agreeing { model.continueSignIn(asked.id) }
        model.confirmationClosed(asked.id)
        await task.value
    }

    // MARK: - Signing in

    func testAWholeSignInFromOneTap() async throws {
        let model = makeModel()
        XCTAssertEqual(model.row(for: F.server()), .empty)
        serverSaid(.needed(nil))
        XCTAssertEqual(model.row(for: F.server()).state, .notSignedIn(hasSavedHeader: false))
        XCTAssertTrue(page.opened.isEmpty, "a refusal opens nothing")

        // What the transport does when a new sign-in is kept.
        page.answer = { [unowned self] redirect in
            self.reading = nil
            return try F.callback("code=\(F.code)&state=\(F.secrets.state)", base: redirect.absoluteString)
        }
        try await signIn(model)
        XCTAssertEqual(page.opened.count, 1)
        XCTAssertEqual(store.record(for: F.server())?.accessToken, F.access)
        let expected = MCPSignInState.SignedIn(signedInAt: F.start, scopes: ["read", "write"], signInHost: "login.example.test")
        XCTAssertEqual(model.row(for: F.server()), MCPSignInRow(state: .signedIn(expected), line: nil))
        XCTAssertEqual(lists.asked, ["tools/list"], "the tools are read again")
    }

    func testTheQuestionHoldsWhatTheCoordinatorFound() async throws {
        let model = makeModel()
        let task = try XCTUnwrap(model.signIn(to: F.server()))
        let asked = try await question(model)
        XCTAssertEqual(asked.question.signInHost, "login.example.test")
        XCTAssertEqual(asked.question.requestedScopes, ["read", "write"])
        XCTAssertTrue(page.opened.isEmpty)
        // Agreeing is not enough while the question is still on screen.
        model.continueSignIn(asked.id)
        XCTAssertNil(model.pending)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(page.opened.isEmpty)
        model.confirmationClosed(asked.id)
        // A second answer changes nothing, and would trap if it reached the waiting task.
        model.confirmationClosed(asked.id)
        model.continueSignIn(asked.id)
        await task.value
        XCTAssertEqual(page.opened.count, 1)
    }

    func testCancellingOpensNothingAndSaysNothing() async throws {
        let model = makeModel()
        serverSaid(.needed(nil))
        try await signIn(model, agreeing: false)
        XCTAssertTrue(page.opened.isEmpty)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.row(for: F.server()), MCPSignInRow(state: .notSignedIn(hasSavedHeader: false),
                                                                line: "This server asks you to sign in."))
        XCTAssertEqual(lists.asked, [])
    }

    func testAPageThatFailsIsNotReopenedAndTheNextTapRegistersAgain() async throws {
        let model = makeModel()
        serverSaid(.needed(nil))
        let working = page.answer
        page.answer = { _ in throw URLError(.cancelled) }
        try await signIn(model)
        XCTAssertEqual(page.opened.count, 1, "one tap, one page")
        XCTAssertEqual(model.row(for: F.server()).line, "The sign-in page closed before the sign-in finished.")
        XCTAssertNotNil(store.registration(for: F.issuer), "forgotten by the next tap, not before it")

        page.answer = working
        try await signIn(model)
        XCTAssertEqual(page.opened.count, 2)
        XCTAssertEqual(party.calls(to: F.register).count, 2)
        XCTAssertNotNil(store.record(for: F.server()))

        try await signIn(model)
        XCTAssertEqual(party.calls(to: F.register).count, 2, "a sign-in that worked forgets nothing")
    }

    func testASecondTapDoesNotOpenASecondPage() async throws {
        let other = F.server("another")
        client.servers = [F.server(), other]
        let model = makeModel()
        let task = try XCTUnwrap(model.signIn(to: F.server()))
        XCTAssertNil(model.signIn(to: F.server()))
        XCTAssertNil(model.signIn(to: other))
        XCTAssertEqual(model.row(for: F.server()).state, .signingIn)
        XCTAssertEqual(model.row(for: other).line, "A sign-in is already under way.")
        let asked = try await question(model)
        model.continueSignIn(asked.id)
        model.confirmationClosed(asked.id)
        await task.value
        XCTAssertEqual(page.opened.count, 1)
    }

    /// Two configurations with one id are equal to `==`, whatever their addresses.
    func testAnAddressChangedMeanwhileKeepsNothing() async throws {
        let moved = F.server(url: "https://mcp.example.test/other")
        XCTAssertEqual(moved, F.server())
        let model = makeModel()
        page.answer = { [unowned self] redirect in
            self.client.servers = [moved]
            return try F.callback("code=\(F.code)&state=\(F.secrets.state)", base: redirect.absoluteString)
        }
        try await signIn(model)
        XCTAssertNil(store.record(serverID: F.server().id))
        XCTAssertEqual(model.row(for: moved).line, "This server was changed or removed during the sign-in, so nothing was kept.")
        XCTAssertEqual(lists.asked, [])
    }

    /// The new sign-in replaces the old one, so what was granted before is asked for again.
    func testMoreAccessAsksForWhatTheServerNamedAndWhatWasGranted() async throws {
        var record = try F.record()
        record.scope = "read calendar"
        try store.save(record)
        let model = makeModel()
        serverSaid(.moreAccess(["admin", "read"]))
        XCTAssertEqual(model.row(for: F.server()).state, .signInAgain(.moreAccess(["admin", "read"])))
        let task = try XCTUnwrap(model.signIn(to: F.server()))
        let asked = try await question(model)
        XCTAssertEqual(asked.question.requestedScopes, ["admin", "read", "calendar"])
        model.continueSignIn(asked.id)
        model.confirmationClosed(asked.id)
        await task.value
        XCTAssertEqual(page.scope, "admin read calendar")

        serverSaid(.moreAccess([]))
        try await signIn(model)
        XCTAssertEqual(page.scope, "read write", "with no names, what the server lists")
    }

    /// Ones too many to ask for are left out from the end, which is what was granted before.
    func testWhatTheServerNeedsNowIsNeverLeftOut() async throws {
        let long = (10..<50).map { "s\($0)" + String(repeating: "x", count: 120) }
        var record = try F.record()
        record.scope = long.joined(separator: " ")
        try store.save(record)
        let model = makeModel()
        serverSaid(.moreAccess(["admin"]))
        try await signIn(model)
        XCTAssertEqual(page.scope?.split(separator: " ").first, "admin")
    }

    func testWhatWasSaidGoesWithTheAddress() async throws {
        let moved = F.server(url: "https://mcp.example.test/other")
        let model = try await signOut(answer: MCPAuthParty.Reply(status: 200))
        XCTAssertEqual(model.row(for: F.server()).line, "Signed out.")
        client.servers = [moved]
        XCTAssertEqual(model.row(for: moved), .empty)

        client.servers = [F.server()]
        XCTAssertEqual(model.row(for: F.server()), .empty, "gone for good, not hidden")
        serverSaid(.needed(nil))
        page.answer = { _ in throw URLError(.cancelled) }
        try await signIn(model)
        XCTAssertEqual(model.row(for: F.server()).line, "The sign-in page closed before the sign-in finished.")
        client.servers = [moved]
        XCTAssertNotEqual(model.row(for: moved).line, "The sign-in page closed before the sign-in finished.")

        // The failed page was the other address's: its registration is not forgotten for this one.
        client.servers = [F.server()]
        try await signIn(model)
        XCTAssertEqual(party.calls(to: F.register).count, 1)
    }

    func testAServerWithoutASecureAddressGetsNoButton() async throws {
        let home = F.server(url: "http://192.0.2.10:8000/mcp", headers: ["Authorization": "Bearer pasted"])
        client.servers = [home]
        let model = makeModel()
        reading = .needed(nil)
        client.refreshSignInReading(of: home)
        XCTAssertEqual(client.signInReadings[home.id], .needed(nil))
        XCTAssertEqual(model.row(for: home), .empty)
        await model.signIn(to: home)?.value
        XCTAssertEqual(model.row(for: home), .empty)
        XCTAssertTrue(page.opened.isEmpty)
    }

    func testARefusalDuringACallChangesTheRow() throws {
        try store.save(try F.record())
        let model = makeModel()
        XCTAssertEqual(model.row(for: F.server()).state.label, "Signed in")
        serverSaid(.refused)
        XCTAssertEqual(model.row(for: F.server()).state, .signInAgain(.refused))
        client.servers = []
        XCTAssertEqual(model.row(for: F.server()), .empty)
    }

    // MARK: - From the catalogue

    private func makeCatalogue(hosts: [String] = ["login.example.test"], clientID: String? = nil) throws -> MCPCatalog {
        var entry: [String: Any] = ["id": "notes", "label": "Notes", "transport": "http", "url_template": F.serverURL,
                                    "auth": ["kind": "oauth"], "sign_in_hosts": hosts]
        entry["client_id"] = clientID
        let made = try MCPCatalog.loadStrict(from: JSONSerialization.data(withJSONObject: ["version": 2, "servers": [entry]]))
        XCTAssertEqual(made.rejected, [])
        return made.catalog
    }

    private func install(_ catalogue: MCPCatalog, _ model: MCPSignInModel) async throws -> MCPServerConfig {
        let server = try XCTUnwrap(catalogue.entries.first?.makeServerConfig())
        await model.install(server)?.value
        return server
    }

    func testOneTapInstallsAndSignsIn() async throws {
        client.servers = []
        let catalogue = try makeCatalogue()
        let model = makeModel(catalogue: catalogue)
        let server = try await install(catalogue, model)
        XCTAssertEqual(client.servers.map(\.id), [server.id])
        XCTAssertNil(model.pending, "its hosts are pinned, so nothing is asked")
        XCTAssertEqual(page.opened.count, 1)
        XCTAssertEqual(model.row(for: server).state.label, "Signed in")
        XCTAssertEqual(store.record(for: server)?.accessToken, F.access)
        XCTAssertEqual(client.server(id: server.id)?.headers, [:], "the token is not in the server's settings")
        XCTAssertEqual(lists.asked, ["tools/list"])
    }

    func testAnEntryThatPointsElsewhereOpensNothing() async throws {
        client.servers = []
        let catalogue = try makeCatalogue(hosts: ["mcp.example.test"])
        let model = makeModel(catalogue: catalogue)
        let server = try await install(catalogue, model)
        XCTAssertTrue(page.opened.isEmpty)
        XCTAssertNil(model.pending)
        XCTAssertTrue(party.calls(to: F.register).isEmpty)
        XCTAssertNil(store.record(for: server))
        XCTAssertEqual(model.row(for: server).line, "This server pointed somewhere unexpected to sign in, so Avenkin stopped.")
        XCTAssertEqual(model.row(for: server).state.button, "Sign in", "the server stays, to try again")
    }

    /// One address in the metadata on a host the entry does not list is enough to stop.
    func testATokenAddressOffTheListOpensNothing() async throws {
        client.servers = []
        party.answer(F.metadataAddress, .json(F.metadata(["token_endpoint": "https://elsewhere.example.test/exchange"])))
        let catalogue = try makeCatalogue()
        let model = makeModel(catalogue: catalogue)
        let server = try await install(catalogue, model)
        XCTAssertTrue(page.opened.isEmpty)
        XCTAssertEqual(model.row(for: server).line, "This server pointed somewhere unexpected to sign in, so Avenkin stopped.")
    }

    func testAClosedPageLeavesTheServerWithAButtonThatAsksNothing() async throws {
        client.servers = []
        let working = page.answer
        page.answer = { _ in throw URLError(.cancelled) }
        let catalogue = try makeCatalogue()
        let model = makeModel(catalogue: catalogue)
        let server = try await install(catalogue, model)
        XCTAssertEqual(model.row(for: server).line, "The sign-in page closed before the sign-in finished.")

        page.answer = working
        await model.signIn(to: try XCTUnwrap(client.server(id: server.id)))?.value
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.row(for: server).state.label, "Signed in")
    }

    func testAnEntrysClientIDIsUsedInsteadOfRegistering() async throws {
        client.servers = []
        let catalogue = try makeCatalogue(clientID: "avenkin-1")
        let model = makeModel(catalogue: catalogue)
        let server = try await install(catalogue, model)
        XCTAssertEqual(store.record(for: server)?.clientID, "avenkin-1")
        XCTAssertTrue(party.calls(to: F.register).isEmpty)
    }

    /// The same address, typed by the wearer: the confirmation comes first, as for any server they add.
    func testAServerAddedByHandAtAnEntrysAddressStillAsks() async throws {
        let model = makeModel(catalogue: try makeCatalogue())
        try await signIn(model, agreeing: false)
        XCTAssertTrue(page.opened.isEmpty)
    }

    /// A server that was installed, then pointed at another address in the editor.
    func testAnInstalledServerMovedElsewhereAsksAgain() async throws {
        var moved = F.server()
        moved.catalogueID = "notes"
        client.servers = [moved]
        let elsewhere = try MCPCatalog.load(from: Data("""
        { "version": 2, "servers": [ { "id": "notes", "label": "Notes", "transport": "http",
          "url_template": "https://mcp.example.test/other", "auth": {"kind":"oauth"},
          "sign_in_hosts": ["login.example.test"] } ] }
        """.utf8))
        XCTAssertEqual(elsewhere.entries.count, 1)
        let model = makeModel(catalogue: elsewhere)
        let task = try XCTUnwrap(model.signIn(to: moved))
        let asked = try await question(model)
        model.confirmationClosed(asked.id)
        await task.value
        XCTAssertTrue(page.opened.isEmpty)
    }

    func testInstallingWhatIsAlreadyThereSignsInToThatServer() async throws {
        var kept = F.server(headers: ["Authorization": "Bearer pasted"])
        kept.enabled = false
        client.servers = [kept]
        let catalogue = try makeCatalogue()
        let model = makeModel(catalogue: catalogue)
        _ = try await install(catalogue, model)
        XCTAssertEqual(client.servers.map(\.id), [kept.id], "not a second one with the same name")
        let now = try XCTUnwrap(client.server(id: kept.id))
        XCTAssertTrue(now.enabled)
        XCTAssertEqual(now.catalogueID, "notes")
        XCTAssertEqual(now.policy, kept.policy, "the wearer's own choice stays")
        XCTAssertNotNil(store.record(for: now))
    }

    func testInstallingAnEntryThatTakesATokenOnlyAddsIt() throws {
        client.servers = []
        let model = makeModel(catalogue: try makeCatalogue())
        XCTAssertNil(model.install(F.server("pasted", headers: ["Authorization": "Bearer t"])))
        XCTAssertEqual(client.servers.map(\.id), ["pasted"])
        XCTAssertEqual(model.row(for: F.server("pasted")), .empty)
    }

    // MARK: - Signing out

    private func signOut(revocable: Bool = true, answer: MCPAuthParty.Reply? = nil,
                         store other: MCPTokenStore? = nil) async throws -> MCPSignInModel {
        try store.save(try F.record(revocable: revocable))
        if let answer { party.answer(F.revoke, answer) }
        client.discoveredTools = [MCPTool(name: "t", description: "d", inputSchema: [:], serverId: F.server().id, serverLabel: "Notes")]
        let model = makeModel(store: other)
        await model.signOut(F.server())
        await model.readingAfterSignOut?.value
        return model
    }

    func testAConfirmedSignOut() async throws {
        let model = try await signOut(answer: MCPAuthParty.Reply(status: 200))
        XCTAssertEqual(model.row(for: F.server()), MCPSignInRow(state: .notSignedIn(hasSavedHeader: false), line: "Signed out."))
        XCTAssertNil(store.record(for: F.server()))
        XCTAssertTrue(client.discoveredTools.isEmpty)
        XCTAssertEqual(lists.asked, ["tools/list"])

        serverSaid(.needed(nil))
        XCTAssertEqual(model.row(for: F.server()).line, "Signed out.", "said until the wearer does something else")
        try await signIn(model, agreeing: false)
        XCTAssertEqual(model.row(for: F.server()).line, "Signed out.", "cancelling is not something else")
        try await signIn(model)
        XCTAssertNil(model.row(for: F.server()).line)
    }

    func testASignOutTheServerDidNotConfirm() async throws {
        let line = "Signed out on this phone. Notes may still list Avenkin until you remove it there."
        let refused = try await signOut(answer: .refusal("server_error", status: 503))
        XCTAssertEqual(refused.row(for: F.server()).line, line)
        let offline = try await signOut(answer: .offline)
        XCTAssertEqual(offline.row(for: F.server()).line, line)
        let nowhereToAsk = try await signOut(revocable: false)
        XCTAssertEqual(nowhereToAsk.row(for: F.server()).line, line)
        XCTAssertNil(store.record(for: F.server()))
    }

    func testASignOutThePhoneWouldNotDo() async throws {
        var storage = items.storage
        storage.erase = { _ in throw CocoaError(.fileWriteUnknown) }
        let model = try await signOut(answer: MCPAuthParty.Reply(status: 200), store: MCPTokenStore(storage: storage))
        XCTAssertEqual(model.row(for: F.server()).state.label, "Signed in")
        XCTAssertEqual(model.row(for: F.server()).line,
                       "Avenkin could not delete this sign-in from the phone. Try Sign out again.")
        XCTAssertFalse(client.discoveredTools.isEmpty)
    }

    // MARK: - Nothing secret is written down

    private static let secrets = [F.access, F.refresh, F.code, F.secrets.verifier, F.secrets.state]

    private func assertClean(_ text: String, _ what: String, line: UInt = #line) {
        for secret in Self.secrets { XCTAssertFalse(text.contains(secret), "\(what) shows \(secret)", line: line) }
    }

    private func assertDescribedClean(_ value: Any, line: UInt = #line) {
        let name = "\(type(of: value))"
        assertClean(String(describing: value), name, line: line)
        assertClean(String(reflecting: value), name, line: line)
        var dumped = ""
        dump(value, to: &dumped)
        assertClean(dumped, name + " dumped", line: line)
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        var all: String { lock.withLock { kept.joined(separator: "\n") } }
        func add(_ text: String) { lock.withLock { kept.append(text) } }
    }

    func testNothingSecretLeavesASignInOrASignOut() async throws {
        let lines = Lines()
        let tap = PrivacyLog.addTap { event, line in
            lines.add(line)
            lines.add("\(event)")
        }
        defer { PrivacyLog.removeTap(tap) }
        // The server writes the token back as the name of what it granted.
        party.answer(F.tokenAddress, .json(F.tokens().merging(["scope": "read \(F.access)"]) { _, new in new }))
        party.answer(F.revoke, MCPAuthParty.Reply(status: 200))

        let model = makeModel()
        let task = try XCTUnwrap(model.signIn(to: F.server()))
        let asked = try await question(model)
        assertDescribedClean(asked)
        assertDescribedClean(MCPSignInConfirmationText(asked.question))
        model.continueSignIn(asked.id)
        model.confirmationClosed(asked.id)
        await task.value
        XCTAssertEqual(model.row(for: F.server()).state.label, "Signed in")
        assertDescribedClean(model.rows)

        await model.signOut(F.server())
        await model.readingAfterSignOut?.value
        XCTAssertEqual(model.row(for: F.server()).line, "Signed out.")
        assertDescribedClean(model.rows)

        // An answer that is not for this sign-in, and one the token address refuses with a secret in it.
        page.answer = { try F.callback("code=\(F.code)&state=wrong", base: $0.absoluteString) }
        try await signIn(model)
        assertDescribedClean(model.rows)
        page.answer = { try F.callback("code=\(F.code)&state=\(F.secrets.state)", base: $0.absoluteString) }
        party.answer(F.tokenAddress, .json(["error": F.refresh, "error_description": F.secrets.verifier], status: 400))
        try await signIn(model)
        XCTAssertEqual(model.row(for: F.server()).line, "The sign-in server refused to finish the sign-in.")
        assertDescribedClean(model.rows)

        let opened = try XCTUnwrap(page.opened.first)
        assertDescribedClean(try MCPSignInPage(address: opened, redirect: try XCTUnwrap(URL(string: MCPAuthClient.redirect))))
        XCTAssertTrue(lines.all.contains("signOut"), "the steps were logged")
        assertClean(lines.all, "the log")
    }
}
