import Foundation
import Combine

/// A person removing the Workiz key on this phone (Plan JR): the reports still queued are sent
/// first or ended, whichever they choose, and nothing is sent by itself afterwards.
///
/// Only the person's own removal comes here. A profile that takes its key away, a phone leaving its
/// organisation and the office route keep their own rules (`WorkizConnection.removeManagedKey`,
/// `WorkizController.remove`, `WorkizSyncSink.endForOffice`).
@MainActor
final class WorkizRemoval: ObservableObject {

    struct Seams {
        /// Takes the key off this phone (`WorkizController.remove`).
        var removeKey: @MainActor () -> Void
        var isOnline: @MainActor () -> Bool
        /// A sync already running can have passed the reports by, and another can't start until it ends.
        var isFlushing: @MainActor () -> Bool
        var flush: @MainActor () async -> Void
        var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .milliseconds(250)) }
    }

    enum Outcome: Equatable {
        case removed
        /// The key stays. Nothing was ended.
        case kept(String)
        /// The key went, or a different one arrived, while the reports were being sent.
        case changed
    }

    /// How many pauses to wait for a sync already running: a minute.
    static let idleChecks = 240

    @Published private(set) var isSending = false
    /// How the last removal went, when the key was kept.
    @Published private(set) var note: String?

    private let connection: WorkizConnection
    private let sink: WorkizSyncSink
    private let seams: Seams

    init(connection: WorkizConnection, sink: WorkizSyncSink, seams: Seams) {
        self.connection = connection
        self.sink = sink
        self.seams = seams
    }

    /// Reports that would be ended by removing the key now.
    var queuedReports: Int { sink.queuedReportIDs.count }

    /// Whether sending first can be offered.
    var canSend: Bool { connection.isRunning && !isSending }

    /// End what is queued and remove the key, at once: this is also the choice for a key that may
    /// have leaked, so it never waits for a send already under way.
    func removeWithoutSending() {
        guard connection.credential != nil, !connection.isManagedKey else { return }
        sink.endForRemoval()
        note = nil
        seams.removeKey()
    }

    /// Send every queued report, and remove the key only if they all went.
    @discardableResult
    func sendThenRemove() async -> Outcome {
        guard !isSending, let generation = connection.credential?.generation, !connection.isManagedKey else { return .changed }
        isSending = true
        note = nil
        defer { isSending = false }
        let outcome = await send(generation: generation)
        if case .kept(let line) = outcome { note = line }
        return outcome
    }

    private func send(generation: String) async -> Outcome {
        guard connection.isRunning else { return .kept(Self.keptLine(reason: WorkizFailure.disabled.localizedDescription)) }
        // Trying offline can't send anything, and would use up other items' attempts.
        guard seams.isOnline() else { return .kept(Self.keptLine(reason: Self.offlineReason)) }
        var checks = 0
        while seams.isFlushing() {
            guard checks < Self.idleChecks else { return .kept(Self.keptLine(reason: Self.busyReason)) }
            checks += 1
            await seams.pause()
            guard connection.credential?.generation == generation else { return .changed }
        }
        // A person asking is a fresh try. Taken with no pause before the flush, so no other sync
        // can start between them.
        let reports = sink.prepareToSendNow()
        if !reports.isEmpty { await seams.flush() }
        guard connection.credential?.generation == generation, !connection.isManagedKey else { return .changed }
        // Every one of them must be known to have gone. One queued meanwhile hasn't.
        if let reason = sink.unsentReason(among: reports) ?? sink.unsentReason(among: sink.queuedReportIDs) {
            return .kept(Self.keptLine(reason: reason))
        }
        seams.removeKey()
        return .removed
    }

    static var offlineReason: String {
        String(localized: "There's no connection.", comment: "Why Workiz reports couldn't be sent before the key was removed.")
    }
    static var busyReason: String {
        String(localized: "Other work is still syncing. Try again in a minute.",
               comment: "Why Workiz reports couldn't be sent before the key was removed.")
    }
    static func keptLine(reason: String) -> String {
        String(localized: "Not every report was sent, so the Workiz key is still on this phone.",
               comment: "Workiz key removal stopped. A sentence saying why follows it.")
            + " " + QueuedWork.sentence(reason)
    }
}
