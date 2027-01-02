#!/bin/bash
# Builds Vendor/LlamaCpp/Frameworks/llama.xcframework from the exact llama.cpp revision pinned in
# Vendor/LlamaCpp/REVISION (Plan DZ P1 — the GGUF local-inference runtime).
#
# The output is a *static* xcframework (one merged libllama.a per slice plus the C headers),
# matching the shape already vendored for sherpa-onnx. Static means no embedded dylib to sign,
# no install-name dance, and no framework bundle whose Info.plist can fail App Store validation.
#
# Slices: ios-arm64 (device) and an iOS simulator slice — arm64, plus x86_64 when the installed
# SDK still supports it, so an Intel Mac can run the simulator suite.
#
# Reproducibility, and its honest limit: the *sources* are reproducible — the revision is pinned
# by commit and cross-checked against its tag before anything compiles. The *bytes* are not, and
# saying otherwise would be a claim this script cannot back: a static archive carries build paths
# and a toolchain fingerprint, so a different Xcode produces a different digest from identical
# sources. So the drift check is conditioned on the thing that actually explains a difference:
#
#   * same revision, same options, same toolchain, different digest → unexplained. Hard failure.
#   * different revision, options or toolchain                      → explained. Says so loudly,
#                                                                     records the new digests.
#   * --strict                                                      → any difference fails.
#   * --update-sums                                                 → record without comparing.
#
# SHA256SUMS holds the digests; BUILD-INFO holds what produced them. Both are tracked; the
# xcframework itself is not.
#
# Usage:
#   Scripts/build-llamacpp-framework.sh [--update-sums] [--strict] [--clean] [--jobs N]
#                                       [--sim-archs "arm64;x86_64"]
#
# Idempotent: with the framework already present and matching SHA256SUMS, it validates and exits
# without recompiling. Pass --clean to force a from-scratch rebuild.
#
# Requires cmake (brew install cmake) and Xcode command line tools.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
vendor_dir="$repo_root/Vendor/LlamaCpp"
work_dir="$vendor_dir/.build"          # gitignored: checkout + cmake build trees
src_dir="$work_dir/llama.cpp"
frameworks_dir="$vendor_dir/Frameworks"
xcframework="$frameworks_dir/llama.xcframework"
sums_file="$vendor_dir/SHA256SUMS"
build_info_file="$vendor_dir/BUILD-INFO"

update_sums=0
strict=0
clean=0
jobs="$(sysctl -n hw.logicalcpu)"
sim_archs=""

while [ $# -gt 0 ]; do
  case "$1" in
    --update-sums) update_sums=1; shift ;;
    --strict)      strict=1; shift ;;
    --clean)       clean=1; shift ;;
    --jobs)        jobs="$2"; shift 2 ;;
    --sim-archs)   sim_archs="$2"; shift 2 ;;
    -h|--help)     sed -n '2,33p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

die() { echo "build-llamacpp-framework: $*" >&2; exit 1; }

command -v cmake >/dev/null 2>&1 || die "cmake not found. Install it (brew install cmake) and re-run."
command -v xcrun >/dev/null 2>&1 || die "xcrun not found. Install the Xcode command line tools."

# --- the pin -----------------------------------------------------------------------------------
[ -f "$vendor_dir/REVISION" ] || die "missing $vendor_dir/REVISION"
revision_value() { sed -n "s/^$1=//p" "$vendor_dir/REVISION" | head -n 1; }
LLAMA_REPO="$(revision_value repository)"
LLAMA_TAG="$(revision_value tag)"
LLAMA_COMMIT="$(revision_value commit)"
[ -n "$LLAMA_REPO" ] && [ -n "$LLAMA_TAG" ] && [ -n "$LLAMA_COMMIT" ] \
  || die "REVISION must define repository=, tag= and commit="
case "$LLAMA_COMMIT" in
  [0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
  *) die "commit= must be a full 40-character hex sha, got '$LLAMA_COMMIT'" ;;
esac
[ "${#LLAMA_COMMIT}" -eq 40 ] || die "commit= must be a full 40-character sha, got '$LLAMA_COMMIT'"

# --- the deployment target, taken from the project spec rather than duplicated -------------------
# A framework built for an older minimum than the app's is a link-time surprise nobody looks for,
# so read it from the one place that defines it and fail if the spec stops looking like this.
IOS_MIN_OS_VERSION="$(sed -n '/^  deploymentTarget:/,/^  [a-zA-Z]/p' "$repo_root/project.base.yml" \
                      | sed -n 's/^ *iOS: *"\{0,1\}\([0-9.]*\)"\{0,1\} *$/\1/p' | head -n 1)"
[ -n "$IOS_MIN_OS_VERSION" ] \
  || die "could not read options.deploymentTarget.iOS from project.base.yml — the spec's shape changed"

# --- simulator architectures --------------------------------------------------------------------
# x86_64 costs a second compile of every translation unit, so only ask for it when the installed
# simulator SDK still has the slice. Apple removes architectures from SDKs over time; when that
# happens this quietly narrows to arm64 instead of failing a build nobody changed.
if [ -z "$sim_archs" ]; then
  sim_sdk_path="$(xcrun --sdk iphonesimulator --show-sdk-path 2>/dev/null || true)"
  probe_dir="$(mktemp -d)"
  printf 'int main(void){return 0;}\n' > "$probe_dir/probe.c"
  if [ -n "$sim_sdk_path" ] && xcrun --sdk iphonesimulator clang -arch x86_64 \
       -target "x86_64-apple-ios${IOS_MIN_OS_VERSION}-simulator" \
       -c "$probe_dir/probe.c" -o "$probe_dir/probe.o" >/dev/null 2>&1; then
    sim_archs="arm64;x86_64"
  else
    sim_archs="arm64"
    echo "note: the installed iphonesimulator SDK cannot build x86_64 — simulator slice is arm64 only."
  fi
  rm -rf "$probe_dir"
fi

# --- build options ------------------------------------------------------------------------------
# Everything that is not the inference library is off: no CLI tools, examples, tests, server, web
# UI, common utils or OpenSSL. LLAMA_BUILD_COMMON stays off: the chat part of common/ that the GGUF
# tool path needs (Plan MQ P2) is built by its own configure below, without the downloader and HTTP
# code that upstream's common target carries. LLAMA_BUILD_MTMD stays off for the same reason: the
# picture part of tools/mtmd that the GGUF photo path needs (Plan PG P3) has its own configure too,
# without the audio, video and file-decoding code upstream's target carries.
#
# GGML_METAL_EMBED_LIBRARY embeds the kernel *source* into a __ggml_metallib data section, so
# there is no default.metallib resource to ship or fail to find at runtime.
warning_flags="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument"

# Release objects carry DWARF, and DWARF records the absolute path of every source file, so the
# same sources built from two checkouts produced different bytes — and shipped a developer's home
# directory inside the engine. Rewriting the repo's prefix to a fixed name removes both. It is
# half the story: see normalize_merge for the member names, which no compiler flag reaches.
path_flags="-ffile-prefix-map=${repo_root}=/OpenGlasses"

COMMON_CMAKE_ARGS=(
  -DCMAKE_SYSTEM_NAME=iOS
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${IOS_MIN_OS_VERSION}"
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY=""
  -DBUILD_SHARED_LIBS=OFF
  -DLLAMA_BUILD_APP=OFF
  -DLLAMA_BUILD_COMMON=OFF
  -DLLAMA_BUILD_EXAMPLES=OFF
  -DLLAMA_BUILD_TOOLS=OFF
  -DLLAMA_BUILD_TESTS=OFF
  -DLLAMA_BUILD_SERVER=OFF
  -DLLAMA_BUILD_UI=OFF
  -DLLAMA_USE_PREBUILT_UI=OFF
  -DLLAMA_BUILD_MTMD=OFF
  -DLLAMA_OPENSSL=OFF
  -DGGML_METAL=ON
  -DGGML_METAL_EMBED_LIBRARY=ON
  -DGGML_BLAS=ON
  -DGGML_BLAS_VENDOR=Apple
  -DGGML_ACCELERATE=ON
  -DGGML_OPENMP=OFF
  -DGGML_NATIVE=OFF
  -DCMAKE_C_FLAGS="$warning_flags $path_flags"
  -DCMAKE_CXX_FLAGS="$warning_flags $path_flags"
)

# Cache entries asserted after configure. Configuring is not the same as configuring the way we
# asked: a stale cache, a renamed upstream option, or a default that moved would all otherwise
# ship a differently-built engine under the same revision.
EXPECTED_CACHE=(
  "BUILD_SHARED_LIBS:OFF"
  "LLAMA_BUILD_COMMON:OFF"
  "LLAMA_BUILD_EXAMPLES:OFF"
  "LLAMA_BUILD_TOOLS:OFF"
  "LLAMA_BUILD_TESTS:OFF"
  "LLAMA_BUILD_SERVER:OFF"
  "LLAMA_BUILD_MTMD:OFF"
  "GGML_METAL:ON"
  "GGML_METAL_EMBED_LIBRARY:ON"
  "GGML_BLAS:ON"
  "GGML_ACCELERATE:ON"
  "GGML_OPENMP:OFF"
  "GGML_NATIVE:OFF"
)

# Public headers copied into the xcframework. llama-cpp.h is deliberately excluded: it is a C++
# RAII convenience header, and this package's whole point is that only C crosses into Swift.
HEADERS=(
  "include/llama.h"
  "ggml/include/ggml.h"
  "ggml/include/ggml-alloc.h"
  "ggml/include/ggml-backend.h"
  "ggml/include/ggml-blas.h"
  "ggml/include/ggml-cpu.h"
  "ggml/include/ggml-metal.h"
  "ggml/include/ggml-opt.h"
  "ggml/include/gguf.h"
)

# Plan MQ P2: the headers of llama.cpp's chat code, for the wrapper's chat bridge
# (Sources/LlamaCppWrapper/LlamaCppChat.mm) and nothing else — they are C++, and Swift sees only
# the bridge's C functions. They go under llama-common/ with their own directory layout: their
# quoted includes ("common.h", "jinja/parser.h") resolve beside them, and generic names such as
# common.h or log.h cannot collide with another vendored framework's headers in Xcode's shared
# include directory. llama-cpp.h, excluded above, is here because common.h includes it.
COMMON_HEADERS=(
  "common/chat.h"
  "common/common.h"
  "common/json.h"
  "common/json-schema.h"
  "common/log.h"
  "common/peg-parser.h"
  "common/trie.h"
  "common/unicode.h"
  "common/jinja/caps.h"
  "common/jinja/lexer.h"
  "common/jinja/parser.h"
  "common/jinja/runtime.h"
  "common/jinja/string.h"
  "common/jinja/utils.h"
  "common/jinja/value.h"
  "include/llama-cpp.h"
)

# The chat library's own configure (Vendor/LlamaCpp/chat/CMakeLists.txt): the same toolchain, the
# same flags, and the pinned checkout as its source. Only what a C++ compile needs is passed; the
# engine options above belong to the engine's configure.
CHAT_CMAKE_ARGS=(
  -DCMAKE_SYSTEM_NAME=iOS
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${IOS_MIN_OS_VERSION}"
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY=""
  -DBUILD_SHARED_LIBS=OFF
  -DCMAKE_CXX_FLAGS="$warning_flags $path_flags"
)
chat_project_dir="$vendor_dir/chat"
[ -f "$chat_project_dir/CMakeLists.txt" ] || die "missing $chat_project_dir/CMakeLists.txt"

# Plan PG P3: the picture library's one public header, for the wrapper's photo bridge
# (Sources/LlamaCppWrapper/LlamaCppVision.mm) and nothing else. Its own directory, for the reason
# the chat headers have theirs.
VISION_HEADERS=(
  "tools/mtmd/mtmd.h"
)

# The picture library's own configure (Vendor/LlamaCpp/vision/CMakeLists.txt), as the chat library's.
VISION_CMAKE_ARGS=("${CHAT_CMAKE_ARGS[@]}")
vision_project_dir="$vendor_dir/vision"
[ -f "$vision_project_dir/CMakeLists.txt" ] || die "missing $vision_project_dir/CMakeLists.txt"

# --- fast path ----------------------------------------------------------------------------------
# --update-sums is a request to record what this configuration produces, so it has to reach the
# recording step: taking the fast path would accept the request and do nothing with it.
if [ "$clean" -eq 0 ] && [ "$update_sums" -eq 0 ] && [ -d "$xcframework" ] && [ -f "$sums_file" ]; then
  if (cd "$vendor_dir" && shasum -a 256 -c "$sums_file" >/dev/null 2>&1); then
    echo "llama.xcframework already built at ${LLAMA_TAG} (${LLAMA_COMMIT:0:12}) and matches SHA256SUMS."
    exit 0
  fi
  echo "llama.xcframework present but does not match SHA256SUMS — rebuilding."
fi

# --- source ---------------------------------------------------------------------------------------
mkdir -p "$work_dir"
if [ ! -d "$src_dir/.git" ]; then
  echo "Cloning $LLAMA_REPO …"
  git clone --filter=blob:none --no-checkout "$LLAMA_REPO" "$src_dir"
fi
git -C "$src_dir" remote set-url origin "$LLAMA_REPO"
if ! git -C "$src_dir" cat-file -e "${LLAMA_COMMIT}^{commit}" 2>/dev/null; then
  git -C "$src_dir" fetch --tags --force origin
fi
git -C "$src_dir" cat-file -e "${LLAMA_COMMIT}^{commit}" 2>/dev/null \
  || die "pinned commit $LLAMA_COMMIT is not in $LLAMA_REPO"

# Tag/commit cross-check. An upstream tag that has been moved off the pinned commit is exactly the
# supply-chain drift this pin exists to catch, so say so and stop; the build itself still uses the
# commit, never the tag.
upstream_tag_commit="$(git -C "$src_dir" ls-remote "$LLAMA_REPO" "refs/tags/${LLAMA_TAG}^{}" 2>/dev/null | awk '{print $1}')"
if [ -z "$upstream_tag_commit" ]; then
  upstream_tag_commit="$(git -C "$src_dir" ls-remote "$LLAMA_REPO" "refs/tags/${LLAMA_TAG}" 2>/dev/null | awk '{print $1}')"
fi
if [ -n "$upstream_tag_commit" ] && [ "$upstream_tag_commit" != "$LLAMA_COMMIT" ]; then
  die "upstream tag ${LLAMA_TAG} now points at ${upstream_tag_commit}, not the pinned ${LLAMA_COMMIT}.
     Either the tag moved or REVISION is wrong. Resolve it deliberately; do not build."
fi
[ -n "$upstream_tag_commit" ] || echo "warning: could not reach $LLAMA_REPO to cross-check tag ${LLAMA_TAG}; building the pinned commit."

git -C "$src_dir" checkout --quiet --detach "$LLAMA_COMMIT"
head_commit="$(git -C "$src_dir" rev-parse HEAD)"
[ "$head_commit" = "$LLAMA_COMMIT" ] || die "checkout landed on $head_commit, expected $LLAMA_COMMIT"
echo "Building llama.cpp ${LLAMA_TAG} (${LLAMA_COMMIT}) for iOS ${IOS_MIN_OS_VERSION}."

# --- build ------------------------------------------------------------------------------------
# Cache values carry a type (BOOL, STRING, UNINITIALIZED …) that varies with how the entry was
# declared, so match on the key and take whatever follows the type rather than assuming one.
cache_value() { sed -n "s/^$2:[A-Z]*=//p" "$1/CMakeCache.txt" | head -n 1; }

assert_cache() { # build_dir sysroot archs
  local build_dir="$1" sysroot="$2" archs="$3" entry key want got
  [ -f "$build_dir/CMakeCache.txt" ] || die "no CMakeCache.txt in $build_dir"
  for entry in "${EXPECTED_CACHE[@]}"; do
    key="${entry%%:*}"; want="${entry##*:}"
    got="$(cache_value "$build_dir" "$key")"
    [ -n "$got" ] || die "cmake cache has no ${key} — upstream renamed or removed the option"
    [ "$got" = "$want" ] || die "cmake cache has ${key}=${got}, expected ${want}"
  done
  got="$(cache_value "$build_dir" CMAKE_OSX_DEPLOYMENT_TARGET)"
  [ "$got" = "$IOS_MIN_OS_VERSION" ] \
    || die "cmake cache targets iOS '${got}', expected ${IOS_MIN_OS_VERSION}"
  got="$(cache_value "$build_dir" CMAKE_OSX_SYSROOT)"
  [ "$got" = "$sysroot" ] || die "cmake cache sysroot is '${got}', expected ${sysroot}"
  got="$(cache_value "$build_dir" CMAKE_OSX_ARCHITECTURES)"
  [ "$got" = "$archs" ] || die "cmake cache architectures are '${got}', expected ${archs}"
}

build_slice() { # name sysroot archs
  local name="$1" sysroot="$2" archs="$3"
  local build_dir="$work_dir/build-$name"
  [ "$clean" -eq 1 ] && rm -rf "$build_dir"
  echo "--- configuring $name ($archs, $sysroot) ---"
  cmake -B "$build_dir" -S "$src_dir" -G Xcode \
    "${COMMON_CMAKE_ARGS[@]}" \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sysroot" >/dev/null
  assert_cache "$build_dir" "$sysroot" "$archs"
  echo "--- building $name ---"
  cmake --build "$build_dir" --config Release -j "$jobs" -- -quiet
}

build_chat_slice() { # name sysroot archs
  local name="$1" sysroot="$2" archs="$3"
  local build_dir="$work_dir/build-chat-$name"
  [ "$clean" -eq 1 ] && rm -rf "$build_dir"
  echo "--- configuring chat $name ($archs, $sysroot) ---"
  cmake -B "$build_dir" -S "$chat_project_dir" -G Xcode \
    "${CHAT_CMAKE_ARGS[@]}" \
    -DLLAMA_SOURCE_DIR="$src_dir" \
    -DOG_LLAMA_COMMIT="$LLAMA_COMMIT" \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sysroot" >/dev/null
  local got
  got="$(cache_value "$build_dir" LLAMA_SOURCE_DIR)"
  [ "$got" = "$src_dir" ] || die "chat cmake cache builds '${got}', expected the pinned checkout ${src_dir}"
  got="$(cache_value "$build_dir" CMAKE_OSX_DEPLOYMENT_TARGET)"
  [ "$got" = "$IOS_MIN_OS_VERSION" ] || die "chat cmake cache targets iOS '${got}', expected ${IOS_MIN_OS_VERSION}"
  got="$(cache_value "$build_dir" CMAKE_OSX_SYSROOT)"
  [ "$got" = "$sysroot" ] || die "chat cmake cache sysroot is '${got}', expected ${sysroot}"
  got="$(cache_value "$build_dir" CMAKE_OSX_ARCHITECTURES)"
  [ "$got" = "$archs" ] || die "chat cmake cache architectures are '${got}', expected ${archs}"
  echo "--- building chat $name ---"
  cmake --build "$build_dir" --config Release -j "$jobs" -- -quiet
}

build_vision_slice() { # name sysroot archs
  local name="$1" sysroot="$2" archs="$3"
  local build_dir="$work_dir/build-vision-$name"
  [ "$clean" -eq 1 ] && rm -rf "$build_dir"
  echo "--- configuring vision $name ($archs, $sysroot) ---"
  cmake -B "$build_dir" -S "$vision_project_dir" -G Xcode \
    "${VISION_CMAKE_ARGS[@]}" \
    -DLLAMA_SOURCE_DIR="$src_dir" \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sysroot" >/dev/null
  local got
  got="$(cache_value "$build_dir" LLAMA_SOURCE_DIR)"
  [ "$got" = "$src_dir" ] || die "vision cmake cache builds '${got}', expected the pinned checkout ${src_dir}"
  got="$(cache_value "$build_dir" CMAKE_OSX_DEPLOYMENT_TARGET)"
  [ "$got" = "$IOS_MIN_OS_VERSION" ] || die "vision cmake cache targets iOS '${got}', expected ${IOS_MIN_OS_VERSION}"
  got="$(cache_value "$build_dir" CMAKE_OSX_SYSROOT)"
  [ "$got" = "$sysroot" ] || die "vision cmake cache sysroot is '${got}', expected ${sysroot}"
  got="$(cache_value "$build_dir" CMAKE_OSX_ARCHITECTURES)"
  [ "$got" = "$archs" ] || die "vision cmake cache architectures are '${got}', expected ${archs}"
  echo "--- building vision $name ---"
  cmake --build "$build_dir" --config Release -j "$jobs" -- -quiet
}

# Rebuild the merged archive with content-derived member names. CMake disambiguates colliding
# basenames (upstream has ggml.c beside ggml.cpp) by appending an MD5 of the source's *absolute*
# path, so two checkouts produce archives whose objects are byte-identical but whose members are
# named differently — and a digest over the archive then moves for a reason that means nothing.
# Naming each member after its own contents closes the last route from the build directory into
# the artefact, and is what lets a digest mismatch mean something again.
#
# The inputs are unpacked one at a time rather than the merged archive: the merge holds several
# members of the same name (every library brings its own ggml.o) and ar(1) overwrites same-named
# members as it extracts, which would silently drop objects. Fat archives are handled one
# architecture at a time because ar(1) refuses to read them at all.
normalize_merge() { # out_lib archs reference archives...
  local lib="$1" archs="$2" reference="$3"; shift 3
  local archives=("$@")
  local work; work="$(mktemp -d "$(dirname "$lib")/normalize.XXXXXX")"
  local normalized=() arch i a obj

  symbols() { xcrun nm -gj "$1" 2>/dev/null | grep -v ':$' | grep -v '^$' | LC_ALL=C sort -u; }

  for arch in $(printf '%s' "$archs" | tr ';' ' '); do
    local stage="$work/stage-$arch"; mkdir -p "$stage"
    i=0
    for a in "${archives[@]}"; do
      i=$((i + 1))
      local thin="$work/thin-$arch-$i.a" extract="$work/extract-$arch-$i"
      local have; have="$(xcrun lipo -archs "$a" 2>/dev/null || true)"

      # The build tree holds each library more than once — the fat one Xcode assembles and the
      # per-architecture halves it was assembled from — and the collect-everything find(1) above
      # picks up all of them. An archive without this slice is skipped, never copied: feeding
      # arm64 objects into the x86_64 stage is how this first went wrong. Objects that land on
      # the same content hash are the same object arriving twice, and collapse into one.
      printf '%s\n' $have | grep -qx "$arch" || continue
      mkdir -p "$extract"
      if [ "$have" = "$arch" ]; then cp "$a" "$thin"
      else xcrun lipo -thin "$arch" "$a" -output "$thin" || die "could not thin $(basename "$a") to $arch"
      fi
      ( cd "$extract" && xcrun ar x "$thin" ) || die "could not read $(basename "$a") ($arch)"

      local members files
      members="$(xcrun ar t "$thin" | wc -l | tr -d ' ')"
      files="$(find "$extract" -type f | wc -l | tr -d ' ')"
      [ "$members" -eq "$files" ] \
        || die "extracting $(basename "$a") ($arch) yielded $files files for $members members"

      while IFS= read -r obj; do
        mv "$obj" "$stage/$(shasum -a 256 "$obj" | cut -d' ' -f1).o"
      done < <(find "$extract" -type f)
    done

    local sorted=()
    while IFS= read -r obj; do sorted+=("$obj"); done < <(find "$stage" -name '*.o' | LC_ALL=C sort)
    [ "${#sorted[@]}" -gt 0 ] || die "no objects staged for $arch"
    ZERO_AR_DATE=1 xcrun libtool -static -o "$work/normalized-$arch.a" "${sorted[@]}" 2>/dev/null \
      || die "libtool failed rebuilding the $arch archive"

    # Renaming and de-duplicating members must not move a single symbol.
    local ref_thin="$work/reference-$arch.a"
    if [ "$(xcrun lipo -archs "$reference" 2>/dev/null)" = "$arch" ]; then cp "$reference" "$ref_thin"
    else xcrun lipo -thin "$arch" "$reference" -output "$ref_thin" || die "could not thin the reference to $arch"
    fi
    diff <(symbols "$ref_thin") <(symbols "$work/normalized-$arch.a") >/dev/null \
      || die "normalising the $arch archive changed its symbols"

    normalized+=("$work/normalized-$arch.a")
  done

  if [ "${#normalized[@]}" -gt 1 ]; then
    xcrun lipo -create "${normalized[@]}" -output "$lib" || die "lipo failed rebuilding $(basename "$lib")"
  else
    cp "${normalized[0]}" "$lib"
  fi
  rm -rf "$work"
}

merge_slice() { # name archs -> writes $work_dir/merged/<name>/libllama.a
  local name="$1" archs="$2"
  local build_dir="$work_dir/build-$name"
  local out_dir="$work_dir/merged/$name"
  rm -rf "$out_dir"; mkdir -p "$out_dir"

  # Collect every static archive the build produced rather than naming them: upstream moves and
  # adds libraries (vendor/hash arrived this way), and a hard-coded list silently drops symbols.
  # The chat library (Plan MQ P2) and the picture library (Plan PG P3) are their own configures, so
  # their build trees are searched too.
  local archives=()
  while IFS= read -r a; do archives+=("$a"); done < <(find "$build_dir" "$work_dir/build-chat-$name" "$work_dir/build-vision-$name" -name '*.a' -type f | sort)
  [ "${#archives[@]}" -gt 0 ] || die "$name produced no static archives"
  local names; names="$(printf '%s\n' "${archives[@]}" | xargs -n 1 basename | sort)"
  for required in libllama.a libggml.a libggml-base.a libggml-cpu.a libggml-metal.a libggml-blas.a libllama-chat.a libllama-vision.a; do
    printf '%s\n' "$names" | grep -qx "$required" \
      || die "$name is missing $required — check the build options"
  done

  # Multiple architectures mean libtool sees objects that do not match whichever it is scanning;
  # those warnings are noise, the error path is still checked by the exit status.
  xcrun libtool -static -o "$out_dir/libllama.a" "${archives[@]}" 2>/dev/null \
    || die "libtool failed merging $name"
  cp "$out_dir/libllama.a" "$out_dir/libllama.reference.a"
  normalize_merge "$out_dir/libllama.a" "$archs" "$out_dir/libllama.reference.a" "${archives[@]}"
  rm -f "$out_dir/libllama.reference.a"

  local want got
  want="$(printf '%s' "$archs" | tr ';' ' ')"
  got="$(xcrun lipo -archs "$out_dir/libllama.a")"
  for arch in $want; do
    printf '%s\n' $got | grep -qx "$arch" \
      || die "$name libllama.a has architectures '$got', missing $arch"
  done
  echo "$name: $(printf '%s' "$got") — $(du -h "$out_dir/libllama.a" | cut -f1)"
}

# The engine's no-network posture (NOTICES.md), checked on every build rather than once by hand:
# the device archive may reference no socket, resolver, URL-loading or TLS symbol. Linking chat
# (Plan MQ P2) is what made this worth automating — upstream's common library carries a
# downloader, and the subset that keeps it out is a list someone could one day extend.
assert_no_network() { # archive
  local hits
  hits="$(xcrun nm -u -arch arm64 "$1" 2>/dev/null | sort -u \
          | grep -E '^_(socket|connect|getaddrinfo|gethostbyname|curl_|SSL_|CF(URL|HTTP|Stream|Socket|Network)|nw_|OBJC_CLASS_\$_NSURL(Session|Connection|Request))' || true)"
  [ -z "$hits" ] || die "the engine archive references network symbols:
$hits"
}

# The picture library leaves out most of upstream's encoders, and `left-out.cpp` stands in for each
# one the loader still names. A static archive hides a missing stand-in until the app links, so the
# whole picture library is linked here, every member of it, against the merged engine: an undefined
# symbol fails the engine build by name. The same link shows the parts that must stay out did.
assert_vision_links() { # name sysroot target-triple
  local name="$1" sysroot="$2" target="$3"
  local archive out hits
  archive="$(find "$work_dir/build-vision-$name" -name libllama-vision.a -path '*Release*' | head -n 1)"
  [ -n "$archive" ] || die "no libllama-vision.a was built for $name"
  out="$work_dir/merged/$name/vision-link-check.dylib"
  xcrun --sdk "$sysroot" clang++ -target "$target" -dynamiclib -o "$out" \
    -Wl,-force_load,"$archive" "$work_dir/merged/$name/libllama.a" \
    -framework Foundation -framework Metal -framework Accelerate \
    || die "the picture library does not link for $name: add what is undefined to Vendor/LlamaCpp/vision"
  hits="$(xcrun nm "$out" | awk '{print $NF}' \
          | grep -E '^_(ma_(decoder|device|engine)_|stbi_|wuffs_|mtmd_helper_|subprocess_)' | sort -u || true)"
  rm -f "$out"
  [ -z "$hits" ] || die "the picture library carries audio, video or file-decoding code:
$hits"
}

build_slice ios-device iphoneos "arm64"
build_slice ios-sim iphonesimulator "$sim_archs"
build_chat_slice ios-device iphoneos "arm64"
build_chat_slice ios-sim iphonesimulator "$sim_archs"
build_vision_slice ios-device iphoneos "arm64"
build_vision_slice ios-sim iphonesimulator "$sim_archs"
merge_slice ios-device "arm64"
merge_slice ios-sim "$sim_archs"
assert_no_network "$work_dir/merged/ios-device/libllama.a"
assert_vision_links ios-device iphoneos "arm64-apple-ios${IOS_MIN_OS_VERSION}"
assert_vision_links ios-sim iphonesimulator "arm64-apple-ios${IOS_MIN_OS_VERSION}-simulator"

# --- headers ------------------------------------------------------------------------------------
headers_dir="$work_dir/Headers"
rm -rf "$headers_dir"; mkdir -p "$headers_dir"
for h in "${HEADERS[@]}"; do
  [ -f "$src_dir/$h" ] || die "expected header $h is missing at this revision"
  cp "$src_dir/$h" "$headers_dir/"
done
for h in "${COMMON_HEADERS[@]}"; do
  [ -f "$src_dir/$h" ] || die "expected header $h is missing at this revision"
  relative="${h#common/}"; relative="${relative#include/}"
  mkdir -p "$headers_dir/llama-common/$(dirname "$relative")"
  cp "$src_dir/$h" "$headers_dir/llama-common/$relative"
done
mkdir -p "$headers_dir/llama-vision"
for h in "${VISION_HEADERS[@]}"; do
  [ -f "$src_dir/$h" ] || die "expected header $h is missing at this revision"
  cp "$src_dir/$h" "$headers_dir/llama-vision/"
done
# Deliberately no module.modulemap. Xcode copies a static xcframework's headers into
# $BUILT_PRODUCTS_DIR/include, so two vendored xcframeworks that each ship one collide there —
# "Multiple commands produce .../include/module.modulemap", which is how this was found. The
# wrapper only needs the headers on the search path to #include "llama.h", and nothing should be
# importing the raw engine from Swift anyway: the C ABI in LlamaCppWrapper.h is the whole surface.

# --- xcframework ----------------------------------------------------------------------------------
rm -rf "$xcframework"
mkdir -p "$frameworks_dir"
xcrun xcodebuild -create-xcframework \
  -library "$work_dir/merged/ios-device/libllama.a" -headers "$headers_dir" \
  -library "$work_dir/merged/ios-sim/libllama.a"    -headers "$headers_dir" \
  -output "$xcframework" >/dev/null

# xcodebuild lists the slices in whatever order it happened to walk them, so two builds of
# identical inputs disagree in Info.plist alone — the last thing in the artefact that moved for
# no reason. Sorting the list by identifier makes the metadata as reproducible as the bytes.
python3 - "$xcframework/Info.plist" <<'CANONICALISE' || die "could not canonicalise Info.plist"
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    plist = plistlib.load(f)
plist["AvailableLibraries"].sort(key=lambda entry: entry["LibraryIdentifier"])
with open(path, "wb") as f:
    plistlib.dump(plist, f, sort_keys=True)
CANONICALISE

slice_count="$(/usr/libexec/PlistBuddy -c 'Print :AvailableLibraries' "$xcframework/Info.plist" \
               | grep -c 'LibraryIdentifier')"
[ "$slice_count" -eq 2 ] || die "xcframework has $slice_count slices, expected 2"
echo "Wrote $xcframework ($(du -sh "$xcframework" | cut -f1))"

# --- checksums and provenance ---------------------------------------------------------------------
new_sums="$work_dir/SHA256SUMS.new"
( cd "$vendor_dir" && find Frameworks/llama.xcframework -type f | LC_ALL=C sort \
    | xargs shasum -a 256 ) > "$new_sums"

# What produced these digests. Options are hashed rather than listed so the file stays short and
# a single changed flag still changes the fingerprint.
# The checkout path is written back out of the options before they are fingerprinted: the
# -ffile-prefix-map flag names this directory, so hashing the flags verbatim made the fingerprint
# move between checkouts and every build claim its bytes were "explained by the build options" —
# the one explanation that would hide a genuinely changed flag.
# The chat and picture libraries' arguments and source lists are build options too, and so are the
# two sources of our own the picture library compiles.
options_digest="$(printf '%s\n' "${COMMON_CMAKE_ARGS[@]}" "sim_archs=$sim_archs" \
                    "${CHAT_CMAKE_ARGS[@]}" "${COMMON_HEADERS[@]}" \
                    "chat_project=$(shasum -a 256 < "$chat_project_dir/CMakeLists.txt" | cut -d' ' -f1)" \
                    "${VISION_CMAKE_ARGS[@]}" "${VISION_HEADERS[@]}" \
                    "vision_project=$(cat "$vision_project_dir/CMakeLists.txt" "$vision_project_dir"/*.cpp | shasum -a 256 | cut -d' ' -f1)" \
                  | sed "s|$repo_root|/OpenGlasses|g" | shasum -a 256 | cut -d' ' -f1)"
new_info="$work_dir/BUILD-INFO.new"
{
  echo "revision=$LLAMA_COMMIT"
  echo "tag=$LLAMA_TAG"
  echo "ios_deployment_target=$IOS_MIN_OS_VERSION"
  echo "simulator_architectures=$sim_archs"
  echo "options_digest=$options_digest"
  echo "xcodebuild=$(xcrun xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
  echo "cmake=$(cmake --version | head -n 1)"
  # Recorded as provenance only. The artefact no longer depends on it — sources compile with
  # -ffile-prefix-map and the archive's members are named after their contents — so a build from
  # a different directory now has to produce the same bytes, and a difference it cannot explain
  # any other way is a real one worth stopping for.
  echo "build_root=$repo_root"
} > "$new_info"

previous_field() { [ -f "$build_info_file" ] && sed -n "s/^$1=//p" "$build_info_file" | head -n 1; }

# What this build actually produced, recorded next to the build tree rather than in the tracked
# files. Untracked by construction: $work_dir is gitignored. Consumers read it to know whether the
# artefact in the working copy is the one the committed digests describe.
built_sums="$work_dir/SHA256SUMS.built"
built_info="$work_dir/BUILD-INFO.built"

if [ "$update_sums" -eq 1 ] || [ ! -f "$sums_file" ]; then
  cp "$new_sums" "$built_sums"; cp "$new_info" "$built_info"
  mv "$new_sums" "$sums_file"; mv "$new_info" "$build_info_file"
  echo "Recorded $sums_file ($(wc -l < "$sums_file" | tr -d ' ') files) and $build_info_file."
elif diff -q "$sums_file" "$new_sums" >/dev/null; then
  # Matching bytes are not a reason to rewrite the record of what produced them: build_root alone
  # would differ in every checkout, which is the churn this set out to stop.
  mv "$new_sums" "$built_sums"; mv "$new_info" "$built_info"
  echo "SHA256SUMS verified ($(wc -l < "$sums_file" | tr -d ' ') files)."
else
  # A digest difference is only alarming when nothing that could explain it has changed.
  explained=""
  [ "$(previous_field revision)" = "$LLAMA_COMMIT" ] || explained="the pinned revision"
  [ -n "$explained" ] || [ "$(previous_field options_digest)" = "$options_digest" ] \
    || explained="the build options"
  [ -n "$explained" ] || [ "$(previous_field xcodebuild)" = "$(sed -n 's/^xcodebuild=//p' "$new_info")" ] \
    || explained="the Xcode toolchain"
  [ -n "$explained" ] || [ "$(previous_field cmake)" = "$(sed -n 's/^cmake=//p' "$new_info")" ] \
    || explained="the cmake version"

  if [ -z "$explained" ] || [ "$strict" -eq 1 ]; then
    echo "" >&2
    echo "DRIFT: the built artefact does not match the recorded Vendor/LlamaCpp/SHA256SUMS," >&2
    if [ -z "$explained" ]; then
      echo "and nothing in BUILD-INFO explains it: same revision, options, Xcode and cmake." >&2
    else
      echo "and --strict was requested (the difference is attributable to ${explained})." >&2
    fi
    diff "$sums_file" "$new_sums" | head -n 40 >&2
    echo "" >&2
    die "Resolve this deliberately. Re-run with --update-sums only once you know why the bytes
     changed, and say so in the commit — the recorded digests are what
     fetch-llamacpp-framework.sh validates a downloaded engine against."
  fi

  # Explained, so the build is legitimate and carries on — but the tracked files are left
  # exactly as committed. Rewriting them here is what made the digests unfalsifiable: a CI runner
  # whose Xcode is never the recorded one re-recorded on every run, and the test that compares
  # SHA256SUMS to the artefact then compared a file to the build that had just written it.
  # The as-built digests go beside the build tree instead, where the test and the fetch script
  # can find them and say plainly which build they describe.
  echo ""
  echo "NOTE: the artefact's digests differ from the recorded ones, explained by ${explained}."
  echo "      The recorded files are left untouched. This build's digests are in"
  echo "      $(printf '%s' "${built_sums#"$repo_root/"}") — re-run with --update-sums to adopt them."
  mv "$new_sums" "$built_sums"; mv "$new_info" "$built_info"
fi
rm -f "$new_sums" "$new_info"

( cd "$vendor_dir" && shasum -a 256 -c "$built_sums" >/dev/null ) \
  || die "the artefact does not match the digests this build just computed for it"
echo "llama.cpp ${LLAMA_TAG} (${LLAMA_COMMIT:0:12}) built and verified."
