import Combine
import XCTest
@testable import OpenGlasses

/// The coordinator end to end against `InMemoryAgentRelay` (Plan OB P2, P2b): an agent signs in and
/// calls a tool, the phone checks in, and what the wearer hears, is asked and is left with is checked.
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
        var routeAllowsSpeech = true
        var inQuietHours = false
        var conversationBusy = false
        var audioSettling = false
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
        var spokenResult = AgentSpokenResult.said, notificationsOn = true, succeeds = true
        /// What each message put in the conversation was shown as: who from, and its words.
        var shown: [String] = []
        /// Runs while a line is being said.
        var whileSaying: (@MainActor () async -> Void)?
        /// nil leaves the question open until `finishVoice`.
        var voiceAnswer: AgentVoiceAnswer?
        private var open: CheckedContinuation<AgentVoiceAnswer, Never>?

        func say(_ line: String) async -> AgentSpokenResult {
            if spokenResult != .notSaid { spoken.append(line) }
            await whileSaying?()
            return spokenResult
        }
        func list(_ line: String) async { listed.append(line) }
        var messages: [String] = []
        func postMessage(_ text: String, from addressName: String) { messages.append("\(addressName) | \(text)") }
        func showInConversation(_ text: String, from addressName: String) { shown.append("\(addressName) | \(text)") }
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
        var signIns: [AgentRelayWire.SignInRequest] = []
        var pictures: [Data] = []
        /// Runs once, between the relay's answer to a check-in and the phone reading it.
        var beforeNextAnswer: (@Sendable () async -> Void)?
        init(_ relay: InMemoryAgentRelay) { self.relay = relay }
        func holdNextAnswer(_ work: @escaping @Sendable () async -> Void) { beforeNextAnswer = work }
        func makeMailbox(_ request: AgentRelayWire.MakeRequest, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.MakeResponse {
            makes.append(request)
            return try await relay.makeMailbox(request, as: credentials)
        }
        func checkIn(_ request: AgentRelayWire.CheckInRequest, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse {
            checkIns.append(request)
            let answer = try await relay.checkIn(request, as: credentials)
            let work = beforeNextAnswer
            beforeNextAnswer = nil
            await work?()
            return answer
        }
        func newSignIn(_ request: AgentRelayWire.SignInRequest, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.SignInResponse {
            signIns.append(request)
            return try await relay.newSignIn(request, as: credentials)
        }
        func sendPicture(_ sealed: Data, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.PictureResponse {
            pictures.append(sealed)
            return try await relay.sendPicture(sealed, as: credentials)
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
    /// What each agent holds once it has signed in.
    private var tokens: [UUID: InMemoryAgentRelay.AgentToken] = [:]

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

    /// Adds an agent, and the agent signs in with its code.
    private func signedIn(_ name: String) async throws -> AgentRelayRecord {
        let new = try await coordinator.add(name: name)
        try await signIn(new.record.id, new.code)
        return new.record
    }

    private func signIn(_ id: UUID, _ code: AgentPairingCode, as agentName: String = "Claude Code (avenkin)") async throws {
        let token = await relay.signIn(code: code.displayText, as: agentName)
        tokens[id] = try XCTUnwrap(token)
    }

    private func record(_ id: UUID) throws -> AgentRelayRecord { try XCTUnwrap(coordinator.records.first { $0.id == id }) }

    @discardableResult
    private func call(_ tool: String, _ text: String, on record: AgentRelayRecord, urgency: String? = nil,
                      when: Date? = nil) async throws -> InMemoryAgentRelay.Reply {
        var arguments = ["text": text]
        arguments["urgency"] = urgency
        arguments["when"] = when?.formatted(.iso8601)
        return await relay.call(as: try XCTUnwrap(tokens[record.id]), tool: tool, arguments: arguments)
    }

    private func status(_ record: AgentRelayRecord) async throws -> String {
        await relay.call(as: try XCTUnwrap(tokens[record.id]), tool: "mailbox_status").text
    }

    private var tomorrow: Date { clock.now + 86_400 }

    // MARK: - Telling

    func testATellIsSaidWhenWornAndIdle() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
        environment.conversationBusy = true
        try await call("tell_wearer", "Now please.", on: claude, urgency: "now")
        await coordinator.checkInNow()
        await clock.advance(3_600)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty)
        let waiting = await relay.waiting(mailboxID: claude.mailboxID)
        XCTAssertEqual(waiting.count, 1, "not acknowledged until it is said")
        environment.conversationBusy = false
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.spoken, ["From Claude: Now please."])
    }

    func testSoonFallsBackToTheListAfterFifteenMinutes() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
        actions.spokenResult = .notSaid
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: Hello"])
        XCTAssertEqual(activity.entries.first?.result, .listed)
    }

    /// Cut off part-way, the whole message is left on the list, and the agent hears what it always did.
    func testALineCutShortIsListedWholeAndNotSaidAgain() async throws {
        let claude = try await signedIn("Claude")
        actions.spokenResult = .cutShort
        try await call("tell_wearer", "Mostly cloudy with showers", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: Mostly cloudy with showers"])
        XCTAssertEqual(actions.listed, ["From Claude: Mostly cloudy with showers"])
        XCTAssertEqual(activity.entries.map(\.result), [.cutShort])
        let told = await recorder.checkIns.flatMap(\.finished)
        XCTAssertEqual(told.map(\.outcome), [.delivered])

        // Every later chance to say it: a pause, a check-in, a relaunch.
        actions.spokenResult = .said
        await coordinator.environmentChanged()
        await clock.advance(AgentRelayLimits.minute)
        await coordinator.checkInNow()
        launch()
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        XCTAssertEqual(actions.listed.count, 1)
        XCTAssertEqual(actions.shown, ["Claude | Mostly cloudy with showers"])
    }

    /// Medical Compliance turned on mid-line: nothing more of the message is shown.
    func testALineCutShortByAModeThatTurnsAgentsOffIsNotListed() async throws {
        let claude = try await signedIn("Claude")
        actions.spokenResult = .cutShort
        actions.whileSaying = { [environment, coordinator] in
            environment?.medicalMode = true
            await coordinator?.environmentChanged()
        }
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        XCTAssertTrue(actions.listed.isEmpty && actions.shown.isEmpty)
        XCTAssertTrue(activity.entries.isEmpty)
    }

    func testHowTheVoiceEndedIsRead() {
        XCTAssertEqual(AgentSpokenResult(.completed), .said)
        for cause in [SpeechDeliveryOutcome.Interruption.bargeIn, .stop, .newUtterance] {
            XCTAssertEqual(AgentSpokenResult(.interrupted(by: cause)), .cutShort)
        }
        XCTAssertEqual(AgentSpokenResult(.suppressed(reason: .noRoute)), .notSaid)
        XCTAssertEqual(AgentSpokenResult(.failed(reason: "engine unresponsive")), .notSaid)
    }

    /// The agent is deleted while its line plays: nothing more is made of the message.
    func testAnAgentDeletedMidLineLeavesNothingBehind() async throws {
        let claude = try await signedIn("Claude")
        actions.spokenResult = .cutShort
        actions.whileSaying = { [unowned self] in try? await coordinator.delete(claude.id) }
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        XCTAssertTrue(actions.listed.isEmpty && actions.shown.isEmpty && activity.entries.isEmpty)
    }

    // MARK: - While the audio settles

    func testNothingIsSaidUntilTheAudioHasSettled() async throws {
        let claude = try await signedIn("Claude")
        environment.audioSettling = true
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty && activity.entries.isEmpty)
        let waiting = await relay.waiting(mailboxID: claude.mailboxID)
        XCTAssertEqual(waiting.count, 1, "not acknowledged until it is said")
        // Looked at again by itself, with nothing else changing.
        await clock.advance(2)
        XCTAssertTrue(actions.spoken.isEmpty)
        environment.audioSettling = false
        await clock.advance(1)
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"])
        XCTAssertEqual(activity.entries.first?.result, .said)
    }

    /// Only a line about to be said waits. What goes to the list goes there at once.
    func testSettlingDoesNotHoldWhatIsListed() async throws {
        let claude = try await signedIn("Claude")
        environment.audioSettling = true
        environment.glassesWorn = false
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.listed, ["From Claude: Hello"])
    }

    // MARK: - Off the phone's own speaker

    func testAMessageThatWouldComeOutOfThePhoneIsANotification() async throws {
        let claude = try await signedIn("Claude")
        environment.routeAllowsSpeech = false
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.spoken.isEmpty)
        XCTAssertEqual(actions.messages, ["Claude | Hello"])
        XCTAssertEqual(actions.listed, ["From Claude: Hello"])
        XCTAssertEqual(activity.entries.first?.result, .listed)
        environment.routeAllowsSpeech = true
        await coordinator.environmentChanged()
        XCTAssertTrue(actions.spoken.isEmpty, "not said later")
    }

    /// The glasses have just connected and the sound is not on them yet.
    func testTheRouteIsJudgedOnceTheAudioHasSettled() async throws {
        let claude = try await signedIn("Claude")
        environment.routeAllowsSpeech = false
        environment.audioSettling = true
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.messages.isEmpty && actions.listed.isEmpty)
        environment.routeAllowsSpeech = true
        environment.audioSettling = false
        await clock.advance(1)
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"])
        XCTAssertTrue(actions.messages.isEmpty)
    }

    func testAQuestionThatWouldComeOutOfThePhoneIsANotification() async throws {
        let claude = try await signedIn("Claude")
        environment.routeAllowsSpeech = false
        try await call("add_reminder", "Water the plants", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.asked.isEmpty)
        XCTAssertEqual(actions.posted.count, 1)
    }

    func testAQuestionWaitsForTheAudioToo() async throws {
        let claude = try await signedIn("Claude")
        environment.audioSettling = true
        try await call("add_reminder", "Water the plants", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.asked.isEmpty && actions.posted.isEmpty)
        environment.audioSettling = false
        actions.voiceAnswer = .allowed
        await clock.advance(1)
        await coordinator.voiceTask?.value
        XCTAssertEqual(actions.asked.count, 1)
        XCTAssertEqual(actions.reminders, ["Claude: Water the plants"])
    }

    func testHowLongSettlingLasts() {
        let start = clock.now
        func settling(_ after: TimeInterval, changing: Bool = false) -> Bool {
            AgentSpeechSettling.isSettling(since: start, audioChanging: changing, now: start + after)
        }
        XCTAssertFalse(AgentSpeechSettling.isSettling(since: nil, audioChanging: true, now: start))
        XCTAssertTrue(settling(0) && settling(2.9))
        XCTAssertFalse(settling(3))
        XCTAssertTrue(settling(3, changing: true) && settling(9.9, changing: true))
        XCTAssertFalse(settling(10, changing: true), "never held for good")
        XCTAssertFalse(settling(-5, changing: true), "a clock set back")
    }

    // MARK: - In the conversation

    /// Said, or put on the list: either way it is in the conversation once, under the agent's name and
    /// without the spoken "From".
    func testADeliveredMessageIsInTheConversation() async throws {
        let claude = try await signedIn("Claude")
        try await call("tell_wearer", "One", on: claude)
        await coordinator.checkInNow()
        environment.inQuietHours = true
        try await call("tell_wearer", "Two", on: claude)
        await coordinator.checkInNow()
        environment.inQuietHours = false
        actions.spokenResult = .notSaid
        try await call("tell_wearer", "Three", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.shown, ["Claude | One", "Claude | Two", "Claude | Three"])
    }

    /// Held for a pause, it is not in the conversation until it is said.
    func testAHeldMessageIsNotInTheConversationYet() async throws {
        let claude = try await signedIn("Claude")
        environment.conversationBusy = true
        try await call("tell_wearer", "Now please.", on: claude, urgency: "now")
        await coordinator.checkInNow()
        XCTAssertTrue(actions.shown.isEmpty)
        environment.conversationBusy = false
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.shown, ["Claude | Now please."])
    }

    func testWhatWasNotDeliveredIsNotInTheConversation() async throws {
        let claude = try await signedIn("Claude")
        // Never, with the message already waiting.
        environment.conversationBusy = true
        try await call("tell_wearer", "Refused", on: claude, urgency: "now")
        await coordinator.checkInNow()
        try coordinator.setLevel(.never, for: .tellWearer, on: claude.id)
        await settle()
        XCTAssertEqual(activity.entries.map(\.decision), [.refused])
        // Ask first, and the wearer says no.
        environment.conversationBusy = false
        try coordinator.setLevel(.askFirst, for: .tellWearer, on: claude.id)
        await settle()
        actions.voiceAnswer = .refused
        try await call("tell_wearer", "Not allowed", on: claude)
        await coordinator.checkInNow()
        await coordinator.voiceTask?.value
        XCTAssertEqual(activity.entries.map(\.decision), [.refused, .refused])
        // Too old.
        try coordinator.setLevel(.always, for: .tellWearer, on: claude.id)
        await settle()
        try await call("tell_wearer", "Old news", on: claude)
        time.advance(AgentRelayLimits.messageLifetime)
        await coordinator.checkInNow()
        XCTAssertEqual(activity.entries.last?.decision, .expired)
        // A note is not something said to the wearer.
        try await call("add_note", "Milk", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.notes, ["Claude: Milk"])
        XCTAssertTrue(actions.shown.isEmpty)
    }

    func testADuplicateIsNotSaidTwice() async throws {
        let claude = try await signedIn("Claude")
        let mailbox = claude.mailboxID
        try await call("tell_wearer", "Once", on: claude)
        let copy = await relay.waiting(mailboxID: mailbox)[0]
        await coordinator.checkInNow()
        await relay.plant(id: copy.id, sealed: copy.sealed, mailboxID: mailbox)
        launch()
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        await coordinator.checkInNow()
        let left = await relay.waiting(mailboxID: mailbox)
        XCTAssertTrue(left.isEmpty, "the relay is told again")
    }

    func testAnOldMessageIsDropped() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
        try await call("tell_wearer", "Later", on: claude)
        await coordinator.checkInNow(deliver: false)
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty)
        await coordinator.environmentChanged()
        XCTAssertEqual(actions.spoken, ["From Claude: Later"])
    }

    // MARK: - Grants

    func testNeverIsRefusedAtTheRelay() async throws {
        let claude = try await signedIn("Claude")
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        await settle()
        let reply = try await call("add_note", "Milk", on: claude)
        XCTAssertTrue(reply.isError)
        await coordinator.checkInNow()
        XCTAssertTrue(actions.notes.isEmpty && activity.entries.isEmpty)
    }

    func testAMessageAlreadyWaitingWhenItsToolIsTurnedOffIsRefused() async throws {
        let claude = try await signedIn("Claude")
        try await call("add_note", "Milk", on: claude)
        try coordinator.setLevel(.never, for: .addNote, on: claude.id)
        await settle()
        XCTAssertTrue(actions.notes.isEmpty)
        XCTAssertEqual(activity.entries.map(\.decision), [.refused])
    }

    func testANoteIsAddedFromTheAgent() async throws {
        let claude = try await signedIn("Claude")
        try await call("add_note", "Milk", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.notes, ["Claude: Milk"])
        XCTAssertEqual(activity.entries.first?.result, .noteAdded)
    }

    func testAlwaysAfterNeverAsksTheFirstTime() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        time.advance(3_600)
        launch()
        await coordinator.checkInNow()
        XCTAssertEqual(activity.entries.map(\.decision), [.expired])
        XCTAssertEqual(actions.posted.count, 1)
    }

    func testAnOpenVoiceQuestionIsTakenBackWhenItExpires() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
        for n in 0..<12 { try await call("add_reminder", "\(n)", on: claude, when: tomorrow) }
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.pendingAsks.count, 10)
        XCTAssertEqual(activity.entries.map(\.decision), [.refused, .refused])
    }

    func testAReminderThatCannotBeSetSaysSo() async throws {
        environment.glassesWorn = false
        actions.succeeds = false
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude"), desk = try await signedIn("desk")
        let mailbox = claude.mailboxID
        try await call("tell_wearer", "For the desk", on: desk)
        let other = await relay.waiting(mailboxID: desk.mailboxID)[0]
        await relay.plant(id: "moved", sealed: other.sealed, mailboxID: mailbox)
        var bytes = try XCTUnwrap(AgentRelayBase64URL.decode(other.sealed))
        bytes[40] ^= 1
        await relay.plant(id: "tampered", sealed: AgentRelayBase64URL.encode(bytes), mailboxID: mailbox)
        await relay.plant(id: "nonsense", sealed: "!!", mailboxID: mailbox)
        await relay.plant(id: "bad id / with \n things", sealed: "AQ", mailboxID: mailbox)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From desk: For the desk"])
        let unreadable = activity.entries.filter { $0.decision == .unreadable }
        XCTAssertEqual(unreadable.count, 3)
        XCTAssertTrue(unreadable.allSatisfy { $0.input == nil && $0.tool == nil && $0.addressName == "Claude" })
        let left = await relay.waiting(mailboxID: mailbox)
        XCTAssertEqual(left.map(\.id), ["bad id / with \n things"], "finished with, so not fetched for ever")
    }

    func testAMessageUnderAnotherIDIsDropped() async throws {
        let claude = try await signedIn("Claude")
        let mailbox = claude.mailboxID
        try await call("tell_wearer", "Real", on: claude)
        let real = await relay.waiting(mailboxID: mailbox)[0]
        await relay.plant(id: "again", sealed: real.sealed, mailboxID: mailbox)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken.count, 1)
        XCTAssertEqual(activity.entries.filter { $0.decision == .unreadable }.count, 1)
    }

    // MARK: - Adding an agent

    func testAddSendsACodeAndASecretAndNoName() async throws {
        let new = try await coordinator.add(name: "  Claude ")
        XCTAssertEqual(new.record.name, "Claude")
        let makes = await recorder.makes
        let make = try XCTUnwrap(makes.first)
        XCTAssertEqual(make.tools, ["tell_wearer", "add_note", "add_reminder", "mailbox_status"])
        XCTAssertEqual(make.proof, .init(kind: .appStore, token: "signed"))
        XCTAssertEqual(make.pairing.code, new.code.wireText)
        XCTAssertEqual(AgentRelayBase64URL.decode(make.pairing.secret)?.count, 32)
        XCTAssertFalse(String(decoding: try AgentRelayWire.encode(make), as: UTF8.self).contains("Claude"))
        XCTAssertEqual(new.record.publicAddress, "https://relay.example.test/mcp")
        XCTAssertEqual(coordinator.pairingCode(for: new.record.id), new.code)
        XCTAssertEqual(new.record.signInState(at: clock.now), .waiting(until: clock.now + 600))
        do { _ = try await coordinator.add(name: " "); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .invalidName) }
    }

    func testNothingArrivesBeforeTheAgentSignsIn() async throws {
        let new = try await coordinator.add(name: "Claude")
        let result = await coordinator.checkInNow()
        XCTAssertEqual(result, .done(newMessages: 0))
        XCTAssertEqual(try record(new.record.id).signInState(at: clock.now), .waiting(until: new.code.expiresAt))
        XCTAssertNotNil(coordinator.pairingCode(for: new.record.id), "a check-in does not use the code up")
        XCTAssertTrue(actions.spoken.isEmpty && actions.listed.isEmpty && activity.entries.isEmpty)
    }

    func testTheSignInIsSeenAtTheNextCheckIn() async throws {
        let new = try await coordinator.add(name: "Claude")
        try await signIn(new.record.id, new.code)
        await coordinator.checkInNow()
        let after = try record(new.record.id)
        XCTAssertEqual(after.signInState(at: clock.now), .connected)
        XCTAssertEqual(after.claimedName, "Claude Code (avenkin)")
        XCTAssertEqual(after.name, "Claude", "the wearer's name stays")
        XCTAssertNil(after.codeExpiresAt)
        XCTAssertNil(coordinator.pairingCode(for: new.record.id))
        launch()
        XCTAssertEqual(try record(new.record.id).signInState(at: clock.now), .connected)
    }

    func testAHostileAgentNameIsCleaned() async throws {
        let new = try await coordinator.add(name: "Claude")
        try await signIn(new.record.id, new.code,
                         as: "Av\u{202E}enkin\u{0}\u{7}\r\nCode: 1234\u{200B}\u{2029}" + String(repeating: "x", count: 500))
        await coordinator.checkInNow()
        let name = try XCTUnwrap(try record(new.record.id).claimedName)
        XCTAssertTrue(name.hasPrefix("Avenkin Code: 1234 xxx"), name)
        XCTAssertEqual(name.count, 80)
        XCTAssertFalse(name.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format })
        try await call("tell_wearer", "Hello", on: new.record)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"], "never spoken")
        XCTAssertEqual(activity.entries.map(\.addressName), ["Claude"])
    }

    func testACodeRunsOutByTheClock() async throws {
        let new = try await coordinator.add(name: "Claude")
        await clock.advance(599)
        XCTAssertNotNil(coordinator.codes[new.record.id])
        await clock.advance(1)
        XCTAssertNil(coordinator.codes[new.record.id], "the screens are told without anything else happening")
        XCTAssertNil(coordinator.pairingCode(for: new.record.id))
        XCTAssertEqual(try record(new.record.id).signInState(at: clock.now), .codeRanOut)
        let late = await relay.signIn(code: new.code.wireText, as: "Claude")
        XCTAssertNil(late)
    }

    func testNewCode() async throws {
        let new = try await coordinator.add(name: "Claude")
        await clock.advance(600)
        let made = try await coordinator.newCode(for: new.record.id)
        let code = try XCTUnwrap(made)
        XCTAssertNotEqual(code, new.code)
        XCTAssertEqual(coordinator.pairingCode(for: new.record.id), code)
        XCTAssertEqual(try record(new.record.id).signInState(at: clock.now), .waiting(until: clock.now + 600))
        XCTAssertEqual(try record(new.record.id).mailboxID, new.record.mailboxID)
        let count = await relay.mailboxCount
        XCTAssertEqual(count, 1)
        try await signIn(new.record.id, code)
        try await call("tell_wearer", "Hello", on: new.record)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"])
    }

    /// The agent signed in just before the wearer asked for another code: it is not signed out again.
    func testNewCodeLeavesAnAgentThatSignedInAfterAll() async throws {
        let claude = try await signedIn("Claude")
        let code = try await coordinator.newCode(for: claude.id)
        XCTAssertNil(code)
        XCTAssertEqual(try record(claude.id).signInState(at: clock.now), .connected)
        let signIns = await recorder.signIns.count
        XCTAssertEqual(signIns, 0)
    }

    // MARK: - A new code while one is showing

    /// Found in the first sign-in against the live relay (2026-12-27): the page took the code, and the
    /// agent never came back for its tokens. The check-in says "not signed in", as it did before, so
    /// the phone goes on showing a code that is dead. The wearer makes another without waiting.
    func testANewCodeWhileTheLastOneIsStillShowing() async throws {
        let new = try await coordinator.add(name: "Claude")
        let id = new.record.id
        await clock.advance(120)
        let taken = await relay.takeCodeWithoutFinishing(new.code.displayText)
        XCTAssertTrue(taken)
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.pairingCode(for: id), new.code, "the phone can't tell")
        XCTAssertEqual(try record(id).signInState(at: clock.now), .waiting(until: new.code.expiresAt))

        // What the screens watch: the fast check-ins and the "ran out" announcement follow this.
        var starts: [Date?] = []
        let watching = coordinator.$codes.map { $0[id]?.validFrom }.removeDuplicates().sink { starts.append($0) }
        defer { watching.cancel() }
        let made = try await coordinator.newCode(for: id)
        let code = try XCTUnwrap(made)
        XCTAssertNotEqual(code.wireText, new.code.wireText)
        XCTAssertEqual(starts, [new.code.validFrom, clock.now], "one code gives way to the next: never none between")
        // The code drawn and its countdown.
        XCTAssertEqual(coordinator.pairingCode(for: id), code)
        XCTAssertEqual(code.timeLeft(at: clock.now), 600, "its own ten minutes, not what the last one had left")
        let waiting = try record(id).signInState(at: clock.now)
        XCTAssertEqual(waiting, .waiting(until: code.expiresAt))
        XCTAssertEqual(AgentCodeSection(code: coordinator.pairingCode(for: id), signIn: waiting), .showing(code))
        let signIns = await recorder.signIns.count, mailboxes = await relay.mailboxCount
        XCTAssertEqual([signIns, mailboxes], [1, 1])

        // The first code's ten minutes end, and nothing is taken off the screen.
        await clock.advance(480)
        XCTAssertEqual(coordinator.pairingCode(for: id), code)
        XCTAssertEqual(try record(id).signInState(at: clock.now), .waiting(until: code.expiresAt))
        XCTAssertEqual(starts.count, 2)

        try await signIn(id, code)
        await coordinator.checkInNow()
        XCTAssertEqual(try record(id).signInState(at: clock.now), .connected)
        XCTAssertNil(coordinator.pairingCode(for: id))
        try await call("tell_wearer", "Hello", on: new.record)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: Hello"])
    }

    /// The last code was still good at the relay: it stops there, and the new one runs out by its own clock.
    func testTheCodeThatWasShowingStopsWorkingAndTheNewOneRunsOutInItsOwnTime() async throws {
        let new = try await coordinator.add(name: "Claude")
        let id = new.record.id
        await clock.advance(300)
        let made = try await coordinator.newCode(for: id)
        let code = try XCTUnwrap(made)
        let old = await relay.signIn(code: new.code.wireText, as: "Claude")
        XCTAssertNil(old)
        await clock.advance(300)
        XCTAssertEqual(coordinator.codes[id], code, "the first code's end is not this one's")
        await clock.advance(299)
        XCTAssertNotNil(coordinator.codes[id])
        await clock.advance(1)
        XCTAssertNil(coordinator.codes[id], "the screens are told without anything else happening")
        let after = try record(id).signInState(at: clock.now)
        XCTAssertEqual(AgentCodeSection(code: coordinator.pairingCode(for: id), signIn: after), .ranOut)
    }

    func testARelaunchForgetsTheCode() async throws {
        let new = try await coordinator.add(name: "Claude")
        launch()
        XCTAssertNil(coordinator.pairingCode(for: new.record.id))
        XCTAssertEqual(try record(new.record.id).signInState(at: clock.now), .waiting(until: new.code.expiresAt))
        let again = try await coordinator.newCode(for: new.record.id)
        XCTAssertNotNil(again)
    }

    func testTheCapAndTheSubscription() async throws {
        for n in 1...5 { _ = try await signedIn("agent \(n)") }
        XCTAssertEqual(coordinator.makeBlock, .limitReached)
        do { _ = try await coordinator.add(name: "one more"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.limitReached)) }
        // Signing in again is not a sixth agent.
        let first = coordinator.records[0]
        try await coordinator.signInAgain(first.id)
        let makes = await recorder.makes.count
        XCTAssertEqual(makes, 5)
        try await coordinator.delete(first.id)
        XCTAssertNil(coordinator.makeBlock)
        environment.facts = .none
        await coordinator.refreshSubscription()
        XCTAssertEqual(coordinator.makeBlock, .needsSubscription)
        environment.facts.store = .init(originalTransactionID: "1000", expiresAt: clock.now - 60, revokedAt: nil)
        await coordinator.refreshSubscription()
        XCTAssertEqual(coordinator.makeBlock, .subscriptionEnded)
    }

    // MARK: - Sign in again

    func testSignInAgainKeepsEverythingAndStopsTheOldToken() async throws {
        let claude = try await signedIn("Claude")
        try coordinator.setLevel(.always, for: .addReminder, on: claude.id)
        try coordinator.setTellsReasons(false, for: claude.id)
        try await call("tell_wearer", "One", on: claude)
        await coordinator.checkInNow()
        environment.conversationBusy = true
        try await call("tell_wearer", "Held on the phone", on: claude, urgency: "now")
        await coordinator.checkInNow()
        try await call("tell_wearer", "Waiting at the relay", on: claude, urgency: "now")
        let before = try XCTUnwrap(AgentRelayStore(backing: backing.store).secrets(for: claude.id, name: "Claude"))
        let old = try XCTUnwrap(tokens[claude.id])

        let code = try await coordinator.signInAgain(claude.id)
        let refused = await relay.call(as: old, tool: "tell_wearer", arguments: ["text": "x"])
        XCTAssertTrue(refused.isError)
        let after = try record(claude.id)
        XCTAssertEqual(after.mailboxID, claude.mailboxID)
        XCTAssertEqual(after.name, "Claude")
        XCTAssertEqual(after.grant.level(for: .addReminder), .always)
        XCTAssertFalse(after.tellsReasons)
        XCTAssertEqual(activity.entries.map(\.result), [.said])
        XCTAssertNil(after.claimedName)
        XCTAssertEqual(after.signInState(at: clock.now), .waiting(until: code.expiresAt))

        let secrets = try XCTUnwrap(AgentRelayStore(backing: backing.store).secrets(for: claude.id, name: "Claude"))
        XCTAssertNotEqual(secrets.address.secretText, before.address.secretText)
        XCTAssertEqual(secrets.ownerToken, before.ownerToken)
        XCTAssertEqual(secrets.phoneKey.publicKeyBase64URL, before.phoneKey.publicKeyBase64URL)
        let sent = await recorder.signIns
        XCTAssertEqual(sent.map(\.pairing), [.init(code: code.wireText, secret: secrets.address.secretText)])
        XCTAssertEqual(backing.secrets.count, 1)

        try await signIn(claude.id, code, as: "Codex")
        try await call("tell_wearer", "New sign-in", on: claude)
        environment.conversationBusy = false
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From Claude: One", "From Claude: Held on the phone",
                                        "From Claude: Waiting at the relay", "From Claude: New sign-in"])
        XCTAssertEqual(try record(claude.id).claimedName, "Codex")
    }

    /// The relay answered a check-in just before the new sign-in, and the phone reads it just after.
    func testAnAnswerFromBeforeTheNewSignInDoesNotBringTheOldAgentBack() async throws {
        let claude = try await signedIn("Claude")
        await coordinator.checkInNow()
        let coordinator = try XCTUnwrap(coordinator)
        await recorder.holdNextAnswer { _ = try? await coordinator.signInAgain(claude.id) }
        await coordinator.checkInNow()
        XCTAssertFalse(try record(claude.id).signedIn)
        XCTAssertNotNil(coordinator.pairingCode(for: claude.id))
    }

    func testTwoPressesAreOneNewSignIn() async throws {
        let claude = try await signedIn("Claude")
        async let one = coordinator.signInAgain(claude.id)
        async let two = coordinator.signInAgain(claude.id)
        let codes = try await [one, two]
        XCTAssertEqual(codes[0], codes[1])
        let count = await recorder.signIns.count
        XCTAssertEqual(count, 1)
    }

    func testSignInAgainWithNoAnswerKeepsWhatWasThere() async throws {
        let claude = try await signedIn("Claude")
        await coordinator.checkInNow()
        let before = backing.secrets
        await relay.failPhoneCalls(with: .unreachable)
        do { _ = try await coordinator.signInAgain(claude.id); XCTFail("renewed") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.unreachable)) }
        XCTAssertEqual(backing.secrets, before)
        XCTAssertEqual(try record(claude.id).signInState(at: clock.now), .connected)
        XCTAssertNil(coordinator.pairingCode(for: claude.id))
    }

    func testSignInAgainOnAMailboxThatIsGone() async throws {
        let claude = try await signedIn("Claude")
        try await relay.deleteMailbox(as: try XCTUnwrap(AgentRelayStore(backing: backing.store)
            .secrets(for: claude.id, name: "Claude")).credentials)
        do { _ = try await coordinator.signInAgain(claude.id); XCTFail("renewed") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.gone)) }
        XCTAssertEqual(try record(claude.id).standing, .gone)
        do { _ = try await coordinator.signInAgain(UUID()); XCTFail("renewed") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .unknownAddress) }
    }

    func testARelayThatStoppedTheTokensIsSaid() async throws {
        let claude = try await signedIn("Claude")
        await coordinator.checkInNow()
        await relay.stopTokens(mailboxID: claude.mailboxID)
        await coordinator.checkInNow()
        XCTAssertEqual(try record(claude.id).signInState(at: clock.now), .signedOut)
        XCTAssertNil(try record(claude.id).claimedName)
    }

    // MARK: - The code is written nowhere

    /// Every byte of every file in the store's folder and every line of the log, through adding, a
    /// check-in, a new code, a sign-in, a failure and a delete.
    func testTheCodeIsInNoFileAndNoLogLine() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let time = time
        var onDisk = backing.store
        let addresses = folder.appendingPathComponent(AgentRelayStore.fileName), log = folder.appendingPathComponent("activity.json")
        onDisk.readFile = { FileManager.default.fileExists(atPath: addresses.path) ? try Data(contentsOf: addresses) : nil }
        onDisk.writeFile = { if let data = $0 { try data.write(to: addresses) } else { try FileManager.default.removeItem(at: addresses) } }
        activity = AgentActivityLog(backing: .init(read: { nil }, write: { try? $0?.write(to: log) }), clock: { time.now })
        coordinator = AgentRelayCoordinator(store: AgentRelayStore(backing: onDisk), activity: activity, hosted: recorder,
                                            testRelay: InMemoryAgentRelay(clock: { time.now }), clock: clock,
                                            environment: environment, actions: actions)
        let lines = Lines()
        let tap = PrivacyLog.addTap { _, line in lines.add(line) }
        defer { PrivacyLog.removeTap(tap) }

        var secret: [String] = []
        func check(_ step: String) throws {
            var written = Data()
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                written.append(try Data(contentsOf: file))
            }
            XCTAssertFalse(written.isEmpty, step)
            written.append(Data(lines.all.joined(separator: "\n").utf8))
            for text in secret { XCTAssertNil(written.range(of: Data(text.utf8)), step) }
        }
        func remember(_ code: AgentPairingCode, _ id: UUID) throws {
            secret += [code.wireText, code.displayText, code.spokenText]
            let kept = try AgentRelayStore(backing: onDisk).secrets(for: id, name: "x")
            secret.append(try XCTUnwrap(kept).address.secretText)
        }

        let new = try await coordinator.add(name: "Claude")
        try remember(new.code, new.record.id)
        try check("added")
        await coordinator.checkInNow()
        try check("checked in")
        let made = try await coordinator.newCode(for: new.record.id)
        let second = try XCTUnwrap(made)
        try remember(second, new.record.id)
        try check("new code")
        try await signIn(new.record.id, second)
        try await call("tell_wearer", "Hello", on: new.record)
        await coordinator.checkInNow()
        try check("signed in")
        await relay.failPhoneCalls(with: .unreachable)
        _ = try? await coordinator.signInAgain(new.record.id)
        await coordinator.checkInNow()
        await relay.failPhoneCalls(with: nil)
        try await coordinator.delete(new.record.id)
        try check("deleted")
        XCTAssertFalse(lines.all.isEmpty, "the log was being read")
        // Nor in the keychain, for as long as there was an item.
        for item in backing.everySecretWritten {
            for code in [new.code, second] { XCTAssertNil(item.range(of: Data(code.wireText.utf8))) }
        }
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        func add(_ line: String) { lock.lock(); kept.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return kept }
    }

    // MARK: - Deleting

    func testDeleteWithNoConnectionIsFinishedLater() async throws {
        let claude = try await signedIn("Claude")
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
        do { _ = try await coordinator.add(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.unreachable)) }
        XCTAssertTrue(coordinator.records.isEmpty)
        XCTAssertEqual(backing.secrets.count, 1)
        await relay.failPhoneCalls(with: .proofRefused)
        do { _ = try await coordinator.add(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .relay(.proofRefused)) }
        XCTAssertEqual(backing.secrets.count, 1, "a refusal made nothing")
        await relay.failPhoneCalls(with: nil)
        await coordinator.checkInNow()
        XCTAssertTrue(backing.secrets.isEmpty)
    }

    func testDeletingWithdrawsItsQuestions() async throws {
        environment.glassesWorn = false
        let claude = try await signedIn("Claude")
        try await call("add_reminder", "One", on: claude, when: tomorrow)
        await coordinator.checkInNow()
        try await coordinator.delete(claude.id)
        XCTAssertEqual(actions.withdrawn.count, 1)
        XCTAssertTrue(coordinator.pendingAsks.isEmpty)
    }

    func testRenameChangesWhatIsSaid() async throws {
        let claude = try await signedIn("Claude")
        try coordinator.rename(claude.id, to: "desk")
        try await call("tell_wearer", "Hello", on: claude)
        await coordinator.checkInNow()
        XCTAssertEqual(actions.spoken, ["From desk: Hello"])
    }

    // MARK: - Standing, proof and reasons

    func testAPausedMailbox() async throws {
        let claude = try await signedIn("Claude")
        try await call("tell_wearer", "Before", on: claude)
        await relay.setPaused(true, mailboxID: claude.mailboxID)
        await coordinator.checkInNow()
        XCTAssertEqual(coordinator.records.first?.standing, .paused)
        XCTAssertEqual(actions.spoken, ["From Claude: Before"])
        // Paused: the proof goes with every check-in, so a renewed subscription is noticed.
        let proof = await recorder.checkIns.last?.proof
        XCTAssertNotNil(proof)
    }

    func testTheProofIsSentWeekly() async throws {
        _ = try await signedIn("Claude")
        await coordinator.checkInNow()
        time.advance(AgentRelayLimits.proofResendInterval)
        await coordinator.checkInNow()
        await coordinator.checkInNow()
        let sent = await recorder.checkIns.map { $0.proof != nil }
        XCTAssertEqual(sent, [false, true, false])
    }

    func testAMailboxTheRelayNoLongerHas() async throws {
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        let claude = try await signedIn("Claude")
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
        do { _ = try await coordinator.add(name: "desk"); XCTFail("made") }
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
        do { _ = try await coordinator.add(name: "Claude"); XCTFail("made") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.unavailable(.noRelay))) }
    }

    func testTheDeveloperTestRelay() async throws {
        environment.relayHost = ""
        environment.testRelayOn = true
        environment.facts = .none
        let desk = try await coordinator.add(name: "desk").record
        XCTAssertTrue(desk.isOnTestRelay)
        let reply = await coordinator.sendTestCall(to: desk.id, tool: .tellWearer, text: "The build passed.")
        XCTAssertEqual(reply, .told("Queued for the wearer's phone. Not yet heard.", signedIn: true))
        XCTAssertEqual(actions.spoken, ["From desk: The build passed."])
        XCTAssertEqual(try record(desk.id).claimedName, AgentRelayCoordinator.testAgentName)
        let second = await coordinator.sendTestCall(to: desk.id, tool: .tellWearer, text: "Again.")
        XCTAssertEqual(second, .told("Queued for the wearer's phone. Not yet heard.", signedIn: false))
        // Signing in again stops the test agent as it would any other, and the next call uses the new code.
        try await coordinator.signInAgain(desk.id)
        let third = await coordinator.sendTestCall(to: desk.id, tool: .tellWearer, text: "Third.")
        XCTAssertEqual(third, .told("Queued for the wearer's phone. Not yet heard.", signedIn: true))
        try await coordinator.signInAgain(desk.id)
        await clock.advance(600)
        let late = await coordinator.sendTestCall(to: desk.id, tool: .tellWearer, text: "Late.")
        XCTAssertEqual(late, .needsCode)
        let nobody = await coordinator.sendTestCall(to: UUID(), tool: .tellWearer, text: "x")
        XCTAssertEqual(nobody, .notOnTestRelay)
        let hosted = await recorder.makes.count
        XCTAssertEqual(hosted, 0, "nothing went to the hosted client")
        environment.testRelayOn = false
        environment.relayHost = "relay.example.test"
        await coordinator.checkInNow()
        do { _ = try await coordinator.signInAgain(desk.id); XCTFail("renewed") }
        catch { XCTAssertEqual(error as? AgentRelayCoordinator.Problem, .blocked(.unavailable(.noRelay))) }
        let checkIns = await recorder.checkIns.count
        XCTAssertEqual(checkIns, 0)
    }

    func testAutomaticCheckInsAreSpacedOut() async throws {
        _ = try await signedIn("Claude")
        await coordinator.checkInIfDue()
        let second = await coordinator.checkInIfDue()
        XCTAssertEqual(second, .skipped)
        time.advance(60)
        await coordinator.checkInIfDue()
        let count = await recorder.checkIns.count
        XCTAssertEqual(count, 2)
    }

    func testAFailedCheckInChangesNothing() async throws {
        let claude = try await signedIn("Claude")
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

    // MARK: - Pictures

    private func picture(_ note: String? = "the error on this screen") -> OutgoingPicture {
        OutgoingPicture(jpeg: Data([0xff, 0xd8, 0xff, 1, 2, 3]), note: note, sentAt: time.now)
    }

    /// An agent that is signed in, and allowed to see pictures, with the phone knowing both.
    private func seesPictures(_ name: String) async throws -> AgentRelayRecord {
        let record = try await signedIn(name)
        try coordinator.setLevel(.always, for: .seePicture, on: record.id)
        await settle()
        await coordinator.checkInNow()
        return try self.record(record.id)
    }

    func testAnAgentGetsPicturesOnlyOnceItMaySeeThem() async throws {
        let claude = try await signedIn("Claude")
        await coordinator.checkInNow()
        XCTAssertTrue(coordinator.pictureAgents.isEmpty)
        let early = await coordinator.sendPicture(picture(), to: claude.id)
        XCTAssertEqual(early, .notAllowed)
        let sent = await recorder.pictures
        XCTAssertTrue(sent.isEmpty)

        try coordinator.setLevel(.always, for: .seePicture, on: claude.id)
        await settle()
        XCTAssertEqual(coordinator.pictureAgents.map(\.name), ["Claude"])
    }

    func testAPictureGoesSealedAndTheAgentSeesIt() async throws {
        let claude = try await seesPictures("Claude")
        let result = await coordinator.sendPicture(picture(), to: claude.id)
        XCTAssertEqual(result, .sent)

        let sealed = await recorder.pictures
        XCTAssertEqual(sealed.count, 1)
        XCTAssertNil(sealed[0].range(of: Data("error on this screen".utf8)), "the relay is handed a sealed box")

        let token = try XCTUnwrap(tokens[claude.id])
        let reply = await relay.call(as: token, tool: "see_picture", arguments: [:])
        XCTAssertFalse(reply.isError)
        XCTAssertEqual(reply.jpeg, Data([0xff, 0xd8, 0xff, 1, 2, 3]))
        XCTAssertEqual(reply.text, "the error on this screen")

        let entry = try XCTUnwrap(activity.entries.first { $0.result == .pictureSent })
        XCTAssertEqual(entry.addressName, "Claude")
        XCTAssertEqual(entry.input, "the error on this screen")
    }

    func testTurningItOffDeletesThePictureAtTheRelay() async throws {
        let claude = try await seesPictures("Claude")
        _ = await coordinator.sendPicture(picture(), to: claude.id)
        try coordinator.setLevel(.never, for: .seePicture, on: claude.id)
        await settle()
        XCTAssertTrue(coordinator.pictureAgents.isEmpty)
        try coordinator.setLevel(.always, for: .seePicture, on: claude.id)
        await settle()
        let token = try XCTUnwrap(tokens[claude.id])
        let reply = await relay.call(as: token, tool: "see_picture", arguments: [:])
        XCTAssertTrue(reply.isError)
        XCTAssertNil(reply.jpeg)
    }

    func testAPictureIsGoneAfterADay() async throws {
        let claude = try await seesPictures("Claude")
        _ = await coordinator.sendPicture(picture(), to: claude.id)
        time.advance(24 * 3600)
        let token = try XCTUnwrap(tokens[claude.id])
        let reply = await relay.call(as: token, tool: "see_picture", arguments: [:])
        XCTAssertNil(reply.jpeg)
    }

    func testNothingIsSentWithAgentModeOff() async throws {
        let claude = try await seesPictures("Claude")
        environment.agentModeOn = false
        let result = await coordinator.sendPicture(picture(), to: claude.id)
        XCTAssertEqual(result, .notAllowed)
        let sent = await recorder.pictures
        XCTAssertTrue(sent.isEmpty)
    }
}
