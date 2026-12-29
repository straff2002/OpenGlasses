import Foundation

/// Turns the pieces arriving from the watch into recordings: joins one when all of it is here, and
/// says what is still on its way.
@MainActor
final class WatchRecordingReceiver: ObservableObject {
    /// Not all here yet, newest first.
    @Published private(set) var arrivals: [WatchRecordingInbox.Arrival] = []

    private let inbox: WatchRecordingInbox
    /// Lists a joined recording. False when it couldn't be moved into Recordings.
    private let file: (_ id: UUID, _ startedAt: Date, _ audio: URL, _ duration: TimeInterval) -> Bool
    private let isListed: (_ id: UUID, _ startedAt: Date) -> Bool
    private let complianceMode: () -> Bool
    private let backgroundTasks: BackgroundTaskRunning
    /// Told when not one piece of a recording could be played.
    var onUnplayable: () -> Void = {}

    private var work: Task<Void, Never>?
    private var hasMore = false

    init(inbox: WatchRecordingInbox,
         complianceMode: @escaping () -> Bool = { Config.hipaaMode },
         backgroundTasks: BackgroundTaskRunning = SystemBackgroundTasks(),
         isListed: @escaping (_ id: UUID, _ startedAt: Date) -> Bool,
         file: @escaping (_ id: UUID, _ startedAt: Date, _ audio: URL, _ duration: TimeInterval) -> Bool) {
        self.inbox = inbox
        self.complianceMode = complianceMode
        self.backgroundTasks = backgroundTasks
        self.isListed = isListed
        self.file = file
    }

    /// Something arrived, or something that couldn't be opened before may open now. Files every
    /// recording that is all here. Safe to call at any time.
    func refresh() {
        arrivals = inbox.arrivals()
        guard arrivals.contains(where: \.isComplete) else { return }
        guard work == nil else {
            hasMore = true
            return
        }
        work = Task { [weak self] in
            await self?.fileWhatIsHere()
            self?.work = nil
        }
    }

    /// What `refresh` started. For tests.
    func waitUntilFiled() async { await work?.value }

    private func fileWhatIsHere() async {
        // A piece can arrive with the app in the background, where there is little time.
        var hasExpired = false
        let token = backgroundTasks.begin(name: "WatchRecording", onExpiry: { hasExpired = true })
        defer { if !hasExpired { backgroundTasks.end(token) } }
        repeat {
            hasMore = false
            for arrival in inbox.arrivals() where arrival.isComplete { await join(arrival) }
            arrivals = inbox.arrivals()
        } while hasMore
    }

    /// File what has arrived of a recording and take no more of it.
    func fileWithoutTheRest(_ id: UUID) async {
        while let work { await work.value }
        guard let arrival = inbox.arrivals().first(where: { $0.id == id }) else { return }
        // As `work`, so the last piece landing now doesn't start joining the same recording twice.
        let joining = Task {
            await join(arrival)
            work = nil
        }
        work = joining
        await joining.value
        refresh()
    }

    /// Delete what has arrived of a recording and take no more of it.
    func discard(_ id: UUID) {
        inbox.close(id)
        arrivals = inbox.arrivals()
    }

    private func join(_ arrival: WatchRecordingInbox.Arrival) async {
        // The app ended between filing it and letting go of the pieces.
        guard !isListed(arrival.id, arrival.startedAt) else { return inbox.close(arrival.id) }
        let name = AudioRecordingService.recordingFileName(now: arrival.startedAt, id: arrival.id)
        let joining = ComplianceFileProtection.inProgressDirectory(complianceMode: complianceMode())
            .appendingPathComponent(name)
        do {
            let joined = try await WatchRecordingJoiner.join(inbox.pieces(of: arrival.id), to: joining)
            // Deleted while it was being joined.
            guard inbox.arrivals().contains(where: { $0.id == arrival.id }) else {
                try? FileManager.default.removeItem(at: joining)
                return
            }
            guard file(arrival.id, arrival.startedAt, joining, joined.duration) else {
                try? FileManager.default.removeItem(at: joining)
                return
            }
            inbox.close(arrival.id)
            PrivacyLog.store(.recordedSessions, .ingested, count: arrival.numbers.count - joined.skipped,
                             total: arrival.numbers.count, detail: PrivacyToken("watch"))
        } catch WatchRecordingJoiner.Failure.nothingPlayable {
            inbox.close(arrival.id)
            onUnplayable()
        } catch {
            // Still here, and tried again when the app is next opened or the phone unlocked.
            PrivacyLog.store(.recordedSessions, .saveFailed, detail: PrivacyToken("watch"),
                             error: SafeErrorSummary(error))
        }
    }
}
