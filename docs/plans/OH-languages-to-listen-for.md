# Plan OH — Languages to Listen For (download a language, choose which model translates it, and let a tour set it)

**Status:** 🚧 2026-12-19, owner go-ahead the same day. P0–P2 built together in one PR. Device pass owed.
**Track:** consumer. Phone first; the glasses only show the result.
**Builds on:** Plan [BY](BY-live-translation-captions.md) (translated captions and the Captions button),
Plan [KA](KA-model-kinds-across-providers.md) (roles), Plan [NV](NV-tours-with-a-document-per-stop.md) (tours).

## Why

Translated captions ran on Gemini Live, or on a downloaded recogniser that hears Chinese, Cantonese,
English, Japanese and Korean. Someone going to Vietnam needed a Gemini key, could not use the Claude
or ChatGPT model they already had, and had nothing offline.

Apple's speech models cover many more languages. Read on macOS 27.4 (2026-12-19): the dictation
transcriber lists 54 locales, Vietnamese and Thai among them, each downloadable; the long-form
transcriber the captions already use lists 45 and has neither. Apple Translation lists 47.

## Design

1. **You say which language is being spoken.** Apple's recogniser does not detect it. The choice
   stays until it is changed. "Detect it" keeps today's behaviour.
2. **Only languages that work end to end are listed:** Apple can hear it and Apple can translate it.
   The list is searchable in the wearer's language, in English and in the language itself.
3. **The phone listens; a role translates.** Translation joins Roles in Settings > Assistant:
   Automatic, On this phone, Gemini Live, or any saved cloud model. A saved model is sent text, never
   audio. Gemini Live still hears and translates by itself.
4. **Automatic** uses the phone for a downloaded language, then Gemini Live where it is set up, then
   the downloaded recogniser.
5. **A failure falls towards the phone.** A model that fails or is slow falls back to Apple's
   translation, and then to the words as heard. No caption is dropped.
6. **Medical and offline stay on the phone,** whatever the role says.
7. **A tour can carry a language, and so can a stop.** The current stop's wins, then the tour's, then
   the setting. With Translate Captions off, a tour's language still works, on the phone only: a tour
   somebody sent must never be what starts sending speech to a cloud model.
8. **Switching quickly.** The captions name the language they are listening for, and tapping it
   changes it for these captions only. A guide who moves to English is one tap away.
9. **Two-way conversation still needs detection,** so it uses Gemini Live or the downloaded
   recogniser. One recogniser hears one language.

## Phases

- **P0** languages: `SpokenLanguageCatalog` (pure), `SpokenLanguageStore` (Apple's downloads), the
  settings screen, and `ChosenLanguageTranslationProvider`.
- **P1** the role: `TranslationRoutePolicy` (pure) and `ModelTextTranslator`.
- **P2** tours: `TourPlan.spokenLanguage`, `TourStop.spokenLanguage`.

## Checked on an iPhone (iOS 27.4, 2026-12-19)

A small separate app ran the real language, caption and translation files on recordings streamed at
speaking speed, with no microphone.

- The phone offers 46 languages (45 long-form locales, 54 dictation), Vietnamese included, and lets an
  app hold 5 at once.
- Vietnamese and Japanese: downloaded, heard word for word, translated to English on the phone. The first download
  had shown no result after four minutes and was there on the next launch, so how the row looks during
  a slow download still needs watching.
- Japanese's first words took 12.2 s to show. With `.fastResults` they took 1.1 s, and
  English went from 4.1 s to 1.1 s, with the same final text. Captions now use it in every language the
  long-form transcriber has.

## Checked on a simulated Display (2026-12-20)

A build with `AVENKIN_DAT_MOCK_DISPLAY=1`, launched with `-AvenkinSimulatedDisplayCaptions`, presses
the Captions button, feeds it finished and live lines, and saves what the lens draws.

- A finished line reached the lens within 0.3 s, and the lens emptied when captions stopped.
- The first row ran off both sides of the lens, losing its first and last words. Text beside an icon
  never wrapped, so notifications and Today had the same fault. `MetaDisplayBackend.besideIcon` lets
  it shrink, and every word now shows.

In the simulator: search, a download through to its tick, the role, a tour's and a stop's language, and
the tour card's offer to download a missing one.

A choice is saved as it is made, not when the list closes: leaving by a tab used to lose it. When a
downloaded language's recogniser fails, the captions say they couldn't listen for it, not that it
isn't downloaded, and the next restart tries it again.

## Owed

- The app itself on a phone: Apple's translation download sheet, real speech in a
  noisy place, and how far behind the speaker each cloud translator runs.
- TestFlight, with testers who have a Display: captions and the translated line on a real lens. The
  simulated Display only shows what the app sends; it can't show readability, the lens going to sleep,
  or the glasses microphone.
- Plan [OG](OG-sharing-a-tour.md)'s tour file names its fields one by one, so it has to carry
  `spokenLanguage` for the tour and each stop, or a sent tour loses its language. Whichever of the two
  merges second adds it.
- Letting an OpenAI key do the listening, which could detect the language. Not started.
