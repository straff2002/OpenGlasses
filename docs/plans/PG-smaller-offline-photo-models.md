# Plan PG — Smaller Offline Photo Models (two quantized models that see photos, and a test that asks about sixty in a row)

**Status:** 🚧 P0 + P1 built 2026-12-29 (one PR), headless; P3 built 2026-12-29 (second PR), headless.
Qwen 3.5 0.8B has run on a phone on the GGUF engine, with the phone locked too (P4, started 2026-12-29).
The MLX runs (P2), which decide whether the new models replace the older ones, are still owed.
**Related:** Plan [FC](FC-local-model-remediation.md) (measured sizes), Plan
[MQ](MQ-local-model-tool-harness-and-qualification.md) (badges need a phone run; the qualification app),
Plan [DH](DH-local-gemma-keyless-tier.md) (the default offline model), Plan
[BU](BU-offline-live-session.md).

## Trigger

Below Gemma 4 the only offline models that see photos are the two SmolVLM2 ones, and both are
unquantized: 4.5 GB for a 2.2B model, 1.0 GB for a 500M one. Newer models of the same size read
photos in much less memory, and the MLX version we pin already runs them.

There is also a crash reported elsewhere on this MLX line: after about a dozen photos in a row a
Metal command buffer fails, which ends the app and can't be caught. We don't know if ours has it.

## What it adds

| Model | Download | In memory | Instead of |
|---|---|---|---|
| Bonsai 2 4B (2-bit) | 2.0 GB | 1.9 GB | SmolVLM2 2.2B: 4.5 GB |
| Qwen 3.5 0.8B (4-bit) | 0.65 GB | 0.63 GB | SmolVLM2 500M: 1.0 GB |

Both are Apache 2.0. Sizes were read from the host on 2026-12-29 (`VerifiedSnapshot`).

## Design

- **They are listed, not promoted.** Both wear no badge (Plan MQ), the default stays Gemma 4 E2B, and a
  small phone is still offered Qwen 2.5 3B first. SmolVLM2 stays until P2.
- **Bonsai is told not to think.** Its template opens a thinking block unless told otherwise, and its
  publisher says simple questions can use 3,000 thinking tokens. A photo answer has 512 in all.
  Plain and photo turns now pass that to the template. Qwen 3.5 0.8B doesn't think by default.
- **Each uses its publisher's settings** for answers without thinking.
- **`--photo-turns <n>` in the qualification app** asks a model about `n` drawn pictures in a row through
  the app's own service. A line is on disk before each turn starts, so after a crash the last line
  names the turn. The right answer is known (count the circles), so the run also gives a rough score.

## GGUF

Until P3 the GGUF engine read text only: it was built without llama.cpp's picture library, and the
backend refused a photo. Both models are published as GGUF with a separate vision file (Qwen 3.5 0.8B
0.56 + 0.12 GB; Bonsai 2 4B 1.21 + 0.37 GB, in the one format that upstream llama.cpp runs, from
b11556). It is worth doing for one reason MLX can't match: GGUF can run on the CPU, so a photo could
be answered with the phone locked.

### P3 as built

- **The engine.** The framework gains the picture part of llama.cpp's `tools/mtmd`, from the same pinned
  revision, as a source list of our own (`Vendor/LlamaCpp/vision/`), the way `common/chat` was added. No
  audio, video or picture-file decoder is compiled, and no upstream file is changed. It knows four kinds
  of vision file, those of Qwen 3.5, Bonsai 2 and Gemma 4; any other is refused before it is opened. The
  build checks that it links and still has no network symbols. It adds 0.59 MB to the app.
- **The files.** A catalogue entry lists its vision file with role `projector`. Five do: Gemma 4 E2B and
  E4B, Qwen 3.5 4B, and two new ones, Qwen 3.5 0.8B (Q4_0) and Bonsai 2 4B (Q2_0). Revisions, sizes and
  SHA-256 digests were read from the host on 2026-12-29. A new download brings both files. Someone who
  already has the weights gets an "Add photos" button that fetches only the vision file; the weights are
  neither downloaded again nor moved. Deleting the model deletes both.
- **A photo turn.** The vision file is loaded when a photo comes and given back before the reply is
  written, so a text turn costs nothing more than before. The app decodes the photo (upright, at most
  1,536 pixels on its long side), and the engine shrinks it to at most 512 tokens. Free memory is checked
  first: the engine's own measure of the vision file, plus 256 MB. If the photo and a long conversation
  don't fit together, the turn goes again with the question and a short prompt, as on MLX. The short
  prompt keeps the opening line of the instructions, now at most 400 characters of it, in whole
  sentences: instructions written as one long paragraph were all opening line, on MLX too. Every
  failure ends the turn with a message, and the next turn works.
- **Who sees photos.** A GGUF model does when its vision file is on the phone, whole. Without it the app
  declines as before. An imported GGUF model is still text only. No entry wears a photo badge.
- **On the CPU.** `LocalLoadConfiguration.cpuOnly` keeps the weights, the cache and the vision file off the
  GPU, and only such a load may run in the background. **Nothing in the app asks for it yet**: photos
  with the phone locked wait for P4's numbers. The qualification app does, with
  `--gguf <id> --photo-turns <n> --cpu`.
- **Tool turns** carry no photo, as on MLX.
- **Asking again.** A photo turn that asks the model again takes the photo with it, on both engines: after a
  promise to look something up, and after a web check. A call to a tool the turn didn't offer runs nothing.
  Words beside it are the answer; with none, the question goes once more with the photo and no tool list.
  Only the reply to a real tool's result goes without the photo.

## Phases

- **P0** ✅ Catalogue entries, sizes, settings, thinking off. Tests.
- **P1** ✅ The many-photos run in the qualification app.
- **P2** On a phone: 60 photo turns each for both new models and for SmolVLM2 500M; no crash, memory
  flat, time to a first word, and the count score. Then real photos: a label, a shelf, a street.
  Decide: replace the SmolVLM2 pair, or not. If MLX crashes, a limit or a newer pin comes first.
- **P3** ✅ Photos on the GGUF engine: the picture library in the framework, the vision file beside the
  weights, photo turns on the GPU or the CPU, both in the qualification app. Tests.
- **P4** 🚧 On a phone: photo turns with each of the five GGUF entries (they answer, the count score, memory
  given back after each), then `--cpu` with the phone locked, for time and heat. Decide whether the app
  answers photos with the phone locked, and with which model.
  Qwen 3.5 0.8B is done (below), and has answered in Avenkin itself; the other four are owed, and so is a
  proper set of real photos.

### P4, first run: Qwen 3.5 0.8B (2026-12-29)

iPhone Air, on a charger, the qualification app built from `3949df3d8`. Drawn pictures, one to five red
circles, each answered with a number (one token).

| Run | Right | Seconds a photo, median (slowest) | Peak memory |
|---|---|---|---|
| GPU, app open | 60 of 60 | 0.8 (1.2) | 290 MB |
| CPU, app open | 10 of 10 | 7.7 (8.1) | 286 MB |
| CPU, phone locked | 59 of 59 | 6.8 (14.5) | 284 MB |

- No crash and no failed turn; memory did not grow over 60 photos. It is the app's footprint, which does
  not show the weights, since they are read from the file.
- On the CPU nearly all the time goes on the photo: encoding it (4.7 s of the 6.8 s, median, locked) and
  then reading it. A photo took 482 to 496 tokens, so a lower limit on them is the first thing to try
  for speed.
- The phone reached the `serious` thermal state late in the GPU run and stayed there through both CPU
  runs, about ten minutes, without reaching `critical`. A cool phone may be quicker.
- **Not shown:** how fast it writes a sentence on the CPU, how well it answers about a real photo, what
  it costs on battery, or whether it holds beside the app's own listening and speech.

### P4, in Avenkin: Qwen 3.5 0.8B (2026-12-30)

iPhone Air, build 964.1, Airplane Mode, on the GPU, one real photo a turn from the chat. Two turns.

- The first said it could not see the image. The model had read the photo, then copied the example out of
  the tool list as its whole answer. The app ran that as a tool, which doesn't exist, and asked for a reply
  to the error without the photo. Fixed as above ("Asking again").
- The second answered: 81 tokens, the first after 1.6 s, 2.9 s in all. The app was using 439 MB after it; thermal state
  `nominal`.
