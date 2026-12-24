import Foundation

/// What a connection check found. No key, SDP or session id.
struct GPTLiveCheckResult: Equatable {
    enum Step: String, CaseIterable { case offer, answer, started, closed }

    /// Nil when the session started and closed.
    var problem: String?
    var videoAccepted: Bool?
    var sessionStarted = false
    var eagerness: String?
    var closeReason: String?
    var finalSeconds: Double?
    var usageConfirmed = false
    /// Milliseconds each step took, from the end of the one before.
    var milliseconds: [Step: Int] = [:]

    struct Row: Equatable {
        let label: String
        let value: String
        var text: String { "\(label): \(value)" }
    }

    /// The steps that ran, then what the session said about itself.
    var rows: [Row] {
        var rows = [Row(label: String(localized: "Result"), value: problem ?? String(localized: "Connected and closed"))]
        if let videoAccepted {
            rows.append(Row(label: String(localized: "Camera video"),
                            value: videoAccepted ? String(localized: "Accepted") : String(localized: "Not accepted")))
        }
        if !milliseconds.isEmpty {
            rows.append(Row(label: String(localized: "Session started"),
                            value: sessionStarted ? String(localized: "Yes") : String(localized: "No")))
        }
        if let eagerness { rows.append(Row(label: String(localized: "Reply eagerness"), value: eagerness)) }
        if let closeReason { rows.append(Row(label: String(localized: "Close reason"), value: closeReason)) }
        if sessionStarted {
            let seconds = finalSeconds.map { String(localized: "\(Int($0.rounded())) s") }
            let value = usageConfirmed ? seconds : nil
            rows.append(Row(label: String(localized: "Final usage"), value: value ?? String(localized: "Not confirmed")))
        }
        for step in Step.allCases {
            guard let elapsed = milliseconds[step] else { continue }
            rows.append(Row(label: Self.label(for: step), value: String(localized: "\(elapsed) ms")))
        }
        return rows
    }

    private static func label(for step: Step) -> String {
        switch step {
        case .offer: return String(localized: "Time to prepare")
        case .answer: return String(localized: "Time to OpenAI's answer")
        case .started: return String(localized: "Time to session start")
        case .closed: return String(localized: "Time to close")
        }
    }
}

/// Opens a GPT-Live session with no microphone and no camera, waits for it to start, closes it and
/// says what came back (Plan OQ). The one caller of the connection; run by hand in the Developer
/// panel.
@MainActor
final class GPTLiveConnectionCheck: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var result: GPTLiveCheckResult?

    private let apiKey: () -> String?
    private let isBusy: @MainActor () -> Bool
    private let makeService: () -> GPTLiveSessionService
    private let clock: () -> TimeInterval

    /// `isBusy` is whether a live session or an expert call is running.
    init(isBusy: @escaping @MainActor () -> Bool,
         apiKey: @escaping () -> String? = GPTLiveConnectionCheck.savedOpenAIKey,
         makeService: (() -> GPTLiveSessionService)? = nil,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.isBusy = isBusy
        self.apiKey = apiKey
        self.makeService = makeService ?? { GPTLiveSessionService(transport: GPTLiveWebRTCTransport()) }
        self.clock = clock
    }

    static func request(apiKey: String) -> GPTLiveSessionRequest {
        GPTLiveSessionRequest(apiKey: apiKey, model: GPTLiveModel.preferred,
                              instructions: "This is a connection check. Stay silent.",
                              delegation: .client(acknowledgementDelayMs: nil))
    }

    /// The key of the OpenAI model Live already uses, or of a saved OpenAI live model.
    nonisolated static func savedOpenAIKey() -> String? {
        let models = [Config.realtimeModel(for: .openaiRealtime)].compactMap { $0 }
            + Config.savedRealtimeModels.filter { $0.providerID == "openai" }
        let keys = models.map { $0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
        return keys.first { !$0.isEmpty }
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        result = nil
        let outcome = await check()
        result = outcome
        isRunning = false
    }

    private func check() async -> GPTLiveCheckResult {
        guard !isBusy() else {
            return GPTLiveCheckResult(problem: String(localized: "End the live session or expert call first."))
        }
        guard let key = apiKey() else {
            return GPTLiveCheckResult(problem: String(localized: "Add an OpenAI API key model first."))
        }
        let service = makeService()
        let run = GPTLiveCheckRun(service: service, clock: clock)
        do {
            try await service.start(Self.request(apiKey: key), offersVideo: true)
        } catch {
            return GPTLiveCheckResult(problem: Self.message(for: error))
        }
        return await run.finished()
    }

    private static func message(for error: Error) -> String {
        if error is MedicalEgressRefusal { return MedicalEgressRefusal.userMessage }
        // The gates' errors are sentences for the wearer; anything else is not shown raw.
        if error is CloudProcessingRefusal || error is GPTLiveGateRefusal
            || error is RealtimeConnectionConfiguration.ValidationError {
            return error.localizedDescription
        }
        return GPTLiveStartFailure.unreachable.spokenReason
    }

    static func problem(for reason: GPTLiveSessionMachine.EndReason, started: Bool) -> String? {
        switch reason {
        case .ended: return started ? nil : String(localized: "The session ended before it started.")
        case .startFailed(let failure): return failure.spokenReason
        case .lost: return String(localized: "The connection to OpenAI was lost.")
        case .expired: return String(localized: "OpenAI ended the session because its time ran out.")
        case .content: return String(localized: "OpenAI ended the session over its content rules.")
        case .offerFailed: return String(localized: "The phone couldn't prepare the connection.")
        case .timedOut: return String(localized: "The session didn't start in time.")
        }
    }
}

/// One run: listens to the service, closes the session once it has started, and keeps the times.
@MainActor
private final class GPTLiveCheckRun {
    private let service: GPTLiveSessionService
    private let clock: () -> TimeInterval
    private var result = GPTLiveCheckResult()
    private var lastStep: TimeInterval
    private var isFinished = false
    private var waiter: CheckedContinuation<GPTLiveCheckResult, Never>?

    init(service: GPTLiveSessionService, clock: @escaping () -> TimeInterval) {
        self.service = service
        self.clock = clock
        lastStep = clock()
        service.onPhase = { [weak self] phase in self?.moved(to: phase) }
        service.onReport = { [weak self] report in
            if report == .ready { self?.service.stop() }
        }
        service.onEvent = { [weak self] event in self?.note(event) }
        service.onEnd = { [weak self] reason in self?.end(reason) }
    }

    func finished() async -> GPTLiveCheckResult {
        if isFinished { return result }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func moved(to phase: GPTLiveSessionMachine.Phase) {
        switch phase {
        // A permission question may have been on screen until now, so the clock starts here.
        case .gatheringOffer: lastStep = clock()
        case .creating: mark(.offer)
        case .connecting: mark(.answer)
        case .ready:
            result.sessionStarted = true
            mark(.started)
        case .closed: if result.sessionStarted { mark(.closed) }
        case .idle, .closing: break
        }
    }

    private func note(_ event: GPTLiveEvent) {
        switch event {
        case .started(_, let eagerness): result.eagerness = eagerness
        case .usage(let usage): result.finalSeconds = usage.seconds
        case .closed(let reason, let usage):
            result.closeReason = reason.rawValue
            if let usage { result.finalSeconds = usage.seconds }
        default: break
        }
    }

    private func mark(_ step: GPTLiveCheckResult.Step) {
        let now = clock()
        result.milliseconds[step] = Int(((now - lastStep) * 1000).rounded())
        lastStep = now
    }

    private func end(_ reason: GPTLiveSessionMachine.EndReason) {
        result.videoAccepted = service.videoAccepted
        result.usageConfirmed = service.finalUsageConfirmed
        result.problem = GPTLiveConnectionCheck.problem(for: reason, started: result.sessionStarted)
        isFinished = true
        waiter?.resume(returning: result)
        waiter = nil
    }
}
