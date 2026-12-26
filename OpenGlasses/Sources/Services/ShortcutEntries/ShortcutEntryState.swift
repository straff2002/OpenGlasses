import Foundation

// The app cannot list the wearer's Shortcuts, and an entry has no step that answers the app. So what
// is stored (`ShortcutEntryRecord`) is what the wearer did, adding a version from the screen, and how
// the runs went. The state is worked out from it and the manifest each time.
//
// "Added" means the wearer sent that version to Shortcuts from here, not that it is there. The first
// run is what shows it: until one has finished, a run that stops on an error means "didn't run", and
// the entry stops being a tool. Once one has finished, a later error is that run's own.
//
// That first run is Set Up for an entry that only reads, and the assistant's first use for one that
// changes something.
//
//   any              + add opened              → added, at the manifest's version
//   added            + finished                → ready
//   added            + failed                  → didn't run
//   ready            + failed                  → ready
//   added or ready   + manifest version rises  → update available (no event: the state is derived)
//   didn't run       + finished                → ready (Set Up, tried again)
//   didn't run       + use again               → added
//   any              + cancelled, no reply or not run → unchanged
//   any              + removed                 → not added

/// What is known about one entry on this phone.
struct ShortcutEntryRecord: Codable, Equatable, Sendable {
    /// The version the wearer last added from here. Nil when it isn't known, which counts as old.
    var version: Int?
    /// How the runs of that version went; nil until one has finished or failed.
    var run: Run?

    enum Run: String, Codable, Sendable { case finished, failed }
}

enum ShortcutEntryState: Equatable, Sendable {
    case notAdded
    /// Added, and no run has finished yet.
    case added
    /// A run has finished on this phone.
    case ready
    case updateAvailable
    /// Its first run stopped on an error, so it may not be in Shortcuts, or not under its name.
    case didNotRun
}

/// Works out an entry's state, and what an event does to its record.
enum ShortcutEntryStates {
    enum Event: Equatable, Sendable {
        case addOpened
        case ran(ShortcutRunner.Ending)
        /// The wearer looked, and it is there after all.
        case useAgain
        case removed
    }

    static func state(of record: ShortcutEntryRecord?, entry: ShortcutEntry) -> ShortcutEntryState {
        guard let record else { return .notAdded }
        guard let version = record.version, version >= entry.version else { return .updateAvailable }
        switch record.run {
        case nil: return .added
        case .finished: return .ready
        case .failed: return .didNotRun
        }
    }

    static func applying(_ event: Event, to record: ShortcutEntryRecord?,
                         entry: ShortcutEntry) -> ShortcutEntryRecord? {
        if event == .addOpened { return ShortcutEntryRecord(version: entry.version, run: nil) }
        guard var next = record else { return nil }
        switch event {
        case .removed: return nil
        case .ran(.finished): next.run = .finished
        case .ran(.failed): next.run = next.run ?? .failed
        case .useAgain: next.run = nil
        case .addOpened, .ran(.cancelled), .ran(.noReply), .ran(.notRun): break
        }
        return next
    }

    /// True for an entry that was added, whether or not it has run. One with an update available is not offered to the assistant
    /// until the wearer has added the new version, because the tool's inputs are the new version's
    /// and the older copy may not know them.
    static func becomesTool(_ state: ShortcutEntryState) -> Bool { state == .added || state == .ready }
}

/// Where the records are kept.
protocol ShortcutEntryRecordStoring: AnyObject {
    /// Every record held, by entry id.
    func records() -> [String: ShortcutEntryRecord]
    /// Replaces the record for `id`; nil forgets it.
    func setRecord(_ record: ShortcutEntryRecord?, for id: String)
}

/// Records held only as long as the object, for tests and previews.
final class InMemoryShortcutEntryRecords: ShortcutEntryRecordStoring {
    private var held: [String: ShortcutEntryRecord]

    init(_ records: [String: ShortcutEntryRecord] = [:]) { held = records }

    func records() -> [String: ShortcutEntryRecord] { held }

    func setRecord(_ record: ShortcutEntryRecord?, for id: String) { held[id] = record }
}
