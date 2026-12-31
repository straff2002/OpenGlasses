import AVFoundation
import UserNotifications
import XCTest
@testable import OpenGlasses

/// Tests for AgentNotificationQueue: staleness logic, priority ordering, queue management.
@MainActor
final class AgentNotificationQueueTests: XCTestCase {

    // MARK: - Staleness

    func testLowPriorityStaleAfter30Minutes() {
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "1",
            message: "Weather update",
            source: "weather_check",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-1801), // 30min + 1s ago
            priority: .low
        )
        XCTAssertTrue(notification.isStale, "Low priority should be stale after 30 minutes")
    }

    func testLowPriorityFreshWithin30Minutes() {
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "2",
            message: "Weather update",
            source: "weather_check",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-1799), // 30min - 1s ago
            priority: .low
        )
        XCTAssertFalse(notification.isStale)
    }

    func testMediumPriorityStaleAfter2Hours() {
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "3",
            message: "Calendar reminder",
            source: "calendar",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-7201), // 2h + 1s ago
            priority: .medium
        )
        XCTAssertTrue(notification.isStale, "Medium priority should be stale after 2 hours")
    }

    func testMediumPriorityFreshWithin2Hours() {
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "4",
            message: "Calendar reminder",
            source: "calendar",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-7199),
            priority: .medium
        )
        XCTAssertFalse(notification.isStale)
    }

    func testHighPriorityNeverStale() {
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "5",
            message: "Security alert",
            source: "security",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-86400), // 24h ago
            priority: .high
        )
        XCTAssertFalse(notification.isStale, "High priority should never be stale")
    }

    // MARK: - Priority Raw Values

    func testPriorityRawValues() {
        XCTAssertEqual(AgentNotificationQueue.QueuedNotification.Priority.low.rawValue, "low")
        XCTAssertEqual(AgentNotificationQueue.QueuedNotification.Priority.medium.rawValue, "medium")
        XCTAssertEqual(AgentNotificationQueue.QueuedNotification.Priority.high.rawValue, "high")
    }

    // MARK: - Codable Round-Trip

    func testNotificationCodableRoundTrip() throws {
        let original = AgentNotificationQueue.QueuedNotification(
            id: "rt-1",
            message: "Test notification",
            source: "test_source",
            personaId: "claude",
            personaName: "Claude",
            createdAt: Date(),
            priority: .medium
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AgentNotificationQueue.QueuedNotification.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.message, original.message)
        XCTAssertEqual(decoded.source, original.source)
        XCTAssertEqual(decoded.personaId, original.personaId)
        XCTAssertEqual(decoded.personaName, original.personaName)
        XCTAssertEqual(decoded.priority, original.priority)
        XCTAssertFalse(decoded.delivered)
    }

    // MARK: - Staleness Boundary

    func testStalenessJustInsideBoundary() {
        // isStale reads the wall clock (age > 1800), so a value at exactly -1800 races just over the
        // threshold by the time it's evaluated. Use a value safely inside the 30-minute window to
        // deterministically verify a recent low-priority notification is NOT stale.
        let notification = AgentNotificationQueue.QueuedNotification(
            id: "boundary",
            message: "Test",
            source: "test",
            personaId: nil,
            personaName: nil,
            createdAt: Date().addingTimeInterval(-1799), // just under 30 min
            priority: .low
        )
        XCTAssertFalse(notification.isStale)
    }

    // MARK: - Off the phone's own speaker

    func testTheRouteAnAgentMaySpeakOn() {
        for phone: [AVAudioSession.Port] in [[.builtInSpeaker], [.builtInReceiver], []] {
            XCTAssertFalse(AgentSpeechRoute.maySpeak(outputs: phone, speakerMode: false))
            XCTAssertTrue(AgentSpeechRoute.maySpeak(outputs: phone, speakerMode: true))
        }
        for port: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .carAudio] {
            XCTAssertTrue(AgentSpeechRoute.maySpeak(outputs: [port], speakerMode: false), port.rawValue)
        }
    }

    func testANotifiedMessageIsPostedOnceAndNeverSaidOnReconnect() {
        let queue = AgentNotificationQueue()
        queue.clearAll()
        defer { queue.clearAll() }
        var posted: [UNNotificationRequest] = []
        queue.postNotification = { posted.append($0) }
        queue.maySpeak = { false }

        queue.notify(message: "The build is done", source: "Agent Task", personaName: "Claude")
        XCTAssertEqual(posted.map(\.content.title), ["Claude"])
        XCTAssertEqual(posted.map(\.content.body), ["The build is done"])
        queue.onGlassesReconnected()
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(queue.pendingNotifications.map(\.isSayable), [false], "it stays on the list")
    }

    func testAnAgentsMessageShowsWithTheAppOpen() {
        let id = AgentMessageNotification.request(from: nil, message: "m").identifier
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: id), [.banner, .list, .sound])
    }

    /// An ask that was said had its notification taken away, so one that comes always shows.
    func testAnAskThatWasNotSaidShowsWithTheAppOpen() {
        let id = KeepAskingIdentity.identifier(UUID(), day: "2026-12-28", index: 0)
        for said in [true, false] {
            XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: id, remindersAreSaid: said),
                           [.banner, .list, .sound])
        }
    }

    /// A reminder that isn't said has only its notification, so the open app shows it.
    func testARemindersNotificationShowsWithTheAppOpenOnlyWhenItIsNotSaid() {
        for id in [ProactiveAlertService.notificationPrefix + "a", GeofenceTool.notificationPrefix + "a",
                   MyDayScheduledDeliveryService.notificationPrefix + "evening-2026-12-28",
                   MorningBriefingNotificationPolicy.identifier(dayKey: "2026-12-28", minutes: 480),
                   CheckInNotificationPolicy.identifier(dayKey: "2026-12-28", minutes: 1260),
                   CarReminderService.notificationPrefix + "a"] {
            XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: id, remindersAreSaid: false),
                           [.banner, .list, .sound], id)
            XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: id, remindersAreSaid: true), [], id)
        }
        let parking = ParkingCaptureService.notificationIdentifier
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: parking, remindersAreSaid: false), [.banner, .list])
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: parking, remindersAreSaid: true), [])
    }

    /// Memory suggestions and price drops: said or posted, never both and never neither.
    func testSomethingUnpromptedIsSaidOrPosted() async {
        for maySpeak in [true, false] {
            var said = 0
            var posted: [String] = []
            await AgentSpeechRoute.say(
                orPost: AgentMessageNotification.request(id: "memory", from: "Memory", message: "m"),
                maySpeak: maySpeak, aloud: { said += 1 }, post: { posted.append($0.content.body) })
            XCTAssertEqual(said, maySpeak ? 1 : 0)
            XCTAssertEqual(posted, maySpeak ? [] : ["m"])
        }
    }

    /// One silent notification for a whole stream's chat: the same identifier, so each line
    /// replaces the last, and nothing drawn over the open app.
    func testStreamChatIsOneSilentNotification() {
        let first = StreamChatNotification.request(line: "Sam says: hi")
        let second = StreamChatNotification.request(line: "Ana says: hello")
        XCTAssertEqual(first.identifier, second.identifier)
        XCTAssertNil(second.content.sound)
        XCTAssertEqual(second.content.interruptionLevel, .passive)
        XCTAssertEqual(JobSendNotificationRouter.presentation(identifier: second.identifier), [.list])
    }

    // MARK: - List only (Plan OB P2)

    func testAListedMessageIsFiledAndNeverSaidOnReconnect() {
        let queue = AgentNotificationQueue()
        queue.clearAll()
        defer { queue.clearAll() }
        var filed: [AgentNotificationQueue.QueuedNotification] = []
        queue.onQueued = { filed.append($0) }

        queue.list(message: "From desk: the build is done", source: "agent-address")
        XCTAssertEqual(filed.map(\.message), ["From desk: the build is done"])
        XCTAssertEqual(filed.first?.listOnly, true)
        XCTAssertFalse(filed.first?.isStale ?? true)

        queue.onGlassesReconnected()
        XCTAssertEqual(queue.pendingNotifications.count, 1, "it stays on the list, not said and not cleared")
        XCTAssertEqual(queue.pendingCount, 1)

        queue.markDelivered(ids: Set(filed.map(\.id)))
        XCTAssertTrue(queue.pendingNotifications.isEmpty, "read in the digest, it goes")
    }

    func testTheListIsBounded() {
        let queue = AgentNotificationQueue()
        queue.clearAll()
        defer { queue.clearAll() }
        for number in 0..<(AgentNotificationQueue.listOnlyLimit + 5) {
            queue.list(message: "message \(number)", source: "agent-address")
        }
        XCTAssertEqual(queue.pendingNotifications.count, AgentNotificationQueue.listOnlyLimit)
        XCTAssertEqual(queue.pendingNotifications.first?.message, "message 5")
    }

    func testAQueueSavedBeforeListOnlyStillReads() throws {
        let saved = #"{"id":"1","message":"m","source":"s","createdAt":0,"priority":"high","delivered":false}"#
        let decoded = try JSONDecoder().decode(AgentNotificationQueue.QueuedNotification.self, from: Data(saved.utf8))
        XCTAssertNil(decoded.listOnly)
    }
}
