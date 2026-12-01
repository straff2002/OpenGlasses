import Foundation

/// What a probe came back with: a short success detail ("14 KB photo")
/// or a failure message. Probes never throw, so the runner's bookkeeping
/// stays uniform.
///
/// The detail and the message are for the screen only. They can hold the glasses' name, the wake
/// phrase, a model's name, the start of an AI reply or an error's own words, so reports and the
/// debug log get the fixed `reason` instead.
enum ProbeResult: Equatable {
    case pass(String)
    case fail(String, reason: ProbeFailureReason = .notRecorded)
}

/// Why a probe failed, in fixed words.
enum ProbeFailureReason: Equatable {
    case glassesNotConnected, noDisplay, noModel, unexpectedReply
    case telemetryOptOutMissing, telemetryUploadsBlocked
    case listeningOff, pushToTalk, microphoneMuted, notListening
    case notRecorded
    case error(SafeErrorSummary)
    /// From the AI service, which writes its own error types.
    case serviceError(SafeErrorSummary)

    var token: String {
        switch self {
        case .glassesNotConnected: return "glassesNotConnected"
        case .noDisplay: return "noDisplay"
        case .noModel: return "noModel"
        case .unexpectedReply: return "unexpectedReply"
        case .telemetryOptOutMissing: return "telemetryOptOutMissing"
        case .telemetryUploadsBlocked: return "telemetryUploadsBlocked"
        case .listeningOff: return "listeningOff"
        case .pushToTalk: return "pushToTalk"
        case .microphoneMuted: return "microphoneMuted"
        case .notListening: return "notListening"
        case .notRecorded: return "notRecorded"
        case .error(let summary): return summary.description
        case .serviceError(let summary): return TechnicalEventLine.serviceError(summary)
        }
    }
}

/// One cold-start subsystem check for the self-test (Plan CL P2; Advanced & Support since Plan DC):
/// a name plus an injected async probe.
struct SubsystemTest: Identifiable {
    let id: String
    let name: String
    let icon: String
    let probe: () async -> ProbeResult
}

/// Runs the Developer-panel subsystem tests and keeps their outcomes.
/// Deterministic core: probes, log sink, and clock are all injected, so
/// the whole lifecycle is unit-testable without any live service.
@MainActor
final class SubsystemTestRunner: ObservableObject {
    struct Outcome: Equatable {
        let passed: Bool
        /// For the screen only (`ProbeResult`).
        let detail: String
        let seconds: Double
        /// Nil for a pass.
        var reason: ProbeFailureReason?
    }

    @Published private(set) var running: Set<String> = []
    @Published private(set) var outcomes: [String: Outcome] = [:]
    /// The failure message from the most recently completed test —
    /// tracked explicitly because `outcomes` is a dictionary and its
    /// newest entry isn't recoverable from it.
    @Published private(set) var lastFailure: String?

    let tests: [SubsystemTest]
    private let log: (String) -> Void
    private let now: () -> Date

    init(
        tests: [SubsystemTest],
        log: @escaping (String) -> Void = { _ in },
        now: @escaping () -> Date = Date.init
    ) {
        self.tests = tests
        self.log = log
        self.now = now
    }

    var isRunning: Bool { !running.isEmpty }

    func run(_ id: String) async {
        guard let test = tests.first(where: { $0.id == id }),
              !running.contains(id) else { return }
        running.insert(id)
        defer { running.remove(id) }

        let start = now()
        let result = await test.probe()
        let seconds = now().timeIntervalSince(start)

        let outcome: Outcome
        switch result {
        case .pass(let detail):
            outcome = Outcome(passed: true, detail: detail, seconds: seconds)
            if lastFailureID == id { lastFailure = nil }
        case .fail(let message, let reason):
            outcome = Outcome(passed: false, detail: message, seconds: seconds, reason: reason)
            lastFailure = "\(test.name): \(message)"
            lastFailureID = id
        }
        outcomes[id] = outcome
        log("Self-test: " + Self.reportLine(test, outcome))
    }

    /// One line per completed probe, for a bug report's self-test section.
    var reportLines: [String] {
        tests.compactMap { test in outcomes[test.id].map { Self.reportLine(test, $0) } }
    }

    /// The test's fixed name, pass or fail, how long it took and a fixed reason. Never its detail
    /// or message (`ProbeResult`).
    private static func reportLine(_ test: SubsystemTest, _ outcome: Outcome) -> String {
        let verdict = outcome.passed ? "PASS" : "FAIL"
        let reason = outcome.reason.map { ", \($0.token)" } ?? ""
        return "\(verdict) — \(test.name) (\(format(outcome.seconds))\(reason))"
    }

    /// Sequential by design: the audio, HUD, and camera probes contend for
    /// the same hardware, and interleaved results are unreadable anyway.
    func runAll() async {
        for test in tests {
            await run(test.id)
        }
    }

    private var lastFailureID: String?

    nonisolated static func format(_ seconds: Double) -> String {
        seconds < 9.95 ? String(format: "%.1fs", seconds) : "\(Int(seconds.rounded()))s"
    }
}
