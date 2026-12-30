---
description: Swift patterns, async/await, naming conventions, key types for DAT SDK iOS development
---

# DAT SDK Conventions (iOS) — v1.2.0 (1.0.1 had no developer-facing changes; 1.1.0 and 1.2.0 are additive, see Error Handling; 1.1.1 is a camera bitrate fix only)

## Architecture

The SDK is organized into modules:
- **MWDATCore**: Device discovery, registration, permissions, device selectors, `DeviceSession`, device state (`Device` accessors / `addDeviceStateListener`, `ThermalLevel`), `ListenerTokenBag`
- **MWDATCamera**: `Camera` (owns the hardware resource) → `Stream`, `VideoFrame`, `PhotoData`, photo capture
- **MWDATDisplay**: in-lens HUD — `Display` + view types (`FlexBox`, `Text`, `Button`, `ButtonGroup`, `Image`, `Icon`, `VideoPlayer`)
- **MWDATMockDevice**: `MockDeviceKit` for testing without hardware (UI-test oriented)

Minimum deployment target is **iOS 17.2** (bumped from 15.2 in 0.9.0; unchanged in 1.0.0).

**1.0.0 is semver — for the stable surface only.** Anything Meta labels **[Experimental]** may change
in any minor, and **apps that use it cannot be published**. In 1.2.0 (nothing has graduated since
1.0.0) that is the `MWDATInputs`, `MWDATMotion` and `MWDATSpeech` modules, voice invocations
(`VoiceInvocationsStream`) and Wi-Fi Aware pairing (`wiFiAwarePairingUpdates`, new in 1.2.0) in
`MWDATCore`, and in `MWDATCamera` standalone `Camera.photo` capture and camera audio
(`StreamConfiguration.audioCodec`, `Stream.audioFramePublisher`). **They never go in a build that
can be submitted to the store.** The one exception is the TestFlight-only lane in Plan
[JV](../../docs/plans/JV-dat-experimental-testflight-lane.md) (owner decision 2026-10-26). There,
experimental modules are linked only by `project.experimental.yml`, which is added by
`AVENKIN_DAT_EXPERIMENTAL=1`, and experimental APIs are called only from files under
`Sources/Glasses/Experimental/` wrapped in `#if DAT_EXPERIMENTAL`. A flagged build is never
submitted for review. Never link or call them anywhere else. The Core/Camera ones ship inside
modules we already link, so the compiler cannot stop them; `DATExperimentalGuardTests` does: it
fails the ordinary suite on any of them named outside that folder or its `#if`, on any other spec
naming an experimental module, and on a `DAT_EXPERIMENTAL` call site missing from its roster. Check
an archive with `Scripts/check-archive-dat-experimental.sh` (`STORE-SAFE` / `TESTFLIGHT ONLY — DO
NOT SUBMIT`) before uploading it.
Inputs never asks for the capture button (Meta's camera), with one exception (Plan
[OD](../../docs/plans/OD-capture-button-to-talk.md), owner 2026-12-14): `CaptureButtonConfiguration`,
the capture button alone with `consumeBack: false`, for "Capture button to talk", on by default
since 2026-12-27 and last in line for the session's one Inputs capability; the action button and `consumeBack: true`
stay never. `Camera.photo` is used for one thing (Plan
[OX](../../docs/plans/OX-full-size-photos.md)): the wearer's own photos at full size, on by default since
2026-12-27, in `MetaFullSizePhotoChannel` alone. It cannot wake a camera that is off and is refused while video
runs, so the stream wakes the camera, the still capture starts beside it, and the stream stops and
reaches `stopped` before the shot. It has no state to read and its publishers replay nothing: listen
before `start()`. The package stays pinned exact in `project.glasses-sdk.yml` so a
1.y is read and adopted deliberately.

## Swift Patterns

- Most SDK operations are `async/await`, **but** `Stream.start()/stop()`, `Camera.stop()` and
  `Display.start()/stop()` are **synchronous** (no `await`). `Display.send(_:)` /
  `Display.clearDisplay()` are async.
- Capabilities are managed through their `DeviceSession`: `addCamera(config:)` / `addDisplay()`.
  0.9.0 consolidated the camera: `addStream(config:)` is **removed** — `addCamera(config:)` returns
  a `Camera` whose `.stream` is the streaming session. `Camera.stop()` detaches the capability and
  cascades to its children; `stream.stop()` alone pauses streaming but keeps the capability attached.
- The camera capability is process-wide and frees only when the `Camera` finishes stopping
  (`CameraState.stopped`) — re-adding before then throws `capabilityAlreadyActive`.
- Observe streams via the `Announcer` publishers' `.listen {}` (`statePublisher`, `videoFramePublisher`,
  `photoDataPublisher`, `errorPublisher`); `Camera.statePublisher` reports the capability lifecycle.
  Aggregate listener tokens with `ListenerTokenBag` / `token.store(in:)` (0.9.0) to cancel together.
- `DeviceSession.stateStream()` / `errorStream()` **finish** once the session reaches `.stopped`
  (0.9.0); a stream created after stop finishes immediately — `for await` loops exit on their own.
- Annotate UI-updating code with `@MainActor`; never block the main thread with frame processing.
- All SDK errors conform to **`DatError`** (`LocalizedError`) with a consistent `description`.
  `capturePhoto(format:)` returns `Bool` (request accepted); the photo arrives on
  `photoDataPublisher` and stream errors on `errorPublisher` (`StreamError`).
  **A photo carries no request id, and the glasses queue requests:** one can land 10–13 s after it
  was asked for, long after its capture fell back to a frame. `PhotoCaptureLedger` matches photos to
  requests oldest first, lets a timer resolve only its own capture, drains a late photo instead of
  handing it to the next capture, and holds a new request (up to 5 s, then a fresh frame) while a
  photo is still owed. Never resume a photo continuation without the ledger's token. **Since 1.1.0
  the SDK gives up at 10 s** (`photoCaptureFailed`, was 30 s): our 8 s timeout still falls back
  first, and the failure clears the owed photo through `aborted()`. Whether a photo can still land
  after it is unverified on hardware; one that does is `.unexpected` and dropped.

## Naming Conventions

| Type | Convention | Example |
|------|-----------|---------|
| Entry point | `Wearables.shared` | `Wearables.shared.startRegistration()` |
| Sessions | `DeviceSession` | `Wearables.shared.createSession(deviceSelector:)` |
| Camera | `Camera` / `StreamConfiguration` | `deviceSession.addCamera(config:)` → `camera.stream` |
| Selectors | `*DeviceSelector` | `AutoDeviceSelector(wearables:filter:)`, `SpecificDeviceSelector` |
| Publishers | `*Publisher` (Announcer) | `statePublisher`, `videoFramePublisher`, `errorPublisher` |

## Imports

```swift
import MWDATCore    // Registration, devices, permissions, DeviceSession, device state
import MWDATCamera  // Camera, Stream, StreamConfiguration, VideoFrame, PhotoData, photo capture
import MWDATDisplay // Display + view types (FlexBox/Text/Button/ButtonGroup/Image/Icon/VideoPlayer)
```

For testing:
```swift
import MWDATMockDevice  // MockDeviceKit, MockGlasses, MockCameraKit; pairGlasses(model:)
```

## Key Types

- `Wearables` — SDK entry point. Call `Wearables.configure()` at launch, then use `Wearables.shared`.
  `Wearables.deviceStateStream(for:)` was **removed in 1.0.0** (as was `DeviceStateSession` in
  0.7.0): device state lives on `Device` — `Wearables.shared.deviceForIdentifier(_:)`, then the
  accessors `batteryLevel` (`Int?`), `chargingState`, `donState`, `hingeState`, `thermalLevel`, or
  `Device.addDeviceStateListener(_:)`, which delivers the full `DeviceState` (now also `linkState`
  and `compatibility`) immediately and on every change.
- **Connected means `linkState == .connected`, nothing else.** Registration (`registrationState`)
  and the device list (`addDevicesListener`) describe a pair that has been *added* — a pair in its
  case stays registered and listed for days. `WearablesGlassesLinkSource` is the only code that
  maps SDK state: it subscribes `Device.addDeviceStateListener(_:)` per listed device (link,
  battery, charging), hops to the main queue in order, and maps `LinkState`/`ChargingState` onto
  the app's own enums. `GlassesConnectionService` owns the subscriptions (one per device, cancelled
  when the device leaves the list or on `stopObserving()`) and folds everything through the pure
  `GlassesConnectionSnapshot` into `phase` (`noGlassesAdded` / `addedDisconnected` / `connecting`
  / `connected`); `isConnected`, `deviceName` and `batteryLevel` (only while connected — never a
  stale reading) derive from it. `AppState.isConnected`/`glassesPhase` mirror `phase` in
  `applyGlassesPhase(_:)`, their only writer — never set the flag from registration, the device
  list, a permission result or an audio-route event. `CameraService.isGlassesLinkUp` gates glasses
  capture on the same truth, and the camera session binds to the connected device
  (`GlassesConnectionSnapshot.connectedDeviceId` via `CameraDeviceBinding`), never just the first listed. `donState` (`.unknown`/`.doffed`/`.donned`, stable API) is mapped to
  `GlassesDeviceState.worn` (`Bool?`) and published as `GlassesConnectionService.isWorn` (only while
  connected); `GlassesSleepPolicy` uses it for the automatic stand-down (taken off → 30 s grace →
  stand down → put on → resume), only while the always-on wake word runs. `thermalLevel` and
  `compatibility` are mapped to `GlassesDeviceState.thermal` (`GlassesThermal?`, unknown → nil) and
  `.compatibility` (`GlassesCompatibility`) and published as `GlassesConnectionService.thermal` /
  `.compatibility` (only while connected): thermal feeds `PowerPolicyService`, and an update
  requirement is said once per process and shown for as long as it is the connected reading
  (`CompatibilityNoticePolicy`). The compatibility reading never stops the camera by itself; a
  session refused with `.insufficientSDKVersion` does, for the rest of the process
  (`SDKRefusalLatch`): later starts fail at once, and the camera is stopped when it latches, which
  ends the reconnect ladder and stall recovery. `hingeState` is not read.
- **Not connected has a reason, and the reason is a reading.** `GlassesReachabilityDiagnosis`
  (pure) reads registration, each listed device's link and the Meta camera permission's last known
  status into `notAdded` / `awaitingApproval` / `permissionNeeded` / `noDeviceSeen` / `linkDown` /
  `linkComingUp` / `connected`. `GlassesConnectionService` publishes it inside `reachability`
  (mirrored by `AppState.glassesReachability`) and words `connectionStatus` from it; the session
  card, Devices & Privacy › Glasses, the connect failure message, the Developer panel and the
  support report read it. It never feeds the phase: a granted permission connects nothing.
- **The SDK lists a device only once a permission is granted in Meta AI, and asking for one leaves
  the app.** `Wearables.shared.checkPermissionStatus(.camera)` reads it and
  `requestPermission(.camera)` deep-links to Meta AI. Launch, a registration change and an emptied
  device list only ever read (`GlassesConnectionService.checkCameraPermission()`); the request
  belongs to something the wearer pressed (`requestCameraAccess()`: the Connect, and "Allow camera
  access in Meta AI"), one attempt per press. Both go through
  `MetaCameraBackend.cameraPermission(asking:)`, behind the `GlassesCameraPermissionSource` seam.
  `ensurePermission()`, on the way to a camera start, checks with three attempts and reports how
  it ended as a `.cameraPermission` backend event. It requests only for a start the wearer began:
  a start the app begins by itself (a live mode's launch start, a session started at launch, on
  foreground or resumed) runs inside `CameraPermissionRequestPolicy.startedByApp { }`, and with
  the permission missing fails with `CameraError.permissionNotRequested` and a notice instead of
  asking. Wrap any new unattended camera start the same way, and do not call `ensurePermission()`
  from a listener. Both calls throw `PermissionError` (`noDevice`,
  `noDeviceWithConnection`, `connectionError`, `metaAINotInstalled`, `requestInProgress`,
  `requestTimeout`, `internalError`; not frozen); it describes itself, so summarise it with
  `MetaCameraBackend.permissionSummary(of:)`, which keeps the case name.
- `DeviceSession` — owns the connection; create with a device selector, then `addCamera`/`addDisplay`.
  **One per pair, and only `DeviceSessionCoordinator` creates it.** The camera (`acquire(.camera)`)
  and the lens (`acquire(.display)`) borrow the same session, bound to the connected pair, and hand
  it back (`release`) rather than stopping it; it stops when neither holds it. Two sessions of our
  own refused each other (`sessionAlreadyExists`, build 705). Neither starts a session the other is
  already `starting`. A photo can stop the Display under the live session (Meta known issue): the
  backend hears it and the service redraws (`lensInterrupted`). Handing the session back does not
  stop a capability on it, so the lens **stops its Display first** and the next `addDisplay()`
  waits for it to reach `stopped` (`DisplayStopWait`); one left running made every later
  `addDisplay()` fail `capabilityAlreadyActive` (build 717). `SharedDeviceSessionTests` fails
  on any other `createSession(deviceSelector:)`.
  `DeviceSession.device` (1.0.0) is the live `Device?` snapshot for the session's device.
- `Camera` — owns the camera hardware resource (0.9.0); `camera.stream` is the streaming session,
  `camera.state`/`statePublisher` report the capability lifecycle (`CameraState`), `stop()` is sync
  and cascades to the stream.
- `Stream` — camera streaming session (reached via `camera.stream`); `start()/stop()` are sync;
  `capturePhoto(format:) -> Bool`.
- `StreamConfiguration` — video codec, resolution, frame rate.
- `Display` — in-lens HUD; `send(_:)` replaces content (async), `clearDisplay()` blanks it (async),
  `start()/stop()` are sync — but **send only once `display.state` is `.started`** (Meta's display
  guide; `start()` returns while it is still `.starting`, until the glasses accept the request).
  `MetaDisplayBackend.awaitStarted` waits up to 10 s (`DisplayStartWait`) after every `start()`;
  build 705 sent at once, and on a real Ray-Ban Display every first send went unanswered. `ButtonGroup` (+ `ButtonGroupBuilder`/`ButtonGroupAlignment`) lays out
  button rows (0.9.0); the component result builder supports full if/else. **No lens button is
  sent with an icon** (`LensButtonIconPolicy`): in Meta's simulated preview on 1.1.0 any button with
  an icon, `.primary` included, draws as the icon alone and loses its label (on 1.0.1 it was
  `.secondary` only). Not yet checked on real glasses.
- `Device.supportsDisplay()` / `DeviceType.supportsDisplay` — capability gate; `AutoDeviceSelector(wearables:filter:)`
  can constrain selection (e.g. `filter: { $0.supportsDisplay() }`).
- `DeviceType` — `.rayBanMeta`, `.oakleyMetaHSTN`, `.oakleyMetaVanguard`, `.rayBanMetaOptics`, `.metaGlasses`.
- `ListenerTokenBag` — actor aggregating listener tokens; `insert(_:)`/`clear()` are nonisolated,
  `cancelAll()` is async; `AnyListenerToken.store(in:)` is the sugar.
- `MockDeviceKit` — `pairGlasses(model: GlassesModel)` (throws `MockDeviceKitError`, a `DatError`
  as of 0.9.0); `MockCameraKit.setCameraFeed(cameraFacing:)` is synchronous (0.9.0). Oriented at the
  UI-test process (`MockDeviceTestClient`), not headless unit tests (`Wearables` fatals there).
  0.9.0 aligned the mock's `Info.plist` link-availability checks with real devices — missing
  Bluetooth/Wi-Fi entries fail identically on mock and hardware.

## Error Handling

```swift
do {
    try Wearables.configure()
    try deviceSession.start()           // throwing, synchronous
} catch {
    // typed DatError: LocalizedError
}

// Camera errors arrive on the publisher (StreamError), not by throwing from capturePhoto:
stream.errorPublisher.listen { (error: StreamError) in /* map via CameraErrorPolicy */ }

// Session errors (update-required, device conditions) arrive on the session, not the stream:
for await error in deviceSession.errorStream() { /* DATCompatibilityMessage, CameraErrorPolicy */ }
```

Notes from the field:
- **1.0.0 renamed `StreamError`'s device-condition cases** to match Android: `.thermalCritical` and
  `.thermalEmergency` → `.thermalHot`, `.peakPowerShutdown` → `.peakPowerLimit`, `.batteryCritical` →
  `.batteryLow`; and added `.audioStreamingError` (only reachable with the experimental camera audio,
  which we never enable). `DeviceSessionError` kept the **old** names — `.thermalCritical`,
  `.thermalEmergency`, `.peakPowerShutdown`, `.batteryCritical` are still its cases.
- **`DeviceSessionError` gained two cases in 1.0.0 with opposite meanings.**
  `.insufficientSDKVersion` is **terminal**: the glasses refuse an app built against this SDK, and
  only shipping a newer build fixes it — `CameraErrorPolicy` stops retrying and
  `DATCompatibilityMessage` says to update OpenGlasses. `.dwaOutOfStuRange` is a **nonblocking
  warning**: the session carries on. `DATCompatibilityMessage.isAdvisory(_:)` marks it so the
  camera's session-error watcher logs it and moves on, rather than recording it as the reason a
  healthy start failed; at most, a gentle update suggestion — never an announcement.
- **1.0.0 also broke API its changelog doesn't mention** (diff the `.swiftinterface`s, not the
  changelog): `RegistrationError.timeout` and `UnregistrationError.timeout` are gone;
  `DisplayError.deviceNotFound`/`.connectionNotAvailable` are gone; `WearablesError` gained
  `missingInfoDictionary`/`missingBundleIdentifier`/`missingAppName`/`missingAppVersion`/
  `missingBuildNumber` (`configure()` now validates those `Info.plist` basics); and
  `RegistrationError`, `UnregistrationError`, `WearablesError`, `WearablesHandleURLError`,
  `NavigationError` and `DeviceSessionError` are no longer `@frozen` — every switch over them needs
  `@unknown default` (or `default`). `DeviceState`'s memberwise init grew the new fields (all
  defaulted).
- **1.1.0 (2026-11-20) is additive for us.** `DeviceSessionError.notRegistered`: `createSession`
  throws it for an app Meta AI has not registered, and unregistering now stops every session —
  `CameraErrorPolicy` stops retrying with "Connect your glasses first." `RegistrationError
  .unauthorized`: `startRegistration()` refuses without opening Meta AI. Meta doesn't say what it
  checked (release-channel membership, or credentials that don't match the Developer Center
  project), so `RegistrationFlow` splits it like `connectFailureMessage`: on the published bundle
  the wearer wasn't let in (`notApprovedMessage`); on any other build its credentials are the
  suspect (`MWDATConfigCheck` first). Developer Mode (empty `MetaAppID`) never hits it. `DeviceSession.pause()` /
  `resume()` (`started` → `paused` → `started`; a no-op from any other state) are unused so far.
  `RegistrationRequest.cancelRegistration(returnToMetaAI:)` is unused (we pass no
  `onRegistrationRequest`). Refused-to-start streams now report `.thermalHot` / `.batteryLow` /
  `.peakPowerLimit` instead of `.videoStreamingError`, which `CameraErrorPolicy` already stops on.
  Mock: `MockGlassesServices.setDATAppUpdateRequirementEnabled(_:)` /
  `setFirmwareUpdateRequirementEnabled(_:)` simulate the update prompts; `MockDeviceTestClient`'s
  flat methods are deprecated for `.kit`; `MockVoiceInvocationKit.send*` → `simulate*`. Not in the
  changelog (interfaces diffed): the `WiFiAwarePairing*` types and their handle's
  `confirm()`/`cancel()` are gone (never used here), and Meta's interfaces now print module
  selectors (`Swift::String`), which makes a raw diff noisy — normalise `::` to `.` first.
- **1.1.1 (2026-12-08) changes no interface.** Every `.swiftinterface` is byte-identical to 1.1.0's;
  only the `MWDATCore`, `MWDATCamera` and `MWDATMockDevice` binaries changed. The one fix: camera
  streams were held to 500 kbps even when the link could carry more (the internal video start
  request now carries a maximum bitrate; the app sets no bitrate, `StreamConfiguration` has none).
  Expect sharper glasses video on a good link, and more data on it. Unverified on our hardware:
  whether that costs battery or heat, or crowds the glasses mic when video rides Bluetooth.
- **1.2.0 (2026-12-17) is additive, and nothing left [Experimental].** The interface diff matches the
  changelog; Display, Inputs, Motion and Speech interfaces are byte-identical.
  `DeviceSessionError.deviceNotWorn` (was an `unexpectedError`) maps to
  `DeviceSessionFailureReason.deviceNotWorn`: one retry, then "Put your glasses on".
  `StreamError.localNetworkPermissionDenied` (was `deviceNotConnected`) stops the ladder and names
  the iOS setting. **Behaviour change:** a stream the glasses end (camera taken by another app or
  the system, shutdown, blocked LED, inactivity) now reports `videoStreamingError` and stops; it
  used to sit `.paused` for good. We retry that error with backoff, so the reconnect ladder now
  climbs, bounded, where the pause notice used to show. Unverified on hardware. Pauses from a
  temple tap or a doff still need `StreamPausePolicy`. **Wi-Fi Aware is [Experimental]** and starts
  only for an app that declares it in `Info.plist` and entitlements: never add those outside the
  lane (`DATExperimentalGuardTests` checks); without them the SDK uses SoftAP as before. Mock: `setFrameDropProbability(_:)`,
  `setFrameJitter(maxDelayMs:)`.
- `NavigationError` (MWDATCore, the error `openFirmwareUpdate()`/`openDATGlassesAppUpdate()` throw)
  conforms to `DatError` as of 1.0.0. The app has its own `NavigationError` in
  `WalkingRouteService.swift`; within the app module ours shadows the SDK's, so qualify the SDK one
  as `MWDATCore.NavigationError` if you ever need to name it.
- `CaptureError` was **removed** in 0.9.0 (it was declared but never emitted in 0.8.0). Photo-capture
  failure now arrives as `StreamError.photoCaptureFailed` on `errorPublisher`.
- `StreamError.hingesClosed` now also fires when the device is doffed (0.9.0) — previously that case
  collapsed into a generic pause.
- **WiFi transport** is transparent — no app-facing API; the SDK negotiates it.
- The DAT App Model (DAM) is always enabled as of 0.9.0 — the `MWDAT.DAMEnabled` Info.plist opt-out
  key is ignored. Crash reporting follows `MWDAT > Analytics > OptOut` since 1.1.0; the old
  `MWDAT > CrashReporting > OptOut` key is ignored from 1.1.0.
- **Data collection is opt-out, and this app opts out.** `MWDATCore` POSTs `ar_wearables_sdk_*`
  event batches (session, stream, permission, display, crash) to a hard-coded
  `api2.ar.meta.com/mwsdk/telemetry`. `MWDAT > Analytics > OptOut` is `YES` in
  `OpenGlasses/Info.plist` and must stay that way — absent or `NO` means opted **in**, and since
  1.1.0 it governs crash reports too. `MWDAT > CrashReporting > OptOut` stays `YES` beside it as a
  belt (1.1.0 ignores it; the guards still require it). `MetaTelemetryBlock` is the backstop: it registers a
  `URLProtocol` before `Wearables.configure()` that answers that endpoint locally and counts what
  it stopped. Attestation (`/wearables/attestation/challenge`) shares the host and is deliberately
  **not** blocked — it gates device access. Re-checked against the 1.2.0 binaries (2026-12-23): same
  two URLs, same `ar_wearables_sdk_*` event names, no bundled privacy manifest. Repeat the
  `strings` diff on every bump.
- **Telemetry posture for any newly linked SDK: off by default, disclosed by exception, never
  silent.** Before a new third-party dependency ships, review what it sends home by default and
  either disable it or disclose it — in `PrivacyInfo.xcprivacy` *and* the in-app privacy copy, in
  the same PR. A vendor default is not consent, and an undisclosed egress contradicts the manifest's
  "no analytics, crash-reporting, or advertising SDK" claim the moment it starts. The pairing is
  enforced by `TelemetryOptOutGuardTests`, which also checks the `MWDAT` opt-out keys in the
  authored `Info.plist` and that `MetaTelemetryBlock.install()` still precedes
  `Wearables.configure()`.

## Meta's policy binds unpublished apps too

The [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy) (updated
2026-09-22) applies to every DAT integration, published or not. It forbids using device sensors for
unique identification of people by physical characteristics (faces, voices) unless Meta approves an
exception in advance (accessibility is the named example); covertly collecting recognisable audio or
video of anyone; analysing people around the wearer to enable unwanted approaches; and hiding or
obscuring the capture LED. Face recognition was removed for the first reason (2026-11-13). Any
feature that would identify a person from what the glasses see or hear needs Meta's written
exception before it is built, not after.

## The glasses keep two touchpad gestures while a session runs

Meta's Inputs guide (read 2026-12-22): while any `DeviceSession` runs and the lens shows nothing
interactive, a one-finger tap pauses or resumes the **session** and tap and hold stops it. The app is
never sent either, and the phone's player no longer gets the tap. So a feature that keeps a session
open takes play/pause away from the wearer. The capture button's channel answers its own session's
`paused` with what the tap would have done and `resume()` (`SessionTapPolicy`, Plan
[OD](../../docs/plans/OD-capture-button-to-talk.md)); any new standing session needs the same answer.
Not yet confirmed on our glasses.

## Field reports (Meta's issue trackers, not yet seen on our hardware — checked 2026-11-13)

Treat these as likely causes when a device report matches, and confirm on GiPhone before building
around them.

- **Register only when not registered.** `startRegistration()` on an app that is already
  registered is reported to reset Meta AI's Developer Mode registration, after which session starts
  fail with `datAppOnTheGlassesUpdateRequired` (android #192, ios #180). `connect()` asks
  `RegistrationFlow.shouldStartRegistration(stateRaw:)` first, and `RegistrationFlowTests` fails on
  any unguarded call. Reported recovery, each step once and never looped: unregister + register;
  then reset + configure; then reboot the glasses. The glasses-side install fails below 10 % battery.
- **Opening the glasses mic over HFP can end DAT sessions.** Camera sessions on some glasses
  firmware (android #206), and every Display session on current software (android #210, ios #342).
  Meta says glasses software 192.1 fixes most displayless cases and the Display fix comes later. A
  Display or camera session that ends while the wake word or a call has the glasses mic is this
  until shown otherwise. The SDK exposes no glasses software version to log.
- **The Back gesture ends a Display session and is not delivered to the app** in 1.0.x, even with
  `consumeBack` (ios #349). Keep a way to dismiss on the lens and a way to bring it back from the
  phone.
- **The Display dims after 20 s without input and sleeps at 25 s.** No API observes or controls
  it, and whether a new `send` wakes it is unconfirmed. When the wearer must look, cue them by sound.
- **Unconfirmed, from field experience with the Display (added 2026-11-23, Plan NC §7).** Not yet
  seen on our glasses or in Meta's docs; NC P11 checks each one.
  - Leave at least 2 s between one DAT session stopping and the next starting. NC P0 built the gap
    in `DeviceSessionCoordinator` (`waitForGap()`, which every borrower awaits before `acquire`)
    because it is cheap, before the check.
  - Keep the glasses' HFP link up rather than opening and closing it repeatedly; cycling it may end
    sessions, beyond the HFP report above.
  - After the Back gesture, the Display may report `started` while the lens shows Meta's home, so a
    send then may land nowhere.
- **A Display that never becomes ready, with every reading healthy, can be a missing glasses-side
  component** (ios #386, Ray-Ban Display release 130.0.1, DAT 1.1.0; reported fixed 2026-11).
  Registration `registered`, compatibility `compatible`, no `datAppOnTheGlassesUpdateRequired`, yet
  `display.start()` never leaves `stopped` and the session then ends "Session ended by device".
  Recovery: factory-reset the glasses and pair them again in Meta AI; Meta AI → Settings → App Info
  then shows **Install** on the glasses row under Developer Mode; after Install the Display draws.
  This is a Display that never starts. A Display that is started and refuses one send
  (`DisplayError.displayError`, read as `DisplayRefusalReason` in the support report) is a
  different case.
- **iPhone 17 on iOS 26: HFP may carry no audio either way** (Meta known issue, fixed in iOS 27).
- **Ray-Ban Meta Audio (no camera) is not supported by DAT** in any release (ios #345): it never
  lists or connects. It is a plain Bluetooth headset.
- **App Store review and DAT**: developers report that because the SDK links ExternalAccessory,
  Apple asks for an MFi product id that Meta cannot issue (ios discussion #313). **The App
  Store version is still the glasses build, without Meta's experimental features** (owner decision
  2026-12-29): the ordinary project, generated with no flags, whose archive reads `STORE-SAFE`. It is
  not the phone-only variant (`OPENGLASSES_PHONE_ONLY=1`); don't propose that one.
- Meta runs a docs MCP server at `https://mcp.developer.meta.com/wearables` (HTTP, no auth), useful
  for checking an API before trusting this file or memory.

## Links

- [iOS API Reference](https://wearables.developer.meta.com/docs/reference/ios_swift/dat/latest)
- [Developer Documentation](https://wearables.developer.meta.com/docs/develop/)
- [GitHub Repository](https://github.com/facebook/meta-wearables-dat-ios)
