# Rokid RV101 on iPhone

Rokid glasses connect through Rokid's CXR-L iOS SDK. A wearer needs Hi Rokid and compatible glasses. Meta AI,
a Meta account and a connected Meta pair are unnecessary for the Rokid path. The glasses
edition still includes Meta support for people who select it.

## How it gets into a build

Rokid glasses are part of every glasses build, like the other glasses families (owner decision,
2026-12-23). Generating the project is enough:

```sh
./Scripts/generate-xcodeproj.sh
```

The generator runs [prepare.sh](../Scripts/rokid/prepare.sh), which checks each archive's
SHA-256, unpacks RGCxrClient 1.1.1 and builds RGCoreKit 0.0.2 and CocoaLumberjack 3.9.1 for iOS
into the ignored `.generated/rokid/Frameworks`. Nothing of Rokid's is committed. A cold run
downloads about 2 MB and takes about ten seconds; after that the frameworks come from a cache
in `~/Library/Caches/Avenkin/rokid`, so a new worktree needs no network. `ROKID_ARCHIVES` names
a folder of archives already on disk.

| Setting | Result |
|---|---|
| unset | Rokid is included. If the SDK can't be prepared (no network on a cold run), the generator says **ROKID GLASSES LEFT OUT** and carries on without it. |
| `AVENKIN_ROKID=1` | Included, or the generation fails. Use it for a build that goes to testers. |
| `AVENKIN_ROKID=0` | Left out. |
| GitHub Actions | Left out unless asked: those jobs build for the simulator. |
| `OPENGLASSES_PHONE_ONLY=1` | Never included; the artifact check fails on any trace of it. |

In a build without the SDK, Rokid can still be chosen and says it can't be connected.

**Simulator.** Rokid ships the SDK for a real iPhone only. The [build spec](../project.rokid.yml)
leaves the three frameworks out of a simulator build's link and embed phases, and the one file
that names the SDK compiles to nothing there. So the code that talks to the SDK is compiled only
by a device build: GitHub's CI does not compile it. A Release device build of the whole app
passed on 2026-12-23 with the three frameworks embedded; repeat one after any change to
`RokidSDKClient.swift` or an SDK bump.

**Info.plist.** The app's own `Info.plist` registers the callback scheme, the bundle id in lower
case followed by `.rokid` (Rokid asks for one no other app uses; the SDK's default, `cxrl`, is
shared by every app built from its sample), and lists `rokidai` among the apps it may look for,
which the SDK needs to find Hi Rokid. iOS answers that question for fifty schemes only and the
list was full, so `alipays` gave up its place: Alipay is now looked for by its `alipay` scheme
alone. There is no Rokid ExternalAccessory protocol. The phone-only product strips both entries.

## Use with Rokid alone

1. Pair the RV101 in Hi Rokid. Select Rokid glasses in onboarding or Settings → Devices &
   Privacy → Glasses. Tap **Connect through Hi Rokid** and allow camera access for photos.
2. Turn on the in-lens display. The default for a new Rokid wearer is **Rokid RV101**.
   If another display was previously chosen, change it under Display Backend. Display selection remains independent of the camera. With another camera
   selected, connecting the display asks Hi Rokid for the `media` scope only, because it refuses an empty list.
3. Use a still photo action. Voice uses the iOS Bluetooth headset route. Live video,
   native microphone access and on-glasses button events are outside this integration.

## Implementation and release checks

`RokidSDKClient` is the sole vendor adapter. `RokidSession` owns a single link and Custom
View shared by the camera and HUD. It requires explicit authorisation, consumes
its own callback before Meta routing, and requires an authenticated connection.
The HUD sends a layout then text changes. A photo waits for a started view and closes
the view it opened. Selecting another camera leaves an independently selected HUD intact.

The glasses answer a photo with WebP; `RokidPhoto` turns it into the JPEG the rest of the app
expects and refuses anything else. The layout's root node carries `"id": "root"`, which Rokid's
schema requires.

**What the SDK sends.** Read before it was linked (2026-12-23): the RGCxrClient binary names no
host and makes no web request, and RGCoreKit's source has none. It asks Hi Rokid on the same
phone for approval (bundle id, app name, access asked for) and talks to the glasses over Bluetooth
and a local connection for photos. Its debug logging is never switched on. Repeat the check on
every SDK bump. In a build that contains them, the credits screen lists the SDK and CocoaLumberjack.

**SDK version.** This build pins RGCxrClient 1.1.1, the newest in the public CocoaPods index.
Rokid's current documentation (edition 1.1.2) names 1.1.1.1 for iPhone, which comes from a
private CocoaPods source we have no access to; what differs between the two is not known.

**One session is one view (1.1).** `RokidSDKClient` makes a session with the layout, connects it
with the token, updates its text, and closes it to take the view down. A closed session is never
reused, and the glasses allow one at a time: a session that is still closing is waited for before
the next opens. A session that resumes after Hi Rokid's assistant or a Bluetooth gap keeps its
view, so the HUD sends every node again as an update. The SDK ends a session after 30 s without
Bluetooth and reconnects the link by itself; the next frame then opens a new session. The
approval is cleared, and the wearer asked to connect again, only when Rokid says the token is gone
(a "chain torn" reason) or the SDK refuses it as not authenticated. Rokid's notes say a lost link
may also cancel the token; the app tries the token it has first. A photo the glasses refuse is
reported as an error, so it fails at once; because the picture could still arrive and the SDK
keeps one photo callback, the next photo then waits up to 35 s, as after a timeout.

Keep vendor debug logging off. Never attach callback URLs, tokens or device IDs to reports.
Check the [hardware procedure](rokid-hardware-validation.md) before release.

## What Rokid says about permission (read 2026-12-23)

Nothing needs Rokid's sign-off before this ships to testers.

- **No sign-up, key or review for CXR-L.** Rokid's [SDK page](https://developerdoc.rokid.com/sdk)
  lists CXR-L as publicly available ("integrate it into your App") beside CXR-M, which is
  "contact business" and not published. No chapter of the CXR-L documentation, in English or
  Chinese, has an app registration, app key or review step. The approval request the SDK sends
  Hi Rokid carries the bundle id, app name, scopes, a nonce, a timestamp and the callback, and
  nothing Rokid issues. The wearer's approval in Hi Rokid is the permission.
- **No separate licence text.** The CocoaPods entries for RGCxrClient and RGCoreKit say only
  "Copyright Rokid" and neither archive has a licence file. Rokid's general
  [site terms](https://static.rokidcdn.com/agreement/userConditions.html?lang=en) (2021) say its
  materials are not to be redistributed without written permission; they predate CXR-L and do
  not mention it. **Owner decision, 2026-12-23:** Rokid publishing CXR-L as public, to be put in your
  own app, is its permission to ship it in ours. The SDK is still fetched from Rokid at build
  time and never committed to this repository.
- **Rokid's store agreement does not apply.** The
  [distribution agreement](https://static.rokidcdn.com/agreement/arstoreDistribution.html?lang=en)
  covers products offered through Rokid's own AR Store, which this app is not.

## Reports from other developers (not seen by us)

One developer on Rokid's forum (June 2026, RGCxrClient 1.0.1, Hi Rokid 1.8.1, own bundle id, no
registration) reported two things. Hi Rokid showed the approval but could not return to the app,
because it only opens callback schemes it declares itself, and it did not declare the SDK's
default. And after approval the SDK's Bluetooth link to the glasses connected but never became
usable, so no view opened. Rokid did not answer. The current documentation asks for a scheme no
other app uses and needs a newer Hi Rokid (1.11.0), so both may be fixed; the hardware procedure
checks each. The developer's way round the first one was to borrow another app's scheme, which
this app will not do.

References include the [published podspec](https://cdn.cocoapods.org/Specs/b/d/c/RGCxrClient/1.0.4/RGCxrClient.podspec.json)
and [Rokid iOS sample](https://rokid-ota.oss-cn-hangzhou.aliyuncs.com/toB/Document/CXR-L/v1.0.4/iOS/ios_cxr_l_sample.zip) (for 1.0.4; the sample for the 1.1 line was not read).
