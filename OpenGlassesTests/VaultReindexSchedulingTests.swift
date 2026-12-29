import Combine
import XCTest
@testable import OpenGlasses

/// Marks what a test's own run logs. The app these tests run in has a re-indexer of its own, which logs
/// the same events for the real model. A task takes the mark from whatever started it.
private enum OwnRun {
    @TaskLocal static var isLogging = false
}

/// When a vault's manuals are re-indexed, and when they aren't (Plan IV P4): a chosen model that
/// is only missing for the moment flips nothing, and a live turn never waits behind a re-index.
/// Invented manuals, invented models, and a clock that only moves when something sleeps.
@MainActor
final class VaultReindexSchedulingTests: XCTestCase {

    /// A deterministic bag-of-words model that tells the test about each passage it embeds.
    final class Model: EmbeddingBackend, @unchecked Sendable {
        let modelId: String
        let dimension = 32
        let isSafeOffMainThread: Bool
        private let offset: Int
        private let lock = NSLock()
        private var embedded = 0
        /// Called on the main actor, for a model that embeds there.
        var onEmbed: (@MainActor () -> Void)?
        var calls: Int { lock.lock(); defer { lock.unlock() }; return embedded }

        init(_ modelId: String, offset: Int, offMain: Bool = false) {
            self.modelId = modelId
            self.offset = offset
            self.isSafeOffMainThread = offMain
        }

        func embed(_ text: String) -> [Float]? {
            lock.lock(); embedded += 1; lock.unlock()
            if !isSafeOffMainThread, let onEmbed { MainActor.assumeIsolated { onEmbed() } }
            var v = [Float](repeating: 0, count: dimension)
            for word in text.lowercased().split(whereSeparator: { !$0.isLetter }) {
                var h: UInt32 = 2_166_136_261
                for byte in word.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
                v[(Int(h % UInt32(dimension)) + offset) % dimension] += 1
            }
            return v.contains { $0 != 0 } ? v : nil
        }
    }

    /// The phone around a run: what is chosen, what is ready, whether a turn is live, and the time.
    @MainActor
    final class Phone {
        var choice = ManualSearchModel.smarter
        var ready: Set<ManualSearchModel> = [.standard]
        var reason = EmbeddingUnavailability.assetMissing
        var missing: ManualModelHold.Missing?
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var isTurnLive = false
        var isOnScreen = false
        var models: [ManualSearchModel: Model] = [:]
        /// "ask", "look" (the target read) and "sleep 65.0", in order.
        var events: [String] = []
        var sleeps: [TimeInterval] = []
        var prepare: () async -> Void = {}
        /// After each sleep, with its length and the clock already moved.
        var afterSleep: ((TimeInterval) -> Void)?
        /// Ends a run that waits for longer than any test means to.
        var stop: () -> Void = {}

        var retries: [TimeInterval] { sleeps.filter { $0 >= ManualModelHold.firstRetry } }
        var asks: Int { events.filter { $0 == "ask" }.count }

        func embedder(_ family: ManualSearchModel) -> Embedder { Embedder(backend: models[family]) }

        func seams() -> VaultEmbeddingUpgrade.Seams {
            var seams = VaultEmbeddingUpgrade.Seams()
            seams.choice = { self.choice }
            seams.target = {
                self.events.append("look")
                let best = ManualSearchModel.allCases.last { $0 <= self.choice && self.ready.contains($0) }
                return self.embedder(best ?? .standard)
            }
            seams.unavailability = { self.ready.contains($0) ? nil : self.reason }
            seams.prepareAssets = {
                self.events.append("ask")
                await self.prepare()
            }
            seams.loadMissing = { self.missing }
            seams.saveMissing = { self.missing = $0 }
            seams.now = { self.now }
            seams.sleep = { seconds in
                self.sleeps.append(seconds)
                self.events.append("sleep \(seconds)")
                self.now += seconds
                self.afterSleep?(seconds)
                if self.sleeps.count == 2_000 {
                    XCTFail("a wait that never ends")
                    self.isTurnLive = false
                    self.stop()
                }
                await Task.yield()
            }
            seams.isTurnLive = { self.isTurnLive }
            seams.isOnScreen = { self.isOnScreen }
            return seams
        }
    }

    final class BackgroundTime: BackgroundTaskRunning {
        private(set) var open = 0
        private(set) var begun = 0
        func begin(name: String) -> Int { open += 1; begun += 1; return begun }
        func end(_ token: Int) { open -= 1 }
    }

    private var tempRoot: URL!
    private var phone: Phone!
    private var upgrade: VaultEmbeddingUpgrade!
    private var monitor: VaultIndexingMonitor!
    private var background: BackgroundTime!
    private let standard = Model("nl-sentence.fake", offset: 0)
    private let contextual = Model("nl-contextual.fake", offset: 7)
    private let searchTrained = Model("eg2-text.fake", offset: 13, offMain: true)
    /// Every line, the app's own included.
    private var log: [String] = []
    /// The lines from runs this test started.
    private var ownLog: [String] = []
    private var tap: PrivacyLog.TapToken?

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("VaultReindexSchedulingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        phone = Phone()
        phone.models = [.standard: standard, .smarter: contextual, .searchTrained: searchTrained]
        upgrade = VaultEmbeddingUpgrade(seams: phone.seams())
        phone.stop = { [weak self] in self?.upgrade.stop() }
        monitor = VaultIndexingMonitor()
        background = BackgroundTime()
        monitor.backgroundTasks = background
        log = []
        ownLog = []
        tap = PrivacyLog.addTap { [weak self] _, line in
            // Read here: a tap is called where the line is logged.
            let isOwn = OwnRun.isLogging
            Task { @MainActor in
                self?.log.append(line)
                if isOwn { self?.ownLog.append(line) }
            }
        }
    }

    override func tearDown() async throws {
        upgrade.stop()
        if let tap { PrivacyLog.removeTap(tap) }
        try? FileManager.default.removeItem(at: tempRoot)
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private let pages = [
        "The blue cover goes on before the first power-up. Keep the spare cover in the lid pocket.",
        "Turn the dial left until the green lamp lights. Wait ten seconds before you close the door.",
        "Wipe the filter rack with a dry cloth. Never use water on the rack or near the fan motor.",
        "Seat the drain hose in its clip. A loose hose drips on the board below the service panel.",
        "Press the reset button until the buzzer stops. Write the time of the reset on the door card.",
        "Store the winter cover flat. Folding the cover cracks the seal along its longest edge.",
    ]

    private var manual: String {
        pages.enumerated().map { "Page \($0.offset + 1)\n\n\($0.element)" }.joined(separator: "\n")
    }

    private func namespace(_ id: String) -> String { DocumentStore.vaultNamespace(id) }

    private func manifest(_ id: String) -> VaultManifest {
        VaultManifest(id: id, name: "Scheduling Fixture", version: "1.0.0", files: ["safety.md"], proceduresDir: nil,
                      documentsDir: "documents", documents: [VaultDocument(file: "m.txt", title: "Fixture Manual")],
                      gating: .init(iap: "enterprise"), promptRules: ["Never fabricate."])
    }

    private func makeStore() -> DocumentStore {
        let store = DocumentStore(directory: tempRoot,
                                  chunker: DocumentChunker(targetChars: 120, maxChars: 200, overlapChars: 20),
                                  embedder: phone.embedder(.standard))
        store.otherLatinEmbedderProvider = { _ in nil }
        return store
    }

    /// A vault whose index `family` made; nil for one with no vectors.
    private func addVault(_ id: String, on family: ManualSearchModel?, to store: DocumentStore) async {
        store.fieldAssistEmbedder = family.map(phone.embedder) ?? Embedder(backend: nil)
        _ = await store.ingest(name: "Fixture Manual", text: manual, sourceType: "vault_document", namespace: namespace(id))
    }

    private func serving(_ id: String, in store: DocumentStore) -> String? {
        EmbeddingVersion(tag: store.servingVersionTag(namespace: namespace(id)))?.modelId
    }

    private func chunks(_ id: String, in store: DocumentStore) -> Int {
        store.upgradeProgress(namespace: namespace(id), targetTag: "").total
    }

    private func start(_ store: DocumentStore, vaults: [String]) -> Task<Void, Never> {
        let manifests = vaults.map(manifest)
        return OwnRun.$isLogging.withValue(true) {
            upgrade.start(store: store, manifests: { manifests }, monitor: monitor)
        }
    }

    /// This test's log lines for one store event, once every line sent so far has arrived.
    private func logged(_ event: String) async -> [String] {
        for _ in 0..<20 { await Task.yield() }
        return ownLog.filter { $0.contains("event=\(event)") }
    }

    // MARK: - No needless flips

    func testAModelMissingForAMomentFlipsNothing() async throws {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let before = (standard.calls, contextual.calls)
        phone.afterSleep = { [phone] _ in
            if phone!.retries.count == 2 { phone!.ready.insert(.smarter) }
        }
        await start(store, vaults: ["held"]).value

        XCTAssertEqual(standard.calls, before.0, "nothing was embedded for a fallback")
        XCTAssertEqual(contextual.calls, before.1, "and nothing again on the way back")
        XCTAssertEqual(serving("held", in: store), contextual.modelId)
        XCTAssertEqual(store.fieldAssistEmbedder?.modelId, contextual.modelId)
        XCTAssertNil(phone.missing, "found ready, so the time it was missing is forgotten")
        XCTAssertEqual(phone.retries, [65, 130])

        // Why, held and released: each said once, with a closed token and a count.
        let unavailable = await logged("modelUnavailable")
        XCTAssertEqual(unavailable.count, 1, "\(unavailable)")
        XCTAssertTrue(unavailable.first?.contains("contextual.asset_missing") == true, "\(unavailable)")
        let held = await logged("reindexHeld")
        XCTAssertEqual(held.count, 1, "\(held)")
        XCTAssertTrue(held.first?.contains("count=1") == true, "\(held)")
        let released = await logged("reindexReleased")
        XCTAssertEqual(released.count, 1, "\(released)")
        let arrived = await logged("modelArrived")
        XCTAssertEqual(arrived.count, 1, "\(arrived)")
        XCTAssertFalse(log.contains { $0.contains("Fixture") || $0.contains("lamp") || $0.contains("vault:") }, "\(log)")
    }

    func testAChangedReasonIsLoggedOnceAndARepeatedOneIsNot() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.afterSleep = { [phone] _ in
            if phone!.retries.count == 2 { phone!.reason = .loadFailed }
            if phone!.retries.count == 4 { phone!.ready.insert(.smarter) }
        }
        await start(store, vaults: ["held"]).value
        let unavailable = await logged("modelUnavailable")
        XCTAssertEqual(unavailable.count, 2, "\(unavailable)")
        XCTAssertTrue(unavailable.last?.contains("contextual.load_failed") == true, "\(unavailable)")
    }

    func testTheAppsOwnReindexerIsNotCounted() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.afterSleep = { [phone] _ in
            // As the app's own does while the test's run is under way.
            Task.detached { _ = PrivacyLog.store(.ragDocuments, .modelUnavailable, detail: PrivacyToken("contextual.load_failed")) }
            if phone!.retries.count == 2 { phone!.ready.insert(.smarter) }
        }
        await start(store, vaults: ["held"]).value
        for _ in 0..<200 where !log.contains(where: { $0.contains("contextual.load_failed") }) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(log.contains { $0.contains("contextual.load_failed") })
        let unavailable = await logged("modelUnavailable")
        XCTAssertEqual(unavailable.count, 1, "\(unavailable)")
        XCTAssertTrue(unavailable.first?.contains("contextual.asset_missing") == true, "\(unavailable)")
    }

    func testTheModelIsAskedForBeforeAnythingIsEmbedded() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        await addVault("new", on: nil, to: store)
        standard.onEmbed = { [phone] in phone!.events.append("embed") }
        phone.afterSleep = { [self] _ in upgrade.stop() }
        await start(store, vaults: ["held", "new"]).value
        let ask = phone.events.firstIndex(of: "ask")
        let embed = phone.events.firstIndex(of: "embed")
        XCTAssertNotNil(ask)
        XCTAssertNotNil(embed)
        if let ask, let embed { XCTAssertLessThan(ask, embed, "\(phone.events)") }
    }

    func testAVaultWithNoIndexGetsTheFallbackAtOnce() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        await addVault("new", on: nil, to: store)
        XCTAssertNil(serving("new", in: store))
        phone.afterSleep = { [self] _ in upgrade.stop() }
        await start(store, vaults: ["held", "new"]).value
        XCTAssertEqual(serving("new", in: store), standard.modelId, "searchable before any wait")
        XCTAssertEqual(serving("held", in: store), contextual.modelId)
        XCTAssertEqual(phone.sleeps.count, 1)
    }

    func testARequestThatNeverAnswersBlocksNothing() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        await addVault("new", on: nil, to: store)
        var hung: [CheckedContinuation<Void, Never>] = []
        phone.prepare = { await withCheckedContinuation { hung.append($0) } }
        phone.afterSleep = { [self] _ in
            if phone.now.timeIntervalSince1970 > 1_800_000_000 + 3600 { upgrade.stop() }
        }
        await start(store, vaults: ["held", "new"]).value
        XCTAssertEqual(serving("new", in: store), standard.modelId)
        XCTAssertEqual(serving("held", in: store), standard.modelId, "the grace still ran out")
        XCTAssertGreaterThan(phone.asks, 1, "an unanswered request is made again")
        XCTAssertLessThanOrEqual(phone.asks, 1 + 3600 / Int(VaultEmbeddingUpgrade.requestRenewal) + 1,
                                 "but not at every look")
        hung.forEach { $0.resume() }
    }

    func testAHeldVaultFallsBackOnlyWhenTheGraceRunsOut() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let began = phone.now
        let before = standard.calls
        var firstFallback: Date?
        standard.onEmbed = { [phone] in firstFallback = firstFallback ?? phone!.now }
        phone.afterSleep = { [self] _ in if firstFallback != nil { upgrade.stop() } }
        await start(store, vaults: ["held"]).value

        XCTAssertEqual(firstFallback?.timeIntervalSince(began), ManualModelHold.fallbackGrace,
                       "the last wait ends with the grace: \(phone.retries)")
        XCTAssertEqual(standard.calls - before, chunks("held", in: store))
        XCTAssertEqual(serving("held", in: store), standard.modelId)
        XCTAssertNotNil(phone.missing, "still missing, so still counted")
        let fellBack = await logged("reindexFellBack")
        XCTAssertEqual(fellBack.count, 1, "\(fellBack)")
        let released = await logged("reindexReleased")
        XCTAssertTrue(released.isEmpty, "falling back isn't the model coming back")
    }

    func testAfterFallingBackTheModelIsStillLookedForAndTheVaultReturnsToIt() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.afterSleep = { [phone, weak store] _ in
            guard let store else { return }
            if self.serving("held", in: store) == self.standard.modelId { phone!.ready.insert(.smarter) }
        }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(serving("held", in: store), contextual.modelId)
        XCTAssertNil(phone.missing)
    }

    func testShortLaunchesAddUp() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let began = phone.now
        // Two launches that end at their first wait, twenty minutes apart.
        phone.afterSleep = { [self] _ in upgrade.stop() }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(phone.missing?.since, began)
        phone.now = began.addingTimeInterval(20 * 60)
        upgrade = VaultEmbeddingUpgrade(seams: phone.seams())
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(phone.missing?.since, began, "the second launch keeps the first one's time")
        XCTAssertEqual(serving("held", in: store), contextual.modelId, "twenty minutes isn't the grace")

        // The third starts after it has run out: it still asks, waits past a failed load's minute
        // and looks again before it falls back.
        phone.now = began.addingTimeInterval(45 * 60)
        phone.events = []
        phone.sleeps = []
        upgrade = VaultEmbeddingUpgrade(seams: phone.seams())
        let launched = phone.now
        var firstFallback: Date?
        standard.onEmbed = { [phone] in
            if firstFallback == nil { phone!.events.append("embed") }
            firstFallback = firstFallback ?? phone!.now
        }
        phone.afterSleep = { [self] _ in if firstFallback != nil { upgrade.stop() } }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(serving("held", in: store), standard.modelId)
        XCTAssertEqual(firstFallback?.timeIntervalSince(launched), ManualModelHold.firstRetry)
        XCTAssertEqual(phone.events.filter { $0 != "look" }.prefix(4), ["ask", "sleep 65.0", "ask", "embed"])
    }

    func testAModelBackAtTheLaunchAfterTheGraceFlipsNothing() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.missing = .init(model: .smarter, since: phone.now.addingTimeInterval(-3 * 3600))
        phone.ready.insert(.smarter)
        let before = (standard.calls, contextual.calls)
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(standard.calls, before.0)
        XCTAssertEqual(contextual.calls, before.1)
        XCTAssertTrue(phone.sleeps.isEmpty)
        XCTAssertEqual(phone.asks, 0)
        XCTAssertNil(phone.missing)
    }

    func testAModelThatArrivesDuringAFallbackStopsItWithTheIndexUntouched() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let total = chunks("held", in: store)
        XCTAssertGreaterThanOrEqual(total, 5)
        phone.missing = .init(model: .smarter, since: phone.now.addingTimeInterval(-3600))
        let before = (standard.calls, contextual.calls)
        var embedded = 0
        standard.onEmbed = { [phone] in
            embedded += 1
            phone!.now += 12   // the look comes 30 s in, so after the third passage
            if embedded == 1 { phone!.ready.insert(.smarter) }
        }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(standard.calls - before.0, 3, "stopped at the first look")
        XCTAssertEqual(contextual.calls, before.1, "nothing re-embedded on the way back")
        XCTAssertEqual(serving("held", in: store), contextual.modelId, "a fallback that never swapped changed nothing")
        XCTAssertEqual(store.query("green lamp dial", limit: 1, namespace: namespace("held")).first?.text.contains("green lamp"), true)
        XCTAssertFalse(VaultOperationLock.isBusy("held"))
    }

    func testAPassDoesNotLookForTheModelAtEveryPassage() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.missing = .init(model: .smarter, since: phone.now.addingTimeInterval(-3600))
        var looksAtFirst: Int?
        var looksAtLast = 0
        standard.onEmbed = { [phone] in
            phone!.now += 1
            let looks = phone!.events.filter { $0 == "look" }.count
            looksAtFirst = looksAtFirst ?? looks
            looksAtLast = looks
        }
        phone.afterSleep = { [self] _ in if looksAtFirst != nil { upgrade.stop() } }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(looksAtFirst, looksAtLast, "a passage a second, under 30 s: no look in between")
    }

    // MARK: - Deliberate changes

    func testADeliberateChangeToALowerModelIsMadeAtOnce() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        phone.ready = [.standard, .smarter]
        phone.choice = .standard
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(serving("held", in: store), standard.modelId)
        XCTAssertTrue(phone.sleeps.isEmpty)
        XCTAssertEqual(phone.asks, 0)
        XCTAssertNil(phone.missing)
    }

    func testAPinToALowerModelIsAppliedAtOnceWhetherOrNotThatModelIsHere() async {
        // An organisation's pin reaches this as the choice (`Config.fieldAssistManualSearchModel`).
        let store = makeStore()
        await addVault("pinned", on: .searchTrained, to: store)
        phone.ready = [.standard, .smarter, .searchTrained]
        phone.choice = .smarter
        await start(store, vaults: ["pinned"]).value
        XCTAssertEqual(serving("pinned", in: store), contextual.modelId)
        XCTAssertTrue(phone.sleeps.isEmpty)

        await addVault("missing", on: .searchTrained, to: store)
        phone.ready = [.standard, .searchTrained]
        phone.afterSleep = { [self] _ in upgrade.stop() }
        await start(store, vaults: ["missing"]).value
        XCTAssertEqual(serving("missing", in: store), standard.modelId,
                       "an index nobody chose isn't kept for a model that isn't here")
    }

    func testTheChoiceReadIsTheOneThePinDecides() throws {
        // The getter is the only place a pin and the wearer's choice meet.
        let source = try String(contentsOf: Self.source("Services/Vault/VaultEmbeddingUpgrade.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("Config.fieldAssistManualSearchModel"))
        XCTAssertFalse(source.contains("userManualSearchModel"))
    }

    func testAnUpgradeIsMadeAtOnce() async {
        let store = makeStore()
        await addVault("old", on: .standard, to: store)
        phone.ready = [.standard, .smarter]
        await start(store, vaults: ["old"]).value
        XCTAssertEqual(serving("old", in: store), contextual.modelId)
        XCTAssertTrue(phone.sleeps.isEmpty)
    }

    func testAHeldSearchTrainedVaultIsNotMovedToTheContextualModel() async {
        let store = makeStore()
        await addVault("held", on: .searchTrained, to: store)
        phone.choice = .searchTrained
        phone.ready = [.standard, .smarter]
        phone.reason = .notLoaded
        let before = (contextual.calls, searchTrained.calls)
        phone.afterSleep = { [phone] _ in phone!.ready.insert(.searchTrained) }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(contextual.calls, before.0)
        XCTAssertEqual(searchTrained.calls, before.1)
        XCTAssertEqual(serving("held", in: store), searchTrained.modelId)
    }

    // MARK: - Superseding and waking

    /// A sleep that only cancellation ends, counting how many are under way.
    private final class Sleepers {
        var count = 0
        var most = 0
        func sleep() async {
            count += 1
            most = max(most, count)
            try? await Task.sleep(for: .seconds(3600))
            count -= 1
        }
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<500 where !done() { await Task.yield() }
    }

    /// Whether a run ends by itself: a regression here is a failure, not an hour's wait.
    private func ends(_ run: Task<Void, Never>) async -> Bool {
        var ended = false
        Task { @MainActor in
            await run.value
            ended = true
        }
        await settle { ended }
        return ended
    }

    func testANewerStartEndsAWaitAtOnceAndLoopsDontStack() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        var hung: [CheckedContinuation<Void, Never>] = []
        phone.prepare = { await withCheckedContinuation { hung.append($0) } }
        let sleepers = Sleepers()
        upgrade.seams.sleep = { _ in await sleepers.sleep() }

        let first = start(store, vaults: ["held"])
        await settle { sleepers.count == 1 }
        let second = start(store, vaults: ["held"])
        let firstEnded = await ends(first)
        XCTAssertTrue(firstEnded)
        await settle { sleepers.count == 1 }
        let third = start(store, vaults: ["held"])
        let secondEnded = await ends(second)
        XCTAssertTrue(secondEnded)
        await settle { sleepers.count == 1 }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(sleepers.count, 1, "one run is waiting, the newest")
        XCTAssertEqual(phone.asks, 1, "they share the one request")

        upgrade.stop()
        let thirdEnded = await ends(third)
        XCTAssertTrue(thirdEnded)
        XCTAssertEqual(sleepers.count, 0)
        XCTAssertEqual(serving("held", in: store), contextual.modelId)
        hung.forEach { $0.resume() }
    }

    func testTheRequestArrivingEndsTheWait() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let sleepers = Sleepers()
        upgrade.seams.sleep = { _ in await sleepers.sleep() }
        var answer: CheckedContinuation<Void, Never>?
        phone.prepare = { await withCheckedContinuation { answer = $0 } }
        let run = start(store, vaults: ["held"])
        await settle { sleepers.count == 1 }
        phone.ready.insert(.smarter)
        answer?.resume()
        let ended = await ends(run)
        XCTAssertTrue(ended, "the hour never passed")
        XCTAssertNil(phone.missing)
        XCTAssertEqual(sleepers.count, 0)
    }

    func testARequestThatBringsNothingLeavesTheFullWaitToRun() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        let sleepers = Sleepers()
        upgrade.seams.sleep = { _ in await sleepers.sleep() }
        var answer: CheckedContinuation<Void, Never>?
        phone.prepare = { await withCheckedContinuation { answer = $0 } }
        let run = start(store, vaults: ["held"])
        await settle { sleepers.count == 1 }
        answer?.resume()
        await settle { sleepers.count == 0 }
        await settle { sleepers.count == 1 }
        XCTAssertEqual(sleepers.count, 1, "waiting again")
        XCTAssertEqual(phone.asks, 1, "not asking again at once")
        upgrade.stop()
        let ended = await ends(run)
        XCTAssertTrue(ended)
    }

    func testWithNoManualsTheModelIsAskedForOnce() async {
        let store = makeStore()
        await start(store, vaults: ["empty"]).value
        XCTAssertEqual(phone.asks, 1)
        XCTAssertEqual(phone.retries.count, 1)
    }

    func testAskingAtLaunchIsTheSameRequestTheRunWaitsFor() async {
        let store = makeStore()
        await addVault("held", on: .smarter, to: store)
        var answer: CheckedContinuation<Void, Never>?
        phone.prepare = { await withCheckedContinuation { answer = $0 } }
        await upgrade.requestMissingModel()
        XCTAssertEqual(phone.asks, 1, "made before the call returns")
        XCTAssertEqual(phone.missing?.model, .smarter)
        phone.afterSleep = { [phone] _ in phone!.ready.insert(.smarter) }
        await start(store, vaults: ["held"]).value
        XCTAssertEqual(phone.asks, 1)
        answer?.resume()
    }

    // MARK: - A live turn comes first

    func testALiveTurnGetsTheVaultsLockWhileItIsStillLive() async throws {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        let total = chunks("busy", in: store)
        phone.ready = [.standard, .smarter]
        let before = contextual.calls
        var embeddedDuringTurn = 0
        var toolRanWhileLive: Bool?
        var progressWhileLive: VaultIndexingMonitor.Run??
        var backgroundWhileLive: Int?
        var turn: Task<Void, Never>?
        contextual.onEmbed = { [self] in
            if phone.isTurnLive { embeddedDuringTurn += 1 }
            guard contextual.calls - before == 2, turn == nil else { return }
            // A turn starts during the second passage, and its tool needs this vault's lock.
            phone.isTurnLive = true
            turn = Task { @MainActor in
                await VaultOperationLock.withLock("busy") {
                    toolRanWhileLive = self.phone.isTurnLive
                    progressWhileLive = .some(self.monitor.run(for: "busy"))
                    backgroundWhileLive = self.background.open
                }
                self.phone.isTurnLive = false   // only its own tool's answer ends the turn
            }
        }
        await start(store, vaults: ["busy"]).value
        await turn?.value

        XCTAssertEqual(toolRanWhileLive, true, "the turn never waited behind the re-index")
        XCTAssertEqual(embeddedDuringTurn, 0, "no passage started while it was live")
        XCTAssertEqual(progressWhileLive, .some(nil), "nothing says the vault is being indexed meanwhile")
        XCTAssertEqual(backgroundWhileLive, 0, "the background time was given back")
        XCTAssertEqual(contextual.calls - before, total, "each passage once: what was built is kept")
        XCTAssertEqual(serving("busy", in: store), contextual.modelId)
        XCTAssertEqual(background.open, 0)
        XCTAssertEqual(background.begun, 2)
        XCTAssertNil(monitor.run(for: "busy"))
        let paused = await logged("reindexPaused")
        XCTAssertEqual(paused.count, 1, "\(paused)")
        XCTAssertTrue(paused.first?.contains("count=2") == true, "\(paused)")
        let resumed = await logged("reindexResumed")
        XCTAssertEqual(resumed.count, 1, "\(resumed)")
    }

    /// The lock is first come, first served, so a re-index already waiting for it is ahead of the
    /// tool of a turn that starts meanwhile. It has to pass the lock on, not wait with it.
    func testATurnThatStartsWhileTheReindexWaitsForTheLockGetsIt() async {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        phone.ready = [.standard, .smarter]
        let before = contextual.calls
        var finishOther: CheckedContinuation<Void, Never>?
        let other = Task { @MainActor in
            await VaultOperationLock.withLock("busy") { await withCheckedContinuation { finishOther = $0 } }
        }
        await settle { finishOther != nil }
        let run = start(store, vaults: ["busy"])
        for _ in 0..<20 { await Task.yield() }   // the re-index is in the queue

        phone.isTurnLive = true
        var toolRanWhileLive: Bool?
        var callsWhenToolRan: Int?
        let turn = Task { @MainActor in
            await VaultOperationLock.withLock("busy") {
                toolRanWhileLive = self.phone.isTurnLive
                callsWhenToolRan = self.contextual.calls
            }
            self.phone.isTurnLive = false
        }
        for _ in 0..<20 { await Task.yield() }   // and the tool is behind it
        finishOther?.resume()
        await other.value
        await turn.value
        await run.value
        XCTAssertEqual(toolRanWhileLive, true)
        XCTAssertEqual(callsWhenToolRan, before)
        XCTAssertEqual(serving("busy", in: store), contextual.modelId)
    }

    func testShortTurnsOneAfterAnotherStillLetItFinish() async {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        let total = chunks("busy", in: store)
        phone.ready = [.standard, .smarter]
        let before = contextual.calls
        // A new turn during every passage; each ends at the first look.
        contextual.onEmbed = { [phone] in phone!.isTurnLive = true }
        phone.afterSleep = { [phone] _ in phone!.isTurnLive = false }
        await start(store, vaults: ["busy"]).value
        XCTAssertEqual(contextual.calls - before, total)
        XCTAssertEqual(phone.sleeps, Array(repeating: VaultEmbeddingUpgrade.turnCheckInterval, count: total),
                       "one passage in each quiet spell")
        XCTAssertEqual(serving("busy", in: store), contextual.modelId)
    }

    func testProgressCarriesOnWhereItWas() async {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        let total = chunks("busy", in: store)
        phone.ready = [.standard, .smarter]
        let before = contextual.calls
        contextual.onEmbed = { [self] in if contextual.calls - before == 3 { phone.isTurnLive = true } }
        phone.afterSleep = { [phone] _ in phone!.isTurnLive = false }
        var seen: [Int] = []
        let watcher = monitor.$runs.sink { runs in
            if let run = runs["busy"], run.total > 0, seen.last != run.completed { seen.append(run.completed) }
        }
        defer { watcher.cancel() }
        await start(store, vaults: ["busy"]).value
        XCTAssertEqual(seen, Array(1...total), "never back to nothing, and the total never moves")
    }

    func testAPassageRemovedDuringAPauseIsSkipped() async throws {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        _ = await store.ingest(name: "Second Manual", text: manual, sourceType: "vault_document", namespace: namespace("busy"))
        let second = try XCTUnwrap(store.documents.first { $0.name == "Second Manual" })
        let removed = store.chunkCount(documentId: second.id)
        let total = chunks("busy", in: store)
        phone.ready = [.standard, .smarter]
        let before = contextual.calls
        contextual.onEmbed = { [self] in if contextual.calls - before == 1 { phone.isTurnLive = true } }
        phone.afterSleep = { [phone] _ in
            if phone!.isTurnLive { store.forget(documentId: second.id) }
            phone!.isTurnLive = false
        }
        await start(store, vaults: ["busy"]).value
        XCTAssertEqual(contextual.calls - before, total - removed)
        XCTAssertEqual(serving("busy", in: store), contextual.modelId)
    }

    func testARunSupersededDuringATurnEndsAndLeavesNothingHeld() async {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        phone.ready = [.standard, .smarter]
        let sleepers = Sleepers()
        upgrade.seams.sleep = { _ in await sleepers.sleep() }
        phone.isTurnLive = true
        let first = start(store, vaults: ["busy"])
        await settle { sleepers.count == 1 }
        XCTAssertFalse(VaultOperationLock.isBusy("busy"), "the wait for a turn holds no lock")
        XCTAssertEqual(background.begun, 0)
        let second = start(store, vaults: ["busy"])
        let firstEnded = await ends(first)
        XCTAssertTrue(firstEnded)
        await settle { sleepers.count == 1 }
        upgrade.stop()
        let secondEnded = await ends(second)
        XCTAssertTrue(secondEnded)
        XCTAssertEqual(serving("busy", in: store), standard.modelId, "the index that answers is as it was")
        XCTAssertFalse(VaultOperationLock.isBusy("busy"))
    }

    func testAModelThatEmbedsOffTheMainThreadStopsForATurnToo() async {
        let store = makeStore()
        await addVault("busy", on: .standard, to: store)
        phone.ready = [.standard, .searchTrained]
        phone.choice = .searchTrained
        phone.isOnScreen = true
        phone.isTurnLive = true
        let before = searchTrained.calls
        var callsWhileLive: Int?
        phone.afterSleep = { [self] _ in
            callsWhileLive = callsWhileLive ?? searchTrained.calls
            phone.isTurnLive = false
        }
        await start(store, vaults: ["busy"]).value
        XCTAssertEqual(callsWhileLive, before)
        XCTAssertEqual(serving("busy", in: store), searchTrained.modelId)
        XCTAssertEqual(phone.sleeps, [VaultEmbeddingUpgrade.turnCheckInterval], "and takes no rests")
    }

    // MARK: - Resting

    func testItRestsBetweenPassagesOnlyOnScreenOnTheMainThread() async {
        let store = makeStore()
        await addVault("onscreen", on: .standard, to: store)
        await addVault("background", on: .standard, to: store)
        phone.ready = [.standard, .smarter]
        phone.isOnScreen = true
        await start(store, vaults: ["onscreen"]).value
        XCTAssertGreaterThanOrEqual(phone.sleeps.count, chunks("onscreen", in: store), "one rest a passage at least")
        XCTAssertTrue(phone.sleeps.allSatisfy { $0 <= ReindexRest.slice })

        phone.sleeps = []
        phone.isOnScreen = false
        await start(store, vaults: ["background"]).value
        XCTAssertTrue(phone.sleeps.isEmpty, "background time is short")
        XCTAssertEqual(serving("background", in: store), contextual.modelId)
    }

    func testARestEndsWhenATurnStartsOrTheRunIsSuperseded() async {
        phone.isOnScreen = true
        await upgrade.rest(after: 1, embedsOffMainThread: false, while: { true })
        XCTAssertEqual(phone.sleeps.count, 5, "a quarter of a second, taken in twentieths")
        XCTAssertEqual(phone.sleeps.reduce(0, +), ReindexRest.cap, accuracy: 0.0001)

        phone.sleeps = []
        phone.afterSleep = { [phone] _ in phone!.isTurnLive = true }
        await upgrade.rest(after: 1, embedsOffMainThread: false, while: { true })
        XCTAssertEqual(phone.sleeps.count, 1)

        phone.sleeps = []
        phone.isTurnLive = false
        phone.afterSleep = nil
        var current = true
        phone.afterSleep = { _ in current = false }
        await upgrade.rest(after: 1, embedsOffMainThread: false, while: { current })
        XCTAssertEqual(phone.sleeps.count, 1)
    }

    // MARK: - What counts as a turn

    private static func source(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources").appendingPathComponent(path)
    }

    func testWithNothingSetNoTurnIsLive() {
        XCTAssertFalse(VaultEmbeddingUpgrade.Seams().isTurnLive())
    }

    /// A signal that can stay on for hours would stop re-indexing for good, and one that clears
    /// when a turn is cancelled would miss the model still working on it.
    func testTheAppsSignalsEndWithTheTurnAndDontKeepTheAppAlive() throws {
        let app = try String(contentsOf: Self.source("App/OpenGlassesApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains(
            "VaultEmbeddingUpgrade.shared.seams.isTurnLive = { [weak self] in self?.isTurnLiveForIndexing ?? false }"))
        let signals = try String(contentsOf: Self.source("App/AppState+ManualIndexing.swift"), encoding: .utf8)
            .split(separator: "\n").filter { !$0.contains("//") }.joined(separator: "\n")
        for needed in ["acceptsTypedTurn", "llmService.isTurnInFlight", "llmService.isProcessing",
                       "transcriptionService.isRecording", "speechService.isSpeaking",
                       "geminiLiveSession.isExchangeUnderWay", "openAIRealtimeSession.isExchangeUnderWay"] {
            XCTAssertTrue(signals.contains(needed), needed)
        }
        for endless in ["wakeWordService", "inConversation", "isListening", ".isActive"] {
            XCTAssertFalse(signals.contains(endless), endless)
        }
    }

    /// The wait for a turn and the lock never nest: the turn may need the lock.
    func testTheWaitForATurnIsNeverInsideTheLock() throws {
        let source = try String(contentsOf: Self.source("Services/Vault/VaultEmbeddingUpgrade.swift"), encoding: .utf8)
        let locked = try XCTUnwrap(source.range(of: "VaultOperationLock.withLock(manifest.id) {"))
        let end = try XCTUnwrap(source.range(of: "guard stoppedForTurn, shouldContinue()", range: locked.upperBound..<source.endIndex))
        XCTAssertFalse(source[locked.upperBound..<end.lowerBound].contains("waitForTurnToEnd"))
        XCTAssertEqual(source.components(separatedBy: "VaultOperationLock.withLock").count, 2, "one place takes it")
    }
}
