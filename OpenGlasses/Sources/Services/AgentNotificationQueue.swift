import Foundation
import UserNotifications

/// Queues agent notifications when glasses are disconnected, delivers them
/// when glasses reconnect — after checking relevance of older items.
///
/// Flow:
/// 1. Agent task produces a result that needs user attention
/// 2. If glasses connected → speak immediately + listen for response
/// 3. If glasses disconnected → queue notification with timestamp + context
///    Connected with the sound coming out of the phone's own speaker, it is a notification instead
///    and is not said later, unless Speaker Mode is on (`AgentSpeechRoute`)
/// 4. On glasses reconnect → review queue, discard stale items, deliver relevant ones
@MainActor
class AgentNotificationQueue: ObservableObject {
    @Published var pendingCount: Int = 0

    struct QueuedNotification: Codable, Identifiable {
        let id: String
        let message: String
        let source: String       // Which task/trigger produced this
        let personaId: String?   // Which persona/agent produced this (nil = default)
        let personaName: String? // Display name for "Claude here — ..."
        let createdAt: Date
        let priority: Priority
        var delivered: Bool = false
        /// To be read, never said by this queue or given to its summary (Plan OB P2): a message from
        /// one of the wearer's agent addresses. nil, in queues saved before it, is false.
        var listOnly: Bool?
        /// Posted as a notification because it would have been said through the phone's own speaker,
        /// so it is not said later. nil, in queues saved before it, is false.
        var notified: Bool?

        /// Waiting to be said.
        var isSayable: Bool { !delivered && listOnly != true && notified != true }

        /// Shared with the notification digest (Plan BZ) — same raw values, so persisted
        /// queue JSON keeps decoding; same staleness numbers, covered by this queue's tests.
        typealias Priority = NotificationPriority

        /// Whether this notification is still relevant based on age.
        var isStale: Bool {
            priority.isStale(age: Date().timeIntervalSince(createdAt))
        }
    }

    private var queue: [QueuedNotification] = []
    private let storageURL: URL

    /// What is still queued and not delivered — the Evening Check-in's agent-result row reads it
    /// (Plan LE P1).
    var pendingNotifications: [QueuedNotification] { queue.filter { !$0.delivered } }

    /// False when an agent would be heard from the phone's own speaker; tests replace it.
    var maySpeak: () -> Bool = { AgentSpeechRoute.maySpeakNow }
    /// Where a message kept off the speaker is posted; tests replace it.
    var postNotification: (UNNotificationRequest) -> Void = { AgentMessageNotification.postToCenter($0) }

    weak var appState: AppState? {
        didSet { noticeMode.hands = appState.map { Self.noticeModeHands($0) } }
    }

    /// The mode that spoke a result, on loan while the wearer answers it (`NoticeMode`).
    let noticeMode = NoticeModeKeeper()

    /// A reply's mode, model and prompt are borrowed: nothing here stores the wearer's choice.
    private static func noticeModeHands(_ appState: AppState) -> NoticeModeKeeper.Hands {
        NoticeModeKeeper.Hands(
            modeInUse: { [weak appState] in appState?.activePersona },
            savedMode: { id in Config.enabledPersonas.first { $0.id == id } },
            inConversation: { [weak appState] in appState?.inConversation ?? false },
            setMode: { [weak appState] in appState?.activePersona = $0 },
            borrowModel: { Config.borrowPersonaModel($0) },
            returnModel: { Config.returnModel($0) },
            borrowPrompt: { Config.borrowPrompt($0) },
            returnPrompt: { Config.returnPrompt($0) },
            modelInUseChanged: { [weak appState] in appState?.llmService.refreshActiveModel() })
    }

    /// Plan BZ: fires when a notification is queued (not delivered immediately), so the
    /// digest can aggregate it. Wired by AppState.
    var onQueued: ((QueuedNotification) -> Void)?

    /// The activity trail (Plan IW P1). A message spoken straight away never reaches the digest,
    /// so it is recorded here as something the assistant told the wearer. Wired by AppState.
    var activityRecorder: ActivityRecording?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        storageURL = docs.appendingPathComponent("agent_notification_queue.json")
        load()
    }

    // MARK: - Queue Management

    /// Whether a message enqueued now would be said straight away: glasses connected, worn and
    /// idle. The goal check-ins (Plan IW P2) ask before they decide to speak, so a check-in that
    /// would only be queued goes to the digest once rather than twice. An open interpreter holds
    /// everything: what the wearer is told isn't for the person in front of them.
    var canDeliverImmediately: Bool {
        guard let appState else { return false }
        return appState.isConnected && !appState.glassesIdle && !appState.isProcessing && !appState.isListening
            && !appState.geminiLiveSession.interpreterIsOpen
    }

    /// Add a notification to the queue. If glasses are connected, deliver immediately.
    func enqueue(message: String, source: String, priority: QueuedNotification.Priority = .medium, personaId: String? = nil, personaName: String? = nil) {
        guard appState != nil else { return }

        // Check chattiness — quiet mode suppresses non-high notifications
        if Config.agentChattiness == .quiet && priority != .high { return }

        if canDeliverImmediately {
            // Glasses connected, worn, and idle — deliver immediately
            Task {
                await deliverImmediately(message: message, waitForResponse: priority != .low, personaId: personaId, personaName: personaName, source: source)
            }
        } else {
            // Queue for later
            let notification = QueuedNotification(
                id: UUID().uuidString,
                message: message,
                source: source,
                personaId: personaId,
                personaName: personaName,
                createdAt: Date(),
                priority: priority
            )
            queue.append(notification)
            pendingCount = queue.filter { !$0.delivered }.count
            save()
            onQueued?(notification)
            // The message is what the agent has to tell the wearer and the source label is
            // free-form caller text, so the queue records the priority band and how deep the
            // queue got — which is what a "it never spoke" or "it spoke twice" report needs.
            PrivacyLog.agent(.notifications, .queued,
                             priority: PrivacyToken(priority.rawValue),
                             count: pendingCount, characters: message.count)
        }
    }

    /// Post a message instead of saying it through the phone's own speaker, and keep it on the list.
    func notify(message: String, source: String, priority: QueuedNotification.Priority = .medium,
                personaId: String? = nil, personaName: String? = nil) {
        var notification = QueuedNotification(id: UUID().uuidString, message: message, source: source,
                                              personaId: personaId, personaName: personaName,
                                              createdAt: Date(), priority: priority)
        notification.notified = true
        queue.append(notification)
        pendingCount = queue.filter { !$0.delivered }.count
        save()
        onQueued?(notification)
        postNotification(AgentMessageNotification.request(id: notification.id, from: personaName, message: message))
        PrivacyLog.agent(.notifications, .queued, priority: PrivacyToken(priority.rawValue),
                         reason: PrivacyToken("phoneSpeaker"), count: pendingCount, characters: message.count)
    }

    /// The glasses are back but the sound is still the phone's: what waited is posted, not said. It is
    /// on the list already. One sound for all of them.
    private func notifyWaiting() {
        var sound = true
        for index in queue.indices where queue[index].isSayable {
            queue[index].notified = true
            postNotification(AgentMessageNotification.request(id: queue[index].id, from: queue[index].personaName,
                                                              message: queue[index].message, sound: sound))
            sound = false
        }
        pendingCount = queue.filter { !$0.delivered }.count
        save()
    }

    /// How many list-only messages wait at once, and for how long.
    static let listOnlyLimit = 50
    static let listOnlyLifetime: TimeInterval = 24 * 60 * 60

    /// Put a message on the list without saying it, now or when the glasses reconnect. For text
    /// from outside the app that `AgentRelayCoordinator` has already decided not to say. It is `high`
    /// so that one listed overnight is still there in the morning, and no model reads it.
    func list(message: String, source: String) {
        let now = Date()
        let notification = QueuedNotification(id: UUID().uuidString, message: message, source: source,
                                              personaId: nil, personaName: nil, createdAt: now,
                                              priority: .high, listOnly: true)
        queue.append(notification)
        let listed = queue.filter { $0.listOnly == true }
        let live = Set(listed.filter { now.timeIntervalSince($0.createdAt) < Self.listOnlyLifetime }
            .suffix(Self.listOnlyLimit).map(\.id))
        queue.removeAll { $0.listOnly == true && !live.contains($0.id) }
        pendingCount = queue.filter { !$0.delivered }.count
        save()
        onQueued?(notification)
        PrivacyLog.agent(.notifications, .queued, count: pendingCount, characters: message.count)
    }

    /// Called when glasses reconnect. Reviews the queue and delivers relevant items.
    func onGlassesReconnected() {
        guard !queue.isEmpty else { return }
        guard appState?.glassesIdle != true else { return }
        guard appState?.geminiLiveSession.interpreterIsOpen != true else { return }

        // Remove stale notifications
        let before = queue.count
        queue.removeAll { $0.isStale || $0.delivered }
        let removed = before - queue.count
        if removed > 0 {
            PrivacyLog.agent(.notifications, .pruned, count: removed)
        }

        // A list-only message stays on the list, and so does one already posted as a notification.
        let sayable = queue.filter(\.isSayable)
        guard !sayable.isEmpty else {
            pendingCount = queue.count
            save()
            return
        }

        guard maySpeak() else { return notifyWaiting() }

        PrivacyLog.agent(.notifications, .deliveryStarted, count: sayable.count)

        // Deliver queued notifications
        Task {
            // If there's more than one, summarize instead of reading each one
            if sayable.count > 3 {
                await deliverSummary()
            } else {
                for notification in queue where notification.isSayable {
                    await deliverImmediately(
                        message: notification.message,
                        waitForResponse: notification.priority == .high,
                        source: notification.source
                    )
                    // Small gap between notifications
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }

            // Mark all as delivered
            for i in queue.indices where queue[i].isSayable { queue[i].delivered = true }
            queue.removeAll { $0.delivered }
            pendingCount = queue.count
            save()
        }
    }

    // MARK: - Delivery

    /// Speak a message and optionally wait for the user's response.
    /// A result from a mode is said under the mode's name. If the microphone then opens for a
    /// reply, that mode answers it: the mode, its prompt and its model are on loan until the
    /// conversation ends (`NoticeMode`), and the wearer's own are never stored over.
    private func deliverImmediately(message: String, waitForResponse: Bool, personaId: String? = nil, personaName: String? = nil, source: String = "") async {
        guard let appState else { return }

        // Don't speak to glasses in the case
        guard !appState.glassesIdle else {
            PrivacyLog.agent(.notifications, .deliverySkipped, reason: PrivacyToken("glassesIdle"))
            return
        }

        // Nor through the phone's own speaker, in a live session or out of one.
        guard maySpeak() else {
            appState.lastResponse = message
            return notify(message: message, source: source, priority: waitForResponse ? .medium : .low,
                          personaId: personaId, personaName: personaName)
        }

        // Prefer exact provider speech, then a generated text turn. A context-only provider
        // still needs local speech: a silent context refresh cannot deliver an announcement.
        if let injector = appState.activeLiveInjector {
            let identity = injector.liveSessionIdentity
            // Wait for a gap first. Injected blind, this lands as `conversation.item.create` +
            // `response.create` while the model may already own the wire's single active-response
            // slot — the injection is refused or collides with barge-in, and the result is simply
            // gone. The wait is bounded (`LiveInjectionAdmission`); past the bound we deliver over
            // the top, because a clipped answer beats a lost one.
            let admission = await LiveInjectionAdmission.waitUntilClear(
                isBusy: { injector.isBusyForInjection },
                sleep: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                now: { Date() }
            )
            if admission.deferred {
                PrivacyLog.agent(.notifications, .injectionDeferred,
                                 reason: PrivacyToken(admission.isTimedOut ? "waitExhausted"
                                                                          : "sessionWentQuiet"),
                                 seconds: admission.waited)
            }
            if appState.activeLiveInjector === injector,
               injector.liveSessionIdentity == identity,
               LiveAnnouncementDelivery.deliver(message, using: injector) {
                appState.lastResponse = message
                noteToldYou(message: message, source: source)
                PrivacyLog.agent(.notifications, .deliveredViaSession, characters: message.count)
                return
            }
        }

        // Play soft notification chime
        appState.speechService.playAgentMessageChime()
        try? await Task.sleep(nanoseconds: 500_000_000)

        let spokenMessage: String
        if let name = personaName {
            spokenMessage = "\(name) here. \(message)"
        } else {
            spokenMessage = message
        }

        // Before it is said, so a reply that cuts in has it too.
        appState.spokenResults.said(message, source: source, at: Date())
        let liveInjector = appState.activeLiveInjector
        let liveIdentity = liveInjector?.liveSessionIdentity
        await appState.speechService.speak(spokenMessage, source: .agent)
        appState.lastResponse = message
        noteToldYou(message: message, source: source)
        if let liveInjector, appState.activeLiveInjector === liveInjector,
           liveInjector.canInject, liveInjector.liveSessionIdentity == liveIdentity {
            liveInjector.updateAppContext("The app announced to the wearer: " + spokenMessage, key: "announcement")
        }
        // A live microphone already handles follow-up, including if a new session replaced
        // the original while local speech was playing.
        if appState.geminiLiveSession.isActive || appState.openAIRealtimeSession.isActive { return }

        // Asleep (Plan ON), the message is still said, but the microphone isn't opened for an answer.
        if waitForResponse, !appState.assistantAsleep {
            // The mode that spoke answers the reply, and only the reply: a result that opens no
            // microphone changes nothing.
            if let personaId, let persona = Config.enabledPersonas.first(where: { $0.id == personaId }) {
                noticeMode.replyOpens(for: persona)
            }
            PrivacyLog.agent(.notifications, .awaitingOperator)
            appState.inConversation = true
            appState.isListening = true
            appState.transcriptionService.startRecording()
            appState.updateLiveActivity()
        }
    }

    /// Put a delivered message on the trail. Called once the message has actually been said — a
    /// delivery skipped because the glasses are in their case records nothing.
    func noteToldYou(message: String, source: String, at now: Date = Date()) {
        activityRecorder?.record(ActivityFeed.toldYou(message: message, source: source, at: now))
    }

    /// When there are many queued items, ask the LLM to summarize them.
    private func deliverSummary() async {
        guard let appState else { return }

        let items = queue.filter(\.isSayable)
        let bulletPoints = items.map { "- [\($0.source)] \($0.message)" }.joined(separator: "\n")

        let prompt = """
        While the user was away, these notifications queued up. \
        Summarize them briefly into 2-3 spoken sentences, prioritizing the most important items:

        \(bulletPoints)
        """

        appState.speechService.startThinkingSound()
        do {
            // Off-turn (Plan CU P1): the digest fires on the queue's own schedule and shares the
            // turn path's `sendMessage` / `runToolLoop` — see `TurnRecorder.offTurn`.
            let response = try await TurnRecorder.offTurn {
                try await appState.llmService.sendMessage(
                    prompt,
                    locationContext: appState.locationService.locationContext,
                    memoryContext: appState.memoryContextForPrompt(),
                    agentContext: appState.currentAgentContext
                )
            }
            appState.lastResponse = response
            appState.speechService.stopThinkingSound()
            await deliverImmediately(message: response, waitForResponse: true, source: SpokenResults.summary)
        } catch {
            appState.speechService.stopThinkingSound()
            PrivacyLog.agent(.notifications, .summaryFailed, error: SafeErrorSummary(error))
        }
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let loaded = try? JSONDecoder().decode([QueuedNotification].self, from: data) else { return }
        queue = loaded
        pendingCount = queue.filter { !$0.delivered }.count
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    /// Clear all queued notifications.
    func clearAll() {
        queue.removeAll()
        pendingCount = 0
        save()
    }

    /// Plan BZ P3: dismissing a digest acknowledges the agent items it showed — mark them
    /// delivered so the reconnect path doesn't speak what the user already read.
    func markDelivered(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in queue.indices where ids.contains(queue[index].id) && !queue[index].delivered {
            queue[index].delivered = true
            changed = true
        }
        guard changed else { return }
        queue.removeAll { $0.delivered }
        pendingCount = queue.count
        save()
    }
}
