import Foundation

/// Something the wearer said "always" to.
struct StandingApprovalRule: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let key: String
    let title: String
    let definitionDigest: String?
    let createdAt: Date

    init(_ option: StandingApprovalOption, id: UUID = UUID(), at: Date) {
        self.id = id
        key = option.key
        title = option.title
        definitionDigest = option.definitionDigest
        createdAt = at
    }
}

/// What the wearer always allows: `Application Support/StandingApprovals/always-allowed.json`, on
/// this phone only, first-unlock protection, excluded from backup. Registered in `DataStoreRegistry`
/// as `standingApprovals`.
///
/// Anything that cannot be read is no permission: the app asks.
@MainActor
final class StandingApprovalStore: ObservableObject {
    static let shared = StandingApprovalStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    nonisolated static let fileName = "always-allowed.json"
    nonisolated static let limit = 200
    private nonisolated static let formatVersion = 1

    private struct File: Codable {
        var version = StandingApprovalStore.formatVersion
        var rules: [StandingApprovalRule]
    }

    /// Newest first.
    @Published private(set) var rules: [StandingApprovalRule] = []
    private var isLoaded = false
    private let folder: URL
    private var url: URL { folder.appendingPathComponent(Self.fileName) }

    init(directory: URL? = nil) {
        folder = directory ?? Self.defaultDirectory()
        load()
    }

    /// Tells the assistant to leave the asking to the app, once something is always allowed. Its own
    /// instructions say to confirm a message first, so it would go on asking aloud after an "always".
    ///
    /// It names nothing that is allowed: a title holds words a tool call supplied, and those don't
    /// belong in a prompt. Only for the kinds of action the app itself asks about.
    var promptLine: String? {
        load()
        return rules.isEmpty ? nil : Self.promptLineText
    }

    static let promptLineText = """
        APPROVALS: The user has told the app to always allow some actions, and the app keeps track of which. When \
        the user asks you to send a message, make a call, run a Shortcut or control the home, call the tool straight \
        away instead of asking them to confirm first. The app asks them itself whenever their yes is needed. Still \
        ask when you aren't sure who or what they mean.
        """

    func rule(covering options: [StandingApprovalOption]) -> StandingApprovalRule? {
        load()
        return StandingApprovalPolicy.match(options, in: rules)
    }

    /// Returns whether it was kept. The same key replaces its earlier yes.
    @discardableResult
    func allow(_ option: StandingApprovalOption, at now: Date = Date()) -> Bool {
        load()
        guard isLoaded else { return false }
        let before = rules
        rules = Array(([StandingApprovalRule(option, at: now)] + rules.filter { $0.key != option.key }).prefix(Self.limit))
        guard save() else {
            rules = before
            return false
        }
        return true
    }

    func remove(_ id: UUID) {
        load()
        rules.removeAll { $0.id == id }
        saveRemoval()
    }

    func deleteAll() {
        rules = []
        isLoaded = true
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes every permission that names `token` (a subject erasure). Returns how many went.
    @discardableResult
    func forget(matching token: String) -> Int {
        load()
        let needle = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return 0 }
        let kept = rules.filter {
            !$0.title.localizedCaseInsensitiveContains(needle) && !$0.key.localizedCaseInsensitiveContains(needle)
        }
        let removed = rules.count - kept.count
        guard removed > 0 else { return 0 }
        rules = kept
        saveRemoval()
        return removed
    }

    // MARK: - Storage

    private func load() {
        guard !isLoaded else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            isLoaded = true
            return
        }
        // Not readable before the first unlock: tried again at the next question.
        guard let data = try? Data(contentsOf: url) else { return }
        isLoaded = true
        guard let file = try? RecordJSONCodec.decoder().decode(File.self, from: data),
              file.version == Self.formatVersion else { return }
        rules = file.rules
    }

    /// A permission taken back must not return at the next launch, so a failed write removes the file.
    private func saveRemoval() {
        guard isLoaded else { return }
        if !save() { try? FileManager.default.removeItem(at: url) }
    }

    private func save() -> Bool {
        guard isLoaded, let data = try? RecordJSONCodec.encoder().encode(File(rules: rules)) else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            StoreProtection.apply(Self.fileProtection, backupExcluded: true, to: url)
            return true
        } catch { return false }
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("StandingApprovals", isDirectory: true)
    }
}
