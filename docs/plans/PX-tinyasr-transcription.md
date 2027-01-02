# Plan PX — Transcription in the Languages Apple Leaves Out

**Status:** 🚧 P0 built 2027-01-01 (one PR), headless. A run on a phone (speed, heat, a real meeting) and the catalog
sync are owed. P1–P3 not started.
**Track:** Every build.
**Related:** [Plan PH](PH-one-recordings-library.md) (the recordings), [Plan PP](PP-neutts-on-device-voice.md) (the same kind
of pinned download).

## Outcome

Someone whose language Apple's recording transcriber lacks can turn a saved recording into text on the phone, for a
download of about 35 MB, with no key and nothing sent anywhere. That is Arabic, Czech, Dutch, Hebrew, Hungarian,
Polish, Russian and Ukrainian.

Before this, those recordings needed a Deepgram key. Two things were wrong as well: the app told them to download a
model that has none of the eight languages, and once it was there it wrote the recording down as another language.

## Decisions

1. **TinyASR, as an optional download** (owner, 2027-01-01), for recordings first.
2. **Only the eight languages compared with Apple's own recogniser.** The same models hold more.
3. **Apple's dictation engine is not used for recordings.** It did worse in all eight and leaves words out without
   saying so.
4. **The order is Deepgram if the wearer chose it, Apple, TinyASR, SenseVoice.** SenseVoice is asked only for a language
   it has.
5. **The engine's source is not changed.** Four fixes for speech lost at the edges of a recording were tried and
   measured. Three changed next to nothing. The fourth, a little silence before the first word, helped recordings that
   start mid-word and did harm in noise.
6. **Our own small interface to it.** An internal error ends that transcription and not the app. One thread, so the
   phone stays cooler, and no live mode.
7. **The models come from their publisher at a fixed version**, each checked against a pinned digest.

## What P0 changed

- `Vendor/TinyASR`: the engine as a committed framework (under 1 MB on the phone), its pin, and the script that builds it.
  Rebuilt 2027-01-02: Xcode 27.3 would not link the first one into an app, because stripping it after linking had left
  its string table off an 8-byte boundary. The linker now leaves the symbols out, and the script checks that an app links
  against both slices.
- `TinyASRModelBundle` (the six models, their languages and digests) and `TinyASRTranscriber` (the words, and the
  lines they make: a line ends with a sentence, at a pause, or after 20 seconds).
- `RecordingTranscriber`: the order above, and a reason that fits the language when nothing is ready.
- A recording with no transcript offers the download, and is transcribed once it is there. Settings lists it under
  Speech Recognition, where it can be removed.
- The credits and the component list.

## Measured on a Mac, not on a phone

Wrong, missing or added words per 100, in read-aloud sentences joined into one file of 11 to 14 minutes for each
language. "Noisy" is the same file with noise added.

| Language | TinyASR | Apple dictation | TinyASR, noisy | Apple dictation, noisy |
|---|---|---|---|---|
| Arabic | 5.5 | 25.6 | 7.3 | 34.6 |
| Czech | 8.3 | 17.4 | 11.7 | 36.1 |
| Dutch | 12.1 | 24.7 | 25.4 | 56.7 |
| Hebrew | 21.9 | 37.1 | 27.9 | 51.6 |
| Hungarian | 13.4 | 22.6 | 16.4 | 29.3 |
| Polish | 8.7 | 17.3 | 17.2 | 42.2 |
| Russian | 7.0 | 14.2 | 10.2 | 28.6 |
| Ukrainian | 6.8 | 15.7 | 9.3 | 28.1 |

- The app's own code, from the download to the lines, gave 8.6 in Polish and 5.3 in Arabic on the clean files.
- It uses 110 to 140 MB of memory.
- Two of 60 short noisy Dutch clips came back with no words.
- Cancelling stops it within a quarter of a second. Of 24 damaged models, all were refused.

Not measured: a phone, several people talking, a far microphone, accents.

## Owed

- On a phone: a real recording of an hour in one of the languages, with the time it takes, the heat and the battery.
- The catalog sync for the new text.

## Later phases

- **P1, dictation.** The same models as a choice for normal speech recognition in the eight languages. Each thing said
  is read once the wearer stops talking, so the engine's live mode is not needed. The wake word stays as it is. Waits
  for P0's speed on a phone: a reply cannot start until the words are there.
- **P2, job recordings.** Field Assist's recorded parts use SenseVoice alone, whatever the language.
- **P3, a language for each recording**, for someone whose meetings are not in the phone's language, and more languages
  from the same models once they are compared.
- **Not planned: live captions.** The engine's live mode keeps using more memory the longer it runs.
