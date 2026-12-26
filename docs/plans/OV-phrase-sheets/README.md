# Spoken-command phrase sheets (Plan OV)

One file per row of the phrase table: what a speaker of that language says for each everyday
command, and to start and stop a feature (captions, live hints, talk-through). The app's rows are written from these
files, so a correction is made here.
`en.json` is the English the app listens for, copied from the code; thirteen were written from it on
2026-12-24 and Hebrew on 2026-12-26. The plurals, contractions, "restart…" and "where is" in it were
added on 2026-12-25, when phrases began to be matched as whole words, so that English still hears them.

**No native speaker has read any of them.** Each file says so itself: `uncertain` lists the phrases
its writer doubted, with the reason, and `notes` records regional forms, English entries left out
on purpose, and spellings that depend on the recogniser. A reader starts with those two lists.
The phrases, matching rules and mode phrases added on 2026-12-26, when the sheets became rows, are
summed up in the first note of each file. The captions, live hints and talk-through phrases and the
words around them were added on 2026-12-27.

## From a sheet to the app

```bash
python3 -I docs/plans/OV-phrase-sheets/write-rows.py
```

It writes one Swift file per language under `OpenGlasses/Sources/Services/Flow/Phrases`, and
`ShippedModePhrases.swift` for the modes. Never edit those by hand. `PhraseSheetTests` fails when a
row and its sheet differ, and English, which is written by hand in `CommandPhrases`, is held to
`en.json` the same way. Sleep and wake-up phrases are not in the sheets; they are in `CommandPhrases`.

## What a file holds

| Key | Meaning |
|---|---|
| `serves` | The recogniser languages the row is for. |
| `isUnspaced` | The script has no spaces between words, so matching is by character. |
| `questionLeadIns` | Openings that make a sentence a question about a command, not the command. |
| `wordsBefore`, `wordsAfter` | What may stand beside a feature's command, which otherwise has to be everything that was said: any number of the first ("okay, so"), one of the second ("please"). |
| `groups.stop`, `interrupt` | Stop. `interrupt` is looked for anywhere while the assistant talks, so it holds only the barest words. |
| `groups.goodbye` | Ends the conversation; `around`, `thanks`, `ambiguous` and `questionWords` are its matching rules. |
| `groups.photo`, `newTopic` | A picture now; a fresh conversation. |
| `groups.narration…` | Start and stop the running description, and the watching, for blind wearers. |
| `groups.camera…` | A question about something in view, which sends a picture with it. |
| `groups.captions…` | Captions on and off. |
| `groups.hints…` | Live hints on, off, and the last one shown again. `hintsAbout` adds a word to listen for: its phrases hold a gap, "…", where the word is said. |
| `groups.talkThrough…` | Talk-through on and off. `talkThroughJustGo` lets it take each step without asking, so its phrases say so and are never a bare "continue". |
| `modes` | What starts a shipped mode ("modo museu"), by the mode's id. Chinese keeps its own table in the app. |

In a group, `phrases` are found inside what was said, as whole words. The rest are its rules:

| Key | Meaning |
|---|---|
| `whole` | A command only when it is everything said: "para", "хватит", "停". |
| `around` | Words that may stand beside the command: thanks after a goodbye, "please" round a new topic. |
| `questionOpenings` | Openings that make a stop part of a question: "kun je stoppen met…". |
| `notBefore` | What turns the phrase into something else when it follows: "took a photo" in Japanese and Korean. |
| `lastWordMayGoOn` | Korean only: the last word may carry an ending, so "이게 뭐" is also "이게 뭐야". |
| `longestUtterance` | The longest sentence a short camera form counts in: words, or characters without spaces. |
| `thanksMayFollowName` | "Thanks" may come after the assistant's name as well as before it. |
| `articles` | What comes off the front of the word said in a gap: "the", "la". |
| `wordsBefore` | In place of the file's own `wordsBefore`, for a command that allows fewer. English talk-through only. |

## Checking them

```bash
python3 -I docs/plans/OV-phrase-sheets/check-sheets.py
```

It fails on a missing group, a phrase in two commands (in the language or against English), a phrase
that opens another command's phrase, a narration stop inside a narration start, a lead-in that opens
a command, a `whole` word that is another command's, a short camera form over its own limit, a narration
phrase inside a feature's phrase, a gap missing or out of place, a phrase that starts two modes, and
text not written the way a recogniser writes it. All fifteen files pass. Its warnings (short phrases matched inside a sentence)
are for the reader and fail nothing.

| File | Phrases | Flagged uncertain |
|---|---|---|
| `nl` Dutch, with Flemish forms | 392 | 22 |
| `es` Spanish, Spain and Latin America | 474 | 25 |
| `pt` Portuguese, Brazilian first | 548 | 27 |
| `fr` French, Canadian first | 377 | 24 |
| `it` Italian | 374 | 23 |
| `hu` Hungarian | 353 | 29 |
| `ru` Russian | 439 | 24 |
| `uk` Ukrainian | 450 | 27 |
| `ar` Arabic, standard with Gulf, Egyptian and Levantine forms | 524 | 40 |
| `ur` Urdu | 433 | 40 |
| `he` Hebrew, masculine and feminine forms | 550 | 44 |
| `ko` Korean | 531 | 22 |
| `ja` Japanese | 443 | 26 |
| `zh` Chinese, both scripts, mainland and Taiwan | 607 | 26 |

## What the sheets ask of the matching code

Writing thirteen languages against rules made for English showed where the rules, not the phrases,
are the limit. This is how matching stood before P1 changed it (2026-12-25). All eight are dealt with:
1, 2, 5 and 6 in the matcher, 3, 4 and 7 by the rules above, and 8 by giving a Hong Kong Chinese
recogniser English alone, bar sleep and wake-up.

1. **Camera questions are matched inside words, on unprepared text.** `VisionIntentDetector` lowercases
   and looks for the phrase anywhere, so it keeps punctuation and matches inside longer words. A comma
   before "what" (Russian, Ukrainian, Hungarian), a typographic apostrophe or a hyphen (French,
   Italian: 30 camera phrases here carry an apostrophe) stops a match, and short natural words had
   to be left out because they sit inside others: Dutch "dat", "zie", "lees"; Spanish "eso";
   Portuguese "olha"; French "ça", "lis"; Ukrainian "он там". Matching whole words on text
   normalised the way the word groups already are would fix both.
2. **Narration strips the apostrophe that the word groups keep.** Three narration phrases here
   (French, Italian) are written with one and would not match as narration is matched today. One
   normaliser for every group.
3. **Some commands are only safe as the whole of what was said.** The most natural stop word in
   Spanish and Portuguese ("para", also "for"), Russian and Ukrainian ("хватит", "досить"), Italian
   ("basta") and Chinese ("停", with "拍照" for a photo and "取消" for cancel) opens or closes
   ordinary sentences, so each was left out. A wearer who says only that word is not heard. A list
   that counts when it is the entire utterance would let them in.
4. **"Three words or fewer" means nothing without spaces.** The short camera forms need a character
   limit for Japanese and Chinese (about five and four), or the whole utterance.
5. **Narration has to be read before stop**, as it is today. In most of these languages "stop
   describing" opens or ends with the stop word.
6. **Letters a recogniser writes two ways.** Arabic أ/إ/آ and ا, ة and ه, ى and ي, and vowel marks;
   Russian ё and е. The sheets list both spellings where it matters; folding them in the matcher
   would catch more than any list.
7. **"Thanks" then the assistant's name** assumes the name comes last. Japanese puts it first and
   Korean uses either order.
8. **`zh-HK`.** A recogniser set to Hong Kong Chinese normally writes Cantonese, which these Mandarin
   phrases will rarely match.
