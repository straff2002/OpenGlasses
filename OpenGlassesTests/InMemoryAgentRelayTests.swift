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
    private var address: String { credentials.address.secretURLString }
    private let allTools = ["tell_wearer", "add_note", "add_reminder", "mailbox_status"]

    override func setUp() async throws {
        let ticker = ticker
        relay = InMemoryAgentRelay(clock: { ticker.now })
        credentials = AgentRelayCredentials(address: try .make(host: "relay.example.test", name: "Claude"), ownerToken: .make())
        _ = try await relay.makeMailbox(.init(phoneKey: key.publicKeyBase64URL, proof: .init(kind: .appStore, token: "t"),
                                              tools: allTools, reasons: true, replaces: nil), as: credentials)
    }

    private func checkIn(tools: [String]? = nil, reasons: Bool = true, reachability: String? = nil,
                         finished: [AgentRelayWire.Finished] = []) async throws -> AgentRelayWire.CheckInResponse {
        try await relay.checkIn(.init(proof: nil, tools: tools ?? allTools, reasons: reasons, reachability: reachability,
                                      finished: finished), as: credentials)
    }

    func testAMessageIsSealedToThePhoneAndTheMailbox() async throws {
        let reply = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "The build passed.", "urgency": "now"])
        XCTAssertEqual(reply, .init(text: "Queued for the wearer's phone. Not yet heard.", isError: false))
        let waiting = try await checkIn().waiting
        let first = try XCTUnwrap(waiting.first)
        XCTAssertFalse(first.sealed.contains("build"))
        let message = try AgentRelayMessage.decode(try AgentRelaySealing.open(base64URL: first.sealed, with: key,
                                                                              mailboxID: credentials.address.mailboxID))
        XCTAssertEqual(message.id, first.id)
        XCTAssertEqual(message.text, "The build passed.")
        XCTAssertEqual(message.urgency, .now)
        XCTAssertThrowsError(try AgentRelaySealing.open(base64URL: first.sealed, with: key, mailboxID: "AQIDBAUGBwgJCgsMDQ4PEA"))
    }

    func testAMessageStaysUntilThePhoneHasFinishedWithIt() async throws {
        _ = await relay.call(address: address, tool: "add_note", arguments: ["text": "Milk"])
        let first = try await checkIn().waiting
        let again = try await checkIn().waiting
        XCTAssertEqual(first, again)
        let after = try await checkIn(finished: [.init(id: first[0].id, outcome: .delivered)]).waiting
        XCTAssertTrue(after.isEmpty)
    }

    func testLimits() async throws {
        let long = String(repeating: "a", count: AgentRelayLimits.maxMessageTextBytes + 1)
        let tooLong = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": long])
        XCTAssertTrue(tooLong.isError)
        for n in 0..<59 { _ = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "\(n)"]) }
        let overHour = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "61st"])
        XCTAssertTrue(overHour.isError)
        ticker.advance(AgentRelayLimits.hour)
        for n in 59..<103 {
            let reply = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "\(n)"])
            XCTAssertFalse(reply.isError)
        }
        let response = try await checkIn()
        XCTAssertEqual(response.waiting.count, 100)
        XCTAssertEqual(response.dropped, 3)
        let oldest = try AgentRelayMessage.decode(try AgentRelaySealing.open(base64URL: response.waiting[0].sealed, with: key,
                                                                             mailboxID: credentials.address.mailboxID))
        XCTAssertEqual(oldest.text, "3")
    }

    func testAToolNotOnTheListIsRefusedAndNotListed() async throws {
        _ = try await checkIn(tools: ["tell_wearer"])
        let listed = await relay.listedTools(address: address)
        XCTAssertEqual(listed, ["tell_wearer"])
        let reply = await relay.call(address: address, tool: "add_note", arguments: ["text": "x"])
        XCTAssertTrue(reply.isError)
        let waiting = await relay.waiting(address: address)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testAPausedMailboxTakesNothingNewAndCanBeRead() async throws {
        _ = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "before"])
        await relay.setPaused(true, address: address)
        let reply = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "after"])
        XCTAssertEqual(reply, .init(text: "This address is paused.", isError: true))
        let response = try await checkIn()
        XCTAssertEqual(response.standing, .paused)
        XCTAssertEqual(response.waiting.count, 1)
    }

    func testOnlyThePhoneCanCheckInOrDelete() async throws {
        let agent = AgentRelayCredentials(address: credentials.address, ownerToken: .make())
        for work in [{ _ = try await self.relay.checkIn(.init(proof: nil, tools: [], reasons: true, reachability: nil, finished: []), as: agent) },
                     { try await self.relay.deleteMailbox(as: agent) }] as [() async throws -> Void] {
            do { try await work(); XCTFail("allowed") } catch { XCTAssertEqual(error as? AgentRelayClientError, .unauthorised) }
        }
        try await relay.deleteMailbox(as: credentials)
        let gone = try await checkIn()
        XCTAssertEqual(gone.standing, .gone)
        let reply = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "x"])
        XCTAssertTrue(reply.isError)
    }

    func testMailboxStatus() async throws {
        func status() async -> String { await relay.call(address: address, tool: "mailbox_status").text }
        var text = await status()
        XCTAssertEqual(text, #"{"last_message":"none","waiting":"0"}"#)
        ticker.advance(60)
        _ = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "x"])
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
        _ = await relay.call(address: address, tool: "tell_wearer", arguments: ["text": "x"])
        let text = await relay.call(address: address, tool: "mailbox_status").text
        XCTAssertEqual(text, #"{"last_message":"waiting","reason":"not_now","waiting":"1"}"#)
    }
}
