#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found. Install: brew install xcodegen" >&2
  exit 1
fi

# The target's MediaPipe linker configuration is generated, not committed: the fetch script
# writes it into the gitignored Frameworks directory. XcodeGen validates every configFiles
# path, so generating before that file exists fails outright on a fresh clone. Fetching is
# idempotent, but it re-reads the graph archives even on a cache hit (~20 seconds), and CI and
# Xcode Cloud already fetch before calling this — so only fetch when the file is missing.
if [[ ! -f Vendor/MediaPipeTasks/Frameworks/holistic-linker-flags.xcconfig ]]; then
  ./Scripts/fetch-mediapipe-frameworks.sh
fi

if [[ -f .openglasses-generate.env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .openglasses-generate.env
  set +a
fi

# A personal entitlements file (see project.local.yml) replaces the committed one when signing,
# so a capability added to the spec after that copy was made is silently missing from a device
# build. Warn rather than edit: the file is the developer's own.
personal_entitlements=Config/Entitlements/Personal/OpenGlasses.entitlements
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]]; then
  for capability in com.apple.developer.networking.HotspotConfiguration com.apple.developer.networking.wifi-info; do
    if ! /usr/libexec/PlistBuddy -c "Print :$capability" "$personal_entitlements" >/dev/null 2>&1; then
      echo "warning: $personal_entitlements lacks $capability — glasses camera transport may fail." >&2
      echo "         Run ./Scripts/setup-local-dev.sh to add it." >&2
    fi
  done
fi
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]] \
  && ! grep -q "com.apple.developer.healthkit" "$personal_entitlements"; then
  echo "warning: $personal_entitlements lacks com.apple.developer.healthkit — Apple Health" >&2
  echo "         access will fail on device. Run ./Scripts/setup-local-dev.sh to add it." >&2
fi
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]] \
  && ! grep -q "com.apple.developer.weatherkit" "$personal_entitlements"; then
  echo "warning: $personal_entitlements lacks com.apple.developer.weatherkit — weather" >&2
  echo "         requests will fail on device. Run ./Scripts/setup-local-dev.sh to add it." >&2
fi
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]] \
  && ! grep -q "aps-environment" "$personal_entitlements"; then
  echo "warning: $personal_entitlements lacks aps-environment — a paired computer can't have" >&2
  echo "         this phone show a notification. Run ./Scripts/setup-local-dev.sh to add it." >&2
fi
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]] \
  && ! grep -q "com.apple.developer.associated-domains" "$personal_entitlements"; then
  echo "warning: $personal_entitlements lacks com.apple.developer.associated-domains — a" >&2
  echo "         supplier's code won't open the app from the Camera. Run ./Scripts/setup-local-dev.sh to add it." >&2
fi
if [[ -f project.local.yml ]] && [[ -f "$personal_entitlements" ]] \
  && ! grep -q "webcredentials:avenkin.com" "$personal_entitlements"; then
  echo "warning: $personal_entitlements lacks webcredentials:avenkin.com — signing in to a" >&2
  echo "         tool server won't return to the app. Run ./Scripts/setup-local-dev.sh to add it." >&2
fi

# The commit this project is generated at, for support reports (AppBuildIdentity). Xcode Cloud
# names it; anywhere else git does. "unknown" outside a checkout, which the app reads as unstamped.
AVENKIN_SOURCE_COMMIT="${CI_COMMIT:-$(git rev-parse HEAD 2>/dev/null || true)}"
export AVENKIN_SOURCE_COMMIT="${AVENKIN_SOURCE_COMMIT:-unknown}"

phone_only="${OPENGLASSES_PHONE_ONLY:-${OPENGLASSES_NO_GLASSES_SDK:-0}}"
if [[ -n "${OPENGLASSES_PHONE_ONLY:-}" && -n "${OPENGLASSES_NO_GLASSES_SDK:-}" && "$OPENGLASSES_PHONE_ONLY" != "$OPENGLASSES_NO_GLASSES_SDK" ]]; then
  echo "Conflicting phone-only build variables; set only OPENGLASSES_PHONE_ONLY." >&2
  exit 1
fi
if [[ "$phone_only" != "0" && "$phone_only" != "1" ]]; then
  echo "OPENGLASSES_PHONE_ONLY must be 0 or 1" >&2
  exit 1
fi
# Plan KV P4: the simulated Display (DAT's Mock Device Kit), a development lane that never ships.
# Refused wherever a build could go out: CI, Xcode Cloud, and the phone-only store product.
mock_display="${AVENKIN_DAT_MOCK_DISPLAY:-0}"
if [[ "$mock_display" != "0" && "$mock_display" != "1" ]]; then
  echo "AVENKIN_DAT_MOCK_DISPLAY must be 0 or 1" >&2
  exit 1
fi
if [[ "$mock_display" == "1" ]]; then
  for marker in CI CI_XCODE_CLOUD CI_WORKFLOW CI_BUILD_ID CI_XCODEBUILD_ACTION CI_PRODUCT CI_PRIMARY_REPOSITORY_PATH GITHUB_ACTIONS; do
    if [[ -n "${!marker:-}" ]]; then
      echo "AVENKIN_DAT_MOCK_DISPLAY=1 is for development on the Simulator only; it is refused here ($marker is set)." >&2
      exit 1
    fi
  done
  if [[ "$phone_only" == "1" ]]; then
    echo "AVENKIN_DAT_MOCK_DISPLAY=1 needs the glasses SDK; it can't be combined with OPENGLASSES_PHONE_ONLY=1." >&2
    exit 1
  fi
fi

# Plan JV: Meta's [Experimental] glasses APIs, for TestFlight builds only. Meta does not allow an
# app that uses them to be published, so a flagged build is never submitted for review, and it is
# made by hand only: refused under CI and Xcode Cloud, and with the phone-only store product.
dat_experimental="${AVENKIN_DAT_EXPERIMENTAL:-0}"
if [[ "$dat_experimental" != "0" && "$dat_experimental" != "1" ]]; then
  echo "AVENKIN_DAT_EXPERIMENTAL must be 0 or 1" >&2
  exit 1
fi
if [[ "$dat_experimental" == "1" ]]; then
  for marker in CI CI_XCODE_CLOUD CI_WORKFLOW CI_BUILD_ID CI_XCODEBUILD_ACTION CI_PRODUCT CI_PRIMARY_REPOSITORY_PATH GITHUB_ACTIONS; do
    if [[ -n "${!marker:-}" ]]; then
      echo "AVENKIN_DAT_EXPERIMENTAL=1 makes a TestFlight-only build by hand; it is refused here ($marker is set)." >&2
      exit 1
    fi
  done
  if [[ "$phone_only" == "1" ]]; then
    echo "AVENKIN_DAT_EXPERIMENTAL=1 needs the glasses SDK; it can't be combined with OPENGLASSES_PHONE_ONLY=1." >&2
    exit 1
  fi
fi

# Plan OI: our own unfinished features, each switched off until the person turns it on. In every
# build, the one for Meta's review included (Meta's rule is about its own experimental APIs), unless
# AVENKIN_EXPERIMENTAL=0 leaves them out: then there are no Experimental sections, and every saved
# experimental switch reads as off. The phone-only store product never carries them. Meta's lane
# above always includes them; the reverse is never true.
if [[ "$phone_only" == "1" ]]; then
  experimental="${AVENKIN_EXPERIMENTAL:-0}"
else
  experimental="${AVENKIN_EXPERIMENTAL:-1}"
fi
if [[ "$experimental" != "0" && "$experimental" != "1" ]]; then
  echo "AVENKIN_EXPERIMENTAL must be 0 or 1" >&2
  exit 1
fi
if [[ "$dat_experimental" == "1" && "$experimental" == "0" ]]; then
  echo "AVENKIN_DAT_EXPERIMENTAL=1 always includes our own experimental features; it can't be combined with AVENKIN_EXPERIMENTAL=0." >&2
  exit 1
fi
if [[ "$experimental" == "1" && "$phone_only" == "1" ]]; then
  echo "AVENKIN_EXPERIMENTAL=1 is not for the store product; it can't be combined with OPENGLASSES_PHONE_ONLY=1." >&2
  exit 1
fi

# Rokid glasses (Plan JU) are part of every glasses build, like the other glasses families. They
# need Rokid's SDK, which is fetched and built here and never committed (Scripts/rokid/prepare.sh).
#   unset            include it; if it can't be prepared (no network on a cold run), say so loudly
#                    and generate without it, so a checkout can always be generated
#   AVENKIN_ROKID=1  include it or fail: use this for a build that goes to testers
#   AVENKIN_ROKID=0  leave it out
# GitHub Actions leaves it out unless asked: its jobs build for the simulator, where Rokid's
# iPhone-only SDK is not linked. The phone-only store product never has it.
rokid="${AVENKIN_ROKID:-auto}"
rokid_left_out=""
case "$rokid" in
  0) rokid_left_out="AVENKIN_ROKID=0" ;;
  1)
    if [[ "$phone_only" == 1 ]]; then
      echo "AVENKIN_ROKID=1 needs the glasses build; it can't be combined with OPENGLASSES_PHONE_ONLY=1." >&2
      exit 1
    fi
    ./Scripts/rokid/prepare.sh
    ;;
  auto)
    if [[ "$phone_only" == 1 ]]; then
      rokid=0
      rokid_left_out="the phone-only product has no glasses"
    elif [[ -n "${GITHUB_ACTIONS:-}" ]]; then
      rokid=0
      rokid_left_out="simulator-only CI"
    elif ./Scripts/rokid/prepare.sh; then
      rokid=1
    else
      rokid=0
      rokid_left_out="Scripts/rokid/prepare.sh failed, see above"
    fi
    ;;
  *)
    echo "AVENKIN_ROKID must be 0 or 1" >&2
    exit 1
    ;;
esac

# The office transport (the embedded sync engine) is part of every build, so that a phone which
# joins an Avenkin office has what it needs; it stays idle until one does. OPENGLASSES_OFFICE_TRANSPORT=0
# leaves it out, for a checkout that can't or needn't build the Go framework.
office_transport="${OPENGLASSES_OFFICE_TRANSPORT:-1}"
if [[ "$office_transport" != "0" && "$office_transport" != "1" ]]; then
  echo "OPENGLASSES_OFFICE_TRANSPORT must be 0 or 1" >&2
  exit 1
fi
if [[ "$office_transport" == "1" ]]; then
  ./Scripts/build-office-transport.sh
fi

# The app's text is one file per language in Localization/ (Plan QA). Xcode builds from a single
# catalog, which is put together here and never committed. Before the phone-only step, which reads it,
# and before XcodeGen, which would quietly make an app with no translations if it were missing.
python3 Scripts/string-catalog.py assemble

if [[ "$phone_only" == "1" ]]; then
  python3 Scripts/prepare-phone-only-build.py
fi
mkdir -p .generated

spec_file=.xcodegen-spec.yml
{
  echo "include:"
  echo "  - project.base.yml"
  if [[ "$phone_only" != "1" ]]; then
    echo "  - project.glasses-sdk.yml"
    if [[ "$rokid" == 1 ]]; then
      echo "  - project.rokid.yml"
    fi
  fi
  if [[ "${OPENGLASSES_SKIP_WATCH:-}" != "1" ]]; then
    echo "  - project.watch.yml"
  fi
  if [[ "${OPENGLASSES_SKIP_TESTS:-}" != "1" ]]; then
    echo "  - project.tests.yml"
  fi
  if [[ "$office_transport" == "1" ]]; then
    echo "  - project.office-transport.yml"
  fi
  if [[ "$mock_display" == "1" ]]; then
    echo "  - project.mock-display.yml"
  fi
  if [[ "$experimental" == "1" ]]; then
    echo "  - project.avenkin-experimental.yml"
  fi
  if [[ "$dat_experimental" == "1" ]]; then
    echo "  - project.experimental.yml"
  fi
  if [[ -f project.local.yml ]]; then
    echo "  - project.local.yml"
  fi
  if [[ "$phone_only" == "1" ]]; then
    echo "  - project.phone-only.yml"
  fi
} >"$spec_file"

xcodegen generate --spec "$spec_file"
rm -f "$spec_file"

if [[ "${OPENGLASSES_SKIP_WATCH:-}" != "1" ]] && [[ -f xcshareddata/xcschemes/OpenGlassesWatch.xcscheme ]]; then
  mkdir -p OpenGlasses.xcodeproj/xcshareddata/xcschemes
  cp xcshareddata/xcschemes/OpenGlassesWatch.xcscheme OpenGlasses.xcodeproj/xcshareddata/xcschemes/
fi

echo "Generated OpenGlasses.xcodeproj"
if [[ "$rokid" == 1 ]]; then
  echo "Rokid glasses can be connected in this build (Rokid's SDK is included)." >&2
elif [[ "$phone_only" != "1" ]]; then
  echo "" >&2
  echo "  ROKID GLASSES LEFT OUT of this build ($rokid_left_out)." >&2
  echo "  Rokid can still be chosen, and says it can't be connected. AVENKIN_ROKID=1 makes this a failure." >&2
  echo "" >&2
fi
if [[ "$experimental" == "1" ]]; then
  echo "Our own experimental features are in this build (AVENKIN_EXPERIMENTAL=0 leaves them out)." >&2
else
  echo "Our own experimental features are left out of this build." >&2
fi
if [[ "$dat_experimental" == "1" ]]; then
  echo "************************************************************************************" >&2
  echo "  DAT EXPERIMENTAL (AVENKIN_DAT_EXPERIMENTAL=1): TESTFLIGHT ONLY — never submit for review." >&2
  echo "  Check the archive: Scripts/check-archive-dat-experimental.sh <path.xcarchive>" >&2
  echo "  Store candidate: regenerate without the flag and archive again from this commit." >&2
  echo "************************************************************************************" >&2
fi
