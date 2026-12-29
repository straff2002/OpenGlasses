import XCTest
@testable import OpenGlasses

/// Questions an agent on a paired computer waits on (Plan IC): asked once the wearer can hear them, and the
/// wearer's words sent back. The answers here are the ones `Tools/avenkin-desk/ask.go` gives.
@MainActor
final class ComputerQuestionsTests: XCTestCase {

    /// Lists questions with the messages, as the program does, until each is answered.
    private final class Desk: ComputerClient, @unchecked Sendable {
        var open: [(id: String, from: String, text: String, age: Double)] = []
        var given: [String] = []
        var unreachable = 0
        var waits = true

        func hello(_ computer: PairedComputer) async throws -> String { computer.hosts[0] }
        func send(_ picture: OutgoingPicture, to computer: PairedComputer) async throws -> String { computer.hosts[0] }
        func call(_ call: ComputerCall, on computer: PairedComputer) async throws -> ComputerAnswer {
            func answer(_ status: Int, _ object: Any) throws -> ComputerAnswer {
                ComputerAnswer(host: computer.hosts[0], status: status, body: try JSONSerialization.data(withJSONObject: object))
            }
            if call.method == "GET", call.path == "/v1/messages" {
                let listing: [[String: Any]] = open.map { ["id": $0.id, "from": $0.from, "text": $0.text, "ageSeconds": $0.age] }
                return try answer(200, ["ok": true, "messages": [], "questions": listing])
            }
            guard call.method == "POST", let id = open.first(where: { call.path == "/v1/questions/\($0.id)/answer" })?.id else {
                return try answer(404, ["error": "no_question"])
            }
            if unreachable > 0 { unreachable -= 1; throw ComputerClientError.unreachable }
            guard waits else { return try answer(404, ["error": "no_question"]) }
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: call.body ?? Data()) as? [String: Any])
            given.append(body["declined"] as? Bool == true ? "\(id) declined" : "\(id) \(body["text"] as? String ?? "?")")
            open.removeAll { $0.id == id }
            return try answer(200, ["ok": true])
        }
    }

    private final class Moment: AgentRelayEnvironment {
        var agentModeOn = true, medicalMode = false, relayHost = "", testRelayOn = false, switchedOn = true
        var glassesWorn: Bool? = true
        var canSpeak = true, routeAllowsSpeech = true, inQuietHours = false, conversationBusy = false, audioSettling = false
        var phoneLocked = false, fieldAssistOn = false
        func subscription() async -> AgentRelaySubscription { .none }
    }

    private final class Wearer: AgentRelayActions, ComputerQuestionAsking {
        var spoken: [String] = [], shown: [String] = [], posted: [String] = []
        var asked: [ComputerQuestionPrompt] = [], withdrawn: [String] = []
        var outcomes: [ComputerQuestionOutcome] = []
        /// Runs while the question is open.
        var meanwhile: (@MainActor () async -> Void)?

        func ask(_ prompt: ComputerQuestionPrompt) async -> ComputerQuestionOutcome {
            asked.append(prompt)
            let work = meanwhile
            meanwhile = nil
            await work?()
            if withdrawn.contains(prompt.id) { return .withdrawn }
            return outcomes.isEmpty ? .unanswered : outcomes.removeFirst()
        }
        func withdrawQuestion(_ id: String) { withdrawn.append(id) }

        func say(_ line: String) async -> AgentSpokenResult { spoken.append(line); return .said }
        func list(_ line: String) async {}
        func postMessage(_ text: String, from addressName: String) { posted.append("\(addressName) | \(text)") }
        func showInConversation(_ text: String, from addressName: String) { shown.append("\(addressName) | \(text)") }
        func addNote(_ text: String, from addressName: String) async -> Bool { XCTFail("a question was acted on"); return false }
        func setReminder(_ text: String, when: Date, from addressName: String) async -> Bool { XCTFail("a question was acted on"); return false }
        func askByVoice(_ ask: AgentRelayAsk) async -> AgentVoiceAnswer { .notAsked }
        func withdrawVoiceAsk(_ id: String) {}
        func postApproval(_ ask: AgentRelayAsk) async -> Bool { false }
        func withdrawApproval(_ id: String) {}
    }

    private final class Memory { var data: Data? }

    private let desk = Desk(), moment = Moment(), wearer = Wearer()
    private var isOn = true, inFront = false
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: PairedComputerStore!
    private var messages: ComputerMessages!
    private var questions: ComputerQuestions!
    private var mac: UUID!

    override func setUp() async throws {
        let memory = Memory()
        store = PairedComputerStore(backing: .init(read: { memory.data }, write: { memory.data = $0 }, delete: { memory.data = nil }))
        let computer = PairedComputer(id: UUID(), name: "Studio Mac", hosts: ["192.168.1.20:8791"], fingerprint: "f", key: "k")
        try store.add(computer)
        mac = computer.id
        messages = ComputerMessages(store: store, client: desk, environment: moment, actions: wearer,
                                    isOn: { [unowned self] in isOn }, mayFetch: { true }, now: { [unowned self] in time })
        questions = ComputerQuestions(store: store, client: desk, environment: moment, actions: wearer, asking: wearer,
                                      isOn: { [unowned self] in isOn }, isInFront: { [unowned self] in inFront },
                                      pause: { _ in }, now: { [unowned self] in time })
        messages.questions = questions
    }

    private func wait(_ id: String, _ text: String = "Which branch?", from agent: String = "Claude Code", age: Double = 2) {
        desk.open.append((id, agent, text, age))
    }

    private func later(_ seconds: TimeInterval = ComputerMessages.interval) async {
        time += seconds
        await messages.check()
    }

    func testAQuestionIsSaidAndTheAnswerGoesBack() async {
        wait("q1")
        wearer.outcomes = [.answered(" The main one ")]
        await messages.check()
        XCTAssertEqual(wearer.asked, [ComputerQuestionPrompt(
            id: "q1", computer: mac, asker: "Claude Code on Studio Mac", text: "Which branch?",
            line: "Claude Code on Studio Mac asks: Which branch?", aloud: true)])
        XCTAssertEqual(desk.given, ["q1 The main one"])
        XCTAssertEqual(wearer.spoken, ["Sent to Claude Code: The main one"])
        XCTAssertEqual(wearer.shown, ["Claude Code on Studio Mac | Which branch?",
                                      "Claude Code on Studio Mac | Sent to Claude Code: The main one"])
        await later()
        XCTAssertEqual(wearer.asked.count, 1)
    }

    func testTheOldestIsAskedFirstAndTheNextFollows() async {
        wait("q2", "Second?", age: 1)
        wait("q1", "First?", age: 60)
        wearer.outcomes = [.answered("One"), .declined]
        await messages.check()
        XCTAssertEqual(wearer.asked.map(\.text), ["First?", "Second?"])
        XCTAssertEqual(desk.given, ["q1 One", "q2 declined"])
        XCTAssertEqual(wearer.spoken.count, 1, "nothing is said about a question the wearer skipped")
    }

    func testItWaitsForAPauseHoweverLong() async {
        moment.conversationBusy = true
        wait("q1")
        await messages.check()
        await later(20 * 60)
        XCTAssertTrue(wearer.asked.isEmpty && wearer.posted.isEmpty)
        moment.conversationBusy = false
        await questions.deliver()
        XCTAssertEqual(wearer.asked.count, 1)
    }

    func testAnUnansweredQuestionIsLeftAsANotificationAndAskedAgainWhenTheAppOpens() async {
        wait("q1")
        await messages.check()
        await later()
        XCTAssertEqual(wearer.asked.count, 1, "not over and over")
        XCTAssertEqual(wearer.posted, ["Claude Code on Studio Mac | Which branch?"])
        inFront = true
        messages.startOver()
        wearer.outcomes = [.answered("Main")]
        await messages.check()
        XCTAssertEqual(wearer.asked.count, 2)
        XCTAssertEqual(desk.given, ["q1 Main"])
        XCTAssertEqual(wearer.shown.filter { $0.hasSuffix("Which branch?") }.count, 1)
    }

    func testWithTheGlassesOffItIsShownAndNotSaid() async {
        moment.glassesWorn = false
        inFront = true
        wait("q1")
        wearer.outcomes = [.answered("Main")]
        await messages.check()
        XCTAssertEqual(wearer.asked.map(\.aloud), [false])
        XCTAssertEqual(desk.given, ["q1 Main"])
        XCTAssertTrue(wearer.spoken.isEmpty)
    }

    func testAwayFromTheAppItIsANotificationExceptInQuietHours() async {
        moment.glassesWorn = false
        wait("q1")
        await messages.check()
        moment.inQuietHours = true
        wait("q2", "And this?")
        await later()
        XCTAssertTrue(wearer.asked.isEmpty)
        XCTAssertEqual(wearer.posted, ["Claude Code on Studio Mac | Which branch?"])
        XCTAssertEqual(wearer.shown.count, 2)
    }

    func testAQuestionTheAgentStoppedWaitingForIsTakenBack() async {
        wait("q1")
        wearer.outcomes = [.answered("Main")]
        wearer.meanwhile = { [unowned self] in
            desk.open = []
            await later()
        }
        await messages.check()
        XCTAssertEqual(wearer.withdrawn, ["q1"])
        XCTAssertTrue(desk.given.isEmpty && wearer.spoken.isEmpty)
    }

    func testAfterAnAnswerTheNextQuestionIsFetchedSooner() async {
        questions.answered = { [unowned self] in messages.expectMore() }
        wait("q1")
        wearer.outcomes = [.answered("Main"), .answered("Yes")]
        await messages.check()
        wait("q2", "Ship it?")
        await later(ComputerMessages.quickInterval)
        XCTAssertEqual(desk.given, ["q1 Main", "q2 Yes"])
        time += ComputerMessages.quickFor + 1   // lets the quick checks end
    }

    func testAnAnswerThatCannotBeSentIsSaidSo() async {
        wait("q1")
        desk.unreachable = 1
        wearer.outcomes = [.answered("Main")]
        await messages.check()
        XCTAssertEqual(desk.given, ["q1 Main"], "tried again")

        wait("q2")
        desk.unreachable = 3
        wearer.outcomes = [.answered("Main")]
        await later()
        XCTAssertEqual(wearer.spoken.last, "I couldn't reach Studio Mac, so your answer wasn't sent.")

        messages.startOver()
        desk.waits = false
        wearer.outcomes = [.answered("Main")]
        await messages.check()
        XCTAssertEqual(wearer.spoken.last, "Claude Code stopped waiting, so your answer wasn't sent.")
        XCTAssertEqual(desk.given.count, 1)
    }

    func testNothingIsAskedWhenOffOrRemovedOrAnotherQuestionIsOpen() async throws {
        moment.conversationBusy = true
        wait("q1")
        await messages.check()
        moment.conversationBusy = false
        isOn = false
        await questions.deliver()
        XCTAssertTrue(wearer.asked.isEmpty)

        isOn = true
        wearer.outcomes = [.notAsked]
        await later()
        XCTAssertEqual(wearer.asked.count, 1)
        XCTAssertTrue(wearer.posted.isEmpty)
        try store.remove(mac)
        await questions.deliver()
        XCTAssertEqual(wearer.asked.count, 1)
    }

    func testWhatCannotBeAskedIsLeftOut() throws {
        let entries: [[String: Any]] = [
            ["id": "ok1", "from": "Codex\n", "text": "Go\u{202E}?", "ageSeconds": -5],
            ["id": "ok2", "from": "", "text": String(repeating: "a", count: 500), "ageSeconds": 1],
            ["id": "not/ok", "from": "Codex", "text": "x", "ageSeconds": 1],
            ["id": "ok3", "from": "Codex", "text": " \n ", "ageSeconds": 1],
        ]
        let read = ComputerQuestion.read(try JSONSerialization.data(withJSONObject: ["messages": [], "questions": entries]), now: time)
        XCTAssertEqual(read.map(\.id), ["ok1", "ok2"])
        XCTAssertEqual(read[0], ComputerQuestion(id: "ok1", agent: "Codex", text: "Go?", createdAt: time))
        XCTAssertEqual(read[1].agent, "An agent")
        XCTAssertEqual(read[1].text.count, ComputerQuestion.maxCharacters)
        XCTAssertTrue(ComputerQuestion.read(Data(#"{"messages":[]}"#.utf8), now: time).isEmpty)
    }

    // MARK: - The card and the spoken answer

    private func open(_ coordinator: ToolConfirmationCoordinator, aloud: Bool = true) async -> Task<TextAnswerOutcome, Never> {
        let asked = Task {
            await coordinator.requestAnswer(toolName: "t", text: "Ship it?", line: "Codex asks: Ship it?",
                                            source: .codingAgent, aloud: aloud)
        }
        while coordinator.pending == nil { await Task.yield() }
        return asked
    }

    func testWordsAnswerOnlyWhileTheMicrophoneIsOpenForThem() async {
        let coordinator = ToolConfirmationCoordinator()
        var said: [String] = []
        coordinator.onSpeakPrompt = { said.append($0) }
        var asked = await open(coordinator)
        XCTAssertEqual(said, ["Codex asks: Ship it?"])
        XCTAssertFalse(coordinator.resolveByVoice("What's the time?"), "the microphone isn't open for it")
        coordinator.takeSpokenWords()
        coordinator.stopTakingSpokenWords()
        XCTAssertFalse(coordinator.resolveByVoice("Yes"))
        coordinator.takeSpokenWords()
        XCTAssertTrue(coordinator.resolveByVoice("No"), "a no is an answer")
        var outcome = await asked.value
        XCTAssertEqual(outcome, .answered("No"))

        asked = await open(coordinator, aloud: false)
        XCTAssertEqual(said.count, 1)
        XCTAssertFalse(coordinator.resolveByVoice("Yes"), "left over from the last question")
        coordinator.takeSpokenWords()
        XCTAssertTrue(coordinator.resolveByVoice("Skip it."))
        outcome = await asked.value
        XCTAssertEqual(outcome, .declined)
    }

    func testWordsNeverAnswerAnotherKindOfCard() async {
        let coordinator = ToolConfirmationCoordinator()
        let asked = Task { await coordinator.requestConfirmation(toolName: "t", summary: "Delete it") }
        while coordinator.pending == nil { await Task.yield() }
        coordinator.takeSpokenWords()
        XCTAssertFalse(coordinator.resolveByVoice("the main one"))
        XCTAssertNotNil(coordinator.pending)
        coordinator.resolve(false)
        let outcome = await asked.value
        XCTAssertEqual(outcome, .declined)
    }
}
