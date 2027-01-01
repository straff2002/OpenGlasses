# Plan PZ — Māori Names Said as Māori

**Status:** 🚧 P0 built 2027-01-01 (one PR), headless. **No fluent speaker has heard it yet, so no pronunciation here is
confirmed.** That check, a phone run and the cloud voices are owed. P1 not started.
**Track:** Every build.
**Related:** [Plan LO](LO-spoken-manners.md) (which language a reply is in), [Plan PN](PN-murf-and-inworld-voices.md) and
[Plan PP](PP-neutts-on-device-voice.md) (the voices).

## Outcome

An English reply that mentions Whangārei, Taupō, Ngāi Tahu or whānau says them as Māori, with or without the macrons in
the text. Only what the voice is handed changes. The transcript, the captions and the lens keep the written word.

## How a word is recognised

Both a list and spelling rules (`MaoriWordList`, `MaoriPronunciation`):

- **A macron and a Māori spelling** (every syllable ends in a vowel): always Māori.
- **The list**, about 400 places, names, iwi, common words and greetings. It also puts a missing macron back. Names count
  only with a capital. Words that are also English or a name from elsewhere are left out: Mere, Hone, Kia, Kai, Maui.
- **How it starts:** whaka-, whanga- and whare-. The word after Ngāti. "Te" and "ngā" before a Māori word.
- **Only in an English reply.** The Māori words are taken out and the language of the rest is asked.

English words that fit the spelling ("more", "take", "here") are not touched, and a text with no Māori in it comes back
byte for byte the same.

## What each voice is given

| Voice | Form |
|---|---|
| iOS, NeuTTS, Kokoro, ElevenLabs, Gemini | The word with only the letters English misreads changed: Fangāray, Tōpō, Nāti Fātua, Ōhopay |
| xAI, Inworld | Phonetic letters between slashes, as their documents say |
| Murf | The same in quotation marks, as its documents say |
| OpenAI | The word with its macrons: Māori is on its list of languages |
| Gemini Live, OpenAI Realtime | One line in the instructions. They take nothing else |

ElevenLabs reads phonetic letters only on other models than the one the app uses.

## Measured on a Mac

Three iOS voices and two NeuTTS voices said the words, and Apple's New Zealand English speech recognition wrote down what
it heard. That shows whether a word comes out whole and with an "f" or a "w"; it can't say whether it is good Māori.

- **Unchanged text is where it goes wrong**: "whānau" came back as "one hour", Ngāti Whātua as "Gati Watcher", Ngāi Tahu
  as "in gay Tahu", Tāmaki Makaurau as "Tamaki mackerel". Four of the five said Whangārei with a "w".
- **With the letters changed**: Whangārei was heard as "Fangaray" in all five voices, whānau as "Fano", "Thano" or "fan",
  Makaurau as "Makoro", Ngāti Whātua as "Natty Fatua" in most.
- **Some were already close and are handed over as written**: Rotorua, Hemi, Kia ora, Tongariro, Waikato.
- **Still weak**: Whakatāne on the iOS voices, pāua, Kāinga Ora and Aotearoa on some voices.
- **Spelling a word out by syllables** ("Fahng-ah-ray") gave sounds as close or closer, but in pieces. **Phonetic letters on the iOS
  voice** broke words up ("Taupō" came back as "to the board"), so it isn't given them.

## Owed

- **A fluent speaker's check**, by ear, of a before-and-after page of recordings. Questions for them: the "w" in
  Whanganui; "n" for "ng" at the start of a word (English voices can't start one with "ng"); the English "r"; the
  stress; long and short vowels; the macrons in the list, some of which rest on our own knowledge.
- **The cloud voices**: ElevenLabs, Gemini, xAI, Inworld, Murf and OpenAI have not been heard. Nor have Kokoro and the
  live voices.
- A phone, through the glasses.

## P1 — After the speaker's check

Correct what they hear. Then the words their check adds to the list, and phonetic letters for ElevenLabs if its model
changes.
