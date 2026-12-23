# Plan JU — Rokid RV101 glasses

**Status:** 🚧 Built on Rokid's CXR-L iPhone SDK and merged (PR 852, 2026-12-23, build 892), not yet run on the glasses.
**Owner decisions, 2026-12-23** (they replace the 2026-10-26 hold): Rokid is an ordinary glasses
choice in every glasses build, like HeyCyan, which has not been tried on hardware either; and
Rokid publishing CXR-L as public is taken as its permission to ship the SDK. Every glasses build
for a real iPhone contains the SDK unless it could not be fetched or `AVENKIN_ROKID=0` left it
out; then Rokid can be chosen but not connected. A Release device build of the app with the SDK
passed on 2026-12-23 (unsigned, at `c32199538`); nothing has been uploaded to TestFlight with it.

## Current implementation

The app uses Rokid’s CXR-L iOS SDK for text on the in-lens display and still photos.
A Rokid owner can connect through Hi Rokid without registering or connecting Meta glasses.
Voice uses the iOS Bluetooth headset route. The previous direct MFi, raw Caps and BLE
transport experiments have been retired. Historical packet notes remain for reference.

- [Build and integration](../rokid-rv101.md)
- [Hardware and release checklist](../rokid-hardware-validation.md)

## Why CXR-L and not MFi

| Route | Who draws the HUD | Needs from Rokid | Needs from Apple |
| --- | --- | --- | --- |
| A. Direct MFi session (removed) | the phone, over Rokid's private protocol | this app registered under Rokid's MFi product, and its own client identity accepted by the glasses | the accessory protocol in `Info.plist`, which App Review checks against that registration |
| **B. CXR-L SDK (built)** | the phone, as a Custom View through Hi Rokid | agreed app name and scopes, SDK licence | a URL scheme and a query scheme, no MFi |
| C. Agent on the glasses (design below) | an Avenkin agent | Agent Store review | a Bluetooth LE peripheral background mode |

Route A copied the channel Rokid's own App Store app, Hi Rokid, uses. That app being in the store
does not carry over: Apple allows the protocol only to apps the accessory maker has registered. The
hardware run of 2026-11-21 to 2026-11-23 (reported, not repeated on our glasses) found a second
block: the glasses answered only a client identity they already knew, in practice Rokid's own app's,
and we do not ship another app's identity. Text also drew only inside the scene the wearer opens
with "Hi Rokid". Route A would come back only if Rokid registered this app. Its code is in this
branch's history up to `0f3dac5a5`.

Route B depends on Hi Rokid being installed and signed in on the same phone. That is its main cost.

## Behaviour to keep

- **A display-only connection asks for the `media` scope.** Rokid's sample of the Hi Rokid side
  refuses an empty list, and the display has no scope of its own. The app uses nothing from it.
- **A dropped link waits.** The SDK reconnects by itself; ending the session would clear the
  approval. The 35 s limit covers the first connection only.
- **One photo owed at a time.** The SDK's photo reply carries no request id, so after a cancel, a
  timeout or a failure reported after it was asked for, the next photo is refused until the old
  one arrives, or for 35 s.
- **A photo owns the view.** HUD frames are refused meanwhile, and the HUD draws again afterwards,
  as it does after a pause or a reconnect.

- **The callback scheme is this app's own**: the bundle id in lower case plus `.rokid`. Rokid
  asks for a unique one; the SDK's default is shared by every app built from its sample.
- **Photos arrive as WebP** and are turned into JPEG at the session; anything else is refused.
- **The layout's root node has an id** (`root`); Rokid's schema refuses one without.

## Not checked on glasses

Nothing here has run on an RV101. It was written against Rokid's documentation (editions 1.0.4
and 1.1.2), the 1.1.1 SDK's interface and Rokid's 1.0.4 sample, with a stand-in for the glasses
in the unit tests. Approval in Hi Rokid, drawing on the lens, photos, pausing and reconnecting are
all unproven until someone with the glasses runs `docs/rokid-hardware-validation.md`. Another
developer's report (June 2026, older SDK and Hi Rokid) says approval could not return to the app
and the SDK's Bluetooth link never became usable; see `docs/rokid-rv101.md`.

**SDK version.** The build pins RGCxrClient 1.1.1 (moved from 1.0.4.2 on 2026-12-23), the newest
public release. Rokid's documentation names 1.1.1.1 for iPhone, from a private CocoaPods source. In 1.1 one session is one view; see
`docs/rokid-rv101.md`.

## Decisions still open

Rokid asks for no registration, key or review for CXR-L (read 2026-12-23,
`docs/rokid-rv101.md`), and the owner has taken its public SDK as permission to ship it
(2026-12-23). Still worth asking Rokid for: access to 1.1.1.1.

Neither RGCxrClient nor RGCoreKit ships a privacy manifest. RGCoreKit uses `UserDefaults`, which
the app's manifest already declares, and the credits screen lists the SDK and CocoaLumberjack.

Owed: a TestFlight upload with the SDK inside (Rokid's framework arrives unsigned and has no
privacy manifest, so Apple's checks on it are untried). Owed on an RV101: authorisation, interruption, view lifetime and photos. Defer native audio, live video and a
separate glasses agent until the core path is proven.

## Historical design notes

The following agent proposal is retained for future consideration. It is independent of
the CXR-L implementation and is outside the current PR.

### Route C — an AIUI agent on the glasses, the phone as a Bluetooth LE peripheral

**What AIUI is.** Rokid's platform for agents that run on the glasses in Rokid's own runtime
(QuickJS and Skia), written in JavaScript with WeChat-style WXML/WXSS markup and published through
the Hi Rokid Agent Store after Rokid's review. Its documentation names no iOS SDK, phone companion
API, MFi or app keys. LAN networking is marked unsupported. What it does offer is a Bluetooth LE
**central** API in the Web Bluetooth shape — `navigator.bluetooth.requestDevice`/`scanDevices`,
`device.gatt.connect()`, `getPrimaryService`/`getCharacteristic`, and
`characteristic.startNotifications()` — plus cards, lists, buttons, tables and a canvas to draw
with, and a desktop web simulator for debugging without the glasses.

**The shape.** The phone advertises one Avenkin GATT service (`CBPeripheralManager`). A small
Avenkin agent on the glasses scans for that service, connects, subscribes, and renders whatever HUD
payload the phone sends. The phone stays the brain — model, memory, tools, consent and voice loop
are unchanged; the agent is a display and a button panel, nothing more.

- **Phone → glasses: screens.** One notify characteristic carries the shared HUD payload (below),
  framed because a payload can exceed one notification: each frame carries a sequence number, the
  frame count and its index, and the agent reassembles by sequence and drops an incomplete one. The
  `renderKey` already in the payload lets the agent skip a screen it is already showing.
- **Glasses → phone: selections, by voice first.** AIUI documents no Bluetooth write (see below),
  so the design does not depend on one. Items are numbered on the glasses and chosen with the voice
  grammar ("one", "two") that `selectItem(index:)` already serves. If a write turns out to exist,
  a write characteristic carries `{renderKey, itemId}` for taps, and a `renderKey` that no longer
  matches the current screen is ignored, so a late tap cannot act on a screen that has changed.
- **Capabilities, assumed until the agent can say.** Without a write, the agent cannot tell the
  phone what it can draw, so the phone uses the RV101's documented values for a connected Rokid
  agent: a 480 px wide canvas 120–352 px tall, one green channel over black, numbered items. The
  agent refuses a payload version it does not understand rather than drawing a guess. With a write,
  the agent sends the capabilities record on connect instead.

**Constraints the design must meet.**

1. **The payload is private even if the link is not.** HUD screens can carry answers, notes and
   job details, and AIUI documents neither bonding nor a write, so the phone cannot rely on an
   encrypted link or check who subscribed. Instead every payload is encrypted end to end: at pairing
   the phone shows a one-time code that the wearer enters in the agent once, both ends derive a key
   from it, and the phone encrypts each payload (AES-GCM) for the agent to decrypt with Web Crypto,
   which AIUI provides. Any other device that subscribes gets ciphertext. The route stays off when
   HIPAA mode is on, as the Web App mirror does. How comfortable that one-time code is to enter on
   the glasses is checked in C2.
2. **Discovery happens in the foreground.** A backgrounded iOS peripheral moves its service UUID
   into Apple's overflow area, which a non-Apple central generally cannot see, so the first
   connection is made with the app open; an established connection continues in the background
   under the `bluetooth-peripheral` mode. That background mode is a new `Info.plist` entry and needs
   its App Review justification written at the same time.
3. **Off unless chosen.** The peripheral never advertises unless Rokid is the chosen display and the
   agent is paired, so a Meta wearer's phone never broadcasts an Avenkin service.
4. **The agent is ours and small.** Its source lives in this repository (a `glasses-agents/rokid/`
   folder), renders only the shared payload, makes no network calls of its own, and is reviewed
   against the same privacy rules as the app.
5. **The HUD shows only while the agent is open.** AIUI runs an agent only while one of its pages
   or widgets is open; background running is reserved and unsupported. So Route C is a HUD the
   wearer opens, not one that wakes itself — unlike Meta's native display. Whether a widget can stay
   on the glasses and keep the connection is the first thing C2 checks; until then the phone treats
   a dropped subscription as the agent closing, and goes back to speaking its answers.

### What Rokid's AIUI documentation says (checked 2026-10-26)

| Question | Answer in the docs |
| --- | --- |
| Can the agent read the phone's screens? | **Yes.** Bluetooth LE client in the Web Bluetooth shape: `requestDevice`/`scanDevices` filtered by service UUID, `gatt.connect()`, `getPrimaryService`, `getCharacteristic`, `startNotifications()` and `characteristicvaluechanged`. Scanning and first connection need the page to be open and the wearer able to interact. |
| Can it write back? | **Not documented.** The API page and reference show no `writeValue`, `writeValueWithResponse`, `writeValueWithoutResponse` or `readValue`. Treated as unavailable. |
| Bonding or encryption? | **Not documented.** Hence constraint 1. |
| Message size (MTU)? | **Not documented.** The frame codec does not assume one. |
| Does it run in the background? | **No.** Agent Workers run with the `instant` or `foreground` lifetime, `foreground` only "while the current agent has an open Page or Widget"; the `background` lifetime is "reserved and is not supported in the current release". Workers cannot draw, and the only trigger is `open`. Hence constraint 5. |
| What happens when the page is hidden? | **Not documented.** `onHide` fires when a page is "moved to the background"; nothing says whether timers or connections survive. |
| The screen? | A 480 px wide canvas, 120–352 px tall, scrolling past that; one green channel (`#40ff5e`) over black, black being see-through; type from 11 to 24 px; errors stay green. Applies to Rokid Glasses 1 and 2. |
| Installing without the store? | **Yes, for development:** `npm install -g @yodaos-pkg/aix-cli` (Node 20+ and ADB), then `aix install` and `aix launch-page` with debugging allowed on the glasses. Whether that install persists, or can be shared with a few wearers, is not documented. |
| The Agent Store? | Review is about minimum necessary permissions, a description that matches the code, and an agent that starts, responds and returns normally; 3–5 preview files with at least one image and one video. The page mentions only users in mainland China; availability elsewhere, account type, fees and the developer agreement are not stated. |

## The shared on-glasses HUD format

Two kinds of display backend exist or are planned:

- **Driven** — the phone draws through a vendor protocol: Meta's native display SDK, EVEN G2 over
  Bluetooth, Rokid Route A or B. Each needs its own renderer and transport, and keeps it.
- **Hosted** — software on the glasses draws, and the phone only sends a description of the screen:
  Meta's Web App surface (Plan [BP](BP-web-hud-mirror.md), shipped as a mirror) and Rokid Route C.

Hosted renderers should share **one wire format** rather than each inventing one, so the next pair
of glasses with an app platform gets a renderer and a transport and nothing else.

**The format is `WebHUDPayload`, promoted.** It already exists as BP's `Codable` wire form of a
`HUDScreen` — `title`, `lines` (`text`, `icon`, `emphasis`), `items` (`id`, `label`, `style`) and
`renderKey` — with stable wire names. Promoting it means:

- a top-level `version`, so a renderer can refuse a payload newer than it understands instead of
  guessing;
- renaming it for what it is (for example `GlassesHUDPayload`) with BP's HTML renderer as its first
  consumer and the Rokid agent as its second;
- golden JSON fixtures in the repo that both the Swift tests and the agent's own tests read, so the
  two ends cannot drift;
- the selection record (`renderKey`, `itemId`) and the capabilities record defined beside it, so
  every hosted renderer answers the same way.

**One hosted backend, many transports.** Today BP's mirror is deliberately *not* a
`GlassesDisplayBackend`: it copies whatever the real backend shows. With two hosted renderers, a
single hosted backend makes sense — a `GlassesDisplayBackend` that turns screens into the shared
payload and hands them to a transport: BP's existing HTTP server for Meta's Web App, a Bluetooth LE
peripheral for Rokid. Selections coming back make hosted screens interactive, which a mirror is not.
BP's mirror mode stays available; reversing its "not a backend" decision is listed below for the
owner.

## Route C phases (not scheduled)

- **C0 — shared payload, headless.** Version the payload, add the selection and capabilities
  records, the frame codec (split, reassemble, drop incomplete, ignore stale `renderKey`), and the
  golden fixtures. Pure and testable without hardware, like every other Phase 0 here.
- **C1 — phone peripheral, dark.** The `CBPeripheralManager` transport behind a Developer switch,
  off by default, with the hosted backend over it; the background mode and its review note.
- **C2 — the agent.** The AIUI agent in `glasses-agents/rokid/`, rendering the fixtures in Rokid's
  desktop simulator first — the hardware-free loop — then on the glasses.
- **C3 — on the glasses and in the store.** Pairing, background reconnect, battery and legibility
  on a real RV101; then Agent Store submission. Rokid joins onboarding when C3 passes.

**To confirm before C1** (the docs leave these open — ask Rokid or test with the CLI install):
whether the Bluetooth API can write after all; whether it bonds; whether a widget can stay open and
hold the connection; whether a connection survives `onHide`; the notification size; whether the
Agent Store reaches wearers outside mainland China, and under what agreement.
