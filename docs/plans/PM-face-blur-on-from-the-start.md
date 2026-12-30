# Plan PM — Face Blur On from the Start (in the EU now, everywhere once it works with the phone locked)

**Status:** 🚧 P0 built 2026-12-31 (one PR), headless; the catalog sync and a look on a phone are owed. P1
not started.
**Track:** Every build.
**Comes from:** the Amsterdam District Court's interim judgment of 24 December 2026 on Meta's camera glasses
(ECLI:NL:RBAMS:2026:12601) and the European Data Protection Board's Statement 1/2026 on smart glasses.
**Related:** [Plan CP](CP-outbound-frame-privacy.md) (the blur relay),
[Plan OT](OT-a-live-conversation-with-the-phone-locked.md) (what a live conversation does when the blur
can't run), [the EU AI Act review](../eu-ai-act-review-2026-10.md).

## Outcome

Someone who installs Avenkin in the EU starts with Blur Bystander Faces on, is told during setup what that
does to the camera, and can turn it off. Later, when the blur works with the phone locked, every new install
starts that way.

## Why not everywhere now

The blur runs only while the app is open on screen. With it on and the phone locked, no picture goes to an
AI provider and recordings and streams have gaps. That is the right way to fail, and it takes away the
phone-in-a-pocket use, which blind wearers depend on most. So the default goes where the case for it is
strongest, with a switch, until P1.

This is not a finding that the EU requires it, and it does not make the app compliant by itself. The court
held that removing faces does not make a picture anonymous. The EDPB's statement is preliminary guidance; it
names blurring on the device among the measures it encourages.

## Decisions (owner, 2026-12-31)

1. **On for new EU installs, with a switch.** Not compulsory.
2. **A phone that already has Avenkin keeps what it had.** So does a new install anywhere else.

Taken while building:

3. **"EU" is the EEA list the app already has**: the 27 plus Iceland, Liechtenstein and Norway.
4. **The App Store account's country decides**, not where the phone is. The phone's own region stands in only
   when there is no App Store country, which TestFlight can report. A visitor to the EU is not covered.
5. **A delete and reinstall is a new install.** The earlier choice was deleted with the app.

## Phases

| Phase | What |
|---|---|
| P0 | `BystanderBlurRegionDefault`: a new install is marked at launch and decided once the country is known; a choice made first wins. A note on the last setup page and on the welcome-back page. `capture_photo` says the blur couldn't run, and why, in place of "could not capture". Privacy notice and docs. |
| P1 | A blur that runs with the phone locked: find and blur faces on the CPU, since iOS restricts the GPU in the background. Measured on a phone, locked: does it run, does it keep up with video, what does it cost in battery and heat. If it passes, on for every new install, and the country rule and the setup note's warning go. |

## Check on a phone

With the phone's region set to the Netherlands and the app deleted first, install from TestFlight. The last
setup page says faces are blurred. Blur Bystander Faces is on in Settings. Ask what is in front of you with
the app open, then with the phone locked. Turn the blur off, quit and reopen: it stays off.

## Left out

- **Telling bystanders** that a picture is being taken for the assistant. The court and the EDPB both raise
  it. It is about the glasses' light, which the app cannot control.
- **Existing installs in the EU.** By decision 2.
