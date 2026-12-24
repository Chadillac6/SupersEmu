#!/usr/bin/env bash
set -euo pipefail

run_id="${1:?Pass the Fleet run ID}"
attempt="${2:?Pass the Fleet run attempt}"
workflow_id="${3:?Pass the Fleet workflow ID}"
repo="${GITHUB_REPOSITORY:?GitHub Actions only}"

if (( attempt >= 4 )); then
  echo "::notice::Skipping Fleet run $run_id: retry limit reached (attempt $attempt)."
  exit 0
fi

unacquired_jobs="$(gh api --paginate "repos/$repo/actions/runs/$run_id/attempts/$attempt/jobs?per_page=100" --jq '
  .jobs[] | select(
    .conclusion == "cancelled" and .runner_id == 0 and .steps == []
    and any(.labels[]?; startswith("macos-") or startswith("xcode-"))
  ) | .id
')"
if [[ -z "$unacquired_jobs" ]]; then
  echo "::notice::Skipping Fleet run $run_id attempt $attempt: no macOS runner-acquisition cancellation."
  exit 0
fi

while IFS= read -r job_id; do
  acquisition_failure="$(gh api --paginate "repos/$repo/check-runs/$job_id/annotations?per_page=100" --jq '
    .[] | select(.message | contains("not acquired by Runner of type hosted")) | .message
  ')"
  [[ -z "$acquisition_failure" ]] || break
done <<< "$unacquired_jobs"
if [[ -z "$acquisition_failure" ]]; then
  echo "::notice::Skipping Fleet run $run_id attempt $attempt: GitHub did not report a runner-acquisition failure."
  exit 0
fi

delay=$((60 * 2 ** (attempt - 1)))
echo "::notice::Waiting ${delay}s before checking whether to retry Fleet run $run_id after attempt $attempt."
sleep "$delay"

latest="$(gh api --paginate "repos/$repo/actions/workflows/$workflow_id/runs?branch=main&per_page=100" |
  jq -r --arg repo "$repo" '
    .workflow_runs[] | select(
      (.event == "push" or .event == "workflow_dispatch") and .head_repository.full_name == $repo
    ) | [.id, .run_attempt, .status, .head_sha] | @tsv
  ')"
IFS=$'\t' read -r latest_run latest_attempt latest_status latest_sha <<< "$latest"
if [[ "$latest_run" != "$run_id" || "$latest_attempt" != "$attempt" || "$latest_status" != completed ]]; then
  echo "::notice::Skipping Fleet run $run_id attempt $attempt: no longer the latest completed attempt of the latest Fleet run on main."
  exit 0
fi

main_sha="$(gh api "repos/$repo/git/ref/heads/main" --jq '.object.sha')"
if [[ "$latest_sha" != "$main_sha" ]]; then
  echo "::notice::Skipping Fleet run $run_id attempt $attempt: a newer main commit exists."
  exit 0
fi

gh api --method POST "repos/$repo/actions/runs/$run_id/rerun-failed-jobs" --silent
echo "::notice::Requested a retry of Fleet run $run_id after macOS runner acquisition failed on attempt $attempt."
