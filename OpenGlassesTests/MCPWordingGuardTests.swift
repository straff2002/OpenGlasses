import Foundation
import XCTest

/// Finds wording that promises a later version instead of saying what the app does today.
enum MCPWordingGuard {

    struct Finding: Equatable, CustomStringConvertible {
        let rule: String
        /// 1-based line the match starts on.
        let line: Int
        /// That line, trimmed.
        let excerpt: String

        var description: String { "\(line)  \(rule)  \(excerpt)" }
    }

    private struct Rule {
        let name: String
        let regex: NSRegularExpression

        init(_ name: String, _ pattern: String) {
            self.name = name
            regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
    }

    private static let rules: [Rule] = [
        Rule("coming", #"\bcoming\b"#),
        Rule("soon", #"\bsoon\b"#),
        Rule("deferred", #"\bdeferred\b"#),
        Rule("not yet", #"\bnot\s+yet\b"#),
        Rule("for now", #"\bfor\s+now\b"#),
        Rule("isn't wired", #"\bisn't\s+wired\b"#),
        // Some of the replaced sentences used none of the six phrases above.
        Rule("not wired", #"(?:\bnot|n't)\s+wired\b"#),
        Rule("not … yet", #"(?:\bnot|n't)\b[^.\n]*?\byet\b"#),
        Rule("ships", #"\bships?\b"#),
    ]

    private static let planRegex = try! NSRegularExpression(pattern: #"\bPlans?\s+[A-Z]{1,2}\b"#)

    /// Every match of every rule, in rule order. Matching runs over the whole text, so a phrase
    /// broken over two lines is still found.
    static func findings(in text: String) -> [Finding] {
        let normalised = text.replacingOccurrences(of: "\u{2019}", with: "'") as NSString
        let whole = NSRange(location: 0, length: normalised.length)
        return rules.flatMap { rule in
            rule.regex.matches(in: normalised as String, range: whole).map { match in
                let start = match.range.location
                let before = normalised.substring(to: start)
                let lineRange = normalised.lineRange(for: NSRange(location: start, length: 0))
                return Finding(
                    rule: rule.name,
                    line: before.unicodeScalars.filter { $0 == "\n" }.count + 1,
                    excerpt: normalised.substring(with: lineRange)
                        .trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    /// Whether the text names one of our plans by its letters ("Plan V"). For catalogue text only:
    /// comments in Swift files name plans legitimately.
    static func namesAPlan(_ text: String) -> Bool {
        planRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// The text on the MCP screens and in the MCP catalogue says what the app does today. It never
/// promises something for later, and never says a thing is unfinished (Plan OY).
///
/// The files are read from disk, not from the built app, so every sentence is checked, including
/// ones only shown in a rare state, and a file that moves or can't be read fails the test.
final class MCPWordingGuardTests: XCTestCase {

    /// The developer-only local server's screen is outside this change. Its one sentence of this kind is
    /// named here so it stays visible; nothing else in that file is excused.
    static let knownExceptions: [String: [String]] = [
        "App/Views/MCPServerSettingsView.swift": ["Secure LAN pairing is not implemented yet"],
    ]

    private static let screens = [
        "App/Views/MCPServersView.swift",
        "App/Views/MCPCatalogView.swift",
        "App/Views/MCPServerTrustView.swift",
        "App/Views/MCPServerSettingsView.swift",
        "App/Views/MCPSignInViews.swift",
    ]

    private func source(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.appSourcesRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private func loadCatalogue() throws -> [String: Any] {
        let url = SourceTree.appSourcesRoot.appendingPathComponent("Resources/mcp-catalog.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(json as? [String: Any], "the catalogue is a JSON object")
    }

    private func servers(in catalogue: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(catalogue["servers"] as? [[String: Any]], "the catalogue has a list of servers")
    }

    // MARK: - The matcher

    func testCatchesEverySentenceThisChangeReplaced() {
        // Seven are verbatim. The two marked below are from an entry that was removed, with its
        // name left out.
        let replaced = [
            "Notion uses OAuth. Sign-in automation is coming; for now paste an access token in the editor.",
            "Notion's hosted MCP endpoint. OAuth device-code sign-in is deferred (Plan V follow-up).",
            "GitHub uses OAuth. Sign-in automation is coming; for now paste a personal access token in the editor.",
            "GitHub's hosted MCP endpoint. OAuth device-code sign-in is deferred (Plan V follow-up).",
            "Uses OAuth over SSE. Both the OAuth flow and the live SSE stream are deferred (Plan V follow-up).",      // removed entry
            "Hosted MCP endpoint. Listed for completeness; live connection lands when SSE + OAuth ship.",             // removed entry
            "SSE (Server-Sent Events) connections aren't wired for live calls yet — this server saves but won't connect until SSE support ships.",
            "The MCP endpoint URL. SSE (Server-Sent Events) connections aren't wired for live calls yet — the server will be saved but won't connect until SSE support ships.",
            "SSE (Server-Sent Events) transport is not wired for live calls yet.",
        ]
        XCTAssertEqual(replaced.count, 9)
        for sentence in replaced {
            XCTAssertFalse(MCPWordingGuard.findings(in: sentence).isEmpty, "not caught: \(sentence)")
        }
    }

    func testEachPhraseIsCaughtByItsOwnRule() {
        let cases: [(rule: String, text: String)] = [
            ("coming", "Sign-in is coming to this screen."),
            ("soon", "Sign-in arrives soon."),
            ("deferred", "Sign-in is deferred."),
            ("not yet", "Sign-in is not yet here."),
            ("for now", "Paste a token for now."),
            ("isn't wired", "Sign-in isn't wired."),
            ("coming", "COMING SOON"),
            ("soon", "COMING SOON"),
            ("deferred", "DEFERRED"),
            ("not yet", "NOT YET"),
            ("for now", "FOR NOW"),
            ("isn't wired", "ISN'T WIRED"),
            ("isn't wired", "Sign-in isn\u{2019}t wired."),
            ("not yet", "Sign-in is not  yet here."),
            ("for now", "Paste a token for  now."),
            ("isn't wired", "Sign-in isn't  wired."),
            ("not yet", "Sign-in is not\nyet here."),
            ("for now", "Paste a token for\nnow."),
            ("isn't wired", "Sign-in isn't\nwired."),
        ]
        for (rule, text) in cases {
            let rules = MCPWordingGuard.findings(in: text).map(\.rule)
            XCTAssertTrue(rules.contains(rule), "'\(rule)' did not catch: \(text) (found \(rules))")
        }
    }

    func testWordsThatOnlyContainAPhraseAreNotCaught() {
        let harmless = [
            "Incoming messages are screened.",
            "It is becoming warmer.",
            "monsoon",
            "the sooner the better",
            "shipped",
            "shipping",
            "notYetSupported",
            "for nowhere",
            "No tools discovered yet.",
            "You can change it later under Safety & Trust.",
            "Every install lands on the \"Redact\" data policy.",
        ]
        for text in harmless {
            XCTAssertEqual(MCPWordingGuard.findings(in: text), [], text)
        }
    }

    func testPlanLettersAreRecognised() {
        XCTAssertTrue(MCPWordingGuard.namesAPlan("Sign-in is separate (Plan V follow-up)."))
        XCTAssertFalse(MCPWordingGuard.namesAPlan("Owners on Business and Enterprise plans."))
        XCTAssertFalse(MCPWordingGuard.namesAPlan("An Enterprise plan makes one."))
    }

    func testFindingsReportTheLineTheyStartOn() {
        let findings = MCPWordingGuard.findings(in: "First line.\nSecond line.\n  Sign-in is deferred.  ")
        XCTAssertEqual(findings, [.init(rule: "deferred", line: 3, excerpt: "Sign-in is deferred.")])
    }

    // MARK: - The catalogue file

    func testCatalogueSaysWhatTheAppDoesToday() throws {
        let catalogue = try loadCatalogue()
        let servers = try servers(in: catalogue)

        // The file's real content was read, so the scan below can't pass on an empty one.
        XCTAssertEqual(servers.map { $0["id"] as? String },
                       ["home_assistant", "slack", "notion", "github", "graph_memory"])
        for server in servers {
            let id = server["id"] as? String ?? "<no id>"
            let auth = try XCTUnwrap(server["auth"] as? [String: Any], "\(id) has no auth")
            XCTAssertFalse(try XCTUnwrap(auth["hint"] as? String, "\(id) has no hint").isEmpty, id)
            XCTAssertFalse(try XCTUnwrap(server["notes"] as? String, "\(id) has no notes").isEmpty, id)
        }

        let strings = Self.strings(in: catalogue)
        XCTAssertGreaterThanOrEqual(strings.count, 30)

        let offending = strings.compactMap { text -> String? in
            var rules = MCPWordingGuard.findings(in: text).map(\.rule)
            if MCPWordingGuard.namesAPlan(text) { rules.append("names a plan") }
            return rules.isEmpty ? nil : "[\(rules.joined(separator: ", "))] \(text)"
        }
        XCTAssertTrue(offending.isEmpty,
                      "Say what the app does today:\n" + offending.joined(separator: "\n"))
    }

    func testCatalogueKeepsItsShape() throws {
        let catalogue = try loadCatalogue()
        XCTAssertEqual(Set(catalogue.keys), ["servers", "version"])
        XCTAssertEqual(catalogue["version"] as? Int, 2)

        let serverKeys: Set<String> = ["id", "label", "transport", "url_template", "auth", "fields",
                                       "scopes", "icon", "notes", "requires_agent_mode",
                                       "sign_in_hosts", "client_id"]
        let authKeys: Set<String> = ["kind", "hint", "header"]
        let servers = try servers(in: catalogue)
        XCTAssertFalse(servers.isEmpty)
        for server in servers {
            let id = server["id"] as? String ?? "<no id>"
            XCTAssertEqual(Set(server.keys).subtracting(serverKeys), [], "new keys in \(id)")
            let auth = try XCTUnwrap(server["auth"] as? [String: Any], "\(id) has no auth")
            XCTAssertEqual(Set(auth.keys).subtracting(authKeys), [], "new auth keys in \(id)")
        }
    }

    /// Every string value at any depth; keys are not included.
    private static func strings(in value: Any) -> [String] {
        if let text = value as? String { return [text] }
        if let list = value as? [Any] { return list.flatMap { strings(in: $0) } }
        if let object = value as? [String: Any] { return object.values.flatMap { strings(in: $0) } }
        return []
    }

    // MARK: - The screens

    func testScreensSayWhatTheAppDoesToday() throws {
        var offending: [String] = []
        for path in Self.screens {
            let text = try source(path)
            XCTAssertGreaterThan(text.count, 1_000, "\(path) is too short to be the real screen")
            XCTAssertTrue(text.contains("struct MCP"), "\(path) does not hold an MCP screen")

            let excused = Self.knownExceptions[path] ?? []
            for finding in MCPWordingGuard.findings(in: text)
            where !excused.contains(where: { finding.excerpt.contains($0) }) {
                offending.append("\(path):\(finding.line)  \(finding.rule)  \(finding.excerpt)")
            }
        }
        XCTAssertTrue(offending.isEmpty,
                      "Say what the app does today:\n" + offending.joined(separator: "\n"))
    }

    func testKnownExceptionsAreStillNeeded() throws {
        for (path, sentences) in Self.knownExceptions {
            let findings = MCPWordingGuard.findings(in: try source(path))
            for sentence in sentences {
                XCTAssertTrue(findings.contains { $0.excerpt.contains(sentence) },
                              "\(path) no longer says \"\(sentence)\": remove the exception")
            }
        }
    }

    /// The scan above reads the live text: the two rewritten sentences are in the files it reads.
    func testRewrittenSentencesAreInTheScreens() throws {
        let catalogueSentence = #"Avenkin does not connect over \(entry.transport.label). This server is saved, but the assistant cannot use its tools."#
        XCTAssertTrue(try source("App/Views/MCPCatalogView.swift").contains(catalogueSentence))

        let editorSentence = #"Avenkin does not connect over \(transport.label): the server is saved, but the assistant cannot use its tools."#
        XCTAssertTrue(try source("App/Views/MCPServersView.swift").contains(editorSentence))
    }
}
