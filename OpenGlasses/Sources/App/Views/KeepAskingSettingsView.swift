import SwiftUI

/// Everything that keeps asking until it's done (Plan LG): when each asks and next asks, Done and
/// Stop for Today while one is asking, and the ways to remove them. One is set by asking for it.
struct KeepAskingSettingsView: View {
    @ObservedObject private var store: KeepAskingStore
    private let service: KeepAskingService
    @State private var notificationsOff = false
    @State private var confirmDeleteAll = false

    init(service: KeepAskingService? = nil) {
        let service = service ?? .shared
        self.service = service
        _store = ObservedObject(wrappedValue: service.store)
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Form {
                if store.isUnreadable {
                    unreadableSection
                } else if store.reminders.isEmpty {
                    emptySection
                } else {
                    if notificationsOff { notificationsSection }
                    ForEach(rows) { row in section(row) }
                }
                if store.isUnreadable || store.reminders.count > 1 { deleteSection }
            }
            .ogFormStyle()
        }
        .navigationTitle("Keep Asking")
        .onAppear {
            store.reload()
            service.closeMissed()
        }
        .task { notificationsOff = await !service.mayNotify() }
    }

    private var rows: [KeepAskingRow] {
        store.reminders.map { KeepAskingRow($0, now: service.now(), calendar: service.calendar()) }
    }

    // MARK: - One of them

    private func section(_ row: KeepAskingRow) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.headline)
                Text(row.schedule)
                Text(row.status).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", role: .destructive) { remove(row) }
            }
            if row.isAsking {
                Button("Done") { service.settle(row.id, day: row.today, as: .done) }
                    .accessibilityLabel(Text("Done: \(row.title)"))
                Button("Stop for Today") { service.settle(row.id, day: row.today, as: .stopped) }
                    .accessibilityLabel(Text("Stop for today: \(row.title)"))
            }
        }
    }

    private func remove(_ row: KeepAskingRow) {
        Task { await service.remove([row.id]) }
    }

    // MARK: - The rest

    private var emptySection: some View {
        Section {
            ContentUnavailableView {
                Label("Nothing to Ask About", systemImage: "bell.and.waves.left.and.right")
            } description: {
                Text("Ask for one: \"at 7:15 every weekday, keep asking until I've taken my tablets.\"")
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            OGStatusLabel("Notifications are off for Avenkin, so it can only ask while the app is open.", kind: .warn)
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
                .confirmationDialog("Stop asking about everything here?", isPresented: $confirmDeleteAll,
                                    titleVisibility: .visible) {
                    Button("Remove All", role: .destructive) { store.deleteAll() }
                }
        }
    }
}

/// One reminder as the screen shows it. Pure.
struct KeepAskingRow: Identifiable, Equatable {
    let id: UUID
    let title: String
    /// "Weekdays, 7:15 AM to 8:15 AM".
    let schedule: String
    /// "Asking now", "Next: Thu 5 Mar, 7:15 AM".
    let status: String
    let isAsking: Bool
    /// The day its buttons answer for.
    let today: String

    init(_ reminder: KeepAskingReminder, now: Date, calendar: Calendar) {
        let words = KeepAskingWords(now: now, calendar: calendar)
        id = reminder.id
        title = reminder.title
        today = KeepAskingDay.key(for: now, calendar: calendar)
        isAsking = KeepAskingPlanner.isAsking(reminder, now: now, calendar: calendar)
        let days = Self.days(reminder.days, words: words)
        let start = words.time(minutes: reminder.firstAsk)
        if let last = reminder.askMinutes.last, last != reminder.firstAsk {
            schedule = String(localized: "\(days), \(start) to \(words.time(minutes: last))",
                              comment: "Keep Asking: the days, the first ask and the last, e.g. Weekdays, 7:15 AM to 8:15 AM.")
        } else {
            schedule = String(localized: "\(days), \(start)", comment: "Keep Asking: the days and the one time it asks.")
        }
        if isAsking {
            status = String(localized: "Asking now", comment: "Keep Asking: today's asking has begun and has no answer yet.")
        } else if let next = KeepAskingPlanner.nextAsk(reminder, now: now, calendar: calendar) {
            status = String(localized: "Next: \(Self.name(next.at, words: words)), \(words.time(next.at))",
                            comment: "Keep Asking: the day and time of the next ask, e.g. Next: Tomorrow, 7:15 AM.")
        } else {
            switch reminder.outcomes.last?.kind {
            case .done: status = String(localized: "Done", comment: "Keep Asking: answered, and it will not ask again.")
            case .missed: status = String(localized: "Not confirmed", comment: "My Day, Waiting on you: under a reminder that kept asking and was never answered.")
            case .stopped, nil: status = String(localized: "Finished", comment: "Keep Asking: it will not ask again.")
            }
        }
    }

    private static func name(_ date: Date, words: KeepAskingWords) -> String {
        if words.isToday(date) { return String(localized: "Today") }
        return words.isTomorrow(date) ? String(localized: "Tomorrow") : words.day(date)
    }

    private static func days(_ days: KeepAskingDays, words: KeepAskingWords) -> String {
        switch days {
        case .once(let day):
            return KeepAskingDay.start(of: day, calendar: words.calendar).map { name($0, words: words) } ?? day
        case .weekly(let weekdays, _):
            if weekdays == KeepAskingDays.everyDay { return String(localized: "Every day") }
            if weekdays == KeepAskingDays.monToFri { return String(localized: "Weekdays") }
            let names = words.calendar.shortStandaloneWeekdaySymbols
            return weekdays.compactMap { names.indices.contains($0 - 1) ? names[$0 - 1] : nil }.joined(separator: ", ")
        }
    }
}
