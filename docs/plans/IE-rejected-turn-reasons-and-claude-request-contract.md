# Plan IE: A Rejected Turn Names Its Reason, and the Current Claude Request Contract

**Status:** 🚧 P0–P3 shipped 2026-10-10; P4 (the live check) is owed. P0: `ProviderRejection`
(closed reason vocabulary, never the message), the `LLMError` rung in `SafeErrorSummary`, the failed
turn's line carrying the reason, the credential kind, the tool counts and the request id, the banner
and the spoken reason, the fallback chain reading the reason, and a log line at every Anthropic
site. P1: `AnthropicModelContract` and one body builder for all five `/v1/messages` sites. P2:
thinking blocks whole within a turn, dropped when the prefix under them changes, gone when the next
turn begins. P3: `output_config.effort`, output room on models that think by default, and a declined
or truncated reply as its own outcome. P1–P3 are fixture-tested only: nothing they send has been
put to the live service, which is what P4 is for.
**Origin:** A tester's support report from build 480 (`7a0cc0e0`), 2026-10-09. The first question
asked after choosing a model failed: Anthropic, `claude-sonnet-5-5`, HTTP 400. The report could not
say why, and reading the code for the cause turned up five defects against the current Claude
models that no report has caught yet.
**Why a new plan:** checked first — [BF](BF-llm-turn-hygiene.md) repairs history so a turn does
not 400 but does not record why one did; [GC](GC-openai-responses-reasoning.md) puts Anthropic
thinking out of scope by name (its `anthropicNotYet` reason is this plan's P3);
[AD](structured-vision-assessment.md) shipped the forced tool call P1 has to replace;
[BK](BK-adversarial-review-remediation.md)'s fallback chain ends the turn on any 400 as "malformed,
fails everywhere" (`Services/ModelFallbackChain.swift:111`), which stopped being true once a
request one model accepts is one its successor refuses. Nothing drafted in Round 38 touches a
provider's rejection.
**Priority:** P0 first and on its own — every later report of this kind is unreadable until it
ships. P1 next: it is a silent total loss of structured vision on the newest models.
**Surfaces:** `SafeErrorSummary`, `TurnRecorder`, the support report's turn line and banner, the
five `/v1/messages` call sites in `LLMService`, `ReasoningPolicy`. No new dependency, no new egress.

Evidence under `OpenGlasses/Sources/`; line numbers read on `main` at `16558e71`.

---

## What the report establishes

- One model turn, the first of the launch: system prompt 10,405 characters, native tools, a single
  user message of 15 characters, no image, no prior history (the app had launched 40 seconds
  earlier and the thread was new).
- The model picker was opened and closed 14 seconds before the turn, so this was very likely the
  first request ever sent with that configuration.
- The request left through the **non-streaming** branch: `model event=apiError provider=anthropic
  status=400` is logged only at `Services/LLMService.swift:2046`, and only when the body parsed as
  Anthropic's error envelope with a `message`. So the provider said exactly what was wrong, and the
  app read it, put it in `LLMError.apiError(message:)`, and kept none of it.
- The turn's failure line reads `unknown(apiError)#3`. `3` is the enum case's ordinal, not a status:
  `TurnRecorder` (`Services/Diagnostics/TurnRecorder.swift:355`) summarises with the generic
  `SafeErrorSummary(error)` ladder, which has no rung for `LLMError`.
- The banner said "the AI didn't answer" (`App/SupportReporting.swift:154`, the `default` arm).

## What it cannot establish, and the candidates

A 400 is `invalid_request_error`; an unknown or unavailable model is a 404, so the model id was
accepted. The request carried `model`, `max_tokens`, `system` (two text blocks, one cache
breakpoint), `messages` and `tools` (one cache breakpoint) — nothing the current Claude models are
documented to reject. That leaves the parts of the request that vary by installation:

1. **The credential.** `AnthropicAuth.resolveCredential` (`Utils/ClaudeOAuth.swift:149`) falls back
   to a Claude account sign-in token when the configuration has no key, sent as a bearer token with
   the `oauth-2025-04-20` beta header. A token the service will not accept for this app's requests,
   or a beta value it does not recognise, is a 400 on the very first request, instantly — the shape
   seen here. The report does not record which kind of credential was used.
2. **A tool definition.** The only other per-installation part of the body is the tool list; a tool
   added from an MCP server carries that server's own schema.
3. **A model-specific rejection not covered by the public migration notes.**

Ruled out for this turn: forced tool choice (not on this path), sampling parameters and a thinking
configuration (none sent), thinking-block replay (no history).

**Two checks settle it before any code:** ask the tester whether they pasted a key or signed in
with their Claude account; and select `claude-sonnet-5-5` on a phone with a known-good key and ask
one question. If the second works, it is the credential or the tool list.

**2026-10-10 — the second check is done.** On the developer's own phone `claude-sonnet-5` and
`claude-sonnet-5-5` both answer normally, each with a pasted key and with an account sign-in — all
four. So the model, the body the app builds, and the account sign-in path in general are accepted.
That removes candidate 3 and narrows candidate 1 to something particular to the tester's own
account or token, not the sign-in path itself; the tool list (candidate 2) is unchanged. The
tester's answers are still owed — a key or a sign-in, and whether any MCP servers were added — and
P0 makes the next such report answer both by itself: a failed turn's line carries the credential
kind and how many tool definitions went, with how many of them came from MCP servers.

## What reading the code found

A to C return a 400 on a current Claude model; D and E lose the answer without one. None is this
report's turn; all are live.

| # | Defect | Where | Fails on |
|---|---|---|---|
| A | Forced `tool_choice: {type: "tool"}` | `LLMService.swift:1671`, `:1778` (structured vision and its text sibling) | Sonnet 5.5, Opus 5.5, Fable 5.1. Both sites return `nil` on any non-200 without logging, so `vision_assess`, `instrument_reading` and first-aid triage simply produce nothing. |
| B | Streamed thinking blocks are stored half-built | `streamAnthropicContent`, `LLMService.swift:3281-3299`: `content_block_start` stores the block, only `text_delta` and `input_json_delta` are applied, so a thinking block keeps an empty `signature` | Any model that thinks by default, on a streamed turn that calls a tool: the block is replayed in the next iteration (`:2082`). |
| C | Thinking blocks outlive the turn while the prefix under them changes | `:2082` stores the full content of a tool-calling turn; the next turn sends a new volatile system tail (date and time), and `pruneImages`, `repairDanglingToolUse`, `APIHistoryBudget` and compaction rewrite earlier messages | Sonnet 5.5, Opus 5.5, Fable 5.1 on accounts created on or after 2026-08-31, where a replayed block over an edited prefix is refused. |
| D | Thinking is on by default and uncontrolled | `ReasoningPolicy.swift:338` omits every Anthropic control (`anthropicNotYet`); tool turns cap output at 1,024 tokens (`:2000`) and thinking counts toward it | Not a 400: a truncated turn with no text surfaces as `invalidResponse`, and at the default effort the model thinks before almost every spoken reply. |
| E | The reply is read by position, not by type | `LLMService.swift:1465`, `:1565` (summarise, one-shot vision) take `content.first?["text"]` | Not a 400: on a model that thinks by default the first block can be a thinking block, so the call returns `nil` with a good answer in the second block. |

Smaller, same area: `ModelPricing` (`Services/Usage/ModelPricing.swift:35-43`) has no rows for the
5.5 ids; `ModelFetcher.fetchAnthropic` returns an empty list on any failure, so a refused
credential looks like "no models" during setup.

## Scope

**In:** a pure classifier for provider rejections; an `LLMError` rung in `SafeErrorSummary`; the
turn line, banner and spoken line for a rejected request; logging at the Anthropic sites that are
silent today; a per-model request contract for Anthropic applied at all five call sites; correct
handling of thinking blocks within and across turns; an effort control and output cap for
Anthropic; a live check.

**Out:** the OpenAI-compatible and Gemini request shapes (their rejections get P0's classifier and
nothing else); showing reasoning summaries anywhere; server-side fallback between models; any
change to which credential kinds the app offers — P4 reports, a decision follows.

## Phases

### P0 — The rejection names itself

Deterministic, headless.

- **`ProviderRejection`** (new, `Services/LLM/`): given a status, a response body and the
  provider, return the provider's machine-readable error type (Anthropic `error.type`, an
  OpenAI-compatible `error.code` or `error.type`, Gemini `error.status`), the request id, and a
  **reason from a closed vocabulary** matched against the message: `toolChoiceUnsupported`,
  `thinkingConfigUnsupported`, `samplingUnsupported`, `betaHeaderUnknown`, `credentialNotAccepted`,
  `toolDefinitionInvalid`, `thinkingBlockInvalid`, `historyPrefixChanged`, `messageShape`,
  `contextTooLong` (the test `RequestContextBudget.swift:158` already makes), `other`. The message
  itself is never logged or exported — the same rule `SafeErrorSummary` already applies to a
  peer's free-form text.
  *Added 2026-10-23:* `modelNotAvailable`, for a model the service does not offer this key,
  account or plan (the ChatGPT backend's "not supported when using Codex with a ChatGPT
  account", OpenAI's `model_not_found`, Anthropic's 404 `model:`, Gemini's `models/… is not
  found`). It ends the candidate, not the turn. A tester's turn on a model their ChatGPT
  account's catalog no longer listed came back as `other` and ended the turn without trying
  another model. The ChatGPT backend has also been seen to send this refusal for a listed model
  whose allowance was used up, so the wording allows for a usage limit, and the log line records
  whether the refusal's usage headers were at their limit. The ChatGPT send path also sends the
  account catalog's default in place of an unlisted saved model, and asks for a fresh catalog on
  every turn that does (`ChatGPTModelAvailability`).
  *Added 2026-12-29:* the backend also refuses a model the catalog does list (a support report on
  build 858), and that turn ended with no answer. The request is now sent once more in the same
  turn on another model the account offers: the catalog's default, or its first pickable model.
  With a photo in the conversation only a model that takes images is used. The reply says once
  that the model was replaced, the saved setting stays, and the trace keeps the refused attempt.
  The catalog's `visibility` and `priority` are now read too: internal models such as Codex Auto
  Review are not offered, and with no model marked default the first by priority is it.
  `gpt-reserve` is offered but ranked after every regular model (owner, 2026-12-29).
  *Added 2026-10-29:* `requestOverTokenRateLimit`, for a request larger than the account's
  tokens-per-minute allowance (a 413 with code `rate_limit_exceeded` or type `tokens`, Groq's
  shape). Waiting does not help, so it is not read as a busy service; it ends the candidate, and
  the banner and spoken line point at the model's Small context setting. A support report's
  free Groq key refused every ~11k-token turn as `other`, and the wearer heard "they're all
  unavailable right now".
- **`SafeErrorSummary`** gains an `LLMError` rung: `.apiError` maps through `http(status:)` with
  the provider's error type as the detail, so the line reads
  `clientError(invalid_request_error)#400`.
- **`LLMError.apiError`** carries the classified rejection alongside the message it has today.
- **The turn line** in the support report adds the reason, the credential kind (`key` or `account
  sign-in`, never the value) and the request id.
- **The banner and the spoken line** get a `clientError` arm: "the AI service rejected the
  request", and by reason — a model that does not accept what the app sent says to pick another
  model; a credential that was not accepted says to check the key or sign in again.
- **The fallback chain reads the reason.** A rejection that belongs to one model's contract or one
  credential ends that candidate, not the turn; `messageShape` and `contextTooLong` stay terminal
  for the turn.
- **Every Anthropic site logs a non-200**: the bodiless branch at `:2050`, the streamed path at
  `:3263`, and the four one-shot sites that return `nil` (`:1449`, `:1546`, `:1661`, `:1768`).

Tests: fixture bodies for each reason and each provider; the summary rung; the report line; the
chain's class per reason; no message text in any event (extend the privacy-logging gate's fixtures).

**Shipped 2026-10-10.** As built, where it differs from the list above or adds to it:

- The failed turn's line reads `AI turn FAILED — clientError(invalid_request_error)#400 · reason:
  toolDefinitionInvalid · auth: account sign-in · tools sent: 43 (2 from MCP servers) · request:
  req_…`. The credential kind is labelled `auth` because the report's masking pass blanks whatever
  follows `credential:` or `key:`. The tool counts were added after the second check above; the
  credential kind and the tool counts are recorded on the Anthropic turn path only.
- `RequestContextBudget.isOverflow` keeps its own test. Replacing it with the classifier's reason
  would not preserve behaviour (it trusts a present `code` over the message, and is limited to
  three statuses), so the classifier calls it instead, and a test holds the two in agreement.
- The banner's and the spoken reason's words are plain English strings, as the arms beside them
  already were; neither is in the string catalog, so the catalog is untouched.
- The spoken reason changes only where the chain's last error is a classified refusal
  (`ModelSwitchNarrator.exhaustionPhrase`); the generic spoken error line is as it was.
- The sentence the service uses when a replayed thinking block is refused over a changed prefix
  is not known here. `historyPrefixChanged` matches a thinking block and the word "prefix", and
  nothing else; P2's fixtures should pin the real sentence.
- The OpenAI-compatible, Gemini and Responses error sites attach the same classification to the
  error they throw, so the summary and the chain read it for every provider. Their requests and
  their existing log lines are unchanged.

### P1 — One Anthropic request contract

- **`AnthropicModelContract`** (new, pure): from a model id, what the request may carry — forced
  tool choice, a thinking configuration and which, sampling parameters, effort levels. An id the
  table does not know gets the strictest contract, so a model released after a build fails closed
  to the shape every current model accepts.
- **Defect A:** on a model without forced tool choice the two structured sites send `tool_choice:
  auto`, `strict: true` on the tool, and an instruction naming it; a reply without the call is
  retried once. `StructuredVisionParser` already accepts prose JSON as a fallback.
- **Defect E:** the two one-shot sites take the text blocks by type, as the tool loop already does
  (`:2075`).
- All five sites build their body through one function that applies the contract.
- `ModelPricing` rows for the 5.5 ids ride along.

Tests: the contract table; body snapshots per model family for all five sites; a structured-vision
fixture with a call and without one.

**Shipped 2026-10-10.** As built, where it differs from the list above or adds to it:

- An id is matched by family: the row's prefix, then nothing, a date or a label — never another
  version number. `claude-sonnet-5-6` is therefore not `claude-sonnet-5`; it is unknown and gets
  the strictest contract (no forced tool choice, no sampling parameters, no effort, output room
  for thinking). A platform's prefix in front of the name is ignored.
- `strict: true` is set only where a pure check finds every object level of the schema closed
  (`additionalProperties: false` and a `required` list). None of the schemas the app's callers
  pass today closes its objects, so today the call is always asked for without the guarantee;
  closing those schemas is a follow-up, not part of this plan.
- The retry is for a reply with neither the call nor readable JSON. A refused request is not
  retried, and a model that takes a forced choice behaves exactly as before.
- The builder has no parameter for a sampling setting or a thinking configuration, so neither can
  be sent; nothing in the app sent one before either.
- The four one-shot sites and the buffered turn now go through the injectable `dataSession`
  (still the shared session in production), which is what lets the fixtures drive them.
- Pricing rows added for `claude-opus-5-5`, `claude-sonnet-5-5` and `claude-haiku-5-5`. Haiku 5.5's
  higher rate for prompts over 100K tokens does not fit the table and is noted there.
  `claude-fable-5-1`, `claude-mythos-5-1` and `claude-opus-5` still have no row.

### P2 — Thinking blocks: whole within a turn, gone after it

- **Defect B:** `streamAnthropicContent` applies `thinking_delta` and `signature_delta`, so a
  streamed block is replayed exactly as received.
- **Defect C:** when a turn finishes, thinking blocks are removed from the assistant messages that
  turn stored. Within a turn's tool loop the system parts, tools and earlier messages do not
  change, so replay there is valid; across turns nothing is replayed, so the volatile tail and the
  history edits BF and GB rely on stay legal. No beta header.

Tests: a streamed tool-loop fixture asserting the replayed block is byte-identical; a two-turn
fixture asserting the second request carries no thinking block; the existing hygiene suites
unchanged.

**Shipped 2026-10-10.** The code proved two sentences above wrong, and the build follows the code:

- *"When a turn finishes"* would miss a turn that never finishes. The strip
  (`HistoryHygiene.stripThinkingBlocks`) runs where the next user turn **begins** — in
  `sendMessage` for every provider and again at the top of `sendAnthropic` — so an abandoned turn,
  a switch of model and a fallback hop are covered by the same line. A message that was nothing
  but thinking keeps a one-line placeholder rather than empty content.
- *"Within a turn's tool loop the system parts, tools and earlier messages do not change"* is not
  true of this app. The request copy stops resending a photo once the model has answered from it,
  a capture tool's photo makes the image prune rewrite an earlier message, and the history budget
  can drop an old exchange and change its note in the system text as the turn grows. So each
  request records a digest of what it sent (`ThinkingReplayGuard`), and the next compares the same
  span of what it is about to send: equal, the blocks ride; different, that turn's blocks are
  dropped from the history before sending. A turn that carries a photo and calls a tool therefore
  always loses the first round trip's blocks — legal, and the cost is the model's notes.
- The sentence the service uses for a block refused over a changed prefix is still not pinned
  (P0's note): no fixture here could produce it. P4 should record it.

### P3 — Effort and output room for Anthropic

Retires `anthropicNotYet`.

- `ReasoningPolicy` resolves an Anthropic wire shape from the contract: `output_config.effort`
  from the app's existing reasoning setting.
- Tool turns stop capping at 1,024 tokens on models that think by default; `stop_reason`
  `max_tokens` and `refusal` become distinct outcomes rather than `invalidResponse`.

Tests: `ReasoningPolicyTests` rows per model family; a truncated-turn fixture; a refusal fixture.

**Shipped 2026-10-10.** As built:

- Automatic sends `low` to a model that thinks by default and nothing to one that does not; an
  explicit level goes as the nearest the model takes. The app's `none` and `minimal` have no
  Anthropic equivalent and become `low`; `max` is never chosen. `thinking: disabled`, a thinking
  budget and the between-tools switch are never sent to any family. A model that takes no effort
  setting, and an id the table does not know, are sent none.
- The output cap is `AnthropicModelContract.outputCap`: never under 4,096 tokens on a model that
  thinks by default, unchanged elsewhere. It applies to all five sites, not only tool turns — the
  200-token frame analysis and the 320-token small-context vision turn had the same fault.
- `stop_reason: refusal` is `LLMError.modelDeclined` and ends the candidate, not the turn;
  `max_tokens` with no text and no tool call is `LLMError.outputTruncated` and tries another model.
  A reply cut short after it said something is still returned as what it said.
- Added 2026-12-22: a refusal's `stop_details.category` is logged (`event=replyDeclined`). The default
  soul no longer asks for reasoning in `<think>` tags, wording Anthropic documents as a
  `reasoning_extraction` refusal; a saved soul loses the section when it is next read. No document
  or prompt sent to Claude may ask for its reasoning in the reply.
- `anthropicNotYet` and the "not supported" readout are gone; the model editor shows the level
  that will be sent and why.

### P4 — Live check (needs credentials; deferred)

One request per current model id, with a key and with an account sign-in, through the voice path,
the Chat tab and structured vision. Record what is accepted. If an account sign-in is refused for
this app's requests, setup must find that out when the account is connected, not at the first
question.

## Decisions wanted

1. **Request id in the support report.** It identifies one request to the provider and nothing
   else, and is what their support asks for. Recommended: include it.
2. **Default effort for a spoken turn** on models that think by default. **Decided 2026-10-10:
   `low`**, with the existing reasoning setting able to raise it; still to be confirmed on a device
   through Plan [CU](CU-voice-turn-latency.md)'s timeline.
3. **Structured replies** on models without forced tool choice. **Built as recommended:** `auto`
   with a strict tool where the schema qualifies, and one retry.
4. **If P4 shows account sign-in is refused:** keep it and explain at connect time, or remove it
   from setup. Not decided here.

## Order and size

P0 one PR, small. P1 one PR, small to medium. P2 one PR, small. P3 one PR, medium, and the only
phase with a behaviour change a wearer could hear. P4 is a checklist, not a PR.
