import SwiftUI

/// Everything Avenkin is watching for (Plan JO): when each was last checked and what it last found,
/// the ways to pause and remove them, and the Shortcut that runs the checks at a chosen time. One is
/// set by asking for it.
struct WatchingSettingsView: View {
    @ObservedObject private var store: WatcherStore
    private let runner: WatchRunner
    @State private var notificationsOff = false
    @State private var confirmDeleteAll = false
    @State private var adding = ShortcutAdding()

    init(runner: WatchRunner? = nil) {
        let runner = runner ?? .shared
        self.runner = runner
        _store = ObservedObject(wrappedValue: runner.store)
    }

    var body: some View {
        Form {
            if store.isUnreadable {
                unreadableSection
            } else if store.watchers.isEmpty {
                emptySection
            } else {
                if notificationsOff { notificationsSection }
                ForEach(rows) { row in section(row) }
            }
            shortcutSection
            if store.isUnreadable || store.watchers.count > 1 { deleteSection }
        }
        .ogFormStyle()
        .navigationTitle("Watching")
        .addsShortcuts($adding)
        .onAppear {
            store.reload()
            runner.markSeen(Set(store.watchers.flatMap(\.findings).map(WatchRunner.identifier)))
        }
        .task { notificationsOff = await !WatchRunner.mayNotify() }
    }

    private var rows: [WatcherRow] {
        store.watchers.map { WatcherRow($0, conditions: runner.conditions, now: runner.now(), calendar: runner.calendar()) }
    }

    // MARK: - One of them

    private func section(_ row: WatcherRow) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.words).font(.headline)
                Text(verbatim: row.looksIn)
                Text(verbatim: row.status).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) { runner.remove(row.id) }
            }
            if let found = row.found {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: found.text)
                    Text(verbatim: found.when).font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if row.isPaused {
                Button("Resume") {
                    if runner.setPaused(false, row.id) { runner.checkSoon() }
                }
                .accessibilityLabel(Text("Resume: \(row.words)", comment: "Button: goes back to watching for this."))
            } else {
                Button("Pause") { runner.setPaused(true, row.id) }
                    .accessibilityLabel(Text("Pause: \(row.words)", comment: "Button: stops watching for this until it is resumed."))
            }
        }
    }

    // MARK: - The checks at a chosen time

    private var shortcutSection: some View {
        Section {
            Button("Add \u{201C}\(RunChecksShortcut.name)\u{201D}") { adding.add(RunChecksShortcut.file()) }
            if #available(iOS 27, *) {
                Text("Once it is added, open it in Shortcuts, set the time you want and turn on Enabled.",
                     comment: "“Enabled” is a switch in Apple's Shortcuts app. Use Apple's own word for it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Once it is added, open Automation in Shortcuts and make a Time of Day automation that runs it. Choose Run Immediately.",
                     comment: "“Automation”, “Time of Day” and “Run Immediately” are Apple's own words in Shortcuts.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Check at a Set Time")
        } footer: {
            Text("If Avenkin is closed, your phone decides when it checks, so it can be late. This Shortcut runs the checks that are due, price watches too, at the time you choose.")
        }
    }

    // MARK: - The rest

    private var emptySection: some View {
        Section {
            ContentUnavailableView {
                Label("Nothing to Watch For", systemImage: "eye")
            } description: {
                Text("Ask for one: \"tell me when there's news about the ferry strike\", or \"I'm waiting on a letter from the council.\"")
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            OGStatusLabel("Notifications are off for Avenkin, so it can only tell you while the app is open.", kind: .warn)
            if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("Open Notification Settings", destination: settings)
            }
        }
    }

    private var unreadableSection: some View {
        Section {
            Label("This list can't be read right now.", systemImage: "exclamationmark.triangle")
        } footer: {
            Text("It is left as it is. If this stays after unlocking the phone and reopening Avenkin, deleting it is the way to start again.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Remove All", role: .destructive) { confirmDeleteAll = true }
                .confirmationDialog("Stop watching for everything here?", isPresented: $confirmDeleteAll,
                                    titleVisibility: .visible) {
                    Button("Remove All", role: .destructive) { store.deleteAll() }
                }
        }
    }
}

/// The Shortcut that runs Avenkin's checks once a day, made by `Scripts/make-shortcut-run-checks.py`.
enum RunChecksShortcut {
    /// Its name in Shortcuts, which is its file's name.
    static let name = "Avenkin Run Checks"

    /// The signed Shortcut in the app; nil when it is missing.
    static func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: name, withExtension: "shortcut")
    }
}

/// One watcher as the screen shows it. Pure.
struct WatcherRow: Identifiable, Equatable {
    struct Found: Equatable {
        /// What was found, which is somebody else's text.
        let text: String
        let when: String
    }

    let id: UUID
    let words: String
    /// "News headlines", or the places something awaited is looked for.
    let looksIn: String
    /// "Checked Thu 5 Mar, 3:00 PM", or why it isn't.
    let status: String
    let found: Found?
    let isPaused: Bool

    init(_ watcher: Watcher, conditions: WatchPlanner.Conditions, now: Date, calendar: Calendar) {
        id = watcher.id
        words = watcher.words
        isPaused = watcher.isPaused
        switch watcher.kind {
        case .topic: looksIn = String(localized: "News headlines", comment: "Watching: where this one is looked for.")
        case .expectation: looksIn = String(localized: "Calendar, Reminders, and the email and notifications Avenkin is given",
                                              comment: "Watching: where this one is looked for. Calendar and Reminders are Apple's apps.")
        }
        func when(_ date: Date) -> String { WatchPhraser.when(date, hasTime: true, now: now, calendar: calendar) }
        if watcher.isPaused {
            status = String(localized: "Paused")
        } else if !conditions.enabled {
            status = String(localized: "Watching is turned off in Tools", comment: "Watching: why this one isn't checked. Tools is a settings screen.")
        } else if watcher.kind == .topic, conditions.medical {
            status = String(localized: "Not checked in Medical Compliance mode", comment: "Watching: why news isn't checked.")
        } else if let checked = watcher.lastChecked {
            status = String(localized: "Checked \(when(checked))", comment: "Watching: the day and time of the last check.")
        } else {
            status = String(localized: "Not checked yet", comment: "Watching: there has been no check so far.")
        }
        found = watcher.findings.last { !$0.isStillWaiting }.map {
            Found(text: WatchPhraser.body($0, now: now, calendar: calendar),
                  when: String(localized: "Found \(when($0.at))", comment: "Watching: when this was found."))
        }
    }
}
