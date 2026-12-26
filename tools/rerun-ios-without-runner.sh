#!/usr/bin/env bash
# Starts again the iOS workflow runs that failed only because GitHub had no
# macOS runner for them. Called by .github/workflows/ios-retry.yml.
#
# With WATCH_RUN it follows that run: it waits, starts it again and waits for
# the result, until the run succeeds, really fails or has no retries left.
# Without it, it looks once at every run that failed in the last 24 hours.
#
# A run is started again when all of these hold:
#   - it has used fewer than MAX_ATTEMPTS attempts (4: the first one and three
#     retries);
#   - it is not a v* tag: those publish to TestFlight, which stays manual;
#   - its commit is still the head of its branch or of an open pull request;
#   - every job that did not succeed was never acquired by a runner.
#
# Environment: GITHUB_REPOSITORY (owner/name), GH_TOKEN, WATCH_RUN (a run id),
# WAIT_SECONDS between two looks at it (1200), DRY_RUN=true to only report,
# MAX_ATTEMPTS. Needs gh and jq.

set -euo pipefail

repo="${GITHUB_REPOSITORY:?set it to owner/name}"
max_attempts="${MAX_ATTEMPTS:-4}"
no_runner='The job was not acquired by Runner'
wait_seconds="${WAIT_SECONDS:-1200}"
max_looks=10
fields='[.id, .event, .head_branch, .head_sha, .run_attempt] | @tsv'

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

# Starts the run again if the rules allow it. Returns 0 when it did (or would,
# in a dry run), 1 when it left the run alone, 2 when GitHub refused.
consider() { # ID EVENT BRANCH SHA ATTEMPT
  local label="run $1 ($2, $3, attempt $5)"
  if [[ "$3" == v* ]]; then
    echo "skip   $label: tag, publishing stays manual"
  elif (($5 >= max_attempts)); then
    echo "skip   $label: no retries left"
  elif ! is_current "$2" "$3" "$4"; then
    echo "skip   $label: a newer commit or a closed pull request"
  elif ! lacked_runner "$1"; then
    echo "skip   $label: the build itself failed"
  elif [[ "${DRY_RUN:-false}" == true ]]; then
    echo "would start again $label"
    return 0
  elif gh api -X POST "repos/$repo/actions/runs/$1/rerun-failed-jobs" >/dev/null; then
    echo "started again $label"
    return 0
  else
    echo "::error::could not start again $label"
    return 2
  fi
  return 1
}

watch_run() { # RUN_ID
  local run look rc id event branch sha attempt
  if ! lacked_runner "$1"; then
    echo "skip   run $1: the build itself failed"
    return 0
  fi
  for ((look = 0; look < max_looks; look++)); do
    sleep "$wait_seconds"
    run=$(gh api "repos/$repo/actions/runs/$1")
    if [[ "$(jq -r .status <<<"$run")" != completed ]]; then
      echo "wait   run $1 is still going"
      continue
    fi
    if [[ "$(jq -r .conclusion <<<"$run")" != failure ]]; then
      echo "done   run $1: $(jq -r .conclusion <<<"$run")"
      return 0
    fi
    IFS=$'\t' read -r id event branch sha attempt < <(jq -r "$fields" <<<"$run")
    rc=0
    consider "$id" "$event" "$branch" "$sha" "$attempt" || rc=$?
    case $rc in
      0) ;;
      1) return 0 ;;
      *) return 1 ;;
    esac
  done
  echo "stop   run $1: still going after $max_looks looks"
}

scan_runs() {
  local since runs status=0 rc id event branch sha attempt
  since=$(date -u -d '24 hours ago' +%Y-%m-%dT%H:%M:%SZ)
  runs=$(gh api "repos/$repo/actions/workflows/ios.yml/runs?status=failure&per_page=100&created=%3E%3D$since")
  while IFS=$'\t' read -r id event branch sha attempt; do
    [[ -n "$id" ]] || continue
    rc=0
    consider "$id" "$event" "$branch" "$sha" "$attempt" || rc=$?
    ((rc < 2)) || status=1
  done < <(jq -r ".workflow_runs[] | $fields" <<<"$runs")
  return "$status"
}

if [[ -n "${WATCH_RUN:-}" ]]; then
  watch_run "$WATCH_RUN"
else
  scan_runs
fi
