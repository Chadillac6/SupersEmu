#!/usr/bin/env bash
set -euo pipefail

sdk="${1:?Pass an Xcode SDK name}"
xcode_version="$(xcodebuild -version)"
xcode_build="$(awk '/^Build version / {print $3}' <<< "$xcode_version")"
sdk_build="$(xcrun --sdk "$sdk" --show-sdk-build-version)"
cores="$(git rev-parse HEAD:Vendor/cores)"

printf 'prefix=fleet-release-clang-v1-%s-%s-%s-%s-\n' \
  "$sdk" "${RUNNER_ARCH:?GitHub Actions only}" "${xcode_build:?Missing Xcode build version}" "${sdk_build:?Missing SDK build version}"
printf 'cores=%s\n' "$cores"
