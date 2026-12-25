import XCTest
@testable import OpenGlasses

/// The file the price watches are kept in (Plan IZ P2).
@MainActor
final class PriceWatchStoreTests: XCTestCase {

    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("price-watches.json") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("price-watch-store-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func watch(_ name: String, state: PriceWatch.State = .watching) -> PriceWatch {
        PriceWatch(query: ProductQuery(name: name), condition: .below(amount: Decimal(string: "5.50")!, currency: "NZD"),
                   createdAt: Date(timeIntervalSince1970: 1_800_000_000), state: state)
    }

    func testANewStoreIsEmptyAndWritable() {
        let store = PriceWatchStore(directory: directory)
        XCTAssertEqual(store.watches, [])
        XCTAssertFalse(store.isUnreadable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing is written until there is a watch")
    }

    func testWhatIsKeptIsReadBack() {
        let milk = watch("Milk 2L"), eggs = watch("Eggs", state: .met)
        XCTAssertTrue(PriceWatchStore(directory: directory).replace(with: [milk, eggs]))

        let again = PriceWatchStore(directory: directory)
        XCTAssertEqual(again.watches, [milk, eggs])
        XCTAssertEqual(again.active, [milk])
    }

    func testStoppingAndRemoving() {
        let milk = watch("Milk 2L"), eggs = watch("Eggs")
        let store = PriceWatchStore(directory: directory)
        store.replace(with: [milk, eggs])

        XCTAssertTrue(store.stop(milk.id))
        XCTAssertEqual(store.watches.map(\.state), [.stopped, .watching])
        XCTAssertTrue(store.remove(milk.id))
        XCTAssertEqual(PriceWatchStore(directory: directory).watches.map(\.id), [eggs.id])
    }

    func testAFileThatCannotBeReadIsLeftAlone() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("{ not json".utf8)
        try damaged.write(to: file)

        let store = PriceWatchStore(directory: directory)
        XCTAssertTrue(store.isUnreadable)
        XCTAssertEqual(store.watches, [])
        XCTAssertFalse(store.replace(with: [watch("Milk 2L")]), "an unreadable file is never overwritten")
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    func testAFileFromALaterBuildIsLeftAlone() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let later = Data(#"{"version":\#(PriceWatchCodec.version + 1),"watches":[]}"#.utf8)
        try later.write(to: file)

        let store = PriceWatchStore(directory: directory)
        XCTAssertTrue(store.isUnreadable)
        XCTAssertFalse(store.replace(with: [watch("Milk 2L")]))
        XCTAssertEqual(try Data(contentsOf: file), later)
    }

    func testDeleteAllRemovesTheFileAndIsTheWayOutOfAnUnreadableOne() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        let store = PriceWatchStore(directory: directory)
        XCTAssertTrue(store.isUnreadable)

        store.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(store.isUnreadable)
        XCTAssertTrue(store.replace(with: [watch("Milk 2L")]))
        XCTAssertEqual(PriceWatchStore(directory: directory).watches.count, 1)
    }

    func testTheFileIsKeptOutOfBackups() throws {
        let store = PriceWatchStore(directory: directory)
        store.replace(with: [watch("Milk 2L")])
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testTheRegistryDescribesThisStore() {
        let record = SensitiveStore.priceWatches.record
        XCTAssertEqual(record.owner, "PriceWatchStore")
        XCTAssertEqual(record.protection, .completeUntilFirstUserAuthentication)
        XCTAssertEqual(PriceWatchStore.fileProtection, .completeUntilFirstUserAuthentication)
        XCTAssertTrue(record.backupExcluded)
    }
}
