import CryptoKit
import XCTest
@testable import OpenGlasses

/// Pairing with a computer on the wearer's own network, and sending a picture to it (Plan IC).
@MainActor
final class PairedComputerTests: XCTestCase {

    private let certificate = Data("a certificate".utf8)
    private var fingerprint: String { AgentRelayBase64URL.encode(Data(SHA256.hash(data: certificate))) }
    private let key = AgentRelayBase64URL.encode(Data(repeating: 0x5a, count: 32))

    override func setUp() async throws { MedicalEgressGuard.currentMode = { .off } }
    override func tearDown() async throws {
        MedicalEgressGuard.currentMode = { MedicalEgressGuard.Mode(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly) }
    }

    private func code(_ change: (inout [(String, String)]) -> Void = { _ in }) -> String {
        var parts = [("v", "1"), ("h", "192.168.1.20:8791"), ("h", "100.101.2.3:8791"), ("f", fingerprint), ("t", key), ("n", "Studio+Mac")]
        change(&parts)
        return "avenkin-desk://pair?" + parts.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    }

    private func computer(hosts: [String] = ["192.168.1.20:8791"], name: String = "Studio Mac") -> PairedComputer {
        PairedComputer(id: UUID(), name: name, hosts: hosts, fingerprint: fingerprint, key: key)
    }

    // MARK: - The code

    func testACodeIsRead() throws {
        let read = try PairedComputer.read(code: "  " + code() + "\n")
        XCTAssertEqual(read.name, "Studio Mac")
        XCTAssertEqual(read.hosts, ["192.168.1.20:8791", "100.101.2.3:8791"])
        XCTAssertEqual(read.key, key)
        XCTAssertTrue(read.shows(certificate: certificate))
        XCTAssertFalse(read.shows(certificate: Data("another".utf8)))
    }

    func testACodeThatCouldPointAnywhereElseIsRefused() {
        let bad: [String] = [
            "", "https://example.com", "avenkin-desk://other?v=1",
            code { $0.removeAll { $0.0 == "h" } },
            code { $0.append(("h", "8.8.8.8:8791")) },
            code { $0[1].1 = "example.com:8791" },
            code { $0[1].1 = "192.168.1.20" },
            code { $0[1].1 = "192.168.1.020:8791" },
            code { $0[1].1 = "10.0.0.1@8.8.8.8:8791" },
            code { $0 += (0..<4).map { ("h", "10.0.0.\($0):8791") } },
            code { $0[3].1 = "c2hvcnQ" },
            code { $0[4].1 = "short" },
        ]
        for text in bad {
            XCTAssertThrowsError(try PairedComputer.read(code: text), text) { XCTAssertEqual($0 as? PairedComputer.CodeError, .notACode, text) }
        }
        XCTAssertThrowsError(try PairedComputer.read(code: code { $0[0].1 = "2" })) {
            XCTAssertEqual($0 as? PairedComputer.CodeError, .newerVersion)
        }
    }

    func testOnlyTheWearersOwnNetworksCount() {
        for host in ["10.0.0.1:1", "172.16.0.1:80", "172.31.255.1:8791", "192.168.0.1:8791", "100.64.0.1:8791", "100.127.0.1:65535"] {
            XCTAssertTrue(PairedComputer.isOwnNetwork(host), host)
        }
        for host in ["127.0.0.1:8791", "169.254.1.1:8791", "172.32.0.1:80", "100.128.0.1:80", "192.169.0.1:80", "10.0.0.1:0", "10.0.0.1:65536", "[fd00::1]:80",
                     "box.tailnet.ts.net:8791"] {
            XCTAssertFalse(PairedComputer.isOwnNetwork(host), host)
        }
    }

    func testPrintingAComputerNamesNothing() {
        let computer = computer()
        for text in ["\(computer)", String(reflecting: computer), "\([computer])"] {
            XCTAssertFalse(text.contains(key) || text.contains(fingerprint) || text.contains("192.168"), text)
        }
    }

    // MARK: - Keeping them

    private final class Memory {
        var data: Data?
        var locked = false
        var backing: PairedComputerStore.Backing {
            .init(read: { if self.locked { throw URLError(.unknown) }; return self.data },
                  write: { if self.locked { throw URLError(.unknown) }; self.data = $0 },
                  delete: { self.data = nil })
        }
    }

    func testComputersAreKeptAndPairingAgainReplacesTheOldOne() throws {
        let memory = Memory(), store = PairedComputerStore(backing: memory.backing)
        try store.add(computer(name: "Old name"))
        let again = computer(hosts: ["10.0.0.5:8791", "192.168.1.20:8791"])
        try store.add(again)
        store.answered(again.id, at: "192.168.1.20:8791")
        store.answered(again.id, at: "10.9.9.9:8791")
        let reopened = PairedComputerStore(backing: memory.backing)
        XCTAssertEqual(reopened.computers.map(\.name), ["Studio Mac"])
        XCTAssertEqual(reopened.computers.first?.hosts, ["192.168.1.20:8791", "10.0.0.5:8791"])
        try reopened.remove(again.id)
        XCTAssertNil(memory.data)
    }

    func testAPhoneThatIsStillLockedNeverOverwritesTheList() throws {
        let memory = Memory()
        try PairedComputerStore(backing: memory.backing).add(computer())
        let kept = memory.data
        memory.locked = true
        let store = PairedComputerStore(backing: memory.backing)
        XCTAssertThrowsError(try store.add(computer(name: "Another")))
        XCTAssertEqual(memory.data, kept)
        memory.locked = false
        store.load()
        XCTAssertEqual(store.computers.map(\.name), ["Studio Mac"])
    }

    // MARK: - Over the network

    private func client() -> HTTPComputerClient {
        let configuration = HTTPComputerClient.privateConfiguration()
        configuration.protocolClasses = [AgentRelayStubProtocol.self]
        return HTTPComputerClient(configuration: configuration)
    }

    private func reply(_ status: Int) { AgentRelayStubProtocol.answer(.response(status: status, headers: [:], body: Data("{}".utf8))) }

    func testAPictureIsPostedToTheComputerWithItsKeyInAHeader() async throws {
        reply(200)
        let picture = OutgoingPicture(jpeg: Data([0xff, 0xd8, 0xff]), note: "the error", sentAt: Date())
        let host = try await client().send(picture, to: computer())
        XCTAssertEqual(host, "192.168.1.20:8791")
        let sent = try XCTUnwrap(AgentRelayStubProtocol.seen.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "https://192.168.1.20:8791/v1/pictures")
        XCTAssertEqual(sent.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
        XCTAssertNil(sent.request.value(forHTTPHeaderField: "Origin"))
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent.body) as? [String: String])
        XCTAssertEqual(body, ["id": picture.id.uuidString.lowercased(), "note": "the error", "jpeg": "/9j/"])
    }

    func testTheComputerIsToldWhosePhoneItIsOnlyWhenANameWasTyped() async throws {
        let kept = Config.computerOwnerName
        defer { Config.computerOwnerName = kept }
        reply(200)
        Config.computerOwnerName = "  "
        _ = try await client().hello(computer())
        Config.computerOwnerName = "Zoë B"
        _ = try await client().hello(computer())
        XCTAssertEqual(AgentRelayStubProtocol.seen.map { $0.request.value(forHTTPHeaderField: "Avenkin-Owner") }, [nil, "Zo%C3%AB%20B"])
    }

    func testAQuestionsAnswerComesBackWithItsStatus() async throws {
        AgentRelayStubProtocol.answer(.response(status: 409, headers: [:], body: Data(#"{"error":"busy"}"#.utf8)))
        let call = ComputerCall(method: "POST", path: "/v1/runs", body: Data("{}".utf8), key: "a-key-of-its-own")
        let answer = try await client().call(call, on: computer())
        XCTAssertEqual(answer.status, 409)
        XCTAssertEqual(answer.body, Data(#"{"error":"busy"}"#.utf8))
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.value(forHTTPHeaderField: "Idempotency-Key"), "a-key-of-its-own")
    }

    func testWhatTheComputerAnswersIsSaidPlainly() async {
        for (status, expected) in [(401, ComputerClientError.pairAgain), (400, .refused), (500, .refused), (302, .refused)] {
            reply(status)
            do {
                _ = try await client().hello(computer())
                XCTFail("\(status) was taken for a yes")
            } catch { XCTAssertEqual(error as? ComputerClientError, expected, "\(status)") }
        }
    }

    func testEveryAddressIsTriedThenItSaysNobodyAnswered() async {
        AgentRelayStubProtocol.answer(.failure(URLError(.cannotConnectToHost)))
        do {
            _ = try await client().hello(computer(hosts: ["192.168.1.20:8791", "8.8.8.8:8791", "10.0.0.2:8791"]))
            XCTFail("nothing answered")
        } catch { XCTAssertEqual(error as? ComputerClientError, .unreachable) }
        XCTAssertEqual(AgentRelayStubProtocol.seen.compactMap { $0.request.url?.host }, ["192.168.1.20", "10.0.0.2"],
                       "a public address is never tried")
    }

    func testMedicalComplianceSendsNothing() async {
        MedicalEgressGuard.currentMode = { .localOnly }
        reply(200)
        do {
            _ = try await client().hello(computer())
            XCTFail("sent in local-only mode")
        } catch { XCTAssertTrue(error is MedicalEgressRefusal) }
        XCTAssertTrue(AgentRelayStubProtocol.seen.isEmpty)
    }

    // MARK: - The tool

    func testAComputerIsFoundTheWayPeopleSayIt() {
        let mac = PictureDestination(kind: .computer(UUID()), name: "Greenhouse-MacBook-Air")
        let agent = PictureDestination(kind: .agent(UUID()), name: "Claude")
        for spoken in ["my computer", "computer", "My MacBook Air", "greenhouse macbook air"] {
            XCTAssertEqual(PictureDestinationMatch.find(spoken, in: [agent, mac]), .one(mac), spoken)
        }
        XCTAssertEqual(PictureDestinationMatch.find("my computer", in: [agent]), PictureDestinationMatch.none)
        let second = PictureDestination(kind: .computer(UUID()), name: "Office PC")
        XCTAssertEqual(PictureDestinationMatch.find("my computer", in: [agent, mac, second]), .ask([mac, second]))
        XCTAssertEqual(PictureDestinationMatch.find("office pc", in: [mac, second]), .one(second))
    }

    func testAFailedSendToAComputerIsNeverCalledSent() {
        let mac = PictureDestination(kind: .computer(UUID()), name: "Studio Mac")
        XCTAssertTrue(SendPictureTool.reply(.sent, to: mac).contains("was sent to Studio Mac"))
        for result in [PictureSendResult.notAllowed, .nobodyThere, .paused, .unreachable, .refused, .pairAgain] {
            XCTAssertFalse(SendPictureTool.reply(result, to: mac).contains("was sent to"), "\(result)")
        }
    }
}
