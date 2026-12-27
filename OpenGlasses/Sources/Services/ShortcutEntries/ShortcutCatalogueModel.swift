import Combine
import Foundation

/// What the ready-made Shortcuts screen shows, and what its buttons do.
@MainActor
final class ShortcutCatalogueModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        let entry: ShortcutEntry
        let state: ShortcutEntryState
        /// Why its first run failed, in Shortcuts' words.
        var reason: String?
        var id: String { entry.id }
        var wording: ShortcutEntryWording { ShortcutEntryWording(entry) }
    }

    struct Group: Identifiable, Equatable {
        let id: String
        var rows: [Row]
        var title: String { ShortcutEntryWording.groupTitle(id) }
    }

    /// In the manifest's order, without the entries that need a newer iOS than this phone's.
    @Published private(set) var groups: [Group] = []
    /// The entry being set up. One at a time: each opens Shortcuts.
    @Published private(set) var settingUp: String?
    /// The entry whose set-up ended without saying anything.
    @Published private(set) var unfinished: String?

    private let library: ShortcutEntryLibrary
    private let osVersion: OperatingSystemVersion

    init(library: ShortcutEntryLibrary? = nil,
         osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        self.library = library ?? .shared
        self.osVersion = osVersion
        refresh()
    }

    /// How many the assistant can use.
    var usableCount: Int {
        groups.flatMap(\.rows).filter { ShortcutEntryStates.becomesTool($0.state) }.count
    }

    /// The groups with only the entries that hold every word typed, in what the wearer reads: the
    /// title, what it does, or the group's title. All of them when nothing is typed.
    func groups(matching search: String) -> [Group] {
        let words = search.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { group in
            var kept = group
            kept.rows = group.rows.filter { row in
                let shown = [group.title, row.wording.title, row.wording.does].joined(separator: " ")
                return words.allSatisfy { shown.localizedStandardContains(String($0)) }
            }
            return kept.rows.isEmpty ? nil : kept
        }
    }

    func row(_ id: String) -> Row? { groups.lazy.flatMap(\.rows).first { $0.id == id } }

    func refresh() {
        var found: [Group] = []
        for entry in library.entries
        where entry.isSupported(onMajor: osVersion.majorVersion, minor: osVersion.minorVersion) {
            let row = Row(entry: entry, state: library.state(of: entry), reason: library.reason(for: entry))
            if let index = found.firstIndex(where: { $0.id == entry.group }) {
                found[index].rows.append(row)
            } else {
                found.append(Group(id: entry.group, rows: [row]))
            }
        }
        groups = found
    }

    func setUp(_ entry: ShortcutEntry) async {
        guard settingUp == nil else { return }
        settingUp = entry.id
        unfinished = nil
        let learned = await library.setUp(entry)
        settingUp = nil
        if !learned { unfinished = entry.id }
        refresh()
    }

    func noteAddOpened(_ entry: ShortcutEntry) {
        unfinished = nil
        library.noteAddOpened(entry)
        refresh()
    }

    /// It is in Shortcuts after all, though its first run failed.
    func useAgain(_ entry: ShortcutEntry) {
        library.useAgain(entry)
        refresh()
    }

    /// Stops the assistant using it. The Shortcut stays in Shortcuts until the wearer deletes it.
    func forget(_ entry: ShortcutEntry) {
        unfinished = nil
        library.remove(entry)
        refresh()
    }

    /// Where Add takes the wearer.
    enum AddTarget: Equatable {
        case link(URL)
        case file(URL)
    }

    /// Nil when the file is missing from the app.
    nonisolated static func addTarget(for entry: ShortcutEntry, in bundle: Bundle = .main) -> AddTarget? {
        switch entry.source {
        case .link(let url):
            return .link(url)
        case .file(let name):
            return bundle.url(forResource: name, withExtension: nil).map(AddTarget.file)
        }
    }
}
