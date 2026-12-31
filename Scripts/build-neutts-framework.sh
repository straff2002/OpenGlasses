#!/bin/bash
# Builds Vendor/NeuTTS/Frameworks/NeuTTS.xcframework (Plan PO) from the sources pinned in
# Vendor/NeuTTS/REVISION. The result is committed, so a clone or CI never runs this.
#
# What differs from an upstream build:
#   * usage reporting is compiled out: no address to send to, and off by default. The build fails if
#     the upstream reporting address is anywhere in the binary, and the framework's privacy manifest
#     no longer lists the data that reporting collected.
#   * no Japanese, whose dictionary is a 107 MB download of its own.
#   * no debug symbols in the xcframework, to keep them out of the repository.
#
# Usage: Scripts/build-neutts-framework.sh <empty work folder> [jobs]
# Needs cmake and Xcode. About 100 MB of sources are downloaded into the work folder.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$repo_root/Vendor/NeuTTS"
work="${1:?usage: build-neutts-framework.sh <empty work folder> [jobs]}"
jobs="${2:-$(sysctl -n hw.logicalcpu)}"
die() { echo "build-neutts-framework: $*" >&2; exit 1; }
pin() { sed -n "s/^$1=//p" "$vendor/REVISION"; }

mkdir -p "$work"; work="$(cd "$work" && pwd)"
[ -z "$(ls -A "$work")" ] || die "$work is not empty"
mkdir -p "$work/dl" "$work/tree/runtime/build-icu/downloads" "$work/tree/runtime/third_party/ggml"

fetch() {   # fetch <pin prefix> <file>
  curl -fsSL --retry 5 --retry-all-errors -o "$2" "$(pin "$1_url")"
  echo "$(pin "$1_sha256")  $2" | shasum -a 256 -c - >/dev/null || die "$2 is not the pinned file"
}
fetch neutts "$work/dl/neutts.tgz"
fetch ggml "$work/dl/ggml.tgz"
tar -xzf "$work/dl/neutts.tgz" -C "$work/tree" --strip-components 1
runtime="$work/tree/runtime"
tar -xzf "$work/dl/ggml.tgz" -C "$runtime/third_party/ggml" --strip-components 1
fetch icu_sources "$runtime/build-icu/downloads/$(basename "$(pin icu_sources_url)")"
fetch icu_data "$runtime/build-icu/downloads/$(basename "$(pin icu_data_url)")"

cd "$runtime"
sed -i '' 's/^option(NEUTTS_JAPANESE \(.*\) ON)$/option(NEUTTS_JAPANESE \1 OFF)/' CMakeLists.txt
grep -q '^option(NEUTTS_JAPANESE .* OFF)$' CMakeLists.txt || die "could not leave Japanese out"
sed -i '' 's/JOBS="$(sysctl -n hw.ncpu)"/JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"/' scripts/build_apple.sh
plutil -replace NSPrivacyCollectedDataTypes -json '[]' apple/PrivacyInfo.xcprivacy
JOBS="$jobs" NEUTTS_TELEMETRY_DEFAULT=-1 NEUTTS_TELEMETRY_URL="" NEUTTS_TELEMETRY_FIELDS=1 \
  ./scripts/build_apple.sh --slices ios ios-sim

"$repo_root/Scripts/install-neutts-framework.sh" "$runtime/dist/apple"
