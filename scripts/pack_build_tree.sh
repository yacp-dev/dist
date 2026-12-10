#!/usr/bin/env bash
# Packs a failed check's build tree into one tar file, for diagnose.yml
# to unpack on a later runner and investigate (gdb, rerunning one test)
# without rebuilding the package (doc/spec.md 4.9).
#
# Packs the cygport work directory's build/, src/ and log/, as they are
# after `cygport check`: compiled objects included, so a diagnosis can
# rebuild a single test target instead of the whole tree. inst/, dist/,
# spkg/ and origsrc/ are left out: a diagnosis doesn't need them.
#
# One tar file rather than the directory itself: upload-artifact walks
# whatever it uploads with Node's fs.stat, which can't read some files a
# Cygwin build leaves in build/ (see Upload dist artifact in
# build-package.yml).
#
# The tar's first member, diag-env, says where the tree was and what to
# install to use it again:
#   DIAG_WORKDIR  the work directory (absolute, Cygwin path)
#   DIAG_S, DIAG_B  cygport's ${S} and ${B}
#   DIAG_PACKAGES the extra Cygwin packages the build installed
# The workspace path is the same on every run of this repository, so
# unpacking at DIAG_WORKDIR keeps the absolute paths in the tree (ninja's
# logs, CMake's cache, DLL search paths in test scripts) valid.
#
# Usage (paths relative to the package directory, e.g. yacp/googletest):
#   pack_build_tree.sh --dir yacp/foo --file foo-1.0-1bl1.cygport --out /tmp/foo-buildtree.tar --packages "libbar-devel"

set -euo pipefail

dir=""
cygport_file=""
out=""
packages=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --file) cygport_file="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --packages) packages="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$dir" ]] || { echo "--dir is required" >&2; exit 1; }
[[ -n "$cygport_file" ]] || { echo "--file is required" >&2; exit 1; }
[[ -n "$out" ]] || { echo "--out is required" >&2; exit 1; }

# A Windows path from ${{ runner.temp }} works for tar only as a Cygwin one.
if [[ "$out" =~ ^[A-Za-z]: ]]; then
  out="$(cygpath -u "$out")"
fi

cd "$dir"
[[ -f "$cygport_file" ]] || { echo "No such file: $dir/$cygport_file" >&2; exit 1; }

export __cygport_check_prog_req_nonfatal=1
vars_decl="$(cygport "$cygport_file" vars S B workdir)"
eval "$vars_decl"
[[ -n "${workdir:-}" && -d "$workdir" ]] || { echo "cygport $cygport_file vars S B workdir printed: $vars_decl" >&2; exit 1; }

parent="$(dirname "$workdir")"
top="$(basename "$workdir")"

members=()
for sub in build src log; do
  [[ -e "$workdir/$sub" ]] && members+=("$top/$sub")
done
[[ ${#members[@]} -gt 0 ]] || { echo "Nothing to pack in $workdir" >&2; exit 1; }

envdir="$(mktemp -d)"
trap 'rm -rf "$envdir"' EXIT
{
  printf 'DIAG_WORKDIR=%q\n' "$workdir"
  printf 'DIAG_S=%q\n' "$S"
  printf 'DIAG_B=%q\n' "$B"
  printf 'DIAG_PACKAGES=%q\n' "$packages"
} > "$envdir/diag-env"

mkdir -p "$(dirname "$out")"
tar -cf "$out" -C "$envdir" diag-env -C "$parent" "${members[@]}"
echo "Packed ${members[*]} from $parent into $out ($(du -h "$out" | cut -f1))"
