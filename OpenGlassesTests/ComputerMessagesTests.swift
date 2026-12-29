import XCTest
@testable import OpenGlasses

/// Messages left with `avenkin-desk tell` (Plan IC P5): collected from the paired computer, said under the
/// rules an agent's message follows, and let go there only once they were said or listed.
/// The answers here are the ones `Tools/avenkin-desk/messages.go` gives.
@MainActor
final class ComputerMessagesTests: XCTestCase {

    /// Keeps messages as the program does, until it is told they were received.
    private final class Desk: ComputerClient, @unchecked Sendable {
        var waiting: [(id: String, text: String, age: Double)] = []
        var asked = 0
        var status = 200
        var takesReceipts = true
        /// Set, it answers a waiting request as soon as this moves on, as `hold.go` does.
        var change: Int?
        var runs: [[String: Any]] = []
        private(set) var waited: [String] = []
        /// Runs once, between the program's answer and the phone reading it.
        var beforeNextAnswer: (@MainActor () async -> Void)?

        func hello(_ computer: PairedComputer) async throws -> String { computer.hosts[0] }
        func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String { computer.hosts[0] }
        func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer {
            func answer(_ status: Int, _ object: Any) throws -> ComputerAnswer {
                ComputerAnswer(host: computer.hosts[0], status: status, body: try JSONSerialization.data(withJSONObject: object))
            }
            switch (call.method, call.path) {
            case ("GET", "/v1/messages"):
                asked += 1
                if let since = call.since {
                    waited.append(since.name)
                    while let change, "c-\(change)" == since.name { try await Task.sleep(for: .milliseconds(5)) }
                    if change == nil { throw ComputerClientError.unreachable }
                }
                let listing: [[String: Any]] = waiting.map { ["id": $0.id, "text": $0.text, "ageSeconds": $0.age] }
                let work = beforeNextAnswer
                beforeNextAnswer = nil
                await work?()
                var body: [String: Any] = ["ok": true, "messages": listing, "runs": runs]
                if let change { body["change"] = "c-\(change)" }
                return try answer(status, body)
            case ("POST", "/v1/messages/received"):
                guard takesReceipts else { throw ComputerClientError.unreachable }
                let body = try JSONSerialization.jsonObject(with: call.body ?? Data()) as? [String: [String]]
                waiting.removeAll { body?["ids"]?.contains($0.id) == true }
                return try answer(200, ["ok": true])
            default:
                return try answer(404, [String: String]())
            }
        }
    }

    private final class Moment: AgentRelayEnvironment {
        var agentModeOn = true, medicalMode = false, relayHost = "", testRelayOn = false, switchedOn = true
        var glassesWorn: Bool? = true
        var canSpeak = true, routeAllowsSpeech = true, inQuietHours = false, conversationBusy = false, audioSettling = false
        var phoneLocked = false, fieldAssistOn = false
        func subscription() async -> AgentRelaySubscription { .none }
    }

    private final class Ear: AgentRelayActions {
        var spoken: [String] = [], listed: [String] = [], shown: [String] = [], posted: [String] = []
        var result = AgentSpokenResult.said
        func say(_ line: String) async -> AgentSpokenResult { spoken.append(line); return result }
        func list(_ line: String) async { listed.append(line) }
        func postMessage(_ text: String, from addressName: String) { posted.append("\(addressName) | \(text)") }
        func showInConversation(_ text: String, from addressName: String) { shown.append("\(addressName) | \(text)") }
        func addNote(_ text: String, from addressName: String) async -> Bool { XCTFail("a message was acted on"); return false }
        func setReminder(_ text: String, when: Date, from addressName: String) async -> Bool { XCTFail("a message was acted on"); return false }
        func askByVoice(_ ask: AgentRelayAsk) async -> AgentVoiceAnswer { .notAsked }
        func withdrawVoiceAsk(_ id: String) {}
        func postApproval(_ ask: AgentRelayAsk) async -> Bool { false }
        func withdrawApproval(_ id: String) {}
    }

    private final class Memory { var data: Data? }

    private let desk = Desk(), moment = Moment(), ear = Ear(), memory = Memory()
    private var isOn = true, mayFetch = true
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: PairedComputerStore!
    private var messages: ComputerMessages!
    private var mac: UUID!

    override func setUp() async throws {
        launch()
        let computer = PairedComputer(id: UUID(), name: "Studio Mac", hosts: ["192.168.1.20:8791"], fingerprint: "f", key: "k")
        try store.add(computer)
        mac = computer.id
    }

    private func launch() {
        let memory = memory
        store = PairedComputerStore(backing: .init(read: { memory.data }, write: { memory.data = $0 }, delete: { memory.data = nil }))
        messages = ComputerMessages(store: store, client: desk, environment: moment, actions: ear,
                                    isOn: { [unowned self] in isOn }, mayFetch: { [unowned self] in mayFetch },
                                    now: { [unowned self] in time })
    }

    private func leave(_ id: String, _ text: String = "The build finished", age: Double = 3) { desk.waiting.append((id, text, age)) }

    /// The next turn, a timer's worth later.
    private func later(_ seconds: TimeInterval = ComputerMessages.interval) async {
        time += seconds
        await messages.check()
    }

    // MARK: - Saying them

    func testAMessageIsSaidOnceUnderTheComputersNameAndLetGo() async {
        leave("a1")
        await messages.check()
        XCTAssertEqual(ear.spoken, ["From Studio Mac: The build finished"])
        XCTAssertEqual(ear.shown, ["Studio Mac | The build finished"])
        XCTAssertTrue(ear.listed.isEmpty)
        XCTAssertTrue(desk.waiting.isEmpty)
        await later()
        XCTAssertEqual(ear.spoken.count, 1)
    }

    func testOldestFirstAndAnOldOneSaysItsAge() async {
        leave("a2", "Second")
        leave("a1", "First", age: 2 * 60 * 60)
        await messages.check()
        XCTAssertEqual(ear.spoken.count, 2)
        XCTAssertTrue(ear.spoken[0].hasPrefix("From Studio Mac, ") && ear.spoken[0].hasSuffix(": First"), ear.spoken[0])
        XCTAssertTrue(ear.spoken[0].contains("2"), ear.spoken[0])
        XCTAssertEqual(ear.spoken[1], "From Studio Mac: Second")
    }

    func testAMessageWaitsForAPauseAndStaysOnTheComputerUntilThen() async {
        moment.conversationBusy = true
        leave("a1")
        await messages.check()
        XCTAssertTrue(ear.spoken.isEmpty && ear.listed.isEmpty)
        XCTAssertEqual(desk.waiting.count, 1, "closing the app now must not lose it")
        moment.conversationBusy = false
        await messages.deliver()
        XCTAssertEqual(ear.spoken.count, 1)
        XCTAssertTrue(desk.waiting.isEmpty)
    }

    func testNothingIsSaidInQuietHoursOrIntoGlassesThatAreOff() async {
        for change in [{ self.moment.inQuietHours = true }, { self.moment.inQuietHours = false; self.moment.glassesWorn = false },
                       { self.moment.glassesWorn = true; self.moment.canSpeak = false }] {
            change()
            leave("a\(ear.listed.count)")
            await later()
        }
        XCTAssertTrue(ear.spoken.isEmpty)
        XCTAssertEqual(ear.listed.count, 3)
        XCTAssertEqual(ear.shown.count, 3)
        XCTAssertTrue(desk.waiting.isEmpty)
    }

    func testAMessageCutShortIsListedWholeAndNotSaidAgain() async {
        ear.result = .cutShort
        leave("a1")
        await messages.check()
        await later()
        XCTAssertEqual(ear.spoken.count, 1)
        XCTAssertEqual(ear.listed, ["From Studio Mac: The build finished"])
    }

    func testItWaitsWhileTheAudioIsBeingSetUp() async {
        moment.audioSettling = true
        leave("a1")
        await messages.check()
        XCTAssertTrue(ear.spoken.isEmpty)
        moment.audioSettling = false
        await later()
        XCTAssertEqual(ear.spoken.count, 1)
    }

    func testAMessageThatWouldComeOutOfThePhoneIsANotification() async {
        moment.routeAllowsSpeech = false
        moment.audioSettling = true
        leave("a1")
        await messages.check()
        XCTAssertTrue(ear.posted.isEmpty && ear.listed.isEmpty, "the sound may still be on its way to the glasses")
        moment.audioSettling = false
        await later()
        XCTAssertEqual(ear.posted, ["Studio Mac | The build finished"])
        XCTAssertEqual(ear.listed, ["From Studio Mac: The build finished"])
        XCTAssertTrue(desk.waiting.isEmpty)
        moment.routeAllowsSpeech = true
        await later()
        XCTAssertTrue(ear.spoken.isEmpty, "not said later")
        XCTAssertEqual(ear.posted.count, 1)
    }

    // MARK: - Never twice

    func testAMessageTheComputerWasNotToldAboutIsNotSaidAgainEvenAfterARelaunch() async {
        desk.takesReceipts = false
        leave("a1")
        await messages.check()
        await later()
        XCTAssertEqual(ear.spoken.count, 1)
        launch()
        desk.takesReceipts = true
        await messages.check()
        XCTAssertEqual(ear.spoken.count, 1)
        XCTAssertTrue(desk.waiting.isEmpty, "it was told this time")
        XCTAssertNil(store.computer(mac)?.unconfirmedMessages)
    }

    func testPairingAgainRepeatsNothing() async throws {
        desk.takesReceipts = false
        leave("a1")
        await messages.check()
        try store.add(PairedComputer(id: UUID(), name: "Studio Mac", hosts: ["192.168.1.21:8791"], fingerprint: "f", key: "new"))
        await messages.check()
        XCTAssertEqual(ear.spoken.count, 1)
    }

    func testAnAnswerAlreadyOnItsWayRepeatsNothing() async {
        moment.conversationBusy = true
        leave("a1")
        await messages.check()
        moment.conversationBusy = false
        desk.beforeNextAnswer = { [messages] in await messages?.deliver() }
        await later()
        XCTAssertEqual(ear.spoken.count, 1)
    }

    // MARK: - When it asks

    func testNothingIsAskedWhenOffOrOutOfUse() async {
        leave("a1")
        isOn = false
        await messages.check()
        isOn = true
        mayFetch = false
        await messages.check()
        XCTAssertEqual(desk.asked, 0)
        mayFetch = true
        await messages.check()
        XCTAssertEqual(desk.asked, 1)
    }

    func testSwitchingOffOrRemovingTheComputerDropsWhatWasWaiting() async throws {
        moment.conversationBusy = true
        leave("a1")
        await messages.check()
        moment.conversationBusy = false
        isOn = false
        await messages.deliver()
        isOn = true
        await messages.deliver()
        XCTAssertTrue(ear.spoken.isEmpty)

        moment.conversationBusy = true
        await later()
        try store.remove(mac)
        moment.conversationBusy = false
        await messages.deliver()
        XCTAssertTrue(ear.spoken.isEmpty && ear.listed.isEmpty)
    }

    func testAComputerThatDoesNotAnswerIsAskedLessOften() async {
        desk.status = 404
        for _ in 0..<40 { await later() }
        XCTAssertLessThan(desk.asked, 10, "twenty minutes of asking every half minute would be 40")
        let asked = desk.asked
        messages.startOver()
        desk.status = 200
        leave("a1")
        await messages.check()
        XCTAssertEqual(desk.asked, asked + 1)
        XCTAssertEqual(ear.spoken.count, 1)
        await later()
        XCTAssertEqual(desk.asked, asked + 2, "back to every half minute")
    }

    // MARK: - Reading the list

    func testWhatCannotBeSaidIsLeftOut() throws {
        let long = String(repeating: "a", count: 400)
        let entries: [[String: Any]] = [
            ["id": "ok1", "text": "Done\u{202E}\u{0007}", "ageSeconds": -5],
            ["id": "ok2", "text": long, "ageSeconds": 1e12],
            ["id": "no words", "text": "x", "ageSeconds": 1],
            ["id": "ok3", "text": " \n ", "ageSeconds": 1],
        ]
        let read = try XCTUnwrap(ComputerMessage.read(JSONSerialization.data(withJSONObject: ["messages": entries]), now: time))
        XCTAssertEqual(read.map(\.id), ["ok1", "ok2"])
        XCTAssertEqual(read[0], ComputerMessage(id: "ok1", text: "Done", createdAt: time))
        XCTAssertEqual(read[1].text.count, ComputerMessage.maxCharacters)
        XCTAssertEqual(read[1].createdAt, time.addingTimeInterval(-ComputerMessage.lifetime))
        XCTAssertNil(ComputerMessage.read(Data("404 page not found".utf8), now: time))
    }

    // MARK: - Without waiting for a turn (Plan IC P7)

    private func until(_ done: () -> Bool, _ line: UInt = #line) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), line: line)
    }

    func testAMessageLeftWhileARequestIsOpenIsSaidAtOnce() async throws {
        desk.change = 1
        await messages.check()
        try await until { desk.waited == ["c-1"] }
        // The timer's turns ask nothing more: one request is already open.
        await later()
        XCTAssertEqual(desk.asked, 2)
        leave("a1")
        desk.change = 2
        try await until { !ear.spoken.isEmpty }
        XCTAssertEqual(ear.spoken, ["From Studio Mac: The build finished"])
        try await until { desk.waited == ["c-1", "c-2"] }
        mayFetch = false
        desk.change = 3
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(desk.waited.count, 2, "asked while out of use")
        mayFetch = true
        await later()
        try await until { desk.waited.count == 3 }
        messages.startOver()
    }

    func testComingForwardOpensAnotherAndAProgramThatStopsIsAskedAtTheNextTurn() async throws {
        desk.change = 1
        await messages.check()
        try await until { desk.waited.count == 1 }
        messages.startOver()
        await messages.check()
        try await until { desk.waited.count == 2 }
        desk.change = nil
        try await Task.sleep(for: .milliseconds(100))
        let asked = desk.asked
        await later()
        XCTAssertEqual(desk.asked, asked + 1)
    }

    func testQuestionsWithCheckInsAreHandedOverToBeFollowed() async throws {
        var taken: [ComputerRun] = []
        messages.takeUp = { run, computer in
            XCTAssertEqual(computer.name, "Studio Mac")
            taken.append(run)
        }
        desk.runs = [["id": "r1", "session": "app", "text": "Fix the tests\u{202E}", "checkInMinutes": 30, "ageSeconds": 60],
                     ["id": "../x", "session": "app", "text": "x", "ageSeconds": 0]]
        await messages.check()
        XCTAssertEqual(taken, [ComputerRun(id: "r1", session: "app", question: "Fix the tests", startedAt: time.addingTimeInterval(-60))])
    }

    func testTheNetworkListKeepsOnlyTheLatestCheck() async throws {
        MedicalEgressGuard.currentMode = { .off }
        defer { MedicalEgressGuard.currentMode = { MedicalEgressGuard.Mode(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly) } }
        let configuration = HTTPComputerClient.privateConfiguration()
        configuration.protocolClasses = [AgentRelayStubProtocol.self]
        AgentRelayStubProtocol.answer(.response(status: 200, headers: [:], body: Data("{}".utf8)))
        let client = HTTPComputerClient(configuration: configuration)
        let computer = PairedComputer(id: UUID(), name: "Mac", hosts: ["10.9.8.7:8791"], fingerprint: "f", key: "k")
        for _ in 0..<3 {
            _ = try await client.call(ComputerCall(method: "GET", path: "/v1/messages", isRoutine: true), on: computer)
            _ = try await client.call(ComputerCall(method: "GET", path: "/v1/sessions"), on: computer)
        }
        let listed = NetworkMonitorService.shared.entries.filter { $0.host == "10.9.8.7" }
        XCTAssertEqual(listed.filter { $0.path == "/v1/messages" }.count, 1)
        XCTAssertEqual(listed.filter { $0.path == "/v1/sessions" }.count, 3)
    }
}
