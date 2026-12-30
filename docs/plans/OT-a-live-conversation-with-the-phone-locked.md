# Plan OT — A Live Conversation with the Phone Locked (and saying so when the pictures stop)

**Status:** 🚧 P0 merged 2026-12-25 (PR 1559, build 912: `LockedSessionPolicy`, the parked, blur and return
lines, the model's instructions, no opaque frame or pin to a live model, one support report line). Unit
tests and the accessibility audits passed in CI; the new lines were translated 2026-12-26, and nothing has
been run on a phone or glasses. Gemini Live takes no new instructions
mid-conversation, so there the model learns the reason at its next connection; the wearer is told either
way. The lines are spoken without a cue tone, because none of the existing tones means this. P1 (the lock
matrix) and P2 not started; P1 decides P2. Decisions taken 2026-12-24, all as recommended.
**Track:** Glasses, live conversations (Gemini Live, OpenAI Realtime and the other realtime engines).
**Comes from:** a blind tester's question, 2026-12-24: does the camera keep working with the phone
locked? The honest answer today is "it is built to, and nobody has measured it".
**Related:** [Plan HJ](HJ-camera-stream-end-recovery.md) (stream recovery when locked; its P2 lock
matrix is still owed and this plan runs it for live conversations),
[Plan EO](EO-hevc-glasses-stream.md) (the codec and the software decode that survive a lock),
[Plan GU](GU-wake-word-audio-and-power.md) (keeping live conversations when backgrounded; iOS refusing
a non-mixable audio change from the background), [Plan HW](HW-glasses-stream-integrity.md),
[Plan FF](FF-blind-assistant-readiness.md) (the audible lifecycle), Plan OU (the triggers that start a
conversation without the screen).

## Outcome

A wearer starts a live conversation with the glasses camera, locks the phone and puts it away. The
conversation carries on: they are heard, the assistant answers, and it still sees. If the pictures
stop while the phone is locked, the wearer hears that at the time, with the reason, and the assistant
stops answering as though it could see. Before any of this is promised in the app's own words, it has
been measured on glasses.

## What exists (checked 2026-12-24, `main` @ `fa5790dd8`)

Read in code. No device result exists for a live conversation across a lock.

**Built to continue.**
- `UIBackgroundModes` has `audio`, `bluetooth-central` and `external-accessory`.
- On entering the background with glasses connected, the app stops nothing a live conversation uses:
  the session, the microphone and the glasses stream stay up. No live-session type observes the app
  leaving the screen.
- Frames reach the model at about one a second (`cameraService.onVideoFrame` → pin gate → blur →
  `submitVideoFrame`). Nothing on that path checks whether the app is in front.
- The decoder asks for software decode first so it survives a lock, and picture conversion is done on
  the CPU because iOS denies the GPU in the background. The default codec is the one an earlier field
  report found still running when locked.

**Where it can stop, quietly.**

| # | What | Today |
|---|---|---|
| 1 | The glasses end the stream while the phone is locked | The app retries for about 56 seconds, then parks until the app is opened. The wearer is told on return: "The glasses camera stopped while your phone was locked…". Nothing is said at the time. |
| 2 | Blur Bystander Faces is on (off by default, except on a new install in the EEA since [Plan PM](PM-face-blur-on-from-the-start.md)) | Face detection cannot run when the app is not in front. The live path then sends an opaque frame in place of each picture. Nothing tells the wearer or the model, so the assistant is asked about a blank image. |
| 3 | No glasses connected | The camera stream is stopped on backgrounding. The session stays up with no pictures. |
| 4 | Starting while locked | The live-mode Shortcuts open the app, which asks for an unlock. A temple tap needs no unlock, but iOS can refuse to start a non-mixable audio session from the background, and a live conversation's session is non-mixable. Unmeasured. |
| 5 | Scene Narration and on-device models | Stop when backgrounded and say so. iOS does not allow their GPU work there. |

**What the app says today.** The temple-tap help says taps work "with the phone locked in a pocket". No
copy says what a live conversation does when the phone locks, and the support report has no line for
whether the app was in front when a stream ended.

**Tests today.** Recovery, blur availability and the decoder are covered. Nothing pins a live
conversation or its frames across backgrounding.

## Design

### 1. Say it when it happens (P0, headless)

One pure policy, `LockedSessionPolicy`, reads four things the app already has: whether the app is in
front, backgrounded or locked (`CameraService` already folds this), the camera's readiness phase, the
blur switch and whether blur can run. It answers what the session does and what is said.

- **The stream parked while locked.** When the retry ladder gives up, the wearer hears one cue and one
  line through the conversation's own audio: the camera stopped, the conversation goes on, opening the
  app starts it again. The model's instructions are refreshed with the same reason, through the
  refresh that already follows the camera in a live session.
- **Blur cannot run.** The session stops sending frames instead of sending opaque ones, tells the
  model that pictures are paused and why, and tells the wearer once. When the app is in front again,
  frames resume and the model is told. No unfiltered frame is ever sent: this changes what is said,
  not what is protected.
- **Back in front.** Whatever was said on the way out is undone on the way back in one line, only if
  something was said.
- **Support report.** A line for the app's state when the last stream ended, and how many frames a
  live conversation sent while locked.

Each wearer line is spoken once per cause per session and never over the assistant or the wearer.

### 2. Measure it (P1, on glasses)

The lock matrix Plan HJ owes, for live conversations. For each cell: do frames keep arriving, does
audio keep flowing both ways, and for how long.

- Engine: Gemini Live, OpenAI Realtime.
- Microphone: glasses, phone.
- Blur: off, on.
- Locked for 1, 5 and 20 minutes; screen off in a pocket; phone on a charger.
- Start while locked: temple tap, capture button, "Hey Meta" (flagged builds), a Shortcut run from the
  Lock Screen.

The results are written into this plan. They decide what the app may say about locking and which of
the P2 options is needed.

### 3. Act on what was measured (P2)

- **Frames arrive when locked.** Say so in Help and on the live conversation's settings: what
  continues, and that face blurring pauses the pictures. Nothing else to build.
- **Frames stop after a while.** The P0 line already tells the wearer. Add a Lock Screen Live Activity
  state for the camera, and offer "Keep the screen on during a live conversation with the camera" as
  the wearer's choice, off by default. Keep-alive tricks stay ruled out, as in Plan HJ.
- **A locked start is refused by iOS.** The start Shortcuts become `AudioRecordingIntent`s on the
  existing Live Activity, which is the route iOS gives an app to begin recording from the Lock Screen,
  and they stop opening the app. If a temple tap cannot start one, the tap says so instead of failing
  silently.

## Phases

| Phase | What | PR |
|---|---|---|
| P0 | `LockedSessionPolicy`, the parked and blur lines, model instruction refresh, no opaque frames to a live model, support report lines | one |
| P1 | The lock matrix on glasses, written into this plan | docs |
| P2 | Whichever of the three branches the matrix calls for, and the Help copy | one |

## Tests

- `LockedSessionPolicy` over every combination of app state, camera phase and blur.
- One line per cause per session; nothing said on return when nothing was said on the way out.
- With blur on and the app not in front, the live path submits no frame (today it submits an opaque
  one).
- The model's instructions name the cause while locked and lose it on return.
- A source guard: no live-session frame path sends a picture the blur filter has not passed.

## Check on a phone

Start a live conversation with the camera, lock the phone, ask what it sees after 1, 5 and 20
minutes. Then switch Blur Bystander Faces on and repeat: the app says the pictures are paused, and the
assistant says it cannot see instead of describing a blank image.

## Decisions taken (owner, 2026-12-24, as recommended)

1. **Blur on, phone locked: the pictures pause and the app says so.** A live model is never sent an
   opaque frame in place of a picture. Nothing unfiltered is sent either.
2. **The spoken line is for every wearer**, not only with Blind Assistant selected. A locked phone has
   no screen to show the notice on.
3. **"Keep the screen on during a live conversation with the camera" is built only if P1 shows frames
   stopping.** It costs battery and leaves an unlocked phone in a pocket, so it is the wearer's choice
   and off by default.

## Not in this plan

- On-device description while locked. iOS does not allow the GPU work in the background
  (Plan FF, PR6).
- The phone's own camera in a live conversation, locked or not. It is never a live source.
- Triggers for starting and stopping (Plan OU). This plan only measures whether a locked start works.
- A new connection type for continuous video (Plan OQ). Its video track uses the same blur relay and
  the same policy.
