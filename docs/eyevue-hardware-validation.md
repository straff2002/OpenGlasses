# EYEVUE glasses: hardware check (tester checklist)

For whoever holds a pair of glasses that work with the EYEVUE app, and a build of Avenkin with the glasses
features (not the phone-only store build). Nothing here has been run yet; every step is owed. The protocol is
described in `docs/eyevue-protocol.md` and the plan in `docs/plans/OZ-eyevue-glasses.md`.

Work through the steps in order. When a step does not give the expected result, stop there and send a report:
**What to try › Send report**. You see all of it before it goes. It carries the readings, the last photo
attempts and the frame log, with no photos, sound, names or Bluetooth addresses.

**Where things are:** Settings › Devices & Privacy › Glasses → choose **EYEVUE glasses**. The section there has
**Pair glasses**, **Glasses check** and **What to try**.

| # | Step | Expected | Send back |
|---|---|---|---|
| 0 | Note the model as sold, the firmware the EYEVUE app shows, the iPhone and its iOS version. Charge the glasses above 30 %. Then close the EYEVUE app fully. | | Those facts |
| 1 | Pair glasses, Continue. | The glasses are listed within ten seconds. | The name's pattern, if they are only listed with **Show every named device** on (`E09-` and four characters, say) |
| 2 | Tap them. If iOS asks to pair, allow it. | **Connected** within ten seconds, with firmware and battery. | How long it took, and whether iOS asked |
| 3 | Take a test photo, with no people in view. | A 320×180 picture in about three seconds. | Size and seconds |
| 4 | Take ten more. | All ten arrive, none with a band of noise or a shifted half. | How many failed; whether any looked wrong |
| 5 | Pair the glasses in the iPhone's Settings › Bluetooth. Go back to the glasses screen. | **Voice** says Connected for voice. | If not: which name iOS shows |
| 6 | Choose Glasses Mic, then talk to Avenkin with the phone in another room. | It hears you, and you hear the reply in the glasses. | Which of the two didn't work |
| 7 | Say "take a photo". | It comes from the glasses, and the reply is still heard afterwards. | Whether sound went quiet after the photo |
| 8 | Glasses check › Start the glasses microphone. Talk for ten seconds. | About 50 packets a second, all decoded. | Both numbers |
| 9 | Walk out of range, wait, come back within a minute. | They reconnect by themselves. | |
| 10 | Press the photo button on the glasses. | Nothing happens in Avenkin. | Anything that does |
