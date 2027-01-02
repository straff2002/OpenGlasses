# Plan OV — Spoken Commands in Your Language (every catalog language at once, each read as a reader comes)

**Status:** 🚧 P0 merged 2026-12-25 (PR 1552): the table and the parsers reading it. P1 merged
2026-12-25 (PR 1571): questions that need the camera, new topic and scene narration
read the table in the recogniser's language, as English rows, with the eight changes to the matching
code (section 3) and the two questions P0 left settled (under *Phases*). P2 merged 2026-12-26 (PR 1609):
tier 1 is in the app for all fourteen rows, Hebrew included, written from
[the sheets](OV-phrase-sheets/README.md) (4,169 phrases, 332 flagged doubtful by their writers), and
shipped modes start by a phrase in each language. P5 started 2026-12-27: captions are turned on and off
in fourteen rows (748 phrases, PR 1625), live hints and talk-through answer in them too (1,578
phrases, PR 1626), and so do the lens commands (4,425 phrases). That is all of P5 but "call me", which
waits for [Plan NP](NP-what-avenkin-calls-you.md) P1 (below). Czech joined on 2026-12-27 as the
fifteenth row and Hindi as the sixteenth, both with all of these, and German and Polish on 2026-12-28 as the
eighteenth and nineteenth, after Cantonese. Swedish, Danish, Norwegian, Finnish, Thai, Indonesian and Malay
followed on 2027-01-01 as the twentieth to twenty-sixth, with all of these, and te reo Māori as the
twenty-seventh; no iPhone recogniser hears it, so its row is read only while ElevenLabs is the Recognizer.
On 2027-01-02 a Korean report showed "what am I looking at" answered without a picture: Korean, Japanese,
Arabic, Malay and te reo Māori did not hear it, and now do, and a test asks it in every language the app is
translated into. **No native speaker has read any of it**,
and it has not been tried on a phone or on glasses. P3's help copy followed on 2026-12-27: where a setting
or a help page says what to say, all eighteen translations quote a phrase the app hears (below). Next are
P3's spoken lines, and P4 as each reader comes. Revised 2026-12-24
(owner): questions that need the camera join the first phase, and every catalog language is written at
once instead of Dutch first. Decisions taken 2026-12-24, all as recommended.
**Track:** Voice, every build.
**Comes from:** a Dutch-speaking blind tester's report, 2026-12-24, and a check of what a Dutch wearer
can actually say. The screens are in Dutch. Most of what the app listens for is English. A Brazilian
Portuguese speaker reported the same day that a question such as "what is this" brings the camera in
only when it is asked in English, and offered to test Portuguese phrases.
**Related:** [Plan ON](ON-go-to-sleep-and-wake-up.md) (sleep and wake phrases in every language, the
table this plan generalises), [Plan LU](LU-private-conversation.md) (decision 5: phrases for a privacy
command ship only once a translation is reviewed), [Plan NP](NP-what-avenkin-calls-you.md) ("call me"
is English only), [Plan EC](EC-ui-localization.md) (the catalog; a native review is owed for every
language), [Plan OH](OH-languages-to-listen-for.md) (captions only, not commands), Plan OU (its new
phrases start life in this plan's table).

## Outcome

A wearer whose phone listens in Dutch says "stop", "tot ziens" or "maak een foto" and the app does what
the English phrase does, and "wat is dit" brings the camera in the way "what is this" does. The same
holds in every language the screens are translated into. English keeps working beside it. Help quotes
the phrase in the wearer's language, and every line the app speaks for itself is in that language too.
A language is called done only once a native speaker has read it.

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
| Questions that need the camera ("what is this", "read this", "is that…") | `VisionIntentDetector`, through `SmartCameraPolicy`; a second, shorter list in `ConversationClassifier` | about 100 in three lists |
| New topic | `ConversationClassifier` | 12 |
| Scene narration start and stop | `AssistiveRouter` | 26 |
| Captions | `CaptionsControl` | 18 |
| Live hints, talk-through | their own controls | about 60 |
| "Call me…" | `CallMeRequest` | 29 |
| Lens commands (pages, answers, menu, cards, teleprompter) | the `HUD*` parsers | about 360 |
| Approve or deny an action, spend-cap "continue", private conversation | `RemoteActionConsent`, `SpendCapPolicy`, `PrivateStartPhrase` | about 45 |
| Field Assist (procedure answers, evidence review, debrief, send report) | under `FieldAssist/` | about 150 |

- **The camera follows English.** In ordinary voice mode a question brings a picture with it only when
  it contains one of the detector's English phrases; "o que é isto" or "wat is dit" sends none. The
  system prompt tells the model a photo "will be captured and sent to you automatically" and never to
  say it lacks camera access, which in another language is not so. The model can still call a camera
  tool itself; how often it does in another language is not measured. The classifier's shorter list
  has six Chinese entries and no other language. (The first inventory missed this group; added
  2026-12-24.)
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
| 1. Everyday control | stop, goodbye, photo, questions that need the camera, new topic, narration start and stop, and Plan OU's live conversation phrases | Ship for a language when its phrases are written; English beside. A wrong match interrupts or ends something the wearer can start again. |
| 2. Features | captions, live hints, talk-through, "call me", the lens commands, a procedure's step words (next, back, repeat) and "what was that" after a quiet turn | Same rule, after tier 1, a feature at a time. |
| 3. Consent, money, privacy | approve or deny an action, spend-cap "continue", private conversation, send report, procedure answers (yes, no, a number) | Only after a native speaker has read that language's phrases, as Plan LU decided. Until then English only, and the screen says which words to say. *Changed 2026-12-30 (owner) for approvals: yes, no and always, in every row (below).* |

### 3. Every catalog language at once

Revised 2026-12-24 (owner): the phrases are written for every language at once, the way a catalog sync
is, instead of Dutch first.

- **Which languages.** The fifteen the catalog holds in full: Spanish (Spain and Mexico), Canadian
  French, Italian, Brazilian Portuguese, Dutch, Hungarian, Russian, Ukrainian, Arabic, Urdu, Korean,
  Japanese and Chinese in both scripts. The table is keyed by language, so that is thirteen rows:
  one Spanish row and one Chinese row each serve two catalog entries, the Dutch row serves `nl-NL` and
  `nl-BE` with the Flemish forms where they differ, and the French and Portuguese rows hold the
  European forms beside the Canadian and Brazilian ones. Hebrew, the sixteenth catalog language,
  joined on 2026-12-26 with its own sheet (masculine and feminine forms) and is the fourteenth row.
  Czech, the seventeenth, joined on 2026-12-27 the same way and is the fifteenth. Hindi, the
  eighteenth, joined the same day and is the sixteenth: it holds the familiar and polite forms, in
  Devanagari, which is what `hi-IN` writes. iOS's two Hindi recognisers that write Latin letters
  (`hi-Latn`, `hi-IN-translit`) hear the English phrases only. German and Polish joined on
  2026-12-28 with their own sheets and are the eighteenth and nineteenth rows (Cantonese is the
  seventeenth, below). The German row holds Austrian and Swiss forms. No native speaker has read either.
- **What is written.** Tier 1 and its matching rules: the question lead-ins, the words allowed after a
  goodbye, thanks to the assistant by name, and the sign-offs that are also ordinary words. Not a
  word-for-word translation: what a speaker of the language says to do the thing, and what a
  recogniser in that language writes down.
- **Who writes it.** Translation agents, several languages in parallel, each producing one sheet per
  language. A script checks every sheet against the table's rules before any of it reaches the app: no
  phrase shared between two commands, none that opens another command's phrase, none that collides
  with the English beside it.
- **Questions that need the camera** are written with the same care as commands, in the other
  direction. The detector matches inside a sentence and leans towards taking a picture, so a phrase
  that is also an everyday word in the language turns the camera on for ordinary talk. Where the
  English list has one ("that is"), the sheet says so and keeps the nearest form that points at a
  thing.
- **Unread, with English beside it** (decision 1). A row ships once it is written and checked. Tier 3
  still waits for its read.
- The English-only spoken lines move into the catalog, and their files join the spoken-line guard.
- Help and settings copy quotes the phrase of its own language. *Changed 2026-12-27:* the phrase stays
  inside the translated sentence and a test holds it to the table, where the plan had the sentence take
  it as a value. Most languages wrap it in grammar or their own quotation marks, and which phrase reads
  best differs by sentence. `SpokenPhrasesInAppTextTests` fails when a translation quotes something its
  recogniser does not hear, and when a new string quotes a command and is on neither of its lists.
  Before it, 18 strings quoted the English word in most languages, or a phrase nothing listened for
  (Spanish "Alto", Dutch "wat is nieuw"). It follows the app's language: someone who sets the recogniser
  to another one reads the app language's phrase.
- Shipped modes get wake phrases in each language the way they have Chinese ones.

**Written 2026-12-24.** The thirteen sheets, the English they were written from and the checker are in
[`OV-phrase-sheets/`](OV-phrase-sheets/README.md). Writing them showed where the rules, made for
English, are the limit, and P1 changes them before the rows go in (built 2026-12-25):

- Questions that need the camera are matched inside words, on text that still has its punctuation. A
  comma, a typographic apostrophe or a hyphen stops a match, and short natural words were left out
  because they sit inside others. Match whole words on text normalised as the word groups are, and
  use one normaliser for narration too (it strips the apostrophe the word groups keep).
- Some commands are only safe as the whole of what was said: "para" in Spanish and Portuguese,
  "хватит" and "досить", "basta", "停". Each was left out, so a wearer who says only that word is
  not heard. A list that counts when it is the entire utterance lets them in.
- "Three words or fewer" means nothing in a script without spaces: Japanese and Chinese need a
  character limit.
- Narration stays read before stop, letters a recogniser writes two ways are folded (Arabic alef and
  ta marbuta forms, Russian ё), "thanks" may follow the assistant's name as well as precede it, and
  Hong Kong Chinese, which a recogniser writes as Cantonese, is not served by the Mandarin row.

### 4. The native read, a language at a time

A native speaker reads three things: the tier 1 phrases (is this what you would say, and what else),
the lines the app speaks, and the screens a blind wearer meets first (setup, the status card,
Accessibility settings). The review is recorded in the repository with its date and what changed, and
sets the row's read date. A language is not called done before it, and the plan keeps a line per
language saying which tier it has reached and whether it is read.

Two readers have offered: the Dutch-speaking testers who reported this, and a Brazilian Portuguese
speaker. Those two languages are read first.

### 5. What the recogniser hears

- Check that every dictation engine is told the wearer's language. Two of the cloud engines appear to
  be sent none.
- A phrase the recogniser commonly mishears goes into the table as a heard form, the way the wake
  phrase has alternates.

## Phases

| Phase | What | PR |
|---|---|---|
| P0 | `CommandPhrases`, the sleep table folded in, the three parser call sites, per-language matching rules; English behaviour unchanged | one |
| P1 | The remaining tier 1 groups into the table as English rows (questions that need the camera, new topic, narration start and stop), each reader taking the recogniser's language, with the matching changes section 3 lists; what English matches is unchanged except where a test says so | one |
| P2 | Tier 1 written for all fourteen rows by translation agents and checked by script ([the sheets](OV-phrase-sheets/README.md)), then added as rows; mode wake phrases per language | one (no strings, so no catalog sync) |
| P3 | The English-only spoken lines into the catalog and the guard; help copy taking phrases as values | one, plus its catalog sync |
| P4 | Native reads, recorded as each reader finishes: Dutch and Brazilian Portuguese first; corrections | docs and a small fix each |
| P5 | Tier 2, a feature at a time, all rows | one each |
| P6 | Tier 3, language by language, only after its read. Approvals first, in every row at once (owner, 2026-12-30) | one each |

Two questions P0 left, settled in P1:

- **A stop inside a question.** A question lead-in still never demotes a stop, in any language. A
  language lists the few openings that make one a question beside its stop phrases
  (`questionOpenings`, "kun je stoppen met"); a longer stop phrase that runs past the opening still
  stops, and while the assistant is speaking the openings are not read at all. English lists none.
- **An English lead-in before another language's phrase.** It demotes the phrase, so "how do I say
  tot ziens" is a question. Another language's lead-ins never touch the English phrases.

What P1 left for the rows, all taken up in P2 (below):

- The sheets have no list of commands that count only as everything said ("para", "хватит", "停"), and
  the ones left out are named in each sheet's notes. They go in a set's `whole`.
- A new topic has to be the whole command, as in English, and the sheets list no words allowed around
  it. Without them "nieuw onderwerp graag" is not one.
- The short camera forms need their limit (`longestUtterance`): three words, five characters for
  Japanese, four for Chinese. One Japanese short form, "スキャンして", is six characters, so it needs a
  limit of six or a place among the questions. Japanese and Korean set `thanksMayFollowName`.
- `zh-HK` heard English alone, bar sleep and wake-up, which the Chinese row already served there.
  Since 2026-12-27 it has a Cantonese row (`yue`), the seventeenth, in both scripts, for every
  Cantonese recogniser (`zh-HK`, `yue-*`, `zh-MO`). It keeps the Mandarin sleep and wake-up phrases.

What P2 settled (2026-12-26):

- **The sheets are the source.** `write-rows.py` writes each row's Swift from its sheet and a test
  fails when the two differ, so a native reader's correction is made in one place.
- **Commands that are only the whole of what was said** are in: "para", "chega", "basta", "хватит",
  "досить", "停", "די", "بس". Inside a sentence they are ordinary words and do nothing.
- **What follows can undo a photo.** Japanese, Korean and Hebrew say "took a photo", "may I take a
  photo" or "film me a video" with the command's own words first. A set lists what may not follow it
  (`notBefore`).
- **Korean endings.** P1's whole words lost "이게 뭐야" for "이게 뭐". For the groups found anywhere in a
  sentence, a Korean phrase's last word may run on (`lastWordMayGoOn`).
- **The assistant's name in the recogniser's script.** "아벤킨 고마워" and a stop after the name are heard
  when the name is set in Latin letters.
- **Every reader takes the recogniser's language**: the finished turn, stop while the assistant speaks,
  the live session's backstop, the camera question, narration and new topic. One needed a fix: the
  live backstop's six-word limit let any length of Japanese or Chinese through as one word, so it
  now also counts characters (fourteen).
- **Modes.** A shipped mode answers to its phrases in the running recogniser's language, beside its
  English and Chinese ones, and a phone lists its own language's first.
- **Left out on purpose.** A word that is a command in one sentence and ordinary talk in many others
  stays out, named in its sheet's notes.

What P5 settled for captions (2026-12-27), which the next features take up:

- **Everything that was said.** Captions are a command only as the whole turn, as before. What may stand
  beside one is a row's own `wordsBefore` (any number: "okay, so") and `wordsAfter` (one: "please"), not
  each phrase's, so a reader corrects them once. English keeps the fillers it had.
- **One change in English.** "Captions on 2" used to count, because the old parser dropped digits; it no
  longer does.
- **Left out on purpose.** "Para los subtítulos" and "para as legendas" are also "for the subtitles", and
  "plus de sous-titres" is both "more" and "no more". In Arabic the everyday word for subtitles,
  "الترجمة", is also "translation", which the app does too: only the written term and the borrowed
  "الكابشن" are listed, and a reader should say what people would say.
- German and Polish had no sheet, so captions there stayed English until 2026-12-28, when both got one.

What it settled for live hints and talk-through (2026-12-27):

- **A gap in a phrase.** "Hint me about …" names a word to listen for, and in Japanese, Korean and Urdu
  the word comes before the verb. A phrase may hold one gap, "…", anywhere in it; what was said there
  comes back as the recogniser wrote it, without an article or a particle written against it.
- **The word has to stay in its plain form.** Captions are searched for a keyword exactly as it was
  given, so in Hungarian, Russian and Ukrainian the phrases name it after "word" ("следи за словом
  гарантия"). "Подскажи про гарантию" is left to the assistant: it would only ever find "гарантию".
- **"Just go" says "without asking".** It lets talk-through take a step unasked, so no language lists a
  bare "continue" or "go on" for it, which are step words. English keeps the four phrases it had.
- **English is unchanged**, down to the "yeah" and "please" talk-through never allowed before a command.
- A yes or no to a step talk-through proposes is still English: those are procedure answers, tier 3.
- **A keyword is found in Japanese, Chinese and Korean too.** It used to be matched only as a whole word
  between spaces, so one added by voice was never heard inside a sentence. Fixed on its own, for typed
  keywords as well (PR 1627, merged 2026-12-27).

What it settled for the lens commands (2026-12-27):

- **All fourteen languages** (owner, 2026-12-27), in place of decision 3's "only for languages with
  wearers on display glasses".
- **Each word is written once.** "Next" belongs to seven commands. A sheet gives the word, and one recipe
  shared by every language says which commands it is part of, so a reader corrects it in one place.
- **Commands may share a phrase when they are never listened for at once.** "Next" on a task card and on
  an answer is not a clash. Within what is on the lens, and against what is heard whatever is on it (the
  menu, the day, the answer shown again), no phrase is in two commands.
- **"Stop" on the teleprompter is the stop word**, in every language, as in English: the lens is asked
  before the everyday commands are.
- **A place or a drawing is named in a gap** ("zoom in on …", "the … diagram"). Only the places and
  positions a page has are taken, so "zoom in on the wiring" still goes to the assistant.
- **A row is named in one or two words**, and in Japanese and Chinese in no more than ten characters.
- **English is unchanged but for three things:** "right-hand" and "right hand" are the same word, "the one
  at the the top" is forgiven its second "the", and a day's card takes one "please" after it, not several.
- **Left in English, tier 3:** a procedure's spoken answers and the replies to cards read aloud. Both used
  the lens's parsers and now ask them for English. *Changed the same day for a procedure's step words, below.*

What it settled for a procedure's step words and "what was that" (2026-12-27, owner):

- **Next, back and repeat are heard in every row, before a native read.** They move between steps and
  say a step again. None of them records anything, and a wrong match is undone by saying the other one.
- **An answer is still English: yes, no and spoken number words.** A yes puts a reading on the record, so
  it stays tier 3 and waits for the read. Digits are read as they always were.
- **"Done" is not in the step words.** On a step that asks yes or no it is the answer in English, so it is
  read after the answers, as before.
- **"What was that" is heard in every row** in the half minute after a quiet turn, and as all that was
  said. That is why some languages can list a bare "say it" there.
- **"Say that again" belongs to three listeners on purpose** (the answer on the lens, the step, the reply
  that was not said), because it asks each for the same thing.
- The five strings that quote these words quote the ones their language hears, held by the same test.

What approvals settled (2026-12-30, owner: "yes, no and always", in every language):

- **An approval is answered in the wearer's language or in English**: yes, no, always, and always for the
  whole home. The card already said "sí" or "oui" in fifteen languages while only English was heard.
- **Every language is on at once, before its native read** (owner, 2026-12-30), in place of the wait
  under tier 3 and decision 1. No native speaker has read these words yet; they are read in P4 with
  the rest, and a correction is made in the sheet.
- **An answer is everything that was said**, bar a "please" or "thanks". Talk with a yes in it approves
  nothing, and a yes beside a no ("да нет", 是不是) is no answer.
- **A yes that sounds like a no is left out**: Japanese うん, beside ううん.
- **"Don't ask again" is an always only after a yes, and "stop asking" is no answer** (2026-12-30). Said
  alone, either can come from someone who has had enough, and it must not send the message. The first is
  in each sheet under `afterYes`.
- **No phrase can be read as two answers**, in its own language or as the English heard beside it. The
  sheets' checker and a test both hold this.
- **The card's hints and its buttons are answers too.** Each hint quotes its own language's words, and a
  button read aloud counts, held by a test.
- The words are in each sheet under `approval`. A procedure's yes and no, the job number and the photo
  review still take English only.

**"Call me" has nothing to translate yet.** `CallMeRequest` finds the request, but its only reader is
the memory nudge, which looks for English sentences alone, so a phrase in another language would
change nothing. The part of Plan NP that makes the proposal without the model (P1) is not built, and its
decision 8 keeps the parser English. It joins the table when P1 is built, if the owner then changes that
decision.

## Tests

- English: every existing phrase test passes unchanged against the table.
- Each language's row: no phrase is shared between two commands, no phrase is a prefix of another
  command's, and stop forms still beat start forms.
- English is matched whatever the recogniser's language.
- A language with no row for a group matches what it matches today.
- Tier 3 matches nothing in a language whose read is not recorded, bar approvals.
- The spoken-line guard lists the narration, done-cue, consent, procedure and spend-cap files.
- Every command a catalog string quotes is one its language's recogniser hears.
- Dutch cases for stop inside a question ("kun je stoppen met…") and a sign-off at the end of a
  sentence.
- A question that needs the camera brings it in each language, and a sample of ordinary sentences
  in that language does not.

## Check on a phone

Phone and recogniser in Dutch. Say the Dutch for stop while it is speaking, take a picture, ask what
something in front of you is and hear an answer about it, start and stop narration, say goodbye in a
live conversation. Then the same in English. Read the Dutch help for
one feature and say the phrase it quotes.

## Decisions taken (owner, 2026-12-24, as recommended)

1. **Tier 1 ships in a language before its native read, with English accepted beside it**, as Plan ON
   did. Tier 3 waits for the read, as Plan LU decided. What a wrong match costs settles which rule
   applies. *Changed 2026-12-30 (owner): the answers to an approval no longer wait. The rest of tier 3
   does.*
2. **Dutch is read by the testers who reported this**, who are Dutch speakers and VoiceOver users. The
   owner asks them, with the review sheet. Brazilian Portuguese is read by the speaker who offered
   (added 2026-12-24).
3. **The lens commands come last in tier 2**, and only for languages with wearers on display glasses.
   They are half of all the phrases and serve the fewest people. *Changed 2026-12-27 (owner): still last,
   but in all fourteen languages.*
4. **Field Assist phrases stay out of this plan** until a partner works in another language. Procedure
   answers are tier 3 by nature. *Changed 2026-12-27 (owner): a procedure's step words are in, as tier 2.
   Its answers still wait.*

5. **Every catalog language is written at once, by translation agents, not Dutch first** (owner,
   2026-12-24). It follows from decision 1: tier 1 ships unread with English beside it, so nothing is
   gained by holding fourteen languages back for the first one's read.
6. **Questions that need the camera are tier 1 and in the first written phase** (owner, 2026-12-24).
   Without them the glasses' main use works in English only.

## Not in this plan

- Translating the screens. The catalog is complete for Dutch; this plan only has it read.
- The wake phrase itself. A wearer can already set their own, in any language.
- What the model understands. It already answers in the language spoken to it.
- Captions and translated captions (Plan OH).
