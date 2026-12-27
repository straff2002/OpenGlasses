import XCTest
@testable import OpenGlasses

/// The contract with the relay, pinned as text (Plan OB P2). A change here is a change the relay has
/// to make too.
final class AgentRelayWireTests: XCTestCase {

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try AgentRelayWire.encode(value), as: UTF8.self)
    }

    private let pairing = AgentRelayWire.Pairing(code: "ABCD2345", secret: "c2VjcmV0")

    func testMakeRequest() throws {
        let request = AgentRelayWire.MakeRequest(
            phoneKey: "cGhvbmU", proof: .init(kind: .appStore, token: "signed.by.store"),
            tools: ["tell_wearer", "add_note"], reasons: true, pairing: pairing)
        XCTAssertEqual(try json(request),
            #"{"pairing":{"code":"ABCD2345","secret":"c2VjcmV0"},"phone_key":"cGhvbmU","proof":{"kind":"app_store","token":"signed.by.store"},"reasons":true,"tools":["tell_wearer","add_note"],"v":1}"#)
        let licence = AgentRelayWire.MakeRequest(
            phoneKey: "cGhvbmU", proof: .init(kind: .teamLicence, token: "code"), tools: [], reasons: false, pairing: pairing)
        XCTAssertEqual(try json(licence),
            #"{"pairing":{"code":"ABCD2345","secret":"c2VjcmV0"},"phone_key":"cGhvbmU","proof":{"kind":"team_licence","token":"code"},"reasons":false,"tools":[],"v":1}"#)
    }

    func testSignInRequestAndAnswer() throws {
        XCTAssertEqual(try json(AgentRelayWire.SignInRequest(pairing: pairing)),
                       #"{"pairing":{"code":"ABCD2345","secret":"c2VjcmV0"},"v":1}"#)
        let answer = try AgentRelayWire.decode(AgentRelayWire.SignInResponse.self,
                                               from: Data(#"{"v":1,"standing":"paused","later":true}"#.utf8))
        XCTAssertEqual(answer, .init(standing: .paused))
    }

    /// The code and the secret are sent, and never printed by anything that holds them.
    func testAPairingIsNeverPrinted() {
        let request = AgentRelayWire.MakeRequest(phoneKey: "cGhvbmU", proof: .init(kind: .appStore, token: "t"),
                                                 tools: [], reasons: true, pairing: pairing)
        let again = AgentRelayWire.SignInRequest(pairing: pairing)
        var dumped = ""
        dump(request, to: &dumped)
        dump(again, to: &dumped)
        for text in ["\(pairing)", String(reflecting: pairing), "\(request)", String(reflecting: request), "\(again)", dumped] {
            XCTAssertFalse(text.contains("ABCD2345") || text.contains("c2VjcmV0"), text)
        }
    }

    func testTheAgentInACheckInAnswer() throws {
        func answer(_ agent: String) throws -> AgentRelayWire.CheckInResponse {
            try AgentRelayWire.decode(AgentRelayWire.CheckInResponse.self, from: Data(
                #"{"v":1,"standing":"active","waiting":[],"dropped":0\#(agent)}"#.utf8))
        }
        XCTAssertNil(try answer("").agent, "left out reads as not signed in")
        XCTAssertNil(try answer(#","agent":null"#).agent)
        XCTAssertEqual(try answer(#","agent":{"signed_in":false}"#).agent, .init(signedIn: false))
        XCTAssertEqual(try answer(#","agent":{"signed_in":true}"#).agent, .init(signedIn: true))
        XCTAssertEqual(try answer(#","agent":{"signed_in":true,"name":"Claude Code (avenkin)","later":1}"#).agent,
                       .init(signedIn: true, name: "Claude Code (avenkin)"))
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

    func testTheFiveCallsAndNothingSecretInTheirURLs() throws {
        let secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        let address = try AgentRelayAddress.restore(host: "relay.example.test", mailboxID: "AQIDBAUGBwgJCgsMDQ4PEA",
                                                    secret: secret, name: "Claude")
        let credentials = AgentRelayCredentials(address: address, ownerToken: .make())
        let base = "https://relay.example.test/phone/AQIDBAUGBwgJCgsMDQ4PEA/"
        XCTAssertEqual(AgentRelayCredentials.Call.allCases, [.make, .checkIn, .signIn, .picture, .delete])
        XCTAssertEqual(AgentRelayCredentials.Call.allCases.map(\.method), ["PUT", "POST", "POST", "PUT", "DELETE"])
        XCTAssertEqual(AgentRelayCredentials.Call.allCases.map { credentials.url(for: $0)?.absoluteString },
                       ["mailbox", "check-in", "sign-in", "picture", "mailbox"].map { base + $0 })
        var dumped = ""
        dump(credentials, to: &dumped)
        XCTAssertFalse(dumped.contains(secret) || dumped.contains(credentials.ownerToken.secretText))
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
