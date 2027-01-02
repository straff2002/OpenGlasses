# HeyCyan glasses: hardware check (tester checklist)

For whoever holds a pair of HeyCyan-compatible glasses and a build of the app with the glasses features
(not the phone-only build). Nothing here has been run yet; every step is owed. The protocol is
described in `docs/heycyan-protocol.md` and the plan in `docs/plans/IG-heycyan-glasses-backend.md`.

Work through the steps in order: each one depends on the one before. When a step does not give the
expected result, stop there and send back what it asks for.

**What never to send back:** hotspot names or passwords, Bluetooth addresses, serial numbers, keys, or
photos of people. The frame log already withholds photo and audio contents and hotspot announcements; do
not paste anything it withheld from another tool.

**Where things are:** Settings › Devices & Privacy › Glasses → choose **HeyCyan glasses** (or answer the
same question in onboarding). The HeyCyan section there has **Pair glasses** (notes, scan, connect, lock,
test photo), **Glasses check** (the check screen; the frame log is under the "Frame log" disclosure) and
**What to try** (a tick list ending in Send report). The app's camera follows the choice from the next
launch. The check screen is also linked from the Developer panel.

## 0. Before you start

- Charge the glasses above 30 % (photos are refused at about 20 %, and the glasses say "battery low").
- Pair them in the vendor's own app once, and note whether that app asked you to bind or authorise them.
- Note: the glasses model as sold, the firmware the vendor's app shows, the iPhone model and iOS version.

**Send back:** those four facts.

## 1. Scan

Open the check screen and tap **Scan for glasses**.

**Expected:** the glasses appear by name within about 10 s. If not, turn on **Show every named device**.

**Send back:** the advertised name pattern (for example `M02_` followed by four characters; leave the
four characters out), and whether it appeared only with **Show every named device** on.

Then open the vendor's app until it shows the glasses connected, leave it running, come back and scan again.

**Expected:** we don't know whether the glasses still advertise. If iOS says another app holds them, they
are in the list all the same, without a signal reading.

**Send back:** whether they were listed, whether tapping them connected, and a report: it counts the
glasses another app held when the scan started.

## 2. Connect and identify

Tap the glasses' row. Watch **Link**.

**Expected:** `connecting` → `discovering` → `opening` → `ready` within about 10 s. The **Glasses** section
fills in: Bluetooth and Wi-Fi firmware and hardware strings, battery, a model byte and **Write size**.
If **Link** shows `notThisFamily`, the glasses lack the expected service: stop here.

**Send back:** the final link phase; the four firmware/hardware strings; the battery reading; the model
byte; the write size and type; and the first 20 lines of the frame log (copy them by selecting the text).

Also send a report made at this point. Its **Opening requests answered** line says how many of the five
first requests got any reply. `ready` alone only means they were sent: `0 of 5` is a link that connected and
never talked, and that is worth a report by itself. **Failed writes** should read 0. If the write type is
`withoutResponse`, iOS doesn't say when a write fails, so 0 there proves nothing.

## 3. Lock state

Read **Lock**.

**Expected:** `open`, or `unknown` if no control reply has come yet. If it shows `locked`, the screen shows
the unlock instruction.

If locked: open the vendor's app, let it connect, close it, return, and tap **Check again**. Expected: the
lock reads `open`. Then restart the glasses and check again: we expect `locked` to come back.

**Send back:** the lock state before and after, and whether a restart brought the lock back.

## 4. First test photo (default sequence)

Leave **Capture sequence** on "AI photo only" and **Quality** on 2. Tap **Take test photo** with the
glasses pointed at something without people in view.

**Expected:** a photo appears within about 10 s with its size, kilobytes and seconds, for example
"512×384, 22.0 KB in 5.1 s". If it fails, the message says why (locked, microphone on, not taken,
transfer failed).

**Send back:** the summary line or the error, and the frame log lines from the `0x41` request to the end
of the transfer (block bodies are already withheld).

## 5. The other sequence and qualities

Switch **Capture sequence** to "Quality, then shutter" and take one photo. Then back to "AI photo only"
and take one each at quality 0, 3 and 5.

**Expected:** each photo or a clear error. One of the two sequences may not store a photo on some firmware
(that is what the switch is for).

**Send back:** for each, the summary line or the error, and whether the glasses made a shutter sound twice
for a single tap (they must not).

## 6. Two taps in a row

Tap **Take test photo** twice quickly.

**Expected:** the second waits for the first; both arrive, or the second fails "busy" after 15 s. Never
two photos for one tap, and never the first photo shown again as the second.

**Send back:** what each tap returned.

## 7. Short request forms

Turn on **Short request forms**, tap **Disconnect**, then **Connect**.

**Expected:** the same readings as step 2.

**Send back:** whether version, battery and model still filled in, and the first 20 log lines.

## 8. Microphone

Turn **Short request forms** off again. Tap **Start the glasses microphone**.

**Expected:** a beep from the glasses; **Audio packets** climbs by about 50 a second. Tap **Take test
photo** while it runs: it is refused, saying the microphone is in use. Tap **Stop the glasses microphone**: the
count stops. A test photo right after the stop works.

**Send back:** the packet rate you saw over about 10 s, any "stopped sending audio" message, the refusal
text, and whether the photo after stopping worked.

## 9. The glasses' own voice

Say the glasses' own wake word (or press their AI button) and wait for them to finish. Then take a test
photo.

**Expected:** **Last event** shows the voice activation and then the end of the voice window; the photo
works, or is delayed about a second while the app releases the voice mode.

**Send back:** the events seen and the photo result.

## 10. Losing the link

Keep the app open and the phone awake for these, except where it says otherwise, with HeyCyan chosen as your
glasses.

**Out of range and back.** Start a test photo and, while it transfers, walk out of range or switch the
glasses off.

**Expected:** the photo fails "not connected" within a few seconds and **Link** shows `disconnected`. The
app then tries again by itself, 2, 5, 15, 30 and 60 s after each failure. Come back within a minute: the
link returns without a press, and a new test photo works.

Do it once more and stay away for five minutes. The app has stopped trying, and **Connect** brings the link
back. Then tap **Disconnect** and wait a minute: the link must not come back by itself.

**With the phone locked.** With the app listening for its wake word, lock the phone, walk out of range and come
back within a minute. Then ask for a photo without touching the phone.

**Expected:** the link returns and the photo works. If the app isn't listening, iOS may put it to sleep, and the
link then waits until the app is opened.

**Bluetooth off and on.** With the glasses connected, turn Bluetooth off in the iPhone's Settings (Control
Center only disconnects some accessories), look at the glasses screen, then turn it on again.

**Expected:** the link goes at once and the screen says Bluetooth is off. With it on again the app tries once
straight away.

**Send back:** the photo's error text and how long it took; for each return, whether it came by itself and
after how long; what the screen said while Bluetooth was off; and a report, which counts the app's own tries
apart from your presses.

## 11. The app's camera

Choose **HeyCyan glasses** in Settings › Devices & Privacy › Glasses. If the screen says the app's camera
switches the next time you open Avenkin, quit the app fully and reopen it. Then connect (the glasses section or the card's glasses pill). Then
ask the assistant to take a photo, ask it what you are looking at, or use the app's photo button.

**Expected:** the photo comes from the glasses after a few seconds. Live preview, recording and
broadcasting say the glasses have no live camera feed.

**Send back:** what the assistant said and whether the photo was the glasses' view. Choose Meta glasses
again afterwards, if that is what you use, and relaunch.

## 12. Audio route

With the glasses paired as a Bluetooth headset in iOS Settings, start a voice session in the app.

**Expected:** the app's microphone route names the glasses and the wearer is heard.

**Send back:** the route name the app shows and whether speech was recognised.

## 13. Things other clients reported — confirm or refute

Each of these is a reading from someone else's glasses. Note the model and firmware with each answer.

1. **One app at a time.** With the vendor's app open in the background, does our scan find the
   glasses and does connect succeed? Then force-quit the vendor's app and repeat.
2. **After unlocking.** On a locked unit: open the vendor's app until it shows connected, force-quit
   it, return to the check screen. Does the lock state change to open without restarting the glasses?
3. **Photo times by quality.** Ten test photos at each quality: size in bytes, pixel size, seconds.
   Reported: about 4–6 s at the lowest, 12–23 s at the next.
4. **Microphone then photo.** Start the microphone, stop it, take a photo at once, then again after
   one second. Which succeed, and how long does each take?
5. **Wake word.** Say the glasses' wake word with the check screen open. Which event appears in the
   frame log, and does a test photo work straight after? After 10 s?
6. **Call route.** Take a phone call through the glasses, hang up, then press the glasses' camera
   button. Does a photo-ready event still appear?
7. **Screen off.** Start the microphone, lock the phone for 30 s, unlock. Did the packet count keep
   rising while locked?
8. **Bluetooth settings.** Do the glasses appear in the phone's Bluetooth settings as an audio
   device if they were never paired with the vendor's app?

