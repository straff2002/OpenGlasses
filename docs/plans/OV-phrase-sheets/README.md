# Spoken-command phrase sheets (Plan OV)

One file per row of the phrase table: what a speaker of that language says for each everyday
command, written before any of it reaches the app. `en.json` is the English the app listens for
today, copied from the code; thirteen were written from it on 2026-12-24 and Hebrew on 2026-12-26. The plurals,
contractions, "restart…" and "where is" in it were added on 2026-12-25, when phrases began to be
matched as whole words, so that English still hears them.

**No native speaker has read any of them.** Each file says so itself: `uncertain` lists the phrases
its writer doubted, with the reason, and `notes` records regional forms, English entries left out
on purpose, and spellings that depend on the recogniser. A reader starts with those two lists.

Nothing in the app reads these files. They become rows in `CommandPhrases` once the remaining
everyday groups are in the table (Plan [OV](../OV-spoken-commands-in-your-language.md), P1 then P2).

## What a file holds

| Key | Meaning |
|---|---|
| `serves` | The recogniser languages the row is for. |
| `isUnspaced` | The script has no spaces between words, so matching is by character. |
| `questionLeadIns` | Openings that make a sentence a question about a command, not the command. |
| `groups.stop`, `interrupt` | Stop. `interrupt` is looked for anywhere while the assistant talks, so it holds only the barest words. |
| `groups.goodbye` | Ends the conversation; `around`, `thanks`, `ambiguous` and `questionWords` are its matching rules. |
| `groups.photo`, `newTopic` | A picture now; a fresh conversation. |
| `groups.narration…` | Start and stop the running description, and the watching, for blind wearers. |
| `groups.camera…` | A question about something in view, which sends a picture with it. |

## Checking them

```bash
python3 -I docs/plans/OV-phrase-sheets/check-sheets.py
```

It fails on a missing group, a phrase in two commands (in the language or against English), a phrase
that opens another command's phrase, a narration stop inside a narration start, a lead-in that opens
a command, and text not written the way a recogniser writes it. All fifteen files pass. Its
warnings (short phrases matched inside a sentence) are for the reader and fail nothing.

| File | Phrases | Flagged uncertain |
|---|---|---|
| `nl` Dutch, with Flemish forms | 246 | 18 |
| `es` Spanish, Spain and Latin America | 310 | 20 |
| `pt` Portuguese, Brazilian first | 332 | 23 |
| `fr` French, Canadian first | 213 | 20 |
| `it` Italian | 236 | 19 |
| `hu` Hungarian | 206 | 25 |
| `ru` Russian | 286 | 19 |
| `uk` Ukrainian | 287 | 22 |
| `ar` Arabic, standard with Gulf, Egyptian and Levantine forms | 351 | 33 |
| `ur` Urdu | 273 | 35 |
| `he` Hebrew, masculine and feminine forms | 350 | 39 |
| `ko` Korean | 280 | 17 |
| `ja` Japanese | 267 | 21 |
| `zh` Chinese, both scripts, mainland and Taiwan | 412 | 21 |

## What the sheets ask of the matching code

Writing thirteen languages against rules made for English showed where the rules, not the phrases,
are the limit. Each is for the step that moves these groups into the table (P1, built 2026-12-25; what
it leaves for the rows is under *Phases* in the plan).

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
