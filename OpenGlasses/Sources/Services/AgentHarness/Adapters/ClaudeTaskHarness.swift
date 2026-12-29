import Foundation

/// Starts the wearer's own Claude scheduled task (Plan PJ), in place of an address that was a guess.
///
/// It can only start one. A run it starts is `.handedOver` from the first moment: Avenkin is never told
/// how it went, so there is nothing to poll, stop or answer, and none of those pretends otherwise.
struct ClaudeTaskHarness: AgentHarness {
    let kind = AgentHarnessKind.claudeRemote
    /// Nil until both the Fire URL and the token are usable.
    let trigger: ClaudeTaskTrigger?
    var session: URLSession = .shared
    var processingConsent: CloudProcessingConsent?

    var displayName: String { kind.displayName }
    var isConfigured: Bool { trigger != nil }
    /// The call takes text only.
    var takesPictures: Bool { false }
    var followUpSupport: AgentFollowUpSupport { .unsupported }

    func start(prompt: String, project: String?) async throws -> AgentRun {
        guard let trigger else { throw AgentHarnessError.notConfigured(kind) }
        let text = ClaudeTaskTrigger.text(prompt: prompt, project: project)
        guard text.unicodeScalars.count <= ClaudeTaskTrigger.maxCharacters else {
            throw AgentHarnessError.transport("That's too long to hand to a Claude task.")
        }
        try MedicalEgressGuard.check(.customAgentHarness)
        guard (try? EndpointPolicy.require(url: trigger.fireURL, for: .customAgentHarness)) != nil else {
            throw AgentHarnessError.transport("The Fire URL is not a permitted endpoint.")
        }

        let data: Data, response: URLResponse
        do {
            // The token is for this one address, so a redirect is refused rather than followed.
            (data, response) = try await session.consentedData(
                for: trigger.request(text: text), scope: .conversation, consent: processingConsent,
                allowSameOriginRedirects: false)
        } catch let error as URLError {
            // Every accepted start is another run, so one that may have arrived is never sent again.
            throw ClaudeTaskTrigger.neverSent(error) ? AgentHarnessError.transport("Claude couldn't be reached.")
                : AgentHarnessError.startUncertain
        }
        guard let http = response as? HTTPURLResponse else { throw AgentHarnessError.startUncertain }
        guard (200..<300).contains(http.statusCode) else {
            PrivacyLog.agent(.session, .endpointRefused, characters: data.count, error: .http(status: http.statusCode))
            throw AgentHarnessError.transport(ClaudeTaskTrigger.refusal(
                status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After")))
        }
        guard let started = ClaudeTaskTrigger.run(from: data) else { throw AgentHarnessError.startUncertain }
        return AgentRun(id: started.id, harness: kind, prompt: prompt, project: project,
                        status: .handedOver, startedAt: Date(), link: started.link)
    }

    func events(for run: AgentRun) -> AsyncStream<AgentEvent> {
        AsyncStream { $0.finish() }
    }

    func status(_ run: AgentRun) async throws -> AgentRunStatus { .handedOver }

    func cancel(_ run: AgentRun) async throws {
        throw AgentHarnessError.unsupported(String(localized: "Cancel"))
    }
}
