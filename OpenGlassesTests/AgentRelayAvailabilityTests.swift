import XCTest
@testable import OpenGlasses

final class AgentRelayAvailabilityTests: XCTestCase {

    private func decide(agent: Bool = true, medical: Bool = false, host: String = "relay.example.test", test: Bool = false) -> AgentRelayAvailability {
        .decide(agentModeOn: agent, medicalMode: medical, host: host, testRelayOn: test)
    }

    func testTheRules() {
        XCTAssertEqual(decide(), .available(.hosted(host: "relay.example.test")))
        XCTAssertEqual(decide(agent: false, medical: true), .unavailable(.agentModeOff))
        XCTAssertEqual(decide(medical: true, test: true), .unavailable(.medicalMode))
        for host in ["", "  ", "localhost", "https://relay.example.test", AgentRelayAvailability.testRelayHost] {
            XCTAssertEqual(decide(host: host), .unavailable(.noRelay), host)
        }
        XCTAssertEqual(decide(host: "", test: true), .available(.onPhoneTest))
        XCTAssertEqual(decide(host: " Relay.Example.Test "), .available(.hosted(host: "relay.example.test")))
    }

    func testTheTestHostMakesAnAddress() throws {
        XCTAssertEqual(try AgentRelayAddress.make(host: AgentRelayAvailability.testRelayHost, name: "desk").host,
                       AgentRelayAvailability.testRelayHost)
    }
}
