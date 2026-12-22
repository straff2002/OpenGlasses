#!/usr/bin/env bash
# Build the arm64 device dependencies locally. Keep all downloads and binaries out of git.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
mkdir -p .generated/rokid
cd .generated/rokid
archives="${ROKID_ARCHIVES:-$PWD}"
unpack() {
    local file="$archives/$1"
    if [[ ! -f "$file" ]]; then
        curl --fail --location --retry 2 -o "$1.part" "$3"
        mv "$1.part" "$1"
        file="$PWD/$1"
    fi
    printf '%s  %s\n' "$2" "$file" | shasum -a 256 -c -
    unzip -oq "$file"
}
rm -rf RGCxrClient.framework
unpack RGCxrClient_1.1.1.framework.zip 1c48e40e1fd7a8d904113e67d380c9a5d093f363f24fbd9951f8012f91113ce8 \
  'https://rokid-ota.oss-cn-hangzhou.aliyuncs.com/toB/Rokid_Glass/SDK/CXR-L%28iOS%29/release/RGCxrClient_1.1.1.framework.zip'
unpack RGCoreKit-0.0.2.zip c2fc3bf9e22f6e0af2e3a640b5a2f52fd595511047deb2d1c5ba93d16d213bce \
  https://github.com/gingerjin93/RGCoreKit/archive/refs/tags/0.0.2.zip
unpack CocoaLumberjack-3.9.1.zip 9451a7822dc2b29c72c65705ee1349d2b1a689fd4b14356857a02bfbe9f0eddf \
  https://github.com/CocoaLumberjack/CocoaLumberjack/archive/refs/tags/3.9.1.zip

# Reproduce the combined Objective-C/Swift module used by RGCoreKit's CocoaPods dependency.
cp "CocoaLumberjack-3.9.1/Sources/CocoaLumberjack/Supporting Files/CocoaLumberjack.h" CocoaLumberjack.h
printf '\n#import <CocoaLumberjack/SwiftLogLevel.h>\n' >> CocoaLumberjack.h
cp "$root/Scripts/rokid/dependencies.yml" project.yml
xcodegen generate
nice -n 15 xcodebuild -quiet -jobs 3 -project RokidDependencies.xcodeproj -scheme RGCoreKit -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

# Add the callback only to SDK builds. Do not change Meta's callback or accessory declarations.
python3 - "$root/OpenGlasses/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    plist = plistlib.load(f)
# Xcode fills in the bundle id, so the scheme is this app's alone (RokidSession.callbackScheme).
plist['CFBundleURLTypes'].append(dict(CFBundleTypeRole='Editor', CFBundleURLName='$(PRODUCT_BUNDLE_IDENTIFIER).rokid',
                                     CFBundleURLSchemes=['$(PRODUCT_BUNDLE_IDENTIFIER:lower).rokid']))
plist['LSApplicationQueriesSchemes'].append('rokidai')
assert 'bluetooth-central' in plist['UIBackgroundModes']
with open('Info.plist', 'wb') as f:
    plistlib.dump(plist, f)
PY
