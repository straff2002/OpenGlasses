# Plan PP — NeuTTS, a Better Voice on the Phone

**Status:** 🚧 P0 built 2026-12-31 (one PR), headless. Hearing it on a phone, its speed and battery use there,
deploying the portal's switch (built 2027-01-01) and the catalog sync are owed. P1 not started.
**Track:** Every build.
**Related:** [Plan PN](PN-murf-and-inworld-voices.md) (the Voice page and the cloud voices), [Plan LO](LO-spoken-manners.md)
(which language a reply is in), [Plan ND](ND-company-settings-from-the-portal.md) (a company's settings).

## Outcome

Someone with no voice key hears a natural voice that gets words, times and prices right, free and with no
signal. It replaces Kokoro as the on-device voice, which garbles many of them.

## Decisions (owner, 2026-12-31)

1. **NeuTTS Mini 1**, chosen by ear from a comparison of the on-device voices.
2. **Its licence is accepted.** The NeuTTS Open License 1.1 is free below US$1 million of yearly revenue. **Talk to
   Neuphonic before Avenkin gets near that.**
3. **The model comes from our own GitHub release**, with its licence. Upstream asks for a signed-in account.
4. **Off by default for commercial licences, with a switch.** A company has revenue of its own to consider.

Taken while building:

5. **The switch is a company setting, `organizationAllowsNeuTTS`.** A phone with a company's profile or licence uses
   the voice only when the profile says so; a personal phone always may. The company's administrator, its partner
   and we can set it on the company's Settings page in the partner portal. The licence code carries nothing.
6. **NeuTTS comes before Kokoro** wherever an on-device voice is used. Someone who chose Kokoro keeps it.
7. **A language it does not speak goes to the next voice**, in the end the iOS one. It speaks English, French, German,
   Spanish, Portuguese, Italian, Korean and Chinese. Japanese needs a dictionary of 107 MB, so it is left out.
8. **The processor only**, not the Neural Engine, so it keeps speaking with the app in the background.
9. **No usage reports.** The library can send them; ours is built with nowhere to send them, and a test and the
   build script both check.

## What P0 changed

- `Vendor/NeuTTS`: the library as a committed framework, its pins, and the two scripts that build and check it. It is
  dynamic, so its own copy of ggml stays apart from llama.cpp's.
- `NeuTTSModelBundle` (each file checked against a pinned digest), `NeuTTSText` (language and length),
  `NeuTTSVoiceCatalog` (18 voices in the app, 1.6 MB), `NeuTTSSynthesizer`, `NeuTTSEngine`.
- Assistant › Voice: "On-Device (NeuTTS)", its download (79 MB), and which voice speaks the app's language.
- The company setting, the credits, the component list, and what the assistant says about its voices.

## Measured on a Mac, not on a phone

- 21 English sentences read back by speech recognition: no real mistakes. Kokoro in the app got a pot size, a
  bus number and a name wrong.
- 0.4 to 0.5 seconds of processor time for each second of speech, about 231 MB of memory at its highest.

## Owed

- On a phone: how it sounds through the glasses, how soon it starts, and what an hour of it does to the battery.
- The portal: deploying the switch (built 2027-01-01), adding the new preset versions on its host, and moving each
  company already signed up to the new version.
  Until then no company can switch it on.

## P1 — Retire Kokoro

Once NeuTTS has been heard on a phone: move anyone on Kokoro to NeuTTS, then remove Kokoro and its download. A
company phone without the switch falls back to the iOS voice. The sherpa-onnx library stays, for speech recognition.
