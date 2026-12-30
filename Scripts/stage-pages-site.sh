#!/usr/bin/env bash
#
# Stage the public website into _site/ from an explicit allowlist (W06.3).
#
# The Pages workflow used to upload `path: .` — the entire checkout. That publishes whatever
# happens to be in the tree at the time, which for this repository includes compliance evidence
# (plans/, docs/plans/), signing material (Config/), vendored binaries and every line of source.
# Nothing had leaked, but the artifact's contents were decided by `.gitignore` rather than by
# anyone's judgement, and the next internal file added to the repo would have been published
# without a diff to review.
#
# So: copy an explicit list, then *independently* refuse to publish a staged tree that contains
# anything from a denied path. The second half is the point. An allowlist alone fails silently
# when someone adds a directory to it without thinking; the denylist runs over the staged listing
# and knows nothing about how that listing was produced, so a future allowlist mistake still
# stops the deploy instead of shipping.
#
# Usage:
#   Scripts/stage-pages-site.sh [output-dir]     # default: <repo>/_site
#
# Exit status is nonzero if an allowlisted path is missing (the site is incomplete) or if the
# staged tree contains a denied path (the site is over-broad). Either way the deploy should stop.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${1:-$repo_root/_site}"

# --- allowlist ------------------------------------------------------------------------------------
#
# Derived from what the site actually serves:
#   index.html                          the homepage, which also hands a returning Meta sign-in
#                                       back to the app (its only script is inline; its stylesheet
#                                       and mark come from site/assets/, staged below)
#   privacy.html                        the public privacy policy App Store Connect links to
#                                       (self-contained like index.html; only outbound links are
#                                       provider privacy policies and privacy.org.nz)
#   about.html                          the App Store Connect Marketing URL page (self-contained
#                                       like index.html; only outbound link is the GitHub repo)
#   support.html                        the App Store Connect Support URL page (self-contained
#                                       like index.html; outbound links are mailto and GitHub issues)
#   .well-known/apple-app-site-association   the Universal Link association iOS fetches
#   .nojekyll                           keeps the dot-directory above from being dropped
#   _config.yml                         retained from the pre-staging setup; inert while
#                                       .nojekyll is present, harmless, and one less difference
#   LICENSE, README*.md, docs/*         the public documentation the READMEs link to
#
# Deliberately absent: docs/plans/ and plans/ (internal planning and compliance evidence),
# docs/webrtc/signaling-server.js (server source, not a page asset), and everything under
# skillpacks/ and vaultpacks/ EXCEPT what the app downloads: each signed catalog.json and the pack
# zips it lists. The app's default catalog URLs (Config.skillPackCatalogURL / vaultPackCatalogURL)
# point here, so leaving them out made both catalogs 404 in every build. Pack source (src/), the
# unsigned index.json copies and the READMEs stay unpublished. Publishing a new pack zip means
# adding its path below; the signed catalog is what makes it installable, not its presence here.
#
# Also deliberately absent: docs/opportunity-assessment.md and docs/cross-vendor-ai-glasses-research.md.
# They are internal strategy and research notes (August 2026, still under the OpenGlasses name), not
# guides, nothing on the site or in the app links to them, and they stay readable in the repository.
ALLOW=(
  index.html
  privacy.html
  about.html
  support.html
  _config.yml
  .nojekyll
  .well-known/apple-app-site-association
  LICENSE
  README.md
  README.zh-CN.md
  docs/BUILDING.md
  docs/CAPABILITIES.md
    docs/deployer-information-sheet.md
  docs/field-assist-vault-guide.md
  docs/field-assist-vault-guide.pdf
    docs/skillpack-authoring.md
  docs/support-reports-guide.md
  docs/support-reports-guide.pdf
  docs/webrtc/expert-client.html
  skillpacks/catalog.json
  skillpacks/packs/com.openglasses.barista-1.0.0.zip
  skillpacks/packs/com.openglasses.focus-1.0.0.zip
  vaultpacks/catalog.json
)

# --- denylist -------------------------------------------------------------------------------------
#
# Globs matched against each staged path, relative to the output directory. Anything that matches
# fails the run. Kept broader than the allowlist needs so it stays meaningful as the allowlist
# grows: these are the shapes that must never reach a public artifact regardless of who added them.
DENY=(
  # Internal planning and compliance evidence
  'plans/*' 'docs/plans/*' '*/plans/*'
  # Credentials, signing material and configuration overlays
  'secrets/*' 'Config/*' '.env' '.env.*' '*/.env' '*/.env.*'
  '*.key' '*.crt' '*.pem' '*.p12' '*.p8' '*.cer' '*.mobileprovision'
  '*.keystore' '*.jks' 'id_rsa*' '*.entitlements'
  # Source, tests and project specification
  'OpenGlasses/*' 'OpenGlassesTests/*' 'OpenGlassesUITests/*'
  'OpenGlassesWatch/*' 'OpenGlassesWatchWidget/*' 'OpenGlassesShareExtension/*' 'OpenGlassesNotificationExtension/*'
  'GlassesActivityWidget/*' 'Vendor/*' 'Scripts/*' 'ci_scripts/*'
  'examples/*'
  # Pack development material. Only catalog.json and packs/*.zip under these are public (see ALLOW).
  'skillpacks/src/*' 'vaultpacks/src/*' 'skillpacks/*README*' 'vaultpacks/*README*'
  'skillpacks/index.json' 'vaultpacks/index.json' 'skillpacks/*.md' 'vaultpacks/*.md'
  '.github/*' '.claude/*' '.git/*'
  'project.yml' 'project.*.yml' 'Package.swift' 'Package.resolved' 'ExportOptions.plist'
  '*.swift' '*.pbxproj' '*.xcworkspacedata'
  # Build products
  '*.xcodeproj/*' '*.xcarchive/*' '*.app/*' '*.dSYM/*' '*.xcresult/*'
  'build/*' '.build/*' 'DerivedData/*' '.ci-tools/*' '.spm-checkouts/*'
  '*.ipa' '*.o' '*.a' '*.dylib' '*.framework/*' '*.xcframework/*'
)

# --- stage ----------------------------------------------------------------------------------------

echo "stage-pages-site: staging into $out"
rm -rf "$out"
mkdir -p "$out"

missing=0
for rel in "${ALLOW[@]}"; do
  src="$repo_root/$rel"
  if [ ! -e "$src" ]; then
    echo "stage-pages-site: MISSING allowlisted path '$rel'" >&2
    missing=1
    continue
  fi
  mkdir -p "$out/$(dirname "$rel")"
  cp -R "$src" "$out/$rel"
done

# --- site/ (Plan FZ P2) ---------------------------------------------------------------------------
#
# site/ holds the pages added by the restructure: the shared stylesheet and mark, /app/,
# /field-assist/, /office/, /pricing/, /source/, /terms/, /auth/meta/, security.html, 404.html and
# .well-known/security.txt. The whole folder is public by construction, so it is copied to the site
# root as a tree rather than listed file by file. The legacy pages stay where they have always been
# (the repository root, in ALLOW above) because tests and the rename script read them there.
#
# A file under site/ may never replace something ALLOW already staged: a legacy path keeps the
# bytes it has always served (FZ I1). The gate below still runs over everything copied here.
if [ -d "$repo_root/site" ]; then
  while IFS= read -r src; do
    rel="${src#"$repo_root/site/"}"
    if [ -e "$out/$rel" ]; then
      echo "stage-pages-site: COLLISION 'site/$rel' would replace an allowlisted path" >&2
      missing=1
      continue
    fi
    mkdir -p "$out/$(dirname "$rel")"
    cp "$src" "$out/$rel"
  done < <(find "$repo_root/site" -type f ! -name '.DS_Store' | sort)
fi

# --- activation keys (Plan CT 3a) -----------------------------------------------------------------
#
# activation/ holds one sealed licence file per activation key, named by a 64-character hex digest
# (Scripts/generate-field-license.swift --activation-key). It is optional — the directory exists
# once the first key is minted — and it may hold nothing else: the gate below refuses any staged
# path under activation/ that is not such a name, so a README or a stray key note never ships.
if [ -d "$repo_root/activation" ]; then
  cp -R "$repo_root/activation" "$out/activation"
fi

if [ "$missing" -ne 0 ]; then
  echo "stage-pages-site: FAIL — allowlist names paths that are not in the tree, or site/ collides with it." >&2
  echo "  Either the file moved (update the allowlist) or the checkout is incomplete." >&2
  exit 1
fi

# --- gate -----------------------------------------------------------------------------------------
#
# Runs over what was actually staged, not over ALLOW. If the copy step above ever stages more than
# it should — a directory entry that pulled in siblings, an allowlist line added without thought —
# this is what notices.

violations=0
while IFS= read -r path; do
  rel="${path#"$out"/}"
  [ "$rel" = "$out" ] && continue
  if [[ "$rel" == activation/* ]] && ! [[ "$rel" =~ ^activation/[0-9a-f]{64}$ ]]; then
    echo "stage-pages-site: DENIED '$rel' (activation/ holds only sealed files named by their digest)" >&2
    violations=$((violations + 1))
    continue
  fi
  for pat in "${DENY[@]}"; do
    # shellcheck disable=SC2053  # deliberate glob match, not a string comparison
    if [[ "$rel" == $pat ]]; then
      echo "stage-pages-site: DENIED '$rel' (matches '$pat')" >&2
      violations=$((violations + 1))
      break
    fi
  done
done < <(find "$out" -mindepth 1 \( -type f -o -type l \) | sort)

staged_count=$(find "$out" -mindepth 1 \( -type f -o -type l \) | wc -l | tr -d ' ')

if [ "$violations" -ne 0 ]; then
  echo "stage-pages-site: FAIL — $violations denied path(s) in the staged site." >&2
  echo "  Publishing is blocked. Remove them from the allowlist, or, if a path really is meant" >&2
  echo "  to be public, say so by narrowing the DENY entry deliberately in this script." >&2
  exit 1
fi

if [ "$staged_count" -eq 0 ]; then
  echo "stage-pages-site: FAIL — nothing staged." >&2
  exit 1
fi

echo "stage-pages-site: PASS — $staged_count file(s) staged, no denied paths."
find "$out" -mindepth 1 -maxdepth 2 | sed "s|^$out|  _site|" | sort
