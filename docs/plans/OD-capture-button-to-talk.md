# Plan OD — The Capture Button to Talk (press to talk, double press to talk about what you see)

**Status:** 🚧 P0–P2 built headless 2026-12-14 (one branch, one PR); P3 device pass owed. See *As built*.
**P4 built 2026-12-29:** the camera starts with the press; glasses check owed.
**On by default since 2026-12-27** (owner), before that pass; decision 2 is replaced. Everyone on a flagged
build now has the glasses' session held open while connected, and a tap handled by *A tap on the touchpad*.
**Track:** Glasses. Flagged TestFlight builds only (`AVENKIN_DAT_EXPERIMENTAL=1`, Plan
[JV](JV-dat-experimental-testflight-lane.md)); the store build and the phone-only build have none of it.
**Comes from:** the owner, 2026-12-14, after seeing another glasses app use the capture button this
way: "if we can now use it even experimentally, then sure."
**Related:** [Plan JV](JV-dat-experimental-testflight-lane.md) (the flagged lane, the Inputs probe, and
the rule this plan changes), [Plan GJ](GJ-remappable-temple-gestures.md) (temple taps, whose actions,
earcons and resolver this reuses), [Plan MU](MU-the-lens-read-at-work.md) §7 and
[Plan NB](NB-twist-to-zoom.md) §6 (the other holders of the session's one Inputs capability),
[Plan FF](FF-blind-assistant-readiness.md) (the lifecycle earcons).

## Outcome

On a flagged TestFlight build with **Capture button to talk** switched on, a short press of the
glasses' capture button starts a conversation, exactly as the wake word or a temple tap does. A double
press starts one about what the wearer is looking at: the glasses camera takes a still when the
question is sent, and the question goes to the model with it. Holding the button is left to Meta
(video). The wake word keeps working beside it, and the tones the wearer already hears say when the app
is listening, when the request went (the thinking sound) and when it stopped listening.

## What exists (checked 2026-12-14)

- **The SDK side is built.** `MetaInputsSource` (flagged) adds Meta's Inputs capability on the pair's
  shared `DeviceSession` and already maps `.capture(.shortPress / .doublePress / .hold)` to
  `GlassesInputKind.capture(_)` with origin `.captureButton`.
- **It is never asked for.** Plan JV P2 says "**Never:** `captureButton` (Meta's camera)", and
  `DATExperimentalGuardTests` pins the three configurations that exist (the probe's, and the page
  view's two), none with the capture button.
- **The session has one Inputs capability.** The probe, the Motion probe and the page view's band
  channel already take turns with it (`LensBandNavService.yield()`).
- **Talking is built.** `TempleActionResolver` decides what "talk" means now (start, interrupt a reply,
  ignore while thinking), `performTempleEffect(.startListening)` starts it in every mode, and
  `TempleEarcon` / `playLifecycleEarcon` carry the tones. A wake word with a custom phrase exists
  (`Config.wakePhrase`).
- **Talking about a picture is half built.** `captureAndAnalyzePhoto(glassesOnly:)` takes a glasses
  still and asks a fixed prompt; nothing joins a still to the wearer's own spoken question.

## Decisions taken (owner, 2026-12-14, as recommended)

1. **JV's rule changes for this one use.** The capture button may be asked for, in a flagged build, by
   one configuration only: `InputsConfiguration(sources: [.captureButton], consumeBack: false)`. The
   probe's configuration is unchanged; the action button and `consumeBack: true` stay never.
2. *(Replaced 2026-12-27: on by default.)* **Off by default** (`DATExperimentalPolicy.Feature.captureButtonTalk`). Nobody
   knows yet whether Meta still takes its own photo on a press while an app listens; until the device
   pass says, the wearer opts in knowing it might.
3. **Short press = Talk, double press = Talk about what I see, hold = nothing.** Short and double are
   each a picker over the temple-tap actions (GJ's list plus the new one), so a tester whose short press
   also takes Meta's photo can move talking to the double press. Hold stays Meta's video and is not
   offered.
4. **"Talk about what I see" is a new `TempleAction`, in every build.** `.talkAboutView` resolves like
   `.startTalking`, and also needs `glassesCameraReady` (else `.ignored(.noGlassesCamera)`, the
   existing spoken line). It sets a one-turn flag; when that turn's question is sent, a still is taken
   from the glasses only (no phone fallback, as for every tap photo) through the existing photo-turn
   path with the wearer's words as the prompt. If the still fails, the question goes without it and the
   reply says so. In a live mode it starts the session as Talk does (they already see). The temple taps
   can be set to it too, so store builds get it without the button.
5. **No new tones.** Listening start, the thinking sound when the request goes, and the end-of-listening
   tone are the three the wearer asked for; adding a fourth would double the "sent" cue.
6. **Who holds Inputs, first wins:** a probe run, then the page view's band channel, then the capture
   button. The capture-button channel yields to either and comes back when they hand the capability
   back. A combined configuration (button and band in one) is left for after the device pass.
7. **A standing session costs battery, and that is the opt-in's price.** The channel keeps the pair's
   session started while the glasses are connected and the switch is on. The device pass measures it
   (JV's battery rule); if it is costly the switch's footnote says so.
8. **The support report says what happened**: the switch's verdict, whether the channel is listening,
   held or failed (with `InputsProbeFailure`'s case), and the last few presses with what each did
   (`TempleOutcome`, case names only).

## Phases (one PR)

- **P0 — core, every build.** `TempleAction.talkAboutView` and its resolver rule; the one-turn look
  flag and the still joined to the spoken question; `CaptureButtonMap` (short, double → action; hold
  never) with its defaults and storage; a pure `CaptureButtonPolicy` that turns a `GlassesInputKind`
  into a gesture; the report lines. Headless tests.
- **P1 — the flagged channel.** `CaptureButtonTalkService` under `Sources/Glasses/Experimental/`
  (`#if DAT_EXPERIMENTAL`), modelled on `LensBandNavService`: opens when connected, switched on and
  nobody ahead of it holds Inputs, yields to the probes and the band channel, never reopens a failed
  channel for the same connection, and hands every press to the temple dispatcher's resolver and
  earcons. `DATExperimentalFeatures` wires it. The guard tests' configuration pins gain the one line;
  the JV plan and `dat-conventions.md` record the changed rule.
- **P2 — settings.** In Devices & Privacy › Glasses › Experimental (flagged builds only): the switch,
  its footnote (Meta may also take a photo; it keeps the glasses' session open), and the two pickers.
- **P3 — device pass (owed).** On Gen 2 and Ray-Ban Display: does Meta also take a photo or video on
  each press while subscribed; do short and double presses both arrive; latency press → listening tone;
  a locked phone; music playing; the wake word beside it; battery per hour with the channel standing;
  whether Meta enables Inputs for release-channel testers or only Developer Mode glasses (JV's open
  question).

## As built (2026-12-14)

Built as written; where the plan left a choice open, or the code differs:

- **The look turn rides the spoken photo turn.** The flag (`TalkAboutViewFlag`) is taken at the top of
  the Direct-mode routing of the next question, whatever handles it, so it never outlives that turn;
  it is also cleared where the agent-turn flag is (the conversation ending). The photo handler then
  takes the turn with the wearer's persona-stripped words as the prompt (`TalkAboutViewTurn.prompt`),
  a still from `capturePhoto(allowPhoneFallback: false)` (the same deliberate shutter path as a spoken
  "take a picture", so the same privacy-filter standing), and no shutter tone (decision 5). With no
  link, or a still the glasses would not take, the question goes alone and the reply begins "I couldn't
  get a picture from the glasses, so this answer is without one." A model failure after that is spoken
  as a model failure, not a camera one.
- **An interruption carries the look too.** `.talkAboutView` resolves to
  `TempleEffect.talkAboutView(interrupting:)`: in standby it listens (the listening tone is its cue),
  while a reply is spoken it barges in as Start talking does (the accepted tone) and arms the flag. In a
  live mode it starts or interrupts the session as Start talking does and arms nothing.
- **A ring clench needs a double for it**, as for the other actions that take a picture.
- **Held behind, in practice.** `DeviceSessionCoordinator` records holders as a set, so two holders of
  `.inputs` would collapse into one and the first release would hand the session's Inputs back for
  both. The channel therefore never holds Inputs beside another: before the band channel opens (the
  page view coming onto the lens with the band switched on, or a settings change that reopens it) and
  before either probe starts, the capture button `yield()`s and waits for any open in flight; it comes
  back once no probe runs and the band channel is not listening (including when the band failed or
  ended for that view). One narrow window is left: the band channel stopping while its own open is
  still in flight (the view leaving the lens within a moment of arriving) can let the capture button
  ask before the band's late open has taken its Inputs off again; the capture button's add would then
  fail and stay held off for that connection. The device pass should watch for it.
- **Held off for the connection.** A failure or an end (including `inputsEnded`, which Meta's guide says
  also comes when the glasses are taken off) holds the channel off until the link changes; switching the
  feature off and on again asks again. Whether taking the glasses off and on should reopen it is a P3
  question.
- **The report.** A `Capture button:` line in every glasses build (full report and technical details):
  "not in this build", or the verdict, the channel (`idle`, `opening`, `listening`, `heldBehind`,
  `failed (case)`, `ended (reason)`), what press and double press are set to, the press count and holds
  left to Meta; then up to five presses with the time, the gesture, the action and what it did (the
  temple taps' log token). A Quick Action is named only as `quickAction`, never by id.
- **Settings.** The switch "Capture button to talk"; the pickers (Press, Double press) show while it is
  on and offer the temple taps' list (the picker logic now shared as `TempleActionPicker`); the footnote
  reads "Press the capture button on your glasses to talk to Avenkin. Holding it stays with your
  glasses. Meta may also take a photo when you press. Keeps the glasses' session open, which uses some
  battery." These strings are in the catalog in 15 languages.

## First device run (2026-12-20, build 858)

The button works and the turn did not. With the wake word on, all five short presses arrived and
resolved to listening, the tone played, and dictation ended with "no speech" 0.06 to 0.37 s after it
opened. The phone's log shows why: the button's turn reused the engine the wake listener was running
on and left its recognizer there. Opening dictation ended that recognizer, the listener restarted
itself 300 ms later, and its new recognizer ended the dictation. The first press also lost its mic:
the hands-free link it had asked for arrived as a new device, and the listener's recovery moved the
session back to the phone.

Fixed for every trigger, not only this one: a turn stands the wake recognizer down before it records
(`WakeWordService.yieldRecognizerToTurn()`, from the turn's engine step and again from dictation
itself), a glasses mic that arrives under a turn is left to the turn (`turnOwnsCapture`), and closing a
settings screen no longer restarts the listener under a conversation. Not yet pressed on glasses.

Seen on the same run, for P3: the glasses' mic took 1.3 to 2.8 s to come up after a press, and two of
the five presses fell back to the phone's mic after about 4 s.

## A tap on the touchpad (2026-12-22)

The owner, with the switch on: a tap no longer plays or pauses music. Meta's Inputs guide explains it:
while a session runs and the lens shows nothing interactive, a one-finger tap pauses or resumes the
**session**, and tap and hold stops it. Neither reaches the app or the phone's player, and this
channel keeps a session open the whole time the glasses are connected.

The app does see the session go from `started` to `paused`, so (`SessionTapPolicy`) half a second after
a pause:

- the capture button alone is on the session, the glasses are not known to be off, and it is still
  paused: do what the tap would have done, then `resume()` the session. That is play or pause music, or
  the wearer's one-tap action while the temple taps hold Now Playing;
- another app Avenkin can't control is playing (a podcast): resume, the refused tone, and nothing
  started over it;
- the camera, the lens or a probe shares the session, or the glasses are off: left alone.

"Play or pause music" is the temple taps' action, so it reaches Apple Music and Home Assistant speakers
only. The report's line counts the pauses and says what the last one came to; the log has
`captureButtonSession` and `captureButtonTap`.

**Not yet seen on glasses**, all for P3: that a tap does pause a session holding only Inputs; that
taking the glasses off reads as not worn within the half second; that `resume()` brings the button back;
what two and three taps do while a session is open; and tap and hold, which ends the session and so
leaves the button silent until the glasses reconnect.

## P4 — the camera starts with the press (2026-12-29)

A cold glasses camera takes up to about 20 seconds to give its first picture, and "talk about what I
see" only started it when the question was sent, so the whole wait came after the wearer had stopped
talking. The press now starts it.

- **The photo is still taken when the question is sent.** What was in view at the press may not be
  what the question is about.
- **Starting is not asking.** The early start reads the camera permission and never asks for it,
  because asking leaves for Meta AI in the middle of the question. The photo asks, as before.
- **The photo waits for a start already under way** instead of beginning a second one. If the early
  start failed, the photo starts the camera itself, except when the glasses refused this build.
- **A press nobody follows up puts the camera away**: when the conversation ends before a question,
  or after 45 seconds. Then the ordinary idle minute, as after any photo.
- **Every way in**: the capture button, a temple tap, a ring or a controller, in Direct mode. Other
  makers' glasses have no slow start, so nothing changes there.
- **"low" video is raised to "medium"** for this start, as in the live modes, because the wearer is
  talking over the same Bluetooth link.

The capture light comes on at the press rather than after the question, which is when the wearer asked
for the camera. The log has `capturePreparing`, `capturePrepared` (with seconds) and
`capturePreparationFailed`.

**Owed on glasses:** press to answer, cold and warm, before and after; whether opening the glasses'
microphone and camera at the same moment ends either (field reports say it can on some software); and
that the light goes off after a press with no question.

## Risks

- **Meta takes the photo anyway.** Then a short press both talks and photographs. Decision 3's pickers
  are the fallback; the device pass decides the defaults.
- **Meta changes the experimental API in a minor.** The lane is pinned and flagged; a bump rereads it.
- **Testers without Developer Mode may get nothing.** The channel then fails with a case the report
  names; the switch changes nothing else.

## Out of scope

The action button (no hardware), Back, a combined button-and-band configuration, any store-build path
to the capture button (there is none: Inputs is experimental).
