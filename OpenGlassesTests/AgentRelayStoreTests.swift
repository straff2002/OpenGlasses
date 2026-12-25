import XCTest
@testable import OpenGlasses

/// A phone's file and keychain, in memory.
@MainActor
final class AgentRelayMemoryBacking {
    var file: Data?
    var secrets: [String: Data] = [:]
    var locked = false
    struct Locked: Error {}

    var store: AgentRelayStore.Backing {
        .init(readFile: { [self] in if locked { throw Locked() }; return file },
              writeFile: { [self] in if locked { throw Locked() }; file = $0 },
              readSecret: { [self] in if locked { throw Locked() }; return secrets[$0] },
              writeSecret: { [self] in if locked { throw Locked() }; secrets[$1] = $0 },
              deleteSecret: { [self] in if locked { throw Locked() }; secrets[$0] = nil })
    }
}

@MainActor
final class AgentRelayStoreTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let backing = AgentRelayMemoryBacking()

    private func secrets(_ name: String = "Claude") throws -> AgentRelaySecrets {
        AgentRelaySecrets(address: try .make(host: "relay.example.test", name: name), phoneKey: .init(), ownerToken: .make())
    }

    private func made(_ store: AgentRelayStore, _ secrets: AgentRelaySecrets) throws -> AgentRelayRecord {
        try store.adopt(staged: try store.stage(secrets, at: now), address: secrets.address, at: now)
    }

    func testRoundTripAndNoSecretInTheFile() throws {
        let store = AgentRelayStore(backing: backing.store)
        let secrets = try secrets()
        let record = try made(store, secrets)
        try store.update(record.id) {
            $0.grant.set(.always, for: .addReminder)
            $0.firstSeen["msg-1"] = now
            $0.finished = [.init(id: "msg-0", outcome: .delivered, at: now, acknowledged: true)]
        }
        let again = AgentRelayStore(backing: backing.store)
        XCTAssertEqual(again.records, store.records)
        XCTAssertEqual(again.record(record.id)?.grant.level(for: .addReminder), .always)
        XCTAssertEqual(try again.secrets(for: record.id, name: record.name), secrets)
        XCTAssertTrue(again.retired.isEmpty)
        let file = String(decoding: try XCTUnwrap(backing.file), as: UTF8.self)
        let secret = secrets.address.secretURLString.components(separatedBy: ".").last?.replacingOccurrences(of: "/mcp", with: "")
        XCTAssertFalse(file.contains(try XCTUnwrap(secret)))
        XCTAssertFalse(file.contains(secrets.ownerToken.secretText))
        XCTAssertEqual(Array(backing.secrets.keys), [AgentRelayStore.key(record.id)])
    }

    func testRotateReplacesTheSecretsAndKeepsTheRest() throws {
        let store = AgentRelayStore(backing: backing.store)
        let old = try secrets(), new = try secrets()
        let record = try made(store, old)
        try store.update(record.id) { $0.grant.set(.never, for: .addNote); $0.droppedCount = 4; $0.firstSeen["m"] = now }
        let staged = try store.stage(new, at: now)
        try store.replace(record.id, withStaged: staged, secrets: new, at: now + 60)
        let after = try XCTUnwrap(store.record(record.id))
        XCTAssertEqual(after.mailboxID, new.address.mailboxID)
        XCTAssertEqual(after.grant.level(for: .addNote), .never)
        XCTAssertEqual(after.droppedCount, 0)
        XCTAssertTrue(after.firstSeen.isEmpty)
        XCTAssertEqual(try store.secrets(for: record.id, name: "Claude"), new)
        // The old mailbox is still to be deleted, with its own secrets.
        XCTAssertEqual(store.retired.map(\.id), [staged])
        XCTAssertEqual(try store.secrets(for: staged, name: "Claude"), old)
        try store.forgetRetired(staged)
        XCTAssertEqual(Array(backing.secrets.keys), [AgentRelayStore.key(record.id)])
    }

    func testDeleteRemovesTheSecretsOnceTheRelayIsDone() throws {
        let store = AgentRelayStore(backing: backing.store)
        let record = try made(store, try secrets())
        try store.retire(record.id, at: now)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertEqual(AgentRelayStore(backing: backing.store).retired.map(\.id), [record.id])
        try store.forgetRetired(record.id)
        XCTAssertTrue(backing.secrets.isEmpty)
        XCTAssertThrowsError(try store.retire(record.id, at: now)) {
            XCTAssertEqual($0 as? AgentRelayStore.StoreError, .unknownAddress)
        }
    }

    func testDeleteAll() throws {
        let store = AgentRelayStore(backing: backing.store)
        _ = try made(store, try secrets())
        _ = try store.stage(try secrets(), at: now)
        store.deleteAll()
        XCTAssertTrue(backing.secrets.isEmpty)
        XCTAssertNil(backing.file)
        XCTAssertTrue(store.records.isEmpty && store.retired.isEmpty)
    }

    func testNothingIsWrittenOverAFileThatCouldNotBeRead() throws {
        let record = try made(AgentRelayStore(backing: backing.store), try secrets())
        backing.locked = true
        let store = AgentRelayStore(backing: backing.store)
        XCTAssertFalse(store.load())
        XCTAssertThrowsError(try store.stage(try secrets(), at: now)) { XCTAssertEqual($0 as? AgentRelayStore.StoreError, .locked) }
        backing.locked = false
        XCTAssertTrue(store.load())
        XCTAssertEqual(store.records.map(\.id), [record.id])
    }

    func testPruning() throws {
        var record = AgentRelayRecord(address: try secrets().address, createdAt: now)
        record.finished = [.init(id: "old", outcome: .delivered, at: now - AgentRelayLimits.messageLifetime, acknowledged: true),
                           .init(id: "new", outcome: .delivered, at: now - 60, acknowledged: true)]
        record.firstSeen = ["waiting": now, "left": now]
        let pruned = AgentRelayStore.pruned(record, stillInHand: ["waiting"], now: now)
        XCTAssertEqual(pruned.finished.map(\.id), ["new"])
        XCTAssertEqual(Array(pruned.firstSeen.keys), ["waiting"])
    }

    func testSecretsAreRedacted() throws {
        let secrets = try secrets()
        var dumped = ""
        dump(secrets, to: &dumped)
        for text in ["\(secrets)", String(reflecting: secrets), dumped] {
            XCTAssertFalse(text.contains(secrets.ownerToken.secretText))
            XCTAssertFalse(text.contains(secrets.address.secretURLString))
        }
        XCTAssertNil(AgentRelaySecrets(data: Data("{}".utf8), name: "Claude"))
    }

    /// The real file, in a folder of the test's own.
    func testTheFileOnThePhone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = AgentRelayStore.device(directory: folder)
        XCTAssertNil(try device.readFile())
        try device.writeFile(Data("x".utf8))
        XCTAssertEqual(try device.readFile(), Data("x".utf8))
        let url = folder.appendingPathComponent(AgentRelayStore.fileName)
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try device.writeFile(nil)
        XCTAssertNil(try device.readFile())
    }
}
