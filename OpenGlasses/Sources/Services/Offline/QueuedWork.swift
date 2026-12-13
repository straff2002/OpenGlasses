import Foundation

/// Whether a pending op would be sent if the connection came back now, or is waiting for something
/// a connection alone won't bring (Plan T). Pure.
///
/// A sink's `.waiting` outcome is never a failure and never uses up an attempt, so an op can wait
/// with no end: no office has been joined, a service is switched off, a key was refused. Such an op
/// stays queued and every flush still offers it. It just isn't work that is syncing, and nothing
/// may say that it is.
///
/// Two things say an op is waiting:
/// * **`hold`**: what the phone can see now (`SyncSink.holdReason(for:)`). Asked fresh every time,
///   so it is right before the first attempt and after a relaunch, and goes as soon as the cause
///   does.
/// * **`lastWait`**: what only an attempt can show, such as a receiver out of reach on this
///   connection or one that refused for now. Kept in the queue until an attempt ends another way.
///   Never learned from an attempt made offline, which says nothing except that the phone was
///   offline.
enum QueuedWork: Equatable {
    case sendable
    case waiting(reason: String)

    static func standing(hold: String?, lastWait: String?) -> QueuedWork {
        if let reason = hold ?? lastWait { return .waiting(reason: reason) }
        return .sendable
    }

    var waitingReason: String? {
        guard case .waiting(let reason) = self else { return nil }
        return reason
    }

    /// What an attempt does to an op's kept `lastWait`.
    enum WaitUpdate: Equatable {
        case keep
        case clear
        case set(String)
    }

    /// - Parameters:
    ///   - hold: the sink's `holdReason` **after** the attempt. A wait the phone can see for itself
    ///     (a key just refused) is not kept: the copy would outlive its cause.
    ///   - connected: the phone was online before and after the attempt.
    static func waitUpdate(after outcome: SyncOutcome, hold: String?, connected: Bool) -> WaitUpdate {
        guard case .waiting(let reason) = outcome, hold == nil else { return .clear }
        return connected ? .set(reason) : .keep
    }

    /// The longest reason shown.
    static let maximumReasonLength = 300

    /// A sink's reason as a sentence on the sync screen: one line, a capital, a full stop.
    static func sentence(_ reason: String) -> String {
        let line = reason.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = line.first, let last = line.last else { return "" }
        let sentence = String(first).uppercased() + String(line.dropFirst())
        guard sentence.count <= maximumReasonLength else {
            return String(sentence.prefix(maximumReasonLength - 1)) + "…"
        }
        let ends: Set<Character> = [".", "!", "?", "…", "。", "！", "？", "।", "۔", "؟"]
        return ends.contains(last) ? sentence : sentence + "."
    }
}
