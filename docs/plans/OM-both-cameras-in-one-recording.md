# Plan OM — Both Cameras in One Recording

**Status:** 🚧 P0 built 2026-12-22 (draft PR). CI, a Release build and a recording on real glasses are owed.
**Origin:** the owner, 2026-12-22.
**Related:** Plan [KH](KH-from-capabilities-to-use.md) (the shared phone camera session), Plan
[CP](CP-outbound-frame-privacy.md) (the blur relay).

## What it does

Settings › Capture & Streaming › Recording has **Add Phone Camera** (Off, Phone (Back), Phone (Front))
and **Phone Picture** (a corner, or Half and Half). A video recording then holds the glasses' picture
and the phone's together. The layout can be changed during a recording. Off by default.

## Rules

- **The blur.** Phone frames are never blurred. While Blur Bystander Faces is on none is used, and
  turning it on during a recording takes the phone's picture out on the next frame.
- **The phone locked.** iOS stops the phone camera when the app leaves the screen. A phone picture over
  a second old is not drawn, so the recording carries on with the glasses alone and comes back to both.
- **Who may turn it on.** The wearer's own recordings, from the app or by voice. Not a recording a remote
  agent starts, and not job recordings, job clips or Instant Replay.
- **Permission** is asked for when the camera is chosen in Settings, never by a recording starting.
- **The size of the video** is always the glasses' picture, so nothing changes size part-way through.
- **A live stream** keeps its own Dual Capture. If both run, they share the stream's phone camera.

`TwoCameraRecordingFeed` draws the picture between the blur relay and `VideoRecordingService`, which is
unchanged. It is on the `OutboundFrameConsumer` roster, and the guard on who may take phone frames names it.

## Not built

- P1: a preview of both cameras while recording, with the phone's picture dragged to where it should go.
- P1: the same layouts for live streams.
