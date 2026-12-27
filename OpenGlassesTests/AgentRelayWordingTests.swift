import XCTest
@testable import OpenGlasses

/// Plan OB P2: which rows of "Your agents" are drawn, and the words on its screens.
final class AgentRelayWordingTests: XCTestCase {

    private typealias Wording = AgentRelayWording

    private func placement(agent: Bool = true, relay: Bool = true, on: Bool = true) -> AgentRelayPlacement {
        AgentRelayPlacement(agentModeOn: agent, hasRelay: relay, switchedOn: on)
    }

    // MARK: - Rows

    func testTheRowsAreDrawnOnlyWithAgentModeAndARelay() {
        XCTAssertTrue(placement().showsSwitch && placement().showsScreens)
        XCTAssertTrue(placement(on: false).showsSwitch)
        XCTAssertFalse(placement(on: false).showsScreens)
        for hidden in [placement(agent: false), placement(relay: false)] {
            XCTAssertFalse(hidden.showsSwitch || hidden.showsScreens)
        }
    }

    /// The reason alone would not do: the mode outranks the missing relay.
    func testARelayIsLookedForWhateverTheMode() {
        XCTAssertNil(AgentRelayAvailability.relay(host: "", testRelayOn: false))
        XCTAssertNil(AgentRelayAvailability.relay(host: AgentRelayAvailability.testRelayHost, testRelayOn: false))
        XCTAssertEqual(AgentRelayAvailability.relay(host: "", testRelayOn: true), .onPhoneTest)
        XCTAssertEqual(AgentRelayAvailability.relay(host: "relay.example.test", testRelayOn: false),
                       .hosted(host: "relay.example.test"))
    }

    // MARK: - Tools

    func testEveryToolOfferedHasWordsAndTheOthersNone() {
        let words = Wording.settableTools.compactMap(Wording.words(for:))
        XCTAssertEqual(Set(words).count, 5)
        XCTAssertNil(Wording.words(for: .runShortcut(name: "Log water")))
        XCTAssertNil(Wording.words(for: .requestStatus))
        for category in AgentReadCategory.allCases { XCTAssertNil(Wording.words(for: .read(category))) }
    }

    func testAskFirstIsOfferedOnlyWhereTheWearerCanBeAsked() {
        for tool in [AgentTool.tellWearer, .addNote, .addReminder] {
            XCTAssertEqual(Wording.levels(for: tool), [.askFirst, .always, .never])
        }
        XCTAssertEqual(Wording.levels(for: .mailboxStatus), [.always, .never])
        XCTAssertEqual(Wording.levels(for: .seePicture), [.always, .never])
        XCTAssertEqual(Wording.shownLevel(.defaults, for: .seePicture), .never)
        var grant = AgentGrant.defaults
        XCTAssertEqual(Wording.shownLevel(grant, for: .addReminder), .askFirst)
        grant.set(.askFirst, for: .mailboxStatus)
        XCTAssertEqual(Wording.shownLevel(grant, for: .mailboxStatus), .always)
        grant.set(.never, for: .mailboxStatus)
        XCTAssertEqual(Wording.shownLevel(grant, for: .mailboxStatus), .never)
        XCTAssertEqual(Set(AgentGrant.Level.allCases.map(Wording.label(for:))).count, 3)
    }

    func testTheFirstRunIsMentionedOnlyWhileItIsOwedAndAlwaysIsSet() {
        var grant = AgentGrant.defaults
        XCTAssertNil(Wording.firstRunNote(grant, for: .tellWearer), "allowed from the start")
        grant.set(.never, for: .tellWearer)
        XCTAssertNil(Wording.firstRunNote(grant, for: .tellWearer))
        grant.set(.askFirst, for: .tellWearer)
        XCTAssertNil(Wording.firstRunNote(grant, for: .tellWearer), "every one is asked")
        grant.set(.always, for: .tellWearer)
        XCTAssertNotNil(Wording.firstRunNote(grant, for: .tellWearer))
        grant.recordRun(.tellWearer)
        XCTAssertNil(Wording.firstRunNote(grant, for: .tellWearer))
        grant.set(.never, for: .mailboxStatus)
        grant.set(.always, for: .mailboxStatus)
        XCTAssertNil(Wording.firstRunNote(grant, for: .mailboxStatus), "the relay answers it, nobody is asked")
    }

    // MARK: - Signing in

    func testEverySignInStateHasItsOwnWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(Wording.signIn(.waiting(until: now)), "Waiting for the agent to sign in")
        XCTAssertEqual(Wording.signIn(.connected), "Connected")
        XCTAssertEqual(Set([.waiting(until: now), .codeRanOut, .connected, .signedOut].map(Wording.signIn)).count, 4)
    }

    // MARK: - The code section

    func testACodeThatCanBeTypedIsShownAndOtherwiseWhyThereIsNone() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let code = AgentPairingCode.make(at: now)
        let waiting = AgentRelayRecord.SignInState.waiting(until: code.expiresAt)
        XCTAssertEqual(AgentCodeSection(code: code, signIn: waiting), .showing(code))
        XCTAssertEqual(AgentCodeSection(code: code, signIn: waiting).code, code)
        XCTAssertEqual(AgentCodeSection(code: nil, signIn: waiting), .forgotten, "kept in memory only, and Avenkin closed")
        XCTAssertEqual(AgentCodeSection(code: nil, signIn: .codeRanOut), .ranOut)
        XCTAssertEqual(AgentCodeSection(code: nil, signIn: .signedOut), .signedOut)
        XCTAssertEqual(AgentCodeSection(code: nil, signIn: .connected), .signedOut)
        for state in [AgentRelayRecord.SignInState.codeRanOut, .signedOut, .connected] {
            XCTAssertEqual(AgentCodeSection(code: code, signIn: state), .showing(code), "a code that can be typed is shown")
            XCTAssertNil(AgentCodeSection(code: nil, signIn: state).code)
        }
    }

    /// A showing code is no reason to wait: the relay may have taken it from an agent that never finished.
    func testEveryCaseSaysWhenToMakeANewCodeAShowingOneIncluded() {
        let code = AgentPairingCode.make(at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(Wording.newCodeAdvice(.showing(code)),
                       "If the agent didn't finish signing in, or the sign-in page said the code wasn't right, make a new code. This one then stops working.")
        XCTAssertEqual(Wording.newCodeAdvice(.ranOut), "A code works for ten minutes. Make a new one when you're ready to sign in.")
        let all = [AgentCodeSection.showing(code), .ranOut, .forgotten, .signedOut].map(Wording.newCodeAdvice)
        XCTAssertEqual(Set(all).count, 4)
        XCTAssertFalse(all.contains { $0.isEmpty })
    }

    func testTheSectionNeverPrintsItsCode() {
        let code = AgentPairingCode.make(at: Date(timeIntervalSince1970: 1_800_000_000))
        let section = AgentCodeSection.showing(code)
        var dumped = ""
        dump(section, to: &dumped)
        for text in [String(describing: section), String(reflecting: section), dumped, Wording.newCodeAdvice(section)] {
            for secret in [code.wireText, code.displayText, code.spokenText] { XCTAssertFalse(text.contains(secret), text) }
        }
    }

    /// The agent's own name is always said as its claim.
    func testAnAgentsNameForItselfIsAClaim() {
        XCTAssertEqual(Wording.claim("Claude Code (avenkin)"), "Calls itself “Claude Code (avenkin)”")
        XCTAssertNil(Wording.claim(nil))
    }

    func testTheTimeLeft() {
        XCTAssertEqual(Wording.timeLeft(581), "Runs out in 9:41")
        XCTAssertEqual(Wording.timeLeft(0.2), "Runs out in 0:01", "never 0:00 while it can still be used")
        XCTAssertEqual(Wording.spokenTimeLeft(581), "Runs out in 9 minutes, 41 seconds")
    }

    // MARK: - A mailbox

    func testStandingIsSaidOnlyWhenItIsNotWorking() {
        XCTAssertNil(Wording.standing(.active))
        XCTAssertNil(Wording.standingDetail(.active))
        for standing in [AgentRelayWire.Standing.paused, .gone] {
            XCTAssertNotNil(Wording.standing(standing))
            XCTAssertNotNil(Wording.standingDetail(standing))
        }
        let days = Int(AgentRelayLimits.lapsedMailboxDeletionDelay / AgentRelayLimits.day)
        XCTAssertEqual(Wording.standingDetail(.paused)?.contains("\(days) days"), true)
    }

    func testAnAddressThatHasHadNothingSaysSo() {
        XCTAssertEqual(Wording.lastMessage(nil), "No messages yet")
        XCTAssertEqual(Wording.lastMessageLine(nil), "No messages yet")
        XCTAssertEqual(Wording.lastCheckIn(nil), "Not checked in yet")
        let hourAgo = Date().addingTimeInterval(-3_700)
        XCTAssertTrue(Wording.lastMessageLine(hourAgo).hasPrefix("Last message "))
        XCTAssertNotEqual(Wording.lastCheckIn(hourAgo), "Not checked in yet")
    }

    func testWhatACheckInFound() {
        XCTAssertNil(Wording.outcome(of: .skipped))
        XCTAssertEqual(Wording.outcome(of: .done(newMessages: 0)), "No new messages")
        XCTAssertEqual(Wording.outcome(of: .done(newMessages: 3)), "New messages: 3")
        XCTAssertNotNil(Wording.outcome(of: .failed))
    }

    // MARK: - Agent activity

    private func entry(tool: String? = "add_note", decision: AgentActivityEntry.Decision, count: Int? = nil) -> AgentActivityEntry {
        AgentActivityEntry(at: Date(timeIntervalSince1970: 1_800_000_000), addressID: UUID(), addressName: "Claude",
                           tool: tool, decision: decision, count: count)
    }

    func testAnEntrySaysTheToolAndHowItWasDecided() {
        XCTAssertEqual(Wording.tool(of: entry(decision: .allowed)), "Add a note")
        XCTAssertEqual(Wording.tool(of: entry(tool: "new_tool", decision: .refused)), "new_tool", "one this build has no words for")
        XCTAssertNil(Wording.tool(of: entry(tool: nil, decision: .unreadable)))
        XCTAssertEqual(Wording.decision(of: entry(decision: .askedAndAllowed)), "Asked and allowed")
        XCTAssertEqual(Wording.decision(of: entry(tool: nil, decision: .droppedOverLimit, count: 2)),
                       "Messages dropped because too many were waiting: 2")
        XCTAssertTrue(Wording.decisionLine(of: entry(decision: .refused)).hasPrefix("Refused · "))
    }

    func testDaysAreNamed() {
        func name(_ name: AgentActivityRules.Day.Name) -> String {
            Wording.dayName(.init(start: Date(timeIntervalSince1970: 1_800_000_000), name: name, entries: []))
        }
        XCTAssertEqual(name(.today), "Today")
        XCTAssertEqual(name(.yesterday), "Yesterday")
        XCTAssertTrue(name(.date).contains("2027"))
    }

    /// The numbers written into the Agent activity footer are the ones the log keeps.
    func testTheFooterSaysWhatIsKept() {
        XCTAssertEqual(AgentActivityRules.horizon, 14 * AgentRelayLimits.day)
        XCTAssertEqual(AgentActivityRules.maxEntriesPerAddress, 100)
    }
}
