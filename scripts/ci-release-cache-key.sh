#!/usr/bin/env bash
set -euo pipefail

sdk="${1:?Pass an Xcode SDK name}"
xcode_version="$(xcodebuild -version)"
xcode_build="$(awk '/^Build version / {print $3}' <<< "$xcode_version")"
sdk_build="$(xcrun --sdk "$sdk" --show-sdk-build-version)"
inputs="$(git ls-tree -z HEAD -- project.yml Config Host Server/Package.resolved Vendor/cores | git hash-object --stdin)"

printf -v prefix 'fleet-release-clang-v2-%s-%s-%s-%s-' \
  "$sdk" "${RUNNER_ARCH:?GitHub Actions only}" "${xcode_build:?Missing Xcode build version}" "${sdk_build:?Missing SDK build version}"
printf 'prefix=%s\nkey=%s%s\n' "$prefix" "$prefix" "$inputs"
