import XCTest
@testable import OpenGlasses

/// Plan OY P2: a call refused for want of a sign-in ends in one line the assistant can say, and
/// nothing on the way to it can open a sign-in.
@MainActor
final class MCPSignInFromACallTests: XCTestCase {
    private typealias F = MCPAuthFixture

    /// Fails every request, and counts them.
    private final class Refusing: MCPTransport, @unchecked Sendable {
        let error: Error
        private let lock = NSLock()
        private var count = 0
        var requests: Int { lock.withLock { count } }
        init(_ error: Error) { self.error = error }
        func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
            lock.withLock { count += 1 }
            throw error
        }
    }

    private struct Empty: MCPTransport {
        func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data {
            Data(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#.utf8)
        }
    }

    private let tool = MCPTool(name: "add_note", description: "d", inputSchema: ["type": "object"],
                               serverId: F.server().id, serverLabel: "Notes")
    private var reading: MCPSignInReading?

    private func makeClient(_ transport: any MCPTransport) -> MCPClient {
        let client = MCPClient()
        client.transportOverride = transport
        client.servers = [F.server()]
        client.discoveredTools = []
        client.readSignIn = { [unowned self] _ in self.reading }
        return client
    }

    private let expected: [(Error, String)] = [
        (MCPTransportError.http(status: 401, body: "who are you"),
         "'notes__add_note' was not called: 'Notes' needs the wearer to sign in. They can do that in the Avenkin app, "
            + "under Settings › Automation & Agents › Tool servers it can use. Avenkin does not open a sign-in from a conversation."),
        (MCPAuthError.signInEnded,
         "'notes__add_note' was not called: 'Notes' needs the wearer to sign in again. They can do that in the Avenkin app, "
            + "under Settings › Automation & Agents › Tool servers it can use. Avenkin does not open a sign-in from a conversation."),
        (MCPAuthError.tokenRefused,
         "'notes__add_note' was not called: 'Notes' needs the wearer to sign in again. They can do that in the Avenkin app, "
            + "under Settings › Automation & Agents › Tool servers it can use. Avenkin does not open a sign-in from a conversation."),
        (MCPAuthError.moreAccessNeeded,
         "'notes__add_note' was not called: 'Notes' asks for more access than the wearer granted. They can sign in again in "
            + "the Avenkin app, under Settings › Automation & Agents › Tool servers it can use. Avenkin does not open a sign-in from a conversation."),
        (MCPAuthError.renewalFailed,
         "'notes__add_note' was not called: Avenkin could not renew the sign-in to 'Notes' just now. Trying again later may work."),
    ]

    func testACallWithoutAUsableSignInFailsWithOneLine() async {
        for (error, line) in expected {
            let transport = Refusing(error)
            let outcome = await makeClient(transport).performCall(tool: tool, server: F.server(), arguments: [:])
            XCTAssertEqual(outcome, .failed(line))
            XCTAssertEqual(transport.requests, 1, "nothing else is asked")
            XCTAssertEqual(MCPWordingGuard.findings(in: line), [])
            XCTAssertFalse(line.contains("who are you"))
        }
    }

    /// A server with a pasted token, and one that can only take one, are not signed in to.
    func testARefusedCallToAServerWithAPastedToken() async {
        let home = "http://192.0.2.10:8000/mcp"
        let key = ["Authorization": "Bearer pasted"]
        let refused = "'notes__add_note' was not called: 'Notes' did not accept the token or key saved for it. "
            + "The wearer can check it in the Avenkin app, under Settings › Automation & Agents › Tool servers it can use."
        let missing = "'notes__add_note' was not called: 'Notes' asks for a token or key, and none is saved for it. "
            + "The wearer can add one in the Avenkin app, under Settings › Automation & Agents › Tool servers it can use."
        let cases: [(MCPServerConfig, String)] = [
            (F.server(headers: key), refused),
            (F.server(url: home, headers: key), refused),
            (F.server(url: home), missing),
            (F.server(url: home, headers: ["Authorization": ""]), missing),
            (F.server(headers: ["Authorization": ""]), expected[0].1),
        ]
        for (server, line) in cases {
            let transport = Refusing(MCPTransportError.http(status: 401, body: "who are you"))
            let client = makeClient(transport)
            client.servers = [server]
            let outcome = await client.performCall(tool: tool, server: server, arguments: [:])
            XCTAssertEqual(outcome, .failed(line))
            XCTAssertEqual(MCPWordingGuard.findings(in: line), [])
            XCTAssertFalse(line.contains("pasted"))
        }
    }

    func testOtherErrorsAreNotAboutSigningIn() {
        for error: Error in [MCPTransportError.http(status: 403, body: ""), MCPTransportError.badURL, MCPAuthError.redirected,
                             URLError(.timedOut)] {
            XCTAssertNil(MCPClient.signInText(for: error, tool: tool, server: F.server()), "\(error)")
        }
    }

    // MARK: - What the row is told

    func testTheReadingIsTakenOverAfterEveryRequest() async {
        reading = .refused
        let client = makeClient(Refusing(MCPAuthError.tokenRefused))
        var published = 0
        let watching = client.$signInReadings.dropFirst().sink { _ in published += 1 }
        defer { watching.cancel() }
        for _ in 0..<2 { _ = await client.performCall(tool: tool, server: F.server(), arguments: [:]) }
        XCTAssertEqual(client.signInReadings, [F.server().id: .refused])
        XCTAssertEqual(published, 1, "only when it changed")

        reading = nil
        client.transportOverride = Empty()
        _ = await client.discoverTools(from: F.server())
        XCTAssertEqual(client.signInReadings, [:])
    }

    func testAReadingGoesWithItsServer() async {
        reading = .needed(nil)
        let client = makeClient(Empty())
        _ = await client.discoverTools(from: F.server())
        XCTAssertEqual(client.signInReadings[F.server().id], .needed(nil))
        var changed = F.server(headers: ["X-Team": "a"])
        changed.enabled = false
        client.updateServer(changed)
        XCTAssertEqual(client.signInReadings, [:])

        client.refreshSignInReading(of: changed)
        XCTAssertFalse(client.signInReadings.isEmpty)
        client.removeServer(id: changed.id)
        XCTAssertEqual(client.signInReadings, [:])
        client.refreshSignInReading(of: changed)
        XCTAssertEqual(client.signInReadings, [:], "a late answer from a removed server is not taken over")
    }
}

/// The same rule read from the sources: only the MCP Servers screen starts a sign-in, and only the
/// system sheet shows its page.
final class MCPSignInRouteGuardTests: XCTestCase {
    private static let auth = "Services/MCP/Auth/"
    private static let coordinator = auth + "MCPSignInCoordinator.swift"
    private static let model = auth + "MCPSignInModel.swift"
    private static let sheet = auth + "MCPSignInSheet.swift"
    private static let list = "App/Views/MCPServersView.swift"
    private static let views = "App/Views/MCPSignInViews.swift"

    /// The files whose code holds `text`.
    private func files(with text: String) -> Set<String> {
        Set(SourceTree.appSources().filter { $0.mentions(text) && $0.codeWithoutCommentsOrStrings.contains(text) }.map(\.path))
    }

    func testTheFilesThisGuardReadsAreThere() {
        for path in [Self.coordinator, Self.model, Self.sheet, Self.list, Self.views, "Services/MCPClient.swift",
                     "Services/MCP/MCPTransport.swift"] {
            XCTAssertNotNil(SourceTree.appSource(path), "\(path) has moved: this guard must follow it")
        }
        XCTAssertTrue(SourceTree.appSources().contains { $0.name == "NativeToolRouter.swift" })
    }

    func testOnlyTheScreensModelStartsASignIn() {
        XCTAssertEqual(files(with: "MCPSignInCoordinator("), [Self.model])
        XCTAssertEqual(files(with: "SystemMCPSignInSheet("), [Self.model])
        XCTAssertEqual(files(with: "MCPSignInModel("), [Self.list])
        // The model calls the coordinator's, and the row calls the model's.
        XCTAssertEqual(files(with: ".signIn(to:"), [Self.model, Self.views])
    }

    /// Installing an entry can start a sign-in too, so it is held to the same screen.
    func testOnlyTheScreenInstallsWithASignIn() {
        XCTAssertEqual(files(with: "signIns.install("), [Self.list])
        let opens = SourceTree.appSources().filter {
            $0.path.hasPrefix("Services/MCP") && $0.codeWithoutCommentsOrStrings.contains("func install(")
        }
        XCTAssertEqual(opens.map(\.path), [Self.model])
    }

    /// Over the whole app, which includes the client, the transport and the tool router.
    func testNothingElseKnowsTheWayToTheSheet() {
        XCTAssertEqual(files(with: "MCPSignInModel"), [Self.model, Self.list, Self.views])
        XCTAssertEqual(files(with: "SystemMCPSignInSheet"), [Self.model, Self.sheet])
        XCTAssertEqual(files(with: "openSignInPage"), [Self.coordinator, Self.model, Self.sheet])
        XCTAssertEqual(files(with: "MCPSignInCoordinator"), [Self.coordinator, Self.model])
    }

    func testNoPageIsShownInsideTheAppOrHandedToAnother() {
        let scoped = SourceTree.appSources().filter {
            $0.path.hasPrefix("Services/MCP/") || $0.path.hasPrefix("App/Views/MCP")
        }
        XCTAssertGreaterThan(scoped.count, 20)
        for file in scoped {
            for way in ["WKWebView", "SFSafariViewController", "UIApplication.shared.open", "openURL"] {
                XCTAssertFalse(file.codeWithoutCommentsOrStrings.contains(way), "\(file.path) uses \(way)")
            }
        }
    }
}
