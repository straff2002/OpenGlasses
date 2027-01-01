import Foundation

/// How the last notification from an app went. The raw values are stored.
enum NotificationReadoutResult: String, Codable, CaseIterable {
    case said, cutShort, voiceFailed
    case asleep, phoneSpeaker, busy, settling, noWordsOrCode, appNotRunning

    init(_ outcome: SpeechDeliveryOutcome) {
        switch outcome {
        case .completed: self = .said
        case .interrupted: self = .cutShort
        case .suppressed, .failed: self = .voiceFailed
        }
    }
}

/// An app Avenkin was handed a notification from: its name, whether its notifications are said, and
/// how the last one went.
struct NotificationReadoutApp: Codable, Identifiable, Equatable {
    let name: String
    var isOn = true
    var lastAt: Date
    var lastResult: NotificationReadoutResult

    /// One app however its name is capitalised.
    var id: String { name.lowercased() }
}

/// The apps Avenkin has been handed notifications from. Nothing here takes a notification's words, so
/// neither they nor anything made from them can be kept.
///
/// `UserDefaults` and no `AppState`, so a notification that came while the app wasn't ready is recorded
/// too. Registered in `DataStoreRegistry` as `notificationReadoutApps`; `deleteAll()` clears it.
@MainActor
struct NotificationReadoutApps {
    nonisolated static let key = "notificationReadoutApps"
    nonisolated static let limit = 40
    nonisolated static let maxNameCharacters = 60

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// By name, so a row stays where it is when a notification arrives.
    var all: [NotificationReadoutApp] {
        stored.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// On until the wearer switches it off. A notification with no app's name has no switch.
    func isOn(_ name: String?) -> Bool {
        guard let name = Self.cleaned(name) else { return true }
        return stored.first { $0.id == name.lowercased() }?.isOn ?? true
    }

    func setOn(_ isOn: Bool, for app: NotificationReadoutApp) {
        var apps = stored
        guard let index = apps.firstIndex(where: { $0.id == app.id }) else { return }
        apps[index].isOn = isOn
        save(apps)
        if !isOn { SpokenNotifications.shared.forget(app: app.name) }
    }

    /// Nothing is recorded without a name, or for an app that is switched off.
    func record(_ result: NotificationReadoutResult, for name: String?, at now: Date = Date()) {
        guard let name = Self.cleaned(name) else { return }
        var apps = stored
        if let index = apps.firstIndex(where: { $0.id == name.lowercased() }) {
            guard apps[index].isOn else { return }
            apps[index].lastAt = now
            apps[index].lastResult = result
        } else {
            apps.append(NotificationReadoutApp(name: name, lastAt: now, lastResult: result))
        }
        // An app that is switched off keeps its place: dropping it would switch it on again.
        while apps.count > Self.limit,
              let oldest = apps.indices.filter({ apps[$0].isOn }).min(by: { apps[$0].lastAt < apps[$1].lastAt }) {
            apps.remove(at: oldest)
        }
        save(apps)
    }

    func forget(_ app: NotificationReadoutApp) {
        save(stored.filter { $0.id != app.id })
        SpokenNotifications.shared.forget(app: app.name)
    }

    /// The words still held in memory go too.
    func deleteAll() {
        defaults.removeObject(forKey: Self.key)
        SpokenNotifications.shared.deleteAll()
    }

    /// On one line and cut to length; nil when there is no name.
    nonisolated static func cleaned(_ name: String?) -> String? {
        let line = NotificationReadout.oneLine(name ?? "")
        let cut = line.prefix(maxNameCharacters).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    private var stored: [NotificationReadoutApp] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([NotificationReadoutApp].self, from: data)) ?? []
    }

    private func save(_ apps: [NotificationReadoutApp]) {
        guard !apps.isEmpty else { return deleteAll() }
        guard let data = try? JSONEncoder().encode(apps) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
