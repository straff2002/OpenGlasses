# Plan FE — Agent and Voice Reliability and Feedback

**Status: ✅ Shipped — P0–P6 all built 2026-09-16 (P0 and P1 the day before); device and UI passes owed, named in the evidence table.** Added 2027-01-02, off by default: talking over the phone's loudspeaker (under P3); phone test owed. Fixed 2027-01-02: talking over a reply sends the whole sentence (under P3); phone test owed. Added 2027-01-02: "okay", "hold on" and "go on" over a reply, and the model told how much of a cut reply was heard (under P3); phone test owed.

Deliver truthful agent results, questions and replies, listener recovery, configurable speech
timing, delivery acknowledgements and speech-reactive visuals.
Keep OpenGlasses branding, bundle IDs, signing, app groups and entitlements unchanged.

## Existing owners and verified gaps

- [N](N-remote-agent-harness.md): `CustomAgentHarness`, `CustomHarnessConfig`, `AgentSessionService`,
  `AgentSummarizer` and existing event/result types. Custom polling currently discards result fields;
  confirmation errors are swallowed before announcing “proceeding”; default input handling can no-op.
- `WakeWordService.startListening` returned on `isListening` alone. A stale `isListening` flag after
  audio disruption was suspected; **P2 removed the guard** — the decision now reads the audio graph.
  Field reproduction of the original report remains pending.
- `SpeechContinuationPolicy`, existing endpointing/barge-in policy and settings own timing.
- `TextToSpeechService`, audio lease coordination and `VoiceAmbience` own delivery and feedback.
- [FD](FD-camera-readiness-and-durable-actions.md) supplies broader action/restart acceptance scenarios;
  [EW](EW-session-resource-cleanup.md) owns resource lifetime. Extend those contracts, not their scope.

No wholesale import. The implementation must add tests and address migration, stale-callback and
delivery-semantics issues.

## P0 / PR1 — Truthful custom-agent results and terminal state

Poll status and result together so richer reporting does not double request volume. Map supported
summary/final text, created/modified files, commands, push outcome, PR URL and error fields into the
existing result type. Document the wire contract; retain current endpoint compatibility and add
configurable paths only where the existing custom mapping requires them.

Missing data means unknown, not “no files changed.” Distinguish completed, failed and cancelled;
never render remote cancellation as successful completion. Bound/validate payload fields and use
safe user-facing errors. Treat endpoint narratives as reported results, not independent evidence
of actions; text cannot trigger further tools or gain authority.

Replace indefinite polling-error-as-running behaviour with observable connection/error state,
bounded retry/backoff and cancellation. Network loss must not be reported as confirmed remote task
failure or cancellation. Unknown status values must not create an endless false “working” claim.

**Acceptance:** fixture endpoint tests cover full/partial/status-only results, legacy aliases,
malformed payloads, each terminal status, auth failure, repeated network failure and reconnect.
Drive adapter → session → summarizer and assert the final narration/status and polling count.

**Implemented 2026-09-16.** Wire contract: [agent-harness-wire-contract.md](../agent-harness-wire-contract.md).

- **Results.** Status and result now come from one status GET. `CustomHarnessConfig` gained seven
  optional result dot-paths (summary/final text, files created, files modified, commands, pushed,
  PR URL, error), all defaulting to empty and decoded with per-key defaults so a config saved by an
  older build still decodes — with its token — instead of being erased. `AgentRunResult` carries an
  `AgentResultFields` set recording what was actually reported, and `AgentSummarizer` distinguishes
  "reported no file changes" from "didn't report what changed".
- **Terminal state.** `AgentEvent` gained `.failed(result)` and `.cancelled(result)` beside
  `.completed(result)`; the session maps each to its own status and spoken line, and a remote
  cancellation is never narrated with "Done." The OpenClaw adapter's `aborted` phase, which emitted
  a plain completion while its own `status(for:)` called it cancelled, now emits `.cancelled`.
- **Contact.** `AgentConnectionState` (+ `AgentContactLoss`) and a pure `AgentPollingPolicy`
  (4 s cadence, 4 retries, 2 s backoff doubling to 32 s, 5 unknown-status ticks, injected sleeper)
  replace `(try? status) ?? .running`. Network loss is reported as lost contact with the endpoint —
  the run keeps its last known status — 401/403 stops without retrying, other 4xx stops, an
  unrecognised status is tolerated briefly then reported with the raw label, and "agent status"
  answers with when contact was lost and what was last known.
- **Hygiene.** Every mapped field is control-character-stripped, whitespace-collapsed and capped
  (200 chars an item, 600 for the summary, 100 items a list, 40 for an echoed status label); a PR
  URL must parse as http(s). HTTP errors surface the code only — the body is counted in the privacy
  log, never spoken. `code_agent` joined `PromptInjectionPolicy.untrustedOutputTools`, so endpoint
  narrative reaching the model is framed as data with no authority.

**Evidence.** 97 headless tests across `AgentResultTruthTests` (32, new), `AgentSessionTests` (24),
`AgentCustomHarnessTests` (23) and `AgentSummarizerTests` (18), each driving adapter → session →
summarizer over the shared `URLProtocol` stub and asserting narration, run status, connection state
and the **number of status GETs**: full / partial / status-only results, explicit empty lists,
legacy status aliases, malformed and non-JSON bodies, completed / failed / cancelled, 401, 403, 404,
503, repeated network failure with recorded backoff, reconnect after a transient failure, unknown
status, oversized and control-character payloads, an unusable PR URL, and a literal legacy config
JSON. Three prior assertions changed because they encoded the defect: empty-result narration, the
default cancellation wording, and an HTTP error quoting 160 characters of the endpoint's body.

**Owed:** everything above is fixture-level. A real endpoint has not been run against it, so the
recognised-alias list, the result payload shapes and the retry numbers are still proposals rather
than field-confirmed. `respondToConfirmation` swallowing a transport error before announcing
"Okay, proceeding" was left as-is for P1, which owns reply routing, and is fixed there.

## P1 / PR2 — Questions, answers and explicit backend selection

Surface pending questions once per stable question/revision identity. Repeated identical text can
represent a new question, so text equality alone must not suppress it. Associate responses with
run, question and action identity where applicable; reject stale responses after replacement,
cancellation or expiry.

Separate free-text clarification from action approval in the event/protocol contract. A boolean
does not express “only change the tests”; ordinary speech cannot implicitly authorize an action.
Route replies through the existing user-originated UI/voice confirmation boundary, forwarding
the user's full text when supported. Keep a touch alternative when voice recognition is unavailable.
Clearly report unsupported input handling rather than use the protocol's silent default.

On transport failure retain pending state and offer retry; do not announce success. On uncertain
delivery reconcile or use an idempotent response ID rather than repeat an effect blindly. A locally
declined question must not claim the remote run stopped unless its protocol confirms that outcome.

Support an optional explicit agent field/value for custom endpoints serving more
than one coding agent. This is a configured request value, not automatic persona/wake-word routing.
Validate field collisions with prompt/project/image keys; bind the chosen endpoint/agent config to
the run so later settings changes cannot send its reply or cancellation to another backend.

Extend optional input/ack endpoint settings under existing secure transport, credential and routing
policies. Add explicit backward-compatible decoding defaults for newly introduced nonoptional
fields; test actual saved legacy JSON. Do not let a decoding failure silently erase the custom setup.

**Acceptance:** real dispatch with fake endpoint covers question repetition/revision, two questions
with identical wording, arbitrary text answers, explicit approval/denial, unsupported replies,
failure/retry, stale question, cancellation, endpoint changes, key collisions and config migration.
Verify voice/UI replies reach the adapter; an unused overload is not completed functionality.

**Implemented 2026-09-16.** Wire contract additions:
[agent-harness-wire-contract.md](../agent-harness-wire-contract.md) — "Which agent", "Questions"
and "Answers".

- **Question identity.** `AgentEvent.awaitingInput` now carries an `AgentQuestion`
  (`id`, `revision`, `kind`, `prompt`, `runID`) instead of a bare string, and the session surfaces
  one ask per `(id, revision)`. A polled repeat is silent, a revision bump re-asks, and a new id is
  a new question however familiar its wording. An endpoint that names no question gets a
  deterministic id derived from `(run, wording, arrival order)` — FNV-1a, not a per-process hash, so
  it survives a relaunch — and the contract states plainly that identically-worded questions from
  such an endpoint are distinguished by arrival order alone. An answer naming a replaced, ended or
  differently-revisioned question is refused and never forwarded.
- **Free text vs approval.** `respondToInput(_:approved:)` became a thin wrapper over
  `respondToInput(_:reply:)` taking an `AgentReply` (`.approve` / `.deny` / `.text`) with the
  question's identity and a `replyId` that is stable across retries. Approval still goes through the
  user-distinct consent prompt; a free-text answer goes through the same user-originated boundary —
  the model can propose words, but only what comes back out of the wearer's prompt is sent, edits
  included, and a `.approval` question refuses free text outright. The shared consent card gained a
  text field with Send / Don't send, so both shapes work by touch when voice recognition does not;
  voice yes/no is deliberately inert on a text prompt.
- **Transport truth.** The reply's outcome is what is announced. The protocol's default
  implementation now throws `replyUnsupported` instead of silently succeeding; a failure keeps the
  question pending, holds the reply and offers a retry that re-sends the same `replyId`; a timeout
  after sending is reconciled by **re-polling status**, never by a second POST; and a delivered
  decline says only "I've told the agent not to proceed" — the run's status stays the endpoint's to
  report. An unrelayable decline says so and leaves the status untouched.
- **Backend binding and selection.** Optional `agentField`/`agentValue` put a configured agent name
  in the start body (never persona or wake-word routing). Prompt/project/image/agent keys are
  checked for collisions and the answer field may not take a reserved reply key; a collision is
  named in Settings, disables Save, and makes the request build refuse rather than send a body with
  a field written over. The harness a run was dispatched to is bound to the run, so a mid-run
  Settings change cannot send its reply or cancellation to another backend.
- **Settings.** `inputURLTemplate`, `inputField`, and `questionPrompt/ID/Revision/Kind` paths, under
  the existing `EndpointPolicy` / `MedicalEgressGuard` / `NetworkRouteRegistry` rules (the reply
  rides `CustomAgentHarness`'s existing `.customAgentHarness` route — no new route). Every new key
  decodes with a default.

**Evidence.** 186 headless tests across `AgentQuestionReplyTests` (42, new), `AgentSessionTests`
(24), `AgentResultTruthTests` (32), `AgentCustomHarnessTests` (23), `AgentSummarizerTests` (18),
`RemoteActionConsentTests`, `AgentSafetyTests`, `AgentConfirmationGapTests` and
`AgentHarnessPresetTests`; full `OpenGlassesTests` 5600 green, Release build green. The new class
drives adapter → session → summarizer → `code_agent` tool over the shared `URLProtocol` stub and
asserts the spoken line, the run status, **which URL each request went to** and its body: repeated
identity announced once, revision bump re-asked, two identically-worded questions with different
ids both surfaced in order, derived identity across leave-and-re-enter, text forwarded verbatim with
the question id, an edited answer replacing the proposed one, approve/deny decisions, an approval
question refusing free text, no-answer-address reported honestly with zero requests, 503 keeping the
question pending then a retry carrying the same `replyId`, a timeout reconciled by one status GET
with exactly one POST, a timeout that stays unresolved, stale id and stale revision refused,
cancellation while a question is pending, a reply following the bound endpoint after the registry is
swapped mid-run, every collision case, the preset configs, and a literal legacy config JSON.
Four prior assertions changed because they encoded the defects this phase names: the decline
cancelling the run locally (twice — `AgentSessionTests`, `RemoteActionConsentTests`), the
"Confirmed — the agent will proceed" line spoken regardless of transport, and the generic narrator
announcing every `awaitingInput` event.

**Owed:** fixture-level again. The question/answer shapes, the reserved reply keys and the kind
labels have not been run against a real multi-agent endpoint. The uncertain-delivery signal is a
POST timeout only — a connection dropped mid-flight is treated as a plain failure, which is the
safe reading but not the complete one. The gateway's approval surface (`exec.approval.*`) stays the
gateway plan's to wire; here it is honestly reported as unsupported.

## P2 / PR3 — Recover unhealthy listening without duplicate audio ownership

Replace the single stale-flag guard with a small listener-health decision using existing engine,
recognition and capture ownership state. Engine running alone does not prove recognition works.
Distinguish deliberately paused/shared capture from broken listening before rebuilding.

Coalesce concurrent starts and recheck generation/intent after permission and activation awaits.
Recover through existing cleanup/lease APIs, not a second engine owner. Preserve silent/PTT mode,
explicit stop and other consumers. Cancel obsolete recognition callbacks and remove old taps/tasks.

**Acceptance:** service fakes cover flag true/engine stopped, engine running/recognition ended,
healthy repeated start, interruption recovery, shared capture, simultaneous starts and stop during
permission/activation. Hardware checks reproduce first Start after glasses sleep/route change,
then demonstrate one working listener and no orphaned mic after stop.

**Implemented 2026-09-16.**

- **The decision.** `ListenerHealthPolicy` (`Sources/Services/Audio/`) is a pure function from a
  `ListenerHealthState` — `flagSaysListening`, a `ListenerGraphSnapshot` (`engineRunning`,
  `tapInstalled`, `recognition` ∈ none / running / ended(failed:)), `captureShared`,
  `deliberatelyPaused`, `leaseHeld`, `intent`, `silentMode`, `permission` ∈ granted/denied/unknown,
  and `origin` ∈ explicit/automatic — to one of `healthy`, `pausedDeliberately(reason)`,
  `rebuild(reason)`, `startFresh`, `refuse(reason)`. Rules, in order: silent mode refuses
  (outranking everything, so push-to-talk is never reported as something else); no intent refuses;
  denied permission refuses while `unknown` proceeds (that is the pre-flight pass, before anything
  has been asked); an *automatic* start during a shared-engine pause stands off; flag + engine +
  tap + running recognizer is healthy; then the broken shapes — **engine running beside an ended
  recognizer** (the rule that motivates the whole decision: a running engine does not prove
  recognition works), a task outliving its engine, the flag claiming a listener with no engine, the
  flag claiming one with no task, an engine with no tap; anything else starts fresh. A silence pause
  is recorded but deliberately never blocks: the only signal that ends one is audio arriving, and
  audio only arrives while the listener runs.
- **Coalescing and post-await re-checks.** `startListening()` is the explicit request and the only
  thing that grants intent; the service's own recovery paths (route change, interruption ended,
  recognition restart, `resumeListening`) go through an automatic variant that never does.
  `ListenerStartGeneration` — the camera's `StreamStartGeneration` pattern with intent added —
  issues a token per start, re-presented after the authorization await, after the session
  activation, after each `!pla` re-activation and after each retry sleep. A stop invalidates every
  token *and* withdraws intent; a pause invalidates them and keeps it, which is what makes "an
  explicit stop is not undone by a glasses reconnect" expressible while an interruption still
  recovers. One `inFlightStart` task holds the sequence: a second caller awaits its result instead
  of opening a rival microphone.
- **Recovery through existing APIs.** A rebuild is `cleanupAudioEngine()` then `startRecognition()`
  and nothing else — no session release/re-acquire around it (other consumers coexist on that lease
  and wake word is the baseline owner), no second `AVAudioEngine`, and a superseded start releases
  nothing because it built nothing. Recognizer completion handlers are tagged with the generation
  they were created under, so a cancelled task's final callback can no longer restart, pause or
  barge in on its successor. Silent/PTT mode, explicit stop and the shared-capture consumers are
  preserved; the buffer forwarders survive a rebuild because they are re-published into the new tap.
- **Flag audit.** `isListening` has a single writer and is no longer load-bearing: nothing decides
  anything from it. The seven former writers are now `startListening` (only after a recognizer
  exists), `stopListening`, `deactivateAudioSession`, `pauseRecognition`,
  `pauseRecognitionForSharedEngine` and one `pauseForAudioDisruption` that replaced the three
  hand-rolled `cleanupAudioEngine()` + `isListening = false` pairs in the interruption and
  route-change handlers.

**Evidence.** 55 headless tests: `ListenerHealthPolicyTests` (28, new — the decision table plus the
generation/intent rules) and `WakeWordListenerRecoveryTests` (19, new — the service driven through
injected engine/recognizer/permission/session seams, asserting the call sequence and the state left
behind), with `WakeWordHardeningTests` (8) unchanged and green. The service tests prove: a stale
flag beside a stopped engine rebuilds exactly once and leaves one listener; an ended recognizer
beside a running engine rebuilds with the old tap removed before the new one is installed; a
repeated start on a healthy listener does nothing at all; the errored-recognizer state recovers; a
shared-engine pause is neither rebuilt by an automatic restart nor torn down by the explicit resume;
two simultaneous starts run one sequence and both callers get its result; a stop landing in the
authorization await or in the session activation leaves no listener, no tap and the lease untouched;
an explicit stop blocks automatic restarts until somebody asks again; silent mode refuses without
asking for anything; a rebuild does not re-run the session configuration; an audio disruption voids
a shared-engine pause (the claim was on a running engine) while keeping intent, so the matching
recovery runs; and no teardown path leaves the flag claiming a listener. Neighbouring suites green: `AudioSessionCoordinatorTests`,
`AudioSessionLedgerTests`, `AudioGraphRecoveryTests`, `StreamStartGenerationTests`,
`CameraServiceExitTests`, `PrivacyLogTests` (97). Full `OpenGlassesTests` 5728 green; Release build
green.

**Owed — hardware.** Everything above is fixture-level. Two device checks remain, and neither can be
made in a simulator (no microphone route, no real recognizer): **first Start after the glasses sleep
or the route changes** must now find and rebuild the listener rather than return at a stale flag;
and after a stop there must be **one working listener and no orphaned mic** — no second tap on the
input node, no engine left running with nothing consuming it. The `!pla` retry numbers and the
`SFSpeechRecognitionTask.state` → `ended` mapping are likewise proposals until a device run
confirms them.

## P3 / PR4 — User-adjustable pause and interruption controls

Expose validated speech-silence duration and an option to disable general speech-triggered barge-in
through existing voice settings. Read changes live or inject per-turn settings; never cache mutable
preferences in a `static let`. Define when an in-progress turn adopts a setting change and document
it in UI copy. Bound persisted values, including malformed/non-finite values, and supply defaults.

Retain the current default initially; evaluate a longer-pause preset for dictation rather than
imposing one longer value on everyone. Integrate with question-response windows and other continuation
rules so a user-selected long window is not unexpectedly shortened.

Keep explicit stop immediately available and test short intentional corrections. Do not adopt a
fixed word-count interruption threshold: word count does not reliably distinguish background talk,
speaker echo or deliberate speech, and differs across languages. Preserve existing echo/turn policies.
Explain which modes the controls affect; realtime providers with their own endpointing must not
appear controlled by an unrelated local setting.

**Acceptance:** next-turn settings updates without relaunch, migration/defaults, value bounds,
long dictation pauses, short replies, explicit stop, general barge-in disabled, echo/background
speech and language fixtures. On device compare premature cut-offs and perceived response delay.

### Implemented 2026-09-16

- **Two settings, read live.** `Config.speechPauseWindow` (seconds of silence before the listener
  answers; default 2.0 — the value that shipped) and `Config.speechBargeInEnabled` (default on).
  Neither is captured into a constant at launch: the window is read once per turn in
  `TranscriptionService.startRecording()` through an injectable provider, and the barge-in switch is
  read at the moment a transcript arrives in `WakeWordService`. Changing either takes effect without
  a relaunch.
- **Bounds, and what an unusable value means.** The persisted window is clamped to
  `[SpeechContinuationPolicy.minimumWindow, .maximumWindow]` = [1.0, 10.0]; the presets offered are
  1.5 / 2 / 3 / 4 / 6, with the longest labelled for dictation. NaN, ±infinity, a negative, zero, a
  missing key and a value of the wrong type all resolve to the **default**, not to the nearest
  bound — a 1-second window recovered from a corrupt value would cut people off and a 10-second one
  would leave a hot mic, and neither is a better guess at intent than the value the wearer would
  have had anyway. The setter clamps too, so a bad value cannot reach the store.
- **Adoption: from the next turn.** `SpeechTurnWindowLedger` fixes the window when the turn starts
  and nothing moves it afterwards — not a settings change, not the assistant speaking. Re-arming a
  running timer would mean that asking for a longer pause cut the wearer off once on the way to
  getting it. The Settings footer states the rule.
- **Question window and backstop.** `SpeechContinuationPolicy.silenceWindow(afterSpeaking:userWindow:)`
  returns `max(chosen, questionWindow)`: the question rule may only widen, so a chosen 8 s is never
  cut to 6 because a reply ended in a question. `EndOfTurnPolicy.backstop(forWindow:)` derives the
  stuck-detector hold as `max(8.0, window + 2.0)` and `decide` raises any explicit backstop to it —
  a backstop below the window would commit the turn before the window it exists to outlast, which is
  rule 4 pre-empting rule 3 and would only ever appear for wearers who chose a long pause. For the
  default 2 s window the hold is unchanged at 8 s.
- **Barge-in as a policy.** `BargeInPolicy.decide(transcript:isStopPhrase:matchedWakePhrase:generalBargeInEnabled:)`
  → `.stop` / `.newConversation(phrase:)` / `.interrupt(text:)` / `.ignore`, replacing the inline
  `wordCount >= 2` branch. The explicit stop phrase and the wake phrase interrupt in **both**
  settings — an interruption control that could disable the way out of a long answer would be a
  trap. The word count survives only as a documented noise floor (the least filtering that keeps a
  stray partial from cutting playback off), paired with a character-count fallback so the floor is
  structural rather than a rule a script without word spacing can never satisfy. The policy takes no
  view on echo or on which language it is reading: the assistant's own voice is suppressed upstream
  by the recognition pause around playback and `SpeechActivityGate`, and a second, weaker echo test
  here would mask failures in the real one.
- **Scope, stated in the UI.** Both controls sit in Voice & Triggers under "Pause & Interruptions",
  and the footer names what they reach: wake-word conversations. Gemini Live and OpenAI Realtime
  endpoint on the server and nothing local can move that.

**Evidence.** 125 headless tests on the focused classes: `SpeechPauseSettingsTests` (20, new) and
`BargeInPolicyTests` (15, new), with `EndOfTurnPolicyTests` (11), `TurnAdmissionAndBudgetTests` (15),
`SpeechActivityGateTests` (9), `WakeWordHardeningTests` (8), `WakeWordListenerRecoveryTests` (19) and
`ListenerHealthPolicyTests` (28) unchanged and green. The new suites prove: no stored value behaves
exactly as the app did before; every unusable value resolves to the default and every out-of-range
one to a bound; every offered preset round-trips unchanged; a turn started on 1.5 s keeps 1.5 s while
the setting moves to 6 s and the *next* turn gets 6 s; a 6 s window does not commit at 2.5 s of
silence and does at 6 s; a 1.5 s window commits at 1.5 s; a question never shortens a 7/8/10 s window
but still widens a 1.5 s one; the derived backstop outlasts every allowed window and `decide` uses it
rather than the constant; an explicit stop returns `.stop` and a wake phrase `.newConversation` with
general barge-in both on and off; general speech returns `.interrupt` when on and `.ignore` when off;
empty, whitespace-only and single short tokens are ignored; a sentence in a script without word
spacing still interrupts; and transcripts of the same shape in four languages get identical decisions
in both settings — including an echoed assistant phrase, which is treated as ordinary speech on
purpose. Full `OpenGlassesTests` 5908 green; Debug and Release simulator builds green.

**Owed — device.** The two numbers this ships are proposals until a wearer measures them: the plan's
**premature cut-offs vs perceived response delay** comparison across the presets (with
`TurnRecorder.noteEndOfTurnReason` separating an acoustic commit from a silence-timer one, so "it cut
me off" becomes a count rather than a feeling), and the barge-in noise floor, which is currently the
smallest filter that works rather than a measured one. Neither can be made in a simulator: there is
no microphone route and no real recognizer.

### Talking over a reply sends the whole sentence (2027-01-02)

The listener closed at the first two words that stopped the reply, and those two words went to the model
as the question. In one Korean report that was six questions; the rule is the same in every language.

- The reply still stops at the first two words. The recogniser that heard them keeps running, since
  starting another would lose the words said meanwhile, and `InterruptedSpeech` follows the sentence until
  the wearer's own pause (`Config.speechPauseWindow`), the recogniser's last result, or 30 seconds.
- The reply ending no longer closes that recogniser (`WakeWordService.pauseRecognitionPublic`). Stopping,
  hanging up, switching listening off or starting dictation does, and then nothing is sent.
- The screen shows it is listening meanwhile, and the stop button means "that was all of it".
- **The cost:** an interruption that really is two words is now answered after the pause, as any other
  turn is, not at once.

**Owed, on a phone with glasses:** interrupt with a long sentence and with a short one, in English and in
Korean, and check that the last words of the reply are not taken for the start of the sentence.

### "Okay", "hold on" and "go on" over a reply (2027-01-02)

Any two words used to end the reply, so "okay, got it" cut it off and was sent as a question, and there was
no way to make it wait. What is heard is now read first (`ReplyInterjection`), and only when it is everything
that was said:

- **"Yeah", "okay, got it"** change nothing; the reply goes on. While the reply is asking something they are
  the answer, and go to the model as before.
- **"Hold on"** pauses the voice where it is. One word is enough. Then "go on" or "okay" picks it up again
  0.7 s later, "stop" ends it, and more words ("hold on, which one was that?") make it an ordinary
  interruption. Left alone for 30 seconds, the reply is given up.
- **The words** are in the phrase sheets, in every language, with English beside each. No native speaker has
  read them.
- They follow the switch for talking over replies, and do nothing on a loudspeaker the mic can hear.
- They are off while an approval, a card read aloud, the teleprompter, a task on the lens, a playbook or a
  procedure is waiting for the same words.

**A reply cut off is marked, not shortened** (`CutReplyNote`). The model used to go on as if all of it had been
heard. The rest stays, since it is what the wearer may ask for next, with a note after it saying how far they
got. A reply cut while it was still being written keeps its question and the part that was heard; both used to
be lost. The place is right to within a word or two. The note is not saved with the conversation, and live
conversations and Apple's on-device model do not get it.

**Owed, on a phone with glasses:** each of the three over a cloud voice and over the iPhone's own; "hold on"
between two sentences; whether the pause comes at the right moment; asking "what was the second one?" after a
cut; and the same in Korean.

### Talking over the phone's loudspeaker (2027-01-02, off by default)

A reply on the phone's own loudspeaker can be cut off only by "stop" or the wake phrase, because the
phone's mic hears the reply too well to tell it from the wearer. iOS 18.2 added a session option that
takes the built-in speaker out of the built-in mic, on some iPhones from 2024 on, for
`.playAndRecord` in mode `.default`, which is the shape a conversation already has.

- **The switch** is "Talk over the iPhone speaker", in Voice & Triggers › Experimental, off for everyone
  until they turn it on (`ExperimentalFeature.talkOverLoudspeaker`). Off, the session is not touched.
- **Asked for** only for a conversation with the phone's mic chosen (`EchoCancelledInputPolicy.wanted`),
  between the category and the activation. The next change of session puts it back. A refusal never
  costs the conversation.
- **Believed** only while iOS reports it on and the route is the built-in mic with the built-in speaker
  and nothing else (`covers`). Then `BargeInPolicy` treats the reply as it does on a hands-free link:
  the reply's own words still do not interrupt it.
- **Seen**: one line per reply on that speaker in the Developer screen's debug events: on, not offered by
  this iPhone, or asked for and not turned on.

**Owed, on an iPhone that has it, with the iPhone's mic chosen and no headphones or glasses connected:**
does iOS turn it on; does speaking cut a reply off at normal and full volume; does a reply ever cut
itself off; is the reply as loud as before; does dictation after it hear as well. The switch stays off by
default until those are answered. It is not for the glasses: with the phone's mic and the glasses'
speakers there is nothing for iOS to cancel against.

## P4 / PR5 — Acknowledge result delivery accurately

Replace fire-and-forget acknowledgement after `emit` with a defined delivery state tied to the
actual TTS completion outcome. Differentiate queued, playing, completed, interrupted, suppressed
and failed. Completed playback does not prove the wearer heard or understood the result.

Use a stable run/result-revision identity and local dedupe state plus optional endpoint ack.
Define what the endpoint means by ack and whether it suppresses future events; merely POSTing an
ack does not establish reconnect behaviour. Never acknowledge unheard queued/suppressed output as
completed playback. Offer a result/replay surface when audio was unavailable.

Make retry idempotent, bind it to the run's original configuration and do not fail a completed task
because acknowledgement failed. Handle crash after playback but before durable ack honestly:
delivery is ambiguous, not guaranteed exactly-once. Preserve useful results for manual replay.

**Acceptance:** fake audio plus endpoint covers completion, barge-in, muted/no route, failure,
reconnect, duplicate terminal polls, revised results, ack timeout/retry and crash windows. Only the
appropriate result revision is acknowledged. Device-test actual spoken completion and interruption.

### Implemented 2026-09-16

- **A delivery outcome from the speech service.** `TextToSpeechService.speakReporting` returns a
  `SpeechDeliveryOutcome`: `.completed`, `.interrupted(by: bargeIn | stop | newUtterance)`,
  `.suppressed(reason: muted | noRoute | silentMode | backgrounded)` or `.failed(reason:)`.
  `speak` is now a wrapper that discards it, so every existing caller is untouched. The enum is
  deliberately **terminal** — there is no `queued` or `playing` case, because a caller awaiting it
  is already past both and a "queued" answer would have ceased to be true by the time it was read;
  the queued/playing half lives in the delivery record instead. The states come from the callbacks
  the service already had — `didFinish` / `didCancel`, the `AVAudioPlayer` success flag, the decode
  error, and the route check made before anything plays — gathered into `SpeechDeliveryLedger`, a
  pure decision table plus a per-generation store with two rules: the **first** terminal state wins
  (the teardown that caused a callback knows why it happened; the callback that follows does not),
  and a late callback is attributed to the utterance it started on, never to the one that replaced
  it. `stopSpeaking(interruption:)` now names the cause, so the barge-in path is a barge-in and a
  disconnect teardown is a stop. The type's own documentation states the limit: **completed
  playback is playback**, not hearing and not comprehension.
- **What "suppressed" can actually see.** The service's built-in route check is exactly the one it
  already made — glasses-only audio with no glasses connected, reported as `.noRoute` — and adds no
  new behaviour. The other three reasons reach it through an injected `suppressionCheck`, so a host
  that gates speech ahead of this service can say which gate it was. That is a seam with one real
  implementation today, and it is named as such rather than presented as four working detectors.
- **Delivery state on the session.** `AgentResultDelivery { runID, resultRevision, state, ackState,
  at }` is published on `AgentSessionService`, written **before** playback is requested (so a crash
  mid-utterance leaves a record saying `playing` rather than no record at all) and updated from the
  awaited outcome. Revision identity is a fingerprint of the reported result plus the status and the
  cancellation origin: an endpoint answering `completed` on every poll is one result, read out once
  and acknowledged once; a report whose **fields** differ is a new revision with its own record and
  its own acknowledgement, even where the spoken summary comes out identical — the ack names a
  revision, and revision 0's must not stand in for revision 1's contents. `reported` is part of the
  fingerprint, so P0's distinction between "it did not say" and "it said none" survives here.
- **Replay.** `code_agent replay` re-reads the retained result and introduces it honestly: "Here's
  the result you missed" when the record says interrupted, suppressed or failed; "Here it is again"
  when it was already read in full; and the hedged form when the record cannot vouch either way. A
  replay that completes updates that same revision and acknowledges it then — not before. The
  status line gains a tail only when the wearer did **not** get the result; a completed reading
  says nothing extra, because "and you heard it" is not ours to claim.
- **The acknowledgement, and what it is worth.** Optional `CustomHarnessConfig.ackURLTemplate`
  (empty by default — nothing is ever sent) POSTs `{ runId, resultRevision, deliveryState, ackId }`
  under the existing transport, credential and route rules; it rides `CustomAgentHarness`'s
  `.customAgentHarness` route, so no new route. Only `.completed` is acknowledged. `ackId` is
  derived from `(run, revision)` — FNV-1a, not a per-process hash — so a retry, including one after
  a relaunch, is recognisable as the same acknowledgement rather than a second one. Retries are
  bounded at the first attempt plus two (`AgentPollingPolicy.maxAckRetries`), a non-retryable HTTP
  answer stops at once, a revision superseded before its ack lands is abandoned rather than
  acknowledged late, and **an ack failure never fails the task**: the delivery stays `completed`
  locally with `ackState: .unacknowledged(reason:)` and nothing is spoken about it. The wire
  contract states what the endpoint may do with an ack (suppress re-delivery of that revision) and
  that a POSTed ack **proves nothing about reconnect behaviour**.
- **The crash window.** `AgentDeliveryRecordStore` persists run, revision, state and ack state —
  and deliberately not the words. A record reloaded at `pending` or `playing` is *ambiguous*: we
  asked for playback and never learned how it ended, so "you heard it" and "you didn't" are equally
  unsupported, and the wearer hears "I may have already read you that result" only when they ask
  for status or a replay. A `completed` record whose ack never landed is ambiguous **to the
  endpoint**, not to the wearer — hedging at somebody because a POST failed would be a false doubt.
  Because the words are not persisted, an ambiguous replay can hedge but cannot re-read; writing an
  agent's report of the wearer's work to disk to close that edge is the worse trade, and the store
  says so.

**Evidence.** 64 headless tests on the new classes: `AgentResultDeliveryTests` (38, new) and
`SpeechDeliveryOutcomeTests` (26, new), with `AgentSessionTests` (24), `AgentResultTruthTests` (32),
`AgentQuestionReplyTests` (42), `AgentCustomHarnessTests` (23), `AgentSummarizerTests` (18),
`AgentHarnessPresetTests` (8), `AgentSafetyTests` (19), `AgentConfirmationGapTests` (12),
`AudibleLifecycleTests` (35), `DataStoreRegistryTests` (25), `TTSEngineSelectorTests` (14) and
`SpeechUrgencyTests` (3) unchanged and green — **no existing assertion needed updating**, because a
session wired with only the old fire-and-forget speaker keeps its old behaviour and writes no
delivery record rather than recording a completion nothing observed. The new suites drive a scripted
playback outcome → session → adapter → fixture endpoint and assert the record, the spoken line and
**how many requests the endpoint received**: completion recorded and acknowledged once with its
revision and the derived id; barge-in recorded as interrupted with zero requests, then a replay that
speaks the missed result, completes it and acknowledges it; muted and no-route suppression with a
replay offered; engine failure; duplicate terminal reports delivering once; a revised result taking
its own revision and its own ack; two reports with identical wording but different reported fields
still separated; local and remote cancellation as different results; an old revision abandoned as
`superseded` when a newer one lands mid-retry; an ack timeout retried three times carrying one id;
a 400 not retried and a 503 retried within the bound; an ack failure leaving the task completed and
the run status untouched; an unconfigured ack endpoint sending nothing; contact lost and regained
producing one delivery; the record written as `playing` before playback is requested; a reloaded
record ambiguous while a reloaded completed-but-unacknowledged one is not; the ambiguous status and
replay copy; a run id percent-encoded into the ack template; and a literal legacy config JSON
decoding the new key to empty with its token intact. Full `OpenGlassesTests` green; Debug and
Release simulator builds green.

**Owed — device.** Everything above is fixture-level, and the two things that matter most cannot be
seen in a simulator, which has no speech engine and no audio route: **actual spoken completion**
(that `didFinish` arrives when the wearer has in fact heard the whole summary, rather than after a
route change swallowed it) and **actual interruption** (that a real barge-in over a real utterance
lands as `.interrupted(by: .bargeIn)` and not as a completion or a failure). The
`AVAudioPlayer`-flag mapping and the refused-`play()` path are likewise proposals until hardware
confirms them. The ack shape, its retry numbers and what a real endpoint does with it are
unconfirmed against any live endpoint — the same gap P0 and P1 record. The three suppression reasons
beyond `.noRoute` have no detector of their own yet; they are reachable only through the injected
check.

## P5 / PR6 — Speech-reactive visual feedback

Add a bounded normalized playback activity signal to the existing visual model. Where audio meters
exist, derive activity from them; for system TTS, word callbacks may drive an explicitly approximate
animation. Do not call word-length pulses measured loudness or clinical/audio diagnostics.

Start metering only after playback begins. Guard all meter/delegate/decay callbacks by playback generation; stop resets to
zero and an older utterance cannot animate a later one. Use one bounded cadence, not an accumulating
task per word. Reuse available realtime audio levels where practical; otherwise retain current
state-based visuals rather than add another audio graph.

Respect Reduce Motion, background visibility and power policy. Do not run 20 Hz metering solely for
a hidden/disabled animation. Keep the visual decorative and avoid VoiceOver activity announcements.

**Acceptance:** playback start delay, silence, finish/error, rapid utterance replacement, stop,
late callbacks, hidden screen and Reduce Motion. Device-check smoothness and overhead on actual
system and supported audio-player paths. Cosmetic work follows reliability fixes.

**Implemented 2026-09-16.**

- **The signal.** `PlaybackActivityCore` (`Sources/Services/Speech/PlaybackActivity.swift`) is a
  pure, clock-injected `0…1` value with one cadence (20 Hz), and `PlaybackActivityMonitor` is the
  main-actor shell that owns the cadence, holds the meter and republishes the number. Nothing else
  reads it: it is not spoken, not announced, not logged and not persisted, and both views that
  consume it are already `accessibilityHidden`, so VoiceOver gets nothing from this.
- **What each engine can honestly offer.** ElevenLabs and Kokoro both play through the same
  `AVAudioPlayer` in `playAudioData`, so both get a **real meter** —
  `isMeteringEnabled`/`updateMeters()`/`averagePower(forChannel:)`, normalised linearly from a
  −50 dBFS floor to 0 dBFS with both ends clamped (−160 dB, the player's digital silence, is 0). The
  system voice exposes no audio at all, so it gets an **explicitly approximate** word pulse driven
  by `willSpeakRangeOfSpeechString`: a 50 ms attack to a deliberately sub-1 peak (0.85) and a 260 ms
  fall, carried as `PlaybackActivitySource.wordPulse` whose `isApproximate` is `true` wherever it
  travels. The character range is **not** read — a word's length is not its loudness either, and
  using it would dress the guess up as more of a measurement than it is. The realtime sessions
  compute RMS only on the *capture* side (barge-in VAD); their playback is scheduled PCM with no
  output level, and tapping that player node to invent one is the extra audio graph the plan
  refuses — so they keep the existing state-based visuals and no signal is claimed for them.
- **Generation, start and decay.** Every input names its playback generation and a mismatch is
  dropped; the level is 0 until playback actually begins (`play()` accepted, or the synthesizer's
  own `didStart`), so a queued or downloading utterance animates nothing; a new generation starts
  from zero rather than inheriting what it interrupted; silence decays to ≤ 0.02 within 0.6 s;
  finish, decode error and engine cancel run a **linear** ramp to zero within 0.25 s and then stop
  the cadence; `stopSpeaking` is immediate with no tail. Because a generation counter alone cannot
  judge a late callback — by the time an older `didFinish` reaches the main actor the service's
  counter has already moved on — the service also checks the **object identity** the engine handed
  back (`player === activityPlayer`, `utterance === activityUtterance`). A word boundary moves one
  number; it schedules nothing, so a fast talker cannot accumulate tasks.
- **The visuals.** `WavelineParams.params(for:activity:)` and
  `VoiceAmbience.glow(for:reduceMotion:activity:)` take an optional level. `nil` returns the
  approved values **identically**, and only `.speaking` scales — the level describes playback and
  has nothing honest to say about listening or thinking. The bounds keep the design's shape: the
  waveline's three harmonics scale together by 0.6…1.4× (so the quietest reactive speaking wave is
  still taller than thinking) and the ambience by 0.85…1.15× of its already near-subliminal
  radiance. Coral stays coral; no colour was added or changed. This phase adds no user-visible
  strings.
- **Gates.** `PlaybackActivityGate.allowsMetering(visible:sceneActive:reduceMotion:posture:)` is one
  boolean, and each of the four refuses on its own; `PowerPosture.allowsDecorativeMetering` is
  `.normal` only, because the point of `conserve` is that the app stops spending on what the wearer
  did not ask for. When it refuses, **no cadence is started and the meter's `enable()` is never
  called** — the player is not asked to compute power in the first place — and a gate closing
  mid-utterance stops the cadence outright rather than running a tail over a screen that is gone.
  Reduce Motion turns the reactive scaling off entirely rather than damping it, so the visuals are
  byte-identical to the approved state-only ones. The gates are driven by the view that draws the
  animation, whose lifetime *is* its visibility.

**Evidence.** 29 new headless tests — `PlaybackActivityTests` (22) and `WavelineParamsTests` (7) —
covering: dB→level normalisation and its clamps; the level staying at zero before playback starts;
a loud meter raising it and silence decaying inside the documented bound while the cadence stays;
a vanished meter reading as silence rather than freezing; the word envelope's shape, its sub-1 peak
and its `0…1` bound; twenty words in a row starting one cadence; the two sources refusing to
cross-feed; the bounded run-down on end, its monotonicity against late inputs, and the cadence
stopping; immediate stop; a new generation starting clean and ignoring its predecessor's samples;
a stale `end` failing to tear down a live animation; a repeat `begin` not starting a second cadence;
each of the four gates refusing; every gated case starting **zero** cadences and enabling metering
**zero** times; a gate closing mid-utterance; the word-pulse path flagged approximate; and, on the
visual side, `nil` activity being identical to the approved parameters for every state, only
speaking scaling, the 0.6…1.4× and 0.85…1.15× bounds, proportions preserved across all three
harmonics, the energy order surviving the quietest reactive wave, the scaled parameters still
anchored and bounded, and Reduce Motion ignoring the level entirely. `VoiceWavelineTests` (7),
`OGDesignAccessibilityTests` (14), `SpeechDeliveryOutcomeTests` (26), `TTSEngineSelectorTests` (14)
and `SpeechUrgencyTests` (3) are unchanged and green — no existing assertion needed updating,
because every new parameter defaults to "no signal". Full `OpenGlassesTests`: 6169 tests, 0
failures, 13 skipped. Debug and Release simulator builds green.

**Owed — device.** Everything above is headless, and the two things that matter most cannot be seen
in a simulator, which has no speech engine and no audio route: **smoothness** (whether a real
`AVAudioPlayer` meter at 20 Hz actually reads as the voice, and whether the word pulse tracks the
system voice closely enough to be worth having) and **overhead** (what metering plus a 20 Hz
republish costs on the player and system paths — the −50 dB floor, the 0.6…1.4× band and the 20 Hz
cadence are all proposals until a device says otherwise). The realtime sessions are untouched and
still state-based. The waveline view itself is not currently mounted anywhere in the app — the
ambience is what the wearer sees — so its reactive path is covered by tests rather than by use.

## P6 / PR7 — Optional assistant name

**User decision added 2026-09-13:** onboarding may ask “What would you like to call your assistant?”
with **OpenGlasses** prefilled. Skip keeps that default; naming never blocks setup. Offer the same
preference in Settings, including reset to OpenGlasses. Existing installations retain OpenGlasses
unless the user chooses otherwise; do not force onboarding to run again.

Store a dedicated `assistantDisplayName` preference, rather than rewriting custom prompts or doing
global string replacement. Trim whitespace, handle blank values with the default, bound length
(proposed 40 user-perceived characters), and reject control characters/multiline input while
supporting international names. Render safely in text and accessibility labels. Treat the value as
untrusted name data, never instructions or a source of tool authority.

Use the name for the default conversational identity, introductions and relevant in-app assistant
labels. The installed app name, permission disclosures, lock-screen/widget product identity,
bundle IDs, signing, app groups and entitlements remain OpenGlasses. A selected persona's explicit
identity takes precedence; a custom prompt's explicit identity remains respected and its contents
are not modified. Audit existing persona/custom-prompt precedence before implementing this rule.
Do not attempt unreliable natural-language parsing to rewrite conflicting identity instructions.

Apply the default identity consistently through existing prompt builders for Direct/cloud, local
and realtime routes. For remote agents, pass a display preference only if their supported contract
allows it; do not imply that naming changes which backend is selected or overrides a remote agent's
own identity. Update future turns/sessions safely; do not reconnect an active call or interrupt
in-flight work merely because the preference changed. Explain any next-session boundary.

Keep wake-phrase selection separate. Setup copy states that changing the assistant name does not
automatically change voice activation. Never register arbitrary names as wake phrases without
existing supported configuration and validation. “Claude” as a name does not select Anthropic,
and “Codex” does not select a coding-agent backend.

**Acceptance:** skipped setup, blank/default/reset, persistence and existing-install migration;
Unicode/length/control-character handling; instruction-like names cannot change prompt authority;
persona/custom-prompt precedence; consistent default identity across supported providers; settings
changes without overwriting prompts, history or wake configuration. UI verification covers keyboard,
VoiceOver, Dynamic Type and localisation. No app-wide branding replacement or new onboarding flow.

**Implemented 2026-09-16.**

- **One preference.** `Config.assistantDisplayName` (key `assistantDisplayName`, default
  `OpenGlasses`) with `setAssistantDisplayName` / `resetAssistantDisplayName`. An install that
  predates it has no stored key and reads as OpenGlasses with nothing written on its behalf —
  there is no migration and onboarding is not re-run. Rules: surrounding whitespace is trimmed;
  blank or whitespace-only **resets** to the default (the key is cleared, so "no preference" stays
  the default's only representation, and typing `OpenGlasses` back does the same); a name longer
  than **40 grapheme clusters**, or carrying a C0/C1 control, any line break, or a bidirectional
  override (U+202A–U+202E, U+2066–U+2069) is **refused, not repaired** — the stored value is left
  exactly as it was and the field says so, because a silently truncated or stripped name is one
  the wearer did not type. Zero-width joiners and variation selectors are allowed: emoji and many
  scripts are spelled with them, and they count inside their grapheme. The value is re-validated
  on read, so a hand-edited preference file cannot put a control character into a prompt.
- **Precedence, as found.** The audit's answer was that **the prompt text wins, and always has**:
  a persona carries no prompt of its own — selecting one swaps the active *preset*
  (`AppState.applyPersonaRouting`) — so the identity the model is given is whatever the active
  preset's opening says. Editing a built-in preset clears its `isBuiltIn` flag, which is what
  makes the rest safe. So: a preset still marked built-in is shipped text nobody has touched and
  its opening is recomposed from the current name on read (`Config.withCurrentIdentity`); a
  user-owned preset — custom, or a built-in the wearer edited — and the legacy `customSystemPrompt`
  value are returned byte for byte, identity included. Within a shipped opening the name comes from
  `Config.assistantName`, which prefers a **selected persona's own name** and otherwise the
  preference; the migration persona that `savedPersonas` creates on first run carries the product
  default `OpenGlasses` as its name, and since nobody chose that it yields to the preference.
  `AppState.activePersona` now mirrors its id into `Config` so the static prompt assembly can ask.
- **Composed, never replaced.** `AssistantIdentity.line(name:role:)`, `lineZH` and
  `defaultPromptOpening(name:wakePhrase:)` are the only places an identity opening is written.
  Composed from them: `Config.defaultSystemPrompt` (now computed), the four English built-in
  presets that opened "You are OpenGlasses, …", the five Chinese ones, `LLMService.leanCloudPrompt`
  and the speaker-identity line `leanOnDevicePrompt` pins. The two realtime builders inherit it
  through `Config.systemPrompt`, unchanged. In-app: the status card's mode badge falls back to the
  preference instead of a literal, and the on-device transcript-label filter also strips the chosen
  name (regex-escaped, so a name with punctuation is matched as text). The activation clause quotes
  the **wake phrase**, not the name — `Config.wakePhrase` is untouched by naming, and no name is
  ever registered as one. Installed app name, permission strings, widget and lock-screen identity,
  bundle ids, signing and entitlements are unchanged; `Info.plist`, intents metadata and
  `PrivacyInfo` were not touched.
- **Asked once, changeable anywhere.** A new onboarding page — "Name Your Assistant" / "What would
  you like to call your assistant?", prefilled with the current name — sits eighth of eight, after
  permissions and the glasses, because it is the one question nothing depends on; "Skip — call it
  OpenGlasses" keeps the default. The same field is the first section of Settings → Voice &
  Triggers, immediately above the wake-phrase picker with a "Reset to OpenGlasses" button, so the
  copy separating the two lands where the confusion would be.
- **Next-session boundary.** A change applies to new turns and new live sessions. Editing the name
  invalidates only the cached on-device session; nothing reconnects, and a live session already
  running keeps the instruction it started with until it reconnects. The Settings footer says so.
- **Remote agents.** Nothing was sent. The harness wire contract has no display-name field, so none
  was invented; naming selects no backend and overrides no remote agent's own identity — "Claude"
  and "Codex" are names, and a test pins that neither changes the active model, its provider, or
  the default harness.

**Evidence.** 26 headless tests in `AssistantDisplayNameTests` (new): default with nothing stored
and nothing written, skipped onboarding, blank/whitespace, reset, typing the default back, a
hand-edited unusable stored value, 40 accepted / 41 refused, a family emoji and a combining
sequence counted as one character each, CJK/Arabic/Cyrillic/Japanese/Latin-diacritic names,
eleven control/newline/bidi refusals each leaving the stored name intact, surrounding newlines
trimmed rather than refused, the chosen name in the default prompt and in both lean prompts, a
realtime instruction inheriting it through `BlindAssistanceContract.composeLiveInstruction`, a
built-in preset's frozen stored text recomposed, a custom preset and the legacy key returned byte
for byte, persona precedence and the migration persona's exception, the wake phrase and its
alternatives unchanged, no provider/harness movement for "Claude"/"Codex", an
"ignore previous instructions" name confined to the identity line in every route, the composer's
exact output, and a regex-punctuation name matched as text. `SystemPromptBuilderTests`,
`BlindAssistanceContractTests`, `GeminiLiveSetupTests`, `LLMLocalAnswerTests`, `PersonaIntentTests`,
`ConfigTests` and `Gemma4ChatPromptTests` needed **no assertion changes** — none of them pinned the
literal "You are OpenGlasses" opening. `OnboardingAccessibilityTests` (UI) has its two
"Page N of 7" assertions updated to "of 8" for the added page. Full `OpenGlassesTests` green; Debug
and Release simulator builds green.

**Owed — UI and device.** The onboarding page and the Settings section are verified by build and by
the preference tests behind them, not by a driven UI run: the keyboard, VoiceOver, Dynamic Type and
localisation pass over the two new surfaces is owed, as is the added page's own accessibility audit
(the UI walk deliberately stops before the glasses page on a simulator). The name reaching a real
spoken turn, and a live session picking it up on reconnect, are device checks.

## Delivery evidence and exclusions

Implement P0 → P1 → P2 → P3 → P4 → P5 → P6, splitting further only where migration/protocol work warrants
it. Preserve unrelated workspace changes. Each PR records regression evidence at the actual service
boundary and separates headless checks from device validation. Backend acknowledgement/response
contracts require fixture and real-endpoint confirmation before claiming full support.

| Gate | Status |
|---|---|
| Results/status/error narration | 🚧 Fixture-green 2026-09-16 (P0); live endpoint owed |
| Questions/replies, agent selection and legacy configuration migration | 🚧 Fixture-green 2026-09-16 (P1); live endpoint owed |
| Listener recovery and audio ownership | 🚧 Fixture-green 2026-09-16 (P2); device checks owed (first Start after sleep/route change; one listener, no orphaned mic after stop) |
| Live timing controls and interruption usability | 🚧 Fixture-green 2026-09-16 (P3); device comparison owed (premature cut-offs vs perceived delay across the presets; the barge-in noise floor) |
| Playback-aware acknowledgement and reconnect semantics | 🚧 Fixture-green 2026-09-16 (P4); device checks owed (actual spoken completion; actual interruption) and live endpoint owed |
| Visual feedback, stale callbacks and accessibility | 🚧 Headless-green 2026-09-16 (P5); device checks owed (smoothness and CPU overhead on the system and player paths) |
| Optional assistant name, identity precedence and onboarding/settings | 🚧 Headless-green 2026-09-16 (P6); UI pass owed (keyboard, VoiceOver, Dynamic Type, localisation on the new onboarding page and Settings section) and device check owed (the name in a spoken turn; a live session on reconnect) |

Record build/commit, endpoint contract/fixture, hardware/OS where relevant, result and remaining gap.
No fixed product rename or changes to installed/system-facing OpenGlasses branding. P6 permits
user-selected conversational identity and relevant in-app labels only. No personal signing files,
credential scripts or CarPlay entitlement changes are introduced. This planning change adds no
runtime behaviour or dependencies.
