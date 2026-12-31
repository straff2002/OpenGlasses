# Plan PN — Murf and Inworld Voices, and One Place for the Voice

**Status:** 🚧 P0 built 2026-12-31 (one PR), headless. A listening check with real keys, the catalog sync and
a look on a phone are owed.
**Track:** Every build.
**Related:** [Plan JZ](JZ-gemini-cloud-voice.md) (the Gemini voice), [Plan KA](KA-model-kinds-across-providers.md) (the Voice
role), [Plan KL](KL-say-why-and-keep-the-tools.md) (a refused key).

## Outcome

Someone whose assistant model has no voice, such as Claude, can add a natural voice for less than ElevenLabs
charges, with their own key. Everything about a voice is on one page: Settings › Assistant › Voice.

## Decisions (owner, 2026-12-31)

1. **Both Murf and Inworld**, each with a key of its own.
2. **The key, the voices and the downloads belong under Assistant › Voice**, where the voice is chosen, not
   under Services & Integrations. Services keeps one row that opens the same page.

Taken while building:

3. **One model each, no picker**: Murf Falcon 2.1 and Inworld TTS-2 Flash, the fast, cheaper models.
4. **Auto tries ElevenLabs, Murf, Inworld, OpenAI, xAI, Gemini.** A key added only for a voice comes before a
   key saved for chat. Auto still uses only voices whose sharing is already approved.
5. **A chosen voice never falls back to another paid one.** It falls back to Kokoro, then the iOS voice.
6. **Murf is asked for a language.** Its request names one, and each voice reads a list. A reply in a language
   the chosen voice does not read is not sent; the next voice says it. Murf's fast model lists no Hebrew,
   Russian or Ukrainian. Inworld detects the language itself.
7. **A 402 from either means the credit has run out.** Murf's `regional_access_denied` 403 is not a bad key.
8. **Text over the vendor's limit goes in pieces**, as WAV, joined before any of it plays.

## What P0 changed

- `KeyedVoiceRequests` (requests, voice lists, `MurfVoiceLanguage`, `SpeechWAVJoiner`), the two engines, their
  network routes, the medical local-only refusal, the sharing question, and the privacy page and manifest.
- `VoiceSetupSections`: the voice settings, moved out of Services onto the Voice page. Choosing Kokoro puts its
  download directly under the choice, and its progress survives leaving the page.
- "Voice engine" and every voice's name are found by Settings search. App help, the assistant's prompt and the
  spoken and written failure notices name the new place.
- Kokoro (`KokoroTextRules`): numbers were read in Chinese inside English replies, because the bundle's number
  rules rewrite every digit; they are now used only for a mostly Chinese text. "er" was dropped from every
  word ("doctor" as "doct"), because the model file's own English setting uses a sound the model lacks; the
  language is now named as `en`. Checked with the same library and model, by speech recognition of ten sentences.
- The model is told the app's language as the fallback for the reply's, when the app is not in English: for a turn
  with nothing said, one too short to tell, and translations. What the user speaks still decides. A photo request
  the app writes itself (the photo button, a Shortcut, a tile) names that language too, since its English is not
  the user's. A voice that cannot say the app's language is not asked to.
- Everyday › Getting Around no longer says walking directions are "on the HUD": they are spoken, and shown as
  well on glasses with a display.

## Owed

- Hear both voices with real keys: a short reply, a long one, another language, and a wrong key.
- What Murf does when no language is sent, which its documentation does not say. It happens only for a voice id
  typed by hand, or before the voice list has loaded.
