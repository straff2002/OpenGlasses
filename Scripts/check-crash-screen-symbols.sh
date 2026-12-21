#!/bin/bash
# Check that a built app, dSYM or archive still has every letter function CrashScreenMarker spells
# screen names with, each at its own address (Plan MB P4). A merged or folded letter would make an
# Apple crash log name the wrong screen.
#
#   Scripts/check-crash-screen-symbols.sh <path to .app, .dSYM, .xcarchive or binary>
set -euo pipefail

target="${1:?usage: $0 <.app | .dSYM | .xcarchive | binary>}"
case "$target" in
  *.xcarchive) binary="$target/dSYMs/OpenGlasses.app.dSYM/Contents/Resources/DWARF/OpenGlasses" ;;
  *.dSYM) binary="$target/Contents/Resources/DWARF/OpenGlasses" ;;
  *.app)
    binary="$target/OpenGlasses"
    # A Debug build keeps the app's code in a library beside the launcher.
    if [ -f "$target/OpenGlasses.debug.dylib" ]; then binary="$target/OpenGlasses.debug.dylib"; fi ;;
  *) binary="$target" ;;
esac

# 26 + 26 letters, 10 digits, underscore, the separator and "other".
expected=65
symbols="$(nm -arch arm64 "$binary" 2>/dev/null \
  | grep -E ' [tT] _screen_([A-Za-z0-9]|_underscore|__then|__other)$' | sort -u || true)"
names="$(printf '%s\n' "$symbols" | awk 'NF { print $3 }' | sort -u | wc -l | tr -d ' ')"
addresses="$(printf '%s\n' "$symbols" | awk 'NF { print $1 }' | sort -u | wc -l | tr -d ' ')"
echo "$names of $expected letter functions, at $addresses addresses"
if [ "$names" -ne "$expected" ] || [ "$addresses" -ne "$expected" ]; then
  echo "BROKEN: crash logs from this build would misspell the open screens" >&2
  exit 1
fi
echo "OK"
