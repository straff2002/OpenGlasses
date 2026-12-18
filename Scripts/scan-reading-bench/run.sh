#!/bin/bash
# Plan MA P7: the line reading against the layout reading on degraded born-digital pages, on a Mac,
# with the app's own reader sources. See README.md.
#
#   SCAN_READING_BENCH_WORKDIR=/path/outside/the/repo Scripts/scan-reading-bench/run.sh <pdf or folder> ...
#   [SCAN_READING_BENCH_PAGES=6] [SCAN_READING_BENCH_SEED=7] [SCAN_READING_BENCH_MIN_WORDS=40]
#   [SCAN_READING_BENCH_DEGRADATIONS=clean,blur1,blur2,blur3,blur5,jpeg30,noise,rotate,dpi150]
#   [SCAN_READING_BENCH_LABEL=name] [SCAN_READING_BENCH_BUILD_DIR=/path/outside/the/repo]
#   SCAN_READING_BENCH_ROWS=/path/to/rows-….jsonl Scripts/scan-reading-bench/run.sh   (report only)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
src="$root/OpenGlasses/Sources/Services"
build="${SCAN_READING_BENCH_BUILD_DIR:-${TMPDIR:-/tmp}/scan-reading-bench-build}"
case "$build" in
  "$root"*) echo "SCAN_READING_BENCH_BUILD_DIR must be outside the repository" >&2; exit 2 ;;
esac
mkdir -p "$build"
target="$(uname -m)-apple-macos26.0"

# A compile-only check skips optimisation: what it checks is the file list, and -O is minutes slower.
opt=-O; if [ "${EVAL_COMPILE_ONLY:-}" = 1 ]; then opt=-Onone; fi
# The reader sources import UIKit for two names; UIKitShim.swift is a module of that name over AppKit.
swiftc -parse-as-library -module-name UIKit -target "$target" -emit-module -emit-module-path "$build/UIKit.swiftmodule" \
  -emit-library -static -o "$build/libUIKit.a" "$here/UIKitShim.swift"
swiftc "$opt" -parse-as-library -target "$target" -I "$build" -L "$build" -lUIKit -o "$build/scan-reading-bench" \
  "$here/main.swift" "$here/LayoutPrototype.swift" "$here/Stubs.swift" \
  "$src/Vault/RecognisedLayout.swift" "$src/Vault/LayoutHeadingPolicy.swift" "$src/Vault/WordsFoundAdded.swift" \
  "$src/Vault/RegionReadingMeasure.swift" "$src/Vault/VisionLayoutPageReader.swift" "$src/Vault/ScannedPageReader.swift" \
  "$src/Vault/PictureRegion.swift" "$src/Accessibility/OCRService.swift" \
  "$src/Vault/RecognisedTable.swift" "$src/Vault/TableExtractor.swift" "$src/Vault/CaptionWords.swift" "$src/Vault/TableChecks.swift"

# Scripts/check-eval-harnesses.sh builds every harness this way, to catch a stale file list.
if [ "${EVAL_COMPILE_ONLY:-}" = 1 ]; then exit 0; fi

# Vision can stop answering in a long-running process (every request then fails until it exits). The
# bench exits 75 when it does, and is resumed here in a new process from its rows file.
status=0
for attempt in $(seq 1 30); do
  "$build/scan-reading-bench" "$@" && exit 0 || status=$?
  [ "$status" -eq 75 ] || exit "$status"
  echo "scan-reading-bench: Vision stopped answering; resuming in a new process (restart $attempt)" >&2
  export SCAN_READING_BENCH_RESUME=1
  sleep 5
done
exit "$status"
