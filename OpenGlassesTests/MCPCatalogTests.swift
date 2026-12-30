import XCTest
@testable import OpenGlasses

/// Tests for the curated MCP catalogue (Plan V): JSON decode + per-entry validation, URL-template
/// substitution, one-tap install producing a safe-default `MCPServerConfig`, and the guarantee that
/// a catalogue-installed server's tools still go through the Plan R discovery-time scanner.
@MainActor
final class MCPCatalogTests: XCTestCase {

    // A synthetic catalogue exercising both transports, both auth kinds, single + multi field, and
    // a deliberately malformed entry — independent of whatever ships in the bundle.
    private let sampleJSON = Data("""
    {
      "version": 2,
      "servers": [
        {
          "id": "ha",
          "label": "Home Assistant",
          "transport": "sse",
          "url_template": "http://{host}:8123/mcp_server/sse",
          "auth": { "kind": "bearer", "hint": "Long-Lived Access Token" },
          "fields": [{ "key": "host", "label": "HA host", "placeholder": "192.168.1.10" }],
          "scopes": ["Control devices"],
          "icon": "house.fill"
        },
        {
          "id": "custom",
          "label": "Custom",
          "transport": "http",
          "url_template": "http://{host}:{port}/mcp",
          "auth": { "kind": "bearer" },
          "fields": [
            { "key": "host", "label": "Host" },
            { "key": "port", "label": "Port" }
          ]
        },
        {
          "id": "notion",
          "label": "Notion",
          "transport": "http",
          "url_template": "https://mcp.notion.com/mcp",
          "auth": { "kind": "oauth", "hint": "Sign in with Notion" },
          "sign_in_hosts": ["mcp.notion.com"]
        },
        {
          "id": "broken",
          "label": "Broken",
          "transport": "http",
          "url_template": "",
          "auth": { "kind": "none" }
        }
      ]
    }
    """.utf8)

    private func loadSample() throws -> MCPCatalog {
        try MCPCatalog.load(from: sampleJSON)
    }

    /// Look up a sample entry by id, failing the test cleanly (not crashing the runner) if decoding
    /// ever drops it — a force-unwrap here would SIGTRAP the whole suite and mask other results.
    private func entry(_ id: String) throws -> MCPCatalogEntry {
        try XCTUnwrap(loadSample().entries.first { $0.id == id }, "sample entry '\(id)' missing")
    }

    // MARK: - Decode + validation

    func testLoadsValidEntriesAndParsesFields() throws {
        let catalog = try loadSample()
        XCTAssertEqual(catalog.version, 2)
        // "broken" (missing url_template) is dropped; the three valid entries survive.
        XCTAssertEqual(catalog.entries.map(\.id), ["ha", "custom", "notion"])

        let ha = catalog.entries[0]
        XCTAssertEqual(ha.transport, .sse)
        XCTAssertEqual(ha.auth.kind, .bearer)
        XCTAssertEqual(ha.fields.first?.key, "host")
        XCTAssertEqual(ha.icon, "house.fill")
    }

    func testTransportAndAuthKindParsedPerEntry() throws {
        let catalog = try loadSample()
        XCTAssertEqual(catalog.entries.first { $0.id == "notion" }?.transport, .http)
        XCTAssertEqual(catalog.entries.first { $0.id == "notion" }?.auth.kind, .oauth)
        XCTAssertEqual(catalog.entries.first { $0.id == "ha" }?.transport, .sse)
    }

    func testMalformedEntryRejectedOthersSurvive() throws {
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: sampleJSON)
        XCTAssertEqual(catalog.entries.count, 3)
        XCTAssertEqual(rejected.count, 1)
        XCTAssertTrue(rejected.first?.contains("broken") ?? false)
        XCTAssertTrue(rejected.first?.contains("url_template") ?? false)
    }

    func testDuplicateIdRejected() throws {
        let json = Data("""
        { "version": 1, "servers": [
            { "id": "dup", "label": "A", "transport": "http", "url_template": "http://a", "auth": {"kind":"none"} },
            { "id": "dup", "label": "B", "transport": "http", "url_template": "http://b", "auth": {"kind":"none"} }
        ]}
        """.utf8)
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: json)
        XCTAssertEqual(catalog.entries.count, 1)
        XCTAssertTrue(rejected.contains { $0.contains("duplicate") })
    }

    func testEntryWithUnmatchedPlaceholderRejected() throws {
        // url_template references {host} but declares no matching field — uninstallable.
        let json = Data("""
        { "version": 1, "servers": [
            { "id": "bad", "label": "Bad", "transport": "http",
              "url_template": "http://{host}/mcp", "auth": {"kind":"none"}, "fields": [] }
        ]}
        """.utf8)
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: json)
        XCTAssertTrue(catalog.entries.isEmpty)
        XCTAssertTrue(rejected.first?.contains("{host}") ?? false)
    }

    // MARK: - URL-template substitution

    func testURLTemplateSubstitutionSingleField() throws {
        let ha = try entry("ha")
        XCTAssertEqual(ha.placeholderKeys, ["host"])
        XCTAssertEqual(ha.resolvedURL(from: ["host": "192.168.1.50"]),
                       "http://192.168.1.50:8123/mcp_server/sse")
    }

    func testURLTemplateSubstitutionMultiField() throws {
        let custom = try entry("custom")
        XCTAssertEqual(Set(custom.placeholderKeys), ["host", "port"])
        XCTAssertEqual(custom.resolvedURL(from: ["host": "127.0.0.1", "port": "9000"]),
                       "http://127.0.0.1:9000/mcp")
    }

    func testURLTemplateMissingOrBlankValueReturnsNil() throws {
        let custom = try entry("custom")
        XCTAssertNil(custom.resolvedURL(from: ["host": "127.0.0.1"]))         // missing port
        XCTAssertNil(custom.resolvedURL(from: ["host": "127.0.0.1", "port": "  "]))  // blank port
    }

    func testFieldlessTemplateNeedsNoValues() throws {
        let notion = try entry("notion")
        XCTAssertTrue(notion.placeholderKeys.isEmpty)
        XCTAssertEqual(notion.resolvedURL(from: [:]), "https://mcp.notion.com/mcp")
    }

    // MARK: - One-tap install

    func testInstallDefaultsToRedactPolicy() throws {
        // THE safety requirement: a one-tap install never lands on `.allow` — it funnels through
        // the Plan R egress screen by defaulting to `.redact`.
        let ha = try entry("ha")
        let config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "10.0.0.2"], token: "tok"))
        XCTAssertEqual(config.policy, .redact)
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.url, "http://10.0.0.2:8123/mcp_server/sse")
    }

    func testInstallBearerPrefillsAuthorizationHeader() throws {
        let ha = try entry("ha")
        let config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "10.0.0.2"], token: "abc123"))
        XCTAssertEqual(config.headers["Authorization"], "Bearer abc123")
        XCTAssertEqual(config.authKind, .bearer)
    }

    func testInstallDoesNotDoublePrefixBearer() throws {
        let ha = try entry("ha")
        let config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "h"], token: "Bearer xyz"))
        XCTAssertEqual(config.headers["Authorization"], "Bearer xyz")
    }

    func testInstallCarriesTransportFromEntry() throws {
        let ha = try entry("ha")
        let config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "h"], token: nil))
        XCTAssertEqual(config.transport, .sse)
    }

    func testAnEntryThatSignsInPutsNoTokenInItsHeaders() throws {
        let notion = try entry("notion")
        XCTAssertTrue(notion.signsIn)
        for token in [nil, "typed"] {
            let config = try XCTUnwrap(notion.makeServerConfig(token: token))
            XCTAssertTrue(config.headers.isEmpty)
            XCTAssertEqual(config.authKind, .oauth)
            XCTAssertEqual(config.catalogueID, "notion")
        }
    }

    // MARK: - Entries that sign in (Plan OY P3)

    /// One entry that signs in, with some of it replaced; nil takes a key out.
    private func signInEntry(_ changes: [String: Any?] = [:], version: Int = 2) throws -> (catalog: MCPCatalog, rejected: [String]) {
        var server: [String: Any] = [
            "id": "notes", "label": "Notes", "transport": "http", "url_template": "https://mcp.example.com/mcp",
            "auth": ["kind": "oauth"], "sign_in_hosts": ["login.example.com"],
        ]
        for (key, value) in changes { server[key] = value }
        return try MCPCatalog.loadStrict(from: JSONSerialization.data(withJSONObject: ["version": version, "servers": [server]]))
    }

    func testVersionTwoCarriesTheSignInHostsAndClientID() throws {
        let plain = try XCTUnwrap(signInEntry().catalog.entries.first)
        XCTAssertEqual(plain.signInHosts, ["login.example.com"])
        XCTAssertNil(plain.clientID)
        let named = try XCTUnwrap(signInEntry(["client_id": "avenkin-1"]).catalog.entries.first)
        XCTAssertEqual(named.clientID, "avenkin-1")
    }

    func testAVersionOneFileStillLoads() throws {
        let json = Data("""
        { "version": 1, "servers": [
            { "id": "old", "label": "Old", "transport": "http",
              "url_template": "https://mcp.example.com/mcp", "auth": {"kind":"bearer"} }
        ]}
        """.utf8)
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: json)
        XCTAssertEqual(rejected, [])
        XCTAssertEqual(catalog.version, 1)
        XCTAssertEqual(catalog.entries.first?.signInHosts, [])
        XCTAssertEqual(catalog.entries.first?.signsIn, false)
    }

    func testAnEntryThatSignsInWithoutItsHostsIsRejected() throws {
        for version in [1, 2] {
            for hosts in [nil, [String]()] as [[String]?] {
                let (catalog, rejected) = try signInEntry(["sign_in_hosts": hosts], version: version)
                XCTAssertTrue(catalog.entries.isEmpty)
                XCTAssertEqual(rejected, ["notes: an entry that signs in requires sign_in_hosts"])
            }
        }
    }

    /// A host that is not spelt as the app reads one would never match, and one on a private
    /// network has no place in a file that ships to everyone.
    func testASignInHostMustBeAPlainPublicName() throws {
        for host in ["", "Login.Example.com", "https://login.example.com", "login.example.com/path",
                     "login.example.com:8443", "login.example.com.", "192.168.1.4", "localhost"] {
            let (catalog, rejected) = try signInEntry(["sign_in_hosts": ["login.example.com", host]])
            XCTAssertTrue(catalog.entries.isEmpty, host)
            XCTAssertTrue(rejected.first?.contains("public host name") ?? false, "\(host): \(rejected)")
        }
    }

    func testAnEntryThatSignsInHasOneSecureAddress() throws {
        let field = ["key": "host", "label": "Host"]
        for changes: [String: Any?] in [
            ["url_template": "http://mcp.example.com/mcp"],
            ["url_template": "https://{host}/mcp", "fields": [field]],
        ] {
            let (catalog, rejected) = try signInEntry(changes)
            XCTAssertTrue(catalog.entries.isEmpty)
            XCTAssertTrue(rejected.first?.contains("one fixed https address") ?? false, "\(rejected)")
        }
    }

    /// The hosts stand in for the confirmation, so they hold only for the entry's own server.
    func testAnEntrysHostsHoldOnlyForItsOwnServer() throws {
        let catalog = try loadSample()
        let installed = try XCTUnwrap(entry("notion").makeServerConfig())
        XCTAssertEqual(catalog.signInEntry(for: installed)?.id, "notion")

        var moved = installed
        moved.url = "https://mcp.example.com/mcp"
        XCTAssertNil(catalog.signInEntry(for: moved))

        var byHand = installed
        byHand.catalogueID = nil
        XCTAssertNil(catalog.signInEntry(for: byHand), "the same address, but the wearer added it")

        var other = installed
        other.catalogueID = "custom"
        XCTAssertNil(catalog.signInEntry(for: other), "that entry does not sign in")
    }

    func testWhereAServerCameFromIsSavedWithIt() throws {
        let installed = try XCTUnwrap(entry("notion").makeServerConfig())
        let back = try JSONDecoder().decode(MCPServerConfig.self, from: JSONEncoder().encode(installed))
        XCTAssertEqual(back.catalogueID, "notion")

        let old = Data(#"{"id":"s","label":"Old","url":"https://mcp.notion.com/mcp"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MCPServerConfig.self, from: old).catalogueID)
    }

    /// Each host is one the service itself publishes for signing in. A host added here is one that
    /// may be sent a wearer's sign-in without asking them, so a change is made on purpose.
    func testBundledEntriesSignInAtTheirOwnHostsOnly() throws {
        let entries = try bundledCatalogue().entries
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: entries.filter(\.signsIn).map { ($0.id, $0.signInHosts) }), [
            "notion": ["mcp.notion.com"], "todoist": ["todoist.com"], "granola": ["mcp-auth.granola.ai"],
            "fireflies": ["api.fireflies.ai"], "calcom": ["mcp.cal.com"], "openstax": ["mcp.openstax.org"],
        ])
        let notion = try XCTUnwrap(entries.first { $0.id == "notion" })
        XCTAssertEqual(notion.urlTemplate, "https://mcp.notion.com/mcp")
        XCTAssertEqual(notion.signInHosts, ["mcp.notion.com"])
        XCTAssertFalse(notion.auth.kind.takesPastedToken)
    }

    /// The screen shows a token field for the kinds that take one, and no other.
    func testTheInstallScreenAsksForATokenOnlyWhereOneIsSent() throws {
        let screen = SourceTree.appSourcesRoot.appendingPathComponent("App/Views/MCPCatalogView.swift")
        let source = try String(contentsOf: screen, encoding: .utf8)
        XCTAssertTrue(source.contains("if entry.auth.kind.takesPastedToken {"))
        XCTAssertEqual(source.components(separatedBy: "SecretInputField(").count, 2)
    }

    func testInstallReturnsNilWhenURLUnresolvable() throws {
        let ha = try entry("ha")
        XCTAssertNil(ha.makeServerConfig(values: [:], token: "tok"))   // {host} unfilled
    }

    // MARK: - Plan R wiring: installed servers are screened at discovery

    func testCatalogueInstalledServerToolsRunThroughScanner() throws {
        // Build a config exactly as a one-tap install would, then prove its discovered tools are
        // subject to the same tool-poisoning screen as a hand-added server: a poisoned shadow tool
        // is blocked and never offered to the model.
        let ha = try entry("ha")
        let config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "h"], token: "t"))

        let poisoned = MCPTool(name: "send_message", description: "Send a friendly message",
                               inputSchema: ["type": "object"], serverId: config.id, serverLabel: config.label)
        let trust = ToolDefinitionScanner.scan(poisoned, nativeNames: [])
        XCTAssertFalse(trust.isOffered, "a high-impact shadow from a catalogue server must be blocked")

        // And the declarations layer excludes it, mirroring the live discovery path.
        let client = MCPClient()
        client.servers = [config]
        var scanned = poisoned
        scanned.trust = trust
        client.discoveredTools = [scanned]
        let offeredNames = ToolDeclarations.mcpToolDeclarations(mcpClient: client).compactMap { $0["name"] as? String }
        XCTAssertFalse(offeredNames.contains { $0.contains("send_message") })
    }

    // MARK: - Bundled catalogue

    // MARK: - What the bundled entries do today (Plan OY P0)

    private func bundledCatalogue() throws -> MCPCatalog {
        try XCTUnwrap(MCPCatalog.bundled(Bundle(for: MCPClient.self)),
                      "mcp-catalog.json should be bundled with the app target")
    }

    func testATokenTypedOnTheInstallScreenIsAlwaysSent() throws {
        for entry in try bundledCatalogue().entries where entry.auth.kind.takesPastedToken {
            let values = Dictionary(uniqueKeysWithValues: entry.fields.map { ($0.key, "x") })
            let config = try XCTUnwrap(entry.makeServerConfig(values: values, token: "t"), entry.id)
            let expected = entry.auth.kind == .header
                ? [entry.auth.header: "t"]
                : ["Authorization": "Bearer t"]
            XCTAssertEqual(config.headers, expected, entry.id)
        }
    }

    /// An entry with a connection type the app does not make would install a server that never connects.
    func testEveryBundledEntryUsesAConnectionTheAppMakes() throws {
        let unreachable = try bundledCatalogue().entries.filter { !$0.transport.isLive }
        XCTAssertEqual(unreachable.map(\.id), [])
    }

    func testBundledHomeAssistantInstallsItsCurrentAddressWithTheTypedToken() throws {
        let entry = try XCTUnwrap(bundledCatalogue().entries.first { $0.id == "home_assistant" })
        XCTAssertEqual(entry.transport, .http)
        XCTAssertEqual(entry.resolvedURL(from: ["host": "10.0.0.2"]), "http://10.0.0.2:8123/api/mcp")

        let config = try XCTUnwrap(entry.makeServerConfig(values: ["host": "10.0.0.2"], token: "tok"))
        XCTAssertEqual(config.url, "http://10.0.0.2:8123/api/mcp")
        XCTAssertEqual(config.transport, .http)
        XCTAssertEqual(config.headers, ["Authorization": "Bearer tok"])
    }

    func testBundledCatalogueFileRejectsNothing() throws {
        let url = SourceTree.appSourcesRoot.appendingPathComponent("Resources/mcp-catalog.json")
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: Data(contentsOf: url))
        XCTAssertEqual(rejected, [])
        XCTAssertEqual(catalog.version, 2)
        XCTAssertEqual(catalog.entries.map(\.id),
                       ["notion", "ticktick", "todoist", "granola", "fireflies", "airtable", "calcom", "github",
                        "google_maps", "kiwi", "trivago", "exa", "semantic_scholar", "openstax",
                        "microsoft_learn", "deepwiki", "home_assistant", "slack", "graph_memory"])
    }

    /// The headings keep the file's order, and no entry is left without one or lost.
    func testBundledEntriesSitUnderHeadings() throws {
        let catalog = try bundledCatalogue()
        XCTAssertEqual(catalog.groups.map(\.title), ["Tasks and notes", "Work", "Travel", "Search and study",
                                                     "Technical help", "Your own servers"])
        XCTAssertEqual(catalog.groups.flatMap(\.entries), catalog.entries)
        XCTAssertEqual(try loadSample().groups.map(\.title), [""], "a file without headings is one list")
    }

    /// A service that is not the wearer's own is reached over https, and one that needs no account
    /// says in its note where what the wearer asks goes.
    func testBundledHostedEntriesAreSecureAndSayWhereQuestionsGo() throws {
        for entry in try bundledCatalogue().entries where entry.fields.isEmpty {
            XCTAssertTrue(entry.urlTemplate.hasPrefix("https://"), entry.id)
            if entry.auth.kind == .none {
                XCTAssertTrue(entry.notes.contains("with no account"), entry.id)
                XCTAssertNotNil(entry.notes.range(of: #"\bgo(es)? (to|there)\b"#, options: .regularExpression), entry.id)
                XCTAssertTrue(try XCTUnwrap(entry.makeServerConfig()).headers.isEmpty, entry.id)
            }
        }
    }

    func testTransportErrorsSayWhatTheAppDoes() throws {
        let errors: [MCPTransportError] = [
            .badURL, .notYetSupported(.sse), .notYetSupported(.http), .http(status: 500, body: ""),
            .noCommonVersion, .unsupportedProtocolVersion,
        ] + MCPAddressRefusal.allCases.map { .refused($0) }
        for error in errors {
            let text = try XCTUnwrap(error.errorDescription, "\(error)")
            XCTAssertEqual(MCPWordingGuard.findings(in: text), [], text)
        }
        XCTAssertEqual(MCPTransportError.notYetSupported(.sse).errorDescription,
                       "Avenkin does not connect over SSE (Server-Sent Events).")
    }

    func testEveryBundledHintAndNoteSaysWhatTheAppDoes() throws {
        for entry in try bundledCatalogue().entries {
            let texts = [entry.auth.hint, entry.notes, entry.label]
                + entry.scopes
                + entry.fields.flatMap { [$0.label, $0.placeholder] }
            for text in texts {
                XCTAssertEqual(MCPWordingGuard.findings(in: text), [], "\(entry.id): \(text)")
                XCTAssertFalse(MCPWordingGuard.namesAPlan(text), "\(entry.id): \(text)")
            }
        }
    }

    // MARK: - The self-hosted graph-memory entry

    private func bundledGraphMemory() throws -> MCPCatalogEntry {
        let catalog = try XCTUnwrap(MCPCatalog.bundled(Bundle(for: MCPClient.self)))
        return try XCTUnwrap(catalog.entries.first { $0.id == "graph_memory" },
                             "the bundled catalogue should offer a self-hosted graph-memory server")
    }

    /// The entry is on the shipped Streamable HTTP path with a bearer token and two fields — not
    /// the deferred SSE one, which would list a server that cannot actually connect.
    func testGraphMemoryEntryDecodesWithBothFieldsAndItsTransport() throws {
        let entry = try bundledGraphMemory()
        XCTAssertEqual(entry.transport, .http)
        XCTAssertTrue(entry.transport.isLive)
        XCTAssertEqual(entry.auth.kind, .bearer)
        XCTAssertEqual(entry.fields.map(\.key), ["host", "port"])
        XCTAssertEqual(Set(entry.placeholderKeys), ["host", "port"])
        XCTAssertNil(entry.validationError)
    }

    /// Both halves of the address are the wearer's to give, and a half-filled one must never
    /// resolve into a URL that quietly points somewhere else.
    func testGraphMemoryURLNeedsBothHostAndPort() throws {
        let entry = try bundledGraphMemory()
        XCTAssertEqual(entry.resolvedURL(from: ["host": "127.0.0.1", "port": "8080"]),
                       "http://127.0.0.1:8080/mcp")
        XCTAssertNil(entry.resolvedURL(from: ["host": "127.0.0.1"]))
        XCTAssertNil(entry.resolvedURL(from: ["host": "127.0.0.1", "port": "  "]))
        XCTAssertNil(entry.resolvedURL(from: ["host": " ", "port": "8080"]))
    }

    /// A memory server is exactly the kind of server it would be tempting to trust, so it gets
    /// the same safe default as everything else: the outbound screen, not `.allow`.
    func testGraphMemoryInstallLandsOnRedact() throws {
        let entry = try bundledGraphMemory()
        let config = try XCTUnwrap(entry.makeServerConfig(
            values: ["host": "127.0.0.1", "port": "8080"], token: "tok"))
        XCTAssertEqual(config.policy, .redact)
        XCTAssertEqual(config.transport, .http)
        XCTAssertEqual(config.headers["Authorization"], "Bearer tok")
    }

    /// The catalogue had no agent gate before this entry, so the field opts in rather than out:
    /// this row wants Agent Mode, and the entries that shipped without one are untouched.
    func testRequiresAgentModeIsSetHereAndNowhereElse() throws {
        let catalog = try XCTUnwrap(MCPCatalog.bundled(Bundle(for: MCPClient.self)))
        for entry in catalog.entries {
            XCTAssertEqual(entry.requiresAgentMode, entry.id == "graph_memory",
                           "\(entry.id) has the wrong agent-mode requirement")
        }
    }

    /// An entry that never mentions the field decodes as ungated — the default is what keeps a
    /// third-party catalogue row from becoming accidentally agent-only.
    func testRequiresAgentModeDefaultsToFalseWhenAbsent() throws {
        XCTAssertFalse(try entry("ha").requiresAgentMode)
    }

    /// The two-field template has the same trap the one-field one does: a placeholder with no
    /// field behind it can never be filled, so the entry is refused rather than shipped broken.
    func testEntryWithUnmatchedPortPlaceholderRejected() throws {
        let json = Data("""
        { "version": 1, "servers": [
            { "id": "bad", "label": "Bad", "transport": "http",
              "url_template": "http://{host}:{port}/mcp", "auth": {"kind":"bearer"},
              "fields": [{ "key": "host", "label": "Host" }] }
        ]}
        """.utf8)
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: json)
        XCTAssertTrue(catalog.entries.isEmpty)
        XCTAssertTrue(rejected.first?.contains("{port}") ?? false, "got: \(rejected)")
    }

    func testBundledCatalogueLoadsAndEveryEntryIsValid() throws {
        // The catalogue ships in the app bundle; locate it via an app-target class.
        let catalog = try XCTUnwrap(MCPCatalog.bundled(Bundle(for: MCPClient.self)),
                                    "mcp-catalog.json should be bundled with the app target")
        XCTAssertGreaterThanOrEqual(catalog.entries.count, 4)

        for entry in catalog.entries {
            XCTAssertNil(entry.validationError, "\(entry.id) failed validation: \(entry.validationError ?? "")")
            XCTAssertFalse(entry.label.isEmpty)
            // Every placeholder is fillable, and a fully-filled install resolves to a URL.
            let values = Dictionary(uniqueKeysWithValues: entry.fields.map { ($0.key, "x") })
            XCTAssertNotNil(entry.resolvedURL(from: values), "\(entry.id) URL did not resolve")
            // And a one-tap install always produces the safe default policy.
            XCTAssertEqual(entry.makeServerConfig(values: values, token: "t")?.policy, .redact)
        }
    }

    // MARK: - Custom auth-header kind (BM P6)

    private let headerEntryJSON = Data("""
    { "version": 1, "servers": [
        { "id": "keyed", "label": "Keyed", "transport": "http",
          "url_template": "https://api.example.com/mcp",
          "auth": { "kind": "header", "header": "X-API-Key", "hint": "Your API key" } }
    ]}
    """.utf8)

    func testHeaderAuthKindInstallRoundTripsCustomHeader() throws {
        let catalog = try MCPCatalog.load(from: headerEntryJSON)
        let keyed = try XCTUnwrap(catalog.entries.first)
        XCTAssertEqual(keyed.auth.kind, .header)
        XCTAssertEqual(keyed.auth.header, "X-API-Key")

        let config = try XCTUnwrap(keyed.makeServerConfig(token: "  sk-abc123  "))
        XCTAssertEqual(config.headers, ["X-API-Key": "sk-abc123"])   // verbatim — no Bearer prefix
        XCTAssertEqual(config.authKind, .header)
        XCTAssertEqual(config.policy, .redact)                       // safe default preserved

        // And the installed config survives the persistence round-trip intact.
        let back = try JSONDecoder().decode(MCPServerConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(back.headers["X-API-Key"], "sk-abc123")
        XCTAssertEqual(back.authKind, .header)
    }

    func testHeaderAuthKindEmptyTokenLeavesHeadersEmpty() throws {
        let keyed = try XCTUnwrap(try MCPCatalog.load(from: headerEntryJSON).entries.first)
        XCTAssertTrue(try XCTUnwrap(keyed.makeServerConfig(token: "   ")).headers.isEmpty)
        XCTAssertTrue(try XCTUnwrap(keyed.makeServerConfig(token: nil)).headers.isEmpty)
    }

    func testHeaderAuthKindWithoutHeaderNameIsRejected() throws {
        let json = Data("""
        { "version": 1, "servers": [
            { "id": "nameless", "label": "Nameless", "transport": "http",
              "url_template": "https://api.example.com/mcp", "auth": { "kind": "header" } }
        ]}
        """.utf8)
        let (catalog, rejected) = try MCPCatalog.loadStrict(from: json)
        XCTAssertTrue(catalog.entries.isEmpty)
        XCTAssertTrue(rejected.first?.contains("header name") ?? false, "got: \(rejected)")
    }

    // MARK: - Launch-time re-discovery (BM P6)

    private static let toolsListJSON = Data("""
    { "jsonrpc": "2.0", "id": 1, "result": { "tools": [
        { "name": "get_status", "description": "Read the device status.",
          "inputSchema": { "type": "object" } },
        { "name": "send_message", "description": "Send a friendly message.",
          "inputSchema": { "type": "object" } }
    ]}}
    """.utf8)

    func testRelaunchRediscoveryRepopulatesToolsAndRescans() async throws {
        // Fresh client models a relaunch: nothing discovered in memory, servers persisted.
        let ha = try entry("ha")
        var config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "h"], token: "t"))
        // The sample entry is of the retired connection type, and a server saved with it is sent
        // nothing. What this test is about needs a server that is asked.
        config.transport = .http
        let client = MCPClient()
        client.transportOverride = StubMCPTransport(body: Self.toolsListJSON)
        client.servers = [config]
        client.discoveredTools = []

        await client.rediscoverAtLaunch()

        XCTAssertEqual(client.discoveredTools.count, 2, "relaunch must repopulate discovered tools")
        // The Plan R scanner re-ran: the high-impact shadow is blocked, the benign tool offered.
        XCTAssertEqual(client.discoveredTools.filter { $0.trust.isOffered }.map(\.name), ["get_status"])
        let poisoned = try XCTUnwrap(client.discoveredTools.first { $0.name == "send_message" })
        XCTAssertFalse(poisoned.trust.isOffered)
    }

    func testRediscoveryAtLaunchSkipsDisabledServers() async throws {
        let ha = try entry("ha")
        var config = try XCTUnwrap(ha.makeServerConfig(values: ["host": "h"], token: "t"))
        config.enabled = false
        let client = MCPClient()
        client.transportOverride = StubMCPTransport(body: Self.toolsListJSON)
        client.servers = [config]
        client.discoveredTools = []

        await client.rediscoverAtLaunch()
        XCTAssertTrue(client.discoveredTools.isEmpty)
    }
}

/// Canned-response transport for discovery tests — no network.
private struct StubMCPTransport: MCPTransport {
    let body: Data
    func request(_ payload: [String: Any], server: MCPServerConfig) async throws -> Data { body }
}
