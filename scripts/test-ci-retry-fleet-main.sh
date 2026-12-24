#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-retry-test.XXXXXX")"
trap 'rm -rf "$temp_dir"' EXIT

cat > "$temp_dir/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  "api --paginate repos/owner/repo/actions/runs/42/attempts/$ATTEMPT/jobs?per_page=100 --jq "*)
    jq -r "$5" <<< "$JOBS"
    ;;
  "api --paginate repos/owner/repo/check-runs/$JOB_ID/annotations?per_page=100 --jq "*)
    jq -r "$5" <<< "$ANNOTATIONS"
    ;;
  "api --paginate repos/owner/repo/check-runs/10/annotations?per_page=100 --jq "*)
    jq -r "$5" <<< "$SECOND_ANNOTATIONS"
    ;;
  "api --paginate repos/owner/repo/actions/workflows/8/runs?branch=main&per_page=100")
    [[ -s "$SLEEPS" ]]
    printf '%s\n' "{\"workflow_runs\":[${OTHER_RUNS}{\"id\":$LATEST_RUN,\"run_attempt\":$LATEST_ATTEMPT,\"status\":\"$LATEST_STATUS\",\"head_sha\":\"abc\",\"event\":\"$LATEST_EVENT\",\"head_repository\":{\"full_name\":\"owner/repo\"}}]}"
    ;;
  "api repos/owner/repo/git/ref/heads/main --jq .object.sha")
    echo "$MAIN_SHA"
    ;;
  "api --method POST repos/owner/repo/actions/runs/42/rerun-failed-jobs --silent")
    echo rerun >> "$POSTS"
    ;;
  *)
    echo "Unexpected gh command: $*" >&2
    exit 64
    ;;
esac
STUB
cat > "$temp_dir/sleep" <<'STUB'
#!/usr/bin/env bash
echo "$@" >> "$SLEEPS"
STUB
chmod +x "$temp_dir/gh" "$temp_dir/sleep"

run_case() {
  local name="$1" expected="$2" notice="$3" jobs="$4" attempt="$5"
  local latest_run="${6:-42}" latest_attempt="${7:-$attempt}" latest_status="${8:-completed}" main_sha="${9:-abc}"
  local job_annotations="${10:-$annotations}" other_runs="${11:-}" latest_event="${12:-push}"
  : > "$temp_dir/posts"
  : > "$temp_dir/sleeps"
  if ! PATH="$temp_dir:$PATH" GITHUB_REPOSITORY=owner/repo \
      JOBS="$jobs" ATTEMPT="$attempt" LATEST_RUN="$latest_run" LATEST_ATTEMPT="$latest_attempt" \
      LATEST_STATUS="$latest_status" MAIN_SHA="$main_sha" POSTS="$temp_dir/posts" \
      JOB_ID="$job_id" ANNOTATIONS="$job_annotations" SECOND_ANNOTATIONS="${SECOND_ANNOTATIONS:-[]}" \
      OTHER_RUNS="$other_runs" LATEST_EVENT="$latest_event" SLEEPS="$temp_dir/sleeps" \
      bash "$script_dir/ci-retry-fleet-main.sh" 42 "$attempt" 8 > "$temp_dir/output" 2>&1 ||
      [[ "$(< "$temp_dir/posts")" != "$expected" ]] ||
      [[ ${EXPECTED_DELAY+x} && "$(< "$temp_dir/sleeps")" != "$EXPECTED_DELAY" ]] ||
      ! grep -Fq "$notice" "$temp_dir/output"; then
    echo "FAIL: $name"
    cat "$temp_dir/output" >&2
    exit 1
  fi
  echo "PASS: $name"
}

cancelled='{"jobs":[{"id":9,"name":"Upload iOS build to TestFlight","labels":["xcode-27"],"conclusion":"cancelled","runner_id":0,"steps":[]}]}'
success='{"jobs":[{"id":9,"name":"Upload iOS build to TestFlight","labels":["xcode-27"],"conclusion":"success","runner_id":123,"steps":[{"name":"Upload iOS build to TestFlight","conclusion":"success"}]}]}'
annotations='[{"message":"The job was not acquired by Runner of type hosted even after multiple attempts"}]'
if [[ $# == 3 ]]; then
  cancelled="$(< "$1")"
  success="$(< "$2")"
  annotations="$(< "$3")"
fi
job_id="$(jq -r '.jobs[] | select(.name == "Upload iOS build to TestFlight") | .id' <<< "$cancelled")"
runner_assigned='{"jobs":[{"id":9,"name":"Upload iOS build to TestFlight","labels":["xcode-27"],"conclusion":"cancelled","runner_id":123,"steps":[]}]}'
mac_release='{"jobs":[{"id":9,"name":"Publish Mac update","labels":["macos-15"],"conclusion":"cancelled","runner_id":0,"steps":[]}]}'
other_xcode='{"jobs":[{"id":9,"name":"Another Xcode job","labels":["xcode-28"],"conclusion":"cancelled","runner_id":0,"steps":[]}]}'
linux_job='{"jobs":[{"id":9,"name":"Select release version","labels":["ubuntu-latest"],"conclusion":"cancelled","runner_id":0,"steps":[]}]}'
multiple_jobs="$(jq -cs '.[0].jobs += [(.[1].jobs[0] | .id = 10)] | .[0]' <<< "$cancelled"$'\n'"$mac_release")"
other_runs='{"id":45,"event":"pull_request","head_repository":{"full_name":"fork/repo"}},
{"id":44,"event":"pull_request","head_repository":{"full_name":"owner/repo"}},
{"id":43,"event":"push","head_repository":{"full_name":"fork/repo"}},'

EXPECTED_DELAY=60 run_case 'retries a TestFlight job that acquired no runner' rerun 'Requested a retry' "$cancelled" 1
EXPECTED_DELAY=120 run_case 'allows a second retry after another acquisition cancellation' rerun 'Requested a retry' "$cancelled" 2
EXPECTED_DELAY=240 run_case 'allows a third retry after another acquisition cancellation' rerun 'Requested a retry' "$cancelled" 3
run_case 'skips after a successful TestFlight upload' '' 'no macOS runner-acquisition cancellation' "$success" 2
run_case 'skips a cancelled job that acquired a runner' '' 'no macOS runner-acquisition cancellation' "$runner_assigned" 1
run_case 'skips a manual cancellation without an acquisition annotation' '' 'GitHub did not report a runner-acquisition failure' "$cancelled" 1 42 1 completed abc '[]'
run_case 'retries a Mac release job that acquired no runner' rerun 'Requested a retry' "$mac_release" 1
run_case 'retries another Xcode job that acquired no runner' rerun 'Requested a retry' "$other_xcode" 1
run_case 'skips a Linux job with an acquisition cancellation' '' 'no macOS runner-acquisition cancellation' "$linux_job" 1
run_case 'skips an attempt with no jobs' '' 'no macOS runner-acquisition cancellation' '{"jobs":[]}' 1
SECOND_ANNOTATIONS="$annotations" run_case 'retries when only the second macOS job reports a timeout' rerun 'Requested a retry' "$multiple_jobs" 1 42 1 completed abc '[]'
run_case 'skips when no cancelled macOS jobs report a timeout' '' 'GitHub did not report a runner-acquisition failure' "$multiple_jobs" 1 42 1 completed abc '[]'
run_case 'skips a non-hosted acquisition annotation' '' 'GitHub did not report a runner-acquisition failure' "$cancelled" 1 42 1 completed abc '[{"message":"The job was not acquired by Runner of type self-hosted"}]'
EXPECTED_DELAY='' run_case 'skips after reaching the retry limit' '' 'retry limit reached' "$cancelled" 4
run_case 'skips when a newer Fleet run exists' '' 'no longer the latest completed attempt' "$cancelled" 1 43
run_case 'ignores newer PR and fork runs when finding the latest Fleet run' rerun 'Requested a retry' "$cancelled" 1 42 1 completed abc "$annotations" "$other_runs"
run_case 'skips when a newer main workflow dispatch exists' '' 'no longer the latest completed attempt' "$cancelled" 1 43 1 completed abc "$annotations" '' workflow_dispatch
run_case 'skips a delayed event after a newer attempt' '' 'no longer the latest completed attempt' "$cancelled" 1 42 2
run_case 'skips while the latest attempt is not completed' '' 'no longer the latest completed attempt' "$cancelled" 1 42 1 in_progress
run_case 'skips when main advances before Fleet queues a new run' '' 'a newer main commit exists' "$cancelled" 1 42 1 completed def
