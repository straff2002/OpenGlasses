#!/bin/bash
# Builds Vendor/TinyASR/Frameworks/TinyASR.xcframework (Plan PX) from the source pinned in
# Vendor/TinyASR/REVISION. The result is committed, so a clone or CI never runs this.
#
# The engine's source is not changed. What differs from an upstream build is the C interface, this
# app's own (Vendor/TinyASR/shim): recordings only, and an internal error ends the transcription where
# upstream's closes the app.
#
# Usage: Scripts/build-tinyasr-framework.sh <empty work folder>
# Needs Xcode, git and the Rust version in REVISION with the aarch64-apple-ios and
# aarch64-apple-ios-sim targets.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$repo_root/Vendor/TinyASR"
work="${1:?usage: build-tinyasr-framework.sh <empty work folder>}"
die() { echo "build-tinyasr-framework: $*" >&2; exit 1; }
pin() { sed -n "s/^$1=//p" "$vendor/REVISION"; }

mkdir -p "$work"; work="$(cd "$work" && pwd)"
[ -z "$(ls -A "$work")" ] || die "$work is not empty"
toolchain="$(pin rust_version)"
[ "$(rustc --version | cut -d' ' -f2)" = "$toolchain" ] || die "needs Rust $toolchain"

# The commit id covers every file, so it is the check. Models and the web demo stay behind: 2 GB.
git init -q "$work/engine"
git -C "$work/engine" remote add origin "$(pin tinyasr_repository)"
git -C "$work/engine" sparse-checkout set --no-cone /src/ /Cargo.toml /LICENSE /README.md
git -C "$work/engine" fetch -q --depth 1 --filter=blob:none origin "$(pin tinyasr_commit)"
git -C "$work/engine" checkout -q FETCH_HEAD
[ "$(git -C "$work/engine" rev-parse HEAD)" = "$(pin tinyasr_commit)" ] || die "not the pinned commit"
[ -z "$(sed -n '/^\[dependencies\]/,/^\[/p' "$work/engine/Cargo.toml" | grep '=' || true)" ] || die "the engine has dependencies now"
[ -z "$(find "$work/engine" -name build.rs -not -path '*/.git/*')" ] || die "the engine has a build script now"

cp -R "$vendor/shim" "$work/shim"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
export RUSTFLAGS="-C link-arg=-Wl,-install_name,@rpath/TinyASR.framework/TinyASR -C link-arg=-Wl,-S,-x --remap-path-prefix=$work=/build --remap-path-prefix=$HOME=/home"
(cd "$work/shim" && cargo test -q --offline --lib --target "$(rustc -vV | sed -n 's/^host: //p')")

slice() {   # slice <rust target> <platform name in Info.plist> <folder> <clang target>
  (cd "$work/shim" && cargo build -q --release --offline --target "$1")
  local framework="$work/$3/TinyASR.framework"
  mkdir -p "$framework/Headers" "$framework/Modules"
  cp "$work/shim/target/$1/release/libTinyASR.dylib" "$framework/TinyASR"
  cp "$vendor/include/TinyASR.h" "$framework/Headers/"
  printf 'framework module TinyASR {\n    umbrella header "TinyASR.h"\n    export *\n}\n' > "$framework/Modules/module.modulemap"
  cp "$work/engine/LICENSE" "$framework/LICENSE"
  cp "$vendor/PrivacyInfo.xcprivacy" "$framework/"
  sed -e "s/@VERSION@/$(pin tinyasr_version)/" -e "s/@PLATFORM@/$2/" -e "s/@platform@/$(echo "$2" | tr 'A-Z' 'a-z')/" \
    "$vendor/Info.plist.in" > "$framework/Info.plist"
  plutil -lint -s "$framework/Info.plist" "$framework/PrivacyInfo.xcprivacy"

  local library="$framework/TinyASR" exported symbols
  exported="$(nm -gU "$library" | awk '{print $3}' | LC_ALL=C sort | tr '\n' ' ')"
  [ "$exported" = "_avk_asr_close _avk_asr_failed _avk_asr_finish _avk_asr_next _avk_asr_open _avk_asr_push " ] \
    || die "exports $exported"
  symbols="$(nm -u "$library")"
  ! grep -qE '_(socket|connect|getaddrinfo|nw_|CFNetwork|CFHTTP)' <<< "$symbols" || die "can use the network"
  ! strings -a "$library" | grep -qF "$HOME" || die "names this computer's folders"
  codesign --force --sign - --timestamp=none "$framework"
  # An app has to link against it. CI builds for the simulator alone, so it can't be left to find out.
  echo 'int main(void) { return 0; }' > "$work/link.c"
  xcrun --sdk "$(echo "$2" | tr 'A-Z' 'a-z')" clang -target "$4" -F"$work/$3" -framework TinyASR \
    "$work/link.c" -o "$work/link-$3" || die "an app can't link against the $2 slice"
}
slice aarch64-apple-ios iPhoneOS ios arm64-apple-ios17.0
slice aarch64-apple-ios-sim iPhoneSimulator sim arm64-apple-ios17.0-simulator

target="$vendor/Frameworks/TinyASR.xcframework"
rm -rf "$target"; mkdir -p "$vendor/Frameworks"
xcodebuild -create-xcframework -framework "$work/ios/TinyASR.framework" -framework "$work/sim/TinyASR.framework" -output "$target"
( cd "$vendor" && find Frameworks -type f | LC_ALL=C sort | xargs shasum -a 256 ) > "$vendor/SHA256SUMS"
du -sh "$target"
