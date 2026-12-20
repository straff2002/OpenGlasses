# Plan CU — Voice Turn Latency & Instrumentation

**Status: 🚧 P1 + P2 PR1 shipped 2026-08-22** ([#311](https://github.com/straff2002/OpenGlasses/pull/311), [#320](https://github.com/straff2002/OpenGlasses/pull/320)) — `TurnTimeline` + `TurnLedger` + `TurnRecorder` + the Developer-panel view, with the marking calls threaded through the Direct-mode turn path in `OpenGlassesApp`; `EndOfTurnPolicy`/`SpeechActivityGate`/`MicInputGain` behind the detector seam, none installed yet (27 tests). The two deliberate P1 exclusions stand (the realtime managers have no turn boundaries wired, so no realtime turn is recorded; no Direct spine can yet produce a negative `ttsLeadIn`). **P2 PR2 built 2026-11-24** behind `Config.acousticEndOfTurnEnabled`, **default off** (Developer panel › End of Speech): `SpeechHopChunker` (16 kHz resampling, converter rebuilt on a format change, per-route gain, exact 256 ms chunks with 64 samples of context, audio-clock times), `SileroSpeechActivityDetector` (render-thread intake under a lock, drop-oldest hand-off to one ordered consumer, transitions only to the main actor, soft-fail at load and at prediction), `SileroVADModel` (our own Core ML runner over the bundled model), `SpeechActivityGate.Configuration.silero` and the felt-delay step table. The model is vendored (~1 MB, MIT), with no Swift package and no network path. **Mid-sentence hold built 2026-12-20** (`UnfinishedSentence`, policy rule 5): behind the same switch, a sentence that stops on "and", "the" or "um" waits for the timer instead of the 0.4 s grace. **Owed:** catalog sync for the new Developer strings; the VAD barge-in rider; the realtime managers; CU P5 device tuning (thresholds, false-cut rate).

Every Direct-mode turn pays a fixed floor of dead air before the model is even asked.
`TranscriptionService` commits a turn on a silence timer whose window is
`SpeechContinuationPolicy.baseWindow` = **2.0 s**, widened to `questionWindow` = 6.0 s when the
assistant's own reply was question-shaped ([CO](CO-identity-budget-turn-taking.md) Item 4). That
window is load-bearing and CO was right to widen it — but it is measuring the wrong thing. It asks
*"has the recognizer been quiet for N seconds"* as a proxy for *"has the wearer finished talking"*,
and the proxy is bad in both directions at once:

- `SFSpeechRecognizer` delivers partials in **bursts with ~1 s gaps while the user is still
  speaking**, so any window short enough to feel responsive fires mid-sentence.
- Every *completed* turn pays the whole window as silence before the backend is touched, so a fast
  cloud model and a slow local one finish about as far apart as their windows — which is to say,
  not very.

CO Item 4 already established the cost asymmetry ("waiting too long is mildly awkward, cutting
someone off mid-thought loses the turn entirely") and resolved it by *lengthening*. **This plan does
not relitigate that.** It changes the *signal* so the trade-off stops being forced: decide
end-of-turn from the **audio**, where the question "did speech stop?" is directly answerable, and
demote the timer to a backstop. Our own code has named this as the intended follow-up since the
on-device ASR work — `TranscriptionService.swift:54-57`: *"VAD-based endpointing + on-device partial
results are the staged follow-up."*

Two paths were considered and are **rejected up front**, because both are cheaper than VAD and both
are known dead ends:

- **Adaptive transcript timing** (shorten the window when partials look settled) — the burst pattern
  above is not distinguishable from a finished sentence at the timing layer.
- **Grammatical completeness** of the partial ("does this parse as a whole sentence?") — *"what's the
  weather"* is both a complete sentence and a prefix of *"what's the weather in London tomorrow"*, so
  a completeness test commits mid-utterance. This is a semantic dead end, not a tuning problem.

Both rejections have since been **corroborated in the field, twice, independently**: two separate
builds of comparable apps shipped a transcript-completeness endpointer (dangling-word and filler
lists shortening the window when the partial "reads finished"), one of them reverted it the same day
for cutting users off, and the surviving path in both cases is acoustic. That is not a reason to
change this plan — it is the reason not to spend a week re-discovering it cheaply first.

## Why instrumentation lands first

We cannot currently verify any latency claim about this app. `Diagnostics/SubsystemTestRunner`
covers cold-start subsystem checks; **nothing measures a live turn**. Perceived slowness is
attributed by feel, and feel is exactly what gets this wrong — a fixed endpointing window is
invisible to intuition because it is identical on every turn and therefore reads as "the app's
speed" rather than as one stage you could remove.

So **P1 is instrumentation and it ships before the fix.** Otherwise P2 is tuned by vibes and P3 is
guesswork. This ordering is the point of the plan, not an accident of it.

## P1 — `TurnTimeline` (pure core, lands first)

A value type holding the timestamps of one voice turn, with derived durations. Pure — no I/O, no
`Date()` inside, stages injected — so every derivation is unit-testable against fixture turns.
Stages are optional throughout: a turn can be abandoned at any point (interrupted, superseded,
error) and a **partial timeline is still worth recording**.

### Stage taxonomy

| Mark | Meaning |
|---|---|
| `heldAt` | utterance parked by `TurnAdmissionPolicy.deferToQueue` (ours) |
| `speechEndAt` | the mic went quiet — end-of-turn decision point |
| `commitAt` | handed to a backend |
| `firstTokenAt` | backend produced first output — *"is the model slow?"* |
| `generationDoneAt` | model finished the reply |
| `ttsRequestedAt` | text handed to the speech engine |
| `firstAudioAt` | **the wearer actually hears something** — perceived latency ends here |
| `hudRenderedAt` | reply mirrored to the lens (ours) |
| `spokeDoneAt` | playback finished |

Plus spans that sit *inside* other stages and must be visible separately: `frameGrabSeconds`,
`toolSeconds`/`toolIterations`, `heldSeconds`. Plus tags: `backend`, `model`, `ttsEngine`,
`micRoute`, `abandoned`, `interrupted`.

**The headline metric is `perceivedLatency` = `speechEndAt` → `firstAudioAt`.** Everything inside it
is dead air from the wearer's point of view, and it is the number this whole plan exists to move.

### Meld or adopt wholesale — decided

The taxonomy above is a well-trodden shape for voice agents and there is nothing to gain by
inventing our own. The decision splits four ways:

1. **Taxonomy and headline metric — adopt wholesale.** speechEnd → commit → firstToken → genDone →
   firstAudio → spokeDone, with perceived latency as the number that matters.
2. **The four derivation invariants — adopt wholesale.** These are the expensive part; each one is a
   correction that costs a bug to learn:
   - **tok/s comes only from the library-reported pair** (`tokenCount`, `generateTime`), both
     *accumulated across generation passes*, never from timeline deltas. Timeline stamps are
     first-wins and get backfilled for non-streaming backends, so a rate derived from them can
     silently cover a different span than the tokens it divides. Two distinct failure modes live
     here: a microsecond window dividing into millions of tok/s, and pass-2's token count paired with
     pass-1's time window. Keep a minimum-window sanity guard; **no rate is better than a fictional
     one.**
   - **TTS lead-in is signed on purpose.** `generationDoneAt` → `firstAudioAt` going *negative* means
     speech started while the model was still generating — the good case, and the entire point of
     sentence-streaming. Clamping negatives to nil (as every other stage does) deletes the metric on
     exactly the turns it exists to characterise.
   - **TTS time-to-first-byte is a distinct metric** from lead-in: `ttsRequestedAt` → `firstAudioAt`.
     On a streamed reply the first sentence reaches the engine long before generation ends, so
     lead-in can be negative while TTFB stays positive. This is the one that answers "how slow is
     synthesis?"
   - **Frame-grab time is held separately.** It happens between commit and first token, so vision
     TTFT *includes* it — comparing vision TTFT against text TTFT without subtracting it blames the
     model for time spent waiting on the glasses' Bluetooth stream.
3. **Stages — meld, because our turn is structurally bigger.** Four additions are not optional
   polish; without them the numbers actively lie on our most common turn shapes:
   - **`toolSeconds` / `toolIterations`.** We have 36+ native tools behind `ToolLoopDriver`, so one
     turn can be several LLM round trips with execution between them. Without this split, a turn
     that spent four seconds in a HomeKit call reports four seconds of "model latency" and we go
     optimise the wrong thing.
   - **`heldSeconds`.** `TurnAdmissionPolicy.deferToQueue` parks an utterance (up to `maxHoldAge`
     = 20 s) and replays it when the running turn finishes. That turn's clock starts before its own
     speech ended; unrecorded, its perceived latency is nonsense.
   - **`micRoute` tag.** `MicRoute` is three-way (phone / glasses / headset). An 8 kHz Bluetooth HFP
     link and the phone's 48 kHz mic are two different populations for every acoustic metric in P2 —
     mixing them produces an average that describes neither.
   - **`ttsEngine` tag over a three-engine chain.** Ours is ElevenLabs → Kokoro → iOS, and the first
     is **network** while the second is **on-device Metal**. Those aren't voices, they're three
     different pipelines: cloud TTFB includes a round trip, and Kokoro synthesising on the GPU
     measurably slows local decode, so tok/s is only comparable *within* one engine.
4. **Code — rebuild, don't port.** It's a ~150-line pure struct; the value is the design decisions
   above, which are now written down here. Porting source would also pull an attribution obligation
   into About for something we can write in an afternoon.
5. **Sinks — skip entirely.** No InfluxDB, no Grafana, no `docker-compose`, no push. It lands in the
   existing Settings → Advanced → Developer diagnostics surface as an on-device ring buffer with a
   debug export. This is not just scope control: **any push sink becomes an egress question** we then
   have to answer for HIPAA mode and for `PrivacyFilterScope`'s "every egress is filtered" rule. An
   on-device ring buffer has no such question, and per-turn latency is a debugging tool for us, not
   a product surface for the wearer.

### Deliverables

- `TurnTimeline` value type + derivations, with fixture-turn tests covering each invariant above
  (including a negative-lead-in turn and a two-pass tool turn, since those are the ones prior art
  got wrong).
- A bounded in-memory `TurnLedger` (ring buffer, count- and byte-capped) and marking calls threaded
  through the existing turn path in `OpenGlassesApp`.
- A Developer-panel view: last N turns, stage breakdown, and the aggregate split by `backend` ×
  `ttsEngine` × `micRoute` (never pooled — see the tagging rules above).

**Deferred out of P1, deliberately:** the two realtime backends are *modelled* (`TurnBackend`
carries them, cohorts keep them apart) but not *produced* — neither session manager has turn
boundaries wired to the recorder, so no realtime turn is recorded and the Direct-vs-realtime
baseline under Non-goals below cannot be read off the panel yet. Wiring those two managers is the
first follow-up, not part of P1's diff. Likewise `ttsLeadIn` is signed and will stay signed, but no
Direct-mode spine can currently produce a negative one: every spine hands the whole reply to the
speech engine after `generationDone`, so a panel full of positive lead-ins means "no streaming
hand-off exists to measure", not "sentence streaming is off".

## P2 — Acoustic end-of-turn

**Split into two PRs, and the split is the house style rather than a compromise.** PR1 (built
2026-08-22) is everything that can be decided and tested without a model: `EndOfTurnPolicy`,
`SpeechActivityGate`, `MicInputGain`, the `SpeechActivityDetecting` seam with
`NoSpeechActivityDetector` as the shipped default, and `TranscriptionService` rewired so *every*
end-of-turn deadline comes from the policy. With no detector installed the policy takes rule 1 and
returns the deadline the old timer used, so "unchanged when unavailable" is a property of the code
rather than a claim about it — which is what makes it safe to land the arbitration before the
signal exists. 27 tests.

PR2 is the detector itself: the Silero backend behind the seam, the `AVAudioConverter` resampling
and hop chunking (drop-oldest, converter rebuilt on route change), and the flag that installs it.
It was held back deliberately — it is a new pinned dependency whose thresholds cannot be set
anywhere but on device, and shipping it in the same diff as the arbitration would mean neither
could be reviewed on its own terms.

**PR2 built 2026-11-24, default off.** What landed, and the calls made while building it:

- **The pieces.** `SpeechHopChunker` is the pure half: any capture format in, 16 kHz mono out
  through an `AVAudioConverter` rebuilt whenever a buffer's format differs from the last one's,
  `MicInputGain` per route, exact 4096-sample hops with the previous chunk's last 64 samples in
  front (the model's input), each stamped by its sample position on the epoch's anchor rather than
  when the model ran. `SileroSpeechActivityDetector` holds the render-thread side under an
  `OSAllocatedUnfairLock` and hands chunks to one consumer through an `AsyncStream` that buffers
  the newest four (one second): the consumer scores strictly in order, threads the LSTM state,
  feeds `SpeechActivityGate.Configuration.silero`, and sends only transitions to the main actor.
  `SileroVADModel` is our own runner: it loads the bundled `.mlmodelc` from the app bundle with
  `.cpuAndNeuralEngine`, off the main thread, and reads the feature names from the model.
- **Thresholds, provisional for P5.** Onset 0.65, release 0.50, `minSpeechDuration` 0.12 s (one
  loud 256 ms chunk is never speech: the second consecutive chunk confirms it), `minSilenceDuration`
  0.5 s = three quiet chunks. `SpeechActivityGate.feltEndOfTurnDelay` documents the step table the
  chunking imposes: 0.77–1.02 s felt at 0.5 s, against today's 2.0 s window from the last partial,
  and 0.3 s feels the same as 0.5 s, so P5 should tune in whole chunks.
- **A route change mid-utterance** rebuilds the converter and starts a new chunk epoch; the
  consumer zeroes the LSTM state (learned at another sample rate, garbage now) and restarts the
  gate's runs but keeps whether the wearer is talking (`SpeechActivityGate.restart(speaking:)`).
  Resetting that too would leave a wearer who stops right at the flip never heard to stop, and
  rule 4 would hold the turn to the backstop.
- **Availability is fixed per utterance.** The model loads when the switch first installs the
  detector; until it has, the timer decides. A model finishing its load mid-utterance waits for
  the next one, and a prediction that throws turns the detector off for the rest of the run.
- **The switch** (`acousticEndOfTurnEnabled`) is read once per utterance in `startRecording()`,
  so a flip installs or removes the detector at the next boundary. Off installs nothing; the
  tap closures carry no extra call.
- **The energy gate on the upload path is not a detector.** `TranscriptionService`'s
  `EnergySpeechScorer` stands in for partials on the OpenAI upload engine (it re-arms the timer
  and never reaches `handleSpeechActivity`); the Silero detector feeds the policy's acoustic input.
  On that path both run from the same buffers and the policy arbitrates.

**Mid-sentence hold, built 2026-12-20.** With the switch on, "send this to Max and…" followed by a
breath was sent unfinished: the detector is right that the wearer went quiet, and 0.4 s later the turn
was gone. `UnfinishedSentence` looks at the live transcript's last word, and rule 5 of
`EndOfTurnPolicy` uses the answer.

- **This is not the grammatical-completeness test rejected at the top of this plan.** That one would
  have *ended* turns on a sentence that looked complete. This only ever makes the wait longer, so a
  miss leaves today's behaviour and a false hit costs a wait, never a cut.
- **The bound is the timer already in force.** The hold hands the turn back to the silence window
  (2.0 s from the last partial, the wearer's chosen pause, or 6.0 s after a question), so this rule
  never makes a turn end later than it would with the switch off. No new constant to tune.
- **Word lists per recognition language:** English, French, Spanish, German, Italian, Portuguese and
  Dutch. Any other language changes nothing. Words that also end ordinary speech are left out ("on",
  "so", "at", German separable prefixes, Spanish "para"), and English "to", "of", "with", "from",
  "for" and "into" don't count after a question word ("what's this made of"). None of the lists
  has been checked by a native speaker or against real transcripts yet.
- **Engines that transcribe on stop** (on-device SenseVoice, OpenAI) have no live words, so nothing
  changes for them.
- **Measured two ways.** `unfinishedHold` is a new end-of-turn reason: the hold ran out and nothing
  came, which is what the rule costs. `TurnTimeline.heldMidSentence` with any other reason means the
  wearer went on, which is a cut avoided. Both show in the Developer panel and are kept in the support trace.

Owed from PR2: the catalog sync for the Developer panel strings; the barge-in rider below; the
realtime managers; P5's device tuning and false-cut rate. One thing for P5 to watch: when the
recognizer hears speech the detector never scores above onset (a very quiet talker), rule 4 holds
the turn to the backstop rather than the timer window — a `detectorBackstop` share in the panel is
the sign.

Two riders landed with PR1 rather than PR2, on the plan's own reasoning. `MicInputGain` ships
**with** the thresholds it normalises for, since tuning against an un-normalised level and then
normalising invalidates the tuning. And `EndOfTurnPolicy.Reason` is recorded onto the P1 timeline
(`TurnTimeline.endOfTurnReason`, shown as a chip in the Developer panel), so the question "did P2
work" is answered by comparing `perceivedLatency` across `acoustic` and `silenceTimer` turns on one
mic route — the measurement loop P1 exists to close.

**One reading resolved.** The plan says to set the threshold *above* the library default (an 8 kHz
HFP link's noise floor reads as speech at the default, and a detector that believes speech never
stops is a hot mic). Taken alone that pushes against the stated asymmetry, where the expensive
mistake is cutting the wearer off. Both hold under hysteresis, which is what shipped:
`onsetThreshold` sits above the default and a *lower* `releaseThreshold` plus `minSilenceDuration`
carry the protection against the expensive mistake, at the point where it is actually made.
`EndOfTurnPolicy` gained a fourth rule for the same hazard — a detector claiming speech forever
gets a bounded hold, then hands the decision back with a distinct `detectorBackstop` reason, so a
mis-set threshold shows up as a share in the panel instead of as a hung turn.

### `EndOfTurnPolicy` (pure core)

Arbitrates the acoustic signal against the existing timer, and it is where the CO Item 4 semantics
get preserved rather than overwritten:

- **Detector unavailable ⇒ byte-for-byte today's behaviour.** The timer path stays exactly as it is.
  Voice input degrading to "as it was before" is acceptable; breaking it is not.
- **Speech observed, then ended ⇒ commit after a short grace.** This is the case that removes the
  2 s floor.
- **Speech never started ⇒ the timer still owns the decision, at the CO Item 4 window.** This is the
  subtle half: `questionWindow` exists for a wearer who is *thinking about their answer*, i.e. has
  not started speaking. Acoustic endpointing has nothing to say about that wearer, so the 6 s window
  survives untouched as a **no-speech** window. Conflating the two would quietly re-break the exact
  case CO shipped to fix.
- **Threshold asymmetry mirrors CO's.** Set the detector's speech threshold *above* the library
  default: the glasses HFP mic is 8 kHz and noisy, and a false "speech" costs a little latency
  whereas a false "silence" cuts the wearer off mid-sentence. Same asymmetry, same direction, one
  layer down.

### `SpeechActivityDetector` (behind a seam)

On-device Silero VAD on the Neural Engine, scoring 16 kHz mono in fixed hops. Soft-fail throughout:
if the model won't load, `isAvailable` stays false, no events are emitted, and `EndOfTurnPolicy`
falls through to the timer.

**Where it taps: nowhere new.** `TranscriptionService` already installs a tap
(`TranscriptionService.swift:164`, `:224`) and accumulates `Float` samples for the on-device ASR
path. The detector is fed from those same buffers. A second tap would be the wrong move on two
counts — `WakeWordService` owns the shared engine (`sharedAudioEngineProvider`), and CJ's tap-format
audit plus AO's audio-session work exist precisely because taps and route changes are where this
subsystem breaks.

Threading rules, all forced by the fact that `feed(_:)` runs on the **Core Audio render thread**
~45×/sec:

- Never block, never allocate unpredictably, never hop to the main actor in `feed`. Convert and
  accumulate under a lock; hand full chunks to an `AsyncStream`; a single consumer task drains it in
  order (streaming VAD state must be threaded sequentially).
- **Drop oldest under backpressure**, don't queue. Stale audio is worthless for a liveness decision,
  and a growing backlog reports speech-end later and later — the failure mode is a slow leak into
  exactly the latency we're removing.
- **Rebuild the converter on route change.** A converter built for the old format emits garbage
  after the route flips, and we flip routes as a matter of course (`MicRoute`, "Hey Meta" stealing
  the route, glasses connect/disconnect). [CW](CW-realtime-audio-rig-recovery.md) P1 makes the same
  format-changed test the trigger for rebuilding the *graph*; same hazard, one layer up, and the two
  should read the format from one place rather than each caching their own idea of it.
- Callbacks reach the main actor only on speech start/end transitions — a few times per turn.

### Rider: cheaper barge-in

`WakeWordService.onBargeIn` currently fires on recognised *text* during TTS. A VAD speech-start
event is the same signal several hundred milliseconds earlier and without a recognition round trip.
Wire it as an additional trigger, not a replacement — the text path also carries the utterance,
which the barge-in handler uses.

### Rider: per-route input gain

Every threshold in this section is calibrated against a signal level, and that level is not
comparable across routes — the phone mic at arm's length reads far quieter than a glasses mic at the
temple, which is the acoustic half of why `micRoute` is a cohort tag in P1 rather than a footnote. A
clamped per-`MicRoute` input gain, applied before the detector sees the samples, is what makes one
threshold pair mean the same thing on both routes. It must land **with** the threshold work, not
after it: tuning a threshold against an un-normalised level and then normalising the level
invalidates the tuning. [CW](CW-realtime-audio-rig-recovery.md) notes the same rider from the rig
side and defers it here on purpose, so it is not tuned twice against two different populations.

### Dependency decision

**Settled 2026-11-24 (owner): vendor the model, write our own runner, no Swift package.** The
candidate package pulled in far more than the VAD path — speech synthesis and diarization modules,
a prebuilt binary framework, and a model fetcher that downloads at run time — which is the
fallback condition this section named. So PR2 bundles only a Core ML conversion of Silero VAD
(`silero-vad-unified-256ms-v6.2.1.mlmodelc`, ~1 MB, MIT, Silero Team) and loads it with a small
runner of our own (`SileroVADModel`). Nothing reaches the network: there is no fetch path and no fallback loader, and a
guard test fails the suite on one. Attributed in Settings › About › Attributions.

## P3 — Local-model time-to-first-token (gated on P1's numbers)

Two changes that plausibly halve local TTFT:

- **KV prefix cache across turns** — the substrate has shifted since this was written: Plan DZ's
  llama.cpp backend now exists and clears the KV cache per request **by policy**
  (`LlamaCppLocalInferenceBackend.swift:523`), so "no prompt cache" no longer describes the whole
  local-model substrate, only that policy choice. Our `SystemPromptBuilder` prompt (large, and it
  grows with every tool we add) is still prefilled on **every turn** instead of once per session —
  revisiting the clear-per-request policy is now the concrete lever.
- **Per-model routing-prompt sizing** — a capable model needs a short instruction; a small model
  needs the fully-worked examples. One prompt for both means either the big model reads an essay or
  the small one guesses.

**Explicitly gated on P1.** Only worth doing if the timeline shows TTFT is the next-largest stage
after endpointing, and there is a real cost on the other side: a retained KV cache holds memory that
`LocalModelBudget` / `MemoryHeadroom` exist to reclaim, and jetsam kills are a documented failure
mode of this subsystem (per `project_local_model_background` and the CK/local-model history). Do not
start this before P1 lands.

## P4 — Front-of-turn: wake-word pre-roll

P2 removes dead air at the **end** of an utterance. There is an equal and separate amount at the
**start**, and it is paid by the wearer in the most annoying currency available: having to say it
again.

Today the wake word opens the turn and everything spoken *in the same breath* after it is lost —
`WakeWordService` detects, we tear down its recognition and stand up the turn's own capture, and the
audio in that gap goes nowhere. So *"Hey Glasses, what time is it"* answers with a listening cue and
waits, and the wearer repeats the question they already asked. The fix is not faster hand-off; the
gap is structural. **Keep the audio.**

### `WakePreRollRing` (pure core)

A bounded ring of PCM16 mono at the capture rate holding the last ~2 s, fed from the **same tap the
recognizer already reads** — a second tap is the wrong move for the reasons P2 gives, and
`WakeWordService` owns the shared engine either way. Pure, allocation-free after construction,
oldest-falls-off, unit-tested against fixture writes.

The non-obvious requirement is that a ring of samples is not enough on its own: we need to know
**where in it the wake phrase ended**, or we replay the wake word itself into the turn and the model
answers a question that begins with its own name. So the ring carries an **audio clock** — an epoch
marked per recognition request — and the wake phrase's end is located from the detecting result's
own segment timing (`segment.timestamp + duration`), not from wall-clock. Wall-clock cannot work
here: detection latency is variable and the ring is written on the audio thread.

Rules that make it safe rather than clever:

- **Not locatable ⇒ replay nothing.** A bare wake word must open the turn and stay silent. Guessing
  an offset is worse than the status quo, because a wrong guess feeds a fragment of the wake word in
  as the user's question.
- **Stale ⇒ discard.** A pre-roll older than a few seconds describes a different moment; hand back
  nil and let the turn start clean.
- **Survives recognizer restarts.** The recognizer is restarted routinely (`WakeWordService` cycles
  it); the ring is fed by the tap, not the recognizer, so a restart re-marks the epoch and keeps the
  audio.

### Wiring

- **Direct mode:** the pre-roll tail is prepended to the turn's transcription input, so the
  utterance the backend sees is the whole breath.
- **Realtime backends:** bring the mic up **before** the socket, buffer frames through the handshake,
  and send the pre-roll as the session's first audio append once connected. The handshake is dead
  time we currently spend deaf; this is the same "keep the audio" move applied to a different gap.
  Note this is *not* the endpointing work the Non-goals below exclude for realtime — those sessions
  endpoint server-side and stay that way; this is about what they are given to start with.

Measured, not asserted: P1 gains a `preRollMilliseconds` span, and the win shows up as
`speechEndAt` → `commitAt` shrinking on wake-initiated turns specifically. If it doesn't, the ring
is mis-located and the guard above should be firing.

## P5 — Device measurement (deferred)

Needs hardware, and gates the shipped defaults:

- Perceived latency before/after, on **both mic routes** (phone and glasses HFP) — reported
  separately, never pooled.
- False-cut rate: how often acoustic endpointing commits mid-sentence at the chosen threshold. This
  is the metric that can veto the feature; a latency win that cuts people off is not a win.
- The mid-sentence hold: `heldMidSentence` turns the wearer finished against `unfinishedHold` turns
  that only waited, per language, with real hesitations on both mic routes.
- Detector cost: Neural Engine load, battery, thermal over a long session.
- Route-change behaviour: converter rebuild across a glasses connect/disconnect mid-turn.
- Pre-roll correctness (P4): the wake word never appears in the transcript, and a one-breath
  *"<wake word>, <question>"* is answered without a repeat — on both mic routes.

## Non-goals

- **Gemini Live and OpenAI Realtime endpointing.** Both already endpoint server-side and are fine;
  this is a Direct-mode plan. The *timeline* should still cover realtime turns, because comparing
  Direct-mode against them is the most useful baseline we have.
- **A telemetry service.** No server, no push, no consent surface — see P1 item 5.
- **Reopening CO Item 4.** The question window stays; it changes meaning (no-speech rather than
  post-speech), it does not shrink.

## Open questions

- Should VAD also replace `noSpeechTimeout` (currently a flat 10 s)? Probably, but it's a different
  failure mode — nobody spoke at all — and can follow.
- Does the on-device ASR path (`OnDeviceASREngine`, whole-buffer SenseVoice) want VAD endpointing
  too? Its own comment says yes. It's the natural second consumer of P2 and would let that path stop
  depending on the caller's `stopRecording()`.
- Ring-buffer size and whether the debug export is on by default in Debug builds only.

## Amendment 2026-10-10: sentence streaming is Plan HZ

The [October 2026 ecosystem review](../ecosystem-review-2026-10.md) confirmed that
`speakStreaming` has one caller, the OpenClaw stream, and that Direct mode speaks only after
generation ends. This plan was checked for an unbuilt phase that owns the fix and has none (P2 to
P5 are end-of-turn, local time-to-first-token, pre-roll and measurement), so the work is drafted as
Plan [HZ](HZ-direct-mode-sentence-streamed-speech.md). Nothing here changes: HZ's acceptance test is
this plan's signed `ttsLeadIn` going negative on streamed Direct turns, read through P1's cohorts.

**2026-10-21:** HZ P0 + P1 are built behind a default-off flag; a streamed turn now stamps
`ttsRequested` and `firstAudio` at its first sentence. HZ P2 (device numbers through this plan's
cohorts) is owed.
