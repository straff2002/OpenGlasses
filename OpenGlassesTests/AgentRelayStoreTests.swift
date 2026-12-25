import XCTest
@testable import OpenGlasses

/// A phone's file and keychain, in memory.
@MainActor
final class AgentRelayMemoryBacking {
    var file: Data?
    var secrets: [String: Data] = [:]
    private(set) var everySecretWritten: [Data] = []
    var locked = false
    struct Locked: Error {}

    var store: AgentRelayStore.Backing {
        .init(readFile: { [self] in if locked { throw Locked() }; return file },
              writeFile: { [self] in if locked { throw Locked() }; file = $0 },
              readSecret: { [self] in if locked { throw Locked() }; return secrets[$0] },
              writeSecret: { [self] in if locked { throw Locked() }; secrets[$1] = $0; everySecretWritten.append($0) },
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
        try store.adopt(staged: try store.stage(secrets, at: now), address: secrets.address, at: now, codeExpiresAt: now + 600)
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
        XCTAssertEqual(again.record(record.id)?.codeExpiresAt, now + 600)
        XCTAssertEqual(again.record(record.id)?.grant.level(for: .addReminder), .always)
        XCTAssertEqual(try again.secrets(for: record.id, name: record.name), secrets)
        XCTAssertTrue(again.retired.isEmpty)
        let file = String(decoding: try XCTUnwrap(backing.file), as: UTF8.self)
        XCTAssertFalse(file.contains(secrets.address.secretText))
        XCTAssertFalse(file.contains(secrets.ownerToken.secretText))
        XCTAssertEqual(Array(backing.secrets.keys), [AgentRelayStore.key(record.id)])
    }

    func testANewSignInReplacesTheReadSecretAndKeepsTheRest() throws {
        let store = AgentRelayStore(backing: backing.store)
        let old = try secrets()
        let record = try made(store, old)
        try store.update(record.id) {
            $0.grant.set(.never, for: .addNote)
            $0.droppedCount = 4
            $0.firstSeen["m"] = now
            $0.signedIn = true
            $0.claimedName = "Codex"
            $0.codeExpiresAt = nil
        }
        let new = old.withFreshSecret()
        try store.signInRenewed(record.id, secrets: new, codeExpiresAt: now + 900)
        let after = try XCTUnwrap(store.record(record.id))
        XCTAssertEqual(after.mailboxID, old.address.mailboxID)
        XCTAssertEqual(after.grant.level(for: .addNote), .never)
        XCTAssertEqual(after.droppedCount, 4)
        XCTAssertEqual(after.firstSeen, ["m": now])
        XCTAssertFalse(after.signedIn)
        XCTAssertNil(after.claimedName)
        XCTAssertEqual(after.codeExpiresAt, now + 900)
        let kept = try XCTUnwrap(try store.secrets(for: record.id, name: "Claude"))
        XCTAssertEqual(kept, new)
        XCTAssertNotEqual(kept.address.secretText, old.address.secretText)
        XCTAssertEqual(kept.ownerToken, old.ownerToken)
        XCTAssertTrue(store.retired.isEmpty)
        XCTAssertEqual(Array(backing.secrets.keys), [AgentRelayStore.key(record.id)])
        XCTAssertThrowsError(try store.signInRenewed(UUID(), secrets: new, codeExpiresAt: now)) {
            XCTAssertEqual($0 as? AgentRelayStore.StoreError, .unknownAddress)
        }
        XCTAssertEqual(backing.secrets.count, 1)
    }

    func testWhereASignInStands() throws {
        var record = AgentRelayRecord(address: try secrets().address, createdAt: now, codeExpiresAt: now + 600)
        XCTAssertEqual(record.signInState(at: now), .waiting(until: now + 600))
        XCTAssertEqual(record.signInState(at: now + 600), .codeRanOut)
        record.signedIn = true
        record.codeExpiresAt = nil
        XCTAssertEqual(record.signInState(at: now), .connected)
        record.signedIn = false
        XCTAssertEqual(record.signInState(at: now), .signedOut)
        XCTAssertEqual(record.publicAddress, "https://relay.example.test/mcp")
    }

    // MARK: - What the build before the sign-in wrote

    /// A file and keychain items as they were when each agent had an address with a secret in it.
    private func writeSecretAddressRecords() throws -> (record: UUID, retired: UUID) {
        let record = UUID(), retired = UUID()
        let mailbox = "AQIDBAUGBwgJCgsMDQ4PEA", secret = AgentRelayBase64URL.encode(Data(0x20...0x3f))
        backing.file = Data("""
        {"version":1,"records":[{"id":"\(record.uuidString)","name":"Claude","host":"relay.example.test",\
        "mailboxID":"\(mailbox)","createdAt":"2026-12-24T10:00:00.000Z","grant":{"levels":{},"runs":[]},"tellsReasons":true,\
        "standing":"active","droppedCount":0,"firstSeen":{},"finished":[]}],\
        "retired":[{"id":"\(retired.uuidString)","retiredAt":"2026-12-24T10:00:00.000Z"}]}
        """.utf8)
        for id in [record, retired] {
            backing.secrets[AgentRelayStore.key(id)] = Data("""
            {"address":"https://relay.example.test/a/\(mailbox).\(secret)/mcp","ownerToken":"\(secret)",\
            "phoneKey":"\(Data(repeating: 0x42, count: 32).base64EncodedString())"}
            """.utf8)
        }
        return (record, retired)
    }

    func testASecretAddressIsRemovedWithItsKeychainItem() throws {
        _ = try writeSecretAddressRecords()
        let store = AgentRelayStore(backing: backing.store)
        XCTAssertTrue(store.isLoaded)
        XCTAssertTrue(store.records.isEmpty && store.retired.isEmpty)
        XCTAssertTrue(backing.secrets.isEmpty)
        XCTAssertNil(backing.file)
        let record = try made(store, try secrets())
        XCTAssertEqual(AgentRelayStore(backing: backing.store).records.map(\.id), [record.id])
    }

    /// The keychain could not be opened: nothing is loaded, and it is done the next time.
    func testRemovingASecretAddressIsFinishedLater() throws {
        let (old, _) = try writeSecretAddressRecords()
        var stuck = backing.store
        stuck.deleteSecret = { _ in throw AgentRelayMemoryBacking.Locked() }
        let store = AgentRelayStore(backing: stuck)
        XCTAssertFalse(store.isLoaded)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertNotNil(backing.file)
        XCTAssertNotNil(backing.secrets[AgentRelayStore.key(old)])
        XCTAssertTrue(AgentRelayStore(backing: backing.store).isLoaded)
        XCTAssertTrue(backing.secrets.isEmpty)
    }

    /// An item in the old shape under a row in the new one: that row goes, the others stay.
    func testARowWhoseItemCannotBeReadIsNotHalfLoaded() throws {
        let store = AgentRelayStore(backing: backing.store)
        let good = try made(store, try secrets()), bad = try made(store, try secrets("desk"))
        backing.secrets[AgentRelayStore.key(bad.id)] = Data(#"{"address":"https://relay.example.test/a/x.y/mcp"}"#.utf8)
        let again = AgentRelayStore(backing: backing.store)
        XCTAssertEqual(again.records.map(\.id), [good.id])
        XCTAssertEqual(Array(backing.secrets.keys), [AgentRelayStore.key(good.id)])
        XCTAssertEqual(AgentRelayStore(backing: backing.store).records.map(\.id), [good.id])
    }

    func testAFileThatIsNotOursIsNoAgents() {
        for text in ["", "not json", "[]", #"{"version":99,"records":[]}"#, #"{"version":1}"#] {
            backing.file = Data(text.utf8)
            let store = AgentRelayStore(backing: backing.store)
            XCTAssertTrue(store.isLoaded && store.records.isEmpty, text)
        }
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
        var record = AgentRelayRecord(address: try secrets().address, createdAt: now, codeExpiresAt: now + 600)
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
            XCTAssertFalse(text.contains(secrets.address.secretText))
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
