import Foundation

/// The ready-made Shortcuts on offer, and what is known about each on this phone.
@MainActor
final class ShortcutEntryLibrary {
    static let shared = ShortcutEntryLibrary()

    /// Runs an entry for its test answer and says how that ended.
    typealias CheckRun = @MainActor (_ shortcutName: String, _ input: String) async
        -> (reply: String, ending: ShortcutRunner.Ending)

    let entries: [ShortcutEntry]
    let problems: [ShortcutEntryManifestReader.Problem]

    /// Called after any change to the records. This is where the tools are registered again, so that
    /// an entry becomes a tool, or stops being one, without a relaunch.
    var onChange: (@MainActor () -> Void)?

    private let records: any ShortcutEntryRecordStoring
    private let run: CheckRun
    private let now: () -> Date

    /// - Parameter manifest: the manifest's data; nil, as when the file is missing, is an empty one.
    init(manifest: Data? = ShortcutEntryLibrary.bundledManifest(),
         records: any ShortcutEntryRecordStoring = ShortcutEntryRecordStore(),
         run: @escaping CheckRun = ShortcutEntryLibrary.runInFront,
         now: @escaping () -> Date = { Date() }) {
        let loaded = manifest.map(ShortcutEntryManifestReader.read)
        entries = loaded?.entries ?? []
        problems = loaded?.problems ?? []
        self.records = records
        self.run = run
        self.now = now
        if !problems.isEmpty {
            // How many, and nothing from the manifest: an id that failed its check is any text.
            PrivacyLog.toolRun(.failed, count: problems.count, detail: PrivacyToken("shortcutEntryManifest"))
        }
    }

    nonisolated static func bundledManifest() -> Data? {
        Bundle.main.url(forResource: "ShortcutEntries", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    /// A check always opens Shortcuts, never the relay: the first run is when Shortcuts asks its
    /// questions, and the wearer has to be there to answer them.
    static func runInFront(shortcutName: String, input: String) async
        -> (reply: String, ending: ShortcutRunner.Ending) {
        await ShortcutRunner.runToEnding(shortcutName: shortcutName, input: input, toolName: "shortcut_check",
                                         relay: UnbuiltShortcutRelay())
    }

    // MARK: - States

    func state(of entry: ShortcutEntry) -> ShortcutEntryState {
        ShortcutEntryStates.state(of: records.records()[entry.id], entry: entry)
    }

    /// The wearer opened the entry's link or file to add it.
    func noteAddOpened(_ entry: ShortcutEntry) { apply(.addOpened, to: entry) }

    /// Forgets the entry here. The Shortcut itself is the wearer's to delete.
    func remove(_ entry: ShortcutEntry) { apply(.removed, to: entry) }

    /// Asks the entry for its test answer, which does none of its work, and gives the state after.
    func check(_ entry: ShortcutEntry) async -> ShortcutEntryState {
        _ = await checkAnswered(entry)
        return state(of: entry)
    }

    /// As `check`, saying whether it learned anything. A run that was cancelled, never answered or
    /// never started leaves the state as it was.
    func checkAnswered(_ entry: ShortcutEntry) async -> Bool {
        let outcome = Self.outcome(of: await run(entry.shortcutName, ShortcutEntryTestAnswer.testInput))
        apply(.checked(outcome, at: now()), to: entry)
        switch outcome {
        case .cancelled, .noReply, .notRun: return false
        case .answered, .wrongAnswer, .failed: return true
        }
    }

    private static func outcome(of run: (reply: String, ending: ShortcutRunner.Ending)) -> ShortcutEntryCheckOutcome {
        switch run.ending {
        case .finished:
            guard let answer = ShortcutEntryTestAnswer.parse(run.reply) else { return .wrongAnswer }
            return .answered(name: answer.name, version: answer.version)
        case .failed: return .failed
        case .cancelled: return .cancelled
        case .noReply: return .noReply
        case .notRun: return .notRun
        }
    }

    private func apply(_ event: ShortcutEntryStates.Event, to entry: ShortcutEntry) {
        let before = records.records()[entry.id]
        let after = ShortcutEntryStates.applying(event, to: before, entry: entry)
        guard after != before else { return }
        records.setRecord(after, for: entry.id)
        onChange?()
    }

    // MARK: - Tools

    /// Makes the registry's entry tools match the records.
    @discardableResult
    func registerTools(in registry: NativeToolRegistry) -> ShortcutEntryMergeReport {
        registry.registerShortcutEntryTools(entries, records: records.records())
    }
}
