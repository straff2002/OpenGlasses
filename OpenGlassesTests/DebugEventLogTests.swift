import XCTest
@testable import OpenGlasses

/// Plan NO P0 — the debug log's file, and removing once what earlier builds wrote there. Each test
/// uses its own temporary folder and preferences, never the app's.
final class DebugEventLogTests: XCTestCase {

    private var folder: URL!
    private var url: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        suite = "DebugEventLogTests-" + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("debug-events.log")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
        try super.tearDownWithError()
    }

    private var isDone: Bool { defaults.bool(forKey: DebugEventLog.clearedKey) }

    private func text() -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// Each one is a launch of the app.
    private func launch(_ lines: [String], seams: DebugEventLog.Seams = .init()) {
        let log = DebugEventLog(url: url, defaults: defaults, seams: seams)
        for line in lines { log.append(line) }
        log.waitForPendingWrites()
    }

    private func plantOldFile() throws {
        try Data("[09:00:00] Parts order sent to Moana Example: PN-7741-X\n".utf8).write(to: url)
    }

    func testTheOldFileIsRemovedOnceBeforeTheFirstNewLine() throws {
        try plantOldFile()
        launch(["one", "two"])
        XCTAssertEqual(text(), "one\ntwo\n")
        XCTAssertTrue(isDone)
        launch(["three"])
        XCTAssertEqual(text(), "one\ntwo\nthree\n", "later launches keep the new lines")
    }

    func testAFileThatWasNeverThereIsDone() {
        launch(["one"])
        XCTAssertEqual(text(), "one\n")
        XCTAssertTrue(isDone)
    }

    func testNothingIsRemovedUntilSomethingIsWritten() throws {
        try plantOldFile()
        launch([])
        XCTAssertFalse(isDone)
        XCTAssertNotNil(text())
    }

    /// Not done, nothing added to the old file, and tried again at the next launch — only then.
    func testAFailedRemovalAddsNothingAndIsTriedAtTheNextLaunch() throws {
        try plantOldFile()
        let old = text()
        struct Refused: Error {}
        let tries = Counter()
        launch(["one", "two"], seams: .init(remove: { _ in tries.add(); throw Refused() }))
        XCTAssertEqual(text(), old)
        XCTAssertFalse(isDone)
        XCTAssertEqual(tries.count, 1, "once per launch")

        launch(["three"])
        XCTAssertEqual(text(), "three\n")
        XCTAssertTrue(isDone)
    }

    /// A removal that says it worked and didn't isn't done either.
    func testItIsOnlyDoneOnceTheFileHasGone() throws {
        try plantOldFile()
        let old = text()
        launch(["one"], seams: .init(remove: { _ in }))
        XCTAssertEqual(text(), old)
        XCTAssertFalse(isDone)
    }

    /// On a locked phone the file is there but can't be opened.
    func testALockedPhoneIsLeftForTheNextLaunch() throws {
        try plantOldFile()
        let old = text()
        let removals = Counter()
        launch(["one"], seams: .init(canOpen: { _ in false }, remove: { _ in removals.add() }))
        XCTAssertEqual(removals.count, 0)
        XCTAssertEqual(text(), old)
        XCTAssertFalse(isDone)

        launch(["two"])
        XCTAssertEqual(text(), "two\n")
        XCTAssertTrue(isDone)
    }

    /// Stopped after the file went and before the mark was saved: the next launch repeats it safely.
    func testStoppingPartWayIsSafeToRepeat() throws {
        try plantOldFile()
        try FileManager.default.removeItem(at: url)
        launch(["one"])
        XCTAssertEqual(text(), "one\n")
        XCTAssertTrue(isDone)
    }

    func testLinesKeepTheirOrder() throws {
        try plantOldFile()
        let lines = (1...300).map { "line \($0)" }
        launch(lines)
        XCTAssertEqual(text(), lines.joined(separator: "\n") + "\n")
    }

    func testTheFileStaysBounded() throws {
        let line = String(repeating: "x", count: 999)
        launch(Array(repeating: line, count: 450) + ["the newest line"])
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64)
        XCTAssertLessThanOrEqual(size, DebugEventLog.maxBytes + 1_000)
        XCTAssertTrue(try XCTUnwrap(text()).hasSuffix("the newest line\n"))
    }

    func testNoFolderMeansNoLog() {
        let log = DebugEventLog(url: nil, defaults: defaults)
        log.append("one")
        log.waitForPendingWrites()
        XCTAssertFalse(isDone)
    }

    /// A source check: the app's writes all go through the one serial queue, and the registry names
    /// the file that does it and the mark it keeps.
    func testTheAppWritesOnlyThroughTheLog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift"),
                             encoding: .utf8)
        XCTAssertEqual(app.components(separatedBy: "DebugEventLog.shared.append(").count, 2)
        XCTAssertFalse(app.contains("\"debug-events.log\""))
        let log = try String(contentsOf: root.appendingPathComponent(
            "OpenGlasses/Sources/Services/Diagnostics/DebugEventLog.swift"), encoding: .utf8)
        XCTAssertFalse(log.contains("attributes: .concurrent") || log.contains("DispatchQueue.global"))

        let record = SensitiveStore.debugEventLog.record
        XCTAssertTrue(record.ownerPaths.contains("OpenGlasses/Sources/Services/Diagnostics/DebugEventLog.swift"))
        XCTAssertTrue(record.location.contains(DebugEventLog.clearedKey))
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }
}
