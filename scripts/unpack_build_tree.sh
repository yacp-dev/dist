#!/usr/bin/env bash
# Unpacks a build tree pack_build_tree.sh packed, where it was built
# (DIAG_WORKDIR in its diag-env), for diagnose.yml (doc/spec.md 4.9).
#
# With --env-only, only reads diag-env and writes its values as step
# outputs (packages=, workdir=, s=, b=), so the workflow can install the
# build's dependencies before unpacking.
#
# Usage:
#   unpack_build_tree.sh --tar /tmp/foo-buildtree.tar [--env-only]

set -euo pipefail

tarball=""
env_only=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tar) tarball="$2"; shift 2 ;;
    --env-only) env_only=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$tarball" ]] || { echo "--tar is required" >&2; exit 1; }
if [[ "$tarball" =~ ^[A-Za-z]: ]]; then
  tarball="$(cygpath -u "$tarball")"
fi
[[ -f "$tarball" ]] || { echo "No such file: $tarball" >&2; exit 1; }

env_text="$(tar -xOf "$tarball" diag-env)"
DIAG_WORKDIR="" DIAG_S="" DIAG_B="" DIAG_PACKAGES=""
eval "$env_text"
[[ -n "$DIAG_WORKDIR" ]] || { echo "diag-env in $tarball names no DIAG_WORKDIR" >&2; exit 1; }

if [[ "$env_only" == true ]]; then
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
      echo "packages=$DIAG_PACKAGES"
      echo "workdir=$DIAG_WORKDIR"
      echo "s=$DIAG_S"
      echo "b=$DIAG_B"
    } >> "$GITHUB_OUTPUT"
  fi
  printf '%s\n' "$env_text"
  exit 0
fi

parent="$(dirname "$DIAG_WORKDIR")"
mkdir -p "$parent"
tar -xf "$tarball" -C "$parent" --exclude=diag-env
echo "Unpacked into $DIAG_WORKDIR: $(ls "$DIAG_WORKDIR" | tr '\n' ' ')"
