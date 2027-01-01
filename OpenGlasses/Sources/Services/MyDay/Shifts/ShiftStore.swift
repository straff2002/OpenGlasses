import Foundation

/// Where the wearer's shift pattern is kept (Plan PS P1).
///
/// One JSON file, `Application Support/Shifts/shifts.json`, read once and written on every change. It
/// says when the wearer is away from home, so it stays on this phone: excluded from backup, and never
/// put in a prompt unless they ask about their shifts. First-unlock protection, because My Day's
/// notifications are topped up with the phone locked. Registered in `DataStoreRegistry` as
/// `shiftPattern`.
///
/// Not tied to the main actor: quiet hours are asked from wherever an alert is decided.
final class ShiftStore: @unchecked Sendable {

    static let shared = ShiftStore()
    static let didChange = Notification.Name("ShiftStoreDidChange")
    static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    enum Reading: Equatable {
        case none
        case plan(ShiftPlan)
        /// The phone has not been unlocked since it started, so whether there is a pattern is not
        /// known. Asked again each time.
        case locked
    }

    private let fileURL: URL
    private let read: (URL) throws -> Data
    private let lock = NSLock()
    private var known: Reading?
    /// The file reads but means nothing to this build: damaged, or written by a later one. It is not
    /// overwritten; `deleteAll()` is the way out.
    private var isUnusable = false

    init(directory: URL? = nil, read: @escaping (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        let folder = directory ?? Self.defaultDirectory()
        fileURL = folder.appendingPathComponent("shifts.json")
        self.read = read
    }

    static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Shifts", isDirectory: true)
    }

    var reading: Reading {
        lock.withLock { load() }
    }

    /// Whether there is a pattern to follow.
    var hasPattern: Bool {
        if case .plan = reading { return true }
        return false
    }

    /// The file is there and can't be used. Nothing can be saved until it is deleted.
    var isDamaged: Bool {
        lock.withLock {
            _ = load()
            return isUnusable
        }
    }

    /// Keep `plan` in place of what is held. False when it could not be kept.
    @discardableResult
    func save(_ plan: ShiftPlan, now: Date = Date(), zone: TimeZone = .autoupdatingCurrent) -> Bool {
        let saved = lock.withLock { () -> Bool in
            guard load() != .locked, !isUnusable, plan.isValid else { return false }
            let kept = plan.pruned(today: ShiftDate(now, in: zone))
            guard let data = try? JSONEncoder().encode(File(version: File.current, plan: kept)) else { return false }
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                return false
            }
            StoreProtection.apply(Self.fileProtection, backupExcluded: true, to: fileURL)
            known = .plan(kept)
            return true
        }
        if saved { NotificationCenter.default.post(name: Self.didChange, object: self) }
        return saved
    }

    /// Everything: the registry's "delete all". My Day goes back to its usual times.
    func deleteAll() {
        lock.withLock {
            try? FileManager.default.removeItem(at: fileURL)
            known = nil
            isUnusable = false
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private struct File: Codable {
        static let current = 1
        let version: Int
        let plan: ShiftPlan
    }

    private func load() -> Reading {
        if let known { return known }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            known = Reading.none
            return .none
        }
        guard let data = try? read(fileURL) else { return .locked }
        let file = try? JSONDecoder().decode(File.self, from: data)
        let reading: Reading
        if let file, file.version == File.current, file.plan.isValid {
            reading = .plan(file.plan)
        } else {
            isUnusable = true
            reading = .none
        }
        known = reading
        return reading
    }
}
