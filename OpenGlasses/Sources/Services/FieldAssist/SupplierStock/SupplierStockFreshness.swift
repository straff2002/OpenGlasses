import Foundation

/// Plan NS §4 (decision 8) — when the phone reads a supplier's sheet, as numbers and rules.
///
/// - Every question that needs the list reads it live, waiting at most `liveWait`.
/// - A read that fails or takes longer: the answer comes from the saved copy with its time; the
///   slow read still finishes and replaces the copy for the next question.
/// - A follow-up within `reuseWindow` of a read reuses it. Nothing older is answered as live.
/// - At launch and on foreground, when the copy is older than `foregroundRefreshAge`, read once.
/// - Never in the background.
enum SupplierStockFreshness {
    static let liveWait: TimeInterval = 3
    static let reuseWindow: TimeInterval = 60
    static let foregroundRefreshAge: TimeInterval = 3_600
    /// A copy older than this says so before its figure.
    static let oldCopyAge: TimeInterval = 86_400

    /// How a copy read at `readAt` is answered at `now`.
    static func source(readAt: Date, now: Date) -> SupplierStockAnswer.Source {
        now.timeIntervalSince(readAt) <= reuseWindow && readAt <= now.addingTimeInterval(5) ? .live : .saved(readAt: readAt)
    }

    /// Whether a question at `now` reads the sheet, or reuses the read at `lastReadAt`.
    static func needsRead(lastReadAt: Date?, now: Date) -> Bool {
        guard let lastReadAt else { return true }
        return source(readAt: lastReadAt, now: now) != .live
    }

    /// Whether launch or a foreground reads the sheet: no copy, or one older than an hour.
    static func shouldRefreshOnForeground(copyReadAt: Date?, now: Date) -> Bool {
        guard let copyReadAt else { return true }
        return now.timeIntervalSince(copyReadAt) > foregroundRefreshAge
    }
}

/// Why a read of a supplier's sheet gave no new copy. Each says what a person can do about it.
enum SupplierStockReadFailure: Error, Equatable, Sendable {
    /// No link on this phone for the supplier (the profile's sealed link can't be opened here).
    case noLink
    /// The link is not a Google Sheets link this app reads.
    case badLink
    /// Google asked for a sign-in: the tab isn't shared by link (or with the supplier's account).
    case notShared
    /// Google refused the read (a token refused, the account not shared on the tab).
    case refused
    case notFound
    /// Google is limiting reads.
    case rateLimited
    /// No connection reached Google, or it did not answer.
    case unreachable
    /// It took longer than the phone waits: the read goes on and the copy is replaced when it lands.
    case slow
    case tooLarge
    /// What came back was not the sheet (a web page, a reply that isn't one).
    case notASheet
    /// No row near the top names a part or a description and a figure.
    case noColumns
    case noLines
    /// A redirect to a host that isn't Google's content host.
    case redirected
    /// Medical Compliance's local-only promise holds this route.
    case blockedLocalOnly
    /// The licence service gave no token: the reason it gave, or nil when the phone asked within the hour.
    case noToken(SeatSupplierTokenRefusal?)
    /// The phone holds no seat on a seat-checked licence to ask for a token with.
    case noSeat

    /// One sentence, for Settings and for an answer that falls back to the saved copy.
    var reason: String {
        switch self {
        case .noLink: return String(localized: "this phone has no link to the sheet", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .badLink: return String(localized: "the link isn't a Google Sheets link", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .notShared: return String(localized: "the sheet isn't shared with this link", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .refused: return String(localized: "Google refused the read", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .notFound: return String(localized: "Google can't find the sheet", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .rateLimited: return String(localized: "Google is limiting reads just now", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .unreachable: return String(localized: "Google couldn't be reached", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .slow: return String(localized: "the sheet was slow to answer", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .tooLarge: return String(localized: "the sheet is too large to read", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .notASheet: return String(localized: "what came back wasn't the sheet", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .noColumns: return String(localized: "no part, description and quantity columns were found", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .noLines: return String(localized: "the sheet has no lines under its headings", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .redirected: return String(localized: "Google sent the read somewhere it shouldn't go", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .blockedLocalOnly: return String(localized: "Medical Compliance keeps this phone local-only", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .noToken(.some(let refusal)): return SupplierTokenWords.words(refusal)
        case .noToken(nil): return String(localized: "the licence service was asked within the hour", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .noSeat: return String(localized: "this phone holds no seat on the company's licence", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        }
    }

    init(_ failure: SupplierStockSheetReader.Failure) {
        switch failure {
        case .notText, .unterminatedQuote, .notASheetsReply: self = .notASheet
        case .tooLarge, .tooManyRows: self = .tooLarge
        case .noHeader: self = .noColumns
        case .noRows: self = .noLines
        }
    }
}

/// What a token refusal means to the person reading Settings.
enum SupplierTokenWords {
    static func words(_ refusal: SeatSupplierTokenRefusal) -> String {
        switch refusal {
        case .badNonce, .badRequest, .tooMany:
            return String(localized: "the licence service didn't give a token this time", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .freed: return String(localized: "this phone's seat on the company's licence was freed", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .licenceLapsed: return String(localized: "the company's licence has run out", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .unknownProfile, .notSeatChecked: return String(localized: "the licence service doesn't know this phone's company", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .notAssigned: return String(localized: "the company is no longer set up for this supplier", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .linkOnly, .noKey, .sourceUnavailable: return String(localized: "the supplier's Google connection isn't finished", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .googleRefused: return String(localized: "Google refused the supplier's connection", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        case .googleUnreachable: return String(localized: "Google couldn't be reached", comment: "Why a supplier's stock list could not be read. Lower case, part of a sentence.")
        }
    }
}

/// How the last read of each supplier went, for Settings.
struct SupplierReadOutcome: Equatable, Sendable {
    let at: Date
    /// Nil when it read; how many lines it found then.
    let failure: SupplierStockReadFailure?
    let lines: Int
}

/// Runs the reads of each supplier's sheet under §4's rules. One read per supplier at a time: a
/// question asked while one is out waits on that one. A read the question stopped waiting for runs
/// on and replaces the copy when it lands. Injected reads, clock and sleep, so it runs headless.
@MainActor
final class SupplierStockReadCoordinator {

    typealias Reader = @MainActor () async -> Result<SupplierStockSnapshot, SupplierStockReadFailure>

    /// What a question is answered from.
    struct Answerable: Equatable, Sendable {
        let snapshot: SupplierStockSnapshot?
        let source: SupplierStockAnswer.Source?
        /// Why there is no live read, when there isn't.
        let failure: SupplierStockReadFailure?
    }

    var now: () -> Date = Date.init
    var sleep: @Sendable (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    /// The saved copy.
    var saved: @MainActor (String) -> SupplierStockSnapshot?
    /// Keep a new copy.
    var keep: @MainActor (SupplierStockSnapshot) -> Void
    /// Told of every read's outcome.
    var noted: @MainActor (String, SupplierReadOutcome) -> Void = { _, _ in }

    private var inFlight: [String: Task<Result<SupplierStockSnapshot, SupplierStockReadFailure>, Never>] = [:]
    /// The last successful read's time, this run of the app.
    private(set) var lastReadAt: [String: Date] = [:]

    init(saved: @escaping @MainActor (String) -> SupplierStockSnapshot?,
         keep: @escaping @MainActor (SupplierStockSnapshot) -> Void) {
        self.saved = saved
        self.keep = keep
    }

    /// The copy a question about `supplierId` is answered from: a read in the last minute, else a
    /// live read waited on for at most three seconds, else the saved copy.
    func forQuestion(_ supplierId: String, read: @escaping Reader) async -> Answerable {
        let start = now()
        if !SupplierStockFreshness.needsRead(lastReadAt: lastReadAt[supplierId], now: start),
           let copy = saved(supplierId) {
            return Answerable(snapshot: copy, source: SupplierStockFreshness.source(readAt: copy.readAt, now: start), failure: nil)
        }
        let task = begin(supplierId, read: read)
        let first = await race(task, wait: SupplierStockFreshness.liveWait)
        let copy = saved(supplierId)
        let source = copy.map { SupplierStockFreshness.source(readAt: $0.readAt, now: now()) }
        switch first {
        case .some(.success(let snapshot)):
            return Answerable(snapshot: snapshot, source: .live, failure: nil)
        case .some(.failure(let failure)):
            return Answerable(snapshot: copy, source: source, failure: failure)
        case .none:
            return Answerable(snapshot: copy, source: copy.map { .saved(readAt: $0.readAt) }, failure: .slow)
        }
    }

    /// A read waited on to the end: Settings' Test, launch and foreground.
    func readNow(_ supplierId: String, read: @escaping Reader) async -> Result<SupplierStockSnapshot, SupplierStockReadFailure> {
        await begin(supplierId, read: read).value
    }

    /// Launch or foreground: read once when the copy is missing or older than an hour, and no read
    /// is already out. Returns whether it read.
    @discardableResult
    func refreshIfStale(_ supplierId: String, read: @escaping Reader) async -> Bool {
        guard inFlight[supplierId] == nil,
              SupplierStockFreshness.shouldRefreshOnForeground(copyReadAt: saved(supplierId)?.readAt, now: now()) else { return false }
        _ = await readNow(supplierId, read: read)
        return true
    }

    /// Forget a supplier that left the profile: its read time, and any read still out is dropped
    /// when it lands.
    func forget(_ supplierId: String) {
        inFlight[supplierId]?.cancel()
        inFlight[supplierId] = nil
        lastReadAt[supplierId] = nil
    }

    var isReading: Set<String> { Set(inFlight.keys) }

    private func begin(_ supplierId: String,
                       read: @escaping Reader) -> Task<Result<SupplierStockSnapshot, SupplierStockReadFailure>, Never> {
        if let running = inFlight[supplierId] { return running }
        let task = Task { @MainActor [weak self] () -> Result<SupplierStockSnapshot, SupplierStockReadFailure> in
            let result = await read()
            guard let self, !Task.isCancelled else { return result }
            self.inFlight[supplierId] = nil
            switch result {
            case .success(let snapshot):
                self.lastReadAt[supplierId] = snapshot.readAt
                self.keep(snapshot)
                self.noted(supplierId, SupplierReadOutcome(at: snapshot.readAt, failure: nil, lines: snapshot.lines.count))
            case .failure(let failure):
                self.noted(supplierId, SupplierReadOutcome(at: self.now(), failure: failure, lines: 0))
            }
            return result
        }
        inFlight[supplierId] = task
        return task
    }

    /// The read's result if it lands within `wait` seconds, else nil. The read is not cancelled.
    private func race(_ task: Task<Result<SupplierStockSnapshot, SupplierStockReadFailure>, Never>,
                      wait: TimeInterval) async -> Result<SupplierStockSnapshot, SupplierStockReadFailure>? {
        let sleep = self.sleep
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task { once.resume(await task.value) }
            Task { await sleep(wait); once.resume(nil) }
        }
    }
}

/// Resumes a continuation with the first value given and ignores the rest.
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?

    init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }

    func resume(_ value: Value?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
