#!/usr/bin/env bash
# Dispatches yacp-dev/dist's diagnose.yml on the build tree a
# build-package run kept because its cygport check failed (doc/spec.md
# 4.9), and prints the id of the run it created, taken from the run URL
# `gh workflow run` prints.
#
# The script file runs with bash -e in ${B}, with S, B, W and DIAG_OUT
# set; gdb is installed. Keep it to what the built tree can answer: a
# changed recipe or compile flag still needs dispatch_build.sh.
#
# Usage:
#   dispatch_diagnose.sh --run 12345 --script diag.sh [--packages "foo bar"] [--timeout 30] [--wait]
# Output: "<run id> <run url>" on stdout (followed by wait_run.sh output with --wait).

set -euo pipefail

repo="yacp-dev/dist"
workflow="diagnose.yml"
build_run=""
script=""
packages=""
timeout=""
wait_after=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run) build_run="$2"; shift 2 ;;
    --script) script="$2"; shift 2 ;;
    --packages) packages="$2"; shift 2 ;;
    --timeout) timeout="$2"; shift 2 ;;
    --wait) wait_after=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ "$build_run" =~ ^[0-9]+$ ]] || { echo "--run must be a build-package run id" >&2; exit 1; }
[[ -s "$script" ]] || { echo "--script must name a non-empty file" >&2; exit 1; }

if ! gh api "repos/$repo/actions/runs/$build_run/artifacts" \
    --jq '.artifacts[] | select((.name | endswith("-buildtree")) and (.expired | not)) | .name' | grep -q .; then
  echo "Run $build_run has no build tree left (its check passed, or the 3 days are over): build again with dispatch_build.sh" >&2
  exit 1
fi

# The build run's title, "build-package <target>", names the package.
title=$(gh run view "$build_run" -R "$repo" --json displayTitle --jq .displayTitle)

fields=(-f "run_id=$build_run" -f "target=${title#build-package }" -F "script=@$script")
[[ -n "$packages" ]] && fields+=(-f "cygwin_packages=$packages")
[[ -n "$timeout" ]] && fields+=(-f "timeout_minutes=$timeout")

gh_out=$(gh workflow run "$workflow" -R "$repo" "${fields[@]}" 2>&1) || { printf '%s\n' "$gh_out" >&2; exit 1; }
url=$(grep -o "https://github.com/$repo/actions/runs/[0-9]*" <<<"$gh_out" | head -1)
[[ -n "$url" ]] || { echo "Dispatched, but gh printed no run URL (gh older than 2.102?)" >&2; exit 1; }
id="${url##*/}"

echo "$id $url"

if [[ "$wait_after" == true ]]; then
  exec "$(dirname "$0")/wait_run.sh" --run "$id"
fi
