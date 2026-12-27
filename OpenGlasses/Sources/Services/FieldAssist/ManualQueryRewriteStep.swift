import Foundation

/// What came of one turn's manual-search rewrite, for the support trace (Plan NY P2). An outcome
/// and a duration: never the question, never the rewrite.
struct ManualQueryRewriteNote: Equatable, Codable {
    enum Outcome: String, Codable, CaseIterable {
        /// The rewrite passed `ManualQueryRewrite.standIn` and is searched in place of the words.
        case used
        /// The model replied, and the guard kept the words: the rewrite dropped or added a number
        /// or designation, was too long, or was the question again.
        case rejected
        /// No reply within `ManualQueryRewriteStep.timeout`; the words were searched as said.
        case timedOut = "timed-out"
        /// The call failed, or its reply held no query.
        case failed

        /// How the support report says it.
        var reportPhrase: String {
            switch self {
            case .used: return "reworded by the model and searched that way"
            case .rejected: return "the model's wording was not used; the words were searched as said"
            case .timedOut: return "the model took too long; the words were searched as said"
            case .failed: return "the model's wording failed; the words were searched as said"
            }
        }
    }

    let outcome: Outcome
    let milliseconds: Int
}

/// The pre-turn step that asks a Direct turn's own cloud model for a short manual-worded query
/// (`ManualQueryRewrite`) before the turn's system prompt is built, and holds the answer in
/// `FieldSessionService` for that turn's passage block (Plan NY P2).
///
/// **It runs only when all of these hold**, and otherwise does nothing and holds nothing:
/// - `Config.manualQueryRewriteEnabled` (on until turned off);
/// - the turn is the wearer's, not a scheduled run's (`LLMService.OffConversationScope`);
/// - the turn's model is a cloud model, and `completeStateless` would send to exactly that model
///   (`LLMService.statelessModel()`: the active model through the medical routing rule, so a
///   local-only refusal, a substitution or any reroute of this turn means no call). The request
///   goes nowhere the turn itself is not about to go;
/// - the per-turn manual search would run on this turn and the words are worth a rewrite
///   (`FieldSessionService.manualQueryRewriteWords(for:)`).
///
/// The call is bounded by `timeout`. A late reply, a failure or an empty reply means the words are
/// searched as said, and the turn never waits longer than the bound. One call per turn: a tool
/// round's rebuild and a cascade's next attempt read what is held.
///
/// Direct mode only. Gemini Live and OpenAI Realtime do not build `FieldSessionService`'s per-turn
/// passage block with a turn (their sessions read the job's context without one), so they have no
/// per-turn search to reword and this step is not wired there.
@MainActor
enum ManualQueryRewriteStep {

    /// How long the turn waits for the rewrite.
    nonisolated static let timeout: Duration = .milliseconds(2500)

    /// The step as `LLMService.sendMessage` runs it, for the model the turn resolved to.
    static func prepare(turn: String, turnModel: ModelConfig, llm: LLMService) async {
        let fieldSessions = FieldSessionService.shared
        let stateless = llm.statelessModel()
        await prepare(turn: turn, fieldSessions: fieldSessions,
                      enabled: Config.manualQueryRewriteEnabled && !LLMService.OffConversationScope.isActive,
                      asksTurnModel: asksTurnModel(turnModel: turnModel, statelessModel: stateless),
                      ask: { text, system in try await llm.completeStateless(text, system: system) })
    }

    /// Whether `completeStateless` (which sends to `statelessModel`) would reach the very model
    /// the turn is about to use, and that model is a cloud one.
    nonisolated static func asksTurnModel(turnModel: ModelConfig, statelessModel: ModelConfig?) -> Bool {
        guard let stateless = statelessModel else { return false }
        let provider = turnModel.llmProvider
        return provider != .local && provider != .appleOnDevice
            && stateless.id == turnModel.id && stateless.llmProvider == provider
            && stateless.model == turnModel.model && stateless.baseURL == turnModel.baseURL
    }

    /// The step with its decisions and its call given, for tests.
    static func prepare(turn: String, fieldSessions: FieldSessionService, enabled: Bool, asksTurnModel: Bool,
                        timeout: Duration = timeout,
                        ask: @escaping @MainActor (String, String) async throws -> String) async {
        guard enabled, asksTurnModel, let words = fieldSessions.manualQueryRewriteWords(for: turn) else {
            // Nothing from an earlier attempt of this turn may outlive a decision not to ask.
            fieldSessions.dropManualQueryRewrite()
            return
        }
        guard !fieldSessions.hasHeldManualQueryRewrite(for: words) else { return }
        // Only the technician's words (without job references) go, and only to the turn's model.
        let asked = await Self.ask(words: words, timeout: timeout, ask)
        fieldSessions.holdManualQueryRewrite(asked.standIn, for: words)
        TurnRecorder.noteManualQueryRewrite(asked.note.outcome, milliseconds: asked.note.milliseconds)
    }

    /// One rewrite asked for and judged, holding nothing and recording nothing.
    struct Asked: Equatable {
        /// The rewrite to search in place of the words: set only when the guard took it (`.used`).
        let standIn: String?
        let note: ManualQueryRewriteNote
    }

    /// The call and its reading, as the step makes them: `words` and `ManualQueryRewrite.systemPrompt`
    /// to `ask`, bounded by `timeout` (`firstOf`), the reply parsed and put to the guard
    /// (`ManualQueryRewrite.standIn`). The step holds what this returns for its turn; the
    /// developer's retrieval run (`RetrievalPhoneRun`) searches it, so both read one decision.
    static func ask(words: String, timeout: Duration = timeout,
                    _ ask: @escaping @MainActor (String, String) async throws -> String) async -> Asked {
        let started = ContinuousClock.now
        let reply = await firstOf(timeout: timeout) { try await ask(words, ManualQueryRewrite.systemPrompt) }
        let elapsed = ContinuousClock.now - started
        let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        let rewrite: String?
        let outcome: ManualQueryRewriteNote.Outcome
        switch reply {
        case .reply(let text):
            rewrite = ManualQueryRewrite.parse(text)
            if rewrite == nil {
                outcome = .failed
            } else {
                outcome = ManualQueryRewrite.standIn(turn: words, rewrite: rewrite) == nil ? .rejected : .used
            }
        case .timedOut:
            rewrite = nil
            outcome = .timedOut
        case .failed:
            rewrite = nil
            outcome = .failed
        }
        return Asked(standIn: outcome == .used ? rewrite : nil,
                     note: ManualQueryRewriteNote(outcome: outcome, milliseconds: milliseconds))
    }

    enum Reply: Equatable {
        case reply(String)
        case timedOut
        case failed
    }

    /// `work`'s reply, or `.timedOut` once `timeout` passes, whichever comes first. A late call is
    /// cancelled and its reply dropped; the caller never waits past the bound for it.
    static func firstOf(timeout: Duration, _ work: @escaping @MainActor () async throws -> String) async -> Reply {
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Reply, Never>) in
            once.continuation = continuation
            let call = Task { @MainActor in
                do { once.resume(.reply(try await work())) } catch { once.resume(.failed) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                if once.resume(.timedOut) { call.cancel() }
            }
        }
    }

    /// Resumes a continuation exactly once; later resumes are dropped.
    @MainActor
    private final class Once {
        var continuation: CheckedContinuation<Reply, Never>?

        @discardableResult
        func resume(_ reply: Reply) -> Bool {
            guard let continuation else { return false }
            self.continuation = nil
            continuation.resume(returning: reply)
            return true
        }
    }
}
