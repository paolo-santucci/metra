#!/usr/bin/env bash
# Starts again the iOS workflow runs that failed only because GitHub had no
# macOS runner for them. Called by .github/workflows/ios-retry.yml.
#
# A run is started again when all of these hold:
#   - it failed in the last 24 hours and has used fewer than MAX_ATTEMPTS
#     attempts (4: the first one and three retries);
#   - it is not a v* tag: those publish to TestFlight, which stays manual;
#   - its commit is still the head of its branch or of an open pull request;
#   - every job that did not succeed was never acquired by a runner.
#
# Environment: GITHUB_REPOSITORY (owner/name), GH_TOKEN, DRY_RUN=true to only
# report, MAX_ATTEMPTS. Needs gh and jq.

set -euo pipefail

repo="${GITHUB_REPOSITORY:?set it to owner/name}"
max_attempts="${MAX_ATTEMPTS:-4}"
no_runner='The job was not acquired by Runner'
since=$(date -u -d '24 hours ago' +%Y-%m-%dT%H:%M:%SZ)

is_current() { # EVENT BRANCH SHA
  if [[ "$1" == pull_request ]]; then
    gh api "repos/$repo/pulls?state=open&per_page=100" \
      | jq -e --arg sha "$3" 'any(.[]; .head.sha == $sha)' >/dev/null
  else
    gh api "repos/$repo/branches/$2" 2>/dev/null \
      | jq -e --arg sha "$3" '.commit.sha == $sha' >/dev/null
  fi
}

# True when at least one job failed and all of those never got a runner.
lacked_runner() { # RUN_ID
  local jobs job
  jobs=$(gh api "repos/$repo/actions/runs/$1/jobs?filter=latest&per_page=100" \
    | jq -r '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | .id')
  [[ -n "$jobs" ]] || return 1
  for job in $jobs; do
    gh api "repos/$repo/check-runs/$job/annotations" \
      | jq -e --arg m "$no_runner" 'any(.[]; .message | startswith($m))' >/dev/null || return 1
  done
}

runs=$(gh api "repos/$repo/actions/workflows/ios.yml/runs?status=failure&per_page=100&created=%3E%3D$since")
status=0
while IFS=$'\t' read -r id event branch sha attempt; do
  [[ -n "$id" ]] || continue
  label="run $id ($event, $branch, attempt $attempt)"
  if [[ "$branch" == v* ]]; then
    echo "skip   $label: tag, publishing stays manual"
  elif ((attempt >= max_attempts)); then
    echo "skip   $label: no retries left"
  elif ! is_current "$event" "$branch" "$sha"; then
    echo "skip   $label: a newer commit or a closed pull request"
  elif ! lacked_runner "$id"; then
    echo "skip   $label: the build itself failed"
  elif [[ "${DRY_RUN:-false}" == true ]]; then
    echo "would start again $label"
  elif gh api -X POST "repos/$repo/actions/runs/$id/rerun-failed-jobs" >/dev/null; then
    echo "started again $label"
  else
    echo "::error::could not start again $label"
    status=1
  fi
done < <(jq -r '.workflow_runs[] | [.id, .event, .head_branch, .head_sha, .run_attempt] | @tsv' <<<"$runs")
exit "$status"
