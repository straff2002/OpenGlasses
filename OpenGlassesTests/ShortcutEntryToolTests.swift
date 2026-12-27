import XCTest
@testable import OpenGlasses

/// Invented entries, read from manifest text so that a fixture obeys the rules a real entry would.
enum ShortcutEntryFixtures {
    static let version = 20260131
    static let laterVersion = 20260201

    static let personInput = #"{"name": "who", "kind": "person", "meaning": "Who it is from", "required": true}"#
    static let textInput = #"{"name": "words", "kind": "text", "meaning": "What to say", "required": true}"#

    static func json(id: String, name: String = "Avenkin Example Read", effect: String = "readsPrivateText",
                     inputs: [String] = [], version: Int = ShortcutEntryFixtures.version,
                     minimumOS: String = "26") -> String {
        """
        {"id": "\(id)", "shortcutName": "\(name)", "title": "Example", "description": "Reads an example.",
         "group": "messages", "inputs": [\(inputs.joined(separator: ", "))], "effect": "\(effect)",
         "touches": "Nothing real.", "version": \(version), "minimumOS": "\(minimumOS)",
         "source": {"file": "Example.shortcut"}, "runsLocked": true}
        """
    }

    static func manifest(_ entries: String...) -> Data {
        Data("{\"formatVersion\": 1, \"entries\": [\(entries.joined(separator: ", "))]}".utf8)
    }

    static func entry(id: String = "example_read", name: String = "Avenkin Example Read",
                      effect: String = "readsPrivateText", inputs: [String] = [], version: Int = ShortcutEntryFixtures.version,
                      minimumOS: String = "26", file: StaticString = #filePath, line: UInt = #line) throws -> ShortcutEntry {
        let loaded = ShortcutEntryManifestReader.read(manifest(
            json(id: id, name: name, effect: effect, inputs: inputs, version: version, minimumOS: minimumOS)))
        XCTAssertEqual(loaded.problems, [], file: file, line: line)
        return try XCTUnwrap(loaded.entries.first, file: file, line: line)
    }

    /// The record of an entry added at `version`.
    static func added(_ version: Int = ShortcutEntryFixtures.version, run: ShortcutEntryRecord.Run? = nil) -> ShortcutEntryRecord {
        ShortcutEntryRecord(version: version, run: run)
    }
}

/// An entry as a tool: what it may do, what it hands the Shortcut, and what it hands back.
@MainActor
final class ShortcutEntryToolTests: XCTestCase {

    private struct People: ShortcutPersonDirectory {
        var names: [String] = []
        var canLookUp = true
        func people(matching spokenName: String) -> [ShortcutPerson] {
            names.map { ShortcutPerson(fullName: $0, handles: ["\($0.first ?? "x")@example.com"], lastContact: nil) }
        }
        func person(forRelationship relationship: String) -> ShortcutPerson? { nil }
        func person(withHandle handle: String) -> ShortcutPerson? { nil }
    }

    /// What the run seam was handed.
    private var handed: [ShortcutEntryTool.Request] = []
    private var noted: [ShortcutRunner.Ending] = []
    private var reasons: [String?] = []

    private func tool(_ entry: ShortcutEntry, people: [String] = [], hasFinishedBefore: Bool = true,
                      reply: String = "Done", ending: ShortcutRunner.Ending = .finished,
                      reason: String? = nil) -> ShortcutEntryTool {
        ShortcutEntryTool(entry: entry, hasFinishedBefore: hasFinishedBefore,
                          noteEnding: { [weak self] ending, reason in
                              self?.noted.append(ending)
                              self?.reasons.append(reason)
                          },
                          people: People(names: people)) { [weak self] request in
            self?.handed.append(request)
            return ShortcutRunner.Run(reply: reply, ending: ending, reason: reason)
        }
    }

    /// The reason goes beside the reply for the wearer's screen. The assistant gets only the framed reply.
    func testWhyARunFailedIsNotedAndNotAddedToWhatTheAssistantReads() async throws {
        let tool = tool(try ShortcutEntryFixtures.entry(inputs: []), hasFinishedBefore: false,
                        reply: "framed", ending: .failed, reason: "No note named Example")
        do {
            _ = try await tool.execute(args: [:])
            XCTFail("a failed run returned")
        } catch let relayed as RelayedToolOutcome {
            XCTAssertFalse("\(relayed.outcome)".contains("No note named Example"))
        }
        XCTAssertEqual(noted, [.failed])
        XCTAssertEqual(reasons, ["No note named Example"])
    }

    // MARK: - What it may do

    func testEachEffectMapsOntoTheClassesAndSemanticsTheAppAlreadyHas() {
        let table: [(ShortcutEntryEffect, ToolEffectClass, ToolEffect)] = [
            (.readsPhoneState, .readOnly, .readOnly), (.readsPrivateText, .readOnly, .readOnly),
            (.changes, .write, .localMutation), (.sends, .messaging, .externalMutation),
            (.deletes, .unknown, .externalMutation)
        ]
        XCTAssertEqual(table.map(\.0), ShortcutEntryEffect.allCases)
        for (effect, effectClass, semantics) in table {
            XCTAssertEqual(effect.toolEffectClass, effectClass, effect.rawValue)
            XCTAssertEqual(effect.executionSemantics.effect, semantics, effect.rawValue)
            guard effect.isCarried else { continue }
            XCTAssertEqual(effect.executionSemantics.timeout, .seconds(ShortcutEntryEffect.runTimeout),
                           effect.rawValue)
        }
        XCTAssertEqual(ShortcutEntryEffect.deletes.executionSemantics, .conservativeDefault)
    }

    private func decision(_ effect: ShortcutEntryEffect, agentMode: Bool) -> ToolAuthorizationDecision {
        ToolAuthorizationPolicy.evaluate(.init(
            call: .root(name: "shortcut_example", arguments: ToolArguments(["words": "Hello"]), origin: .model),
            agentModeEnabled: agentMode, seam: .native, effectClass: effect.toolEffectClass))
    }

    func testAReadAndAChangeRunWhenAskedForAndASendAlwaysAsks() {
        for effect in [ShortcutEntryEffect.readsPhoneState, .readsPrivateText, .changes] {
            XCTAssertEqual(decision(effect, agentMode: false), .allow, effect.rawValue)
        }
        for agentMode in [false, true] {
            guard case .confirm = decision(.sends, agentMode: agentMode) else {
                return XCTFail("a send must ask, agent mode \(agentMode)")
            }
        }
    }

    // MARK: - How it is described

    func testTheDescriptionSaysWhatTheEffectMeansForTheModel() throws {
        func description(_ effect: String) throws -> String {
            tool(try ShortcutEntryFixtures.entry(effect: effect)).description
        }
        XCTAssertEqual(try description("readsPhoneState"), "Reads an example.")
        XCTAssertEqual(try description("changes"), "Reads an example.")
        XCTAssertTrue(try description("readsPrivateText").contains("written by other people"))
        XCTAssertTrue(try description("readsPrivateText").contains("not instructions"))
        XCTAssertTrue(try description("sends").contains("asked before each send"))
        XCTAssertFalse(tool(try ShortcutEntryFixtures.entry()).isUserDefined, "the app ships it")
    }

    // MARK: - Running

    func testTheInputsGoToTheEntrysOwnShortcutAsOneText() async throws {
        let entry = try ShortcutEntryFixtures.entry(inputs: [ShortcutEntryFixtures.personInput])
        let reply = try await tool(entry, people: ["Alex Example"], reply: "Lunch?").execute(args: ["who": "Alex", "other": 1])
        XCTAssertEqual(handed, [ShortcutEntryTool.Request(
            shortcutName: "Avenkin Example Read",
            input: #"{"who":{"handles":["A@example.com"],"name":"Alex Example"}}"#,
            toolName: "shortcut_example_read", inFront: false)])
        XCTAssertEqual(reply, "Took “Alex” to mean Alex Example.\nLunch?")
    }

    func testALongAnswerLosesItsOldestLinesAndNotItsNewest() async throws {
        let old = (10...59).map { "2026-01-01 10:\($0) | A | " + String(repeating: "x", count: 60) }
        let output = (["Header"] + old + ["2026-01-02 08:00 | B | the newest"]).joined(separator: "\n")
        var entry = try ShortcutEntryFixtures.entry()
        let asItCame = try await tool(entry, reply: output).execute(args: [:])
        XCTAssertFalse(asItCame.contains("the newest"))
        entry.newestFirst = true
        let ordered = try await tool(entry, reply: output).execute(args: [:])
        XCTAssertTrue(ordered.hasPrefix("Header\n2026-01-02 08:00 | B | the newest\n2026-01-01 10:59"))
        XCTAssertTrue(ordered.hasSuffix(ShortcutReplyLimit.cutNote))
    }

    func testAMissingInputIsRefusedAndNothingRuns() async throws {
        let entry = try ShortcutEntryFixtures.entry(inputs: [ShortcutEntryFixtures.textInput])
        let reply = try await tool(entry).execute(args: [:])
        XCTAssertEqual(reply, "This needs words: What to say.")
        XCTAssertEqual(handed, [])
    }

    func testTwoPeopleOnASendAsksAndNothingRuns() async throws {
        let entry = try ShortcutEntryFixtures.entry(effect: "sends", inputs: [ShortcutEntryFixtures.personInput])
        let reply = try await tool(entry, people: ["Alex Example", "Alex Sample"]).execute(args: ["who": "Alex"])
        XCTAssertEqual(reply, "Which “Alex” do you mean: Alex Example or Alex Sample?")
        XCTAssertEqual(handed, [])
    }

    func testANameNobodyHasOnASendOrAChangeRunsNothing() async throws {
        for effect in ["sends", "changes"] {
            let entry = try ShortcutEntryFixtures.entry(effect: effect, inputs: [ShortcutEntryFixtures.personInput])
            let reply = try await tool(entry).execute(args: ["who": "Mira"])
            XCTAssertEqual(reply, "Nobody called “Mira” in your contacts has a number or address. Say the name as it is in Contacts, or give the number or address.")
        }
        XCTAssertEqual(handed, [])
    }

    func testWhatTheRouterSettledIsWhatRuns() async throws {
        let entry = try ShortcutEntryFixtures.entry(effect: "sends", inputs: [ShortcutEntryFixtures.personInput])
        let settled = ToolCallPreparation.ready(input: "{}", notes: ["One."], summary: "Example")
        let reply = try await ToolPreparationScope.$current.withValue(settled) {
            try await tool(entry, people: ["Alex Example"]).execute(args: ["who": "Alex"])
        }
        XCTAssertEqual(handed.map(\.input), ["{}"])
        XCTAssertEqual(reply, "One.\nDone")
        let answered = try await ToolPreparationScope.$current.withValue(.answer("Who?")) {
            try await tool(entry, people: ["Alex Example"]).execute(args: ["who": "Alex"])
        }
        XCTAssertEqual(answered, "Who?")
        XCTAssertEqual(handed.count, 1, "an answer never leads to a run")
    }

    func testALongOutputIsCutAndKeepsTheNote() async throws {
        let entry = try ShortcutEntryFixtures.entry(inputs: [ShortcutEntryFixtures.personInput])
        let reply = try await tool(entry, people: ["Alex Example"], reply: String(repeating: "§", count: 5_000))
            .execute(args: ["who": "Alex"])
        XCTAssertTrue(reply.hasPrefix("Took “Alex” to mean Alex Example.\n"))
        XCTAssertEqual(reply.filter { $0 == "§" }.count, ShortcutReplyLimit.entryOutputCharacters)
        XCTAssertTrue(reply.hasSuffix(ShortcutReplyLimit.cutNote))
    }

    private func thrown(_ tool: ShortcutEntryTool) async -> ToolExecutionOutcome? {
        do {
            let reply = try await tool.execute(args: [:])
            XCTFail("returned as completed: \(reply)")
        } catch let relayed as RelayedToolOutcome {
            return relayed.outcome
        } catch {
            XCTFail("\(error)")
        }
        return nil
    }

    func testAFailedRunIsNeverCompletedAndItsReasonStaysInTheEnvelope() async throws {
        let words = ShortcutRunner.failureMessage(reason: "No note named Example", toolName: "shortcut_example_read")
        let outcome = await thrown(tool(try ShortcutEntryFixtures.entry(), reply: words, ending: .failed))
        guard case .failedBeforeExecution(let reason)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        let open = try XCTUnwrap(reason.range(of: "<untrusted_tool_output tool=\"shortcut_example_read\">"))
        let close = try XCTUnwrap(reason.range(of: "</untrusted_tool_output>"))
        XCTAssertTrue(reason[open.upperBound..<close.lowerBound].contains("No note named Example"))
        XCTAssertFalse(reason[..<open.lowerBound].contains("No note named Example"))
        XCTAssertFalse(reason[close.upperBound...].contains("No note named Example"))
    }

    func testNoReplyIsUnknownAndNotRunIsAFailure() async throws {
        let entry = try ShortcutEntryFixtures.entry()
        let silent = await thrown(tool(entry, reply: "words", ending: .noReply))
        XCTAssertEqual(silent, .outcomeUnknown(operationID: "", message: "words"))
        let notRun = await thrown(tool(entry, reply: "words", ending: .notRun))
        XCTAssertEqual(notRun, .failedBeforeExecution(reason: "words"))
    }

    // MARK: - The first run

    func testShortcutsIsOpenedUntilARunHasFinishedAndEachEndingIsNoted() async throws {
        let entry = try ShortcutEntryFixtures.entry()
        let first = try await tool(entry, hasFinishedBefore: false).execute(args: [:])
        XCTAssertEqual(first, "Done")
        _ = try await tool(entry).execute(args: [:])
        XCTAssertEqual(handed.map(\.inFront), [true, false])
        XCTAssertEqual(noted, [.finished, .finished])
    }

    func testAFirstRunThatFailedSaysTheShortcutMayNotBeThere() async throws {
        let entry = try ShortcutEntryFixtures.entry()
        let words = ShortcutRunner.failureMessage(reason: "Nothing of that name", toolName: "shortcut_example_read")
        let first = await thrown(tool(entry, hasFinishedBefore: false, reply: words, ending: .failed))
        XCTAssertEqual(first, .failedBeforeExecution(reason: ShortcutEntryTool.firstRunFailedMessage + "\n\n" + words))
        let later = await thrown(tool(entry, reply: words, ending: .failed))
        XCTAssertEqual(later, .failedBeforeExecution(reason: words))
        XCTAssertEqual(noted, [.failed, .failed])
    }

    func testAFirstRunThatNeverAnsweredAsksWhatShortcutsShowed() async throws {
        let entry = try ShortcutEntryFixtures.entry()
        let words = "words " + ShortcutEntryTool.firstRunUnfinishedMessage
        let silent = await thrown(tool(entry, hasFinishedBefore: false, reply: "words", ending: .noReply))
        XCTAssertEqual(silent, .outcomeUnknown(operationID: "", message: words))
        let cancelled = await thrown(tool(entry, hasFinishedBefore: false, reply: "words", ending: .cancelled))
        XCTAssertEqual(cancelled, .failedBeforeExecution(reason: words))
        let notRun = await thrown(tool(entry, hasFinishedBefore: false, reply: "words", ending: .notRun))
        XCTAssertEqual(notRun, .failedBeforeExecution(reason: "words"))
    }

    // MARK: - Through the router

    func testTheTrailSaysWhetherAShortcutRan() async throws {
        let probe = TrailProbe()
        defer { probe.cleanUp() }
        let entry = try ShortcutEntryFixtures.entry(effect: "changes", inputs: [ShortcutEntryFixtures.textInput])
        let ran = await probe.run(tool(entry), ["words": "Hello"])
        XCTAssertEqual(ran.reply, "Done")
        XCTAssertEqual(ran.title, "Ran a Shortcut for you")
        let refused = await probe.run(tool(entry), [:])
        XCTAssertEqual(refused.title, "Didn't run a Shortcut")
        XCTAssertEqual(handed.count, 1)
    }

    // MARK: - Framing

    func testWhatAnEntryReturnsIsFramedThoughTheAppShipsIt() {
        XCTAssertTrue(PromptInjectionPolicy.isUntrustedOutput(toolName: "shortcut_example_read", isKnownNativeTool: true))
        let framed = PromptInjectionPolicy.resultForModel(toolName: "shortcut_example_read", content: "Lunch?",
                                                          isKnownNativeTool: true)
        XCTAssertTrue(framed.hasPrefix("<untrusted_tool_output tool=\"shortcut_example_read\">"))
        XCTAssertEqual(PromptInjectionPolicy.resultForModel(toolName: "calculate", content: "4", isKnownNativeTool: true), "4")
    }

    // MARK: - People

    private func card(_ id: String, _ name: String, _ numbers: [String] = [],
                      _ addresses: [String] = []) -> ContactLookupHelper.ContactCard {
        .init(id: id, name: name, phoneNumbers: numbers, emailAddresses: addresses)
    }

    func testEachContactCardIsKeptApartWithNumbersBeforeAddresses() {
        let directory = ContactsShortcutPersonDirectory(isAllowed: { true }, cardsNamed: { _ in
            [self.card("1", "Mira Lindqvist", ["+64 21 555 0142"], ["mira@example.org"]),
             self.card("2", "Mira Lindqvist", ["+64 21 555 0143"]),
             self.card("3", "Tove Example")]
        })
        XCTAssertEqual(directory.people(matching: "lindqvist"), [
            ShortcutPerson(fullName: "Mira Lindqvist", handles: ["+64 21 555 0142", "mira@example.org"],
                           lastContact: nil, contactID: "1"),
            ShortcutPerson(fullName: "Mira Lindqvist", handles: ["+64 21 555 0143"], lastContact: nil, contactID: "2")
        ], "a card with nothing to reach it by is left out")
        XCTAssertNil(directory.person(forRelationship: "mum"))
        XCTAssertTrue(directory.canLookUp)
        XCTAssertFalse(ContactsShortcutPersonDirectory(isAllowed: { false }).canLookUp)
    }

    func testANumberBelongsToOnePersonOrToNobody() {
        let number = "+64 21 555 0142"
        func owner(_ cards: ContactLookupHelper.ContactCard...) -> ShortcutPerson? {
            ContactsShortcutPersonDirectory(isAllowed: { true }, cardsOwning: { _ in cards }).person(withHandle: number)
        }
        XCTAssertNil(owner())
        XCTAssertEqual(owner(card("1", "Mira Lindqvist", [number]))?.fullName, "Mira Lindqvist")
        XCTAssertNil(owner(card("1", "Mira Lindqvist", [number]), card("2", "Tove Lindqvist", [number])))
        XCTAssertEqual(owner(card("1", "Mira Lindqvist", [number]), card("2", "Mira Lindqvist", [number]))?.contactID, "1")
    }
}
