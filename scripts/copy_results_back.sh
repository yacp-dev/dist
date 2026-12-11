#!/usr/bin/env bash
# Copies the build's README and src.patch back into the package directory
# in the yacp checkout. This is what actually lands the README's
# regenerated changelog (written by `xezat bump` into the build tree, $C)
# onto the tracked file that a later diff/PR step looks at -- xezat bump
# alone never writes there: xezat's own source shows `prep` only copies
# package-dir -> build-tree (so bump has a README to read/append to), and
# `bump` only writes back to that same build-tree copy. Nothing copies
# build-tree -> package-dir except this.
#
# This replaces `xezat port`, which needed a config file and a scratch
# directory (its cygport-file copy would have been onto itself) for the
# same three copies: the the cygport file (already in the package
# directory, where bump_version.sh put it before the build), $C/README and
# ${patchdir}/${PF}.src.patch (not when empty) into <portdir>/<PN>/. All
# three are cygport variables, read with `cygport vars`.
#
# The .src.patch is `cygport diff`'s, which
# leaves out whatever cygport's diff excludes (`*.h.in`, `config.h`,
# generated autotools files, DIFF_EXCLUDES): a change the recipe's own
# .src.patch made to such a file builds green in this run, then silently
# drops out of the committed patch, and the next build of the recipe
# fails without it (e.g. a bundled library's
# include/<lib>/autogen/config.h.in). So before overwriting it, the files
# the old patch
# changes are compared with the new one's, and any that went missing are
# reported as a warning, in the run summary and as `dropped_files=` in
# GITHUB_OUTPUT for the PR body. Such a change belongs in a PATCH_URI
# patch of its own, applied to origsrc, which `cygport diff` never sees.
#
# A `Binary files <a> and <b> differ` line in cygport diff's output
# (a generated or copied binary, e.g. test data a src_test put into ${S})
# is no patch: patch(1) skips it and it records nothing, so it is
# dropped from the copy, with a notice naming the files. A patch left with
# nothing but such lines counts as empty and isn't copied.
#
# A file that is a symlink in the build's source tree (an include/foo.h
# pointing at ../lib/foo.h) gets a section of its own in cygport diff's
# output, since diff(1) follows symlinks, with the same change as its
# target's section. patch(1) refuses to patch a symlink, so the next
# build's `cygport prep` fails on it ("patch ... will not apply"). Those
# sections are dropped from the copy, with a notice naming the files (the
# change stays in its target's section), and the files are left out of
# the lost-changes comparison.
#
# Usage (paths relative to the package directory, e.g. yacp/googletest):
#   copy_results_back.sh --dir yacp/googletest --file googletest-1.18.0-1bl1.cygport

set -euo pipefail

dir=""
cygport_file=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --file) cygport_file="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$dir" ]] || { echo "--dir is required" >&2; exit 1; }
[[ -n "$cygport_file" ]] || { echo "--file is required" >&2; exit 1; }

# The files a patch changes, relative to ${S}: cygport diff's headers
# name them as src/<top>/<path> (origsrc/ on the --- side), a git-style
# patch as b/<path>. Sorted, for comm.
patched_files() {
  sed -n 's/^+++ \([^	]*\).*/\1/p' "$1" \
    | grep -v '^/dev/null$' \
    | sed -e 's|^src/[^/]*/||' -e 's|^b/||' \
    | sort -u
}

dir_abs="$(cd "$dir" && pwd)"

cd "$dir_abs"
[[ -f "$cygport_file" ]] || { echo "No such file: $dir_abs/$cygport_file" >&2; exit 1; }

vars_decl="$(cygport "$cygport_file" vars C patchdir PF workdir)"
C="" patchdir="" PF="" workdir=""
eval "$vars_decl"
[[ -n "$C" && -n "$patchdir" && -n "$PF" && -n "$workdir" ]] || { echo "cygport $cygport_file vars C patchdir PF workdir printed: $vars_decl" >&2; exit 1; }

cp -f "$C/README" "$dir_abs/README"

new_patch="$patchdir/$PF.src.patch"
[[ -f "$new_patch" ]] || { echo "No such file: $new_patch" >&2; exit 1; }
if grep -q '^Binary files .* differ$' "$new_patch"; then
  binary="$(sed -n 's/^Binary files .* and src\/[^/]*\/\(.*\) differ$/\1/p' "$new_patch" | tr '\n' ' ' | sed 's/ $//')"
  echo "::notice title=.src.patch binary files::left out of .src.patch (binary diff lines): $binary"
  filtered="$(mktemp)"
  grep -v '^Binary files .* differ$' "$new_patch" > "$filtered" || true
  new_patch="$filtered"
fi
# cygport diff runs in ${workdir} on origsrc/ and src/, so a `+++ src/...`
# header names its file relative to ${workdir}.
symlinks="$(sed -n 's/^+++ \(src\/[^	]*\).*/\1/p' "$new_patch" | while IFS= read -r f; do
  if [[ -L "$workdir/$f" ]]; then printf '%s\n' "$f"; fi
done)"
if [[ -n "$symlinks" ]]; then
  echo "::notice title=.src.patch symlinks::left out of .src.patch (symlinks in the source tree, which patch refuses to patch): $(sed 's|^src/[^/]*/||' <<< "$symlinks" | tr '\n' ' ' | sed 's/ $//')"
  filtered="$(mktemp)"
  # A file's section starts at a `--- ` line followed by a `+++ ` line (or
  # at a `diff ` line right before them) and runs up to the next one.
  awk -v list="$symlinks" '
    BEGIN { n = split(list, a, "\n"); for (i = 1; i <= n; i++) skip[a[i]] = 1 }
    { line[NR] = $0 }
    END {
      drop = 0
      for (i = 1; i <= NR; i++) {
        f = ""
        if (line[i] ~ /^diff / && line[i + 1] ~ /^--- / && line[i + 2] ~ /^\+\+\+ /)
          f = line[i + 2]
        else if (line[i] ~ /^--- / && line[i + 1] ~ /^\+\+\+ / && line[i - 1] !~ /^diff /)
          f = line[i + 1]
        if (f != "") {
          sub(/^\+\+\+ /, "", f); sub(/\t.*/, "", f)
          drop = (f in skip)
        }
        if (!drop) print line[i]
      }
    }
  ' "$new_patch" > "$filtered"
  new_patch="$filtered"
fi
if [[ -s "$new_patch" ]]; then
  # A .src.patch of files the build generated or extracted into the source
  # tree (a test suite unpacked by CMake, say) bloats the repository, and
  # one that only adds files applies one level deeper on every build.
  patch_lines="$(wc -l < "$new_patch" | tr -d ' ')"
  patch_files="$(awk '/^\+\+\+ / { n++ } END { print n + 0 }' "$new_patch")"
  # Only new files (origsrc side /dev/null or the epoch): a change to
  # upstream's own src/<dir>/, named like the source directory, is no nesting.
  patch_nested="$(awk '/^\+\+\+ src\// && prev ~ /^--- / { split($2, a, "/"); if (a[3] == "src" && a[4] == a[2] && (old == "/dev/null" || prev ~ /1970-01-01/)) n++ } /^--- / { old = $2 } { prev = $0 } END { print n + 0 }' "$new_patch")"
  if (( patch_lines > 2000 || patch_files > 100 )); then
    echo "::warning title=huge .src.patch::the .src.patch is $patch_lines lines in $patch_files files -- files the build generated or extracted into the source tree: leave them out with DIFF_EXCLUDES and delete the .src.patch"
  fi
  if (( patch_nested > 0 )); then
    echo "::warning title=nested .src.patch::$patch_nested paths of the .src.patch nest the source directory in itself -- a patch that only adds files applies one level deeper on every build, so it grows each run"
  fi
  old_patch="$dir_abs/$PF.src.patch"
  if [[ -f "$old_patch" ]]; then
    dropped="$(comm -23 <(patched_files "$old_patch") <(patched_files "$new_patch") \
      | { grep -vxF -f <(sed 's|^src/[^/]*/||' <<< "$symlinks") || true; } \
      | tr '\n' ' ' | sed 's/ $//')"
    if [[ -n "$dropped" ]]; then
      echo "::warning title=.src.patch lost changes::cygport diff left out changes the recipe's .src.patch made to: $dropped -- move them into a PATCH_URI patch of their own"
      if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        echo "dropped_files=$dropped" >> "$GITHUB_OUTPUT"
      fi
    fi
  fi
  cp -f "$new_patch" "$dir_abs/$PF.src.patch"
fi
