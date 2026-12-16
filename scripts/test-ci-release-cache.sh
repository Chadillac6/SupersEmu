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
cache_key() { bash scripts/ci-release-cache-key.sh "$1"; }

export RUNNER_ARCH=ARM64
mac="$(cache_key macosx)"
[[ "$mac" == "prefix=fleet-release-clang-v1-macosx-ARM64-17C52-25C57-"$'\n'"cores=$(git rev-parse HEAD:Vendor/cores)" ]]
[[ "$(cache_key iphoneos)" != "$mac" ]]
[[ "$(RUNNER_ARCH=X64 cache_key macosx)" != "$mac" ]]
[[ "$(TEST_XCODE_BUILD=17D50 cache_key macosx)" != "$mac" ]]
[[ "$(TEST_SDK_BUILD=25D50 cache_key macosx)" != "$mac" ]]
echo 'PASS: release compiler caches are keyed by core pins and isolated by SDK, runner architecture, and toolchain'

[[ -z "$(SUPERSEMU_RELEASE_COMPILATION_CACHE='' release_compiler_cache_args)" ]]
args="$(SUPERSEMU_RELEASE_COMPILATION_CACHE='build/release-mac/CompilationCache.noindex' release_compiler_cache_args)"
[[ "$args" == 'CLANG_ENABLE_COMPILE_CACHE=YES'$'\n'"COMPILATION_CACHE_CAS_PATH=$PWD/build/release-mac/CompilationCache.noindex"$'\n''COMPILATION_CACHE_LIMIT_SIZE=1G' ]]
echo 'PASS: optional release cache points Xcode at bounded compiler outputs outside DerivedData'
