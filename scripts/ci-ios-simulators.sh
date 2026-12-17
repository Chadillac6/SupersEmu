#!/usr/bin/env bash
# Prints iphone=<udid> and ipad=<udid> (for $GITHUB_OUTPUT) from installed iOS runtimes
# no newer than the selected Xcode's simulator SDK. SDKs with reserved regions require iPhone Duo;
# its iPad comes from the same runtime when that runtime has one.
# Boots both devices in parallel and waits until they are ready for the test run.
#   scripts/ci-ios-simulators.sh [simctl-devices.json sdk-version]   # replaces simctl/xcrun (tests)
set -euo pipefail
if [ $# -gt 0 ]; then
  devices="$(cat "$1")" sdk="$2"
else
  devices="$(xcrun simctl list devices available --json)"
  sdk="$(xcrun --sdk iphonesimulator --show-sdk-version)"
fi
picked="$(python3 -c '
import json, re, sys
runtimes = json.loads(sys.argv[1])["devices"]
def version(runtime):
    m = re.search(r"\.iOS-(\d+)-(\d+)$", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else None
sdk = tuple(int(part) for part in sys.argv[2].split(".")[:2])
requires_duo = sdk >= (27, 1)
ios = sorted((r for r in runtimes if version(r) and version(r) <= sdk), key=version, reverse=True)
def pick(runtime, name, exact=False):
    return next((d for d in runtimes[runtime] if d.get("isAvailable", True)
                 and (d["name"] == name if exact else d["name"].startswith(name))), None)
for runtime in ios:
    if requires_duo and version(runtime) < (27, 1):
        continue
    iphone = pick(runtime, "iPhone Duo", exact=True) if requires_duo else pick(runtime, "iPhone")
    # One runtime boots faster than two, so prefer an iPad beside the Duo.
    ipad_runtime = next((r for r in [runtime] + ios if pick(r, "iPad")), runtime) if requires_duo else runtime
    ipad = pick(ipad_runtime, "iPad")
    if iphone and ipad:
        print("iphone=" + iphone["udid"])
        print("ipad=" + ipad["udid"])
        print(runtime + ": " + iphone["name"] + "; " + ipad_runtime + ": " + ipad["name"], file=sys.stderr)
        break
else:
    phone = "iPhone Duo" if requires_duo else "iPhone"
    sys.exit(f"No compatible {phone} and iPad simulators for SDK {sys.argv[2]}")
' "$devices" "$sdk")"
if [ $# -eq 0 ]; then
  boot_and_wait() {
    local udid="$1" output status
    if output="$(xcrun simctl bootstatus "$udid" -b 2>&1)"; then
      return 0
    else
      status=$?
    fi
    case "$output" in
      *"Unable to boot device in current state: Booted")
        xcrun simctl bootstatus "$udid" >/dev/null ;;
      *)
        printf 'Simulator %s: %s\n' "$udid" "$output" >&2
        return "$status" ;;
    esac
  }
  start=$SECONDS
  boots=()
  while IFS='=' read -r _ udid; do
    boot_and_wait "$udid" &
    boots+=("$!")
  done <<<"$picked"
  status=0
  for pid in "${boots[@]}"; do wait "$pid" || status=$?; done
  [ "$status" = 0 ] || exit "$status"
  echo "Simulators ready after $((SECONDS - start))s of waiting" >&2
fi
echo "$picked"
