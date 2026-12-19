#!/usr/bin/env bash
# Auto-detects branch-rebuild mode (doc/spec.md 4.6) from package+version
# alone. If a
# dorgann/<package>-<version> branch already exists in yacp -- most
# commonly left over from an earlier failed run's own draft PR (doc/spec.md
# 4.6) -- a plain workflow_dispatch with the same target now
# transparently rebuilds against it instead of running into
# bump_version.sh's own "already at this version" refusal.
#
# Usage:
#   detect_existing_branch.sh --repo yacp-dev/ports --package foo --version 1.2.3
# Output: prints the branch name if it exists, and if GITHUB_OUTPUT is
# set, appends `branch=<name>` there; prints nothing (exit 0) if not. Any
# other API failure (server error, rate limit, bad token, no access to the
# repository) exits 1: taking it for "no branch" would bump afresh over one
# that exists.

set -euo pipefail

repo=""
package=""
version=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$repo" ]] || { echo "--repo is required" >&2; exit 1; }
[[ -n "$package" ]] || { echo "--package is required" >&2; exit 1; }
[[ -n "$version" ]] || { echo "--version is required" >&2; exit 1; }

branch="dorgann/${package}-${version}"

if error=$(gh api "repos/$repo/branches/$branch" 2>&1 >/dev/null); then
  echo "Found existing branch $branch -- switching to branch-rebuild mode" >&2
  echo "$branch"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "branch=$branch" >> "$GITHUB_OUTPUT"
  fi
# A repository the token can't see is a 404 too, but says "Not Found".
elif [[ "$error" == *"Branch not found (HTTP 404)"* ]]; then
  echo "No existing branch $branch -- proceeding with a fresh bump" >&2
else
  echo "::error::Could not check for branch $branch in $repo: $error" >&2
  exit 1
fi
