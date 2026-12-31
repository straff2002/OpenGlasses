#!/bin/bash
# Checks a NeuTTS build and puts it in Vendor/NeuTTS/Frameworks. The second half of
# Scripts/build-neutts-framework.sh: see there.
#
# Usage: Scripts/install-neutts-framework.sh <folder holding NeuTTS.xcframework>
set -euo pipefail

vendor="$(cd "$(dirname "$0")/.." && pwd)/Vendor/NeuTTS"
built="${1:?usage: install-neutts-framework.sh <folder holding NeuTTS.xcframework>}/NeuTTS.xcframework"
target="$vendor/Frameworks/NeuTTS.xcframework"
die() { echo "install-neutts-framework: $*" >&2; exit 1; }
[ -d "$built" ] || die "no $built"

rm -rf "$target"
mkdir -p "$vendor/Frameworks"
cp -R "$built" "$target"
find "$target" -name dSYMs -type d -prune -exec rm -rf {} +
libraries="$(plutil -extract AvailableLibraries raw "$target/Info.plist")"
for ((i = 0; i < libraries; i++)); do
  plutil -remove "AvailableLibraries.$i.DebugSymbolsPath" "$target/Info.plist" 2>/dev/null || true
done

frameworks="$(find "$target" -name NeuTTS.framework -type d)"
[ "$(echo "$frameworks" | wc -l)" -eq 2 ] || die "expected a device and a simulator framework"
while IFS= read -r framework; do
  if strings -a "$framework/NeuTTS" | grep -qi supabase; then die "$framework can send usage reports"; fi
  [ -d "$framework/neutts-data" ] || die "$framework has no neutts-data"
  [ -f "$framework/LICENSE" ] || die "$framework has no licence"
  plutil -replace NSPrivacyCollectedDataTypes -json '[]' "$framework/PrivacyInfo.xcprivacy"
  codesign --force --sign - --timestamp=none "$framework"
done <<< "$frameworks"

( cd "$vendor" && find Frameworks -type f | LC_ALL=C sort | xargs shasum -a 256 ) > "$vendor/SHA256SUMS"
du -sh "$target"
