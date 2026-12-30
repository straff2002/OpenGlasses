# The phone-only build (not the App Store version)

> **The App Store version is not this build** (owner decision, 2026-12-29). It is the ordinary glasses build without Meta's experimental features: run `./Scripts/generate-xcodeproj.sh` with no flags, archive, and check that `Scripts/check-archive-dat-experimental.sh <path.xcarchive>` reads `STORE-SAFE`. See [BUILDING.md](BUILDING.md).
>
> This page describes the phone-only variant, which is still in the repository but is not planned for submission.

The phone-only variant and the glasses build are separate, uniquely numbered builds of the same app record. A receipt is not a feature switch: App Review can use sandbox receipts too. There is no remote setting, licence, shortcut or receipt that adds glasses support to the phone-only binary.

## Generate and archive

To make this variant in Xcode Cloud, set `OPENGLASSES_PHONE_ONLY=1` in a workflow of its own **before** `ci_post_clone.sh` runs. Leave it unset (or `0`) for the App Store and TestFlight workflows. Give each upload a unique build number, including when the source version is identical. Keep the phone-only setting in the workflow rather than editing the shared checkout's generated project while another build uses it.

For a local phone-only build:

```sh
OPENGLASSES_PHONE_ONLY=1 ./Scripts/generate-xcodeproj.sh
```

`project.glasses-sdk.yml` is omitted entirely. The final phone overlay sets `AVENKIN_PHONE_ONLY`, derives `.generated/Info.phone-only.plist` from the common metadata, and selects the generated entitlements without Meta Wi-Fi capabilities. It also overrides personal signing overlays. Phone microphone, camera, system headset audio and local/network privacy permissions remain. Meta callbacks, companion query schemes, accessory protocols and Bluetooth background modes are removed. The silent media-button standby implementation and hardware-only Siri intents do not compile into this variant. Saved beta hardware settings cannot re-enable it.

GitHub Actions has not compiled this variant since 2026-12-26. Expect to fix glasses-only code that slipped outside its `#if !AVENKIN_PHONE_ONLY` guard before a phone-only archive. The removed job is `phone-only-build` in the history of `.github/workflows/tests.yml`.

For the glasses build, regenerate with `OPENGLASSES_PHONE_ONLY=0`. The default is the glasses build. `OPENGLASSES_NO_GLASSES_SDK=1` is a compatibility alias. Do not set both variables to different values.

## Verify the exact archive

After an archive completes and before upload:

```sh
python3 Scripts/check-phone-only-artifact.py --require-signed /absolute/path/Avenkin.xcarchive
```

The check fails on a missing variant marker, Meta metadata, embedded SDK files, linked SDK framework names or Swift module symbols, or glasses Wi-Fi entitlements. It inspects all Mach-O binaries, including extensions, and also fails on Meta product or company text in any of them or in a compiled `.strings` table, naming the file and the term; `prepare-phone-only-build.py` keeps that text out of the catalogs by compiling filtered copies from `.generated/`. It never strips or edits the artifact. An unsigned simulator check is useful during development but does not verify signed entitlements or distribution behavior. Xcode Cloud's post-build hook runs the signed check for phone-only archives.

Use a fresh archive. When switching variants, an old local build product can retain a beta test plug-in; do not treat a contaminated product as release evidence or remove individual SDK files to make a check pass.

## If it were ever submitted

This is the procedure from when it was the store candidate. In App Store Connect, select the **phone-only build number** for App Review. Keep the separately numbered glasses beta available to the intended TestFlight group. Assign exact builds to groups and prevent automatic distribution of a phone-only candidate to the glasses group. TestFlight notes must identify which variant a tester is installing. Update review notes from `reports/app-store-2026.10/metadata.json`; the old claim that one binary changes based on installation channel is obsolete.

Before submission, verify the complete signed archive (including watch and extensions), clean-install on a device, test optional-permission denial, review the AI sharing prompt and withdrawal, and complete the sandbox subscription and reviewer-access checklist in `reports/app-store-2026.10/submission-checklist.md`. Source and simulator checks alone cannot establish those facts.

References: [Apple build selection](https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit/), [sandbox receipts during App Review](https://developer.apple.com/library/archive/technotes/tn2413/_index.html), and [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/).
