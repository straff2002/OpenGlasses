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
unpacks RGCxrClient 1.0.4.2, and builds RGCoreKit 0.0.2 and CocoaLumberjack 3.9.1 for iOS.
Generated files and binaries stay in the ignored `.generated/rokid` directory. To reuse
downloaded archives, set `ROKID_ARCHIVES` to the absolute directory containing
`RGCxrClient_1.0.4.2.framework.zip`, `RGCoreKit-0.0.2.zip` and `CocoaLumberjack-3.9.1.zip`.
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

**SDK version.** This build pins RGCxrClient 1.0.4.2. Rokid's current documentation (edition
1.1.2) names 1.1.1.1 for iPhone, distributed through a private CocoaPods source; the public index
has 1.1.1. The 1.1 line changes the session API (the view is passed when the session is made, and
the session is connected with the token), so moving to it is its own change.

Keep vendor debug logging off. Never attach callback URLs, tokens or device IDs to reports.
Check the [hardware procedure](rokid-hardware-validation.md) before release. Confirm
app identity, permitted scopes and distribution rights with Rokid before shipping.

References include the [published podspec](https://cdn.cocoapods.org/Specs/b/d/c/RGCxrClient/1.0.4/RGCxrClient.podspec.json)
and [Rokid iOS sample](https://rokid-ota.oss-cn-hangzhou.aliyuncs.com/toB/Document/CXR-L/v1.0.4/iOS/ios_cxr_l_sample.zip).
