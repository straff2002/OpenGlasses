import Combine
import EventKit
import Foundation
import UIKit
import UserNotifications

/// The app side of the wearer's own agents (Plan OB P2, P2b). Every decision is in
/// `AgentRelayCoordinator`; this gives it the glasses, the voice, the lists and the clock, and tells
/// it when something changed.
extension AppState {

    /// What the Your agents screens read and call.
    var agentRelay: AgentRelayCoordinator { agentRelayWiring.coordinator }

    /// Where `send_picture` finds the agents and computers a picture can go to.
    var pictureSender: any PictureSending { agentRelayWiring.pictures }

    func startAgentRelay() { agentRelayWiring.start() }

    /// Whether something the wearer isn't waiting at the app for may be said now: by an agent's rules
    /// for speaking, whether or not the wearer has any agents.
    var maySpeakUnprompted: Bool { agentRelayWiring.maySpeakNow }

    /// Why a notification may not be said aloud now, or nil. The wearer chose the app it came from, so
    /// unlike `maySpeakUnprompted` it is said with Avenkin in the background and not listening.
    func notificationRefusal(sayingAnother: Bool) -> NotificationReadout.Refusal? {
        agentRelayWiring.notificationRefusal(asleep: assistantAsleep, sayingAnother: sayingAnother)
    }

    /// In front, or a voice session is running.
    var isInFrontOrListening: Bool { agentRelayWiring.isInUse }

    /// Puts an agent's words on the conversation on screen and in History, under its name. Shown only:
    /// they are never sent to a model.
    func showAgentWords(_ text: String, from name: String) {
        // Conversation history off, or a private conversation open: nothing is stored. The private one
        // is not given it either, since its transcript is what the model is sent.
        guard persistsConversation, !Config.hipaaMode else { return }
        conversationStore.addAgentMessage(text, from: name, mode: currentMode.rawValue, personaId: activePersona?.id)
    }

    /// Registered beside the notification delegate, so a press that launches the app finds it.
    func registerAgentApprovalHandler() {
        NotificationActionHub.shared.register(categoryID: AgentApprovalNotice.category.id) { [weak self] press in
            guard let answer = AgentApprovalNotice.answer(from: press) else { return }
            self?.agentRelayWiring.answered(answer.askID, allow: answer.allow)
        }
    }

    /// A check-in during the shared background wake. Nothing is said in it.
    func agentRelayBackgroundParticipant() -> BackgroundWorkParticipant {
        BackgroundWorkParticipant(
            id: "agent-check-in",
            minimumSeconds: 5,
            nextWake: { [weak self] now in self?.agentRelayWiring.nextBackgroundCheckIn(now: now) },
            run: { [weak self] _ in await self?.agentRelayWiring.checkInInBackground() ?? .nothingToDo })
    }
}

/// Builds the coordinator and feeds it. One per app, made by `AppState`.
@MainActor
final class AgentRelayWiring {

    let coordinator: AgentRelayCoordinator
    let pictures: PictureSender
    /// The wearer's computers a picture can go to over their own network (Plan IC).
    let computers = PairedComputerStore()
    let computerClient: any ComputerClient = HTTPComputerClient()
    /// What is left for the wearer on those computers.
    let computerMessages: ComputerMessages
    /// What agents on those computers are waiting to hear from the wearer.
    let computerQuestions: ComputerQuestions
    /// Notifications from those computers, for when Avenkin is neither open nor listening.
    let computerPush: ComputerPush

    /// How often a background wake is asked for. iOS decides when one comes.
    static let backgroundInterval: TimeInterval = 30 * AgentRelayLimits.minute

    /// Agent Mode on, and not Medical Compliance. "Connect your own agents" is the relay's switch and
    /// no part of this: a computer is paired by its own code and reached over the wearer's network.
    static var computersAllowed: Bool { Config.agentModeEnabled && !Config.hipaaMode }

    private weak var app: AppState?
    private let environment: LiveAgentRelayEnvironment
    private var watches = Set<AnyCancellable>()

    /// The app can speak, not through the phone's own speaker, and nothing else is being said or heard.
    var maySpeakNow: Bool {
        environment.canSpeak && environment.routeAllowsSpeech && !environment.conversationBusy
            && !environment.audioSettling
    }

    /// See `AppState.notificationRefusal(sayingAnother:)`.
    func notificationRefusal(asleep: Bool, sayingAnother: Bool) -> NotificationReadout.Refusal? {
        NotificationReadout.refusal(asleep: asleep, routeAllowsSpeech: environment.routeAllowsSpeech,
                                    sayingAnother: sayingAnother, busy: environment.conversationBusy,
                                    settling: environment.audioSettling)
    }

    init(appState: AppState) {
        app = appState
        let environment = LiveAgentRelayEnvironment(app: appState)
        self.environment = environment
        let actions = LiveAgentRelayActions(app: appState, environment: environment)
        coordinator = AgentRelayCoordinator(
            store: AgentRelayStore(), activity: AgentActivityLog(), hosted: HTTPAgentRelayClient(),
            testRelay: InMemoryAgentRelay(), clock: LiveAgentRelayClock(), environment: environment,
            actions: actions)
        pictures = PictureSender(relay: coordinator, computers: computers, client: computerClient,
                                 computersAllowed: { Self.computersAllowed })
        computerMessages = ComputerMessages(
            store: computers, client: computerClient, environment: environment, actions: actions,
            isOn: { Self.computersAllowed && Config.computerMessagesEnabled },
            mayFetch: { environment.inUse })
        computerQuestions = ComputerQuestions(
            store: computers, client: computerClient, environment: environment, actions: actions, asking: actions,
            isOn: { Self.computersAllowed && Config.computerMessagesEnabled },
            isInFront: { UIApplication.shared.applicationState == .active })
        computerMessages.questions = computerQuestions
        computerMessages.takeUp = { run, computer in
            let session = AgentSessionService.shared
            guard let agents = session.computers, !agents.hasEnded(run.id, on: computer) else { return }
            session.takeUp(AgentRun(id: run.id, harness: .computer, prompt: run.question,
                                    project: run.session.isEmpty ? nil : run.session, status: .running,
                                    startedAt: run.startedAt), on: agents.harness(for: computer))
        }
        computerPush = ComputerPush(
            store: computers, computers: computerClient,
            isOn: { Self.computersAllowed && Config.computerNotificationsEnabled },
            quiet: {
                let settings = MyDayDeliverySettings.current
                return settings.quietHoursEnabled ? (settings.quietStartMinutes, settings.quietEndMinutes) : nil
            },
            quietSpells: { MyDayDeliverySettings.current.quietSpells(now: Date(), calendar: .current) })
        computerMessages.answered = { [weak computerPush] id in computerPush?.clearShown(from: id) }
        computerQuestions.answered = { [weak computerMessages] in computerMessages?.expectMore() }
    }

    var isInUse: Bool { environment.inUse }

    /// Starts listening for what changes a decision. Called once at launch.
    func start() {
        guard let app, watches.isEmpty else { return }
        let coordinator = coordinator
        let computerMessages = computerMessages
        let computerQuestions = computerQuestions
        let computerPush = computerPush

        // Before the signals below, so the decision they lead to already knows the audio is settling.
        environment.audioWillChange()
        app.$isConnected.removeDuplicates().filter { $0 }
            .sink { [environment] _ in environment.audioWillChange() }
            .store(in: &watches)

        // `@Published` sends before the value is stored, and a turn changes several at once: wait for
        // them to settle, then read them all.
        let signals: [AnyPublisher<Void, Never>] = [
            app.glassesService.$isWorn.map { _ in }.eraseToAnyPublisher(),
            app.$isConnected.map { _ in }.eraseToAnyPublisher(),
            app.$isProcessing.map { _ in }.eraseToAnyPublisher(),
            app.$isListening.map { _ in }.eraseToAnyPublisher(),
            app.$assistantAsleep.map { _ in }.eraseToAnyPublisher(),
            app.speechService.$isSpeaking.map { _ in }.eraseToAnyPublisher(),
            app.wakeWordService.$isListening.map { _ in }.eraseToAnyPublisher(),
            app.geminiLiveSession.$isActive.map { _ in }.eraseToAnyPublisher(),
            app.openAIRealtimeSession.$isActive.map { _ in }.eraseToAnyPublisher(),
            app.toolConfirmationCoordinator.$pending.map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(signals)
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { _ in
                Task { await coordinator.environmentChanged() }
                Task {
                    await computerMessages.deliver()
                    await computerQuestions.deliver()
                }
            }
            .store(in: &watches)

        // Agent Mode, Medical Compliance, the host and the test relay are all settings.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { [environment] _ in environment.availability }
            .prepend(environment.availability)
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                Task {
                    await coordinator.environmentChanged()
                    await coordinator.checkInIfDue()
                }
            }
            .store(in: &watches)

        // The switch and what it rests on, quiet hours, and the computers themselves.
        let notificationSettings = {
            [String(Self.computersAllowed), String(Config.computerNotificationsEnabled),
             String(describing: MyDayDeliverySettings.current)]
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in notificationSettings() }
            .prepend(notificationSettings())
            .removeDuplicates()
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { _ in Task { await computerPush.sync() } }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: ShiftStore.didChange)
            .receive(on: DispatchQueue.main)
            .sink { _ in Task { await computerPush.sync() } }
            .store(in: &watches)
        computers.$computers.map { $0.map(\.id) }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in Task { await computerPush.sync() } }
            .store(in: &watches)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [environment] _ in
                environment.audioWillChange()
                Task {
                    await coordinator.checkInIfDue()
                    // Even when no check-in was due: the app may speak again.
                    await coordinator.environmentChanged()
                }
                computerMessages.startOver()
                Task {
                    await computerMessages.check()
                    await computerPush.sync()
                }
            }
            .store(in: &watches)

        Timer.publish(every: ComputerMessages.interval, tolerance: 5, on: .main, in: .common)
            .autoconnect()
            .sink { _ in Task { await computerMessages.check() } }
            .store(in: &watches)

        Timer.publish(every: AgentRelayCoordinator.sessionCheckInInterval, tolerance: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [environment] _ in
                guard environment.voiceSessionRunning else { return }
                Task { await coordinator.checkInIfDue() }
            }
            .store(in: &watches)
    }

    /// An answer pressed on a notification. Don't allow does not open the app, so the few seconds
    /// iOS gives it are asked to last until the relay has been told.
    func answered(_ askID: String, allow: Bool) {
        let time = SystemBackgroundTasks()
        let running = time.begin(name: "agent-answer")
        Task {
            await coordinator.answer(askID, allow: allow)
            await coordinator.followUp?.value
            time.end(running)
        }
    }

    // MARK: - Background

    /// nil with no agent or the feature unavailable, so nothing is asked of iOS.
    func nextBackgroundCheckIn(now: Date) -> Date? {
        guard environment.availability.isAvailable, !coordinator.records.isEmpty else { return nil }
        guard let last = coordinator.records.compactMap(\.lastCheckIn).max() else { return now }
        return max(now, last.addingTimeInterval(Self.backgroundInterval))
    }

    func checkInInBackground() async -> BackgroundWorkOutcome {
        // A background wake says nothing. Beside a running voice session, what came is held for that
        // session's next pause.
        switch await coordinator.checkInIfDue(deliver: !environment.canSpeak) {
        case .skipped: return .nothingToDo
        case .done(let new): return new > 0 ? .didWork : .nothingToDo
        case .failed: return .failed
        }
    }
}

/// One wake-up, while the app runs.
@MainActor
final class LiveAgentRelayClock: AgentRelayClock {
    private var waiting: Task<Void, Never>?

    var now: Date { Date() }

    func wake(at date: Date?, perform: @escaping @MainActor () async -> Void) {
        waiting?.cancel()
        waiting = nil
        guard let date else { return }
        waiting = Task {
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            // On its own: what it does sets the next wake, which cancels this one.
            Task { await perform() }
        }
    }
}

@MainActor
final class LiveAgentRelayEnvironment: AgentRelayEnvironment {
    private weak var app: AppState?
    private var audioChangedAt: Date?
    /// An agent's or a computer's words are being said or asked: the other one waits for them.
    fileprivate(set) var agentLineOpen = false

    init(app: AppState) { self.app = app }

    /// The app came forward or the glasses connected: the listener is about to be started again.
    func audioWillChange() { audioChangedAt = Date() }

    var audioSettling: Bool {
        AgentSpeechSettling.isSettling(since: audioChangedAt,
                                       audioChanging: app?.wakeWordService.isAudioChanging ?? false, now: Date())
    }

    var agentModeOn: Bool { Config.agentModeEnabled }
    var medicalMode: Bool { Config.hipaaMode }
    var relayHost: String { Config.agentRelayHost }
    var testRelayOn: Bool { Config.agentRelayUsesOnPhoneTest }
    var switchedOn: Bool { Config.agentAddressesEnabled }
    var fieldAssistOn: Bool { Config.fieldAssistActive }
    var phoneLocked: Bool { !UIApplication.shared.isProtectedDataAvailable }
    var glassesWorn: Bool? { app?.glassesService.isWorn }

    var routeAllowsSpeech: Bool { AgentSpeechRoute.maySpeakNow }

    var inQuietHours: Bool {
        MyDayDeliveryPolicy.isQuiet(at: Date(), calendar: .autoupdatingCurrent, settings: MyDayDeliverySettings.current)
    }

    var availability: AgentRelayAvailability {
        AgentRelayAvailability.decide(agentModeOn: agentModeOn, medicalMode: medicalMode,
                                      host: relayHost, testRelayOn: testRelayOn, switchedOn: switchedOn)
    }

    /// The wake word is listening, or a live conversation is open.
    var voiceSessionRunning: Bool {
        guard let app else { return false }
        return app.wakeWordService.isListening || app.inConversation
            || app.geminiLiveSession.isActive || app.openAIRealtimeSession.isActive
    }

    /// In front or listening: what arrives now is said or shown.
    var inUse: Bool { UIApplication.shared.applicationState == .active || voiceSessionRunning }

    /// Asleep, an agent's message goes to the list: the wearer has asked not to be spoken to.
    var canSpeak: Bool {
        guard let app, !app.assistantAsleep else { return false }
        return UIApplication.shared.applicationState == .active || voiceSessionRunning
    }

    /// A live conversation is one long turn: an agent's words are not put into it.
    var conversationBusy: Bool {
        guard let app else { return true }
        return agentLineOpen || app.isProcessing || app.isListening || app.inConversation || app.speechService.isSpeaking
            || app.geminiLiveSession.isActive || app.openAIRealtimeSession.isActive
            || app.toolConfirmationCoordinator.pending != nil
    }

    func subscription() async -> AgentRelaySubscription {
        var found = AgentRelaySubscription.none
        let licences = LicenseService.shared
        if let licence = licences.activeLicense, let code = licences.storedCode {
            found.licence = .init(expiresAt: licence.expires)
            found.proof = .init(kind: .teamLicence, token: code)
        }
        if let store = await StoreKitService.longestActiveSubscription() {
            found.store = .init(originalTransactionID: String(store.originalTransactionID),
                                expiresAt: store.expiration, revokedAt: nil)
            found.proof = .init(kind: .appStore, token: store.signedTransaction)
        }
        return found
    }
}

@MainActor
final class LiveAgentRelayActions: AgentRelayActions {
    /// What the queue files a listed message under.
    static let listSource = "agent-address"
    /// Names the consent card. Not a tool.
    static let confirmationName = "agent_address"

    private weak var app: AppState?
    private let environment: LiveAgentRelayEnvironment
    private var asking: String?
    private var withdrew = false
    fileprivate var ranOutOfTime = false
    /// The microphone was opened for the answer, so it is this that closes it.
    private var openedMicrophone = false

    init(app: AppState, environment: LiveAgentRelayEnvironment) {
        self.app = app
        self.environment = environment
    }

    func say(_ line: String) async -> AgentSpokenResult {
        guard let app else { return .notSaid }
        environment.agentLineOpen = true
        defer { environment.agentLineOpen = false }
        return AgentSpokenResult(await app.speechService.speakReporting(line, source: .agent))
    }

    func list(_ line: String) async {
        app?.agentNotificationQueue.list(message: line, source: Self.listSource)
    }

    func postMessage(_ text: String, from addressName: String) {
        AgentMessageNotification.postToCenter(AgentMessageNotification.request(from: addressName, message: text))
    }

    func showInConversation(_ text: String, from addressName: String) {
        app?.showAgentWords(text, from: addressName)
    }

    func addNote(_ text: String, from addressName: String) async -> Bool {
        AgentSavedNotes.add(text, from: addressName)
        return true
    }

    func setReminder(_ text: String, when: Date, from addressName: String) async -> Bool {
        guard let store = app?.eventKitStore, when > Date() else { return false }
        // iOS asks for Reminders only with the app in front.
        if UIApplication.shared.applicationState == .active {
            guard (try? await store.requestRemindersAccess()) == true else { return false }
        } else {
            guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return false }
        }
        do {
            try store.saveReminder(title: text, dueDate: when, hasTime: true,
                                   notes: String(localized: "From \(addressName)"))
            return true
        } catch { return false }
    }

    // MARK: - Asking by voice

    /// Through the same card, prompt and spoken yes or no as every other remote action.
    func askByVoice(_ ask: AgentRelayAsk) async -> AgentVoiceAnswer {
        guard let app, app.toolConfirmationCoordinator.pending == nil else { return .notAsked }
        environment.agentLineOpen = true
        defer { environment.agentLineOpen = false }
        asking = ask.id
        withdrew = false
        openedMicrophone = false
        let microphone = Task { _ = await self.openMicrophone(for: ask.id) }
        let outcome = await app.toolConfirmationCoordinator.requestConfirmation(
            toolName: Self.confirmationName, summary: ask.summary,
            source: .agentAddress(id: ask.addressID, name: ask.addressName), spokenPrompt: ask.question)
        let answer: AgentVoiceAnswer
        if withdrew {
            answer = .withdrawn
        } else {
            switch outcome {
            case .approved: answer = .allowed
            case .declined: answer = .refused
            case .busy: answer = .notAsked
            }
        }
        asking = nil
        microphone.cancel()
        await closeMicrophone()
        return answer
    }

    private func closeMicrophone() async {
        guard let app, openedMicrophone else { return }
        openedMicrophone = false
        // Still open for this answer, and not already answering something else that was said.
        if app.inConversation, !app.isProcessing {
            app.transcriptionService.stopRecording()
            await app.returnToWakeWord()
        }
    }

    func withdrawVoiceAsk(_ id: String) {
        guard asking == id, let coordinator = app?.toolConfirmationCoordinator,
              coordinator.pending?.toolName == Self.confirmationName else { return }
        withdrew = true
        coordinator.resolve(false)
    }

    /// Opens the microphone once the question has been said, so the wearer can answer without the wake
    /// word. The question itself is spoken by the confirmation surface.
    private func openMicrophone(for id: String) async -> Bool {
        guard let app else { return false }
        guard await waits(upTo: 10, until: { app.speechService.isSpeaking }),
              await waits(upTo: 90, until: { !app.speechService.isSpeaking }),
              asking == id, app.toolConfirmationCoordinator.pending?.toolName == Self.confirmationName,
              !app.inConversation, !app.isListening, !app.isProcessing, !app.assistantAsleep,
              !app.geminiLiveSession.isActive, !app.openAIRealtimeSession.isActive else { return false }
        openedMicrophone = true
        app.inConversation = true
        app.isListening = true
        app.transcriptionService.startRecording()
        app.updateLiveActivity()
        return true
    }

    private func waits(upTo seconds: Int, until condition: () -> Bool) async -> Bool {
        for _ in 0..<(seconds * 10) {
            if condition() { return true }
            guard !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    // MARK: - Asking by notification

    func postApproval(_ ask: AgentRelayAsk) async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        default: return false
        }
        let request = UNNotificationRequest(identifier: AgentApprovalNotice.requestID(for: ask.id),
                                            content: AgentApprovalNotice.content(for: ask), trigger: nil)
        do {
            try await center.add(request)
            return true
        } catch { return false }
    }

    func withdrawApproval(_ id: String) {
        let request = [AgentApprovalNotice.requestID(for: id)]
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: request)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: request)
    }
}

// MARK: - Questions from an agent on a computer

extension LiveAgentRelayActions: ComputerQuestionAsking {
    /// How long a question stays on the phone's card. It keeps anything else from being asked, so it goes
    /// when nobody answers; opening the app brings it back.
    private static let questionTime: Duration = .seconds(120)

    func ask(_ prompt: ComputerQuestionPrompt) async -> ComputerQuestionOutcome {
        guard let app, app.toolConfirmationCoordinator.pending == nil, asking == nil else { return .notAsked }
        let coordinator = app.toolConfirmationCoordinator
        environment.agentLineOpen = true
        defer { environment.agentLineOpen = false }
        asking = prompt.id
        withdrew = false
        openedMicrophone = false
        ranOutOfTime = false
        let microphone = Task {
            guard prompt.aloud, await self.openMicrophone(for: prompt.id) else { return }
            coordinator.takeSpokenWords()
        }
        let clock = Task {
            guard (try? await Task.sleep(for: Self.questionTime)) != nil, self.asking == prompt.id,
                  coordinator.pending?.toolName == Self.confirmationName else { return }
            self.ranOutOfTime = true
            coordinator.resolve(false)
        }
        let outcome = await coordinator.requestAnswer(
            toolName: Self.confirmationName, text: prompt.text, line: prompt.line,
            source: .agentAddress(id: prompt.computer, name: prompt.asker), aloud: prompt.aloud)
        asking = nil
        microphone.cancel()
        clock.cancel()
        await closeMicrophone()
        switch outcome {
        case .answered(let words): return .answered(words)
        case .busy: return .notAsked
        case .declined: return withdrew ? .withdrawn : ranOutOfTime ? .unanswered : .declined
        }
    }

    func withdrawQuestion(_ id: String) { withdrawVoiceAsk(id) }
}
