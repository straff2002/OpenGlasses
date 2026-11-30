import Foundation

/// The live half of the offline handoff (Plan GE P1/P2).
///
/// Owns the pure ``ConnectivityHandoffPolicy``, feeds it path edges from `Reachability` and the
/// outcome of every cloud attempt from `LLMService`, runs the return probe on a backoff, and applies
/// the route changes the policy makes: the announcement (``HandoffAnnouncer``), the HUD status chip,
/// and — on the way back — the note to the cloud model and the held question. Every announcement
/// the network causes is spoken from here, and only when ``HandoffAudience`` says someone is
/// likely to hear it.
///
/// It decides *how a turn is served* (``planTurn(_:)``); `AppState` carries the plan out, because
/// that is where the turn pipeline lives. Every side effect goes through ``Seams``, so the whole
/// controller runs headlessly in `ConnectivityHandoffControllerTests` with a fake clock, a fake
/// probe and recorded speech.
@MainActor
final class ConnectivityHandoffController: ObservableObject {

    /// What happens on the way back to the cloud, for `AppState` to carry out.
    struct ReturnContext: Equatable {
        /// The one-line note for the cloud model naming the answers given on the phone, or nil.
        var inboundNote: String?
        /// The question held while nothing could think, classified by age.
        var heldQuestion: HeldQuestionStore.TakeResult
        /// This conversation's exchanges answered on the phone, oldest first — the seed for a live
        /// session that is resumed (Plan GE P3).
        var answeredOnPhone: [HandoffTranscriptBridge.OnDeviceAnswer] = []
    }

    /// How the current turn is served.
    enum TurnPlan: Equatable {
        /// As normal.
        case cloud
        /// On the phone, by this saved on-device model configuration.
        case phoneModel(configId: String)
        /// On the phone, by a native tool with no model (``OfflineKeywordRouter``).
        case deterministic(OfflineKeywordRouter.Route)
        /// On the phone, by this reply: a value the open job's vault prints, found with no model
        /// (Plan MV P1).
        case manualFact(ManualReply)
        /// Nothing on the phone can think it through: hold it for the cloud.
        case hold

        /// It may be answered on the phone with no model.
        var answersWithoutModel: Bool {
            switch self {
            case .deterministic, .manualFact: return true
            case .cloud, .phoneModel, .hold: return false
            }
        }

        /// The reply in pieces, for whoever says it.
        var manualReply: ManualReply? {
            if case .manualFact(let reply) = self { return reply }
            return nil
        }
    }

    struct Seams {
        var now: () -> Date
        /// The setting is on, an on-device model is installed, and medical local-only is off.
        var isEnabled: () -> Bool
        var isAppActive: () -> Bool
        /// Who is likely to hear a network announcement right now. No default: an announcement
        /// must never be wired up without it.
        var audience: () -> HandoffAudience
        var availableBrains: () -> OfflineBrainSelector.Available
        /// Probe the cloud model's host.
        var probe: () async -> ConnectivityProbe.Outcome
        /// Items waiting in the offline queue.
        var queuedItems: () -> Int
        /// A turn is being inferred or spoken; route changes wait for it.
        var isBusy: () -> Bool
        /// The wearer's next turn is being recorded. A line that waited for a listener waits for
        /// this too, rather than talk over them.
        var isMicOpen: () -> Bool
        /// A live session is up. Its own recovery cues speak for the connection while it retries,
        /// so the handoff does not announce on top of them (Plan GE P3).
        var liveSessionActive: () -> Bool
        /// The reply to a turn that is certainly one printed value, or nil. Asked only on the phone
        /// route, and it answers nothing with the facts switch off (Plan MV P1).
        var manualFact: (String) -> ManualReply?
        var speak: (String) async -> Void
        /// Show a short HUD status line.
        var showStatus: (String) -> Void
        /// Show that this many queued items are syncing.
        var showSyncing: (Int) -> Void
        /// Post a local notification (title, body).
        var notify: (String, String) -> Void
        /// The conversation a held question belongs to.
        var conversationId: () -> String
        /// Carry out the return: inject the note, answer or drop the held question.
        var onReturnToCloud: (ReturnContext) async -> Void
        var sleep: (TimeInterval) async -> Void

        init(now: @escaping () -> Date = Date.init,
             isEnabled: @escaping () -> Bool,
             isAppActive: @escaping () -> Bool,
             audience: @escaping () -> HandoffAudience,
             availableBrains: @escaping () -> OfflineBrainSelector.Available,
             probe: @escaping () async -> ConnectivityProbe.Outcome,
             queuedItems: @escaping () -> Int = { 0 },
             isBusy: @escaping () -> Bool = { false },
             isMicOpen: @escaping () -> Bool = { false },
             liveSessionActive: @escaping () -> Bool = { false },
             manualFact: @escaping (String) -> ManualReply? = { _ in nil },
             speak: @escaping (String) async -> Void,
             showStatus: @escaping (String) -> Void = { _ in },
             showSyncing: @escaping (Int) -> Void = { _ in },
             notify: @escaping (String, String) -> Void = { _, _ in },
             conversationId: @escaping () -> String = { "default" },
             onReturnToCloud: @escaping (ReturnContext) async -> Void = { _ in },
             sleep: @escaping (TimeInterval) async -> Void = { seconds in
                 try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
             }) {
            self.now = now
            self.isEnabled = isEnabled
            self.isAppActive = isAppActive
            self.audience = audience
            self.availableBrains = availableBrains
            self.probe = probe
            self.queuedItems = queuedItems
            self.isBusy = isBusy
            self.isMicOpen = isMicOpen
            self.liveSessionActive = liveSessionActive
            self.manualFact = manualFact
            self.speak = speak
            self.showStatus = showStatus
            self.showSyncing = showSyncing
            self.notify = notify
            self.conversationId = conversationId
            self.onReturnToCloud = onReturnToCloud
            self.sleep = sleep
        }
    }

    /// The route turns take right now.
    @Published private(set) var route: HandoffRoute

    private(set) var policy: ConnectivityHandoffPolicy
    private(set) var announcer = HandoffAnnouncer()
    private(set) var heldQuestions = HeldQuestionStore()
    /// The exchanges answered on the phone this episode, with the conversation each belongs to,
    /// for the note on return.
    private(set) var onDeviceAnswers: [(conversationId: String, answer: HandoffTranscriptBridge.OnDeviceAnswer)] = []

    var seams: Seams
    /// Plan GE P3: the live mode whose session was handed to the phone, to start again on return.
    var pendingLiveResume: AppMode?
    /// Off in tests, which drive ``tick()`` by hand.
    var autoSchedulesTicks = true
    /// How often the background loop re-evaluates while on the phone.
    var tickInterval: TimeInterval = 5
    /// How long ago a tick must have first found someone there before they are told of an outage
    /// that began unheard. An app waking from suspension still holds the old network reading, and
    /// this lets the new one arrive. The lower bound is under ``tickInterval``, so the second tick
    /// says it. Past the upper bound the app was suspended in between, and the wait starts again.
    static let unheardLossSettle: ClosedRange<TimeInterval> = 3...15

    private var heldLineSaidThisEpisode = false
    /// The offline chip was shown for this outage, so its return is shown too.
    private var offlineStatusShown = false
    /// When a tick first found someone there to hear of an outage that began unheard.
    private var listenerSince: Date?
    private var isProbing = false
    private var loopTask: Task<Void, Never>?

    init(initiallyOnline: Bool = true, tuning: ConnectivityHandoffPolicy.Tuning = .standard, seams: Seams) {
        self.seams = seams
        let policy = ConnectivityHandoffPolicy(tuning: tuning, pathSatisfied: initiallyOnline, now: seams.now())
        self.policy = policy
        self.route = policy.appliedRoute
    }

    /// Whether the handoff will act at all right now.
    var isEnabled: Bool { seams.isEnabled() }

    /// The setting's effective value: on, with something on the phone that can think, and not under
    /// medical local-only (which never uses the cloud, so there is nothing to hand off from). Pure.
    nonisolated static func isEffectivelyEnabled(setting: Bool, available: OfflineBrainSelector.Available,
                                                 medicalLocalOnly: Bool) -> Bool {
        setting && available.hasAnyModel && !medicalLocalOnly
    }

    // MARK: - Inputs

    /// A `Reachability` edge, as the app delivers it. The sync line is settled before this
    /// returns, because the flush that follows the same edge empties the queue.
    func connectionEdge(online: Bool) {
        if online { announceQueuedWork() }
        Task { await self.pathChanged(online: online) }
    }

    /// The route's half of a `Reachability` edge.
    func pathChanged(online: Bool) async {
        await handle(online ? .pathSatisfied : .pathUnsatisfied)
        ensureLoop()
    }

    /// The outcome of one cloud model attempt. Only connectivity-class failures count against the
    /// cloud; a 429 or a bad key says nothing about the signal.
    func noteCloudAttempt(error: Error?) {
        let event: ConnectivityHandoffPolicy.Event
        if let error {
            guard ConnectivityFailure.isConnectivityFailure(error) else { return }
            event = .connectivityFailure
        } else {
            event = .cloudSuccess
        }
        Task { await self.handle(event) }
    }

    /// A turn finished: a route change that waited for it applies now, and so does a line that
    /// waited for someone to be there.
    func turnEnded() async {
        await applyIfIdle()
        await sayOwedLine(afterTurn: true)
        ensureLoop()
    }

    /// Time-based work: expire held questions, probe when due, apply what waited, release an owed
    /// line. The background loop calls this every ``tickInterval`` while it matters.
    func tick() async {
        let now = seams.now()
        if heldQuestions.expire(now: now) > 0 { notifyHeldExpired() }
        // Never mid-turn: a phone turn has the on-device model active, and the probe aims at the
        // cloud model the conversation would return to.
        if !isProbing, !seams.isBusy(), policy.isProbeDue(now: now) {
            isProbing = true
            let outcome = await seams.probe()
            isProbing = false
            switch outcome {
            case .reachable, .notProbeable: await handle(.probeSucceeded)
            case .unreachable: await handle(.probeFailed)
            }
        }
        await applyIfIdle()
        await sayOwedLine(afterTurn: false)
    }

    // MARK: - Turns

    /// How the next turn should be served. `.cloud` whenever the handoff is off or the conversation
    /// is on the cloud.
    func planTurn(_ utterance: String) -> TurnPlan {
        guard route == .phone, isEnabled else { return .cloud }
        if let deterministic = OfflineKeywordRouter.route(utterance),
           OfflineToolPolicy.availability(of: deterministic.toolName) == .local {
            return .deterministic(deterministic)
        }
        if let reply = seams.manualFact(utterance) { return .manualFact(reply) }
        return modelPlan()
    }

    /// The phone's answer when no tool can serve the turn deterministically (or the tool came back
    /// empty): an on-device model if one can run right now, otherwise hold.
    func modelPlan() -> TurnPlan {
        let brain = OfflineBrainSelector.select(appActive: seams.isAppActive(),
                                                available: seams.availableBrains())
        guard let configId = brain.configId else { return .hold }
        return .phoneModel(configId: configId)
    }

    /// Why a question is held.
    enum HoldReason: Equatable {
        /// Nothing on the phone can think right now (the phone locked in a pocket, no model).
        case nothingCanThink
        /// The on-device model tried and produced no usable answer. Asking again without signal
        /// would get the same miss, so the cloud answers it on return.
        case phoneModelMissed
    }

    /// Hold a question nothing on the phone can answer. Returns the line to say: the full
    /// explanation once per episode, a short acknowledgement after that.
    func hold(_ question: String, reason: HoldReason = .nothingCanThink) -> String {
        heldQuestions.hold(question, conversationId: seams.conversationId(), now: seams.now())
        defer { heldLineSaidThisEpisode = true }
        announcer.noteHeldReply()
        ensureLoop()
        if heldLineSaidThisEpisode { return HandoffAnnouncer.heldReplacedLine }
        switch reason {
        case .nothingCanThink: return HandoffAnnouncer.heldFirstLine
        case .phoneModelMissed: return HandoffAnnouncer.heldAfterMissLine
        }
    }

    /// An exchange answered on the phone, for the note the cloud model gets on return.
    func recordOnDeviceAnswer(question: String, answer: String) {
        onDeviceAnswers.append((seams.conversationId(), .init(question: question, answer: answer)))
    }

    /// A conversation reset: nothing held or noted belongs to the new conversation.
    func conversationReset() {
        heldQuestions.removeAll()
        onDeviceAnswers.removeAll()
    }

    /// A live session lost its socket for good and the conversation carries on on the phone (Plan GE
    /// P3). Remembers the mode to resume and says so once — this line stands in for the ordinary
    /// "lost signal" announcement.
    func liveSessionHandedToPhone(resume mode: AppMode) async {
        pendingLiveResume = mode
        // The session has only just ended under the wearer, so it still counts as running here.
        var audience = seams.audience()
        audience.liveSessionActive = true
        let now = seams.now()
        if let line = announcer.lineForLiveHandoff(now: now,
                                                   someoneListening: audience.isSomeoneListening(at: now)) {
            await seams.speak(line)
        }
        ensureLoop()
    }

    /// A held question was already too old when the connection came back. Said in one line to
    /// someone who is there; otherwise the same notification an expiry while offline posts, so it
    /// is not dropped without a word.
    func heldQuestionExpiredOnReturn() async {
        if isSomeoneListening() {
            await seams.speak(HandoffAnnouncer.heldExpiredLine)
        } else {
            notifyHeldExpired()
        }
    }

    // MARK: - Announcing

    private func isSomeoneListening() -> Bool {
        seams.audience().isSomeoneListening(at: seams.now())
    }

    private func notifyHeldExpired() {
        seams.notify(HandoffAnnouncer.heldExpiredNotificationTitle,
                     HandoffAnnouncer.heldExpiredNotificationBody)
    }

    /// The connection is up with work waiting. The screen always says so; speech asks the
    /// announcer. The sync itself is `SyncEngine`'s and waits for neither.
    private func announceQueuedWork() {
        let queued = seams.queuedItems()
        guard queued > 0 else { return }
        seams.showSyncing(queued)
        guard let line = announcer.lineForSync(now: seams.now(), queuedItems: queued,
                                               someoneListening: isSomeoneListening()) else { return }
        Task { await self.seams.speak(line) }
    }

    /// Say a line that waited, at a quiet moment: a return still worth saying, or an outage that
    /// began unheard and is still on. `afterTurn` is the end of a turn. Whoever took it has been
    /// there a while and the microphone has not reopened, so the outage needs no settling time.
    private func sayOwedLine(afterTurn: Bool) async {
        guard !seams.isBusy(), !seams.isMicOpen() else { return }
        let now = seams.now()
        let listening = isSomeoneListening()
        if let line = announcer.owedLine(now: now, onCloud: route == .cloud, someoneListening: listening) {
            await seams.speak(line)
            return
        }
        guard route == .phone, announcer.lossUnheard, listening,
              !policy.isReturnLikely, !seams.liveSessionActive() else {
            listenerSince = nil
            return
        }
        if !afterTurn {
            let waited = listenerSince.map { now.timeIntervalSince($0) }
            guard let waited, waited >= 0, waited <= Self.unheardLossSettle.upperBound else {
                listenerSince = now
                return
            }
            guard waited >= Self.unheardLossSettle.lowerBound else { return }
        }
        listenerSince = nil
        if let line = announcer.owedLossLine(now: now, canThinkOnPhone: isEnabled,
                                             queuedItems: seams.queuedItems(), someoneListening: listening) {
            await seams.speak(line)
        }
    }

    // MARK: - Applying

    private func handle(_ event: ConnectivityHandoffPolicy.Event) async {
        if seams.isBusy() { policy.beginTurn() }
        if let change = policy.handle(event, now: seams.now()) {
            await apply(change)
        }
    }

    private func applyIfIdle() async {
        guard !seams.isBusy() else { return }
        if let change = policy.endTurn() { await apply(change) }
    }

    private func apply(_ newRoute: HandoffRoute) async {
        route = newRoute
        let now = seams.now()
        switch newRoute {
        case .phone:
            heldLineSaidThisEpisode = false
            listenerSince = nil
            let enabled = isEnabled
            offlineStatusShown = !seams.liveSessionActive()
            if offlineStatusShown {
                seams.showStatus(enabled ? HandoffAnnouncer.phoneStatusChip : HandoffAnnouncer.offlineStatusChip)
                if let line = announcer.lineForEnteringPhone(now: now, canThinkOnPhone: enabled,
                                                             queuedItems: seams.queuedItems(),
                                                             someoneListening: isSomeoneListening()) {
                    await seams.speak(line)
                }
            }
            PrivacyLog.model(.offlineHandoff, detail: PrivacyToken(enabled ? "phone" : "phoneInert"))
        case .cloud:
            // The screen's return answers its offline chip whether or not anyone is there to hear
            // the spoken one. Only the flapping window holds it back.
            let showsReturn = offlineStatusShown && !announcer.isSuppressed(now: now)
            offlineStatusShown = false
            let line = announcer.lineForReturn(now: now, someoneListening: isSomeoneListening())
            if showsReturn || line != nil { seams.showStatus(HandoffAnnouncer.backOnlineLine) }
            if let line { await seams.speak(line) }
            // Only this conversation's phone answers are named: a reset in between started a new
            // conversation whose model has never seen the old ones.
            let conversationId = seams.conversationId()
            let answers = onDeviceAnswers.filter { $0.conversationId == conversationId }.map(\.answer)
            let context = ReturnContext(
                inboundNote: HandoffTranscriptBridge.inboundNote(answers),
                heldQuestion: heldQuestions.take(conversationId: conversationId, now: now),
                answeredOnPhone: answers)
            onDeviceAnswers.removeAll()
            heldQuestions.removeAll()
            PrivacyLog.model(.offlineHandoff, count: context.inboundNote == nil ? 0 : 1,
                             detail: PrivacyToken("cloud"))
            await seams.onReturnToCloud(context)
        }
    }

    private func ensureLoop() {
        guard autoSchedulesTicks, loopTask == nil, needsTicking else { return }
        loopTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.seams.sleep(self.tickInterval)
                await self.tick()
                if !self.needsTicking { break }
            }
            self?.loopTask = nil
        }
    }

    /// The loop has work while on the phone, while a change waits, or while a question is held.
    private var needsTicking: Bool {
        route == .phone || policy.hasPendingChange || !heldQuestions.isEmpty
            || announcer.wearerBelievesOffline || pendingLiveResume != nil
    }
}
