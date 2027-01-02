# Even G2 glasses: hardware check (tester checklist)

For whoever holds a pair of Even G2 glasses and a build of the app with the glasses features (not the
phone-only build). Nothing here has been run yet; every step is owed. The protocol is described in
`docs/even-g2-protocol.md` and the plan in `docs/plans/OP-even-g2-glasses-family.md`.

Work through the steps in order: each one depends on the one before. When a step does not give the
expected result, stop there and send back what it asks for.

**What never to send back:** serial numbers (the last four characters too), Bluetooth names or addresses,
keys, or a photo of the lens with anything private on it. Also nothing recorded from the Even app talking
to the glasses: we don't use it. The frame log already withholds what the lens shows; do not paste
anything it withheld from another tool.

**Where things are:** Settings › Devices & Privacy › Glasses → choose **Even G2 glasses** (or answer the
same question in onboarding). The section there has the status with **Connect** or **Disconnect**, **Pair
glasses** (notes, scan, connect, test card, tap), **Glasses check** (each temple's link; the frame log is
under the "Frame log" disclosure), **What to try** (a tick list ending in Send report) and **Forget
glasses**. The glasses have no camera and no speaker: photos use the iPhone, and you talk and listen
through the phone or earbuds.

A report from **What to try** › **Send report** carries the link, both temples, the last commands and the
last 80 lines of the frame log. Send one after any step that fails.

## 0. Before you start

- Charge the glasses, take them out of the case and unfold them.
- Check once that they work with the Even app, then close it fully (swipe it away in the app switcher).
- Note: the firmware the Even app shows, the iPhone model and the iOS version.

**Send back:** those three facts.

## 1. Both temples are found and matched

Choose **Even G2 glasses**, open **Pair glasses**, read the notes and tap **Continue**. Allow Bluetooth if
the iPhone asks.

**Expected:** within about 20 s one row appears, "Even G2 glasses ending in" and four characters that match
the end of the serial number. One row, not two.

**Send back:** how long it took, how many rows appeared, and whether the four characters matched (yes or
no, not the characters). If nothing appeared, the message shown, and a report: it says whether another app
still holds the glasses.

## 2. Each temple signs in

Tap the row. If the iPhone asks to pair, accept; it may ask once for each temple.

**Expected:** "Connecting…", then the test card section within about 15 s. **Glasses check** then shows
**Signed in** for both temples, and a write size for each.

**Send back:** how many times the iPhone asked to pair, how long it took, and from **Glasses check** each
temple's link, sign-in and write size line, and any last failure. A report if either temple failed.

## 3. The test card draws in both lenses

Tap **Show the test card**.

**Expected:** the card appears in both lenses and is readable, with nothing cut off or out of line.

**Send back:** what each lens showed, where the text starts and ends on the panel, and whether the app
said the card was up while a lens was empty (or the other way round).

## 4. A temple tap arrives

With the card up, tap one temple once. Then open **Glasses check**, show the card again and try the other
temple, a double tap, and a swipe each way.

**Expected:** the pairing screen says the tap arrived. **Last temple input** names each one after that.
One tap shows in the frame log from one temple or from both; the app counts it once.

**Send back:** for each temple, which of the four arrived and under what name, whether a double tap closed
the page, and a report made right after a single tap.

## 5. An answer pages

Switch the in-lens display on in the glasses settings if it is off. Ask the assistant for something that
takes a few paragraphs, and move through its pages with the app's own controls.

**Expected:** the answer appears a page at a time, with no page left over from before.

**Send back:** how long after the reply the first page appeared, how many lines fit, whether any line was
cut at the right-hand edge, and a report if a page never came.

Then show one long text, a full screen of long lines (more than about 250 characters). It goes to the
glasses in several packets.

**Expected:** all of it draws, to the last line.

**Send back:** whether it did, and a report either way.

### The blank lens between answers

Clear the lens (**Glasses check** › **Clear the lens**) and wait two minutes. The app keeps an empty page up
for the first minute, then takes it down.

**Expected:** the lens looks blank throughout. We don't know whether the glasses' own screens can be
reached in the first minute.

**Send back:** whether anything showed (a frame, a cursor), whether the glasses' own screens could be opened
in the first minute and in the second, and whether the next text appeared after each.

## 6. Five minutes, then the phone locked

Leave something on the lens and the app open on the phone, with the phone awake, for five minutes.

**Expected:** the text stays up and the status still says **Connected**.

Then, with the app listening for its wake word, lock the phone and leave it for five minutes: once with
something on the lens, and once with the lens blank for the whole time. Unlock it and look at the status.

**Expected:** still **Connected**, with nothing on the lens blinking, and **Reconnects tried by the app** in
the report unchanged.

With the phone still locked and in a pocket, walk out of range until the lens goes blank and come back within
a minute.

**Expected:** the connection returns without touching the phone. If the app isn't listening, iOS may put it to
sleep and the connection then waits until the app is opened.

**Send back:** whether the text blinked or went, the status after each five minutes, whether the link came back
with the phone locked and how long it took, whether the app was listening, and a report.

## 7. Text brightness

Show the test card from **Glasses check**, go back to Devices & Privacy › Glasses and move **Text brightness** slowly from one end to
the other and back. Leave it at 2, then ask for something new to be shown.

**Expected:** the card changes at each step without going away, and the new text comes up at the same brightness.
We don't know whether the lowest step can still be read.

**Send back:** how many different levels you can tell apart, whether the lowest can be read indoors and out,
whether anything blinked or went, and a report.

## 8. The Even app takes the glasses back

With the test card up, tap **Disconnect** and time how long the card stays on the lens. Then open the Even
app.

**Expected:** the card goes by itself within a few seconds. The glasses connect to the Even app as they normally do, with nothing to pair again. Then
close it fully and tap **Connect** here: both temples come back.

**Send back:** how long the card stayed, whether the Even app needed anything, whether **Connect** worked, and what **Connect** does
while the Even app is still open.

## 9. Whose wake word answers

With the glasses connected here, say the glasses' own wake word, then this app's.

**Expected:** we don't know. This app doesn't touch the glasses' own assistant.

**Send back:** which assistant answered each, whether the glasses' own assistant replaced what was on the
lens, and whether switching its wake word off in the Even app stopped it.

## 10. Losing one side

With both temples connected and the test card up, put one temple out of range or let it go flat, if you
can do it safely.

**Expected:** the lens goes blank on the other side, and the status says **One side connected** and names
the missing temple. The app tries again by itself, 2, 5, 15, 30 and 60 s after each failure, then stops.
With both close again within that time, the missing one comes back without a press; after it, **Connect**
brings it back.

Then walk away from the phone with the app open until the status changes, and come back within a minute.
Do it once more and stay away for five minutes.

**Expected:** the first time the link returns by itself. The second time it waits for **Connect**. After
**Disconnect** it never returns by itself.

**Send back:** what the status said each time, how long each return took, whether what was on the lens came
back, whether **Connect** worked, and a report.

## 11. As a display beside other glasses

Only if you also have camera glasses: choose them under Which glasses, then choose EVEN G2 as the display
in the display settings.

**Expected:** photos come from the camera glasses and text appears on the Even G2 lens.

**Send back:** whether both worked at once, and a report.

## 12. The glasses' clock

While connected here, look at the time on the glasses' own screen, if it can be reached. Compare it with the
phone's.

**Expected:** we don't know. The app sends the time and the time zone when it connects.

**Send back:** whether the glasses showed the right local time, and if not, by how much it was off and your
time zone's offset from UTC. Only note it: nothing needs changing on the glasses.
