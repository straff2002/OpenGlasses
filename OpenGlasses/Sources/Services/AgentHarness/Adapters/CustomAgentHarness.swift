import Foundation

/// Generic HTTP agent harness (Plan N, Phase 2): drives any user-supplied endpoint described by a
/// `CustomHarnessConfig` — POST to start, GET to poll status, optional POST to cancel — mapping the
/// responses through `JSONPath`. Same opt-in spirit as a custom MCP server: supported, never
/// required, and entirely phone-only (we connect to a URL the user already runs).
///
/// The request building + response parsing live in `CustomHarnessConfig`/`JSONPath` (pure, tested);
/// this adapter is the thin async layer. `session` is injectable so tests exercise the HTTP shape
/// through a `URLProtocol` stub.
struct CustomAgentHarness: AgentHarness {
    let kind: AgentHarnessKind
    let config: CustomHarnessConfig
    var session: URLSession = .shared
    var processingConsent: CloudProcessingConsent?
    /// Sends a request some other way and hands back the answer's body, or throws. The paired computer
    /// uses it for its own certificate, key and addresses; it applies its own route rules.
    var transport: ((URLRequest) async throws -> Data)?
    /// Bounded retry/backoff + unknown-status tolerance for `events(for:)` (Plan FE P0).
    var policy: AgentPollingPolicy = .default
    /// Injected so tests drive the poll loop without waiting out a single real tick.
    var sleeper: (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    private let displayNameOverride: String?
    private let isConfiguredOverride: Bool?

    /// - Parameters:
    ///   - kind: the harness identity. Defaults to `.custom`; the Codex preset passes
    ///     `.codexCloud` so dispatched runs are tagged correctly.
    ///   - displayName / isConfigured: optional overrides for the preset-backed harnesses (whose
    ///     readiness is gated on a token, not just the start URL).
    init(kind: AgentHarnessKind = .custom,
         config: CustomHarnessConfig,
         displayName: String? = nil,
         isConfigured: Bool? = nil,
         session: URLSession = .shared,
         processingConsent: CloudProcessingConsent? = nil) {
        self.kind = kind
        self.config = config
        self.displayNameOverride = displayName
        self.isConfiguredOverride = isConfigured
        self.session = session
        self.processingConsent = processingConsent
    }

    var displayName: String {
        if let displayNameOverride { return displayNameOverride }
        return config.name.trimmingCharacters(in: .whitespaces).isEmpty ? kind.displayName : config.name
    }
    var isConfigured: Bool { isConfiguredOverride ?? config.isConfigured }

    /// The endpoint shape has start, status, cancel, input and ack — nothing that takes a message
    /// into a working run — so a new job while one runs is asked about (Plan LP §3).
    var followUpSupport: AgentFollowUpSupport { .unsupported }

    // MARK: - AgentHarness

    func start(prompt: String, project: String?) async throws -> AgentRun {
        try await start(prompt: prompt, project: project, attachment: nil)
    }

    func start(prompt: String, project: String?, attachment: AgentTaskAttachment?) async throws -> AgentRun {
        guard let request = config.startRequest(prompt: prompt, project: project, attachment: attachment) else {
            throw AgentHarnessError.notConfigured(kind)
        }
        let json = try await sendJSON(request)
        guard let id = JSONPath.string(at: config.idPath, in: json) else {
            throw AgentHarnessError.transport("Response had no run id at '\(config.idPath)'.")
        }
        let status = AgentRunStatus.parse(JSONPath.string(at: config.statusPath, in: json)) ?? .running
        return AgentRun(id: id, harness: kind, prompt: prompt, project: project,
                        status: status, startedAt: Date())
    }

    /// One status GET, carrying **both** the lifecycle status and the mapped result — richer
    /// reporting at exactly the request volume we had before (Plan FE P0).
    struct Poll: Equatable {
        /// `nil` when the endpoint's status value is one we don't recognise (or absent).
        let status: AgentRunStatus?
        /// The raw label, sanitised and bounded, for an honest "it said X" report.
        let rawStatus: String
        let result: AgentRunResult
        /// What the same response said about a pending question (Plan FE P1).
        let question: AgentResultMapping.QuestionPayload
    }

    func poll(_ run: AgentRun) async throws -> Poll {
        guard let request = config.statusRequest(runID: run.id) else {
            throw AgentHarnessError.unsupported(String(localized: "Status polling", comment: "The subject of a sentence: \u{201C}… isn't supported by this harness yet.\u{201D}"))
        }
        let json = try await sendJSON(request)
        let raw = JSONPath.string(at: config.statusPath, in: json)
        return Poll(status: AgentRunStatus.parse(raw),
                    rawStatus: AgentResultMapping.statusLabel(raw),
                    result: AgentResultMapping.result(from: json, config: config),
                    question: AgentResultMapping.question(from: json, config: config))
    }

    /// Current status for an explicit query. An unrecognised value throws rather than defaulting to
    /// `.running`: claiming a run is working because we couldn't read its status is the bug this
    /// phase removes.
    func status(_ run: AgentRun) async throws -> AgentRunStatus {
        let poll = try await self.poll(run)
        guard let status = poll.status else {
            throw AgentHarnessError.unknownStatus(poll.rawStatus)
        }
        return status
    }

    func cancel(_ run: AgentRun) async throws {
        guard let request = config.cancelRequest(runID: run.id) else {
            throw AgentHarnessError.unsupported(String(localized: "Cancel"))
        }
        _ = try await sendJSON(request)
    }

    /// Relay one answer (Plan FE P1).
    ///
    /// Three outcomes, kept distinct because collapsing them is what let the session announce
    /// "Okay, proceeding" over a reply that never arrived: **unsupported** (no input endpoint —
    /// nothing is sent and the wearer is told), **uncertain** (the POST timed out after leaving,
    /// so the endpoint may well have applied it), and an ordinary transport/HTTP failure.
    func respondToInput(_ run: AgentRun, reply: AgentReply) async throws {
        guard let request = config.inputRequest(runID: run.id, reply: reply) else {
            throw AgentHarnessError.replyUnsupported(reply.body)
        }
        do {
            _ = try await sendJSON(request)
        } catch let error as URLError where error.code == .timedOut {
            // The request left the device and the answer never came back. Whether it was applied
            // is unknown, and a blind resend could apply an effect twice.
            throw AgentHarnessError.uncertainDelivery
        } catch let error as AgentHarnessError {
            throw error
        } catch {
            throw AgentHarnessError.transport(error.localizedDescription)
        }
    }

    /// Tell the endpoint a result revision finished playing (Plan FE P4).
    ///
    /// Rides the same transport, credential and route rules as every other request this adapter
    /// makes — `.customAgentHarness`, no new route. A transport failure throws and the session
    /// retries the *same* `ackID` under the bounded ack policy; an endpoint that already recorded
    /// that id can treat the repeat as a no-op, which is the only thing that makes re-sending safe.
    func acknowledgeDelivery(_ run: AgentRun, ack: AgentDeliveryAck) async throws {
        guard let request = config.ackRequest(runID: run.id, ack: ack) else {
            throw AgentHarnessError.ackUnsupported
        }
        do {
            _ = try await sendJSON(request)
        } catch let error as AgentHarnessError {
            throw error
        } catch {
            throw AgentHarnessError.transport(error.localizedDescription)
        }
    }

    /// Status-poll event stream (no assumed push channel for an arbitrary endpoint). Emits
    /// `.started`, then polls until the run reaches a terminal state — `.completed`, `.failed` or
    /// `.cancelled`, each carrying whatever the endpoint reported — or until we lose contact, which
    /// is emitted as `.connection(.lost(…))` and is explicitly *not* a verdict on the run.
    func events(for run: AgentRun) -> AsyncStream<AgentEvent> {
        let policy = self.policy
        let sleeper = self.sleeper
        return AsyncStream { continuation in
            let task = Task {
                continuation.yield(.started(run))
                guard config.statusRequest(runID: run.id) != nil else {
                    // Nothing to poll: say so once instead of pretending to follow the run.
                    continuation.yield(.connection(.lost(.noStatusEndpoint)))
                    continuation.finish()
                    return
                }
                continuation.yield(.connection(.connected))

                var failures = 0
                var unknownTicks = 0
                var delay = policy.interval
                // Plan FE P1 question identity. `sequence` only advances when the run enters the
                // waiting state or the wording changes, so a derived id is stable while the same
                // question is polled, and a *new* question with the same words still gets its own.
                var sequence = 0
                var derivedFrom: String?
                var announced: AgentQuestion.Identity?

                poll: while !Task.isCancelled {
                    await sleeper(delay)
                    guard !Task.isCancelled else { break }
                    delay = policy.interval

                    do {
                        let outcome = try await self.poll(run)
                        let wasDegraded = failures > 0
                        failures = 0

                        guard let status = outcome.status else {
                            // Unknown status: keep watching, but only for a bounded while, and
                            // never claim the run is "working" on the strength of it.
                            unknownTicks += 1
                            if unknownTicks >= policy.maxUnknownStatusTicks {
                                continuation.yield(.connection(.lost(.unknownStatus(outcome.rawStatus))))
                                break poll
                            }
                            continue
                        }
                        unknownTicks = 0
                        if wasDegraded { continuation.yield(.connection(.connected)) }

                        switch status {
                        case .completed: continuation.yield(.completed(outcome.result))
                        case .handedOver: break     // never an endpoint's own word
                        case .failed:    continuation.yield(.failed(outcome.result))
                        case .cancelled: continuation.yield(.cancelled(outcome.result))
                        case .awaitingInput:
                            let payload = outcome.question
                            let prompt = payload.prompt ?? Self.genericQuestionPrompt
                            if !payload.hasExplicitID, derivedFrom != prompt {
                                sequence += 1
                                derivedFrom = prompt
                            }
                            let question = AgentQuestion(
                                id: payload.id ?? AgentQuestion.derivedID(runID: run.id, prompt: prompt,
                                                                          sequence: sequence),
                                revision: payload.revision ?? 0,
                                kind: AgentQuestion.kind(fromLabel: payload.kind, prompt: prompt),
                                prompt: prompt,
                                runID: run.id,
                                detail: payload.detail,
                                needsScreen: payload.needsScreen)
                            // One yield per identity: polling the same question every four seconds
                            // is not the agent asking again.
                            if announced != question.identity {
                                announced = question.identity
                                continuation.yield(.awaitingInput(question))
                            }
                            continue
                        case .queued, .running:
                            // Out of the waiting state: the next question is a new one, even if it
                            // arrives worded exactly like the last.
                            derivedFrom = nil
                            announced = nil
                            continue
                        }
                        break poll
                    } catch {
                        if let loss = Self.fatalLoss(for: error) {
                            continuation.yield(.connection(.lost(loss)))
                            break poll
                        }
                        failures += 1
                        switch policy.decide(afterFailureCount: failures) {
                        case .giveUp(let attempts):
                            continuation.yield(.connection(.lost(.network(attempts: attempts))))
                            break poll
                        case .retry(let attempt, let after):
                            delay = after
                            continuation.yield(.connection(.reconnecting(attempt: attempt,
                                                                         nextRetryIn: after)))
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// What a waiting run is announced as when the endpoint maps no prompt path.
    static let genericQuestionPrompt = "The agent is waiting for your answer."

    /// Whether a poll error ends the watch outright. Everything else — a dropped connection, a
    /// timeout, a 503 — is transient until the bounded retries run out.
    static func fatalLoss(for error: Error) -> AgentContactLoss? {
        guard let harnessError = error as? AgentHarnessError else { return nil }
        switch harnessError {
        case .http(let code):
            if AgentPollingPolicy.isAuthFailure(httpStatus: code) { return .auth(status: code) }
            return AgentPollingPolicy.isRetryable(httpStatus: code) ? nil : .endpoint(status: code)
        case .unsupported:
            return .noStatusEndpoint       // no status URL template — polling can never work
        case .notConfigured, .transport, .unknownStatus, .agentModeOff,
             .replyUnsupported, .uncertainDelivery, .startUncertain, .ackUnsupported, .runInFlight, .questionSettled,
             .needsComputer:
            return nil                      // transient until the bounded retries run out
        }
    }

    // MARK: - HTTP

    private func sendJSON(_ request: URLRequest) async throws -> [String: Any] {
        if let transport {
            let data = try await transport(request)
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        // The start/status URLs come from a user-supplied harness config, so they get the same
        // scheme, credential and cleartext rules as any other endpoint.
        try MedicalEgressGuard.check(.customAgentHarness)
        guard let url = request.url,
              (try? EndpointPolicy.require(url: url, for: .customAgentHarness)) != nil else {
            throw AgentHarnessError.transport("The harness URL is not a permitted endpoint.")
        }
        let (data, response) = try await session.consentedData(for: request, scope: .conversation, consent: processingConsent)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            // The body is endpoint-authored content; it used to ride the spoken error verbatim.
            // Only the code is user-facing now, and the body is counted, not quoted.
            PrivacyLog.agent(.session, .endpointRefused,
                             characters: data.count, error: .http(status: http.statusCode))
            throw AgentHarnessError.http(http.statusCode)
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
