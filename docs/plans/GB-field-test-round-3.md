# Plan GB — Field Test Round 3: Job Record Fidelity, Manual Pages, Reasoning and Cost

**Status:** ✅ Core shipped 2026-09-30 — P0–P5 built in one PR (branch `feat/gb-field-test-round3`;
Stream A = P0 job/report + P1–P3, Stream B = P0 reasoning/usage + P5 + P4, merged). Root causes
verified against code on `main` @ `641bb8ca`; the six decisions below were confirmed by the owner
on 2026-09-30. **Device checks owed:** the page rules against the device sentence embedder (the
simulator's word embedder cannot see the auto-open failure); the billable-clock checkpoint on a real
kill; the report after a voice close; the synthesizer wedge trigger and the recording writer's
underlying error (both unreproduced); a real reasoning tool turn on the API; glasses cold-start time
for `record_clip`'s stream claim. **Deferred:** the automatic unit split on first identification
(`next_unit` and out-of-vault recording cover the tester's case) → Plan
[GD](GD-field-test-round-3-closeout.md) (ask, not guess), shipped 2026-09-30; a "shown automatically" section in
the PDF (JSON only); a field-mode tool profile; per-job cost on the Job tab (the usage store now
carries the job id) → Plan [GD](GD-field-test-round-3-closeout.md), shipped 2026-09-30; OpenAI API reasoning with tools via `/v1/responses`.
**Follow-up 2026-11-30** (build 802, branch `fix/b802-small-gaps`): a spoken result with no number
takes no photo and opens no page (P1), and a repeated task close no longer closes a different task
(P3). Built headless. Both need a voice check on a phone, listed in
[Consolidated Partials §B](consolidated-partials.md).
**Follow-up 2026-12-01:** a single `done` or `abandon` no longer
picks a task on a guess (P3, "The right task"). Checked with the real tool and a stand-in session
service; phone checks owed, listed there.
**Follow-up 2026-12-02:** a correction changes the reading it names, or nothing (P3, "Which reading a
correction changes"). Built headless; a voice check on a phone is owed, listed there.
**Trigger:** The field tester ran build 2026.9 (421) with the Lennox SLP99 vault on two test jobs,
1010 and 1011, using OpenAI models over the OpenAI API (job 1010's record names `gpt-5.6-sol`, job
1011's names `gpt-5.5`). He sent both jobs' JSON and PDF, a diagnostics export covering both, 14
screenshots and an API bill. His summary: *the core diagnostic interaction is usable, but equipment
identity, pending verification, photo selection, and corrected results need to carry reliably into
the saved job and report.* He also asked us to confirm that the next build applies the correct
reasoning-effort setting for the selected model and API, including when function calling is used,
and where he can see or change the effective setting. He wants reasoning set **per model**, saved
and reused across jobs, not per job. On cost his priorities are usage tracking, spending caps and
reliable answers. His bill for about 2 h 20 min: **121 requests, $13.38 (about $5.73/h), 97% of it
input, about 30.7k input tokens per request, 33% cached.**

Paths are under `OpenGlasses/Sources/` unless noted. Line numbers are `main` @ `641bb8ca`.

## Outcome

A technician who works a job with two furnaces, corrects a model number and a reading, opens two
manual pages on purpose, excludes a blurry photo and closes the job by voice gets a saved record
and a report that say what happened:

- both units, under the model numbers he said (with the vault section each matched, if any);
- the corrected reading, shown as a correction, not as two finished tasks;
- only the pages he opened, marked verified only when he confirmed them;
- only the photos he kept;
- a fault that needs a heat-cycle retest left open as "Verify: …", not reported as resolved;
- the full conversation, both sides, without the app's own kickoff instruction;
- the time he actually worked, even when the app died mid-job;
- what the job cost in model usage.

The model editor shows the reasoning setting each saved model will actually use, with and without
tools, and why. Spend caps warn before a budget runs out and ask before going over it.

## Evidence (what the saved records show)

| Defect | Where it shows |
|---|---|
| Pages recorded as verified that nobody opened | Job 1011 `job_evidence.citationsOpened: []` (0 opened) while the report lists 6 pages as verified. Every one was logged by the sheet opening itself. |
| Count and list disagree | Job 1011 PDF: "Against the job itself: 1 photo, **5** pages verified", then a list of **6** pages (task-level page 30 is counted in the list but not the number). |
| Wrong pages popped up | Screenshots `01_1010_Wrong_Page_*`, `01_1011_Wrong_Page_*`: venting and CO₂ tables opened after spoken readings such as "0.28" and "135 not 140". |
| First furnace never recorded | Job 1011 transcript: the first unit (`SLP99UH070XB36B`, not in the vault) appears nowhere in `equipment`, `identity_fields: []`. |
| Stated model replaced by the vault's spelling | Job 1011 `equipment.model = SLP99UH090XV48CK`, `source: "spoken"`, though the technician said `…48C`. `recognised_at 22:42:28Z` is the time of the correction, not of first identification. |
| Two units, one scope | Job 1011: all five tasks under one equipment; no unit grouping in JSON or PDF, although the Job tab says work is kept apart per machine. |
| Readings not recorded | `job_evidence.readings: []` in **both** jobs. The 140 °F reading and its correction to 135 °F were saved as two `done` tasks. |
| "Resolved" before the retest | Job 1011 `outcome: resolved`, `procedures_run[0].outcome: resolved` after 4 steps; the vault's terminal step says to run a full heat cycle only after the retest passes. The tester's screenshot `07_1011_Verification_Not_Tracked`. |
| Photo excluded, still sent | Screenshot `05_1011_Photo_Still_Selected`; job 1011 `media` still carries the photo. |
| Transcript one-sided, kickoff as technician | Job 1011 `transcript[0]` is the app's own prompt ("A Field Assist session has just been started… do not call field_session start…") attributed to the technician; no assistant lines; `citations: []`. |
| Time lost after the app died | Screenshots `04_1011_Timer_Before/After`: about 20 minutes dropped on relaunch; final `billable_seconds 4157.95`. |
| Report could not be sent after close | Diagnostics 18:21:02 `field_session end`, 18:21:04 `deliver_report`, 18:21:10 "No active Field Assist session…". |
| Double full stops | Job 1011 PDF: "airflow.. Note:", "range.. Cited". |
| Assistant went silent | Diagnostics, earlier run: 5 `tts speaking engine=system`, 0 finished or cancelled; a held utterance stale-dropped 17:11:16 → 17:12:12. After relaunch 9 of 9 finished. |
| Clip refused, video not saved | Screenshots `06_1011_Camera_Stream_Error`, `06_1011_Video_Save_Error`; no `frameReceived` after the relaunch. |
| HTTP 400 on a reasoning model | Screenshot `API_GPT6_HTTP400`: "Function tools with reasoning_effort are not supported for gpt-6-sol in /v1/chat/completions… use /v1/responses or set reasoning_effort to 'none'", shown under an **AI-generated** badge. |
| Cost | Diagnostics: every request `detail=withImage`, bodies of about 1 MB, message count growing 39 → 159 across both jobs. |

## Verified starting point (main @ 641bb8ca)

### Manual pages
- **Auto-open is not a model decision.** Every utterance runs retrieval (`Services/LLMService.swift:596`
  → `FieldSessionService.promptContext(turn:)`). `FieldSessionService.bestFigure` (`FieldSessionService.swift:1162-1165`)
  picks the first diagram, **or any captioned passage** ("Table 35"), and `stageFigure` (`:1169`) stages
  it. `App/OpenGlassesApp.swift:2620-2624` subscribes to `$stagedFigure` and presents it on the phone.
  `LLMService.swift:815-827` also sends that page as the turn's image when there is no camera frame.
- **Numbers become page matches.** `CodeTokenizer.candidateTokens` (`Services/Vault/CodeTokenizer.swift:10-23`)
  splits on every non-alphanumeric, so "0.28" becomes "28"; `isCodeLike` (`:27-29`) treats any 2+
  character token with a digit as a code. An exact token hit ranks first (`VaultRetriever.swift:214-216`)
  and always counts as evidence (`:412`). Checked against the manuals: "135 not 140" matched Install
  p64 (CO₂ table, input size 135); "0.28" matched Install p17 Table 8; "0.35" matched the "TABLE 35"
  caption on p64. On device (`nl-sentence.en`) `RetrievalEvidencePolicy.default` (`VaultRetriever.swift:399`)
  applies its lexical check only for `nl-word`, so only the 0.30 floor applies. Simulators run
  `nl-word`, which is why tests miss this.
- **"Correct the job number to 1011" is not recognised as job bookkeeping.** `ManualTurnScope.isJobManagement`
  has no "correct" verb and no "to" qualifier, so the turn retrieves pages.
- **Opening a page is logged as verifying it.** `ManualFigureSheet.swift:43` runs `.task { await controller.open() }`;
  `ManualPageSheet` `open()` (`:268-274`) and `openOriginal()` (`:283-289`) call `recordVerification()`
  (`:310-314`) → `logPageVerified`. Only chip taps (`OpenGlassesApp.swift:3856`) and `manual_figure`
  (`ManualFigureTool.swift:123`) log `citationOpened`. Labels differ ("page 65, Figure 65" vs "page 65",
  `FieldSessionService.swift:1362`). This contradicts EK §5, whose verification is the technician's
  check, not the sheet's appearance.
- **Count vs list.** `WorkRecord.swift:270-271` counts job-level evidence only; `:277-280` lists the
  deduplicated union of job and task evidence (`:220`).
- **Per-task evidence is empty in practice.** `attachEvidence` (`FieldSessionService.swift:692`) attaches
  to the in-progress task, else the job (EM §2). Procedures started by `procedure_runner` create no
  task, technician tasks lived 3–5 s, and retrieval runs before the task tool call.

### Equipment identity
- Only `equipment_lookup` records equipment (`EquipmentLookupTool.swift:147`). Zero vault matches
  return `(nil, nil)` and record nothing (`:128-131`). `EquipmentScopeCheck` (`EquipmentIdentity.swift:125-129`,
  via `FieldSessionService.swift:991-995`) then injects "not one of them", and `set_equipment` refuses
  too (`:169-171`). `recordIdentityField` (`FieldSessionService.swift:471`) still has no production
  caller (EM's 2026-09-25 finding), so `identity_fields` is always empty.
- The identity token is the **vault heading's** name, not what was said (`EquipmentLookupTool.swift:138,175`,
  `JobChangeDetector.swift:61`, `FieldSessionService.swift:138`). That contradicts EL §2 ("modelToken,
  as matched"). A correction through `set_equipment` substring-matches back to the same heading
  (`VaultModelIndex.swift:172-178`) and rewrites it with a fresh timestamp (`FieldSessionService.swift:243-262`).
- `visitedUnits` (`FieldSession.swift:46`) and `taskEquipmentScopes` (`:83`) exist, but `setEquipment`
  re-scopes only when a previous identity exists (`FieldSessionService.swift:245`), so every job-1011
  task landed in the "initial" scope. `WorkRecord` has no units (`WorkRecord.swift:34,109-112,256-261,310-320`);
  neither does the exporter (`SessionExporter.swift:619`, PDF `:333-339`). `App/Views/Job/ActiveJobView.swift:230`
  states "Work is kept apart per machine in the record", which the export does not do.

### Job record
- **Timer.** `lastResumeAt` is in memory only (`FieldSessionService.swift:30`); billable seconds are
  written only on pause or end (`:150`, `:185`, `accumulateBillableTime` `:2027-2032`). On relaunch
  `restoreInProgressSessionIfAny` (`:1974-1995`) calls `pauseSession()` (`:1991`) with `lastResumeAt`
  nil, so it adds nothing and sets `pausedAt = now`. `field_session status` reports wall-clock time,
  not billable time (`FieldSessionTool.swift:335`).
- **Photo exclusion.** The thumbnail is display-only (`JobEvidenceViews.swift:307-333`) and
  `JobPhotosSection.selection` is a `let` (`:204`). The setter `liveSelection` → `applyEvidenceSelection`
  (`JobTab.swift:256-259`, `JobTabModel.swift:521-524`) exists but is never wired, because
  `ActiveJobView.swift:58` passes the wrapped value. The exporter honours a selection only once it is
  reviewed (`SessionExporter.swift:206,375-397`; `WorkRecord.swift:182`), and voice close skips review.
- **Premature "resolved".** `ProcedureRunner.advance` completes on *entering* a terminal step
  (`ProcedureRunner.swift:95`); `ProcedureRunnerTool.swift:93-94` returns "Procedure complete. Outcome:
  resolved." The terminal step's instruction is never shown. `WorkTask` has no verification concept
  and `closeTask` (`FieldSessionService.swift:651-676`) is unconditional.
- **Transcript.** `logAssistantMessage` (`FieldSessionService.swift:1425`) is called only by the
  health-safety advisor, so the transcript is technician-only and `citations` (derived from assistant
  turns, `SessionExporter.swift:145-150`) is empty. The Field Assist quick action's prompt
  (`QuickAction.swift:90`) goes through `llmService.sendMessage` (`OpenGlassesApp.swift:4159-4163`),
  is logged as a user message and exported as the technician's line (`SessionExporter.swift:135-137`).
- **Readings.** The only writer is `logCaptureRecord` (`FieldSessionService.swift:1431-1441`); there
  is no spoken-reading path.
- **Double full stops.** `WorkRecord.line` joins with `". "` (`WorkRecord.swift:378`); `terminated`
  guards only the last piece, so a punctuated inner piece prints "..".
- **Close then send.** `deliver_report` needs an active session (`DeliverReportTool.swift:74-75`,
  `workRecord()` `FieldSessionService.swift:765`), although `reportDelivery(for:canSendAttachments:sessionId:)`
  (`:816-827`) already renders an ended one. Voice close (`FieldSessionTool.swift:320`) calls
  `GuidedJobFlow.closeJob` directly, bypassing `JobTabModel.closeJob` (`JobTabModel.swift:492-506`),
  whose comment says every close route comes through it: sign-off policy, evidence selection and the
  record snapshot are skipped.

### Voice and video
- **Silent assistant.** One `AVSpeechSynthesizer` (`TextToSpeechService.swift:17`, a `let`, never
  rebuilt). `speakWithiOS` awaits a continuation (`:915`) that only `didFinish`/`didCancel` resume
  (`:996`, `:1010`); there is no watchdog and nothing handles `mediaServicesWereResetNotification`.
  The turn runner awaits speech before finishing (`OpenGlassesApp.swift:5702`), so the next utterance
  is held (`:3008`) and later stale-dropped (`:1351-1354`). The FE P4 `SpeechDeliveryLedger` has no
  "never started" outcome.
- **Clip refusal.** `record_clip` gates on `readinessNow.hasFreshVisualEvidence`
  (`JobClipRecorder.swift:192-200`, `OpenGlassesApp.swift:1064-1066`) and refuses; the preview,
  `video_recording` and `toggleRecording` (`OpenGlassesApp.swift:4410`) all start the stream on demand.
  After the relaunch the glasses stream was never resumed.
- **Recording save.** The writer's `startWriting()` result is ignored (`VideoRecordingService.swift:274`)
  and frames are appended from `.receive(on: DispatchQueue.global(qos: .userInitiated))` (`:306`),
  which is concurrent. The failure path (`:412`, likely `AVError` −11800) still has `RecordingFiler`
  move the broken file (`RecordingFiler.swift:106,:434`) and offer it to Photos (`:554`), with copy
  that says nothing was lost. Recordings live in `Documents/Recordings`, which the Files app cannot
  see (`RecordingFiler.swift:142-144`); `RecordingsView` lists audio only. `pendingShareItem`
  (`OpenGlassesApp.swift:4402`) presents on `VoiceTab` (`VoiceTab.swift:132`) while the record button
  is inside `LivePreviewView`'s full-screen cover (`:121`). The error is shown under an
  "AI-generated" badge (`TranscriptOverlay.swift:306`). `WebRTCStreamingService.swift:81` has the same
  concurrent-append pattern.
- The diagnostics buffer spent 222 of 500 slots on `frameReceived`.

### Reasoning and cost
- **Reasoning is never sent to OpenAI.** Chat Completions (`LLMService.swift:77`, body `:2067-2104`)
  sends nothing except `applyQwenReasoning` (`:3798-3804`) for Groq/Qwen. Tools are always attached
  (`:2081-2089`), so the model's server default applies, and on `gpt-6-sol` that default is rejected
  with tools (the 400). A 400 is terminal in the fallback cascade (`ModelFallbackChain.swift:111`).
  The ChatGPT subscription path (`LLM/ResponsesTranslator.swift`) sends none either; Anthropic
  (`:1791-1814`) sends no thinking; Gemini REST uses 512 on tool turns (`GeminiBudgetPolicy.swift:52-70`,
  CO Item 2); Gemini Live uses 0; side calls (`:1255-1610`) send nothing. Tool turns cap output at
  1024 via `max_completion_tokens` (`:2069`, `:3811-3814`); reasoning tokens count against it.
  `ModelConfig` (`Models/ModelConfig.swift:4-18`) has no reasoning field.
- **Cost drivers.** About 10k tokens of tool schemas per request, every tool sent
  (`Models/ToolCallModels.swift:140-149,198`), and the same descriptions again in the system prompt
  (`SystemPromptBuilder.toolLines`, `LLMService.swift:473`, about 8k at `:754`). The vault core is
  bounded (24k bytes) only for ChatGPT (`FieldSessionService.swift:958`, `VaultPromptBuilder.swift:51`).
  API history is never budgeted: FM's `RequestContextBudget` applies to ChatGPT only (`:735`, `:2321`),
  legacy compaction starts at an 80k estimate (`:302`, `:1102`), and `HistoryHygiene.estimatedTokens`
  (`LLM/HistoryHygiene.swift:131-150`) counts an OpenAI `image_url` block at the default of 1 token.
  One old image (about 880 KB base64 at the 2576 px `.full` size, `Config.swift:2864`) is resent on
  every request and every tool round-trip (`pruneImages(keepLast: 1)`, `LLMService.swift:862`, `:2064`).
- **Cache hit rate 33%.** Volatile content sits in the middle of the system prompt (image block `:544`,
  memory, date and time to the minute `:565`/`:3096`, location, voice skills, manual passages); tool
  order follows dictionary iteration; `JSONSerialization` runs without `.sortedKeys`; no
  `prompt_cache_key`. Anthropic's breakpoint covers a timestamped system block (`:1794-1798`).
- **Usage tracking (AU).** No gpt-5.x or gpt-6 rows in `Services/Usage/ModelPricing.swift:28-61`.
  OpenAI's `prompt_tokens` already includes cached tokens, but `UsageTracker.swift:91-99` records the
  cached count separately and `ModelPricing.cost` (`:104-111`) prices it again, so cost is overstated
  by 10% of cached tokens (Gemini too). The ChatGPT path ignores `cached_tokens`. `UsageRecord.sessionId`
  is the tracker's own app-session id (`UsageTracker.swift:18,30`), not the field session, so no cost
  can be attributed to a job. There is no spend cap anywhere.
- **HIPAA.** `nativeToolDeclarations` (`ToolCallModels.swift:140-149`) filters only `Config.isToolEnabled`;
  the HIPAA filter lives in the registry (`NativeToolRegistry.swift:330-331,341-345`), so HIPAA-disabled
  tools are *declared* to the model although `tool(named:)` still refuses to execute them.

## Decisions (decided 2026-09-30)

1. **Evidence attribution: a procedure opens its task (option a).** Starting a procedure opens, or
   attaches to, a task scoped to the current unit, so evidence has a home when it is gathered.
   Retroactive inheritance (option b: a task added and closed in the same turn inherits job-level
   evidence since the previous task ended) is rejected: it guesses, and it could attach exactly the
   unrelated auto-shown pages the tester complained about. Evidence gathered outside any task stays
   job-level. This supersedes EM §2's "in-progress task, else job" only in that procedures now
   create the task.
2. **"Verified" requires an explicit technician confirmation** on a page the technician opened: a
   tap on **Checked against manual**, or a spoken confirmation classified deterministically. No
   dwell-time inference. Three recorded states: **shown** (automatic; never in the verified list, and
   listed separately as "shown automatically" or omitted), **opened** (the technician asked), and
   **verified** (confirmed). Readings and tasks cite verified pages only.
3. **Reasoning is set per saved model.** The default is Automatic, which on Chat Completions with
   tools resolves to `none`. The effective value and its reason are always visible.
4. **Recordings are reachable in the app** (a video list in Recordings), not by exposing Documents to
   the Files app, which would also expose transcripts.
5. **At 100% of a spend cap the app warns and asks** for a spoken or tapped confirmation to continue.
   It does not silently drop to a cheaper model, because an unannounced model change undermines
   "reliable answers". Falling back to a cheaper tier is an opt-in setting.
6. **The vault core is sent whole on API providers (decided 2026-09-30, revising P5 below).** The
   P5 draft capped the vault at 24k bytes on every provider; on the Lennox vault that silently
   dropped `service_values.md`, the file the pressure and temperature checks depend on. The bound
   on API providers is now the validator's own core budget (`VaultValidator.coreBudgetCharacters`,
   32k), so any vault that validates is sent in full and the ceiling is enforced once, at
   validation time, where the author sees it. On ChatGPT the bound follows the request context FM
   resolves for the model: a recognised model (272k) sends the whole validated core too, and only
   the conservative 32k-context fallback (an unrecognised model or endpoint) keeps FM's 24k — so a
   vault that validates is sent whole on both routes. The cost argument was weak: after the
   stable-prefix change the vault text sits in the cached head, so the ~1.3k extra tokens on this
   vault are paid at the cached rate. If vaults outgrow 32k, the lever is retrieval (send
   passages), not a smaller cap. (The field tester is on the API route — `provider=openai` on
   every logged request, and a per-token bill.)

## Scope and invariants

- **Deterministic, headless-testable core first.** Every rule below is a pure type with table tests;
  views, services and tools call it. The live, device and provider edges are named per phase and
  deferred to the device pass.
- **Codable back-compat.** Every persisted-type change is optional and decoded with
  `decodeIfPresent`. A legacy session, work record, model config or usage row decodes unchanged, and
  a legacy record renders byte-identically wherever an earlier plan requires it: FO's single-unit
  report (a job with at most one unit prints exactly as today), and the customer sign-off digest
  (`CustomerSummary.lines`, `CustomerSignOff.swift:159-200`, is an allow-list of done-task titles,
  parts and time; a signed record keeps its frozen `summaryLines`, and nothing in this plan adds to
  that allow-list).
- **Speech stays the technician's report (FM).** A spoken reading or correction is recorded as
  reported, never as observed or verified.
- **Nothing here puts cost, reasoning or internal evidence on the customer's page.** The per-job cost
  appears on the Job tab and in the internal JSON only.

Prior-plan invariants each phase must respect:

| Plan | Invariant | Phases |
|---|---|---|
| EJ / FQ | Retrieval ranking, query variants and the passage budget are unchanged. GB decides what is *presented* and *recorded*, not what ranks. `ManualTurnScope` keeps bare numbers in retrieval. | P1 |
| EK | Diagrams still reach the model as pictures (§4); a turn with nothing staged clears the previous figure (P2); every citation stays a door to its page (§5). | P1 |
| EL | Equipment identity stays session-scoped; the vault match is evidence about the stated model, not a replacement for it. | P2 |
| EM | Declines and deferrals are kept; parts keep their verified flag and page. §2's attachment rule changes only as Decision 1 says. | P1, P3 |
| FO | A paused job is still the job; the job clock keeps minute grain; close, check and send are one movement; the single-unit report is byte-identical; the sign-off digest is untouched. | P0, P2, P3 |
| FM | Corrections reach durable state; compaction never removes saved messages or ends a job; the ChatGPT budget stays as shipped. | P0, P3, P5 |
| FW | Live modes (Gemini Live, OpenAI Realtime) keep nothing unless FW's setting says so; P0's assistant-line logging is Direct mode only. | P0 |
| FD | Camera gates read `readinessNow`; the cold-start window is FD's; the stream intent is deliberately not persisted across launches (FD, CV). | P4 |
| FE P4 | The speech ledger's first terminal outcome wins; a rebuilt synthesizer cannot record a second outcome for the same utterance. | P4 |
| AS (audio-session lease) | Rebuilding the synthesizer does not acquire or hold the lease. | P4 |
| AU | Usage stays local-only; an unpriced model records tokens with `costUSD == nil`. | P0, P5 |
| CO Item 2 | A thinking or reasoning budget always comes with an output cap that leaves room for the answer. Gemini REST tool turns keep a bounded budget; Gemini Live stays at 0. | P0 |
| CO / CP | Every camera still, clip and frame that leaves the device passes the privacy chokepoint; `record_clip` claiming the stream keeps it a rostered `OutboundFrameConsumer` on the relay. | P4, P5 |
| FV | Turn traces stay content-free; the effective reasoning setting is a token, not text. | P0 |

## Phases (all six ship in one PR, decided 2026-09-30)

### P0 — Next-build quick fixes (small, low risk)

**Reasoning effort, per model.**
- `ModelConfig.reasoningEffort: String?` (optional, so older configs decode as nil = **Automatic**).
- Pure `ReasoningPolicy.resolve(provider:model:route:toolsAttached:requested:) -> Resolution`, where
  `Resolution` is `{ wireFragment, effective, reason }`:
  - **OpenAI Chat Completions, reasoning family, tools attached** → clamp to `none`, reason "Chat
    Completions does not accept function tools with reasoning for this model". This fixes the
    `gpt-6-sol` 400. Automatic resolves here to `none` too.
  - Chat Completions, no tools → the requested value; Automatic sends nothing (provider default).
  - Responses routes (the ChatGPT subscription path) → `reasoning.effort`.
  - Gemini REST → `thinkingBudget` mapped from the effort, never unbounded (CO Item 2); Gemini Live
    stays 0.
  - Anthropic → "not supported yet", nothing sent.
  - Custom, OpenRouter, Mistral, xAI → only an explicit value is sent; Automatic sends nothing.
  - A 400 in the known shape (function tools with reasoning) is classified by a pure
    `ReasoningRejectionClassifier`, and the turn retries **once** with `none`, logged, so a model
    missing from the policy table does not dead-end in the terminal cascade
    (`ModelFallbackChain.swift:111`).
- When `effective > none`, raise the tool-turn output cap (`max_completion_tokens`, `LLMService.swift:2069`,
  `:3811`) to at least 4096. Otherwise reasoning consumes the 1024 and the completion is empty.
- **Where to see and change it:** Settings → Models → edit a model → **Reasoning** (a picker in
  `ModelEditorView`/`ModelFormView`), with two read-only lines under it: "Effective with tools: none
  — Chat Completions doesn't allow reasoning with tools for this model" and "Effective without
  tools: medium". The editor notes that reasoning tokens are billed as output. Each turn notes its
  effective value in `TurnRecorder` (visible in Turn details), in the FV trace, and as a `PrivacyLog`
  token.

**Record and report.**
- `deliver_report` after close: pure `ReportTargetResolver.resolve(active:recentEnded:threadId:now:)`
  returns `.active`, `.ended(sessionId)` (the job ended in this thread within N minutes and has not
  been sent), or `.refuse(reason)`. `DeliverReportTool` hands the ended session to the existing
  `reportDelivery(for:canSendAttachments:sessionId:)`. It never reopens a job.
- The app's kickoff prompt is sent as `sendMessage(origin: .appInstruction)`, logged as an app event
  and kept out of the transcript. Pure `TranscriptOriginClassifier` exact-matches the known app
  prompts so already-saved records export without them. The sign-off digest is unaffected because
  the transcript is not in `CustomerSummary`.
- Assistant replies are logged to the field session at the Direct-mode turn sites
  (`LLMService.swift:731`, `:2316`), with `Source:` lines as citations, so the transcript has both
  sides and `citations` is populated. Live modes are FW's.
- Pure `EvidenceRollup`: one deduplicated set feeds both the count and the list (`WorkRecord.swift:270-280`).
  Test with job 1011's data (5 vs 6).
- `WorkRecord.line`: terminate each piece before joining (`:378`), so "airflow.. Note:" becomes
  "airflow. Note:".

**Usage and safety.**
- Price rows for the gpt-5.x and gpt-6 families in `ModelPricing.defaults`, verified against the
  provider's published prices at implementation time.
- Fix cached-token double counting: for OpenAI-shaped and Gemini usage, uncached input =
  `prompt_tokens − cached_tokens`; parse `cached_tokens` on the ChatGPT path as well.
- `nativeToolDeclarations` applies the registry's HIPAA filter, so a disabled tool is not declared.

Tests: the policy table for every provider and route, with and without tools, including the clamp,
Automatic and the output-cap rule; the 400 classifier plus the single retry; `ReportTargetResolver`
(active, ended recently in the same thread, ended long ago, already sent, other thread);
origin-tagged kickoff absent from a fresh and a legacy export; assistant lines present;
`EvidenceRollup` against 1011; the join; cost for a 1,000-token prompt with 400 cached equals
600 × rate + 400 × rate × 0.1; the HIPAA declaration list. Device edge: one tool turn per saved
OpenAI model on the API, confirming no 400 and a non-empty completion.

### P1 — Manual pages

- Pure `FigureAutoOpenPolicy.decide(turnKind:passageKind:tokenHits:) -> .present | .attachToModelOnly | .none`:
  - Only question and show-me turns present anything. Corrections, readings and job bookkeeping never do.
  - Diagrams may auto-present, as EK §4 intends. Tables are presented only when asked for.
  - A turn whose only hits are numbers or decimal fragments never auto-presents.
- `CodeTokenizer`: keep decimals whole ("0.28" stays "0.28" and never yields "28"), so a spoken
  reading cannot exact-match a table number or a caption. Model numbers longer than 14 characters
  are no longer dropped.
- `ManualTurnScope`: "correct", "change" and "set" join the job verbs, and "to <number>" joins the
  qualifiers, so "correct the job number to 1011" is bookkeeping. Bare numbers stay in retrieval.
- Pure `PageEvidencePolicy.classify(origin:confirmed:) -> .shown | .opened | .verified`, per
  Decision 2. The sheet's `open()` no longer logs verification. **Checked against manual** on the
  sheet, or a spoken confirmation ("checked", "that matches the manual") classified while that sheet
  is the one the technician opened, logs `pageVerified`. A voice-originated open cannot tell a
  technician's request from a model-initiated one, so it records `.opened` only when a
  technician-turn classifier says the turn asked for a page.
- **When `manual_figure` may open a page nobody asked for** (owner's decision, 2026-11-30; pure
  `UnaskedPagePolicy`). It may, for example after citing the page. It may not on a turn that gives a
  reading, a correction or a job update, unless the technician's words ask for a page, name a page,
  figure or table, or answer the question the tool asked (which manual, or which page or figure). A
  number in the model's call is not evidence that they named it, and nor is a value with a unit.
  - The check runs before every way the tool opens a page, My Manuals included. When it refuses,
    nothing is shown, attached for the model or logged, the Activity trail gets no "Showed a figure"
    row, and the model gets one fixed reply telling it to offer the page.
  - It reads this turn's words. The kind left by the last prompt can be an earlier turn's. The
    classifier calls finished work ("I replaced the igniter"), "pause the job" and "log that…"
    statements, so the app's existing readers for those are used too.
  - Only the turn in which a question was asked and the next one, on the same job (or My Manuals
    selection), can answer it, and only with words that are nothing but the answer: "the 2021 one",
    or the bare number the call then uses. "It's 47 ohms" is still a reading. A turn with no
    captured words (a live session) is not checked, and `show_source` keeps its own stricter check.
  - **The same fix, for who opened the page:** after a lookup, `manual_figure` opened the table
    through `show_source`'s code, which always marked it requested and logged a voice open, even when
    nobody asked to see it. The turn's real origin now goes through, in My Manuals too, and only a
    requested page logs a voice open. An unasked one is recorded as shown, like any page the app puts
    up. With no captured words, only a kind read in the same turn counts.
  - **Phone check owed:** in a job, say "it's 47 ohms" and "I replaced the igniter": no page opens,
    and the assistant may offer one. Then "Figure 58", "what's on page 44", "show me the wiring
    diagram", and "yes" to an offer each open theirs. Ask for a page that is in two manuals, then
    answer "the 2021 one". After a table lookup, ask a plain question: if its table opens, the job
    log has `page_shown` and no voice `citation_opened`, and glasses with a display show **Show
    here**, not the full page. Repeat the reading in My Manuals and, to check it isn't refused, a
    page request in a live session.
- `FieldSession.Evidence` gains `pagesShown` (decode-if-present). The report never lists shown pages
  as verified. It either omits them or prints them under "Shown automatically", as the owner prefers
  (default: omit from the PDF, keep them in the JSON). Labels are normalised to one form (title,
  page, optional figure).
- Log figure presentation (`figurePresented`, with the policy's reason), so the diagnostics can say
  which turn put which page on screen.
- Decision 1's rule lives here: `procedure_runner start` opens (or attaches to) a task scoped to the
  current unit.
- **A result read out with "show me" in it** (`ShowMeReadout`). Speech recognition writes "shows me"
  as "show me", which both this classifier and smart camera take as a request. Build 799 made one
  followed by a number a reading. **2026-11-30, build 802:** "the measurement of the igniter
  resistance show me shows me the open circuits" has no number, so it still took a photo and opened a
  page. A turn with no number is now a reading only when all of it is, in order: a measurement, meter
  or test as the subject, optionally with what was measured; the phrase, with any immediate repeat;
  and one of a closed list of results (open, open circuit, open line, OL, short, shorted, short to
  ground, continuity, no continuity, no voltage, infinite resistance). Any other word before or after
  that ("… diagram", "… in the manual", "… so what next"), a question mark, or punctuation before the
  phrase leaves it a request. With only "show me", the subject also needs its "the" or "my".
  "Igniter resistance show me open circuits" could be a topic and then a request, so it stays a
  request. A turn heard correctly as "shows me" was never a request; it stays a statement so the
  finding still counts in the job's later searches (Plan KE P1). **2026-12-01: a request after a
  reading.** The number rule took the whole turn as a reading, so "the meter show me 125 volts show me
  the wiring diagram", "… 125 V pull up the wiring diagram", "the meter reads 125 show me 47" and "I
  need the resistance table show me 47" opened no page, and `show_source` refused them. What follows
  the last reading is now a request when it opens with one of this classifier's show phrases or page
  verbs, and one of these is true. It names a page, table or drawing first; any opening but "show me"
  must also start a clause, so "when I pull up the diagram cover" is not a request. Or it is "show me
  where", "how", "what" or "which", starting a clause. Or a show phrase is asked outright ("can you",
  "please"), whatever it names. A number after "show me" is a request when asked outright. Otherwise it
  must be whole, with no hedge or unit, and end the turn (bar "please"), and all that comes before must
  be a finished reading ("the meter reads 125") or a request for a page. The camera decides by the
  request's own words, with and without pages to show: "show me the wiring diagram" takes a photo only
  where it would alone, and "pull up the wiring diagram" takes none. Any other camera phrase in the
  turn still counts. The page that opens by itself comes from a second search, of the request alone,
  so the reading's words and number never choose it. The model's passages still come from the whole
  turn and may not include that page. **Still a reading:** anything less clear ("… show me the
  igniter", "… pull up the specs", "… show me the terminals on the wiring diagram", "it reads 125 show
  me 47", "the meter reads 125 and show me 120"), and any turn whose last reading comes after the
  request, because nothing says where the request ends. Corrections and job bookkeeping still open no
  page. **Can be misread:** "… but the app show me the wrong diagram" counts as a request. **Not
  covered:** a value written in words ("the meter show me one hundred twenty five volts") is still a
  request, as before (fixed below). **Owed:** a phone check with the glasses on: say
  each of the four turns, then "the meter shows me 125 volts", and check the photo and the page.

Invariants: EJ/FQ ranking unchanged (the calibration harness must report identical `recall@4`, MRR
and nDCG@4 before and after, except for the decimal-token change, whose effect is recorded); EK P2
clearing. Tests: the three screenshot cases ("0.28", "135 not 140", "0.35") present nothing and
record nothing; "show me the wiring diagram" presents; a table is presented only when asked; job
1011's six pages classify as shown, not verified; a confirmed page reaches a reading's citation. The
device edge (`nl-sentence` on device) is named in the device pass because simulators run `nl-word`.

### P2 — Equipment identity and several units on one job

- Pure `EquipmentRecognition.resolve(stated:index:) -> .exact | .alias | .near(candidate, distance ≤ 2) | .unmatched`.
- `EquipmentIdentity.statedModel` (what the technician said, always recorded) and `vaultMatch`
  (heading and kind of match), both decode-if-present. Legacy identities read `statedModel` from the
  current `model`. `unitKey` derives from `statedModel`.
- `.near` asks "did you mean SLP99UH090XV48CK?" and records the answer. `.unmatched` but asserted by
  the technician is a real unit and counts as in scope: `EquipmentScopeCheck` stops injecting "not
  one of them" for a unit the technician named. The manual answers carry the existing
  out-of-vault caveat.
- The correction path (`set_equipment` or "the model is …") replaces `statedModel`, keeps the original
  `recognisedAt`, and logs `equipmentCorrected` (from, to). The report prints
  "SLP99UH090XV48C (vault section SLP99UH090XV48CK)".
- Pure `UnitLedger` from `visitedUnits` and `taskEquipmentScopes`. The first identification after
  work already sits in "initial" opens a new scope and back-fills the unidentified unit. An explicit
  `field_session next_unit [label]` starts the next unit with or without a vault match.
- `WorkRecord.units` is encoded only when there are two or more units. With one unit or none, the JSON
  and `summaryLines` are byte-identical to today (FO) and the customer summary is unchanged. Report
  sections per unit appear only with two or more units; `SessionExporter` and the PDF follow the same
  rule. The Job tab (`ActiveJobView`, `JobTabModel`, `PastJobView`) reads the ledger.
- Until the ledger ships, the footer "Work is kept apart per machine in the record." is changed to a
  true sentence ("One job can cover several machines."), in P0 if P2 slips.
- Serial and nameplate fields reach `recordIdentityField` through the same tool action, closing EM's
  2026-09-25 unwired finding for spoken values.

Tests: job 1011's sequence (unmatched `…070XB36B`, then `…090XV48C` near `…48CK`, then the
correction) gives two units, the stated spellings, the vault section, and tasks grouped correctly; a
single-unit legacy record is byte-identical; a legacy identity decodes; the digest is unchanged.

### P3 — Job record fidelity

- **Timer.** Pure `BillableClock.recover(session:lastEvidenceOfLife:now:)`. The anchor is
  `resumedAt ?? startedAt` (both persisted, `FieldSessionService.swift:169,175`); the heartbeat is the
  last `log.jsonl` event's timestamp. It credits anchor → heartbeat, clamped when the heartbeat is
  before the anchor, and sets `pausedAt = heartbeat`. It is optionally backed by a decode-if-present
  `billableCheckpointAt` written on backgrounding. The Job tab says "Paused when the app closed at
  5:18 PM; 2 minutes not counted". `field_session status` reports billable time. Cases: never paused,
  paused before the app died, resumed then died, heartbeat before anchor, legacy session with no
  `resumedAt`.
- **Photo include/exclude.** `EvidenceSelection.Entry.decided` (decode-if-present) marks a
  technician's explicit choice. Pure `EvidenceSelectionPolicy.effective(selection:)` honours decided
  entries **without** requiring the close review. The thumbnail toggle is bound to the existing
  setter (`liveSelection` → `applyEvidenceSelection`), and a new `evidence` tool handles
  `exclude|include latest|<id>` by voice. The exporter and `evidencePlan` read the effective
  selection. An id that isn't on the job decides nothing (fixed 2026-12-23; it used to decide the
  latest photo instead).
- **Verification.**
  - `Transition.arrivedAtTerminal(step)`, and `requires_confirmation` on terminal steps
    (decode-if-present in the procedure schema). The runner shows the terminal instruction and
    completes only on an explicit `complete` after the technician confirms.
  - `Task.verification: VerificationRequirement?` (decode-if-present).
  - Pure `TaskClosePolicy.decide -> .close | .closeSpawningVerification(title) | .refuse(reason)`.
    Closing a fix that needs a retest leaves an open "Verify: …" task.
  - Tool results say "Not yet verified. Do not say resolved."
  - The job's outcome cannot be `resolved` while a verification task is open.
- **A repeated close** (2026-11-30, build 802). The report's turn called `task` four times, then
  asked whether the work was finished. It doesn't record the calls' arguments, so the exact sequence
  isn't known. Two faults were found while testing repeats:
  - After `done` closed the task in progress, a second `done` in the same turn with no `task_id` moved
    on to the next open task, and the completion gate read the same words for it. "I replaced the
    igniter" also closed a recommended or planned "Replace the flame sensor", and "that's done" closed
    any recommendation, plan or other running task. Only words that didn't fit the next task's title
    stopped it. `abandon` had no gate.
  - With nothing else open, the reply invited a question about work just closed ("nothing is in
    progress … say add a task"). Naming a closed task could even answer "It stays done. Close it when
    they tell you the work is finished".

  A repeat now changes nothing, writes nothing, and says the task is already closed. For `done`, it
  also says not to ask whether it was finished. It still lists checks owed and work still open.
  Another task closes only if it is named, or was added or started after the first close. The check a
  fix leaves owed can still be closed as `verified` without a name; an older check must be named. Two
  tasks added and then closed with two unnamed calls now need one more call that names the first. The
  turn is `TechnicianWords.currentTurn()`, never the clock. A live session has none, so an older task
  must be named there too, but nothing calls the close a repeat, because it may be from a later turn.
- **A reading said in words** (2026-12-01). Reproduced first: "the meter show me one hundred twenty
  five volts" took a photo, opened a page, and let `show_source` and `manual_figure` open one. "It's
  forty seven ohms" let `manual_figure` open one, where "it's 47 ohms" does not.
  - `ShowMeReadout` uses the app's spoken-number reader (`SpokenNumber`), for values ("three point
    two"), digit groups ("one twenty five") and "a hundred and twenty".
  - A number word is also a count ("show me two diagrams") or an item ("show me one"), so it takes
    more than a figure does. What shows it is never a page. With a unit, what shows it must be a
    measurement, "it" or something named ("the capacitor show me forty five microfarads"). A singular
    unit must end there, so "twenty amp breakers" is not a reading. Without a unit, it must be "it" or
    nothing but a measurement, with no pause before "show me", and the number has to end there and be
    more than "one".
  - Requests are unchanged: "show me forty seven", "show me page forty seven", "hey Sam show me forty
    seven", "the resistance test, show me forty seven". After a reading in words, a request is taken by
    its own words, as it is after figures. "The meter reads one hundred twenty five show me forty
    seven" asks for 47.
  - Outside a "show me", a short remark with a number in words and its unit is a reading for
    `ManualTurnClassifier`. `UnaskedPagePolicy` counts it in a longer one too. A time is not a unit
    here ("give me one second").
  - **Still a request:** a value with no unit after a bare name ("igniter resistance show me forty
    seven") or a name outside the measurement words ("the gauge show me sixty"). **Still a statement:**
    a plain number in words with no unit ("it's forty seven"), so `manual_figure` may open a page on
    it. English only.
  - **Phone check owed, with the glasses on:** say "the meter shows me one hundred twenty five volts"
    and "it's forty seven ohms": no photo, and no page opens. Then "show me page forty seven" and
    "show me the wiring diagram": each opens its page. Check which form speech recognition writes,
    since it may turn the words into figures.
- **The right task** (2026-12-01, found while fixing the repeated close). One `done` could still
  close the wrong task, and every case below was reproduced first:
  - With nothing in progress, "I replaced the igniter" closed a recommended or planned "Replace the
    flame sensor", because the gate compared verbs and not parts. "That's done", or no captured
    words, took one of several waiting tasks. `abandon` did the same.
  - With work in progress, "I replaced the flame sensor" closed the running igniter task while a
    flame sensor task was open. A task passed as `task_id` had the same gap. After `start` picked up
    an older task, `done` closed the newer one.
  - A title took the first exact match on the job, including another unit's task, or a closed one in
    front of an open one. An unknown title said nothing was in progress while work was running.
  - An unnamed `verified` close could pass another unit's check, or one of several. On a task with
    no check, "it works" counted as saying the work was done.

  `StatedWork` (pure) reads what each completion word is said of. For `done`, in this order:
  - **The words name one open task:** it closes. If they name several separately ("replaced the
    igniter and cleaned the trap"), the running one closes first, otherwise the newest.
  - **Otherwise, the task in progress.** With several running, that is still the newest (Plan EM),
    unless the tool last started an older one; then it asks. The words mustn't name another open
    task, or one already done. If the task's own verb (or another word for replacing) is said of a
    different part, and its own part isn't named, it asks, even if no task has that part: "I
    replaced the flame sensor" or "swapped the glow bar" for "Replace the igniter". Naming the task
    in `task_id` doesn't get round this. General words still close it, whatever they mention:
    "that's done", "the furnace is fixed", "fixed the leak". A part after "and" never rules it out.
  - **Otherwise, the only waiting task that fits,** unless the words name a different part, even if
    the task is passed as `task_id`.

  If more than one could be meant, nothing changes and the reply lists them. A bare answer in the
  next turn ("the trap") then closes that task, because the work was already said to be finished.
  The gate used to refuse that answer. A plain yes closes a task only if all of these are true:
  - it comes in the very next turn;
  - the tool asked about only that task, and it's on this unit;
  - the words that raised the question already said that kind of work was finished;
  - the assistant's reply ended with its only question, which asked just whether that task was
    finished, and the reply made no offer (`StatedWork.asksIfFinished`, a closed list of words).

  It uses `TechnicianRequest.isShortAffirmative`, then refuses "yes but not the sensor", "ok" and
  "do it". After a plain no to the same question, or an answer naming the part first said, `add`
  then `done` records that work and the task asked about stays open. Turns are counted by
  `AppState.turnSerial`: one for each turn that opens with the wearer's words, none for a model
  retry. A private-mode turn that starts with a question counts twice, and a command the app handles
  itself still counts. The answer then misses the next-turn check, and the tool asks again.

  With no words, or for `abandon`, it's the task in progress,
  or the only waiting one if that is a recommendation. A title means this unit's task; another
  unit's needs its id. "It passed" means this unit's check, and with several owed, the last fix's or
  the one named. One task still closes on "that's done", "put a new one in" or a spelling variant.

  Known limits: it knows spelling variants, not other names. "Swapped the glow bar" is asked about,
  and so is "checked the voltage" for "Check the igniter", even when that task is in progress.
  General words said of other work ("fixed the leak") still close the task in progress. Subset
  names pass ("the sensor" for "flame sensor"). A yes to a question worded any other way isn't
  taken, so the technician has to name the part or say it's done. A bare part answer isn't checked
  against the question's wording. English only, like the gate. Starting an older task on the Job tab isn't seen, and readings and photos
  still go on the newest running task on the unit (the owner's choice, Plan
  [EM](EM-work-record-and-parts.md), "Whose evidence it is").

  **Phone checks owed:**
  - With only "Replace the flame sensor" recommended, say "I replaced the igniter": the flame sensor
    stays open, and the igniter is added or you are asked.
  - With two tasks waiting, say "that's done", then answer with just the part's name: only that task
    closes.
  - With one task, "that's done" and "put a new one in" each close it with no question.
  - With the igniter in progress, say "I replaced the flame sensor". Either the sensor is recorded
    as its own work, or you are asked about the igniter. If asked, say "no": the igniter stays open
    and the sensor can be recorded. Do it again with "I swapped the glow bar", and say "yes" if
    asked whether you finished the igniter: it closes. Say "yes" to an offer to add work instead:
    the igniter stays open.
  - Put the same task on two units: closing it by name closes only the current unit's.
  - In a live voice mode with two tasks waiting, "done" asks which one.
- **Spoken readings.** Pure `SpokenReading { id, quantity, value, unit, unitScope, taskId, at, supersedes? }`
  with `record_reading` / `correct_reading` actions. Readings attach per Decision 1. A correction
  supersedes; it never adds a second finished task. The report prints "Supply air 140 °F (corrected
  to 135 °F at 5:28 PM)". Speech is recorded as the technician's report (FM), and a reading cites a
  page only when that page is verified (Decision 2).
- **Which reading a correction changes** (2026-12-02, every model). `correctReading` fell back to the
  latest reading of any kind, on any unit. Found in a phone test of Apple's model with a stand-in job:
  with only supply air recorded, "Log return air" and then "120" drew a correction of return air, and
  supply air became 120. Nothing relied on the fallback. `ReadingTool` is the only caller, for cloud,
  live, downloaded and Apple models alike. No model is shown a reading's id, and a correction takes no
  photo. Pure `ReadingCorrection` now picks the reading:
  - **A name** picks from the current unit. The same name wins, and the latest reading with it. Case,
    spacing and a hyphen don't matter. Otherwise the two names may differ only by a word for the kind
    of measurement ("supply air" and "supply air temperature"). Every other word has to be there, in
    order.
  - **The kind** is temperature, pressure, voltage, current, resistance or capacitance. It comes from
    the name, else the unit. Air with no unit is a temperature. A kind that is asked for has to be
    known for the reading, so "suction temperature" never changes a "suction" in psig, or one with no
    unit.
  - **More than one match** is refused, and the reply lists up to three. A given unit can decide
    between them ("suction", 45 °F). It can also point past a reading with the exact name to another
    of that place. With nothing else it could be, the unit is corrected too ("volts, not amps").
  - **No name** ("no, 135", or a name like "the last reading") is the latest on the current unit.
  - **Another unit's reading** changes only with its id. An id still has to fit any name given with
    it. One that isn't on the job is ignored when there's a name, and refused when there isn't.
  - A rule chain's read-back is still never corrected. What a correction stores hasn't changed, and a
    value already corrected is never a second match.
  - **A refusal is not a save.** Each says what wasn't found and opens with words `AppleRecordCall`
    already reads as a refusal. Other readings are named only when one has to be picked, so no model
    is handed a wrong one to correct. `LocalToolLoop` counted any `reading` result without an error as
    the save behind "I've logged it". It no longer counts a refusal, of a recording either. Activity
    titled a refusal "Corrected a reading" (Plan [IW](IW-goals-and-activity-trail.md)). `reading`
    isn't on the quiet-action list, so `ActionCompletion` never counted it as done, and the local
    router's follow-up reads only a result that opens "Recorded".
  - **What models are told is unchanged**: the tool's description and parameters are the same.
  - **Stricter on purpose:** "supply temperature" doesn't match "supply air" (it could be the water),
    nor "the temperature" a lone supply air. Kinds are read in English only. In another language the
    name has to be the same.
  - **Not fixed:** the tool sees the model's arguments, not the turn. "Return air should be 120" sent
    with no name still corrects the latest reading. `LocalToolLoop` checks claims that something was
    logged, not "I've changed it to 120". Cloud and live replies have no such check. A technician
    can't correct an earlier unit's reading by voice, because no model is given its id.
  - **Reconciled (2026-12-12):** the Apple model's own matcher, `AppleRecordCall.readingToCorrect`, is
    looser: it leaves "air" out of a name, ignores word order, matches a reading whose kind isn't
    known, and doesn't read units. It hands the tool the exact name of the reading it picks, which
    the tool takes as it is. `AppleRecordCall.admit` is now given the job's readings and refuses a
    named correction unless `ReadingCorrection.target` picks the same reading from the name the model
    gave. Its check of the turn's own words, when no name is given, stays. Apple's model is read-only
    on jobs today (owner decision, 2026-12-02), so this bites only if that changes.
  - **Phone check owed, with a cloud model and a downloaded one:** record supply air as 140. Say "log
    return air", then "120": supply air stays 140, and return air is recorded or asked about. Say "no,
    135": the latest reading changes. Record suction pressure and suction temperature, then say
    "correct suction to 120": it asks which. Say "next unit", then "no, 130": nothing on the first
    unit changes. Check the Job tab and Activity after each.
- **One close.** Pure `JobCloseSequence`: open work and verifications → evidence decision →
  `SignOffPolicy` → record snapshot → end → stage delivery. It runs inside `GuidedJobFlow.closeJob` as
  the single chokepoint, so voice close (`FieldSessionTool.endSession`) and the Job tab take the same
  steps. By voice, open verifications and an undecided evidence selection become spoken questions,
  never silent skips.

Invariants: FO (paused job is still the job, minute grain, one close movement, sign-off digest), EM
(declines and deferrals kept), FM (corrections reach durable state). Tests: each `BillableClock`
case; job 1011's timeline credits the lost 20 minutes; a toggle-excluded photo is absent from the
PDF, the JSON and the share list without any review; `clear_and_retest` stops at its terminal
instruction; the 140 → 135 correction renders as one reading; voice close and tab close produce
identical records for identical sessions; a signed legacy record's digest still verifies.

### P4 — Voice and video reliability

- Pure `SynthesizerHealthPolicy.assess(speakAt:didStartAt:lastBoundaryAt:characters:rate:now:) -> .healthy | .neverStarted | .stalled`,
  where expected duration = characters ÷ rate + slack. On failure: rebuild the synthesizer (a `var`
  behind a factory seam), record `.failed("engine unresponsive")` in the ledger, resume the pending
  continuation, and retry the utterance once. Also rebuild on `mediaServicesWereResetNotification`,
  and log `tts started`. The ledger gains a never-started outcome. A held utterance is replayed after
  the failed turn completes, not stale-dropped. Test with a fake synthesizer that never calls back:
  the turn completes and the held utterance runs. FE P4 first-terminal-wins holds, and the rebuild
  never takes the audio-session lease (AS). **Fixed 2027-01-02:** the expected duration counted every
  character at the English rate, so a long Korean, Chinese, Japanese or Thai answer was called stalled
  while it was still being said, restarted, and cut off again. `spokenLength(of:)` now counts each
  script at the speed the system voices were measured to speak it. Not yet heard on a phone.
- `record_clip` claims the stream (`CameraService.claimStream(for: .jobClip)`, `CameraService.swift:428`)
  and waits for fresh visual evidence within FD's cold-start window (about 20 s), then releases on
  stop, cap or job close. An async `ensureStream` seam goes in `RecordClipTool.Seams` and
  `JobClipRecorder.Seams`. Tests: stopped → connecting → ready, timeout, claim failure. The clip stays
  a rostered consumer on the blurred relay (CO/CP).
- `VideoRecordingService`: a serial append queue, `startWriting()` checked, the writer's underlying
  error code logged. The same fix applies in `WebRTCStreamingService`, and a source-scrape guard
  test forbids `receive(on: DispatchQueue.global` in recorders.
- `RecordingFiler` honest outcomes: `Outcome.encodeFailed` with honest copy, and no offer to Photos
  when encoding failed. "Nothing was lost" is shown only when the file is playable (an `AVURLAsset`
  seam).
- Recordings reachable in the app (Decision 4): a video list in `RecordingsView`. The share sheet
  presents from `LivePreviewView` itself.
- System errors (HTTP failures, recorder errors) render without the "AI-generated" badge.
- The diagnostics buffer rate-limits `frameReceived` (or gives it its own budget) so capture noise
  cannot push out model and speech events.

Device edge: the synthesizer wedge's trigger and the −11800 root cause are confirmed on a device;
the headless tests prove recovery, not cause.

### P5 — Cost and caps

- **Stable, cacheable prefix.** The system prompt splits into a stable prefix (persona, rules, vault
  core, tool guidance) and a volatile tail (image block, memory, date and time, location, voice
  skills, manual passages) placed **after** history. Tools are sorted by name; request JSON uses
  `.sortedKeys`; `prompt_cache_key` is derived from the model and the stable-prefix digest. Anthropic's
  cache breakpoint moves to the untimestamped prefix. A pure `PromptPrefixDigest` test proves two
  consecutive turns share the prefix byte-for-byte.
  **Added 2027-01-02:** Claude's conversation is cached as well as its instructions. The volatile tail sat in
  the system text, ahead of the messages, so they were sent at full price every turn. On the models that take
  a system message among the messages (Claude 5 and later and Opus 4.8, not Sonnet 5) it now follows the
  question, and the cache runs up to the question and, in a tool turn, up to the newest result
  (`AnthropicConversationLayout`). Writing to the cache costs a quarter more than sending the same text, so a
  conversation that no longer starts as it did last time, because the budget below dropped its oldest exchange
  or its tools changed, is not marked that turn. Other models keep the shape they had. Owed: the cached tokens
  a real conversation reports.
- **Budgeted API history.** Reuse FM's `RequestContextBudget` for API providers with a cost allowance
  (12–16k history tokens, a setting). History starts fresh per job (verify what the job boundary does
  today, `GuidedJobFlow.swift:468,507`), and the `image_url` estimate is fixed in `HistoryHygiene`.
  FM's ChatGPT behaviour is unchanged.
- **Drop stale images.** An image rides only on the turn that asked about it (`keepLast: 0` after the
  turn), and it is not resent on tool round-trips.
- **Vault byte cap on every provider** — the validator's 32k core budget on API providers (the
  whole validated core is always sent), 24k on ChatGPT as shipped. See Decision 6.
- **Dedupe tool guidance.** Tool descriptions appear once, in the schemas. A field-mode tool profile
  (`NativeToolRegistry.contextualToolNames`, which exists and is unused) sends the tools a job
  actually uses.
- Pure `SpendCapPolicy.decide(spentToday:spentMonth:caps:priced:) -> .ok | .warn(80%) | .confirmToContinue | .fallBackToTier(opt-in) | .notEnforceable`.
  Daily and monthly USD caps. Warn at 80%. At 100% the next turn asks for a spoken or tapped
  confirmation (Decision 5); falling back to a cheaper tier only when that setting is on. An unpriced
  model reports "cap not enforceable" rather than pretending to be under the cap. Depends on P0's
  price rows and the cached-token fix.
- **Per-job cost.** `UsageRecord` gains an optional field-session id (a nullable column), and the
  work record gains a decode-if-present usage summary (requests, input, cached, output, estimated
  USD, unpriced flag). It is shown on the Job tab and in the internal JSON, never in the customer
  summary. The tester's provider export cannot split cost by job; this can.

Ranked savings, estimated against the tester's bill ($13.38 for 121 requests; about 3.7M input
tokens, 1.23M of them cached; about $12.43 uncached input, $0.61 cached input, $0.34 output). Each
figure is independent. The savings overlap and do not add up.

| Rank | Change | Mechanism | Estimated saving on this bill |
|---|---|---|---|
| 1 | Stable prefix, volatile tail after history, sorted tools, `.sortedKeys`, `prompt_cache_key` | Cached share from 33% to about 75–85% | about $6–8 (45–60%) |
| 2 | Budgeted API history (FM budget, fresh per job, image estimate fixed) | History held to 12–16k instead of growing 39 → 159 messages across both jobs | about $2–4 (15–30%) |
| 3 | Drop stale images | About 1–1.5k image tokens and about 0.9 MB of upload per request | about $0.5–1 (4–8%); large latency gain |
| 4 | Dedupe tool guidance and a field-mode tool profile | About 8k duplicated tokens, plus unused schemas | about $1.5–3 (10–20%) |
| 5 | Vault cap on every provider (32k, the validator's budget) | Bounds the vault core at what validation already allows | zero for a valid vault; a guard against unbounded growth |

Enabling reasoning moves the other way: reasoning tokens bill as output ($30/M on this bill), which
is why the editor says so and why Automatic resolves to `none` with tools.

Tests: prefix stability across turns, tool order, sorted keys; the budget holds at 159 messages; no
image on a turn that did not ask; the declared tool list in field mode; each `SpendCapPolicy` state,
including unpriced; the per-job usage split across two jobs in one app session; a legacy work record
and usage row decode. Device edge: a real two-job run with the provider's reported cached tokens
compared with the tracker's figures.

## Deferred and follow-ups

- **OpenAI API via `/v1/responses`** → Plan [GC](GC-openai-responses-reasoning.md), shipped 2026-09-30.
  So reasoning can run *with* tools on the API. `ResponsesTranslator`
  is mostly provider-neutral. The subscription-specific parts need separating: auth, the
  `RequestContextBudget` host check (`LLM/RequestContextBudget.swift:36-49`, 32k fallback),
  `ChatGPTVisionGate`, `refreshedFieldInstructions`, `cached_tokens` parsing, and replaying
  reasoning items with `store: false`. Once it lands, `ReasoningPolicy` stops clamping for that route.
- **Per-job-type reasoning.** The tester declined it for now; per-model settings cover his need.
- **Resuming the glasses stream after a relaunch mid-job.** Stream intent is deliberately not
  persisted (FD, CV); P4 only makes `record_clip` claim the stream on demand. Open question below.
- **Live modes.** Assistant-line logging, reasoning and spend caps for Gemini Live and OpenAI
  Realtime follow FW.
- **Device pass (owed, one run by the field tester):** two units on one job with a correction; a
  spoken reading and its correction; one page opened and confirmed, one auto-shown; a photo excluded
  by tap; a retest left open; the app force-quit mid-job and relaunched; a clip after relaunch; a
  video saved and found in Recordings; voice close then "send the report"; a reasoning model on the
  API with tools; a spend-cap warning; and the tracker's cost compared with the provider's bill.

## Open questions

1. **Where the 540 s came from.** Job 1011 had 540 billable seconds persisted before the relaunch.
   Billable time is written only on pause or end, and nothing in the export says which one wrote
   it. The on-device `log.jsonl` would say.
2. **What wedged the synthesizer.** One candidate is the wake-word session reconfiguring on becoming
   active; unproven.
3. **The writer's underlying error behind −11800.** P4 logs it; the concurrent-append hypothesis is
   untested on a device.
4. **Default reasoning effort of `gpt-5.5` and the `-sol` family, and which efforts each accepts.**
   Verify against OpenAI's documentation at implementation time. If a model's default is already
   `none`, Automatic sends nothing for it rather than an explicit `none`.
5. **Whether the job boundary clears model history today** (`GuidedJobFlow.swift:468,507`). P5
   depends on the answer.
6. **Which turn opened which page in the tester's run.** There was no presentation event (P1 adds
   one), and the embedder in use was not logged.
7. **Resume the stream on relaunch mid-job?** Doing so would reverse a deliberate FD/CV choice; it
   needs an owner decision.
8. **Shown-automatically pages in the PDF:** omitted (the default above) or listed under their own
   heading?
