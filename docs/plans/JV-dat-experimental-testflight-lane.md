# Plan JV — Meta's Experimental Glasses Features, TestFlight Only ("Hey Meta, open Avenkin" and glasses gestures)

**Status:** 🚧 P0 + P1 built 2026-11-17 (headless; one branch). P2's Inputs probe built 2026-11-17
(headless; stacked on it); its device run is owed with P3, and the gesture map waits for it. The
probe also listens to the Neural Band (2026-11-19), so the same run answers Plan MG P5. **First
device run 2026-11-19, on a Ray-Ban Display with its Neural Band (flagged build 737):** band swipes
and pinches reach the app cleanly, a drag arrives only as short bursts, the touchpad sent nothing,
each run ended when the glasses ended the session, and "Hey Meta" failed with `channelError` on that
pair (P3, *First results*). The Gen 2 run is still owed. Owed:
P1's device questions and the probe run (P3), the flagged builds' own TestFlight group, a catalog
sync for the new strings (the resolver's six failure sentences in every build; the Settings toggle
and its footer, and the probe's section, only in a flagged one), then P2's map. Drafted 2026-10-26;
owner decision taken the same day (below).
**Origin:** issue 857 (2026-10-26). A tester with Ray-Ban Meta Gen 2 glasses, using Qwen in mainland
China, asked for a low-power way to start Avenkin from the glasses with the iPhone locked in a
pocket: "Hey Meta, open Avenkin" through Meta's voice invocations, or a gesture of the app's own that
leaves Meta's music, camera and assistant controls alone.
**Related:** Plan [GJ](GJ-remappable-temple-gestures.md) (temple taps; its P2 device run is still
owed and runs alongside P3 here), Plan [JE](JE-store-build-glasses-suspension.md) (the store copy
suspends the glasses), Plan [GU](GU-wake-word-audio-and-power.md) (wake-word power),
`.claude/rules/dat-conventions.md`.

---

## Why this needs its own lane

Both features exist in the DAT 1.0.0 we already pin, and both are labelled **[Experimental]**. The
SDK's changelog says experimental features "can be built and tested against, though apps using them
cannot be published yet":

- **Voice invocations.** `VoiceInvocationsStream` (in `MWDATCore`, which we link) delivers
  `VoiceInvocation` requests to the app. The only one is `LaunchApp` (`responseHandle`,
  `deviceIdentifier`). The app answers it through `ResponseHandle.sendSuccess(actionOutput:)` /
  `sendFailure(actionOutput:)`. Failures arrive as `VoiceInvocationError`. The stream is created
  with `init(wearables:)` and started per device with `start(deviceIdentifier:)`; it needs no
  `DeviceSession`. `MockDeviceTestClient.sendLaunchAppAction(deviceId:)` drives it from a UI test.
- **Inputs.** The `MWDATInputs` module (not linked today) adds `DeviceSession.addInputs(configuration:)`
  → `Inputs`, whose `events` stream carries `InputEvent`: `nav(direction:)`, `select`, `back`,
  `button(.action)`, `capture(.shortPress | .hold | .doublePress)` and `drag`. Each event carries an
  `InputSource` (`captouch`, `captureButton`, `actionButton`, `neuralBand`, `neuralBandDrag`).
  `InputsConfiguration` picks the sources, and `consumeBack` defaults to `true`, meaning the app
  takes the back gesture for itself.

## Decision (owner, 2026-10-26)

TestFlight builds may carry these features; App Store builds never do. The owner chose **an opt-in
generation flag in the same app** over checking the install channel at runtime and over a separate
beta app:

- `AVENKIN_DAT_EXPERIMENTAL=1 ./Scripts/generate-xcodeproj.sh` adds `project.experimental.yml`.
  That spec links `MWDATInputs`, sets `-D DAT_EXPERIMENTAL` and stamps the build. Without the
  variable, the project is exactly today's.
- Every line that touches an experimental API is compiled only under `#if DAT_EXPERIMENTAL`. An
  unflagged binary does not contain it, as opposed to containing it switched off.
- **Publishing is unaffected.** Every unflagged build is a store candidate, as now, and the App Store
  version is one: the glasses build without Meta's experimental features (owner, 2026-12-29).
- A flagged build is **never submitted for review**. App Store review checks the binary it is
  given, so an unflagged build has nothing experimental in it to see. (The rule is Meta's; Apple
  has none here. Beta App Review sees flagged TestFlight builds, and that is fine.)

**The cost, accepted with the decision.** JE's premise is "one upload serves both channels": the
build testers ran is the build promoted to the store. A flagged build cannot be promoted, so each
store release needs **its own unflagged upload** from the same commit. That costs one more archive
and one more build number per release. The unflagged build also differs from what the experimental
testers ran by exactly the flagged code, which is why P0 keeps that code off every path the
unflagged app runs.

## What was built (2026-11-17)

- **P0.** `project.experimental.yml` links `MWDATInputs`, sets `AVENKIN_DAT_EXPERIMENTAL: "YES"` and
  defines the condition in `SWIFT_ACTIVE_COMPILATION_CONDITIONS`, per configuration at the project
  level (`DEBUG DAT_EXPERIMENTAL` / `DAT_EXPERIMENTAL`, as the phone-only overlay does), not `-D` in
  `OTHER_SWIFT_FLAGS` (which an overlay would have to restate in full) and not on the app target
  alone (the unit-test target must compile the flagged-only tests too); `-showBuildSettings` shows
  it on the app and test targets in Debug and Release. A build
  phase prints a "TESTFLIGHT ONLY" warning on every flagged build. `generate-xcodeproj.sh` adds the
  spec only under `AVENKIN_DAT_EXPERIMENTAL=1`, refuses it when any CI / Xcode Cloud marker is set or
  with `OPENGLASSES_PHONE_ONLY=1` (the phone-only build has no glasses SDK since `project.glasses-sdk.yml`),
  and prints a loud banner. The stamp is `AvenkinDATExperimental` in the authored `Info.plist`
  (`"NO"` in base; the phone-only derivation writes `"NO"` literally and its artifact check fails
  anything else). `AppBuildIdentity.datExperimental` reads it and the report's first line reads
  `… · TestFlight · DAT experimental · glasses-beta · com.…`. `DATExperimentalPolicy` (pure) is the
  verdict above, with its line beside `Build variant: … · Glasses:` in the report. `DATExperimentalGuardTests`
  holds the four checks, plus the generator's refusals and a roster of the three `DAT_EXPERIMENTAL`
  call sites outside `Glasses/Experimental/` (the start-up call, the Settings section, the policy's
  own `isCompiledIn`). `Scripts/check-archive-dat-experimental.sh` (tested by
  `Scripts/tests/test_check_archive_dat_experimental.py`) also accepts a `.app`, looks for Motion and
  Speech too, and reads load commands as well as `Frameworks/`.
- **P1.** Outside the lane, compiled and tested in every build: `VoiceInvocationResolver` (over
  `TempleContext` plus "another person is on the line"), `VoiceInvocationLedger` (the support report's
  per-glasses record: each request with the app's run state and lock state, how and how fast it was
  answered and whether the SDK took the answer, a result that came after the deadline, stream errors
  and link drops with the seconds since the last request — for the HFP field report), a
  `.voiceInvocation` live-activation source (explicit), and `GlassesConnectionService.connectedDeviceIds`.
  Inside `Glasses/Experimental/`: the `VoiceInvocationSource` seam, `MetaVoiceInvocationSource`
  (one `VoiceInvocationsStream` per device on `Wearables.shared`, listeners in a `ListenerTokenBag`),
  `GlassesVoiceInvocationService` (streams follow `connectedDeviceIds`; one answer per request, the
  first of the action's result and a 5 s deadline), `DATExperimentalFeatures.start(appState:)` and
  the Settings section **Hey Meta, open Avenkin** (default on). The service is tested with a
  fake source in a flagged project only; no `MockDeviceTestClient` UI test yet (the UI-test target
  does not link the mock client).
- **P2, the Inputs probe only (no map).** Compiled and tested in every build:
  `InputsProbeRecord.swift` (`Services/Triggers/`): the app's own words for an input
  (`GlassesInputKind` with direction, press type or drag phase, never coordinates;
  `GlassesInputOrigin`), the capability's states and errors, the stop reasons and refusals;
  `InputsProbePolicy` (five minutes, the touchpad and the Neural Band, Back left to Meta, and the start refusals:
  not in this build / channel / no glasses, a run already going, no connected link); and `InputsProbeLedger`, the support report's record
  while it has a run — each input with its source, milliseconds since the run started and whether
  another app's audio was playing (`isOtherAudioPlaying`, the media trigger's reading), state
  changes and errors, how the run ended, after how long, and the glasses' battery at each end with
  a coarse points-per-hour figure. 500 inputs and 100 states/errors per run, saying when it
  truncated; the last three runs. `DATExperimentalPolicy.currentForDiagnostics()` is the verdict
  with the switch on: the probe has no switch of its own, the press is the switch.
  `DeviceSessionOwnership.Capability` gained `.inputs`; nothing else in `DeviceSessionCoordinator`
  changed (its device-bound `acquire(_:deviceId:)` came with the camera and lens sharing one
  session). Inside `Glasses/Experimental/`: the `InputsSource` seam, `MetaInputsSource` (acquires `.inputs`
  on `DeviceSessionCoordinator.shared` for the connected device, beside the camera and the lens
  when they are on; starts the session unless it is started or starting, waits for `started`, then `addInputs(configuration: InputsProbeConfiguration.sdk)`, which is
  `InputsConfiguration(sources: [.captouch, .neuralBand, .neuralBandDrag], consumeBack: false)`), `InputsProbe` (one run at a
  time; stops at five minutes, a link drop, the session ending under it, or Stop) and the
  Developer panel's **Glasses Inputs** section — the fourth roster call site. Handing the hold
  back stops the session only when the probe was its last holder. `DATExperimentalGuardTests`
  pins the configuration line and the one `addInputs` call, bans the Inputs type names outside the
  folder, and checks the pure policy.
- **The Neural Band joins the probe (2026-11-19).** The sources are now the touchpad, the band's
  presses and swipes (`neuralBand`) and its continuous drag (`neuralBandDrag`), so a run on a Ray-Ban
  Display answers Plan [MG](MG-reading-the-conversation-on-the-lens.md) P5's question (what a band
  drag and a band swipe send, and whether Meta also acts on them) as well as this plan's. The capture
  button and the action button stay out, and Back stays Meta's. A drag streams moves, so moves in a
  row from one source are kept as one ledger entry with a count and the first and last times
  (`drag-move 600 times over 5990 ms`): the rate is in the report, no position is, and a long drag
  can no longer fill the 500-entry cap and crowd out the presses after it.
- **The lifecycle follows Meta's Inputs guide (DAT 1.1 docs, 2026-11-21).** Adding Inputs only
  begins activation, so a run stays `starting` until the capability reports `.active` (or the
  channel reads `.active` once it is open, since the state publisher does not replay). An Inputs
  error now ends the run (`capabilityFailed`) and removes the capability, because a failed one
  stays attached until it is removed; the SDK's own `activationTimeout` after 10 s is that path.
  The event stream finishing without our stop (glasses taken off, a terminal error) ends the run
  too (`inputsEnded`), where it used to wait out the five minutes holding the session.
- **A drag says how far it went (2026-11-21).** The first run could not tell a real drag from a
  pinch's twitch: the probe kept a drag's phase and timing only. Each drag sample now carries its
  `dx` and `dy` (never `x` and `y`), and a run of moves reports its distance along each axis and its
  net change (`drag-move 3 times over 60 ms (neuralBandDrag), travel x 20.0 y 3.5, net x +12.0 y
  -0.5`); a down or up shows its own change only when it moved. Meta promises no origin, range or
  axis direction for that space, so the numbers are compared with each other, not read as pixels.
  This is for the next run's slow drag (MG P5's question), ideally on a DAT 1.1.0 build.

## P0 — The lane (no feature yet)

- **`project.experimental.yml`** adds the `MWDATInputs` product to the app target, appends
  `-D DAT_EXPERIMENTAL` to `OTHER_SWIFT_FLAGS` (keeping `$(inherited)`, `KOKORO_ENABLED` and
  `SHERPA_ONNX_ENABLED`), and sets `AVENKIN_DAT_EXPERIMENTAL: "YES"`.
  `project.base.yml` sets it to `"NO"`.
- **`Scripts/generate-xcodeproj.sh`** includes the file only when `AVENKIN_DAT_EXPERIMENTAL=1`, in
  the same way as `OPENGLASSES_OFFICE_TRANSPORT`, and prints a loud line saying the result must
  never be submitted for review.
- **The stamp.** `Info.plist` gains `AvenkinDATExperimental` = `$(AVENKIN_DAT_EXPERIMENTAL)`.
  `AppBuildIdentity` reads it, and the support report's first line becomes
  `2026.10 (570) · 1a2b3c4d5 · TestFlight · DAT experimental · com.…`, so every report from a
  flagged build says so.
- **`DATExperimentalPolicy` (pure).** A feature runs only when all of these hold: the build is
  flagged; the channel is TestFlight, a development build or the simulator (a flagged build
  promoted to the store by mistake still runs nothing, and on that copy JE never configures the SDK
  anyway); `GlassesSupportPolicy.isSupported`; and the wearer's own switch is on. The policy's
  report line is added to the support report next to JE's `Glasses:` line.
- **Code layout.** All experimental code lives under `OpenGlasses/Sources/Glasses/Experimental/`.
  Each file is wrapped whole in `#if DAT_EXPERIMENTAL … #endif`. The one call site that starts it
  (in the glasses services' start-up) is a single `#if` block that calls a single entry point.
- **Guard tests (`DATExperimentalGuardTests`).** These are source scrapes in the
  `TelemetryOptOutGuardTests` style (`#filePath` repo root):
  1. `project.base.yml`, `project.watch.yml` and `project.tests.yml` never name `MWDATInputs`,
     `MWDATMotion` or `MWDATSpeech`.
  2. `generate-xcodeproj.sh` includes `project.experimental.yml` only behind
     `AVENKIN_DAT_EXPERIMENTAL`.
  3. Any line under `OpenGlasses/Sources` naming `VoiceInvocationsStream`, `LaunchApp`,
     `ResponseHandle`, `import MWDATInputs`, `addInputs`, `InputEvent`, `Camera.photo`,
     `audioCodec` or `audioFramePublisher` sits in a file under `Glasses/Experimental/` whose first
     non-comment line is `#if DAT_EXPERIMENTAL`, or inside the one roster-listed call site.
     (`Camera.photo`, `audioCodec` and `audioFramePublisher` are listed because they are
     experimental too, though this plan uses none of them.)
  4. Base sets the stamp to `"NO"`, the experimental spec sets it to `"YES"`, and the authored
     `Info.plist` carries the key.
- **The artefact check.** `Scripts/check-archive-dat-experimental.sh <path.xcarchive>` reads the
  archived app's `Info.plist` stamp and looks for `MWDATInputs.framework` in `Frameworks/`. It
  prints `STORE-SAFE` or `TESTFLIGHT ONLY — DO NOT SUBMIT`, and exits non-zero when the two
  disagree. This follows the pre-archive staleness lesson: check the artefact, not the source.
- **No new CI, no new repository.** The guard tests run in the existing unit-test job. The flagged
  variant is compiled by hand: in each JV PR before it opens, and by the owner before each flagged
  upload. Flagged code can therefore break unnoticed between flagged builds, and that is accepted
  to keep CI as it is. Xcode Cloud workflows stay unflagged. Flagged archives are made only by
  hand, from the owner's checkout.
- **Release routine** (written into the plan's *Owed* and the release notes template): flagged
  builds go to a TestFlight group of their own, with "Experimental glasses build — not a store
  candidate" in What to Test. The store candidate is the unflagged upload from the same commit.

## P1 — "Hey Meta, open Avenkin"

- **`GlassesVoiceInvocationService`** owns one `VoiceInvocationsStream` per connected device. It
  starts when `GlassesConnectionService.phase` reaches `.connected` for that device (link state, per
  the conventions — never registration) and stops when the device leaves or the link drops. It
  listens on `invocationsPublisher` and `errorPublisher` through a `ListenerTokenBag`.
- **`VoiceInvocationResolver` (pure).** It takes the `TempleContext` the temple taps already build
  and returns an outcome. A `LaunchApp` means what "start talking" means everywhere else:
  - In Direct mode it calls `handleWakeWordDetected(manual: true)`. In a live mode it calls
    `requestLiveSession(_, source: .voiceInvocation)`.
  - While Avenkin is already listening it is a no-op that still answers success. While Avenkin is
    speaking it interrupts and listens.
  - With the wake word muted it still listens, as a temple tap and the Action Button do (owner,
    2026-11-17: asking by name is as deliberate). In a live session whose mic is muted it answers
    failure, with a short reason Meta can say.
  - In a session another person is part of (`liveTranslation`, `expertCall`) it is ignored, the
    same as `ownerBlocksClaim`.
  - The reply goes back through `sendSuccess` / `sendFailure` with an `actionOutput` of at most a
    sentence. A request is never left unanswered: on a timeout of a few seconds the service answers
    failure.
- **Setting.** It lives under Devices & Privacy › Glasses, with no beta label (owner, 2026-11-17), and appears only in a
  flagged build. It defaults **on**, because it fires only when the wearer says the phrase.
- **Tests.** The resolver's table runs headless. The service is tested with a fake stream behind a
  `VoiceInvocationSource` seam. One UI test drives `MockDeviceTestClient.sendLaunchAppAction`. It is
  compiled only in a flagged project, so it runs by hand with the PR, not in CI.
- **Device questions (P3):** does the invocation reach a backgrounded app with the phone locked
  when nothing else keeps the app alive (wake word off, temple taps off)? Does Meta cold-start the
  app when it is not running, or fail? What name does Meta's assistant expect, and is it the name
  registered for the app in Meta's developer centre? Does "Hey Meta" work at all where the tester
  is, and in which language? Meta's assistant may not take Mandarin, and it may not be reachable in
  mainland China.

## P2 — Glasses gestures through Inputs (measure first, then map)

- **Measure before mapping anything.** A diagnostics-only `InputsProbe` in the Developer panel adds
  `Inputs` on the shared `DeviceSessionCoordinator` session (a new `.inputs` capability) with
  `sources: [.captouch, .neuralBand, .neuralBandDrag]` (the band added 2026-11-19) and
  `consumeBack: false`. It logs every event with its source and time, and
  stops itself after five minutes. P3 answers what it finds:
  - which events a Gen 2 actually sends;
  - whether Meta still plays and pauses music, and still takes the long press, while the app is
    subscribed;
  - what holding a session in standby costs the glasses' battery per hour.
- **Then a small map, off by default.** Only after the probe shows events Meta does not also act
  on: a "Glasses gestures" list in Devices & Privacy › Glasses, where each of those events
  (likely `select`, `back` and the swipes) can be set to a `TempleAction`. The list reuses
  `TempleActionResolver`, so the actions, earcons and Agent Mode rule are GJ's. Every gesture
  defaults to *nothing*.
- **Never:** `captureButton` (Meta's camera; **2026-12-14:** except Plan [OD](OD-capture-button-to-talk.md)'s one
  configuration `[.captureButton]`, off by default, owner's decision), `consumeBack: true`, or any gesture the probe saw
  Meta also handle. The probe now records the Neural Band too (2026-11-19, for a Ray-Ban
  Display run), but this plan's map stays the Gen 2's touchpad; mapping the band is Plan MG P5's.
  The action button is out of scope until someone has the hardware.
- **Battery rule.** If P3 measures a standby session as costly, gestures run only while a
  conversation is open (hang up, mute), and starting a conversation stays with "Hey Meta", the
  temple taps, the Watch and the Action Button.

## P3 — Device pass, with the tester on Gen 2 glasses

Run together with GJ P2, which needs the same person and glasses:

- GJ's tap calibration (which tap arrives as which media command);
- P1's device questions;
- P2's probe log and battery reading.
- On a Ray-Ban Display with its Neural Band, the same probe for Plan MG P5: band swipes, presses and
  a slow and a fast drag across the lens, with the HUD showing and with it off, and whether Meta's
  own lens view moves as well.

The tester reports through a support report from a flagged build; its first line identifies the
build. Nothing ships to the store from this phase. The probe's runs are in every report from *Send a
Report*, technical details included (Plan [NO](NO-one-report-screen.md)). They are kept in memory, so
a run must be sent before the app is closed.

### First results (2026-11-19, Ray-Ban Display with the Neural Band, flagged build 737)

One support report from a partner's tester: seven probe runs, three of them with inputs, 154 inputs
in all, read from the report's probe section and its app events.

- **Swipes:** `nav` up 19, down 10, left 8, right 11, all from `neuralBand`. Each swipe is one event,
  about half a second apart in a series, none lost or doubled.
- **Pinch:** `select` 6, from `neuralBand`. Each pinch is preceded, about 300 ms earlier, by a short
  `neuralBandDrag` burst (down, two or three moves, up). A pinch therefore also looks like a drag.
- **Drag:** 13 drags, each 40–140 ms with 2–5 moves (about 30 moves a second), 75 moves in all. No
  long, slow drag appears. Either none was made, or the band sends a drag only as short bursts.
- **Touchpad:** no `captouch` event in any run. Not yet known whether it was tried or whether Meta
  keeps the touchpad on this pair.
- **Every run with inputs ended the same way:** the glasses ended the device session
  (`sessionEndedByDevice`, then `deviceDisconnected` on the probe), 1–6 s after the last recorded
  input, and the lens session ended with it (20:53:47, 20:55:22, 20:58:26). That fits the Back
  gesture, which Meta keeps (`consumeBack: false`) and which ends a Display session in 1.0.x (Meta
  field report, dat-conventions). Not confirmed.
- **Battery:** 98 % at 20:53 to 92 % at 21:04, with the lens and conversations in use between runs,
  so it says nothing about a standby session's cost. P2's battery question is still open.
- **"Hey Meta, open Avenkin" on this pair:** at both connections the voice invocations stream
  started and failed at once with `channelError`, and no invocation arrived. This is P1's first
  device answer: on a Ray-Ban Display, in this release channel, the stream does not open. Whether
  that is the release-channel question (Owed 1), the pair, or the app's registration is not known.
- **Still to ask the tester:** whether Meta's own lens view also moved on each swipe and pinch; whether
  the touchpad was tried; what was done just before each session ended; and whether a slow drag was
  made. P2's map and Plan MG P5 wait on the first answer.

## Not in this plan

- `MWDATMotion`, `MWDATSpeech`, standalone `Camera.photo`, and camera audio. (**2026-12-25:** Plan
  [OX](OX-full-size-photos.md) uses `Camera.photo` in this lane, off by default.)
- Any experimental API in an unflagged build, or any runtime switch that turns one on in the App
  Store copy.
- Promoting either feature to the store. When Meta marks one stable, a follow-up moves it out of
  `Glasses/Experimental/` and out from behind the flag, and rewrites the JE review notes. Until
  Meta's production channel opens, the store copy has no glasses at all (JE).

## Owed / open

1. **Meta's developer centre:** do experimental features work for testers in the app's release
   channel, or only on glasses with Developer Mode on? (2026-11-19: Inputs worked on a tester's Ray-Ban
   Display in a flagged TestFlight build, while voice invocations failed with `channelError`. So at
   least Inputs reaches a tester's glasses, and the question now applies to voice invocations.) If only the latter, P1 and P2 reach the owner's
   own glasses and nobody else's, and this plan stops at P0 + P1 until that changes.
2. **TestFlight lanes:** confirm a separate external group for flagged builds (recommended), rather
   than sending flagged builds to every tester.
3. The `.claude/rules/dat-conventions.md` rule is amended in this PR to point here.
