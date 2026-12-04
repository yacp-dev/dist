#!/usr/bin/env bash
# Prints a build-package run's full log, colors stripped, as
# `gh run view --log` does: "<job>\t<step>\t<timestamp> <line>".
#
# That output can silently leave out a step's lines, Audit recipe's
# included, though the step ran. When it has nothing from Audit recipe,
# each job's own log is read instead, with every step labelled
# "UNKNOWN STEP" (what gh prints when it loses the names), which the
# callers already handle.
#
# Usage:
#   run_log.sh --run 123456789
# Exit status: 0 when the log has Audit recipe's output, 3 when neither
# source has it (the log is still printed).

set -euo pipefail

repo="yacp-dev/dist"
run=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run) run="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$run" ]] || { echo "--run is required" >&2; exit 1; }

# The step's name, or (names lost) the command line it starts with.
has_audit() {
  awk -F'\t' '$2 == "Audit recipe" || /##\[group\]Run bash -- scripts\/audit_recipe\.sh/ { found = 1 }
    END { exit !found }' <<<"$1"
}

strip_colors() { perl -pe 's/\e\[[0-9;]*m//g'; }

log="$(gh run view "$run" -R "$repo" --log | strip_colors)"
if has_audit "$log"; then
  printf '%s\n' "$log"
  exit 0
fi

joblogs=""
while IFS=$'\t' read -r id name; do
  part="$(gh api --allow-escape-sequences "repos/$repo/actions/jobs/$id/logs" | strip_colors |
    tr -d '\r' | awk -v job="$name" '{ print job "\tUNKNOWN STEP\t" $0 }')"
  joblogs+="$part"$'\n'
done < <(gh run view "$run" -R "$repo" --json jobs \
  --jq '.jobs[] | select(.conclusion != "skipped") | "\(.databaseId)\t\(.name)"')

if has_audit "$joblogs"; then
  printf '%s' "$joblogs"
  exit 0
fi
printf '%s\n' "$log"
exit 3
