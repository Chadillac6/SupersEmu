#!/usr/bin/env bash
# Builds the Mac app for distribution outside the Mac App Store: Developer ID signed, hardened runtime,
# notarized by Apple and stapled. Produces build/release-mac/<build>/SupersEmu-<version>-<build>.dmg
# (and a stapled .zip). Why not TestFlight/App Store: docs/specs/distribution.md.
# Needs a "Developer ID Application" certificate for SUPERSEMU_TEAM_ID in the login keychain.
# Environment: see scripts/release-common.sh or docs/specs/distribution.md.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/release-common.sh
source scripts/release-common.sh

release_require_env
identity="$(security find-identity -v -p codesigning 2>/dev/null |
  awk -v team="($SUPERSEMU_TEAM_ID)" '/"Developer ID Application: / && index($0, team) { print $2; exit }')"
if [ -z "$identity" ]; then
  echo "error: no 'Developer ID Application' certificate for team $SUPERSEMU_TEAM_ID in the keychain." >&2
  echo "Create one in Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application." >&2
  exit 2
fi
release_prepare_key
marketing_version="$(release_marketing_version)"
notary_auth=(--key "$ASC_KEY_FILE" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
build_number="$(release_build_number)"
out="build/release-mac/$build_number"
archive="$out/SupersEmu-macOS.xcarchive"
mkdir -p "$out"

notarize() { # file
  local result status id
  result="$RELEASE_TMP/notary-$(basename "$1").json"
  echo "Notarizing $(basename "$1") (usually a few minutes)"
  xcrun notarytool submit "$1" "${notary_auth[@]}" --wait --output-format json > "$result" || true
  status="$(plutil -extract status raw -o - "$result" 2>/dev/null || echo unknown)"
  if [ "$status" != "Accepted" ]; then
    id="$(plutil -extract id raw -o - "$result" 2>/dev/null || true)"
    echo "error: notarization status '$status' for $1" >&2
    cat "$result" >&2
    [ -n "$id" ] && xcrun notarytool log "$id" "${notary_auth[@]}" >&2 || true
    exit 1
  fi
}

# `stapler staple` validates the ticket itself. GitHub's runners often lose the connection to Apple's
# ticket server, so after the retries a notarized file ships unstapled: Gatekeeper fetches the ticket online.
staple_with_retry() {
  local file="$1" attempt attempts delay log status=0
  attempts="${SUPERSEMU_STAPLE_ATTEMPTS:-10}"
  delay="${SUPERSEMU_STAPLE_RETRY_DELAY:-30}"
  [[ "$attempts" =~ ^[1-9][0-9]*$ ]] || { echo "error: SUPERSEMU_STAPLE_ATTEMPTS must be a positive integer" >&2; exit 2; }
  [[ "$delay" =~ ^[0-9]+$ ]] || { echo "error: SUPERSEMU_STAPLE_RETRY_DELAY must be whole seconds" >&2; exit 2; }
  log="$(mktemp "${TMPDIR:-/tmp}/staple.XXXXXX")"
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    status=0
    xcrun stapler staple "$file" > "$log" 2>&1 || status=$?
    cat "$log" >&2
    if [ "$status" -eq 0 ]; then
      rm -f "$log"
      return 0
    fi
    if [ "$attempt" -lt "$attempts" ]; then
      printf 'Stapling %s failed (attempt %s/%s); retrying in %ss\n' "$file" "$attempt" "$attempts" "$delay" >&2
      sleep "$delay"
    fi
  done
  # Only ship unstapled when Apple's ticket server couldn't be reached (stapler Error 68 with an NSURLError).
  # Anything else, e.g. "Record not found" (Error 65), means Gatekeeper would reject the build too.
  if [ "$status" -ne 68 ] || ! grep -q 'NSURLErrorDomain' "$log"; then
    rm -f "$log"
    printf 'error: stapling %s failed (stapler exit %s) for a reason other than reaching Apple'"'"'s ticket server\n' \
      "$file" "$status" >&2
    exit 1
  fi
  rm -f "$log"
  printf 'warning: could not staple %s after %s attempts; it is notarized, so it ships unstapled\n' \
    "$file" "$attempts" >&2
  [ -z "${GITHUB_ACTIONS:-}" ] || echo "::warning::$(basename "$file") is notarized but unstapled (Apple ticket server unreachable)"
  return 1
}

# The archive's intermediates (several cores built for two architectures) can fill a hosted runner's disk
# before the .dmg is made. Keep SourcePackages: publish-mac-update.sh runs Sparkle's generate_appcast from it.
trim_derived_data() { # derived-data-dir
  local before
  [ -d "$1" ] || return 0
  before="$(du -sh "$1" 2>/dev/null | cut -f1)" || before='?'
  find "$1" -mindepth 1 -maxdepth 1 ! -name SourcePackages -exec rm -rf {} +
  echo "Trimmed $1 from $before to $(du -sh "$1" 2>/dev/null | cut -f1 || echo '?') (kept SourcePackages)"
}

# hdiutil's own -srcfolder size estimate can fall short and fail with "No space left on device" even when the
# runner has tens of GB free, so size the image from the staged files with headroom.
dmg_size_mb() { # staging-dir
  local used
  used="$(du -sm "$1" | cut -f1)"
  echo $((used + used / 4 + 64))
}

make_dmg() { # staging-dir dmg-path
  hdiutil create -volname SupersEmu -srcfolder "$1" -fs HFS+ -size "$(dmg_size_mb "$1")m" \
    -format UDZO -ov "$2" >/dev/null
}

disk_report() { # label; diagnostics only, never fails the release
  { df -h . | awk -v label="$1" 'NR == 2 { printf "Disk %s: %s free of %s (%s used)\n", label, $4, $2, $5 }'; } || true
}

disk_report 'before archive'
git submodule update --init --depth 1
git -C Vendor/cores/picodrive submodule update --init --depth 1 platform/libpicofe platform/common/dr_libs pico/sound/emu2413
git -C Vendor/cores/flycast submodule update --init --depth 1 core/deps/libchdr core/deps/tinygettext core/deps/xbyak core/deps/asio
xcodegen generate

echo "Version $marketing_version (build $build_number)"
echo "Archiving SupersEmu-macOS build $build_number (Developer ID, team $SUPERSEMU_TEAM_ID)"
cache_args=()
while IFS= read -r arg; do cache_args+=("$arg"); done < <(release_compiler_cache_args)
xcodebuild archive -project SupersEmu.xcodeproj -scheme SupersEmu-macOS -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$archive" -derivedDataPath build/release-mac/DerivedData \
  -showBuildTimingSummary ${cache_args[@]+"${cache_args[@]}"} \
  SUPERSEMU_TEAM_ID="$SUPERSEMU_TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp CURRENT_PROJECT_VERSION="$build_number" \
  MARKETING_VERSION="$marketing_version"

cat > "$RELEASE_TMP/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$SUPERSEMU_TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
  -exportOptionsPlist "$RELEASE_TMP/ExportOptions.plist"
app="$out/export/SupersEmu.app"
disk_report 'after archive and export'
# Local releases keep DerivedData for incremental builds.
if [ -n "${GITHUB_ACTIONS:-}" ]; then trim_derived_data build/release-mac/DerivedData; fi
disk_report 'before notarizing'

codesign --verify --deep --strict "$app"
sorted_archs() { lipo -archs "$1" | tr ' ' '\n' | sort | xargs; }
app_archs="$(sorted_archs "$app/Contents/MacOS/SupersEmu")"
server_archs="$(sorted_archs "$app/Contents/MacOS/supersemu-server")"
[ "$app_archs" = "$server_archs" ] ||
  { echo "error: app is '$app_archs' but supersemu-server is '$server_archs'" >&2; exit 1; }
for bin in "$app/Contents/MacOS/SupersEmu" "$app/Contents/MacOS/supersemu-server"; do
  codesign -dv --verbose=4 "$bin" 2>&1 | grep -q 'flags=.*runtime' ||
    { echo "error: $bin is not signed with the hardened runtime" >&2; exit 1; }
done
codesign -d --entitlements - --xml "$app/Contents/MacOS/SupersEmu" 2>/dev/null | grep -q 'com.apple.security.cs.allow-jit' ||
  { echo "error: SupersEmu is missing the allow-jit entitlement (Dreamcast/PS2 recompilers)" >&2; exit 1; }

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
name="SupersEmu-$version-$build_number"

ditto -c -k --keepParent "$app" "$RELEASE_TMP/$name.zip"
notarize "$RELEASE_TMP/$name.zip"
stapled=yes
staple_with_retry "$app" || stapled=no
ditto -c -k --keepParent "$app" "$out/$name.zip"

staging="$RELEASE_TMP/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/SupersEmu.app"
ln -s /Applications "$staging/Applications"
disk_report 'before creating the dmg'
make_dmg "$staging" "$out/$name.dmg"
codesign --sign "$identity" --timestamp "$out/$name.dmg"
notarize "$out/$name.dmg"
staple_with_retry "$out/$name.dmg" || stapled=no
release_gatekeeper_check "$out/$name.dmg" --type open --context context:primary-signature

disk_report 'after the dmg'
[ "$stapled" = yes ] && state='notarized and stapled' || state='notarized; not all stapled, see warnings'
echo "Done: $out/$name.dmg and $out/$name.zip ($state); Version $marketing_version (build $build_number)"
