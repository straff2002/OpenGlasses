import Foundation

/// The runs waiting for the relay Shortcut, oldest first. Each is handed out once, and one that was
/// never handed out can be withdrawn, after which it can never run: that is what makes it safe to
/// run the Shortcut another way.
///
/// Kept in memory only. Whoever asked is gone once the app is, so a run left over must not start.
struct ShortcutRelayQueue {
    struct Request: Equatable, Sendable {
        let id: String
        let shortcutName: String
        let input: String?
    }

    private enum Stage: Equatable {
        case waiting
        case handedOut
        case answered(String)
    }

    private var entries: [(request: Request, stage: Stage)] = []

    /// `id` must be new and hard to guess: it is what a result is accepted by.
    mutating func add(_ request: Request) {
        entries.append((request, .waiting))
    }

    /// The oldest request nobody has collected, now collected.
    mutating func handOut() -> Request? {
        guard let index = entries.firstIndex(where: { $0.stage == .waiting }) else { return nil }
        entries[index].stage = .handedOut
        return entries[index].request
    }

    /// Takes the result of a request that is out. False for one that was never handed out, was
    /// answered already, or has been closed: its result came too late and is dropped.
    mutating func answer(id: String, with text: String) -> Bool {
        guard let index = index(of: id), entries[index].stage == .handedOut else { return false }
        entries[index].stage = .answered(text)
        return true
    }

    func isWaiting(id: String) -> Bool { index(of: id).map { entries[$0].stage == .waiting } ?? false }

    func result(id: String) -> String? {
        guard let index = index(of: id), case .answered(let text) = entries[index].stage else { return nil }
        return text
    }

    /// Forgets a request and says how it stood: one still waiting is withdrawn here and can no
    /// longer be handed out.
    mutating func close(id: String) -> ShortcutRelayResult {
        guard let index = index(of: id) else { return .notTaken }
        switch entries.remove(at: index).stage {
        case .waiting: return .notTaken
        case .handedOut: return .takenNoAnswer
        case .answered: return .answered
        }
    }

    private func index(of id: String) -> Int? { entries.firstIndex { $0.request.id == id } }
}

/// How a request is written for the relay Shortcut: one JSON object as text, which Shortcuts reads
/// with its own dictionary step. Nothing to do is an empty object, which has no name in it, and that
/// ends the relay. An empty text would not do: the dictionary step may stop on one.
enum ShortcutRelayHandout {
    static let nothing = "{}"

    static func text(for request: ShortcutRelayQueue.Request?) -> String {
        guard let request else { return nothing }
        var fields = ["id": request.id, "name": request.shortcutName]
        fields["input"] = request.input
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nothing }
        return String(decoding: data, as: UTF8.self)
    }
}
