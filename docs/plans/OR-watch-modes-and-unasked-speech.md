# Plan OR — Watch Modes and Speaking Unasked (observation, audio description, finding something and silent, on every live engine)

**Status:** 🚧 P0 (PR 1550), P1 (PRs 1557 and 1603) and the code of P2 (PR 1616) built 2026-12-24
to 2026-12-26 and merged, on the recommended answer to each decision below. P2 adds the two ways another engine
comes to say a line nobody asked for: a silent question on OpenAI Realtime, and proactive video on
the two Gemini Live families that have it. Each is its own switch under Experimental, **on by default since
2026-12-27** (owner), and each has a check in the Developer panel that runs it against the live service on the owner's key.
Neither check has been run. What a wearer gets with both switches off, which is every phone before then:
on GPT-Live all four modes under Plan OQ's own prompt, on OpenAI Realtime, Gemini Live and Qwen
Omni Silent alone, on a model that can't see none. This plan's driver does not steer GPT-Live yet.
A Release build is owed. Nothing has been run against a live model or tried on glasses.
**Origin:** a blind TestFlight tester who uses VoiceOver asked for five ways of using a live
conversation with the glasses camera: observation, audio description, reading, object search and a
silent mode. Passed on by the owner 2026-12-24.
**Track:** accessibility first. The modes are for any wearer.
**Related:** Plan [OQ](OQ-gpt-live-connection.md) (the same four modes on GPT-Live, where the model
itself decides when to speak), Plan [FF](FF-blind-assistant-readiness.md) (blind wearers, the
covering plan), Plan [CV](CV-continuous-scene-narration.md) (Scene Narration on the phone's own
model), Plan [CB](CB-live-vision-detail.md) (putting text and stills into a live session), Plan
[CP](CP-outbound-frame-privacy.md) (the frame filter), Plan [HY](HY-live-session-hygiene.md) and Plan
[NH](NH-daily-allowance-and-standard-subscription.md) (how long a live session may run), Plan
[BV](BV-power-policy.md) (battery and heat), Plan [NA](NA-blind-reply-safety-check.md) (the reply check),
Plan [OU](OU-hands-off-the-phone.md) (starting and stopping by voice and from the glasses; it owns the
triggers).

## Outcome

In a live conversation with the camera on, the wearer picks one of four new live modes:

- **Observation.** The assistant says, unasked and in one short sentence, when something the wearer
  needs to know comes into view: a step, a door, something moving toward them, a change of room.
- **Audio Description.** It describes what is happening as it happens, in the gaps.
- **Find Something.** The wearer names a thing. The assistant stays quiet until it sees it, says
  where it is, and stops looking.
- **Silent.** It watches and says nothing until asked.

Reading stays with Reading Assistant, and asked-for description with Blind Assistant. Both exist.

In every mode the assistant never talks over the wearer or over itself, and "stop" or "quiet"
silences it at once until the wearer says otherwise.

## How this sits beside Plan OQ

Plan OQ gives these four modes to GPT-Live, where the camera goes up as video and the model
decides when to speak. It leaves out every other engine, and says the model may need "a nudge from
the phone's own change detection". This plan is that other half:

- the four modes as `LiveAIMode` entries, with the **same ids and names** OQ's `LiveWatchPolicy`
  uses (`observation`, `audioDescription`, `findSomething`, `silent`), so there is one set of modes
  and whichever plan lands second finds them there,
- the phone-side rule for when an unasked line is allowed, which drives the engines that only
  answer when asked and is OQ's nudge on the engine that speaks by itself,
- the object search and the "stop" and "quiet" rules, which are the same on every engine.

OQ's P3 then adds only what is GPT-Live's own: its watch block and `speech_eagerness`.

## What is there today (`main` @ `fa5790dd8`, build 897)

**How a live mode reaches the model.** `Config.activeLiveAIMode` is read once, when a session
starts, in `RealtimeSessionManager.buildSystemInstruction`. The mode's `promptPrefix` goes through
`BlindAssistanceContract.composeLiveInstruction(modePrefix:basePrompt:modeID:)` in front of the
wearer's own prompt, and the one finished string is handed to `providerSession.configure`. All four
engines get it the same way (Gemini Live as `setup.systemInstruction`, the JSON engines as session
instructions). Changing the mode means restarting the session. The mode changes the prompt and
nothing else.

**Nothing speaks without a turn.** Frames are appended to the model's context about once a second
and no engine is asked to answer them. Gemini's setup message sends no `proactivity` field. The
only ways the app can make a live model speak are the ones Plan CB built:

| Engine (`RealtimeProtocolProfile`) | Sees frames | A text turn it answers | Exact words | Quiet context |
|---|---|---|---|---|
| Gemini Live | yes | `clientContent` with `turnComplete: true` | no | yes |
| OpenAI Realtime (current and beta) | yes | `conversation.item.create` then `response.create` (`tool_choice: none` for an announcement) | no | yes |
| Qwen Omni | yes | **no** | no | yes |
| Qwen Audio | no | yes | no | yes |
| Doubao | no | no | yes | yes |

**What the injector allows.** `isBusyForInjection` is true while the model is speaking or the
wearer is (Gemini reports only the model). `LiveInjectionAdmission` waits for quiet for up to 20
seconds and then sends anyway, because it carries answers the wearer asked for and a clipped answer
beats a lost one. That last step is wrong for a line nobody asked for, so unasked speech needs its
own rule with no "anyway".

**Frames.** `cameraService.onVideoFrame` passes each frame through
`privacyFilter.filtered(_:for: .liveSession)` and then `submitVideoFrame`. `FrameThrottler` holds
them to one a second (stretched 2× and 4× by the power posture), drops near-duplicates with
`FrameGate` (Hamming distance 4 of 64, a forced frame every 12 s) and already reports genuine scene
changes through `onKeyframe`.

**Scene Narration's grounding has no reader.** `SceneNarrationService.groundingFragment()` returns
a short block, "What you have recently seen through the wearer's glasses, oldest first", with up to
a few aged lines ("just now", "a moment ago"). Plan CV built it so a question could be answered
from what the phone had already looked at. Only tests call it. No prompt, in Direct or in a live
session, includes it. During a live session narration also stops speaking (`.realtimeSession`),
so today it adds nothing there.

**What "Watch the scene" promises.** The Scene Narration footer says: "Watching is silent —
descriptions build up so questions about what you're looking at are answered instantly." With no
reader, that sentence is not true today. It also says, correctly, that descriptions are made on the
phone and stop when the app is in the background or the phone is locked.

**What the engines' own documentation offers (read 2026-12-24, nothing run).**

- Gemini Live has **proactive audio**: the model "can proactively decide not to respond if the
  content is not relevant". It is permanent on the newest Live models and a setup switch on some
  older ones. It lets the model stay silent. It does not start a line.
- Gemini Live also lists **proactive video**, off by default, on two of its Live model families:
  the model "speaks unprompted only when the scene changes and visual help is useful". It needs
  proactive audio and the turn coverage the app already sends.
- OpenAI Realtime answers a `response.create` at any time. A response can carry its own
  instructions, be text only, and be kept out of the conversation, which is what a silent check
  needs.

## Design

### 1. Three ways an unasked line can be produced

`WatchDrive` (pure) reads the engine's capabilities and answers one of:

- **`engine`**: the model speaks by itself (GPT-Live with video under Plan OQ, Gemini Live with
  proactive video). The phone's rule still decides quiet, and can still nudge.
- **`asked`**: the engine answers only when asked, sees frames and takes a text turn (OpenAI
  Realtime, Gemini Live without proactive video). The phone asks.
- **`none`**: it cannot be asked (Qwen Omni) or cannot see (Qwen Audio, Doubao).

A mode is offered only where it can keep its promise: Observation, Audio Description and Find
Something need `engine` or `asked`. Silent needs only frames. Without the camera none is offered.
`WatchDrive.offered(_:drive:seesFrames:)` is the one function every list of modes calls.

### 2. When the assistant may speak unasked: `UnaskedSpeechGate`

One pure value type, time passed in, in the shape of `FrameGate` and `NarrationGate`. It is fed
frame hashes, when the wearer and the assistant last spoke, and "quiet" and "resume". Asked whether
a line is allowed now, it answers `ask` with a reason or `hold` with a reason, checked in this order:

1. **The mode is Silent.** Never.
2. **Quiet was asked for.** Not until the wearer resumes it or the mode is started again.
3. **The camera is off.**
4. **The wearer is speaking.** Never over the wearer.
5. **The assistant is speaking, or a tool is running.** Never over itself.
6. **The wearer spoke a moment ago** (3 s). Their question is being answered.
7. **The assistant finished a moment ago** (2 s).
8. **Find Something has nothing to look for.**
9. **Too soon after the last unasked line** (the minimum gap).
10. **This hour's asks are spent.**
11. **Nothing has changed, or the view is still moving.** The view must differ from the view last
    spoken about by a threshold, and hold still for a moment. Walking never holds still, so after a
    ceiling it is described anyway. A glance away and back is not a change.

There is no "anyway". A line that cannot be said now is not queued: the next look at the view
decides afresh, so the wearer never hears about a place they have left.

The numbers per mode (reasoned, not measured, P3 sets them on a walk):

| | Change (of 64) | Still for | Ceiling | Minimum gap | Asks an hour |
|---|---|---|---|---|---|
| Observation | 10 | 1 s | 4 s | 8 s | 120 |
| Audio Description | 6 | 0.5 s | 3 s | 5 s | 240 |
| Find Something (while looking) | 4, or every 4 s | none | none | 3 s | 300 |
| Silent | never | | | | 0 |

Battery and heat stretch the gaps and the search interval by the power posture's own multiplier
and cut the hourly limit by the same factor.

### 3. "Stop" and "quiet"

`WatchQuietCommand` (pure) reads a finished line of the wearer's and answers `quiet`, `resume`,
`stopLooking`, `keepLooking` or nothing. It is strict, as "go to sleep" is in Plan ON: the line must
be the command, with only "please", "okay", "now" or "thanks" around it, so "tell him to be quiet"
goes to the model.

- **quiet** ("stop", "quiet", "be quiet", "stop talking", "that's enough"): the line being said is
  cut off, nothing unasked is said again, and one short sound confirms it. The conversation and the
  mode stay. The wearer can still ask anything and is answered.
- **resume** ("carry on", "keep going", "start describing again").
- **stopLooking** and **keepLooking** belong to Find Something, below.

The engines already cut the model off when the wearer starts to speak. The gate adds that it stays
quiet afterwards. Other languages go through the model, which is told to call a session tool when
asked for quiet, the way `end_live_session` works. English also has the phrase list, so "stop" does
not wait on a model.

### 4. Find Something: `ObjectSearch`

A pure state machine: `waiting` (nothing named) → `looking` → `found` → `waiting`.

- **Naming.** "Find my keys", "look for…", "tell me when you see…". The model passes the thing to a
  session tool, in any language. The name is cleaned before it goes anywhere near a prompt (one
  line, 60 characters, no brackets).
- **Never a person.** A target that is a person ("my wife", "the man in the red jacket", "a police
  officer", "someone") is refused with "I can't look for people." The check is a word list over
  the head of the phrase, so "a child seat" and "my wife's keys" are things. A bare first name
  cannot be told from a thing by a list, so the model's instruction carries the same refusal, and
  P3 tests it.
- **While looking** it is silent apart from "Still looking." every 45 seconds, because for a blind
  wearer silence that is not explained is the same as broken (Plan FF).
- **Found.** The assistant says where: left, right or ahead, near what, about how far, or that it
  is not sure it is the same thing. Then it stops looking. "That's not it" or "keep looking" within
  a minute starts again for the same thing.
- **It ends** when the wearer has it or says stop, after 5 minutes ("I haven't seen your keys. I've
  stopped looking."), or when the camera goes ("I can't see right now, so I've stopped looking.").

### 5. What each mode tells the model

Three layers, so no engine is told something it cannot do:

- **The mode's prefix** (`LiveAIMode.promptPrefix`), safe by itself on any engine: what the mode is,
  the rule on people, and the blind-assistance rules on distance, safety and aids composed from
  `BlindAssistanceContract`, so Observation can never say a path is clear.
- **The asking protocol**, added only where the phone asks: lines beginning `[Watch]` are from the
  app, not the wearer. Answer with the one sentence asked for, or with the single word `NOTHING`.
- **Plan OQ's watch block**, added only by GPT-Live.

**People.** Every mode carries the same paragraph: describe a person only by what is visible and
what they are doing. Never name anyone, never say who someone is or might be or that you recognise
them, never guess age, identity, health or feelings. Never follow one person through the view or
say where a particular person went. Asked who someone is: "I can't identify people." This is Meta's
Acceptable Use Policy, and it binds unpublished builds too.

### 6. How each engine is driven

- **OpenAI Realtime (`asked`).** When the gate says `ask`, the phone sends a response request that
  is text only and kept out of the conversation, with the mode's question. `NOTHING` costs a few
  tokens and no sound. A sentence is then spoken by a second, ordinary response told to say exactly
  that. The one active-response slot is why the gate holds while anything is being said.
- **Gemini Live with proactive video (`engine`).** The setup asks for it on the models that have
  it. The gate's quiet becomes a context note ("The wearer asked for quiet. Say nothing until they
  speak to you."), and resume another.
- **Gemini Live without it (`asked`).** A `clientContent` turn with the mode's question. Whether
  `NOTHING` can be kept from being spoken here is the open question of P2: with proactive audio the
  model may stay silent, and without it the reply is held back by the same latch the reply check
  uses to mute a turn. If neither holds, Observation and Audio Description are not offered on that
  model.
- **GPT-Live (`engine`, Plan OQ).** The model decides. The gate supplies quiet and resume as
  instruction appends, and the nudge OQ names if the model stays silent through a change.
- **Qwen Omni.** Silent only. **Qwen Audio, Doubao.** None.

### 7. Starting and stopping

- **The Live Mode picker.** The four modes join `LiveAIMode.builtIn` and the picker in P1, listed
  only when `WatchDrive.offered` says so for the chosen live model with the camera on. A stored
  mode that is no longer offered falls back to Standard, and the wearer is told why.
- **By voice, from the glasses and from Siri.** The triggers are Plan OU's, for these modes as for
  every live mode. This plan gives OU one thing to call: start a mode by id, which restarts the
  session in it as the picker does and says its name, or refuses with a spoken reason when
  `WatchDrive.offered` says no. "Back to normal" is the same call with Standard.
- **What stays here** is what only means something inside a watch mode: naming a thing to find
  (section 4), and "stop", "quiet", "carry on" and "stop looking" (section 3). Naming a thing while
  a watch mode is already running starts the search without a restart, since only the target
  changes.
- **What is heard.** Start: the mode's name. Quiet: one short sound. Find: "Looking for your keys."
  End of the conversation: as today. VoiceOver hears the same lines through the status line.

### 8. Battery, heat and cost

- **Frames are already bounded**: one a second at most, fewer when the view is still, a half or a
  quarter of that under battery or heat. A watch mode adds no frames.
- **Asks are what a watch mode adds.** Each is a short text question, bounded by the minimum gap
  and the hourly limit above.
- **The camera is the glasses' biggest drain.** A watch mode will not start with the glasses nearly
  flat or too warm (the checks Scene Narration already makes), says so, and stops with a spoken
  reason if they get there.
- **A quiet session must not be ended for being quiet.** The idle clock (Plan HY) counts the wearer's
  activity. In a watch mode a session may run 60 minutes or to the daily allowance (Plan NH), with
  the existing spoken warning a minute before. Same answer as OQ's decision 10.
- **Taken off.** Glasses taken off pause the asks (`isWorn`), and the existing stand-down applies.

### 9. Privacy

- A watch mode sends nothing that a live session does not already send: the same frames through
  the same filter (`privacyFilter.filtered(_:for: .liveSession)`), blurred when Blur Bystander Faces
  is on, and never while frames are withheld. The gate reads a hash of the filtered frame and keeps
  no image. `OutboundFrameConsumerTests` keeps its roster.
- The capture LED is lit for as long as the camera streams. Nothing here touches it.
- People are described, never identified, and never searched for (sections 4 and 5).
- Find Something's target and what was said stay in the conversation like any other turn. Nothing
  new is stored.
- The public privacy notice needs no new line: no new party, no new data. The in-app text for the
  modes says the camera is on throughout.

### 10. "Watch the scene"

Two separate repairs, neither needed for the modes:

- Give `groundingFragment()` its reader in Direct mode, where Plan CV meant it to go, or change the
  footer so it stops promising it. Recommended: wire it (P4).
- In a live session it stays unused. The live model sees the frames itself.

## Phases

- **P0, headless (this build).** `WatchMode` and the four `LiveAIMode` entries with their prefixes,
  kept out of `builtIn` so no list shows them yet. `UnaskedSpeechGate` and its rules.
  `WatchQuietCommand`. `ObjectSearch` and the target check. The asking protocol, the questions and
  the `NOTHING` reader. `WatchDrive`. Unit tests for every decision. No engine, no screen.
- **P1, headless wiring.** The modes join `builtIn`, the picker's list and `ShippedNames` behind
  `WatchDrive.offered` (after the picker work in review has merged). The one call that starts a mode,
  for Plan OU's triggers. The session tools for quiet and for naming a thing. The gate fed from
  `FrameThrottler` and the session's speaking flags. The idle rule. The reply check's scope.
  Fake-engine tests.
- **P2, needs keys.** OpenAI Realtime's silent check and spoken line. Gemini's proactive video
  setup, and whether `NOTHING` stays unspoken without it.
- **P3, needs glasses and a blind participant.** The numbers, on a walked route. Each mode used
  without sighted help.
- **P4.** `groundingFragment()` read in Direct mode, or the footer corrected. Phrase lists in the
  app's other languages.

### As built in P0

`OpenGlasses/Sources/Services/Live/Watch/`: `WatchMode`, `WatchModeInstructions` (with `WatchCue`
and `WatchCueReply`), `UnaskedSpeechGate` (with `UnaskedSpeechRules`), `WatchQuietCommand`,
`ObjectSearch` (with `ObjectSearchTarget`) and `WatchDrive`. `LiveAIMode.watchModes` holds the four
modes outside `builtIn`.

- Nothing calls any of it yet. No list shows the modes, and no session reads the gate.
- `WatchQuietCommand` has five commands, not four: "I've got it" (`haveIt`) ends a search without a
  line, and "stop looking" says "Stopped looking."
- "Stop" or "quiet" during a search ends the search too, without a word. A search that could never
  report would be worse than none.
- "Still looking." is held while anyone is speaking and said at the next clear moment. The
  5-minute limit does not wait.
- The spoken lines are seven new strings, translated 2026-12-26.

### As built in P1, first part

`WatchSessionDriver` puts the gate, the search and the commands behind one set of events and
answers with what the session should do. `WatchSessionTool` holds the session's own tools.
`LiveModeStart` is the call that starts a mode by id. `RealtimeSessionManager` feeds the driver and
acts on what it decides, from one extension at the foot of the file and eight one-line hooks.

- **Still not reachable on the shared engine** when this part merged. The second part of P1,
  below, lists them.
- **Beside Plan OQ's code, which merged first.** `LiveWatchPolicy` lists the four modes for a
  GPT-Live model that takes video, and the model speaks by itself under OQ's watch block. A
  GPT-Live session is not given the `engine` drive yet, so in Observation, Audio Description and
  Find Something no driver starts there. In Silent one starts and does nothing: Silent has no
  tools, reads no commands and is never asked. Giving GPT-Live the `engine` drive is what brings
  it quiet, carry on and the search notes, and it needs a run against the model first. Two lists
  then held the same four modes (GPT-Live's own and `LiveAIMode.watchModes`). The second part of
  P1 made them one, with decision 1.
- **No engine is asked yet.** A session's drive is `asked` only once it can put a question without
  the wearer hearing `NOTHING` (`WatchDrive.session`). No engine has that until P2, so today a
  session can run Silent and nothing else, and the driver's `ask` and `speakLine` are acted on by
  nobody. They are tested against a scripted engine.
- **One question at a time.** A question the model has not answered is given up after 15 seconds.
  An answer that arrives while the wearer is speaking, or after "quiet", is dropped.
- **Session tools.** `watch_quiet` and `watch_resume` in Observation, Audio Description and Find
  Something. `find_something` and `stop_looking` in Find Something only. Silent has none. They are
  how quiet and naming a thing work in any language. A tool leaves the words to the model: its
  result says what to tell the wearer, and the app's own line is left out.
- **Naming a thing in another watch mode restarts into Find Something**, through the start call.
  Section 7 said it would start a search without a restart. The gate and the question both belong
  to the mode, so a search inside Observation would need a second gate. Not built.
- **The search commands are read only in Find Something.** "Got it", "never mind" and "cancel"
  are ordinary words in the other modes. "I've got it" is read only while there is a search.
- **Naming a thing ends an earlier "quiet".** It is asking to be told.
- **An engine that speaks by itself owns the search.** The phone screens the target for people and
  passes it on as a note. No reminder and no time limit run on the phone, because it cannot know
  that the model already said where the thing is.
- **Starting a mode.** `LiveModeStart.perform` decides, keeps the choice, restarts the session and
  says the mode's name, or says why not: the model can't see, there is no camera, or the model
  can't be asked. Plan OU's triggers supply the restart and the voice. Nothing calls it yet.
- **Idle.** A watch session runs 60 minutes without the wearer doing anything, longer when their
  own limit is longer, and not at all when they turned the limit off. The rule only lengthens the
  limit the session's clock was started with, so the warning keeps its time: a minute before on
  GPT-Live, which Plan OQ's code sets, and 30 seconds before elsewhere.
- **The reply check** already reads a watch mode's answers as it reads Blind Assistant's. Plan
  OQ's code does that in `BlindReplyScreen.Scope.forTurn`, so this plan adds nothing there.
- **Frames.** `FrameThrottler.onFrameHash` reports the hash of every frame that passes the time
  gate. The image stays in the throttler, and no hash is computed for it while nobody listens.
- **The confirming sound** is a hook (`onWatchConfirm`) with nothing behind it yet. It belongs with
  the sounds of Plan OO.
- **Not built:** pausing the questions while the glasses are off (`isWorn`), and the battery and
  heat check before a watch mode starts. Both need the glasses' state, which the session manager
  does not hold.
- The refusals are four new strings, translated 2026-12-26.

### As built in P1, second part

One list of the four modes, and one rule for which live model is offered which.

- **One list.** `LiveAIMode.watchModes` is the only definition of the four modes, on decision 1's
  recommended answer. GPT-Live's own list, its table of names and its offer rule are gone.
- **One rule.** `LiveModeOffer` answers which modes a live model is offered. Both pickers, the
  status line and the stored choice ask it. A model that speaks by itself is offered all four. A
  model that sees and can't be asked is offered Silent. A model that can't see is offered none.
- **Not in `builtIn`.** Section 7 said the modes join `builtIn`. They stay beside it, because
  `builtIn` is read by lists that have no live model to ask about. Every list that should show
  them goes through `LiveModeOffer.modes`.
- **No protocol is asked yet.** `LiveModeOffer.asksSilently` is false for every protocol, and a
  test fails when that changes without being meant. P2 turns it on per engine.
- **GPT-Live keeps its own lead-in.** Section 5 has the mode's prefix on every engine. On GPT-Live
  the instruction still starts with the short lead-in Plan OQ wrote (`LiveWatchPolicy.leadIns`),
  so its instruction is unchanged by this work: its watch block says what the prefix would say
  again, and the blind-assistance contract is laid over it whole. The mode's own prefix is what
  every other engine gets. One prompt for both wants a run against the model to compare.
- **GPT-Live is not steered.** The session's driver does not start on GPT-Live at all. In the
  first part it started there in Silent and did nothing.
- **Names** are in `ShippedNames.liveModes`, and were already in the catalog through Plan OQ.
- **The audio description icon** is this plan's (`captions.bubble`).
- **A stored mode the model is not offered** becomes Standard, and the pickers show Standard.
  Section 7 also has the wearer told why when a session starts. That is not built: the session
  has no way to say an app line in the wearer's language before the model speaks.
- **The reply check and the allowance read the stored id**, not the resolved mode. A wearer who
  chose Observation and then changed to a model that can't run it keeps the blind reply check.
  The allowance treats Blind Assistant as an assistive mode and does not treat the watch modes
  so. Both were so before this work. The second is a pricing question for the owner.
- **Starting by voice or from the glasses** is Plan OU's and not built, so `LiveModeStart.perform`
  still has no caller. A mode is chosen in the Live Mode picker.

### As built in P2

PR 1616, merged 2026-12-26.

The two ways an engine other than GPT-Live comes to say a line nobody asked for. Both are written
from the services' documentation as read on 2026-12-26, and neither has been run.

- **Two switches, both off when built and on by default since 2026-12-27.** `WatchEngineRoute` names the two routes. Each is a switch under
  Experimental in AI Models: "Unasked descriptions on OpenAI Realtime" and "Unasked descriptions
  on Gemini Live". They exist only in a build that has the experimental features.
  `WatchEngineRoute.shipped` is the list every phone has, and it is empty. A route joins it in a
  later change, after its check has passed and a session has been tried on glasses.
- **OpenAI Realtime, the question.** A `response.create` with `conversation: "none"`,
  `output_modalities: ["text"]`, `tool_choice: "none"` and a tag in `metadata`. It reads the
  conversation, frames included, adds nothing to it and makes no sound. A response's own
  instructions stand in for the session's, so the session's are sent again with the question
  after them: the mode, the rules about people and the wearer's language still hold.
- **The reply** comes on `response.done` and is known by its tag. It is not the model's turn, so it
  does not end one. A reply that was cancelled or failed reads as nothing to say. A reply whose
  question was given up is ignored, by a count the session keeps.
- **The line** is then said by an ordinary response told to say exactly that, with tools off, as
  section 6 has it. It is dropped when the wearer is speaking, and also when the model has begun
  an answer of its own or a tool is running: sent then, the request would be refused and its
  text left in the conversation.
- **Only the current OpenAI protocol.** The beta protocol, which some compatible servers still
  speak, has no question here. Qwen Omni takes no text turn. Both stay on Silent.
- **Gemini Live, proactive video.** The setup carries `proactivity` with `proactiveAudio` and
  `proactiveVideo`, at the top level. It goes out only for `gemini-live-1` and `gemini-4-live`
  and their dated forms, only for a live model the wearer saved (the app's own Gemini entry picks
  its model as the session starts, so nothing is promised for it), and only in a session whose
  mode speaks unasked. This endpoint closes the socket on a field it does not know, which is why
  the field is never guessed.
- **Leave to speak.** The mode's prefix promises no unasked line. On Gemini the prompt gains a
  short block that says the model may speak when what the mode describes comes into view, and
  that it says nothing while nothing has changed. Quiet, carry on and a named thing reach it as
  context notes, as section 6 has it.
- **Gemini Live without proactive video is not built**, and those models keep Silent alone. The
  documentation shows no way to get one answer in text inside a voice session, so `NOTHING` would
  be spoken unless every answer's sound were held back until its words were known. That would
  delay every line in order to hide some of them.
- **The checks** are in the Developer panel under Unasked Descriptions. Neither uses the
  microphone, the camera or the speaker, and each runs on the saved key.
  - OpenAI Realtime: opens a session, shows the model one picture drawn on the phone (a red
    circle), asks about a thing that is there and a thing that is not, then has one line said.
    It passes when the first reply is a sentence, the second is `NOTHING`, no sound arrived and
    no turn ended while asking, and the line was then spoken. It shows the tokens each of the
    three responses used.
  - Gemini Live: opens a session whose setup asks for proactive video and reports whether the
    setup was accepted, and the close reason when it was not. It can't show whether the model
    then speaks unprompted. That needs a moving scene.
- **Not known until the checks run.** Whether a response outside the conversation reads the
  conversation's pictures when it is given no input of its own (the first question answers this:
  it has to see the circle). Whether the service's own voice detection cancels a question in
  flight, which would only lose that question. What an hour of questions costs: each one reads
  the whole conversation so far.

## Tests (P0)

Every `hold` reason and their order. The change threshold, stillness, the ceiling and the glance
away. The minimum gap and the hourly limit, and both under a power posture. Quiet and resume.
Every transition of `ObjectSearch`, its reminders and its time limit. The person check. The strict
command reader with sentences that only contain a command. The `NOTHING` reader. `WatchDrive` for
every protocol profile. The prefixes: the people paragraph is in all four, none says "glasses", none
ends on an offer, and none claims to speak unasked.

## Tests (P1, first part)

`WatchSessionDriverTests` runs each mode against a scripted engine: when it is asked, what is said,
one question at a time, the timeout, never over the wearer, quiet and carry on by voice and by
tool, a search from naming to sighting, "that's not it", the reminders and the five-minute end, a
person refused, the camera lost, and the gaps under power pressure. `WatchSessionToolTests` covers
the tools each mode has, what both wire shapes need of a declaration, and what the prompt says
about them. `LiveModeStartTests` covers every refusal, a stored choice that can no longer start,
the order of the start call, the drive a session really has and the idle rule.

## Tests (P1, second part)

`LiveModeOfferTests` covers what each protocol is offered today, what it gains when it can be
asked or speaks by itself, the order of the list, a stored choice on an engine that can and can't
run it, and that the start call reads the same answer. `LiveModeChoiceTests` covers the picker's
list on each kind of engine, the selected row, the status line, and that the live model is read
only for a watch mode. `GPTLivePromptTests` covers GPT-Live's side: all four on a model that
takes video and none otherwise, Silent alone on the shared engine, the lead-in on GPT-Live and the
mode's prefix elsewhere. `ShippedNamesTests` covers a name for every mode in the one list.

## Tests (P2)

`WatchEngineRouteTests` covers the question's instructions and tag, reading a reply and one that
did not finish, which Gemini models take proactive video, when its setup field goes out, and what
the OpenAI check counts as a pass. `WatchEngineWireTests` covers what a saved model is offered
with each switch on, the question's wire form, that no other adapter has one, that a reply is not
a turn and an ordinary response still is, and where `proactivity` sits in Gemini's setup.
`LiveModeOfferTests` covers that no route is on for every phone, and that only the current OpenAI
protocol is asked. `WatchSessionDriverTests` adds the line dropped while the model answers the
wearer, and `WatchSessionToolTests` the leave to speak.

## Owed checks

With keys (P2). The code is written and each has a check in the Developer panel, under Unasked
Descriptions:

1. OpenAI Realtime: a text-only response outside the conversation returns `NOTHING` or a line, and
   costs what is expected. Run "Check OpenAI Realtime" and read the token rows.
2. Gemini Live: the setup with proactive video is accepted, and on which model ids. Run "Check
   Gemini Live" with each of the two families saved as a live model.
3. Gemini Live without it: not built, see "As built in P2".

On glasses, with a blind participant (P3):

4. Observation on a walked route: what it says, what it misses, how often it is wrong, and whether
   the gaps are bearable.
5. Audio Description of people doing things: nobody named, nothing inferred.
6. Find Something: a named thing found and placed correctly. A person refused, by word and by name.
7. "Stop" and "quiet" cut the line off, on each engine, through the glasses' microphone.
8. Glasses battery, heat and capture time over a 30-minute watch session.
9. The cost of an hour in each mode on each engine.
10. Choosing each mode in the picker with VoiceOver, and naming a thing and asking for quiet by
    voice, without sighted help. Starting a mode by voice or from the glasses is checked in Plan OU.

## Decisions for the owner

Each is built on the recommended answer unless changed.

1. **One set of modes for both plans.** This plan owns the four `LiveAIMode` entries, and OQ's P3
   adds only GPT-Live's own block (recommended). Otherwise they are defined twice.
2. **Where a mode is offered.** Only where the engine can keep its promise (recommended), so Qwen
   Omni lists Silent alone and Doubao lists none. The other choice is to list all four everywhere
   and say why one will not start.
3. **Quiet lasts until resumed** (recommended), or for a fixed time such as five minutes.
4. **"Still looking" every 45 seconds, and a 5-minute limit** (recommended). A sound could replace
   the words.
5. **A watch session may run 60 minutes** or to the daily allowance (recommended, as OQ).
6. **Observation carries the blind-assistance rules** for any wearer (recommended), since it talks
   about steps and traffic.
7. **Scene Narration's promise.** Wire `groundingFragment()` into Direct mode in P4 (recommended),
   or change the footer now.

## Not in this plan

- GPT-Live's connection, video track and watch block (Plan OQ).
- Reading. Reading Assistant and the reading tools stand.
- Identifying anyone, or finding a particular person. See `.claude/rules/dat-conventions.md`.
- Describing on the phone's own model during a live session. Scene Narration stays as it is.
- Navigation. Observation reports what is in view and never says where it is safe to walk.
