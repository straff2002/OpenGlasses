# Rokid RV101 on iPhone

PR #852 uses the CXR-L iOS SDK. A wearer needs Hi Rokid and compatible glasses. Meta AI,
a Meta account and a connected Meta pair are unnecessary for the Rokid path. The glasses
edition still includes Meta support for people who select it.

## Build for a physical iPhone

Prepare the checkout using the normal project setup, including XcodeGen and the app's
vendor frameworks. From the repository root run

```sh
AVENKIN_ROKID=1 ./Scripts/generate-xcodeproj.sh
```

The generator runs [prepare.sh](../Scripts/rokid/prepare.sh). It checks SHA-256 hashes,
unpacks RGCxrClient 1.1.1, and builds RGCoreKit 0.0.2 and CocoaLumberjack 3.9.1 for iOS.
Generated files and binaries stay in the ignored `.generated/rokid` directory. To reuse
downloaded archives, set `ROKID_ARCHIVES` to the absolute directory containing
`RGCxrClient_1.1.1.framework.zip`, `RGCoreKit-0.0.2.zip` and `CocoaLumberjack-3.9.1.zip`.
Open the generated Xcode project, select OpenGlasses, sign and run on an iPhone.

The [project overlay](../project.rokid.yml) embeds the three frameworks in the app. It
adds the callback scheme and the `rokidai` query to a generated copy of the existing plist.
The scheme is the bundle id in lower case followed by `.rokid`, because Rokid asks for one no
other app uses; the SDK's default, `cxrl`, is shared by every app built from its sample.
There is no Rokid ExternalAccessory protocol. The existing Meta declaration is separate.

The flag is refused in CI. Regenerate without it for the simulator or the normal glasses build. Those builds
show that the integration is unavailable. The phone-only build rejects the flag.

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

- **No sign-up, key or review for CXR-L.** Rokid's [SDK page](https://developerdoc.rokid.com/sdk)
  lists CXR-L as publicly available ("integrate it into your App") beside CXR-M, which is
  "contact business" and not published. No chapter of the CXR-L documentation, in English or
  Chinese, has an app registration, app key or review step. The approval request the SDK sends
  Hi Rokid carries the bundle id, app name, scopes, a nonce, a timestamp and the callback, and
  nothing Rokid issues. The wearer's approval in Hi Rokid is the permission.
- **No written licence for the SDK.** The CocoaPods entries for RGCxrClient and RGCoreKit say
  only "Copyright Rokid", and neither archive has a licence file. Rokid's
  [site terms](https://static.rokidcdn.com/agreement/userConditions.html?lang=en) (2021) keep
  all its intellectual property and forbid reproducing or distributing it without written
  permission. Rokid publishes the SDK for use inside other apps, so shipping it in ours is what
  it is for, but nothing written grants it. One message to developer@rokid.com settles it; ask
  for 1.1.1.1 in the same message.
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
