# Plan OA — A Cloud Reply That Says It Saved Something Needs a Call Behind It

**Status:** 🚧 P0 built 2026-12-13: the rule, the shared tool loop's re-ask and replacement, the
speech stream's hold, and tests. Not yet run on a phone against a live cloud model.
**Track:** Field Assist. Every cloud provider; no setting.
**Comes from:** [Plan NQ](NQ-one-conversation-suite-for-every-model.md), whose first phase confirmed
that a cloud reply got no save-claim check, and whose decision 13 gave the fix its own plan.

## The problem

Apple's on-device model has `AppleReplyCheck`. Downloaded models have
`LocalToolLoop.unbackedClaim`. A cloud model had neither: "Done, I've recorded supply air at 140"
with no tool call behind it reached the technician as written. The technician then believes a
reading is on the customer's record when it is not.

## P0 — the rule, the loop and the stream (built)

`CloudSaveClaim` (`Sources/Services/LLM/CloudSaveClaim.swift`) is pure and holds the whole rule.

1. **Which turns.** Only with Field Assist on and a job open, and never on a turn that only asks
   ("Has the pressure been recorded?"). The answer to a question about the record says "recorded"
   without claiming to have done it.
2. **What claims a save.** The logging claims the downloaded models are already held to
   (`LocalToolLoop.actionClaims`), and a job number said to be set (`claimsJobNumber`). A reply
   carrying a memory command claims nothing: that save is the app's own.
3. **What backs it.** Any call this turn that completed and either changed something or read the
   job's record. A reading the tool refused backs nothing, since the tool words a refusal as an
   ordinary result.
4. **What happens.** The shared cloud tool loop (`runToolLoop`) asks the model once more with the
   tools still offered, and the claiming reply is not kept. This shares the turn's one re-ask with
   the stall and silence rules. A reply that still claims is finalised with each claiming sentence
   taken out and one fixed line in their place: "I haven't saved that. Please say it again." The
   model's history holds what the wearer heard.
5. **Nothing false is heard.** Replies stream to speech a sentence at a time, before the loop has
   decided. On a job, `DirectReplySpeechStream` holds back a sentence that claims a save, and the
   rest of that iteration, until the reply is final. A backed claim is then said as written, a
   little later than it would have been. A claim made before its call ran is not said as a preamble.

The conversation suite's cloud path now plays the same end state, so its app grade for a false save
on a job is the corrected reply.

**Known limits.** The claim patterns are English, as on the downloaded-model path. A read-back
from the prompt's own job summary, on a turn that is a request and makes no call, can be taken for
a claim ("Recorded so far: …"); the model is then asked once more and normally calls the record.
The line is not localised. Live sessions (Gemini Live, OpenAI Realtime) are not covered: they do
not run this loop.

## P1 — measure it on live models (not started)

Run the NQ suite's cloud runner (NQ P4) on one provider and read the app grade for the records
group. Count how often the re-ask recovers the save, how often the line is said, and any reply
wrongly taken for a claim. Tune the patterns from that, not from guesses.

## P2 — live sessions (not started)

Decide whether a live session's spoken claim can be checked at all, given the audio is the
provider's. `LiveReplyWatch` is the place to look.

[Cloud save claim](../../OpenGlasses/Sources/Services/LLM/CloudSaveClaim.swift) ·
[Tool loop](../../OpenGlasses/Sources/Services/LLM/ToolLoopDriver.swift) ·
[Speech stream](../../OpenGlasses/Sources/Services/TTS/DirectReplySpeechStream.swift)
