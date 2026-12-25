#!/bin/sh
# Build the pinned embedded engine for the public phone app.
set -eu
transport_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
go_binary=${AVENKIN_GO_BINARY:-"$transport_root/.tools/go/bin/go"}
if [ ! -x "$go_binary" ]; then
  echo "Set AVENKIN_GO_BINARY to a Go 1.27.1 executable." >&2
  exit 1
fi
case "$("$go_binary" version)" in
  "go version go1.27.1 "*) ;;
  *) echo "The recorded iPhone lab toolchain is Go 1.27.1." >&2; exit 1 ;;
esac
export PATH="$(dirname -- "$go_binary"):$transport_root/.tools/bin:$PATH"
export GOMODCACHE="$transport_root/.tools/gomod"
export GOCACHE="$transport_root/.tools/gocache"
export GOBIN="$transport_root/.tools/bin"
export GOPATH="$transport_root/.tools/gopath"
export CLANG_MODULE_CACHE_PATH="$transport_root/.tools/clang-module-cache"
export SWIFT_MODULECACHE_PATH="$transport_root/.tools/swift-module-cache"
mkdir -p "$transport_root/.tools"
cd "$transport_root/mobile-core"
upstream_version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["moduleVersion"])' "$transport_root/vendor/syncthing/mobile-extension/pin.json")
# Every step that reaches the network goes through here. A build machine's network drops a request
# now and then, and a step that is asked again picks up where the module cache left off. After four
# attempts the step's own message is the failure.
fetch() {
  attempt=1
  until "$@"; do
    if [ "$attempt" -ge 4 ]; then
      echo "FAIL: still failing after $attempt attempts: $*" >&2
      return 1
    fi
    echo "Attempt $attempt failed, trying again: $*" >&2
    sleep $((attempt * 5))
    attempt=$((attempt + 1))
  done
}
fetch "$go_binary" -C "$transport_root/.tools" mod download "github.com/syncthing/syncthing@$upstream_version"
python3 "$transport_root/scripts/prepare_mobile_source.py" "$GOMODCACHE" "$transport_root/.tools/syncthing-mobile"
fetch "$go_binary" mod download
# gomobile writes the go.mod of the module it generates from `go list -m -json all`, the whole
# module graph, which reads about a hundred go.mod files that `go mod download` leaves out. It
# throws that command's error away: one failed lookup left an empty go.mod, and the bind stopped
# later at "go mod tidy failed ... error reading go.mod: missing module declaration" (Xcode Cloud
# build 1940). So the graph is read here first, where a failure is retried and says what it was.
# With those files in the module cache, gomobile's own reading needs no network.
fetch "$go_binary" list -m -json all >/dev/null
# The app build (Scripts/build-office-transport.sh) skips this: CI tests the transport in its
# own job. A hand-run keeps the tests.
if [ "${AVENKIN_TRANSPORT_SKIP_TESTS:-0}" != "1" ]; then
  "$go_binary" test -tags noassets ./...
fi
"$go_binary" install golang.org/x/mobile/cmd/gobind
# iOS bind needs the pinned gobind above. `gomobile init` is Android preparation and
# re-installs gobind@latest over the network, which would defeat this offline pinned build.
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFT_MODULECACHE_PATH"
mkdir -p "$transport_root/Frameworks"
# libsqlite3: Syncthing's database driver calls the system's SQLite. Without it the driver compiles
# its own copy into the framework, which then replaces Apple's for the whole app that links it,
# without the full-text search the app's recall is built on. The check below holds that.
# The bind is retried too: its `go mod tidy` fetches more. The module gomobile generates requires
# the whole graph, and Go selects versions for it that this module never uses (with every module
# of this graph already fetched, it still asked for github.com/chzyer/readline@v1.5.1). Those
# cannot be listed ahead of time without redoing gomobile's work.
fetch "$go_binary" tool gomobile bind -target ios/arm64,iossimulator/arm64,iossimulator/amd64 -iosversion 18.0 -tags noassets,libsqlite3,sqlite_omit_load_extension -o "$transport_root/Frameworks/Mobilecore.xcframework" .
for library in "$transport_root"/Frameworks/Mobilecore.xcframework/*/Mobilecore.framework/Mobilecore; do
  defined=$(nm -gU "$library" 2>/dev/null | grep -c ' T _sqlite3_' || true)
  if [ "$defined" != "0" ]; then
    echo "FAIL: $library defines $defined SQLite symbols; it must use the system SQLite." >&2
    rm -rf "$transport_root/Frameworks/Mobilecore.xcframework"
    exit 1
  fi
done
