# Plan MF — Google's Android XR Glasses (a headset on the iPhone now, an adapter slot for later)

**Status:** 🚧 P0 built 2026-12-20 on `feat/mf-voice-only-glasses`, with a "voice only" choice of
glasses beside it; nothing heard through a real pair yet (§ P0 as built). Drafted 2026-11-17, revised
2026-12-12 after the launch. The glasses went on sale 10 December and Google has said an iOS SDK is in development for 2027, so the
plan now has a connector for each Meta seam (§ Connector map). P1a and P2a can be built now; P1
needs a pair, ours or a tester's running P1a's check; the device half of P1b follows P1; P2b waits
for the SDK to be published; P3 is a decision about Plan [BA](BA-android-port.md), not a build.
7 decisions open (2 and 3 were taken with P0).
**Track:** every channel; P0 touches the phone-only store build as well as the glasses build.
**Builds on:**
- Plan [CQ](CQ-third-party-glasses-backends.md) P0/P1: `GlassesTier` + `GlassesTierPolicy`, the
  data-only `MicRoutePolicy.glassesNameMarkers`, and the `GlassesCameraBackend` seam.
- Plan [AH](even-display-backend.md)'s `GlassesDisplayBackend`, the seam a display adapter would use.
- Plans [CH](CH-media-button-trigger.md)/[GJ](GJ-remappable-temple-gestures.md): temple gestures as AVRCP media commands through `MPRemoteCommandCenter`, mapped by
  `TempleCalibration`.
- Plan [HX](HX-glasses-link-and-device-state.md): `GlassesReachabilityDiagnosis` and the rule that only
  the DAT link state says "connected".
- [Cross-vendor glasses research](../cross-vendor-ai-glasses-research.md) (2026-09-29), whose Android XR
  section this plan acts on.

---

## Trigger

The owner, 2026-11-17: what do we need to do to support Google's new glasses, which went on presale
this month?

## What shipped, and what a third-party app can reach

**The product.** The first Android XR glasses, sold as *Intelligent Eyewear*: Samsung hardware in
Warby Parker and Gentle Monster frames. Preorders opened 12 November 2026 and they went on sale
10 December 2026, from $395 (Warby Parker) and $449 (Gentle Monster, US and South Korea). This first
wave is **a 12 MP camera, two open-ear speakers, four mics and a side touchpad, with no display**.
Supported phones: Pixel, Galaxy, and **iPhone 13 Pro or later** (a secondhand reading of Google's FAQ
says iPhone 13 with 6 GB and iOS 26.6; check the FAQ before quoting either).

**The developer model is Android-only.** An app for these glasses is a *projected activity*: an
Android `Activity` in the phone app's own APK, declared with
`android:requiredDisplayCategory="android.hardware.display.category.XR_PROJECTED"` and the
`XR_PROJECTED_LAUNCHER` category, so the wearer can open it by name through Gemini. It is started with
`ProjectedContext.createProjectedActivityOptions(_:)`. Hardware comes through Jetpack Projected
(`ProjectedDeviceController` for capabilities, the projected context for camera, mic and speakers,
with their own permission prompts), and display UI through Jetpack Compose Glimmer. All of it is alpha
(`androidx.xr.projected:projected:1.0.0-alpha14`, `glimmer:1.0.0-alpha22`). Nothing runs on the
glasses. There is **no iOS SDK and no documented iOS host** for a projected app today. There is **no
distribution channel** for glasses apps yet: Google's docs say to test on the emulator, with
distribution news to come.

**What the launch added (read 2026-12-12).**
- **An iOS SDK is announced, not published.** Google's developer blog, 10 December: the eyewear works
  with Pixel, Samsung and iPhones at launch, "with an iOS SDK in development to expand support in
  2027". Nothing says what it will cover, and there is no preview to sign up for. The Android XR
  Developer Catalyst Program is the only developer programme taking applications.
- **Audio is ordinary Bluetooth, in Google's own words.** The hardware guide says the glasses connect
  with standard Headset and A2DP profiles, "functioning like a typical Bluetooth peripheral", and that
  an app already built for Bluetooth recording needs no further work. That is written for Android;
  P1 confirms it on the iPhone.
- **The iPhone link is more than Bluetooth for Google's own app.** The glasses are Made for iPhone
  certified, which reports tie to Wi-Fi Aware for fast media transfer. Google's companion app does
  the processing (HDR included) and **saves photos and videos of up to 90 seconds to Apple Photos**.
  Gemini's own camera queries are not saved.
- **Capture light.** Reports say a Gemini camera query does not light the capture LED because nothing
  is kept, while a saved photo or video does. Unverified on hardware.

**So, on the iPhone today,** these glasses reach Avenkin two ways. They are a Bluetooth audio device:
our wake word and voice loop can run through their mic and speakers. And a photo the wearer takes
with the glasses' own shutter lands in Apple Photos, where an app with library access can read it.
The live camera, the touchpad's own events and any future display belong to Google's app until the
iOS SDK is published. The touchpad may or may not reach us as AVRCP media commands.

## Connector map

How each thing the Meta glasses give us is reached on these glasses. "SDK" means Google's iOS SDK,
whose surface is unknown; every cell in that column is a slot, not a design.

| What Meta gives us | Meta seam today | Google eyewear now (no SDK) | With the iOS SDK (2027) |
|---|---|---|---|
| Mic and speakers | `MicRoutePolicy` / `AudioRoutePolicy` (plain `AVAudioSession`, no DAT) | The same code. P0 gives the pair a name marker and a "voice only" state | Unchanged, unless the SDK offers a better mic path |
| Temple taps | AVRCP through `MPRemoteCommandCenter`, `TempleCalibration` | The same, if the touchpad reaches us (P1) | SDK touchpad events behind `InputsSource` |
| Still photo | `GlassesCameraBackend.capturePhoto()` via `MetaCameraBackend` | P1b: the wearer presses the shutter, Google's app saves to Apple Photos, we read the new photo. Otherwise the iPhone camera, as now | A `GlassesCameraBackend` adapter |
| Live frames | `startStreaming()` → `CameraService.framePublisher` → `OutboundFrameRelay` | Not reachable. `CameraCapabilities.liveFrames` is false, so `CameraDependentFeature` gating already hides what needs it | The same adapter, if the SDK streams |
| Connected, battery, worn | `GlassesLinkSource` → `GlassesConnectionSnapshot` → `phase` | `AudioGlassesPresence` only (P0). No battery, no worn reading | A `GlassesLinkSource` adapter (P2a makes room for a second one) |
| Pairing and permission | `GlassesConnectionService.connect()` (calls DAT directly), `GlassesCameraPermissionSource` | iOS Bluetooth settings and Google's app; nothing for us to run | The SDK's own flow, behind the pairing seam P2a adds |
| Lens | `GlassesDisplayBackend` | No display on this hardware | `GlassesDisplayBackend`, when a display model ships |

## What the code does with them today

- **The glasses build, before we know their Bluetooth name.** `glassesNameMarkers` has no token for
  them, so they read as an ordinary headset. The Headset mic route picks them up and the Glasses route
  ignores them. `GlassesTierPolicy` returns nil, so Settings › Connected Glasses says nothing is
  connected while the wearer is talking through them.
- **The session card.** It reads `GlassesReachabilityDiagnosis`, which is DAT-only. A wearer with only
  these glasses sees "no glasses added" and a Connect button that can never succeed for them. Ray-Ban
  Meta Audio, the camera-less pair DAT never lists, has the same problem today.
- **The phone-only store build drops them if the name says "glasses".** That build's markers are just
  `["glasses"]` and it offers no Glasses mic route (`MicRoute.available`). The Headset route
  deliberately never takes a port that `looksLikeGlasses` (`preferredInputIndex`, so a Meta pair's
  hands-free link isn't opened by accident). So if the pair advertises a name containing "glasses",
  the store build has **no route that can choose their mic**. The App Store is the main channel and
  these glasses need no Meta SDK, so this matters more than the label.

## What changes

### P0 — audio-only glasses are a real state (headless, buildable now)

1. **A separate reading for audio glasses.** A pure `AudioGlassesPresence` takes the available
   Bluetooth input ports and the DAT phase. It answers `none`, or `audioOnly(portName:)` when a port
   looks like glasses and the DAT phase is not `.connected`. It **never** feeds `phase`,
   `isConnected` or the reachability diagnosis: the DAT rule stands that only the DAT link says
   connected. It is published beside them, read by `GlassesTierPolicy` (unchanged in shape) and by
   the support report (port name and type only).
2. **The session card says so.** With `audioOnly`, the glasses pill reads "‹name› — voice only" and the
   away hint stops offering Connect for that pair. Connect stays available, worded for camera
   glasses, for a wearer who also owns Meta glasses. Settings › Connected Glasses already words
   `audioOnly`, so that copy carries over.
3. **The store build can choose a glasses mic.** Decision 3 picks the shape. Recommended: in the
   phone-only build, the Headset route accepts a glasses-named port **only** when nothing else is
   there to take. That build has no DAT session whose hands-free link the rule protects. The glasses
   build keeps its rule unchanged.
4. **Room for the marker.** Add a one-line slot in `glassesNameMarkers` for the Android XR pair, with
   a comment that it is filled from P1's reading, never guessed. The false-positive corpus gains
   entries for common earbud names that share fragments with the eventual token.

Tests (`AudioGlassesPresenceTests` plus additions to the `MicRoutePolicy` and `GlassesTierPolicy`
suites):
- presence never flips the phase;
- DAT-connected wins over audio;
- a Meta pair connected over DAT with its HFP route up reads as `.camera`, not twice;
- the store-build fallback takes a glasses port only when it is alone;
- the glasses build's Headset route is unchanged;
- the false-positive corpus still passes;
- the support report line carries no more than name and port type.

#### P0 as built (2026-12-20)

The owner asked for these glasses to be pickable the way HeyCyan's are, so P0 came with a third answer
to Plan [OC](OC-glasses-family-choice.md)'s "Which glasses": **Other Bluetooth glasses**, voice only. It
is for any pair that is a headset to the iPhone and nothing more to us, so it names no maker
(decision 5). Photos use the phone's camera, and nothing of Meta's starts by itself while it is chosen.

- **`AudioGlassesPresence`** and `BluetoothAudioPortMonitor`. The reading takes the Bluetooth devices the
  audio session can see in *both* directions, because hands-free devices aren't listed as inputs while
  the app waits on the phone's own mic.
- **The wearer picks their pair** when its name doesn't say "glasses" (`Config.voiceOnlyGlassesName`).
  The marker slot stays an empty comment until P1, and the choice works without it. `MicRoutePolicy`
  treats the picked pair as the glasses' mic, ahead of a name match, and not as a headset.
- **The store build's Headset route** takes a pair named "glasses" when no other Bluetooth mic is there
  (decision 3a). The route read back is Headset too, so a turn doesn't try to repair it.

Where it differs from the draft above:
- The pill says "Voice-only glasses", not the device's name, which would overflow the card.
- With Meta's glasses chosen, the pill appears only on a phone Meta AI has never registered this app on.
  Where Meta's glasses were added before, the existing pill and its hint stand: at every launch the
  Meta link hasn't been read yet, and the card would flash the wrong words.
- With no pair in view the card says nothing, because iOS names only the device playing now. Glasses
  connected behind a pair of earbuds aren't "away".
- The support report says how the pair was known and which kinds of port it has, but **not its name**.
  People name their devices after themselves, and the report's rule is fixed words only. P1a, which
  needs the name, has to ask for it on its own screen.

Owed: a look on a phone with any Bluetooth headset picked as the glasses, then P1 with a real pair.

### P1a — a check any wearer with a pair can run (buildable now; decision 9)

Nothing we simulate tells us what real glasses do, and we do not own a pair. A check screen in the
app lets a tester who does own one take P1's readings for us. It uses only what iOS gives every app
(the audio session, media commands, the photo library, notifications), so it also works for any
other audio glasses we have not seen.

**The screen.** "Check these glasses", under Settings › Connected Glasses, offered when
`AudioGlassesPresence` is `audioOnly` or from the Developer panel at any time. Five steps, each
skippable, each showing its own result as it finishes:

1. **Audio.** List the Bluetooth input and output ports (name and type). Record five seconds through
   the glasses' mic and play it back through their speakers. Listen for the wake word once and say
   whether it was heard.
2. **Touchpad.** Hold Now Playing as `TempleCalibration` does, ask for a tap, a swipe each way and a
   camera-button double press, and list the media commands that arrive, or none.
3. **Shutter photo.** Ask for full photo-library access on this step only, with the reason on the
   screen. Ask the wearer to press the shutter, wait up to 60 seconds for a new image, and record how
   long it took and its EXIF make, model, lens and pixel size. Run it twice: phone unlocked, then
   after locking the phone for the press.
4. **Notification.** Post one local notification and ask "Did your glasses read it out?"
5. **Gemini alongside.** With our wake word listening, ask the wearer to say Google's hotword, and
   record what `WakeWordService` saw: an interruption, a route change, or nothing.

**The report.** A pure `GlassesCheckReport` holds the readings and renders one block for the support
report: port names and types, command names, timings, EXIF make/model/lens and pixel size, yes/no
answers. It never holds the photo, its asset identifier, file name, location or capture time, the
recording, or anything about the tester. The tester sends it through the existing support report.

**Developer panel only, glasses build only: what the pair advertises.** A read-only Bluetooth LE scan
that lists the advertised name and service UUIDs of a device whose name matches. It connects to
nothing and writes nothing. The store build has no Bluetooth usage key (`prepare-phone-only-build.py`
removes it), so the step is compiled out there.

Tests (`GlassesCheckReportTests`, `GlassesCheckFlowTests`):
- the rendered report contains no asset identifier, file name, coordinate or date from a photo;
- EXIF reading keeps make, model, lens and pixel size and drops every other key;
- a denied or limited photo permission skips step 3 with the reason, and the other steps still run;
- a photo older than the shutter prompt is never taken as the result;
- an iPhone-camera photo taken during the wait is reported as such, not as a glasses photo;
- the audio recording is deleted when the step ends, pass or fail;
- every step can be skipped and the report says which were;
- the Bluetooth scan step is absent from the phone-only build.

### P1 — the device pass (needs a pair, ours or a tester's; decisions 1 and 9)

With P1a built, a tester's check report supplies the names, the touchpad result, the photo timing
and marker, and the notification answer. The rest of this list still wants a pair in our hands.

Pair with an iPhone 13 Pro or later, then on the glasses build **and** the store build record:
- **Names.** The advertised HFP, LE and A2DP port names and types. Fill the P0 marker with the most
  distinctive token, never a bare "glasses" fragment.
- **Audio.** Wake word over HFP and over LE audio; the reply on A2DP and on HFP; the echo path
  (`hasNoEchoPath`); whether the Gemini app's own hotword or its hold on the mic interrupts ours, and
  what `WakeWordService` sees when it does.
- **Touchpad.** Does a tap, double tap or hold reach `MPRemoteCommandCenter` while we hold Now
  Playing, or does Google's app take it? If it reaches us, run `TempleCalibration` against it.
- **The camera button.** Confirm it does nothing for us, and that nothing in the app implies it
  could.
- **The known iPhone 17 / iOS 26 HFP issue,** on that model if one is to hand.
- **Notifications.** Whether a local notification from Avenkin is read out on the glasses. Android
  bridges high-importance phone notifications; reports say the iPhone link carries notifications too.

Write the results into this plan and the support doc's compatibility table. Until P1 passes,
no store copy, website or reply claims these glasses work beyond "as a Bluetooth headset".

P1 also takes the three readings P1b depends on:
- **When a shutter photo reaches Apple Photos.** Seconds after the press with the phone locked and
  Google's app in the background, or only once that app is opened? Time ten captures each way.
- **What marks it as a glasses photo.** The EXIF make, model and lens of a saved capture, its pixel
  size, and whether Google's app files it in an album of its own.
- **The capture light** on a shutter photo and on a Gemini camera query.

### P1b — a still from the glasses through Apple Photos (headless core now; device half with the pair; decision 6)

The only camera path an iPhone app has before the SDK. It is the capture-to-storage shape Plan
[CQ](CQ-third-party-glasses-backends.md) Track B already describes: the glasses decide when to
capture, and we read the result from storage.

1. **`GlassesPhotoImportPolicy`** (pure). Given a new library asset's creation time, pixel size and
   EXIF make/model, and the time we started waiting, it answers `glassesCapture`, `tooOld`,
   `notGlasses` or `unknownSource`. The make/model table is empty until P1 fills it from a real
   capture; with it empty every asset is `unknownSource` and the feature is off.
2. **`PhotoLibraryStillSource`** (the PhotoKit edge). A `PHPhotoLibraryChangeObserver` on the most
   recent images, alive only while a capture is being waited for. It needs **full** read access to
   the library; limited access never shows a photo another app just saved.
3. **A still-only camera backend.** `PhotosBridgeCameraBackend: GlassesCameraBackend` with
   `liveFrames: false`, `stillCapture: true`, a slow `stillLatency` and `hardwareEvents: false`.
   `capturePhoto()` cannot fire the shutter, so it says "Press the button on your glasses", waits for
   a `glassesCapture` up to the timeout P1 measures, and falls back to the iPhone camera through the
   existing `allowPhoneFallback` path. It is chosen only while `AudioGlassesPresence` is `audioOnly`
   and no DAT pair is connected.
4. **Privacy filter.** The imported still is read only through `CameraService.filteredStill(for:source:)`,
   and the backend joins the `OutboundFrameConsumer` roster. The wearer's own copy in Apple Photos is
   Google's and is not ours to alter.

If P1 shows the photo arrives only when Google's app is opened, drop item 3 and keep the narrower
"look at the photo I just took with my glasses" tool, which needs no waiting.

Tests (`GlassesPhotoImportPolicyTests`, `PhotosBridgeCameraBackendTests`):
- an asset older than the request is never taken;
- an iPhone-camera photo taken during the wait is `notGlasses`;
- an empty make/model table disables the backend;
- timeout falls back to the phone camera and says so;
- limited library access reports the reason and does not wait;
- a connected DAT pair always wins over the bridge;
- the roster test fails if the bridge reads an asset outside the chokepoint.

### P2 — the iOS SDK

**P2a — room for a second vendor behind the seams (headless, buildable now; decision 7).** The camera,
link and display protocols already speak app-own types, but four things still assume the vendor is
Meta. Each also blocks Plans [IG](IG-heycyan-glasses-backend.md) and CQ Track A, so the work is not
wasted if Google's SDK slips.
1. **A vendor, chosen at run time.** `GlassesBackendFactory` picks Meta or `Unsupported*` at compile
   time. Add `GlassesVendor` and let the factory hold one link source and one camera backend per
   linked vendor. `GlassesConnectionSnapshot` stays one per vendor; `phase` is connected when any
   vendor's adapter reports its link up, and the camera binds to that vendor's backend. Audio
   presence still never feeds it.
2. **Pairing behind the seam.** `GlassesConnectionService.connect()` calls `Wearables.shared` and
   catches `RegistrationError` itself. Move that into the Meta adapter behind a `GlassesPairingFlow`
   protocol (start, progress, failure message), with `RegistrationFlow` staying Meta's policy.
3. **Meta-shaped readings move into the Meta adapter.** `GlassesRegistration.init(stateRaw:)` (DAT's
   raw integers), `StreamRecoveryPolicy`'s use of `WearablesGlassesLinkSource.map`, and the "Meta AI"
   wording in `GlassesReachabilityDiagnosis.statusLine` and `CameraBackendEvent.compatibilityNotice`,
   which take the vendor's companion-app name instead.
4. **A guard.** A test in the style of `DATExperimentalGuardTests`: no file outside a vendor's adapter
   folder imports that vendor's SDK or names its types.

No behaviour changes for Meta glasses; the existing suites are the acceptance test.

**Overlap with Plan JU (Rokid RV101, PR 852, open and held).** That PR already carries three pieces
this plan would otherwise write:
- `CameraBackendChoice` and a `GlassesBackendFactory.camera()` that switches on it. It is a manual
  Developer setting read once when `CameraService` is built, for the camera only; the link source,
  the snapshot and pairing are untouched. Item 1 here replaces it with `GlassesVendor`, chosen by
  which pair is linked, and 852 rebases onto that.
- `RokidCameraBackend`: a still-only backend (`liveFrames: false`, `stillLatency: .seconds`) that
  falls back to the iPhone camera. It is the template for P1b's `PhotosBridgeCameraBackend` and for
  P2b's adapter.
- `GlassesMicrophoneBackend` with `MicrophoneCapabilities.bluetoothHeadsetOnly`, which is what these
  glasses declare until the SDK offers a native stream.
It also shows the pattern for an MFi transport kept out of the store build
(`RokidAccessoryProtocolGuardTests`, the `ExternalAccessory` check in
`check-phone-only-artifact.py`), which P2b reuses if Google's SDK links it. Nothing in 852 covers P0,
P1, P1b or items 2–4 above.

**Public code, checked 2026-12-12.** Google's public samples, codelabs and guides for these glasses
are Android only, and none of its repositories, issues or samples mentions an iOS SDK. The open
cross-vendor glasses SDKs that ship Swift packages reach Meta on iOS and do not reach Android XR
glasses there. No public work on the glasses' iPhone link was found.

**P2b — the adapter, when the SDK is published.** A plan of its own, sized after the interfaces are
read, not the announcement. Its fixed parts:
- `GoogleGlassesLinkSource`, `GoogleCameraBackend` and, if offered, an `InputsSource`, all under one
  folder and one overlay spec (`project.google-glasses-sdk.yml`) with its own compile flag, pinned
  exact like DAT.
- The telemetry rule from the DAT conventions: read what the SDK sends home before it links;
  disable or disclose in the same PR.
- A policy read before any build: Google's developer and acceptable-use terms on identifying people,
  bystander capture and the capture light.
- Which channel it ships in. DAT's glasses build is TestFlight-only because it links
  ExternalAccessory. These glasses are Made for iPhone certified and reported to use Wi-Fi Aware, so
  the store question may have a different answer. Read the SDK's frameworks and entitlements first.

**What the Android SDK already tells us (read 2026-12-12 from Google's hardware guides).** The API
names are Android's and will not carry over. These are properties of the glasses, so they will:
- **One camera stream at a time.** A still and a stream cannot run together, and the guide warns that
  a second internal stream stalls the pipeline. Meta lets us take a photo on a running stream; here
  the adapter must stop one to do the other, or take the still from the stream.
- **Modes are queried, not assumed.** Google's examples: 1920×1080 at 1 fps for reading text,
  1024×768 at 1 fps for a multimodal assistant, 640×480 or 640×360 at 10 fps for positioning and at
  24 fps for video calls (24 is the ceiling at 640×480). Our live sessions and pins already run near
  1 fps, so they map to the first two; recording and broadcast get 640×480 at 24.
- **Heat lowers the frame rate, never the resolution.** Consumers must not assume a fixed rate.
  `GlassesFramePipeline` already judges a Meta stream by time since the last picture, not by a frame
  count, and its liveness thresholds would need a 1 fps setting.
- **The mic is HFP and the speakers A2DP, even with the SDK.** Android gets no vendor audio stream, so
  iOS is unlikely to. The audio connector in P0 is the final one, and the pair declares
  `bluetoothHeadsetOnly`.
- **Three availability states:** connected and worn, connected and not worn, disconnected. They map
  to `GlassesLinkState` and `GlassesDeviceState.worn`, so `GlassesSleepPolicy` works unchanged. A
  reconnect is a new device handle, as with DAT.
- **Which inputs an app can have.** The system keeps the camera button's press and hold, the
  two-finger volume swipe, and touch-and-hold or the wake word for Gemini. An app gets tap,
  one-finger swipe, the camera button's double press, and the IMU. The guide labels tap as
  play/pause and swipe as next/previous, which is what AVRCP carries, so P1's touchpad check is
  likely to pass without an SDK. The double press is the natural trigger for our capture.
- **A permission per pair, granted on the phone,** separate from the phone's own camera permission.
  It fits `GlassesCameraPermissionSource` and the rule that only a wearer's press may ask.
- **Gemini owns the wake word and the long press.** Our wake word has to share the mic with it; P1
  already checks that.

Not carried over: the projected activity and context, CameraX, Glimmer, and the on-device ML Kit
GenAI models (Android's AICore). Already on iOS from the same sample's stack: the Gemini Live API
through Firebase AI Logic's Swift SDK, ML Kit barcode and object detection, and MediaPipe.

One seam gap this exposes: `GlassesCameraBackend.startStreaming()` takes no hint about what the
stream is for, because Meta has one configuration. A backend with one stream and several modes needs
the purpose (assistant, reading, video). Leave it until P2b reads the real API.

**Still watching.** Reopen this plan when any of these happens:
- **(a)** The iOS SDK, a preview of it or its documentation is published. *(Announced 2026-12-10 for
  2027; not yet published.)*
- **(b)** Google opens distribution for glasses apps on Play (this feeds P3).
- **(c)** A display model ships in this family (this feeds P3, and Glimmer becomes relevant).
- **(d)** Partners or customers ask for Android.

Check Google's developer release notes for Jetpack XR and Projected monthly, alongside the DAT bump
check.

### P3 — the Android question (a decision, not a build)

Full support for these glasses means an Android app, which is Plan [BA](BA-android-port.md). BA was
drafted in July around Meta's Android toolkit. Its estimate is 5–7 engineer-months to parity, or 7–10
weeks for the cloud-only first version. When a P2 trigger fires, BA gets a fresh code-verified pass
that accounts for the projected model:
- **Launch.** The wearer opens the app by name through Gemini, so Avenkin would be an app on the
  glasses, not the always-listening assistant it is on Meta glasses. That changes the wake-word
  product, not just the plumbing.
- **Hardware.** Camera, ASR and TTS come through the projected context, and display through Glimmer.
- **Shared pieces.** The `GlassesCameraBackend` capability vocabulary and the privacy-filter
  chokepoints are product rules to carry over, not code.
- **Policy.** Before anything is built, review Google's developer and acceptable-use terms for
  glasses (identification of people, bystander capture, the capture LED), as was done for Meta.

## Decisions open

1. **Buy a pair now?** Recommended: one pair, any frame; they are on sale since 10 December. P1a
   lets a tester take the first readings, but the echo path, the iPhone 17 HFP issue and P1b's
   device half want a pair we can hold, and no emulator stands in for iOS.
2. **Ship P0 before the pair arrives?** Taken 2026-12-20 as recommended: yes. It fixes the "no glasses added" card for
   Ray-Ban Meta Audio owners today, and the marker slot stays empty until P1.
3. **The store-build mic fallback.** Taken 2026-12-20 as recommended, (a). (a) Recommended: the Headset route takes a glasses-named port
   only when it is the only Bluetooth mic. (b) Offer the Glasses mic route in the phone-only build
   for non-Meta glasses. (c) Leave it, and wait to see whether the advertised name contains
   "glasses".
4. **Which build carries the Android XR marker?** Recommended: both. On the iPhone it is a plain
   Bluetooth device with no SDK and no ExternalAccessory, so nothing about it is a review risk.
5. **What we say publicly.** Recommended: nothing until P1. After it, only "works as a Bluetooth
   headset (voice only)" in the compatibility table, with Google's product names used only to state
   compatibility.
6. **The Apple Photos bridge (P1b).** It asks for full photo-library access, which the app does not
   need today. (a) Recommended: build the pure policy now, and decide the rest on P1's timing: build
   the waiting backend only if a shutter photo arrives within about ten seconds unattended. (b) Build
   only the "photo I just took" tool. (c) Skip it and wait for the SDK.
7. **P2a before the SDK exists?** Recommended: yes, items 1–3 and the guard. They are the same leaks
   IG and CQ Track A would have to fix, and none of it guesses at Google's API.
8. **Apply to the Android XR Developer Catalyst Program?** Recommended: yes, and ask in the
   application for the iOS SDK preview. It is the only door Google has opened to developers.
9. **Who gets the check screen (P1a)?** (a) Recommended: every build, under Connected Glasses when
   audio-only glasses are present, because the store is the main channel for these wearers and the
   check asks for nothing until a step is run. (b) TestFlight builds only. (c) Developer panel only,
   for testers we brief by hand.

## Phases

- **P0** — built 2026-12-20: audio-only presence, the session card, the store-build mic fallback, the
  marker slot, and the voice-only choice of glasses. One PR, headless, with its strings synced in the catalog PR that follows.
- **P1a** — the check screen and its report. One PR; pure report and flow first, strings synced in the
  catalog PR that follows.
- **P1** — device pass, from a tester's check report and then a pair of our own; fill the marker and
  the compatibility table; time the Apple Photos arrival.
- **P1b** — a still from the glasses through Apple Photos: pure policy first, the waiting backend only
  if P1's timing allows it.
- **P2a** — a run-time vendor, pairing behind the seam, Meta readings into the Meta adapter, a guard.
  One PR, headless, no behaviour change.
- **P2b** — the Google adapter; a plan of its own once the iOS SDK is published.
- **P3** — refresh Plan BA when a trigger fires; not scheduled.

## Sources

- [Augmented experiences for audio and display glasses](https://developer.android.com/develop/xr/explore/augmented)
- [Create your first activity for audio and display glasses](https://developer.android.com/develop/xr/jetpack-xr-sdk/glasses/first-activity)
- [Build for audio and display glasses](https://developer.android.com/develop/xr/jetpack-xr-sdk/ai-glasses/build)
- [Start building audio experiences for intelligent eyewear today](https://developer.android.com/blog/posts/start-building-audio-experiences-for-intelligent-eyewear-today) (10 December 2026; the iOS SDK sentence)
- [Use a projected context to access hardware](https://developer.android.com/develop/xr/jetpack-xr-sdk/access-hardware-projected-context) (standard Headset and A2DP profiles)
- [Google's new Android XR glasses work with iOS, Made for iPhone certified](https://9to5google.com/2026/11/12/google-glasses-iphone-support/) (12 November 2026; Apple Photos, Wi-Fi Aware, prices)
