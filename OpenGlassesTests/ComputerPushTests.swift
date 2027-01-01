import XCTest
@testable import OpenGlasses

/// Notifications from a paired computer (Plan IC P8): the address at the push service, what the computer is
/// given, and when both are taken back. The wire is the one `push/` in the connector and `notify.go` in
/// avenkin-desk speak.
@MainActor
final class ComputerPushTests: XCTestCase {

    private final class Desk: ComputerClient, @unchecked Sendable {
        var calls: [ComputerCall] = []
        var status: Int? = 200

        func hello(_ computer: PairedComputer) async throws -> String { computer.hosts[0] }
        func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String { computer.hosts[0] }
        @MainActor func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer {
            calls.append(call)
            guard let status else { throw ComputerClientError.unreachable }
            return ComputerAnswer(host: computer.hosts[0], status: status, body: Data(#"{"ok":true}"#.utf8))
        }
        var methods: [String] { calls.map(\.method) }
    }

    private final class Service: ComputerPushClient, @unchecked Sendable {
        var made: [(token: String, sandbox: Bool)] = [], updated: [String] = [], removed: [String] = []
        var isReachable = true, hasAddress = true

        @MainActor func make(token: String, sandbox: Bool) async throws -> ComputerPushKeys {
            guard isReachable else { throw ComputerPushError() }
            made.append((token, sandbox))
            return ComputerPushKeys(id: "id\(made.count)", send: "send\(made.count)", owner: "owner\(made.count)")
        }
        @MainActor func update(id: String, owner: String, token: String, sandbox: Bool) async throws -> Bool {
            guard isReachable else { throw ComputerPushError() }
            updated.append(id + owner + token)
            return hasAddress
        }
        @MainActor func remove(id: String, owner: String) async throws {
            guard isReachable else { throw ComputerPushError() }
            removed.append(id + owner)
        }
    }

    private let desk = Desk(), service = Service()
    private var kept = ComputerPushShelf(), isLocked = false
    private var isOn = true, isAllowed = true, asked = 0, registered = 0, unregistered = 0
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var spells: QuietSpells?
    private lazy var store = PairedComputerStore(backing: .init(read: { nil }, write: { _ in }, delete: {}))
    private lazy var push = makePush()

    /// Another one is the app started again.
    private func makePush() -> ComputerPush {
        ComputerPush(store: store, computers: desk, service: service,
                     shelf: .init(read: { [unowned self] in
                         if isLocked { throw ComputerPushShelf.StoreError.keychain }
                         return kept
                     }, write: { [unowned self] in kept = $0 }),
                     system: .init(isAllowed: { [unowned self] in isAllowed }, ask: { [unowned self] in asked += 1; return isAllowed },
                                   register: { [unowned self] in registered += 1 }, unregister: { [unowned self] in unregistered += 1 }),
                     sandbox: true, isOn: { [unowned self] in isOn }, quiet: { (22 * 60, 7 * 60) },
                     quietSpells: { [unowned self] in spells }, now: { [unowned self] in time })
    }

    private let mac = PairedComputer(id: UUID(), name: "Studio Mac", hosts: ["192.168.1.20:8791"], fingerprint: "f", key: "k")

    /// Apple's token arrives as it does on a phone: after being asked for, through the app delegate.
    private func arrive(_ bytes: [UInt8] = [0x0a, 0xff]) async { await push.received(token: Data(bytes)) }

    func testAnAddressIsMadeAndTheComputerGetsOnlyTheSendKey() async throws {
        try store.add(mac)
        await push.sync()
        XCTAssertEqual(registered, 1)
        XCTAssertTrue(service.made.isEmpty, "there is no token yet")

        await arrive()
        XCTAssertEqual(service.made.map(\.token), ["0aff"])
        XCTAssertEqual(service.made.map(\.sandbox), [true])
        XCTAssertEqual(desk.methods, ["DELETE", "PUT"], "whether it can take an address is asked before one is made")
        XCTAssertEqual(Set(desk.calls.map(\.path)), ["/v1/push"])
        let given = try JSONSerialization.jsonObject(with: XCTUnwrap(desk.calls.last?.body)) as? [String: String]
        XCTAssertEqual(given, ["id": "id1", "key": "send1"])
        XCTAssertEqual(kept.addresses.map(\.owner), ["owner1"])
        XCTAssertEqual([kept.quietStart, kept.quietEnd], [22 * 60, 7 * 60])

        await push.sync()
        XCTAssertEqual(service.made.count, 1)
        XCTAssertEqual(desk.methods, ["DELETE", "PUT"], "given once for each launch")
        XCTAssertTrue(service.updated.isEmpty)
    }

    func testNothingIsMadeForAComputerThatIsAwayOrTooOld() async throws {
        try store.add(mac)
        for status in [nil, 404, 405] as [Int?] {
            desk.status = status
            await arrive()
            XCTAssertTrue(service.made.isEmpty)
            XCTAssertTrue(kept.addresses.isEmpty)
        }
        desk.status = 200
        await push.sync()
        XCTAssertEqual(service.made.count, 1, "it is back, or was updated")
    }

    func testTheTokenIsRenewedWhenItChangesAndOnceAWeek() async throws {
        try store.add(mac)
        await arrive()
        await arrive([0x0b])
        XCTAssertEqual(service.updated, ["id1owner10b"])
        time += ComputerPush.renewEach + 1
        await push.sync()
        XCTAssertEqual(service.updated.count, 2)

        service.hasAddress = false
        time += ComputerPush.renewEach + 1
        await push.sync()
        XCTAssertEqual(kept.addresses.map(\.id), ["id2"], "one the service forgot is made again")
        XCTAssertEqual(desk.methods.last, "PUT")
    }

    func testTurningItOffTakesTheAddressBackEverywhere() async throws {
        try store.add(mac)
        await arrive()
        isOn = false
        await push.sync()
        XCTAssertEqual(service.removed, ["id1owner1"])
        XCTAssertEqual(desk.methods.last, "DELETE")
        XCTAssertEqual(unregistered, 1)
        XCTAssertEqual(kept, ComputerPushShelf())
        await push.sync()
        XCTAssertEqual(unregistered, 1)

        isOn = true
        let before = registered
        await push.sync()
        XCTAssertEqual(registered, before + 1, "Apple was told to stop, so it has to be asked again")
        XCTAssertEqual(service.made.count, 1)
        await arrive([0x0c])
        XCTAssertEqual(service.made.map(\.token), ["0aff", "0c"])
    }

    func testAnAddressTheServiceDroppedIsFoundOutWhenTheAppIsStartedAgain() async throws {
        try store.add(mac)
        await arrive()
        XCTAssertTrue(service.updated.isEmpty)
        service.hasAddress = false
        push = makePush()
        await arrive()
        XCTAssertEqual(service.updated.count, 1)
        XCTAssertEqual(kept.addresses.map(\.id), ["id2"])
        await push.sync()
        XCTAssertEqual(service.updated.count, 1, "once for each start")
    }

    func testARemovedComputersAddressGoesOnceTheServiceAnswers() async throws {
        try store.add(mac)
        await arrive()
        service.isReachable = false
        try store.remove(mac.id)
        await push.sync()
        XCTAssertTrue(kept.addresses.isEmpty)
        XCTAssertEqual(kept.leaving.map(\.id), ["id1"], "remembered until it is gone")
        XCTAssertEqual(desk.methods, ["DELETE", "PUT"], "the phone no longer knows how to reach it")

        service.isReachable = true
        await push.sync()
        XCTAssertEqual(service.removed, ["id1owner1"])
        XCTAssertEqual(kept, ComputerPushShelf())
    }

    func testIOSIsAskedOnlyWhenThePersonDidSomething() async throws {
        try store.add(mac)
        isAllowed = false
        await arrive()
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(push.isRefusedByPhone)
        XCTAssertTrue(service.made.isEmpty)
        isAllowed = true
        await push.askAndSync()
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(push.isRefusedByPhone)
        XCTAssertEqual(service.made.count, 1)
        isOn = false
        await push.askAndSync()
        XCTAssertEqual(asked, 1, "turning it off asks nothing")
    }

    func testALockedKeychainChangesNothing() async throws {
        try store.add(mac)
        isLocked = true
        await arrive()
        XCTAssertTrue(service.made.isEmpty, "an address that can't be kept could never be removed")
        XCTAssertTrue(desk.calls.isEmpty)
    }

    // MARK: - The service

    override func tearDown() async throws {
        MedicalEgressGuard.currentMode = { MedicalEgressGuard.Mode(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly) }
    }

    private func client(_ status: Int, _ body: String) -> HTTPComputerPushClient {
        AgentRelayStubProtocol.answer(.response(status: status, headers: [:], body: Data(body.utf8)))
        let configuration = HTTPAgentRelayClient.privateConfiguration()
        configuration.protocolClasses = [AgentRelayStubProtocol.self]
        return HTTPComputerPushClient(session: URLSession(configuration: configuration))
    }

    func testTheServiceIsToldTheTokenAndNothingElse() async throws {
        MedicalEgressGuard.currentMode = { .off }
        let (id, send, owner) = (String(repeating: "A", count: 22), String(repeating: "B", count: 42) + "A", String(repeating: "C", count: 42) + "A")
        let keys = try await client(201, "{\"id\":\"\(id)\",\"send\":\"\(send)\",\"owner\":\"\(owner)\"}").make(token: "0aff", sandbox: false)
        XCTAssertEqual(keys, ComputerPushKeys(id: id, send: send, owner: owner))
        let seen = try XCTUnwrap(AgentRelayStubProtocol.seen.first)
        XCTAssertEqual(seen.request.url?.absoluteString, "https://push.avenkin.com/v1/addresses")
        XCTAssertNil(seen.request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: seen.body) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["token", "sandbox"])

        for answer in ["{}", "{\"id\":\"../x\",\"send\":\"\(send)\",\"owner\":\"\(owner)\"}"] {
            do { _ = try await client(201, answer).make(token: "0aff", sandbox: false); XCTFail(answer) } catch {}
        }
        for (status, isThere) in [(200, true), (404, false), (401, false)] {
            let answered = try await client(status, "{}").update(id: id, owner: owner, token: "0b", sandbox: false)
            XCTAssertEqual(answered, isThere)
        }
        XCTAssertEqual(AgentRelayStubProtocol.seen.first?.request.value(forHTTPHeaderField: "Authorization"), "Bearer " + owner)
        do { _ = try await client(503, "{}").update(id: id, owner: owner, token: "0b", sandbox: false); XCTFail("not an answer") } catch {}
        try await client(404, "{}").remove(id: id, owner: owner)
    }

    func testMedicalLocalOnlyCallsNothing() async {
        let client = client(201, "{}")
        MedicalEgressGuard.currentMode = { .localOnly }
        do { _ = try await client.make(token: "0aff", sandbox: false); XCTFail("sent") } catch {}
        XCTAssertTrue(AgentRelayStubProtocol.seen.isEmpty)
        XCTAssertEqual(NetworkRoute.computerPush.dataClasses, [.credential, .deviceIdentifier])
        XCTAssertEqual(NetworkRoute.computerPush.endpointClass, .firstPartyCloud)
    }

    func testACopyFromXcodeIsToldApartByItsProfile() {
        func profile(_ value: String) -> Data {
            Data([0x30, 0x82, 0xff]) + Data("<key>aps-environment</key>\n\t\t<string>\(value)</string>".utf8) + Data([0xff, 0x00])
        }
        XCTAssertTrue(ComputerPush.usesAppleSandbox(profile: profile("development")))
        XCTAssertFalse(ComputerPush.usesAppleSandbox(profile: profile("production")))
        XCTAssertFalse(ComputerPush.usesAppleSandbox(profile: Data("no such key".utf8)))
        XCTAssertFalse(ComputerPush.usesAppleSandbox(profile: nil))
    }

    // MARK: - What a notification says

    func testTheWordsOfANotification() throws {
        let body = Data("""
        {"ok":true,"notices":[{"kind":"answer","from":"app","text":"All tests\\npass.\\u202e"},{"kind":"failed","from":"app","text":"The session closed."},
        {"kind":"approval","from":"app","text":"Run this command: go test"},{"kind":"message","text":" "}]}
        """.utf8)
        let notices = try XCTUnwrap(ComputerNotice.read(body))
        XCTAssertEqual(ComputerNotice.body(of: notices),
                       "All tests pass.\nIt didn't finish: The session closed.\nWaiting for your approval: Run this command: go test")
        XCTAssertEqual(ComputerNotice.session(of: notices), "app")

        let question = try XCTUnwrap(ComputerNotice.read(Data(#"{"notices":[{"kind":"question","from":"Codex","text":"Blue or green?"}]}"#.utf8)))
        XCTAssertEqual(ComputerNotice.body(of: question), "Codex asks: Blue or green?")
        XCTAssertNil(ComputerNotice.session(of: question), "it is named in the words already")

        XCTAssertNil(ComputerNotice.read(Data("no".utf8)))
        XCTAssertEqual(ComputerNotice.read(Data(#"{"notices":[]}"#.utf8)), [])
        let long = ComputerNotice(kind: "message", from: nil, text: String(repeating: "a", count: 5000))
        XCTAssertEqual(long.line.count, ComputerNotice.maxCharacters)
    }

    func testQuietHoursAcrossMidnight() {
        var shelf = ComputerPushShelf()
        XCTAssertFalse(shelf.isQuiet(minute: 0))
        (shelf.quietStart, shelf.quietEnd) = (22 * 60, 7 * 60)
        XCTAssertEqual([21 * 60 + 59, 22 * 60, 0, 6 * 60 + 59, 7 * 60].map { shelf.isQuiet(minute: $0) }, [false, true, true, true, false])
        (shelf.quietStart, shelf.quietEnd) = (13 * 60, 14 * 60)
        XCTAssertEqual([12 * 60, 13 * 60, 14 * 60].map { shelf.isQuiet(minute: $0) }, [false, true, false])
    }

    /// Someone asleep after a night shift is not woken at noon, and is heard at 23:00 on shift. Past the days
    /// worked out ahead, the usual hours are all there is to go by.
    func testQuietSpellsAreUsedInPlaceOfTheUsualHoursForAsLongAsTheyReach() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func at(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_800_057_600 + hours * 3_600) }
        var shelf = ComputerPushShelf()
        (shelf.quietStart, shelf.quietEnd) = (22 * 60, 7 * 60)
        XCTAssertEqual([12, 23].map { shelf.isQuiet(at: at($0), calendar: calendar) }, [false, true])
        shelf.quietSpells = QuietSpells(spells: [DateInterval(start: at(8), end: at(16))], until: at(24))
        XCTAssertEqual([7.9, 8, 12, 16, 23].map { shelf.isQuiet(at: at($0), calendar: calendar) },
                       [false, true, true, false, false])
        XCTAssertEqual([24, 31].map { shelf.isQuiet(at: at($0), calendar: calendar) }, [true, false])
    }

    func testTheShelfIsGivenTheSpellsAndLosesThemWithThePattern() async throws {
        spells = QuietSpells(spells: [DateInterval(start: time, duration: 60)], until: time + 600)
        try store.add(mac)
        await push.sync()
        await arrive()
        XCTAssertEqual(kept.quietSpells, spells)
        spells = nil
        await push.sync()
        XCTAssertNil(kept.quietSpells)
        XCTAssertEqual(kept.quietStart, 22 * 60)
    }

    /// A shelf kept by an earlier version has none.
    func testAShelfWithoutSpellsIsStillRead() throws {
        let data = try JSONEncoder().encode(ComputerPushShelf())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("quietSpells"))
        XCTAssertNil(try JSONDecoder().decode(ComputerPushShelf.self, from: data).quietSpells)
    }

    // MARK: - What has to agree in more than one place

    private func text(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path), encoding: .utf8)
    }

    func testTheAppMayReceiveNotificationsAndShipsTheExtension() throws {
        for path in ["OpenGlasses/OpenGlasses.entitlements", "Config/Entitlements/Personal/OpenGlasses.entitlements.example"] {
            XCTAssertTrue(try text(path).contains("<key>aps-environment</key>"), path)
        }
        let spec = try text("project.base.yml")
        XCTAssertTrue(spec.contains("aps-environment: development"))
        XCTAssertTrue(spec.contains("- target: OpenGlassesNotificationExtension"))
        XCTAssertTrue(try text("Scripts/setup-local-dev.sh").contains("Add :aps-environment string development"))
        XCTAssertTrue(try text("OpenGlassesNotificationExtension/Info.plist").contains("com.apple.usernotifications.service"))
    }

    /// iOS refuses a computer's own certificate at an address it doesn't count as local, whatever the app says of
    /// it, and since iOS 17 it doesn't count Tailscale's.
    func testTheAppAndTheExtensionMayReachAComputerOverTailscale() throws {
        for path in ["OpenGlasses/Info.plist", "OpenGlassesNotificationExtension/Info.plist"] {
            let plist = try PropertyListSerialization.propertyList(from: Data(try text(path).utf8), format: nil)
            let rules = try XCTUnwrap((plist as? [String: Any])?["NSAppTransportSecurity"] as? [String: Any], path)
            XCTAssertEqual(rules["NSAllowsLocalNetworking"] as? Bool, true, path)
            let range = (rules["NSExceptionDomains"] as? [String: Any])?["100.64.0.0/10"] as? [String: Any]
            XCTAssertEqual(range?["NSExceptionAllowsInsecureHTTPLoads"] as? Bool, true, path)
        }
    }

    /// The push service names these two; a phone without them shows the bare names.
    func testTheFixedNotificationHasItsWords() {
        for key in ["computer.push.title", "computer.push.body"] {
            XCTAssertNotEqual(Bundle.main.localizedString(forKey: key, value: nil, table: nil), key)
        }
    }

    func testTheKeychainItemIsReadBackAndEmptiedAway() throws {
        try ComputerPushShelf.deleteAll()
        defer { try? ComputerPushShelf.deleteAll() }
        var shelf = ComputerPushShelf()
        shelf.leaving = [.init(id: "i", owner: "o")]
        do { try shelf.write() } catch { throw XCTSkip("no shared Keychain in this test host") }
        XCTAssertEqual(try ComputerPushShelf.read(), shelf)
        try ComputerPushShelf().write()
        XCTAssertEqual(try ComputerPushShelf.read(), ComputerPushShelf())
    }
}
