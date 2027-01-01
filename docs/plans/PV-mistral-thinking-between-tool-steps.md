# Plan PV — Mistral Keeps Its Train of Thought (its thinking goes back with each tool result)

**Status:** 📝 Drafted 2027-01-01. Nothing built. The owner took the recommended answer to all four
decisions the same day, so P0 comes first and needs a Mistral key.
**Track:** Model quality. Small: one PR once a live key has answered P0.
**Needs first:** [PR 1753](https://github.com/straff2002/OpenGlasses/pull/1753), which reads Mistral's
reasoning replies, adds Mistral 5 and makes Mistral 5 Flash the default for new Mistral models.
**Builds on:** [Plan GC](GC-openai-responses-reasoning.md) (OpenAI's reasoning is carried through a tool
turn and dropped when it ends) and [Plan IE](IE-rejected-turn-reasons-and-claude-request-contract.md) P2 (Claude's thinking blocks).

---

## Trigger

A Mistral 5 or Mistral Large 4 model thinks before every answer. When a question needs a tool, it
thinks, calls the tool, reads the result, then answers. The app throws the thinking away between
those steps, so the model has to work out again why it called the tool.

Mistral's reasoning guide (read 2027-01-01) says to send the whole assistant message back, thinking
included, and that answers get worse without it. We have not measured that ourselves.

## Outcome

- Within one question, the model sees its own thinking next to the tool call it led to.
- Once the answer is given, the thinking is gone. It is never shown, spoken, saved or logged, and no
  other provider is ever sent it.
- If Mistral refuses the thinking, the wearer still gets an answer: the app asks once more without it.
- A question that needs no tool sends exactly what it does today.

## What exists today (read 2027-01-01, `main` at build 981 plus PR 1753)

| Piece | Today |
|---|---|
| Mistral's reply | A list: a `thinking` part, then a `text` part. `ChatMessageContent` keeps the text and drops the rest, streamed or not. |
| History | An assistant message holds a string. `CrossProviderHistory` treats a list there as another provider's and converts it, so the list can't simply be left in `content`. |
| OpenAI on Responses | The raw items ride under a private key (`ResponsesTranslator.rawOutputItemsKey`), are replayed as received, and are stripped when the turn ends however it ends. |
| Mistral's request | `applyMistralRequestShape` already rewrites a copy of the messages for Mistral alone. |
| Tests | `sendOpenAICompatibleForTesting` runs a whole tool turn against queued replies and records each request. |

## Design

### Keeping it

- A new private key on the assistant message, `mistral_reasoning_content`, holds the reply's list as
  it arrived. `content` stays the plain string that everything else reads.
- It is set only when the provider is Mistral, the reply contained a `thinking` part, **and** it
  called a tool. A final answer never carries it.
- **Not streamed:** the list is copied untouched.
- **Streamed:** the thinking arrives in pieces. `MistralReasoningAccumulator` (pure) joins them into
  one `thinking` part followed by the text. Inner text pieces are joined, other inner parts are kept
  in order, and a `signature` or `closed` field keeps the last value sent.

### Sending it back

- `applyMistralRequestShape` puts the list in `content` on the outgoing copy and removes the private
  key. The key itself never leaves the phone.
- For every other provider the key is removed before the request is built, as a second guard.
- Tool-call ids go through the mapping that already runs there.

### Letting it go

- The turn strips the key when it ends: an answer, an error, the wearer interrupting, or the tool
  limit. This is the `defer` the Responses path uses. A fallback to another provider starts after
  that, so it starts clean.

### If Mistral refuses it

- A 400 or 422 on a request that carried thinking gets one retry of the same request without it. No
  tool runs twice, because only the request is repeated.
- If the retry works, that model is sent no thinking for the rest of the app run. If it fails too,
  the second error is reported as usual and nothing is remembered.
- A log line says that it happened. It holds no text.

### What it costs

Thinking sent back is billed as input, again on each later step of the same turn. At `low` effort on
Flash ($0.21 per million input tokens) 2,000 tokens of thinking sent back three times is about an
eighth of a cent. The request-size budgets must count the key, which `HistoryHygiene.estimatedTokens`
would miss as it stands, or a long turn could go over a limit unseen; `HistorySizeCap` must not shorten it, since altered thinking may be refused.

## Left out

- **Thinking from earlier questions.** Mistral recommends it. It makes every later request bigger,
  has to survive saving, trimming and a change of provider, and no weak answer has yet been traced
  to it. Revisit after P2.
- **Mistral models reached through OpenRouter or a custom server.** They return thinking in other
  shapes.
- **Showing the thinking.**

## Phases

| Phase | What | Needs |
|---|---|---|
| **P0** Look at a real reply | Ask Flash a question that needs two tools, streamed and not. Record the shape only: which parts, which fields, whether a tool call comes with a list. Then send the thinking back by hand and see whether it is accepted. | A Mistral key |
| **P1** Build it | The accumulator, the key, the outgoing shape, the strip, the retry and the tests below. One PR. | P0's answers |
| **P2** Is it better? | The same 20 two-tool and three-tool questions with and without the thinking, on Flash. Count right answers, repeated or needless tool calls, tokens and time. Keep it on only if it helps. | P1, a key |

## Tests (P1, all without a key)

- A two-step tool turn, streamed and not: the second request carries the thinking part, unaltered,
  before the tool result.
- The private key is in no request body, for Mistral or anyone else.
- After an answer, an error, an interruption and the tool limit, no message in the history has it.
- 422, then success: one retry, the tool ran once, and the next turn sends no thinking.
- 422 twice: the error is reported and nothing is remembered.
- A question with no tool, and every other provider: the request is byte for byte what it was.
- The accumulator: pieces split mid-word, a closing list that also opens the answer, a list with no
  text, an unknown part, a signature.
- Falling back to Claude, Gemini or OpenAI after Mistral fails mid-turn.

## Decisions (settled by the owner, 2027-01-01)

1. **P1 waits for P0.** The reply shape for a tool call is not documented, so tests written before a
   live key has answered would only check our guess.
2. **Any Mistral model whose reply contained thinking**, rather than a list of names. That covers
   Mistral 5, Large 4, and Medium or Small when the wearer has set an effort.
3. **On by default when P1 ships**, with the retry as the safety net, and switched off again if P2
   shows no gain.
4. **No setting for it.** The wearer has nothing useful to decide.

## Risks

- **Mistral may refuse the replay in some shape we can't predict.** The retry covers a refusal, at
  the cost of one extra request per model each time the app runs.
- **It may accept it and ignore it.** Only P2 would show that.
- **Mistral 5 is a public preview**, so the shape can change before the final release.
