# Plan OV — Spoken Commands in Your Language (Dutch first, then each language as it is read)

**Status:** 🚧 P0 built 2026-12-24 and in review as PR 1552, not merged: the table and the parsers
reading it, with no change to what any language matches. P1 (Dutch) onward not started. Two questions
P0 leaves for P1 are under *Phases*. Decisions taken 2026-12-24, all as recommended.
**Track:** Voice, every build.
**Comes from:** a Dutch-speaking blind tester's report, 2026-12-24, and a check of what a Dutch wearer
can actually say. The screens are in Dutch. Most of what the app listens for is English.
**Related:** [Plan ON](ON-go-to-sleep-and-wake-up.md) (sleep and wake phrases in every language, the
table this plan generalises), [Plan LU](LU-private-conversation.md) (decision 5: phrases for a privacy
command ship only once a translation is reviewed), [Plan NP](NP-what-avenkin-calls-you.md) ("call me"
is English only), [Plan EC](EC-ui-localization.md) (the catalog; a native review is owed for every
language), [Plan OH](OH-languages-to-listen-for.md) (captions only, not commands), Plan OU (its new
phrases start life in this plan's table).

## Outcome

A wearer whose phone listens in Dutch says "stop", "tot ziens" or "maak een foto" and the app does what
the English phrase does. English keeps working beside it. Help quotes the phrase in the wearer's
language, and every line the app speaks for itself is in that language too. Dutch is first and is read
by a native speaker before it is called done; the other complete languages follow the same route.

## What exists (checked 2026-12-24, `main` @ `fa5790dd8`)

Read in code.

**The pattern already exists three times.** Sleep and wake phrases (`AssistantSleepPhrases`, 15
languages including Dutch), the experience-recording markers (13 languages including Dutch) and the
unfinished-sentence words each have a table keyed by the recogniser's language, with English accepted
beside it. The recogniser's language comes from `SpeechLocaleResolver` (the setting, then the device
languages, then English).

**Everything else is English.** About 26 groups of phrases, roughly 740 phrases.

| Group | Where | English phrases |
|---|---|---|
| Stop, and stop while the assistant is speaking | `VoiceCommandParser`, `WakeWordService` | 7, plus "stop" forms |
| Goodbye | `VoiceCommandParser` | 13 |
| Take a picture | `VoiceCommandParser` | 8 |
| New topic | `ConversationClassifier` | 12 |
| Scene narration start and stop | `AssistiveRouter` | 26 |
| Captions | `CaptionsControl` | 18 |
| Live hints, talk-through | their own controls | about 60 |
| "Call me…" | `CallMeRequest` | 29 |
| Lens commands (pages, answers, menu, cards, teleprompter) | the `HUD*` parsers | about 360 |
| Approve or deny an action, spend-cap "continue", private conversation | `RemoteActionConsent`, `SpendCapPolicy`, `PrivateStartPhrase` | about 45 |
| Field Assist (procedure answers, evidence review, debrief, send report) | under `FieldAssist/` | about 150 |

- The matching rules are English too: the question lead-ins and sign-off trailers that decide whether
  "stop" was a command or part of a sentence.
- In a live conversation the model ends the session through a tool in any language, but the
  transcript backstop uses the English goodbye list.
- Shipped modes have Chinese wake phrases and nothing for any other language.
- The Dutch wake phrase gets fuzzy matching and two Dutch openers, and no more.

**Lines the app speaks that are still English.** All Scene Narration notices, "Done", "From the phone
camera — …", "… Approve?", the procedure re-asks and the spend-cap lines. They sit in files the
spoken-line guard does not list.

**Help tells Dutch wearers to say English.** The catalog translates the sentence around a phrase and
leaves the phrase: "Of zeg “Start live hints”".

**Review.** Dutch is one of 15 languages the catalog treats as complete. `Scripts/translation-review.py`
exports a language for a reviewer and imports the result. No language has a recorded native review.

**Two earlier decisions pull apart.** Plan ON shipped sleep and wake phrases in every language at
once, unreviewed, with English accepted beside. Plan LU refused to do that for a privacy command.

## Design

### 1. One table, shaped like the one that works

`CommandPhrases`: per recogniser language, the phrases for each command group, the words allowed
around them, and the rules that tell a command from a sentence (question lead-ins, sign-off trailers,
whether the script has no spaces). English is always accepted beside the wearer's language.
`AssistantSleepPhrases` becomes one group in it. A language with no row for a group behaves as it does
today, so nobody loses a command.

The three places that build a parser read it: the app's command parser, the live session's backstop
and the wake listener's stop words. The separate parsers (narration, captions, hints, the lens) each
read their group from the same table instead of holding a list.

### 2. Three tiers, because a wrong match does not cost the same everywhere

| Tier | Groups | Rule |
|---|---|---|
| 1. Everyday control | stop, goodbye, photo, new topic, narration start and stop, and Plan OU's live conversation phrases | Ship for a language when its phrases are written; English beside. A wrong match interrupts or ends something the wearer can start again. |
| 2. Features | captions, live hints, talk-through, "call me", the lens commands | Same rule, after tier 1, a feature at a time. |
| 3. Consent, money, privacy | approve or deny an action, spend-cap "continue", private conversation, send report, procedure answers | Only after a native speaker has read that language's phrases, as Plan LU decided. Until then English only, and the screen says which words to say. |

### 3. Dutch first

- Tier 1 in Dutch, with the Flemish forms where they differ, since the same table serves `nl-NL` and
  `nl-BE`.
- The English-only spoken lines move into the catalog, and their files join the spoken-line guard.
- Help and settings copy stop quoting a phrase inside a translated sentence. The sentence takes the
  phrase as a value from the table, so Dutch help quotes the Dutch phrase.
- Shipped modes get Dutch wake phrases the way they have Chinese ones.
- **The native read.** A Dutch speaker reads three things: the tier 1 phrases (is this what you would
  say, and what else), the lines the app speaks, and the screens a blind wearer meets first (setup,
  the status card, Accessibility settings). The review is recorded in the repository with its date and
  what changed. Dutch is not called done before it.

### 4. Then every complete language

The same three steps per language: phrases written, lines localised (already done by step 3 for all),
native read recorded. A language's row in the plan says which tier it has reached.

### 5. What the recogniser hears

- Check that every dictation engine is told the wearer's language. Two of the cloud engines appear to
  be sent none.
- A phrase the recogniser commonly mishears goes into the table as a heard form, the way the wake
  phrase has alternates.

## Phases

| Phase | What | PR |
|---|---|---|
| P0 | `CommandPhrases`, the sleep table folded in, the three parser call sites, per-language matching rules; English behaviour unchanged | one |
| P1 | Dutch tier 1, Dutch mode wake phrases, the English-only spoken lines into the catalog and the guard, help copy taking phrases as values | one, plus its catalog sync |
| P2 | The Dutch native read, recorded; corrections | docs and a small fix |
| P3 | Tier 2 in Dutch, a feature at a time | one each |
| P4 | Tier 1 for each other complete language, each with its read | one per batch |
| P5 | Tier 3, language by language, only after its read | one each |

Two questions P0 leaves for P1. A stop is never demoted by a question lead-in today, and a test pins
that, so "kun je stoppen met…" needs a rule of its own. And each phrase is judged by its own
language's rules, so an English lead-in does not demote a Dutch phrase: "how do I say tot ziens" would
count as a goodbye.

## Tests

- English: every existing phrase test passes unchanged against the table.
- Each language's row: no phrase is shared between two commands, no phrase is a prefix of another
  command's, and stop forms still beat start forms.
- English is matched whatever the recogniser's language.
- A language with no row for a group matches what it matches today.
- Tier 3 matches nothing in a language whose read is not recorded.
- The spoken-line guard lists the narration, done-cue, consent, procedure and spend-cap files.
- No catalog string holds a command phrase inside a sentence: phrases reach copy as values.
- Dutch cases for stop inside a question ("kun je stoppen met…") and a sign-off at the end of a
  sentence.

## Check on a phone

Phone and recogniser in Dutch. Say the Dutch for stop while it is speaking, take a picture, start and
stop narration, say goodbye in a live conversation. Then the same in English. Read the Dutch help for
one feature and say the phrase it quotes.

## Decisions taken (owner, 2026-12-24, as recommended)

1. **Tier 1 ships in a language before its native read, with English accepted beside it**, as Plan ON
   did. Tier 3 waits for the read, as Plan LU decided. What a wrong match costs settles which rule
   applies.
2. **Dutch is read by the testers who reported this**, who are Dutch speakers and VoiceOver users. The
   owner asks them, with the review sheet.
3. **The lens commands come last in tier 2**, and only for languages with wearers on display glasses.
   They are half of all the phrases and serve the fewest people.
4. **Field Assist phrases stay out of this plan** until a partner works in another language. Procedure
   answers are tier 3 by nature.

## Not in this plan

- Translating the screens. The catalog is complete for Dutch; this plan only has it read.
- The wake phrase itself. A wearer can already set their own, in any language.
- What the model understands. It already answers in the language spoken to it.
- Captions and translated captions (Plan OH).
