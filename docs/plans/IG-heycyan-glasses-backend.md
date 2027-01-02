# Plan IG — HeyCyan Glasses Connectivity

**Status:** 🚧 Built headless 2026-12-13, nothing run on glasses. The BLE transport, the typed
command and reply layer, the photo-block assembler, the capture, session and microphone state machines,
a still-only `HeyCyanCameraBackend` and a `HeyCyanMicrophoneBackend` are in, as our own CoreBluetooth
code with no vendor binary. Since Plan OC (2026-12-13) a tester chooses them as a glasses family in
Settings › Devices & Privacy › Glasses or in onboarding (the Developer switch is gone): a pairing flow
scans, connects, reads the lock and takes a test photo; the "Glasses check" screen keeps the frame log
behind a disclosure; the support report carries a HeyCyan section; Meta's link stays off while they are
chosen, and the camera follows the choice at once when it is idle, else at the next launch. Every hardware step is owed (`docs/heycyan-hardware-validation.md`). Wi-Fi retrieval (P3),
live frames (P5) and the voice-loop wiring of the glasses microphone are not built. The protocol
reference is `docs/heycyan-protocol.md`. **Link hardened 2026-12-25** (Bluetooth state, connect time-out, late
goodbyes, callback order, a bounded reconnect, a fuller report; see "The link, hardened" below): unit tests
only, still not run on glasses. **Since 2027-01-02** a lost link is also tried again with the phone locked.
**Origin:** Drafted 2026-10-11 to see whether HeyCyan-compatible glasses can work beside Meta's,
from what is publicly reported about how these glasses are controlled and how their media is
retrieved, read against Avenkin's own camera and device seams. None of that reporting is verified,
and the reports disagree with each other in places (see "Evidence and limits").
**Related:** Plan [CQ](CQ-third-party-glasses-backends.md) (generic camera backend and OEM transport
work), Plan [HX](HX-glasses-link-and-device-state.md) (Meta-only connection diagnosis), Plan [CP](CP-outbound-frame-privacy.md)
(camera egress privacy), Plan [AH](even-display-backend.md) (separate BLE device backend precedent).
One PR per phase; pure decision cores first, hardware edges behind seams.

## Where it stands (2026-12-13)

Follow-on phases P6–P9 were drafted the same day from another client's device logs (voice turns with
a photo, wake word and button events, hearing the wearer with the phone locked, Lock Screen status).
None is built; all wait on the first hardware pass.

**Built (headless, tested):**

- *Codec* (`Services/Camera/CaptureProtocol/`): the frame (`BC cmd len crc payload`, CRC-16/MODBUS over the
  payload), length-driven reassembly that never treats a `0xBC` inside a frame as a new one, typed
  requests (`CaptureCommand`, every `0x41` payload `02`-prefixed) and bounds-checked replies
  (`CaptureControlReply`, `CaptureNotification`). The do-not-send list (firmware update `0x01`–`0x06` and
  `0xFC`, authorisation `0x71`/`0x72`, modes `05`, `0A`, `0E`, `0F`) is refused by type and again at the
  session's single write path.
- *Pure cores* (`Services/Glasses/HeyCyan/`): replies (battery, version, capability, device events, photo
  blocks, Opus frames), time sync (BCD, +1 s, language and time-zone bytes), the photo-block assembler,
  the capture machine (strategies, refusals, settle, per-block re-request, one retry, the owed-photo
  window, lock and disconnect), the session machine (opening order, pacing, lock, voice mode, transfer
  mode) and the microphone stream (mode 7, heartbeats, start timeout, stall, stop hand-back).
- *Edges*: `HeyCyanTransport` with `HeyCyanBLETransport` (foreground only, explicit connect and
  disconnect, notify before any write, 4 s discovery settle, debounced connect, write type and size from
  the characteristic, only the peripheral identifier stored); `HeyCyanGlassesSession` ties it together;
  `HeyCyanCameraBackend` (`liveFrames: false, stillCapture: true, stillLatency: .seconds,
  concurrentWithMic: false, hardwareEvents: true`) and `HeyCyanMicrophoneBackend` (encoded Opus packets
  only); `OpusPacketDecoder` (the system decoder, unused by the app so far).
- *Selection*: `CameraBackendChoice` (`.metaRayBan` default, `.heyCyan`) on the `cameraBackend` key, read
  by `GlassesBackendFactory` at launch. A backend with its own link says so (`judgesItsOwnLink`), and
  `CameraService` then trusts its readiness instead of Meta's link; every other backend keeps the old rule.
  Nothing touches `GlassesConnectionService`, DAT registration or `AppState.isConnected`.
- *Phone-only*: like the EVEN transport, the session, transport, backends and screen are compiled out of
  the phone-only build; the pure cores and the choice stay in. A saved HeyCyan choice cannot enable a camera
  there (`PhoneOnlyBuildTests`).

**Decisions taken (owner's brief and the field reports):**

1. Our own CoreBluetooth code, no vendor SDK: the vendor's SDK builds cannot open a gated unit either
   (protocol reference §2.3), and nothing is linked, so there is no new telemetry.
2. Default capture is the AI-photo command alone (`aiPhotoOnly`); the source's quality-then-shutter order is
   a named alternative on the check screen. A shutter is never re-sent on an unobserved result.
3. Timings, where the readings differ: 6 s for photo-taken, 250 ms settle both before the shutter and
   before block 0, 1.5 s per block with three re-requests of the same index, one retry after a quiet 1 s,
   per attempt max(10 s, 3 s + 0.6 s × blocks) up to 30 s, 700 ms after the voice mode or our microphone
   ends, one capture at a time with a 15 s queue.
4. Acknowledgements decide nothing: `FF FF` is "acknowledged, outcome unknown"; only the one-byte `03` is
   locked. Lock is learnt only from control replies and re-probed once, on request, with the media-count
   read.
5. The glasses' own wake word is never switched on; if their voice mode is active, a capture releases it
   first. Mode 7 is sent once (no retry loop).
6. No state restoration; a lost link is tried again a few times and then waits for a press (since 2026-12-25;
   at first there was no automatic reconnect), with the phone locked too (since 2027-01-02: every glasses build
   declares `bluetooth-central`, which this plan had missed); the chosen peripheral identifier is the
   only stored state. The check screen's test photo is shown on screen and kept nowhere.
7. The SDK request forms are the default; the field report's short forms are a check-screen toggle.

**The link, hardened (2026-12-25).** Gaps that would have shown at first contact, fixed in behaviour alone: no
command, identifier, frame layout or opening step changed. None of it has run on glasses.

- *Bluetooth is a state.* Off, not allowed and unsupported end a link or a pending connect with a reason. The
  glasses screens and the report say which.
- *A connect always times out*, 15 s after it was asked for (`HeyCyanSessionMachine`), Bluetooth not being
  ready included.
- *Only the current link can say goodbye* (`HeyCyanLinkSlot`). iOS gives the same object for the same
  glasses, so a new link waits for the old one to finish closing.
- *Callbacks run in arrival order*, so photo blocks and audio can't change places on the way in.
- *A lost link is tried again* after 2, 5, 15, 30 and 60 s (`HeyCyanReconnect`), by the same rules as the Even
  G2 link: the chosen glasses only, Bluetooth on, a pair that has connected before, and never
  after Disconnect, Forget or "not this family". Coming back to the app, or Bluetooth coming back, makes one
  try.
- *A device without the serial service is let go at once*, and another pair is disconnected before a new
  one is connected.
- *The report adds* the Bluetooth state, presses and the app's own tries counted apart, opening requests
  answered, failed writes with the last error code, and glasses another app held when the scan started. Those
  are now in the scan list too.

**Named limit — the authorisation lock.** Some firmware answers every control command with `03` until the
vendor's own app has authorised the glasses, and the lock returns after a restart (protocol reference
§2.3). The authorisation is a key exchange with the vendor; a third party cannot perform it, and we do not
try, reproduce or work around it. A locked pair connects, reads version and battery, and refuses every
photo with "open the HeyCyan app once to unlock". Which firmware lines are gated is not known.

**Quality and latency to expect (field reports, not our measurements):** a still is a 320×240 to 640×480
JPEG of 20–70 KB; quality 2 gave 512×384 at about 22 KB. About 2 s from shutter to photo-taken, then
about 4 KB/s over Bluetooth: 4–6 s per photo at the low qualities, 12–23 s at the next ones up. No live
video, ever, over Bluetooth; the camera is refused while the glasses' microphone is open.

**Hardware-gated (owed, in order, `docs/heycyan-hardware-validation.md`):** discovery and the service
check; the opening sequence and write size; lock detection; a test photo on each strategy and quality;
block timing and the retry; the microphone stream, heartbeat and stall; disconnect mid-transfer; an app
capture through `CameraService`; HFP route naming (`MicRoutePolicy` already lists `heycyan`).

**Later phases (field report, not built):** Wi-Fi retrieval worked on iOS only over raw TCP pinned to
the Wi-Fi interface with `Connection: close`, and an idle link dropped after about 40 s unless `02 03`
was sent every 10 s (P3). Live preview needs the phone to own the Wi-Fi Direct group, which iOS cannot do,
so P5 is expected to fail on iPhone. CoreBluetooth state restoration is feasible later. Plan CQ Track B's
transport phase is delivered here.

## Outcome

An owner of a verified HeyCyan-compatible glasses model can connect from Avenkin, use it as a
Bluetooth audio device where iOS exposes its HFP route, trigger a glasses capture, and retrieve the
resulting full-resolution media to the phone when supported by that exact model. The app reports
the device's actual tier and does not imply that a stored-media transfer is a live camera stream.

Meta DAT remains the Meta connection and camera path. HeyCyan pairing, commands, Wi-Fi joining,
permissions and errors must not pass through Meta registration or camera-permission logic.

## Evidence and limits

Three integration routes are reported for these glasses, and they may not all apply to one model:

- On Android, BLE controls the glasses and Wi-Fi P2P carries media off them.
- On iOS, CoreBluetooth controls the glasses and `NEHotspotConfiguration` joins a hotspot the
  glasses raise. The glasses report an IP address over BLE, and media is fetched from it over HTTP.
- On iOS, the vendor's QCSDK binary wraps capture and control operations behind its own API.
- Audio reaches iOS as an ordinary HFP Bluetooth route. Nothing reported shows continuous camera
  frames arriving in a host app.

The reported media index disagrees with itself: one account names `/files/media.config`, another
`/manifest.json`. Treat both the endpoint and the IP/transfer sequence as unverified until they are
reproduced against the selected model and firmware. A command that works on one HeyCyan-branded
model is not evidence that it works on another.

No licence is assumed for any third-party code, and none would extend to the vendor's QCSDK binary,
whose terms are the vendor's. Any linked SDK also needs a review of its default telemetry, privacy
manifest and in-app disclosure before adoption, under Plan [DQ](DQ-third-party-telemetry-opt-out.md).

## P0 — Choose a supported device and an integration route

Acquire the intended hardware and record the commercial model, hardware revision, firmware,
companion-app version and iPhone/iOS versions. Reproduce discovery, connect, battery/version reads,
one still capture, BLE notification delivery, hotspot join and one full-resolution download.
Record protocol evidence from an independently operated device session; do not infer command UUIDs,
opcodes, packet framing or endpoint paths from a different model.

Compare the QCSDK wrapper with a direct CoreBluetooth implementation. Prefer the QCSDK only after
written redistribution/commercial-use terms and binary compatibility are established. Otherwise,
use a clean-room implementation from independently documented behavior and our own captures; do
not port third-party code or vendor artifacts. Decide whether the KMP host is a useful
reference or whether a native Swift implementation is smaller and supportable.

**Gate:** if there is no suitable device, no reproducible capture/transfer path, or no licensable
SDK and insufficient evidence for a clean-room protocol, stop at documented audio-only support.
Do not ship a guessed transport.

## P1 — Connection and audio-tier path

Add a HeyCyan-specific device owner for discovery, explicit user-selected connect/disconnect,
connection state and device identity. It must not alter `GlassesConnectionService`'s Meta
registration, permission diagnosis or DAT link truth. Start foreground-only; background BLE,
state restoration and automatic reconnect are separate decisions. (A bounded foreground reconnect was
added 2026-12-25.)

Use the existing Bluetooth audio route if the glasses present a usable HFP input/output. Check
whether `MicRoutePolicy.glassesNameMarkers` already recognizes the actual advertised/route names;
only extend its data and tests if needed, including a false-positive corpus so earbuds are not
misclassified. Do not add a second microphone pipeline or claim camera/microphone concurrency until
the hardware has been measured.

Tests: pure connection-state transitions and stale-callback handling; fake-transport lifecycle;
name-marker positives and negatives. Hardware: scan/connect/disconnect, route appearance, call
quality, and whether the route returns after app foreground/background transitions.

## P2 — BLE command transport and capture control

Introduce a small HeyCyan transport seam and a typed command/reply layer based only on P0-attested
behavior. CoreBluetooth is the production edge; tests use a recording fake. Bound notification
buffers and command timeouts, serialize commands where the device requires it, and make disconnect
cancel pending operations. Persist only the selected peripheral identifier using the same
least-surprising device-local storage rules as other hardware pairing.

Expose only verified actions (initially device info and still capture; video/audio recording
controls only if independently verified). Distinguish command accepted, capture completed, media
available, timeout and unknown reply; an acknowledgement must not be presented as a successful
photo. No guessed retry of a shutter command, since retrying an unobserved command can take an
unintended second picture.

Tests: command encoding/decoding against project-owned capture fixtures, notification
fragmentation if observed, unknown replies, timeouts, disconnect during a command, duplicate
completion, and command serialization. Fixtures must be generated from our device evidence or
published vendor specifications, not copied implementation code.

## P3 — Stored-media retrieval over the glasses Wi-Fi link

Model media retrieval as an explicit foreground operation: request/observe capture, obtain the
glasses-reported network address, join the expected hotspot using the supported iOS API, fetch and
validate the media index, download a bounded file, then restore the prior network posture before
any cloud/model work begins. Resolve the `/files/media.config` versus `/manifest.json` discrepancy
on hardware before fixing an endpoint in code. Never trust a filename or URL from a device response
without constraining it to the expected local origin and path.

First run the cellular/Wi-Fi route experiment: while joined to the glasses AP, can URLSession still
reach the public internet over cellular? If not, confirm that leaving/rejoining the AP is reliable
and that the app waits for a routable path before handing the image to a model. A failed transfer
must produce an explicit failure (or a separately supported thumbnail), never a stale prior frame.
Check the existing Hotspot Configuration entitlement and App ID/App Store requirements; its
presence for DAT does not by itself prove this flow is approved or correct.

Pure tests: transfer state machine, host/path/filename validation, size and timeout bounds,
ordering of join → download → leave → network-ready, cancellation, partial download cleanup and
thumbnail fallback only if its format/meaning are verified. Hardware tests cover hotspot
permission, captive/no-internet behavior, cellular continuity, repeated transfer and recovery after
cancel or interruption.

## P4 — Still-only camera backend integration

Conform to the existing `GlassesCameraBackend` only if the API fits the proven HeyCyan operation;
otherwise make the smallest adjustment to the seam rather than model Meta sessions. Declare
`liveFrames: false`, `stillCapture: true` only when a full-resolution still can actually be returned,
`stillLatency: .seconds`, and the measured `concurrentWithMic` value. A BLE thumbnail alone is not
vision-quality evidence. Keep `CameraService` as the consumer surface and preserve its readiness,
staleness and explicit phone-fallback rules.

Route imported/captured pixels through the established still-image privacy policy and outbound
consumer roster; do not publish them as fresh live frames or attach them directly to a model. Add a
HeyCyan device/backend choice only after connection and transfer are independently testable. Show
the available tier and unsupported live-camera features using existing capability-gate patterns.

Tests: fake-backend coordinator tests, capability matrix (photo available; every live-frame
feature unavailable), capture-source and stale-image rejection, and privacy-roster enforcement.
Meta regression tests must remain unchanged and green.

## P5 — Live-frame feasibility spike (optional, separately approved)

Only after P3 works on the chosen model, investigate whether a documented local stream can provide
frames to the phone. A video recording stored onboard, a remote RTMP push, or a thumbnail
notification does not satisfy `CameraService.framePublisher`. Time-box the experiment and report
measured in-process frame rate, end-to-end latency, decode cost, thermals, battery, audio
coexistence and background behavior. Do not change `liveFrames` to true unless frames reach the
app reliably and pass through the same freshness and privacy boundaries as Meta frames.

## P6 — Voice turns with a photo (after the first hardware pass)

Bring the camera and microphone into the assistant's turn. All timings below come from another
client's device logs (protocol reference §11) and are starting values, not ours.

- **Photo at the end of speech.** Close the glasses' microphone stream, shoot 400 ms after the wearer
  stops speaking (speech that resumes cancels it), keep the stream closed until the photo is in.
- **Two photo tiers.** A conversational turn takes the lowest quality (320×240, about 4–6 s). A
  deliberate "read this" capture takes a higher one and tells the wearer it will take longer. The
  capability gate already reports stills as taking seconds; this adds the tier to the request.
- **One photo at a time for loops.** Any repeating reader (scene narration, a walking aid) waits for
  each photo before asking for the next, start to start.
- **Leave the glasses' AI voice mode.** Send speech-recognition stop before acting on a wake event
  and after every answer, up to three times 300 ms apart when refused. Never send the AI-speak state
  changes while a reply is playing.
- **Release the call audio route after each turn**, or the glasses' button and wake word stop
  responding.

Pure core first: a turn coordinator with injected time, tested against scripted event orders
(speech resumes, refusal to leave the mode, stalled blocks, a second request mid-transfer).

## P7 — The glasses' wake word and button as hardware events

Device event `0x03` (wake word or AI button) and the camera button's photo-ready event become
`CameraBackendEvent`s the app can bind to an action: ask a question, or ask about what the wearer is
looking at. Off by default. The glasses' own wake word stays switched off unless the wearer turns it
on, since it competes with ours.

## P8 — Hearing the wearer with the phone locked

On this family the Opus stream arrives over the Bluetooth data link with the screen off, which the
phone's own microphone route does not allow from the background. Wire `HeyCyanMicrophoneBackend`
into the wake-word and question path as the capture source while these glasses are connected and
the app is backgrounded. Needs: the decoder feeding the recogniser, the opening beep trimmed, stall
recovery (reopen twice, then end), and a clear statement in the privacy copy that the glasses'
microphone is the source. Depends on P6's exclusivity rules.

## P9 — Glasses status on the Lock Screen (small)

Battery and link state for these glasses in the existing Live Activity and widget, and a capture
action as an App Intent. Only what the existing surfaces already show for Meta glasses; no new
surface.

## Notes for P3 (transfer) from field reports

- Offer a manual join when the hotspot join fails: show the network name, copy the password, continue
  when the wearer returns.
- Take the glasses' address from the Bluetooth event first; probe a short list of usual gateway
  addresses only as a fallback.
- Two reports disagree on whether the system HTTP stack works on the no-internet hotspot or a
  connection pinned to Wi-Fi is needed. Build behind a seam and settle it on hardware.
- Check battery before starting: the glasses refuse Wi-Fi at or below 15 % off charge and end a
  session at 9 %. Say so instead of "restart the glasses".
- Name an active VPN as a likely cause when the link never comes up.
- Fetching a file removed it from the glasses on one unit: treat a fetch as a move until shown
  otherwise, and never fetch without saving.

## Not bringing in

- **Opening a gated unit without the vendor's app.** Another client now does this. It stays out: it
  defeats a control the vendor put there, it would break on the next firmware, and it is the kind of
  thing that gets an app pulled. Our handling is the lock notice.
- **Live video.** Still needs the phone to own a Wi-Fi Direct group, which iPhone cannot do.
- **Firmware updates.** The vendor's app owns them.

## Non-goals

- Replacing or wrapping Meta DAT with HeyCyan connectivity.
- Claiming HeyCyan model/firmware compatibility from a brand name alone.
- Porting QCSDK binaries or source without explicit rights.
- Supporting the vendor AI service, account, cloud, OTA or firmware modification.
- Claiming local live frames based on onboard recordings, remote ingest, or BLE thumbnails.
- Generalizing all glasses connection services before a second concrete non-Meta device path
  demonstrates the shared contract.
- Enabling background scanning or silent hotspot joins in the first usable version.

## Open decisions

1. Which exact HeyCyan model and firmware are the first target, and can hardware be acquired for
   repeatable testing? **Open** — the check screen and checklist are ready for whichever arrives.
2. ~~Is QCSDK redistribution explicitly permitted…~~ **Answered 2026-12-13:** no vendor SDK. A clean-room
   transport from the protocol reference; the SDK would not open a gated unit anyway.
3. Which media index endpoint and IP source are correct for the target firmware? **Open** (P3).
4. Does the Wi-Fi transfer interrupt cellular access, and can iOS reliably return to the prior
   route after the transfer? **Open** (P3); the field report's raw-TCP route is recorded above.
5. Does still capture or video capture suspend the HFP microphone, and what should an active voice
   session do while capture is in progress? **Partly answered:** the glasses' own microphone stream and
   camera are exclusive (`concurrentWithMic: false`); HFP behaviour is unmeasured.
6. Do imported media pixels require a distinct still-source policy in the privacy roster? **Answered:**
   no. A HeyCyan still is the wearer's own framed shot returned through `CameraService.capturePhoto()`,
   exactly like Meta's, so the existing rules apply; the backend adds no egress, and the check screen's
   photo never leaves the screen.
7. Is there a locally consumable video stream at all? **Expected no on iPhone** (field report); P5 stays
   a measurement decision.

## Amendment 2026-12-13: the media index, a still over BLE, and what is now known about each route

> **Read with the status at the top.** This amendment was written the same day, before the backend
> below was built, from a separate reading of other implementations. Where it and the protocol
> reference (`docs/heycyan-protocol.md`) disagree, the reference is what the code follows and the
> difference is a hardware question: it names service `FEA8` with `FE10`/`FE11`, where the code uses the
> serial service the reference documents; it puts the Wi-Fi battery floor near 20 %, where a device log
> puts it at 15 %. Its "status unchanged, nothing implemented" line is superseded: the BLE transport,
> still capture and microphone stream are built, and the still over BLE it asks to measure first is
> what the camera backend returns.

Status unchanged: 📝 drafted, nothing implemented, no hardware. Since the draft, three independent
working implementations of this glasses family have become readable: one over the vendor's iOS
binary, one cross-platform wrapper of the vendor's binaries, and one in plain CoreBluetooth with no
vendor code. None is ours, none was run by us, and the P0 gate (no guessed transport) stands. What
they change:

**Open decision 3 is mostly answered.** All three fetch `http://<address>/files/media.config`.
Nothing reads `/manifest.json`. Record `media.config` as the expected index and keep the hardware
check; the address still comes from the glasses over BLE, and one implementation probes several
candidate hosts, so P3's host validation must allow a short allow-list rather than one fixed address.

**The transfer sequence, as implemented by others** (P3 takes the shape, not the code): ask the
glasses over BLE to raise Wi-Fi in transfer mode; join with `NEHotspotConfiguration` and `joinOnce`;
make the glasses-side requests on a session with `allowsCellularAccess = false` and no proxy, bound
to the hotspot interface; fetch the index; download; leave. Two reported limits to design for: the
hotspot join needs a paid developer account's entitlement (a manual join in Settings is the
fallback), and the glasses refuse to raise Wi-Fi under about 20% battery, so the failure message
needs that reason.

**A still can arrive over BLE.** The vendor's iOS binary exposes a callback that delivers an
"AI photo" image over the BLE link with no Wi-Fi hop, and the plain-CoreBluetooth implementation
receives a JPEG the same way. Size, resolution and latency are unmeasured. If it is a usable still
and not a thumbnail, P4's still-only backend could ship without P3. That makes it the first thing to
measure on hardware, ahead of the Wi-Fi flow. A thumbnail must never be presented as the photo.

**Open decision 2, the two routes.**

- *Vendor binary.* It exists for iOS (a static framework, device architecture only, so simulator
  builds need a stub behind the seam). One wrapper redistributes it and says it has the vendor's
  written permission. That permission is theirs. Ours would have to be asked for, and the
  non-goal stands until it is.
- *Clean-room CoreBluetooth.* Shown feasible by a working implementation: service `FEA8`, with
  characteristics `FE10`/`FE11` reported, a short framed command format, and JPEG reassembly over
  BLE. That description carries a copyleft licence, so it is a statement of wire facts to verify on
  hardware and nothing more; P2's transport is written from our own captures.

**Open decision 7 (live frames).** An RTSP client for a live preview has been written against this
family (H.264 over RTP, interleaved on TCP, port and path taken from a per-device profile), and its
authors say no model has been physically validated with it. P5 stays optional and unapproved; this
only means the spike has something concrete to test.

**Smaller facts.** The vendor's iOS binary has no callback for the glasses' voice button (the
Android one does), so P1 cannot assume a hardware trigger on iOS; wearing detection and a
voice-wakeup toggle are exposed.
