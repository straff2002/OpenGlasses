import Foundation

// The app cannot list the wearer's Shortcuts, so the only evidence that an entry is there is its
// test answer. What is stored is the evidence (`ShortcutEntryRecord`); the state is worked out from
// it and the manifest each time.
//
// "Right" is an answer with the entry's own name; "not ours" is any other answer or an error.
// "Current" is a version equal to or above the manifest's; "older" is below it.
//
//   not added          + add opened             → added, not checked
//   not added          + right, current         → ready
//   not added          + right, older           → update available
//   not added          + not ours               → not found
//   added, not checked + add opened             → added, not checked
//   added, not checked + right, current         → ready
//   added, not checked + right, older           → update available
//   added, not checked + not ours               → not found
//   ready              + add opened             → ready
//   ready              + right, current         → ready
//   ready              + right, older           → update available
//   ready              + not ours               → not found
//   ready              + manifest version rises → update available (no event: the state is derived)
//   update available   + add opened             → update available (until the next check)
//   update available   + right, current         → ready
//   update available   + right, older           → update available
//   update available   + not ours               → not found
//   not found          + add opened             → added, not checked
//   not found          + right, current         → ready
//   not found          + right, older           → update available
//   not found          + not ours               → not found
//   any                + cancelled, no reply or not run → unchanged
//   any                + removed                → not added

/// What is known about one entry on this phone.
struct ShortcutEntryRecord: Codable, Equatable, Sendable {
    /// The wearer opened the entry's link or file to add it.
    var added: Bool
    /// The last check that learned something.
    var lastCheck: LastCheck?

    struct LastCheck: Codable, Equatable, Sendable {
        enum Result: String, Codable, Sendable { case answered, notFound }
        var result: Result
        /// The installed version, when it answered.
        var version: Int?
        var at: Date
    }
}

enum ShortcutEntryState: Equatable, Sendable {
    case notAdded
    case addedNotChecked
    case ready(installed: Int)
    case updateAvailable(installed: Int, offered: Int)
    case notFound
}

/// Works out an entry's state, and what an event does to its record.
enum ShortcutEntryStates {
    enum Event: Equatable, Sendable {
        case addOpened
        case checked(ShortcutEntryCheckOutcome, at: Date)
        case removed
    }

    static func state(of record: ShortcutEntryRecord?, entry: ShortcutEntry) -> ShortcutEntryState {
        guard let record else { return .notAdded }
        switch (record.lastCheck?.result, record.lastCheck?.version) {
        case (.notFound, _):
            return .notFound
        case (.answered, let installed?):
            return installed >= entry.version
                ? .ready(installed: installed)
                : .updateAvailable(installed: installed, offered: entry.version)
        case (.answered, nil), (nil, _):
            // An answer stored without its version proves nothing about what is installed.
            return record.added ? .addedNotChecked : .notAdded
        }
    }

    static func applying(_ event: Event, to record: ShortcutEntryRecord?,
                         entry: ShortcutEntry) -> ShortcutEntryRecord? {
        switch event {
        case .removed:
            return nil

        case .addOpened:
            var next = record ?? ShortcutEntryRecord(added: true, lastCheck: nil)
            next.added = true
            // An answered check is kept: the older copy goes on working until the wearer swaps it.
            if next.lastCheck?.result == .notFound { next.lastCheck = nil }
            return next

        case .checked(let outcome, let date):
            switch outcome {
            case .cancelled, .noReply, .notRun:
                return record
            case .answered(let name, let version) where isSameName(name, entry.shortcutName):
                // A right answer proves it is there, even if Add was never tapped on this phone.
                return ShortcutEntryRecord(added: true,
                                           lastCheck: .init(result: .answered, version: version, at: date))
            case .answered, .wrongAnswer, .failed:
                // A Shortcut of that name that does not give our test answer is not our entry.
                return ShortcutEntryRecord(added: record?.added ?? false,
                                           lastCheck: .init(result: .notFound, version: nil, at: date))
            }
        }
    }

    /// True only for a ready entry. One with an update available is not offered to the assistant
    /// until the wearer has taken the update and checked it, because the tool's inputs are the new
    /// version's and the installed copy may not know them.
    static func becomesTool(_ state: ShortcutEntryState) -> Bool {
        if case .ready = state { return true }
        return false
    }

    private static func isSameName(_ one: String, _ other: String) -> Bool {
        func plain(_ name: String) -> String {
            name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        }
        return plain(one) == plain(other)
    }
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
