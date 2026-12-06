#!/usr/bin/env bash
# Re-runs the failed jobs of a completed yacp-dev/dist run and prints the
# attempt number to wait for.
#
# Right after `gh run rerun`, GitHub still reports the previous attempt as
# completed for a moment, so `wait_run.sh --run ID` started then returns
# the old attempt's result. The attempt is read here before the rerun,
# while it can't be stale yet, and the next one is what to wait for:
#
#   read -r id attempt < <(rerun_run.sh --run 123456789)
#   wait_run.sh --run "$id" --attempt "$attempt"
#
# Usage:
#   rerun_run.sh --run 123456789 [--wait]
# Output: "<run id> <attempt to wait for>" on stdout (followed by wait_run.sh output with --wait).
# Refuses (exit 1) when the run is still queued or in progress.

set -euo pipefail

repo="yacp-dev/dist"
run=""
wait_after=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run) run="$2"; shift 2 ;;
    --wait) wait_after=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$run" ]] || { echo "--run is required" >&2; exit 1; }

state="$(gh run view "$run" -R "$repo" --json status,attempt \
  --jq '[.status, (.attempt | tostring)] | join("|")')"
IFS="|" read -r status attempt <<<"$state"

if [[ "$status" != "completed" ]]; then
  echo "run $run is $status (attempt $attempt): wait for it instead of re-running" >&2
  exit 1
fi
[[ "$attempt" =~ ^[1-9][0-9]*$ ]] \
  || { echo "run $run: unexpected attempt number '$attempt'" >&2; exit 1; }

gh run rerun "$run" -R "$repo" --failed >&2
next_attempt=$((attempt + 1))
echo "$run $next_attempt"

if [[ "$wait_after" == true ]]; then
  exec "$(dirname "$0")/wait_run.sh" --run "$run" --attempt "$next_attempt"
fi
