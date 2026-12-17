#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/release-common.sh
source scripts/release-common.sh

xcodebuild() {
  [[ "$*" == -version ]]
  printf 'Xcode 26.2\nBuild version %s\n' "${TEST_XCODE_BUILD:-17C52}"
}

xcrun() {
  [[ "$1" == --sdk && "$3" == --show-sdk-build-version ]]
  printf '%s\n' "${TEST_SDK_BUILD:-25C57}"
}

export -f xcodebuild xcrun
key_script="$PWD/scripts/ci-release-cache-key.sh"
cache_key() { bash "$key_script" "$1"; }

export RUNNER_ARCH=ARM64
mac="$(cache_key macosx)"
prefix=fleet-release-clang-v2-macosx-ARM64-17C52-25C57-
key_pattern="^prefix=$prefix"$'\n'"key=${prefix}[0-9a-f]{40,64}$"
[[ "$mac" =~ $key_pattern ]]
[[ "$(cache_key iphoneos)" != "$mac" ]]
[[ "$(RUNNER_ARCH=X64 cache_key macosx)" != "$mac" ]]
[[ "$(TEST_XCODE_BUILD=17D50 cache_key macosx)" != "$mac" ]]
[[ "$(TEST_SDK_BUILD=25D50 cache_key macosx)" != "$mac" ]]
echo 'PASS: release compiler caches are keyed by core pins and isolated by SDK, runner architecture, and toolchain'

(
  temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-release-cache-test.XXXXXX")"
  trap 'rm -rf "$temp_dir"' EXIT
  pin="$(git rev-parse HEAD)"
  cd "$temp_dir"
  git init -q
  commit() {
    git -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false commit -qm "$1"
  }
  mkdir -p Host Config Server
  ln -s ../Vendor/cores/picodrive/include Host/ogg
  touch project.yml Config/Signing.xcconfig Server/Package.resolved
  git add -- project.yml Config Host Server/Package.resolved
  git update-index --add --cacheinfo "160000,$pin,Vendor/cores/picodrive"
  commit initial
  [[ -L Host/ogg && ! -e Host/ogg ]]
  initial="$(cache_key macosx)"
  [[ "$initial" =~ $key_pattern ]]

  for path in project.yml Config/Signing.xcconfig Server/Package.resolved; do
    printf 'changed\n' > "$path"
    git add -- "$path"
    [[ "$(cache_key macosx)" == "$initial" ]]
    commit "$path"
    updated="$(cache_key macosx)"
    [[ "$updated" != "$initial" ]]
    initial="$updated"
  done
  ln -sf ../Vendor/cores/picodrive/other-include Host/ogg
  git add -- Host/ogg
  commit symlink
  updated="$(cache_key macosx)"
  [[ "$updated" != "$initial" ]]

  new_pin="$(git rev-parse HEAD)"
  git update-index --cacheinfo "160000,$new_pin,Vendor/cores/picodrive"
  commit pin
  [[ "$(cache_key macosx)" != "$updated" ]]
)
echo 'PASS: committed project inputs, dangling symlinks, and uninitialized submodule pins key the cache without reading the checkout'

[[ -z "$(SUPERSEMU_RELEASE_COMPILATION_CACHE='' release_compiler_cache_args)" ]]
args="$(SUPERSEMU_RELEASE_COMPILATION_CACHE='build/release-mac/CompilationCache.noindex' release_compiler_cache_args)"
[[ "$args" == 'CLANG_ENABLE_COMPILE_CACHE=YES'$'\n'"COMPILATION_CACHE_CAS_PATH=$PWD/build/release-mac/CompilationCache.noindex"$'\n''COMPILATION_CACHE_LIMIT_SIZE=1G' ]]
echo 'PASS: optional release cache points Xcode at bounded compiler outputs outside DerivedData'

(
  temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-flycast-font-test.XXXXXX")"
  trap 'rm -rf "$temp_dir"' EXIT
  printf '\x00\x27\xff' > "$temp_dir/font.zip"
  bash scripts/generate-flycast-bios-font.sh "$temp_dir/font.zip" "$temp_dir/se_flycast_bios_font.inc"
  [[ "$(tr -d '[:space:]' < "$temp_dir/se_flycast_bios_font.inc")" == '0x00,0x27,0xff' ]]
)
echo 'PASS: Flycast BIOS font generator preserves the binary bytes as a compiler-visible include'
