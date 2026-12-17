#!/usr/bin/env bash
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ci-ios-simulators.sh"
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-ios-sims-test.XXXXXX")"
trap 'rm -rf "$temp_dir"' EXIT
cat > "$temp_dir/devices.json" <<'JSON'
{"devices":{
  "com.apple.CoreSimulator.SimRuntime.iOS-18-5":[{"name":"iPhone 16","udid":"P18"},{"name":"iPad Air 11-inch (M3)","udid":"T18"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-2":[{"name":"iPad Pro 11-inch (M5)","udid":"T262"},{"name":"iPhone 17","udid":"P262"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-4":[{"name":"iPhone 17","udid":"P264"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-26-10":[{"name":"iPhone 17","udid":"P2610"},{"name":"iPad mini (A17 Pro)","udid":"T2610"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"name":"iPhone 17","udid":"P270"},{"name":"iPad mini (A17 Pro)","udid":"T270"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-1":[{"name":"iPhone Duo","udid":"P271"}],
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"name":"iPhone 18","udid":"P272O"},{"name":"iPhone Duo","udid":"P272"},{"name":"iPad mini (A20 Pro)","udid":"T272"}],
  "com.apple.CoreSimulator.SimRuntime.watchOS-26-2":[{"name":"Apple Watch Series 11 (46mm)","udid":"W"}]
}}
JSON
sed '/"name":"iPhone Duo"/d' "$temp_dir/devices.json" > "$temp_dir/no-duo.json"
sed -e '/iOS-27-1/s/}]/},{"name":"iPad Air 13-inch (M4)","udid":"T271"}]/' \
  -e '/iOS-27-2/s/{"name":"iPhone Duo","udid":"P272"},//' "$temp_dir/devices.json" > "$temp_dir/duo-271.json"

failures=0
run_case() { # name sdk expected-exit expected-output [devices-json]
  local output status=0
  output="$("$script" "${5:-$temp_dir/devices.json}" "$2" 2>/dev/null)" || status=$?
  if [ "$status" = "$3" ] && [ "$output" = "$4" ]; then
    echo "PASS: $1"
  else
    echo "FAIL: $1 (exit $status, output: ${output//$'\n'/ })"
    failures=$((failures + 1))
  fi
}

run_case 'uses the runtime matching the SDK' 26.2 0 $'iphone=P262\nipad=T262'
run_case 'never picks a runtime newer than the SDK' 26.4 0 $'iphone=P262\nipad=T262'
run_case 'compares versions numerically' 26.10 0 $'iphone=P2610\nipad=T2610'
run_case 'uses the iOS 27.2 iPhone and iPad with Xcode 27.2' 27.2 0 $'iphone=P272\nipad=T272'
run_case 'uses an older iPad runtime when only Duo is installed on iOS 27.1' 27.1 0 $'iphone=P271\nipad=T270'
run_case 'keeps the iPad on the Duo runtime when it has one' 27.2 0 $'iphone=P271\nipad=T271' "$temp_dir/duo-271.json"
run_case 'fails when the SDK requires Duo but only older devices are available' 27.1 1 '' "$temp_dir/no-duo.json"
run_case 'falls back to an older runtime' 18.6 0 $'iphone=P18\nipad=T18'
run_case 'fails without an iPhone and iPad pair' 17.0 1 ''

xcrun() {
  case "$*" in
    'simctl list devices available --json') cat "$DEVICES_JSON" ;;
    '--sdk iphonesimulator --show-sdk-version') echo 27.2 ;;
    'simctl bootstatus P272 -b')
      if [ "$BOOT_SCENARIO" = genuine-error ]; then
        echo 'Device boot failed: runtime unavailable' >&2
      else
        printf '%s\n' 'Device boot failed' 'Unable to boot device in current state: Booted' >&2
      fi
      return 149 ;;
    'simctl bootstatus P272')
      if [ "$BOOT_SCENARIO" = wait-error ]; then
        echo 'Device readiness failed' >&2
        return 42
      fi
      echo P272 >> "$READY_LOG" ;;
    'simctl bootstatus T272 -b') echo T272 >> "$READY_LOG" ;;
    *) echo "Unexpected xcrun arguments: $*" >&2; return 1 ;;
  esac
}
export -f xcrun

run_boot_case() {
  local scenario="$1" expected_status="$2" expected_ready="$3" output expected_output='' status=0
  if [ "$expected_status" = 0 ]; then expected_output=$'iphone=P272\nipad=T272'; fi
  : > "$temp_dir/ready"
  output="$(DEVICES_JSON="$temp_dir/devices.json" READY_LOG="$temp_dir/ready" \
    BOOT_SCENARIO="$scenario" "$script" 2>"$temp_dir/boot-errors")" || status=$?
  if [ "$status" = "$expected_status" ] && [ "$output" = "$expected_output" ] &&
    [ "$(sort "$temp_dir/ready")" = "$expected_ready" ]; then
    echo "PASS: $4"
  else
    echo "FAIL: $4 (exit $status, output: ${output//$'\n'/ })"
    failures=$((failures + 1))
  fi
}

run_boot_case already-booted 0 $'P272\nT272' 'waits for an already-booted simulator without rebooting it'
run_boot_case genuine-error 149 T272 'propagates a real boot failure even with the same exit code'
run_boot_case wait-error 42 T272 'propagates a readiness failure after an already-booted response'

[ "$failures" = 0 ]
