import XCTest
@testable import OpenGlasses

/// Plan PL — how a row of Automation & Agents is drawn, and that the page draws its rows so.
final class AutomationRowsPolicyTests: XCTestCase {

    func testRowsThatNeedTheSwitchAreDimmedUntilItIsOn() {
        XCTAssertEqual(AutomationRowsPolicy(switchOn: false, switchShown: true).needingSwitch, .dimmed)
        XCTAssertEqual(AutomationRowsPolicy(switchOn: true, switchShown: true).needingSwitch, .open)
    }

    /// An organisation that pinned the switch hid it: there is nothing to turn on, so nothing waits.
    func testRowsThatNeedTheSwitchAreLeftOutWhereItIsHidden() {
        for on in [false, true] {
            XCTAssertEqual(AutomationRowsPolicy(switchOn: on, switchShown: false).needingSwitch, .hidden, "on \(on)")
        }
    }

    func testRowsThatNeverNeededTheSwitchAreOpenWhateverItSays() {
        for on in [false, true] {
            for shown in [false, true] {
                XCTAssertEqual(AutomationRowsPolicy(switchOn: on, switchShown: shown).neverNeedingSwitch, .open,
                               "on \(on), shown \(shown)")
            }
        }
    }

    // MARK: - The page itself, read from its source

    /// Email and Message Checks, Read Notifications Aloud, the digest and Describe Screenshots run
    /// without the switch. Your own agent server, tool servers and the tools you made could be opened
    /// without it before they moved here.
    private static let neverNeedTheSwitch = [
        "emailChecksLink", "readNotificationsLink", "digestLink", "describeScreenshotsLink",
        "agentServerLink", "toolServersLink", "toolsYouMadeLink",
    ]
    private static let needTheSwitch = [
        "scheduledTasksLink", "mustAskFirstLink", "quickQuestionsLink", "sendPictureToggle",
        "yourComputerLink", "codingAgentsLink", "suggestedSkillsLink",
    ]

    /// The page's own struct, without the screens that share its file.
    private func page() throws -> String {
        let file = try XCTUnwrap(SourceTree.appSource("App/Views/AgenticFeaturesView.swift")).text
        let start = try XCTUnwrap(file.range(of: "struct AgenticFeaturesView: View {"))
        let end = try XCTUnwrap(file.range(of: "\n// MARK: - Quick questions and check-ins"))
        return String(file[start.lowerBound..<end.lowerBound])
    }

    /// The text of one computed property of the page, up to the next member.
    private func property(_ name: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: "private var \(name): some View {"), name)
        let rest = source[start.upperBound...]
        let ends = ["\n    private var ", "\n    private func ", "\n    private static func ", "\n    @ViewBuilder",
                    "\n    /// ", "\n    // MARK", "\n}\n"]
            .compactMap { rest.range(of: $0)?.lowerBound }
        return String(rest[..<(ends.min() ?? rest.endIndex)])
    }

    /// The source with every `needingSwitch { … }` block taken out, and the blocks themselves.
    private func splitAtTheSwitchsBlocks(_ source: String) -> (outside: String, inside: [String]) {
        var outside = "", inside: [String] = []
        var rest = Substring(source)
        // The leading space keeps `switch rows.needingSwitch {` out.
        while let opening = rest.range(of: " needingSwitch {") {
            outside += rest[..<opening.lowerBound]
            var depth = 1
            var index = opening.upperBound
            while depth > 0, index < rest.endIndex {
                if rest[index] == "{" { depth += 1 }
                if rest[index] == "}" { depth -= 1 }
                index = rest.index(after: index)
            }
            inside.append(String(rest[opening.upperBound..<index]))
            rest = rest[index...]
        }
        return (outside + rest, inside)
    }

    private func uses(of name: String, in text: String) -> Int {
        text.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces) == name }.count
    }

    func testRowsThatNeverNeededTheSwitchAreDrawnOutsideItsCondition() throws {
        let source = try page()
        let (outside, inside) = splitAtTheSwitchsBlocks(source)
        XCTAssertGreaterThanOrEqual(inside.count, 4, "the page draws its gated rows through needingSwitch")
        for row in Self.neverNeedTheSwitch {
            XCTAssertEqual(uses(of: row, in: outside), 1, "\(row) is drawn once, outside the condition")
            for block in inside { XCTAssertEqual(uses(of: row, in: block), 0, row) }
            let drawn = try property(row, in: source)
            for condition in ["rows.needingSwitch", "if enabled", ".disabled("] {
                XCTAssertFalse(drawn.contains(condition), "\(row): \(condition)")
            }
        }
        // And the sections they are in are drawn whatever the switch says.
        let body = try property("body", in: source.replacingOccurrences(of: "    var body: some View {", with: "    private var body: some View {"))
        for section in ["runsForYou", "connected", "toolsAndSkills", "guideSection"] {
            let place = try XCTUnwrap(body.range(of: "            \(section)\n"), section)
            let before = body[..<place.lowerBound]
            // One brace is open there: the list's own.
            XCTAssertEqual(before.components(separatedBy: "{").count - before.components(separatedBy: "}").count, 1,
                           "\(section) is drawn outside every condition")
        }
    }

    func testRowsThatNeedTheSwitchAreOnlyDrawnInsideItsCondition() throws {
        let source = try page()
        let (outside, inside) = splitAtTheSwitchsBlocks(source)
        let gated = inside.joined(separator: "\n")
        for row in Self.needTheSwitch {
            XCTAssertEqual(uses(of: row, in: outside), 0, "\(row) is drawn outside the condition")
            XCTAssertEqual(uses(of: row, in: gated), 1, row)
        }
        XCTAssertFalse(outside.contains("ShortcutCatalogueLink("))
        XCTAssertTrue(gated.contains("ShortcutCatalogueLink("))

        let helper = try XCTUnwrap(source.range(of: "private func needingSwitch<Content: View>"))
        let rule = source[helper.upperBound...].prefix(260)
        XCTAssertTrue(rule.contains("if rows.needingSwitch != .hidden"), "left out where the switch is hidden")
        XCTAssertTrue(rule.contains(".disabled(rows.needingSwitch != .open)"), "dimmed with it off")
    }

    /// The page is settings in the order they are used, not numbered steps. The numbers are on the
    /// whole path's own screen.
    func testThePageIsSettingsInOrderOfUseAndNotNumberedSteps() throws {
        let source = try page()
        let headers = ["Text(\"Runs for you\")", "Text(\"How it behaves\")", "Text(\"Connected\")",
                       "Text(\"Tools and skills\")", "Text(\"The agent's own notes\")"]
        let places = try headers.map { try XCTUnwrap(source.range(of: $0), $0).lowerBound }
        XCTAssertEqual(places, places.sorted())
        for number in 1...4 { XCTAssertFalse(source.contains("Text(\"\(number). "), "a numbered header: \(number)") }
        for words in ["step 2", "Step 2", "Four steps"] { XCTAssertFalse(source.contains(words), words) }

        let body = try property("body", in: source.replacingOccurrences(of: "    var body: some View {", with: "    private var body: some View {"))
        let drawn = ["guideSection", "theSwitch", "runsForYou", "howItBehaves", "connected", "toolsAndSkills",
                     "agentNotes", "agentData"]
        let order = try drawn.map { try XCTUnwrap(body.range(of: "\($0)\n"), $0).lowerBound }
        XCTAssertEqual(order, order.sorted(), "the guide, the switch, then what changes often before what is set up once")

        let path = try XCTUnwrap(SourceTree.appSource("App/Views/AutomationPathView.swift")).text
        for header in ["1. Hear what needs you", "2. Let Avenkin work on its own", "3. Connect your computer", "4. Run your own"] {
            XCTAssertTrue(path.contains(header), header)
        }
    }

    /// The phone's own tool server runs in a development build only. No row opens its screen in any
    /// build, and the screen is not in a Release one.
    func testThePhonesOwnToolServerHasNoRow() throws {
        let file = try XCTUnwrap(SourceTree.appSource("App/Views/AgenticFeaturesView.swift")).text
        for gone in ["MCPServerSettingsView", "MCPGlassesServer", "Let other apps use this phone"] {
            XCTAssertFalse(file.contains(gone), gone)
        }
        for other in SourceTree.appSources(under: "App/Views") where !other.path.hasSuffix("MCPServerSettingsView.swift") {
            XCTAssertFalse(other.text.contains("MCPServerSettingsView("), "\(other.path) opens the screen")
        }
        let screen = try XCTUnwrap(SourceTree.appSource("App/Views/MCPServerSettingsView.swift")).text
        XCTAssertTrue(screen.contains("\n#if DEBUG\n"))
        XCTAssertTrue(screen.hasSuffix("#endif\n"))
        XCTAssertFalse(LocalServiceExposurePolicy(buildFlavor: .release).permitsListener(for: .mcpGlasses),
                       "and the server does not listen in a Release build")
    }

    /// The guide offers one thing and a way to say not now, and leads to the whole path.
    func testTheGuideIsOnTopWithOneSuggestionAndTheWholePath() throws {
        let source = try page()
        let guide = try property("guideSection", in: source)
        XCTAssertTrue(guide.contains("if let suggestion"))
        XCTAssertTrue(guide.contains("Button(\"Not now\")"))
        XCTAssertTrue(guide.contains("AutomationPathView("))
        // Read on appearing and on the switch, not while a screen it opened is in front.
        // The switch is read again first, because a Set up list may have moved it.
        let appearing = try XCTUnwrap(source.components(separatedBy: "        .onAppear {\n").dropFirst().first)
        XCTAssertTrue(appearing.contains("            enabled = Config.agentModeEnabled\n"
            + "            suggestion = guide(passed: guidePassed, switchOn: enabled).next\n        }"))
        XCTAssertFalse(source.contains("if let suggestion = guide("), "the suggestion is not read while drawing")
    }

    /// Pairing with a computer is the way in that needs nothing pasted, so it leads Connected, and it
    /// is not behind the switch for agents that come through the relay.
    func testYourComputerLeadsConnectedAndIsNotBehindTheRelaysSwitch() throws {
        let source = try page()
        let section = try property("connected", in: source)
        let computer = try XCTUnwrap(section.range(of: "yourComputerLink"))
        let coding = try XCTUnwrap(section.range(of: "codingAgentsLink"))
        XCTAssertLessThan(computer.lowerBound, coding.lowerBound)
        XCTAssertTrue(try property("yourComputerScreen", in: source).contains("YourComputerView("))

        let relayRows = try XCTUnwrap(SourceTree.appSource("App/Views/Agents/YourAgentsView.swift")).text
        XCTAssertFalse(relayRows.contains("YourComputerView("))
        let codingAgents = try XCTUnwrap(SourceTree.appSource("App/Views/AgentHarnessSettingsView.swift")).text
        XCTAssertTrue(codingAgents.contains("YourComputerView("), "Coding agents says where pairing is")

        let wiring = try XCTUnwrap(SourceTree.appSource("App/AppState+AgentRelay.swift")).text
        let line = try XCTUnwrap(wiring.components(separatedBy: "\n").first { $0.contains("static var computersAllowed") })
        XCTAssertTrue(line.contains("agentModeEnabled") && line.contains("hipaaMode"), line)
        XCTAssertFalse(line.contains("agentAddressesEnabled"), line)
    }
}
