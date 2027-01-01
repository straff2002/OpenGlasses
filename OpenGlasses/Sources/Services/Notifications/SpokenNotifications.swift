import Foundation

/// The notifications from other apps said aloud in the last few minutes, so the wearer can ask about
/// one: "what did she say?", "reply to that".
///
/// Empty unless the wearer switched on Answer Questions About Them. In memory only, and gone after
/// `lifetime`. Nothing here reaches a model by itself: `SpokenNotificationTool` is the only reader,
/// and the model calls it when the wearer's words are about a notification.
@MainActor
final class SpokenNotifications {
    static let shared = SpokenNotifications()

    nonisolated static let lifetime: TimeInterval = 5 * 60
    nonisolated static let limit = 5

    struct Line: Identifiable, Equatable {
        let id: UUID
        /// The app it came from, when Shortcuts gave its name.
        let app: String?
        /// As it was said: on one line, cut to length, with the app's name first.
        let words: String
        let at: Date
    }

    private var lines: [Line] = []
    private let isAllowed: @MainActor () -> Bool
    private let clock: () -> Date

    init(isAllowed: @escaping @MainActor () -> Bool = { SpokenNotifications.isSwitchedOn },
         clock: @escaping () -> Date = Date.init) {
        self.isAllowed = isAllowed
        self.clock = clock
    }

    /// The wearer's switch, and not under Medical Compliance: a notification can hold a patient's words.
    static var isSwitchedOn: Bool {
        Config.answerAboutNotifications && !Config.hipaaMode && Config.isToolEnabled(SpokenNotificationTool.toolName)
    }

    /// Newest first. What has run out, or is no longer allowed, is dropped here.
    var recent: [Line] {
        prune()
        return lines.reversed()
    }

    /// Keep a line that is about to be said, so the wearer can interrupt it with a question. Returns
    /// its id, for `remove` when it turns out not to have been said; nil when nothing may be kept.
    func add(_ words: String, app: String?) -> UUID? {
        prune()
        guard isAllowed() else { return nil }
        let line = Line(id: UUID(), app: NotificationReadoutApps.cleaned(app), words: words, at: clock())
        lines = Array((lines + [line]).suffix(Self.limit))
        // Gone on time, not only when next asked for.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.lifetime + 1))
            self?.prune()
        }
        return line.id
    }

    func remove(_ id: UUID) { lines.removeAll { $0.id == id } }

    /// The wearer switched an app off, or removed it from the list.
    func forget(app: String) { lines.removeAll { $0.app?.lowercased() == app.lowercased() } }

    func deleteAll() { lines = [] }

    private func prune() {
        guard isAllowed() else { return deleteAll() }
        let now = clock()
        lines.removeAll { abs(now.timeIntervalSince($0.at)) >= Self.lifetime }
    }
}
