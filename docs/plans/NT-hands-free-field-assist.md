# Plan NT — Hands-Free Field Assist Reliability and Practice

**Status** 🚧 Drafted 2026-12-04. P0 merged 2026-12-13. P2 built 2026-12-28, paired Display check owed. P1 not started.

**P0 as built.** `OpenGlassesTests/HandsFreeReplay/` replays the scenario below on one injected
clock. Camera freshness runs through the real `CameraService` over the test camera backend
(`filteredStill`, `isCurrent`, `readinessNow`). Photo attribution runs through a
`PhotoCaptureLedger` fed the calls the glasses backend makes; that backend's own timer and
continuation wiring needs the glasses SDK and is not exercised. Timing runs through
`TurnRecorder` and `TurnTimeline`, with the acknowledgement reported beside the answer. "Next step"
goes through `ProcedureVoiceLoop` on a real `ProcedureRunner`, and the duplicated final through
`StoppedTurnTranscript`. The "deliver once when the transcript settles" step copies the
transcription service, which needs the speech recogniser and is not run. The provider is scripted
per label. The assistant's live field turn (smart camera and the tool loop) is not driven. Four
known-bad twins (reusing the old still, taking a late photo, delivering every final, letting the
acknowledgement claim first audio) must each be caught. The paired phone and glasses baseline is
owed.

**P0 finding, fixed 2026-12-13.** The replay showed `ProcedureVoiceLoop` had no protection of its
own: a "next" that reached it twice moved the procedure twice, and the only guard was upstream in
the transcription service. The loop now takes the same "next" or "back" arriving again within two
seconds of the move it made as that move delivered twice: nothing moves, nothing is said again, and
the words never go on to a model, even when the first one finished the procedure. A move is always
followed by the step read aloud before the microphone listens again, so the wearer's own second
"next" lands outside the window. The twin that delivers every final is now caught by the event
order alone, and the procedure still moves once.

Start with one repeatable test of a technician reading an equipment label, asking a follow-up,
and moving to the next step. Use the same timed test approach to develop an explicit way to finish
long dictation and a short knowledge check for hands-free practice. Each phase can be reviewed
independently, with the test scenario first.

## P0 — Replay a hands-free job in tests

Add one test-only scenario that replays recognised utterances, invented equipment-label images,
camera session events, and scripted provider responses against the field turn and procedure
entry points. Use the existing camera freshness checks, procedure runner, and turn timeline with
an injected clock. Keep the fixture recogniser, camera, model, and audio output deterministic so
the case can run in CI without waiting on wall-clock time. Model behaviour across providers is
covered by [Plan NQ](NQ-one-conversation-suite-for-every-model.md). This case covers the interaction
between camera evidence, voice timing, and procedure state.

1. Show label A and answer a reading question. Then switch the camera session and ask a follow-up
   about label B while an old frame or late photo from A is still available.
2. Hold the visual answer until current-session evidence arrives. Exercise a second run where the
   camera times out and the app asks for a fresh view. A late callback from A is discarded in both
   runs.
3. Deliver label B in the successful run and assert that the answer uses B. Then say “Next step”
   and assert that the procedure advances exactly once, including when the final speech event is
   delivered twice.

**Acceptance** The scenario passes with the expected inputs and fails when a fixture deliberately
accepts stale evidence or advances twice. Assert the order of the events and report speech-end to
first audible answer using the existing timeline. Record acknowledgements separately so a quick
“One moment” cannot make a slow answer look fast. Run the same sequence on a paired phone and
glasses to establish the first device baseline before setting a latency target.

[Camera readiness](../../OpenGlasses/Sources/Services/Camera/CameraReadiness.swift) ·
[Photo capture ledger](../../OpenGlasses/Sources/Services/Camera/PhotoCaptureLedger.swift) ·
[Turn timeline](../../OpenGlasses/Sources/Services/Diagnostics/TurnTimeline.swift)

## P1 — Let the wearer finish a long dictation

Pilot an opt-in extended turn in Direct mode for English-language Field Assist debriefs. Start it
from the existing debrief flow and show that the mic is listening. The wearer can pause to think
between readings or observations and say a standalone “over” to submit the turn. A word inside
“turn it over” stays in the transcript. Offer an on-screen “Finish dictating” control for the same
action. Once the turn settles, the wearer can choose “That’s it — write it up” to review the debrief.
Start the pilot with a ten-second silence fallback and tune it from device results.

Use the existing end-of-turn and transcript-settling paths. Accumulate recognised text across
short pauses, settle the final recognition result, and remove the terminator before handing the
turn to the debrief. The turn enters the existing review and save flow. An empty turn returns to
listening or closes on timeout. A route interruption or cancellation stops the mic and leaves the
debrief available for review under its current rules. Apply the same policy to general notes if
the debrief pilot is useful.

**Acceptance** Cover an ordinary pause, standalone “over,” “turn it over,” repeated final events,
timeout, manual finish, and route interruption. Verify on both the phone and glasses mic that a
paused wearer can finish one intact turn and review it against the correct job before saving.

[End-of-turn policy](../../OpenGlasses/Sources/Services/Audio/EndOfTurnPolicy.swift) ·
[Transcript settlement](../../OpenGlasses/Sources/Services/ASR/StoppedTurnTranscript.swift) ·
[Debrief flow](../../OpenGlasses/Sources/Services/FieldAssist/Job/GuidedJobFlow+Debrief.swift)

## P2 — End a practice procedure with one knowledge check

Ship one original practice walkthrough for an invented equipment label. Show a single step at a
time in the existing procedure HUD. Let the wearer advance by voice or the lens controls. At the
end, show an authored multiple-choice question, give a short explanation after an answer, and let
the wearer retry or revisit the relevant step. Keep the instructional text available on the phone
and lens so a step remains usable when its optional clip cannot play.

Represent the question and correct answer through the existing procedure answer and branch rules
where possible. Keep progress and outcome in the practice run. Reuse the same choice semantics
planned for apprentice practice if that work is available by implementation time. The app grades
the answer against the authored choice and leaves any formal sign-off to the existing human process.

**As built (2026-12-28).** A procedure may carry an optional `knowledge_check`: a question, two to
four options in the `choice` answer's own shape, the right one's id, an explanation, and optionally
a hint and the step to revisit. `PracticeRun` (pure) walks the steps and grades against the authored
id; `PracticeSession` puts it on the existing task card, so the lens buttons and spoken words are the
procedure's own; `PracticeView` is the phone page (Modes tab, Practice). The app brings one
walkthrough, an invented pump's label, and a vault's procedures that end in a question are listed
under it.

One change from the text above: practice does not go through `ProcedureRunner`. The runner logs every
step to the job and opens a task on it, so a practice run holds no session, logger or task, and
nothing can reach the record. It follows that in practice a step's typed answer is not asked for and
branch rules do not run; the learner picks the route by its `condition`. A run is not kept when its
page closes. Practice leaves the lens alone while a job's procedure or a playbook has it.

**Acceptance** A wrong answer keeps the practice open and offers feedback. A correct answer marks
the practice complete once. Verify phone and lens input, back and retry, and the text fallback on a
paired Display. Confirm that the practice outcome stays out of the job record and sign-off.

[Procedure HUD](../../OpenGlasses/Sources/Services/Display/ProcedureHUDTaskSource.swift) ·
[Procedure answers](../../OpenGlasses/Sources/Services/FieldAssist/ProcedureAnswer.swift) ·
[Apprentice practice plan](JI-apprentice-support.md#10--practice-exam-preparation-crew-cases-point-and-name)

## Follow-ups in existing work

- **Remote expert viewer.** When testing the WebRTC transport, feed numbered synthetic frames
  through its existing frame publisher. Verify in the browser that frames arrive in sequence and
  advance after a forced pause. This gives support a camera-free way to isolate rendering or relay
  failures. [WebRTC transport plan](L-webrtc-expert-transport.md)
- **Desk-side agent.** Add one timed voice round trip to the existing device acceptance pass.
  Measure speech-end to first audible response. Test that “no thanks” reaches the specific pending
  question when it is an offered choice and behaves as an ordinary conversational reply when the
  question has already settled. [Desk bridge plan](IC-desk-coding-agent-bridge.md) ·
  [Agent choice plan](IA-agent-choice-questions.md)
- **Battery diagnostics.** If support needs to compare battery drain, prototype an opt-in local
  diagnostic using already reported glasses readings. Mark observation gaps and compare camera,
  Display, and idle only within continuous samples. Publish a rate only when device measurements
  support it. [Glasses connection service](../../OpenGlasses/Sources/Services/GlassesConnectionService.swift)
