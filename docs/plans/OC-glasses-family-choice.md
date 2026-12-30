# Plan OC — Which Glasses Do You Have? (choosing a glasses family, and pairing HeyCyan glasses as a tester)

**Status:** 🚧 P0–P2 built headless 2026-12-13 on `feat/glasses-family-choice`, nothing run on a phone
or on HeyCyan glasses. The family is chosen in Devices & Privacy › Glasses and in onboarding's device
step; the Developer switch is gone. P3 (the glasses' microphone, wake word and button) and P4 (a store
build with Bluetooth glasses and no Meta SDK) are written up below and not built. The choice in
settings, the HeyCyan section with its pairing and "What to try" screens, and the onboarding step are
in the nightly accessibility audit since 2026-12-14 (`GlassesFamilyAccessibilityTests`).
A third family, **Other Bluetooth glasses** (voice only), was added 2026-12-20 with
[Plan MF](MF-android-xr-glasses.md) P0: no camera, no lens, connected by iOS.
**Track:** Glasses. Every glasses build, the App Store version included; the phone-only build has none of it.
**Comes from:** [Plan IG](IG-heycyan-glasses-backend.md), which built a HeyCyan backend that ships dark
behind a Developer switch. We own no HeyCyan pair, so the people who do are the hardware check. This
plan puts the choice where a tester looks for it, and makes what happened easy to send back.
**Related:** [Plan CQ](CQ-third-party-glasses-backends.md) (camera seam, capability gate),
[Plan HX](HX-glasses-link-and-device-state.md) (Meta's link and reachability), the Rokid glasses plan
(on its own branch) and [Plan MF](MF-android-xr-glasses.md) (Android XR), each of which becomes a family
here.

## Outcome

A TestFlight tester who owns HeyCyan-family glasses picks "HeyCyan glasses" in the glasses settings or
in onboarding, pairs them from the app with plain before-you-start notes, sees what the glasses say about
themselves (firmware, battery, lock), takes a test photo with its size and time, uses the assistant's
photo with the glasses (at once when chosen in onboarding or with the camera idle), and sends a support report whose HeyCyan section tells us
what happened. Everywhere the app talks about the glasses, it talks about the chosen family's link. With
HeyCyan chosen, nothing of Meta's starts by itself. Nothing changes for anyone who never chooses.

## Decisions taken

1. **One answer, `GlassesFamily`** (`.meta`, `.heyCyan`), with a pure `GlassesFamilyDescriptor`: how the
   family connects, its camera capabilities, whether a lens exists, its setup steps, whether it uses
   Meta's SDK, whether it reconnects by itself, and whether we have tested it. Another family is a case
   and a descriptor.
2. **Stored on the existing `cameraBackend` key**, through `CameraBackendChoice`, mapped one to one.
   The camera backend is the family today; testers who used the Developer switch keep their answer with
   no migration; the other glasses branch adds its case to the same key. A separate key would have to be
   kept in step with this one for no gain. Default Meta.
3. **The camera follows at once when it is idle, else at the next launch, and the app says which.**
   Swapping `CameraService`'s backend under a stream claim, the recovery ladder or Meta's shared device
   session is not safe, so `replaceBackendIfIdle(with:)` swaps only a camera with nothing running,
   starting, claimed or scheduled, after a full teardown. `GlassesFamilyGate.cameraFollowsNow` adds one
   rule: to Meta's glasses only in a run whose launch setup did not skip Meta's registration listener
   (it is skipped when another family is chosen as the observers are installed). So glasses chosen in onboarding work without
   reopening the app, and HeyCyan glasses chosen in settings work at once unless the camera is busy.
   Where the camera did not follow, the glasses screen and the pairing flow say "The app's camera
   switches to these glasses the next time you open Avenkin". The gates and the words follow the choice
   at once in every case, and pairing and the test photo use the HeyCyan session directly.
4. **Meta's link stays Meta's.** `GlassesConnectionService`, `AppState.isConnected`, `glassesPhase` and
   `applyGlassesPhase` describe Meta's link only and learn nothing of HeyCyan. A pure presentation layer
   (`GlassesFamilyStatus`) gives the card's pill and the glasses settings' top row from the family, Meta's
   phase and a `HeyCyanLinkReading`. For Meta it hands back to the existing `SessionCardGlassesPill` and
   `GlassesConnectRow` unchanged.
5. **Meta stays quiet for HeyCyan.** `GlassesFamilyGate.metaLinkRuns` gates every unattended Meta start:
   the launch configure, the connection service's observing, the launch registration check, the foreground
   registration read, the registration listener, the wake word's wait for registration and the glasses
   screen's permission read. The connect row's Connect means "connect HeyCyan" with HeyCyan chosen. A
   Meta AI callback the wearer brings back, and Meta's own update screens opened by a button, are left.
6. **The glasses pill connects HeyCyan glasses on a tap while they are away**, once. They don't connect by
   themselves at launch, and come back by themselves only within a few tries of a drop (Plan IG decision 6),
   so without this a tester would open Settings after every launch. With Bluetooth off or not allowed the
   tap says so instead.
   Meta's pill keeps its hint: its connect is a fifteen-second registration wait.
7. **The lock is the vendor's.** "Check again" asks the glasses once per press whether they are still
   locked. Nothing loops, retries or touches the authorisation.
8. **Offered plainly, with no label** (owner, 2026-12-20). It said "Early support — not yet tested on
   these glasses by us" until Plan OI. We still own no pair; the descriptor's `testedByUs` records that.
   **Changed by the owner, 2026-12-26:** HeyCyan, EYEVUE, Rokid and Even G2 glasses are marked "(Beta)" in
   their name wherever they are chosen (`GlassesFamily.isBeta`). Never "Experimental". Meta's glasses and
   other Bluetooth glasses carry no mark, and the mark is in the name only.

## P0 — the family, the gates, the status (built)

- `Services/Glasses/Family/GlassesFamily.swift`: the enum, the descriptor table, `GlassesFamilyGate`
  (`metaLinkRuns`, `cameraWaitsForRelaunch`, `choiceShown`, `choiceEditable`), `chosen`/`choose`, and
  `cameraBuiltFor` (set by `GlassesBackendFactory`). Names and ability lines are compiled out of the
  phone-only build.
- `Services/Glasses/Family/GlassesFamilyStatus.swift`: `HeyCyanLinkReading`, the HeyCyan pill and row,
  and the Devices & Privacy row's status for either family.
- Wiring: the gates at each Meta site; the card's pill and the Devices & Privacy row read the family.

## P1 — choosing and pairing (built)

- Devices & Privacy › Glasses gets a "Which glasses" choice first, then the chosen family's section:
  Meta's existing connect row and update buttons, or the HeyCyan row (status, Connect / Check again /
  Disconnect), "Pair glasses", "Glasses check" and "What to try". Shown only where the glasses area is
  shown; read-only where an organisation draws it read-only.
- Onboarding's device step asks "Which glasses do you have?": Meta, HeyCyan, or not sure yet. Meta keeps
  the camera and Meta AI rows; HeyCyan opens the pairing flow; not sure records nothing.
- `HeyCyanPairingFlow` (pure state machine) and its screen: the notes, scan and pick, connect, firmware,
  battery and lock, Check again, a test photo with its size and seconds.
- The Developer panel's switch is removed; its HeyCyan section keeps the link to the check screen, which
  is now the wearer-facing "Glasses check" with the frame log behind a disclosure.

## P2 — testers can report (built)

- `HeyCyanReport`: the support report's HeyCyan section when that family is chosen — version and
  hardware strings, battery, lock and how it was learnt, the negotiated write length and type, the last
  connect's outcome, the last ten photo attempts (quality, sequence, blocks, bytes, seconds, typed failure
  reason) and the last 80 frame-log lines. Hex only, contents withheld as the frame log already does;
  anything shaped like a UUID or a Bluetooth address is withheld on print. In memory only.
- `HeyCyanTryList`: eight things to try, drawn from `docs/heycyan-hardware-validation.md`, each tickable
  on this phone (a list of ids under `heyCyanTriedItems`; never put in a report), ending in Send report.

## P3 — the glasses' microphone, wake word and button (later; Plan IG P6–P8)

Voice turns with a photo, the glasses' wake word and button as events, and hearing the wearer with the
phone locked. All wait on the first hardware pass. The family descriptor gains `microphoneSource` and
`hardwareEvents` setup lines when they land.

## P4 — a store build with Bluetooth glasses and no Meta SDK (later; not built)

**Superseded 2026-12-29 (owner):** the App Store version is the glasses build with Meta's SDK in, so this
variant is not needed. As written before that:

The store build is phone-only because Meta's SDK links ExternalAccessory and review asks for an MFi id
Meta cannot issue. HeyCyan glasses need neither. A third variant could carry them:

- a third build variant (`AVENKIN_BLE_GLASSES`): Meta's SDK unlinked, the HeyCyan transport and backend
  compiled in, the family choice offering HeyCyan and "none" only;
- `Scripts/check-phone-only-artifact.py` and `PhoneOnlyBuildTests` split: no Meta text, symbols or
  metadata (unchanged), but `NSBluetoothAlwaysUsageDescription` allowed with a reason that names glasses
  and nothing else, and no `bluetooth-central` background mode;
- review notes that say what the Bluetooth use is, a hardware demo video, and a test pair for review;
- the privacy copy and manifest for the glasses' microphone once P3 lands.

Only once a tester's hardware pass has shown the family works.

## Later families

Rokid and Android XR are a case each in `GlassesFamily` and `CameraBackendChoice`, a descriptor, a
backend in `GlassesBackendFactory` and a `GlassesFamilyStatus` reading. The screens need no rewrite.

## Camera turns on glasses that only take photos

"What am I looking at" works on HeyCyan glasses. Smart camera asks `SmartCameraPolicy.captureRoute` how
the reachable glasses give a picture: Meta's glasses give a frame from a stream started for the turn;
glasses with stills and no stream are asked for one photo, through the same privacy chokepoint
(`filteredStill(for:source: .photoOnly)`). It costs the glasses' photo time (4–6 s measured by others
at the default size) on every camera turn, and a pair that is away sends no picture and never the
phone's. The voice design around that wait (a sound while the photo comes, IG P6) is still later work.

## Not in this plan

- Any change to `CameraService`'s structure, or a live backend swap.
- Teaching `GlassesConnectionService` or `AppState.isConnected` about HeyCyan.
- Managed (organisation) onboarding's glasses page, which stays Meta's.

## Meta sites gated on the chosen family

Each runs only while `GlassesSupportPolicy.metaLinkRuns` (glasses supported and Meta's glasses chosen):
the launch `configureWearables()`; the foreground registration read; `startPermissionRequiringServices`
(observing Meta's link and the launch auto-connect); the registration listener in
`observeGlassesConnection` (the audio-route observer still runs); the wake word's and the Blind
Assistant's launch wait for registration; `GlassesConnectionService.init`'s default observe; the glasses
settings' camera-permission read; onboarding's configure on finish. `connectGlasses()` with HeyCyan chosen
makes one connect to the remembered pair and nothing of Meta's. Choosing Meta's glasses starts observing
Meta's link at once; the registration listener follows at the next launch. Wearer-initiated Meta steps
(the Meta AI row, a Meta AI callback URL) are untouched and only shown for Meta's glasses.

## Open decisions

1. Should the HeyCyan pill tap connect (built) or only hint, as Meta's does? Built as connect because
   these glasses don't connect by themselves at launch, and after a drop only for a few tries.
2. Should choosing Meta's glasses in settings start Meta's registration listener in the same run, so
   that direction needs no relaunch either? Not built: the listener's setup is not written to run twice.
3. Is ten photo attempts and 80 log lines the right size for a report? Measured on nothing yet.

## Tests

`GlassesFamilyTests` (descriptor, storage mapping, gates, visibility, relaunch), `GlassesFamilyStatusTests`
(the pill and row over every HeyCyan phase × lock × microphone, and Meta's row words), `HeyCyanPairingFlowTests`
(the flow, one effect per press, no loop) and `HeyCyanPairingFlowSessionTests` (the flow over the real
session and a fake transport), `HeyCyanReportTests` (lines, cap, no
identifier-shaped strings), `HeyCyanTryListTests`, and a `PhoneOnlyBuildTests` case.
