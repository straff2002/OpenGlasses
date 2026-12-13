#!/usr/bin/env bash
#
# Build Transport/Frameworks/Mobilecore.xcframework — the embedded sync engine the app links so a
# phone that has joined an Avenkin office can talk to it — when it is missing or out of date.
#
# Scripts/generate-xcodeproj.sh calls this, so a developer, GitHub Actions and Xcode Cloud all get
# the same framework from the same sources. It does nothing when the framework already matches the
# sources it was built from.
#
# Go comes from, in order: AVENKIN_GO_BINARY, Transport/.tools/go, `go` on PATH — each only if it
# is exactly the pinned version — else the pinned archive from go.dev, verified against
# Scripts/go-pin.env, in .ci-tools/. Go's modules are verified by Transport/mobile-core/go.sum.
#
# --print-inputs-digest   print the digest of what the framework is built from, and exit.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
# shellcheck source=Scripts/go-pin.env
. Scripts/go-pin.env

log() { printf '%s\n' "build-office-transport: $*" >&2; }

framework=Transport/Frameworks/Mobilecore.xcframework
stamp=Transport/Frameworks/Mobilecore.inputs.sha256

# What the framework is built from: every Transport source (tracked, or new and not ignored, so an
# uncommitted edit rebuilds too), the Go pin and this script. Go test files don't reach it.
inputs_digest() {
  {
    git ls-files -z --cached --others --exclude-standard -- Transport \
      | tr '\0' '\n' | grep -v '_test\.go$' | grep -v '/testdata/' | LC_ALL=C sort
    echo Scripts/go-pin.env
    echo Scripts/build-office-transport.sh
  } | while IFS= read -r path; do
    [[ -f "$path" ]] && shasum -a 256 "$path"
  done | shasum -a 256 | awk '{print $1}'
}

digest="$(inputs_digest)"
if [[ "${1:-}" == "--print-inputs-digest" ]]; then
  echo "$digest"
  exit 0
fi

if [[ -d "$framework/ios-arm64" && -d "$framework/ios-arm64_x86_64-simulator" \
      && -f "$stamp" && "$(cat "$stamp")" == "$digest" ]]; then
  log "framework is up to date."
  exit 0
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  log "the framework can only be built on macOS."
  exit 1
fi

is_pinned_go() { # path
  [[ -x "$1" ]] && [[ "$(GOTOOLCHAIN=local "$1" version 2>/dev/null)" == "go version go${GO_VERSION} "* ]]
}

go_binary=""
for candidate in "${AVENKIN_GO_BINARY:-}" "$repo_root/Transport/.tools/go/bin/go" "$(command -v go || true)"; do
  if [[ -n "$candidate" ]] && is_pinned_go "$candidate"; then
    go_binary="$candidate"
    break
  fi
done

if [[ -z "$go_binary" ]]; then
  case "$(uname -m)" in
    arm64) arch=arm64; sha="$GO_SHA256_DARWIN_ARM64" ;;
    x86_64) arch=amd64; sha="$GO_SHA256_DARWIN_AMD64" ;;
    *) log "no pinned Go for $(uname -m)."; exit 1 ;;
  esac
  tools_dir="$repo_root/.ci-tools/go-${GO_VERSION}"
  archive="$tools_dir/go.tar.gz"
  url="https://go.dev/dl/go${GO_VERSION}.darwin-${arch}.tar.gz"
  if ! { is_pinned_go "$tools_dir/go/bin/go" && [[ -f "$archive" ]] \
         && echo "$sha  $archive" | shasum -a 256 -c - >/dev/null 2>&1; }; then
    log "installing Go ${GO_VERSION} from ${url}"
    rm -rf "$tools_dir"
    mkdir -p "$tools_dir"
    curl -fsSL --retry 8 --retry-all-errors --retry-delay 3 --connect-timeout 20 "$url" -o "$archive"
    if ! echo "$sha  $archive" | shasum -a 256 -c - >/dev/null 2>&1; then
      log "FAIL — sha256 mismatch for $url. Refusing to run an unverified toolchain."
      rm -rf "$tools_dir"
      exit 1
    fi
    tar -xzf "$archive" -C "$tools_dir"
  fi
  go_binary="$tools_dir/go/bin/go"
fi

log "building with $go_binary (this takes a few minutes)"
rm -f "$stamp"
GOTOOLCHAIN=local AVENKIN_GO_BINARY="$go_binary" AVENKIN_TRANSPORT_SKIP_TESTS=1 \
  Transport/scripts/build_ios_lab.sh >&2
mkdir -p "$(dirname "$stamp")"
printf '%s\n' "$digest" > "$stamp"
log "built $framework"
