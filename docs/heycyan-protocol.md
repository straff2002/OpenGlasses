# HeyCyan-compatible glasses: wire protocol reference (iOS, CoreBluetooth)

Status: reference for an implementation that drives the glasses without linking the vendor's iOS SDK.
Written 2026-12-13; request payloads and reply layouts added the same day; a second field report
(hardware-measured by another client) is §10. Nothing here has been run against our own hardware.

## Provenance and confidence

The observations come from a working third-party client's behaviour on iPhone and Android (its open code,
its logs quoted in comments, and its use of the vendor's iOS SDK), from the vendor's public SDK headers, and
from UUID and symbol strings in the vendor binaries. None of it has been reproduced on our hardware. Items
marked **field report** come from other owners and are not reproduced by us either; where they agree or
disagree with the source material, that is said in place.

Request and reply layouts marked **SDK** were read from the constants of the vendor's Android SDK, build of
2025-07-23 (the same protocol family): the code that builds every request on the serial channel and the code
that parses each reply. They show what that SDK sends and how it reads the answer, not what any firmware
does; newer firmware may differ (the authorisation gate in §2.3 is one known difference). Facts marked
**SDK (iOS)** come from the vendor's iOS SDK binary shipped beside it (built with a late-2024 toolchain),
which sends the same opcodes (§4.1), so the Android payloads are taken to apply on iOS with reasonable
confidence. Nothing in either has been run against hardware by us.

Confidence labels used below:

- **Wire** — exact bytes are known (request and, where stated, reply) from open code, logs or a trace.
- **SDK** — exact bytes read from the Android SDK's constants (see above). Treat as Wire for the request; for
  a reply it is the layout the SDK expects, which the firmware may not honour.
- **SDK (iOS)** — read from the iOS SDK binary; opcode-level only.
- **Opcode only** — the command byte is known (from the vendor header's operation enum or a trace) but not
  the payload.
- **SDK call only** — the behaviour is known only as a method on the vendor's iOS SDK; wire form unknown.
- **Inferred** — follows from two or more facts but was never seen on the wire.

No hotspot passwords, device addresses, serials or keys appear in this document, even where the sources
contain them.

---

## 1. Discovery and identification

### 1.1 GATT services

| Service | Characteristics | Role | Confidence |
|---|---|---|---|
| `DE5BF728-D711-4E47-AF26-65E3012A5DC7` | `DE5BF72A-…` write (write-without-response), `DE5BF729-…` notify | The "serial" / large-data channel. Every command in this document uses it. | Wire (open code writes and reads it) |
| `6E40FFF0-B5A3-F393-E0A9-E50E24DCCA9E` | `6E400002-…` write, `6E400003-…` notify | An older Nordic-UART-style command channel inherited from the vendor's wristband SDK. Present in both vendor SDKs. Not used by any open code for glasses. | UUIDs from vendor binaries; use unknown |
| `180A` Device Information | `2A26` firmware revision, `2A27` hardware revision, `2A28` software revision | Standard. The working client reads `2A26` first to tell sub-families apart (§1.3). | Wire (standard) |

Other UUID strings in the vendor's iOS binary: `7905FFF0-B5CE-4E99-A40F-4B1E122D00D0` and the 16-bit `FEE7`.
The vendor SDK exports two scan-service UUID constants that its demo passes to
`retrieveConnectedPeripherals(withServices:)` and that the working client uses to recognise the family in a
scan. Their values are compiled into the binary and are not readable from the headers; they are most likely
two of the UUIDs above, but which two is **unknown**. Do not filter a scan on service UUID alone until this is
checked on hardware: the vendor demo itself scans with no service filter.

**Field report** (A02S_V1.0, BLE firmware `A02S_1.00.37_261016`): the full GATT table was

| Service | Characteristics (properties) |
|---|---|
| `AE30` | `AE01` write-no-resp, `AE02` notify, `AE03` write-no-resp, `AE04` notify, `AE05` indicate, `AE10` read/write |
| `3802` | `4A02` read/write/notify |
| `AE3A` | `AE3B` write-no-resp, `AE3C` notify |
| `6E40FFF0` | `6E400002` write/write-no-resp, `6E400003` notify |
| `DE5BF728` | `DE5BF72A` write-no-resp, `DE5BF729` notify |
| `180A` | (standard) |
| `FEE1` | (not listed) |

This agrees with the source on `DE5BF728` and `6E40FFF0`. The source notes that the `AE00`-range service
belongs to the Bluetooth chip vendor's own protocol and is shared with an unrelated glasses family, so it
identifies neither. The source binary has `FEE7`; the report has `FEE1` — not reconciled.

### 1.2 Advertised names

Names the working client treats as this family (a hint only, never proof):

- containing `heycyan` or `cyan` (case-insensitive);
- starting `O_` or `Q_`;
- `M02_xxxx`, `M02S_xxxx`, `A02S_xxxx` (model, underscore, four hex digits), and `CY 01_xxxx` style names
  (`CY` + space + two digits + underscore);
- a long list of white-label prefixes taken from the vendor apps' own scan lists (2026-12-02), for example
  `M01`–`M23A`, `W610`/`W610T`/`W6xxT`, `BV100`–`BV500`, `AM01`, `YJ02`, `G02`/`G03`, `Q01`/`Q02`, `QC0`.
  The list changes as models launch; treat a match as a suggestion to try the protocol.

The trailing four hex digits of `NAME_xxxx` are, on the vendor's convention, the last four of the BLE
address. iOS never exposes that address, so the suffix cannot be checked on iPhone.

### 1.3 Telling this family apart

Order the working client uses, cheapest and surest first:

1. **GATT after connecting**: `DE5BF728` present means this protocol. (`AE00`-range alone means nothing.)
2. **Firmware string** (Device Information `2A26`, else the `0x43` reply in §4.4) to split two sub-families
   that share firmware SDK and GATT table:
   - ordinary units, whose Wi-Fi transfer uses the 3-byte transfer command and `media.config` (§5);
   - "AQC" units, whose firmware string starts `AQC` (for example `AQC14M08_…`, `AQC01G2PRO_…`,
     `AQC01W610…`). They need the 4-byte hotspot command and serve a JSON file list instead (§5.6). Field
     logs (2026-11-30) showed AQC units passing a services-only check as ordinary units, so the firmware
     check is needed.
3. **Name** only as a last resort.

Earbuds and headsets: the working client classes a device as generic audio only by name (`airpods`,
`headset`, `headphones`, `earbuds`, `buds`), and only after every glasses rule has failed. There is no
positive earbud marker in the protocol. The practical rule: no `DE5BF728` service after discovery means it is
not this family, whatever its name.

**Field report**: a DPVR G5 is not this family (different chipset and protocol) despite similar marketing.
**Contradiction**: the vendor scan-list prefixes the source carries include `DPVR`. A name match is therefore
not enough; require the GATT service.

---

## 2. Connection and readiness

### 2.1 What the open code does

1. `connectPeripheral` with no special options. (The vendor's demo also sets
   `CBConnectPeripheralOptionNotifyOnDisconnectionKey`, `CBConnectPeripheralOptionEnableTransportBridgingKey`
   and, for non-ring devices, `CBConnectPeripheralOptionRequiresANCS`. Whether the glasses need any of these
   is unknown.)
2. Hand the peripheral to the vendor SDK (`addPeripheral:finished:`). The SDK becomes the peripheral's
   delegate, discovers services and characteristics, enables notifications and calls back with success.
   The working client then wraps the SDK's `didUpdateValueFor` implementation to see every notify first.
3. Once attached, in this order and each awaited with an 8 s timeout:
   time sync → battery → version → media counts → wearing-detection state → video and audio recording limits
   → voice wake-up **on** (the client enables the onboard wake word on every connection).

Write type: `.withoutResponse` when the characteristic offers it (it does on `DE5BF72A`), else
`.withResponse`. MTU: the client never negotiates one; iOS negotiates. The `0x43` request is sized to fit a
23-byte ATT MTU (20-byte writes). Replies longer than the notify size arrive split (§3.3), and the firmware
splits the `0x43` reply into 20-byte notifies.

**What this app does with the link (our choices, not wire facts; unit tests only, not run on glasses):**

- A connect is given up 15 s after it was asked for, whatever holds it up: Bluetooth itself, the connect,
  discovery or the subscription. A device without the serial service is let go at once.
- A lost link is tried again after 2, 5, 15, 30 and 60 s, then waits for a press. Only while these are the
  chosen glasses and Bluetooth is on, and only for glasses that have connected before. With the phone locked
  too, for as long as iOS keeps the app running. Never after Disconnect or Forget. Coming back to the app, or Bluetooth coming back, makes one try at once.
- A new link to the same glasses waits for the old one to finish closing, so a late goodbye can't end it.
- "Ready" means the opening requests were sent, not that they were answered. The support report says how many
  were.
- A scan also asks iOS for glasses it already holds a link to, by the serial service, since a pair held by
  another app may not advertise.

### 2.2 What the vendor SDK may do on attach that the open code does not show

This is the biggest risk for an implementation that does not link the SDK.

- The SDK's attach completes only after it posts an internal "retrieve finished" event; its header says all
  operations must wait for that event. What it writes, if anything, between service discovery and that event
  is **not visible**. No open code shows a handshake, bind or key exchange on iOS.
- The iOS SDK's command classes include a device-status setup command (operation `0x40`, which carries the time
  and a language type), and the SDK sends it when the app calls the time-sync method. The open code always
  calls time sync first after attach, so even with no hidden step the first command on the wire is `0x40`.
- The SDK's symbols show no authentication, binding or key code (searched for auth/bind/token/secret/key).
  **SDK (iOS)**: a closer read of the binary confirms it: its command set sends only the opcodes in §4.1,
  none of them `0x71` or `0x72`, and it contains no authorisation, binding, signing or cryptographic routine.
- **SDK** (Android): the only set-up its glasses code does before the first command is to enable
  notifications on `DE5BF729` and register a standing listener for `0x73` device events. Its request builder
  has no handshake, bind, key or `0x71`/`0x72` command. It writes on `DE5BF72A` with write-without-response.
  It sends nothing on its own after attach: time sync, battery and version are each sent when the app asks.
  The Android SDK's queue holds a 200 ms pause with the battery (`0x42`) and version (`0x43`) requests and
  none with the others; whether the pause comes before or after the write was not checked.
- What the SDK needs first is therefore only the notify subscription. The order time sync → battery →
  version is the client's choice, not an SDK requirement; keep it, because the field report in §4.6 ties
  correctly dated media to an early time sync.
- The SDK has a `debug` switch, and its strings include `Phone >>>> Band:` and `Band >>>> Phone:` log
  formats. On hardware, linking the SDK once in a test build with `debug` on is the cheapest way to capture
  the exact attach sequence and the wire form of every SDK-only call below.

The Android side of the same client carries settings for an "offline native symmetric handshake and local
bind" and for a "server-signed ticket" that unlocks the glasses' "command gate" through the vendor's signing
server, plus a per-device cached ticket. The code behind those settings is not in the material. The client's
device-info probe also notes that `0x43` is answered "before authentication and binding, also on locked
units". Together these say that some units refuse commands until authorised. The field report below
describes that gate.

### 2.3 The authorisation gate (field report)

Reported on BLE firmware `A02S_1.00.37_261016`, hardware `A02S_V1.0`, vendor "model 9" (sold as YJ02):

- Until the vendor's own app has authorised the glasses, **every `0x41` control command is answered with a
  one-byte payload `03`** about 60–80 ms later (frame `bc 41 01 00 <crc> 03`).
- A trace of the vendor app on the same link showed, on the notify characteristic, in order:

  | Step | Opcode | Reply |
  |---|---|---|
  | 1 | `0x41` (control) | `03` — locked |
  | 2 | `0x40` (time sync) | not given |
  | 3 | `0x72` (authorisation) | `02 01` — accepted |
  | 4 | `0x42` (battery) | not given |
  | 5 | `0x43` (version) | §4.4 layout |
  | 6 | `0x47` (device config / capability) | 16-byte payload `01 09 01 00 00 00 00 00 d0 00 …`; capability byte `0xD0` at payload offset 8 (not 14) |
  | 7 | `0x71` (bind status) | in "mode 3", status byte `03` |

  After that, `0x41` answered `02 01 06 ff ff` and the `0x73` photo-ready event and `0xFD` block transfers
  worked.
- The `0x72` exchange is reported to be a public/private-key check involving the vendor's side. A third
  party cannot perform it. The gate closes again when the glasses restart.
- On that firmware the serial write characteristic silently ignores any packet that does not start `0xBC`.

Cross-check with the source material:

- `0x40`, `0x42`, `0x43`, `0x47` match the vendor header's operation enum (setup device status, battery,
  version, device config). `0x71` and `0x72` appear nowhere in the headers, the binary's strings or the open
  code.
- **SDK** and **SDK (iOS)**: neither vendor SDK build (Android 2025-07-23; iOS late-2024 toolchain) has a
  command that sends `0x71` or `0x72`, and the iOS build has no authorisation, binding, signing or
  cryptographic routine at all. The vendor's own developer SDK of that vintage therefore cannot open a gated
  unit either: linking it would not help. The gate was added to firmware, and to the vendor's own app, after
  these SDK builds.
- **SDK (iOS)**: its `0x73` device-report handler does branch on report types `0x71` and `0x72` (beside
  `0x01`, `0x02`, `0x04`, `0x05`, `0x07`). What those two branches do is **not determined**; they are on the
  receive side only. Whether the glasses send `0x73` reports of those types, and what they carry, is unknown.
- **SDK**: the Android parser for `0x41` drops any reply frame shorter than 8 bytes (§4.2.2), so it would
  not read the one-byte locked reply `03` (a 7-byte frame); the app gets a result with no fields filled in
  (data type 0, error code 1) and cannot tell "locked" from any other short answer.
- The capability byte agrees with the source in kind: the client's controls-guide code says the vendor iOS SDK
  does not report the capability ("layout") byte, so it matches on model and firmware instead. Its offset is
  not in the source.
- The working client's iOS logs come from an M02 that accepted `0x41` commands without any of this, so M02 on
  the firmware it ran was not gated. **Which firmware lines are gated is not established.**

Consequences for our implementation:

1. Treat a `0x41` reply whose payload is exactly `03` as **LOCKED**. Surface it once, with plain wording: open
   the glasses' own app once to unlock them, and again after each restart of the glasses.
2. Never retry a locked command in a loop. Never try to reproduce or bypass `0x72`.
3. After the wearer returns, re-probe once with a harmless control (for example the AI-photo quality command,
   §4.3) and continue only on a non-`03` reply.
   *Superseded for our implementation by §10.6*: on iOS the quality command shoots, so the re-probe is the
   media-count read `02 04`.
4. `0x43` still answers while locked, so identification (§1.3) works on a locked unit.

---

## 3. Frame format

### 3.1 Layout (Wire)

```
BC  cmd  len_lo len_hi  crc_lo crc_hi  payload[len]
```

- Byte 0: `0xBC`, always.
- Byte 1: command (opcode).
- Bytes 2–3: payload length, little-endian, excluding the 6-byte header.
- Bytes 4–5: CRC-16/MODBUS of the **payload only** (initial `0xFFFF`, reflected polynomial `0xA001`, no final
  XOR), little-endian. Example: payload `00 00` gives `0xB001`, sent as `01 B0`.
- Bytes 6…: payload.
- **Empty payload (SDK)**: the length is `00 00` and the CRC field is `FF FF` (which is also what the CRC
  algorithm returns for no bytes), so an empty frame is `bc <cmd> 00 00 ff ff`. No request in the SDK is
  actually sent empty: even the "no argument" queries carry one or two zero bytes (§4).
- The CRC field, like any other byte after byte 0, can itself be `0xBC` (the time-sync example in §4.13 has
  CRC `bc 44`). Never treat a `0xBC` inside an open frame as a frame start (§3.3).

The same framing goes both ways.

**Offsets (SDK, applies to the whole document).** The SDK reassembles a frame and hands its reply parsers
the **whole frame, header included**: every offset its parsers use counts from the `0xBC` byte. This
document gives both: "frame byte n" counts from `0xBC`; "payload offset n" counts from the first payload byte
and equals frame byte n + 6. Request layouts are given as payload bytes only.

Worked frames (CRC computed, matches the source's one quoted frame; more in §4.13):

| Meaning | Frame |
|---|---|
| Version request | `bc 43 02 00 01 b0 00 00` |
| Shutter (`02 01 01`) | `bc 41 03 00 10 50 02 01 01` |
| AI-photo mode (`02 01 06`) | `bc 41 03 00 51 92 02 01 06` |
| Hotspot transfer (`02 01 04 02`) | `bc 41 04 00 d3 5d 02 01 04 02` |
| Leave transfer (`02 01 09`) | `bc 41 03 00 11 96 02 01 09` |
| Release AI voice mode (`02 01 0b`) | `bc 41 03 00 90 57 02 01 0b` |
| Thumbnail block 0 (`01 00 00`) | `bc fd 03 00 20 00 01 00 00` |

### 3.2 Whether the phone validates the CRC

The working client checks the start byte and the length but never verifies the CRC of incoming frames. Verify
it anyway, but log rather than drop on mismatch until hardware shows the glasses always set it.

### 3.3 Fragmentation and reassembly

A frame longer than the notify size arrives over several notifications. The client's reassembler:

- A notify starting with `0xBC` and at least 6 bytes long begins a frame of `6 + len` bytes. If it is
  already complete, it is delivered as is.
- Otherwise the bytes are buffered and every following notify is appended, **whatever its first byte**,
  until `6 + len` bytes are in. Anything past the end of the frame is fed back in as the start of the next one.
- A header announcing more than **4096** bytes is dropped (the largest legitimate split frame is a 0xFD
  block: 1018 payload + 6 header = 1024).
- A frame not finished within **2 s** is dropped (stalled link or lost chunk).
- A notify that does not start `0xBC` while nothing is pending is passed through as is.
- A notify shorter than 6 bytes that starts with `0xBC` is dropped.

Why the "whatever its first byte" rule matters: the vendor SDK treats any notify starting `0xBC` as a new
frame. A photo chunk that happened to start with `0xBC` crashed it (2026-11-25); dropping such chunks instead
lost about every second photo (2026-11-29). Our parser must be length-driven, not start-byte-driven, once a
frame is open.

**SDK** (Android): its reassembler is length-driven too, but weaker. A notify that holds more than one frame
is delivered whole (the surplus is not split off), and if appended pieces overshoot the announced length the
frame is never delivered and the reassembler stays "open" until the link drops. It also never checks the
CRC. Do not copy it; the rules above are stricter.

### 3.4 Short replies (field report)

On a BV100 (firmware 1.00.19), the capture-duration writes were answered with 8-byte frames
`bc 41 02 00 <crc> 02 02` and `bc 41 02 00 <crc> 02 06`. The locked reply is one byte. A parser must check
`len` before reading any payload field. With the SDK's `0x41` layout (§4.2.2) these two are set
acknowledgements for data types `02` (video limits) and `06` (audio limit) carrying no fields.

---

## 4. Command table

All commands go to `DE5BF72A`; all replies and events arrive on `DE5BF729`. The client awaits each
vendor-SDK request with an **8 s** timeout (16 s for opening Wi-Fi). The glasses take **one mode at a time**:
a mode request while another is in flight is refused (logged 3 ms after a previous request, 2026-11-29).
Serialise every command.

### 4.1 Opcodes known from the vendor header

The vendor's public header enumerates these operations (their payloads are not in the header):

| Opcode | Vendor name (meaning) |
|---|---|
| `0x01`–`0x06` | Firmware update stages (start, init, image, validate, activate, status) |
| `0x40` | Setup device status (time and language) |
| `0x41` | Set device mode (the "glasses control" channel) |
| `0x42` | Battery |
| `0x43` | Version |
| `0x44` | AI voice wake-up |
| `0x45` | AI voice heartbeat |
| `0x46` | Wearing detection |
| `0x47` | Device config |
| `0x48` | AI speak (indicator) |
| `0x51` | Volume |
| `0x52` | Bluetooth (classic) status |
| `0x73` | Data report (device events) |
| `0xFC` | OTA file download link |
| `0xFD` | AI photo / thumbnail blocks |

Seen elsewhere: `0x59` (microphone stream, §4.10), and from the field report `0x71` (bind status) and `0x72`
(authorisation).

**SDK (iOS)**: the iOS SDK's command set sends exactly `0x40`, `0x41`, `0x42`, `0x43`, `0x44`, `0x45`,
`0x46`, `0x47`, `0x48`, `0x51`, `0x52`, `0xFC`, `0xFD` and one classic-address query, and nothing else.

**SDK** (Android) sends, on the serial channel:

| Opcode | What the Android SDK uses it for | Request payload | Reply parsed? |
|---|---|---|---|
| `0x2E` | Classic Bluetooth address and name query | `00` | yes (§4.8) |
| `0x40` | Time sync | 9 bytes (§4.6) | stored raw, not read |
| `0x41` | Control / mode | supplied by the caller (§4.2) | yes (§4.2.2) |
| `0x42` | Battery | `00 00` | yes (§4.5) |
| `0x43` | Version | `00 00` | yes (§4.4) |
| `0x44` | Voice wake-up | read `01 00`, set `02 <01 on / 00 off>` | yes (§4.8) |
| `0x45` | Voice heartbeat | `<n> 01` (§4.10) | no parser |
| `0x46` | Wearing detection | read `01 00`, set `02 <01 / 00>` | yes (§4.8) |
| `0x47` | Feature support ("device config") | `01 00` | yes (§4.8) |
| `0x48` | AI speak mode | `02 <mode>` | parser exists, no callback registered |
| `0x49` | Turn classic Bluetooth on | `02 01` | no parser |
| `0x51` | Volume | read `01`, set 14 bytes (§4.8) | yes (§4.8) |
| `0x52` | Speaker sound switch | `02 02` (argument true) or `02 01` (false) | no parser |
| `0x59` | Microphone stream (receive only) | — | yes |
| `0x73` | Device events (receive only) | — | raw frame passed on (§4.11) |
| `0xFC` | Write an IP address string to the glasses' Wi-Fi chip | `02 <len> <UTF-8 text>` | no parser |
| `0xFD` | Thumbnail blocks | `01 <index LE16>` | yes (§4.3) |

The two SDKs agree opcode for opcode except in naming, which is **not reconciled**:

- `0xFC`: the iOS header calls it "OTA file download link"; the Android SDK uses it to write an IP string
  (`02`, one length byte, the text). Both may be the same "send a string to the Wi-Fi chip" command used for
  different purposes; unverified.
- `0x52`: the iOS header calls it "Bluetooth (classic) status" and the iOS SDK uses it for Bluetooth on/off;
  the Android SDK calls it a speaker sound switch and turns classic Bluetooth on with `0x49` instead, an
  opcode the iOS SDK never sends. Which reading the firmware follows is unknown; do not send `0x52` or `0x49`
  until it matters.
- The iOS SDK's classic-address query is taken to be `0x2E`, as on Android (inferred).

### 4.2 Set mode (`0x41`, payload `02 01 <mode>`)

Mode values (vendor enum `QCOperatorDeviceMode`):

| Value | Mode | Value | Mode |
|---|---|---|---|
| `0x00` | unknown | `0x0A` | factory reset |
| `0x01` | photo (shutter) | `0x0B` | speech recognition stop (leave AI voice mode) |
| `0x02` | video start | `0x0C` | audio recording stop |
| `0x03` | video stop | `0x0D` | find device |
| `0x04` | transfer (Wi-Fi) | `0x0E` | restart |
| `0x05` | OTA | `0x0F` | restart Wi-Fi peer-to-peer without power cycle |
| `0x06` | AI photo | `0x10` | voice playback start |
| `0x07` | speech recognition (glasses mic stream) | `0x11` | voice playback stop |
| `0x08` | audio recording start | `0x12` | translation start |
| `0x09` | transfer stop | `0x13` | translation stop |

Wire confidence: the raw form `02 01 <mode>` is written directly by open code for `01`, `04` (with extra
bytes), `06` (with quality bytes) and `09`, and named in the client's Android notes for `0B` and `0F`. That the
SDK's `setDeviceMode` sends the same three bytes for every mode is **inferred** (the header names `0x41` "set
device mode", and the Android raw `02 01 0b` is the SDK's mode 11). The 3-byte form for `08` is also sent raw by
the client's no-SDK fallback path, which is untested.

#### 4.2.1 Request structure (SDK, partly inferred)

The Android SDK has no builder for `0x41`: the app hands it the payload bytes and it frames them unchanged.
So the SDK itself fixes no mode bytes. What it does fix is the reply parser (§4.2.2), and that shows the
payload's structure:

| Payload offset | Meaning |
|---|---|
| 0 | Direction: `02` = set (every known request). `01` = read is **inferred** from `0x44`/`0x46`/`0x47`/`0x51`, which use `01` for read and `02` for set; no `0x41` read has been seen. The SDK parser never reads this byte in a reply. |
| 1 | Data type: `01` work mode, `02` video recording limits, `03` peer-to-peer IP, `04` media counts, `05` (no fields parsed; see below), `06` audio recording limit |
| 2… | Arguments for that type (for type `01`, the mode of §4.2, plus any extra bytes such as the photo quality) |

The request forms for types `02`–`06` are **not in the SDK** (the app supplies them). The BV100 field report
(§3.4) fits this table: its "capture-duration writes" were answered `02 02` and `02 06`, which are a set
(`02`) of type `02` (video limits) and of type `06` (audio limit) with no fields. That the corresponding
requests were `02 02 <angle> <seconds LE16>` and `02 06 <?> <seconds LE16>` mirrors the reply layout below
and is **inferred**.

#### 4.2.2 Reply layout (SDK)

Offsets below are frame bytes (from `0xBC`), with the payload offset in brackets. The SDK reads the data
type at frame byte 7 [payload 1] and first checks the frame length against a per-type minimum; a frame
shorter than 8 bytes, or shorter than its type's minimum, is dropped with a warning (it is still reported to
the app, with nothing filled in: data type 0, error code 1). Multi-byte numbers are little-endian.

| Data type (frame 7 [1]) | Minimum frame length | Fields |
|---|---|---|
| `01` work mode | 10 | frame 8 [2] = mode the reply is about. For modes `01`, `02`, `04`, `06`, `07`, `08`, `0B`, `0C` and `12` only: if the frame is longer than 9 bytes, frame 9 [3] = status, `00` = accepted. Only when the status is `00` does the SDK read frame 10 [4] as the mode now in progress ("current mode"). Any non-zero status is logged as "not handled for now" and nothing else is read. For mode `05` (OTA) the SDK copies a status into its OTA field but reads no byte for it. Other modes: nothing beyond frame 8. |
| `02` video limits | 11 | frame 8 [2] = video angle; frames 9–10 [3–4] = video duration, seconds, LE16 |
| `03` peer-to-peer IP | 13 | The SDK builds the IP text from frames 10, 11, 12 [4, 5, 6] and then frame 12 **again** as the fourth octet. See below. |
| `04` media counts | 14 | frames 8–9 [2–3] photos, 10–11 [4–5] videos, 12–13 [6–7] audio recordings, each LE16 |
| `05` | 8 | nothing read |
| `06` audio limit | 11 | frame 8 [2] not read; frames 9–10 [3–4] = audio recording duration, seconds, LE16 |
| other | 8 | nothing read |

The parser has **no** branch for battery, storage, hotspot credentials or any other field. Battery comes from
`0x42` (§4.5) and `0x73` type 5; storage is not reported over BLE in this SDK; the hotspot announcement
(§4.12) is a type-`01`/mode-`04` frame whose fourth payload byte the SDK would read as a status.

Where the SDK would read past a short reply, or misreads one:

- **Type `01` with status `00` in a 10-byte frame**: the per-type minimum (10) lets it through, then frame 10
  is read and the index runs past the end. The SDK catches the error and reports an empty result. A
  type-`01` reply needs **11** bytes (payload 5) to carry the current mode.
- **The field report's 8-byte frames** `bc 41 02 00 <crc> 02 02` and `… 02 06`: types `02` and `06` need 11,
  so this build drops them. A parser without the length check (an older or simpler one) would read frames
  8–10 past the end. They are best read as **acknowledgements of a set with no data**: accept them as
  success and do not parse fields.
- **The locked reply** (payload `03`, 7-byte frame): below the 8-byte floor; dropped (§2.3).
- **Peer-to-peer IP**: a 13-byte frame has exactly four bytes after the type and one more, frames 9–12
  [payload 3–6]. The SDK's reading (10, 11, 12, 12) uses three of them and repeats the last; the iOS SDK's
  IP is reported rotated (§4.8). The likely position of the address is frames 9–12 [payload 3–6] in order
  (**inferred**); check it against `0x73` type `0x08`, which is reliable (§4.11).

Reconciling earlier observations with this layout:

- `03` alone = locked (field report, §2.3). Not a layout the SDK knows.
- `02 01 06 ff ff` answered an AI-photo request on the unlocked gated unit (field report). Read with the SDK
  layout this is type `01`, mode `06`, status `FF`, current mode `FF`. **Contradiction**: the SDK would treat
  status `FF` as a non-zero status ("not handled"), yet the field report says the request was accepted and
  the photo arrived. Either `FF` means "accepted, running" on that firmware or the SDK ignores the photo
  acknowledgement altogether. Do not treat `FF` as a refusal for mode 6; wait for `0x73` type `0x02`.
- The iOS SDK reported a refusal with current mode `-1` when two requests overlapped (2026-11-29). `-1` is
  `0xFF` read as a signed byte, which fits a reply with `FF` at frame 10 [payload 4]. **Inferred.**
- `02 02` and `02 06` on a BV100: see above.

For our parser: require `len ≥ 2`; read type at payload 1; for type `01` read mode at payload 2, status at
payload 3 only if present, and current mode at payload 4 only if present; never treat a missing byte as zero.

Refusal causes the client documents: the glasses' own AI voice mode is active (§4.9); battery at or below
about 20 % (the glasses also say "battery low" aloud at every refused request, so do not retry); recording or
transfer in progress; another mode still in flight.

### 4.3 AI photo, end to end

There are two ways; only the first has a complete wire form.

**A. Thumbnail over `0xFD` (Wire)** — the client's fast path (~9 KB, ~2 s):

1. If the glasses are in AI voice mode (screen off after the wake word), release it (`02 01 0b`) and wait
   300 ms.
2. Quality: `0x41` `02 01 06 q q`, with `q` = 0 instant, 1 quick, 2 smooth, 3 fine, 4 clearer, 5 detailed.
   The client uses 1 for questions about the view. Measured on an M02 (2026-11-30): "clearer" is 640×480,
   ~66 KB.
3. Wait **250 ms**, then shutter `02 01 01` (the quality command alone took no photo, 2026-11-30), unless the
   photo-taken event already came.
4. Wait up to **4 s** for device event `0x73` type `0x02` (photo taken).
5. Request block 0: `0xFD` payload `01 <index LE16>`.
6. Each reply is a `0xFD` frame: payload offset 0 unknown (one byte), offsets 1–2 total blocks (LE16),
   offsets 3–4 this block's index (LE16), offset 5 onwards JPEG data. (Frame bytes 7–8, 9–10, 11….)
   **SDK** agrees exactly and also never reads payload offset 0. Its own loop: request block 0; on each
   reply, a total of 0 or less ends silently; index + 1 = total marks the last block; otherwise it requests
   index + 1 at once, with no timeout, duplicate or resume handling. Its thumbnail call does not send mode 6
   or a shutter first: it only fetches.
7. On each block kept, request the next index. Rules:
   - total `0` = the glasses ended their transfer session: restart from block 0;
   - a different total than before: restart from block 0;
   - index lower than wanted (duplicate) or higher than wanted (out of order): ignore and keep waiting;
   - while waiting for block 0, ignore anything but block 0 (late tails of an earlier attempt);
   - empty data or index ≥ total: end this attempt;
   - cap the picture at 4 MB.
8. Per-block timeout **2 s** (below the glasses' own 3 s session timeout, so a resume finds the session
   open); each attempt capped at 3 s + 600 ms × max(total, 40); up to **4 attempts**, each resuming at the
   next missing block.
9. Validate: starts `FF D8` and ends `FF D9`; otherwise start over from block 0.
10. Two thumbnail failures in a row: the client stops using this path until restart.

**Field report** (W610): from photo-taken to the first block request a settle of about **250 ms** is needed;
with none the read can return nothing. One retry only, into a fresh buffer so late blocks from attempt 1 cannot
corrupt attempt 2; always release the capture on success, timeout, error or cancel. *Agreement and difference*:
the source's 250 ms sits between the quality command and the shutter, and it requests block 0 immediately on
the photo-taken event; it also resumes rather than discarding. Both approaches are defensible; ours should take
the field report's settle delay and the source's duplicate/late-block rules.

**Field report** (M02, iPhone 16e, Dec 2026): about 2 s of shutter, then 25–35 KB over Bluetooth, 4–6 s in all;
the smallest quality was 320×240; the next quality up took 12–23 s. A new photo request before the previous
transfer finished cut that transfer off (at blocks 28/31 and 25/36) and neither photo arrived. Serialise photo
requests strictly, waiting for the previous one (cap 15 s). *Agrees* with the source, which saw a request
repeated at 10 s restart the transfer every time (four photos, no answer, 2026-11-30).

**B. AI-photo mode through the SDK (SDK call only)** — `setDeviceMode(.aiPhoto)` (mode 6). The SDK then
downloads the picture itself and hands it over as one JPEG; the client sees `0xFD` blocks pass by but does not
request them. Default size 512×384, 22–52 KB, 3.6–10.8 s at about 4 KB/s (2026-11-30). Rules the client uses:
wait up to 10 s for the transfer to start, keep waiting while blocks keep arriving (no gap over 3 s), give up
at 30 s per request and 40 s overall; two requests at most, releasing AI voice mode before the second; photos
arriving up to 12 s after giving up are dropped as stale, never attached to a later question. Sending the
quality command on iOS made the glasses shoot, but the SDK never downloads a picture it did not ask for, so the
client stopped sending it. How the SDK asks for blocks after mode 6 (is it the same `01 <index>` request?) is
**inferred** to be the same, not seen.

### 4.4 Version (`0x43`) — Wire

Request: `bc 43 02 00 01 b0 00 00` (payload `00 00`). Answered before authorisation.

Reply payload: offset 0 one byte (`00` seen), offsets 1–8 four LE16 lengths in the order Bluetooth firmware,
Bluetooth hardware, Wi-Fi firmware, Wi-Fi hardware, then the four strings back to back (trim trailing NULs and
spaces). Arrives in 20-byte pieces; reassemble by length.

**SDK** confirms: lengths at frame bytes 7–8, 9–10, 11–12, 13–14 [payload 1–8], strings from frame byte 15
[payload 9], decoded as UTF-8, in that order. It never reads frame byte 6 [payload 0], does not trim, and
does not bounds-check (a short reply is caught as an error and gives empty strings). Minimum frame length is
15 + the four lengths.

Firmware strings seen: `AQC…` (AQC sub-family), `C11M10A…` (hotspot starts on 5 GHz, §5.4).

### 4.5 Battery (`0x42`) — SDK

Request: payload `00 00` → `bc 42 02 00 01 b0 00 00` (the same bytes as the version request apart from the
opcode, because the CRC covers the payload only).

Reply: frame byte 6 [payload 0] = level 0–100; frame byte 7 [payload 1] = `01` charging, anything else not
charging. Full reply is 8 bytes (payload 2). The SDK accepts a 7-byte frame with the level only (no charging
byte) and drops anything shorter. The SDK also forwards every `0x42` frame to standing battery listeners, so
the glasses may push this frame unasked (**inferred** from that design; the documented push is `0x73` type
`0x05`, §4.11). Note the different positions: in `0x42` the level is payload 0, in `0x73` type 5 it is
payload 1.

### 4.6 Time sync (`0x40`) — SDK

Payload, 9 bytes:

| Payload offset | Content |
|---|---|
| 0 | year − 2000, BCD (2031 → `31`) |
| 1 | month 1–12, BCD |
| 2 | day of month, BCD |
| 3 | hour 0–23, BCD |
| 4 | minute, BCD |
| 5 | second, BCD |
| 6 | language code (table below) |
| 7 | time-zone byte (below) |
| 8 | `01` (constant) |

BCD here is tens in the high nibble, units in the low (`59` → `0x59`). The SDK takes the phone's local time
plus **one second** (to cover the delay to the glasses) at the moment it builds the request.

Time-zone byte: take the phone's current UTC offset in hours, daylight saving included, as a fraction (UTC+5:30
= 5.5); add 24 and take the remainder modulo 24 (so negative offsets wrap: UTC−5 → 19); multiply by 2, add 1,
and truncate to an integer. Examples: UTC → `01`; UTC+1 → `03`; UTC+5:30 → `0C`; UTC+8 → `11`; UTC−5 → `27`;
UTC−3:30 → `2A`. Quarter-hour offsets lose the quarter (UTC+5:45 → `0C`, the same as +5:30). The encoding is
not one-to-one beyond ±12 h: UTC+12 and UTC−12 both give `19`, UTC+13 and UTC−11 both give `1B`, UTC+14 and
UTC−10 both give `1D`. How the glasses decode it is unknown; send exactly this.

Language code: the SDK takes the phone's language code and, for Chinese only, appends `_` and the country
(`zh_CN`). Unlisted languages, and Chinese with any other country, send `01` (English).

| Code | Language | Code | Language | Code | Language |
|---|---|---|---|---|---|
| `00` | Chinese, simplified (`zh_CN`) | `09` | Portuguese | `12` | Vietnamese |
| `01` | English (also the default) | `0A` | Russian | `13` | Indonesian (`in`) |
| `02` | Chinese, traditional (`zh_HK`, `zh_TW`) | `0B` | Turkish | `14` | Hindi |
| `03` | Greek | `0C` | Japanese | `15` | Czech |
| `04` | French | `0D` | Korean | `16` | Slovak |
| `05` | German | `0E` | Polish | `17` | Hungarian |
| `06` | Italian | `0F` | Romanian | `18` | Hebrew (`iw`) |
| `07` | Spanish | `10` | Arabic | `19` | Croatian |
| `08` | Dutch | `11` | Thai | `1A` | Slovenian |

The SDK uses the old two-letter codes for Indonesian (`in`) and Hebrew (`iw`); iOS reports `id` and `he`, so
map those explicitly. What the glasses use the language for (voice prompts, presumably) is not established.

Reply: the SDK stores the frame and reads nothing from it. Treat any `0x40` frame as acknowledgement.

The client sends it first on every connection. **Field report**: the glasses' clock is not kept unless the
phone syncs on every connection; unsynced units write wrongly dated media filenames (filenames start with
`yyyyMMddHHmmss` + milliseconds, §5.3). *Agrees* with the source's ordering. The language code and
time-zone byte were previously listed as unknown; earlier versions of this document had no payload.

### 4.7 Media counts — SDK (reply), request inferred

`getDeviceMedia` returns photo, video and audio counts and a total size. The SDK also pushes count changes; on
iOS a camera-button press is visible only as a higher photo count.

**SDK**: on the wire the counts are a `0x41` reply of data type `04` (§4.2.2): photos at frame bytes 8–9,
videos 10–11, audio 12–13 [payload 2–3, 4–5, 6–7], LE16 each; minimum frame 14 bytes. The Android SDK reads
no total size, so the iOS "total size" either comes from a longer reply or is computed; unknown. The request
is not built by the SDK. It is a `0x41` payload of type `04`: `01 04` (read, by the pattern of §4.2.1) or the
`02 04` that the client's untested no-SDK fallback writes. **Inferred**; try `02 04` first only if `01 04`
gets no type-`04` reply.

**Field report**: device event `0x73` type `0x01` carries, at frame byte 7, the number of media files not yet
synced (0 right after a sync, +1 per capture, sent on connect). Example frame
`bc 73 08 00 <crc> 01 01 00 00 00 00 00 01`. Not in the source.

### 4.8 Other settings

Request bytes are payloads; reply offsets are frame bytes [payload offsets]. All **SDK** unless stated.

| Function | Request | Reply | Notes |
|---|---|---|---|
| Voice wake-up `0x44` | read `01 00`; set `02 01` on, `02 00` off | frame 7 [payload 1] = `01` on, else off | The client turns it on at every connection (`02 01`). |
| Wearing detection `0x46` | read `01 00`; set `02 01` / `02 00` | frame 7 [1] = `01` on, else off | Same shape as `0x44`. The iOS SDK hands the result over as an untyped value. |
| Feature support ("device config") `0x47` | `01 00` | see below | Matches the **field report** request `bc 47 02 00 00 20 01 00`. |
| AI speak indicator `0x48` | `02 <mode>` | frame 7 [1] = status (a parser exists, but the SDK registers no callback for it) | Modes 1 start, 2 hold, 3 stop, 4 thinking start, 5 thinking hold, 6 thinking stop, `0xF1` no network. The client keeps this **off**: on an M02 (2026-11-25) the modes made the glasses play their own tone mid-answer (event `0x0C`). |
| Volume read `0x51` | `01` | see below | |
| Volume set `0x51` | 14 bytes, see below | as read | |
| Speaker sound switch `0x52` (Android naming) | `02 02` when the SDK's argument is true, `02 01` when false | none parsed | **Contradiction**: a summary of the SDK had `01` = on, `02` = off; the constants give true → `02`, false → `01`, and the argument's meaning (on, or mute) is not named. The iOS SDK uses `0x52` for Bluetooth on/off (§4.1). Do not send until verified. |
| Classic Bluetooth on `0x49` (Android only) | `02 01` | none | Not sent by the iOS SDK. Unused. |
| Classic address and name `0x2E` | `00` | frame 6–11 [payload 0–5] = classic address, printed in that byte order; frame 12 [6] = name length n; frame 13… [7…] = name, UTF-8, n bytes | Used only to derive the hotspot name (§5.2). No bounds check in the SDK. |
| Write IP string `0xFC` (Android naming) | `02 <len> <text, UTF-8>` (`len` = character count; equals byte count for an IPv4 address) | none parsed | The iOS header calls `0xFC` "OTA file download link"; not reconciled (§4.1). Unused. |
| Video / audio recording limits | `0x41` types `02` / `06` (§4.2.1, request inferred) | §4.2.2 | Angle and duration in seconds; the client offers audio limits of 30, 60, 120 min. |
| Wi-Fi IP | `0x41` type `03` (request inferred) | §4.2.2 | The iOS SDK returns the octets rotated by one on some units (`3.192.168.31` for `192.168.31.3`); the Android SDK repeats the third octet. Prefer `0x73` type `0x08`. |
| Delete one / all media | unknown | | By filename. Not in the Android SDK's serial-channel request builder. |
| Thumbnail of stored photo n | unknown | | `getThumbnail(pocket)` (iOS). The Android SDK only fetches the latest thumbnail from block 0. |
| OTA | `0x01`–`0x06`, `0xFC` | | Out of scope. |

**Feature support reply (`0x47`, SDK).** The SDK branches on the frame length:

| Frame length | Fields |
|---|---|
| ≤ 9 | frame 7 [1] = glasses model; frame 8 [2] = `01` translation supported; wearing detection assumed supported |
| 10 | as above, plus frame 9 [3] = `00` wearing detection supported (note: **zero means supported**) |
| ≥ 11 | as above, plus frame 10 [4] bit 0 = volume control supported |

The field report's 16-byte reply payload `01 09 01 00 00 00 00 00 d0 00 …` reads as: model `09` (agreeing
with the report's "model 9"), translation supported, wearing detection supported, no volume control. The
SDK does not read the report's capability byte `0xD0` at payload 8 [frame 14]; its meaning stays field-report
only. A frame of exactly 8 bytes would make the SDK read past the end (caught; no result).

**Volume (`0x51`, SDK).** The set request and the reply share one layout, in three groups each led by a
group number:

| Payload offset | Set request | Reply (frame byte) |
|---|---|---|
| 0 | `02` (set) | not read [6] |
| 1 | `01` (music group) | not read [7] |
| 2, 3, 4 | music min, max, current | music min, max, current [8, 9, 10] |
| 5 | `02` (call group) | not read [11] |
| 6, 7, 8 | call min, max, current | call min, max, current [12, 13, 14] |
| 9 | `03` (system group) | not read [15] |
| 10, 11, 12 | system min, max, current | system min, max, current [16, 17, 18] |
| 13 | current volume type | current volume type [19] |

The group bytes and offsets are constants; which argument is min, max or current within a group is taken
from the reply parser's field names and **inferred** for the request. A reply needs 20 bytes (payload 14);
the SDK does not check. Values of "volume type" are unknown. Writing min and max back unchanged is the safe
use: send the values just read, with only "current" changed.

### 4.9 Video and audio recording — Wire (inferred for stop codes)

Video start `02 01 02`, stop `02 01 03`; audio start `02 01 08`, stop `02 01 0c` (all via `0x41`). The client
toggles from its own state; the glasses report no recording state that the client reads. **SDK**: the
recording limits are `0x41` data types `02` (video angle and duration) and `06` (audio duration), §4.2.2; a
type-`01` reply for modes `02`, `08` or `0C` carries a status and the current mode.

### 4.10 Glasses microphone (`0x59` stream)

Start: mode 7 (`02 01 07`, inferred wire), retried up to 12 times 150 ms apart (the glasses refuse a new mode
for ~150 ms after the wake word). Stop: mode 11 (`02 01 0b`).

Stream: `0x59` frames, each payload a whole number of 40-byte Opus packets; seen on an M02 (2026-11-29) as one
packet per frame, `bc 59 28 00 <crc> 4b 41 …`, about 50 frames a second. TOC byte `0x4B` = SILK wideband, 20 ms,
mono; decode at 16 kHz (320 samples a packet). AudioToolbox's Opus decoder handles single packets.

The glasses beep when the microphone opens and the beep is in the stream (~0.9 s, very loud, then digital
silence): skip the first second for any endpointing. No audio within 3 s = failed start. A gap of 1.5 s = stalled
(seen after a photo transfer).

**Heartbeat (`0x45`) — SDK.** Payload `<n> 01`, two bytes; the SDK takes `n` from the app. A working client
sends `n = 7` every 3 s while the microphone stream is open and `n = 4` every 5 s during live preview, so `n`
looks like the current mode number (mode 7 = speech recognition, mode 4 = transfer/Wi-Fi). That reading of
`n` is **inferred**; the bytes are SDK. Frame for `n = 7`: `bc 45 02 00 c2 40 07 01`. No reply is parsed.
The iOS SDK's `sendVoiceHeartbeat` (operation `0x45`) must be sent at once after the mode is accepted (a late
first heartbeat let the stream stall, 2026-11-29) and then every **3 s**. Without it the stream is expected to
stop.

The wake word puts the glasses into mode 7 by themselves: after a wake event the stream may already be running,
and listening to it without sending mode 7 avoids a second beep. 0x59 frames also arrive when nobody asked.

**Field report**: microphone and camera are exclusive — photos are refused while the microphone stream is open;
a photo requested as the glasses leave AI voice mode is lost. Wait for voice mode to end plus about **700 ms**
(a shutter about 400 ms after the end of speech worked). The glasses sometimes do not leave AI voice mode at once
and keep streaming. *Partly agrees*: the source also says the camera is refused in AI voice mode and that
releasing the mode is required; it waits only **300 ms** after the release.

### 4.11 Device events (`0x73`)

Type at frame byte 6 (payload offset 0), data from frame byte 7.

**SDK** (Android): the event parser keeps the whole frame and passes it to every registered listener without
reading any byte; it adds nothing to the table below. **SDK (iOS)**: the device-report handler branches on
types `0x01`, `0x02`, `0x04`, `0x05`, `0x07`, `0x71` and `0x72`. That confirms `0x01` (until now field report
only) as a real report type. What the `0x71` and `0x72` branches do is **not determined**.

| Type | Meaning | Layout | Source |
|---|---|---|---|
| `0x01` | Unsynced media count | byte 7 = count | Field report (layout); type handled by the iOS SDK |
| `0x02` | Photo taken | — | Source (Wire) |
| `0x03` | AI voice: wake word or AI button | byte 7 = `01` for activation. Also sent when the phone itself opens the mic stream ("mic opened"): ignore while our own stream is starting. | Source |
| `0x04` | OTA progress | byte 7 percent, byte 8 phase | Source |
| `0x05` | Battery | byte 7 percent, byte 8 `01` charging (may be absent) | Source |
| `0x07` | OTA result | byte 7 = `01` success | Source |
| `0x08` | Glasses Wi-Fi IPv4 | bytes 7–10, in order | Source (Wire) |
| `0x09` | Wi-Fi / peer-to-peer error | byte 7 code (`0xFF` common, usually harmless), byte 8 reason: 1 session torn down, 2 watchdog — nothing connected ~32 s after Wi-Fi came up, 3 phone joined then left | Source (AM01CY 2.00.10) |
| `0x0B` | Temperature of the Wi-Fi chip, °C | byte 7 | Source |
| `0x0C` | Voice broadcast paused | — | Source |
| `0x0A` | Voice window ended | byte 7 = `01` | Field report (§10.8) |
| `0x71`, `0x72` | unknown | unknown | Handled by the iOS SDK; purpose not determined |

Known thresholds (AM01CY 2.00.10): Wi-Fi will not start at or below 15 % battery unless charging; a running
session stops at or below 9 %; Wi-Fi throttles from 70 °C and the session stops at 107 °C.

### 4.12 Transfer mode, hotspot announcement, IP

- Enter (ordinary units, via SDK `openWifi(mode: .transfer)`, 16 s timeout): returns SSID and passphrase. The
  wire form is **inferred** as `02 01 04`; the client's Android notes send exactly that.
- Enter (AQC units, and ordinary units as fallback): `02 01 04 02` = hotspot; `02 01 04 01` = Wi-Fi Direct
  (useless on iOS). The fourth byte is required on AQC firmware; the 3-byte form is never acknowledged there.
  `02 01 04 02 02` asks for 2.4 GHz and must be sent **only** to `C11M10A` firmware (others store the hotspot
  mode only from the exact 4-byte command).
- **Hotspot announcement (Wire)**: a delayed `0x41` frame, sent once the Wi-Fi chip has the hotspot up, with
  payload `02 01 04 <state> <ssid_len LE16> <psk_len LE16> <ssid> <psk>`. Accept only SSID length 1–32,
  passphrase length 8–63, printable text. Wait up to **6 s**. It can span several notifies; reassemble first.
- IP: device event `0x08` (§4.11), else the SDK call, polled up to 6 s.
- Exit: SDK mode 9, or raw `02 01 09` when the raw control started it or the SDK refuses.
- Reset peer-to-peer without power cycle: `02 01 0f` (Android notes).

### 4.13 Worked request frames

CRC-16/MODBUS over the payload, little-endian; each frame below was checked with a script.

| Request | Payload | Frame | Confidence |
|---|---|---|---|
| Time sync, made-up clock 2031-02-03 04:05:06 (after the SDK's +1 s), English, UTC+1 | `31 02 03 04 05 06 01 03 01` | `bc 40 09 00 bc 44 31 02 03 04 05 06 01 03 01` | SDK (layout); values invented |
| Battery | `00 00` | `bc 42 02 00 01 b0 00 00` | SDK |
| Version | `00 00` | `bc 43 02 00 01 b0 00 00` | SDK; agrees with Wire (§4.4) |
| Heartbeat, n = 7 (microphone stream) | `07 01` | `bc 45 02 00 c2 40 07 01` | SDK |
| Heartbeat, n = 4 (live preview, per the client) | `04 01` | `bc 45 02 00 c2 b0 04 01` | SDK |
| Voice wake-up, read | `01 00` | `bc 44 02 00 00 20 01 00` | SDK |
| Voice wake-up, on | `02 01` | `bc 44 02 00 c1 10 02 01` | SDK |
| Wearing detection, read | `01 00` | `bc 46 02 00 00 20 01 00` | SDK |
| Feature support | `01 00` | `bc 47 02 00 00 20 01 00` | SDK; agrees with the field report |
| Volume, read | `01` | `bc 51 01 00 7e 80 01` | SDK |
| Classic address | `00` | `bc 2e 01 00 bf 40 00` | SDK |
| (Empty payload, for reference) | — | `bc <cmd> 00 00 ff ff` | SDK |

The time-sync frame's CRC happens to be `bc 44`: a second `0xBC` inside one frame, harmless on the write side
but a reminder that `0xBC` alone never marks a frame start.

---

## 5. Wi-Fi media transfer on iOS

iOS apps cannot use Wi-Fi Direct, so the phone joins the glasses' own hotspot.

### 5.1 Sequence the working client uses

1. Check battery (§4.11 thresholds) and that no capture or other transfer is running.
2. Enter transfer mode (§4.12). One attempt for a user sync; two, 1.5 s apart, for a single-photo fetch.
3. **Join first**, within **30 s**: the glasses close a hotspot nobody joined after about 32 s. Use
   `NEHotspotConfiguration(ssid:passphrase:isWEP: false)` with `joinOnce = true`. Needs the Hotspot
   Configuration entitlement and **a foreground app** (a background join is refused). Treat
   "already associated" as success. On `C11M10A` firmware, a failed join asks once for 2.4 GHz and retries.
4. Find the server: the `0x08` IP, the SDK's IP in both octet orders, then common gateways
   (`192.168.31.1`, `192.168.43.1`, `192.168.4.1`), then the first host of the phone's own Wi-Fi subnet (on
   their hotspot the glasses are the gateway). Probe all at once; take the first that serves the list. Poll
   every 2 s for up to 30 s.
5. Fetch the list (§5.3, §5.6) — the server may need a moment after the join: retry every 2 s for 30 s.
6. Download each file (two attempts, 8 s per request for small requests).
7. Optionally delete downloaded files (SDK call by filename), then re-read counts.
8. **Always** leave transfer mode and remove the hotspot configuration, also after a failure or cancel, so the
   glasses can capture again and the phone gets its internet back.
9. For about 5 s afterwards, ignore photo-count increases (they come from the transfer, not the camera button).

Joining the glasses' Wi-Fi takes the phone's internet away: do not run this during a live cloud session.

### 5.2 Hotspot credentials

The SSID and passphrase come from the announcement or the SDK. Without either, the vendor apps derive the SSID
from the BLE name (minus a trailing `_xxxx` when that equals the last four hex digits of the BLE address, cut to
20 characters) + `_` + the BLE address in upper-case hex without colons. iOS hides the BLE address, so this can
only be used when the name's suffix matches the classic address the SDK reports. The vendor apps use one fixed
passphrase for every unit; its value is deliberately omitted here. Prefer the announced credentials always.

### 5.3 `media.config` (ordinary units) — Wire

- `GET http://<ip>/files/media.config` (port 80, cleartext).
- Body: plain text, one filename per line. Trim, skip blank lines; reject names containing `/`, `\` or `..`.
- File URL: `http://<ip>/files/<name>`, percent-encoding space, `#`, `?`, `%`.
- Types seen: `jpg`, `mp4`, `opus` (and the client also accepts other image, video and audio extensions).
- Filenames start with the capture time `yyyyMMddHHmmss` + up to 3 millisecond digits (e.g.
  `20260127095159018.jpg`); the newest photo is the greatest time.
- `.opus` files are bare 40-byte Opus packets with no container; wrap in Ogg before handing to a player.

### 5.4 5 GHz

`C11M10A` firmware starts its hotspot on 5 GHz (channel 36); see §4.12 for the 2.4 GHz request.

### 5.5 Field results

**Field report**: on an M02, 5 files in 3 s over the hotspot on iOS. One older report says that on iOS the
hotspot could be joined only after the vendor app had connected once — likely the authorisation gate (§2.3) or a
missing readiness command; unresolved.

### 5.6 AQC units

`GET http://<ip>:80/storage/sd0/C/DCIM/1/vf_list.txt` returns JSON `{"file_list":[{"f":"<path>", …}]}`; each
file is at `http://<ip>:80/<path>`. Ordinary firmware answers this URL with 400, 404 or 500, so ask for it first
and fall back to `media.config`.

---

## 6. Live preview / RTSP

The client's Android build offers a live camera preview for this family, relayed to a local RTSP URL on the
phone; the glasses themselves stream RTSP. How preview is started over BLE, the glasses' upstream URL, port and
codec are **not in the material**. The vendor iOS SDK has no preview call, and the client never ported preview to
iOS (it notes AVFoundation cannot open RTSP and a third-party player would be needed). Reaching it from an iPhone
would also need the phone on the glasses' Wi-Fi. Treat live preview as **unavailable** for our first iOS
implementation.

---

## 7. What is known

| Known byte-for-byte | Known only as a vendor-SDK call or opcode (wire form unknown) | Unknown |
|---|---|---|
| Frame layout, CRC-16/MODBUS over payload, LE fields; empty payload = length 0, CRC `FF FF` (SDK) | Media delete (one / all) by filename | Values of the vendor SDK's two scan-service UUID constants |
| Serial service and characteristic UUIDs | Stored-photo thumbnail by index (`getThumbnail(pocket)`, iOS) | Anything the iOS SDK writes on attach (none found in either SDK; not checked on the wire) |
| Reassembly rules and size bounds (4096, 2 s); SDK reply parsers index from `0xBC` | Media "total size" (iOS SDK result; no field in the Android parser) | Authorisation exchange `0x72` (field report; no vendor SDK of 2024–25 can do it; cannot be done by us) |
| `0x41` `02 01 <mode>` for 01, 04, 06, 09 (written raw); 0B, 0F (Android notes) | Set mode for 02, 03, 05, 07, 08, 0A, 0C–13 (inferred `02 01 <mode>`; SDK frames whatever the app gives it) | Bind status `0x71` request and reply layout (field report gives status byte 3 only) |
| `0x41` payload structure: offset 0 direction, offset 1 data type (01 mode, 02 video limits, 03 IP, 04 counts, 06 audio limit) (SDK) | `0x41` requests for types 02, 03, 04, 06 (inferred `01 <type>` read / `02 <type> …` set) | `0x73` report types `0x71`/`0x72` (iOS SDK handles them; content unknown) |
| `0x41` reply layout per data type, minimum lengths, status `00` = accepted, current mode at payload 4 (SDK, §4.2.2) | Meaning of `0x41` status `FF` for mode 6 (field report: accepted; SDK: error) | Which firmware lines are gated; pre-gate vs gated boundary |
| Media counts reply (`0x41` type 04, three LE16) and recording-limit replies (types 02, 06) (SDK) | Peer-to-peer IP position in the type-03 reply (inferred payload 3–6) | `0xFD` reply payload offset 0; `0x40` reply content |
| AI-photo quality `02 01 06 q q`, q = 0–5 | `0x52` (Android: speaker sound switch; iOS: Bluetooth on/off) and `0x49` (Android only): meaning on the glasses | Meaning of the `0x45` heartbeat's first byte (looks like the mode) and of the `0x51` "volume type" byte |
| `0xFD` block request `01 <index LE16>` and reply layout (frame 7–8 total, 9–10 index, 11… data) (Wire, SDK agrees) | `0xFC` (Android: write IP string `02 <len> <text>`; iOS: OTA download link), unreconciled | What the glasses do with the time-sync language code |
| JPEG validation `FF D8 … FF D9` | | Live-preview start and RTSP URL |
| Version `0x43` request `00 00` and reply layout (SDK confirms) | | Whether the glasses require ANCS or transport bridging at connect |
| Time sync `0x40`: 9 bytes, BCD date and time + 1 s, language code, time-zone byte `2 × ((24 + offset) mod 24) + 1`, `01` (SDK) | | Capability byte `0xD0` at `0x47` payload 8 (field report; SDK does not read it) |
| Battery `0x42`: request `00 00`; reply payload 0 level, payload 1 `01` charging (SDK) | | Whether the AQC sub-family follows the same `0x41` reply layout |
| Voice wake-up `0x44`, wearing detection `0x46`: read `01 00`, set `02 01/00`; reply payload 1 = `01` on (SDK) | | |
| Heartbeat `0x45` `<n> 01` (SDK); n = 7 every 3 s for the mic, 4 every 5 s for preview (client) | | |
| Feature support `0x47` request `01 00`; reply model, translation, wearing (`00` = supported), volume bit (SDK) | | |
| AI speak `0x48` `02 <mode>`; volume `0x51` read `01`, set and reply 14-byte layout (SDK) | | |
| Classic address query `0x2E` `00`; reply address, name length, name (SDK) | | |
| Hotspot commands `02 01 04 02`, `02 01 04 02 02`, `02 01 04 01`, exit `02 01 09` | Ordinary transfer `openWifi` (inferred `02 01 04`) | |
| Hotspot announcement `02 01 04 <state> <len> <len> <ssid> <psk>` | | |
| Device events `0x73` types 01, 02, 03, 04, 05, 07, 08, 09, 0B, 0C | | |
| Mic stream `0x59`: 6-byte header + n × 40-byte Opus (16 kHz, 20 ms) | | |
| Locked reply: `0x41` payload `03` (field report) | | |
| HTTP: `/files/media.config`, `/files/<name>`, AQC `vf_list.txt` | | |

What remains open for an implementation, in order of risk: the authorisation gate and which firmware has it;
the read request for media counts and the IP (inferred, not seen); the meaning of a `0x41` status other than
`00`; and everything the iOS SDK alone might do, which only a capture with the SDK's `debug` switch would show.

---

## 8. Failure modes and workarounds

| Symptom | Cause / workaround | Seen |
|---|---|---|
| Every `0x41` answered `03` | Authorisation gate; wearer opens the vendor app once per glasses restart; never loop | Field report, A02S 1.00.37 |
| Photo chunk starting `0xBC` crashes or desyncs a parser | Reassemble by length once a frame is open | 2026-11-25 |
| About every second photo lost | Dropping chunks that start `0xBC` instead of appending them | 2026-11-29 |
| Second photo request kills the first transfer; neither arrives | Serialise; never re-request while blocks are still arriving (no gap over 3 s) | 2026-11-30; field report Dec 2026 |
| Photo accepted but never delivered | Retry once after releasing AI voice mode; drop late photos for 12 s | 2026-11-29 |
| Stale photo attached to the next question | Late-photo window; fresh buffer per attempt | 2026-11-30 |
| Camera refused right after the wake word | Glasses in AI voice mode: release with mode 11, wait (300 ms in source, ~700 ms per field report) | 2026-11-29 |
| Camera button stops reporting photos | AI voice mode was never released after an answer: always send mode 11 at the end of a turn | Source |
| Glasses beep mid-answer | AI speak indicator modes; leave them off | 2026-11-25, M02 |
| Mode refused with current mode `-1` | Two mode requests overlapping; retry after ~150 ms | 2026-11-29 |
| Every refused photo says "battery low" | At or below ~20 %: ask once, then explain | Source |
| Mic stream stalls | First heartbeat sent late; send at once, then every 3 s | 2026-11-29 |
| Spoken words cut by the shutter | Camera firing while the wearer speaks garbles the audio; wait ~300 ms after the shot before listening | 2026-11-30 |
| Hotspot disappears | Not joined within ~32 s: join before anything else | Source |
| iOS refuses to join | No Hotspot Configuration entitlement, or app in background; mark Wi-Fi unavailable for the session | 2026-11-25, iPhone 13 |
| Entering transfer mode for nothing blocks the next AI photo | Do not enter transfer mode unless a join is possible; leave it in a `finally` | 2026-11-25 |
| AI photo refused right after leaving transfer mode | Wait ~2 s after exit | Source |
| Server not ready after join | Retry the list every 2 s for 30 s | Source |
| SDK IP reported rotated | Try both octet orders | Source |
| Wrongly dated filenames | Sync time on every connection | Field report |
| Short reply frames | Bounds-check `len`; read `02 <type>` with no fields as a set acknowledgement (§4.2.2) | Field report, BV100; SDK |
| Slow link (~4 KB/s) after toggling the phone's Bluetooth | Allow ~11 s for 36 KB; extend while blocks arrive | 2026-11-30 |

---

## 9. Models and firmware

From the source material:

- **M02** (`M02_xxxx`): the main iOS test unit (iPhone 13, 2026-11-25; iPhone 16e, 2026-11-30). Not gated.
- **M02S / A02S** (`M02S_xxxx`, `A02S_xxxx`), 2026-11-21.
- **AM01CY** (`CY 01_xxxx`), firmware 2.00.10; V2.2 builds around 2.20.10 behave the same for Wi-Fi.
- **AQC sub-family**: M08T (`AQC14M08_…`), AIMB-G2 Pro (`AQC01G2PRO_…`), three of three AQC units misdetected
  by services alone (2026-11-30).
- **C11M10A** firmware: 5 GHz hotspot.
- **BR22**: source of the `09 ff <reason>` error form.

From field reports (not reproduced by us):

- M02 (iPhone 16e, Dec 2026).
- M02S / A02S_V3.4: BLE firmware `A02S_3.40.00_260601`, Wi-Fi firmware `WIFIA02S_3.00.07`.
- A02S_V1.0 / YJ02: BLE firmware `A02S_1.00.37_261016`, "model 9" — **gated** (§2.3).
- W610 variants: `AQC01W610…`; `AM01SPW_V1.0` with Wi-Fi firmware 7.00.00 series and BLE firmware
  `1.00.04_260920`; names `W610_xxxx`.
- BV100: BLE name `BV100`, firmware 1.00.19.
- `A2C_xxxx`, W600.
- Not this family: DPVR G5 (see the contradiction in §1.3).

---

## 10. Field report (hardware-measured by another client), 2026-12-13

Measured by another client on its own hardware, not by us. Where it disagrees with earlier sections, both
readings are kept here and our implementation (Plan IG) takes the tolerant one. Numbered as received.

1. **Control acknowledgements.** An acknowledgement whose status bytes are `FF FF` was the normal answer to
   accepted commands. A well-formed acknowledgement echoing the requested mode means "acknowledged",
   whatever its status. Only the one-byte payload `03` is LOCKED. Find-device was acknowledged `ff ff` and did
   nothing, so `ff ff` means "acknowledged, outcome unknown". *Against §4.2.2*: the SDK reads a non-zero
   status as "not handled". Implementation: both readings are exposed (`ModeAcknowledgement.sdkReading` and
   the raw status and current-mode bytes); no capture is ever failed on an acknowledgement alone.
2. **Every `0x41` payload starts `02`.** *Against §4.7*, which suggested trying `01 04` for media counts
   first: the media-count read is sent as `02 04`. A `0x41` payload not starting `02` is refused at the write
   path.
3. **Reassembly.** `0xBC` begins a frame only when none is in flight. Resynchronise only when idle, on a stale
   partial (2 s), or on an announced length over 4096. *Agrees* with §3.3. Added: bytes seen while idle are
   skipped up to the next `0xBC` (and shown in the frame log as unframed). Tested with a continuation notify
   that starts `0xBC`.
4. **Photo-ready and blocks.** Photo-ready payload `02 00 NN 01 00`: `NN` only means "a photo exists", not a
   size or count. Block request `01 idxLo idxHi`; reply `01 cntLo cntHi idxLo idxHi` + body, 1013-byte bodies.
   Quality 2 gave 512×384, about 22 KB; 60–90 ms per block. That client waits 6 s for photo-ready and 1.5 s
   per block with up to 3 re-requests of the same index, capped at 200 blocks. *Against §4.3 A*: the source
   waits 4 s and 2 s per block with up to 4 resuming attempts. Implementation: 6 s; 1.5 s per block, three
   re-requests of the same index, one outstanding request at a time; one retry from block 0 into a fresh
   buffer; 200 blocks and 4 MiB caps.
5. **Plain shutter.** `02 01 01` was acknowledged but stored no photo on AM02 firmware 1.20.00. *Against §4.3
   A step 3*, where the quality command alone took no photo on an M02. Implementation: two named strategies,
   `aiPhotoOnly` (default: `02 01 06 q q` and nothing else) and `qualityThenShutter` (the source's order),
   switchable on the diagnostics screen.
6. **Connection order.** Subscribe to notifications (CCCD) before any write; wait for discovery to settle
   (4 s with no discovery callback); debounce duplicate connects (a second connect opened a second GATT
   session); pace requests 150 ms apart; open with version, time sync, capability, media count (`02 04`),
   battery. Write without response if the characteristic offers it, else with response. Log
   `maximumWriteValueLength`: at least 49 was needed for audio and 106 for the version reply. *Against
   §2.3 consequence 3*, which suggested re-probing a lock with the AI-photo quality command: on iOS that
   command shoots (§4.3 B), so the re-probe is the media-count read instead.
7. **Short request forms.** Version `01`, battery `01`, capability `01`, heartbeat with an empty payload
   (`bc 45 00 00 ff ff`, answered with one byte) all worked. *Beside* the SDK forms (§4.4, §4.5, §4.10), which
   stay the default; parsers accept either reply; the short forms sit behind a diagnostics toggle. Battery is
   `[level, charging]`. Version replies were 87 bytes; parse defensively.
8. **Microphone sequence.** `0x73 03 01`, then `0x59` frames, then `0x73 0a 01` about 5 s later. Each `0x59`
   frame carries one or n×40-byte packets. Never trim zeros or deduplicate packets. New event type `0x0A`:
   voice window ended (add to §4.11).
9. **Transfer mode.** No capture while the glasses are in transfer mode. Implementation: an acknowledged
   mode `04` sets it, an acknowledged mode `09` clears it, and a capture in between is refused with a typed
   reason.
10. **Do-not-send.** Opcodes `0x01`–`0x06` and `0xFC` (firmware update), control modes `05`, `0A`, `0E`,
    `0F`. Enforced by type and again at the write path, with a test. No delete-media command is sent; note
    that a Wi-Fi fetch removed a file from one unit.
11. **Names.** `M02_`, `M02S_`, `A02S_`, `CY nn_`, `L801`, `W610_`, `AM01…`, `AM02…`, `AIMB-…`, `BV100`,
    `BV300`, `A2C_`. Hints only; identify by the `DE5BF728` service. Families whose frames start `AB 55` or
    `A5` are not this protocol.
12. **Later phases (not built).** Wi-Fi on iOS worked only over raw TCP pinned to the Wi-Fi interface with
    `Connection: close`; an idle Wi-Fi link dropped after about 40 s unless `02 03` was sent every 10 s; live
    preview needs the phone to own the Wi-Fi Direct group, which iOS cannot do; CoreBluetooth state
    restoration is feasible later.

Choices our implementation made where neither source decides (recorded in Plan IG): settle 250 ms both
between quality and shutter and between photo-taken and block 0; per-attempt cap max(10 s, 3 s + 0.6 s ×
total) up to 30 s; a photo still owed after a capture gave up is waited out (12 s) or its late photo-taken
event is dropped, never handed to the next capture; release of the glasses' voice mode waits 700 ms (field
report) rather than 300 ms (source); mode 7 is sent once, not retried 12 times; a CRC mismatch is logged and
the frame still delivered (§3.2).

## 11. Field report (iPhone client, device logs), 2026-12-13

A third set of readings, from an iPhone client's dated device logs (October to December 2026, M02
family, through the vendor's iOS SDK). Not reproduced by us. Where they disagree with sections above,
both readings stand until a hardware run.

### 11.1 Photo size and time over iPhone Bluetooth

| Quality | Size | Bytes | Arrival |
|---|---|---|---|
| Lowest ("quick") | 320×240 | 9–22 KB | 3.6–6 s |
| SDK AI photo | 512×384 | 25–36 KB | 4–9 s |
| Next up ("clearer") | 640×480 | 33–64 KB | 12–23 s |

A client that needed the photo inside a 6.5 s window lost it 9 times in 13 at 640×480 and 3 in 5 at
512×384. For a conversational turn the lowest quality is the only one that arrives reliably; a higher
one suits a deliberate "read this" capture where the wearer will wait.

### 11.2 Camera against microphone

- The glasses refuse the camera while their microphone stream is open. Confirmed again.
- The stream has to be closed only until the shutter fires (the photo-ready event). One log shows the
  block transfer running with the stream reopened. A later log from the same client shows the
  opposite: reopening at the shutter stalled the transfer (9 of 14 blocks in 17 s). **Unreconciled.**
  We keep the stream closed until the photo is in.
- Take the photo about 400 ms after the wearer stops speaking, and cancel it if speech resumes.
- A photo request sent while another photo's blocks are still arriving cuts that transfer. A loop
  must wait for each photo (15 s cap) before asking for the next.

### 11.3 The glasses' own AI voice mode

- The wake word or AI button is reported as device event `0x03`. While that mode is active the
  glasses reject AI photos.
- Send speech-recognition stop (`02 01 0B`) before acting on the wake event and again after every
  answer. Without it the camera button reported one photo per launch and then went quiet.
- The glasses sometimes refuse to leave the mode and keep streaming their microphone; photos then
  took 11–12 s or stalled (5 of 14). Asking up to three times, 300 ms apart, fixed the logged cases.
- Sending the AI-speak state changes (`0x48`) while a reply is playing cuts the sentence short. Send
  them only outside speech, or not at all, and leave 500 ms after a spoken reply before the next cue.

### 11.4 Audio route

Leaving the hands-free (call) audio route open after listening makes the glasses behave like a
headset in a call: the camera button and wake word stop responding. Play answers over ordinary
Bluetooth audio and release the call route when a turn ends.

### 11.5 Microphone stream with the screen off

iOS does not let a backgrounded app start recording from an audio route, but it does deliver the
glasses' Opus stream over the Bluetooth data link with the screen off. That makes this stream the
only way to hear the wearer from a locked phone on this family. The stream opens with the glasses'
own beep, which a client trims before recognition.

### 11.6 Battery limits for Wi-Fi

The glasses refuse to start Wi-Fi at or below 15 % while not charging, and end a Wi-Fi session at or
below 9 %. A transfer that never sees the hotspot should be explained by the battery reading first.

### 11.7 Shutter sequence

The quality command with non-default quality bytes makes the glasses shoot. The vendor SDK does not
download a photo it did not ask for, which is why a client built on it saw a stray extra picture; a
client that pulls blocks itself, as ours does, simply receives it. This supports AI-photo-only as the
default sequence (section 10).

### 11.8 Pairing and identification

- Before trusting the wearer's choice of family, list the GATT services over a short link: another
  family's service means the wrong backend was chosen; no known service means unsupported glasses.
- Glasses paired only through a third-party app never get the classic Bluetooth bond, so they are
  missing from the phone's Bluetooth settings and carry no call or media audio. The vendor app starts
  a classic scan after connecting. On iPhone the wearer pairs the audio side in Settings.
- The glasses hold one app connection at a time: the vendor's app must be fully closed.
- A VPN on the phone can block the glasses' Wi-Fi link.

### 11.9 Authorisation gate

That client now ships a way to open a gated unit without the vendor's app. We have not adopted it
and this reference does not describe it: section 2.3's policy stands (detect, tell the wearer, never
work around).

