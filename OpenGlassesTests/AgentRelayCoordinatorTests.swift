import XCTest
@testable import OpenGlasses

/// The coordinator end to end against `InMemoryAgentRelay` (Plan OB P2): an agent calls a tool, the
/// phone checks in, and what the wearer hears, is asked and is left with is checked.
@MainActor
final class AgentRelayCoordinatorTests: XCTestCase {

    private final class SharedTime: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.lock(); defer { lock.unlock() }; return date }
        func advance(_ seconds: TimeInterval) { lock.lock(); date += seconds; lock.unlock() }
    }

    private final class FakeClock: AgentRelayClock {
        let time: SharedTime
        var wakeAt: Date?
        private var perform: (@MainActor () async -> Void)?
        init(_ time: SharedTime) { self.time = time }
        var now: Date { time.now }
        func wake(at date: Date?, perform: @escaping @MainActor () async -> Void) {
            wakeAt = date
            self.perform = date == nil ? nil : perform
        }
        /// Moves time on, running every wake-up that falls due on the way.
        func advance(_ seconds: TimeInterval) async {
            let end = now + seconds
            while let next = wakeAt, next <= end, let perform {
                time.advance(max(0, next.timeIntervalSince(now)))
                wakeAt = nil
                await perform()
            }
            time.advance(end.timeIntervalSince(now))
        }
    }

    private final class FakeEnvironment: AgentRelayEnvironment {
        var agentModeOn = true
        var medicalMode = false
        var relayHost = "relay.example.test"
        var testRelayOn = false
        var switchedOn = true
        var glassesWorn: Bool? = true
        var canSpeak = true
        var inQuietHours = false
        var conversationBusy = false
        var phoneLocked = false
        var fieldAssistOn = false
        var facts = AgentRelaySubscription(
            store: .init(originalTransactionID: "1000", expiresAt: Date(timeIntervalSince1970: 1_900_000_000), revokedAt: nil),
            licence: nil, proof: .init(kind: .appStore, token: "signed"))
        func subscription() async -> AgentRelaySubscription { facts }
    }

    private final class FakeActions: AgentRelayActions {
        var spoken: [String] = [], listed: [String] = [], notes: [String] = [], reminders: [String] = []
        var asked: [AgentRelayAsk] = [], posted: [AgentRelayAsk] = [], withdrawn: [String] = [], withdrawnVoice: [String] = []
        var canBeHeard = true, notificationsOn = true, succeeds = true
        /// nil leaves the question open until `finishVoice`.
        var voiceAnswer: AgentVoiceAnswer?
        private var open: CheckedContinuation<AgentVoiceAnswer, Never>?

        func say(_ line: String) async -> Bool { if canBeHeard { spoken.append(line) }; return canBeHeard }
        func list(_ line: String) async { listed.append(line) }
        func addNote(_ text: String, from addressName: String) async -> Bool { notes.append("\(addressName): \(text)"); return succeeds }
        func setReminder(_ text: String, when: Date, from addressName: String) async -> Bool {
            reminders.append("\(addressName): \(text)"); return succeeds
        }
        func askByVoice(_ ask: AgentRelayAsk) async -> AgentVoiceAnswer {
            asked.append(ask)
            if let voiceAnswer { return voiceAnswer }
            return await withCheckedContinuation { open = $0 }
        }
        func finishVoice(_ answer: AgentVoiceAnswer) { open?.resume(returning: answer); open = nil }
        func withdrawVoiceAsk(_ id: String) { withdrawnVoice.append(id); finishVoice(.withdrawn) }
        func postApproval(_ ask: AgentRelayAsk) async -> Bool { if notificationsOn { posted.append(ask) }; return notificationsOn }
        func withdrawApproval(_ id: String) { withdrawn.append(id) }
    }

    /// Records what the phone sends, on the way to the in-memory relay.
    private actor Recorder: AgentRelayClient {
        let relay: InMemoryAgentRelay
        var makes: [AgentRelayWire.MakeRequest] = []
        var checkIns: [AgentRelayWire.CheckInRequest] = []
        init(_ relay: InMemoryAgentRelay) { self.relay = relay }
        func makeMailbox(_ request: AgentRelayWire.MakeRequest, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.MakeResponse {
            makes.append(request)
            return try await relay.makeMailbox(request, as: credentials)
        }
        func checkIn(_ request: AgentRelayWire.CheckInRequest, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse {
            checkIns.append(request)
            return try await relay.checkIn(request, as: credentials)
        }
        func deleteMailbox(as credentials: AgentRelayCredentials) async throws { try await relay.deleteMailbox(as: credentials) }
    }

    private let time = SharedTime()
    private let backing = AgentRelayMemoryBacking()
    private var clock: FakeClock!
    private var environment: FakeEnvironment!
    private var actions: FakeActions!
    private var relay: InMemoryAgentRelay!
    private var recorder: Recorder!
    private var activity: AgentActivityLog!
    private var coordinator: AgentRelayCoordinator!

    override func setUp() async throws {
        let time = time
        clock = FakeClock(time)
        environment = FakeEnvironment()
        actions = FakeActions()
        relay = InMemoryAgentRelay(clock: { time.now })
        recorder = Recorder(relay)
        launch()
    }

    override func tearDown() async throws {
        actions.finishVoice(.withdrawn)
        await settle()
    }

    /// A fresh process over the same storage and the same relay.
    private func launch() {
        let time = time
        activity = AgentActivityLog(backing: .init(read: { nil }, write: { _ in }), clock: { time.now })
        coordinator = AgentRelayCoordinator(store: AgentRelayStore(backing: backing.store), activity: activity, hosted: recorder,
                                            testRelay: InMemoryAgentRelay(clock: { time.now }), clock: clock,
                                            environment: environment, actions: actions)
    }

    private func settle() async {
        for _ in 0..<4 {
            await coordinator.followUp?.value
            await Task.yield()
        }
    }

    @discardableResult
    private func call(_ tool: String, _ text: String, on record: AgentRelayRecord, urgency: String? = nil,
                      when: Date? = nil) async throws -> InMemoryAgentRelay.Reply {
        var arguments = ["text": text]
        arguments["urgency"] = urgency
        arguments["when"] = when?.formatted(.iso8601)
        return await relay.call(address: try coordinator.addressToCopy(record.id), tool: tool, arguments: arguments)
    }

    private func status(_ record: AgentRelayRecord) async throws -> String {
        await relay.call(address: try coordinator.addressToCopy(record.id), tool: "mailbox_status").text
    }

    private var tomorrow: Date { clock.now + 86_400 }

    // MARK: - Telling

    func testATellIsSaidWhenWornAndIdle() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("tell_wearer", "The 3 pm moved to 4.", on: claude)
        let result = await coordinator.checkInNow()
        XCTAssertEqual(result, .done(newMessages: 1))
        XCTAssertEqual(actions.spoken, ["From Claude: The 3 pm moved to 4."])
        XCTAssertEqual(activity.entries.map(\.decision), [.allowed])
        XCTAssertEqual(activity.entries.first?.result, .said)
        XCTAssertEqual(activity.entries.first?.grant, .always)
        XCTAssertEqual(coordinator.records.first?.lastMessageAt, clock.now)
        // The agent hears it was delivered, without waiting for another check-in.
        let text = try await status(claude)
        XCTAssertEqual(text, #"{"last_message":"delivered","waiting":"0"}"#)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
    }

    func testHeldWhileBusyAndSaidAtThePause() async throws {
        let claude = try await coordinator.make(name: "Claude")
        environment.conversationBusy = true
        try await call("tell_wearer", "Now please.", on: claude, urgency: "now")
        await coordinator.checkInNow()
        await clock.advance(3_600)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty)
        let waiting = await relay.waiting(address: try coordinator.addressToCopy(claude.id))
        XCTAssertEqual(waiting.count, 1, "not acknowledged until it is said")
        environment.conversationBusy = false
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.spoken, ["From Claude: Now please."])
    }

    func testSoonFallsBackToTheListAfterFifteenMinutes() async throws {
        let claude = try await coordinator.make(name: "Claude")
        environment.conversationBusy = true
        try await call("tell_wearer", "Soon.", on: claude, urgency: "soon")
        await coordinator.checkInNow()
        await clock.advance(14 * 60)
        XCTAssertTrue(actions.listed.isEmpty)
        await clock.advance(60)
        XCTAssertEqual(actions.listed, ["From Claude: Soon."])
        XCTAssertTrue(actions.spoken.isEmpty)
    }

    func testQuietHoursAndGlassesOffGoToTheList() async throws {
        let claude = try await coordinator.make(name: "Claude")
        environment.inQuietHours = true
        try await call("tell_wearer", "One", on: claude, urgency: "now")
        await coordinator.checkInNow()
        environment.inQuietHours = false
        environment.glassesWorn = false
        try await call("tell_wearer", "Two", on: claude, urgency: "now")
        await coordinator.checkInNow()
        // Worn, but the app has no way to speak from the background.
        environment.glassesWorn = true
        environment.canSpeak = false
        try await call("tell_wearer", "Three", on: claude, urgency: "now")
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: One", "From Claude: Two", "From Claude: Three"])
        XCTAssertTrue(actions.spoken.isEmpty)
    }

    func testALineThatWasNotHeardIsListed() async throws {
        let claude = try await coordinator.make(name: "Claude")
        actions.canBeHeard = false
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: Hello"])
        XCTAssertEqual(activity.entries.first?.result, .listed)
    }

    func testADuplicateIsNotSaidTwice() async throws {
        let claude = try await coordinator.make(name: "Claude")
        let address = try coordinator.addressToCopy(claude.id)
        try await call("tell_wearer", "Once", on: claude)
        let copy = await relay.waiting(address: address)[0]
        await coordinator.checkInNow()
        await relay.plant(id: copy.id, sealed: copy.sealed, address: address)
        launch()
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        await coordinator.checkInNow()
        let left = await relay.waiting(address: address)
        XCTAssertTrue(left.isEmpty, "the relay is told again")
    }

    func testAnOldMessageIsDropped() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("tell_wearer", "Old news", on: claude)
        time.advance(AgentRelayLimits.messageLifetime)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty)
        XCTAssertEqual(activity.entries.map(\.decision), [.expired])
        let text = try await status(claude)
        XCTAssertTrue(text.contains(#""last_message":"expired""#))
    }

    /// A background refresh beside a running voice session says nothing; the next change does.
    func testACheckInThatMayNotDeliverHoldsWhatCame() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("tell_wearer", "Later", on: claude)
        await coordinator.checkInNow(deliver: false)
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty)
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.spoken, ["From Claude: Later"])
    }

    // MARK: - Grants

    func testNeverIsRefusedAtTheRelay() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        await settle()
        let reply = try await call("add_note", "Milk", on: claude)
        XCTAssertTrue(reply.isError)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.notes.isEmpty && activity.entries.isEmpty)
    }

    func testAMessageAlreadyWaitingWhenItsToolIsTurnedOffIsRefused() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_note", "Milk", on: claude)
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        await settle()
        XCTAssertTrue(actions.notes.isEmpty)
        XCTAssertEqual(activity.entries.map(\.decision), [.refused])
    }

    func testANoteIsAddedFromTheAgent() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_note", "Milk", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.notes, ["Claude: Milk"])
        XCTAssertEqual(activity.entries.first?.result, .noteAdded)
    }

    func testAlwaysAfterNeverAsksTheFirstTime() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        try coordinator.setLevel(.always, for: .addNote, on: claude.id)
        await settle()
        actions.voiceAnswer = .allowed
        try await call("add_note", "First", on: claude)
        await coordinator.checkInNow()
        await coordinator.voiceTask?.value
        await settle()
        XCTAssertEqual(actions.asked.map(\.question), ["Claude wants to add a note: First. Allow?"])
        XCTAssertEqual(activity.entries.map(\.decision), [.askedAndAllowed])
        try await call("add_note", "Second", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.asked.count, 1)
        XCTAssertEqual(actions.notes, ["Claude: First", "Claude: Second"])
    }

    // MARK: - Asking

    func testAReminderIsSetOnlyAfterAYesByVoice() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "Water the plants", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.reminders.isEmpty)
        XCTAssertEqual(coordinator.pendingAsks.map(\.stage), [.askingByVoice])
        await Task.yield()
        XCTAssertTrue(try XCTUnwrap(actions.asked.first).question.hasPrefix("Claude wants to set a reminder: Water the plants, "))
        actions.finishVoice(.allowed)
        await coordinator.voiceTask?.value
        await settle()
        XCTAssertEqual(actions.reminders, ["Claude: Water the plants"])
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
        XCTAssertEqual(activity.entries.map(\.decision), [.askedAndAllowed])
        let text = try await status(claude)
        XCTAssertTrue(text.contains(#""last_message":"delivered""#), text)
    }

    func testRefusedByVoice() async throws {
        let claude = try await coordinator.make(name: "Claude")
        actions.voiceAnswer = .refused
        try await call("add_reminder", "Water the plants", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await coordinator.voiceTask?.value
        await settle()
        XCTAssertTrue(actions.reminders.isEmpty)
        XCTAssertEqual(activity.entries.map(\.decision), [.refused])
        let text = try await status(claude)
        XCTAssertTrue(text.contains(#""last_message":"refused""#), text)
    }

    func testByNotificationAllowedAndRefused() async throws {
        environment.glassesWorn = nil
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        try await call("add_reminder", "Two", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.posted.map(\.text), ["One", "Two"])
        XCTAssertEqual(coordinator.pendingAsks.map(\.stage), [.notificationPosted, .notificationPosted])
        await coordinator.answer(actions.posted[0].id, allow: true)
        await coordinator.answer(actions.posted[1].id, allow: false)
        await settle()
        XCTAssertEqual(actions.reminders, ["Claude: One"])
        XCTAssertEqual(activity.entries.map(\.decision), [.askedAndAllowed, .refused])
        await coordinator.answer(actions.posted[1].id, allow: true)
        XCTAssertEqual(actions.reminders.count, 1, "an answered question can't be answered again")
    }

    func testNotificationsOffAsksOnTheScreen() async throws {
        environment.glassesWorn = false
        actions.notificationsOn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        let ask = try XCTUnwrap(coordinator.pendingAsks.first)
        XCTAssertEqual(ask.stage, .onScreenOnly)
        await coordinator.answer(ask.id, allow: true)
        XCTAssertEqual(actions.reminders.count, 1)
        await settle()
    }

    /// Allow on a notification can launch the app: the answer waits for the message to come back.
    func testAnAnswerFromBeforeThisLaunch() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        let id = try XCTUnwrap(actions.posted.first?.id)
        launch()
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
        await coordinator.answer(id, allow: true)
        XCTAssertEqual(actions.reminders, ["Claude: One"])
        XCTAssertEqual(actions.posted.count, 1)
        XCTAssertEqual(activity.entries.map(\.decision), [.askedAndAllowed])
    }

    func testAnAskExpiresAfterAnHourAndTheAgentHearsNoAnswer() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await clock.advance(3_599)
        XCTAssertEqual(coordinator.pendingAsks.count, 1)
        await clock.advance(1)
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
        XCTAssertEqual(actions.withdrawn, [actions.posted[0].id])
        XCTAssertEqual(activity.entries.map(\.decision), [.expired])
        await coordinator.answer(actions.posted[0].id, allow: true)
        XCTAssertTrue(actions.reminders.isEmpty)
        await coordinator.checkInNow()
        let text = try await status(claude)
        XCTAssertTrue(text.contains(#""last_message":"no_answer""#), text)
    }

    /// The hour runs from when the phone first saw the message, across a relaunch.
    func testTheHourSurvivesARelaunch() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        time.advance(3_600)
        launch()
        await coordinator.checkInNow()
        XCTAssertEqual(activity.entries.map(\.decision), [.expired])
        XCTAssertEqual(actions.posted.count, 1)
    }

    func testAnOpenVoiceQuestionIsTakenBackWhenItExpires() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await Task.yield()
        await clock.advance(3_600)
        await coordinator.voiceTask?.value
        XCTAssertEqual(actions.withdrawnVoice.count, 1)
        XCTAssertEqual(activity.entries.map(\.decision), [.expired])
        XCTAssertTrue(actions.reminders.isEmpty)
    }

    func testTakingTheGlassesOffMovesTheQuestionToANotification() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await Task.yield()
        environment.glassesWorn = false
        await coordinator.environmentChanged()
        await coordinator.voiceTask?.value
        XCTAssertEqual(actions.withdrawnVoice.count, 1)
        XCTAssertEqual(actions.posted.count, 1)
        XCTAssertEqual(coordinator.pendingAsks.map(\.stage), [.notificationPosted])
        environment.glassesWorn = true
        actions.voiceAnswer = .allowed
        await clock.advance(30)
        await coordinator.environmentChanged()
        await coordinator.voiceTask?.value
        await settle()
        XCTAssertEqual(actions.withdrawn.count, 1)
        XCTAssertEqual(actions.reminders.count, 1)
    }

    func testAQuestionThatCouldNotBeAskedIsTriedAgainLater() async throws {
        let claude = try await coordinator.make(name: "Claude")
        actions.voiceAnswer = .notAsked
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await coordinator.voiceTask?.value
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.asked.count, 1, "not in a loop")
        XCTAssertEqual(coordinator.pendingAsks.map(\.stage), [.waitingForPause])
        actions.voiceAnswer = .allowed
        await clock.advance(30)
        await coordinator.voiceTask?.value
        await settle()
        XCTAssertEqual(actions.reminders.count, 1)
    }

    func testAnAskWaitsOutQuietHours() async throws {
        environment.inQuietHours = true
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.pendingAsks.map(\.stage), [.waitingForQuietHoursToEnd])
        XCTAssertTrue(actions.posted.isEmpty)
        environment.inQuietHours = false
        await clock.advance(5 * 60)
        XCTAssertEqual(actions.posted.count, 1)
    }

    func testOneAddressCanOnlyHaveTenQuestionsWaiting() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        for n in 0..<12 { try await call("add_reminder", "\(n)", on: claude, when: tomorrow) }
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.pendingAsks.count, 10)
        XCTAssertEqual(activity.entries.map(\.decision), [.refused, .refused])
    }

    func testAReminderThatCannotBeSetSaysSo() async throws {
        environment.glassesWorn = false
        actions.succeeds = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        await coordinator.answer(actions.posted[0].id, allow: true)
        await settle()
        XCTAssertEqual(activity.entries.first?.result, .failed)
        let text = try await status(claude)
        XCTAssertTrue(text.contains(#""last_message":"failed""#), text)
    }

    func testALongTextIsNotAllReadOut() {
        let ask = AgentRelayAsk(id: "a", addressID: UUID(), addressName: "Claude", tool: .addNote,
                                text: String(repeating: "word ", count: 200), when: nil, receivedAt: Date(), stage: .askingByVoice)
        XCTAssertLessThan(ask.question.count, 400)
        XCTAssertTrue(ask.question.contains("and more on your phone"))
    }

    // MARK: - Hostile and broken messages

    func testAMessageThatWillNotOpenIsDroppedWithoutAPayload() async throws {
        let claude = try await coordinator.make(name: "Claude"), desk = try await coordinator.make(name: "desk")
        let address = try coordinator.addressToCopy(claude.id)
        try await call("tell_wearer", "For the desk", on: desk)
        let other = await relay.waiting(address: try coordinator.addressToCopy(desk.id))[0]
        await relay.plant(id: "moved", sealed: other.sealed, address: address)
        var bytes = try XCTUnwrap(AgentRelayBase64URL.decode(other.sealed))
        bytes[40] ^= 1
        await relay.plant(id: "tampered", sealed: AgentRelayBase64URL.encode(bytes), address: address)
        await relay.plant(id: "nonsense", sealed: "!!", address: address)
        await relay.plant(id: "bad id / with \n things", sealed: "AQ", address: address)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From desk: For the desk"])
        let unreadable = activity.entries.filter { $0.decision == .unreadable }
        XCTAssertEqual(unreadable.count, 3)
        XCTAssertTrue(unreadable.allSatisfy { $0.input == nil && $0.tool == nil && $0.addressName == "Claude" })
        let left = await relay.waiting(address: address)
        XCTAssertEqual(left.map(\.id), ["bad id / with \n things"], "finished with, so not fetched for ever")
    }

    func testAMessageUnderAnotherIDIsDropped() async throws {
        let claude = try await coordinator.make(name: "Claude")
        let address = try coordinator.addressToCopy(claude.id)
        try await call("tell_wearer", "Real", on: claude)
        let real = await relay.waiting(address: address)[0]
        await relay.plant(id: "again", sealed: real.sealed, address: address)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        XCTAssertEqual(activity.entries.filter { $0.decision == .unreadable }.count, 1)
    }

    // MARK: - Addresses

    func testMakeSendsNoName() async throws {
        let claude = try await coordinator.make(name: "  Claude ")
        XCTAssertEqual(claude.name, "Claude")
        let makes = await recorder.makes
        XCTAssertEqual(makes.first?.tools, ["tell_wearer", "add_note", "add_reminder", "mailbox_status"])
        XCTAssertEqual(makes.first?.proof, .init(kind: .appStore, token: "signed"))
        XCTAssertFalse(String(decoding: try AgentRelayWire.encode(try XCTUnwrap(makes.first)), as: UTF8.self).contains("Claude"))
        XCTAssertTrue(try coordinator.addressToCopy(claude.id).hasPrefix("https://relay.example.test/a/\(claude.mailboxID)."))
        do { _ = try await coordinator.make(name: " "); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .invalidName) }
    }

    func testTheCapAndTheSubscription() async throws {
        for n in 1...5 { _ = try await coordinator.make(name: "agent \(n)") }
        XCTAssertEqual(coordinator.makeBlock, .limitReached)
        do { _ = try await coordinator.make(name: "one more"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.limitReached)) }
        // A rotation is not a sixth address, and says which mailbox it takes over from.
        let first = coordinator.records[0]
        try await coordinator.rotate(first.id)
        let replaces = await recorder.makes.last?.replaces
        XCTAssertEqual(replaces, first.mailboxID)
        try await coordinator.delete(first.id)
        XCTAssertNil(coordinator.makeBlock)
        environment.facts = .none
        await coordinator.refreshSubscription()
        XCTAssertEqual(coordinator.makeBlock, .needsSubscription)
        environment.facts.store = .init(originalTransactionID: "1000", expiresAt: clock.now - 60, revokedAt: nil)
        await coordinator.refreshSubscription()
        XCTAssertEqual(coordinator.makeBlock, .subscriptionEnded)
    }

    func testRotate() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try coordinator.setLevel(.always, for: .addReminder, on: claude.id)
        await settle()
        let old = try coordinator.addressToCopy(claude.id)
        try await coordinator.rotate(claude.id)
        let new = try coordinator.addressToCopy(claude.id)
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(coordinator.records.first?.name, "Claude")
        XCTAssertEqual(coordinator.records.first?.grant.level(for: .addReminder), .always)
        let oldReply = await relay.call(address: old, tool: "tell_wearer", arguments: ["text": "x"])
        XCTAssertTrue(oldReply.isError)
        try await call("tell_wearer", "New address", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: New address"])
        XCTAssertEqual(backing.secrets.count, 1)
    }

    func testDeleteWithNoConnectionIsFinishedLater() async throws {
        let claude = try await coordinator.make(name: "Claude")
        await relay.failPhoneCalls(with: .unreachable)
        try await coordinator.delete(claude.id)
        XCTAssertTrue(coordinator.records.isEmpty)
        var count = await relay.mailboxCount
        XCTAssertEqual(count, 1)
        XCTAssertEqual(backing.secrets.count, 1, "kept only to delete the mailbox")
        await relay.failPhoneCalls(with: nil)
        launch()
        await coordinator.checkInNow()
        count = await relay.mailboxCount
        XCTAssertEqual(count, 0)
        XCTAssertTrue(backing.secrets.isEmpty)
    }

    func testAMakeWithNoAnswerLeavesNothingBehind() async throws {
        await relay.failPhoneCalls(with: .unreachable)
        do { _ = try await coordinator.make(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.unreachable)) }
        XCTAssertTrue(coordinator.records.isEmpty)
        XCTAssertEqual(backing.secrets.count, 1)
        await relay.failPhoneCalls(with: .proofRefused)
        do { _ = try await coordinator.make(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.proofRefused)) }
        XCTAssertEqual(backing.secrets.count, 1, "a refusal made nothing")
        await relay.failPhoneCalls(with: nil)
        await coordinator.checkInNow()
        XCTAssertTrue(backing.secrets.isEmpty)
    }

    func testDeletingWithdrawsItsQuestions() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        try await coordinator.delete(claude.id)
        XCTAssertEqual(actions.withdrawn.count, 1)
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
    }

    func testRenameChangesWhatIsSaid() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try coordinator.rename(claude.id, to: "desk")
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From desk: Hello"])
    }

    // MARK: - Standing, proof and reasons

    func testAPausedMailbox() async throws {
        let claude = try await coordinator.make(name: "Claude")
        try await call("tell_wearer", "Before", on: claude)
        await relay.setPaused(true, address: try coordinator.addressToCopy(claude.id))
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.records.first?.standing, .paused)
        XCTAssertEqual(actions.spoken, ["From Claude: Before"])
        // Paused: the proof goes with every check-in, so a renewed subscription is noticed.
        let proof = await recorder.checkIns.last?.proof
        XCTAssertNotNil(proof)
    }

    func testTheProofIsSentWeekly() async throws {
        _ = try await coordinator.make(name: "Claude")
        await coordinator.checkInNow()
        time.advance(AgentRelayLimits.proofResendInterval)
        await coordinator.checkInNow()
        await coordinator.checkInNow()
        let sent = await recorder.checkIns.map { $0.proof != nil }
        XCTAssertEqual(sent, [false, true, false])
    }

    func testAMailboxTheRelayNoLongerHas() async throws {
        let claude = try await coordinator.make(name: "Claude")
        await relay.failPhoneCalls(with: nil)
        try await relay.deleteMailbox(as: try XCTUnwrap(AgentRelayStore(backing: backing.store)
            .secrets(for: claude.id, name: "Claude")).credentials)
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.records.first?.standing, .gone)
        let count = await recorder.checkIns.count
        await coordinator.checkInNow()
        let after = await recorder.checkIns.count
        XCTAssertEqual(count, after)
    }

    func testTheReasonForEachCase() async throws {
        let claude = try await coordinator.make(name: "Claude")
        func word() async -> String? {
            await coordinator.checkInNow()
            return await recorder.checkIns.last?.reachability
        }
        var heard = await word()
        XCTAssertNil(heard)
        environment.phoneLocked = true
        heard = await word()
        XCTAssertEqual(heard, "phone_locked")
        environment.glassesWorn = false
        heard = await word()
        XCTAssertEqual(heard, "glasses_off")
        environment.inQuietHours = true
        heard = await word()
        XCTAssertEqual(heard, "quiet_hours")
        try coordinator.setTellsReasons(false, for: claude.id)
        await settle()
        heard = await word()
        XCTAssertEqual(heard, "not_now")
        let reasons = await recorder.checkIns.last?.reasons
        XCTAssertEqual(reasons, false)
        environment.inQuietHours = false
        environment.glassesWorn = true
        environment.phoneLocked = false
        heard = await word()
        XCTAssertNil(heard)
    }

    func testTheReasonWhileAFirstRunIsOwed() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        try coordinator.setLevel(.always, for: .addNote, on: claude.id)
        await settle()
        try await call("add_note", "First", on: claude)
        await coordinator.checkInNow()
        await coordinator.checkInNow()
        let word = await recorder.checkIns.last?.reachability
        XCTAssertEqual(word, "needs_first_run")
    }

    func testTheWearerIsToldWhenMessagesWereDropped() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        for n in 0..<102 {
            if n == 60 { time.advance(3_600) }
            try await call("tell_wearer", "\(n)", on: claude)
        }
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed.first, "Claude sent more messages than can wait. The oldest 2 were dropped.")
        XCTAssertEqual(activity.entries.filter { $0.decision == .droppedOverLimit }.count, 0, "pushed out by the cap of 100")
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed.count, 101, "told once")
    }

    // MARK: - Availability

    func testNothingHappensInMedicalMode() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        try await call("tell_wearer", "Two", on: claude)
        let before = await recorder.checkIns.count
        environment.medicalMode = true
        await coordinator.environmentChanged()
        XCTAssertEqual(coordinator.availability, .unavailable(.medicalMode))
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
        XCTAssertEqual(actions.withdrawn.count, 1)
        let result = await coordinator.checkInNow()
        XCTAssertEqual(result, .skipped)
        await coordinator.answer(actions.posted[0].id, allow: true)
        let after = await recorder.checkIns.count
        XCTAssertEqual(before, after)
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty && actions.reminders.isEmpty)
        // Nothing was deleted: it carries on afterwards.
        environment.medicalMode = false
        await coordinator.environmentChanged()
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: Two"])
        XCTAssertEqual(coordinator.pendingAsks.count, 1)
    }

    /// Connect your own agents off: as in Medical Compliance, nothing is fetched, said, asked or
    /// deleted, and it carries on when it is turned on again.
    func testNothingHappensWhileSwitchedOff() async throws {
        environment.glassesWorn = false
        let claude = try await coordinator.make(name: "Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        try await call("tell_wearer", "Two", on: claude)
        XCTAssertEqual(coordinator.pendingAsks.count, 1)
        let before = await recorder.checkIns.count
        environment.switchedOn = false
        await coordinator.environmentChanged()
        XCTAssertEqual(coordinator.availability, .unavailable(.switchedOff))
        XCTAssertEqual(coordinator.makeBlock, .unavailable(.switchedOff))
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
        let result = await coordinator.checkInNow()
        XCTAssertEqual(result, .skipped)
        await coordinator.checkInIfDue()
        do { _ = try await coordinator.make(name: "desk"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.unavailable(.switchedOff))) }
        let after = await recorder.checkIns.count
        XCTAssertEqual(before, after)
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty && actions.reminders.isEmpty)
        environment.switchedOn = true
        await coordinator.environmentChanged()
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: Two"])
        XCTAssertEqual(coordinator.records.map(\.name), ["Claude"])
    }

    func testNoHostMeansUnavailable() async throws {
        environment.relayHost = ""
        await coordinator.environmentChanged()
        XCTAssertEqual(coordinator.makeBlock, .unavailable(.noRelay))
        do { _ = try await coordinator.make(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.unavailable(.noRelay))) }
    }

    func testTheDeveloperTestRelay() async throws {
        environment.relayHost = ""
        environment.testRelayOn = true
        environment.facts = .none
        let desk = try await coordinator.make(name: "desk")
        XCTAssertTrue(desk.isOnTestRelay)
        let reply = await coordinator.sendTestCall(to: desk.id, tool: .tellWearer, text: "The build passed.")
        XCTAssertEqual(reply, "Queued for the wearer's phone. Not yet heard.")
        XCTAssertEqual(actions.spoken, ["From desk: The build passed."])
        let hosted = await recorder.makes.count
        XCTAssertEqual(hosted, 0, "nothing went to the hosted client")
        environment.testRelayOn = false
        environment.relayHost = "relay.example.test"
        await coordinator.checkInNow()
        let checkIns = await recorder.checkIns.count
        XCTAssertEqual(checkIns, 0)
    }

    func testAutomaticCheckInsAreSpacedOut() async throws {
        _ = try await coordinator.make(name: "Claude")
        await coordinator.checkInIfDue()
        let second = await coordinator.checkInIfDue()
        XCTAssertEqual(second, .skipped)
        time.advance(60)
        await coordinator.checkInIfDue()
        let count = await recorder.checkIns.count
        XCTAssertEqual(count, 2)
    }

    func testAFailedCheckInChangesNothing() async throws {
        let claude = try await coordinator.make(name: "Claude")
        let checkedAt = coordinator.records.first?.lastCheckIn
        try await call("tell_wearer", "Hello", on: claude)
        await relay.failPhoneCalls(with: .unreachable)
        time.advance(60)
        let result = await coordinator.checkInNow()
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(coordinator.records.first?.lastCheckIn, checkedAt)
        await relay.failPhoneCalls(with: nil)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"])
    }
}
