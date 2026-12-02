import XCTest
@testable import OpenGlasses

/// Plan GE P1/P2 — the live controller, driven headlessly: a fake clock, a fake probe, recorded
/// speech and a recorded return.
@MainActor
final class ConnectivityHandoffControllerTests: XCTestCase {

    private final class World {
        var now = Date(timeIntervalSince1970: 5_000_000)
        var enabled = true
        var appActive = true
        /// The app in front, unless a test says otherwise.
        var audience = HandoffAudience(appInForeground: true)
        var available = OfflineBrainSelector.Available(localModelConfigId: "local")
        var probeOutcome: ConnectivityProbe.Outcome = .reachable
        var probes = 0
        var busy = false
        var micOpen = false
        var liveActive = false
        var queued = 0
        var spoken: [String] = []
        var statuses: [String] = []
        var syncing: [Int] = []
        var notifications: [String] = []
        var conversation = "thread-1"
        var returns: [ConnectivityHandoffController.ReturnContext] = []
        /// What a printed value's reply would be (Plan MV P1), and the turns it was asked for.
        var fact: ManualReply?
        var factsAsked: [String] = []
    }

    private var world: World!
    private var controller: ConnectivityHandoffController!

    override func setUp() async throws {
        let world = World()
        self.world = world
        controller = ConnectivityHandoffController(seams: .init(
            now: { world.now },
            isEnabled: { world.enabled },
            isAppActive: { world.appActive },
            audience: { world.audience },
            availableBrains: { world.available },
            probe: { world.probes += 1; return world.probeOutcome },
            queuedItems: { world.queued },
            isBusy: { world.busy },
            isMicOpen: { world.micOpen },
            liveSessionActive: { world.liveActive },
            manualFact: { world.factsAsked.append($0); return world.fact },
            speak: { world.spoken.append($0) },
            showStatus: { world.statuses.append($0) },
            showSyncing: { world.syncing.append($0) },
            notify: { _, body in world.notifications.append(body) },
            conversationId: { world.conversation },
            onReturnToCloud: { world.returns.append($0) },
            sleep: { _ in }))
        controller.autoSchedulesTicks = false
    }

    private func advance(_ seconds: TimeInterval) { world.now = world.now.addingTimeInterval(seconds) }

    /// Let the `Task` a cloud-attempt report starts run.
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    // MARK: - Going to the phone

    func testLosingThePathMovesToThePhoneAndSaysSoOnce() async {
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.route, .phone)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        XCTAssertEqual(world.statuses, [HandoffAnnouncer.phoneStatusChip])
        // A flap: back up briefly, down again — nothing more is said.
        await controller.pathChanged(online: true)
        advance(5)
        await controller.pathChanged(online: false)
        XCTAssertEqual(world.spoken.count, 1)
    }

    func testTwoConnectivityFailuresOnALivePathMoveToThePhone() async {
        controller.noteCloudAttempt(error: URLError(.timedOut))
        await settle()
        XCTAssertEqual(controller.route, .cloud)
        controller.noteCloudAttempt(error: URLError(.cannotConnectToHost))
        await settle()
        XCTAssertEqual(controller.route, .phone)
    }

    func testOtherFailuresSayNothingAboutTheSignal() async {
        for _ in 0..<3 {
            controller.noteCloudAttempt(error: LLMError.apiError(provider: "x", statusCode: 429, message: nil))
        }
        await settle()
        XCTAssertEqual(controller.route, .cloud)
    }

    func testAChangeDuringATurnWaitsForTheTurnToEnd() async {
        world.busy = true
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.route, .cloud, "never mid-turn")
        XCTAssertTrue(world.spoken.isEmpty)
        world.busy = false
        await controller.turnEnded()
        XCTAssertEqual(controller.route, .phone)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
    }

    func testQueuedWorkIsMentionedOnlyWhenThereIsSome() async {
        world.queued = 2
        await controller.pathChanged(online: false)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence])
    }

    func testALiveSessionKeepsItsOwnCuesWhileItRetries() async {
        world.liveActive = true
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.route, .phone)
        XCTAssertTrue(world.spoken.isEmpty)
        XCTAssertTrue(world.statuses.isEmpty)
        await controller.liveSessionHandedToPhone(resume: .geminiLive)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.liveHandoffLine])
        XCTAssertEqual(controller.pendingLiveResume, .geminiLive)
    }

    // MARK: - Planning turns

    func testOnTheCloudEveryTurnIsACloudTurn() {
        XCTAssertEqual(controller.planTurn("set a timer for 5 minutes"), .cloud)
    }

    func testOnThePhoneADeterministicRequestNeedsNoModel() async {
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.planTurn("set a timer for 5 minutes"),
                       .deterministic(.init(toolName: "set_timer", seconds: 300)))
    }

    /// Plan MV P1: one certain printed value is said with no model, locked or not. Anything else
    /// goes where it did, and a request the keyword router knows is still its own.
    func testACertainPrintedValueNeedsNoModel() async {
        world.fact = ManualReply("Manifold pressure 0.30 to 0.85.")
        XCTAssertEqual(controller.planTurn("low fire manifold"), .cloud)
        XCTAssertTrue(world.factsAsked.isEmpty, "never asked on the cloud route")
        await controller.pathChanged(online: false)
        world.appActive = false
        let plan = controller.planTurn("low fire manifold")
        XCTAssertEqual(plan, .manualFact(ManualReply("Manifold pressure 0.30 to 0.85.")))
        XCTAssertEqual(plan.manualReply, world.fact)
        XCTAssertNil(ConnectivityHandoffController.TurnPlan.hold.manualReply)
        XCTAssertTrue(plan.answersWithoutModel)
        XCTAssertEqual(controller.planTurn("set a timer for 5 minutes"),
                       .deterministic(.init(toolName: "set_timer", seconds: 300)))
        XCTAssertEqual(world.factsAsked, ["low fire manifold"])
        world.fact = nil
        XCTAssertEqual(controller.planTurn("low fire manifold"), .hold)
        XCTAssertFalse(ConnectivityHandoffController.TurnPlan.hold.answersWithoutModel)
        XCTAssertFalse(ConnectivityHandoffController.TurnPlan.cloud.answersWithoutModel)
        XCTAssertFalse(ConnectivityHandoffController.TurnPlan.phoneModel(configId: "local").answersWithoutModel)
    }

    func testInTheForegroundTheOnDeviceModelAnswers() async {
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.planTurn("why is the sky blue"), .phoneModel(configId: "local"))
    }

    func testLockedInAPocketTheQuestionIsHeldAndSaidOnce() async {
        await controller.pathChanged(online: false)
        world.appActive = false
        XCTAssertEqual(controller.planTurn("why is the sky blue"), .hold)
        XCTAssertEqual(controller.hold("why is the sky blue"), HandoffAnnouncer.heldFirstLine)
        XCTAssertEqual(controller.hold("what about at sunset"), HandoffAnnouncer.heldReplacedLine)
        XCTAssertTrue(controller.heldQuestions.isHolding(conversationId: "thread-1"))
    }

    func testAMissedPhoneAnswerIsHeldForTheCloudWithItsOwnLine() async {
        await controller.pathChanged(online: false)
        // The on-device model answered and produced nothing usable: asking again without signal
        // would get the same miss, so the question waits for the cloud.
        XCTAssertEqual(controller.planTurn("why is the sky blue"), .phoneModel(configId: "local"))
        XCTAssertEqual(controller.hold("why is the sky blue", reason: .phoneModelMissed),
                       HandoffAnnouncer.heldAfterMissLine)
        XCTAssertTrue(controller.heldQuestions.isHolding(conversationId: "thread-1"))
        // The full line is said once an episode, whatever the reason; later holds are short.
        XCTAssertEqual(controller.hold("what about at sunset", reason: .phoneModelMissed),
                       HandoffAnnouncer.heldReplacedLine)
        XCTAssertNotEqual(HandoffAnnouncer.heldAfterMissLine, LLMService.localMissMessage,
                          "a held question never tells the wearer to ask again")
    }

    func testTheSettingOffLeavesEveryTurnOnTheCloud() async {
        world.enabled = false
        await controller.pathChanged(online: false)
        XCTAssertEqual(controller.planTurn("why is the sky blue"), .cloud)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalPlainLine])
        XCTAssertEqual(world.statuses, [HandoffAnnouncer.offlineStatusChip])
    }

    // MARK: - Coming back

    func testReturnNeedsAStableWindowAndAProbe() async {
        await controller.pathChanged(online: false)
        advance(200)
        await controller.pathChanged(online: true)
        advance(10)
        await controller.tick()
        XCTAssertEqual(world.probes, 0, "the window is not up yet")
        XCTAssertEqual(controller.route, .phone)
        advance(10)
        await controller.tick()
        XCTAssertEqual(world.probes, 1)
        XCTAssertEqual(controller.route, .cloud)
        XCTAssertEqual(world.spoken.last, HandoffAnnouncer.backOnlineLine)
    }

    func testAFailedProbeKeepsTheConversationOnThePhone() async {
        world.probeOutcome = .unreachable
        await controller.pathChanged(online: false)
        advance(200)
        await controller.pathChanged(online: true)
        advance(20)
        await controller.tick()
        XCTAssertEqual(controller.route, .phone)
        advance(20)
        await controller.tick()
        XCTAssertEqual(world.probes, 1, "backed off to 40 s")
        world.probeOutcome = .reachable
        advance(20)
        await controller.tick()
        XCTAssertEqual(world.probes, 2)
        XCTAssertEqual(controller.route, .cloud)
    }

    func testNothingToProbeTrustsTheStablePath() async {
        world.probeOutcome = .notProbeable
        await controller.pathChanged(online: false)
        await controller.pathChanged(online: true)
        advance(20)
        await controller.tick()
        XCTAssertEqual(controller.route, .cloud)
    }

    func testTheReturnCarriesTheNoteAndTheHeldQuestion() async {
        await controller.pathChanged(online: false)
        controller.recordOnDeviceAnswer(question: "what's 15% of 80", answer: "12")
        world.appActive = false
        _ = controller.hold("when does the ferry leave")
        world.appActive = true
        await controller.pathChanged(online: true)
        advance(20)
        await controller.tick()
        let context = try? XCTUnwrap(world.returns.first)
        XCTAssertEqual(context?.heldQuestion, .fresh("when does the ferry leave"))
        XCTAssertTrue(context?.inboundNote?.contains("what's 15% of 80") ?? false)
        XCTAssertEqual(context?.answeredOnPhone, [.init(question: "what's 15% of 80", answer: "12")])
        XCTAssertTrue(controller.onDeviceAnswers.isEmpty, "the note is sent once")
    }

    func testAHeldQuestionPastHalfAnHourIsDroppedWithOneLineOrANotification() async {
        await controller.pathChanged(online: false)
        _ = controller.hold("q")
        advance(31 * 60)
        await controller.tick()
        XCTAssertEqual(world.notifications, [HandoffAnnouncer.heldExpiredNotificationBody])
        XCTAssertFalse(world.notifications.first?.contains("q ") ?? true, "the question never lands on a lock screen")

        _ = controller.hold("another")
        await controller.pathChanged(online: true)
        advance(29 * 60)   // still fresh when it is taken, despite the long wait for a stable path
        await controller.tick()
        XCTAssertEqual(world.returns.last?.heldQuestion, .fresh("another"))
    }

    func testAResetConversationIsNotNamedInTheNote() async {
        await controller.pathChanged(online: false)
        controller.recordOnDeviceAnswer(question: "old thread question", answer: "a")
        world.conversation = "thread-2"
        await controller.pathChanged(online: true)
        advance(20)
        await controller.tick()
        XCTAssertNil(world.returns.first?.inboundNote)
    }

    func testAReturnInsideTheSuppressionWindowIsSaidLaterOnce() async {
        await controller.pathChanged(online: false)        // "lost signal" at t
        await controller.pathChanged(online: true)
        advance(20)
        await controller.tick()                            // back at t+20 — too soon to say so
        XCTAssertEqual(controller.route, .cloud)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        advance(100)
        await controller.tick()                            // t+120: the owed line
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine, HandoffAnnouncer.backOnlineLine])
        advance(100)
        await controller.tick()
        XCTAssertEqual(world.spoken.count, 2)
    }

    func testTheSyncLineStandsInForTheReturnLine() async {
        world.queued = 1
        await controller.pathChanged(online: false)
        advance(300)
        controller.connectionEdge(online: true)
        await settle()
        let spoken = [HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence,
                      "Back online. Syncing 1 item."]
        XCTAssertEqual(world.spoken, spoken)
        XCTAssertEqual(world.syncing, [1])
        advance(20)
        await controller.tick()
        XCTAssertEqual(controller.route, .cloud)
        XCTAssertEqual(world.spoken, spoken)
    }

    // MARK: - Nobody listening

    /// The phone is locked and idle: no conversation, no session, no glasses on.
    private func leavePhoneAlone() {
        world.appActive = false
        world.audience = HandoffAudience()
    }

    /// Take the path back up and through the stable window, the probe and the return.
    private func comeBackOnline() async {
        controller.connectionEdge(online: true)
        await settle()
        advance(20)
        await controller.tick()
    }

    func testABackgroundedIdlePhoneSaysNothingAllNight() async {
        world.queued = 1
        leavePhoneAlone()
        for _ in 0..<3 {
            controller.connectionEdge(online: false)
            await settle()
            XCTAssertEqual(controller.route, .phone, "the route moves without a listener")
            advance(3_600)
            await controller.tick()
            await comeBackOnline()
            XCTAssertEqual(controller.route, .cloud)
            advance(600)
            await controller.tick()
        }
        XCTAssertEqual(world.spoken, [])
        XCTAssertNil(controller.announcer.lastSpokenAt)
        XCTAssertFalse(controller.announcer.wearerBelievesOffline)
        // Everything but the speech carries on.
        XCTAssertEqual(world.statuses.first, HandoffAnnouncer.phoneStatusChip)
        XCTAssertEqual(world.statuses.filter { $0 == HandoffAnnouncer.backOnlineLine }.count, 3)
        XCTAssertEqual(world.syncing, [1, 1, 1])
        XCTAssertEqual(world.returns.count, 3)
        // Opening the app in the morning plays none of it back.
        world.audience = HandoffAudience(appInForeground: true)
        for _ in 0..<5 {
            advance(5)
            await controller.tick()
        }
        XCTAssertEqual(world.spoken, [])
    }

    func testAnOwedReturnStaysSilentWithNobodyThereAndIsThenForgotten() async {
        await controller.pathChanged(online: false)        // heard
        await comeBackOnline()                             // back at t+20: too soon to say
        XCTAssertEqual(controller.route, .cloud)
        leavePhoneAlone()
        advance(100)
        await controller.tick()                            // due, but nobody is there
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        XCTAssertTrue(controller.announcer.wearerBelievesOffline, "not said, so still owed")
        advance(300)
        await controller.tick()
        XCTAssertFalse(controller.announcer.wearerBelievesOffline, "too old now")
        world.audience = HandoffAudience(appInForeground: true)
        advance(5)
        await controller.tick()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
    }

    func testAReturnIsSaidToSomeoneWhoComesBackSoon() async {
        await controller.pathChanged(online: false)
        leavePhoneAlone()
        advance(600)
        await comeBackOnline()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        advance(60)
        // They start a conversation: the line waits for them to finish speaking.
        world.audience = HandoffAudience(inConversation: true)
        world.micOpen = true
        await controller.tick()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        world.micOpen = false
        await controller.turnEnded()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine, HandoffAnnouncer.backOnlineLine])
    }

    func testASkippedSyncLineDoesNotStandInForTheReturn() async {
        world.queued = 1
        await controller.pathChanged(online: false)
        let loss = HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence
        advance(300)
        leavePhoneAlone()
        controller.connectionEdge(online: true)
        await settle()
        XCTAssertEqual(world.spoken, [loss])
        XCTAssertEqual(world.syncing, [1], "the screen still says so")
        world.audience = HandoffAudience(appInForeground: true)
        advance(20)
        await controller.tick()
        XCTAssertEqual(world.spoken, [loss, HandoffAnnouncer.backOnlineLine])
    }

    func testQueuedWorkStillSyncsWhenNothingIsSaid() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("handoff-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = OfflineQueue(path: directory.appendingPathComponent("queue.sqlite"))
        let op = QueuedOp(kind: .logEntry, sessionId: "s")
        queue.enqueue(op)
        let sink = LocalSyncSink()
        let engine = SyncEngine(queue: queue, sink: sink)
        controller.seams.queuedItems = { queue.pendingCount }
        leavePhoneAlone()

        // Wired as the app wires it: the handoff's edge first, then the flush chained after it.
        let reachability = Reachability(startMonitoring: false, initiallyOnline: true)
        reachability.onChange = { [handoff = controller!] online in handoff.connectionEdge(online: online) }
        engine.bind(to: reachability)
        reachability.setOnline(false)
        await settle()
        reachability.setOnline(true)
        for _ in 0..<50 where queue.pendingCount > 0 || engine.isFlushing { await Task.yield() }

        XCTAssertEqual(sink.delivered, [op.id])
        XCTAssertEqual(queue.pendingCount, 0)
        XCTAssertEqual(world.syncing, [1], "counted before the flush empties the queue")
        XCTAssertEqual(world.spoken, [])
    }

    func testTheLossIsSaidInAConversationWithThePhoneInAPocket() async {
        world.appActive = false
        world.audience = HandoffAudience(inConversation: true)
        await controller.pathChanged(online: false)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        // The conversation ended a minute before the signal came back.
        advance(600)
        world.audience = HandoffAudience(lastConversationAt: world.now.addingTimeInterval(-60))
        await comeBackOnline()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine, HandoffAnnouncer.backOnlineLine])
    }

    func testOnlyWornGlassesAreAListener() async {
        world.appActive = false
        for worn in [false, nil] as [Bool?] {
            world.audience = HandoffAudience(glassesConnected: true, glassesWorn: worn)
            await controller.pathChanged(online: false)
            await comeBackOnline()
            XCTAssertEqual(controller.route, .cloud)
        }
        XCTAssertEqual(world.spoken, [])
        world.audience = HandoffAudience(glassesConnected: true, glassesWorn: true)
        await controller.pathChanged(online: false)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
    }

    func testALiveSessionLostWithThePhoneInAPocketIsStillSaid() async {
        world.appActive = false
        world.audience = HandoffAudience()   // the session has already ended by now
        await controller.liveSessionHandedToPhone(resume: .geminiLive)
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.liveHandoffLine])
    }

    // MARK: - Opened while still offline

    func testOpeningTheAppWhileStillOfflineSaysSoOnce() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        advance(20_000)
        world.queued = 2                                   // queued since the signal went
        world.audience = HandoffAudience(appInForeground: true)
        await controller.tick()
        XCTAssertEqual(world.spoken, [], "a new network reading may be on its way")
        advance(5)
        await controller.tick()
        let line = HandoffAnnouncer.lostSignalLine + " " + HandoffAnnouncer.workSavedSentence
        XCTAssertEqual(world.spoken, [line], "as things stand now")
        advance(600)
        await controller.tick()
        XCTAssertEqual(world.spoken, [line])
        world.queued = 0
        await comeBackOnline()
        XCTAssertEqual(world.spoken, [line, HandoffAnnouncer.backOnlineLine], "they know about this one")
    }

    func testOpeningTheAppForAMomentSaysNothing() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        for _ in 0..<3 {
            world.audience = HandoffAudience(appInForeground: true)
            await controller.tick()
            advance(5)
            leavePhoneAlone()
            await controller.tick()
            advance(5)
        }
        XCTAssertEqual(world.spoken, [])
        XCTAssertTrue(controller.announcer.lossUnheard)
    }

    func testAnAppSuspendedRightAfterItWasOpenedStartsTheWaitAgain() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        world.audience = HandoffAudience(appInForeground: true)
        await controller.tick()
        // Suspended before another tick could see them leave. Hours later the app is opened again,
        // and its first tick still holds the old network reading.
        advance(20_000)
        await controller.tick()
        XCTAssertEqual(world.spoken, [])
        advance(5)
        await controller.tick()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
    }

    func testOpeningTheAppAsTheSignalComesBackSaysNothing() async {
        world.queued = 1
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        advance(20_000)
        world.audience = HandoffAudience(appInForeground: true)
        controller.connectionEdge(online: true)
        await settle()
        for _ in 0..<4 {
            await controller.tick()
            advance(5)
        }
        await controller.tick()
        XCTAssertEqual(controller.route, .cloud)
        XCTAssertEqual(world.spoken, [], "they never heard of the outage, so there is no return to announce")
        XCTAssertEqual(world.syncing, [1])
    }

    func testAnOutageBehindADeadConnectionIsSaidOnceAProbeHasFailed() async {
        world.probeOutcome = .unreachable
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        await comeBackOnline()                             // the path is up, but the probe fails
        XCTAssertEqual(controller.route, .phone)
        world.audience = HandoffAudience(appInForeground: true)
        await controller.tick()
        advance(5)
        await controller.tick()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
    }

    func testAPocketConversationStartedOfflineIsToldAfterItsFirstTurn() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        advance(600)
        // The wake word, then the question: nothing talks over it, however long it takes.
        world.audience = HandoffAudience(inConversation: true)
        world.micOpen = true
        for _ in 0..<3 {
            await controller.tick()
            advance(5)
        }
        XCTAssertEqual(world.spoken, [])
        world.micOpen = false
        await controller.turnEnded()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        await controller.turnEnded()
        XCTAssertEqual(world.spoken.count, 1)
    }

    func testAHeldQuestionsReplyNeedsNoLossLineAfterIt() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        world.audience = HandoffAudience(inConversation: true)
        XCTAssertEqual(controller.hold("when does the ferry leave"), HandoffAnnouncer.heldFirstLine)
        await controller.turnEnded()
        XCTAssertEqual(world.spoken, [])
        XCTAssertTrue(controller.announcer.wearerBelievesOffline, "the reply told them")
    }

    // MARK: - Held questions with nobody there

    func testAHeldQuestionIsStillHandedBackWhenNothingIsSaid() async {
        world.audience = HandoffAudience(inConversation: true)
        await controller.pathChanged(online: false)
        _ = controller.hold("when does the ferry leave")
        leavePhoneAlone()
        advance(600)
        await comeBackOnline()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.lostSignalLine])
        XCTAssertEqual(world.returns.first?.heldQuestion, .fresh("when does the ferry leave"))
    }

    func testAnExpiredHeldQuestionStillNotifiesWithNobodyThere() async {
        leavePhoneAlone()
        await controller.pathChanged(online: false)
        _ = controller.hold("q")
        advance(31 * 60)
        await controller.tick()
        XCTAssertEqual(world.notifications, [HandoffAnnouncer.heldExpiredNotificationBody])
        XCTAssertEqual(world.spoken, [])
    }

    func testAQuestionFoundExpiredOnReturnIsSaidOrNotifiedNeverBoth() async {
        await controller.heldQuestionExpiredOnReturn()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.heldExpiredLine])
        XCTAssertEqual(world.notifications, [])
        leavePhoneAlone()
        await controller.heldQuestionExpiredOnReturn()
        XCTAssertEqual(world.spoken, [HandoffAnnouncer.heldExpiredLine])
        XCTAssertEqual(world.notifications, [HandoffAnnouncer.heldExpiredNotificationBody])
    }
}
