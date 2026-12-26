import Foundation

/// The records kept between launches, as one value in the app's preferences. It holds only the
/// app's own entry ids, a version number and whether a run finished: never what a Shortcut was given
/// or handed back.
final class ShortcutEntryRecordStore: ShortcutEntryRecordStoring {
    static let key = "shortcutEntryRecords"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// A value that cannot be read counts as none: the wearer adds the entries again.
    func records() -> [String: ShortcutEntryRecord] {
        guard let data = defaults.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: ShortcutEntryRecord].self, from: data)) ?? [:]
    }

    func setRecord(_ record: ShortcutEntryRecord?, for id: String) {
        var all = records()
        all[id] = record
        guard !all.isEmpty else { return defaults.removeObject(forKey: Self.key) }
        guard let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
