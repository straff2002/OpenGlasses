# Plan PO — Room for More Tools (every tool counted properly, a short description for the small models, and a test that says when one is dropped)

**Status:** 🚧 Drafted 2026-12-31; the owner took the recommended answer to all seven decisions the
same day. P0 (count and guard) and P1 (short definitions) built 2026-12-31, headless, not merged.
Neither has run on a phone. See [P0](#p0-as-built) and [P1](#p1-as-built).
**Track:** Assistant core. On-device models first; cloud and live models after.
**Builds on:** [Plan JD](JD-apple-intelligence-tools.md) (tools on Apple's model; its P1 "per-tool
on-device descriptions" and "measured budget" are taken over here),
[Plan IU](IU-on-demand-tool-schemas.md) (the cloud's core set and `lookup_tools`),
[Plan MQ](MQ-local-model-tool-harness-and-qualification.md) (downloaded models),
[Plan NQ](NQ-one-conversation-suite-for-every-model.md) (the conversation suite and its fixture).
**Measured on:** the calendar and persistence branches as they stood on 2026-12-31 (PRs 1735 and
1736), which is more tools than `main` had that day.

---

## Trigger

"Keep asking" and the calendar's new actions had to be squeezed in, by moving other tools about and
cutting their wording, because Apple's model was said to have about 2 tokens of its 1,500 left. The
owner asked for a review of the whole arrangement "so there's room for expansion in the future",
and then whether the cloud models are being improved too.

## The short answer

- **The 1,500 is not 1,500.** By Apple's own count the everyday tools take **2,225** tokens. We have
  been guessing, and guessing low, for every tool.
- **Three tools are never offered to Apple's model at all:** `activity`, `remember_scene` and
  `memory_search`. Nothing in the app or the tests says so.
- **There is plenty of room if small models get their own short descriptions.** Written by hand, all
  20 everyday tools take **1,824** real tokens. Today's 12 take 2,225.
- **The cloud has a different problem.** It doesn't run out. It is handed too many long
  descriptions, and Gemini Live is handed all of them.

## How this was measured

A small program on a Mac compiles the app's own files (`AppleOnDeviceToolSet`,
`AppleEverydayAction`, `OnDeviceToolSchema`, `AppleToolBridge`) with the real tool definitions, and
asks the FoundationModels framework to count them (`SystemLanguageModel.tokenCount(for:)`).

- Its definitions are identical to the model suite's fixture for all 16 tools the fixture holds, and
  it gives the same three totals (1,498, 1,497, 1,468).
- The framework's count agrees with what a real question used: 3,262 tokens counted for the
  instructions and tools, 3,298 used once a one-line question was added.
- 136 tool definitions were counted. Twelve need more of the app than the program compiles and
  were not.
- **Still needs a phone:** the Mac ran macOS 27.4 beta. The framework is the same, but the phone's
  model may be a different version. One run on a phone settles it (P0 logs the count).

## Apple's model: what the numbers say

### The window

| | Tokens |
|---|---|
| The whole window | 4,096 |
| Instructions, everyday / Field Assist / with a job open | 1,083 / 1,080 / 1,111 |
| Tools, everyday / Field Assist / offline | 2,225 / 2,075 / 2,216 |
| Left for the question, the chat so far, the tool's answer and the reply | 834 / 987 / about 800 |

The code says the tools take "a little more than a third of the window" and calls its estimate
"deliberately pessimistic". They take over half, and the estimate is optimistic.

### The estimate

| Offered set | Our estimate | Apple's count | Out by |
|---|---|---|---|
| Everyday, 12 tools | 1,498 | 2,225 | +49 % |
| Field Assist, 8 tools | 1,497 | 2,075 | +39 % |
| Offline, 12 tools | 1,468 | 2,216 | +51 % |

- Every one of the 136 is underestimated, by 30 % for the middle one and by more than double for the
  worst. Tools with many parameters are the furthest out.
- Having any tool at all costs about 193 tokens once. After that the costs simply add up.
- A better rule for tests, where Apple's counter isn't available:
  `characters ÷ 3.94 + 14.5 × parameters + 10.8` a tool, plus the 193 once. It is within 13 tokens a
  tool on average. Today's is `characters ÷ 4 + 6 × parameters`.
- All 20 everyday tools with today's wording would take about 4,180 tokens, more than the whole
  window. With the three field tools they take about 5,500.
- Holding today's wording to a real 1,500 would leave 8 everyday tools, and 4 with Field Assist on.
  So the limit can't simply be corrected. The definitions have to get smaller first.

### What each tool costs

"Now" is what Apple counts today. "Short" is a hand-written definition drafted for this plan: one
sentence, and only the parameters this model needs.

| Tool | Our estimate | Now | Short |
|---|---|---|---|
| `field_session` | 719 | 882 | 113 |
| `size_check` | 362 | 521 | 96 |
| `keep_asking` | 301 | 415 | 105 |
| `calendar` | 276 | 390 | 170 |
| `manual_figure` | 266 | 328 | not drafted |
| `set_alarm` | 241 | 320 | 141 |
| `music_control` | 230 | 274 | 131 |
| `reminder` | 183 | 265 | 109 |
| `table_lookup` | 202 | 258 | 116 |
| `deliver_report` | 179 | 223 | 60 |
| `show_source` | 171 | 211 | not drafted |
| `web_search` | 153 | 196 | 110 |
| `activity` | 132 | 191 | 100 |
| `get_weather` | 163 | 185 | 62 |
| `health_summary` | 133 | 176 | 80 |
| `memory_search` | 160 | 176 | 59 |
| `device_info` | 134 | 160 | 41 |
| `remember_scene` | 121 | 124 | 68 |
| `where_am_i` | 83 | 111 | 42 |
| `brightness` | 72 | 110 | 58 |
| `set_timer` | 63 | 94 | 57 |
| `calculate` | 56 | 86 | 65 |
| `get_datetime` | 62 | 85 | 36 |
| `flashlight` | 43 | 68 | 65 |
| `step_count` | 26 | 44 | 36 |

`field_session` describes 21 parameters. Most belong to actions this model is refused, because
nothing it says is saved to the job. It only starts, pauses, resumes and ends one.

### What is offered, and what never is

| State | Offered with no hint | Dropped for size |
|---|---|---|
| Everyday | the first 12 in the priority list | `health_summary`, `device_info`, `activity`, `remember_scene`, `memory_search`, `size_check`, `keep_asking`, `web_search` |
| Field Assist on | the three field tools, `get_datetime`, `get_weather`, `where_am_i`, `set_timer`, `step_count` | the other 15, `calendar`, `reminder` and `set_alarm` among them |
| Offline | the everyday 12, less what needs the network, and what then fits | `activity`, `remember_scene`, `memory_search`, `size_check`, `keep_asking` |

- The words of a turn can move a tool to the front (`hintedTools`). `activity`, `remember_scene` and
  `memory_search` have no such words, and sit after the point where the limit is reached. **They
  were never offered in any state measured.**
- Moving one tool up pushes others out. "Keep asking me…" removes brightness and music. A size
  question with Field Assist on removes the time, the weather, the place and the timer.
- The words are English patterns. In the other twenty languages they point at nothing, so the
  first 12 are all there is.
- When a tool is dropped, the app logs how many, never which.

### What the cut takes away

A description is cut at 360 characters and a parameter's at 150. That cuts 72 of the 136
descriptions, and 14 of them in the middle of a sentence. On this model's own list:

| Tool | What is lost |
|---|---|
| `field_session` | everything about when to use each action; one general sentence is left |
| `set_alarm` | repeating days, listing, and that it isn't in the Clock app |
| `music_control` | the list of what it can do |
| `web_search` | naming the source, and checking |
| `keep_asking` | "for a single reminder use `reminder`" |
| `size_check` | saved sizes |
| `activity` | its four actions |
| `deliver_report` | ends "…or the…" |
| `table_lookup` | ends at "e.g.", which the cutter reads as the end of a sentence |

Making a cloud description longer therefore changes nothing here except which half-rule is left.

## Trying it on Apple's own model

54 phrases were written for this plan: 46 that need one of the 20 everyday tools, half plain ("Set a
timer for ten minutes") and half the way people talk ("Is my phone about to die?"), and 8 that need
none. Each ran once each way on the Mac's Apple model, with the app's everyday instructions, nothing
run for real, and the first tool asked for recorded. A look at the clock on the way was not counted
against it.

| How tools were offered | Tokens for tools | Right tool, of 46 | Plain / natural, of 23 | Wrong tool | No tool | A tool called for the 8 that need none |
|---|---|---|---|---|---|---|
| Today | 2,225 | **29** | 16 / 13 | 6 | 11 | 0 |
| All 20, short | 1,824 | **37** | 18 / 19 | 7 | 2 | 1 |
| All 20, short, without the clock tool | 1,788 | **38** | 19 / 19 | 6 | 2 | 1 |
| A core of 8, short, and "get another tool" | 1,072 to 1,197 | **29** | 18 / 11 | 5 | 12 | 1 |
| Pick first, then offer only that one | 229 to 363 | **17** | 10 / 7 | 0 | 29 | 0 |
| Pick first, then make it call that one (iOS 27) | 229 to 363 | **40** | 21 / 19 | 5 | 1 | 7 |
| Pick first, then offer that one beside four everyday ones | 539 to 644 | **38** | 20 / 18 | 5 | 3 | 1 |

- **Today's misses are mostly tools it was never given.** The right tool was in the list for 35 of
  the 46. It said it couldn't read the pulse, the phone's battery or its own memory.
- **Short descriptions did not make it worse.** They gained 11 phrases and lost 3.
- **The "get another tool" step was never used, in 54 tries.** The model said it couldn't help
  instead. What works for cloud models doesn't work here.
- **Taking the clock away**, as Apple advises, made "What time is it?" call the wrong tool, though
  the time was in the instructions. Keep it.
- **Remembering a scene is confused with searching memory** in the drafts. That wording needs work.
- **Picking first** is a separate, tiny request: the 20 names with a few words each (400 tokens, in a
  window of its own), and the answer can only be one of the names. It named the right tool for 41 or
  42 of the 46 in three runs. It also names one for small talk.
- **What it is then offered matters.** Alone, the right tool was mostly ignored. Forced, it was
  called for "Good morning" too. Beside four everyday tools it did as well as the whole short list,
  for a third of the tokens.
- "Search the web for the latest All Blacks score" was stopped by Apple's own safety check in most of
  the ways. No tool list fixes that.

**The right tool is not yet the right answer.** What the model put in the call was read, not scored,
and every way of offering tools got some wrong. "Keep asking me until I've taken my tablets" was sent
as already done. A reminder came back dated a year ago. The draft wording made a new one: told to
read the calendar first, the model read it and stopped for "Add a meeting with Priya". The short
definitions have to be tested one by one, not only counted.

Some of the plain phrases never reach a model in the app. "What time is it?", "Skip this song" and a
bare battery or weather question are answered by the app's own word matching first. The test sent all
of them to the model, so the gain on plain phrases will be smaller in use.

What this can't say: it is one run of phrases one person made up, in English, on a Mac that was busy
with other work. A difference of two or three phrases means nothing. Eight or more, in the same
direction for both kinds of phrase, is worth acting on. The times aren't quoted. The Field Assist list
was counted but not run.

Choosing by words alone was checked without the model. A list of five picked by today's word
patterns holds the right tool for 29 of the 46, and one picked by closeness of meaning, with Apple's
own sentence model, for 26. Today's longer list holds it for 35.

## Downloaded models

They share the cutting, so they share the lost rules. They are better off in two ways: at most five
tools a turn, and a count checked against the model's own tokenizer on the phone.

- With a 4,096-token window the tools get 864 tokens. That holds four of the five job tools, and
  **`procedure_runner` is dropped**. At 8,192 all five fit.
- All 19 everyday tools in their compact form are 2,391 tokens, so only the few the turn's words ask
  for are offered.
- The same short definitions fit both kinds of model. One wording is written and tested, not two.

## Cloud and live models

| | Size |
|---|---|
| 136 definitions together | 143 KB, roughly 36,000 tokens |
| The core set (36 of its 39 names measured) | 28 KB, roughly 7,000 tokens |
| The ten longest | 23 % of the whole |
| The longest, `field_session` | 6.7 KB |
| Growth of the definitions' text since 2026-10-19 | +38 %: 21 more tools, and the old ones 17 % longer |

These are upper bounds. A real phone registers fewer.

- **Typed and spoken turns** already do the right thing: past a tenth of the window, the core set
  goes, plus `lookup_tools` for the rest (Plan IU). Nothing is dropped silently. Growth has probably
  moved a full install on a 200,000-token model from "send everything" to "core".
- **Gemini Live is handed every enabled tool**, once, and can't look one up. OpenAI-shape live
  sessions already get a short list.
- No tool has a size limit, so they grow with every rule added.

### What the providers advise

| | Advice |
|---|---|
| Apple | Three to five tools a request, a short phrase for each description, and what is always needed (the time, the place) in the instructions instead of a tool |
| Google | Keep 10 to 20 tools active at most |
| OpenAI | Fewer than 20 at the start of a turn; the rest found by search |
| Anthropic | Accuracy falls past 30 to 50 tools; keep the three to five most used loaded and search for the rest. Descriptions of at least three or four sentences. One tool with an action rather than several near-identical ones |

Published work on small models agrees with Apple: fewer, better chosen tools make them more
accurate as well as faster. A small chooser trained for the job finds the right tool far more often
than matching on similar words does.

**The large models want long descriptions and the small ones want short.** One text cut down can't
serve both. That is the main reason for the recommendation.

## The options

| | Frees, against today's 2,225 | What it risks |
|---|---|---|
| **A. A short description of its own for each on-device tool** | 401 tokens with all 20 offered instead of 12 | Two wordings to keep in step. A guard test covers the names and the actions |
| **B. Slim only the largest** (`field_session`, `size_check`, `calendar`, `set_alarm`) | 399 on every turn that offers the calendar and alarms, and 769 with Field Assist on | Leaves the half-rules in the rest. The room is used up again by the next few tools |
| **C. At most five, chosen by the turn's words** | about 1,580 with short definitions | The right tool is in the list for 29 of 46 phrases. Worse than today |
| **D. A core of eight and one "get another tool" step** | about 1,150 (1,072 in all, 1,197 at most) with short definitions | The model never asks for the other tool. 29 of 46, no better than today |
| **E. A first, tiny request that only picks the tool** | about 1,580, and a new tool costs 20 tokens in the picking list and none in the chat | The pick is right for 41 or 42 of 46. What follows it decides whether it helps: 17 with the tool alone, 38 beside four others |
| **F. A bigger share for tools** | nothing | Already over half the window. It takes from the chat and from long tool answers |

## Recommendation: A now, E when the list outgrows it

**A first.** Every on-device tool gets its own short definition, and all 20 everyday tools are offered
together. It is the simplest change, it did best of the single-request ways, and it costs less than
today's 12.

**That alone is not room for the future.** All 20 fill 1,824 of a sensible 1,850, and the guard would
fail at the next tool. With Field Assist on, all 23 come to 2,113, which is already too many.

**So then E:** pick first, and offer the picked tool beside a few that are always there. The chat's
request stops growing with the number of tools. A hundred tools would be a 2,000-token picking list,
in a request that holds little else.

- The picking request sees the last turn as well as this one, so "What about Wellington?" still
  works. That was not tested.
- It doesn't depend on English word patterns, as today's choice does. Other languages have to be
  tried.
- If the picking request fails, the turn goes on with the always-offered tools.
- **D is out.** It is how the cloud works, and Apple's model never used it.

## Writing it more tightly

The owner asked whether the information could be encoded so that more of it fits. The window can't be
stretched, but wording matters a good deal. One alarm description, counted by Apple:

| Written as | Characters | Tokens |
|---|---|---|
| Full sentences | 164 | 48 |
| Short notes | 76 | 28 |
| JSON | 110 | 32 |
| Shortened words ("Alrm: st/lst/cncl") | 51 | 28 |
| Symbols (`alarm{set\|list\|cancel}…`) | 61 | 23 |
| Chinese | 45 | 34 |
| Compressed, as base64 | 160 | 112 |

- **Short notes in plain words are the best buy.** Shortened words save nothing over them, because
  the model reads in pieces of common words and a rare spelling takes more pieces.
- **Real compression backfires.** It costs over twice as much, and the model can't unpack it.
- **Parameters cost more than words**, about 14 tokens each before any text. Leaving out the ones
  this model can't use saves the most.
- Symbols save a little more. Whether the model follows them as well was not tested.

Two bigger ways exist and neither is for this plan. Apple's server model takes 32,000 tokens, needs a
connection, and is planned for manual answers in [Plan MP](MP-apple-intelligence-manual-answers.md).
Apple also lets an app ship an adapter, extra training for its model. That puts knowledge in the model
instead of the window, but it has to be trained and shipped again for each new version of Apple's
model.

## The guard

Running out has to be a failed test with a tool's name in it.

1. **A list of what must be offered, by state** (everyday, Field Assist on, a job open, offline,
   manuals), written by hand. The test builds the real list from the real definitions and fails with
   "`memory_search` is not offered: everyday". A tool may only be left out on purpose, by being
   listed as left out with a reason.
2. **A reserve.** The tools have a real limit, and the test fails when less than 250 tokens of it
   are free: room for two or three more tools of the usual size. It fails while there is still
   time to choose, not when the last tool falls off.
3. **A size limit a tool.** 180 tokens for a short definition. For the cloud, 3,000 bytes, with
   today's longer ones listed at their present size so that they can shrink and not grow.
4. **Every short definition is true to its tool.** Its parameters and actions must exist in the full
   one, and every action it leaves out must be listed as left out.
5. **The phone checks the sum.** Where the system can count (iOS 26.4 and later) the app counts the
   instructions and tools it is about to send, and logs the number and the names of anything
   dropped. Tool names are ours, so nothing private is logged.

CI has no Apple model, so the tests use the corrected rule above. The phone's count is what says
whether that rule still holds.

## The fixture that conflicts

The model suite's fixture already stores each on-device tool under its own name. The trouble is
beside it: six of its `digests` are one hash over a whole set of tools. Any two branches that touch
any two tools change the same six lines, and four merges in the last three days had to
combine them by hand.

- Replace the six with one hash a tool (`apple.tool.set_alarm`, `cloud.tool.set_alarm`), one line each
  in name order, and one for the names each state offers.
- A results file carries them all, so a report can name the tool that changed.
- Two branches then conflict only when they change the same tool, or both change what is offered.
  Those are real conflicts. Two new tools that sort next to each other can still touch; keeping
  both lines is the whole fix.
- `report.py` compares a digest only where both columns have it, so an old results file would look
  as if it agreed with a new one. It must say "can't be compared" instead.

## Phases

One pull request each, in this order.

| Phase | What | Changes for the user |
|---|---|---|
| **P0: Count and guard** | The corrected rule, Apple's own count where the phone has it, the names of dropped tools in the log, guards 1, 2 and 5 with today's gaps listed as known, one hash a tool in the fixture, and the "e.g." fix | Nothing |
| **P1: Short definitions** | An optional short definition beside the full one, for the 20 everyday tools and the field and manual tools; guards 3 (on-device half) and 4; Apple's model uses them, and the real limit replaces the 1,500 | All everyday tools reachable, `activity`, `remember_scene` and `memory_search` included; more room for the chat |
| **P2: Choosing by the turn** | The picking request, then the picked tool beside the few always offered. First with Field Assist on, where the whole list no longer fits; everywhere once the everyday list outgrows the limit | Field Assist keeps the calendar, reminders and alarms |
| **P3: Downloaded models** | The same short definitions, still at most five a turn | `procedure_runner` offered on a small window |
| **P4: Cloud and live** | A chosen list for Gemini Live, as OpenAI-shape sessions have; the ten longest trimmed; the cloud size limit | Fewer wrong tools in live mode; lower cost |

After P1, and again after P2, the Plan NQ suite runs on a phone against the run before it. **A phase
that lowers the number of right calls doesn't go out**, whatever it saves.

Later, and only if P4 shows a need: the providers' own tool search in place of our `lookup_tools`.
Ours works with every provider, and the chat keeps its cache.

## P0 as built

- **`AppleToolSize`** holds the corrected rule: 13 tokens out on average over 136 tools.
- **The choice of tools is unchanged.** It still uses the old estimate and its 1,500. Held to the real
  count, today's wording would lose a third of the everyday tools, so the switch waits for P1.
- **`AppleToolBudgetTests`** says by hand what seven states offer and leave out, and names any tool
  that moves. A second test stops any state taking more than 2,260 real tokens, which is where they
  are today. P1 turns that into the 1,850 and the reserve. A third holds the never-offered list at
  the three it is.
- **On the phone** (iOS 26.4 and later) the framework counts the instructions and tools after an
  answer, once for each list a launch sees: `appleWindowCounted`. A tool that didn't fit is logged
  once a launch by name: `appleToolNotOffered`.
- **The fixture** has one hash a tool. `report.py` says when a digest is missing from a file instead
  of calling it agreement.
- **The "e.g." fix** shortens `table_lookup` for Apple's model, so with Field Assist on `calculate` now
  fits where `step_count` did. On downloaded models a few cut descriptions keep their example.

## P1 as built

- **`OnDeviceToolDefinitions`** holds a short definition for each of the 25 tools Apple's model can be
  offered. The full ones, and what the cloud and downloaded models see, are unchanged.
- **All 20 everyday tools are offered, in 1,831 tokens** by Apple's own count on the Mac. Twelve took
  2,225 before.
- **The choice now uses the real count** (`AppleToolSize`): 2,100, with 250 of it kept free.

| State | Offered | Left out until the turn's words ask |
|---|---|---|
| Everyday | all 20 | none |
| Offline | all 18 | none |
| Field Assist on | 20 of 23, was 8 | `size_check`, `keep_asking`, `web_search` |
| Field Assist on, offline | 19 of 20 | `keep_asking` |
| My Manuals | 21 of 23 | `size_check`, `keep_asking` |
| My Manuals, offline | 20 of 21 | `size_check` |
| Field Assist with My Manuals | 20 of 25 | `remember_scene`, `memory_search`, `size_check`, `keep_asking`, `web_search` |

- With Field Assist on, everything decision 3 names is always there, the calendar, reminders and alarms
  included. **P2 may not be needed yet.** It is for when these lists outgrow the limit.
- `activity`, `remember_scene` and `memory_search` have words that bring them forward, in English only.
- **Left out on purpose**, listed tool by tool in `OnDeviceToolDefinitionTests`: a place or a repeat
  scope for a calendar event, alarm and timer labels, shuffle and playing by album, and every
  `field_session` action but start, pause, resume, end and status. A new argument or action fails
  there until someone says whether this model is shown it.
- **No example is a size or a time.** Told "e.g. 720 mm", the model gave 720 as the width of a gap the
  user had said was 2 m. A test holds that.

- **The model suite's fixture** lists 18 everyday tools, not 20: its bare registry has no camera or
  memory, so `remember_scene` and `memory_search` aren't in it. `AppleToolBudgetTests` adds them.

### The wording, tried on the Mac's model

The 54 phrases above were used to choose the wording. Another 95 were written to judge it. Early results
for 21 of those had been seen while the wording still changed, so they are counted apart; the
other 74 were not run on any short wording until it was settled. Each phrase ran once a wording.

| Phrases | Need a tool | Right tool, today | Right tool, short | Details right too, today | Details right too, short |
|---|---|---|---|---|---|
| Used to choose the wording | 46 | 29 | 40 | 21 | 37 |
| Seen early | 21 | 16 | 16 | 13 | 13 |
| **Held out** | **60** | **42** | **50** | **35** | **41** |

- **The gain is the tools that were missing.** Of the 10 held-out phrases gained, 7 needed a tool
  today's list leaves out. Where today's list had the right tool (51 of the 60), the short wording chose
  it 43 times and today's 42. Two phrases were lost.
- **It reaches for a tool more often when none is needed**: 5 of the 14 held-out phrases, against 1.
  "Give me an idea for dinner" searched the web, "Tell me about the French Revolution" searched memory.
  Each run stopped at the call, so what the answer would then have been isn't known. This is the
  first thing to look at on the phone.
- **Still mixed up:** the calendar with reminders ("I need to remember to pay the rent on Friday") and
  with alarms ("What alarms have I got?"), and remembering a scene with searching memory.
- **After those runs** four arguments lost their example values, for the 720 mm reason above, and all the
  phrases ran again. Those are the words that ship: 42 of 46, 18 of 21 and 49 of 60 for the right tool,
  with the details right too for 39, 15 and 42, and 3 of the 14 that need none. The 2 m gap came back
  as 2.
- **Sizes are still weak.** The model passes them without the unit, and once added a width and a height
  nobody gave. The tool asks for a missing unit instead of answering, so none of these would have
  been called a fit.

As before: one run of each phrase, one author, English, a Mac. The Field Assist list was counted and
not run.

## Decisions

**All seven settled 2026-12-31: the owner took the recommended answer, in italics, to each.**

1. **A second, short description for on-device tools.** *Yes, written by hand for every tool those
   models are offered.* Or: slim only the largest four.
2. **The limit.** *2,100 tokens by Apple's count, 250 of them kept free, so 1,850 to use.* Or: keep today's real 2,225.
3. **What must always be offered.** *Everyday: all 20. With Field Assist on: the three field tools,
   the time, weather, place, calendar, reminder, timer and alarm, and the rest by the turn.* Or: a
   shorter list you choose.
4. **`activity`, `remember_scene` and `memory_search`.** *Offer them; today they are listed and never
   reach the model.* Or: take them off this model's list on purpose.
5. **An extra step to pick the tool (P2).** *Yes, only where the list doesn't fit.* It adds a short wait
   that has to be timed on a phone. Or: never, and drop a tool each time a new one comes.
6. **Cloud and live in this plan.** *Yes, as P4, starting with Gemini Live.* Or: a plan of its own.
7. **A run on your phone.** *About 20 minutes after P0, and the suite after P1 and P2.* Nothing here
   has been checked on a phone.

## Not in this plan

- Anything that saves to a Field Assist job on Apple's model. That stays off (owner, 2026-12-02), and
  the short `field_session` only starts, pauses, resumes and ends.
- Changing what a tool does, or removing one.
- The instructions themselves (1,083 tokens). They are the next place to look if more room is needed.
- Training a model of our own to choose tools.
- `lookup_tools` and the cloud's core set, which stay as Plan IU left them.
