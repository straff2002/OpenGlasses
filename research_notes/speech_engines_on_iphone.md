# Which speech recogniser on the iPhone: Parakeet or Apple's?

Measured 2026-12-20 on an iPhone Air (iOS build 24D5036h, a beta) with `Scripts/speech-engine-bench`.
Nothing here ships. **The clips are synthetic voices, so this narrows the choice and does not settle it.**

## Recommendation

| Where | Use | Why |
|---|---|---|
| Job questions and dictation | **Parakeet Ultra**, if real recordings agree | 13 to 21 points more codes right than Apple's on-device engines, as fast, and it writes numbers as digits |
| Live captions | Stay with `SpeechAnalyzer` | Ultra and v3 were tested on whole utterances and give no running text. The small streaming model does, but hears codes worse |
| Deciding the speaker has finished | Keep the app's silence wait | The small model either cuts in early or misses the end too often |
| Arabic, Japanese, Korean, Urdu, Chinese | Keep what the app has | Parakeet does not cover them |

Do not build it yet. First record real job speech (below). Ultra should stay ahead there, above all
through the glasses mic and in noise.

## Codes, model numbers and values right

360 clips: 45 technician phrases, four accents, clean and at 5 dB signal to noise, with room sound
before and after the speech as a microphone would deliver it. 28 of the phrases contain a code, model
number or value, 216 per condition. "Right" means the digits can be found in the transcript after number words are turned
into digits, for every engine alike. "As written" skips that step.

| Engine | Clean | Noisy | Clean, as written | Noisy, as written | Word errors, clean / noisy |
|---|---|---|---|---|---|
| **Parakeet Ultra** | **97.7 %** | **90.7 %** | 97.7 % | 90.7 % | 16.6 / 19.5 % |
| Parakeet TDT 0.6B v3 | 97.7 % | 84.7 % | 87.0 % | 83.8 % | 20.0 / 21.9 % |
| v3 with 100 job terms as hints | 90.3 % | 76.4 % | 70.8 % | 71.8 % | 18.5 / 22.7 % |
| `SFSpeechRecognizer`, on-device | 81.0 % | 73.1 % | 81.0 % | 73.1 % | 27.0 / 35.0 % |
| the same with the app's word list | 80.6 % | 69.9 % | 80.6 % | 69.9 % | 27.2 / 35.1 % |
| the same with every fault code too | 81.0 % | 71.3 % | 81.0 % | 71.3 % | 27.0 / 35.0 % |
| `SpeechAnalyzer`, with or without a list | 77.8 % | 77.3 % | 77.8 % | 77.3 % | 24.4 / 32.3 % |
| Parakeet EOU 120M, 320 ms | 77.3 % | 67.1 % | 0 % | 0 % | 36.5 / 43.9 % |
| Parakeet EOU 120M, 160 ms | 68.1 % | 54.2 % | 0 % | 0 % | 45.4 / 49.3 % |

- **The lead over Apple is not chance.** Resampling whole phrases, Ultra beats each Apple version by 13
  to 21 points, and the 95 % range never falls below 7.
- **Ultra against v3:** level on clean clips, 6 points ahead in noise (2 to 12). On clips cut tight to the
  speech v3 was 2 points ahead when clean and Ultra 4 ahead in noise. The case for Ultra is noise, and
  that it wrote every number it heard as digits; v3 spelled some out ("ten point two"), so the app
  would have to convert them.
- **By accent** (Australian, British, Indian, American): Ultra 97, 97, 93, 93 %; `SpeechAnalyzer` 78, 82,
  85, 75 %.
- **Where they fail:** mostly "code E240" heard as "Cody 240". Ultra does this too, less often.
- **The clips cut tight to the speech** give the same order: Ultra 96.3 / 88.9 %, v3 98.6 / 84.7 %,
  `SpeechAnalyzer` 79.2 / 74.1 %, `SFSpeechRecognizer` 78.7 / 73.1 %.
- **80 clips with a pause in the middle:** Ultra and both Apple engines got every code right, v3 96 to 100 %.

## Speed, memory, heat, size

Time is from the end of the audio to the final text, at speaking speed (24 clips).

| Engine | Final text, median / 90th | App memory peak, of which Neural Engine | Download |
|---|---|---|---|
| Parakeet Ultra | 0.10 / 0.13 s | 0.88 GB / 0.61 GB | 632 MB |
| Parakeet v3 | 0.10 / 0.14 s | 0.75 GB / 0.47 GB | 483 MB |
| Parakeet EOU 120M | 0.02 / 0.02 s | 0.47 GB / 0.20 GB | 448 MB for both chunk sizes |
| `SpeechAnalyzer` | 0.09 / 0.10 s | runs in Apple's process, not visible | none of ours |
| `SFSpeechRecognizer` | 0.05 / 0.07 s | runs in Apple's process, not visible | none of ours |

About 0.25 GB of each Parakeet peak is the bench itself (clips held in memory).
- **Heat:** at speaking speed the phone stayed at nominal or fair. Hundreds of clips back to back, while
  charging, took it to serious with every engine, Apple's included.
- **First use:** loading after an install took 14 s for Ultra, 18 s for v3 and 6 s for EOU, while iOS
  prepares the model for the Neural Engine. Later loads took 0.1 to 0.4 s.
- **App size:** about 3 MB of code.

## Does the Neural Engine leave the graphics chip free?

**Yes at speaking speed, no when run nonstop.** Gemma 4 E2B (4-bit) wrote text throughout, alone and
beside a recogniser in alternating turns of a few seconds. Change in Gemma's speed, each turn set
against the turns alone on either side so that warming cancels out:

| Beside | At speaking speed | Nonstop | Recogniser's own delay at speaking speed |
|---|---|---|---|
| Parakeet Ultra | -1 % | -45 % | 0.09 s |
| Parakeet v3 | +1 % | -40 % | 0.09 s |
| Parakeet EOU 320 ms | +1 % | -48 % | 0.02 s |
| `SpeechAnalyzer` | -1 % | -38 % | 0.07 s |
| v3 with its encoder on the graphics chip | -11 % | -64 % | 0.55 s |

- Core ML plans all but 4 of the 1,385 operations in the v3 and Ultra encoders for the Neural Engine.
- This is no reason to leave Apple: its recogniser does not slow Gemma either.
- **Heat matters far more.** Gemma alone started near 43 tokens a second and was down to 12 to 22 after
  about a minute of continuous writing. The figures are medians of 4 or 5 short turns, so read single digits as "about none".
- The nonstop runs were on a phone already hot. In an earlier run v3 nonstop on a cooler phone cost
  nothing (34.4 against 33.9 tokens a second), so part of that loss is the shared heat limit.
- App memory with Gemma loaded peaked at 3.9 GB beside Ultra, 3.7 GB beside v3 and 3.2 GB beside
  Apple's. This phone has room. One with less memory was not tested.

## Knowing when the speaker has finished

Only the EOU model offers this. The app today waits for 2 s of silence.

| Chunk, added wait | Cut in early, no pause | Cut in early, with a pause | No signal within 3 s, no pause | Median delay |
|---|---|---|---|---|
| 160 ms, none | 22 to 36 % | 48 to 63 % | 0 to 1 % | 0.4 to 0.5 s |
| 160 ms, 0.64 s | 3 to 7 % | 40 to 48 % | 1 to 2 % | 1.0 s |
| 160 ms, 1.28 s | 1 to 3 % | 8 % | 2 to 3 % | 1.7 s |
| 320 ms, none | 1 to 4 % | 30 to 50 % | 6 to 18 % | 1.0 to 1.1 s |
| 320 ms, 0.64 s | 0 % | 15 to 18 % | 8 to 22 % | 1.7 s |
| 320 ms, 1.28 s | 0 % | 0 to 3 % | 12 to 26 % | 2.3 s |

Ranges run over clean and noisy clips. The pauses were 0.7 and 1.2 s, which a 2 s silence wait would
sit through. The steadiest setting saves about 0.3 s and sometimes cuts people off, for a second
model to download.

## Languages

- **EOU 120M:** English only.
- **v3 and Ultra, as published:** 25 European languages. Of the app's languages that is English,
  French, German, Spanish, Hungarian, Italian, Dutch, Polish, Portuguese, Russian and Ukrainian.
- **`SpeechAnalyzer` on this phone:** English, French, German, Spanish, Italian, Portuguese, Japanese,
  Korean, Chinese, Urdu and others. Not Hungarian, Dutch, Polish, Russian, Ukrainian or Arabic.
- **`SFSpeechRecognizer` on this phone, on-device:** English, Japanese, Vietnamese and Chinese.

So Parakeet would add offline recognition in five of the app's languages that neither Apple engine has
here. **Only English was tested.**

## Found on the way: the captions word list does nothing

Giving `SpeechAnalyzer` a word list changed none of 880 transcripts, whether it was the app's list or
one holding every fault code. Apple documents `contextualStrings` for the `DictationTranscriber`
module; the app's captions use `SpeechTranscriber`. Live hints and captions therefore get no help from
their list when they run on `SpeechAnalyzer`.

Apple also sets a limit of 100 phrases, for `SFSpeechRecognizer` as well, so it applies to dictation
too. `DictationVocabulary.cap` was 250 when this was measured. The app's list here had 70 phrases, but
the one with every fault code had 157, so that row may understate what a list within the limit can do.
Both findings are handled in a separate change.

## Licences and privacy (package 0.18.7, read 2026-12-20)

- The package is Apache-2.0. v3 and Ultra are CC BY 4.0, so the app must credit them. EOU 120M is under
  the NVIDIA Open Model License; its terms were only partly read.
- No analytics, crash reporting or identifiers in the source. It contacts only huggingface.co, to list
  and download models; loading from files on disk makes no request. It has no privacy manifest.
- This was a reading of the source, not a network capture.

## Limits

- **Synthetic voices and added noise.** No real job speech, no glasses microphone, no wind, no second
  speaker. The 28 phrases with codes come mostly from one furnace family, and a few long ones hold
  many of the codes.
- **On-device only.** The app's dictation may use Apple's servers unless private recognition is on.
  That version was not measured, so this does not show Ultra beats what an online user gets today.
- One phone, one iOS beta. Charging throughout, so battery cost is unknown.
- Apple's newer `DictationTranscriber` was not run. Apple says it uses the same models as on-device
  `SFSpeechRecognizer`.
- The Mac test of 2026-12-12 is not comparable and none of its numbers are used here.

## Next: real speech

Open "Speech bench" by hand. It shows 20 phrases (`phrases.json`) to read in four rounds: Phone and
Glasses, each Quiet and Noisy, about 15 minutes in all. The recorder has not been tried on the phone
yet. Then `--source recordings --run accuracy,turns`.
