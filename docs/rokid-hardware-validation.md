# RV101 hardware validation

Status — device validation pending. Any glasses build for a real iPhone will do; see
[how it gets into a build](rokid-rv101.md). To confirm the build has the SDK, look for "Rokid
CXR-L SDK" in the app's credits, or check that Rokid's row offers **Connect through Hi Rokid**.
Record the app build, iOS version, Hi Rokid version, RV101 firmware and outcomes.
Use a test scene without people or personal information. Omit callback contents and device identifiers.

## Rokid as the only glasses

- [ ] Start with Meta AI absent, no registered Meta glasses and no saved display choice.
      Pair only in Hi Rokid. Select Rokid during onboarding and connect. Verify the app
      returns from Hi Rokid, reports Connected and never asks for Meta registration.
- [ ] Deny photos, then grant them from Settings. Confirm denied access cannot produce
      a glasses photo. Cancel an authorisation, retry and test with Hi Rokid missing.
- [ ] Select Rokid RV101 as the display backend and enable the HUD. Show a title, body,
      numbered choices, Unicode and updated text. Verify clearing and reopening.
- [ ] With the HUD off, take a glasses-only photo of a target outside the phone camera's
      view. Confirm a fresh, decodable image with correct orientation and a closed
      temporary view. Repeat with an active HUD and check it remains visible.
- [ ] Try a photo prompt, a watch request and “talk about what I see”. Verify the source
      is the glasses. Check voice through the Bluetooth headset during a photo.
- [ ] Trigger a Hi Rokid interruption, resume, switch the glasses off mid-request, cancel
      a photo and disconnect. Check for stale views, hung requests or late photos.
      Reconnect, relaunch, and repeat after the grant expires or is revoked.
- [ ] With a task card on the lens, walk out of range for over a minute and come back.
      Confirm the app reconnects without Hi Rokid and the card is drawn again. Repeat
      with a Hi Rokid interruption, and check a view can be opened over a resumed one.
- [ ] Confirm Hi Rokid returns to the app through the app's own scheme (bundle id plus
      `.rokid`), and that the first view opens with the root node's id set. If Hi Rokid
      shows the approval and the app never hears back, record the Hi Rokid version: an
      older one was reported to open only the callback schemes it declares itself.
- [ ] After approval, confirm the app reaches Connected within 35 s and a card appears.
      If it stays on Connecting, record the glasses firmware: the SDK's own Bluetooth
      link was reported never to become usable on an older SDK.
- [ ] Confirm a photo arrives (WebP from the glasses, JPEG in the app) the right way up.
      Note whether iOS asks for local network access on the first photo.
- [ ] Clear the HUD and show a new card straight away, several times. Confirm each card
      appears (a new session opens once the last has finished closing).
- [ ] Leave Bluetooth off for over 30 s with a card up, then turn it on. Confirm the card
      returns without Hi Rokid. Note what the app says if it asks to connect again.
- [ ] Make a photo fail (cover the camera permission in Hi Rokid, or pull the glasses out of
      range mid-photo). Note whether a picture still arrives afterwards and how long the next
      photo is refused.
- [ ] Cancel a photo, then take another of a different target. Confirm the second photo
      is never the first target.

## Other configurations

- [ ] Select another camera and only the Rokid display. Confirm Hi Rokid accepts the
      `media` scope alone and no camera access is requested. Confirm changing the display leaves
      a selected Rokid camera usable.
- [ ] Switch back to Meta on a separate paired setup and confirm its callbacks still work.
- [ ] Inspect the signed archive for embedded frameworks, callback schemes and privacy
      declarations. Verify no Rokid accessory protocol. Regenerate ordinary and phone-only
      projects and verify that the Rokid SDK and schemes are absent.

Before distributing, confirm with Rokid that the intended app name, bundle ID, callback,
camera and display use, firmware/region and SDK redistribution terms are accepted.
