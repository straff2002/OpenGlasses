# Plan PU — Pace Cues on a Run (a short spoken nudge when you drift out of your range)

**Status:** 📝 Drafted 2027-01-01. Nothing built. The owner took the recommended answer to all
five decisions the same day; building waits for the App Store launch, though P0 can go in sooner.
**Track:** Everyday use. Behind the launch work.
**Builds on:** `FitnessCoachingTool` (`fitness_coach`), [Plan MZ](MZ-smart-ring.md) §5 (the ring's live
heart rate), [Plan FB](FB-scan-assist.md) (`ScanAssistCueGate`, which waits its turn to speak).
**Relation to [Plan JA](JA-guided-workouts-and-nutrition-trends.md):** a smaller first piece of its
Part A. JA covers timed runs, intervals, splits and distance, and its distance cues need location in
the background, which the app doesn't have. Step rate and heart rate need no location, so this can
ship first. JA's guided session then uses this plan's rules instead of writing its own.

---

## Trigger

You can start a run by voice, save it to Apple Health, and ask for your heart rate if you wear the
ring. Nothing speaks up while you run. A runner who wants to keep easy, or keep a quick step, has to
stop and ask.

## Outcome

- "Start a run and keep me around 170 steps a minute." → "Run started. I'll tell you if you drift
  from 165 to 175 steps a minute."
- You slow to 158 for a while → "Quicker, shorter steps."
- You settle back into range → one soft tone, then nothing.
- "Start an easy run, keep my heart rate under 145." → at 152 for a while → "Ease off."
- "Make it 160." changes the range without stopping the run. "Stop the coaching" ends the cues and
  keeps the run going.
- In range, the app says nothing at all.

It works with any glasses or earphones, because the phone counts the steps.

## What exists today (read 2027-01-01, `main` at build 979)

| Piece | Today |
|---|---|
| Run | `start_workout` keeps a type and a start time in memory; `stop_workout` saves it to Health. Lost if the app is closed. |
| Step rate | Not read. `CMPedometer` is used only for today's totals (`step_count`, `MotionStepCounter`). It also offers live updates with a current step rate. |
| Heart rate | `RingService` streams it while a workout runs; `freshHeartRate` is nil once a reading is 15 s old. |
| Apple Watch heart rate | No live path. The watch app has no Health access; that is [Plan GM](GM-watch-map-and-list-surfaces.md) P3, not built. |
| Speaking unasked | `SpeechSource.alert` lowers music and pauses a podcast for the line. `onDeviceOnly` keeps the line off cloud voices. |
| Waiting its turn | `ScanAssistCueGate` holds a cue while you, the assistant or VoiceOver is speaking. |
| Phone locked | The app keeps running while it holds audio, which it does when it is listening for the wake word. With listening off, nothing holds it. |

## Design

### The rules (`RunPacePolicy`, pure)

Readings and the time go in; a cue, a tone or nothing comes out. No model is involved while you run.

| Rule | Starting value |
|---|---|
| Quiet at the start, to warm up | 60 s |
| Step rate is averaged over | 15 s |
| Out of range for this long before a cue | 20 s |
| Shortest gap between cues | 60 s |
| Same direction three times with no change | then every 3 min |
| Back in range for 10 s after a cue | one soft tone |
| Walking, stopped, or no step rate | silent, and the 20 s starts again |
| Heart rate reading older than 15 s | ignored, never guessed |

- **Range.** A single number for steps becomes that number ± 5. "Under 145" is an upper limit only.
  Accepted: 120–220 steps a minute, 80–210 beats a minute. Outside that, it asks again.
- **Both set.** Heart rate wins, and only one cue is spoken.
- These values are guesses until someone runs with them. They live in one place so a run can
  change them.

### The words (`RunPacePhraser`, pure)

| Drift | Cue |
|---|---|
| Steps too slow | "Quicker, shorter steps." |
| Steps too fast | "Slow your steps a little." |
| Heart rate too high | "Ease off." |
| Heart rate too low | "Pick it up a little." only if the wearer set a lower limit; otherwise nothing |
| Readings stop for 60 s | once: "I've lost your heart rate." or "I can't count your steps." |

Cues go in the catalog like any other text, so they are spoken in the wearer's language. They carry
no numbers; "How am I doing?" gives those.

### The live part (`RunPaceService`)

- Starts and stops with the workout. Reads `CMPedometer.startUpdates` and the ring behind small
  seams, so tests can feed both.
- Speaks through `ScanAssistCueGate`. A cue that has waited 10 s (the gate's own limit)
  is dropped, since it may no longer be true. Walking directions and calls win: the cue is dropped, not queued.
- Uses `source: .alert` and `onDeviceOnly: true`: no network wait on a run, and nothing about the
  wearer's body goes to a cloud voice.
- **`fitness_coach`** gains `steps_per_minute`, `heart_rate_max` and `heart_rate_min` on
  `start_workout`, plus `set_pace` and `stop_pace`. `status` adds the step rate. The longer
  description is counted with [Plan PO](PO-room-for-more-tools.md)'s guard.

### With the phone locked

This decides whether the feature is any use, since a phone on a run is in a pocket.

- **Listening on:** the app should keep running and keep getting steps. Not yet tried.
- **Listening off:** iOS pauses the app soon after the phone locks, and the cues stop. The app says
  so at the start: "Turn listening on, or I'll go quiet when the phone locks."
- No silent audio is played to stay awake. An optional step beat (P2) is real sound, and would keep
  the app running by itself.

### Privacy and safety

- The wearer sets every number. The app never suggests a heart rate, works out zones from age, or
  says what a reading means.
- Readings stay on the phone and are not kept beyond what the workout already saves to Health.
  `status` follows `HealthSummaryDeliveryPolicy`, as it does now, before a model sees a heart rate.
- The Fitness Coach switch turns this off too. No new permission: motion and Health are
  already asked for. The motion text says "to report daily activity", so P1 adds pace on a run to it.

## Phases

**P0 — Rules and words.** `RunPaceRange`, `RunPacePolicy`, `RunPacePhraser`. Tests: every row of
both tables; a noisy reading at the edge of the range gives no cue; stopping at a crossing gives no
cue; heart rate wins over steps; a stale heart rate is ignored.

**P1 — On the phone.** `RunPaceService`, the tool's new actions, the listening-off warning, the
motion permission text, catalog text. Tests: a scripted 20-minute run gives exactly the expected cues; a call and a walking direction
each drop a cue; stopping the run stops the step updates. **Check on a phone before it merges:**

1. Locked in a pocket with listening on, do step rates keep arriving for 30 minutes?
2. Is the step rate within 5 of a hand count over one minute, in a pocket and in an armband?
3. How late is a cue after a real change of pace?
4. What does 30 minutes cost in battery?

If check 1 fails, stop and come back to the owner; the rest is not worth shipping.

**P2 — Extras, only if P1 is used.** An optional soft step beat at the target rate, and a card on the
lens while out of range. The sound stays the cue, because the lens sleeps and we have not confirmed
that a new card wakes it.

## Decisions (settled by the owner, 2027-01-01)

1. **Steps and heart rate both ship in P1.** The rules are shared; only ring wearers get heart rate.
2. **Listening off with the phone locked:** warn at the start. The app does not turn listening on.
3. **Heart rate too low:** say nothing, unless the wearer set a lower limit.
4. **Podcasts pause for each cue,** as they do for other alerts. A cue is about two seconds, at most
   one a minute.
5. **Built after the App Store launch.** P0 is small and can go in at any time.

## Out of scope

Pace per kilometre, distance, routes, intervals and timed runs (JA). Live heart rate from Apple Watch
(GM P3). Step counting from the glasses' own sensors, which Meta allows only in test builds. Training
plans, recovery scores and any medical reading of heart rate.
