import XCTest
@testable import OpenGlasses

/// "Where's the garage remote?" when what was saved is "spare garage remote", or a fact said as
/// "remember that…". Finding is generous and says what it found; forgetting is not.
@MainActor
final class ObjectMemoryLookupTests: XCTestCase {

    private var suite: String!
    private var defaults: UserDefaults!
    private var store: ObjectMemoryStore!

    override func setUp() {
        super.setUp()
        suite = "ObjectMemoryLookupTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        store = ObjectMemoryStore(defaults: defaults)
    }

    override func tearDown() {
        store = nil
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func put(_ name: String, _ place: String, daysAgo: Double = 1) {
        store.save(ObjectMemoryEntry(id: UUID().uuidString, objectName: name, locationDescription: place,
                                     latitude: nil, longitude: nil,
                                     savedAt: Date().addingTimeInterval(-daysAgo * 86_400 - 60)))
    }

    private func fact(_ text: String, topic: String = "general", daysAgo: Double = 1,
                      store: MemoryFactStore = .semantic) -> MemoryFact {
        MemoryFact(id: MemoryFactID(store: store, recordID: UUID().uuidString), text: text,
                   kind: .semantic(topic: topic), origin: .toldMe,
                   createdAt: Date().addingTimeInterval(-daysAgo * 86_400))
    }

    private func run(_ action: String, _ object: String, facts: [MemoryFact] = [],
                     memoryOn: Bool = true) async throws -> String {
        var tool = ObjectMemoryTool(locationService: LocationService())
        tool.store = store
        tool.facts = { facts }
        tool.memoryEnabled = { memoryOn }
        return try await tool.execute(args: ["action": action, "object": object])
    }

    // MARK: - Names

    func testHowCloseASavedNameIs() {
        func closeness(_ saved: String, _ asked: String) -> ObjectNameMatcher.Closeness? {
            ObjectNameMatcher.closeness(of: saved, to: asked)
        }
        XCTAssertEqual(closeness("keys", "the keys"), .same)
        XCTAssertEqual(closeness("keys", "My Key"), .same)
        XCTAssertEqual(closeness("batteries", "battery"), .same)
        XCTAssertEqual(closeness("moving boxes", "moving box"), .same)
        XCTAssertEqual(closeness("clé de la cave", "cle de la cave"), .same)
        XCTAssertEqual(closeness("spare garage remote", "garage remote"), .fuller)
        XCTAssertEqual(closeness("sam's bike lock", "bike lock"), .fuller)
        XCTAssertEqual(closeness("keys", "spare keys"), .looser)
        XCTAssertEqual(closeness("备用车库遥控器", "车库遥控器"), .fuller)

        XCTAssertNil(closeness("cardigan", "car"), "only whole words count")
        XCTAssertNil(closeness("tv remote", "garage remote"), "one shared word is not the same thing")
        XCTAssertNil(closeness("room 5 key", "room 6 key"))
        XCTAssertNil(closeness("keys", ""))
    }

    // MARK: - Find

    func testAShorterNameFindsTheSavedOne() async throws {
        put("spare garage remote", "top drawer of the hallway cabinet", daysAgo: 3)
        let reply = try await run("find", "garage remote")
        XCTAssertEqual(reply, "Spare garage remote: top drawer of the hallway cabinet, saved 3 days ago.")
    }

    func testTheSameNameWinsOverALongerOne() async throws {
        put("car keys", "hook by the door")
        put("keys", "hall table")
        let reply = try await run("find", "the keys")
        XCTAssertTrue(reply.contains("hall table"))
        XCTAssertFalse(reply.contains("hook by the door"))
    }

    func testSeveralMatchesAreAllSaid() async throws {
        put("car keys", "hook by the door")
        put("house keys", "blue bowl")
        let reply = try await run("find", "keys")
        XCTAssertTrue(reply.hasPrefix("I have 2 that could be your keys."), reply)
        XCTAssertTrue(reply.contains("hook by the door"))
        XCTAssertTrue(reply.contains("blue bowl"))
    }

    func testALooserNameIsOfferedNotClaimed() async throws {
        put("keys", "hall table")
        let reply = try await run("find", "spare keys")
        XCTAssertTrue(reply.hasPrefix("I don't have anything saved for your spare keys. The closest I have is: Keys: hall table"),
                      reply)
    }

    func testAFactSaidAsRememberThatIsFound() async throws {
        let reply = try await run("find", "keys", facts: [
            fact("spare keys: in the kitchen drawer"), fact("neighbour: Mike, who has our keys"),
        ])
        XCTAssertEqual(reply, "From your saved facts: spare keys: in the kitchen drawer.",
                       "a fact about the thing comes before one that only mentions it")
    }

    func testAFactThatOnlyMentionsItIsUsedWhenThereIsNothingBetter() async throws {
        let reply = try await run("find", "ladder", facts: [fact("neighbour: Mike, who borrowed the ladder")])
        XCTAssertTrue(reply.contains("Mike, who borrowed the ladder"))
    }

    func testAFactBeatsALooserObject() async throws {
        put("keys", "hall table")
        let reply = try await run("find", "spare keys", facts: [fact("spare keys: in the kitchen drawer")])
        XCTAssertTrue(reply.contains("kitchen drawer"))
        XCTAssertFalse(reply.contains("hall table"))
    }

    func testANewerFactIsAddedAndAnOlderOneIsNot() async throws {
        put("passport", "desk drawer", daysAgo: 5)
        let reply = try await run("find", "passport", facts: [
            fact("passport: in the travel bag", daysAgo: 1), fact("passport: in the safe", daysAgo: 30),
        ])
        XCTAssertTrue(reply.contains("desk drawer"))
        XCTAssertTrue(reply.contains("Saved since then: passport: in the travel bag."))
        XCTAssertFalse(reply.contains("in the safe"))
    }

    func testHealthFactsAndTheAssistantsOwnNotesStayOut() async throws {
        let reply = try await run("find", "inhaler", facts: [
            fact("inhaler: for asthma, by the bed", topic: "health"),
            fact("They looked for the inhaler twice", store: .diary),
        ])
        XCTAssertEqual(reply, "I don't have anything saved about where your inhaler is.")
    }

    func testMemorySwitchedOffReadsNoFactsAndSaysSo() async throws {
        let reply = try await run("find", "keys", facts: [fact("spare keys: in the kitchen drawer")], memoryOn: false)
        XCTAssertFalse(reply.contains("kitchen drawer"))
        XCTAssertTrue(reply.contains("Saved memory is turned off"))
    }

    func testSavedHereReadsAsAPlace() async throws {
        put("bike", "here")
        let reply = try await run("find", "bike")
        XCTAssertTrue(reply.hasPrefix("Bike: where you were when you told me, saved 1 day ago."), reply)
    }

    // MARK: - Forget

    func testForgetTakesTheSameNameOnly() async throws {
        put("keys", "hall table")
        let forgotten = try await run("forget", "the keys")
        XCTAssertEqual(forgotten, "Forgotten: keys.")
        XCTAssertTrue(store.all().isEmpty)
    }

    func testForgetNamesANearMatchAndKeepsIt() async throws {
        put("spare garage remote", "hallway cabinet")
        let reply = try await run("forget", "garage remote")
        XCTAssertTrue(reply.contains("I haven't forgotten anything"))
        XCTAssertTrue(reply.contains("spare garage remote"))
        XCTAssertEqual(store.all().count, 1)
    }

    // MARK: - The brain

    func testTheBrainSearchReadsWhereThingsAre() async throws {
        put("spare garage remote", "hallway cabinet")
        put("tent", "loft")
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ObjectMemoryLookupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var brain = BrainTool()
        brain.brainStore = BrainStore(directory: dir)
        brain.objectStore = store
        let reply = try await brain.execute(args: ["action": "query", "question": "Where's the garage remote?"])
        XCTAssertTrue(reply.contains("WHERE THINGS ARE:\n- spare garage remote: hallway cabinet"), reply)
        XCTAssertFalse(reply.contains("tent"))
    }
}
