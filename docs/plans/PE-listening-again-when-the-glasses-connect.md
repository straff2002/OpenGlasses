# Plan PE — Listening Again When the Glasses Connect (an automation starts the wake word, and a history says why it didn't)

**Status:** 🚧 P0 + P1 built 2026-12-29 (one PR), headless. A phone check with glasses is owed.
**Related:** Plan [GU](GU-wake-word-audio-and-power.md) (which microphone waits for the wake word),
Plan [ON](ON-go-to-sleep-and-wake-up.md) (asleep stays asleep), Plan
[HX](HX-glasses-link-and-device-state.md) (what "connected" means), Plan
[OW](OW-a-catalogue-of-shortcuts.md) (the app and Shortcuts).

## Trigger

While Avenkin is running, glasses that connect already get the wake word back by themselves. iOS can
stop an app nobody has looked at for a while, and then nothing in Avenkin runs when the glasses
connect: the wearer says the wake word to nobody and has to take the phone out.

An app cannot start its own microphone from the background. A Shortcuts automation the wearer made
can, through an action iOS allows to record.

## What it does

- **A Shortcuts action, "Listen for Wake Word".** It starts the wake word without opening the app and
  without starting a conversation. The wearer attaches it to the "Bluetooth, Is Connected" automation
  for their glasses, set to Run Immediately.
- **A screen that says how**, in Devices & Privacy › Glasses › Listening When Glasses Connect. iOS
  gives an app no way to add an automation, so the three steps are written out.
- **A history on the same screen**: the last 20 runs, each with what it came to. The full report has
  the last five.

## Design

- **It never undoes a choice.** Listening switched off, asleep, muted, Push-to-Talk Mode, or the app
  disconnected from the glasses: it leaves things as they are and the history says which. Putting
  glasses on is not the same as saying "wake up".
- **It leaves a conversation, a live session or a recording alone.**
- **It asks the listener to start even when one seems to be up.** After iOS has stopped the app for a
  while the flag can say "listening" with nothing behind it; the listener's own health check settles
  it, and does nothing to one that works.
- **A Live Activity is on screen before the microphone opens, and still there when the action ends.**
  iOS ends an app that breaks this rule. With Live Activities switched off the action does nothing
  and says so.
- **A failure is shown once in 15 minutes at most.** Shortcuts shows the wearer an action's error, so
  the app needs no notification of its own. Glasses going in and out of range must not become a row
  of them. Every run is in the history either way.
- **The history holds times and reasons only.** No glasses are named.

## Limits

- If iOS has *closed* the app rather than paused it, a background run may find no app to talk to. The
  history then says "iOS had closed Avenkin", and opening it once puts it right.
- The action cannot tell which device connected. The automation names it.

## Phases

- **P0** ✅ The decision, the outcomes, the history and the once-in-15-minutes rule, with tests.
- **P1** ✅ The action, the screen, the search entry, the report line.
- **P2** The phone check: phone locked in a pocket, app paused by iOS and then closed by it, glasses
  connecting each time; music playing; another app holding the microphone.
