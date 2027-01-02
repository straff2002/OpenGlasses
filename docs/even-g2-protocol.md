# Even G2 glasses: what this app sends and expects (iOS, CoreBluetooth)

Status: reference for `Services/Glasses/Even/`. Nothing here has been run against our own hardware.

## Where each fact comes from

Every fact below carries one of two labels:

- **Published**: published by the vendor, in its Apache-2.0 protocol contract and source.
- **Taken from elsewhere**: taken from public permissively licensed work, not in the vendor's material.
  Three facts about what is sent: that the consumer service accepts these commands, the role command, and
  that a heartbeat may go to either temple with or without a page (section 9). Four about how the glasses
  and iOS behave (sections 7 to 9), which are reports from pairs in use and not confirmed by us.

Beside the facts, *our choice* marks what this app does where nothing obliges it, and *assumed* marks what
it relies on without a source, for the first hardware run to settle. No packet capture and
nothing from the vendor's app or firmware was used. No serial number, address or key appears here.

The app speaks to consumer glasses only.

## 1. Finding a pair

| Fact | Source |
|---|---|
| The glasses are two Bluetooth devices, one in each temple. | Published |
| The advertised name contains `_L_` for the left temple and `_R_` for the right. | Published |
| The manufacturer data starts `45 52`, then holds the pair's 14-character serial number. | Published |
| Both temples carry the same serial, which is what makes them a pair. | Published |

*Our choice:* the scan has no service filter, and only the last four characters of the serial are shown
or stored. The rest of it is never logged.

## 2. The service

The three rows below are one fact: the consumer service, and that it takes these commands.

| Fact | Source |
|---|---|
| Consumer service: an identifier ending `5450`, on the base `00002760-08C2-11E1-9073-0E8AC72E…` | Taken from elsewhere |
| Write characteristic `…5401`; notify characteristic `…5402` | Taken from elsewhere |
| This service accepts the commands in sections 4 to 9. | Taken from elsewhere |

*Our choice:* all services are listed, and the one that holds both characteristics is used, preferring
the one ending `5450`. No other characteristic is subscribed to or written.

**Writing.** With a response where the write characteristic offers it, one packet at a time, each after
the last one's acknowledgement (published). Where it offers only writes without a response, those are
used, paced by the phone (*our choice*). Commands are split to the smaller of the two lengths iOS
reports, and a packet carries that less the 8-byte header, up to 255 bytes (published).

A pair that another app holds doesn't advertise, so a scan can't find it. *Our choice:* when a scan
starts, iOS is asked how many such temples it holds, and the number goes in the support report.

## 3. The frame

```
AA  type  sequence  length  total  serial  service  flags  body…  crcLo crcHi
```

| Field | Meaning | Source |
|---|---|---|
| `AA` | Start of every frame | Published |
| type | `21` from the phone; `12`, `14` or `15` from the glasses | Published |
| sequence | One number for all packets of a message | Published |
| length | Bytes after the 8-byte header, the CRC included; 255 at most | Published |
| total, serial | How many packets the message has, and which this is, from 1 | Published |
| service | `80` device settings, `E0` the lens | Published |
| flags, bit 0 | Sent by the glasses unasked | Published |
| flags, bits 1–4 | Result code; anything but 0 is a refusal of the request with that sequence number | Published |
| flags, bit 5 | Set on lens and clock requests (`20`); sign-in sends `00` | Published |
| flags, bits 6–7 | Never set | Published |
| CRC | CRC-16/CCITT-FALSE of the **whole** message body, on the last packet only, low byte first | Published |

The body is protobuf. Field 1 is the command and field 2 a number from 1 to 255 (the "magic") that the
answer repeats (published). A message holds at most 32,768 bytes; a split message that isn't complete in
3 s is dropped, and at most four are gathered at once for each temple (published).

## 4. Sign-in (service `80`, flags `00`, both temples)

| Step | Source |
|---|---|
| Send command 4 with field 3 = `{1: 1, 2: 3}`; 3 says the phone is an iPhone. | Published |
| The temple answers with command 4 and our magic: the command was received. | Published |
| It also sends command 4 unasked, with field 3 = `{1: 1}`: the sign-in is done. | Published |
| Both are needed, in either order, within 3 s. | Published |

*Our choice:* on a pair new to the phone the left temple connects first, and the right one once the left
has been subscribed to, so that iOS never asks two pairing questions at once.

## 5. The role (service `80`, flags `00`, right temple)

Command 5 with field 4 = `{1: 1}`, after both temples have signed in and before anything is drawn.
**Taken from elsewhere.** No answer is waited for: the write's own acknowledgement ends it. *Our choice:* without one in 3 s it is
sent once more, and a second time without one ends the connection.

## 6. The clock (service `80`, flags `20`, right temple)

Command 128 with field 128 = `{1: seconds since 1970, 2: time zone in quarter hours}`. The answer's field
3 is 0 for success. Published. *Our choice:* a refusal, or no answer, is recorded and the connection
carries on, since a page needs no clock.

## 7. The page (service `E0`, flags `20`, right temple)

The panel is 576 × 288, and every page command goes to the right temple only (published). *Assumed:* the
glasses put the page on both lenses themselves. The app puts up one
text container, 528 × 240 at (24, 24) with 8 of padding, the vendor's own one-container layout.

| Command | Request | Answer | Success |
|---|---|---|---|
| Create the page | 0, field 3 | 1, field 4 | result 0 |
| Update its text | 5, field 9 | 6, field 10 | result 8 |
| Rebuild it (not sent) | 7, field 7 | 8, field 8 | result 6 |
| Take it down | 9, field 11 | 10, field 12 | result 10 |
| Heartbeat | 12, field 14 | 13, field 15; some firmware answers 12 | result 12 |

All published, as are these limits:

- 999 bytes of UTF-8 text when the page is created, 1,999 in an update. A longer first text is created
  short and finished by an update.
- 3 s for each answer.
- How bright the text is, 0 to 4 (`textColor`): field 14 of the container, field 6 of an update. Left out, a
  new page is drawn at 4 and an update keeps the page's.
- A heartbeat 5 s after the answer to the page's creation, then 5 s after each heartbeat's answer.
  Updates don't put it off.

*Assumed:* the glasses take a page down by themselves once the heartbeats stop, after a time we don't know.

*Taken from elsewhere*, reported and not confirmed by us:

- A refused text update means the glasses have closed the page.
- Several rounds in a row of taking the page down and creating another can make the glasses drop the
  connection.

*Our choice*, all of it:

- One command at a time, and only the latest text is sent.
- Empty text is never sent. A cleared lens is an update with one space, and so is an empty row with
  another after it.
- A cleared page is kept, heartbeats and all, for 60 s, then taken down. After taking one down, the next
  is created no sooner than 300 ms later.
- The wearer chooses the brightness, shown as 1 to 5. It is sent only when it differs from what the page has, so
  nothing names one until it is changed. If a command that names one is refused, none does for the rest of that
  connection, and the text goes up without it.
- After a refused update the page is created again with the wanted text, at most once in 1.5 s and twice
  for one text. A page whose creation is refused waits for something new to show.
- No answer in 3 s: a text, a creation and a take-down are each sent once more. A second silence means
  the page is gone for a text, ends the connection for a creation, and for a take-down means only that
  the page counts as down: the connection stays. The third heartbeat in a row with no answer ends the
  connection; any answer starts that count again.

## 8. Temple input (service `E0`, flags bit 0 set, either temple)

Command 2, field 13. Inside it, field 2 is input on the text container and field 3 is a message about the
page. The type is 0 for a tap, 1 swipe up, 2 swipe down, 3 double tap; for the page, 6 is an abnormal
exit and 7 an exit. Published. An event that names another container or page is ignored.

*Taken from elsewhere*, reported and not confirmed by us: an exit may carry no page identifiers.

*Our choice:*

- An exit that names no page is taken for ours when a page is up, unless a page went less than 1.5 s
  before: then it is the same news again.
- A page the glasses closed is not put back until there is something new to show.
- The same input from the other temple within 100 ms is the same gesture, and is dropped.

## 9. Connecting and stopping

| Step | Limit | Source |
|---|---|---|
| Connect | 15 s | Published |
| Find the service | 3 s | *Our choice*, the vendor's limit for a command |
| Subscribe | 3 s | *Our choice*, the same |
| Subscribe, on a pair new to the phone | 30 s, for iOS's pairing question | *Our choice* |
| Sign in | 3 s | Published |

*Our choice:* connected means both temples. If one goes, the page is taken off the
other. The first thing to show after the app starts may connect the remembered pair once. The app connects
with the phone locked too, for as long as iOS keeps it running (`bluetooth-central` background mode, 2027-01-02).
There is no state restoration: a link doesn't outlive the app.

*Taken from elsewhere*, reported and not confirmed by us: with the app in the background, iOS closes a link
that has carried nothing for about 50 s, each temple's by itself. *Our choice:* once the pair is ready, each
temple is sent a heartbeat (section 7) every 10 s, the right one only while it has no page. Nothing waits for
the answer, and a refusal or a silence changes nothing. The vendor sends heartbeats to the right temple only;
that the left one takes them, and the right one without a page, is *taken from elsewhere*.

*Our choice:* a pair that has connected before, and is the display in use, is tried again after an
unexpected loss: 2, 5, 15, 30 and 60 s after each failure, then only on a press. Both temples ready starts
the count again. Locking the phone changes none of it. Coming back to the app, or Bluetooth coming back, makes one try at once. Nothing is tried
after the wearer disconnected or forgot the pair, after a refused sign-in, or with Bluetooth off.

## 10. Not used

The brightness of the glasses' own panel, their microphones, their own wake word, notifications, dashboard, widgets, firmware updates and
images on the lens.
