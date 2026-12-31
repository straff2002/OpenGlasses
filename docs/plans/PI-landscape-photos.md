# Plan PI — Landscape Photos (the wide part of the upright photo, with the whole one kept)

**Status:** 🚧 P0 built 2026-12-29 (one PR). "Take a photo and save it" built 2027-01-01 (below). The device
pass (P1) and the catalog sync are owed.
**Track:** Glasses. Every build that supports glasses.
**Comes from:** wearers asking for landscape photos and video; the owner chose photos, by a setting and
by voice (2026-12-29).
**Related:** [Plan OX](OX-full-size-photos.md) (the full-size photo this cuts well),
[Plan OV](OV-spoken-commands-in-your-language.md) (the phrase sheets),
[Plan LU](LU-private-conversation.md) (what a private conversation keeps out of Photos).

## Outcome

With **Photo Shape** set to Landscape, or after "take a landscape photo", the photo the wearer took is
landscape in Photos. The whole upright photo is under it: Edit, then Revert, brings it back.

## What the glasses allow (Meta's documentation for 1.2, read 2026-12-29)

There is no landscape setting. The camera gives an upright picture and nothing else:

| Source | Upright | Landscape cut from it |
|---|---|---|
| Full-size photo (flagged builds, Plan OX) | 3024 × 4032 | 3024 × 2268, 6.9 megapixels |
| Video, High | 720 × 1280 | 720 × 540 |
| Ordinary photo | not documented, not measured | the same rule: full width, three quarters as high |

So a landscape photo is a cut. It sees no wider than the upright one. An earlier version of Meta's app
on the glasses sent 4:3 landscape stills; a photo that is wide already is left alone.

## Decisions (2026-12-29)

1. **A setting and a spoken request** (owner). Video, recording and going live are left alone (owner).
2. **4:3, full width, from the middle.** 16:9 would throw away a quarter more. Whether the middle is the
   right place for a camera at the temple is for the device pass.
3. **The uncut photo is never lost.** You can't see the frame when you shoot from the glasses. Photos holds
   one item: the camera's own file, with the landscape version as its edit. If Photos refuses the edit,
   both are saved side by side.
4. **Only the wearer's own photo is cut**, by the same rule that decides full size (Plan OX): the Photo
   button, a temple tap, Siri, the Watch, "take a picture". A photo taken to answer a question is whole.
5. **Avenkin looks at the whole photo**, even of one saved as landscape, so nothing it is asked to read is
   cut off. After "take a landscape photo" the model is told so, or it would call the photo upright.
6. **The setting is for the glasses.** A phone can be turned, so its photo is cut only when the wearer said
   "landscape" and the phone took the photo by itself. One framed on the phone's screen is as framed.

## As built (P0)

- `Services/Camera/PhotoShape.swift`: `PhotoShape`, `PhotoShapeScope` (asked for this once),
  `PhotoShapePolicy` (which photos, where the cut is, what the model is told), `ShapedPhoto` (both
  versions) and `LandscapePhotoCutter` (Core Image, off the main actor; it turns a photo stored on its
  side first and keeps the file's date and camera).
- `CameraService.captureShapedPhoto()` returns both. `capturePhoto()` is the same call and returns the
  photo as taken, so everything that reads a photo is unchanged. The share sheet and the meeting photo
  folder get the landscape one.
- `GlassesPhotoAlbum.savePhoto(_:decoded:)` files the edit in the same change that makes the photo.
- `VoiceCommandParser.isLandscapePhoto`: a photo command that also holds a word from the new
  `photoLandscape` group. Twenty languages, written into the sheets; no native speaker has read them. The
  word for scenery is never enough alone, so "take a photo of the landscape" is an ordinary photo.
- Settings › Connections › Services & Integrations and Capture › Camera, Recording & Streaming: **Photo
  Shape**, Portrait to start with.

**Not covered:** a live conversation (Gemini Live, Realtime, GPT-Live). There the model takes the photo
with a tool, and the setting and the words do nothing.

## Checked on a simulator (2026-12-29)

A small app with this cutter and the same Photos calls, on iOS 26.5, with a plain 3024 × 4032 picture:
Photos took the edit and held one item, shown at 3024 × 2268 with the 3024 × 4032 original under it, and
reverting gave 3024 × 4032 again. It also saves with permission only to add photos. The app's own save,
a real photo and the Revert button in Photos are for the device pass.

## Take a photo and save it (2027-01-01)

From a report on build 858: "take a photo and save it" was treated as a photo to describe. The photo was
saved, but the phone's only model could not look at pictures, so the wearer heard that no working
credentials were found.

- **Nothing but a photo to save** (`VoiceCommandParser.isPhotoToSave`, the sheets' `photoSave` group, all
  twenty languages): the photo is taken and saved, "Photo saved." is the whole reply, and no model is asked.
  Any other word in the request, and it is described as before.
- **The reply is the save's own result** (`SavedPhotoReply`, `CameraService.captureAndSavePhoto`): no access
  to Photos and a failed save each say so. While iOS is asking about Photos for the first time, the reply
  doesn't wait for the answer.
- With a job open the photo goes on the job too. In a private conversation it is saved, as any photo asked
  for by name is.
- **A described photo with no model that can look at it** is `LLMError.noVisionModel`, not a missing key. The
  line says none of the AI models can look at pictures, and that the photo is saved only when Photos has it.
- **The camera starts first.** The launch's "Connecting to Avenkin AI" line plays while the photo is taken
  ([Plan KL](KL-say-why-and-keep-the-tools.md) P4).

Owed on a phone: a photo saved by voice from the glasses, the first question about Photos, and the
introduction playing over the camera.

## P1 — the device pass

1. Set Photo Shape to Landscape and take a photo with the Photo button. In Photos: landscape, right way
   up, and Edit › Revert brings the upright one back.
2. Say "take a landscape photo" with the setting on Portrait. The next photo is upright again.
3. With Full-size photos on: 3024 × 2268, and how much longer it takes.
4. With it off, or in a store build: the size of an ordinary photo, before and after. If the landscape one
   is too small to be worth keeping, say so in the setting's note.
5. Is the middle the right part? Try something across a table, a person standing, and a view.
6. Does Avenkin's answer after "take a landscape photo" describe the scene, and not the shape?

## Owed

- Catalog sync for the setting's two new strings, in its own PR. The note quotes "take a landscape
  photo", so it needs a line in `SpokenPhrasesInAppTextTests` when it goes in, and each translation has to
  quote a phrase from that language's sheet.
- A native read of the `photoLandscape` and `photoSave` phrases, with the rest of Plan OV's.

## Not in this plan

- Landscape video, recording or broadcast. From 720 × 1280 the cut is 720 × 405 at 16:9.
- "Take a portrait photo" for one photo while the setting is Landscape. It also means a picture of a face.
