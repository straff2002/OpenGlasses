import Foundation

/// The ready-made Shortcuts on offer, and what is known about each on this phone.
@MainActor
final class ShortcutEntryLibrary {
    static let shared = ShortcutEntryLibrary()

    /// Runs an entry with Shortcuts in front, and says only how it ended, and why if it failed.
    typealias SetUpRun = @MainActor (_ shortcutName: String, _ input: String) async
        -> (ending: ShortcutRunner.Ending, reason: String?)

    let entries: [ShortcutEntry]
    let problems: [ShortcutEntryManifestReader.Problem]

    /// Called after any change to the records. This is where the tools are registered again, so that
    /// an entry becomes a tool, or stops being one, without a relaunch.
    var onChange: (@MainActor () -> Void)?

    private let records: any ShortcutEntryRecordStoring
    private let run: SetUpRun
    /// Why an entry's first run failed, by entry id, ready to show. Held until the app closes and
    /// never written down: Shortcuts may quote what the Shortcut was reading.
    private var reasons: [String: String] = [:]

    /// - Parameter manifest: the manifest's data; nil, as when the file is missing, is an empty one.
    init(manifest: Data? = ShortcutEntryLibrary.bundledManifest(),
         records: any ShortcutEntryRecordStoring = ShortcutEntryRecordStore(),
         run: @escaping SetUpRun = ShortcutEntryLibrary.runInFront) {
        let loaded = manifest.map(ShortcutEntryManifestReader.read)
        entries = loaded?.entries ?? []
        problems = loaded?.problems ?? []
        self.records = records
        self.run = run
        if !problems.isEmpty {
            // How many, and nothing from the manifest: an id that failed its check is any text.
            PrivacyLog.toolRun(.failed, count: problems.count, detail: PrivacyToken("shortcutEntryManifest"))
        }
    }

    nonisolated static func bundledManifest() -> Data? {
        Bundle.main.url(forResource: "ShortcutEntries", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    // MARK: - States

    func state(of entry: ShortcutEntry) -> ShortcutEntryState {
        ShortcutEntryStates.state(of: records.records()[entry.id], entry: entry)
    }

    /// Why its first run failed, in Shortcuts' words, for the wearer's eyes. Nil when it didn't say, or
    /// when the entry is no longer in that state.
    func reason(for entry: ShortcutEntry) -> String? {
        state(of: entry) == .didNotRun ? reasons[entry.id] : nil
    }

    /// The wearer opened the entry's link or file to add it. From here on it is a tool.
    func noteAddOpened(_ entry: ShortcutEntry) { apply(.addOpened, to: entry) }

    /// Always opens Shortcuts, never the relay: this is when Shortcuts asks its questions, and the
    /// wearer has to be there to answer them. What the entry read is dropped here.
    static func runInFront(shortcutName: String, input: String) async
        -> (ending: ShortcutRunner.Ending, reason: String?) {
        let ended = await ShortcutRunner.runToEnding(shortcutName: shortcutName, input: input,
                                                     toolName: "shortcut_set_up", relay: NoShortcutRelay())
        return (ended.ending, ended.reason)
    }

    /// Runs an entry that only reads once, for real, so that Shortcuts asks its questions while the
    /// wearer is there. True when it said something about the entry: a run that was cancelled, never
    /// answered or never started leaves the state as it was. One that changes something is never run
    /// for this.
    func setUp(_ entry: ShortcutEntry) async -> Bool {
        guard let input = entry.inputForSetUp else { return false }
        let (ending, reason) = await run(entry.shortcutName, input)
        noteRun(entry, ending: ending, reason: reason)
        return ending == .finished || ending == .failed
    }

    /// How a run of it ended, and why when it failed and Shortcuts said.
    func noteRun(_ entry: ShortcutEntry, ending: ShortcutRunner.Ending, reason: String? = nil) {
        apply(.ran(ending), to: entry)
        // An entry that has worked keeps its state, and a later error is that run's own.
        if ending == .failed, state(of: entry) == .didNotRun {
            reasons[entry.id] = ShortcutReplyLimit.shownReason(reason)
        }
    }

    /// The wearer says the entry is in Shortcuts after all, though its first run failed.
    func useAgain(_ entry: ShortcutEntry) { apply(.useAgain, to: entry) }

    /// Forgets the entry here. The Shortcut itself is the wearer's to delete.
    func remove(_ entry: ShortcutEntry) { apply(.removed, to: entry) }

    private func apply(_ event: ShortcutEntryStates.Event, to entry: ShortcutEntry) {
        reasons[entry.id] = nil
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
        registry.registerShortcutEntryTools(entries, records: records.records(), noteRun: { [weak self] entry, ending, reason in
            self?.noteRun(entry, ending: ending, reason: reason)
        })
    }
}
