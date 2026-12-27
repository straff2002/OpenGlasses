# Plan OX — Full-Size Photos (the original file kept, and the glasses' whole camera in a flagged build)

**Status:** 🚧 P0–P1 built 2026-12-25 (one branch, one PR). P0 is in every build. P1 is in flagged
TestFlight builds only, and no CI build compiles its channel; P2, the device pass, is owed.
**Its switch starts on since 2026-12-27** (owner), before that pass. See *As built*.
**Track:** Glasses. P0 every build; P1 behind `AVENKIN_DAT_EXPERIMENTAL=1` (Plan
[JV](JV-dat-experimental-testflight-lane.md)).
**Comes from:** a beta tester, 2026-12-25: photos saved through Avenkin are lower quality than the
ones Meta's own app saves.
**Related:** [Plan JV](JV-dat-experimental-testflight-lane.md) (the flagged lane, which had left this
API out), [Plan OD](OD-capture-button-to-talk.md) (the other feature of that lane that is off until a
device pass), [Plan OI](OI-experimental-sections-and-the-meta-review-build.md) (where its switch is),
[Plan LU](LU-private-conversation.md) (what a private conversation keeps out of Photos).

## Outcome

Every photo Avenkin saves to Photos is the file the glasses sent, not a copy of it. On a flagged
TestFlight build with **Full-size photos** switched on, a photo the wearer takes themselves is the
largest the glasses' camera can give (3024 × 4032 in Meta's reference). A photo Avenkin takes to
answer a question is as quick as it was.

## What was wrong (checked 2026-12-25, `main` @ `a3d9c29`)

Two losses, one after the other:

1. **The still comes from the running video.** `MetaCameraBackend.capturePhoto()` asks the `Stream`
   for a photo. That works while the video runs, and is limited by it.
2. **The file was made again on the way to Photos.** `CameraService.saveToPhotoLibrary` decoded the
   JPEG to a `UIImage` and saved that, so Photos encoded it a second time and dropped what the file
   said about itself (when it was taken, with what).

The toolkit we pin (1.2.0) has a second still capture, on the camera and not on its stream, with a
resolution and a quality to ask for. Meta marks it [Experimental], so an app that uses it cannot be
published.

What its interface, Meta's skill notes and Meta's BirdSpotter sample say about it:

- It cannot wake a camera that is off. Started on a cold camera it stays at `starting`.
- It is refused while video runs. The stream has to be stopped, and to have reached `stopped`.
- It has no state to read and its publishers replay nothing, so they are listened to before `start()`.
- The photo arrives in pieces, with progress. The sample allows 15 s for one.
- The sample asks for the video back up to three times.

## Decisions taken (2026-12-25, for the owner to confirm in the PR)

1. **The original file is kept in every build**, for every photo the app files, whoever took it. If
   Photos refuses the file, the re-encoded picture is saved as before.
2. **Full size is for the photo the wearer took**, one Avenkin then describes included. A photo taken
   to answer a question or for a tool stays quick: the video would stop and the answer would wait for
   a picture that is shrunk before it is sent.

   | Route | Size |
   |---|---|
   | Camera button on the preview | Full |
   | The Photo button and the Take Photo quick action | Full |
   | "Take a picture" by voice | Full |
   | Temple tap: take a photo, take one and describe it | Full |
   | Apple Watch, Siri and Shortcuts: take a photo | Full |
   | A spoken question that needs the camera, and "Talk about what I see" | Quick |
   | A photo the model asks for, or a remote request | Quick |

3. **Never in the middle of something.** While recording, broadcasting, in a call or in a live
   conversation, and for anything else that holds the video, the photo is the quick one. The live
   preview pauses for the shot and comes back. The smart camera's follow-up window can wait too.
4. **A photo a private conversation keeps out of Photos is the quick one.** Nobody keeps it, so its
   size is not worth the wait.
5. **A photo, if at all possible.** If the full-size one fails within 5 s, an ordinary one is taken. If
   it fails later, the video frame from just before the shot stands in, because by then the wearer may
   be looking at something else. A slow one is waited for while it is still arriving: up to 12 s
   without movement and 45 s in all.
6. *(Replaced 2026-12-27: on by default.)* **Off by default** (`DATExperimentalPolicy.Feature.fullSizePhotos`). How long a photo takes, and
   whether the video always comes back, wait for the device pass.

## As built (2026-12-25)

**P0, every build.** `GlassesPhotoAlbum.savePhoto(data:decoded:)` hands Photos the bytes through a
`PHAssetCreationRequest` resource. What decides whether a photo is filed is untouched
(`fileCaptureToLibrary`), and so is what the bystander filter covers. A file now keeps what it says
about itself. `LLMImagePreparer` turns a photo that is stored on its side before it shrinks it, and
does not send a HEIC under a JPEG label.

**P1, the parts that compile everywhere** (`Services/Camera/FullSizePhoto.swift`):
`FullSizePhotoPolicy` (which photo, and what stands in), `FullSizePhotoExchange` (one photo: capture
up while the video runs, video aside, shot, wait) over the `FullSizePhotoChannel` seam, and
`PhotoFileFacts` (size and type from the file's header). `CameraService.glassesStill()` chooses.
`WearersPhotoScope` marks the photos that are described as well as kept. `MetaCameraBackend` runs the
exchange on the camera it already holds, so there is no second session, and keeps its stall detector,
reconnect ladder and other captures out of the way until the video is back. If the video does not come
back in three tries, the reconnect ladder takes it like any dropped stream.

**P1, the flagged part** (`Glasses/Experimental/MetaFullSizePhotoChannel.swift`): the only code that
names the SDK's still capture. `DATExperimentalFeatures.start` gives it to
`MetaCameraBackend.fullSizeShutter`, which is nil in every other build. The switch is in Glasses ›
Experimental.

**Guards.** `DATExperimentalGuardTests` bans the capture's types outside the lane's folder and pins
its one configuration, one request and one installation. `FullSizePhotoTests` checks that every route
in the table above is the size it says.

**Compiled by nobody yet.** The generator refuses the flag under CI (Plan JV), so CI never builds the
flagged part. It was written against the 1.2.0 interface and has not been compiled. Its tests
(`MetaFullSizePhotoChannelTests`) run only in a project generated with the flag.

The switch's name and its footnote were translated 2026-12-26.

## P2 — the device pass

Build with `AVENKIN_DAT_EXPERIMENTAL=1 ./Scripts/generate-xcodeproj.sh`, run the tests, put it on a
phone and check Glasses › Experimental › Full-size photos is on. Then:

1. Take a photo from the preview. In Photos, swipe up on it: the size, and whether it is the right way
   up. (Meta's sample leaves open whether the orientation is in the file or beside it. If it is beside
   it, the photo lies on its side and the channel has to write it in.)
2. Time a few, near the phone and a room away. Does Meta's Local Network prompt appear?
3. Does the preview come back each time? And after a photo from "take a picture", with no preview open?
4. Say "take a picture" and wait for the description. Is the wait acceptable?
5. Take one while recording and one in a live conversation: the usual size, and neither is interrupted.
6. Turn the glasses off mid-photo. A photo or an error, not a hang.
7. On a Ray-Ban Display: does the lens come back after it?

The support report's camera lines say what was asked, what arrived (size, bytes, seconds) and why one
failed.

## Not in this plan

- Full size in the App Store copy. It waits for Meta to stop calling the capture experimental; then
  the channel leaves `Glasses/Experimental/`.
- A larger still from the running video. The stream has no such setting.
- The photo shared from the preview's share sheet, which is still a picture and not the file. The file
  says when and with what it was taken, and sharing that is a separate choice.
- The phone's own camera.
