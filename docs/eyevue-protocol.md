# EYEVUE glasses: wire protocol reference (iOS, CoreBluetooth)

Status: reference for an implementation that drives the glasses itself, with none of the vendor's software.
Written 2026-12-26. **Nothing here has been run against hardware of our own.**

## Provenance and confidence

These are facts about bytes on the wire, collected from public descriptions of the protocol and from other
owners' published measurements on real glasses. No code was taken from any of them, and we did not open the
vendor's app. Some of the descriptions say they were made by reading that app; where only such a
description supports a fact, it is marked **Described**.

- **Measured**: seen on real glasses by an owner who published the numbers. Not repeated by us.
- **Described**: stated in a public description of the protocol, with no measurement we know of.
- **Inferred**: follows from two or more facts, never seen stated.

No device addresses, serial numbers, hotspot names or passwords appear here.

## 1. Which glasses

One maker's platform is sold under several names and set up with the EYEVUE app. Names seen in a scan:
`E09-` and `CY03-`, each followed by four hexadecimal digits, and models sold as M98 (**Measured** for the
first, **Described** for the others). This is not the HeyCyan platform: the frames, the service and the
commands all differ (`docs/heycyan-protocol.md`).

A name is a hint. The glasses do **not** advertise their service (**Measured**: the advertised service list
was empty in every reading), so a scan can't be filtered by it, and only connecting shows what they are.

## 2. Bluetooth services

| Service | Characteristics | Role | Confidence |
|---|---|---|---|
| `AA12` | `AA13` write | Commands to the glasses | Measured |
| | `AA14` notify | Replies, pushes and microphone audio | Measured |
| | `AA15` notify | Photo transfer, framed differently (§5) | Measured |
| `180F` | `2A19` read, notify | The standard battery level | Measured |
| `AE00` | `AE01` write, `AE02` notify | Unknown. Probably the Bluetooth chip maker's own firmware channel. **Never touched.** | Measured to exist |

Link advice (**Described**): turn on notifications for `AA14`, then `AA15`, before writing anything; let the
link settle first; send one write at a time with at least 50 ms between them; expect a reply within 2 s. The
glasses may ask iOS to pair, which shows the system's own alert. They talk to one app at a time.

## 3. Command frame

| Bytes | Meaning |
|---|---|
| 2 | `AB 55` to the glasses, `AC 55` from them |
| 2 | Length, big-endian: command + payload + checksum |
| 1 | Command |
| n | Payload |
| 1 | Checksum: the sum of the command and payload bytes, low 8 bits |

Example frames (**Measured**):

- Battery request `AB 55 00 03 17 00 17`, reply `AC 55 00 05 17 38 36 00 85` (86 %, not charging).
- Photo request `AB 55 00 03 22 31 53`.

A frame may arrive split over several notifications, or several in one.

## 4. Commands this app sends

The complete list. `EyevueCommand` has a case for each and no others, and the write path refuses any other
command byte.

| Command | Payload | Answer | Confidence |
|---|---|---|---|
| `59` clock | year − 2000, month, day, hour, minute, second, local time | acknowledged in about 50 ms | Measured |
| `55` versions | none | 7 bytes: Bluetooth `b0.b1.b2`, camera processor `b3.b4.b5`, device `b6` | Measured |
| `64` project | none | 8 bytes: project and customer, 4 ASCII characters each, padded with zeros | Measured |
| `95` abilities | none | 4 bytes, a big-endian mask | Measured |
| `17` battery | `00` | tens, units (low 4 bits of each), then `01` when charging. How 100 % is written is unknown | Measured |
| `22` photo | `31` | `22 01` in 36 to 73 ms, then the photo on `AA15` | Measured |
| `57` microphone on | `00` | audio on `46` until told to stop | Measured |
| `56` microphone off | `00` | none known | Measured |

`22` with payload `30` takes a photo that is stored on the glasses and sends nothing over Bluetooth. This app
never sends it.

### Pushed by the glasses

| Command | Payload | Confidence |
|---|---|---|
| `53` battery | charging, percent as a plain number | Described |
| `45` status | flags: photo, sound recording, video, volume up, volume down, nod, shake, music, worn, import | Measured |
| `42` stored media count | not read | Measured |
| `46` audio | one Opus packet of 40 bytes: 20 ms, 16 kHz, mono; about 50 a second | Measured |

### Never sent

`14` factory reset, `15` clear the connection record, `44` file download finished (it can delete media on
the glasses), `63` and `65` firmware, `39` open the glasses' Wi-Fi, `67` live video, and every settings
or gesture write.

## 5. Photo frame (`AA15`)

| Bytes | Meaning |
|---|---|
| 2 | `52 58` |
| 2 | Length, big-endian: command + payload + checksum |
| 1 | Command |
| n | Payload |
| 1 | Checksum, as in §3 |
| 2 | `58 52` |

Seen (**Measured**): `52 58 00 07 97 00 00 2F B8 02 80 58 52`. The length is 7 (`97`, five payload bytes, the
checksum); the checksum is `97 + 2F + B8 + 02`, low byte `80`; the photo is `2F B8` = 12216 bytes. One public
description names the bytes after `52 58` differently (an address and two checksums). That reading does
not fit this frame; the one above does, and it also explains the full block's 508 bytes
(2 + 2 + 1 + 4 + 496 + 1 + 2).

| Command | Payload |
|---|---|
| `97` start | 5 bytes; the first four, big-endian, are the photo's size. The fifth is unknown |
| `98` block | 4 bytes, big-endian: how many bytes came before; then up to 496 bytes of the photo |
| `99` end | `00` |

The same three command bytes on `AA14` mean something else (voice events), so a frame is read by the
characteristic it came on.

**What comes back:** a JPEG of 320×180, 11 to 20 KB, 2.7 to 3.4 s after the request, of which about 2.2 s
pass before the first block (**Measured**).

**Two faults to undo before the photo is used** (**Measured**):

1. In about one photo in five, on one pair, a block is sent twice. The bytes received are then more than the
   size announced, and one stretch is followed at once by an identical copy of itself. Remove one copy.
   The blocks' own "how many came before" numbers were not reliable enough to find it by. A flat part of
   the picture can look like a repeat too. When taking out different stretches gives different whole
   photos, nothing says which is right, so the photo is thrown away.
2. Some firmware adds up to four `00` bytes after the JPEG's end marker. Trim them, after the repeat is out:
   the block that holds them can be the one sent twice.

A photo that isn't the announced size after that, or doesn't begin `FF D8` and end `FF D9`, is thrown away.
A photo sometimes never comes at all, with no error, so every wait needs a limit. While the glasses' own
Wi-Fi is on, a photo request gets no answer at all (**Measured**). This app waits 6 s for the first block
after `22 01`, and 3 s without it.

## 6. Sound

Two separate paths:

- **Ordinary Bluetooth audio.** The glasses pair in the iPhone's settings like a headset, under the same name
  the scan shows. Playback is **Measured** (from a computer). Whether an iPhone gets a hands-free
  microphone from them is not known to us.
- **The Bluetooth Low Energy microphone** (`57`, `56`, `46`): five-minute runs with no gaps over 60 ms
  (**Measured**). The glasses never say when the speaker has finished; the app has to stop it. No way to
  send sound *to* the glasses over this link is known.

## 7. Not used

Full-size photos, stored media and live video all need the phone to join the glasses' own Wi-Fi. That is
outside [Plan OZ](plans/OZ-eyevue-glasses.md).
