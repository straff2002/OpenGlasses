import XCTest
@testable import OpenGlasses

/// The report screen's model with everything around it made up (Plan NO P2). Nothing here reads a
/// live store, shows anything, uses the real clipboard or sends anything. Its files are in a
/// throwaway folder.
@MainActor
final class ReportScreenHarness {

    private typealias F = ReportFixtures

    var policy: ReportPolicy
    var keptTurns: Set<UUID> = [ReportFixtures.jobTurn.id, ReportFixtures.conversationTurn.id]
    var isLocked = false
    /// What the unlock comes to.
    var unlocks = true
    /// Runs while the unlock is up.
    var duringUnlock: (() async -> Void)?
    var lastConversation: String? = "thread-2"
    var days: [JobTranscriptExport.Day] = []
    var jobs: [ReportJobChoice] = [
        ReportJobChoice(id: "job-1", title: "Job 90417", detail: "", searchKey: ""),
        ReportJobChoice(id: "job-0", title: "Job 90416", detail: "", searchKey: ""),
    ]
    var canSendMail = true
    /// Runs while the App Store country is being read, and while the file is being made.
    var duringPrepare: (() async -> Void)?
    var duringMake: (() async -> Void)?

    private(set) var unlockCount = 0
    /// How many times *Settings*' choices were read.
    private(set) var choiceReads = 0
    private(set) var gathered: [ReportContents] = []
    private(set) var copied: [ReportClipboardItem] = []
    private(set) var audits: [ReportAudit] = []
    private(set) var pilotDays: [Date] = []
    private(set) var said: [String] = []
    /// Set to use a real audit log instead of only `audits`.
    var auditLog: HIPAAComplianceService?

    let root: URL
    let files: StagedExportCoordinator

    init(_ policy: ReportPolicy = ReportFixtures.policy()) {
        self.policy = policy
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReportScreenHarness-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        files = StagedExportCoordinator(
            channel: .reportExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "unused", root: root))
    }

    func removeFiles() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Every file under the throwaway folder, apart from the empty markers.
    var filesOnDisk: [URL] {
        let paths = (try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []
        return paths.filter { $0.hasSuffix(".txt") }.map { root.appendingPathComponent($0) }
    }

    func model(_ request: ReportScreenRequest) -> ReportScreenModel {
        ReportScreenModel(request: request, seams: seams, files: files)
    }

    func model(_ entry: ReportEntryPoint) -> ReportScreenModel {
        model(ReportScreenRequest(entry: entry))
    }

    /// Opened, with what it opened on made.
    func opened(_ entry: ReportEntryPoint) async -> ReportScreenModel {
        let model = self.model(entry)
        model.start()
        await settle(model)
        return model
    }

    /// Waits for whatever is being made, and for anything that replaced it.
    func settle(_ model: ReportScreenModel) async {
        for _ in 0..<20 where model.outcome == nil {
            await model.building?.value
        }
    }

    /// Lets other main-actor work run until `condition` is true.
    func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2_000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private var seams: ReportScreenModel.Seams {
        ReportScreenModel.Seams(
            policy: { self.policy },
            keptTurns: { self.keptTurns },
            isLocked: { self.isLocked },
            unlock: { await self.unlock() },
            lastConversation: {
                self.choiceReads += 1
                return self.lastConversation
            },
            days: {
                self.choiceReads += 1
                return self.days
            },
            jobs: {
                self.choiceReads += 1
                return self.jobs
            },
            prepare: {
                await self.duringPrepare?()
                return "NZ"
            },
            gather: { approval, _ in self.gather(approval) },
            makeFile: { approval, parts in
                await self.runDuringMake()
                return ReportFileBuilder.build(approval, technical: parts.technical, full: parts.full,
                                               secrets: parts.secrets, now: parts.now, calendar: parts.calendar)
            },
            canSendMail: { self.canSendMail },
            copy: { self.copied.append($0) },
            record: { audit in
                self.audits.append(audit)
                return self.auditLog?.record(audit) ?? true
            },
            pilotSent: { self.pilotDays.append($0) },
            announce: { self.said.append($0) },
            now: { ReportFixtures.now },
            calendar: ReportFixtures.calendar)
    }

    private func runDuringMake() async {
        await duringMake?()
    }

    private func unlock() async -> Bool {
        unlockCount += 1
        await duringUnlock?()
        if unlocks { isLocked = false }
        return unlocks
    }

    /// The made-up report for these contents, without the AI turns that have been deleted.
    private func gather(_ approval: ReportApproval) -> Result<ReportScreenModel.Parts, ReportScreenModel.Problem> {
        gathered.append(approval.contents)
        var parts = ReportScreenModel.Parts(technical: F.technical, now: F.now, calendar: F.calendar)
        if approval.contents.isTechnical { return .success(parts) }
        if isLocked { return .failure(.locked) }
        guard var full = try? F.full(approval.contents) else { return .failure(.nothing) }
        full.gathered.details?.traces.removeAll { !keptTurns.contains($0.id) }
        parts.full = full
        return .success(parts)
    }
}

/// Holds whatever waits at it until it's opened.
@MainActor
final class ReportGate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var count: Int { waiting.count }

    func wait() async {
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        let held = waiting
        waiting = []
        held.forEach { $0.resume() }
    }
}
