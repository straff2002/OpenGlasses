# Plan LU — Private Conversation (a conversation Avenkin keeps nothing of)

**Status:** 🚧 P0–P1 built (headless + one UI test), 2026-11-15; P2 device pass owed; catalog sync
owed. The pure core, see [As built (P0)](#as-built-p0); the wiring, see [As built (P1a)](#as-built-p1a);
the phone, watch and Settings surfaces, see [As built (P1b)](#as-built-p1b). All six
[decisions](#decisions-for-the-owner-taken) taken 2026-11-14 as recommended.
**Track:** Everyday assistant: privacy. Every way a conversation starts (wake word, Chat tab, watch
dictation, photo turns, live modes), the conversation store and everything fed from it, memory writers,
diagnostics, the watch, the Live Activity, the gateway bridges.
**Builds on:**
- `ConversationStore`, `ConversationContinuity`, `GuidedJobFlow.prepareThreadForTurn`, and the
  `onThreadLeft` hook that runs brain distillation and the conversation note. Plans
  [LQ](LQ-what-we-talked-about.md) and [KK](KK-conversation-timeline.md) feed from it.
- `Config.conversationPersistenceEnabled`, the global "save conversations" switch.
- Plan [LN](LN-memory-manners.md)'s `MemoryWriteGate` and `SemanticMemoryStore.parseAndExecuteCommands`.
- `MemoryLoopService`, `RelationEnrichmentPolicy`, `SkillEvolutionService`.
- `ToolEffectClass` and `NativeToolRouter`.
- `ConversationReset`, which already covers OpenClaw key rotation and the Hermes chain.
- The org profile's `SettingKey`.
- HIPAA mode's "keep the title only" rule for the activity trail.

**Sits beside:**
- Plan [LT](LT-ecosystem-review-fixes-2026-11.md), whose `PrivateSpanCheck` is unrelated despite the
  name: it stops private memory being copied into outbound calls.
- Plan [DX](DX-private-memory-timeline.md), the memory control surface. This plan doesn't touch it.

---

## Trigger

A wearer wants to ask about something they would rather Avenkin didn't keep: a health worry, a gift for
the person sitting next to them, a money problem, a question about a colleague. Today the only way is
Settings › Everyday › **Save conversations** off. That switch is global, so it's easy to forget it's
off. It also covers less than its name suggests. A read of `main` at 432e8fef4 found that, with it off:

1. **Memory still writes.**
   - `[REMEMBER…]` and `[DIARY…]` tags in a reply are still saved
     (`SemanticMemoryStore.parseAndExecuteCommands`, gated by `Config.userMemoryEnabled`, not by
     persistence).
   - In Agent Mode, `MemoryLoopService.observeTurn` still ingests the turn into the brain.
   - Facts still go to the OpenClaw gateway's memory.
2. **The debug log keeps the start of every dictated question.**
   - `addDebugEvent("Transcription: \(text.prefix(80))")` (`OpenGlassesApp.swift:8621`) writes to
     `Documents/debug-events.log`.
   - That file has no switch and isn't excluded from backup.
   - It is shown in the Developer panel and goes in the support report's log tail.
   - `DataStoreRegistry` calls it `notSubjectLinked`, which this line contradicts. **This is a defect
     for every conversation, not only private ones.**
3. **Turn traces keep web-search queries and results** for up to 14 days (`TurnTraceStore`).
4. **The activity trail keeps up to 200 characters of detail** for each side-effecting call. That detail
   can quote a message that was sent.
5. **Every photo turn is saved to the Photos library**. `CameraService.captureLibrarySink` runs on every
   shutter capture.
6. **The Live Activity and the watch show the reply.**
   - The Live Activity shows `lastResponse.prefix(80)`.
   - The watch's application context carries the last 200 characters and the last five conversation
     titles and summaries.
7. **The OpenClaw session key is deliberately stable across conversations**, so the gateway keeps
   context from one to the next. The Hermes API path sends `"store": true`.

So there is no per-conversation way to say "keep nothing of this". The global switch leaves the
places above writing.

## Outcome

- **Starting by voice.** The wearer says *"Hey Avenkin, off the record: is a mole that's changed shape
  something to see a doctor about?"* Before anything is saved, the turn becomes a private conversation.
  Avenkin first says *"Private. I won't keep any of this."*, then answers.
- **The conversation itself.** Follow-up questions in the same conversation work as usual: the model
  sees the earlier turns. Avenkin still uses what it already knows, such as the wearer's name, their
  memory and their people (decision 1). It writes nothing new.
- **Asking to remember something.** *"Remember to book the GP"* gets *"This conversation is private, so I
  won't remember that. Want a reminder instead?"*. A reminder, if the wearer says yes, is kept where
  reminders live, because they asked for it (decision 2).
- **While it's open.**
  - The phone's conversation page shows a **Private** badge, and the Chat list doesn't show the
    conversation at all.
  - The Live Activity says *"Private conversation"* instead of the reply.
  - The watch shows the badge and no reply text in its idle summary. A reply to a request made on the
    watch still comes back to the watch.
- **Ending it.**
  - It ends when the wearer says *"end private"* or taps **End** on the badge. It also ends when the
    glasses disconnect, after the usual 30-minute quiet gap, when a new conversation starts, when
    another conversation is opened, or when the app is quit.
  - Avenkin says *"Private conversation ended."* when the wearer is there to hear it.
  - It cannot be reopened, and its words are dropped from memory.
- **What is left afterwards.** No conversation in the list, nothing in `session_search`, Spotlight,
  recall, the brain, semantic memory, the diary, the Memory screen, the conversation notes, the
  timeline, the debug log, turn traces or the support report. The activity trail keeps the title of a
  call without its detail. A question-about-a-photo isn't in Photos (decision 3).
- **What Private does not change, and Avenkin says so.** The AI provider still receives the words, as it
  does for every conversation. The first private conversation explains this once, and the explainer in
  Settings says it every time.
- **During a job.** On a phone running Field Assist with a job open, *"off the record"* gets *"Not
  during a job: its record has to be complete. End the job first."* No private conversation starts.
- **Organisation control.** An organisation's profile can switch private conversations off. The phrase
  then gets *"Your organisation has switched private conversations off."*

## What exists, and what doesn't

**Exists:**
- **`ConversationStore`**
  - Holds a JSON file of up to 200 threads, optionally encrypted, rewritten in full on every save.
  - `startThread`, `appendMessage` and `endThread` write it, and `onThreadLeft` runs `BrainStore.distill`
    and the LQ note.
  - `saveAndProject(.messageUpsert)` feeds the in-memory recall index (`ConversationIndex`).
  - The active thread id is written to UserDefaults and restored at launch if it is under 2 hours old.
- **Readers of the thread list**: `ChatListView`, `ConversationContinuity`, the CarPlay list,
  `session_search`, `summarize_conversation`, `SpotlightIndexService` (conversation type off by
  default), the Siri on-screen `NSUserActivity` in `ChatThreadView`, the watch's `recentThreads`,
  `JobTranscriptExport` and `AgentDataExporter`.
- **`Config.conversationPersistenceEnabled`** guards every `startThread`/`appendMessage` call site in
  `OpenGlassesApp.swift`, and in `AskPersonaIntent` and `GuidedJobFlow`. With no thread, the timeline
  pass, the conversation note and the recall index switch themselves off.
- **Per-thread exclusion has a precedent.** `ConversationDigestEligibility` skips job threads by id.
- **Memory writers**:
  - `parseAndExecuteCommands`: REMEMBER, REMEMBER_GLOBAL, FORGET and DIARY tags, on every reply through
    `postProcess`.
  - The periodic memory nudge.
  - `MemoryLoopService.observeTurn` (brain ingest and voice skills in Agent Mode) and `enrich`.
  - `SkillEvolutionService.noteUserTurn`.
  - `pushToGateway`.
  - The tools `remember_scene`, `my_memory`, `agent_diary`, `brain` (link, log_encounter, save_need),
    `social_context`, `object_memory`, `meeting_summary`, `team_learning`, parking and badge scan.
- **Prompt context built from stored data**:
  - The memory block, people, job notes and voice-taught skills.
  - In Agent Mode, `soul.md`/`skills.md`/`memory.md`.
  - The current thread's KK timeline.
  - Nothing injects another conversation's note at the start of a conversation. That only happens
    through tools.
- **Diagnostics**:
  - The debug event log (carries content; item 2 above).
  - `TurnTraceStore` (web_search query and result text).
  - The activity trail (detail up to 200 characters; HIPAA keeps the title only).
  - `PrivacyLog` and `DiagnosticRing`, which are content-free by design.
- **Starts and ends**:
  - Wake word: `handleWakeWordDetected` → `handleTranscription` → `GuidedJobFlow.prepareThreadForTurn` →
    `recordVoiceQuestion`.
  - Typed: `sendTextMessage`. Photo turns go through their own entry points.
  - Live: `startSession`/`stopSession` in `AppState+LiveActivation.swift`.
  - Ends: `ConversationContinuity.startFresh`, the 30-minute idle gap (`JobThreadPolicy`), opening
    another thread, `conversationReset.requestReset`, and glasses disconnect (which keeps the thread
    today).
- **Live modes** write nothing to `ConversationStore`. Their tool calls reach the same native tools, so
  they can still write memory, notes and the activity trail.
- **Recognition**: questions use server recognition. On-device recognition is used for the wake word
  only (`Config.onDeviceWakeWordEnabled`), although `TranscriptionService` has an on-device engine
  (`OnDeviceASREngine`).

**Doesn't exist:**
- Any per-conversation private, incognito or ephemeral flag.
- A way to start one by voice before the turn is saved.
- A rule that a conversation-scoped flag silences memory writers, diagnostics content, the Photos sink,
  the Live Activity snippet and the watch summary.
- A throwaway gateway session.
- The org setting.

## Design

### 1 · The state (`PrivateConversation`, in memory only)

`PrivateConversationState` is `.inactive`, or `.active(id: UUID, startedAt: Date, entry:
PrivateEntry)`.
- The id is random. It is never written to disk, UserDefaults, a log or a trace; a `PrivacyLog` line
  carries only `privateConversation(.started/.ended(reason))`.
- `PrivateEntry` is `.voicePhrase`, `.button` or `.watch`.
- `AppState` owns one instance. Its only writers are `beginPrivate(entry:)` and `endPrivate(reason:)`.

The messages live in a `PrivateTranscript`: an in-memory array of the same `(role, content)` pairs that
`ConversationStore.replayMessages(for:)` returns, so `LLMService` builds the request exactly as it does
for a stored thread. `endPrivate` empties the array and drops the reference. Nothing else holds the
messages.

### 2 · Where it starts (`PrivateStartPhrase`, pure)

A pure matcher runs in `handleTranscription` **before** `prepareThreadForTurn`, so the turn that asks
for privacy is never saved anywhere.
- **Phrases.** It matches only at the start of the utterance: "off the record", "go private", "private
  conversation", "privately", "just between us", and "this is private".
- **Separators.** The phrase may be followed by a comma, a colon, "please", or the end of the utterance.
- **The question.** Whatever follows becomes the private conversation's first question. If nothing
  follows, Avenkin says *"Private. Go ahead."* and listens.
- **Phrases that must not match.** "Private school fees", "is this private property?" and "privately
  owned" are not at the start, or are not followed by a separator.
- **Tests.** A corpus test pins about 30 sentences that should match and should not.
- **Languages.** The phrase set is per language. English ships first; the other 18 UI languages get the
  button and the watch entry from day one, and their phrases are added as each translation is reviewed
  (decision 5).

The same matcher recognises the end phrases: "end private", "stop private", "back on the record".

**Buttons.**
- The conversation page header menu gains **Start a private conversation**, and the Chat list's new
  conversation menu gains the same item.
- The watch gains a **Private** button on its main screen.

All three call `beginPrivate`.

**Starting refuses, and says why, when:**
- a job is open, or the active thread belongs to a job or debrief;
- the organisation has pinned private conversations off;
- Live is running. A Live session must be started private, not switched part-way, because the provider
  already holds its earlier turns.

Starting a private conversation leaves the current stored conversation exactly as it was. It isn't
ended, so the next normal conversation can carry on from it.

### 3 · What each place does (`PrivateConversationPolicy`, a roster)

`ConversationSink` is a compile-checked enum listing every place listed under *Trigger* and *What
exists*. `PrivateConversationPolicy.rule(for:)` gives each one of:
- `.keep`: unchanged;
- `.skip`: not written or not sent;
- `.titleOnly`: the record is kept without its content;
- `.placeholder(text)`: shown with a fixed line in place of content.

A test fails if a case has no rule. A guard test scrapes `OpenGlasses/Sources` for calls to the
writers named below and fails on any call site that doesn't consult the policy, in the style of
`OutboundFrameConsumerTests`.

| Sink | While private |
|---|---|
| Conversation store: thread, messages, title, summary, active-thread id | `.skip`; turns go to `PrivateTranscript` |
| Recall index, `session_search`, `summarize_conversation`, Spotlight, Siri on-screen activity, CarPlay list, Chat list, switcher | `.skip` (there is nothing to list) |
| KK timeline pass, LQ note, `BrainStore.distill` on leave | `.skip` |
| REMEMBER, REMEMBER_GLOBAL and DIARY tags | `.skip`; stripped from the reply as today, and the `[FORGET…]` tag still works (forgetting is never blocked) |
| Memory nudge, `MemoryLoopService.observeTurn`/`enrich`, `SkillEvolutionService.noteUserTurn`, gateway memory push | `.skip` |
| Memory-like tools (§4) | `.skip`, with a reply line |
| Prompt context: memory block, people, job notes, voice skills | `.keep` (decision 1) |
| Debug event log: transcript line | Becomes `Transcription: N characters` for **every** conversation (§6) |
| Turn traces: query and result text | `.skip` text; timings kept |
| Activity trail | `.titleOnly` |
| Photo turn to the Photos library | `.skip` (decision 3); an explicit "take a photo" is kept |
| Live Activity snippet | `.placeholder("Private conversation")` |
| Watch application context: `lastResponse`, the private thread in `recentThreads` | `.placeholder` / `.skip`; a reply to a watch request still returns |
| Share transcript, support report, `AgentDataExporter` | `.skip` (there is no thread to export) |
| OpenClaw session key | A throwaway key for the private conversation, dropped at its end (§5) |
| Hermes API `store` | `false` for a private turn (§5) |
| Server or on-device recognition | On-device when the locale supports it (decision 4) |

### 4 · Tools (`PrivateToolRule`)

Every native tool whose `ToolEffectClass` is `write` is classified as one of two kinds:
- **`.memoryLike`** writes something Avenkin learns or keeps on its own initiative: `remember_scene`,
  `my_memory` (correct only; forget still runs), `agent_diary`, `brain` (link, log_encounter,
  save_need), `social_context`, `object_memory`, `meeting_summary`, `team_learning`, voice skills,
  `edit_agent_docs`.
- **`.wearerDirected`** is something the wearer asked for by name: reminders, calendar, notes, timers,
  goals, tasks, geofences, save location, parking, messages.

A guard test fails on any `write` tool left unclassified, so a new tool has to choose. In a private
conversation the router refuses a `.memoryLike` call before authorization, with a model-facing
reason: *"This conversation is private: nothing is remembered. Offer a reminder or a note if the
wearer wants to keep something."* A `.wearerDirected` call runs as usual (decision 2). MCP, custom and
gateway tools are not classified; they run under LT's rules as today.

The system prompt for a private turn gains one line: *"This conversation is private. Don't use memory
tags. Nothing from it is kept."* The code enforces the rule whatever the model does; the line only
saves wasted tags.

### 5 · Bridges

- **OpenClaw.** A private conversation uses a session key made for it. The key is dropped, never
  rotated into, at `endPrivate`, so the gateway's context from earlier conversations stays as it was
  and the private turns don't join it. Memory push and memory query to the gateway are skipped.
- **Hermes.** The API path sends `"store": false` and keeps no `previous_response_id` beyond the private
  conversation.
- **ChatGPT Responses** already sends `"store": false`.
- **Other cloud providers** keep whatever their own terms keep. The explainer says so (§7).

### 6 · The debug log line, for everyone

`Transcription: \(text.prefix(80))` becomes `Transcription: \(text.count) characters`. This applies to
every conversation, not just private ones: the registry already says the file is not linked to a
person, and this makes that true. Any other `addDebugEvent` call that interpolates spoken or reply text
is found by a grep in P0 and changed the same way. `PrivacyLogTests` gains a check that no
`addDebugEvent` argument interpolates `text`, `transcript`, `query`, `response` or `reply`.

### 7 · Words on the phone, the lens and the watch

- **Badge.** The conversation page header shows a lock and **Private**, and tapping it offers **End**.
- **Lens.** The HUD shows *Private* for 3 s at the start (Display glasses only).
- **Spoken lines.** At the start: *"Private. I won't keep any of this."*, or *"Private. Go ahead."* when
  no question followed. At the end: *"Private conversation ended."* An end the wearer doesn't hear,
  such as a disconnect, says nothing.
- **First-time explainer**, shown once on the phone: *"Private conversations aren't saved, listed or
  remembered, and leave no notes. The AI service you use still receives what you say, as it does for
  every conversation."*
- **Settings.** The explainer also sits under Settings › Everyday › **Private conversations**, with an
  **Allow** switch (on by default). An organisation can lock that switch.

### 8 · Ends (`PrivateEndPolicy`, pure)

`(state, event) → .stay / .end(reason)`. The events that end it:
- the end phrase, and End on the badge or the watch;
- the glasses disconnecting;
- 30 minutes without a turn, checked at the next turn and by a timer;
- `startFresh`;
- opening another conversation;
- `conversationReset.requestReset`;
- a job starting;
- the org pin arriving;
- Live stopping, for a Live-private session;
- the app being quit.

The app going to the background doesn't end it: the wearer may be using the glasses with the phone
locked.

## Decisions for the owner (taken)

All six taken as recommended, 2026-11-14.

1. **Does a private conversation read memory?** ✅ *Taken as recommended:* yes. The memory block, people and job
   notes stay in the prompt. Private means nothing new is kept, and reading what is already known
   keeps the answers personal. Not taken: a clean slate with no memory in the prompt, which is
   closer to "incognito" but answers worse.
2. **Tools the wearer asks for by name.** ✅ *Taken as recommended:* they run, and what they make is kept where it
   normally lives (a reminder in Reminders), because the wearer asked for it. Not taken: refuse
   every `write` tool in a private conversation, which is simpler to explain but blocks "remind me at
   5".
3. **Photos taken to answer a question.** ✅ *Taken as recommended:* a photo turn ("what's this?") isn't saved to
   Photos. An explicit "take a photo" is, because that is what the wearer asked for. Not taken:
   save nothing to Photos while private, including an explicit photo.
4. **Recognition.** ✅ *Taken as recommended:* a private conversation's questions use on-device recognition where
   the locale supports it, and server recognition with a one-time line in the explainer where it
   doesn't. Not taken: leave recognition as it is, and say in the explainer that Apple's server
   recognition is used.
5. **Phrases in other languages.** ✅ *Taken as recommended:* English phrases first; the other 18 languages get the
   button and the watch from P1, and their phrases as each translation is reviewed. Not taken:
   ship all 19 languages' phrases at once, from machine translations.
6. **Organisation control.** ✅ *Taken as recommended:* a `SettingKey.privateConversationsAllowed` ceiling, allowed
   by default, so an organisation can switch private conversations off. Jobs already refuse private
   conversations whatever the setting. Not taken: no org key, because jobs are the only records an
   organisation owns.

## Phases

### P0 — the pure core (headless)

`PrivateConversationState`, `PrivateStartPhrase` (English, with the start and end corpus),
`PrivateEndPolicy`, `ConversationSink` + `PrivateConversationPolicy` (complete table),
`PrivateToolRule` (every `write` tool classified), and the debug-log line change from §6 for every
conversation.

Tests:
- `PrivateStartPhraseTests`: the corpus, a question after the phrase, a phrase alone, a mid-sentence
  "private" not matching, and the end phrases.
- `PrivateEndPolicyTests`: every event; background stays.
- `PrivateConversationPolicyTests`: every sink has a rule, and the table matches §3.
- `PrivateToolRuleGuardTests`: every registered `write` tool is classified; forget is never blocked.
- `PrivacyLogTests`: no `addDebugEvent` interpolates spoken or reply text.

#### As built (P0)

Built 2026-11-15, headless. The types live in `OpenGlasses/Sources/Services/PrivateConversation/`:
`PrivateConversationState` (with `PrivateEntry` and an in-memory `PrivateTranscript` whose
`replayMessages()` returns the same `(role, content)` pairs as `ConversationStore.replayMessages(for:)`),
`PrivateStartPhrase`, `PrivateEndPolicy`, `ConversationSink` + `PrivateConversationPolicy`, and
`PrivateToolRule`. Nothing calls them yet; that is P1.

Where it differs from the design above, or settles something the design left open:
- **Separators.** A full stop, a semicolon, an exclamation mark and a spaced dash count as well as a
  comma, a colon and "please", because speech recognition writes "Off the record. Is…". A question
  mark never counts, so "This is private?" doesn't start one. A hyphen may join a phrase's words
  ("off-the-record"); "privately-owned" doesn't match.
- **End phrases** also accept "end private conversation" and "stop private conversation". An end phrase
  may be followed by an ordinary question, which the match returns.
- **The wake phrase.** A wake-word turn reaches `handleTranscription` without the wake phrase (dictation
  starts after it), but a push-to-talk or Action Button turn carries whatever was said. The matcher
  takes the configured wake phrases from its caller and skips one, optionally after "hey" or "ok".
  Non-English locales match nothing until their phrases are reviewed.
- **Ends.** `PrivateEndEvent` has `turnStarting(quietFor:)` and `idleTimerFired(quietFor:)`, both
  measured against `JobThreadPolicy.conversationIdleGap`, and `liveStopped(sessionWasPrivate:)`, which
  ends only a Live-private session. With no private conversation open, nothing ends.
- **The sink roster** splits the table's rows into their writers and adds four the design names
  elsewhere: `gatewayMemoryQuery` (§5), `wearerDirectedTools` (§4, `.keep`), `promptAgentDocuments`
  (Agent Mode's documents, read like the memory block per decision 1) and `forgetTag` (`.keep`). The
  debug transcript line is `.titleOnly` (its length, for every conversation). The bridge and
  recognition rows are `.skip` of the stable OpenClaw key, the Hermes `store` flag and server
  recognition; P1 supplies the throwaway key and the on-device fallback rule. The placeholder line is
  localizable and is owed a catalog sync.
- **Tools.** Every native tool whose `ToolEffectClassifier.nativeClass` is `write` is classified (MCP,
  custom, skill-pack and gateway tools are not). Choices the design didn't name: `scan_badge` is
  memory-like (it saves the person to the brain); `meeting_summary` is refused unless the call passes
  `save: false`; `brain`'s `resolve_need` runs with forgetting; on a mixed memory-like tool an action
  the table doesn't know is refused. Every other write tool is wearer-directed, including the Field
  Assist job tools (a private conversation never starts during a job) and `new_topic`, which P1
  should treat as `startFresh`.
- **§6.** The grep found one `addDebugEvent` call carrying spoken or reply text, the transcript line,
  now `Transcription: N characters`. `PrivacyLogTests` scans every `addDebugEvent(` argument for it.

### P1 — wiring (headless, plus a UI test on the simulator)

- **Starting.** The matcher in `handleTranscription` ahead of `prepareThreadForTurn`, and
  `beginPrivate`/`endPrivate` on `AppState` with the refusals (job, org pin, Live part-way).
- **Turns.** A `PrivateTranscript` replay in `LLMService`. Every sink in §3 consults the policy, the
  router refuses memory-like tools, and the system-prompt line is added.
- **Bridges.** The OpenClaw throwaway key, Hermes `store: false`, and on-device recognition if decision
  4 is taken.
- **Phone and watch.** The badge, header and Chat-list menu items, the watch button and status, and
  the Live Activity placeholder.
- **Words.** The spoken lines, the explainer, the Settings switch, and the `SettingKey` with its locked
  control.

Tests:
- **`PrivateConversationTraceTests`** runs a Direct turn end to end on test stores (a private start
  by phrase, a follow-up, a REMEMBER tag in the reply, a `remember_scene` call, a reminder, then
  `endPrivate`). It asserts that `conversations.json`, semantic memory, the brain, the recall index,
  the diary, the debug log, turn traces and the LQ queue have no text from the conversation; that the
  activity trail has titles only; that the reminder exists; and that the stored conversation open
  before it is unchanged and still active.
- **`PrivateConversationEndTests`**: each end drops the transcript, and a later turn starts a normal
  conversation.
- **`PrivateLiveActivityTests`** and **`WatchPrivateContextTests`**: no reply text in either.
- **`OpenClawPrivateSessionTests`**: a throwaway key, the stable key untouched, no memory push.
- A UI test: start from the header menu, see the badge, end, and see nothing in the Chat list.

#### As built (P1a)

Built 2026-11-15, headless: everything in P1 except the phone and watch UI.

**The owner and the gate.** `PrivateConversationController` (an `ObservableObject`, beside the P0
types) holds the one `PrivateConversationState` and `PrivateTranscript`; `AppState` owns one as
`appState.privateConversation`, the way it owns `guidedJobFlow`. The controller keeps
`PrivateConversationGate` in step — a lock-guarded process-wide flag, in the style of `PolicyEnvelope`,
whose `rule(for:)` gives each sink its P0 rule while one is open and `.keep` otherwise. That is how the
services that can't see `AppState` ask. `AppState+PrivateConversation.swift` holds the only writers:
`beginPrivate(entry:) -> PrivateStartRefusal?`, `endPrivate(reason:)` and `notePrivateEvent(_:announce:)`.
- **Refusals** (`PrivateStartConditions`, pure): a job open, or the active thread a job's or a debrief's;
  the organisation's pin; the wearer's own switch off; Live running. Each `PrivateStartRefusal` has its
  spoken `reason`. The wearer's switch is a fourth refusal the design didn't name.
- **Settings.** `SettingKey.privateConversationsAllowed` (a ceiling pinned off, in `alwaysShown`) and
  `Config.privateConversationsAllowed`, on by default.
- **`PrivacyLog.privateConversation(.started/.refused/.ended)`**: the conversation category, the entry,
  refusal or end reason as a token, never the id.
- **A start** moves the model's context to the private transcript (`LLMService.beginPrivateHistory`,
  the stored conversation's context put aside), gives OpenClaw a throwaway key, drops any question
  held for the cloud while offline, and starts the quiet-gap timer. **An end** empties the transcript,
  restores the context (after a turn still running), drops the key, and clears `lastResponse` so the
  Live Activity and the watch never show the private reply once the placeholder lifts.

**Ends, at their sources.** The end phrase (`routePrivatePhrase`); a disconnect (`applyGlassesUse`, when
the glasses stop being in use); the 30-minute gap at the next turn and by timer; `requestNewChat`,
`requestResume` of a different thread and `startJob` through a new `GuidedJobFlow.Seams.privateEvent`;
`conversationReset.requestReset` (at its turn boundary, so the reset then acts on the stored
conversation); the org pin (`applyOrgPolicyChange`); Live stopping (`stopSession`, ending nothing until
P1b starts a Live-private session); app quit (`willTerminateNotification`). Spoken: "Private
conversation ended." unless the end is a disconnect, a quit, the timer or a reset (which says its own
line).

**Turns.** `routePrivatePhrase` runs in `handleTranscription` before the pre-LLM chain and
`prepareThreadForTurn`, and at the top of `sendTextMessage` (not for a held question replayed). A start
with a question says "Private. I won't keep any of this." alongside the answer (`turnAnnouncement`); a
start alone says "Private. Go ahead." and listens; a refusal says its reason. Every store write a turn
makes goes through `persistsConversation` (history on and not private), captured per turn as
`turnPersists` on the voice and typed paths, with the turn going to `notePrivateTurn` instead; the job
flow's persistence seam and `AskPersonaIntent` use it too. `timelineRequestThread()` is nil while
private. The stored conversation stays active and unchanged.

**Sinks.** Each consults the gate inside the writer, so every caller is covered: the memory tags
(stripped; REMEMBER, REMEMBER_GLOBAL and DIARY not saved; FORGET runs; a told-me request gets "This
conversation is private, so I won't remember that. Want a reminder instead?"), the nudge, gateway push
and query, `MemoryLoopService.observeTurn`/`enrich`, `SkillEvolutionService.noteUserTurn`,
`TurnTraceStore.append` (`TurnTrace.withoutText()`: no search text, manual passages or thread; timings
kept), `ActivityStore.append` (HIPAA's title-only rule), the Photos sink (`CaptureLibraryScope.$explicitPhoto`
marks the three "take a photo" paths), the Live Activity snippet and the watch's `lastResponse`
(placeholder; the context gains `isPrivate`). The `onThreadLeft` work needs no gate: a private turn opens,
leaves and ends no thread, and every end runs before the thread moves.

**Tools and prompt.** `NativeToolRouter` refuses a memory-like native call before authorization
(`PrivateToolRule.refusalReason`, a new `privateConversation` tool-gate log line). Direct mode's prompt
gains `SystemPromptBuilder.privateConversationLine`; Live prompts are untouched.

**Bridges.** `OpenClawBridge.effectiveSessionKey` is the throwaway key while private, for chat and
`tools.effective`. The Hermes API sends `store: false` with no `previous_response_id`, and the stored
chain is left as it was. Deviation: a private Hermes conversation's follow-ups don't carry its earlier
turns, as an unstored response can't be chained to.

**Recognition (decision 4).** `PrivateRecognitionPolicy`: `requiresOnDeviceRecognition` on Apple's
request where the locale supports it, and no cloud vendor. The turn that says "off the record" is
recognised before the conversation is private, so it uses the ordinary recogniser.

**Other deviations.** The `capture_photo` tool's still counts as a photo turn (not filed while private).
A scheduled task that runs while private has its memory tags skipped too. Typing in the active stored
conversation's page doesn't end a private conversation; opening a different one does.

**Tests.** `PrivateConversationTraceTests` (a whole private Direct conversation at the seams below
`AppState`: real stores in a temp directory, the router, the LLM context, the gateway key, the
surfaces), `PrivateConversationEndTests`, `OpenClawPrivateSessionTests`, Hermes request and client
tests, and `PrivateConversationSinkGuardTests`, which scrapes the sources for store writes outside the
helper, self-consulting writers that stop consulting, and writers of the gate or the state outside
their owners. The Live Activity and watch checks are in the trace test, on pure `snippet` and
`lastResponsePayload` helpers. Not run headless: `AppState` itself (the test host never configures
the glasses SDK), so `handleTranscription`'s routing, the spoken lines and the timer are covered by
the guard test and the device pass.

**P1b owes:** the badge and End, the header and Chat-list menu items (`beginPrivate(entry: .button)`,
showing `refusal.reason`), the watch button (`.watch`) and badge (`isPrivate` in the context), the Live
Activity placeholder's look, the first-time explainer and Settings › Everyday › Private conversations
with its locked control, the lens line, the UI test, the full suite, the Release build and the catalog
sync of P0's placeholder and P1a's eight new strings: the four refusal reasons, the three spoken lines
and the won't-remember line. Also:
`ChatThreadView.reloadHistory` replays the stored thread after a model or persona switch, so while
private it should replay `privateConversation.transcript`; the manual picker should not start a thread
while private.

#### As built (P1b)

Built 2026-11-15: the phone, watch and Settings surfaces, with headless tests and one UI test.

**The page is the private conversation.** `AppState` relays `privateConversation`'s changes as its
own, so every view that reads it redraws as one starts, takes a turn and ends.
`ConversationContinuity.PageContent` gains `.privateConversation`, chosen before the stored thread,
and the Voice tab's feed and the workspace's page draw `PrivateConversationMessages` (the in-memory
turns in the conversation's own bubbles, no edit or regenerate) in its place. The stored thread
stays active underneath and is drawn again, unchanged, at the end. The Chat tab's thread page
(`ChatThreadView`) is the private page while one is open and it is the active thread it was
opened on; the Chat list's private start opens a page of its own (`ChatThreadView.privateRoute`)
that closes when the conversation ends. On the private page what is typed goes private and the
stored thread is neither activated nor titled; making a stored thread live anywhere else (opening
it from the list, or typing, regenerating or editing on a page that isn't the private one) is
`otherConversationOpened`, so the private conversation ends first. `reloadHistory` replays the
private transcript while one is open. The manual selection strip is hidden and the picker refuses
to start or change a thread while private. Share transcript and the Siri on-screen activity are off
on the private page.

**Badge, menus, refusals.** `PrivateConversationBadge` (lock and **Private**; a tap offers **End**,
which goes through `notePrivateEvent(.endButton)` so the end is said) takes the header's title
place and the thread page's title. The header's new-conversation button and the Chat list's New
chat are menus with a primary action: a tap starts a new conversation as before, and held they
offer **Start a private conversation** (also a named VoiceOver action). Both, and the thread page's
Chat options menu, call `startPrivateFromButton()`: `beginPrivate(entry: .button)` with a refusal
posted to `NoticeCenter` like the app's other short notices.

**Watch.** `WatchPrivateWire` (Foundation only, in `Shared/`, compiled into the watch) is the
`privateConversation` command with a start or end action, the phone's reply (`isPrivate`, and the
refusal under `error`), the `isPrivate` context key, and the wrist's reply rule. The phone answers
through `AppState.handleWatchPrivateRequest` (`beginPrivate(entry: .watch)` or `.endOnWatch`) and
pushes its status whenever the private state changes. The watch's main screen has **Private**, or
while one is open the lock, **Private** and **End**; its idle summary shows no reply while private,
only a reply to a request made on the watch (held apart as `privateReply` and dropped at the end,
when the summary takes the phone's emptied line, so no private answer lingers on the wrist).

**Live Activity.** The extension draws `lastResponseSnippet` and no other reply text, and the
content state is filled only from `LiveActivityManager.snippet` or left empty; a start and an end
now refresh it at once.

**Lens.** `glassesDisplay.flash("Private", duration: 3)` at every start; the HUD's own gate drops it
without Display glasses.

**Words.** The §7 explainer is shown once per phone (`PrivateConversationExplainer.takeFirstShowing`,
an alert at the root), with "For this language, Apple's speech recognition is used to hear what you
say." added when the speech language can't be recognised on the phone. Settings › Everyday ends with
a **Private conversations** section: the explainer as its footer and an **Allow** switch bound to
`Config.privateConversationsAllowed`, drawn read-only with the organisation named when its profile
pins it (`ManagedSettingNote`). Not on the one-group page Devices & Privacy opens.

**Not done.** Starting a Live session private (the plan's "a Live session must be started private")
has no entry yet, so `liveStopped(sessionWasPrivate:)` still ends nothing; the watch shows its own
strings, owed the watch catalog's sync.

**Tests.** `WatchPrivateContextTests` (the wire, the reply, no reply text in the context or on the
wrist while private, a watch request's reply still shown), `PrivateLiveActivityTests` (the snippet,
the content state's only writers, the extension reading nothing but the snippet),
`PrivateConversationExplainerTests` (the sentence, once per phone, the recognition line, no plan
letters, the page content, the transcript gone at the end), and the UI test
`PrivateConversationUITests` (start from the header menu, the badge, End, nothing new in History).

**New English strings for the catalog sync (P0–P1b).** P0: "Private conversation". P1a: the four
refusal reasons, "Private. I won't keep any of this.", "Private. Go ahead.", "Private conversation
ended.", and "This conversation is private, so I won't remember that. Want a reminder instead?".
P1b: "Private", "Start a private conversation", "End", "Private conversation. Nothing of it is kept.",
"Double-tap to end it.", "Manuals can't be chosen in a private conversation. End it first.", the
explainer sentence, the recognition line, "Private conversations", "Allow", "Allow private
conversations", and on the watch "Private", "End", "Private
conversation. Nothing of it is kept.", "End private conversation" and "Start a private conversation".
Also the organisation ceiling's "Private conversations are off" (P1a), now `String(localized:)`
since the service strings were localized on main.

**Gate (2026-11-15, rebased on main at build 691).** P0–P1b compiled clean, with no warnings in
any file the plan touched. Focused classes (every `Private*`, `PrivacyLogTests`, the Watch*,
SettingsVisibility, `ConversationContinuityTests` and the classes covering the views P1b changed):
580 tests, 0 failures. `PrivateConversationUITests` passes; the confirmation dialog's End reaches
the accessibility tree twice, nested, so the test takes the first, and the class is now in the
`conversation-setup` audit group. The watch target builds. Full unit suite on the simulator: 17,212
tests, 16 skipped, 0 failures. Release: a simulator Release build succeeded (GiPhone wasn't
reachable). Privacy-logging check, the gitleaks range scan, the three contract tests and the
security-regression classes (run inside the full suite) all pass.

### P2 — device pass (owed)

On GiPhone with the glasses:
- the phrase start in a quiet and a noisy room;
- a follow-up while private, then a disconnect ending it;
- the watch button;
- the lens line on Display glasses;
- a private Live session;
- the Photos library after a photo turn;
- the Developer panel log after a private turn.

## Risks

- **The wearer thinks Private means the AI provider doesn't see it.** The explainer and the Settings
  copy say otherwise, in plain words, and the first private conversation shows it once.
- **The model writes a memory tag anyway.** The code skips it whatever the prompt says; the prompt line
  only saves tokens.
- **A new memory writer is added later and forgets the policy.** The guard tests (§3, §4) fail on an
  unclassified writer or tool.
- **Phrase false positives.** A start-of-utterance rule plus a required separator; the corpus pins the
  known near-misses.
- **A crash while private.** The messages are only in memory, so nothing survives. The debug log no
  longer carries text (§6).
- **Instant Replay and ambient captions keep running.** They are separate features with their own
  switches, and Private doesn't change them (out of scope). The explainer says "conversation", not
  "everything".

## Out of scope

- Instant Replay and ambient caption sessions. Both keep their own switches.
- Siri and Shortcuts asks (`AskPersonaIntent`), which are their own short conversations.
- Provider-side retention terms.
- Screenshots and screen recording. LT §1 covers the camera preview only.
- A private mode for a whole day, or a schedule.
- Hiding that a private conversation happened. Usage counts tokens without content, as today.
