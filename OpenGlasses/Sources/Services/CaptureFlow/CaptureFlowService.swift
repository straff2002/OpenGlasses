import Foundation

enum CaptureFlowError: LocalizedError {
    case noSession
    case alreadyRunning
    case unknownFlow(String)

    var errorDescription: String? {
        switch self {
        case .noSession:        return "No active Field Assist session. Start a session first."
        case .alreadyRunning:   return "A capture flow is already running. Finish or cancel it first."
        case .unknownFlow(let id): return "Unknown capture flow: \(id)"
        }
    }
}

/// Owns the active `CaptureFlowRunner` for the app (Plan U), mirroring how `FieldSessionService`
/// owns a procedure runner. Loads flows from the active session's vault, drives them through the
/// `capture_flow` tool, and persists the finished `CaptureRecord` to the offline queue (Plan T) so
/// it syncs and folds into the session audit. Returns tool-facing strings; the typed work is in
/// `CaptureFlowRunner`.
@MainActor
final class CaptureFlowService: ObservableObject {
    static let shared = CaptureFlowService()

    /// Persist finished records (set by AppState). Composes with Plan T.
    var offlineQueue: OfflineQueue?
    /// Current GPS for capture provenance (set by AppState).
    var location: (() -> (lat: Double, lon: Double)?)?
    /// Called as a flow starts: its records carry where they were taken. The flow does not wait.
    var askForLocation: (() -> Void)?
    /// region id → inside? for `inside_region` preconditions (set by AppState; nil ⇒ can't tell).
    var insideRegion: ((String) -> Bool?)?

    @Published private(set) var activeFlowId: String?
    private var runner: CaptureFlowRunner?

    /// Injectable for tests; nil means the app's own.
    private let injectedSessions: FieldSessionService?
    private var sessions: FieldSessionService { injectedSessions ?? .shared }

    init(sessions: FieldSessionService? = nil) {
        injectedSessions = sessions
    }

    private func library() -> CaptureFlowLibrary? {
        sessions.activeVault.map { CaptureFlowLibrary(store: $0) }
    }

    func availableFlows() -> [String] { library()?.summaries() ?? [] }

    /// "filename: reason" for flow files that failed to load (BM P2) — surfaced on `list` so a
    /// hand-edited overlay with a typo or a too-new schema never just vanishes.
    func flowLoadIssues() -> [String] { library()?.rejected ?? [] }

    func start(flowId: String, assetId: String?) throws -> String {
        guard sessions.activeSession != nil, let lib = library() else {
            throw CaptureFlowError.noSession
        }
        guard runner == nil else { throw CaptureFlowError.alreadyRunning }
        guard let flow = lib.flow(id: flowId) else { throw CaptureFlowError.unknownFlow(flowId) }
        let sessionId = sessions.activeSession!.id
        askForLocation?()

        let r = CaptureFlowRunner(
            flow: flow, sessionId: sessionId, assetId: assetId,
            location: { [weak self] in self?.location?() ?? nil },
            insideRegion: { [weak self] region in self?.insideRegion?(region) ?? nil })
        runner = r
        activeFlowId = flow.id
        ActivityToolReporting.title("Started a checklist")

        var message = "Started '\(flow.title)'."
        let unmet = r.unmetPreconditions()
        if !unmet.isEmpty {
            let warn = unmet.compactMap(\.message).joined(separator: " ")
            message += " ⚠️ \(warn.isEmpty ? "A precondition isn't met." : warn) Proceed anyway, or say cancel."
        }
        return message + "\n" + r.prompt()
    }

    func answer(_ text: String) -> String {
        guard let r = runner else { return "No capture flow is running. Start one first." }
        // Past the last question there is none left to answer, and `.finished` is all it says.
        let asked = r.currentStep != nil
        let outcome = r.answer(text)
        if asked, !outcome.isRejected { ActivityToolReporting.title("Recorded an answer in a checklist") }
        switch outcome {
        case .accepted(let next):  return next
        case .rejected(let reason): return reason
        case .finished:            return "All steps captured. Say finish to save the record."
        }
    }

    /// If a capture flow is waiting on a `voice_number` step, fill it from an instrument `reading`
    /// (converted to the step's unit, range-validated) and return the resulting message; otherwise
    /// `nil` (the reading wasn't consumed — there's no active number step). Lets the `instrument_reading`
    /// path auto-advance a flow instead of requiring the user to dictate the number.
    func fillCurrentStep(with reading: InstrumentReading) -> String? {
        guard let r = runner, r.currentStep?.binding.type == .voiceNumber else { return nil }
        switch r.answer(reading: reading) {
        case .accepted(let next):   return next
        case .rejected(let reason): return reason
        case .finished:             return "All steps captured. Say finish to save the record."
        }
    }

    func skip() -> String {
        guard let r = runner else { return "No capture flow is running." }
        if r.currentStep != nil { ActivityToolReporting.title("Skipped a checklist question") }
        if case .accepted(let next) = r.skip() { return "Skipped. " + next }
        return "All steps captured. Say finish to save the record."
    }

    func back() -> String {
        guard let r = runner else { return "No capture flow is running." }
        // At the first question it stays where it was.
        if r.index > 0 { ActivityToolReporting.title("Went back a checklist question") }
        if case .accepted(let next) = r.back() { return next }
        return r.prompt()
    }

    func status() -> String {
        runner?.status() ?? "No capture flow is running."
    }

    func finish() -> String {
        guard let r = runner else { return "No capture flow is running." }
        switch r.finish() {
        case .missingRequired(let fields):
            return "Can't finish yet — these required fields are still missing: \(fields.joined(separator: ", "))."
        case .completed(let record):
            persist(record)
            ActivityToolReporting.title("Finished a checklist")
            runner = nil
            activeFlowId = nil
            let n = record.fields.count
            return "Saved '\(record.flowId)' — \(n) field\(n == 1 ? "" : "s") captured\(offlineQueue == nil ? "" : " and queued to sync")."
        }
    }

    func cancel() -> String {
        guard runner != nil else { return "No capture flow is running." }
        runner = nil
        activeFlowId = nil
        ActivityToolReporting.title("Cancelled a checklist")
        return "Capture flow cancelled."
    }

    private func persist(_ record: CaptureRecord) {
        if let data = try? JSONEncoder().encode(record) {
            offlineQueue?.enqueue(QueuedOp(kind: .captureRecord, sessionId: record.sessionId, payload: data))
        }
        // Also into the session's append-only audit log, so the export folds it in (BM P2).
        sessions.logCaptureRecord(record)
    }
}
