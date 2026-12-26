import Foundation

/// The ready-made Shortcuts on offer, and what is known about each on this phone.
@MainActor
final class ShortcutEntryLibrary {
    static let shared = ShortcutEntryLibrary()

    let entries: [ShortcutEntry]
    let problems: [ShortcutEntryManifestReader.Problem]

    /// Called after any change to the records. This is where the tools are registered again, so that
    /// an entry becomes a tool, or stops being one, without a relaunch.
    var onChange: (@MainActor () -> Void)?

    private let records: any ShortcutEntryRecordStoring

    /// - Parameter manifest: the manifest's data; nil, as when the file is missing, is an empty one.
    init(manifest: Data? = ShortcutEntryLibrary.bundledManifest(),
         records: any ShortcutEntryRecordStoring = ShortcutEntryRecordStore()) {
        let loaded = manifest.map(ShortcutEntryManifestReader.read)
        entries = loaded?.entries ?? []
        problems = loaded?.problems ?? []
        self.records = records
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

    /// The wearer opened the entry's link or file to add it. From here on it is a tool.
    func noteAddOpened(_ entry: ShortcutEntry) { apply(.addOpened, to: entry) }

    /// How a run the assistant asked for ended.
    func noteRun(_ entry: ShortcutEntry, ending: ShortcutRunner.Ending) { apply(.ran(ending), to: entry) }

    /// The wearer says the entry is in Shortcuts after all, though its first run failed.
    func useAgain(_ entry: ShortcutEntry) { apply(.useAgain, to: entry) }

    /// Forgets the entry here. The Shortcut itself is the wearer's to delete.
    func remove(_ entry: ShortcutEntry) { apply(.removed, to: entry) }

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
        registry.registerShortcutEntryTools(entries, records: records.records(), noteRun: { [weak self] entry, ending in
            self?.noteRun(entry, ending: ending)
        })
    }
}
