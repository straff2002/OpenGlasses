#!/usr/bin/env bash
# Rokid glasses (Plan JU): fetch Rokid's CXR-L iPhone SDK and build the two libraries it needs, into
# the ignored .generated/rokid/Frameworks. Nothing of Rokid's is committed. Each archive is pinned by
# sha256 and checked before it is unpacked; Scripts/generate-sbom.sh reads the pins from this file.
#
# The built frameworks are kept in a cache outside the checkout, keyed by the pins, the dependency
# spec and the Xcode version, so a new worktree copies them instead of building again. A cold run
# downloads three archives (about 2 MB) and runs one small xcodebuild (a minute or two).
#
# ROKID_ARCHIVES=<folder> uses archives already on disk instead of downloading them.
# AVENKIN_ROKID_CACHE=<folder> moves the cache (default ~/Library/Caches/Avenkin/rokid).
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"

RGCXRCLIENT_VERSION="1.1.1"
RGCXRCLIENT_URL="https://rokid-ota.oss-cn-hangzhou.aliyuncs.com/toB/Rokid_Glass/SDK/CXR-L%28iOS%29/release/RGCxrClient_${RGCXRCLIENT_VERSION}.framework.zip"
RGCXRCLIENT_SHA256="1c48e40e1fd7a8d904113e67d380c9a5d093f363f24fbd9951f8012f91113ce8"
RGCOREKIT_VERSION="0.0.2"
RGCOREKIT_URL="https://github.com/gingerjin93/RGCoreKit/archive/refs/tags/${RGCOREKIT_VERSION}.zip"
RGCOREKIT_SHA256="c2fc3bf9e22f6e0af2e3a640b5a2f52fd595511047deb2d1c5ba93d16d213bce"
COCOALUMBERJACK_VERSION="3.9.1"
COCOALUMBERJACK_URL="https://github.com/CocoaLumberjack/CocoaLumberjack/archive/refs/tags/${COCOALUMBERJACK_VERSION}.zip"
COCOALUMBERJACK_SHA256="9451a7822dc2b29c72c65705ee1349d2b1a689fd4b14356857a02bfbe9f0eddf"

names=(RGCxrClient RGCoreKit CocoaLumberjack)
key="$({ echo "$RGCXRCLIENT_SHA256 $RGCOREKIT_SHA256 $COCOALUMBERJACK_SHA256"; cat "$root/Scripts/rokid/dependencies.yml"; xcodebuild -version; } | shasum -a 256 | cut -c1-16)"
out="$root/.generated/rokid/Frameworks"
cache="${AVENKIN_ROKID_CACHE:-$HOME/Library/Caches/Avenkin/rokid}/$key"

complete() {
    local name
    for name in "${names[@]}"; do [[ -f "$1/$name.framework/$name" ]] || return 1; done
}
copy_set() {
    local name
    mkdir -p "$2"
    for name in "${names[@]}"; do
        rm -rf "$2/$name.framework"
        ditto "$1/$name.framework" "$2/$name.framework"
    done
}

if [[ -f "$out/.key" && "$(cat "$out/.key")" == "$key" ]] && complete "$out"; then
    exit 0
fi
if complete "$cache"; then
    copy_set "$cache" "$out"
    echo "$key" >"$out/.key"
    echo "Rokid SDK $RGCXRCLIENT_VERSION: copied from the cache."
    exit 0
fi

mkdir -p .generated/rokid
cd .generated/rokid
archives="${ROKID_ARCHIVES:-$PWD}"
unpack() {
    local file="$archives/$1"
    if [[ ! -f "$file" ]]; then
        file="$PWD/$1"
        if [[ ! -f "$file" ]]; then
            curl --fail --location --retry 2 --max-time 300 -o "$1.part" "$3"
            mv "$1.part" "$1"
        fi
    fi
    printf '%s  %s\n' "$2" "$file" | shasum -a 256 -c -
    unzip -oq "$file"
}
rm -rf RGCxrClient.framework build
unpack "RGCxrClient_${RGCXRCLIENT_VERSION}.framework.zip" "$RGCXRCLIENT_SHA256" "$RGCXRCLIENT_URL"
unpack "RGCoreKit-${RGCOREKIT_VERSION}.zip" "$RGCOREKIT_SHA256" "$RGCOREKIT_URL"
unpack "CocoaLumberjack-${COCOALUMBERJACK_VERSION}.zip" "$COCOALUMBERJACK_SHA256" "$COCOALUMBERJACK_URL"

# Reproduce the combined Objective-C/Swift module used by RGCoreKit's CocoaPods dependency.
cp "CocoaLumberjack-${COCOALUMBERJACK_VERSION}/Sources/CocoaLumberjack/Supporting Files/CocoaLumberjack.h" CocoaLumberjack.h
printf '\n#import <CocoaLumberjack/SwiftLogLevel.h>\n' >> CocoaLumberjack.h
cp "$root/Scripts/rokid/dependencies.yml" project.yml
xcodegen generate
nice -n 15 xcodebuild -quiet -jobs 3 -project RokidDependencies.xcodeproj -scheme RGCoreKit -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

products="build/Build/Products/Release-iphoneos"
mkdir -p "$out"
rm -rf "$out/RGCxrClient.framework"
ditto RGCxrClient.framework "$out/RGCxrClient.framework"
for name in RGCoreKit CocoaLumberjack; do
    rm -rf "$out/$name.framework"
    ditto "$products/$name.framework" "$out/$name.framework"
done
complete "$out"
echo "$key" >"$out/.key"
copy_set "$out" "$cache"
rm -rf build
echo "Rokid SDK $RGCXRCLIENT_VERSION: built."
