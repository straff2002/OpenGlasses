# Plan OS — Setting Up by Ear (first-time setup a VoiceOver user finishes unaided)

**Status:** 🚧 P0 and P1 merged 2026-12-25 (PR 1551, build 910): unit tests and the accessibility audits
passed in CI, not yet heard on a phone. P2 and P3 not started. Decisions taken 2026-12-24, all as
recommended.
**Track:** Accessibility. Every build; the glasses steps are absent from the phone-only build as today.
**Comes from:** a blind tester's report, 2026-12-24. They completed setup with VoiceOver, but only with
outside help to understand what each screen wanted, and afterwards could not tell what was active or
how to start a conversation with the glasses camera.
**Related:** [Plan FF](FF-blind-assistant-readiness.md) (Blind Assistant readiness; its P1/PR3 entry
journey and its owed participant run), [FF entry journey audit](FF-entry-journey-audit.md) (audited at
build 397, before today's page order), [Plan FY](FY-rename-to-avenkin.md) and
[Plan KH](KH-from-capabilities-to-use.md) (the current setup pages), [Plan OC](OC-glasses-family-choice.md)
(the device page), Plan OU (starting a live conversation without the phone screen).

## Outcome

A blind person with VoiceOver on installs the app and, with no sighted help and no second assistant,
picks an AI, adds a key, grants permissions, connects glasses and reaches a first conversation.
Everything setup tells them is true at the moment they hear it: a wrong key is refused, a permission
that was not granted is not called granted, and a failed Meta AI connection names its cause and the
button to press. Setup offers Blind Assistant when VoiceOver is running. When setup closes, the app
says where they are and what starts a conversation.

## What exists (checked 2026-12-24, `main` @ `fa5790dd8`)

Read in code. No VoiceOver pass was made for this plan.

**The flow.** `OnboardingView` runs eight pages over the tabs: Welcome, Choose your AI, Access key,
Services, Permissions, Name, Add a device, Ready (`OnboardingFlow`). A managed phone gets a shorter
route.

**Already right.** Focus moves to the page title when the page changes, and the title's value says
"Page X of 8". The progress dots, logos and icon tiles are hidden from VoiceOver. Selected rows carry
the selected trait. Permission prompts, key checks and the Meta AI step each end with an announcement.

**What a VoiceOver user meets today.**

| # | Where | What happens |
|---|---|---|
| 1 | Access key | A key the provider refuses is announced as "Key accepted". An empty model list counts as valid, and `ModelFetcher` returns an empty list for any answer that is not 200. The first conversation then fails. |
| 2 | Add a device | A failed Meta AI connection says "Open the Meta AI app to approve, then tap Connect again". No button is named Connect (it is "Grant Meta AI Integration access"), and the line replaces the specific cause `RegistrationFlow` already has, such as Meta AI not being installed. |
| 3 | Add a device | The Meta camera permission is asked for straight after registration. Setup does not explain it and does not report how it ended. |
| 4 | Permissions | Location is read 2 seconds after asking, so a slower answer is announced "not granted". Bluetooth and Home data are announced "granted" whatever happened. |
| 5 | Permissions | Status is read only when the page appears. Coming back from Settings can leave "Open Settings" showing. |
| 6 | Access key | The key field's only name is its placeholder, "sk-...". Paste says nothing. "Get a key at…" comes after the field in swipe order, and opening the browser says nothing on leaving or returning. |
| 7 | Choose your AI | Continue appears only after a row is picked, silently, below a long list. |
| 8 | Add a device | Opening the glasses rows is silent. A name the Name page refuses is shown, not spoken. |
| 9 | Services, Permissions | "Skip setup" ends all of setup, permissions included, with no hint that it does. |
| 10 | First launch | Focus is set on page change only, so nothing places it when setup first appears behind the launch screen. |
| 11 | Ready, and after | Setup never mentions Blind Assistant, the sound tour or the readiness check; all three are in Settings › Accessibility. When setup closes, nothing is announced and focus is not placed. |
| 12 | Everywhere | Direct and Realtime, the Modes tab and live modes are never explained in setup. |

**Tests today.** `OnboardingAccessibilityTests` audits pages 1 to 5; pages 6 to 8 are audited only on
the managed route and the device page. No test covers an announcement, where focus lands, or a refused
key.

**Owed from Plan FF.** "A blind participant completing the supported setup and using the assistant
without a sighted operator." No participant has walked it.

## Design

### 1. What setup says is true (P0)

- **Key check.** `ModelFetcher` reports why a list is empty: refused (401 or 403), could not check (no
  network, timeout, any other status), or genuinely empty. A pure `KeyCheckOutcome` turns that into
  what setup does. Refused: the key is not accepted, the reason is spoken and focus returns to the
  field. Could not check: the key is saved and the line says it was saved but not checked. The same
  outcome feeds the sign-in route's model-list failure, which today is never drawn or spoken.
- **Permissions.** Location is announced from the authorisation callback, not a timer. Bluetooth says
  "Bluetooth ready" only when the SDK configured. Home data reads the real authorisation status. The
  page re-reads every status when the app becomes active again.
- **Meta AI.** The failure line comes from `GlassesReachabilityDiagnosis`, the reading the rest of the
  app already words, and names the button as it is labelled. The camera permission gets one sentence
  before it is asked for and one after: allowed, or not yet and where to allow it.

### 2. Nothing changes silently (P1)

- Focus is placed on the title when setup first appears, after the launch screen has gone.
- A control that appears is announced: Continue after a provider is picked, the glasses rows when
  opened. The refused name is spoken.
- The key field is named for its provider ("API key for OpenAI"). Paste confirms with the length only,
  never the key. The instructions come before the field in swipe order. Leaving for the browser says
  what to copy; coming back puts focus on the field.
- "Skip setup" gets a hint that says what it skips.

### 3. Setup that offers what a VoiceOver user needs (P2)

- **Blind Assistant on the Ready page.** One row, shown to everyone and placed first when VoiceOver is
  running: "Set up Blind Assistant". It selects the Blind Assistant live mode, keeps the spoken cues on,
  and offers the sound tour and "start when I open the app". Nothing is switched on because VoiceOver
  is running; the wearer chooses.
- **One sentence per idea, where it is first met.** Direct and Realtime on the AI page, in the words
  the model sheet uses; the live mode on the Blind Assistant row; the Modes tab on the Ready page.
- **Landing.** When setup closes, focus goes to the status card and VoiceOver hears one line: that
  setup is finished, what is active, and what starts a conversation (the wake phrase, or the Start
  talking button). With Blind Assistant chosen it says how a live conversation starts.
- **Live conversation needs.** When the chosen AI cannot run a live conversation, the Ready page says
  what is missing (a key that can, or glasses) instead of leaving it to be found in the model sheet.

### 4. Proof (P3)

- The UI audit covers pages 6 to 8 on the ordinary route.
- The entry journey audit is redone at today's page order.
- The participant run Plan FF owes is this plan's exit: a blind person completes setup and a first
  conversation unaided, recorded per step as independent or assisted.

## Phases

| Phase | What | PR |
|---|---|---|
| P0 | `KeyCheckOutcome` and the fetcher's reason; true permission results and re-read on return; Meta AI failure wording from the diagnosis; camera permission sentences | one |
| P1 | First focus, announced reveals, key field name and order, Paste confirmation, Skip hint | with P0 |
| P2 | Blind Assistant row, concept sentences, landing line, live-conversation needs | one |
| P3 | Audit pages 6 to 8, redo the journey audit, participant run | docs, then the run |

## Tests

- `KeyCheckOutcome`: refused, could not check, empty, listed; what is spoken for each.
- Permission wording from each authorisation status; the page's status after a return to the app.
- The Meta AI line for each reachability reading names a button that exists (the label is read from the
  same constant the button uses).
- The landing line for Direct, for a live mode, and with Blind Assistant chosen.
- A source guard: every `SessionAnnouncer.say` in setup follows a state change, and no setup page
  reveals a control without one.
- UI: audit pages 6 to 8.

## Check on a phone

With VoiceOver on, from a fresh install: a wrong key is refused aloud; a slow Location answer is
reported correctly; Meta AI not installed is named; coming back from Settings shows the new status;
the Blind Assistant row is first on the Ready page; the landing line is heard after the sheet closes.

## Decisions taken (owner, 2026-12-24, as recommended)

1. **The Blind Assistant row is shown to everyone**, and comes first when VoiceOver is running. A
   low-vision wearer without VoiceOver should find it too.
2. **A key that could not be checked is saved**, and setup says it was not checked. Refusing it would
   block setup on a bad connection. A key the provider refuses is never saved as accepted.
3. **"Skip setup" keeps its label and gets a hint** saying what it skips. Renaming it would change a
   screen every sighted tester already knows.
4. **The participant run has two people**: the tester who reported this, and a second participant who
   has never used the app, for first contact. The owner arranges both; no date is set.

## Not in this plan

- Meta's Developer Mode steps. They go away when the app is released, so nothing here explains them.
- The status card's spoken line and the Live Mode picker (already in review as their own change).
- Starting a live conversation by voice or from the glasses (Plan OU).
- Setup guidance spoken by the app's own voice with VoiceOver off. Setup needs the screen until a key
  exists; revisit after the participant run.
