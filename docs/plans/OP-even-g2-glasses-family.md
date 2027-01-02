# Plan OP — Even G2 Glasses (a glasses choice for consumer pairs, connected from this app)

**Status:** 🚧 P0 and P1 built 2026-12-24, in one PR: Even G2 is a choice under "Which glasses", with
pairing, Glasses check, What to try, the session card's pill and the report section. Checked against the
vendor's example frames in unit tests only. **Not run on glasses by us**, and no Release build was made
before the PR. Decision 1 is answered (no account); decisions 2–7 were built as recommended and can
still be reversed. P2–P4 not started. The 89 new strings are in the catalog in all 15 languages
(2026-12-24), not yet read by native speakers. Owed: a first pass on a real pair
([checklist](../even-g2-hardware-validation.md)). **Link made more tolerant 2026-12-25** (unanswered
commands, a page the glasses closed, clearing the lens, a bounded reconnect; see "The link, made more
tolerant" below): unit tests only, still not run on glasses. **Since 2027-01-02** it also reconnects with the
phone locked, and both temples' links are kept in use ("With the phone locked" below): the same.
**Owner decision, 2026-12-24:** consumer pairs only. The vendor's enterprise programme (a signed
licence for each serial number) is not pursued.
**Track:** Glasses. Every glasses build, the App Store version included; the phone-only build has none of it.
**Comes from:** [Plan AH](even-display-backend.md), which built the display seam, the frame codec, the
text renderer and a Bluetooth transport that ships dark, and [Plan OC](OC-glasses-family-choice.md),
which made "which glasses do you have" one answer.
**Related:** [Plan DS](DS-even-g2-link-hardening.md) (link hardening, folded in below),
[Plan IG](IG-heycyan-glasses-backend.md) (the other family this app connects over Bluetooth itself),
[Plan JU](JU-rokid-rv101-backend.md).

## Outcome

A TestFlight tester who owns a consumer Even G2 picks "Even G2 glasses" in the glasses settings or in
onboarding, closes the vendor's app, pairs from this app (both temples found and matched by their
serial number), sees a test card in the lens, and taps a temple to show input arrives. After that the
in-lens display works as it does on any display glasses: answers, the teleprompter, task cards and the
launcher. A support report carries an Even section that tells us what happened. That is the stage
HeyCyan and Rokid are at: an ordinary choice, code that should connect, nothing run by us on a pair.

The G2 has no camera and no speaker. Photos and video use the iPhone's camera, and the wearer talks
and listens through the phone or earbuds until P3.

## Why this is possible now

Plan AH's transport was waiting on capture logs for a "seven-packet handshake". It no longer needs
them. Read on 2026-12-24:

1. **The vendor publishes the wire format under Apache-2.0**, as source and as a contract with example
   frames (Plan AH's 2026-12-13 amendment found it). It covers the frame header and checksum, the
   sign-in command, time sync, the display commands (create a page of text, list and image containers,
   update text, rebuild, shut down, a heartbeat every five seconds), the input events (click, double
   click, scroll), and the microphone (switch it on, LC3 audio decoded to 16 kHz PCM).
2. **Sign-in carries no key.** It is one command on the device-settings service that says the phone is
   an iPhone. The glasses acknowledge it, then separately push "signed in". Both temples must do so.
3. **The enterprise programme is that same layer behind a licence check on a separate Bluetooth
   service.** The vendor's architecture note names the older service (`…5450`, write `…5401`, notify
   `…5402`) and says its SDK never falls back to it. Consumer pairs expose that older service.
4. **Others already drive consumer pairs this way.** An open-source glasses app on the App Store, under
   a permissive licence, lists the G2 as officially supported and sends these commands over the older
   service. Two small permissively licensed samples do the same from a microcontroller and from a PC,
   with no phone and no vendor app, and show text in the lens.

What that corrects in our tree:

| Ours today | What it should be |
|---|---|
| Display frames written to `…6402` | `…6402` carries microphone audio. Display commands go to `…5401`, replies and events arrive on `…5402`. |
| `renderServiceId = 0x0001`, a placeholder | The display is the vendor's "Even Hub" service, id `0xE0`, with protobuf payloads. |
| Header bytes 7–8 read as a two-byte service id | Byte 7 is the service id. Byte 8 is a flags byte (`0x20` on display requests, `0x01` on pushes from the glasses, in the vendor's example frames). |
| Sign-in stubbed | The published command, on both temples, waiting for the acknowledgement and the push. |
| Left and right tagged by hand in Settings | Matched by the serial number in the advertised name. |

`EvenPacket`'s header length, fragmentation and CRC-16 are right as written, and `EvenScreenRenderer`'s
lines are what a text container takes.

## How others have done it, and the rules that follow

This section records what was read. It is not a legal opinion.

**What the vendor offers consumer pairs.** A web plugin hosted inside the vendor's own phone app. Its
documentation says a plugin has no direct Bluetooth access, cannot count on running once the vendor's
app is in the background on an iPhone, and reaches only listed https origins. An always-on assistant
in another app cannot be built on that, so it is not this plan.

**What the vendor's terms say** (read 2026-12-24):

- The app terms (16 November 2026) and the website terms forbid anyone who accepted them from reverse
  engineering or decompiling the vendor's software.
- The developer platform terms (24 March 2026), section 5.1, bar a registered developer from
  integrating with the vendor's devices except as those terms or a separate agreement allow.
- The enterprise SDK terms (8 December 2026), section 6, say the source, examples and protocol
  specification released under Apache-2.0 are governed by that licence, that nothing in the vendor's
  terms restricts those rights, and that using them is not acceptance of the terms.

**The rules for this plan:**

1. **Written from the vendor's Apache-2.0 material.** Our own Swift, checked against the vendor's
   example frames. Where a fixture is copied from that material, the licence notice sits in that file.
2. **Nothing from the vendor's app or firmware.** No decompiling, no captures of the vendor's app
   talking to the glasses, by us or handed to us.
3. **Nothing copied from projects without a licence, or under a copyleft licence.** The best-known
   community description of the G2 protocol has no licence at all; its captures and definitions stay
   out of the tree.
4. **Two facts come from permissively licensed projects, as facts and in our own code** (decision 2):
   that the older service accepts these commands, and the one "role" command sent to the right temple
   before a page is created. Neither is in the vendor's material.
   **Owner, 2026-12-25:** how pairs in use are reported to behave may also shape rules of tolerance
   (what a refusal or a silence is taken to mean, how often a page is taken down), as long as no
   command, field or identifier is taken with it. The protocol document labels each such rule.
5. **The enterprise side is never touched.** No licence file, no signing key, no enterprise service.
   A guard test fails on the enterprise service's identifiers anywhere in the app.
6. **No developer account is opened with the vendor for this work** (decision 1).
7. **The glasses are named, nothing more.** No vendor logo or artwork.

**What stays at risk.** The vendor does not support this route and can close it in a firmware update.
A wearer's own agreement with the vendor is theirs. Before this family goes in any store build, take
advice.

## Decisions owed

**Where they stand (2026-12-24).** Decision 1 is answered by the owner: no one at Avenkin has such an
account, and none is opened. The owner then said to merge this plan and build; decisions 2–7 were not
answered one by one, so P0 and P1 take the recommended answer to each.

1. **Has anyone at Avenkin accepted the vendor's developer platform terms** (an Even Hub developer
   account)? If so, section 5.1 applies to us and this plan stops for advice. If not, none is opened.
   *Must be answered before P0.*
2. **Take the two facts in rule 4 from permissively licensed projects.** Recommended: yes. Without
   them the first pair to try it is also the first test of whether the consumer service answers.
3. **Leave the glasses' own wake word alone.** [Plan DS](DS-even-g2-link-hardening.md) decision 2
   switched it off at connect. The command for that is on a service the vendor's published material
   leaves out, so it would rest on rule 4 alone. Recommended: leave it, tell the wearer on the pairing
   screen to switch it off in the vendor's app, and ask in the try list whether both assistants answer.
4. **Voice through the phone or earbuds first; the glasses' microphones in P3.** Recommended. P3 needs
   an LC3 decoder, for which an Apache-2.0 library exists.
5. **Connected means both temples signed in.** One temple alone is shown as "One side connected" and
   draws nothing. Plan AH's single-lens mode goes. Recommended: the vendor's own rule, and Plan DS P0.
6. **The name in the choice: "Even G2 glasses".** Recommended.
7. **Keep the display-only pairing.** Someone with Meta glasses for the camera and a G2 for the lens
   chooses Even under Display Backend without changing their glasses family, as Rokid's display allows.
   Recommended: keep, on the same session.

## Design

**The family.** `GlassesFamily.even`, stored as `CameraBackendChoice.evenG2`. Its descriptor: no camera
(photos use the iPhone's, as voice-only glasses do), a lens on every model, connected over Bluetooth
from this app when the wearer presses Connect and only while the app is open, no Meta SDK, never
reconnects by itself, not tested by us. Setup steps: close their own app, scan and connect, and a new
`testLensCard` in place of the test photo. Choosing the family makes Even the default display, as
choosing Rokid does. Every Meta gate already reads the descriptor, so Meta stays quiet with no new
code.

**One session.** `EvenSession` owns the link, as `RokidSession` and `HeyCyanGlassesSession` do. The
display backend, the pairing flow and the status all read it; none of them touches Bluetooth.

**Pure cores, each with tests:**

- `EvenPacket`: the flags byte, and the vendor's example frames as a second source beside the
  published CRC vectors.
- `EvenWire`: a small protobuf writer and reader (varints and length-delimited fields).
- `EvenSignIn`, `EvenTimeSync`: build the request, classify a reply as accepted, signed in or neither.
- `EvenHubCommands`, `EvenHubEvents`: create a page with one text container, update its text, rebuild,
  shut down, heartbeat; decode click, double click and scroll. Long text is split to fit the
  negotiated write length.
- `EvenDiscovery`: an advertised name into a serial and a side; two names into a pair.
- `EvenSessionMachine`: events in, effects out. Per temple: connect, find the service, subscribe, sign
  in. Then for the pair: role, time sync, page, heartbeat. Each attempt has a generation, so a late
  callback cannot move a newer attempt. Replies are reassembled per side (Plan DS decision 3). Each
  temple is kept alive separately (Plan DS decision 1). One attempt per press, no loop.
- `EvenPairingFlow`: the pairing screen's state machine, like `HeyCyanPairingFlow`.
- `EvenLinkReading` and its pill and row in `GlassesFamilyStatus`.
- `EvenReport`, `EvenTryList`.

**The edge.** `EvenBLETransport` rewritten on the older service: scan by name, connect both temples,
subscribe, write, report the negotiated length. Acknowledgements resolve on the Bluetooth queue, not
the main actor (Plan DS decision 4). Foreground only, as Plan AH decided: no background mode, no state
restoration.

**Screens.** The choice in Devices & Privacy › Glasses and in onboarding gains the family. Its section
has the status row (Not set up, Connecting…, Connected, One side connected, Not connected), Pair
glasses, Glasses check with the frame log behind a disclosure, and What to try. The session card's
pill connects on a tap while the glasses are away. `EvenDisplaySettingsView` loses the hand-tagging and
its footer about early support, which says how finished the feature is and not what it does.

**The report.** An Even section when the family is chosen: each temple's phase and how its sign-in
ended, the negotiated write length, the last connect's outcome, the last display commands with their
replies, and the last 80 frame-log lines. Hex only, text contents withheld, serial numbers and anything
shaped like a Bluetooth address withheld. In memory only.

**Nothing new sends anything home.** No SDK is linked, so the privacy manifest and the telemetry
guards are unchanged.

**Two documents.** `docs/even-g2-protocol.md` (what we send, and for each fact where it is published)
and `docs/even-g2-hardware-validation.md` (the tester's checklist, in the shape of the HeyCyan one).

## Phases

**P0 — the core (headless).** ✅ Built 2026-12-24. The codecs against the vendor's frames, the session machine, discovery,
the family and its descriptor, the pairing flow, the status, the report and the try list. The guard
test for rule 5.

**P1 — the edge and the screens.** ✅ Built 2026-12-24, not run on glasses. The transport, the session, the pairing screen, the glasses
section, the pill, the display backend moved onto the session, the two documents, the screens added to
the nightly accessibility audit. P0 and P1 are one PR, and together they are the stage this plan is
for.

**P2 — temple input.** Click selects, scroll moves, double click goes back, through the display
backend's existing `onItemSelected`. This closes Plan AH's Phase 2.

**P3 — the glasses' microphones.** LC3 audio from `…6402` into the app's microphone seam, with the
privacy copy and the manifest in the same PR.

**P4 — fidelity.** Measured text fit (Plan DS P4) and image containers for cards. (Keeping the link in the
background was built on 2027-01-02.)

## As built (P0 and P1, 2026-12-24)

What differs from the design above, and what the code assumes without a source:

- **Bluetooth callbacks are handled on the main queue**, in order, as the HeyCyan transport does. The
  design asked for acknowledgements to be resolved on the Bluetooth queue (Plan DS P3); that is not
  built. If a busy main thread makes commands time out on hardware, this is the first thing to change.
- **The role, the clock and every display command go to the right temple only**, as the vendor's
  source sends them. Sign-in goes to both. Whether the glasses then draw in both lenses is *assumed*;
  the checklist's step 3 tests it.
- **A page is kept up by a heartbeat every 5 s** (published). That the glasses close a page left
  without one is *assumed*, as is how long they wait.
- **The role command has no published example frame.** It is built from rule 4's fact alone and no
  test can check it against the vendor's material.
- **The display connects the remembered pair by itself once per app run**, with the app open, when
  Even is the display in use. After a loss the app tries again a few times (below); after a disconnect,
  only a press connects.
- **A clock command that is refused or never answered carries on.** The report's command list says which.
- **Subscribing for the first time waits 30 s** (our number, for iOS's pairing question); connecting
  waits 15 s and every command 3 s (the vendor's).
- **A pair tagged by hand in the old display screen** still counts as remembered, but its left and
  right may be swapped. Pairing again fixes it.
- **Forget glasses asks for no confirmation.**
- **Two lens settings screens now open on the display in use** rather than on Meta's, which also
  changes them for a Rokid wearer who never chose a display by hand.
- The protocol document labels each fact *published by the vendor*, *taken from elsewhere*, *our
  choice* or *assumed*.

### The link, made more tolerant (2026-12-25)

Field reports from pairs in use describe behaviour the first version would have dropped or stalled on.
These are rules over the commands and events the code already had. No command, field or identifier was
added, and none of it has run on glasses. The numbers are our choice.

- **One command with no answer no longer ends the link.** The clock: recorded, and set-up carries on.
  The role and creating a page: sent once more, and a second silence ends the link. Taking a page down:
  sent once more, and after a second silence the page counts as down and the link stays. A text:
  sent once more with the latest text, then the page is taken to be gone. The heartbeat: the third
  silence in a row ends the link, and any answer starts the count again. Every silence is in the report's
  command list.
- **A page can be gone while the link is fine.** A refused text, or one unanswered twice, now means the
  glasses closed the page, and it is created again with the wanted text: at most once in 1.5 s, and
  twice for one text before it is given up. An exit that names no page counts as ours, unless a page went less than
  1.5 s before. After an exit the page stays closed until there is something new, since the wearer may
  have closed it.
- **Clearing the lens sends a space and keeps the page** and its heartbeat. The page comes down after a
  minute blank, or when the display is shut down. The next page waits at least 0.3 s after that. No
  empty text or empty row between two others is sent; each is a space.
- **A lost link is tried again** after 2, 5, 15, 30 and 60 s, then waits for a press (`EvenReconnect`).
  Only while Even is the display in use and Bluetooth is on. Never after Disconnect or
  Forget, after a refused sign-in, after an answer that trying again won't change (no such service,
  subscribing refused, the role refused), or for a pair that has never connected, which the pairing
  screen handles. Coming back to the app, or Bluetooth coming back, makes one try at once.
- **The same gesture from both temples within 0.1 s is one gesture.**
- **The report counts temples another app holds**, which the scan can't see, and the app's own
  reconnects apart from presses.
- **With the phone locked too (2027-01-02).** See below; until then nothing was tried in the background.
- **Packet size is unchanged:** it already followed the vendor's published rule.

Still assumed: that the glasses draw in both lenses from the right temple's commands, that they close a
page whose heartbeat stops, and that a refused text means the page is gone. Not known: whether the
glasses' own screens can be reached while our blank page is up. Acknowledgements are still handled on
the main queue.

### With the phone locked (2027-01-02)

The link was written as foreground only, in the belief that the app had no Bluetooth background mode. Every
glasses build declares `bluetooth-central`, and the ring already relies on it. So, unit tests only, not run on
glasses:

- **A lost link is tried again whether or not the app is on screen**, by the same five tries. The first text
  may connect the remembered pair from the background too. HeyCyan and EYEVUE follow the same rule.
- **Each temple is sent a heartbeat every 10 s** once the pair is ready, the right one only while it has no page
  ([Plan DS](DS-even-g2-link-hardening.md) decision 1). iOS is reported to close a background link that has
  carried nothing for about 50 s, and before this the left temple was sent nothing after sign-in. Nothing waits
  for the answer. The command is the vendor's own; sending it to the left temple, or with no page up, is not in
  the vendor's material (owner's go-ahead, 2027-01-02, beside rule 4).
- **Limits.** The timers run only while iOS keeps the app running, which it does while the app listens or
  plays audio. Asleep, the app hears of the loss and may get one try in. After the five tries the link waits for
  a press or for the app to be opened. A link doesn't outlive the app: there is no state restoration.

**Not taken: the panel's brightness, the dashboard and the glasses' own wake word.** Looked for on 2027-01-02
in what the vendor publishes: its SDK leaves the dashboard out by name, and commands for the other two do not
appear. Under rules 1 and 2 none of the three is sent. Two published things come close and are free to use: a
text container's own brightness (below) and a menu on the page (up to 10 items), which is not built.

### Text brightness (2027-01-02)

A slider with five steps, beside the connection on both screens that show it, sets how bright the text is: the
vendor's published `textColor`. It starts at the brightest, which is the glasses' own standard, and nothing is sent
about it until it is changed. A change shows at once on what is up. Glasses that refuse it still get the text, and
the report says so. Unit tests only, not run on glasses; whether the lowest step can be read is for a tester.

## What a tester's first pass must show

In order, each one in the checklist: both temples are found and matched; each signs in; the test card
draws in both lenses; a temple tap arrives; an answer pages; the link survives five minutes in the
foreground and five with the phone locked; the vendor's app reconnects normally afterwards; and whether the glasses' own wake word
answers alongside ours.

## Not in this plan

- The enterprise programme, and anything that needs a licence file.
- A plugin inside the vendor's app.
- The vendor's ring, firmware updates, notifications drawn by the glasses, their dashboard and widgets.
- The older G1, which speaks a different protocol.
- Any store build.
