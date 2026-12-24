import Foundation

/// What happened to the camera while the app was away, since the app started, for the support report
/// (Plan OT P0). A state and a count: no picture, no words, no device.
@MainActor
final class LockedSessionLedger {
    static let shared = LockedSessionLedger()

    struct Record: Equatable, Sendable {
        /// Where the app was when a camera stream last ended. `nil` when none has.
        var lastStreamEnd: StreamEndRecoveryPolicy.Presence?
        /// Pictures live conversations sent while the phone was locked.
        var picturesSentWhileLocked = 0
    }

    private(set) var record = Record()

    func noteStreamEnded(_ presence: StreamEndRecoveryPolicy.Presence) {
        record.lastStreamEnd = presence
    }

    func notePictureSent(_ presence: StreamEndRecoveryPolicy.Presence?) {
        if presence == .locked { record.picturesSentWhileLocked += 1 }
    }

    /// "Camera while the phone was locked: the last stream ended with the phone locked · 12 live
    /// pictures sent while locked". Always one line.
    nonisolated static func line(for record: Record) -> String {
        let end: String
        switch record.lastStreamEnd {
        case nil: end = "no stream has ended"
        case .foreground?: end = "the last stream ended with the app in front"
        case .background?: end = "the last stream ended with the app in the background"
        case .locked?: end = "the last stream ended with the phone locked"
        }
        let count = record.picturesSentWhileLocked
        return "Camera while the phone was locked: \(end) · \(count) live picture\(count == 1 ? "" : "s") sent while locked"
    }
}
