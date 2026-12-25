import XCTest
@testable import OpenGlasses

/// Runs a tool's calls through the real router, as a turn does, and gives back each reply with the
/// title of the Activity row it made.
@MainActor
final class TrailProbe {

    private let registry = NativeToolRegistry(locationService: LocationService())
    private let recorder = FakeActivityRecorder()
    private let coordinator = ToolConfirmationCoordinator()
    private let router: NativeToolRouter
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("trail-probe-\(UUID().uuidString)", isDirectory: true)

    init() {
        router = NativeToolRouter(registry: registry)
        router.operationJournal = ProtectedOperationJournal(directory: directory)
        router.activityRecorder = recorder
        router.confirmationCoordinator = coordinator
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    /// One call's reply and its row's title, nil when it made no row. Anything asked is approved.
    func run(_ tool: any NativeTool, _ args: [String: Any],
             file: StaticString = #filePath, line: UInt = #line) async -> (reply: String, title: String?) {
        let (outcome, title) = await runToOutcome(tool, args, file: file, line: line)
        guard case .completed(let reply) = outcome else {
            XCTFail("\(tool.name) \(args) ended as \(outcome)", file: file, line: line)
            return ("", title)
        }
        return (reply, title)
    }

    /// `run`, for a call that may not complete: how it ended, and its row's title.
    func runToOutcome(_ tool: any NativeTool, _ args: [String: Any],
                      file: StaticString = #filePath,
                      line: UInt = #line) async -> (outcome: ToolExecutionOutcome, title: String?) {
        registry.register(tool)
        let before = recorder.entries.count
        let coordinator = self.coordinator
        let approver = Task { @MainActor in
            while !Task.isCancelled {
                if coordinator.pending != nil { coordinator.resolve(true) }
                try? await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        defer { approver.cancel() }
        let outcome = await router.executeRoot(name: tool.name, args: args)
        let rows = recorder.entries.dropFirst(before)
        XCTAssertLessThanOrEqual(rows.count, 1, "\(rows.map(\.title))", file: file, line: line)
        return (outcome, rows.first?.title)
    }
}
