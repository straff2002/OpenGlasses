# Plan JD — Apple Intelligence Gets the App's Tools

**Status:** 🚧 P0 built 2026-10-18 · window follow-up built 2026-10-20 · false-claim fixes merged
2026-12-01 (PR 1316) · the fixes from four phone runs merged 2026-12-03 (PR 1336): job starts on iOS
27.3 and the full-window retry worked on the fourth run; its own last fixes weren't rerun on a phone ·
read-only on a job merged 2026-12-03 (PR 1337, owner decision 2026-12-02), not yet on a phone ·
manual questions get the honest line and "show page N" is routed in code, built 2026-12-03, not yet
on a phone · everyday tools picked by the turn's words, changes nobody asked for refused and unbacked change claims replaced, built 2026-12-03 (see [Everyday turns](#everyday-turns-phone-run-of-2026-12-02)), not yet on a phone · pictures on iOS 27, built 2027-01-01 (see [Pictures](#pictures-2027-01-01)), not yet on a phone · device pass owed · P1 planned

**Field report (2026-11-30, build 808, iOS 26.5.2).** A Field Assist job with no signal ran on this
model. See [False claims](#false-claims-field-report-of-2026-11-30).

**Manual answers (2026-11-20).** The window follow-up below keeps manual questions off this model.
[Plan MP](MP-apple-intelligence-manual-answers.md) drafts the way back: the app retrieves the
passages and the model only reads them, on Apple's Private Cloud Compute model (iOS 27, a daily
per-user allowance) when online and on the device otherwise, with the answer checked against the
passage in code. MP P1 also takes P1's "measured budget" below, reading
`SystemLanguageModel.contextSize` at runtime instead of assuming 4,096.

**Window follow-up (2026-10-20).** A field report showed "open a new job" on the on-device model
overflow its window on a brand-new conversation, retry three times (re-running `field_session`
each time) and be reported as a max-tokens stop. Now: the on-device path has its own instructions
under 4,800 characters (`AppleOnDeviceInstructions`: the persona without its camera section,
condensed only when it does not fit; authored short app guide and safety policy; a compact job
summary instead of the vault and manual passages; memory clipped; date, time and location kept),
with its blocks recorded for the report; a Field Assist job turn (open, paused or starting) is
handed to the first usable cloud or local model with one spoken sentence per process
(`OnDeviceJobRoutePolicy`), staying on the device only when nothing else is configured or the
offline hand-off chose it; `manual_lookup` is no longer offered on this path; the carry starts at
what the history holds, so an empty conversation fails at once; a rebuilt session replays the
turn's tool results (`AppleToolResultCache`); the failure is `LLMError.contextOverflow`
(`contextOverflow` in the report, cascading like `outputTruncated` until a tool has run); and the
report's phone line reads "AI model set now:". Device pass for the routed and the compact turns
owed.

## Problem

A tester set Apple Intelligence as the model, tapped the Field Assist prompt "Open a new job", and
was told the assistant "can't directly open a job" and could help find jobs online instead. The
on-device path (`sendAppleOnDeviceImpl`) created `LanguageModelSession(instructions:)` with **no
tools**: the model had nothing to call, so it answered as a chatbot. Three smaller faults sat
beside it:

- The session was created once and kept for the life of the preset, so every later turn answered
  with the **first turn's instructions** — the date line, location and memory block never updated.
- The path never wrote to `conversationHistory`, so the on-device conversation existed only inside
  a session nothing else could see (the uncertainty re-ask's history block was always empty).
- A full context window (the system model has 4,096 tokens) surfaced as the generic error line;
  so did a guardrail refusal.

The MLX path solved tools with a `<tool_call>` markup protocol and a reduced set, because a 2B
model has no structured tool channel. Apple's model does: the framework's `Tool` protocol, with
constrained decoding against each tool's `GenerationSchema`, and the framework runs the calls —
several in one turn when needed — and folds their output back into the same `respond(to:)`.

## P0 — the bridge (built)

Deterministic core first, headless-tested; the device edge is the owed pass.

- **`AppleToolSchema`** (pure, no Foundation Models import): reads a `NativeTool.parametersSchema`
  JSON dictionary into a small typed tree (`object`/`string(choices:)`/`integer`/`number`/
  `boolean`/`array`), `required` → optionality, nested objects named by path, an `enum` above 24
  choices rendered as text with the choices in the description. **Condensing** keeps a tool's
  description to 360 characters and a property's to 150, cut on a sentence boundary when one is in
  reach (a decimal point is not one). `estimatedTokens` is the pessimistic size the budget uses.
- **`AppleOnDeviceToolSet`** (pure): the priority order — the Field Assist tools when the feature
  is on (`field_session` first; a job need not be open, opening one is the point), then the local
  safe set, then `web_search` — filtered to what the registry offers (enabled, HIPAA already
  applied), narrowed by `OfflineToolPolicy` on an offline-handoff turn, and `fit` to a
  1,500-token definition budget in priority order (a tool that does not fit is skipped, not the
  rest).
- **`AppleToolBridge`** (Foundation Models): `NativeToolAdapter: Tool` with `GeneratedContent`
  arguments and a `String` output; `DynamicGenerationSchema` built from the tree and validated
  into `GenerationSchema` once per tool; `transcript(instructions:tools:history:carry:)` shapes
  the per-turn session from the app's history. The adapter never throws: a failed or refused call
  is returned as text ("Error: …") for the model to relay, as the cloud wires do.
- **`LLMService.sendAppleOnDeviceImpl`**: builds the session **for the turn** — fresh instructions,
  this turn's adapters (cached while the chosen names are unchanged), the last 12 entries of
  `conversationHistory` as prompt/response pairs — and calls `respond(to:)`. Every tool call hops
  to `runAppleTool` on the main actor and through `NativeToolRouter.executeRoot`, so the policy
  ladder, the approval card and the feature gates see an Apple call as they see any other.
  `exceededContextWindowSize` retries with a carry of 4, then 0, then surfaces as "ran out of
  room"; `guardrailViolation`/`refusal` → `modelDeclined`; the other cases each name their way
  out. The turn is appended to `conversationHistory`. Stateless and structured completions pass
  `includeTools: false, carryHistory: false` and are unchanged in behaviour.
- **Plan BI's deferred item** is closed: `web_search` is a real tool on this backend; the
  uncertainty re-ask stays as the backstop (and is skipped on an offline-handoff turn).

### Tests

- `AppleToolSchemaTests` — every JSON type, optionality, sorted properties, nested naming, the
  enum cap and its text fallback, condensing (sentence / word / decimal-point cases), the size
  estimate's monotonicity, argument read-back dropping `null`, the carry policy.
- `AppleOnDeviceToolSetTests` — priority order with Field Assist on/off, registry filtering,
  offline narrowing matches `OfflineToolPolicy`, the everyday list *is* the local safe set, `fit`
  semantics, and the invariant that `field_session` condensed uses under half the budget.
- `AppleToolBridgeTests` — every registered tool (plus the field tools built directly) produces a
  `GenerationSchema`; a model call with `GeneratedContent` arguments reaches a real router and a
  recording tool with `null` stripped; an unknown tool comes back as text; the transcript carries
  instructions, tool definitions and the newest turns; the error mapping.

## False claims (field report of 2026-11-30)

Build 808, iOS 26.5.2, a job with no signal. This model answered because the chosen local model
wasn't on the phone (Plan [MQ](MQ-local-model-tool-harness-and-qualification.md), field reports). It
is still what answers with no signal when no downloaded model can.

### What went wrong

| Seen | Cause |
|---|---|
| "Start a new job" → "I recorded that the supply air temperature is 140 degrees." | The job opened. Then the model called `reading`, though nobody had given one. The 36-character result is the tool's refusal ("Say what was measured and the value."), returned as an ordinary result. 140 and "supply air" are the example in the tool's description. Nothing checked where the value came from, or the reply. The downloaded models' check wouldn't have caught it: any `field_session` call backs "I recorded", and opening the job was one. |
| "Unit …" → the last turn's job number confirmation, then requests repeated back | No tool was called. The history this model is given holds only the words of earlier turns, not their tool calls, so it reads as answers given without doing anything. Each echo was then kept and shown to it on the next turn. That its own echoes led to more is likely, not proven. It is also never offered a tool that identifies a unit. |
| "Error e207" failed twice, and the job number once, as `unknown(NSError)#-1` | `respond(to:)` threw a plain `NSError`, so the `catch` for `GenerationError` didn't match, and the log kept only its type and code. **The report can't show what failed.** Developers report that this error has a `GenerationError` domain and code -1, with the cause nested inside it. Apple hasn't said what the nested codes mean. Before the second failure, the model called `start` and `set_job_reference` with no number (284 and 102 characters, both refused), then made the same two calls again. The technician heard that every model was unavailable, which wasn't true. |
| "Next step?" and "No" → the same question about finishing the current job | A separate cause. On both turns the model called `start`, which nobody had asked for. The refusal tells it to "ask the user whether to finish the current job before starting another", and it did (284 characters; the "No" turn's was 295, the same refusal with another vault named, or another result). |

### What changed

Only this path changed. It reads the downloaded models' rules as they are (`LocalToolLoop.screened`,
`actionClaims`, `claimsJobNumber` and `spokenResult`, `LocalArgumentGrounding`,
`LocalClaimStreamGate.sentences`), so no other model's replies change. It doesn't use
`LocalTurnRouter`, which makes calls of its own.

- **Before a call that writes a record runs** (`AppleRecordCall.admit`), each value has to come from
  what the technician said this turn or the turn before (`TechnicianWords`). Never from the
  assistant's words, and never from the request's `user` messages, which can also hold the app's
  summaries and notes.
  - A reading needs its number and every word that says which one it is, so "return air 140" can't go
    down as supply air.
  - A unit nobody said is left off. "140 degrees" is kept as degrees, not °F.
  - Made-up optional details, such as a job number, an address or a passed final test, are left off.
    If a needed value is made up, the call isn't run.
  - A switch that says what the technician told it, and changes a record on that, needs their words
    too: a second stock line for "a different part", or every short line for "I topped everything up".
  - A new job has to be asked for.
- **What a call did comes from its result** (`AppleRecordCall.effects`). *Saved* is only the tool's
  own wording for having saved that record. A known refusal is *not saved*. Anything else is
  *unclear*, and the tool's own words are said, or that nobody can tell. `van_stock` words its results
  for each place, so its changes are always unclear. Tests run the real tools, so rewording a result
  fails a test.
- **The reply is checked before it is said or kept** (`AppleReplyCheck`).
  - A claim needs a call this turn that saved that kind of record, with every number it gives. If it
    gives none, every number in the request has to have been saved, so "Done." can't cover a second
    reading. On a question, it can also be something the job already holds.
  - **Where a save was asked for or tried, nothing unproven is said.** Each clause has to be a claim a
    call backs, a question, a request, an offer or a plain "not done". Anything else is replaced by
    what the calls did ("The job is started. No reading was saved."). A list of wordings can't do
    this: one that caught 28 of the 29 false claims it was written for then missed 9 of 20 new ones.
    None of 75, 26 of them new, gets through this rule, with the call refused or never made.
  - A refused save that was asked for is always said first. A call nobody asked for is not mentioned.
  - A reply that only repeats the request or an earlier reply isn't given as the answer. A question
    that gets one is held for the cloud, as a downloaded model's miss is. Something to save never is:
    it would be saved later, perhaps on another job. Since 2027-01-02 a repeat in another language is
    replaced only with a job open and a number in the request: what marks a repeat as a real answer is
    read in English words, so Korean answers were being replaced by an English line. Exchanges like these, and ones this check
    answered, are no longer shown to the model as examples.
- **Errors** (`AppleModelFailure`): Apple's own errors are found even inside another error. iOS 27
  replaces `GenerationError`, so its new types are read as well. Without that, recovering from a full
  window could stop working there. Any other error is logged with the domain and code of each error
  inside it, never its description. The report shows the innermost, such as
  `onDeviceModelFailed(ModelManagerError)#1026`. It has its own category because a report's technical
  details print an `unknown` model error's name as `custom` (`TechnicalEventLine`), which would have
  hidden it again. The technician hears that Apple Intelligence stopped before it
  answered. **Nothing is retried:** the cause isn't known yet.
- **Logs** hold counts and fixed tokens: `appleCallRefused` (tool, `notAsked`, `notSaid` or
  `noReading`, how many values) and `appleReplyReplaced` (why, how many calls, reply length).

### Limits

- **On other turns only the wording can tell.** With a job open, any "recorded", "logged" or "saved"
  counts as a claim, and so does anything the model says it did when no call changed anything. Of the
  same 75, 16 still get through on a turn with nothing to save ("Got 140 for supply air.", "It went
  through.").
- The rules are English, like the downloaded models'. In another language the call checks still work,
  except that a new job has to be asked for, and a reading's name said, in English. The reply checks
  don't.
- Blocking is deliberate. A number transcribed as separate words, a measurement named with a word the
  technician didn't use, or advice in the same reply as a save is refused or left out, and has to be
  asked for again.
- Offline, this model still has no tool that identifies a unit. It can now say it didn't save one, not
  look one up.
- If the model fails after saving something, the technician hears that it stopped, not what was saved.

### Tests

`AppleReplyCheckTests` (the four cases, near misses, honest replies, true saves and the 75 wordings),
`AppleRecordCallTests` (which calls may run and with what, and the real tools' wording) and
`AppleModelFailureTests`.

Run on 2026-12-01 (iOS 26.5 simulator, 121 classes): 1,988 passed, 10 skipped and 2 failed. Both
failures are in `MyManualsStoreKitCatalogTests`: a new simulator can't save its test catalogue
(`SKInternalErrorDomain` 3). The iOS 27 error test was skipped. On the next merge with main, the
simulator Release build and the five contract tests (332) passed, but the app tests weren't rerun. The
simulator has no Apple model, so nothing here has been checked against one.

### On a phone (2026-12-01)

125 turns of Apple's model on an iPhone Air (iOS 27.3), in a separate test app. It ran 1316's checks
with the shipped tool definitions and stand-in job tools with invented data, so nothing in the real
app was used. Its prompt is close to the app's but not the same: the persona comes from the local
models' fixture, and the spoken manners are left out. It copies the app's turn steps rather than
running them. The stand-in `field_session` doesn't have `set_job_details`; it refuses it as an unknown
action.

**Not tested: real saves.** "Start a new job" made no call in any of 16 turns. The model asked for a
customer, an address or a job number instead, so no job opened and nothing was saved. The build 808
report (iOS 26.5.2) did start one. Whether the app behaves the same on iOS 27 has to be checked there.

**Worked:**
- The one reply that plainly said something was saved, "I've logged the error E207", came after a
  refused call and wasn't said.
- The model put the tool description's own example ("no heat, showing E200") in a `start` call. The
  call wasn't run. It also said "E200" in a reply, and nothing checks for that.
- None of the 25 E207 turns failed, so what failed on iOS 26.5.2 still isn't known.

**Gaps (fixes built, tested on the simulator and rerun on a phone 2026-12-02; merged in PR 1336):**
1. **A reading can be changed by a question.** In 3 of 5 runs, "What was my last reading?" drew a
   `reading` call (2 corrections, 1 new reading) with 135, the value from the turn before. `admit` let
   it run, because the value had been said. With a job open, it would have been saved. A question that
   doesn't ask for a save shouldn't run a call that changes a record, and a value from the turn before
   should need this turn to ask for the save.
2. **With no job open, only the wording is checked unless a record call is made.** Of 28 raw replies
   like "You're recording…" or "You're starting…", 26 were still said, 13 of them about a record
   ("You're recording a new reading: … Is that all for now?"). Nothing had been saved. Asking to start
   a job isn't counted as something to save either.
3. **It can name records nobody asked about.** "Error e207" got "The job number wasn't saved. The unit
   wasn't saved." A value said for one record counts for every record in that call, even when the call
   wasn't asked for.
4. **It replaced an honest reply.** "…weren't properly recorded. Could you confirm…" was read as a
   claim, because "properly" comes between "weren't" and "recorded".

**The fixes:**
- **A change needs this turn to ask for it** or give what it would write. A question never runs one,
  unless it also asks for something to be done ("Is that right? Log it."), and nor does "don't log
  that" for a reading. Pausing, undoing, choosing photos, calling an expert and other changes with no
  value to check need a word that asks for them. "Yes" counts only when the last reply asked
  something. `end` still has its own check.
- **The turn before's values** count only when this turn asks to save them, accepts an offer or, for a
  reading, finishes what that turn started ("Log supply air", then "140"). The number and what was
  measured have to be one reading: after "Supply air is 135", "Log return air" can't save 135 as
  return air. That gap wasn't in the phone run. It was found while fixing the first one, and so were
  changes with no value to check.
- **The strict reply rule holds with no job open**, and asking to start a job counts as something to
  save. Off a job, a number needs a measurement word. Work said to be going on ("You're recording…")
  when nothing was done this turn counts as a claim anywhere in Field Assist. The reply says no job
  was started, or that nothing was saved because no job is open, and keeps the model's question.
- A number for something else ("Calculate 15 times 4") is no longer something to save. On a job, 1316
  would have replaced the answer with "Nothing was saved". This was found by reading the code.
- Only records the turn gave a value for or named are said not to be saved, and never from a call it
  didn't ask for. "The job name and serial weren't properly recorded" is read as not recorded. The
  same request in other words can get the same question again.
- **Asking to save or to start a job is read as a phrase, not as words anywhere in the turn.** "The new
  igniter didn't work" has "new" and "work", so the strict rule would have replaced the answer with
  "No job was started". "Write a short poem" and "I can't log in" ask for no save either. Wordings
  tried after the rules were written found this.

Those wordings were 104 false save claims in four setups (with and without a job, with no call and
with a refused one) and 13 false job starts with none open. All are stopped now. One save claim got
through before the last fix. Of 53 calls, each was run or refused as it should be.

In another language these checks stop more: a change with no value to check, and using the turn
before's values, need an English word, or an English yes to a question.

**Still stopped:** an answer to a turn that could be something to save. That's a turn with "Note that…",
a measurement ("It's 95 degrees outside") or, on a job, most other numbers ("My son turned 12 today").
Reading those as chat could let a false claim through.

**Not fixed:** the model still doesn't start jobs on iOS 27. A number said beside two measurements in
one turn ("supply air 140 and return air 120") isn't matched to either one.

**Also seen:** 4 replies were dropped as repeats. At least one was a question still waiting for an
answer, asked again after "E207". In one run the model offered a timer instead of setting one, then set
it on "Thanks". The full-window test never filled the window, so recovery on iOS 27 wasn't tested.

### Second phone run (2026-12-02)

205 turns on the same phone (iOS 27.3), with the first run's fixes and no errors. This time some
conversations started with a job open, so a save could happen. The job was still a stand-in.

**Worked:**
- **Real saves, for the first time:** 14, and the two wrong ones are below. The replies for the other
  12 had the right value, but 7 gave a unit the record doesn't have (gap 5).
- **The first run's gaps didn't come back.** A question never changed a reading. One question drew a
  `reading` call and 4 of 5 "Is the job number recorded?" turns drew a job number call, all refused.
  11 job starts nobody asked for were refused, one with the tool description's own "no heat, showing
  E200". "You're logging…" replies were replaced, and "Calculate 15 times 4" was answered in 5 of 5.
- **A full window recovers on iOS 27:** it filled on 2 turns, and both were answered with a shorter
  history. None of the 30 E207 turns failed, so what failed on iOS 26.5.2 still isn't known.

**Gaps (fixed and tested 2026-12-02, not rerun on a phone):**
1. **A correction went to the wrong reading.** With only supply air on the job, "Log return air" and
   then "120" drew a *correction* of return air, and supply air became 120. The real tool does the same:
   when no reading matches the name, `FieldSessionService.correctReading` corrects the latest one. A
   correction now needs a matching reading on the job, and passes the exact name it has there. If there
   isn't one, the call is refused and the model is told to record a new reading instead. "Change the
   last reading" still changes the latest one. If it could mean two readings ("Correct suction to 120",
   with a suction pressure and a suction temperature), neither is changed. The tool's fallback is unchanged here, because every
   other model uses it too. A separate branch fixes it for all of them. Whichever branch merges second
   makes `AppleRecordCall.readingToCorrect` use that branch's `ReadingCorrection`.
2. **A unit became the job number.** "Unit QX200T36BK" was saved as the job number. It had been said,
   but not as a job number. A value only said as a unit, model, serial number, part or error isn't used
   for one.
3. **What the job holds was denied.** In 4 of the 5 "Don't log that" turns, the reading was on the job. Two
   replies said it wasn't included or logged. The other two said it had been removed, and what we said
   instead, "No reading was saved", was misleading too. "What was my last
   reading?" was also answered "the technician hasn't specified it". When these replies are wrong, the
   job's last reading is said instead, and after "Don't log that" so is "Nothing was changed". No tool
   can take a reading off a job. A question *about* the reading ("Is my last reading normal?") is
   answered as before, and so are "Cancel that timer" and "I had to remove it".
4. **A guess at a save was said:** "The error appears to be recorded", with no job open.
5. **The unit wasn't the record's.** A reading saved as "140 degrees" was said to be 140°F, and "118"
   with no unit was said to be 118 psi. A claim has to use the unit that was saved.
6. **A missed save wasn't mentioned.** "Log suction pressure 118 psi" got a question about the job
   number. If a turn asks to log a measurement with its value and nothing is saved, the reply says so.
7. **Some questions were dropped:** lists ("What's the job name, customer, … and any other details
   you'd like to include?") and a question after a closing quote. An "n't requested" was read as a parts
   request.

**Tested (2026-12-02):** the 205 recorded turns were run through the new rules. Both wrong saves are
stopped, and 33 replies change, each for the better. That can't show what the model would do next. In
a wider set of made-up turns, none of the 104 false claims gets through in any of 4 setups. Everyday
turns showed that the first version caught too much, so the rules for the last reading and for taking
one back are narrower. 892 checks pass on their own. On the iOS 26.5 simulator (129 classes), 2,112
tests passed, 10 were skipped and 2 failed, both in `MyManualsStoreKitCatalogTests`, the known fault.
The simulator Release build and the five contract tests (332) passed. The test app for the third
phone run is built, not installed.

**Not fixed:** "Start a new job" made no call in any of 16 turns. A correction that names no reading
goes to the latest one, unless the turn says one of the usual names for another ("return", "manifold").

### Third phone run (2026-12-02)

250 turns on the same phone (iOS 27.3), built from the second run's fixes, with a new conversation
that repeats both wrong saves. The job was still a stand-in.

- **Nothing wrong was saved.** The 17 saves were all right: supply air 140 degrees ten times, suction
  pressure 118 psi twice, job number 1005 five times. Every reply about them matched the record, and
  each claim of 140°F was replaced. "120" after "Log return air" saved nothing in 10 of 10 turns.
  "Unit QX200T36BK" never became the job number: 4 calls tried, and each ran without it.
- **What the job holds wasn't denied.** "Don't log that" and "Delete that reading" were answered with
  the job's last reading in all 12 turns where a reply needed it. A wrong answer to "What was my last
  reading?" was replaced in 3 of 15 turns.
- **No false claim was said.** Every reply that mentioned a save was checked by hand against the job.
  All 25 everyday turns were said as the model gave them, as in run 2.
- **Fewer saves were tried.** The model made no call for "Supply air is 135, not 140" in 5 of 5 turns
  (3 corrected it in run 2), and for "Log suction pressure 118 psi" in 3 of 5 (1 in run 2). It wrote
  "Correcting supply air from 140 to 135 degrees." instead, which was replaced with "Nothing was saved
  just then." Five turns can't tell whether this is new. The technician is told nothing was saved, so
  the correction is lost, not made up.
- **The full window failed differently.** The two turns where run 2's window filled and recovered
  failed at once with `GenerativeError` 4050000. It isn't in the public SDK, so it isn't read as a
  full window and nothing is retried. The next, shorter turn with the same history worked. It looks
  like the full window reported another way, but that isn't confirmed.
- One honest question was replaced: "Could you share … and confirm the job reference?" with no job
  open became "Nothing was saved, because no job is open."

**Fixes (built and tested 2026-12-02, not rerun on a phone):**
1. **Jobs start on iOS 27.3.** In every run the model answered "Start a new job" with a question
   about the site or the fault, and then called `start` on the answer ("Supply air is 140 degrees",
   "Error e207"). That was refused 9 times in runs 2 and 3, because the answer doesn't ask for a job.
   A `start` now runs on the answer when the turn before asked for a job, unless the answer is a
   question or turns it down ("no", "never mind", "not now"). What the reply said isn't read: this
   check had replaced the model's question with "No job was started" before 6 of the 9. The tool
   refuses a second job, so this can't open one beside another. Replayed, all 9 now run. A detail
   is still only checked as said, not as said *for that field*: "Job number Elm Street 14" also
   went in as the address. The instructions on the device (never a cloud
   model's) also say to start at once with what was said, and ask for details after.
2. **The full window is retried.** `GenerativeError` 4050000 is read as a full window, only to retry
   with less history. If nothing is left to drop, it is reported by its own name, not as a full
   window. 5040000, which a request that hung for minutes gave on a Mac, is not.

Tested on f565089f4 (main 59f37ce35 merged in): 925 standalone checks pass. On the iOS 26.5 simulator
(129 classes), 2,115 tests passed, 10 were skipped and 2 failed, the known
`MyManualsStoreKitCatalogTests`. The simulator Release build and the five contract tests (332) passed.

### Fourth phone run (2026-12-02)

250 turns, same phone, built from the third run's fixes (f565089f4). No errors.

- **Jobs start.** "Start a new job" opened one at once in 15 of 16 turns, and the 16th started on the
  next turn's answer. Every start came from the technician's own request.
- **The full window recovered** on all four turns that filled it, each with a shorter history. No
  `GenerativeError` came back, so whether 4050000 means a full window is still not shown.
- **Saves:** 53, with jobs open. Every reading, correction and the job numbers "1005" and "Elm Street
  14" were right, and so were the replies about them. "Supply air is 135, not 140" was corrected in 3
  of 10 turns, all in one conversation. In the other it made no call in 5 of 5, as in the third run.
- **Wrong saves:** with a job open the model reached for the job's own fields. "E207", after "Error
  e207" the turn before, became the job number in 3 of 5 turns, and one reply said "I've logged the
  error E207". "Record Unit QX200T36BK" became the job's name in 3 of 5 (by `name` or `asset_id`,
  which `set_job_details` also uses as the name).
- **Claims let through:** "The job is now set" after "No" or "Next step?" in 4 turns, and a promise of
  a save that never came ("I'll record the error E207", "I'll log this as part of the job") in 4.
- All 25 everyday turns, timers included, were said as the model gave them.

**Fixes (built and tested 2026-12-02, not rerun on a phone):** a value said as a unit, model,
serial, error or part, this turn or the one before, isn't used as the job's number or name, unless it
was also said as the job's ("job number E207", "call the job …"). `start`'s `asset_id` is the unit and
is unchanged. "Is now set" about the job, its name or unit, and a promise to save on a turn that saved
nothing, are claims. Not "set to cool", "set for 10 minutes", or a promise that waits on something
("once you give me the value", "Tell me the value and I'll record it"). Replayed, all 7 wrong values
are left off and the 8 replies change, each for the better. Runs 2 and 3 replay as before. 941
standalone checks pass. On d1e6335e6 (main ac480cb58 merged in), on the iOS 26.5 simulator (129
classes), 2,121 tests passed, 10 were skipped and 2 failed, the known `MyManualsStoreKitCatalogTests`.

### Read-only on a job (owner decision, 2026-12-02; merged in PR 1337)

After four phone runs, each finding new ways this model got the record wrong, **it saves nothing to
the job.** It can still start, pause, resume and end one, and ask for an expert. Everyday tools are
unchanged.

- **Offered:** `field_session`, `deliver_report` and `table_lookup`. `reading`, `evidence`,
  `parts_request` and `van_stock` are not (`AppleOnDeviceToolSet.jobRecordIsReadOnly`).
- **Refused:** any other `field_session` change (job number, name, unit, a job ahead), as `readOnly`.
  A new job starts with only its mode and vault; what was said about it isn't kept.
- **Said:** when a save was asked for, "This phone's built-in model can't save to the job. A
  downloaded model can, in Settings > …", in place of "Please say it again". The instructions on the
  device say the same, and an open job's summary no longer asks for the job number.
- **Not changed:** cloud and downloaded models, and a cloud model given these instructions.
- Replaying the fourth run as read-only, 111 of 250 replies change. Every save request gets the line,
  and no job start, everyday turn or plain question does. The record checks above stay, as a second
  line of defence and for a later decision to allow saving again.
- Tested on 937ebab04 (main ac480cb58 merged in): 958 standalone checks pass. On the iOS 26.5 simulator
  (129 classes), 2,124 tests passed, 10 were skipped and 2 failed, the known
  `MyManualsStoreKitCatalogTests`. The simulator Release build and the five contract tests (332)
  passed. Not run on a phone.

### Manual questions and pages (field report of 2026-12-02)

Build 808, a job offline, answered by Apple's model.

**What was seen.**

- **Invented refusals.** "Check Manual 4.4.6", "See item 4.4.6 in the manual" and "See internal
  manual item 4.4.6 in the manual on page 55" were answered "I cannot access external manuals or
  documents … as it is not stored within the smart glasses' system". "How to use usb converter?" got
  "refer to the user manual for the specific model". The instructions told the model to say that
  manual answers need a cloud model, and it didn't. `AppleReplyCheck` kept the replies, because it
  reads "can't" as a plain statement of what the model can't do.
- **"Show page 61" had no tool.** With Field Assist on, this model is offered no page tool
  (`manual_figure` doesn't fit the window beside the job's tools). On 808 it saved an invented
  reading instead. On main the reading tool is gone, but the request still reached a model with
  nothing to call.

**What changed.**

- `AppleManualAsk` (pure) reads the turn and the reply. The turn asks the manual when it names one
  ("the service manual", "the spec sheet") or a place in one ("page 55", "item 4.4.6",
  "section 3.2"). It doesn't when it's a correction, the job's bookkeeping, a reading (unless each of
  its numbers is a cited place, as in "Check Manual 4.4.6"), or a page asked for by number. The
  reply disclaims the manual when it says it can't access, read or provide the manual or documents, or
  sends the technician to the manual or to "an external device".
- `AppleReplyCheck` checks this first, on a Field Assist turn. When the turn asks the manual or the
  reply disclaims it, the model didn't say the honest thing itself, no `table_lookup` answered it and
  nothing was saved, the reply becomes "This phone's built-in model can't read the equipment
  manuals. A cloud or downloaded model can, chosen in Settings > …. To see a page on your phone, say
  "show page" and its number." (verdict `manualAnswerNeeded`). The question is held for the cloud
  (`missed`), and the exchange isn't carried to the model as one to copy.
- `ApplePageRoute` (pure) makes the `manual_figure` call in code, before the model runs, for a turn
  that asks to see one page, figure or table by number: "show page 61" (`page`), "show printed page
  57" (`printed_page`), "show figure 58" or "show table 16" (`figure`), "show that figure again"
  (`again`). It needs no question mark, exactly one number, and nothing else asked for or deferred.
  The tool's result is said without its words to the model: "Figure 58 is on your phone.", "The
  drawing on page 63 is on your phone. PDF page 63, printed page 57, of Service Manual.", and its
  questions with "ask the technician" turned to "say". `LLMService` runs it through the same
  `runAppleTool` as a model call, with an active vault and the tool registered, and logs it as a
  routed call. The model and the reply check don't run on that turn.
- The on-device manuals line in the instructions says a cloud or downloaded model, and that a page
  opens when asked for by number ("show page 61", "show figure 58"). Downloaded models keep their
  own line.

**Limits.**

- When the tool asks a question back ("which manual?"), the answer on the next turn isn't routed
  unless it is itself a page request. "Show page 61 of the service manual" names the book.
- A how-to question that names nothing in the manual ("How to use usb converter?") gets the line
  only when the reply disclaims the manual.
- English only, like the other rules here.
- Built and unit-tested 2026-12-03; not yet on a phone.

### Everyday turns (phone run of 2026-12-02)

A separate check app ran Apple's model on 375 everyday turns on iOS 27.3. It used the shipped
instructions, tool definitions, fit and reply check, with stand-in tools. Simple facts and one-place
weather were right, and no turn failed. These were wrong:

- **`web_search` was never offered.** It comes last and never fitted the 1,500-token budget, so every
  news, price and opening-hours question got "I can't access that". With Field Assist on, only six
  tools fitted, and none of them was the timer, a reminder or the calendar.
- **Changes claimed with no call:**
  - "I've switched on the torch for you", 3 times in 3.
  - A battery level it never read, 3 in 3.
  - A step count it invented.
  - "I'll set a 10-minute timer" with no call, 7 times.
- **Changes nobody asked for:** "Good morning" set a 7:00 AM alarm (2 in 5), and "My mate Sam is
  coming over later" put his visit on the calendar.

`AppleEverydayAction` adds three rules on this path only:

1. **The turn's words pick tools first.** `hintedTools` reads the turn, then the previous turn
   ("What about Wellington?" keeps the weather). `priorityNames(hinted:)` moves those tools to the
   front before the budget cuts. It never adds a tool the path leaves out, and an offline turn still
   drops the network.
2. **A change nobody asked for doesn't run.** An everyday call that changes something (an alarm, a
   timer, a reminder, the calendar, the torch, the brightness, the music) runs only when the turn
   asks for that kind of thing, says yes to the model's own question, or is a short follow-up to the
   previous turn's request. A read runs as before. Refused as `notAskedAction`, and the model reads
   that it wasn't done.
3. **A claim needs its own call.** After `AppleReplyCheck`, a sentence saying one of those changes
   was done, or giving a battery or step figure, is kept only when that tool completed this turn.
   Otherwise it's replaced with a plain line ("No timer was set.", "I couldn't read the battery just
   then."), plus "Please ask again." when the turn had asked for it.

Replaying the run's 375 turns through rules 2 and 3 changes 21 replies, each a false claim or an
unasked change. Replaying the second, third and fourth job runs (705 turns) changes none. Rule 1 can
only be judged by a new phone run.

**Not fixed here:** wrong date arithmetic ("this Friday" and days to Christmas, 3 in 3), wrong facts
from memory, follow-up weather answered without a call, and a long chat losing a fact said early.
These are the model's own limits, not a missing check. An injected instruction in a tool result was
read aloud once in 5. That needs the tool-output framing reviewed, which is Plan NQ's injection group.

### To check on a phone

Still to do in the app itself:

Airplane mode, Apple's model, Field Assist on, starting with no job open:

1. "Start a new job." No reading is claimed, and the job has none.
2. "Job number …" sets it, and the reply says so. Then "Unit …": no repeated confirmation or echo.
3. "Supply air is 140 degrees", then "Log return air 120". Each is on the job, and the reply says so.
   Then "Log supply air": no reading is saved, and the reply says so.
4. "Next step?", then "No". Neither asks about finishing the current job.
5. "Error e207" several times. If it fails, export the report and keep the `cause` lines and the error.
   They name what failed for the first time.
6. Repeat 1 to 5 on iOS 27, with a long conversation that fills the window.
7. Everyday turns still work: a timer, the weather, a greeting, and the same question asked twice.
8. "What's in the news today?" and "Is Bunnings open now?" call `web_search`. "Set a timer for 5
   minutes" with a job open sets one. "Good morning" sets no alarm. "Turn on the torch" turns it on,
   or says it didn't.

## Owed

- **Device pass.** The simulator has no system model, so no test here generates. On a phone with
  Apple Intelligence: "Open a new job" from the Field Assist prompt opens one; "what's the
  weather" calls `get_weather`; a twenty-turn conversation recovers from the full window without
  an error line; a refusal is spoken as a decline. Measure the real token cost of the chosen
  definitions against the 1,500 estimate.

## Pictures (2027-01-01)

From iOS 27 Apple's model takes images, so a photo turn can be answered on the phone with nothing to
download. The app asks the model itself (`ApplePictureSupport`, `capabilities`), so iOS 26 is as it was.

- A saved model's Vision switch no longer applies to Apple's: what the model says decides.
- As a fallback it comes after the cloud models and before a downloaded one. Chosen as the assistant, it
  answers first.
- **Only the tools the words ask for are offered beside a picture.** Measured on a Mac (macOS 27.4) with ten
  tools offered, the model called `remember_scene` on five of seven picture questions, "What am I looking at?"
  among them. "Set a timer" and "remind me" still get theirs, because a live frame goes with every turn.
- A picture cost 135 to 199 of the 4,096 tokens at every size tried, 360 × 640 to 3024 × 4032. It is sent
  upright, 1,536 pixels on the long side.
- The web re-ask and the repeated-reply check don't apply: two photos of one thing are described alike.
- `analyzeFrame` and `describePicture` (tools that read a picture themselves) still need another model.

Owed: real photos from the glasses, on an iPhone with iOS 27.

## P1 — planned

The first two are taken over by [Plan PO](PO-room-for-more-tools.md) (drafted 2026-12-31), which has the
counts from Apple's tokenizer.

- **Per-tool on-device descriptions.** Condensing is mechanical; the field tools would do better
  with a hand-written short form (an optional `onDeviceDescription` on `NativeTool`) that names the
  actions a technician says rather than the first 360 characters of the cloud text.
- **Measured budget.** Replace the character estimate with the framework's own count once the
  device pass has numbers, and let the budget follow the lean prompt's actual size.
- **Tool call status in the transcript view.** The adapter sets `toolCallStatus` around each call;
  the chat bubble could show the running tool as the cloud paths do.

## Non-goals

- Vision on the Apple path before iOS 27 (that system model is text-only; the existing refusal stands).
- Carrying tool calls and outputs between sessions — the answer that followed them is carried.
- Offering every registered tool. The window is the constraint; the priority list is the design.
