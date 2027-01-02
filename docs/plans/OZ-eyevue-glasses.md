# Plan OZ — EYEVUE Glasses (a second maker's camera glasses, connected from this app)

**Status:** 🚧 P0 and P1 built 2026-12-26, in one PR: EYEVUE is a choice under "Which glasses", with pairing,
small photos over Bluetooth, voice through the iPhone's Bluetooth audio, Glasses check (which can also count the
glasses' own microphone packets), What to try, the session card's pill and a report section. Unit tests only,
against published example frames. **Not run on glasses by us**: we own no pair. The new strings are not in the
translation catalog yet. Owed: a first pass on a real pair ([checklist](../eyevue-hardware-validation.md)).
**Since 2027-01-02** a lost link is also tried again with the phone locked, by the shared HeyCyan rules.
**Owner decision, 2026-12-26:** the plan, the voice link and small photos, as one PR. No photos over the
glasses' Wi-Fi.
**Track:** Glasses. Every glasses build, the App Store version included; the phone-only build has none of it.
**Comes from:** a user who could see their EYEVUE glasses in the HeyCyan scan and could go no further, and
[Plan CQ](CQ-third-party-glasses-backends.md)'s amendment of 2026-12-13 (item 5), which recorded this second
platform and left it unscheduled.
**Related:** [Plan IG](IG-heycyan-glasses-backend.md) (the pattern this follows), [Plan OC](OC-glasses-family-choice.md)
(one answer to "which glasses"), [Plan MF](MF-android-xr-glasses.md) (voice through a Bluetooth headset).

## Outcome

Someone with EYEVUE glasses picks "EYEVUE glasses", closes the EYEVUE app, pairs from this app and sees a test
photo. After that, "take a photo" uses the glasses, and talking works through them once they are paired as a
headset in the iPhone's settings. Whatever goes wrong is in the support report.

And someone who picks the wrong maker is told so. Before this, any other glasses connected as HeyCyan ended at "Pair again
and pick your glasses from the list", which sent them round in a circle.

## What the glasses offer, and what we use

| | Over Bluetooth | Used |
|---|---|---|
| Photo | 320×180 JPEG, about 3 s, nothing stored on the glasses | Yes |
| Battery, versions | Yes | Yes |
| Playback | Ordinary Bluetooth audio | Yes, through iOS |
| Microphone | Ordinary Bluetooth audio (not confirmed on an iPhone), and a separate stream over the app's own link | The first, through iOS. The second only in Glasses check |
| Full-size photo, stored media, live video | No: only over the glasses' own Wi-Fi | No |

320×180 is enough to say what is in front of someone, and not enough to read small print. The screens
say the photos are small.

## Decisions

1. **A family of its own**, not a kind of HeyCyan: the frames, commands and photo transfer have nothing in
   common. The parts that are about any link (which link is open, when a lost one is tried again, the state of
   Bluetooth, the Opus decoder, withholding identifiers) are shared with it as they are.
2. **The service decides.** A name only sorts the scan list. Glasses without service `AA12` are "not recognised",
   and when what they do have belongs to another family the app knows, it names that family. The same in reverse
   for HeyCyan.
3. **An allowlist.** `EyevueCommand` can express eight commands. The write path checks the byte again. Factory
   reset, firmware, "download finished" (which can delete media) and Wi-Fi are not expressible.
4. **Never a damaged photo.** A block the glasses sent twice is removed; anything that still isn't the announced size
   and a whole JPEG is thrown away and taken once more, then reported as failed. So is one that could be repaired in
   more than one way (2026-12-27): a flat part of the picture can look like the block sent twice, and taking the
   wrong one out leaves a photo of the right size with the wrong picture in it.
5. **Voice is iOS's.** The glasses' audio name is the name the scan shows, so pairing remembers it (on this phone
   only) and "Glasses Mic" uses the device with exactly that name. No name pattern was added to
   `MicRoutePolicy`: the names are short codes, and a pattern would sooner or later claim someone's earbuds.
   If the name differs, the wearer picks the device from a list, as with other Bluetooth glasses.
6. **The camera and the Low Energy microphone are kept apart**, as with HeyCyan glasses. Whether they can run together
   is not settled by what others measured.

## Phases

- **P0, the core (built).** `Services/Glasses/Eyevue/`: frames and their assembler for both channels, commands,
  replies, the photo and its repair, and the session, capture, microphone and pairing machines. All pure, with time passed in.
- **P1, the glasses choice (built).** The Bluetooth transport, the session, the camera backend, the screens, the report
  section, the wrong-family message, the checklist.
- **P2, after a real pair.** Whatever the checklist shows. Then the glasses' own microphone in the voice loop, if the
  iPhone turns out to get no hands-free microphone from them: the stream is there and measured clean by
  others, and needs an end-of-speech rule of our own.
- **Not planned:** anything over the glasses' Wi-Fi (full-size photos, stored media, live video), firmware updates, settings
  and gestures.

## What could be wrong

Everything here was written from others' descriptions. The likeliest surprises, each of which the report
shows: a model that names its services differently; a pairing alert from iOS during the first connect; a
firmware whose announced photo size is wrong in a way the repair doesn't know (the attempt says
"damaged", with the sizes in the log); and sound that plays but gives the iPhone no microphone.
