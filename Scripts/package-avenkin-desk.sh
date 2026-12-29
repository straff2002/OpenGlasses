#!/usr/bin/env bash
#
# Package avenkin-desk (Tools/avenkin-desk, Plan IC) for people to install:
#
#   Avenkin-Desk-<version>-mac.dmg              an app for Apple silicon and Intel Macs, signed
#   Avenkin-Desk-<version>-windows-x64.zip      two programs, not signed: "Avenkin Desk.exe" shows the
#                                               icon, avenkin-desk.exe is for commands and agents
#   Avenkin-Desk-<version>-windows-arm64.zip    the same
#   Avenkin-Desk-<version>-linux-x64.tar.gz     the program
#   Avenkin-Desk-<version>-linux-arm64.tar.gz   the same
#   SHA256SUMS
#
# Run on a Mac with the Developer ID certificate. It publishes nothing.
#
# Usage:
#   Scripts/package-avenkin-desk.sh <version> [output-dir]
#
#   NOTARY_PROFILE=<name>  also sends the disk image to Apple and staples the answer to it. Make the
#                          profile once with `xcrun notarytool store-credentials <name>`.
#                          Without it the image is signed only, and macOS refuses to open the download.
#   ALLOW_OTHER_GO=1       builds with another Go than the one CI tests with.
#   SIGN_IDENTITY=<name>   the certificate; "Developer ID Application" unless given. "-" signs for
#                          this computer only, to try the packaging.

set -euo pipefail

version="${1:-}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: $0 <version, like 0.1.0> [output-dir]" >&2
  exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source_dir="$root/Tools/avenkin-desk"
out="${2:-$root/build/avenkin-desk-$version}"
identity="${SIGN_IDENTITY:-Developer ID Application}"
if [[ -e "$out" && -n "$(ls -A "$out")" ]]; then
  echo "$out isn't empty. Give another folder." >&2
  exit 1
fi
# The Go that CI tests with, so a release is built by the same one.
wanted_go="$(sed -n "s/^ *GO_VERSION: *'\([0-9.]*\)'.*/\1/p" "$root/.github/workflows/avenkin-desk.yml")"
this_go="$(cd "$source_dir" && go version | awk '{ print $3 }')"
if [[ "$this_go" != "go$wanted_go" && "${ALLOW_OTHER_GO:-}" != 1 ]]; then
  echo "This needs Go ${wanted_go:-(no version found in avenkin-desk.yml)}, and this computer has ${this_go#go}." >&2
  echo "Install that one, or set ALLOW_OTHER_GO=1 to build with this one." >&2
  exit 1
fi
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

compile() { # system processor file [linker flags]
  # The Mac's menu bar needs Apple's own frameworks, so only that build uses the C compiler.
  local c=0
  [[ "$1" == darwin ]] && c=1
  (cd "$source_dir" && GOOS="$1" GOARCH="$2" CGO_ENABLED=$c MACOSX_DEPLOYMENT_TARGET=13.0 \
    CGO_CFLAGS="-O2 -mmacosx-version-min=13.0" CGO_LDFLAGS="-mmacosx-version-min=13.0" \
    go build -trimpath -ldflags "-s -w -X main.programVersion=$version ${4:-}" -o "$3" .)
}

# The licences of what is compiled in: Go's own library, and four small ones.
notices="$work/LICENCES.txt"
go_licence="$(go env GOROOT)/LICENSE"
[[ -f "$go_licence" ]] || go_licence="$(dirname "$(go env GOROOT)")/LICENSE" # where Homebrew keeps it
{
  echo "Avenkin Desk $version is made by SKUNKWORKS NZ LIMITED. Its source and licence are at"
  echo "https://github.com/straff2002/OpenGlasses"
  echo
  echo "It includes the Go standard library:"
  echo
  cat "$go_licence"
  for module in rsc.io/qr fyne.io/systray golang.org/x/sys github.com/coder/websocket; do
    echo
    echo "It includes $module:"
    echo
    cat "$(cd "$source_dir" && go list -m -f '{{.Dir}}' "$module")"/LICENSE*
  done
} > "$notices"

# --- Windows and Linux -----------------------------------------------------------------------------

for processor in amd64 arm64; do
  name="${processor/amd64/x64}"

  folder="$work/windows-$name/avenkin-desk"
  mkdir -p "$folder"
  compile windows "$processor" "$folder/avenkin-desk.exe"
  compile windows "$processor" "$folder/Avenkin Desk.exe" "-H=windowsgui -X main.iconBuild=yes"
  cp "$notices" "$folder/"
  (cd "$work/windows-$name" && zip -qrX "$out/Avenkin-Desk-$version-windows-$name.zip" "avenkin-desk")

  folder="$work/linux-$name/avenkin-desk-$version"
  mkdir -p "$folder"
  compile linux "$processor" "$folder/avenkin-desk"
  cp "$notices" "$folder/"
  COPYFILE_DISABLE=1 tar -C "$work/linux-$name" --uid 0 --gid 0 -czf "$out/Avenkin-Desk-$version-linux-$name.tar.gz" "avenkin-desk-$version"
done

# --- Mac -------------------------------------------------------------------------------------------

app="$work/image/Avenkin Desk.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/mark.iconset"
compile darwin arm64 "$work/arm64"
compile darwin amd64 "$work/amd64"
lipo -create "$work/arm64" "$work/amd64" -output "$app/Contents/MacOS/avenkin-desk"
cp "$notices" "$app/Contents/Resources/"
oldest="$(vtool -show-build "$work/arm64" | awk '$1 == "minos" { print $2 }')"

for size in 16 32 128 256 512; do
  sips -z $size $size "$root/site/press/avenkin-dark-1024.png" --out "$work/mark.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$root/site/press/avenkin-dark-1024.png" --out "$work/mark.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$work/mark.iconset" -o "$app/Contents/Resources/mark.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>com.avenkin.desk</string>
	<key>CFBundleName</key><string>Avenkin Desk</string>
	<key>CFBundleExecutable</key><string>avenkin-desk</string>
	<key>CFBundleIconFile</key><string>mark</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$version</string>
	<key>CFBundleVersion</key><string>$version</string>
	<key>LSMinimumSystemVersion</key><string>$oldest</string>
	<key>LSUIElement</key><true/>
	<key>NSHumanReadableCopyright</key><string>© 2026 SKUNKWORKS NZ LIMITED</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null

stamp=(--timestamp)
[[ "$identity" == "-" ]] && stamp=(--timestamp=none)
codesign --force --options runtime "${stamp[@]}" --sign "$identity" "$app"
codesign --verify --strict --deep "$app"

ln -s /Applications "$work/image/Applications"
image="$out/Avenkin-Desk-$version-mac.dmg"
hdiutil create -quiet -volname "Avenkin Desk" -srcfolder "$work/image" -format UDZO "$image"
codesign --force "${stamp[@]}" --sign "$identity" "$image"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$image"
  spctl -a -vv -t open --context context:primary-signature "$image"
else
  echo "NOT NOTARISED: don't publish this disk image. Set NOTARY_PROFILE to have Apple check it." >&2
fi

(cd "$out" && shasum -a 256 Avenkin-Desk-* > SHA256SUMS && cat SHA256SUMS)
echo "Packaged in $out"
