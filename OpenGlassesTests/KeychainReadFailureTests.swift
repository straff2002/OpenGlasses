import Combine
import XCTest
@testable import OpenGlasses

/// A Keychain that cannot be read says nothing about what is stored. Reading the saved models then
/// must not write anything: treating the failure as "no list yet" ran the first-launch migration on
/// every read, which replaced the active model, could delete the stored list, and posted the
/// defaults change that made the watch observer read again, without end.
///
/// Every case runs on an in-memory Keychain, and none of them spins the run loop on a self-feeding
/// observer without a cap, so a regression fails instead of hanging the suite.
final class KeychainReadFailureTests: XCTestCase {

    private let modelsKey = "savedModelConfigs"
    private let activeKey = "activeModelId"
    private var keychain: FakeKeychain!
    private var savedDefaults: [String: Any?] = [:]

    override func setUp() {
        super.setUp()
        for key in [activeKey, ChatGPTVisionOverrideReset.doneKey] {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
        }
        keychain = FakeKeychain()
        KeychainService.replaceItemCalls(with: keychain.calls)
    }

    override func tearDown() {
        KeychainService.replaceItemCalls(with: .system)
        for (key, value) in savedDefaults { UserDefaults.standard.set(value, forKey: key) }
        super.tearDown()
    }

    // MARK: - The wearer's list and active model survive

    /// The phone restarted and the app launched before its first unlock: reads and adds are
    /// refused, and a delete goes through.
    func testALockedKeychainKeepsTheStoredListAndTheActiveModel() throws {
        let stored = try store([model("mine"), Config.appleIntelligenceDefault])
        UserDefaults.standard.set("mine", forKey: activeKey)
        keychain.readStatus = errSecInteractionNotAllowed
        keychain.writeStatus = errSecInteractionNotAllowed

        for _ in 0..<5 { _ = Config.activeModel }
        XCTAssertEqual(keychain.item(modelsKey), stored, "A failed read replaced or deleted the stored models")
        XCTAssertEqual(UserDefaults.standard.string(forKey: activeKey), "mine",
                       "A failed read replaced the active model")

        keychain.unlock()
        XCTAssertEqual(Config.savedModels.map(\.id), ["mine", Config.appleIntelligenceDefault.id],
                       "The stored models did not come back once the Keychain could be read")
        XCTAssertEqual(Config.activeModel?.id, "mine")
    }

    /// The read fails and a write would work: the worst case for the stored list.
    func testAFailedReadNeverWritesTheListEvenWhenAWriteWouldWork() throws {
        let stored = try store([model("mine"), Config.appleIntelligenceDefault])
        keychain.set("legacy-key", for: "anthropicAPIKey")
        UserDefaults.standard.set("mine", forKey: activeKey)
        keychain.unreadable = [modelsKey]

        _ = Config.savedModels
        // What a screen or a service does: read the list, add to it, save it.
        Config.setSavedModels(Config.savedModels + [model("added")])

        XCTAssertEqual(keychain.item(modelsKey), stored, "A list built on a failed read replaced the stored one")
        XCTAssertEqual(UserDefaults.standard.string(forKey: activeKey), "mine")
    }

    /// Code that switches the model for one turn reads the active id first and puts it back after.
    func testTheActiveModelIdIsStillTheStoredOneWhileTheListIsUnreadable() throws {
        _ = try store([model("mine")])
        UserDefaults.standard.set("mine", forKey: activeKey)
        keychain.unreadable = [modelsKey]
        XCTAssertEqual(Config.activeModelId, "mine", "Putting this id back would replace the wearer's model")
    }

    /// Saving a value the Keychain refuses leaves the old value, not a hole where it was.
    func testARefusedWriteLeavesTheStoredValue() {
        XCTAssertTrue(KeychainService.setString("old", for: "scratch"))
        keychain.writeStatus = errSecInteractionNotAllowed
        XCTAssertFalse(KeychainService.setString("new", for: "scratch"))
        keychain.unlock()
        XCTAssertEqual(KeychainService.string(for: "scratch"), "old")
    }

    // MARK: - Reading writes nothing

    func testReadingWritesNothingWhenTheKeychainIsMissing() {
        // An unsigned simulator build: every call answers -34018.
        keychain.set("legacy-key", for: "anthropicAPIKey")
        keychain.unreadable = [modelsKey]
        keychain.writeStatus = errSecMissingEntitlement
        assertReadingIsFreeOfSideEffects()
    }

    func testReadingWritesNothingWhenTheListIsAbsentAndCannotBeStored() {
        // Reads work and find no list, with an old single key to migrate; nothing can be saved.
        keychain.set("legacy-key", for: "anthropicAPIKey")
        keychain.writeStatus = errSecInteractionNotAllowed
        assertReadingIsFreeOfSideEffects()
    }

    func testReadingWritesNothingWhenAStoredListCannotBeUpdated() throws {
        // A readable list that wants a migration (no on-device entry) the Keychain won't take.
        let stored = try store([model("mine")])
        UserDefaults.standard.set("mine", forKey: activeKey)
        keychain.writeStatus = errSecInteractionNotAllowed
        assertReadingIsFreeOfSideEffects()
        XCTAssertEqual(keychain.item(modelsKey), stored)
        XCTAssertTrue(Config.savedModels.contains { $0.id == Config.appleIntelligenceDefault.id },
                      "The migrated list is still what the app uses")
    }

    /// Reads the models as the watch observer does, after one settling read, and checks that no
    /// read changes the defaults, tells anyone the services changed, or hands back other models.
    private func assertReadingIsFreeOfSideEffects(file: StaticString = #filePath, line: UInt = #line) {
        let first = Config.savedModels.map(\.id)
        let active = UserDefaults.standard.string(forKey: activeKey)
        let posts = PostCounter([UserDefaults.didChangeNotification, .cloudServicesChanged])
        defer { posts.stop() }
        for _ in 0..<20 {
            _ = Config.activeModel
            XCTAssertEqual(Config.savedModels.map(\.id), first, "Two reads gave different models",
                           file: file, line: line)
        }
        XCTAssertEqual(posts.count, 0, "Reading the models posted a change, which observers answer by reading again",
                       file: file, line: line)
        XCTAssertEqual(UserDefaults.standard.string(forKey: activeKey), active, file: file, line: line)
    }

    func testRealtimeMigrationsWaitForAListThatCanBeRead() throws {
        let key = "savedRealtimeModels"
        let flags = ["realtimeModelsMigrated_v1", "realtimeModelsMigrated_v2", "realtimeModelsMigrated_v3"]
        for flag in flags {
            savedDefaults[flag] = UserDefaults.standard.object(forKey: flag)
            UserDefaults.standard.removeObject(forKey: flag)
        }
        let stored = Data("[]".utf8)
        keychain.set(stored, for: key)
        keychain.unreadable = [key]
        XCTAssertFalse(Config.migrateRealtimeModelsIfNeeded())
        XCTAssertEqual(keychain.item(key), stored)
        for flag in flags { XCTAssertFalse(UserDefaults.standard.bool(forKey: flag), "\(flag) was marked done unread") }

        keychain.unlock()
        XCTAssertTrue(Config.migrateRealtimeModelsIfNeeded(), "The migration did not run once the list could be read")
    }

    func testTheMistralMediumMoveWaitsForAListItCanReadAndStore() throws {
        savedDefaults[MistralMediumRetirement.doneKey] = UserDefaults.standard.object(forKey: MistralMediumRetirement.doneKey)
        UserDefaults.standard.removeObject(forKey: MistralMediumRetirement.doneKey)
        var medium = ModelConfig.defaultConfig(for: .mistral)
        medium.model = "mistral-medium-latest"
        let stored = try store([medium, Config.appleIntelligenceDefault])

        keychain.unreadable = [modelsKey]
        XCTAssertFalse(Config.moveMistralMediumToFlashIfNeeded(company: { nil }))
        keychain.unlock()
        keychain.writeStatus = errSecInteractionNotAllowed
        XCTAssertFalse(Config.moveMistralMediumToFlashIfNeeded(company: { nil }))
        XCTAssertEqual(keychain.item(modelsKey), stored)
        XCTAssertTrue(MistralMediumRetirement.isDue(in: .standard), "Marked done with nothing stored")

        keychain.unlock()
        XCTAssertTrue(Config.moveMistralMediumToFlashIfNeeded(company: { nil }))
        XCTAssertEqual(Config.savedModels.first?.model, "mistral-5-flash")
    }

    // MARK: - The watch observer

    /// Working out the tiles posts the change that asks for them again, as a setting written on
    /// read did. It must cost one look per interval, not the main thread.
    func testTheWatchObserverCannotFeedItself() {
        let changes = PassthroughSubject<Void, Never>()
        let cap = 1_000   // ends the loop itself if the limit is ever lost
        var looks = 0
        let watching = WatchConnectivityManager.changedTiles(after: changes, atMostEvery: .milliseconds(100)) {
            looks += 1
            if looks < cap { changes.send(()) }
            return [["id": "same"]]
        }.sink { _ in XCTFail("The tiles never changed") }
        changes.send(())
        settle(0.5)
        watching.cancel()
        XCTAssertGreaterThan(looks, 1, "The change was not looked at")
        XCTAssertLessThan(looks, 20, "The observer fed itself")
    }

    func testTheWatchHearsOnlyAboutTilesThatChanged() {
        let changes = PassthroughSubject<Void, Never>()
        var tile = "first"
        var heard: [String?] = []
        let watching = WatchConnectivityManager.changedTiles(after: changes, atMostEvery: .milliseconds(50)) {
            [["id": tile]]
        }.sink { heard.append($0.first?["id"]) }
        changes.send(())
        settle(0.2)
        XCTAssertEqual(heard, [], "An unrelated change was sent to the watch")
        tile = "second"
        changes.send(())
        settle(0.2)
        XCTAssertEqual(heard, ["second"])
        watching.cancel()
    }

    private func settle(_ seconds: TimeInterval) {
        let done = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 10)
    }

    // MARK: - The migration still works

    func testAnOldSingleKeyIsStillMigratedOnce() {
        keychain.set("legacy-key", for: "anthropicAPIKey")
        UserDefaults.standard.removeObject(forKey: activeKey)
        let first = Config.savedModels
        XCTAssertEqual(first.first?.apiKey, "legacy-key")
        XCTAssertNotNil(keychain.item(modelsKey), "The migrated list was not stored")
        XCTAssertEqual(UserDefaults.standard.string(forKey: activeKey), first.first?.id)
        XCTAssertEqual(Config.savedModels.first?.id, first.first?.id)
    }

    // MARK: - Helpers

    private func store(_ models: [ModelConfig]) throws -> Data {
        let data = try JSONEncoder().encode(models)
        keychain.set(data, for: modelsKey)
        return data
    }

    private func model(_ id: String) -> ModelConfig {
        ModelConfig(id: id, name: id, provider: LLMProvider.anthropic.rawValue, apiKey: "test-key",
                    model: "claude-test", baseURL: LLMProvider.anthropic.defaultBaseURL)
    }
}

/// Counts notifications posted on the main thread, where these tests read. The app the tests run in
/// may post its own from elsewhere.
private final class PostCounter {
    private(set) var count = 0
    private var tokens: [NSObjectProtocol] = []

    init(_ names: [Notification.Name]) {
        tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if Thread.isMainThread { self?.count += 1 }
            }
        }
    }

    func stop() { tokens.forEach(NotificationCenter.default.removeObserver) }
}

/// An in-memory stand-in for the Keychain that can refuse reads and writes. A delete always works,
/// as it can on a phone that has not been unlocked since it restarted.
private final class FakeKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var _readStatus: OSStatus = errSecSuccess
    private var _writeStatus: OSStatus = errSecSuccess
    private var _unreadable: Set<String> = []

    /// What every read answers, when not success.
    var readStatus: OSStatus { get { locked { _readStatus } } set { locked { _readStatus = newValue } } }
    /// What every add and update answers, when not success.
    var writeStatus: OSStatus { get { locked { _writeStatus } } set { locked { _writeStatus = newValue } } }
    /// Accounts whose reads fail while the rest work.
    var unreadable: Set<String> { get { locked { _unreadable } } set { locked { _unreadable = newValue } } }

    func unlock() {
        locked { _readStatus = errSecSuccess; _writeStatus = errSecSuccess; _unreadable = [] }
    }

    func item(_ account: String) -> Data? { locked { items[account] } }
    func set(_ data: Data, for account: String) { locked { items[account] = data } }
    func set(_ string: String, for account: String) { set(Data(string.utf8), for: account) }

    var calls: KeychainService.ItemCalls {
        .init(
            copyMatching: { query, result in
                let account = Self.account(query)
                return self.locked {
                    if self._readStatus != errSecSuccess { return self._readStatus }
                    if self._unreadable.contains(account) { return errSecMissingEntitlement }
                    guard let data = self.items[account] else { return errSecItemNotFound }
                    result?.pointee = data as CFData
                    return errSecSuccess
                }
            },
            add: { query, _ in
                let account = Self.account(query)
                return self.locked {
                    if self._writeStatus != errSecSuccess { return self._writeStatus }
                    guard self.items[account] == nil else { return errSecDuplicateItem }
                    self.items[account] = (query as NSDictionary)[kSecValueData] as? Data
                    return errSecSuccess
                }
            },
            update: { query, changes in
                let account = Self.account(query)
                return self.locked {
                    if self._writeStatus != errSecSuccess { return self._writeStatus }
                    guard self.items[account] != nil else { return errSecItemNotFound }
                    self.items[account] = (changes as NSDictionary)[kSecValueData] as? Data
                    return errSecSuccess
                }
            },
            delete: { query in
                let account = Self.account(query)
                return self.locked {
                    self.items.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
                }
            })
    }

    private static func account(_ query: CFDictionary) -> String {
        (query as NSDictionary)[kSecAttrAccount] as? String ?? ""
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
