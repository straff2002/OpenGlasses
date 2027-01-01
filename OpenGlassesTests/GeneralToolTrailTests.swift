import CoreLocation
import XCTest
@testable import OpenGlasses

/// Plan IW, "What a call came to": the tools a wearer uses every day title their own call by what it
/// did. A refusal reads "Didn't …", a plain read makes no row, and only a change says it was made.
/// Each call goes through the real router. Every name and place here is invented.
@MainActor
final class GeneralToolTrailTests: XCTestCase {

    private var probe: TrailProbe!
    private var root: URL!
    private var saved: [String: Any?] = [:]

    /// Where these tools keep things in the app's preferences: emptied for a test, then put back.
    private static let keys = ["pomodoro_state", "saved_locations", "nativeTool_savedNotes", "contextualNotes",
                               "contextualNotesDeleted",
                               "objectMemory", "fitnessStepGoal", "geofence_reminders", "voiceSkills",
                               "playbooks", "playbookSession", "agentScheduledTasks"]

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("GeneralToolTrailTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for key in Self.keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        probe = TrailProbe()
    }

    override func tearDown() {
        probe.cleanUp()
        for key in Self.keys {
            if let value = saved[key] ?? nil {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    @discardableResult
    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async -> String {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
        return reply
    }

    // MARK: - Memory and notes

    func testBrain() async {
        var tool = BrainTool()
        tool.brainStore = BrainStore(directory: root)
        tool.memoryEnabled = { true }
        await expect(nil, tool, [:], "asking is the default")
        await expect(nil, tool, ["action": "ask", "question": "who runs the bakery"])
        await expect(nil, tool, ["action": "encounters"])
        await expect(nil, tool, ["action": "todos"])
        await expect("Didn't change your memory", tool, ["action": "link", "source": "Rowan"])
        await expect("Didn't change your memory", tool, ["action": "forget", "person": "Rowan"], "nobody by that name")
        await expect("Linked two things in your memory", tool,
                     ["action": "link", "source": "Rowan", "relation": "works_at", "target": "Fernhill Bakery"])
        await expect("Didn't change your memory", tool, ["action": "resolve_need", "person": "Rowan"])
        await expect("Noted something you need to follow up", tool,
                     ["action": "save_need", "person": "Rowan", "text": "send the bread recipe"])
        await expect("Marked a follow-up as done", tool, ["action": "resolve_need", "person": "Rowan"])
        await expect("Forgot something you asked me to", tool, ["action": "forget", "person": "Rowan"])
    }

    func testMyMemory() async {
        let memory = SemanticMemoryStore(directory: root)
        let brain = BrainStore(directory: root)
        var erasure = SubjectErasureCoordinator.Stores()
        erasure.semanticMemory = memory
        erasure.brain = brain
        let services = MemoryFactServices(stores: MemoryFactStores(semantic: memory, brain: brain),
                                          coordinator: SubjectErasureCoordinator(stores: erasure))
        XCTAssertTrue(memory.rememberGlobal("sister city", value: "Wellington", origin: .toldMe))
        var tool = MyMemoryTool()
        tool.facts = { services.repository.load().facts }
        tool.forgetter = services.forgetter
        tool.corrector = services.corrector
        tool.handOff = { _ in }
        tool.confirm = { _ in .declined }
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change what I remember about you", tool, ["action": "forget", "fact": "sister city"],
                     "the wearer said no")
        XCTAssertEqual(memory.allEntries().count, 1)
        tool.confirm = { _ in .approved }
        await expect("Forgot something you asked me to", tool, ["action": "forget", "fact": "sister city"])
        XCTAssertTrue(memory.allEntries().isEmpty)
        await expect("Didn't change what I remember about you", tool, ["action": "forget", "fact": "sister city"],
                     "already gone")
    }

    func testAgentDiary() async {
        let store = SemanticMemoryStore(directory: root)
        var tool = AgentDiaryTool()
        tool.memoryStore = store
        await expect("Didn't write in my diary", tool, ["action": "write"])
        await expect("Wrote in my diary", tool, ["action": "write", "text": "The wearer likes short answers."])
        await expect(nil, tool, ["action": "search", "query": "short"])
        await expect(nil, tool, [:], "reading is the default")
    }

    func testAgentDocuments() async {
        let docs = AgentDocumentStore(directory: root)
        var tool = AgentDocumentTool()
        tool.agentDocs = docs
        await expect("Didn't change my instructions", tool, ["action": "append", "document": "skills"])
        await expect("Didn't change my instructions", tool,
                     ["action": "replace_section", "document": "skills", "section_header": "## No such heading",
                      "content": "x"])
        await expect("Updated my instructions", tool,
                     ["action": "append", "document": "skills", "content": "Say temperatures in Celsius."])
        await expect(nil, tool, ["action": "read", "document": "skills"])
        withExtendedLifetime(docs) {}
    }

    func testNotes() async {
        await expect("Didn't save a note", SaveNoteTool(), ["content": ""])
        await expect("Saved a note for you", SaveNoteTool(), ["content": "Water the ferns"])

        var places = ContextualNoteTool(locationService: LocationService())
        places.confirm = { _ in .declined }
        await expect(nil, places, [:], "listing is the default")
        await expect("Didn't change your notes about places", places, ["action": "save"])
        await expect("Saved a note about where you are", places, ["action": "save", "content": "Good flat whites"])
        await expect(nil, places, ["action": "find", "query": "flat"])
        await expect("Didn't change your notes about places", places, ["action": "delete", "query": "nothing like it"])
        await expect("Didn't change your notes about places", places, ["action": "undo"], "nothing was deleted")
        await expect("Didn't change your notes about places", places, ["action": "delete", "query": "flat whites"],
                     "the wearer said no")
        places.confirm = { _ in .approved }
        await expect("Deleted a note about a place", places, ["action": "delete", "query": "flat whites"])
        await expect("Brought back a note about a place", places, ["action": "undo"])

        await expect("Didn't log a health entry", HealthVaultTool(), ["action": "log", "file": "nope", "entry": "x"])
        await expect(nil, NotesVaultTool(), ["action": "query", "question": "zzz"])
        await expect("Didn't add a note to your vault", NotesVaultTool(), ["action": "log"])
    }

    func testPeopleObjectsAndPhrases() async {
        let person = "Rowan Testcase"
        let people = SocialContextTool()
        await expect("Didn't change what you've noted about anyone", people, ["action": "add", "person": person])
        await expect("Didn't change what you've noted about anyone", people, ["action": "forget", "person": person],
                     "nothing was noted")
        await expect("Noted something about someone", people,
                     ["action": "add", "person": person, "fact": "Keeps bees"])
        await expect(nil, people, ["action": "who", "person": person])
        await expect(nil, people, ["action": "people"])
        await expect("Cleared what you've noted about someone", people, ["action": "forget", "person": person])

        let objects = ObjectMemoryTool(locationService: LocationService())
        await expect("Didn't change where you put something", objects, ["action": "save"])
        await expect("Didn't change where you put something", objects, ["action": "remove", "object": "keys"])
        await expect("Remembered where you put something", objects,
                     ["action": "put", "object": "keys", "location_description": "the hall table"])
        await expect(nil, objects, ["action": "locate", "object": "keys"])
        await expect("Forgot where something was", objects, ["action": "remove", "object": "keys"])

        let phrases = VoiceSkillsTool()
        await expect("Didn't change your voice skills", phrases, ["action": "learn", "trigger": "goodnight"])
        await expect("Didn't change your voice skills", phrases, ["action": "forget", "trigger": "goodnight"])
        await expect("Didn't change your voice skills", phrases, ["action": "clear"], "there were none")
        await expect("Saved a voice skill", phrases,
                     ["action": "learn", "trigger": "goodnight", "instruction": "Turn the hall light off"])
        await expect(nil, phrases, ["action": "list"])
        await expect("Deleted a voice skill", phrases, ["action": "forget", "trigger": "goodnight"])
        await expect("Saved a voice skill", phrases,
                     ["action": "teach", "trigger": "good morning", "instruction": "Read my day"])
        await expect("Cleared your voice skills", phrases, ["action": "clear"])
    }

    func testClipboard() async {
        await expect("Didn't copy anything to your clipboard", ClipboardTool(), ["text": ""])
        await expect("Copied something to your clipboard", ClipboardTool(), ["text": "ferns"])
    }

    // MARK: - Goals, tasks and time

    func testGoals() async {
        typealias F = GoalActivityFixture
        let store = GoalStore(directory: root, clock: { F.now }, hipaaRetentionDays: { nil })
        let tool = GoalsTool(store: { store }, drafter: GoalDrafter(model: { nil }))
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change a goal", tool, ["action": "complete", "goal": "Clear the garage"], "no such goal")
        await expect("Didn't change a goal", tool, ["action": "accept"], "nothing was proposed")
        store.add(Goal(id: F.uuid(1), title: "Clear the garage", createdAt: F.date(18, 9), dueAt: nil, state: .active,
                       checkIn: .none, steps: [F.step(1, "Book the skip"), F.step(2, "Sort the shelves")],
                       source: .wearer))
        await expect(nil, tool, ["action": "status", "goal": "Clear the garage"])
        await expect("Marked a goal step done", tool,
                     ["action": "step_done", "goal": "Clear the garage", "step": "Book the skip"])
        await expect("Didn't change a goal", tool,
                     ["action": "step_done", "goal": "Clear the garage", "step": "Paint the fence"], "no such step")
        await expect("Paused a goal", tool, ["action": "pause", "goal": "Clear the garage"])
        await expect("Picked a goal back up", tool, ["action": "resume", "goal": "Clear the garage"])
        await expect("Set a goal aside", tool, ["action": "abandon", "goal": "Clear the garage"])
    }

    func testScheduledTasks() async {
        let tool = AgentScheduleTool()
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change a scheduled task", tool, ["action": "create", "task_name": "Tides"])
        await expect("Didn't change a scheduled task", tool, ["action": "delete", "task_id": "nope"])
        await expect("Scheduled a task for you", tool,
                     ["action": "create", "task_name": "Tides", "task_prompt": "Look up the tide", "interval_minutes": 60])
        guard let id = AgentScheduler.savedTasks().first?.id else { return XCTFail("the task was not kept") }
        await expect("Didn't change a scheduled task", tool, ["action": "enable", "task_id": id], "it was already on")
        await expect("Turned off a scheduled task", tool, ["action": "disable", "task_id": id])
        await expect("Turned on a scheduled task", tool, ["action": "enable", "task_id": id])
        await expect("Deleted a scheduled task", tool, ["action": "delete", "task_id": id])
    }

    func testCalendarChanges() async {
        let store = CalendarChangeToolTests.FakeCalendar()
        let tool = CalendarTool(eventStore: store)
        await expect(nil, tool, ["action": "today"])
        await expect("Added an event to your calendar", tool,
                     ["action": "create", "title": "Tide pools", "date": "tomorrow", "start_time": "09:00"])
        await expect("Didn't change your calendar", tool, ["action": "move", "search": "kelp", "start_time": "10:00"])
        await expect("Moved an event on your calendar", tool,
                     ["action": "move", "search": "tide pools", "start_time": "10:00"])
        await expect("Changed an event on your calendar", tool,
                     ["action": "update", "search": "tide pools", "title": "Rock pools"])
        await expect("Undid your last calendar change", tool, ["action": "undo"])
        await expect("Didn't change your calendar", tool, ["action": "undo"], "only one is kept")
        await expect("Deleted an event from your calendar", tool, ["action": "delete", "search": "tide pools"])
    }

    func testAlarms() async {
        let real = AlarmToolTests.FakeScheduler(authorization: .authorized)
        let notice = AlarmToolTests.FakeScheduler(authorization: .authorized)
        let now = Date()
        await expect("Didn't set an alarm", AlarmTool(realAlarm: real, fallback: notice, now: { now }), [:])
        await expect("Set an alarm for you", AlarmTool(realAlarm: real, fallback: notice, now: { now }),
                     ["time": "7:00 AM"])
        await expect("Set a notification alarm for you", AlarmTool(realAlarm: nil, fallback: notice, now: { now }),
                     ["time": "7:00 AM"])
        let tool = AlarmTool(realAlarm: real, fallback: notice, now: { now }, pause: {})
        await expect(nil, tool, ["action": "show"])
        await expect("Set an alarm for you", tool, ["time": "8:00 AM"])
        await expect("Didn't cancel an alarm", tool, ["action": "cancel"], "two match, so it asks which")
        await expect("Didn't cancel an alarm", tool, ["action": "cancel", "time": "3:00 AM"], "none matches")
        await expect("Cancelled your alarms", tool, ["action": "clear"])
        await expect("Didn't cancel an alarm", tool, ["action": "clear"], "there were none")
        await expect("Set an alarm for you", tool, ["time": "7:00 AM"])
        await expect("Cancelled an alarm", tool, ["action": "cancel", "time": "7:00 AM"])
    }

    func testTimersAndFocus() async {
        var timer = TimerTool()
        timer.utterance = { nil }
        await expect("Didn't start a timer", timer, [:])
        await expect("Didn't start a timer", timer, ["seconds": 900_000])

        let focus = PomodoroTool()
        await expect("Didn't change your focus session", focus, ["action": "end"], "none was running")
        await expect(nil, focus, ["action": "check"])
    }

    // MARK: - Places

    func testPlaces() async {
        await expect("Didn't save a place", SaveLocationTool(locationService: LocationService()), [:])

        let monitor = GeofenceToolTests.FakeRegionMonitor()
        let alerts = GeofenceTool(locationService: LocationService(), regionMonitor: monitor)
        let office: [String: Any] = ["action": "create", "name": "office", "latitude": -36.85,
                                     "longitude": 174.76, "trigger": "enter"]
        await expect(nil, alerts, ["action": "list"])
        await expect("Didn't change your place alerts", alerts, ["action": "delete", "name": "office"])
        await expect("Didn't change your place alerts", alerts, ["action": "clear"], "there were none")
        await expect("Set a place alert for you", alerts, office)
        await expect("Removed a place alert", alerts, ["action": "delete", "name": "office"])
        monitor.regionAuthorizationStatus = .denied
        await expect("Didn't change your place alerts", alerts, office, "location is denied")
        monitor.regionAuthorizationStatus = .notDetermined
        await expect("Saved a place alert that needs location access", alerts, office)
    }

    func testCarReminders() async throws {
        let suite = "GeneralToolTrailTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tool = CarReminderTool(service: CarReminderService(defaults: defaults))
        let parcel: [String: Any] = ["message": "Take the parcel in", "when": "getting_out"]
        await expect("Didn't change your car reminders", tool, ["when": "getting_out"], "nothing to say")
        await expect(nil, tool, ["action": "list"])
        await expect("Set a car reminder for you", tool, parcel)
        await expect("Didn't change your car reminders", tool, parcel, "already set")
        await expect("Removed a car reminder", tool, ["action": "delete", "message": "parcel"])
        await expect("Didn't change your car reminders", tool, ["action": "clear"], "there were none")
    }

    func testKeepAsking() async {
        let world = KeepAskingWorld()
        let tool = KeepAskingTool(service: world.service)
        let tablets: [String: Any] = ["action": "add", "title": "Take your tablets", "first_ask": "7:15", "days": "weekdays"]
        await expect("Didn't change what I keep asking about", tool, ["action": "add"], "nothing to ask about")
        await expect(nil, tool, ["action": "list"])
        await expect("Set something to keep asking about", tool, tablets)
        world.now = KeepAskingFx.at("2026-03-05", 7, 16)
        await expect("Stopped asking for the day", tool, ["action": "stop_today"])
        await expect("Marked something done and stopped asking", tool, ["action": "done"])
        await expect("Didn't change what I keep asking about", tool, ["action": "done"], "already done")
        await expect("Stopped asking about something for good", tool, ["action": "remove", "title": "tablets"])
        await expect("Didn't change what I keep asking about", tool, ["action": "remove"], "nothing there")
    }

    func testShifts() async {
        var tool = ShiftsTool()
        tool.store = ShiftStore(directory: root.appendingPathComponent("Shifts"))
        tool.confirm = { _ in .approved }
        await expect("Didn't change your shifts", tool, ["action": "set"], "no pattern given")
        await expect(nil, tool, ["action": "next"], "none set")
        await expect("Set your shifts", tool, ["action": "set", "cycle": "2 days 7:00-15:00, 2 off", "starts_on": "today"])
        await expect("Didn't change your shifts", tool, ["action": "set", "cycle": "2 days 7:00-15:00, 2 off",
                                                         "starts_on": "today"], "already those")
        await expect("Changed your shifts", tool, ["action": "set", "cycle": "2 days 8:00-16:00, 2 off", "starts_on": "today"])
        await expect(nil, tool, ["action": "on_date", "date": "tomorrow"])
        await expect("Changed a day in your shifts", tool, ["action": "change", "date": "tomorrow", "shift": "off"])
        await expect("Swapped two days in your shifts", tool, ["action": "swap", "date": "today", "with_date": "tomorrow"])
        await expect("Removed your shifts", tool, ["action": "clear"])
        await expect("Didn't change your shifts", tool, ["action": "clear"], "none left")
    }

    func testWatch() async {
        let world = WatchWorld()
        var tool = WatchTool()
        tool.runner = world.runner
        await expect("Didn't change what I'm watching for", tool, ["action": "add"], "nothing to watch for")
        await expect(nil, tool, ["action": "list"])
        await expect("Started watching for something", tool, ["action": "add", "waiting_for": "council letter"])
        await expect("Didn't change what I'm watching for", tool, ["action": "add", "waiting_for": "council letter"], "already there")
        await expect("Paused something I was watching for", tool, ["action": "pause", "name": "letter"])
        await expect("Didn't change what I'm watching for", tool, ["action": "pause", "name": "letter"], "already paused")
        await expect("Went back to watching for something", tool, ["action": "resume", "name": "letter"])
        await expect(nil, tool, ["action": "why"])
        await expect("Stopped watching for something", tool, ["action": "remove", "name": "letter"])
        await expect("Didn't change what I'm watching for", tool, ["action": "remove", "name": "letter"], "nothing there")
    }

    func testParking() async {
        let store = ParkingStore(directory: root, keepHistory: { false })
        var fails = false
        let here = CLLocation(coordinate: .init(latitude: -36.85, longitude: 174.76), altitude: 0,
                              horizontalAccuracy: 12, verticalAccuracy: -1, timestamp: Date())
        let tool = ParkingTool(seams: .init(
            store: { store }, currentLocation: { here }, photoFlow: { nil },
            startDirections: { _, _ in
                if fails { throw NavigationError.noRoute }
                return "Starting walking directions."
            },
            showPin: { _ in }, metric: { true }, now: { Date() }, keepHistory: { false }, ingest: { _ in }))
        await expect(nil, tool, [:], "where the car is, by default")
        await expect(nil, tool, ["action": "where"])
        await expect("Didn't start directions back to your car", tool, ["action": "take_me"], "nothing was saved")
        await expect("Saved where you parked", tool, ["action": "save", "details": "level 2, space 41"])
        await expect("Corrected where you parked", tool, ["action": "correct", "details": "level 3"])
        await expect("Started directions back to your car", tool, ["action": "guide"])
        fails = true
        await expect("Didn't start directions back to your car", tool, ["action": "guide"], "no route")
        await expect("Cleared your parking spot", tool, ["action": "found"])
    }

    func testTours() async {
        var plan = TourPlan()
        plan.addStop(title: "Harbour steps")
        plan.addStop(title: "Glasshouse")
        var tool = TourTool()
        await expect("Didn't change your tour", tool, ["action": "next"], "no tour is active")
        tool.activeTour = { ("coast", "Coast walk", plan) }
        tool.save = { moved, _ in plan = moved }
        await expect(nil, tool, [:], "where is the default")
        await expect("Moved your tour to the next stop", tool, ["action": "next"])
        await expect("Didn't change your tour", tool, ["action": "next"], "that was the last stop")
        await expect("Moved your tour back a stop", tool, ["action": "back"])
        await expect("Didn't change your tour", tool, ["action": "go_to", "stop": "Lighthouse"], "no such stop")
        await expect("Moved your tour to a stop", tool, ["action": "go_to", "stop": "Glasshouse"])

        var started: String?
        var starter = TourTool()
        starter.allTours = { [("coast", "Coast walk", plan)] }
        starter.start = { started = $0 }
        await expect("Started a tour", starter, ["action": "start", "tour": "Coast walk"])
        XCTAssertEqual(started, "coast")
    }

    // MARK: - Guides, coaching and practice

    func testPlaybooks() async {
        let store = PlaybookStore()
        var tool = PlaybookTool()
        tool.playbookStore = store
        await expect(nil, tool, ["action": "list"])
        await expect("Didn't change a playbook", tool, ["action": "next"], "none is running")
        await expect("Didn't change a playbook", tool, ["action": "start", "playbook_id": "no such playbook"])
        await expect("Made a new playbook", tool,
                     ["action": "create", "name": "Fern care", "steps": ["Water", "Feed", "Mist"]])
        await expect("Started a playbook", tool, ["action": "start", "name": "Fern care"])
        await expect("Didn't change a playbook", tool, ["action": "back"], "it is on the first step")
        await expect("Moved on a step in a playbook", tool, ["action": "next"])
        await expect("Went back a step in a playbook", tool, ["action": "back"])
        await expect("Added a note to the playbook", tool, ["action": "add_note", "note": "Used rainwater"])
        await expect("Recorded a result in the playbook", tool, ["action": "add_result", "result": "Soil is damp"])
        await expect("Changed the steps of a playbook", tool, ["action": "insert_step", "step_title": "Turn the pot"])
        await expect("Skipped a playbook step", tool, ["action": "skip"])
        await expect(nil, tool, ["action": "status"])
        await expect("Finished a playbook", tool, ["action": "finish"])
        withExtendedLifetime(store) {}
    }

    func testFirstAid() async {
        let service = FirstAidAssistService.shared
        service.stop()
        defer { service.stop() }
        await expect("Didn't change first-aid guidance", FirstAidTool(), ["action": "start", "protocol": "nope"])
        await expect("Didn't change first-aid guidance", FirstAidTool(), ["action": "next"], "none is running")
        await expect("Didn't change first-aid guidance", FirstAidTool(), ["action": "stop"], "none is running")
        await expect("Started first-aid guidance", FirstAidTool(), ["action": "start", "protocol": "cpr"])
        await expect("Moved on a step in first-aid guidance", FirstAidTool(), ["action": "next"])
        await expect("Went back a step in first-aid guidance", FirstAidTool(), ["action": "back"])
        await expect("Stopped first-aid guidance", FirstAidTool(), ["action": "stop"])
    }

    func testFitnessAndGolf() async {
        var fitness = FitnessCoachingTool()
        fitness.workoutSaver = { _, _, _, _ in false }
        fitness.noteSaver = { _ in }
        await expect(nil, fitness, ["action": "status"])
        await expect("Didn't change your workout", fitness, ["action": "stop_workout"], "none is running")
        await expect("Didn't change your workout", fitness, ["action": "log_exercise", "exercise": "squats"])
        await expect("Started a workout", fitness, ["action": "start_workout", "workout_type": "yoga"])
        await expect("Didn't change your workout", fitness, ["action": "start_workout"], "one is already running")
        await expect("Logged an exercise", fitness, ["action": "log_exercise", "exercise": "squats", "reps": 5])
        await expect("Finished your workout", fitness, ["action": "stop_workout"])
        await expect(nil, fitness, ["action": "step_goal"], "only asked what it is")
        await expect("Set your step goal", fitness, ["action": "step_goal", "daily_step_goal": 8000])

        let golf = GolfModeTool(locationService: LocationService())
        await expect("Didn't change your golf round", golf, ["action": "end_round"], "none is running")
        await expect("Started a golf round", golf, ["action": "start_round"])
        await expect("Logged a golf score", golf, ["action": "log_score", "hole_number": 1, "score": 4, "par": 4])
        await expect(nil, golf, ["action": "round_summary"])
        await expect("Finished a golf round", golf, ["action": "end_round"])
    }

    func testLiveCoachWithNothingRunning() async {
        LiveCoachService.shared.stop()
        await expect("Didn't change live coaching", LiveCoachTool(), ["action": "stop"])
        await expect(nil, LiveCoachTool(), [:], "status is the default")
    }

    func testStudy() async {
        let service = StudyService.shared
        let (store, clock, generate) = (service.store, service.clock, service.generate)
        defer { service.store = store; service.clock = clock; service.generate = generate; service.stop() }
        service.store = StudyStore(directory: root)
        service.clock = { 1000 }
        service.generate = { _, _, _ in nil }
        service.stop()
        service.clearScan()
        await expect(nil, StudyTool(), ["action": "list"])
        await expect("Didn't change your study session", StudyTool(), ["action": "make_deck", "text": "ferns"],
                     "no deck came back")
        await expect("Didn't change your study session", StudyTool(), ["action": "answer", "value": "1"])
        await expect("Didn't change your study session", StudyTool(), ["action": "stop"], "nothing was running")
        service.generate = { _, _, _ in
            ["summary": ["title": "Ferns", "overview": "Basics.", "key_points": ["fronds"]],
             "flashcards": [["front": "What is a frond?", "back": "A fern's leaf"]],
             "quiz": [["prompt": "A frond is a?", "options": ["Root", "Leaf"], "correct_index": 1]]]
        }
        await expect("Made a study deck for you", StudyTool(), ["action": "make_deck", "text": "ferns"])
        await expect("Started a quiz", StudyTool(), ["action": "quiz"])
        await expect("Didn't change your study session", StudyTool(), ["action": "answer", "value": "giraffe"])
        await expect("Answered a quiz question", StudyTool(), ["action": "answer", "value": "2"])
        await expect("Started going over your flashcards", StudyTool(), ["action": "review"])
        await expect("Turned over a flashcard", StudyTool(), ["action": "flip"])
        await expect("Stopped studying", StudyTool(), ["action": "stop"])
    }

    // MARK: - Podcasts, add-ons and the topic

    func testPodcasts() async {
        let directory = TrailPodcastDirectory()
        var opens = false
        var tool = PodcastTool()
        tool.makeEnvironment = {
            PodcastToolEnvironment(directory: directory, open: { _ in opens }, playbackRequested: {},
                                   holdsTempleTaps: { false })
        }
        await expect("Didn't open a podcast", tool, ["query": "The Morning Ledger"], "no such show")
        directory.shows = [PodcastShow(id: "100200300", title: "The Morning Ledger", author: "Harbourline Audio",
                                       pageURL: URL(string: "https://podcasts.apple.com/nz/podcast/x/id100200300"))]
        await expect("Didn't open a podcast", tool, ["query": "The Morning Ledger"], "it would not open")
        opens = true
        await expect("Opened a podcast for you", tool, ["query": "The Morning Ledger"])
        await expect(nil, tool, ["action": "search", "query": "The Morning Ledger"])
    }

    func testBuildingAnAddOn() async {
        let clock = FakeAddOnClock()
        let store = AddOnStore(directory: root.appendingPathComponent("addons"), backupDirectory: root)
        let model = ScriptedAuthoringModel()
        model.holdFirstReply = true
        let service = AddOnAuthoringService(
            store: store,
            drafts: AddOnDraftStore(directory: root.appendingPathComponent("drafts"), backupDirectory: root),
            install: AddOnInstallService(store: store, context: { .init() }, fetch: { _ in Data() },
                                         networkDecision: .allowHardenedFetch),
            dependencies: .init(
                model: model, search: { _ in "" }, docs: FakeDocsFetcher(),
                transport: FakeAddOnHTTPTransport(clock: clock, json: "{}"), clock: clock,
                consent: { _ in .declined }, conditions: { .init(agentModeEnabled: true) },
                runContext: { _ in
                    RecipeRunContext(now: clock.now(), timeZone: .gmt, locale: Locale(identifier: "en_NZ"),
                                     units: .metric, location: nil)
                }))
        defer { model.release() }
        var tool = BuildAddOnTool()
        tool.service = { service }
        tool.availability = { nil }
        await expect("Didn't stop building an add-on", tool, ["action": "cancel"], "nothing is being built")
        await expect("Didn't start building an add-on", tool,
                     ["action": "improve", "addon": "Ferry Times", "goal": "weekends"], "there is no such add-on")
        await expect("Started building an add-on for you", tool, ["action": "start", "goal": "tide times at the coast"])
        await expect("Didn't start building an add-on", tool, ["action": "start", "goal": "ferry times"],
                     "one is already being built")
        await expect(nil, tool, ["action": "status"])
        await expect("Stopped building an add-on", tool, ["action": "cancel"])
    }

    func testNewTopicIsOnlyAskedFor() async {
        await expect("Asked for a new topic", NewTopicTool(currentUtterance: { "start a new topic" }), [:])
        await expect("Didn't start a new topic", NewTopicTool(currentUtterance: { "what's the weather" }), [:])
    }
}

private final class TrailPodcastDirectory: PodcastDirectorySearching, @unchecked Sendable {
    var shows: [PodcastShow] = []
    func searchShows(matching term: String, limit: Int) async throws -> [PodcastShow] { shows }
    func episodes(ofShow showID: String, limit: Int) async throws -> [PodcastEpisode] { [] }
}
