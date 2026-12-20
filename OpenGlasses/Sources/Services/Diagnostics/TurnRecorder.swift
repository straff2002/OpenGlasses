import AVFoundation
import Foundation

/// Plan CU P1 — the seam between the live turn path and `TurnLedger`.
///
/// `TurnTimeline` is pure and `TurnLedger` is a store; neither knows which turn is happening right
/// now, and the turn path has no way to tell them. The marks come from a dozen sites that cannot
/// hand an id to one another: `TextToSpeechService` is a singleton that is passed a string,
/// `GlassesDisplayService` drains a latest-wins render queue, `runToolLoop` is deliberately
/// provider-neutral. This holds the one id they all mean, so each of those sites is a single
/// statement instead of a new parameter threaded through four layers.
///
/// **Everything here is instrumentation and behaves like it.** Every entry point returns on its
/// first line when recording is off or no turn is in flight; nothing throws; nothing suspends
/// (every call site is already on the main actor); no call reads or writes state the turn path
/// depends on. A voice turn must not be able to fail *because* we were measuring it.
///
/// One turn at a time, which is what the app already enforces through `isProcessing` /
/// `TurnAdmissionPolicy`. `beginTurn()` seals whatever was still open rather than trusting every
/// exit path in `handleTranscription` to have been found.
@MainActor
enum TurnRecorder {

    /// How the live mic route is read. A named type because it is both a stored seam and a
    /// parameter of `reset(ledger:now:micRoutePorts:)`.
    typealias MicRoutePortsReader = () -> [(name: String, type: AVAudioSession.Port)]

    /// The ledger every mark lands in, and the object the Developer panel observes.
    ///
    /// A `var` for one reason: the decisions below — which utterance a turn claims, the staleness
    /// ceilings, the hand-off window — are only testable against a ledger the test owns. Production
    /// never reassigns it; `TurnLedger.shared` is this object.
    static var ledger = TurnLedger()

    /// Where wall-clock time enters the recorder. `TurnTimeline` is pure precisely so every
    /// derivation is a fixture test; this is the matching seam for the recorder's own arithmetic,
    /// which is otherwise only reachable by sleeping in a test.
    static var now: () -> Date = { Date() }

    /// The session's current input ports, as `MicRoutePolicy.resolvedRoute(from:)` wants them.
    static var micRoutePorts: MicRoutePortsReader = liveMicRoutePorts

    static let liveMicRoutePorts: MicRoutePortsReader = {
        AVAudioSession.sharedInstance().currentRoute.inputs.map { (name: $0.portName, type: $0.portType) }
    }

    /// Work the app started for itself — a scheduled agent run, notification triage, a background
    /// summarisation — rather than for the turn in flight.
    ///
    /// These traverse the very code a turn does (`LLMService.sendMessage`, `runToolLoop`), so an
    /// unguarded tag or span written from one of them lands on whichever turn happens to be open: a
    /// scheduled Groq run re-tags a live on-device turn into the Groq cohort, and a background tool
    /// loop adds its seconds to that turn's `toolSeconds` until `modelSeconds` clamps to 0.00 s and
    /// reads as "the model took no time at all". A task-local rather than a flag because the two
    /// overlap *in time* on the same actor — which task the work runs on is the only thing that
    /// tells them apart.
    @TaskLocal static var isOffTurnWork = false

    /// Run `body` as off-turn work: nothing inside it can mark, tag, or accumulate onto the turn in
    /// flight. Wrap the app's own background completions in this; the turn path never does.
    static func offTurn<T>(_ body: () async throws -> T) async rethrows -> T {
        try await $isOffTurnWork.withValue(true) { try await body() }
    }

    /// Recording is on by default: the ledger is a bounded ring buffer with no sink at all (Plan CU
    /// P1 item 5), so leaving it on costs a few hundred bytes per turn, and a panel that stays empty
    /// until someone finds a switch measures nothing. Off makes every call below return immediately.
    static var isEnabled: Bool {
        get { enabled }
        set {
            enabled = newValue
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if !newValue {
                endTurn()
                pendingSpeechEndAt = nil
                pendingHeld = nil
            }
        }
    }

    /// Backing store, so `reset(…)` can put the recorder in a known state without writing the user's
    /// real preference from a test.
    private static var enabled: Bool = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true

    private static let enabledKey = "turnLatencyRecordingEnabled"

    /// The turn currently being recorded. `nil` between turns *and* whenever recording is off,
    /// which is why the mark helpers only need to check `targetID`.
    private static var currentID: UUID?

    /// The turn a mark should land on, or `nil` when there is nothing to record: no turn in flight,
    /// or this code path is running as off-turn work.
    private static var targetID: UUID? { isOffTurnWork ? nil : currentID }

    /// Capture before an async tool dispatch, so late results cannot attach to a newer turn.
    static var toolTraceID: UUID? { isEnabled ? targetID : nil }

    /// Set once per turn so the per-token `markFirstToken()` is a boolean test after the first.
    private static var sawFirstToken = false

    /// True between the turn handing its reply to the speech engine and playback ending — see
    /// `handOffToSpeech(at:)`.
    private static var speechHandedOff = false

    /// When the mic last went quiet, waiting for the turn that will answer it.
    private static var pendingSpeechEndAt: Date?

    /// Which signal ended that speech (Plan CU P2). Kept alongside `pendingSpeechEndAt` and cleared
    /// with it, so a reason can never outlive the utterance it describes and be claimed by the next.
    private static var pendingEndOfTurnReason: EndOfTurnPolicy.Reason?
    private static var pendingHeldMidSentence = false

    /// Which recogniser transcribed the pending utterance. Kept and cleared with the speech-end
    /// stamp for the same reason the end-of-turn reason is.
    private static var pendingTranscriber: ASREngine?

    // MARK: - The support trace (2026-09-26)

    /// Where a sealed turn goes to be kept. `nil` keeps nothing beyond the in-memory ledger, which
    /// is what tests get; the app points it at `TurnTraceStore` at launch.
    static var traceSink: ((TurnTimeline) -> Void)?

    /// The conversation thread and job a turn belongs to, read when the turn seals — after the
    /// reply was saved, so it names the thread the reply is actually in. Set by the app at launch.
    static var traceContext: () -> (threadId: String?, fieldSessionId: String?) = { (nil, nil) }

    /// The same, read when the turn began. A turn that closes the job ends its conversation and
    /// the job on the way: read only at the seal, it named neither and the support report filed the
    /// job's last turn under "no saved conversation". The seal's reading wins where it has one — a
    /// turn that starts a job gains both — and the start's fills what the turn itself closed.
    private static var beganContext: (threadId: String?, fieldSessionId: String?) = (nil, nil)

    /// Caps on the trace's lists, so a runaway tool loop or a long prompt cannot grow one turn.
    static let maxPromptBlocks = 32
    static let maxManualPassages = 12
    static let maxToolCalls = 24

    /// The utterance parked by `TurnAdmissionPolicy`, and when the replay that should claim it was
    /// announced. Both halves are needed: the park time is what the turn records, while `notedAt` is
    /// what the staleness ceiling is measured against — bounding the *park* would refuse a
    /// legitimate 19 s hold for having been long, which is exactly the case `maxHoldAge` allows.
    private static var pendingHeld: (parkedAt: Date, notedAt: Date)?

    /// How long an unclaimed utterance stamp — a speech-end or a hold — stays attachable to the
    /// next turn.
    ///
    /// A stamp is set when the utterance is ready and claimed by the turn that answers it, normally
    /// within the same fraction of a second. But `handleTranscription` returns several times before
    /// any turn begins: a voice command consumed by the pre-LLM chain ("stop", "next slide") leaves
    /// a speech-end nobody claims, and a *held* utterance replayed into that same chain leaves a
    /// hold nobody claims. With no ceiling the next turn — possibly a typed one, hours later —
    /// inherits it and reports a preposterous perceived latency, or an hours-long wait with its own
    /// speech-end overwritten at the begin instant. Generous enough that no real turn is ever
    /// refused its own stamp.
    private static let stampStaleness: TimeInterval = 30

    // MARK: - The utterance, before it is a turn

    /// The mic went quiet. Recorded here rather than marked on a turn because the turn does not
    /// exist yet — `handleTranscription` may still route this utterance to the teleprompter, a
    /// launcher, or nothing at all, and only the ones that reach a backend or the speech engine
    /// become turns.
    static func noteSpeechEnd(at time: Date) {
        guard isEnabled else { return }
        pendingSpeechEndAt = time
    }

    /// A new utterance is being captured, so any unclaimed stamp belongs to something that has
    /// already been dealt with.
    ///
    /// Both stamps, not just the speech-end: a held utterance is replayed straight into
    /// `handleTranscription` and can be consumed by the pre-LLM chain exactly as a fresh one can, and
    /// the leftover hold would otherwise rewrite the next turn's speech-end at its own begin instant
    /// and report the intervening minutes as `heldSeconds`.
    static func forgetPendingUtterance() {
        pendingSpeechEndAt = nil
        pendingEndOfTurnReason = nil
        pendingHeldMidSentence = false
        pendingTranscriber = nil
        pendingHeld = nil
    }

    /// An utterance parked by `TurnAdmissionPolicy.deferToQueue` is being replayed now. The turn it
    /// starts owns both the park time and the wait.
    static func noteHeldUtterance(parkedAt time: Date) {
        guard isEnabled else { return }
        pendingHeld = (parkedAt: time, notedAt: now())
    }

    // MARK: - Turn lifecycle

    /// Start recording a turn, claiming whatever the utterance left behind.
    ///
    /// Seals any turn still open first. That is not tidiness: `handleTranscription` has half a dozen
    /// early exits and the barge-in path starts a replacement turn from inside the old one's
    /// teardown, so "the previous turn always called `endTurn()`" is an assumption that would be
    /// wrong eventually. A displaced turn seals with exactly the marks it had.
    static func beginTurn() {
        guard isEnabled else { return }
        endTurn()

        let startedAt = now()
        var timeline = TurnTimeline(micRoute: resolvedMicRoute())
        if let held = pendingHeld, startedAt.timeIntervalSince(held.notedAt) <= stampStaleness {
            timeline.mark(.held, at: held.parkedAt)
            timeline.addHoldTime(startedAt.timeIntervalSince(held.parkedAt))
            // The wearer stopped talking before the park, but this turn's own clock starts at the
            // release. Marking speech-end back at the park would charge the hold to
            // `perceivedLatency` and make every deferred utterance read as a slow backend;
            // `heldSeconds` / `waitIncludingHold` carry that wait instead.
            timeline.mark(.speechEnd, at: startedAt)
        } else if let speechEnd = pendingSpeechEndAt,
                  startedAt.timeIntervalSince(speechEnd) <= stampStaleness {
            timeline.mark(.speechEnd, at: speechEnd)
            // Only on this branch: a held utterance's speech-end is deliberately re-stamped at the
            // release above, so the reason that ended speech no longer describes the mark it would
            // sit beside. A held turn reports no endpointing reason rather than a misleading one.
            timeline.endOfTurnReason = pendingEndOfTurnReason
            timeline.heldMidSentence = pendingHeldMidSentence
            timeline.transcriber = pendingTranscriber
        }

        pendingHeld = nil
        pendingSpeechEndAt = nil
        pendingEndOfTurnReason = nil
        pendingHeldMidSentence = false
        pendingTranscriber = nil
        sawFirstToken = false
        speechHandedOff = false
        beganContext = traceContext()
        currentID = ledger.start(timeline)
    }

    /// Seal the current turn. Idempotent, so it can sit in a `finish` stage that also runs on the
    /// error and cancellation paths.
    static func endTurn() {
        guard let id = currentID else { return }
        let context = traceContext()
        let began = beganContext
        beganContext = (nil, nil)
        ledger.update(id) {
            $0.threadId = context.threadId ?? began.threadId
            $0.fieldSessionId = context.fieldSessionId ?? began.fieldSessionId
        }
        currentID = nil
        sawFirstToken = false
        speechHandedOff = false
        ledger.seal(id)
        if let traceSink, let sealed = ledger.turn(id) { traceSink(sealed) }
    }

    /// Seal a turn that failed before it reached a backend, handing its utterance back so the thing
    /// about to answer the same words can claim it.
    ///
    /// The tier-0 direct-tool path is the case this exists for: on a tool error it falls straight
    /// through to the normal LLM path, which begins a turn of its own. Without this the failed
    /// attempt never seals at all (its caller clears `isProcessing` first, and the seal is gated
    /// behind that flag) and, worse, the replacement finds the stamps already spent — so
    /// `perceivedLatency` comes out nil on precisely the slowest turns the app has, a failed tool
    /// call *plus* a full LLM round trip. Dropping those biases the headline aggregate fast, which
    /// is the mirror image of the bias tier-0 recording was added to prevent.
    static func abandonTurnReleasingUtterance() {
        noteAbandoned()
        if let id = currentID, let timeline = ledger.turn(id) {
            pendingSpeechEndAt = timeline.speechEndAt
            if let heldAt = timeline.heldAt {
                pendingHeld = (parkedAt: heldAt, notedAt: now())
            }
        }
        endTurn()
    }

    // MARK: - Marks

    static func mark(_ stage: TurnTimeline.Stage, at time: Date? = nil) {
        guard let id = targetID else { return }
        ledger.mark(id, stage, at: time ?? now())
    }

    /// Record the turn's first streamed token.
    ///
    /// Separate from `mark(.firstToken)` because this one is called on every delta of a fast stream,
    /// and the timeline's own first-wins check sits behind a dictionary lookup and a struct copy.
    /// The local flag makes every token after the first a single boolean test.
    static func markFirstToken() {
        guard !sawFirstToken, targetID != nil else { return }
        sawFirstToken = true
        mark(.firstToken)
    }

    // MARK: - Tags and accumulated spans

    /// Apply an arbitrary mutation to the current turn — the escape hatch for anything
    /// `TurnTimeline`'s own mutating API already expresses.
    static func update(_ mutate: (inout TurnTimeline) -> Void) {
        guard let id = targetID else { return }
        ledger.update(id, mutate)
    }

    /// Which pipeline and which model are about to serve this turn.
    ///
    /// Read at dispatch, never afterwards: `sendMessageCascading` restores the pre-turn active model
    /// in a `defer` before it returns, so anything that asks *after* the turn names the model that
    /// did not answer. Tags are last-wins, so a cascade's final attempt is the one that sticks —
    /// which is also why `update`'s off-turn gate matters here more than anywhere else: this is the
    /// cohort key, and a background completion re-tagging it files the turn under a backend that
    /// never served it.
    ///
    /// The credential kind and the tool counts describe one request to one provider, and only
    /// some provider paths record them. They are cleared here so a cascade that hops to a path
    /// which does not cannot leave the previous attempt's values on the turn.
    static func noteBackend(_ backend: TurnBackend, model: String?) {
        update {
            $0.backend = backend
            $0.model = model
            $0.credential = nil
            $0.toolsSent = nil
            $0.attemptStartedAt = now()
        }
    }

    static let maxEarlierAttempts = 4

    /// The cascade gave up on the attempt `noteBackend` last recorded and is moving to another
    /// model. The attempt is kept with its failure class, the error's category and how long it
    /// ran, so the trace shows the wait the wearer sat through rather than only the model that
    /// answered after it.
    static func noteAttemptAbandoned(failure: String, error: SafeErrorSummary?) {
        let abandonedAt = now()
        update {
            guard $0.backend != nil || $0.model != nil,
                  $0.earlierAttempts.count < maxEarlierAttempts else { return }
            $0.earlierAttempts.append(.init(
                backend: $0.backend?.label,
                model: $0.model.map(TurnTrace.modelName),
                failure: failure,
                error: error?.description,
                seconds: $0.attemptStartedAt.map { max(0, abandonedAt.timeIntervalSince($0)) }))
            $0.attemptStartedAt = nil
        }
    }

    /// Which kind of credential this attempt is sent with (Plan IE P0). The kind, never the value.
    static func noteCredential(_ kind: AnthropicAuth.CredentialKind) {
        update { $0.credential = kind }
    }

    /// How many tool definitions this attempt's request carries, and how many came from MCP
    /// servers (Plan IE P0). Counts only, never a name.
    static func noteToolsSent(count: Int, fromMCP: Int) {
        update { $0.toolsSent = .init(count: count, fromMCP: fromMCP) }
    }

    /// Which signal ended the wearer's speech (Plan CU P2). Recorded against the *pending*
    /// utterance rather than the turn, because the endpointer decides before `beginTurn()` runs —
    /// the same reason `noteSpeechEnd` works that way.
    static func noteEndOfTurnReason(_ reason: EndOfTurnPolicy.Reason, heldMidSentence: Bool = false) {
        pendingEndOfTurnReason = reason
        pendingHeldMidSentence = heldMidSentence
    }

    /// Which recogniser transcribed the pending utterance. Pending for the same reason the
    /// end-of-turn reason is: the transcript exists before the turn does.
    static func noteTranscriber(_ engine: ASREngine) {
        guard isEnabled else { return }
        pendingTranscriber = engine
    }

    /// A camera frame or photo is going to the model with this turn.
    static func noteImageSent() {
        update { $0.imageSent = true }
    }

    /// The words going to the model are the app's own prompt, not the wearer's.
    static func noteAppPrompt() {
        update { $0.appPrompt = true }
    }

    /// The effective reasoning setting of the request that served this turn (Plan GB P0). A token
    /// from `ReasoningPolicy.Resolution.token`, never text. Last-wins across a cascade.
    static func noteReasoning(_ token: String) {
        update { $0.reasoning = token }
    }

    /// The OpenAI endpoint that served this turn (Plan GC): `responses` or `chatCompletions`, from
    /// `OpenAIRouteSelector.Selection.token`, never text. Last-wins across a cascade and across the
    /// Responses → Chat Completions fallback.
    static func noteRoute(_ token: String) {
        update { $0.route = token }
    }

    /// Plan LA: the quiet-ending verdict (`QuietTurnVerdict.traceToken`), never text.
    static func noteQuietVerdict(_ token: String) {
        update { $0.quietVerdict = token }
    }

    /// The system prompt this turn is sending, block by block. Last-wins: a cascade that rebuilds
    /// the prompt for the next model replaces the list rather than doubling it.
    static func notePromptBlocks(_ blocks: [TurnTimeline.PromptBlock]) {
        update { $0.promptBlocks = Array(blocks.prefix(maxPromptBlocks)) }
    }

    /// The manual passages retrieved for this turn, by citation, or the gate's refusal.
    static func noteManualPassages(_ citations: [String], refused: Bool) {
        update {
            $0.manualPassages = Array(citations.prefix(maxManualPassages))
            $0.manualRefused = refused
        }
    }

    /// Plan NY P2: what came of the manual-search rewrite this turn asked its model for, and how
    /// long the call took. Last-wins: a cascade attempt that asks again replaces it.
    static func noteManualQueryRewrite(_ outcome: ManualQueryRewriteNote.Outcome, milliseconds: Int) {
        update { $0.manualQueryRewrite = .init(outcome: outcome, milliseconds: milliseconds) }
    }

    /// One tool call and the class of its result.
    static func noteToolCall(name: String, outcome: String) {
        update {
            guard $0.toolCalls.count < maxToolCalls else { return }
            $0.toolCalls.append(.init(name: name, outcome: outcome))
        }
    }

    /// Model tool dispatch, including the explicitly supported web-search evidence and, for the
    /// Field Assist tools `ToolReportPolicy` names, their arguments and returned text (Plan NI).
    /// Other tools remain names/outcomes only. `report` is what the tool recorded for this call
    /// with `ToolReportText`. The caller captures `turnID` before it awaits the tool.
    static func noteToolResult(name: String, outcome: String, query: String?, result: String,
                               arguments: [String: Any] = [:], report: ToolReportText.Entry? = nil,
                               turnID: UUID?, secrets: () -> [String] = { Config.knownSecretValues }) {
        guard let turnID, turnID == toolTraceID else { return }
        update {
            guard $0.toolCalls.count < maxToolCalls else { return }
            var note = TurnTimeline.ToolNote(name: name, outcome: outcome)
            // A refused search went nowhere: the line says so, and there is no search to record
            // (Plan KE).
            if name == "web_search", outcome != "refused", let query {
                note.search = .init(query: query, result: result,
                                    remainingResultCharacters: TurnTimeline.SearchEvidence.turnResultLimit
                                        - returnedCharacters($0.toolCalls),
                                    secrets: secrets())
            } else if ToolReportPolicy.keepsEvidence(name) {
                note.detail = .init(arguments: ToolReportPolicy.arguments(of: name, in: arguments),
                                    returned: ToolReportPolicy.returned(tool: name, outcome: outcome,
                                                                        result: result, report: report),
                                    remainingResultCharacters: TurnTimeline.SearchEvidence.turnResultLimit
                                        - returnedCharacters($0.toolCalls),
                                    secrets: secrets())
            }
            $0.toolCalls.append(note)
        }
    }

    /// The returned text a turn's notes already keep — searches and Field Assist tools share one
    /// budget (Plan NI D2).
    private static func returnedCharacters(_ notes: [TurnTimeline.ToolNote]) -> Int {
        notes.reduce(0) { $0 + ($1.search?.result.count ?? 0) + ($1.detail?.returned.count ?? 0) }
    }

    /// Plan KZ §9: a search the provider ran itself. Recorded as a `web_search` note with outcome
    /// `provider`: the queries, and — since a provider's results are not returned to the app — the
    /// cited pages and snippets in place of the returned text, masked and bounded exactly like our
    /// own tool's.
    static func noteProviderSearch(provider: String, evidence: ProviderSearchEvidence, turnID: UUID?,
                                   secrets: () -> [String] = { Config.knownSecretValues }) {
        guard let turnID, turnID == toolTraceID else { return }
        update {
            guard $0.toolCalls.count < maxToolCalls else { return }
            var note = TurnTimeline.ToolNote(name: "web_search", outcome: "provider")
            let used = returnedCharacters($0.toolCalls)
            note.search = .init(query: evidence.queries.joined(separator: " | "),
                                result: "provider: \(provider)\n" + evidence.traceText,
                                remainingResultCharacters: TurnTimeline.SearchEvidence.turnResultLimit - used,
                                secrets: secrets())
            $0.toolCalls.append(note)
        }
    }

    /// Plan KZ §4: the provider refused the request because of its own search, and the turn was
    /// retried with our tool. The class of the refusal only.
    static func noteProviderSearchRefused(provider: String, kind: ProviderSearchRefusal.Kind, turnID: UUID?) {
        guard let turnID, turnID == toolTraceID else { return }
        update {
            guard $0.toolCalls.count < maxToolCalls else { return }
            $0.toolCalls.append(.init(name: "web_search", outcome: "provider refused (\(kind.rawValue))"))
        }
    }

    /// The turn failed with `error`. Only its category is kept, never its description — and, when
    /// a provider refused the request, what that refusal classified as (Plan IE P0).
    static func noteFailure(_ error: Error) {
        update {
            $0.failure = SafeErrorSummary(error)
            if case LLMError.apiError(_, _, _, let rejection) = error { $0.rejection = rejection }
            if let nothing = error as? PerMinuteFit.NothingFits { $0.overAllowanceLimit = nothing.limit }
        }
    }

    /// Seconds spent waiting on a frame from the glasses, timed from `start`.
    static func addFrameGrabTime(since start: Date) {
        update { $0.addFrameGrabTime(now().timeIntervalSince(start)) }
    }

    /// One tool round trip, timed from `start`.
    static func addToolTime(since start: Date) {
        update { $0.addToolTime(now().timeIntervalSince(start)) }
    }

    /// App-side work that blocks the backend leg — a cold location fix —
    /// timed from `start`. See `TurnTimeline.nonModelSeconds` for why it is held apart.
    static func addNonModelTime(since start: Date) {
        update { $0.addNonModelTime(now().timeIntervalSince(start)) }
    }

    /// One generation pass as the backend reported it — the only pair `tokensPerSecond` accepts.
    static func addGeneration(tokens: Int, seconds: TimeInterval) {
        update { $0.addGeneration(tokens: tokens, seconds: seconds) }
    }

    /// The turn never delivered: a backend error, a cancellation, a supersession.
    static func noteAbandoned() {
        update { $0.abandoned = true }
    }

    /// The wearer barged in over playback.
    static func noteInterrupted() {
        update { $0.interrupted = true }
    }

    // MARK: - Speech hand-off
    //
    // The speech marks cannot simply hang off `TextToSpeechService.speak`, because a turn speaks
    // more than its reply: `narrateModelSwitch` says "switching to Groq" while the model is still
    // generating, and that utterance would claim `firstAudio` — the exact mark the headline metric
    // ends at, and the one every stage before it is measured against. So the turn path opens a
    // window when it hands *the reply* to the engine, and the TTS and HUD marks below only land
    // while that window is open.

    /// The turn's reply is going to the speech engine now.
    static func handOffToSpeech(at time: Date? = nil) {
        guard targetID != nil else { return }
        speechHandedOff = true
        mark(.ttsRequested, at: time)
    }

    /// Which engine of the ElevenLabs → Kokoro → iOS chain actually spoke. Not the configured
    /// preference: any engine in the chain can fall through to the next at runtime (no network, no
    /// quota, no model), and a cloud round trip and an on-device synthesis are not comparable
    /// numbers.
    static func noteSpeechEngine(_ engine: TTSEngine) {
        guard speechHandedOff else { return }
        update { $0.ttsEngine = engine }
    }

    /// Audio started reaching the wearer — where `perceivedLatency` ends.
    static func markPlaybackStart(at time: Date) {
        guard speechHandedOff else { return }
        mark(.firstAudio, at: time)
    }

    /// Playback finished.
    ///
    /// Does *not* close the hand-off window — `beginTurn`/`endTurn` do that. The HUD mirror is
    /// enqueued at the top of `speak` but rendered by a queue that can be slower than the audio it
    /// accompanies, and closing here would drop the lens mark on exactly the slow link that made it
    /// worth measuring. Every mark inside the window is first-wins, so leaving it open until the
    /// turn ends costs nothing.
    static func markPlaybackEnd(at time: Date) {
        guard speechHandedOff else { return }
        mark(.spokeDone, at: time)
    }

    /// The reply reached the lens. Marked where content actually reaches the display backend, not
    /// where it was requested — the render queue is latest-wins, so a requested frame can be
    /// superseded and never rendered at all.
    static func markHUDRendered(at time: Date) {
        guard speechHandedOff else { return }
        mark(.hudRendered, at: time)
    }

    // MARK: - Internals

    /// Which mic route this turn is actually being captured on.
    ///
    /// Not `Config.micRoute`: that is a preference, and `WakeWordService.preferConfiguredMicIfAvailable`
    /// leaves capture on the phone whenever the preferred port is absent — glasses flat, asleep, or
    /// out of range — and says so in the log. Tagging those turns `.glasses` would put 8 kHz HFP
    /// samples and 48 kHz phone-mic ones in one cohort and report a median describing neither, which
    /// is the pooling `TurnTimeline.Cohort` exists to make impossible. The session's live input is
    /// the observation; the preference is the fallback only when there is no input port to read.
    private static func resolvedMicRoute() -> MicRoute? {
        MicRoutePolicy.resolvedRoute(from: micRoutePorts()) ?? Config.micRoute
    }

    /// Point the recorder at a ledger, clock, and route the caller controls, and drop every scrap of
    /// per-turn state. Tests only.
    ///
    /// The recorder's own decisions are the half of Plan CU P1 that determines whether the pure
    /// core's invariants mean anything in production — which utterance a turn claims, the staleness
    /// ceilings, the hand-off window that stops a model-switch notice claiming `firstAudio`. None of
    /// them is reachable without a way to start from a known state, and every one of them can be
    /// mutated away with the whole suite still green if it is not pinned.
    /// Each argument is optional rather than defaulted to the production value because a default
    /// argument is evaluated outside the main actor, and both of those values are isolated to it.
    static func reset(ledger: TurnLedger? = nil,
                      now: (() -> Date)? = nil,
                      micRoutePorts: MicRoutePortsReader? = nil) {
        self.ledger = ledger ?? TurnLedger()
        self.now = now ?? { Date() }
        self.micRoutePorts = micRoutePorts ?? liveMicRoutePorts
        enabled = true
        currentID = nil
        sawFirstToken = false
        speechHandedOff = false
        pendingSpeechEndAt = nil
        pendingEndOfTurnReason = nil
        pendingHeldMidSentence = false
        pendingTranscriber = nil
        pendingHeld = nil
        traceSink = nil
        traceContext = { (nil, nil) }
        beganContext = (nil, nil)
    }
}

extension TurnLedger {
    /// The app's one ledger, under the name a view reaches for. Same object as
    /// `TurnRecorder.ledger` — the recorder owns it, because a ledger with no recorder writing to
    /// it is an empty panel.
    static var shared: TurnLedger { TurnRecorder.ledger }
}
