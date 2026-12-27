import Foundation

/// A tool an agent may call through its address (Plan OB, "The tools the agent sees").
enum AgentTool: Hashable, Sendable {
    case tellWearer
    case addNote
    case addReminder
    case mailboxStatus
    /// The last picture the wearer sent it. Nothing takes one on the agent's word.
    case seePicture
    /// P5: one of the wearer's Shortcuts, by name.
    case runShortcut(name: String)
    /// P5: how a Shortcut request went.
    case requestStatus
    /// P3: a read category.
    case read(AgentReadCategory)

    /// The name on `tools/list`.
    var wireName: String {
        switch self {
        case .tellWearer: return "tell_wearer"
        case .addNote: return "add_note"
        case .addReminder: return "add_reminder"
        case .mailboxStatus: return "mailbox_status"
        case .seePicture: return "see_picture"
        case .runShortcut: return "run_shortcut"
        case .requestStatus: return "request_status"
        case .read(let category): return "read_\(category.rawValue)"
        }
    }
}

/// P3 read categories. Each is off (Never) until the wearer turns it on.
enum AgentReadCategory: String, CaseIterable, Codable, Sendable {
    case notes
    case daySummaries = "day_summaries"
    case jobs
    case vanStock = "van_stock"
    case reports

    /// Jobs, van stock and reports exist only with Field Assist.
    var needsFieldAssist: Bool {
        switch self {
        case .notes, .daySummaries: return false
        case .jobs, .vanStock, .reports: return true
        }
    }
}

/// One address's grants: a level per tool, and per Shortcut by name, and which newly allowed tools
/// have not had their first run yet. Value type, Codable (the phone keeps it per address in P2).
///
/// - Defaults: `tell_wearer`, `add_note`, `mailbox_status` and `request_status` Always;
///   `add_reminder` Ask first; `see_picture` and read categories Never. A Shortcut is Never until the wearer adds it,
///   and then Ask first.
/// - **The first run of anything newly allowed is asked, even under Always.** "Newly allowed" is a
///   move from Never to Ask first or Always (adding a Shortcut is one). The tools allowed from the
///   start by the defaults have nothing pending.
struct AgentGrant: Codable, Equatable, Sendable {

    /// The three grants (Plan OB, "Grants: per agent and per tool").
    enum Level: String, CaseIterable, Codable, Sendable {
        /// The wearer is asked every time; nothing runs until they say yes.
        case askFirst = "ask_first"
        /// Runs without asking, within the limits.
        case always
        /// Refused at the relay; the tool is not listed for this address.
        case never
    }

    /// What happens to one call.
    enum Decision: Equatable, Sendable {
        case refuse
        case ask
        case run
    }

    /// Levels set away from the default, by grant key.
    private var levels: [String: Level] = [:]
    /// Shortcut names the wearer added, with their levels. Keyed by the name as added.
    private var shortcuts: [String: Level] = [:]
    /// Grant keys allowed since they were last Never and not yet run.
    private var pendingFirstRun: Set<String> = []

    init() {}

    static let defaults = AgentGrant()

    // MARK: - Levels

    static func defaultLevel(for tool: AgentTool) -> Level {
        switch tool {
        case .tellWearer, .addNote, .mailboxStatus, .requestStatus: return .always
        case .addReminder: return .askFirst
        case .seePicture, .runShortcut, .read: return .never
        }
    }

    func level(for tool: AgentTool) -> Level {
        if case .runShortcut(let name) = tool {
            return shortcutKey(for: name).flatMap { shortcuts[$0] } ?? .never
        }
        return levels[Self.key(for: tool)] ?? Self.defaultLevel(for: tool)
    }

    /// Sets a level. A move from Never to an allowing level marks the tool's first run as owed.
    /// A Shortcut not yet added is added.
    mutating func set(_ level: Level, for tool: AgentTool) {
        let before = self.level(for: tool)
        if case .runShortcut(let name) = tool {
            guard let trimmed = Self.trimmedShortcutName(name) else { return }
            shortcuts[shortcutKey(for: trimmed) ?? trimmed] = level
        } else {
            levels[Self.key(for: tool)] = level
        }
        let key = grantKey(for: tool)
        if level == .never { pendingFirstRun.remove(key) }
        else if before == .never { pendingFirstRun.insert(key) }
    }

    /// Adds a Shortcut by name at Ask first (if it is not already on the list).
    mutating func addShortcut(named name: String) {
        guard let trimmed = Self.trimmedShortcutName(name), shortcutKey(for: trimmed) == nil else { return }
        set(.askFirst, for: .runShortcut(name: trimmed))
    }

    /// Takes a Shortcut off the list.
    mutating func removeShortcut(named name: String) {
        guard let key = shortcutKey(for: name) else { return }
        shortcuts.removeValue(forKey: key)
        pendingFirstRun.remove(Self.shortcutGrantKey(key))
    }

    /// The Shortcuts on the list, as added, by name.
    var shortcutNames: [String] { shortcuts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    /// The Shortcuts the agent may ask for (not Never): the list sealed for the relay.
    var allowedShortcutNames: [String] { shortcutNames.filter { shortcuts[$0] != .never } }

    // MARK: - First runs

    /// Whether the tool has had its first run since it was last allowed.
    func hasRun(_ tool: AgentTool) -> Bool { !pendingFirstRun.contains(grantKey(for: tool)) }

    /// Records a run the wearer allowed or that ran: the first-run rule no longer applies.
    mutating func recordRun(_ tool: AgentTool) { pendingFirstRun.remove(grantKey(for: tool)) }

    // MARK: - Deciding

    /// The rule on its own: Never refuses; a tool that has not had its first run is asked even under
    /// Always; Ask first asks; Always runs.
    static func decide(level: Level, hasRun: Bool) -> Decision {
        switch level {
        case .never: return .refuse
        case .askFirst: return .ask
        case .always: return hasRun ? .run : .ask
        }
    }

    /// One call from this address.
    /// - Parameter fieldAssist: whether Field Assist is on; without it jobs, van stock and reports
    ///   are refused whatever their grant.
    func decide(_ tool: AgentTool, fieldAssist: Bool) -> Decision {
        guard isAvailable(tool, fieldAssist: fieldAssist) else { return .refuse }
        return Self.decide(level: level(for: tool), hasRun: hasRun(tool))
    }

    /// The tool names `tools/list` shows this address: everything not Never, and not unavailable.
    /// `run_shortcut` and `request_status` appear only while at least one Shortcut is not Never.
    func listedTools(fieldAssist: Bool) -> [String] {
        var names: [String] = []
        for tool in [AgentTool.tellWearer, .addNote, .addReminder, .mailboxStatus, .seePicture] where level(for: tool) != .never {
            names.append(tool.wireName)
        }
        if !allowedShortcutNames.isEmpty {
            names.append(AgentTool.runShortcut(name: "").wireName)
            if level(for: .requestStatus) != .never { names.append(AgentTool.requestStatus.wireName) }
        }
        for category in AgentReadCategory.allCases {
            let tool = AgentTool.read(category)
            if isAvailable(tool, fieldAssist: fieldAssist), level(for: tool) != .never { names.append(tool.wireName) }
        }
        return names
    }

    // MARK: - Keys

    private func isAvailable(_ tool: AgentTool, fieldAssist: Bool) -> Bool {
        switch tool {
        case .read(let category): return fieldAssist || !category.needsFieldAssist
        case .requestStatus: return !allowedShortcutNames.isEmpty
        default: return true
        }
    }

    private static func key(for tool: AgentTool) -> String { tool.wireName }

    private static func shortcutGrantKey(_ name: String) -> String { "run_shortcut:\(name)" }

    /// The key the first-run rule tracks: the tool's name, or the Shortcut's as added.
    private func grantKey(for tool: AgentTool) -> String {
        if case .runShortcut(let name) = tool {
            let added = shortcutKey(for: name) ?? Self.trimmedShortcutName(name) ?? name
            return Self.shortcutGrantKey(added)
        }
        return Self.key(for: tool)
    }

    /// The name a Shortcut was added under, matched trimmed and without regard to case (Shortcuts
    /// itself does not tell "Log water" from "log water" apart in a spoken request).
    private func shortcutKey(for name: String) -> String? {
        guard let trimmed = Self.trimmedShortcutName(name) else { return nil }
        if shortcuts[trimmed] != nil { return trimmed }
        return shortcuts.keys.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private static func trimmedShortcutName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
