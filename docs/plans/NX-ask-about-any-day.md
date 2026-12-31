# Plan NX — Ask About Any Day (dated questions in every language, a whole week answered day by day, and the meeting notes the wearer kept)

**Status:** 📝 Drafted 2026-12-07. Nothing built. Five decisions open (§ Decisions for the owner).
**Track:** consumer and Field Assist alike. Phone first; nothing here needs the glasses.
**Builds on:**
- `RecallService` + `ConversationRecallCoordinator` + `ConversationIndex`: an in-memory FTS5 index
  of every saved message, rebuilt from the encrypted `ConversationStore` on unlock and destroyed on
  lock. `brain` action `recall` searches it and a model writes an answer from up to 8 excerpts,
  citing each one.
- `FTSQueryBuilder` (`RecallModels.swift`): takes the date words out of the question and turns
  them into a `[since, until)` window.
- Plan [LQ](LQ-what-we-talked-about.md): one model-written note per finished conversation (headline
  and up to five points), indexed as one recall row per thread (`ConversationDigestRecallRow`).
- Plan [KK](KK-conversation-timeline.md): dated notes on a thread's older messages.
- Plan [MX](MX-whole-meeting-captions.md): `meeting_summary` reads the whole captions session and
  saves the summary the wearer asked for to `SavedNotesStore`. The captions themselves are kept in
  memory only and never written down. **This plan keeps that rule.**
- Plan [FI](FI-memory-retrieval-relevance.md) (drafted, not built): ranking within memory. This
  plan is about the date window and what is searched, not the ranking inside it.

---

## Why

Someone asks "what did we talk about yesterday?" or "what did I decide about the Lisbon flights last
week?", and today that works. It falls short in three places, all checked against `main` on
2026-12-07:

1. **Few date words, all English.** `FTSQueryBuilder.dateWindow` knows *today*, *yesterday*, *this
   week*, *last week*, *this month* and *last month*. Nothing else. "On Tuesday", "this morning",
   "last night", "two weeks ago", "the day before yesterday", "on the 3rd" and "last weekend" get no
   window, so they become a search across all time. The word "Tuesday" may then match nothing at
   all. The app ships 14 languages, and none of their date words is recognised: "gestern",
   "ayer", "hier" and "вчора" are searched as topic words.
2. **A broad question gets the end of the range.** A question with a date and no topic ("what did I
   do last week?") runs `ORDER BY ts DESC LIMIT 8`: the last eight messages of the window, which is
   usually Sunday evening. The conversation notes LQ writes for every conversation are in the index,
   but nothing reads all of them for a range.
3. **The meeting notes the wearer kept aren't searched by date.** The tool descriptions send dated
   questions to `recall`, and `recall` searches conversations only. `brain` action `query` does read
   `SavedNotesStore`, but only by keyword, two notes at most, and with no date window. So "what did
   we decide in yesterday's meeting?" misses a summary saved yesterday unless its words match.

Two smaller ones show up on the way:

- The conversation store keeps 200 conversations (`ConversationStore.maxThreads`). A heavy user can
  ask about last month and find nothing, and today they hear "I couldn't find anything", which
  sounds like nothing happened. The answer should say how far back it can see.
- The answer never says what it covered ("from 6 of your 14 conversations last week"), so a thin
  answer reads as a complete one.

## What this plan does not do

- **No recording of the day.** Captions, ambient audio and the Memory Rewind buffer stay as they
  are: memory only, gone when the process ends. Only what the wearer chose to keep is searched:
  conversations with the assistant, their notes, and saved meeting summaries.
  Plan [PH](PH-one-recordings-library.md) later adds recordings the wearer made, and one exception to
  this rule: automatic recording on the watch, off by default.
- **No identifying people by voice or face.** Meta's Acceptable Use Policy forbids it without
  Meta's written exception, for the same reason face recognition was removed (2026-11-13). "What did
  Sam say?" can match a name in a saved summary, and that's the limit.
- **No new store.** Every row comes from data the app already keeps, under its existing encryption
  and retention, and leaves when that data is deleted or forgotten.
- **No ranking change inside a window.** That's Plan FI.
- Field Assist job records, photos and saved places keep their own tools. A question about "the
  Smith job" goes to the job tools, as today.

---

## Phases

### P0 — Measure today (headless)

A fixed question set run against a seeded conversation store with a fixed `now`, so every later
phase is measured against the same baseline. Seed about three weeks of conversations, LQ notes and
saved meeting summaries. Questions, each with the rows a right answer must cite:

- 30 dated questions in English using every date shape in § Why 1, with and without a topic.
- The same 10 in each shipped language (machine-drafted, then read by a native speaker, as the
  catalog work does).
- 8 broad questions ("what did I do last week?", "anything I said I'd do this week?").
- 8 meeting questions ("yesterday's meeting", "the supplier meeting on Thursday").
- 4 questions about a range older than the oldest kept conversation.

Scored with no model at all: did the window come out right, and are the rows a right answer needs
among the rows handed to the model? A second, optional run puts the answers through one cloud
model and the Apple on-device model, to check that the excerpts are enough to answer from. Record
the scores in this plan. Expect every non-English dated question to fail today.

### P1 — The date window understands more, in every language

`FTSQueryBuilder.dateWindow` becomes a `RecallDateWindow` table plus a resolver, pure and given
`now`, `Calendar` and locale (first weekday included):

- **Shapes:** today, yesterday, the day before yesterday; this morning / afternoon / evening, last
  night (the 18:00–06:00 window before the next morning); a weekday ("on Tuesday", "Tuesday's",
  meaning the most recent one, today excluded); this / last weekend; N days or weeks ago (the
  whole day, or the whole week); this / last week, month and year; a day of the month ("on the 3rd",
  most recent), and a day and month ("3 December").
- **Languages:** a word table per shipped language for these shapes, kept beside the existing
  per-language stopword tables (`TermRuleStopwords`), checked by a guard test that fails a language
  missing a shape.
- **The model can say it too (D1).** `brain` `recall` gains optional `from` and `to` dates
  (`YYYY-MM-DD`). The model has the date line, so it can turn any phrase in any language into
  dates. When both the model and the table give a window, they must agree within a day, or the
  table's wins and the disagreement is logged, as `RelativeTimeGuard` does for timers. The table
  alone covers models that pass no dates.
- The date words are still removed from the search terms, so "what did we say on Tuesday" with no
  topic is a date-only question, not a search for "Tuesday".

Tests: every shape in every language against fixed dates, including a week that crosses a month
and a year, a locale whose week starts on Sunday, and the hour after midnight.

### P2 — A range answered day by day

When a question has a window and no topic, or its topic matches more than the excerpt budget:

- Read every LQ note for a conversation in the window, oldest first, grouped by day, plus the best
  excerpts for the topic if there is one. One budget sized by the model's context (the Apple model's
  is smallest), the same way MX sizes the meeting excerpt.
- For more than seven days, group by week (D3).
- A conversation in the window without a note yet (still open, or never left) contributes its
  KK timeline notes or its last few messages, so today's conversation isn't missing from "what did I
  do today?".
- The answer says what it covered: how many conversations it read, and if the budget left some out,
  which days. The summariser's prompt asks it to say so in one short clause, not a list.
- **How far back.** When the window starts before the oldest kept conversation, the answer says
  "I only have conversations back to <date>" rather than "I couldn't find anything". When the
  window holds no conversations at all, it says there were none that day, which is a different
  answer from "nothing about that topic".

`ConversationIndex.search` gains a "notes in window" query. The date-only `ORDER BY ts DESC`
query stays only for the excerpt part.

### P3 — Saved meeting summaries are searched with conversations

- Each meeting summary in `SavedNotesStore` (the ones carrying a meeting id, Plan MX P5) becomes
  one recall row: its title, summary and action items, dated by the meeting, with role `meeting`.
  The answer can cite it like any other row ("from your meeting summary of 4 December").
- The rows follow the store: added on save, replaced on edit, gone on delete or on a `forget`, and
  rebuilt with the rest on unlock. Other note writers (fitness lines) are not indexed.
- **Lock (D2).** Conversations are encrypted and locked; `saved_notes` lives in `UserDefaults`. The
  rows join the in-memory projection, so they're only searchable while conversations are unlocked,
  like everything else in recall.
- `brain` `query`'s meeting section takes the same date window, so the two actions agree about
  "yesterday's meeting".
- The `recall` description says it covers saved meeting summaries. A tool description change needs
  the qualification fixture refreshed in the same PR.

### P4 — Phone pass

On a phone with three weeks of real use: the P0 set by voice, in English and two other languages,
on a cloud model, a local model and the Apple on-device model. Also: lock and unlock, then ask
again; forget a meeting summary, then ask about it; ask about a day before the oldest conversation.
The catalog sync for any new spoken or on-screen line goes in its own PR.

---

## Decisions for the owner

1. **Dates from the model, the table, or both?** *Recommended: both* (P1): the model passes dates,
   and the table checks it and covers models that pass none. Table only: no dependence on the
   model, but every phrase has to be written down in 14 languages. Model only: least work, but a
   wrong date goes unnoticed and small local models are weakest at it.
2. **Meeting summaries while locked.** *Recommended: searchable only while conversations are
   unlocked* (P3), so recall has one rule. The alternative, always searchable, keeps them findable
   while conversations are locked, but then recall would answer about meetings and refuse about
   conversations in the same state.
3. **Long ranges.** *Recommended: day by day up to seven days, week by week beyond*, with a single
   budget. The alternative, always day by day, gives a month's question 30 thin entries.
4. **The "how far back" line.** *Recommended: say it whenever the window starts before the oldest
   kept conversation.* Or say it only when nothing was found at all.
5. **Order.** *Recommended: P0 → P1 → P2 → P3, one PR each, P4 once all four have merged.* P1
   alone fixes most of what people will notice. P3 is independent of P1 and P2 and could go first if
   meeting questions matter more to the Field Assist pilots.

## Not in this plan

- Keeping captions, audio or Memory Rewind past the process.
- Telling people apart by voice.
- Moving `saved_notes` into the encrypted conversation store (worth doing; its own change).
- Raising the 200-conversation cap.
- Ranking within the window (Plan FI).
