import XCTest
@testable import OpenGlasses

/// The in-memory relay keeps the relay's rules (Plan OB P2).
final class InMemoryAgentRelayTests: XCTestCase {

    private final class Ticker: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.lock(); defer { lock.unlock() }; return date }
        func advance(_ seconds: TimeInterval) { lock.lock(); date += seconds; lock.unlock() }
    }

    private let ticker = Ticker()
    private var relay: InMemoryAgentRelay!
    private var credentials: AgentRelayCredentials!
    private let key = AgentRelaySealing.PhoneKey()
    private var token: InMemoryAgentRelay.AgentToken!
    private var mailbox: String { credentials.mailboxID }
    private let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
    private let allTools = ["tell_wearer", "add_note", "add_reminder", "mailbox_status"]

    override func setUp() async throws {
        let ticker = ticker
        relay = InMemoryAgentRelay(clock: { ticker.now })
        credentials = AgentRelayCredentials(address: try .make(host: "relay.example.test", name: "Claude"), ownerToken: .make())
        try await make("ABCD2345")
        let signedIn = await relay.signIn(code: "ABCD-2345", as: "Claude Code (avenkin)")
        token = try XCTUnwrap(signedIn)
    }

    private func make(_ code: String) async throws {
        _ = try await relay.makeMailbox(.init(phoneKey: key.publicKeyBase64URL, proof: .init(kind: .appStore, token: "t"),
                                              tools: allTools, reasons: true, pairing: .init(code: code, secret: secret)),
                                        as: credentials)
    }

    private func newSignIn(_ code: String, secret: String? = nil) async throws -> AgentRelayWire.SignInResponse {
        try await relay.newSignIn(.init(pairing: .init(code: code, secret: secret ?? self.secret)), as: credentials)
    }

    private func checkIn(tools: [String]? = nil, reasons: Bool = true, reachability: String? = nil,
                         finished: [AgentRelayWire.Finished] = []) async throws -> AgentRelayWire.CheckInResponse {
        try await relay.checkIn(.init(proof: nil, tools: tools ?? allTools, reasons: reasons, reachability: reachability,
                                      finished: finished), as: credentials)
    }

    // MARK: - The sign-in

    private func agent() async throws -> AgentRelayWire.Agent? { try await checkIn().agent }

    func testTheCheckInSaysWhoSignedIn() async throws {
        let signedIn = try await agent()
        XCTAssertEqual(signedIn, .init(signedIn: true, name: "Claude Code (avenkin)"))
        _ = try await newSignIn("WXYZ6789")
        let after = try await agent()
        XCTAssertEqual(after, .init(signedIn: false))
    }

    func testACodeWorksOnce() async throws {
        let second = await relay.signIn(code: "ABCD2345", as: "Someone else")
        XCTAssertNil(second)
        let still = try await agent()
        XCTAssertEqual(still?.name, "Claude Code (avenkin)")
    }

    func testACodeRunsOutTenMinutesAfterItArrived() async throws {
        _ = try await newSignIn("WXYZ6789")
        ticker.advance(599)
        let page = await relay.openSignIn(as: "Codex")
        ticker.advance(1)
        let late = await relay.enter("WXYZ6789", on: page)
        XCTAssertEqual(late, .refused(triesLeft: 4))
        _ = try await newSignIn("WXYZ6789")
        ticker.advance(599)
        let inTime = await relay.signIn(code: "wxyz 6789", as: "Codex")
        XCTAssertNotNil(inTime)
    }

    /// Five wrong codes end that visit to the page. The code itself still works on another.
    func testFiveWrongCodesEndThatSignIn() async throws {
        _ = try await newSignIn("WXYZ6789")
        let page = await relay.openSignIn(as: "Codex")
        for left in [4, 3, 2, 1] {
            let answer = await relay.enter("AAAA2222", on: page)
            XCTAssertEqual(answer, .refused(triesLeft: left))
        }
        let fifth = await relay.enter("AAAA2222", on: page)
        XCTAssertEqual(fifth, .ended)
        let right = await relay.enter("WXYZ6789", on: page)
        XCTAssertEqual(right, .ended, "too late on this page")
        let before = try await agent()
        XCTAssertEqual(before?.signedIn, false)
        let again = await relay.signIn(code: "WXYZ6789", as: "Codex")
        XCTAssertNotNil(again)
    }

    func testAPageIsDoneOnceSignedIn() async throws {
        _ = try await newSignIn("WXYZ6789")
        let page = await relay.openSignIn(as: "Codex")
        guard case .signedIn = await relay.enter("WXYZ-6789", on: page) else { return XCTFail("refused") }
        let after = await relay.enter("WXYZ-6789", on: page)
        XCTAssertEqual(after, .ended)
    }

    func testANewSignInStopsTheOldTokenAndKeepsWhatWaits() async throws {
        _ = await relay.call(as: token, tool: "add_note", arguments: ["text": "Milk"])
        let response = try await newSignIn("WXYZ6789")
        XCTAssertEqual(response.standing, .active)
        let old = await relay.call(as: token, tool: "add_note", arguments: ["text": "Eggs"])
        XCTAssertEqual(old, .init(text: "Not signed in.", isError: true))
        let tools = await relay.listedTools(as: token)
        XCTAssertTrue(tools.isEmpty)
        let waiting = try await checkIn().waiting
        XCTAssertEqual(waiting.count, 1)
        let fresh = await relay.signIn(code: "WXYZ6789", as: "Claude")
        let new = await relay.call(as: try XCTUnwrap(fresh), tool: "add_note", arguments: ["text": "Eggs"])
        XCTAssertFalse(new.isError)
    }

    func testANewSignInDropsTheCodeBeforeIt() async throws {
        _ = try await newSignIn("WXYZ6789")
        _ = try await newSignIn("MNPQ2345")
        let old = await relay.signIn(code: "WXYZ6789", as: "Codex")
        XCTAssertNil(old)
        let new = await relay.signIn(code: "MNPQ2345", as: "Codex")
        XCTAssertNotNil(new)
    }

    /// The page took the code and the agent never came back for its tokens.
    func testACodeThePageTookIsUsedUpWhoeverFinishes() async throws {
        _ = try await newSignIn("WXYZ6789")
        let taken = await relay.takeCodeWithoutFinishing("wxyz-6789")
        XCTAssertTrue(taken)
        let agent = try await checkIn().agent
        XCTAssertEqual(agent?.signedIn, false, "as before the code was typed")
        let again = await relay.signIn(code: "WXYZ6789", as: "Codex")
        XCTAssertNil(again)
        let twice = await relay.takeCodeWithoutFinishing("WXYZ6789")
        XCTAssertFalse(twice)
        _ = try await newSignIn("MNPQ2345")
        let fresh = await relay.signIn(code: "MNPQ2345", as: "Codex")
        XCTAssertNotNil(fresh)
    }

    func testANewSignInNeedsAMailboxAndAReadablePairing() async throws {
        for (code, secret) in [("SHORT", self.secret), ("ABCD234O", self.secret), ("ABCD2345", "c2hvcnQ")] {
            do { _ = try await newSignIn(code, secret: secret); XCTFail(code) }
            catch { XCTAssertEqual(error as? AgentRelayClientError, .badRequest) }
        }
        let still = try await agent()
        XCTAssertEqual(still?.signedIn, true, "a request that was refused stops nothing")
        try await relay.deleteMailbox(as: credentials)
        do { _ = try await newSignIn("WXYZ6789"); XCTFail("signed in") }
        catch { XCTAssertEqual(error as? AgentRelayClientError, .gone) }
    }

    /// A lost answer, tried again: the same mailbox, and the new pairing in place of the last.
    func testMakingTheSameMailboxAgainKeepsItAndTakesTheNewCode() async throws {
        _ = await relay.call(as: token, tool: "add_note", arguments: ["text": "Milk"])
        try await make("WXYZ6789")
        try await make("MNPQ2345")
        let count = await relay.mailboxCount
        XCTAssertEqual(count, 1)
        let waiting = try await checkIn().waiting
        XCTAssertEqual(waiting.count, 1)
        let replaced = await relay.signIn(code: "WXYZ6789", as: "Codex")
        XCTAssertNil(replaced)
        let latest = await relay.signIn(code: "MNPQ2345", as: "Codex")
        XCTAssertNotNil(latest)
    }

    // MARK: - Messages

    func testAMessageIsSealedToThePhoneAndTheMailbox() async throws {
        let reply = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "The build passed.", "urgency": "now"])
        XCTAssertEqual(reply, .init(text: "Queued for the wearer's phone. Not yet heard.", isError: false))
        let waiting = try await checkIn().waiting
        let first = try XCTUnwrap(waiting.first)
        XCTAssertFalse(first.sealed.contains("build"))
        let message = try AgentRelayMessage.decode(try AgentRelaySealing.open(base64URL: first.sealed, with: key,
                                                                              mailboxID: mailbox))
        XCTAssertEqual(message.id, first.id)
        XCTAssertEqual(message.text, "The build passed.")
        XCTAssertEqual(message.urgency, .now)
        XCTAssertThrowsError(try AgentRelaySealing.open(base64URL: first.sealed, with: key, mailboxID: "AQIDBAUGBwgJCgsMDQ4PEA"))
    }

    func testAMessageStaysUntilThePhoneHasFinishedWithIt() async throws {
        _ = await relay.call(as: token, tool: "add_note", arguments: ["text": "Milk"])
        let first = try await checkIn().waiting
        let again = try await checkIn().waiting
        XCTAssertEqual(first, again)
        let after = try await checkIn(finished: [.init(id: first[0].id, outcome: .delivered)]).waiting
        XCTAssertTrue(after.isEmpty)
    }

    func testLimits() async throws {
        let long = String(repeating: "a", count: AgentRelayLimits.maxMessageTextBytes + 1)
        let tooLong = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": long])
        XCTAssertTrue(tooLong.isError)
        for n in 0..<59 { _ = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "\(n)"]) }
        let overHour = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "61st"])
        XCTAssertTrue(overHour.isError)
        ticker.advance(AgentRelayLimits.hour)
        for n in 59..<103 {
            let reply = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "\(n)"])
            XCTAssertFalse(reply.isError)
        }
        let response = try await checkIn()
        XCTAssertEqual(response.waiting.count, 100)
        XCTAssertEqual(response.dropped, 3)
        let oldest = try AgentRelayMessage.decode(try AgentRelaySealing.open(base64URL: response.waiting[0].sealed, with: key,
                                                                             mailboxID: mailbox))
        XCTAssertEqual(oldest.text, "3")
    }

    func testAToolNotOnTheListIsRefusedAndNotListed() async throws {
        _ = try await checkIn(tools: ["tell_wearer"])
        let listed = await relay.listedTools(as: token)
        XCTAssertEqual(listed, ["tell_wearer"])
        let reply = await relay.call(as: token, tool: "add_note", arguments: ["text": "x"])
        XCTAssertTrue(reply.isError)
        let waiting = await relay.waiting(mailboxID: mailbox)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testAPausedMailboxTakesNothingNewAndCanBeRead() async throws {
        _ = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "before"])
        await relay.setPaused(true, mailboxID: mailbox)
        let reply = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "after"])
        XCTAssertEqual(reply, .init(text: "This connection is paused.", isError: true))
        let response = try await checkIn()
        XCTAssertEqual(response.standing, .paused)
        XCTAssertEqual(response.waiting.count, 1)
    }

    func testOnlyThePhoneCanCheckInOrDelete() async throws {
        let address = try AgentRelayAddress.restore(host: credentials.host, mailboxID: mailbox, secret: secret, name: "Claude")
        let agent = AgentRelayCredentials(address: address, ownerToken: .make())
        for work in [{ _ = try await self.relay.checkIn(.init(proof: nil, tools: [], reasons: true, reachability: nil, finished: []), as: agent) },
                     { _ = try await self.relay.newSignIn(.init(pairing: .init(code: "ABCD2345", secret: self.secret)), as: agent) },
                     { try await self.relay.deleteMailbox(as: agent) }] as [() async throws -> Void] {
            do { try await work(); XCTFail("allowed") } catch { XCTAssertEqual(error as? AgentRelayClientError, .unauthorised) }
        }
        try await relay.deleteMailbox(as: credentials)
        let gone = try await checkIn()
        XCTAssertEqual(gone.standing, .gone)
        let reply = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "x"])
        XCTAssertTrue(reply.isError)
    }

    func testMailboxStatus() async throws {
        func status() async -> String { await relay.call(as: token, tool: "mailbox_status").text }
        var text = await status()
        XCTAssertEqual(text, #"{"last_message":"none","waiting":"0"}"#)
        ticker.advance(60)
        _ = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "x"])
        text = await status()
        XCTAssertEqual(text, #"{"last_message":"waiting","reason":"not_checked_in_since 2027-01-15T08:00:00Z","waiting":"1"}"#)
        ticker.advance(60)
        let waiting = try await checkIn(reasons: false, reachability: "not_now").waiting
        text = await status()
        XCTAssertEqual(text, #"{"last_message":"waiting","reason":"not_now","waiting":"1"}"#)
        _ = try await checkIn(finished: [.init(id: waiting[0].id, outcome: .noAnswer)])
        text = await status()
        XCTAssertEqual(text, #"{"last_message":"no_answer","waiting":"0"}"#)
    }

    /// The relay's own reason obeys the address's switch too.
    func testReasonsOffHidesTheLastCheckIn() async throws {
        _ = try await checkIn(reasons: false)
        ticker.advance(60)
        _ = await relay.call(as: token, tool: "tell_wearer", arguments: ["text": "x"])
        let text = await relay.call(as: token, tool: "mailbox_status").text
        XCTAssertEqual(text, #"{"last_message":"waiting","reason":"not_now","waiting":"1"}"#)
    }
}
