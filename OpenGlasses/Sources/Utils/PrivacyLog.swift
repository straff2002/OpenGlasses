import Foundation
import CryptoKit
import os

/// Structured, metadata-only logging for production builds.
///
/// A device log is readable by anything with the device in hand, survives into sysdiagnose
/// bundles, and is the one place in the app where content escapes every other control we built —
/// the vault encryption, the egress screen, the privacy filter. So the rule here is not "redact
/// carefully": there is **no production method that accepts an arbitrary `String` message**.
/// Callers pass a fixed event name, counts, durations, outcome enums, and identifiers they have
/// explicitly wrapped in `PrivateIdentifier` (which hashes them). A transcript, a tool argument,
/// a QR payload, a URL with a query, or a `localizedDescription` has no parameter to arrive in.
///
/// The classification this implements:
///
/// | Class | Treatment here |
/// |---|---|
/// | Public operation | event name, counts, durations, `Bool` outcomes — persisted |
/// | Private identifier | `PrivateIdentifier` — one-way fingerprint only |
/// | User content | no parameter accepts it |
/// | Secret | no parameter accepts it |
/// | Regulated/sensitive | counts and operation classes only |
///
/// Errors inherit the classification of the request that produced them, so error paths take a
/// `SafeErrorSummary` rather than an `Error`: see that type for why `localizedDescription` is
/// never read.
enum PrivacyLog {

    // MARK: - Categories

    /// Fixed subsystem categories. Adding one is a deliberate act — a category is how a reader
    /// (and a future diagnostics export) filters, so an open-ended set defeats the point.
    enum Category: String, Codable {
        /// Tool dispatch: which tool, how long, what verdict.
        case tools
        /// Live model sessions (Gemini Live, OpenAI Realtime): state, counts, timing.
        case realtime
        /// Camera-derived capture: QR, frames.
        case capture
        /// Home/automation control. Entities and commands are regulated — counts only.
        case home
        /// App lifecycle and inbound links.
        case lifecycle
        /// Sign-in and credential refresh. Never a token, never a callback URL.
        case auth
        /// Transport-level request failures, below the operation that asked for them.
        case network
        /// The agent gateway link: endpoint selection, socket lifecycle, pairing, protocol calls.
        case gateway
        /// Model Context Protocol — both the client we run and the local server we expose.
        case mcp
        /// Outbound media links: viewer broadcast, expert bridge, their signalling.
        case stream
        /// Wake word, recognition, transcription, captions, translation, speech synthesis.
        case speech
        /// The audio graph beneath all of it: sessions, routes, engines, interruptions.
        case audio
        /// Model turns — cloud and on-device — their lifecycle, cost and failures.
        case model
        /// Stored conversation history and its encryption.
        case conversation
        /// What the cameras were asked to see: OCR, scene narration, faces, sign language.
        /// Everything recognised here is regulated or user content — this category carries
        /// counts and outcomes only.
        case vision
        /// Clinical operations: protected storage, the audit trail's own faults, exports.
        /// A clinical value, a medication, a condition or an export's contents never appear.
        case medical
        /// Where the wearer is. Coordinates, place names and region identifiers have no
        /// parameter anywhere in this category.
        case location
        /// Local persistence: what a store did, how much of it, and how a damaged blob was
        /// salvaged. Never a record, a key, a value, or a file's name.
        case store
        /// Data crossing the app's boundary: import, export, share, and the drain that hands the
        /// offline queue to the network. Manifest counts and format classes only.
        case transfer
        /// The glasses link and the app's other surfaces — the watch, the car, the lock screen,
        /// the in-lens HUD, the Now Playing slot. Link states and surface lifecycle; never a
        /// device id in the clear, never the content a surface was asked to show.
        case device
        /// Work the app schedules and delivers on the wearer's behalf: the task scheduler, the
        /// notification queue that speaks its results, the agent's own session plumbing. Task
        /// titles and notification bodies are the wearer's day — kind, count and outcome only.
        case agent
        /// Purchases and entitlements. Product ids are this app's own published catalog; nothing
        /// about the buyer, the receipt, or the payment ever appears.
        case commerce
    }

    // MARK: - Sink

    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.openglasses.app"

    private static let loggers: [Category: Logger] = {
        var made: [Category: Logger] = [:]
        for category in [Category.tools, .realtime, .capture, .home, .lifecycle, .auth, .network,
                         .gateway, .mcp, .stream, .speech, .audio, .model, .conversation,
                         .vision, .medical, .location, .store, .transfer,
                         .device, .agent, .commerce] {
            made[category] = Logger(subsystem: subsystem, category: category.rawValue)
        }
        return made
    }()

    /// The one place an event reaches the OS. Everything above it is pure and testable; the
    /// encoded line is marked `.public` because, by construction, nothing private got into it.
    @discardableResult
    static func emit(_ event: PrivacyEvent) -> PrivacyEvent {
        let line = PrivacyEventEncoder.encode(event)
        loggers[event.category]?.log("\(line, privacy: .public)")
        for tap in currentTaps() { tap(event, line) }
        return event
    }

    // MARK: - Taps
    //
    // A second reader of the same encoded line. This exists for two callers and takes no new
    // risk from either: the in-memory diagnostics ring the wearer can export, and the canary
    // fixtures that drive a subsystem and assert nothing recognisable came out the other end.
    //
    // The tap is handed the event *and the exact string the OS received* — not the raw
    // arguments a call site passed — so a tap cannot see anything the log does not already
    // contain, and an export built from taps can never be broader than the log itself.

    /// Handle for removing a tap. Opaque so a caller cannot forge or enumerate one.
    struct TapToken: Hashable {
        fileprivate let id: UUID
    }

    private static let tapLock = NSLock()
    private nonisolated(unsafe) static var taps: [UUID: (PrivacyEvent, String) -> Void] = [:]
    /// Rebuilt on add/remove so the emit path copies a reference rather than rebuilding an array
    /// on every event — this runs on the camera and audio paths.
    private nonisolated(unsafe) static var tapList: [(PrivacyEvent, String) -> Void] = []

    /// Observe every event from now on. Returns the token that stops it again.
    static func addTap(_ tap: @escaping (PrivacyEvent, String) -> Void) -> TapToken {
        let token = TapToken(id: UUID())
        tapLock.lock()
        taps[token.id] = tap
        tapList = Array(taps.values)
        tapLock.unlock()
        return token
    }

    static func removeTap(_ token: TapToken) {
        tapLock.lock()
        taps.removeValue(forKey: token.id)
        tapList = Array(taps.values)
        tapLock.unlock()
    }

    /// Snapshot under the lock, call outside it: a tap that logs (the ring does not, but a test
    /// sink might) would otherwise re-enter `emit` while the lock is held.
    private static func currentTaps() -> [(PrivacyEvent, String) -> Void] {
        tapLock.lock()
        defer { tapLock.unlock() }
        return tapList
    }

    // MARK: - Debug-only content escape hatch
    //
    // Deliberately gated behind BOTH `DEBUG` and a compilation condition that is defined in no
    // build configuration in this repo (`project.base.yml` / `project.tests.yml`). Turning it on
    // is a local, uncommitted edit; a test asserts the flag never appears in a checked-in spec.
    // The prefix is conspicuous so a line that escapes into a shared log is obvious on sight.
    #if DEBUG && ENABLE_CONTENT_LOGGING
    static func debugContent(_ category: Category, _ name: PrivacyEvent.Name,
                             _ content: @autoclosure () -> String) {
        loggers[category]?.debug(
            "⚠️ CONTENT-LOG (debug only) \(name.rawValue, privacy: .public): \(content(), privacy: .private)")
    }
    #endif

    // MARK: - Tools

    /// Outcome classes mirror `ToolExecutionOutcome`'s cases without their reason strings — the
    /// reason is the tool's own text, i.e. user content.
    enum ToolOutcome: String {
        case completed, rejected, failedBeforeExecution, outcomeUnknown
    }

    @discardableResult
    static func toolCallReceived(name: String, invocation: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolCallReceived, [
            .init(.tool, .token(PrivacyToken(name))),
            .init(.invocation, .identifier(PrivateIdentifier(invocation))),
        ]))
    }

    @discardableResult
    static func toolCallRefused(name: String, invocation: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolCallRefused, [
            .init(.tool, .token(PrivacyToken(name))),
            .init(.invocation, .identifier(PrivateIdentifier(invocation))),
        ]))
    }

    @discardableResult
    static func toolCallAcked(name: String, invocation: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolCallAcked, [
            .init(.tool, .token(PrivacyToken(name))),
            .init(.invocation, .identifier(PrivateIdentifier(invocation))),
        ]))
    }

    @discardableResult
    static func toolCallCancelled(invocation: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolCallCancelled, [
            .init(.invocation, .identifier(PrivateIdentifier(invocation))),
        ]))
    }

    @discardableResult
    static func toolCallCompleted(name: String, invocation: String,
                                  outcome: ToolOutcome, durationMs: Int) -> PrivacyEvent {
        return emit(.init(.tools, .toolCallCompleted, [
            .init(.tool, .token(PrivacyToken(name))),
            .init(.invocation, .identifier(PrivateIdentifier(invocation))),
            .init(.outcome, .token(PrivacyToken(outcome.rawValue))),
            .init(.duration, .milliseconds(durationMs)),
        ]))
    }

    /// Why a tool did not run, decided before anything executed.
    ///
    /// The reason strings behind these verdicts are not kept. The safety supervisor's reason, the
    /// confirmation prompt and the egress screen's explanation are each built from the tool's own
    /// arguments — "send 'meet at 8' to Dr Alvarez?" — so quoting one would log the argument the
    /// gate exists to hold back.
    enum ToolGateVerdict: String {
        case blockedBySafety, heldForReengagement, noConfirmationCoordinator
        case confirmationRequired, declinedByUser, egressWithheld, alreadyJournaled
        case operationJournalUnavailable
        /// The wearer withdrew consent for the asking source, so nothing was even asked.
        case consentWithdrawn
        /// Another approval was already on screen, so this one was not asked about.
        case approvalBusy
        /// An approval existed but was not bound to this call — replayed, expired, or given for
        /// different arguments, a different tool or a different server. The refusal class itself
        /// goes to the authorization ring; this is the dispatch-side counterpart.
        case approvalNotBound
        /// A vault-only job sealed this tool (Plan KE).
        case vaultOnlySealed
        /// A turn that asked for nobody tried to page an expert (Plan KE).
        case expertNotRequested
        /// A plan step ran on the grant the wearer's one yes to the plan issued for it (Plan LP).
        case planApprovalSpent
        /// A call ran under something the wearer chose to always allow.
        case standingApprovalUsed
        /// An outbound call copied a span of the wearer's private data on a turn that read outside
        /// content, so the wearer is asked first (Plan LT §2). The span itself is never logged.
        case privateSpanCopied
        /// A memory-like tool was refused because the conversation is private (Plan LU §4).
        case privateConversation
    }

    @discardableResult
    static func toolGate(_ verdict: ToolGateVerdict, tool: String,
                         detail: PrivacyToken? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.verdict, .token(PrivacyToken(verdict.rawValue))),
            .init(.tool, .token(PrivacyToken(tool))),
        ]
        if let detail { fields.append(.init(.detail, .token(detail))) }
        return emit(.init(.tools, .toolGate, fields))
    }

    /// One refusal, as recorded in the authorization ring.
    ///
    /// The verdict is `ToolAuthorizationPolicy`'s own fixed vocabulary and the invocation arrives
    /// already fingerprinted, so this is the one tool event whose fields are all pre-classified by
    /// the caller — it still goes through the vocabulary filter.
    @discardableResult
    static func toolAuthorizationRefused(verdict: String, tool: String, origin: String,
                                         depth: Int, invocation: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolAuthorizationRefused, [
            .init(.verdict, .token(PrivacyToken(verdict))),
            .init(.tool, .token(PrivacyToken(tool))),
            .init(.source, .token(PrivacyToken(origin))),
            .init(.count, .count(depth)),
            .init(.invocation, .token(PrivacyToken(invocation))),
        ]))
    }

    /// Which executor took the call. Tool names are the app's own fixed vocabulary.
    enum ToolRoute: String { case native, mcp, gateway }

    @discardableResult
    static func toolDispatch(_ route: ToolRoute, tool: String) -> PrivacyEvent {
        return emit(.init(.tools, .toolDispatch, [
            .init(.route, .token(PrivacyToken(route.rawValue))),
            .init(.tool, .token(PrivacyToken(tool))),
        ]))
    }

    /// What happened to a dispatched call. `characters` is how much the tool returned; the return
    /// value itself is the tool's answer about the wearer's world and has no parameter here.
    enum ToolRunEvent: String {
        case succeeded, failed, outcomeUnknown
        case stillRunning, lateCompletion, resolvedLate, reconciled
        /// A relative time the wearer said ("in 15 minutes") replaced the model's value for a timer
        /// or reminder. `detail` is how far apart they were (`RelativeTimeGuard.Disagreement`);
        /// neither value, nor the utterance, has a parameter.
        case relativeTimeOverridden
    }

    @discardableResult
    static func toolRun(_ event: ToolRunEvent, tool: String? = nil, seconds: Double? = nil,
                        count: Int? = nil, characters: Int? = nil,
                        detail: PrivacyToken? = nil,
                        error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let tool { fields.append(.init(.tool, .token(PrivacyToken(tool)))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.tools, .toolRun, fields))
    }

    /// A web search ran. The query is the wearer's question — the most sensitive string a search
    /// tool ever holds, and the one thing a search log is always tempted to include — so the
    /// provider, the verdict and the size of the answer are all that survive.
    enum SearchProvider: String { case perplexity, tavily, brave, searxng, duckDuckGo }

    @discardableResult
    static func webSearch(_ provider: SearchProvider, succeeded: Bool, status: Int? = nil,
                          results: Int? = nil, error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.success, .flag(succeeded)),
        ]
        if let status { fields.append(.init(.status, .count(status))) }
        if let results { fields.append(.init(.count, .count(results))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.tools, .webSearch, fields))
    }

    // MARK: - Realtime sessions

    enum RealtimeProvider: String { case openai, gemini, qwen, doubao, compatible }

    /// State transitions and protocol milestones. No case carries model or user text.
    ///
    /// The session-manager half of this vocabulary (camera, audio mode, tool pausing) describes a
    /// live session's *plumbing*. The system instruction is the one thing here that could carry
    /// content — it embeds the wearer's location, personas and memory context — so it appears only
    /// as `characters`.
    enum RealtimeSessionEvent: String {
        case sessionCreated, sessionConfigured, sessionUpdateSent, sessionStopped
        case userInterrupted, intentionalDisconnect, reconnected
        case modelSubstituted, unhandledEvent
        case cameraStarted, firstCameraFrame, frameForwarded, frameDropped, framePolled
        case framePollingStarted, lateCameraRetried, visionReconfigured
        case systemInstructionBuilt, gatewayToolOmitted
        case audioModeSelected, audioModeUnchanged, audioModeSwitched, audioModeSwitchFailed
        case audioRestartFailed, toolExecutionPaused, toolExecutionResumed
        case postConnectState
        /// Plan HY P1: the idle warning was given; the session ended for want of the wearer.
        /// `count` on `idleEnded` is the configured limit in minutes.
        case idleWarned, idleEnded
        /// The goodbye finished; the session is stopping because the wearer said so.
        case saidGoodbye
        /// Plan NH: the daily allowance's one warning was said; the session closed at zero.
        case allowanceWarned, allowanceEnded
        /// A spoken interpreter session started, or was refused; `detail` on the refusal is why.
        case interpreterStarted, interpreterRefused
        /// The wearer's words kept arriving after the provider said the turn was complete, and were
        /// filed with that turn (`LateInputAttribution`). `count` is the fragments, `characters`
        /// their length; the words themselves are never logged.
        case lateInputAttributed
    }

    enum UtteranceDirection: String { case input, output }
    enum RealtimeMediaKind: String { case streamedFrame, sharpFrame }
    enum RealtimeSendKind: String { case text, image, frame }
    enum RealtimeSkipReason: String { case notReady, encodingFailed }
    enum RealtimeErrorPhase: String { case send, receive, fatal, recoverable }

    @discardableResult
    static func realtimeSession(_ provider: RealtimeProvider, _ event: RealtimeSessionEvent,
                                detail: PrivacyToken? = nil, state: PrivacyToken? = nil,
                                count: Int? = nil, total: Int? = nil, characters: Int? = nil,
                                success: Bool? = nil,
                                error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let state { fields.append(.init(.state, .token(state))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.realtime, .realtimeSession, fields))
    }

    /// One utterance crossed the wire. The text itself never does — only how much of it there was,
    /// which is what a latency or truncation investigation actually needs.
    @discardableResult
    static func realtimeUtterance(_ provider: RealtimeProvider,
                                  direction: UtteranceDirection, characters: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeUtterance, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.direction, .token(PrivacyToken(direction.rawValue))),
            .init(.characters, .count(characters)),
        ]))
    }

    @discardableResult
    static func realtimeMedia(_ provider: RealtimeProvider, kind: RealtimeMediaKind,
                              kilobytes: Int, sequence: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.kind, .token(PrivacyToken(kind.rawValue))),
            .init(.kilobytes, .count(kilobytes)),
        ]
        if let sequence { fields.append(.init(.sequence, .count(sequence))) }
        return emit(.init(.realtime, .realtimeMedia, fields))
    }

    @discardableResult
    static func realtimeSendSkipped(_ provider: RealtimeProvider, kind: RealtimeSendKind,
                                    reason: RealtimeSkipReason, state: PrivacyToken? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.kind, .token(PrivacyToken(kind.rawValue))),
            .init(.reason, .token(PrivacyToken(reason.rawValue))),
        ]
        if let state { fields.append(.init(.state, .token(state))) }
        return emit(.init(.realtime, .realtimeSendSkipped, fields))
    }

    @discardableResult
    static func realtimeTruncated(_ provider: RealtimeProvider, item: String, playedMs: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeTruncated, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.item, .identifier(PrivateIdentifier(item))),
            .init(.duration, .milliseconds(playedMs)),
        ]))
    }

    @discardableResult
    static func realtimeReconnectScheduled(_ provider: RealtimeProvider,
                                           attempt: Int, of maxAttempts: Int, delaySeconds: Double) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeReconnectScheduled, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.attempt, .count(attempt)),
            .init(.ofAttempts, .count(maxAttempts)),
            .init(.delay, .seconds(delaySeconds)),
        ]))
    }

    /// The reconnect reason is deliberately absent: every caller derives it from an error's
    /// `localizedDescription`, which is user-content class.
    @discardableResult
    static func realtimeReconnectExhausted(_ provider: RealtimeProvider, attempts: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeReconnectExhausted, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.attempt, .count(attempts)),
        ]))
    }

    @discardableResult
    static func realtimeGoAway(_ provider: RealtimeProvider, secondsRemaining: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeGoAway, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.remaining, .count(secondsRemaining)),
        ]))
    }

    @discardableResult
    static func realtimeToolCall(_ provider: RealtimeProvider, functions: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeToolCall, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.count, .count(functions)),
        ]))
    }

    /// Call ids are private identifiers and there can be many, so the count is what is kept.
    @discardableResult
    static func realtimeToolCancellation(_ provider: RealtimeProvider, calls: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeToolCancellation, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.count, .count(calls)),
        ]))
    }

    @discardableResult
    static func realtimeLatency(_ provider: RealtimeProvider, milliseconds: Int) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeLatency, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.duration, .milliseconds(milliseconds)),
        ]))
    }

    @discardableResult
    static func realtimeError(_ provider: RealtimeProvider, phase: RealtimeErrorPhase,
                              _ summary: SafeErrorSummary) -> PrivacyEvent {
        return emit(.init(.realtime, .realtimeError, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.phase, .token(PrivacyToken(phase.rawValue))),
            .init(.error, .summary(summary)),
        ]))
    }

    // MARK: - Capture

    /// What kind of thing the code held, never the thing itself.
    enum QRPayloadClass: String { case url, json, text }

    @discardableResult
    static func qrScanned(payload: QRPayloadClass, bytes: Int) -> PrivacyEvent {
        return emit(.init(.capture, .qrScanned, [
            .init(.payload, .token(PrivacyToken(payload.rawValue))),
            .init(.bytes, .count(bytes)),
        ]))
    }

    @discardableResult
    static func qrFetchBlocked(_ summary: SafeErrorSummary) -> PrivacyEvent {
        return emit(.init(.capture, .qrFetchBlocked, [
            .init(.error, .summary(summary)),
        ]))
    }

    /// The host is a private identifier (it names where the wearer was), so it is fingerprinted:
    /// enough to see two fetches went to the same place, not enough to say where.
    @discardableResult
    static func qrFetchLoaded(host: String?, characters: Int) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.characters, .count(characters))]
        if let host, !host.isEmpty {
            fields.insert(.init(.host, .identifier(PrivateIdentifier(host))), at: 0)
        }
        return emit(.init(.capture, .qrFetchLoaded, fields))
    }

    // MARK: - Cameras
    //
    // The camera plumbing is the one place in this batch where verbose logging earns its keep:
    // the DAT session/stream lifecycle is the hardest thing in the app to diagnose without a
    // device in hand, and states, capability transitions, resolutions and frame rates are all
    // public operation class. What a frame *shows* is not, and no method here takes a pixel, a
    // recognised string, or a user-facing notice — a compatibility notice and a camera-refusal
    // message are sentences composed for the wearer, so the event says which refusal it was.
    // The device id is a fingerprint: it names a particular pair of glasses on a particular face.

    /// Which camera. `privacyFilter` is the bystander-blur pass that sits between the glasses
    /// and every egress, and `decoder` is the video pipeline underneath both.
    enum CameraSource: String { case glasses, phone, decoder, privacyFilter }

    enum CameraEvent: String {
        case permissionRevalidating, registrationState, notRegistered
        case permissionRetry, permissionChecked, permissionFailed
        /// HX P3. The answer Meta AI gave to a request for the camera permission. `state` is the
        /// SDK's own status name.
        case permissionRequested
        /// HX follow-up. A camera start the app began by itself found the permission not granted
        /// and failed without asking for it: asking leaves for Meta AI.
        case permissionNotRequested
        case sessionBound, sessionNotStarted, sessionError, sessionAttemptFailed
        /// The start wait stopped early because the SDK had already reported a session error —
        /// that error is then thrown instead of the generic "stream not ready", so the attempt
        /// carries the real reason.
        case sessionStartAborted
        /// A parked stream's session had stopped underneath it, so both were dropped and rebuilt
        /// rather than reused.
        case staleSessionDropped
        case incompatibleDevice, capabilityCreated, capabilityTornDown, capabilityStopTimedOut
        /// HX P1. `sdkRefusalLatched` is the glasses refusing this build, recorded for the rest
        /// of the process; `startRefusedByLatch` is a later capture or stream start failing at
        /// once because of it, with no session attempt.
        case sdkRefusalLatched, startRefusedByLatch
        case resolutionFloored, sessionReset, tornDown, idleTeardown
        case streamState, streamPausedWhileWanted, streamPausedAfterCapture
        case streamStoppedWhileWanted
        /// FD P1. `streamResumedBySDK` is the system lifting a pause it imposed — the only way
        /// back from a pause, now that nothing issues a competing start into one.
        /// `pauseHeldDuringStart` is a start giving up on a pause it cannot lift.
        case streamResumedBySDK, pauseHeldDuringStart
        case reconnectScheduled, reconnectAttempt, reconnected, reconnectGaveUp
        /// FD P1. `reconnectStopped` is the ladder standing down because the last failure is one
        /// no retry can clear; `reconnectDeferred` is it waiting for a rebuild we own rather than
        /// racing it for the camera capability; `reconnectStoodDown` is a rung waking up to find
        /// nobody wants the stream any more. `sessionStopTimedOut` is a device session that did
        /// not reach `.stopped` inside the replacement boundary.
        case reconnectStopped, reconnectDeferred, reconnectStoodDown, sessionStopTimedOut
        case warmupAborted, warmupNudged, warmupSessionStopped, warmupAttemptFailed, warmupRetry
        case streamingReached, firstFrameTimedOut, waitAttemptFailed, streamError
        case started, stopped, suspended, resumed, unavailable, configured
        case frameReceived, frameStale, frameRejected, framePinned, framePinReleased
        case captureRequested, captureRejected, captureTimedOut, captureFallbackUsed
        case photoReceived, photoUnexpected, photoCaptured, photoNotSaved
        /// `PhotoCaptureLedger`. `photoDrainedLate` is a photo that arrived after its capture had
        /// timed out, discarded rather than handed to a later capture (`bytes` its size).
        /// `captureHeld` is a capture waiting for an earlier capture's photo before asking for its
        /// own (`count` the late photos owed); `captureHoldFallback` is that wait running out, so
        /// no photo was requested and a fresh video frame stood in.
        case photoDrainedLate, captureHeld, captureHoldFallback
        /// Plan OD P4. The camera being started while the wearer is still asking about what they
        /// see: begun, up (`seconds` it took), or failed, which the capture then tries again.
        case capturePreparing, capturePrepared, capturePreparationFailed
        /// Plan OX: a full-size photo, in a flagged TestFlight build only. `fullSizeReceived` carries
        /// the photo's own size and `bytes`, with `elapsed` from the moment the video was asked to
        /// step aside. `fullSizeFailed` is the same for one that did not arrive, `detail` the reason
        /// (`FullSizePhotoFailure`). `fullSizeVideoLost` is wanted video that did not come back after
        /// the shot, handed to the reconnect ladder.
        case fullSizeRequested, fullSizeReceived, fullSizeFailed, fullSizeVideoLost
        case stallDetected, stallRecovery, stallRecovered, stallRecoveryFailed
        /// `StallRecoveryBackoff`: `stallRecoveryNoFrame` is a rebuilt stream that reached
        /// `.streaming` but never delivered a fresh picture. `stallRecoveryBackoff` is the wait
        /// before the next attempt, and `stallSelfRecovered` is frames coming back during that wait,
        /// so no rebuild was needed. `stallTierSteppedDown` is the lower tier asked for after
        /// repeated failures, and `stallRecoveryGaveUp` is recovery stopping.
        case stallRecoveryNoFrame, stallRecoveryBackoff, stallSelfRecovered
        case stallTierSteppedDown, stallRecoveryGaveUp
        /// EO P1. `tierResolved` reports what a `StreamingResolution` tier actually resolves to
        /// on this SDK and device (width/height), instead of the label we asked for — until now
        /// no log has ever recorded what "high" delivers. `frameShape` says which branch of the
        /// frame listener ran: the SDK helper produced a picture, or the sample was still
        /// compressed and went to the decoder. The decoder's own lifecycle is `rebuilt` (a dead
        /// session replaced), `softwareUnavailable` (the software-first specification was
        /// refused and the default one was used) and `stalled` (samples arriving, no picture).
        case tierResolved, frameShape
        case rebuilt, softwareUnavailable, stalled
        /// HW P0. What a stream showed about where its keyframes can be read from, each written
        /// once per stream. `keyframeSource` says which of the bitstream parser and the `NotSync`
        /// sample attachment told the truth: `detail` is `parser` (the parser found a non-keyframe
        /// the attachment would have passed as a keyframe), `both`, `disagree` (a random-access
        /// picture marked `NotSync`) or `attachment` (the parser cannot read this stream), `state`
        /// is the attachment on the deciding sample and `count` the samples seen by then.
        /// `keyframeInterval` is the second random-access picture arriving: `count` is the samples
        /// since the first, `detail` the kind of picture (`idr`, `cra`, `bla`, `irap`) and `state`
        /// whether it carried its own parameter sets. `keyframeHoldAbandoned` is the keyframe hold
        /// giving up on the parser after refusing `count` readable samples without meeting a
        /// random-access picture, and falling back to the attachment.
        case keyframeSource, keyframeInterval, keyframeHoldAbandoned
        /// HW P1. A raw frame the SDK's helper could not draw is converted on the CPU, and these
        /// two say when that did not work, once per stream: `unsupportedPixelFormat` is a pixel
        /// format the converter has no rule for, and `pixelConversionFailed` is one it does
        /// handle producing nothing. `detail` is the format's four-character code, or the number
        /// in hex when the code is not text.
        case unsupportedPixelFormat, pixelConversionFailed
        /// HW P1. Which link the glasses were on thirty seconds into a stream, and what that
        /// stream delivered. `detail` is the level (`wifi`, `bluetoothClassic`,
        /// `bluetoothLowEnergy`, `unknown`) and `state` where it was read from (`processLog`,
        /// `sdkLogFile`, `none`). `width`, `height` and `frameRate` are the pictures the app
        /// received over those thirty seconds. They are measurements, written beside the level
        /// and never used to work one out.
        case transportLevel
        /// HW P1. One line per link stall, written when the episode is over. `state` is how it
        /// ended (`recovered`, `noPicture`, `rebuildFailed`, `selfRecovered`, `gaveUp`,
        /// `cancelled`), `detail` the rebuild used when there was one, `silence` how long nothing
        /// had arrived when the stall was called, `count` the samples that arrived from the old
        /// stream after that and before it was torn down (or before the episode ended without a
        /// rebuild), and `seconds` the time from the end of the teardown to the first fresh
        /// picture.
        case stallEpisode
        /// HJ P1. `streamEndDecision` is the stream-end table's answer for a wanted stream that
        /// ended: `detail` the decision, `state` the cause, `phase` where the app was
        /// (`foreground`, `background`, `locked`), `codec` the codec the stream was built with,
        /// `attempt` the rung and `count` the ends in the flap window, this one included.
        /// `streamEnded` is one end entering the ladder, with `elapsed` the time the stream had
        /// run since it last came back. `reconnectParked` is a ladder that stopped climbing
        /// outside the foreground and kept the intent; `reconnectUnparked` is the app coming back
        /// to the front, with `detail` what that did (`resumeLadder`, `awaitSDKResume`,
        /// `nothing`). `presenceChanged` is the app's presence as the camera hears it.
        case streamEndDecision, streamEnded, reconnectParked, reconnectUnparked, presenceChanged
        /// HJ P1, log-only. The device session's own state, with `phase` and `codec` beside it,
        /// so a device session can say whether a session ever ends without a stream `.stopped`.
        case sessionStateChanged
        /// Instant Replay P0. One line per stream, a minute in, while the Developer panel's
        /// frame-cadence switch is on: whether the glasses deliver frames evenly or in bursts.
        /// Written by `frameCadence(_:)`, which carries the measured gaps, bursts, lag and the
        /// playout delay a player would need. Numbers only.
        case frameCadence
    }

    @discardableResult
    static func camera(_ source: CameraSource, _ event: CameraEvent,
                       device: PrivateIdentifier? = nil, state: PrivacyToken? = nil,
                       detail: PrivacyToken? = nil, resolution: PrivacyToken? = nil,
                       frameRate: Int? = nil, width: Int? = nil, height: Int? = nil,
                       attempt: Int? = nil, ofAttempts: Int? = nil, count: Int? = nil,
                       kilobytes: Int? = nil, bytes: Int? = nil, silence: Double? = nil,
                       seconds: Double? = nil, phase: PrivacyToken? = nil,
                       codec: PrivacyToken? = nil,
                       error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.source, .token(PrivacyToken(source.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let device { fields.append(.init(.device, .identifier(device))) }
        if let state { fields.append(.init(.state, .token(state))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let resolution { fields.append(.init(.resolution, .token(resolution))) }
        if let frameRate { fields.append(.init(.frameRate, .count(frameRate))) }
        if let width { fields.append(.init(.width, .count(width))) }
        if let height { fields.append(.init(.height, .count(height))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let ofAttempts { fields.append(.init(.ofAttempts, .count(ofAttempts))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let kilobytes { fields.append(.init(.kilobytes, .count(kilobytes))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let silence { fields.append(.init(.silence, .seconds(silence))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let phase { fields.append(.init(.phase, .token(phase))) }
        if let codec { fields.append(.init(.codec, .token(codec))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.capture, .camera, fields))
    }

    /// Instant Replay P0 — the frame-cadence reading for one stream (`FrameCadenceAnalyzer`).
    /// `verdict` is `even`, `bursty`, `stalled` or `insufficient`; the gaps are between frame
    /// arrivals; `lagP95`/`lagMax` are how far arrival trails the glasses' own timestamps beyond
    /// the smallest lag seen; `playoutDelay` is the delay that would show these frames evenly.
    @discardableResult
    static func frameCadence(_ report: FrameCadenceAnalyzer.Report, width: Int? = nil,
                             height: Int? = nil) -> PrivacyEvent {
        func ms(_ seconds: TimeInterval) -> PrivacyEvent.Value { .milliseconds(Int((seconds * 1000).rounded())) }
        var fields: [PrivacyEvent.Field] = [
            .init(.source, .token(PrivacyToken(CameraSource.glasses.rawValue))),
            .init(.event, .token(PrivacyToken(CameraEvent.frameCadence.rawValue))),
            .init(.verdict, .token(PrivacyToken(report.verdict.rawValue))),
            .init(.count, .count(report.frames)),
            .init(.frameRate, .count(Int(report.framesPerSecond.rounded()))),
            .init(.gapMedian, ms(report.gapMedian)),
            .init(.gapP95, ms(report.gapP95)),
            .init(.gapMax, ms(report.gapMax)),
            .init(.bursts, .count(report.bursts)),
            .init(.stalls, .count(report.stalls)),
            .init(.lagP95, ms(report.lagP95)),
            .init(.lagMax, ms(report.lagMax)),
            .init(.presentationEven, .flag(report.presentationEven)),
            .init(.reordered, .count(report.reordered)),
            .init(.playoutDelay, ms(report.recommendedPlayoutDelay)),
        ]
        if let width { fields.append(.init(.width, .count(width))) }
        if let height { fields.append(.init(.height, .count(height))) }
        return emit(.init(.capture, .camera, fields))
    }

    /// Writes to the photo library. The album title is the app's own constant and the status is
    /// a system authorization state, so both are public; the asset is not described at all.
    enum PhotoLibraryEvent: String {
        case authorizationRequested, authorizationSettled, saveNotPermitted
        case saved, saveFailed, changeRequestUnbuildable
        case albumRetriedUntargeted, albumCreateFailed
        /// The library would not take a photo's own file, so its decoded picture was saved instead.
        case originalRefused
        /// The library would not take a landscape photo as an edit of the uncut one.
        case editRefused
    }

    enum PhotoLibraryAsset: String { case image, video }

    @discardableResult
    static func photoLibrary(_ event: PhotoLibraryEvent, asset: PhotoLibraryAsset? = nil,
                             status: PrivacyToken? = nil,
                             error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let asset { fields.append(.init(.kind, .token(PrivacyToken(asset.rawValue)))) }
        if let status { fields.append(.init(.state, .token(status))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.capture, .photoLibrary, fields))
    }

    // MARK: - Local recording
    //
    // A recording is the camera and the microphone written to a file, so the two things a
    // recording log is always tempted to name are exactly the two it may not: the *file*, whose
    // name is a session and a date and whose path is the sandbox, and the *transcript*, which is
    // the whole point of the auto-transcription pass. Geometry, frame rate, duration, frame and
    // buffer counts and the audio format are the shape of the pipeline and stay — a writer that
    // fails mid-file, or an audio format that changes underneath it, is diagnosed from those.

    enum RecordingEvent: String {
        case started, autoStopped, finished, filed, nothingOnDisk, fileFailed
        case writerFailed, noWriter
        // Plan GB P4 — Photos was not offered a file whose encode failed or that doesn't play.
        case photosSkipped
        case audioFormatChanged, audioBuffersDropped, audioAppendRejected
        case autoTranscriptionEnabled, transcriptCaptured, transcriptSaved, transcriptSaveFailed
        // Instant Replay. The buffer starting and stopping (`detail` is why it stopped: an off
        // reason, `stopped` or `launchCleanup`), a segment the encoder could not finish, a
        // replay kept (`seconds` its length, `detail` where it went) and one that could not be.
        case replayBufferStarted, replayBufferStopped, replaySegmentFailed
        case replaySaved, replaySaveFailed
    }

    /// `success` is whether the file reached the photo library; `count` is frames or buffers,
    /// `characters` is how long a transcript was. Neither the file nor the transcript has a
    /// parameter.
    @discardableResult
    static func recording(_ event: RecordingEvent, width: Int? = nil, height: Int? = nil,
                          frameRate: Int? = nil, count: Int? = nil, characters: Int? = nil,
                          seconds: Double? = nil, hertz: Int? = nil, channels: Int? = nil,
                          success: Bool? = nil, detail: PrivacyToken? = nil,
                          error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let width { fields.append(.init(.width, .count(width))) }
        if let height { fields.append(.init(.height, .count(height))) }
        if let frameRate { fields.append(.init(.frameRate, .count(frameRate))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let hertz { fields.append(.init(.hertz, .count(hertz))) }
        if let channels { fields.append(.init(.channels, .count(channels))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.capture, .recording, fields))
    }

    // MARK: - Vision
    //
    // Everything these channels produce is content: OCR text is whatever the wearer pointed the
    // glasses at (a prescription, a bank statement, a letter), a narration is a description of
    // the room they are standing in, and a refusal notice is a sentence composed for them. So the
    // shape of the work survives — how many text blocks, how many characters, how long it took,
    // which gate refused — and none of the substance does.

    enum VisionChannel: String {
        case ocr, documentScan, sceneNarration, assistiveMode, navigationAssist
        case liveCoach, lookClosely, fingerspelling
    }

    enum VisionEvent: String {
        case started, stopped, halted, resumed, quieted, speakingAgain
        case refused, powerRefused, cameraClaimFailed
        case textRecognized, recognitionFailed, documentDetected, detectionFailed
        case frameInjected, captureTimedOut, captureFailed, declined
        // Plan FF P1/PR4 — the reading-capture outcomes. `captureRetried` is the one bounded
        // automatic re-capture, `captureUnusable` a picture that arrived and could not be read,
        // `captureStale` one refused because its session or its moment had passed.
        case captureRetried, captureUnusable, captureStale
        case performanceSampled
        // Plan HR P1 item 3 — Social mode's observation filter. `inferenceRetried` is an answer that
        // named a feeling and was re-asked, `inferenceWithheld` a re-ask that named one too, so the
        // fallback line was spoken instead. Counted, never quoted: the words are the model's.
        case inferenceRetried, inferenceWithheld
        // Navigation assist: a hazard callout dropped because its frame was older than the limit
        // when the reply came back. Carries the frame's age and the session's drop count only.
        case adviceExpired
        // Plan HY P2: Live Coach spent its rolling hour's call budget and is checking in less
        // often. `count` is the budget, never anything the coach said.
        case budgetSpent
    }

    /// `posture` is the power policy's own enum, `percent` is how much of the frame a detected
    /// document filled — both are measurements of the camera, not of what it saw.
    @discardableResult
    static func vision(_ channel: VisionChannel, _ event: VisionEvent,
                       reason: PrivacyToken? = nil, posture: PrivacyToken? = nil,
                       count: Int? = nil, characters: Int? = nil, percent: Int? = nil,
                       kilobytes: Int? = nil, milliseconds: Int? = nil,
                       extractionMilliseconds: Int? = nil, seconds: Double? = nil,
                       detail: PrivacyToken? = nil,
                       error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.channel, .token(PrivacyToken(channel.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let posture { fields.append(.init(.posture, .token(posture))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let percent { fields.append(.init(.percent, .count(percent))) }
        if let kilobytes { fields.append(.init(.kilobytes, .count(kilobytes))) }
        if let milliseconds { fields.append(.init(.duration, .milliseconds(milliseconds))) }
        if let extractionMilliseconds {
            fields.append(.init(.extraction, .milliseconds(extractionMilliseconds)))
        }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.vision, .vision, fields))
    }

    // MARK: - Home

    /// Operation classes, not commands. An entity id names a room and a device in someone's
    /// house; hashing it would not anonymise a dictionary that small, so it is simply omitted.
    enum HomeOperation: String {
        case converse, callService, getState, listEntities, runAutomation, toggle
    }

    enum HomeEntityMatch: String { case exact, fuzzy, unresolved }

    @discardableResult
    static func homeOperation(_ operation: HomeOperation, success: Bool,
                              replyCharacters: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.operation, .token(PrivacyToken(operation.rawValue))),
            .init(.success, .flag(success)),
        ]
        if let replyCharacters { fields.append(.init(.characters, .count(replyCharacters))) }
        return emit(.init(.home, .homeOperation, fields))
    }

    @discardableResult
    static func homeEntityResolved(_ match: HomeEntityMatch) -> PrivacyEvent {
        return emit(.init(.home, .homeEntityResolved, [
            .init(.match, .token(PrivacyToken(match.rawValue))),
        ]))
    }

    /// The direct call failed and the natural-language fallback is being tried. The command text
    /// is the fallback's whole payload and is never logged.
    @discardableResult
    static func homeFallback(_ operation: HomeOperation) -> PrivacyEvent {
        return emit(.init(.home, .homeFallback, [
            .init(.operation, .token(PrivacyToken(operation.rawValue))),
        ]))
    }

    /// The plumbing beneath a home command: authorization, how many homes or entities the bridge
    /// can see, and whether the catalogue refreshed.
    ///
    /// A count of entities is a fact about the wearer's house too — it says roughly how large and
    /// how automated it is — but it is the one number that makes "the light didn't respond"
    /// diagnosable, and it names nothing. Accessory, room, scene and entity *names* are the
    /// regulated part and appear nowhere: they are a small, low-entropy dictionary, so they are
    /// omitted rather than hashed.
    enum HomeBridge: String { case homeKit, homeAssistant }

    enum HomeBridgeEvent: String {
        case managerInitialized, authorizationChanged, homesUpdated
        case homesUnavailable, homesTimedOut, waitingForHomes
        case readBeforeWriteFailed
        case notConfigured, catalogueRefreshed, catalogueFetchFailed, catalogueParseFailed
    }

    @discardableResult
    static func homeBridge(_ bridge: HomeBridge, _ event: HomeBridgeEvent,
                           status: Int? = nil, count: Int? = nil, attempt: Int? = nil,
                           error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.provider, .token(PrivacyToken(bridge.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let status { fields.append(.init(.status, .count(status))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.home, .homeBridge, fields))
    }

    // MARK: - Medical
    //
    // The regulated row of the classification table, at its strictest. A clinical value, a
    // medication name, a condition, an export body and a protected file's *name* (which is
    // frequently a date and a patient) all have no parameter here.
    //
    // `HIPAAComplianceService`'s audit trail is a separate, deliberate store with its own
    // retention and export path — it keeps action and detail on purpose. What is migrated here is
    // only its debug mirror, which copied every audit line into the device log where none of that
    // protection applies. The action class survives (it is a fixed vocabulary of operation names);
    // the detail does not.

    enum MedicalSubsystem: String {
        case compliance, audit, export, fhir, safetyAssessment, healthSafety, fitness
    }

    enum MedicalEvent: String {
        case fileProtected, fileProtectionFailed
        case auditRecorded, auditLoadFailed, auditSaveFailed
        case auditCheckpointFailed, auditIntegrityFailed
        case retentionPurged, purgeFailed
        case exportFailed, exportUnsupported
        case credentialsMigrated, migrationDeferred, migrationFailed, migrationUnverified
        case saveSkipped, persistFailed
        case citationsWithheld, workoutSaveFailed
    }

    @discardableResult
    static func medical(_ subsystem: MedicalSubsystem, _ event: MedicalEvent,
                        operation: PrivacyToken? = nil, count: Int? = nil, days: Int? = nil,
                        error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.subsystem, .token(PrivacyToken(subsystem.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let operation { fields.append(.init(.operation, .token(operation))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let days { fields.append(.init(.days, .count(days))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.medical, .medical, fields))
    }

    // MARK: - Location
    //
    // Coordinates, a reverse-geocoded place, a geofence's name and a region identifier are all
    // regulated: together they are the wearer's movements. A geofence event is that it fired and
    // which way; how many are armed is the only number a monitoring fault needs.

    enum LocationEvent: String {
        case authorized, denied, updateFailed, placeResolved
        case regionMonitoringFailed, geofencesRestored, geofenceEntered, geofenceExited
        case rerouteFailed, routeStartFailed
        /// An automatic parking save fired, or was dropped because a recent spot the wearer gave
        /// themselves was kept. Which path it came from is the only detail; never where.
        case parkingAutoSaved, parkingAutoKept
    }

    @discardableResult
    static func location(_ event: LocationEvent, count: Int? = nil,
                         error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let count { fields.append(.init(.count, .count(count))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.location, .location, fields))
    }

    // MARK: - Lifecycle / inbound links

    /// Which door was knocked on. Never the URL: a callback URL carries auth codes in its query,
    /// and a universal link carries the host the wearer came from.
    enum DeepLinkRoute: String {
        case shortcutCallback, skillPack, persona, connect, capture, listen, quickAction
        case wearablesCallback, enrol, other
        /// `install-addon` (Plan GF): offers an add-on file for review. Never the link's address.
        case addOn
        /// `add-supplier` (Plan NS P5): offers a supplier's in-store card for review. Never the card id.
        case addSupplier
    }

    enum DeepLinkVerdict: String {
        case received, accepted, untrusted, malformed, sdkUnavailable, handled, failed
    }

    @discardableResult
    static func deepLink(route: DeepLinkRoute, source: PrivacyToken, verdict: DeepLinkVerdict,
                         action: PrivacyToken? = nil, error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.route, .token(PrivacyToken(route.rawValue))),
            .init(.source, .token(source)),
            .init(.verdict, .token(PrivacyToken(verdict.rawValue))),
        ]
        if let action { fields.append(.init(.action, .token(action))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.lifecycle, .deepLink, fields))
    }

    /// The proactive alerter's own lifecycle, and the fact that it spoke.
    ///
    /// The alert text is built from a calendar entry — "leave for your appointment with
    /// Dr Alvarez in 10 minutes" — and was being written to the log in full on every delivery,
    /// alongside the event title whenever an agenda produced a playbook. Both are user content;
    /// how long the alert was, and how many steps the agenda had, are not.
    enum ProactiveAlertEvent: String {
        case started, stopped, paused, resumed, delivered, agendaOffered
    }

    @discardableResult
    static func proactiveAlert(_ event: ProactiveAlertEvent, characters: Int? = nil,
                               count: Int? = nil, seconds: Double? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        return emit(.init(.lifecycle, .proactiveAlert, fields))
    }

    // MARK: - Auth

    enum AuthProvider: String { case chatgpt, google, xai }
    enum AuthOperation: String { case tokenRefresh }

    @discardableResult
    static func authFailed(_ provider: AuthProvider, _ operation: AuthOperation,
                           _ summary: SafeErrorSummary) -> PrivacyEvent {
        return emit(.init(.auth, .authFailed, [
            .init(.provider, .token(PrivacyToken(provider.rawValue))),
            .init(.operation, .token(PrivacyToken(operation.rawValue))),
            .init(.error, .summary(summary)),
        ]))
    }

    /// Which keychain access failed, and with which `OSStatus`.
    ///
    /// The key *name* is deliberately absent. It is drawn from a small fixed dictionary of
    /// provider names, so hashing it would not anonymise anything (the plan says as much), and
    /// naming it in a log would say which credentials this wearer holds. The operation plus the
    /// status is what a keychain fault is actually diagnosed from.
    enum KeychainOperation: String { case read, write }

    @discardableResult
    static func keychainFailed(_ operation: KeychainOperation, status: Int) -> PrivacyEvent {
        return emit(.init(.auth, .keychainFailed, [
            .init(.operation, .token(PrivacyToken(operation.rawValue))),
            .init(.status, .count(status)),
        ]))
    }

    /// A one-time move of stored configuration. Never what moved — only that it did.
    enum ConfigMigration: String { case providerSecrets, gatewayConfig }
    enum MigrationOutcome: String { case completed, deferred }

    @discardableResult
    static func configMigration(_ migration: ConfigMigration, _ outcome: MigrationOutcome) -> PrivacyEvent {
        return emit(.init(.auth, .configMigration, [
            .init(.migration, .token(PrivacyToken(migration.rawValue))),
            .init(.outcome, .token(PrivacyToken(outcome.rawValue))),
        ]))
    }

    // MARK: - Gateway
    //
    // Everything about the gateway link is either a state transition or an identifier. The
    // endpoint itself never appears: a LAN URL names the wearer's home network and a tunnel URL
    // names their host, and both are routinely presented alongside a bearer token. `LogRedaction`
    // used to stand in for this — it masks two token shapes and nothing else, which is why the
    // four sites that called it are migrated here rather than kept.

    /// Which leg of the link is in use. Not *which* host — only LAN versus remote.
    enum GatewayTransport: String { case lan, tunnel, unknown }

    enum GatewayConnectionEvent: String {
        case notConfigured, inactive
        case endpointResolved, endpointUnreachable, endpointCacheDropped, endpointMalformed, failover
        case connecting, connected, disconnected, reconnectScheduled
        case challengeReceived, handshakeSent, authRejected
        case sessionRotated, sessionCompacted
        case devicePaired, pairingPending
        /// The wearer started pairing (Plan AR). `peer` is the gateway being paired.
        case pairingStarted
        /// A pairing bootstrap ended: `detail` is `paired`, `cancelled` or `timedOut`.
        case pairingEnded
        /// A device token arrived and was not stored: `detail` is the policy's reason, never
        /// anything from the frame.
        case pairingTokenIgnored
        /// A `res` frame that does not answer our outstanding connect request was dropped.
        case responseUncorrelated
        case deviceEventSent
        /// An inbound `type:"req"` frame arrived before the connect handshake completed and was
        /// dropped unanswered. Carries nothing from the frame — it is attacker-controlled.
        case requestDroppedPreAuth
        /// An inbound event arrived before the handshake completed and was dropped: `detail` is
        /// the event name only, never anything from its payload.
        case eventDroppedPreAuth
        /// hello-ok parsed: `count` is the size of the advertised catalog, `detail` the granted role.
        case helloReceived
    }

    /// `peer` is which gateway — a private identifier, so it is fingerprinted: enough to tell two
    /// gateways apart across a failover, not enough to name either or say where it lives.
    @discardableResult
    static func gatewayConnection(_ event: GatewayConnectionEvent,
                                  transport: GatewayTransport? = nil,
                                  peer: PrivateIdentifier? = nil,
                                  count: Int? = nil,
                                  detail: PrivacyToken? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let transport { fields.append(.init(.transport, .token(PrivacyToken(transport.rawValue)))) }
        if let peer { fields.append(.init(.peer, .identifier(peer))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        return emit(.init(.gateway, .gatewayConnection, fields))
    }

    @discardableResult
    static func gatewayReconnectScheduled(delaySeconds: Double) -> PrivacyEvent {
        return emit(.init(.gateway, .gatewayConnection, [
            .init(.event, .token(PrivacyToken(GatewayConnectionEvent.reconnectScheduled.rawValue))),
            .init(.delay, .seconds(delaySeconds)),
        ]))
    }

    /// The health probe's verdict. The probe's response body was previously logged whole; a
    /// gateway body carries session titles and agent output, so only the status survives.
    @discardableResult
    static func gatewayHealth(_ transport: GatewayTransport, reachable: Bool,
                              status: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.transport, .token(PrivacyToken(transport.rawValue))),
            .init(.success, .flag(reachable)),
        ]
        if let status { fields.append(.init(.status, .count(status))) }
        return emit(.init(.gateway, .gatewayHealth, fields))
    }

    enum GatewayOutcome: String { case succeeded, rejected, unsupported, failed }

    /// A protocol call: `sessions.send`, `cron.create`, `tools.available`. The method name is a
    /// fixed vocabulary defined by the protocol, so it is public operation class. Its params and
    /// its result are the task text and the agent's answer, so neither has a parameter here —
    /// `characters` is how much came back, which is what a truncation report needs.
    @discardableResult
    static func gatewayOperation(_ method: String, outcome: GatewayOutcome,
                                 count: Int? = nil, characters: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.method, .token(PrivacyToken(method))),
            .init(.outcome, .token(PrivacyToken(outcome.rawValue))),
        ]
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        return emit(.init(.gateway, .gatewayOperation, fields))
    }

    /// An unsolicited push from the gateway. The preview text *is* the notification — it is read
    /// aloud to the wearer — so its length is the only thing recorded.
    enum GatewayNotificationKind: String { case heartbeat, cronResult, triage, lateResult }

    @discardableResult
    static func gatewayNotification(_ kind: GatewayNotificationKind, characters: Int) -> PrivacyEvent {
        return emit(.init(.gateway, .gatewayNotification, [
            .init(.kind, .token(PrivacyToken(kind.rawValue))),
            .init(.characters, .count(characters)),
        ]))
    }

    enum GatewayPhase: String { case health, handshake, receive, send, request }

    @discardableResult
    static func gatewayFailed(_ phase: GatewayPhase, _ summary: SafeErrorSummary) -> PrivacyEvent {
        return emit(.init(.gateway, .gatewayFailed, [
            .init(.phase, .token(PrivacyToken(phase.rawValue))),
            .init(.error, .summary(summary)),
        ]))
    }

    // MARK: - MCP

    /// Server labels are user-chosen and often name an employer or a household, so they are
    /// fingerprinted. Tool names are the protocol's public vocabulary and are kept as tokens.
    @discardableResult
    static func mcpDiscovery(tools: Int, servers: Int) -> PrivacyEvent {
        return emit(.init(.mcp, .mcpDiscovery, [
            .init(.count, .count(tools)),
            .init(.servers, .count(servers)),
        ]))
    }

    /// A discovery-time trust verdict. The scanner's `reason` is free-form prose built from an
    /// attacker-authored tool description, so the verdict is kept and the reason is not.
    enum MCPToolVerdict: String { case blocked, quarantined }

    @discardableResult
    static func mcpToolScreened(_ verdict: MCPToolVerdict, tool: String,
                                server: PrivateIdentifier) -> PrivacyEvent {
        return emit(.init(.mcp, .mcpToolScreened, [
            .init(.verdict, .token(PrivacyToken(verdict.rawValue))),
            .init(.tool, .token(PrivacyToken(tool))),
            .init(.server, .identifier(server)),
        ]))
    }

    /// Tools left out of a server's list because they ask for headers the protocol does not allow.
    /// How many, and nothing the server wrote.
    @discardableResult
    static func mcpToolsLeftOut(_ count: Int, server: PrivateIdentifier) -> PrivacyEvent {
        return emit(.init(.mcp, .mcpToolsLeftOut, [
            .init(.count, .count(count)),
            .init(.server, .identifier(server)),
        ]))
    }

    /// An outbound egress-screen decision. The pattern names that fired describe the *content*
    /// that was about to leave, so the count goes to the log and the names stay in the trust UI.
    enum MCPEgressAction: String { case allowed, redacted, blocked }

    @discardableResult
    static func mcpEgress(_ action: MCPEgressAction, tool: String, server: PrivateIdentifier,
                          hits: Int) -> PrivacyEvent {
        return emit(.init(.mcp, .mcpEgress, [
            .init(.action, .token(PrivacyToken(action.rawValue))),
            .init(.tool, .token(PrivacyToken(tool))),
            .init(.server, .identifier(server)),
            .init(.count, .count(hits)),
        ]))
    }

    enum MCPPhase: String { case discovery, transport, sessionInit }

    @discardableResult
    static func mcpFailed(_ phase: MCPPhase, server: PrivateIdentifier,
                          _ summary: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.phase, .token(PrivacyToken(phase.rawValue))),
            .init(.server, .identifier(server)),
        ]
        if let summary { fields.append(.init(.error, .summary(summary))) }
        return emit(.init(.mcp, .mcpFailed, fields))
    }

    /// A step of signing in to a server, renewing a sign-in or ending one (Plan OY P2). Every word is
    /// fixed. There is no parameter an address, a code, a `state` or a token could be passed in.
    enum MCPSignInStep: String, CaseIterable {
        case discovery, metadata, registration, authorize, exchange, refresh, signOut
    }

    enum MCPSignInOutcome: String {
        case succeeded, failed
        /// A renewal that failed: the sign-in is over, or is kept for another try.
        case ended, kept
        /// A sign-out: whether the sign-in server confirmed it.
        case revoked, notRevoked
    }

    @discardableResult
    static func mcpSignIn(_ step: MCPSignInStep, _ outcome: MCPSignInOutcome, server: PrivateIdentifier,
                          error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.phase, .token(PrivacyToken(step.rawValue))),
            .init(.outcome, .token(PrivacyToken(outcome.rawValue))),
            .init(.server, .identifier(server)),
        ]
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.mcp, .mcpSignIn, fields))
    }

    /// The local server we expose on the LAN.
    enum MCPServerEvent: String {
        case listening, stopped, startFailed, requestRejected, forwardedToDisplay, forwardedToPhone
    }

    /// The request path is classified rather than quoted: it arrives from the network, so an
    /// unknown path is attacker-supplied text.
    enum MCPRoute: String { case seeGlasses, glassesStatus, sendToGlasses, unknown }

    @discardableResult
    static func mcpServer(_ event: MCPServerEvent, port: Int? = nil, route: MCPRoute? = nil,
                          error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let port { fields.append(.init(.port, .count(port))) }
        if let route { fields.append(.init(.route, .token(PrivacyToken(route.rawValue)))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.mcp, .mcpServer, fields))
    }

    // MARK: - Streams

    /// Which outbound link. A room URL is a bearer capability — anyone holding it watches the
    /// wearer's camera — so no method here accepts one.
    /// `broadcastChat` is the inbound half of a live broadcast. Chat messages are written by
    /// strangers *about* the wearer and read aloud into their ear; the channel name identifies
    /// the wearer's own broadcast account. Neither has a parameter — the channel arrives as a
    /// `session` fingerprint and a message only ever as a count.
    ///
    /// `rtmpBroadcast` is the sharpest of the five. An RTMP destination is an ingest URL plus a
    /// **stream key**, and the key is a bearer credential: anyone holding it can publish as the
    /// wearer, to the wearer's own channel, for as long as it is not rotated. Neither half has a
    /// parameter here — not the URL, not the key, not a prefix of the key, and not the stall
    /// policy's advice sentence, which is composed *around* the destination URL.
    enum StreamChannel: String {
        case viewerBroadcast, expertBridge, signaling, broadcastChat, rtmpBroadcast
    }

    enum StreamEvent: String {
        case started, stopped, listening, startFailed
        case viewerJoined, viewerLeft
        case expertPaged, expertBridgeUnavailable
        case negotiationFailed, sendFailed, receiveFailed
        case joined, connectionLost, reconnectScheduled
        case connecting, connected, publishing, reconnected, reconnectFailed, failed, stalled
        case encoderConfigured, encoderPrimed, audioAttached, audioUnavailable, audioGapFilled
        case sourceSwitched, bitrateAdjusted
        /// Frames reach the encoder and only the sound's worth of bytes leaves.
        case videoSilent, frameRepeated
    }

    /// Geometry, frame rate, bitrate and queue depth are the whole diagnostic vocabulary of a
    /// live encoder and are public operation class. `detail` carries a source kind or a state,
    /// never a destination.
    @discardableResult
    static func stream(_ channel: StreamChannel, _ event: StreamEvent,
                       detail: PrivacyToken? = nil, count: Int? = nil,
                       session: PrivateIdentifier? = nil, attempt: Int? = nil,
                       delaySeconds: Double? = nil, seconds: Double? = nil,
                       width: Int? = nil, height: Int? = nil, frameRate: Int? = nil,
                       bitrate: Int? = nil, measuredBitrate: Int? = nil, bytes: Int? = nil,
                       error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.channel, .token(PrivacyToken(channel.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let session { fields.append(.init(.session, .identifier(session))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let delaySeconds { fields.append(.init(.delay, .seconds(delaySeconds))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let width { fields.append(.init(.width, .count(width))) }
        if let height { fields.append(.init(.height, .count(height))) }
        if let frameRate { fields.append(.init(.frameRate, .count(frameRate))) }
        if let bitrate { fields.append(.init(.bitrate, .count(bitrate))) }
        if let measuredBitrate { fields.append(.init(.measuredBitrate, .count(measuredBitrate))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.stream, .stream, fields))
    }

    // MARK: - Speech in
    //
    // Everything the wearer says is user content, and a wake-word listener hears it continuously
    // whether or not it was addressed. What is left after the words are removed still describes
    // the subsystem completely: which engine ran, which direction audio was flowing, how much of
    // it there was, and what failed.

    /// Wake-word detection is an event, not a phrase.
    ///
    /// The matched phrase, the transcript it sat in, the persona names and the contextual-boost
    /// list are all user content or wearer-authored configuration — a wake phrase is usually a
    /// name — so none of them has a parameter here. `distance` is the fuzzy matcher's edit
    /// distance: a small integer confidence bucket, not a fragment of what was heard.
    enum WakeEvent: String {
        case listenerStarted, listenerSkippedPushToTalk, listenAttemptFailed
        /// A finish stage declined to re-open the mic because the wearer had disabled listening.
        /// Without this line the turn simply ends and the log goes quiet, which reads in the
        /// field as "after TTS nothing happened".
        case listenerSkippedDisabled
        /// A start found a working listener already up and was satisfied by it.
        case listenerHealthy
        /// A start arrived while another was still climbing and awaited that one's result
        /// instead of opening a second microphone.
        case listenerStartCoalesced
        /// The listener was found broken and rebuilt through the existing cleanup. `reason` names
        /// which shape of broken it was — the flag claiming a listener the graph did not have, or
        /// a running engine beside a recognizer that had ended.
        case listenerRebuilt
        /// A start was superseded by a stop or a pause while it was suspended, and released what
        /// it had built rather than claiming a listener nobody asked for any more.
        case listenerStartAbandoned
        /// A start declined to disturb capture another consumer is deliberately holding.
        case listenerPausedDeliberately
        /// A start was refused: no intent, or no authorization.
        case listenerRefused
        case onDeviceUnavailable, contextConfigured
        case detected, fuzzyDetected, bargeIn, stopCommand
        /// Plan PE. The "Listen for Wake Word" action ran; `reason` is what it came to.
        case listenAgain
        /// A wake phrase heard while the assistant was asleep, with no "wake up" after it. Once
        /// per sleep, and never what was said.
        case ignoredAsleep
        case recognitionFailed, sustainedSilence, audioResumed
    }

    /// What interrupted the assistant mid-sentence: the wake phrase again, or simply the fact
    /// that the wearer had started talking.
    enum BargeInTrigger: String { case wakePhrase, voiceActivity }

    @discardableResult
    static func wakeWord(_ event: WakeEvent, trigger: BargeInTrigger? = nil,
                         reason: PrivacyToken? = nil,
                         attempt: Int? = nil, count: Int? = nil, distance: Int? = nil,
                         error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let trigger { fields.append(.init(.kind, .token(PrivacyToken(trigger.rawValue)))) }
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let distance { fields.append(.init(.distance, .count(distance))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.speech, .wakeWord, fields))
    }

    /// Which listener produced the transcript. Naming the channel is what makes a caption-path
    /// fault distinguishable from a dictation-path fault without quoting either transcript.
    enum SpeechChannel: String {
        case dictation, onDeviceASR, ambientCaptions, liveTranslation, meetingNotes
        case memoryRewind, diarization, intentClassifier
        /// Dictation through a cloud recogniser the wearer chose (Plan JM P2).
        case cloudDictation
        /// A live-hints session (Plan MO P1): timings and lengths only, never a question or a hint.
        case liveHints
        /// Talk-through on a running procedure (Plan JI §7a): starts, stops, the wearer's
        /// controls, lengths and timings only. Never a word of the narration, the step it points
        /// at, an "off order" or a caught phrase.
        case talkThrough
    }

    enum SpeechEvent: String {
        case started, stopped, suspended, resumed, reconfigured
        /// `startRecording()` called while a recording was already in flight — a no-op that is
        /// otherwise invisible, and one of the two ways a turn can silently fail to re-open the
        /// mic after the assistant finishes speaking.
        case startSkippedAlreadyRecording
        case recognizerUnavailable, engineShared, engineDedicated, engineRebuilt
        case engineFailed, sessionFailed
        case transcriptDelivered, noSpeechDetected, recognitionFailed
        case artifactDropped, silenceGated, noteInserted
        case translated, translationUnavailable, providerUnavailable
        case sendFailed, analysisCompleted
        /// Dictation's vocabulary hints were set on the request — `count` is how many, never which.
        /// The phone-mic voice-processing experiment came on, or failed and the turn went on
        /// without it. The once-per-process hint that the phone's mic hears better was shown.
        case vocabularyApplied, voiceProcessingOn, voiceProcessingFailed, micRouteHinted
        /// Plan JM P2: a chosen cloud recogniser did not take this turn — skipped (offline, not
        /// configured, HIPAA) or failed and another engine took over — with the reason as a token.
        case cloudFallback
        /// Plan JM P3: the developer comparison kept the last question's audio in memory (`count` is
        /// the number of samples), and ran one recogniser on it (`detail` is the engine and how it
        /// ended, as tokens). Never a word of it.
        case utteranceKept, comparisonRan
        /// Plan MO P1, live hints. `hintShown`: the first card for a question, `seconds` from its
        /// final caption, `characters` the card's length, `detail` its source (passage, model,
        /// key point). `hintReplaced`: the model's hint replaced the passage card. `hintSkipped`:
        /// a caption or an answer that made no card, `detail` why. `hintSpoken`: the ear said one,
        /// `characters` long. `limitWarned`: the long-session warning. `latencyReport`: at stop,
        /// `count` hints with p50 and p95 in `detail`, as milliseconds.
        case hintShown, hintReplaced, hintSkipped, hintSpoken, limitWarned, latencyReport
        /// Plan MO P2. `talkNoteSaved`: the talk note was kept, `count` points long.
        /// `talkNoteSkipped`: no note, `detail` why (a `LiveHintsTalkNote.Skip`, a refusal, or the
        /// model's reply not kept). `controlHandled`: a tap, a Live Activity button or a voice
        /// phrase acted on the session, `detail` which (`tap.repeatHint`, `activity.stop`, …).
        case talkNoteSaved, talkNoteSkipped, controlHandled
        /// Captions' long-form on-device recogniser. `engineSelected`: which engine a captions
        /// recognition session runs, `detail` the engine and why (`speechAnalyzer`,
        /// `sfSpeech.unsupported`, `sfSpeech.notInstalled`, `sfSpeech.fellBack`, …).
        /// `assetsRequested` / `assetsInstalled` / `assetsFailed`: its on-device model asked for
        /// from Apple, by `language` only. Never a word of what was said.
        case engineSelected, assetsRequested, assetsInstalled, assetsFailed
        /// Plan CU P2 PR2, the acoustic end-of-turn detector. `acousticDetectorReady`: the bundled
        /// model loaded, `seconds` how long it took. `acousticDetectorUnavailable`: it did not
        /// (`detail` `load`) or a prediction failed (`predict`), and the silence timer keeps the
        /// turn. `acousticChunksDropped`: at an utterance's end, `count` chunks dropped under
        /// backpressure, the format changes in `detail`. Never a sample or a score.
        case acousticDetectorReady, acousticDetectorUnavailable, acousticChunksDropped
        /// The developer switch installed or removed the detector, at an utterance boundary.
        case acousticDetectorInstalled, acousticDetectorRemoved
    }

    /// `language` is a BCP-47 tag — a property of the session, not of what was said — so it is
    /// public operation class. `characters` is how long the transcript was; the transcript has no
    /// parameter, and neither does the artifact filter's rejected text (it is a transcript that
    /// merely failed a quality check, which does not make it any less what the wearer said).
    @discardableResult
    static func speech(_ channel: SpeechChannel, _ event: SpeechEvent,
                       language: PrivacyToken? = nil, characters: Int? = nil,
                       count: Int? = nil, seconds: Double? = nil, bytes: Int? = nil,
                       detail: PrivacyToken? = nil,
                       error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.channel, .token(PrivacyToken(channel.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let language { fields.append(.init(.language, .token(language))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.speech, .speech, fields))
    }

    // MARK: - Speech out

    enum TTSEvent: String {
        case speaking, finished, cancelled, suppressed, staleGeneration, discarded
        case engineFailed, engineFallback
        case requested, received, playing, playbackFinished, decodeFailed
        case voiceSelected, quotaExhausted, modelUnavailable, quotaCacheReset, toneFailed, voicesRequestFailed
        // Plan LO — the system voice switched for a reply in another language; the language code
        // only, never the words.
        case voiceLanguageSwitched
        // Plan KL P3 — a cloud voice refused the key and is latched off for it; a voice list not
        // fetched for a key already refused.
        case keyNotAccepted, voicesRequestSkipped
        // Plan FE P4 — the terminal delivery outcome handed back to the caller, as a fixed token
        // (`completed`, `interrupted-bargeIn`, `suppressed-noRoute`, `failed`). Never the words.
        case playbackReported
        // Plan GB P4 — the system voice's own "I have begun", a wedge the watchdog caught, and the
        // synthesizer being replaced. Reasons are case names (`neverStarted`, `stalled`,
        // `mediaServicesReset`).
        case started, engineUnresponsive, synthesizerRebuilt
        // Plan HZ — a reply spoken a sentence at a time: its first sentence playing, its end, a
        // barge-in/stop/reset cutting it short (with sentences heard of the total), the cloud voice
        // demoted for the rest of it, and what was left to say once the reply was final. Counts and
        // case names only.
        case streamedReplyStarted, streamedReplyFinished, streamedReplyInterrupted
        case streamedCloudDemoted, streamedReplyReconciled
        // A finished reply said in parts so its first sentence is heard while the rest is
        // synthesised (`WholeReplyParts`): the first engine, its length and how many parts.
        case wholeReplyInParts
    }

    /// The spoken text is the assistant answering the wearer — the other half of the transcript,
    /// and no less private for having been generated — so only its length survives. A voice id
    /// identifies a purchased or cloned voice and is fingerprinted; the engine that rendered it,
    /// and the fallback chain it belongs to, are public operation class. `source` (Plan KL P4) is
    /// the `SpeechSource` case of a spoken line, rendered beside its length so a report can say
    /// what each line was without saying what it said.
    @discardableResult
    static func tts(_ event: TTSEvent, engine: PrivacyToken? = nil, characters: Int? = nil,
                    source: PrivacyToken? = nil,
                    count: Int? = nil, total: Int? = nil,
                    bytes: Int? = nil, seconds: Double? = nil, quality: Int? = nil,
                    voice: PrivateIdentifier? = nil, status: Int? = nil, success: Bool? = nil,
                    detail: PrivacyToken? = nil,
                    error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let engine { fields.append(.init(.engine, .token(engine))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let source { fields.append(.init(.source, .token(source))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let quality { fields.append(.init(.quality, .count(quality))) }
        if let voice { fields.append(.init(.voice, .identifier(voice))) }
        if let status { fields.append(.init(.status, .count(status))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.speech, .tts, fields))
    }

    // MARK: - Reply check (Plan NA)
    //
    // The app checks what a Blind Assistant answer says before it is spoken, or while it is.
    // The sentence it checked is the assistant's half of the conversation, the question the
    // wearer's, and the reading evidence what is printed on the wearer's medicine: none of them
    // has a parameter here. Case names (the surface, the flag, what was done, why it was exempt,
    // the live provider), the sentence's length, and — for a live stop — the milliseconds of
    // audio still waiting to play, the only measure of whether the words were caught in time.

    enum ReplyCheckEvent: String {
        /// A sentence tripped a flag (`outcome` says what was done with it).
        case flagged
        /// A phrase matched and an exemption held (`reason`: `negated`, `quoted`).
        case exempted
        /// A reply's phrases were not checked (`reason`: `notEnglish`).
        case notChecked
        /// A live answer was stopped.
        case liveStopped
        /// The live model was told at the turn's end.
        case modelNoted
    }

    @discardableResult
    static func replyCheck(_ event: ReplyCheckEvent, surface: PrivacyToken,
                           flag: PrivacyToken? = nil, outcome: PrivacyToken? = nil,
                           exemption: PrivacyToken? = nil, provider: PrivacyToken? = nil,
                           characters: Int? = nil, count: Int? = nil,
                           pendingMilliseconds: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.event, .token(PrivacyToken(event.rawValue))),
            .init(.surface, .token(surface)),
        ]
        if let flag { fields.append(.init(.kind, .token(flag))) }
        if let outcome { fields.append(.init(.outcome, .token(outcome))) }
        if let exemption { fields.append(.init(.reason, .token(exemption))) }
        if let provider { fields.append(.init(.provider, .token(provider))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let pendingMilliseconds { fields.append(.init(.remaining, .milliseconds(pendingMilliseconds))) }
        return emit(.init(.speech, .replyCheck, fields))
    }

    // MARK: - Audio plumbing
    //
    // Route, format and interruption events are public operation class, and this app's audio
    // graph is genuinely hard to diagnose without them — half the hard-won behaviour in the
    // capture path was found by reading these lines off a device. Port *names* are the exception:
    // "Sam's Ray-Ban Meta" names a person and their hardware, so a device is a fingerprint
    // while its port *type* (`BluetoothLE`, `BuiltInMic`) is a token.

    enum AudioSubsystem: String {
        case wakeWord, realtime, coordinator, captureTap, captureRouter
        case recording, translation, session
    }

    enum AudioEvent: String {
        case sessionConfigured, sessionConfigureFailed, sessionFallbackActivated
        case sessionReleased, sessionDeactivated, sessionAcquireFailed
        case otherAudioPaused, otherAudioResumed, otherAudioHeld, pauseSkippedActiveCall
        case routeChanged, preferredInputSet, preferredInputFailed, noMatchingInput
        case interruptionBegan, interruptionEnded, interruptionEndedNotResuming
        case resumed, resumeFailed, resetSucceeded, resetFailed
        case engineStarted, engineStopped, engineReused, engineRebuilt, engineRestarted
        /// The interpreter moved the output between the ear and the speaker, or could not.
        case outputRouted, outputRouteFailed
        case engineRestartFailed, engineRestartedDeaf, engineStartFailed
        case emptyCaptureDiscarded
        case formatInvalid, formatNegotiated, conversionFailed
        case deviceDisconnected, deviceReconnected, deviceIgnored
        case playbackDropped, playbackCarried, playbackDiscarded
        case voiceProcessingFailed, voiceProcessingDead
        case captureStarted, clientVoiceInterrupt, modeSelected
        case leaseHeld, leaseAssumed, leaseAcquired, leaseReleased
        case leaseStale, leaseSuppressed, leaseDeactivateFailed
        // Plan GU — idle plan, turn mic hand-off, hand-back, speech gate. Counts, route tokens and
        // durations only.
        case idlePlanSelected, turnMicLive, turnMicFellBack, handedBack, handBackDeferred
        case gateOpened, gateClosed, gateAbandoned, highQualityRecordingSupport
        case engineConfigurationChanged, ownRouteChangeIgnored, replyRouteSelected
        // A consumer change asked to move the idle session, but once it settled the plan matched
        // what was applied, so nothing was re-tuned (`IdlePlanReapplyGate`).
        case idlePlanReapplySettled
        // Too many idle re-tunes lately: the next check waits; its delay in milliseconds.
        case idlePlanReapplyDeferred
        // A turn whose conversation mic is Bluetooth put on the phone, with the reason token
        // (`stoodDown`, `notWorn`, `portUnavailable`).
        case turnMicOnPhone
        // A backgrounded turn kept the live idle hands-free session as it was rather than re-tune
        // it (iOS refuses that from the background); the route token only.
        case conversationKeptIdleSession
        // A backgrounded turn handed the session back and activated it afresh in the hands-free
        // shape instead of re-tuning it in place; the route token and an outcome token
        // (`activated`, `failed`, `deferred`).
        case conversationFreshActivation
        // A follow-up took the conversation's Bluetooth mic back from the phone; the configured
        // route token and the route the follow-up landed on.
        case turnMicRetaken
        // The glasses' link or audio route went away and the idle listener carried on with the
        // input that remained, keeping the session (and the app) alive for the reconnect.
        case listenerKeptThroughLinkLoss
        // The glasses came back while the app was in the background: the live session was left
        // as it was (a re-tune is refused from there) and only its preferred input moved; the
        // route token and where the request came from (`linkReturned`, `routeReturned`).
        case sessionKeptInBackground
        // The listener would have re-tuned or restarted under a line being spoken, and waited for
        // the line to end instead; which of the two asked (`configure`, `deviceReturned`).
        case sessionLeftToSpokenLine
        // Cancelling the loudspeaker's echo in the phone's mic: what iOS made of it as a reply began
        // (`EchoCancelledInputPolicy.Outcome`), and a request it turned down.
        case echoCancelledInput, echoCancelledInputRefused
    }

    @discardableResult
    static func audio(_ subsystem: AudioSubsystem, _ event: AudioEvent,
                      owner: PrivacyToken? = nil, route: PrivacyToken? = nil,
                      device: PrivateIdentifier? = nil, detail: PrivacyToken? = nil,
                      hertz: Int? = nil, channels: Int? = nil, bytes: Int? = nil,
                      milliseconds: Int? = nil, count: Int? = nil,
                      error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.subsystem, .token(PrivacyToken(subsystem.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let owner { fields.append(.init(.owner, .token(owner))) }
        if let route { fields.append(.init(.route, .token(route))) }
        if let device { fields.append(.init(.device, .identifier(device))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let hertz { fields.append(.init(.hertz, .count(hertz))) }
        if let channels { fields.append(.init(.channels, .count(channels))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let milliseconds { fields.append(.init(.duration, .milliseconds(milliseconds))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.audio, .audio, fields))
    }

    // MARK: - Models
    //
    // A model *id* (`claude-opus-4`, `gemini-2.0-flash`) is a public catalog name and stays a
    // token. A model *configuration name* is typed by the wearer — "Work Claude", "Clinic
    // summariser" — so it is fingerprinted. Prompts, reasoning traces, completions, tool
    // arguments and server error bodies have no parameter at all: the whole turn is user content
    // and the useful diagnostics are its shape, not its substance.

    enum ModelEvent: String {
        case turnStarted, turnCompleted, requestSent, responseHeaders, contextBudget, contextRecovery
        case historyLoaded, historyCleared, compressionFailed
        // A scheduled task's run was stopped for the wearer's own turn or another write to the
        // conversation (`LLMService.sendOffConversation`); no fields.
        case scheduledRunYielded
        // The model declined to answer: `reason` is the provider's own refusal category.
        case replyDeclined
        case planLoopEmpty, planLoopCompleted, cascadeSwitched
        // Plan LP — a plan's one ask: `count` the steps it covered; how it came back as `reason`
        // (a fixed token); `revoked` grants left unspent when the plan ended. Never the steps.
        case planApprovalAsked, planApprovalAnswered, planGrantsRevoked
        // The chain started on the model that answered the last turn, not the lead it hopped
        // away from (`ModelCascadeMemory`): the configuration it started on, fingerprinted.
        case cascadeLeadDeferred
        // A fallback left out of the chain before the turn, because it could not take it: its
        // configuration fingerprinted, why as `reason` (`ModelFallbackChain.Unusable`).
        case cascadeCandidateSkipped
        // A model request stopped at the sharing gate after `requestSent` was logged for it:
        // nothing left the phone. The refusal as `error`.
        case requestWithheld
        // A request had no answer in time: sent a second time, or given up on so the chain moves.
        case firstReplyHedged, firstReplyGaveUp
        case apiError, streamError, streamRetry, requestFailed
        case toolCallsParsed, toolCallDropped, toolsPayloadRejected, yieldedToHuman
        case emptyCompletion, imageSkipped, reasoningProduced, reasoningResolved, reasoningRetried
        // A Responses turn's commentary-phase messages held back from the reply: a count and an
        // outcome token (`answered`, `toolCall`, `noAnswer`), never the text.
        case commentaryWithheld
        // Plan GC — the OpenAI endpoint a turn took, and a Responses refusal retried on Chat
        // Completions. Endpoint and reason tokens only.
        case routeSelected, routeFallback
        // Plan KZ — the provider's own web search: the policy's decision token, a refusal's
        // class and status, a resumed pause, and per response the search and source counts.
        // Tokens and counts only; never a query or an address.
        case providerSearch
        case spendCap
        // Plan NH — the daily allowance: a refusal (`refused`, `liveRefused`), a turn's charge
        // (`turnCharged`, with its seconds), and a Live session's warning and close. Tokens and
        // seconds only; never what was said.
        case dailyAllowance
        // Plan GD3 — the field-mode tool profile trimmed the declared tools: counts and a digest.
        case toolProfileApplied
        // Plan PO — Apple's on-device model. A tool on its list that didn't fit, by name (each once a
        // launch), and what the framework counts for a set of tools: how many, their tokens, the
        // instructions and tools together (`total`) and the window (`limit`).
        case appleToolNotOffered, appleWindowCounted
        // Plan IU — how much of the tool set a turn declared in full (`full`/`core`) and why
        // (`setting`/`contextShare`/`default`/`onDevice`), or tools added mid-conversation (`added`,
        // reason `lookup`/`undeclaredCall`). Counts and estimated tokens only, never a tool name.
        case toolExposure
        // A ChatGPT turn sent the account catalog's default because the saved model is not in the
        // catalog (`ChatGPTModelAvailability`): the model sent, and the saved one as the detail.
        // Both are public catalog ids. Reason `refused` when the backend turned the saved model
        // away and the turn was sent once more.
        case modelSubstituted
        // Plan GE — the conversation moved onto the phone or back; route tokens and counts only.
        case offlineHandoff, offlineTurn
        case agentSelected, catalogDiscovered, catalogUnavailable
        case classified, classificationFailed, analysisCompleted
        // Plan IE — a structured reply that came back without its tool call and was asked for
        // once more, and a turn whose thinking blocks were dropped rather than replayed over a
        // changed prefix. Model and call-site tokens and counts only.
        case structuredRetry, thinkingDropped
        // A turn used every tool round it is allowed and its wrap-up still asked for tools: those
        // calls were answered, not run. Count and provider label only.
        case toolBudgetSpent
        // A turn made the same call with the same input and got the same answer twice over, so
        // the loop stopped offering rounds and went to the wrap-up. Count and provider label only.
        case toolRepeatsStopped
        // A tool round's own words ended on a question to the technician, so the turn ended there
        // with that question as the reply (`RoundQuestion`). The round's call count and the
        // provider label only.
        case roundEndedOnQuestion
        // After a tool had answered, the model replied with a promise to look it up instead of
        // the answer (`StallReplyPolicy`); it was asked once more with the results still in
        // history. The character count of the stalled reply only.
        case stallReplyReasked
        // A reply with no words in it, on a provider that would keep it as the answer, was asked
        // for once more (`StallReplyPolicy.isSilent`). The character count of the blank reply and
        // the provider label only.
        case silentReplyReasked
        // A cloud reply on a job said something was recorded when no call this turn backed it
        // (`CloudSaveClaim`); it was asked once more. The character count of the reply and the
        // provider label only.
        case saveClaimReasked
        // A cloud reply still claimed a save nothing backed, and was said with the claim taken
        // out. The character count of the reply and the provider label only.
        case saveClaimReplaced
        // A cloud reply said something was asked, sent or set for the wearer when no call this turn
        // did it (`CloudActionClaim`): asked once more, then said without the claim. The character
        // count of the reply and the provider label only.
        case actionClaimReasked
        case actionClaimReplaced
        // Plan FG P1a — an account route's request was refused with a 401 and a refresh was
        // forced; `success` says whether a new token came back for the one retry. Provider only.
        case authRefreshRetry
        // A Field Assist job turn on Apple's on-device model: handed to another configuration
        // (`handOff`, with its provider, model id and fingerprinted name, `success` = the sentence
        // was said) or kept on the device (`stayOnDevice`, reason `offlineHandoff`/`noAlternative`).
        case onDeviceJobRouted
        // An on-device session rebuilt after a full window asked for a tool it had already run;
        // the first result was replayed instead. Tool name only.
        case toolResultReplayed
        // A record call by Apple's on-device model was not run (`AppleRecordCall`): the tool, the
        // reason (`notAsked`, `notSaid`) and how many values nobody said. `appleReplyReplaced`: its
        // reply was not said (`AppleReplyCheck`), with the verdict, the turn's calls and the reply's
        // length. Never an argument, a result or a word of either.
        case appleCallRefused, appleReplyReplaced
        // Plan KD P3 — a reply that repeated its own last part was said and kept once. The number
        // of characters removed only.
        case replyRepeatCollapsed
        // Plan KL P1 — a request fitted to the account's learned tokens-a-minute allowance: the
        // rung it took (`asSent`, `onDemandTools`, `condensedInstructions`, `shortHistory`,
        // `nothingFits`), the estimate, the ceiling and the allowance; `learned` when a refusal
        // taught one, `cleared` (with a count) when saving the models dropped stale ones.
        // `perMinuteRetry`: a refusal with figures was sent again once, fitted, on the same model.
        // Counts and tokens only.
        case perMinuteFit, perMinuteRetry
        // Plan KL P2 — a hop after tools had run: `hopAfterTools` with the decision (`restart`,
        // `carryForward`, `endTurn`) as the detail, what the tools did (`readOnly`,
        // `changedState`) as the reason, the calls that ran as the count and the error the
        // attempt failed on; and, with detail `carriedBlock`, the block a carried attempt sent:
        // results carried, cut and left out, and its length. `hopToolRan`: each tool that ran,
        // by its native name (any other is `other`), with its declared effect. Never an argument
        // or a result.
        case hopAfterTools, hopToolRan
        // A request's history held messages another provider wrote (a photo turn on the Vision
        // model, a hop, a change of model) and they were converted for it: the provider, how many
        // messages were converted out of how many sent, and the shape (`anthropic`, `openAIChat`,
        // `gemini`) as the detail. Counts only, never a message.
        case historyConverted
        // A text was too long for the model's history and kept its beginning and end
        // (`HistorySizeCap`): `historyMessageShortened` where it entered the history or was
        // restored into it (reason `entered`/`restored`), `requestShortened` in one request copy
        // held to the model's ceiling (estimated tokens before and after). `historyLargest`: the
        // largest text the history holds, at a compaction or a request trimmed for size. Each
        // carries the message's role and where the text sat as the detail (`user-text`,
        // `tool-toolResult`) and character counts; never a word of it.
        case historyMessageShortened, requestShortened, historyLargest
    }

    /// How an utterance was classified. The utterance itself, and the classifier's free-form
    /// answer when it did not fit the vocabulary, are both user content.
    enum ModelClassification: String { case respond, ignore, uncertain }

    @discardableResult
    static func model(_ event: ModelEvent, provider: PrivacyToken? = nil,
                      model: PrivacyToken? = nil, configuration: PrivateIdentifier? = nil,
                      attempt: Int? = nil, count: Int? = nil, total: Int? = nil,
                      characters: Int? = nil, tokens: Int? = nil, status: Int? = nil,
                      bytes: Int? = nil, seconds: Double? = nil, success: Bool? = nil,
                      detail: PrivacyToken? = nil,
                      reason: PrivacyToken? = nil, auth: PrivacyToken? = nil,
                      request: PrivacyToken? = nil,
                      error: SafeErrorSummary? = nil,
                      limit: Int? = nil, requested: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let provider { fields.append(.init(.provider, .token(provider))) }
        if let model { fields.append(.init(.model, .token(model))) }
        if let configuration { fields.append(.init(.configuration, .identifier(configuration))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let tokens { fields.append(.init(.tokens, .count(tokens))) }
        if let status { fields.append(.init(.status, .count(status))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let auth { fields.append(.init(.auth, .token(auth))) }
        if let request { fields.append(.init(.request, .token(request))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        if let limit { fields.append(.init(.limit, .count(limit))) }
        if let requested { fields.append(.init(.requested, .count(requested))) }
        return emit(.init(.model, .model, fields))
    }

    /// A provider refused a request (Plan IE P0): the status, the provider's own error type, the
    /// reason its message matched, which kind of credential the request carried, and the id the
    /// provider gave the request.
    ///
    /// The request id is the one field here that is not from a vocabulary this app defines. It is
    /// kept whole rather than fingerprinted because it is only useful whole — it is what the
    /// provider's support asks for — and it names one request to the provider and nothing else.
    /// The message the reason was matched against has no parameter, here or anywhere.
    @discardableResult
    static func modelRejected(_ rejection: ProviderRejection, provider: PrivacyToken,
                              auth: AnthropicAuth.CredentialKind? = nil, bytes: Int? = nil,
                              detail: PrivacyToken? = nil) -> PrivacyEvent {
        model(.apiError, provider: provider, status: rejection.status, bytes: bytes,
              detail: detail, reason: rejection.reasonToken,
              auth: auth.map { PrivacyToken($0.rawValue) }, request: rejection.requestToken,
              error: rejection.summary)
    }

    /// History compaction, which is the one model event whose whole point is a before/after pair.
    /// Four counts and a preserved-signal count say everything a compaction bug needs; the
    /// messages that were dropped or summarised are the conversation itself.
    @discardableResult
    static func modelCompaction(messagesBefore: Int, messagesAfter: Int,
                                tokensBefore: Int, tokensAfter: Int,
                                signals: Int? = nil, detail: PrivacyToken? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.messagesBefore, .count(messagesBefore)),
            .init(.messagesAfter, .count(messagesAfter)),
            .init(.tokensBefore, .count(tokensBefore)),
            .init(.tokensAfter, .count(tokensAfter)),
        ]
        if let signals { fields.append(.init(.signals, .count(signals))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        return emit(.init(.model, .modelCompaction, fields))
    }

    /// What the wearer's saved memory contributed to one assembled prompt (Plan FC P3).
    ///
    /// Counts, sizes and case names only. A memory key, a memory value, a person's name and the
    /// query that retrieved them have no parameter here — which is the same reason this is a
    /// method rather than a dictionary: the absence is enforced by the signature.
    enum MemoryContextEvent: String {
        /// A block (or a documented absence) was assembled for a prompt.
        case assembled
        /// A prompt tier took only part of the block it was handed.
        case clipped
    }

    @discardableResult
    static func memoryContext(_ event: MemoryContextEvent,
                              route: PrivacyToken,
                              availability: PrivacyToken,
                              reason: PrivacyToken? = nil,
                              stored: Int? = nil,
                              retrieved: Int? = nil,
                              included: Int? = nil,
                              characters: Int? = nil,
                              tokens: Int? = nil,
                              truncation: PrivacyToken? = nil,
                              dropped: Int? = nil,
                              clamped: Int? = nil,
                              freshness: PrivacyToken? = nil,
                              ageSeconds: Double? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.event, .token(PrivacyToken(event.rawValue))),
            .init(.source, .token(route)),
            .init(.state, .token(availability)),
        ]
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let stored { fields.append(.init(.stored, .count(stored))) }
        if let retrieved { fields.append(.init(.retrieved, .count(retrieved))) }
        if let included { fields.append(.init(.included, .count(included))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let tokens { fields.append(.init(.tokens, .count(tokens))) }
        if let truncation { fields.append(.init(.detail, .token(truncation))) }
        if let dropped { fields.append(.init(.dropped, .count(dropped))) }
        if let clamped { fields.append(.init(.clamped, .count(clamped))) }
        if let freshness { fields.append(.init(.phase, .token(freshness))) }
        if let ageSeconds { fields.append(.init(.elapsed, .seconds(ageSeconds))) }
        return emit(.init(.model, .memoryContext, fields))
    }

    /// On-device inference. Model ids here are catalog ids from the app's own model list, so they
    /// are public; the generated text, the prompt it answered and the tool arguments it produced
    /// are not. Memory figures are the reason these lines exist at all — an MLX model that will
    /// not load is diagnosed from footprint, not from what it was asked.
    enum LocalModelEvent: String {
        case downloaded, downloadCancelled, deleted, tempsSwept
        case loaded, loadFailed, unloaded, visionDemoted, imageRefused
        case generationStarted, generationCompleted, generationFailed, stalled
        /// A completion carried tool-call protocol that could not be acted on — a frame the model
        /// never closed, unparseable JSON inside one, or a bare call object with no tags. The
        /// `detail` token names the classification and the boundary it was caught at; the text
        /// itself never appears (Plan FC P1).
        case malformedOutput
        /// The prompt finished its batched prefill. Separate from `generationStarted` because
        /// prefill time and first-token latency are different diagnostics with different causes.
        case promptDecoded
        /// Plan MQ: a GGUF prefix snapshot (a cache that cannot be cut back) was saved (`detail`
        /// `saved`, `tokens` its length, `kilobytes` its size, `milliseconds` the copy), restored
        /// (`restored`, `tokens`) or could not be (`saveFailed`, `restoreFailed`). Counts only.
        case promptSnapshot
        case historyTrimmed, toolCall, reasoningProduced, tokenShape
        /// Plan MQ P1: the tool-call format the runtime inferred for the loaded model (`detail`, a
        /// format name such as `gemma4`, or `none` when the Hermes instruction is the fallback), and
        /// how a native tool loop ended (`detail` the end reason, `count` the calls run, `total` the
        /// generations). Names and counts; never a call's arguments or a result.
        case toolFormat, toolLoop
        /// Plan MQ P3: a native tool turn's definitions were fitted to the prompt budget
        /// (`LocalToolFit`): `count` kept of `total` offered, `tokens` the prompt with no history,
        /// `detail` `standard`, `compact` or `none`. Counts only.
        case toolsFitted
        /// Installed-model records (Plan DZ P0). These carry **counts only** — a compatibility
        /// descriptor's id is whatever the user typed into the model field, which makes it
        /// user-authored text rather than a public catalog token.
        case recordsMigrated, recordsMigrationDeferred, recordsMigrationFailed
        /// Acquisition pipeline. A *curated* plan names its catalog id, which is a public token; an
        /// **imported** plan names nothing — the repository the user typed is user content, and the
        /// `detail` field carries the plan's origin instead, so a log reader can still tell the two
        /// pipelines apart without the line naming anyone's repository.
        case downloadPlanned, downloadStarted, downloadRecovered, downloadFailed, installCompleted
    }

    /// `shape` is the prompt tensor's dimensions rendered as `1x842` — the diagnostic that
    /// distinguishes a text-factory model fed a batched tensor (a fatal Metal crash) from a
    /// correct load. It is numbers about the prompt, never any of it.
    @discardableResult
    static func localModel(_ event: LocalModelEvent, model: PrivacyToken? = nil,
                           vision: Bool? = nil, count: Int? = nil, total: Int? = nil,
                           characters: Int? = nil, tokens: Int? = nil, shape: PrivacyToken? = nil,
                           megabytes: Int? = nil, cacheMegabytes: Int? = nil,
                           footprintMegabytes: Int? = nil, headroomMegabytes: Int? = nil,
                           kilobytes: Int? = nil,
                           tool: PrivacyToken? = nil, detail: PrivacyToken? = nil,
                           milliseconds: Int? = nil, firstTokenMilliseconds: Int? = nil,
                           percent: Int? = nil, state: PrivacyToken? = nil,
                           error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let model { fields.append(.init(.model, .token(model))) }
        if let vision { fields.append(.init(.vision, .flag(vision))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let tokens { fields.append(.init(.tokens, .count(tokens))) }
        if let shape { fields.append(.init(.shape, .token(shape))) }
        if let megabytes { fields.append(.init(.megabytes, .count(megabytes))) }
        if let cacheMegabytes { fields.append(.init(.cacheMegabytes, .count(cacheMegabytes))) }
        if let footprintMegabytes {
            fields.append(.init(.footprintMegabytes, .count(footprintMegabytes)))
        }
        if let headroomMegabytes {
            fields.append(.init(.headroomMegabytes, .count(headroomMegabytes)))
        }
        if let kilobytes { fields.append(.init(.kilobytes, .count(kilobytes))) }
        if let tool { fields.append(.init(.tool, .token(tool))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let milliseconds { fields.append(.init(.duration, .milliseconds(milliseconds))) }
        if let firstTokenMilliseconds {
            fields.append(.init(.elapsed, .milliseconds(firstTokenMilliseconds)))
        }
        if let percent { fields.append(.init(.percent, .count(percent))) }
        if let state { fields.append(.init(.state, .token(state))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.model, .localModel, fields))
    }

    // MARK: - Conversation history

    /// Which store. Both hold text the wearer wrote or spoke, which is why they share a category.
    enum ContentStore: String { case conversations, teleprompterScripts }

    /// Thread titles and message bodies are the conversation itself. A thread *id* is a private
    /// identifier and is fingerprinted — enough to follow one thread across a session's log,
    /// not enough to name it. Persona/project ids are omitted rather than hashed: the set is
    /// small and wearer-visible, so a fingerprint would not anonymise which persona was in use.
    enum ConversationEvent: String {
        case sessionRestored, threadStarted, threadEnded, threadResumed, summaryUpdated
        case threadsDeleted, timelineRedacted
        // Plan KK P2, the timeline summary pass: counts, sizes, durations and named reasons only.
        case timelinePassSkipped, timelineSummarised, timelineMerged, timelineSummaryFailed
        case timelineSaveRefused
        // Plan KK P3: the block in a request — entries shown, estimated tokens, and whether it
        // replaced the omission note or why there was none. Never its text.
        case timelineInRequest
        // Plan LQ, conversation notes: counts, durations and named reasons only. Never the text.
        case digestSkipped, digestWritten, digestFailed, digestSaveRefused, digestPointsDropped
        case digestForgotten, digestRedacted, digestBacklog
        // Plan LU §1, private conversations: that one started and how, that one was refused and why,
        // and why one ended. Never its id, never a word of it.
        case privateStarted, privateRefused, privateEnded
        case loaded, recovered, saveSkipped, saveFailed
        case encryptionEnabled, encryptionDisabled, encryptionFailed
        case unlockFailed, locked, awaitingAuthentication
        case keyCreated, keyDeleted, fileEncrypted
    }

    @discardableResult
    static func conversation(_ store: ContentStore, _ event: ConversationEvent,
                             thread: PrivateIdentifier? = nil, count: Int? = nil,
                             characters: Int? = nil, minutes: Int? = nil,
                             tokens: Int? = nil, milliseconds: Int? = nil,
                             detail: PrivacyToken? = nil,
                             error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.store, .token(PrivacyToken(store.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let thread { fields.append(.init(.thread, .identifier(thread))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let minutes { fields.append(.init(.minutes, .count(minutes))) }
        if let tokens { fields.append(.init(.tokens, .count(tokens))) }
        if let milliseconds { fields.append(.init(.duration, .milliseconds(milliseconds))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.conversation, .conversation, fields))
    }

    /// Plan LU §1: what a private conversation did, as the one content-free line it leaves.
    enum PrivateConversationLogEvent: Equatable {
        case started(PrivateEntry)
        case refused(PrivateStartRefusal)
        case ended(PrivateEndReason)
    }

    /// The only record a private conversation leaves: that it started (and from where), that a
    /// start was refused (and why), and why it ended. Its id is never written — not even as a
    /// fingerprint — so two lines cannot be joined into one conversation.
    @discardableResult
    static func privateConversation(_ event: PrivateConversationLogEvent) -> PrivacyEvent {
        let name: ConversationEvent
        let detail: String
        switch event {
        case .started(let entry): name = .privateStarted; detail = entry.rawValue
        case .refused(let refusal): name = .privateRefused; detail = refusal.rawValue
        case .ended(let reason): name = .privateEnded; detail = reason.rawValue
        }
        return emit(.init(.conversation, .conversation, [
            .init(.event, .token(PrivacyToken(name.rawValue))),
            .init(.reason, .token(PrivacyToken(detail))),
        ]))
    }

    // MARK: - Persistence
    //
    // A store's *role* is public — there are seventeen of them and the set is fixed in this file,
    // so saying which one failed is how a persistence fault is diagnosed at all. Everything a
    // store holds is not: a memory key and its value are the facts the wearer asked to be
    // remembered, a diary line is what the agent wrote about their day, a document name is the
    // title of something they scanned, and a *filename* is frequently one of those titles with an
    // extension on it. So no method here takes a path, a name, a key, or a record.
    //
    // The salvage paths are the sharp edge and the reason this section is worded so tightly.
    // `JSONStore` backs up a blob it could not decode and then salvages what it can, and the
    // useful facts are which slot, how many records survived and how many were in the file. The
    // decode error is not one of them: a `DecodingError`'s description quotes the JSON it choked
    // on, which is the record. `SafeErrorSummary` reduces it to a case name and a coding-path
    // *depth* — never a key name, because a dictionary's keys are data.

    /// Which store. Roles, not files — every one of these is a fixed slot in the app, and a store
    /// whose name came from the wearer would have to be fingerprinted instead.
    ///
    /// `jsonBlob` is the shared load/salvage helper the JSON-backed stores route through; the slot
    /// it was working on arrives as `slot`, and a test pins that every call site passes a literal
    /// from a fixed set rather than a value.
    enum StoreName: String {
        case jsonBlob
        case semanticMemory, brain, ragDocuments, agentDocuments
        case conversationIndex, conversationRecall
        case evolvedSkills, usage, playbooks, operationJournal
        case readingSessions, studyDecks, recordedSessions, skillPacks, skillHub
        /// Installed recipe add-ons (Plan GF): failures only, never an id or a file.
        case addOns
        case offlineQueue, homeGrid
        /// The parking spot file and its sign photos. Failures only — a spot is a place the wearer
        /// was, and it never reaches a log line.
        case parking
        /// Reviewed tool-definition digests per server, and the versioned consent register. Both
        /// hold one-way digests and closed-vocabulary fields only.
        case toolDefinitionDigests, consentRecords
        /// Per-class scoped keys and the erasures that destroy them. The class name is one of two
        /// fixed values and the counts are how many files went; no key material and no filename.
        case scopedKey
        /// The durable record of completed erasures, replayed when a store reappears. Entry ids
        /// and counts only — the subject an entry names never reaches a log line.
        case erasureLedger
        /// The retention sweep. Target ids come from a closed vocabulary (`RetentionTargetID`) and
        /// the counts are how many records went; the records themselves never appear, which is the
        /// whole reason retention exists.
        case retention
        /// A coordinated erasure walk. What is recorded is how many stores completed of how many
        /// were walked — never the subject, whose whole point is that they are being forgotten.
        case subjectErasure
        /// The handovers an expert was sent (Plan KM P2): whether one was added or replaced, how
        /// many photos, how many clocks a relaunch recovered. Never an organisation, a job or a name.
        case assistingHandovers
        /// Suppliers added from their in-store cards (Plan NS P5): a card refused or kept on a
        /// refresh, by the failure's name (`declined` with a detail like `badSignature`). Never a
        /// card id, a supplier's name or a link.
        case supplierCards
        /// The expert's own ledger of the time replies they sent (Plan KM P4): how many rows, and
        /// failures. Never an organisation, a job or a minute figure.
        case expertLedger
        /// Kept caption sessions (Plan KP P5): how many lines a kept session had, how many expired
        /// or were cleared, and failures. Never a word of what was said, a speaker or a time.
        case captionSessions
        /// Meeting notes the model writes, and the owed ones waiting for it (Plan MX P4–P6): how
        /// many action items, how many calls, how many lines or characters of transcript, a fixed
        /// reason token, and failures. Never a word of what was said, a title or a name.
        case meetingNotes
        /// The people tool's notes (Plan LN decision 4): opened, migrated off the preferences
        /// domain, saved, and failures. Never a name or a note.
        case socialContext
    }

    /// Which pool a memory belongs to. The namespace behind this is a persona id — a small,
    /// wearer-visible set — so which *pool* was written survives and which persona does not, per
    /// the plan's rule against hashing a low-entropy dictionary.
    enum StoreScope: String { case global, persona }

    enum StoreEvent: String {
        case opened, openFailed, queryFailed
        case loadFailed, readFailed, unreadablePreserved, preserveFailed
        case saved, saveFailed, saveSkipped
        case backedUp, backupFailed, salvaged, blobUndecodable
        case recordWritten, writeFailed, cleared, evicted, deleteFailed
        case migrated, legacyRetired, legacyRetireFailed
        case ingested, reembedded, appended, recovered
        /// A vault manual indexed, and a question embedded for a vault search (Plan IV P4): how
        /// many chunks, which model family, how long. Never a title or a question.
        case indexed, queryEmbedded
        /// A script's embedding model asked for from Apple, and whether it landed (Plan JY P1):
        /// which script, how long. Also the chosen manual-search model found missing, and why, and
        /// back, and after how long (Plan IV P4): its family and an `EmbeddingUnavailability`.
        /// Never a document or a question.
        case modelRequested, modelArrived, modelUnavailable
        /// A vault re-index (Plan IV P4): held on the better index while the chosen model is
        /// missing, that hold ended, or given up for the next model down (how many vaults, which
        /// family); and paused for a live turn, then carried on (how far it had got). Never a
        /// vault, a title or a question.
        case reindexHeld, reindexReleased, reindexFellBack, reindexPaused, reindexResumed
        /// A manual lookup over manuals in more than one language, searched once per language
        /// (Plan JY P2): how many languages, how many rewrites, whether it answered. Never a
        /// question or a passage.
        case searchedByLanguage
        /// A reply's cited manual page replaced with the page of the same manual, among the
        /// passages the model was given, that holds the cited words (Plan KR follow-up): how many
        /// pages changed, of how many citations weighed. Never a title, a page or a word.
        case citationPageCorrected
        /// A distillation pass over the knowledge graph: how many rows it changed, of how many
        /// considered. Counts only — which fact was promoted or retired is the wearer's content.
        case distilled
        /// A relation refused by the closed vocabulary. The count is the whole event: the
        /// rejected string came from free text, so it is counted in memory and never logged.
        case dropped
        /// A write the memory gate would not keep (Plan LN): `detail` is the category
        /// (`MemorySensitivity.Category`) — never the fact, the key or who it was about.
        case declined
        /// Memory brought from another assistant (Plan NZ): `importApplied` carries how many rows
        /// ended one way (`count`) and the outcome's name (`detail`: kept, keptLocalOnly,
        /// alreadyKnown, refused, didNotFit, failed, forgotten); `importRemoved` how many rows
        /// one import's undo took back. Never a fact, a key or the import's id.
        case importApplied, importRemoved
    }

    @discardableResult
    static func store(_ store: StoreName, _ event: StoreEvent,
                      slot: PrivacyToken? = nil, scope: StoreScope? = nil,
                      count: Int? = nil, total: Int? = nil, characters: Int? = nil,
                      bytes: Int? = nil, detail: PrivacyToken? = nil,
                      error: SafeErrorSummary? = nil, durationMs: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.store, .token(PrivacyToken(store.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let durationMs { fields.append(.init(.duration, .milliseconds(durationMs))) }
        if let slot { fields.append(.init(.slot, .token(slot))) }
        if let scope { fields.append(.init(.scope, .token(PrivacyToken(scope.rawValue)))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.store, .store, fields))
    }

    // MARK: - Import / export / sync
    //
    // The boundary crossings. A manifest count, a format class, a byte size and a retry tier are
    // public; an entry name, an archive path and a queued operation's payload are not.
    //
    // Skill identity is the judgement call here and it goes the strict way: a hub skill's slug and
    // a pack's id are community-authored, chosen by whoever published them and installed because
    // the wearer went looking for that subject, so they are fingerprinted rather than kept. The
    // *version* stays a token — it is published metadata that says nothing about who installed it.

    enum TransferChannel: String {
        case skillPack, skillHub, agentExport, recordingFile, spotlightIndex, offlineSync
        /// A recipe add-on installed, edited, removed or run (Plan GF). Its id is community-authored,
        /// so it is fingerprinted like a pack's; the version is published metadata.
        case addOn
        /// The out-of-process `URLSession` the model hub downloads through. Its session
        /// identifier is app-chosen and its file is a model weight, so neither is named.
        case backgroundDownload
        /// The wearer exporting the diagnostic ring. The bundle's own contents are structured
        /// events that were already logged, so the lifecycle is what is recorded here: a lease
        /// made, shared, released, or scavenged after a crash. Never the file, never its bytes.
        case diagnosticsExport
        /// A HECA safety-assessment PDF, by its lease. The report names a worksite and its
        /// hazards, so as with every other export only the lifecycle is recorded.
        case safetyExport
        /// A Field Assist session's audit JSON and work-order PDF, by their leases. The record
        /// names a customer, an asset and an engineer; the lifecycle is all that is logged.
        case fieldSessionExport
        /// An expert's time reply to a handover (Plan KM P2), by its lease. The reply names a job
        /// and an organisation; only the lifecycle is logged.
        case assistingReply
        /// A report from the report screen (Plan NO), by its lease, and Mail opening with one. It
        /// can hold conversations, so only the lifecycle is logged: never who it's addressed to.
        case reportExport
        /// The company vault pass (Plan LR): why it ran, the list it read, what each vault and
        /// manual waited for, and how each download ended. A vault id and a manual's file name are
        /// the company's own words, so both are fingerprinted; the reason, the hold and the error
        /// are closed vocabularies, and sizes are byte counts.
        case companyVault
        /// The company's profile (Plan ND): a copy older than the one applied refused, a conditional
        /// fetch that found nothing new, a new generation held for an open job, and what device
        /// management delivered (P3). `version` is the generation, a number the signer assigns;
        /// `operation` is a closed vocabulary; `count` is how many keys were ignored, never their
        /// names. Nothing else is recorded.
        case companyProfile
        /// A job the office sent over its connection, on its way to the technician's review: what
        /// became of raising it, and how its review ended. `item` is the transport message id,
        /// fingerprinted; `count` is the office's sequence number; `operation` names what a busy
        /// review was showing, or which step refused or failed. Never the job or its file.
        case officeJob
        /// Memory brought from another assistant (Plan NZ): a pasted list or an export read
        /// on the phone. `operation` is the layout recognised or the named reason it was not;
        /// `count` is how many candidate facts, `total` how many conversations were counted.
        /// P2 reads the conversations for suggestions: `conversationsRead` (`operation` whose export,
        /// `count` conversations, `total` skipped as of no known shape), `conversationsFailed`
        /// (`operation` the named reason), and `surveyed` (`operation` the kind of suggestion,
        /// `count` how many, `total` conversations surveyed). Never a file name, a line or a title.
        /// P3 makes a tour or a project from one conversation: `drafted` (`operation` how the stops
        /// were found, `count` stops, `total` other documents), `modelAsked` (`count` characters
        /// sent, `total` replies), `modelAnswered` (`count` stops accepted, `total` dropped),
        /// `modelRefused` and `modelFailed` (`operation` the named reason), and `made`
        /// (`operation` tour or project, `count` stops, `total` documents).
        case assistantImport
        /// Plan OK P4: the wearer's model asked to look for bookings in one of a tour's documents:
        /// `modelAsked` (`count` characters sent), `modelAnswered` (`count` bookings accepted,
        /// `total` dropped), `modelRefused` and `modelFailed` (`operation` the named reason). Never a
        /// document's name or a word of it.
        case tourBookings
    }

    enum TransferEvent: String {
        case installed, removed, imported, quarantined, catalogueEmpty
        case exported
        case fileFailed, copyFailed
        case donationFailed, purgeFailed
        case attemptsExhausted, permanentlyFailed
        case sessionResumed, sessionCompleted
        case shareStarted, shareEnded, released, scavenged
        /// A company vault pass began (`operation` is why) and ended (`count` failures, `total`
        /// holds).
        case passStarted, passEnded
        /// The company's vault list was read (`count` vaults, `total` manuals), or could not be
        /// (`operation` says which step).
        case listRead, listFailed
        /// A vault's changes wait (`operation`: job, wifi, space or newerApp).
        case held
        /// One manual downloaded, checked and opened, or not (`error` says why).
        case manualArrived, manualFailed
        /// Plan ND: a profile copy older than the generation applied was refused; the profile's
        /// address answered that its copy is the generation asked about.
        case staleRefused, notModified
        /// Plan ND P3, device management: a delivered profile enrolled the phone, renewed the one in
        /// force, or replaced another company's (`managedMoved`); `orgProfile` was missing once
        /// (`managedAbsent`) or confirmed gone and the phone left (`managedLeft`); the dictionary
        /// carried keys this build does not read (`count`), or values it could not (`operation`
        /// names which); the address could not be fetched, or the delivery was refused.
        case managedEnrolled, managedRenewed, managedMoved, managedAbsent, managedLeft
        case managedIgnoredKeys, managedUnreadable, managedFetchFailed, managedRefused
        /// An office job's review: raised, held off by another review (`operation` says which),
        /// already on this phone, refused (`operation`: `import` or `notTheJobSent`), not raised
        /// because a step failed (`operation`, `error`); and answered or put aside.
        case reviewRaised, reviewBusy, reviewHeld, reviewRefused, reviewFailed
        case reviewAnswered, reviewPutAside
        /// Plan NZ P2: an export's conversations read (or not) and surveyed for suggestions.
        case conversationsRead, conversationsFailed, surveyed
        /// Plan NZ P3: a tour or a project drafted from one conversation, the model asked to find
        /// its stops (or refused, or failed), and the project made.
        case drafted, modelAsked, modelAnswered, modelRefused, modelFailed, made
        /// Plan NZ P6: a trip added to a tour already here, and one such addition taken back.
        case joined, joinRemoved
    }

    /// `operation` is a queued op's kind — `OfflineQueue.OpKind`, a fixed enum — and never its
    /// payload. `item` is an op id or a skill identity, fingerprinted. The sink's failure `reason`
    /// is free-form prose composed by whatever refused the operation, so it has no parameter.
    @discardableResult
    static func transfer(_ channel: TransferChannel, _ event: TransferEvent,
                         item: PrivateIdentifier? = nil, version: PrivacyToken? = nil,
                         operation: PrivacyToken? = nil, signed: Bool? = nil,
                         count: Int? = nil, total: Int? = nil, attempt: Int? = nil,
                         bytes: Int? = nil,
                         error: SafeErrorSummary? = nil, durationMs: Int? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.channel, .token(PrivacyToken(channel.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let durationMs { fields.append(.init(.duration, .milliseconds(durationMs))) }
        if let item { fields.append(.init(.item, .identifier(item))) }
        if let version { fields.append(.init(.version, .token(version))) }
        if let operation { fields.append(.init(.operation, .token(operation))) }
        if let signed { fields.append(.init(.signed, .flag(signed))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let total { fields.append(.init(.total, .count(total))) }
        if let attempt { fields.append(.init(.attempt, .count(attempt))) }
        if let bytes { fields.append(.init(.bytes, .count(bytes))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.transfer, .transfer, fields))
    }

    // MARK: - Devices and surfaces
    //
    // The glasses link is the app's central operational fact and the reason most of these lines
    // exist: "the Connect button does nothing" is diagnosed from registration states, device-list
    // transitions and Bluetooth route changes, none of which describe the wearer.
    //
    // What does describe them, and is therefore absent: the **device id** (it names a particular
    // pair of glasses on a particular face — it arrives fingerprinted or as a count), the
    // **Info.plist credentials** the SDK bootstrap used to dump verbatim (a client token is a
    // secret, an app id and a team id name the developer account, and a universal-link scheme is
    // the app's own callback door), the **command payload** a watch or a car sends, and the
    // **content a surface was asked to show** — a HUD card, a CarPlay row, a Live Activity's
    // state are all composed from the conversation.
    enum DeviceSurface: String {
        case glasses, watch, carPlay, liveActivity, hud, nowPlaying, sdk
        /// Plan MZ: the smart ring.
        case ring
        /// Plan OF: a Bluetooth controller. `connected` / `disconnected` with how many there are,
        /// and `commandHandled` for a button that has an action (`command`: the button, `state`:
        /// what it did). A key with no action is never logged.
        case controller
    }

    enum DeviceEvent: String {
        case configured, unavailable, unsupported, configProblem
        case registrationState, registrationStarted, registrationFailed, registrationDropped
        case alreadyRegistered
        case connected, disconnected, reconnected, idle, active
        case deviceListChanged, deviceListEmpty
        case autoSleepArmed, autoSleepFired
        case sessionActivated, sessionInactive, sessionDeactivated, activationFailed
        case commandReceived, commandUnknown, commandHandled
        case started, stopped, ended, staleEnded, startFailed, notEnabled, alreadyRunning
        case renderFailed, claimed, released
        case telemetryBlocked
        /// HX P1. What the connected glasses' device state reads, each time it changes: the
        /// compatibility case, and the thermal level. `state` is the app's own case name.
        case compatibilityRead, thermalRead
        /// HX P3. `reachabilityRead` is the diagnosis of why the glasses are or are not connected,
        /// each time it changes, with the number of devices listed. `cameraPermissionRead` is the
        /// Meta camera permission's status each time it changes. `state` is the app's own case
        /// name in both.
        case reachabilityRead, cameraPermissionRead
        /// Temple taps' Now Playing claim. `claimLapsed` is a standby claim found with its silent
        /// player stopped (`state` = the mode, `reason` = what asked for the check), taken afresh
        /// unless one was just taken; `claimChecked` is a re-check after a tap's action or a
        /// deferred hand-back that found the claim live, with the shared session's shape
        /// (`detail`, e.g. `playAndRecord-mixable`). `commandDropped` is a media command that
        /// arrived and fired nothing; `state` is why (`notClaimed`, `disabled`, `coalesced`,
        /// `unmapped`, `debounced`) and `command` the command's name. `released` carries the
        /// condition that won in `state`. `pairedResume` in `commandDropped` is the `play` half of a
        /// pause-then-play pair under `StandbyClaimPolicy.pauseThenResume` (Plan LT §4).
        case claimLapsed, claimChecked, commandDropped
        /// Plan LT §4. Under `StandbyClaimPolicy.pauseThenResume`, the standby claim's silent player
        /// paused on a tap (`claimPaused`) and resumed after the delay or on the next command
        /// (`claimResumed`), with the shared session's shape in `detail`.
        case claimPaused, claimResumed
        /// The Music app did not say what is playing within the read's limit. Commands to its player
        /// are refused until the read comes back.
        case readTimedOut
        /// Plan LT §7. The glasses read as taken off before this connection had read them worn,
        /// so the doff grace was not started.
        case doffBeforeDon
        /// Plan GM. A glance surface (a map card) the watch push refused: `reason` is the codec's
        /// case (`overBudget`, `encodingFailed`) and `count` the encoded bytes. Nothing about the
        /// card itself — no place name, no coordinate.
        case surfaceRefused
        /// Plan KS. The watch's `today` value refused by its codec: `reason` is the case
        /// (`overBudget`, `encodingFailed`), `count` the encoded bytes. Nothing about the day — no
        /// title, place, time or temperature.
        case todayRefused
        /// Plan KP §2. An answer card's page turn or press dropped because another frame (a
        /// notification, a clear) was enqueued after it was issued. `count` is how many frames
        /// came in between. Nothing about the card itself.
        case hudPageTurnStale
        /// A press of Cancel on the lens's Thinking card (`HUDTurnState`): `state` = `tooSoon` (inside
        /// the grace after the card changed, so dropped), `armed` (the first press: the card asks
        /// for a second), `confirmed` (the question was cancelled) or `expired` (no second press,
        /// the card went back to Cancel). Nothing about the question.
        case turnCancelPress
        /// Plan KP §8. `displaySessionRead` is the Meta display session's own state each time it
        /// changes (`state` = the app's case name: `paused`, `started`, …). `availabilityRead` is
        /// whose the Display is each time that reading changes (`state` = `ours`, `inUse` or
        /// `off`; `detail` = the session state behind it, `-refused` when a start was refused).
        /// Case names only; nothing about what was, or was not, shown.
        case displaySessionRead, availabilityRead
        /// How the Display capability's start ended before the first send (`DisplayStartWait`):
        /// `state` = `started`, `stopped` or `timedOut`; `count` = milliseconds waited. Also
        /// `state` = `stoppedUnderSession` when the Display stopped while its session carried on
        /// (a photo crossing). `detail` = `retired` for the wait on a Display we let go of, before a
        /// new one is added on the same session (`stopped` or `timedOut`). Case names and a
        /// duration only.
        case displayCapabilityRead
        /// Plan KP §5, the band check. `bandCheckStarted` carries the display backend's token in
        /// `state`; `bandCheckRefused` why it didn't start (`reason`: `hudOff`, `displayOff`,
        /// `displayInUse`, `taskRunning`); `bandCheckEnded` how it ended (`state`: `finished`,
        /// `stopped`, `timedOut`, `interrupted`) and the lessons passed (`count`). Case names and a
        /// count only.
        case bandCheckStarted, bandCheckRefused, bandCheckEnded
        /// Plan KV §4, the page on the lens. `lensPageOpened` carries why the view opened in
        /// `state` (`requested`, `automatic`, `answer_card`) and the display backend's token in
        /// `detail`; `lensPageRefused` why a page didn't reach the lens (`reason`: `inUse`, `lens`,
        /// `render`, `send` — handed over but the glasses never took it); `lensPageClosed` the route in `state`. Case names only — never the page, its
        /// text or its pixels.
        case lensPageOpened, lensPageRefused, lensPageClosed
        /// Build 770, how the wearer moved through the page view. `lensPagePressed` is one press:
        /// the button or block's name in `state` (`read`, `rows`, `whole`, `back`, `row`…), where it
        /// came from in `command` (`lens`, `phone`), the view it was made on in `detail` (`whole`,
        /// `closeUp`, `zoomed`, `rows`, `reading`, `cue`), and `reason` = `openingPress` when a
        /// stray first press on Rows or Read it opened the close-up instead (`LensOpeningPress`).
        /// `lensPageShown` is a frame handed to the lens: its view in `state`, `detail` = `band`
        /// for one a band swipe drew, `controller` for one a controller's arrow did. Case names only — never a label, the page or its text.
        case lensPagePressed, lensPageShown
        /// Plan JV P1, voice invocations (flagged TestFlight builds only). `voiceInvocationStream`
        /// is a per-device stream starting, failing to start or stopping (`state`: `started`,
        /// `startFailed`, `stopped`; `reason`: why it stopped or the failure's case). A request is
        /// `voiceInvocationReceived` (`state`: the app's run state, `detail`: `locked`/`unlocked`)
        /// and then `voiceInvocationAnswered` (`state`: the outcome's case, `reason`: the refusal,
        /// `success`: how it was answered, `count`: milliseconds to the answer). `voiceInvocationError`
        /// is the stream's own error (`reason`: its case). Case names and numbers only; the device
        /// is never named and nothing the wearer said is known to the app.
        case voiceInvocationStream, voiceInvocationReceived, voiceInvocationAnswered, voiceInvocationError
        /// Plan JV P2, the Inputs probe (flagged TestFlight builds only). `inputsProbeStarted` is
        /// a run beginning (`count`: the glasses' battery, absent when not known);
        /// `inputsProbeRefused` a Start that did nothing (`reason`: its case); `inputsProbeInput`
        /// one input (`state`: its kind with direction or press type, `detail`: its source,
        /// `count`: milliseconds since the run started, `success`: the wearer's audio playing);
        /// `inputsProbeState` and `inputsProbeError` the capability's state and errors (`state`
        /// / `reason`: the case); `inputsProbeStopped` the end (`reason`: why, `count`: seconds,
        /// `detail`: the battery). Case names and numbers only; no coordinates, and the device is
        /// never named.
        case inputsProbeStarted, inputsProbeRefused, inputsProbeInput, inputsProbeState, inputsProbeError
        case inputsProbeStopped
        /// Plan NB, the band's motion (flagged TestFlight builds only). `motionProbeStarted` and
        /// `motionProbeRefused` (`reason`: its case) a Start; `motionProbePrompt` a prompt's window
        /// opening (`state`: the prompt) or closing (`state`: the prompt, `count`: band samples in
        /// it, `success`: the phone's volume changed); `motionProbeError` a failure (`reason`: its
        /// case); `motionProbeStopped` the end (`reason`: why, `count`: seconds). `lensWristChannel`
        /// the page view's Motion opening or closing (`state`: `active`, `failed`, `stopped`;
        /// `reason`: the failure's case; `count`: samples heard). Case names and counts only; never
        /// a sample, an angle stream or a device's name. `lensBandChannel` the page view's Inputs
        /// the same way (`state`: `active`, `failed`, `ended`; `reason`: the failure's case, or
        /// `sessionEnded` / `inputsEnded`); build 799 counted four failures and kept no reason.
        case motionProbeStarted, motionProbeRefused, motionProbePrompt, motionProbeError, motionProbeStopped
        case lensWristChannel, lensBandChannel
        /// Plan OD, the capture button (flagged TestFlight builds only). `captureButtonChannel` its
        /// Inputs opening or closing as `lensBandChannel` does (`state`: `active`, `failed`,
        /// `ended`; `reason`: the failure's case, or `sessionEnded` / `inputsEnded`);
        /// `captureButtonPress` a press (`state`: `shortPress` / `doublePress` / `hold`, `reason`:
        /// what it did, as the temple taps log it). `captureButtonSession` is the channel's session
        /// pausing or carrying on (`state`: `paused` / `started`), which is how a touchpad tap
        /// shows, and `captureButtonTap` what the pause came to (`state`: the effect, or `left.`
        /// and why). Case names only.
        case captureButtonChannel, captureButtonPress, captureButtonSession, captureButtonTap
        /// Plan MZ, the smart ring. `ringPaired` (`success` false when the ring was found through
        /// another app's connection), `ringForgotten`, `ringSynced`, `ringStepSkipped` (`state`: the
        /// sync step's name), `ringStoredHistory` (`count`: chunks, `success`: the end marker came),
        /// `ringMeasured` (`detail`: the measurement's kind, `success`: a value came),
        /// `ringWriteRefused` (`reason`: why Health refused), `ringUnknownPacket` (nothing else: not
        /// even the opcode), `ringTrigger` (`state`: fired, ignored or refused, `reason`: why ignored
        /// or refused, `success` on a refusal: the notice was posted), `ringRestored` (iOS handed
        /// the link back after relaunching the app; `count`: rings restored, `state`: the paired
        /// ring's link — `connected`, `connecting` or `none`) and `ringRelaunch` (the app was
        /// launched for the ring's link). Case names and counts only: never a reading, an address,
        /// an identifier or a packet's bytes.
        case ringPaired, ringForgotten, ringSynced, ringStepSkipped, ringStoredHistory, ringMeasured
        case ringWriteRefused, ringUnknownPacket, ringTrigger, ringRestored, ringRelaunch
        /// A press of "Update Glasses App" or "Update Glasses Firmware" (`GlassesUpdateScreen`).
        /// `updateScreenPressed` is logged as the button is pressed (`state`: `glassesApp` or
        /// `firmware`). `updateScreenResult` says how the press ended (`state`: the screen,
        /// `reason`: `opened`, `sdkUnavailable` or `failed`, `success`, `error`: the SDK's
        /// error case). Case names only.
        case updateScreenPressed, updateScreenResult
    }

    /// `state` is a registration or activation state — a small fixed SDK vocabulary. `command` is
    /// a *known* command name from the app's own watch/car protocol; an unrecognised one is
    /// reported as `commandUnknown` with no name, because an unknown command is text that arrived
    /// from a peer. `reason` and `detail` are the app's own fixed tokens (a cause, an audio-session
    /// shape). `item` is a system-generated activity id, fingerprinted.
    @discardableResult
    static func device(_ surface: DeviceSurface, _ event: DeviceEvent,
                       state: PrivacyToken? = nil, command: PrivacyToken? = nil,
                       reason: PrivacyToken? = nil, detail: PrivacyToken? = nil,
                       item: PrivateIdentifier? = nil, count: Int? = nil,
                       minutes: Int? = nil, success: Bool? = nil,
                       error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.surface, .token(PrivacyToken(surface.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let state { fields.append(.init(.state, .token(state))) }
        if let command { fields.append(.init(.command, .token(command))) }
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let item { fields.append(.init(.item, .identifier(item))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let minutes { fields.append(.init(.minutes, .count(minutes))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.device, .device, fields))
    }

    // MARK: - Scheduled and delivered agent work
    //
    // A scheduled task's *name* is the wearer's instruction to their agent ("check whether the
    // clinic replied"), a queued notification's body is what the agent found, and the summary the
    // queue speaks is the same content one transform later. All three are user content and none
    // has a parameter. What survives is which channel, which lifecycle event, how many items were
    // involved, how long a result was, and the model that ran — a catalog id, public.
    //
    // Persona identity is omitted rather than fingerprinted, on the batch-2 precedent: the set is
    // small and wearer-visible, so a stable hash of "the persona used most" anonymises nothing.

    enum AgentChannel: String { case scheduler, notifications, session, playbook, background, relay }

    enum AgentEvent: String {
        case started, stopped, checkScheduled, onboardingRun
        case taskStarted, taskCompleted, taskFailed, taskDeferred, taskProducedNothing
        // Plan LM P3 — a prompt task's failure streak and its one warning. `reason` is the run's
        // fixed status token (`failed.offline`), `count` the streak. Never the task's name.
        case taskBackedOff, taskWarned
        // Plan IW P2 — goal check-ins: how many ran in a cycle and whether any was said. Never the
        // goal, which is the wearer's words.
        case goalCheckInsRan
        case personaSwitched, modelSwitched, modelRestored
        case queued, pruned, deliveryStarted, deliverySkipped, deliveredViaSession
        case awaitingOperator, summaryFailed, injectionDeferred
        case dispatchedWithoutFrame, replanned, yieldedToHuman
        // Plan FE P0 — remote-agent contact. `endpointRefused` counts an HTTP error answer (its
        // body is endpoint content and is never quoted); `contactLost` records that we stopped
        // polling a run, with the reason as a fixed token — never a verdict on the run itself.
        case endpointRefused, contactLost
        // Plan FE P4 — result delivery. `resultDelivered` records how playback of a result summary
        // actually ended (a fixed outcome token, never the words); `resultReplayed` that the wearer
        // asked to hear one again; the ack pair whether the endpoint was told. The delivery-record
        // pair covers the crash-window store failing to read or write.
        case resultDelivered, resultReplayed, resultAcknowledged, resultAckFailed
        case deliveryRecordReadFailed, deliveryRecordWriteFailed
        // Plan LM — the shared background wake. `reason` is a fixed token (a trigger, a submit
        // failure kind); `count` how many participants ran; `seconds` how long the pass took.
        // Never what a participant found.
        case backgroundRegistered, backgroundWake, backgroundCompleted, backgroundExpired
        case backgroundRequested, backgroundRequestCancelled, backgroundRequestFailed
        // Plan LM P2 — a notification button press, routed or dropped. `reason` is the category id.
        case notificationActionRouted, notificationActionUnhandled
        // Plan LP — a new job while one runs: passed to the running job as a follow-up, the
        // running job stopped to start the new one, or left running at the wearer's word; and a
        // job's blocker coming round again (`count` how many times). Never the words.
        case followUpSteered, runReplaced, replaceDeclined, blockerRecurred
        // Plan OB P2: the wearer's agent addresses. `count` is how many new messages came. Never an
        // address, its name, a secret or a message.
        case relayCheckedIn, relayCheckInFailed, relayMessageUnreadable
    }

    /// `priority` and `reason` are fixed app enums (`AgentNotification.Priority`, the dispatcher's
    /// no-frame reason). A model-authored reason string — the one a `yield_to_human` or a playbook
    /// `replan` carries — is model output about the wearer's task, so it arrives as `characters`.
    @discardableResult
    static func agent(_ channel: AgentChannel, _ event: AgentEvent,
                      model: PrivacyToken? = nil, priority: PrivacyToken? = nil,
                      reason: PrivacyToken? = nil, count: Int? = nil, characters: Int? = nil,
                      minutes: Int? = nil, seconds: Double? = nil,
                      error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [
            .init(.channel, .token(PrivacyToken(channel.rawValue))),
            .init(.event, .token(PrivacyToken(event.rawValue))),
        ]
        if let model { fields.append(.init(.model, .token(model))) }
        if let priority { fields.append(.init(.priority, .token(priority))) }
        if let reason { fields.append(.init(.reason, .token(reason))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let minutes { fields.append(.init(.minutes, .count(minutes))) }
        if let seconds { fields.append(.init(.elapsed, .seconds(seconds))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.agent, .agent, fields))
    }

    // MARK: - Purchases

    /// A product id is this app's own published catalog entry, so it is a token — which product
    /// failed to unlock is the entire content of a purchase bug report. Nothing else from a
    /// transaction appears: no receipt, no transaction id, no account, no price, no territory.
    enum PurchaseEvent: String {
        case catalogLoaded, catalogFailed
        case activated, cancelled, pending, resultUnknown, failed
    }

    @discardableResult
    static func purchase(_ event: PurchaseEvent, product: PrivacyToken? = nil,
                         count: Int? = nil, error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let product { fields.append(.init(.product, .token(product))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.commerce, .purchase, fields))
    }

    // MARK: - App lifecycle
    //
    // The app entry point's own chatter: process transitions, the listening master switch, turn
    // bookkeeping and the routing decisions above a turn. Most of what was here before was
    // progress narration and is simply gone; what remains is the handful of facts that make a
    // "why did it not listen / why did it pick that model / why did nothing happen" report
    // answerable.
    //
    // A turn's *text* never appears in any of it: not the transcript, not the utterance an
    // admission policy held or rejected, not a voice command's wording, not a direct tool call's
    // result, and not the answer that was spoken back.

    enum AppEvent: String {
        case loggingActive, sdkConfigured, sdkUnavailable
        case backgrounded, foregrounded, becameActive
        case backgroundOptimized, backgroundOptimizationSkipped, foregroundRestored
        case listeningEnabled, listeningDisabled, micMuted, micUnmuted
        /// The end of a turn left the mic shut for a condition that can clear on its own, and a
        /// bounded re-arm is now waiting on it; then whether that re-arm opened the mic or ran out
        /// of attempts. `detail` carries the skip reason.
        case listeningRearmScheduled, listeningRearmed, listeningRearmAbandoned
        case conversationCleared, conversationEnded
        /// The assistant was told to go to sleep, or woken. `detail` is what asked: "voice",
        /// "live", "settings", "siri", or "button" and the like for a waking.
        case assistantAsleep, assistantAwake
        /// A `new_topic` tool call whose turn was not a reset request. Nothing was cleared.
        case conversationResetRefused
        /// A live session's finished wearer turn was a bare "new topic" the model had not acted on,
        /// and the backstop asked for the reset. `state` is `requested` or `absorbed` (the turn had
        /// already been reset, by the model's own call).
        case liveNewTopicBackstop
        case turnCancelled, responseCancelled, playbackStopped, alreadyProcessing
        case utteranceHeld, utteranceRejected, utteranceStaleDropped
        case bargeIn, consentAnsweredByVoice
        /// Cloud AI Sharing was answered, or a permission withdrawn. `detail` is "allowed",
        /// "notNow" or "withdrawn", `state` the use (`CloudProcessingScope`), `provider` the
        /// provider when the app knows the address, and `item` the address, fingerprinted.
        case sharingAnswered
        case voiceCommandHandled, voiceCommandDemoted, intentIgnored
        case turnClassified, directToolAnswered, directToolFellBack, turnCompleted
        case modeSwitchRedialed, modeSwitchRedialFailed
        /// Plan HY P0: a mode switch left the conversation's handover block on the target session.
        /// `characters` is the block's length; the turns themselves never appear.
        case modeSwitchSeeded
        case fieldSessionStarted, fieldSessionEnded
        case operationSettledLate, chatReadbackUnconfigured, powerPosture
        case quickDisconnect
        case screenAppeared, screenDisappeared, tabSelected, listUpdated, memoryWarning
        /// A list's data repeats a row id (`RowIdentity`). `detail` is the screen's file token and
        /// `count` how many rows repeat; never the ids.
        case listRowsRepeated
        /// Crash notes the system delivered (`CrashNote`): `count` new ones kept. Nothing of the
        /// crash itself; the note stays on the phone.
        case crashNoteReceived
        /// Plan KR P5: a Direct turn's background time — `detail` is "began", "ended", "expired"
        /// or "replyWaiting" (the reply finished unspoken while the app was away).
        case turnBackgroundTime
        /// Plan LA: the quiet-ending verdict for a Direct turn. `detail` is "quiet" or the speak
        /// reason ("lookup", "notAllDone"…); `count` the tool calls judged. Never words.
        case quietTurnJudged
        /// Plan LA: "what was that?" replayed a quiet turn's reply. `characters` is its length.
        case quietTurnReplayed
    }

    /// `detail` and `state` are fixed app vocabularies — a routing tier, a command label, a power
    /// posture, a mode. `item` is a Field Assist vault identity, fingerprinted: a vault id names
    /// the customer whose procedures are loaded, which is the one identifier this file holds that
    /// is about someone other than the wearer.
    @discardableResult
    static func app(_ event: AppEvent, detail: PrivacyToken? = nil, state: PrivacyToken? = nil,
                    tool: PrivacyToken? = nil, provider: PrivacyToken? = nil, model: PrivacyToken? = nil,
                    item: PrivateIdentifier? = nil, count: Int? = nil, characters: Int? = nil,
                    success: Bool? = nil, error: SafeErrorSummary? = nil) -> PrivacyEvent {
        var fields: [PrivacyEvent.Field] = [.init(.event, .token(PrivacyToken(event.rawValue)))]
        if let provider { fields.append(.init(.provider, .token(provider))) }
        if let detail { fields.append(.init(.detail, .token(detail))) }
        if let state { fields.append(.init(.state, .token(state))) }
        if let tool { fields.append(.init(.tool, .token(tool))) }
        if let model { fields.append(.init(.model, .token(model))) }
        if let item { fields.append(.init(.item, .identifier(item))) }
        if let count { fields.append(.init(.count, .count(count))) }
        if let characters { fields.append(.init(.characters, .count(characters))) }
        if let success { fields.append(.init(.success, .flag(success))) }
        if let error { fields.append(.init(.error, .summary(error))) }
        return emit(.init(.lifecycle, .app, fields))
    }

    // MARK: - Network

    enum NetworkSubsystem: String { case homeAssistant, contextFetch, modelCatalog }

    @discardableResult
    static func requestFailed(_ subsystem: NetworkSubsystem, _ summary: SafeErrorSummary) -> PrivacyEvent {
        return emit(.init(.network, .requestFailed, [
            .init(.subsystem, .token(PrivacyToken(subsystem.rawValue))),
            .init(.error, .summary(summary)),
        ]))
    }
}

// MARK: - Bounded value types

/// A short word from a bounded vocabulary — an event type, a tool name, a state, an error case.
///
/// Anything outside `[A-Za-z0-9._-]`, empty, or longer than 48 characters is **dropped** rather
/// than truncated, and becomes `unnamed`. Dropping is the point: a transcript, a URL with a query,
/// a JSON argument blob, or a sentence-shaped error message all contain characters outside the
/// set, so they cannot arrive here in a shortened form either.
///
/// **Stated limit:** this is a shape filter, not a secret detector. A value that happens to be
/// short and identifier-shaped survives it. No call site may construct a token from a credential,
/// and `Scripts/check-privacy-logging.sh` flags log calls that interpolate identifiers named like
/// `token`/`key`/`cookie` precisely because the type cannot tell.
struct PrivacyToken: Equatable, CustomStringConvertible {
    static let placeholder = "unnamed"
    static let maxLength = 48

    let description: String

    init(_ raw: String) {
        let allowed = !raw.isEmpty
            && raw.count <= Self.maxLength
            && raw.allSatisfy { char in
                char.isASCII && (char.isLetter || char.isNumber || char == "_" || char == "." || char == "-")
            }
        description = allowed ? raw : Self.placeholder
    }

    /// A model id as a provider names it. Ollama tags carry a colon (`qwen3-vl:4b`) and router
    /// ids a slash (`meta-llama/llama-3.3-70b`), so the plain filter logged every one of them as
    /// `unnamed` (support report, build 737). This admits those two characters and nothing else
    /// more, and still drops a value shaped like an address or a sign-in (`://`, `@`, a leading
    /// slash) or one with two colons, the shape of `user:secret:` pairs and times.
    init(modelName raw: String) {
        let extended = !raw.isEmpty
            && raw.count <= Self.maxLength
            && !raw.hasPrefix("/") && !raw.contains("://") && !raw.contains("@")
            && raw.filter({ $0 == ":" }).count <= 1
            && raw.allSatisfy { char in
                char.isASCII && (char.isLetter || char.isNumber || char == "_" || char == "."
                                 || char == "-" || char == ":" || char == "/")
            }
        description = extended ? raw : Self.placeholder
    }

    /// The case name of an enum value, with any associated payload left behind.
    ///
    /// `Mirror` gives the case label for a payload case (`disallowedScheme`) without the payload.
    /// A payload-free case has no children, and there `String(describing:)` is the case name —
    /// **but only if the type has not customised it**. `URLFetchGuard.Rejection` is exactly that
    /// trap: it is `CustomStringConvertible`, and its description names the host it refused. So a
    /// customised type yields `nil` here and the caller falls back to the type name; a guess would
    /// be the leak this whole file exists to prevent. Anything that is not an enum yields `nil`
    /// too, and every result still passes through the vocabulary filter above.
    static func caseName(of value: Any) -> PrivacyToken? {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .enum else { return nil }
        if let label = mirror.children.first?.label { return PrivacyToken(label) }
        guard mirror.children.isEmpty else { return nil }
        guard !(value is CustomStringConvertible), !(value is CustomDebugStringConvertible) else {
            return nil
        }
        return PrivacyToken(String(describing: value))
    }
}

/// A value that may appear in a log only as a one-way fingerprint: a call id, an item id, a host.
///
/// Short enough to read, long enough to correlate two records within a session, and not reversible
/// into the value. Wrapping is explicit at the call site so "this is an identifier" is a decision
/// someone made, not something a formatter guessed.
struct PrivateIdentifier: Equatable, CustomStringConvertible {
    let description: String

    init(_ raw: String) {
        description = SHA256.hash(data: Data(raw.utf8)).prefix(8)
            .map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Event shape

/// One structured record. Pure data — building one has no side effect, which is what lets the
/// encoder be tested without a log sink.
struct PrivacyEvent: Equatable {

    /// The closed set of events this app emits. A new event is a new case, reviewable as a diff.
    enum Name: String, CaseIterable, Codable {
        case toolCallReceived, toolCallRefused, toolCallAcked, toolCallCancelled, toolCallCompleted
        case realtimeSession, realtimeUtterance, realtimeMedia, realtimeSendSkipped
        case realtimeTruncated, realtimeReconnectScheduled, realtimeReconnectExhausted
        case realtimeGoAway, realtimeToolCall, realtimeToolCancellation, realtimeLatency
        case realtimeError
        case qrScanned, qrFetchBlocked, qrFetchLoaded
        case homeOperation, homeEntityResolved, homeFallback
        case deepLink
        case authFailed, keychainFailed, configMigration
        case requestFailed
        case gatewayConnection, gatewayHealth, gatewayOperation, gatewayNotification, gatewayFailed
        case mcpDiscovery, mcpToolScreened, mcpToolsLeftOut, mcpEgress, mcpFailed, mcpSignIn, mcpServer
        case stream
        case toolGate, toolDispatch, toolRun, toolAuthorizationRefused, webSearch
        case wakeWord, speech, tts, replyCheck
        case audio
        case model, modelCompaction, localModel, memoryContext
        case conversation
        case camera, photoLibrary, vision
        case homeBridge, medical, location, proactiveAlert
        case store, transfer
        case recording, device, agent, purchase, app
    }

    /// Field keys are closed too, so a reader can rely on the shape of a category's lines.
    enum Key: String {
        case tool, invocation, outcome, duration
        case provider, event, detail, direction, characters, kind, kilobytes, sequence
        case reason, state, item, attempt, ofAttempts, delay, remaining, count, phase
        case payload, bytes, host
        case operation, success, match
        case route, source, verdict, action
        case subsystem, error
        case status, migration
        case transport, peer, method
        case server, servers, port
        case channel, session
        case distance, language, engine, voice, quality, elapsed
        case device, owner, hertz, channels
        case model, configuration, tokens, megabytes, total, vision, shape
        // Plan IE P0 — a refused model request: the kind of credential it carried (`key`,
        // `accountSignIn`) and the provider's id for it. `auth`, not `credential`: the support
        // report's masking pass reads `credential=` as the label of a secret and blanks the value.
        case auth, request
        case cacheMegabytes, footprintMegabytes, headroomMegabytes
        case messagesBefore, messagesAfter, tokensBefore, tokensAfter, signals
        case stored, retrieved, included, dropped, clamped
        case store, thread, minutes
        case resolution, frameRate, width, height
        case posture, percent, extraction, days
        case slot, scope, version, signed
        case surface, command, product, priority, bitrate, measuredBitrate
        // Plan HW P1 — how long nothing had arrived from the glasses when a stall was called.
        // A second duration on the one line, beside `elapsed`, which there is the time the
        // rebuild took to show a picture.
        case silence
        // Plan HJ P1 — the codec a glasses stream was built with, beside a stream-end decision.
        case codec
        // Plan KL P1 — a per-minute refusal's own figures: the account's tokens a minute for the
        // model, and what the provider counted the request as. Numbers only.
        case limit, requested
        // Instant Replay P0 — a stream's frame cadence: the gaps between arrivals, the bursts and
        // stalls among them, how far arrival trails capture, and the playout delay that would
        // hide it. Numbers and one flag.
        case gapMedian, gapP95, gapMax, bursts, stalls, lagP95, lagMax, reordered, playoutDelay
        case presentationEven
    }

    /// The only shapes a field value can take. There is no `case text(String)` — that absence is
    /// the whole design.
    enum Value: Equatable {
        case count(Int)
        case milliseconds(Int)
        case seconds(Double)
        case flag(Bool)
        case token(PrivacyToken)
        case identifier(PrivateIdentifier)
        case summary(SafeErrorSummary)
    }

    struct Field: Equatable {
        let key: Key
        let value: Value

        init(_ key: Key, _ value: Value) {
            self.key = key
            self.value = value
        }
    }

    let category: PrivacyLog.Category
    let name: Name
    let fields: [Field]

    init(_ category: PrivacyLog.Category, _ name: Name, _ fields: [Field]) {
        self.category = category
        self.name = name
        self.fields = fields
    }
}

// MARK: - Encoder

/// Turns an event into the exact line the `os.Logger` sink emits. Pure, so the privacy property
/// — that no supplied content reaches the output — is a unit test rather than a promise.
enum PrivacyEventEncoder {
    static func encode(_ event: PrivacyEvent) -> String {
        var line = "[\(event.category.rawValue)] \(event.name.rawValue)"
        for field in event.fields {
            line += " \(field.key.rawValue)=\(render(field.value))"
        }
        return line
    }

    static func render(_ value: PrivacyEvent.Value) -> String {
        switch value {
        case .count(let n): return String(n)
        case .milliseconds(let ms): return "\(ms)ms"
        case .seconds(let s): return String(format: "%.1fs", s)
        case .flag(let flag): return flag ? "true" : "false"
        case .token(let token): return token.description
        case .identifier(let identifier): return "#\(identifier.description)"
        case .summary(let summary): return summary.description
        }
    }
}
