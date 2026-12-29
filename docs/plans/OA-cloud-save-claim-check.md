# Plan OA — A Cloud Reply That Says It Saved Something Needs a Call Behind It

**Status:** 🚧 P0 built 2026-12-13: the rule, the shared tool loop's re-ask and replacement, the
speech stream's hold, and tests. P3 built 2026-12-29: the same check, on or off a job, for a reply
that says something was asked, sent or set. Not yet run on a phone against a live cloud model.
**Track:** Field Assist (P0), everyone (P3). Every cloud provider; no setting.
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

## P3 — "I've asked your computer" (built)

**What was seen.** On a phone (2026-12-29, build 949.1, Voice mode, Anthropic, no job open), "ask my
computer which branch the project is on" was answered as if it had been asked. The computer got
nothing. Asked again, the assistant said it had not sent it the first time, and made the call.

**Why it was said unchecked (certain, and shown by a test that fails on the old loop).** The only
claim check on a cloud reply was P0's, which covers saves, with Field Assist on and a job open. Any
other claim was said as written.

**Why the model made no call.** Three things in the app point that way. Only a live model can say how
much each one weighs, and that has not been measured.

- **Its tool was probably not in the request.** When the full tool list is over a tenth of the model's
  window, only a core set is declared ([Plan IU](IU-on-demand-tool-schemas.md)), and `code_agent` was
  not in it. Whether that phone's list was over the line is inferred from earlier sizes, not read from
  its log.
- **The list did not say what the tool was for.** A tool outside the core set is listed by the first
  sentence of its description, and the cut fell inside "e.g.": "Control a remote coding agent (e.g.".
  Nothing about a computer.
- **A conversation loaded back has no calls in it.** History is restored as words only, so after a
  relaunch the model reads itself saying "I've asked your computer" with nothing behind it. That is
  how the history is built (tested). That the model copies it is a theory.

**The rule** (`CloudActionClaim`, `Sources/Services/LLM/CloudActionClaim.swift`, pure):

1. **What it covers.** A question or task for the wearer's computer or agent, a message, a reminder, a
   timer, an alarm.
2. **Which turns.** Every cloud turn, except one that only asks ("Did you ask my computer?") or wants
   words written or read out. On a turn that asked for none of these, only the assistant's own "I've…"
   is read, so "your alarm is set for 7" is left alone.
3. **What backs a claim.** A call this turn that could have done it and was not refused, from the
   turn's own ledger. The tool's worded refusals ("Agent Mode is off…") back nothing. A connected
   server's tool backs anything, because what it does is not known here, and so does a call nobody
   could confirm. After "Done.", any change made this turn will do.
4. **Earlier turns.** Something done earlier in the conversation may be mentioned later. In a
   conversation loaded back it is taken as possible, since its calls are gone. Neither can stand for a
   call on a turn that asks for the thing now, unless the reply says it was earlier.
5. **What happens.** As in P0, sharing its one re-ask: the model is asked once more with the tools
   still offered. A second such reply is said with the claim taken out and what was not done in its
   place: "Nothing was sent to your computer or agent. Please ask me again." The wrap-up round and a
   reply that ends on a question have no round left, so there the claim is only taken out.
6. **Nothing false is heard.** The speech stream holds the sentence, on or off a job.

**So the call is made in the first place.** With Agent Mode on and an agent or a paired computer set
up, `code_agent` is in the core set. Its first sentence now names the user's own computer, and a
tool's summary no longer ends at "e.g.", "i.e." or "vs.", which also mends `photo_log` and
`manual_lookup`.

**Known limits.** English wording, and the lines are not localised, as in P0. Other claims (lights,
music, a list, a call placed) are not covered. Live sessions are not covered (P2). A custom server is
not checked: it may be an agent with tools of its own that this app never sees. Something the app sent
without the model (a Shortcut) is not in the ledger, so a later "I've asked your computer" about it
can cost one re-ask and be taken out.

**Still to do.** A phone run: ask the computer something with the conversation just reloaded, and read
`actionClaimReasked` and `actionClaimReplaced` in the log. P1's live measure should count these too.

[Cloud save claim](../../OpenGlasses/Sources/Services/LLM/CloudSaveClaim.swift) ·
[Cloud action claim](../../OpenGlasses/Sources/Services/LLM/CloudActionClaim.swift) ·
[Tool loop](../../OpenGlasses/Sources/Services/LLM/ToolLoopDriver.swift) ·
[Speech stream](../../OpenGlasses/Sources/Services/TTS/DirectReplySpeechStream.swift)
