#!/usr/bin/env bash
# Downloads the build tree a build-package run kept for a failed check
# (its `<pkg>-<ver>-buildtree` artifact, pack_build_tree.sh), for
# diagnose.yml (doc/spec.md 4.9). Prints the tar file's path, and writes
# it and the artifact's name as step outputs (tar=, name=).
#
# Refuses a run with no such artifact (its check passed, or it ran
# before build trees were kept) and an expired one (kept for 3 days):
# the package has to be built again.
#
# Runs in Cygwin's bash: gh is the runner's Windows gh.exe, so it gets
# the destination as a Windows path, and the rest as a Cygwin one.
#
# Usage:
#   download_build_tree.sh --repo yacp-dev/dist --run 12345 --dest /tmp/buildtree

set -euo pipefail

repo=""
run_id=""
dest=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --run) run_id="$2"; shift 2 ;;
    --dest) dest="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$repo" ]] || { echo "--repo is required" >&2; exit 1; }
[[ "$run_id" =~ ^[0-9]+$ ]] || { echo "--run must be a run id, got '$run_id'" >&2; exit 1; }
[[ -n "$dest" ]] || { echo "--dest is required" >&2; exit 1; }

artifact="$(gh api "repos/$repo/actions/runs/$run_id/artifacts" --paginate \
  --jq '.artifacts[] | select(.name | endswith("-buildtree")) | "\(.name) \(.expired)"' | head -1)"
if [[ -z "$artifact" ]]; then
  echo "::error::Run $run_id kept no build tree (only a run whose cygport check failed does)"
  exit 1
fi
name="${artifact% *}"
if [[ "${artifact##* }" == "true" ]]; then
  echo "::error::The build tree of run $run_id ($name) has expired: build the package again"
  exit 1
fi

dest="$(cygpath -u "$dest")"
mkdir -p "$dest"
gh run download "$run_id" --repo "$repo" -n "$name" -D "$(cygpath -w "$dest")"
tarball="$(find "$dest" -name '*-buildtree.tar' | head -1)"
[[ -n "$tarball" ]] || { echo "::error::Artifact $name holds no *-buildtree.tar" >&2; exit 1; }

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  { echo "tar=$tarball"; echo "name=$name"; } >> "$GITHUB_OUTPUT"
fi
echo "$tarball"
