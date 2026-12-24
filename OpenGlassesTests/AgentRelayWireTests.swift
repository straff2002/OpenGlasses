import XCTest
@testable import OpenGlasses

/// The contract with the relay, pinned as text (Plan OB P2). A change here is a change the relay has
/// to make too.
final class AgentRelayWireTests: XCTestCase {

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try AgentRelayWire.encode(value), as: UTF8.self)
    }

    func testMakeRequest() throws {
        let request = AgentRelayWire.MakeRequest(
            phoneKey: "cGhvbmU", proof: .init(kind: .appStore, token: "signed.by.store"),
            tools: ["tell_wearer", "add_note"], reasons: true, replaces: nil)
        XCTAssertEqual(try json(request),
            #"{"phone_key":"cGhvbmU","proof":{"kind":"app_store","token":"signed.by.store"},"reasons":true,"tools":["tell_wearer","add_note"],"v":1}"#)
        let rotating = AgentRelayWire.MakeRequest(
            phoneKey: "cGhvbmU", proof: .init(kind: .teamLicence, token: "code"),
            tools: [], reasons: false, replaces: "AQIDBAUGBwgJCgsMDQ4PEA")
        XCTAssertEqual(try json(rotating),
            #"{"phone_key":"cGhvbmU","proof":{"kind":"team_licence","token":"code"},"reasons":false,"replaces":"AQIDBAUGBwgJCgsMDQ4PEA","tools":[],"v":1}"#)
    }

    func testCheckInRequest() throws {
        let quiet = AgentRelayWire.CheckInRequest(
            proof: nil, tools: ["tell_wearer"], reasons: true, reachability: "quiet_hours",
            finished: [.init(id: "msg-1", outcome: .delivered), .init(id: "msg-2", outcome: .noAnswer)])
        XCTAssertEqual(try json(quiet),
            #"{"finished":[{"id":"msg-1","outcome":"delivered"},{"id":"msg-2","outcome":"no_answer"}],"reachability":"quiet_hours","reasons":true,"tools":["tell_wearer"],"v":1}"#)
        let reachable = AgentRelayWire.CheckInRequest(proof: .init(kind: .appStore, token: "t"), tools: [], reasons: true,
                                                      reachability: nil, finished: [])
        XCTAssertEqual(try json(reachable),
            #"{"finished":[],"proof":{"kind":"app_store","token":"t"},"reasons":true,"tools":[],"v":1}"#)
    }

    func testResponsesIgnoreUnknownKeys() throws {
        let made = try AgentRelayWire.decode(AgentRelayWire.MakeResponse.self, from: Data(#"{"v":1,"standing":"active","later":3}"#.utf8))
        XCTAssertEqual(made.standing, .active)
        let answer = try AgentRelayWire.decode(AgentRelayWire.CheckInResponse.self, from: Data(
            #"{"v":1,"standing":"paused","waiting":[{"id":"msg-1","sealed":"AQ"}],"dropped":3,"later":{}}"#.utf8))
        XCTAssertEqual(answer, .init(standing: .paused, waiting: [.init(id: "msg-1", sealed: "AQ")], dropped: 3))
        XCTAssertThrowsError(try AgentRelayWire.decode(AgentRelayWire.CheckInResponse.self,
                                                       from: Data(#"{"v":1,"standing":"asleep","waiting":[],"dropped":0}"#.utf8)))
    }

    func testEveryFixedWord() {
        XCTAssertEqual(AgentRelayWire.Outcome.allCases.map(\.rawValue), ["delivered", "refused", "no_answer", "expired", "failed"])
        XCTAssertEqual(AgentRelayWire.Standing.allCases.map(\.rawValue), ["active", "paused", "gone"])
    }

    func testURLsKeepTheSecretInThePath() throws {
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let address = try AgentRelayAddress.parse("https://relay.example.test/a/AQIDBAUGBwgJCgsMDQ4PEA.\(secret)/mcp", name: "Claude")
        let credentials = AgentRelayCredentials(address: address, ownerToken: .make())
        let base = "https://relay.example.test/a/AQIDBAUGBwgJCgsMDQ4PEA.\(secret)/phone/"
        XCTAssertEqual(credentials.url(for: .make)?.absoluteString, base + "mailbox")
        XCTAssertEqual(credentials.url(for: .checkIn)?.absoluteString, base + "check-in")
        XCTAssertEqual(credentials.url(for: .delete)?.absoluteString, base + "mailbox")
        XCTAssertEqual(AgentRelayCredentials.Call.allCases.map(\.method), ["PUT", "POST", "DELETE"])
    }

    func testOwnerTokenIsRandomStrictAndRedacted() {
        let token = AgentRelayOwnerToken.make()
        XCTAssertNotEqual(token, AgentRelayOwnerToken.make())
        XCTAssertEqual(AgentRelayBase64URL.decode(token.secretText)?.count, 32)
        XCTAssertEqual(AgentRelayOwnerToken(secretText: token.secretText), token)
        XCTAssertNil(AgentRelayOwnerToken(secretText: "c2hvcnQ"))
        XCTAssertNil(AgentRelayOwnerToken(secretText: ""))
        var dumped = ""
        dump(token, to: &dumped)
        for text in ["\(token)", String(reflecting: token), dumped] { XCTAssertFalse(text.contains(token.secretText)) }
        // A short random source is topped up, never used short.
        XCTAssertEqual(AgentRelayBase64URL.decode(AgentRelayOwnerToken.make(random: { _ in Data([1]) }).secretText)?.count, 32)
    }

    func testMessageIDs() {
        XCTAssertTrue(AgentRelayWire.isMessageID("msg-0001_A"))
        for bad in ["", "a b", "a/b", "é", String(repeating: "a", count: 65)] { XCTAssertFalse(AgentRelayWire.isMessageID(bad), bad) }
    }
}
