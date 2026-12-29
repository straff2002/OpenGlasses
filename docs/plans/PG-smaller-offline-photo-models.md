# Plan PG — Smaller Offline Photo Models (two quantized models that see photos, and a test that asks about sixty in a row)

**Status:** 🚧 P0 + P1 built 2026-12-29 (one PR), headless. Neither model has been run by us yet: the
phone run (P2) decides whether they replace the older ones.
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

The GGUF engine we ship reads text only: it is built without llama.cpp's picture library, and the
backend refuses a photo. Both models are published as GGUF with a separate vision file (Qwen 3.5 0.8B
0.56 + 0.12 GB; Bonsai 2 4B 1.21 + 0.37 GB, in the one format that upstream llama.cpp runs, from
b11556). It is worth doing for one reason MLX can't match: GGUF can run on the CPU, so a photo could
be answered with the phone locked. It is a piece of work of its own (P3).

## Phases

- **P0** ✅ Catalogue entries, sizes, settings, thinking off. Tests.
- **P1** ✅ The many-photos run in the qualification app.
- **P2** On a phone: 60 photo turns each for both new models and for SmolVLM2 500M; no crash, memory
  flat, time to a first word, and the count score. Then real photos: a label, a shelf, a street.
  Decide: replace the SmolVLM2 pair, or not. If MLX crashes, a limit or a newer pin comes first.
- **P3** Photos on the GGUF engine: build the picture library into the framework, fetch the vision file
  beside the weights, measure a photo turn on the CPU with the phone locked.
