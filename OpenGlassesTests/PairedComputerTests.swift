import CryptoKit
import UIKit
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

    private let secret = "one-time_code-22-chars"

    /// The same code from Avenkin Desk 0.6.0 on: a one-time secret in place of the key.
    private func onceCode(_ change: (inout [(String, String)]) -> Void = { _ in }) -> String {
        code { parts in
            parts[0].1 = "2"
            parts[4] = ("c", secret)
            change(&parts)
        }
    }

    private func invitation(hosts: [String] = ["192.168.1.20:8791", "10.0.0.2:8791"]) -> PairingInvitation {
        PairingInvitation(name: "Studio Mac", hosts: hosts, fingerprint: fingerprint, secret: secret)
    }

    private func computer(hosts: [String] = ["192.168.1.20:8791"], name: String = "Studio Mac") -> PairedComputer {
        PairedComputer(id: UUID(), name: name, hosts: hosts, fingerprint: fingerprint, key: key)
    }

    // MARK: - The code

    func testACodeIsRead() throws {
        guard case .computer(let read) = try PairedComputer.read(code: "  " + code() + "\n") else {
            return XCTFail("a code with a key in it is a computer")
        }
        XCTAssertEqual(read.name, "Studio Mac")
        XCTAssertEqual(read.hosts, ["192.168.1.20:8791", "100.101.2.3:8791"])
        XCTAssertEqual(read.key, key)
        XCTAssertTrue(read.shows(certificate: certificate))
        XCTAssertFalse(read.shows(certificate: Data("another".utf8)))
    }

    func testAOneTimeCodeIsReadAsAnInvitationInAnyOrder() throws {
        let expected = PairingInvitation(name: "Studio Mac", hosts: ["192.168.1.20:8791", "100.101.2.3:8791"],
                                         fingerprint: fingerprint, secret: secret)
        XCTAssertEqual(try PairedComputer.read(code: onceCode()), .invitation(expected))
        XCTAssertEqual(try PairedComputer.read(code: onceCode { $0.sort { $0.0 < $1.0 } }), .invitation(
            PairingInvitation(name: expected.name, hosts: expected.hosts, fingerprint: fingerprint, secret: secret)))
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
            onceCode { $0.append(("h", "8.8.8.8:8791")) },
            onceCode { $0.remove(at: 4) },
            onceCode { $0[4].0 = "t" },
            onceCode { $0[4].1 = "one+time+code+with+spaces" },
            onceCode { $0 += (0..<3).map { ("h", "10.0.0.\($0):8791") } },
        ]
        for text in bad {
            XCTAssertThrowsError(try PairedComputer.read(code: text), text) { XCTAssertEqual($0 as? PairedComputer.CodeError, .notACode, text) }
        }
        XCTAssertThrowsError(try PairedComputer.read(code: code { $0[0].1 = "3" })) {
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

    func testPrintingAnInvitationNamesNothing() {
        let invitation = invitation()
        for text in ["\(invitation)", String(reflecting: invitation), "\([invitation])", "\(PairingCode.invitation(invitation))"] {
            XCTAssertFalse(text.contains(secret) || text.contains(fingerprint) || text.contains("192.168"), text)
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

    func testARefusedAllowComesBackWithItsReasonAndIsNotTriedElsewhere() async throws {
        let refusal = Data(#"{"ok":false,"error":"needs_computer"}"#.utf8)
        AgentRelayStubProtocol.answer(.response(status: 409, headers: [:], body: refusal))
        let call = ComputerCall(method: "POST", path: "/v1/runs/r1/answer", body: Data(#"{"decision":"approve"}"#.utf8))
        let answer = try await client().call(call, on: computer(hosts: ["192.168.1.20:8791", "10.0.0.2:8791"]))
        XCTAssertEqual(answer.status, 409)
        XCTAssertEqual(PairedComputerAgents.problem(answer, isStart: false, name: "Studio Mac"), .needsComputer)
        XCTAssertEqual(AgentRelayStubProtocol.seen.count, 1)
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

    // MARK: - Swapping a one-time code for a key

    private func response(_ status: Int, _ body: String, headers: [String: String] = [:]) -> AgentRelayStubProtocol.Reply {
        .response(status: status, headers: headers, body: Data(body.utf8))
    }

    private func newKey() -> String { "0123456789abcdef." + key }

    func testAOneTimeCodeIsSwappedForAKeyThatLaterCallsCarry() async throws {
        let kept = Config.computerOwnerName
        defer { Config.computerOwnerName = kept }
        Config.computerOwnerName = " Zoë B "
        AgentRelayStubProtocol.answer(response(200, #"{"ok":true,"key":"\#(newKey())","name":"Another name"}"#))
        let paired = try await client().claim(invitation())
        XCTAssertEqual(paired.key, newKey())
        XCTAssertEqual(paired.name, "Studio Mac")
        XCTAssertEqual(paired.hosts, invitation().hosts)
        XCTAssertEqual(paired.fingerprint, fingerprint)

        XCTAssertEqual(AgentRelayStubProtocol.seen.count, 1)
        let sent = try XCTUnwrap(AgentRelayStubProtocol.seen.first)
        XCTAssertEqual(sent.request.httpMethod, "POST")
        XCTAssertEqual(sent.request.url?.absoluteString, "https://192.168.1.20:8791/v1/pair")
        XCTAssertNil(sent.request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: sent.body) as? [String: String])
        let device = String(UIDevice.current.model.prefix(20))
        XCTAssertEqual(body, ["code": secret, "owner": "Zoë B", "device": device])

        reply(200)
        _ = try await client().hello(paired)
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + newKey())
    }

    func testAnyAnswerButAKeyEndsThePairingAtThatAddress() async {
        let answers: [(AgentRelayStubProtocol.Reply, ComputerClientError)] = [
            (response(403, #"{"ok":false,"error":"wrong_code"}"#), .codeUsedOrOld),
            (response(403, #"{"ok":false,"error":"too_many_phones"}"#), .computerIsFull),
            (response(403, #"{"ok":false,"error":"not_allowed"}"#), .refused),
            (response(401, #"{"ok":false,"error":"wrong_key"}"#), .refused),
            (response(500, #"{"ok":false,"error":"not_saved"}"#), .refused),
            (response(302, "", headers: ["Location": "https://10.0.0.9:8791/v1/pair"]), .refused),
            (response(200, #"{"ok":true,"name":"Studio Mac"}"#), .refused),
            (response(200, #"{"ok":true,"key":"a key with spaces in it"}"#), .refused),
            (response(200, "not JSON"), .refused),
        ]
        for (answer, expected) in answers {
            AgentRelayStubProtocol.answer(answer)
            do {
                _ = try await client().claim(invitation())
                XCTFail("\(expected) was taken for a yes")
            } catch { XCTAssertEqual(error as? ComputerClientError, expected) }
            XCTAssertEqual(AgentRelayStubProtocol.seen.compactMap { $0.request.url?.host }, ["192.168.1.20"], "\(expected)")
        }
    }

    func testTheNextAddressIsTriedOnlyWhenOneCannotBeReached() async throws {
        AgentRelayStubProtocol.answer(response(200, #"{"ok":true,"key":"\#(newKey())"}"#),
                                      hosts: ["192.168.1.20": .failure(URLError(.cannotConnectToHost))])
        let paired = try await client().claim(invitation())
        XCTAssertEqual(paired.key, newKey())
        XCTAssertEqual(AgentRelayStubProtocol.seen.compactMap { $0.request.url?.host }, ["192.168.1.20", "10.0.0.2"])

        AgentRelayStubProtocol.answer(.failure(URLError(.cannotConnectToHost)))
        do {
            _ = try await client().claim(invitation())
            XCTFail("nothing answered")
        } catch { XCTAssertEqual(error as? ComputerClientError, .unreachable) }
    }

    func testMedicalComplianceSendsNoCode() async {
        MedicalEgressGuard.currentMode = { .localOnly }
        reply(200)
        do {
            _ = try await client().claim(invitation())
            XCTFail("sent in local-only mode")
        } catch { XCTAssertTrue(error is MedicalEgressRefusal) }
        XCTAssertTrue(AgentRelayStubProtocol.seen.isEmpty)
    }

    func testACodeIsNotSpentWhenThereIsNoRoomToKeepTheComputer() async throws {
        let memory = Memory(), store = PairedComputerStore(backing: memory.backing)
        for number in 0..<PairedComputerStore.maxComputers {
            try store.add(PairedComputer(id: UUID(), name: "Mac \(number)", hosts: ["10.0.0.5:8791"], fingerprint: "f\(number)", key: key))
        }
        AgentRelayStubProtocol.answer(response(200, #"{"ok":true,"key":"\#(newKey())"}"#))
        do {
            _ = try await store.pair(invitation(), through: client())
            XCTFail("an eleventh computer was paired")
        } catch { XCTAssertEqual(error as? PairedComputerStore.StoreError, .full) }
        XCTAssertTrue(AgentRelayStubProtocol.seen.isEmpty)

        // Pairing one of the ten again needs no room.
        try store.remove(try XCTUnwrap(store.computers.first).id)
        try store.add(computer())
        _ = try await store.pair(invitation(), through: client())
        XCTAssertEqual(store.computers.count, PairedComputerStore.maxComputers)
        XCTAssertEqual(store.computers.last?.key, newKey())
    }

    func testACodeIsNotSpentWhileThePhoneIsLocked() async {
        let memory = Memory()
        memory.locked = true
        let store = PairedComputerStore(backing: memory.backing)
        reply(200)
        do {
            _ = try await store.pair(invitation(), through: client())
            XCTFail("paired with nowhere to keep it")
        } catch { XCTAssertEqual(error as? PairedComputerStore.StoreError, .locked) }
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
