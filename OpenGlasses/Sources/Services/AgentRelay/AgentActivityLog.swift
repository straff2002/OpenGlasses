import Foundation

/// One call from one address, as the wearer sees it in Agent activity (Plan OB P2).
struct AgentActivityEntry: Codable, Equatable, Identifiable, Sendable {

    /// How it was decided.
    enum Decision: String, Codable, CaseIterable, Sendable {
        case allowed
        case askedAndAllowed = "asked_and_allowed"
        case refused
        case expired
        /// It would not open or would not read. Carries no payload and no tool.
        case unreadable
        /// The relay dropped messages for being over the limit. `count` says how many.
        case droppedOverLimit = "dropped_over_limit"

        var label: String {
            switch self {
            case .allowed: return String(localized: "Allowed")
            case .askedAndAllowed: return String(localized: "Asked and allowed")
            case .refused: return String(localized: "Refused")
            case .expired: return String(localized: "Expired")
            case .unreadable: return String(localized: "Could not be read")
            case .droppedOverLimit: return String(localized: "Dropped: too many waiting")
            }
        }
    }

    /// What came of it.
    enum Result: String, Codable, CaseIterable, Sendable {
        case said, listed, noteAdded = "note_added", reminderSet = "reminder_set", failed
        /// Stopped before its end, so the whole message was put on the notification list too.
        case cutShort = "cut_short"
        /// The wearer sent the agent a picture. The picture itself is not kept.
        case pictureSent = "picture_sent"

        var label: String {
            switch self {
            case .said: return String(localized: "Said")
            case .cutShort: return String(localized: "Cut short, so put on your notification list")
            case .listed: return String(localized: "Put on your notification list")
            case .noteAdded: return String(localized: "Note added")
            case .reminderSet: return String(localized: "Reminder set")
            case .pictureSent: return String(localized: "You sent it a picture", comment: "Agent activity: the wearer sent the agent a picture.")
            case .failed: return String(localized: "Could not be done")
            }
        }
    }

    let id: UUID
    let at: Date
    let addressID: UUID
    /// The address's name at the time.
    let addressName: String
    /// `AgentTool.wireName`; nil when the message could not be read.
    let tool: String?
    /// The grant that applied.
    let grant: AgentGrant.Level?
    let decision: Decision
    /// What the agent sent, or what the wearer said with a picture. Kept on this phone only.
    let input: String?
    let result: Result?
    let count: Int?

    init(id: UUID = UUID(), at: Date, addressID: UUID, addressName: String, tool: String? = nil,
         grant: AgentGrant.Level? = nil, decision: Decision, input: String? = nil, result: Result? = nil,
         count: Int? = nil) {
        self.id = id
        self.at = at
        self.addressID = addressID
        self.addressName = addressName
        self.tool = tool
        self.grant = grant
        self.decision = decision
        self.input = input
        self.result = result
        self.count = count
    }
}

/// How much is kept, and how it is grouped. Pure.
enum AgentActivityRules {
    /// The remote-invoke audit's cap, counted per address so one busy agent cannot push out another's.
    static let maxEntriesPerAddress = 100
    /// The activity trail's horizon: these entries hold what was sent, which the audit's do not.
    static let horizon: TimeInterval = 14 * AgentRelayLimits.day

    /// Oldest first in, oldest first out.
    static func prune(_ entries: [AgentActivityEntry], now: Date) -> [AgentActivityEntry] {
        var kept: [UUID: Int] = [:]
        let recent = entries.reversed().filter { entry in
            guard now.timeIntervalSince(entry.at) < horizon else { return false }
            kept[entry.addressID, default: 0] += 1
            return kept[entry.addressID, default: 0] <= maxEntriesPerAddress
        }
        return Array(recent.reversed())
    }

    struct Day: Equatable, Identifiable, Sendable {
        enum Name: Equatable, Sendable { case today, yesterday, date }
        /// The start of the day.
        let start: Date
        let name: Name
        /// Newest first.
        let entries: [AgentActivityEntry]
        var id: Date { start }
    }

    /// Newest day first, newest entry first within it.
    static func days(_ entries: [AgentActivityEntry], calendar: Calendar, now: Date) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        return Dictionary(grouping: entries) { calendar.startOfDay(for: $0.at) }
            .map { start, list in
                Day(start: start, name: start == today ? .today : start == yesterday ? .yesterday : .date,
                    entries: list.sorted { $0.at > $1.at })
            }
            .sorted { $0.start > $1.start }
    }
}

/// Every call from every address (Plan OB P2): `Application Support/AgentRelay/activity.json`, on
/// this phone only, first-unlock protection, excluded from backup. Registered in `DataStoreRegistry`
/// as `agentActivityLog`.
@MainActor
final class AgentActivityLog: ObservableObject {

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    nonisolated static let fileName = "activity.json"
    private nonisolated static let formatVersion = 1

    /// `read` returns nil for a file that is not there and throws for one that cannot be opened yet.
    struct Backing {
        var read: () throws -> Data?
        var write: (Data?) throws -> Void
    }

    private struct File: Codable {
        var version = AgentActivityLog.formatVersion
        var entries: [AgentActivityEntry]
    }

    /// Oldest first.
    @Published private(set) var entries: [AgentActivityEntry] = []
    private var isLoaded = false
    private let backing: Backing
    private let clock: () -> Date

    init(backing: Backing, clock: @escaping () -> Date = Date.init) {
        self.backing = backing
        self.clock = clock
        load()
        let kept = AgentActivityRules.prune(entries, now: clock())
        if isLoaded, kept != entries {
            entries = kept
            save()
        }
    }

    convenience init() { self.init(backing: Self.device()) }

    func append(_ entry: AgentActivityEntry) {
        load()
        entries = AgentActivityRules.prune(entries + [entry], now: clock())
        save()
    }

    func days(calendar: Calendar = .current) -> [AgentActivityRules.Day] {
        AgentActivityRules.days(entries, calendar: calendar, now: clock())
    }

    func deleteAll() {
        entries = []
        isLoaded = true
        try? backing.write(nil)
    }

    /// Removes every entry whose text names `token` (a subject erasure). Returns how many went.
    @discardableResult
    func forget(matching token: String) -> Int {
        load()
        let needle = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return 0 }
        let kept = entries.filter {
            !($0.addressName.localizedCaseInsensitiveContains(needle)
              || ($0.input?.localizedCaseInsensitiveContains(needle) ?? false))
        }
        let removed = entries.count - kept.count
        guard removed > 0 else { return 0 }
        entries = kept
        save()
        return removed
    }

    // MARK: - Storage

    /// Merges the file in the first time it can be read. A file that opens but does not read is
    /// taken as empty: this is a record of recent calls.
    private func load() {
        guard !isLoaded else { return }
        let stored: Data?
        do { stored = try backing.read() } catch { return }
        isLoaded = true
        guard let stored, let file = try? RecordJSONCodec.decoder().decode(File.self, from: stored),
              file.version == Self.formatVersion else { return }
        let known = Set(entries.map(\.id))
        entries = file.entries.filter { !known.contains($0.id) } + entries
    }

    private func save() {
        // Never written over a file that has not been read.
        guard isLoaded, let data = try? RecordJSONCodec.encoder().encode(File(entries: entries)) else { return }
        try? backing.write(data)
    }

    /// The phone's own file. `directory` is for tests.
    static func device(directory: URL? = nil) -> Backing {
        let folder = directory ?? AgentRelayStore.defaultDirectory()
        let url = folder.appendingPathComponent(fileName)
        return Backing(
            read: {
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return try Data(contentsOf: url)
            },
            write: { data in
                guard let data else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                StoreProtection.apply(fileProtection, backupExcluded: true, to: url)
            })
    }
}
