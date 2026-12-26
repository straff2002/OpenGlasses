import Foundation

/// What is known about the relay Shortcut on this phone. Versions, a count and a date: never the
/// name of a Shortcut it ran, what that was given or what came back.
struct ShortcutRelayRecord: Codable, Equatable, Sendable {
    /// The version that last passed the test. Nil until one has, and again once the relay goes quiet.
    var testedVersion: Int?
    /// The version that last asked for work.
    var lastVersion: Int?
    var lastAsked: Date?
    /// Runs in a row that nothing collected.
    var missed = 0
}

/// How the relay's standing follows from what is known about it.
enum ShortcutRelayStandings {
    /// The version of the relay Shortcut in the app: the day its steps last changed, 2026.12.26.
    static let currentVersion = 2026_12_26
    /// The oldest version still given work.
    static let oldestServed = 1
    /// After this many runs in a row that nothing collected, runs stop waiting for the relay until
    /// it passes its test again. Each one costs the wearer the whole wait.
    static let missesAllowed = 2

    static func standing(of record: ShortcutRelayRecord?) -> ShortcutRelayStanding {
        guard let record else { return .notSetUp }
        guard let tested = record.testedVersion, tested >= oldestServed else { return .setUpNotTested }
        return .ready
    }

    static func updateAvailable(_ record: ShortcutRelayRecord?) -> Bool {
        guard let version = record?.lastVersion else { return false }
        return version < currentVersion
    }

    enum Event: Equatable, Sendable {
        /// The wearer sent the Shortcut's file to Shortcuts.
        case addOpened
        /// The relay asked for work.
        case asked(version: Int, at: Date)
        /// It ran the test by itself, started by the notification.
        case passedTest(version: Int)
        case failedTest
        /// A run waited and nothing collected it.
        case missed
        /// The wearer turned it off here.
        case removed
    }

    static func applying(_ event: Event, to record: ShortcutRelayRecord?) -> ShortcutRelayRecord? {
        var next = record ?? ShortcutRelayRecord()
        switch event {
        case .addOpened:
            // A copy just added has shown nothing yet.
            next.testedVersion = nil
            next.missed = 0
        case .asked(let version, let date):
            next.lastVersion = version
            next.lastAsked = date
            next.missed = 0
        case .passedTest(let version):
            next.testedVersion = version
            next.missed = 0
        case .failedTest:
            next.testedVersion = nil
        case .missed:
            guard record != nil else { return nil }
            next.missed += 1
            if next.missed >= missesAllowed { next.testedVersion = nil }
        case .removed:
            return nil
        }
        return next
    }
}

@MainActor
protocol ShortcutRelayRecordStoring: AnyObject {
    var record: ShortcutRelayRecord? { get set }
}

/// The record kept between launches, in the app's preferences.
@MainActor
final class ShortcutRelayRecordStore: ShortcutRelayRecordStoring {
    static let key = "shortcutRelayRecord"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// One that cannot be read counts as none: the wearer runs the test again.
    var record: ShortcutRelayRecord? {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ShortcutRelayRecord.self, from: $0) } }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                return defaults.removeObject(forKey: Self.key)
            }
            defaults.set(data, forKey: Self.key)
        }
    }
}
