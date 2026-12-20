# Speech engine bench (phone)

A separate iOS app, `com.openglasses.speechenginebench`, that plays the same clips to several speech
recognisers on a real iPhone and writes what each heard, how long it took and what it cost. Nothing
here is part of Avenkin, and Avenkin does not link the package it uses.
The 2026-12-20 results and recommendation are in `research_notes/speech_engines_on_iphone.md`.

| Engine name | What it is |
|---|---|
| `parakeet-v3` | Parakeet TDT 0.6B v3, whole utterance, Neural Engine |
| `parakeet-v3-vocabulary` | the same with 100 job terms as hints |
| `parakeet-v3-gpu` | the same with its encoder on the graphics chip, the control for the companion test |
| `parakeet-ultra` | a later training of v3: same languages, size and speed class |
| `parakeet-eou-160ms`, `-320ms` | Parakeet realtime EOU 120M, streaming, English only |
| `speech-analyzer` | Apple's `SpeechAnalyzer`, set up as the app's captions set it up |
| `sf-speech-on-device` | Apple's `SFSpeechRecognizer`, forced on-device |
| `speech-analyzer-words`, `sf-speech-words` | the same two with the word list the app gives them on a job |
| `speech-analyzer-codes`, `sf-speech-codes` | their best case: that list plus every fault code in the corpus |

## Before linking the package anywhere else

Read at FluidAudio 0.18.7 (`a4a2679`), 2026-12-20. Repeat this for another version.
- **Package licence:** Apache-2.0.
- **Model licences:** v3 and Ultra are CC BY 4.0, so the app must credit them. EOU 120M is under the
  NVIDIA Open Model License, not a standard open-source one; have it read before shipping.
- **Network:** no analytics, crash reporting or identifiers in the source. It contacts only
  huggingface.co, only to list and download models. `loadLocal` and `loadModels(from:)`, used here,
  make no requests.
- **Traits:** `ParakeetKit` turns off its text-to-speech, speaker separation and text-normalising
  library, which SwiftPM otherwise links by default.

## Run it

From the repository root. `WORK` is a folder outside the repository.

```sh
python3 Scripts/speech-engine-bench/make-clips.py "$WORK/clips"     # needs macOS voices, ffmpeg, numpy
python3 Scripts/speech-engine-bench/fetch-models.py "$WORK/models"  # 1.57 GB, pinned and hash-checked
export DEVELOPMENT_TEAM=XXXXXXXXXX
xcodegen generate --spec Scripts/speech-engine-bench/project.yml
xcodebuild build -project Scripts/speech-engine-bench/SpeechEngineBench.xcodeproj -scheme SpeechEngineBench \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates SWIFT_EMIT_LOC_STRINGS=NO
xcrun devicectl device install app --device "$PHONE" "$DERIVED/Build/Products/Release-iphoneos/SpeechEngineBench.app"
for d in clips models; do
  xcrun devicectl device copy to --device "$PHONE" --domain-type appDataContainer \
    --domain-identifier com.openglasses.speechenginebench --source "$WORK/$d" --destination "Documents/$d"
done
```

The clips start on the first syllable and stop just after the last. A streaming recogniser needs the
sound that follows a word to finish it, so also run the set as a microphone would deliver it:
`make-live-clips.py "$WORK/clips"` writes `live/` and `manifest-live.json`. Copy both across, the
manifest as `Documents/clips/manifest.json`, pass `--source live`, and put the first manifest back
afterwards.

The companion test also needs the app's local model, `mlx-community/gemma-4-e2b-it-4bit`, in
`Documents/models/gemma-4-e2b-it-4bit`.

Unlock the phone, put it on a charger and launch with arguments. The first run asks for speech
recognition. Keep the app in front until it says DONE; `Documents/results/progress.txt` has the log.

```sh
xcrun devicectl device process launch --device "$PHONE" --terminate-existing \
  com.openglasses.speechenginebench --run facts,accuracy,turns,paced
xcrun devicectl device process launch --device "$PHONE" --terminate-existing \
  com.openglasses.speechenginebench --run companion --engines parakeet-v3,speech-analyzer
xcrun devicectl device copy from --device "$PHONE" --domain-type appDataContainer \
  --domain-identifier com.openglasses.speechenginebench --source Documents/results --destination "$WORK/results"
python3 Scripts/speech-engine-bench/score.py "$WORK/results"
```

- `facts`: a first and second load of each model, and where Core ML plans to run it.
- `accuracy`: every clip, as fast as the engine takes it.
- `paced`: 24 clips at speaking speed. Time to final text is only meaningful here.
- `turns`: when the streaming model calls the speaker finished, with 3 s of sound after the speech.
- `companion`: tokens a second from the language model and the recogniser's delay, apart and together.

`--engines a,b`, `--limit n` and `--source recordings` narrow a run.

## Record real speech

The clips are synthetic, so they can only narrow the choice. Open the app by hand (no arguments) and
it becomes a recorder for the 20 phrases in `phrases.json`: choose Phone or Glasses, Quiet or Noisy,
then Record, read, Stop. All four combinations take about 15 minutes. Then run with
`--source recordings --run accuracy,turns`. Recordings stay on the phone until somebody copies them
off; they are never committed.

## Reading the numbers

- Apple's engines run in Apple's own process, so the app's memory leaves them out. The "phone free MB
  used" column covers the whole phone but is coarse.
- "As written" codes follow the 2026-12-12 Mac test. "As spoken" turns number words into digits first,
  because some engines write "two twenty eight".
