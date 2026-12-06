#!/usr/bin/env bash
# Bumps a git-snapshot package (`inherit git` with a literal GIT_REV,
# versioned <base>+git<YYYYMMDD>) to its upstream HEAD on a new
# dorgann/<pkg>-<ver> branch, and pushes it. The branch is checked out
# in its own worktree (<session scratchpad>/worktrees/<pkg>-<ver>, see
# worktree_root.sh), not in the ports clone, which other sessions share;
# the worktree is left in place for further fixes on the branch.
#
# The workflow can't do this: it has no way to learn
# the new commit, so bump_version.sh refuses a literal GIT_REV unless
# given --git-rev. Doing the bump here (with --git-rev) and then
# dispatching with --branch skips that step entirely (branch-rebuild
# mode, doc/spec.md 4.6).
#
# The version date is the HEAD commit's committer date in UTC, matching
# how earlier snapshots in ports were named (a HEAD committed on
# 2025-12-23 -> +git20251223). File renames and content substitution go
# through dorgann's own scripts/bump_version.sh, so the result is exactly what
# the workflow would have produced -- with a stand-in for util-linux's
# `rename`, which macOS lacks.
#
# Before pushing, it checks that the patches still apply to the new
# HEAD, as cygport applies them: PATCH_URI onto the fetched commit, then
# the .src.patch (patch_lib.sh, shared with preflight_bump.sh). A patch
# that fails, or that is already in the source, keeps the branch from
# being pushed: the bump is committed in the worktree and the script
# exits 4, for the fix to go on top before `git push`. --dry-run runs the
# same check on a scratch copy bumped the same way.
#
# Usage:
#   git_snapshot_bump.sh --package sfparse [--version 0.0.0+git20260912] [--dry-run]
# Output: the branch name on stdout; the worktree path and the patch
# report on stderr. Exit status 4: a patch needs fixing (see above).
# With --dry-run, prints the version and revision it would use and
# changes nothing.

set -euo pipefail

ports="$("$(dirname "$0")/ports_dir.sh")"
worktrees="$("$(dirname "$0")/worktree_root.sh")"
dorgann="$(cd "$(dirname "$0")/../../../.." && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
package=""
version=""
dry_run=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$package" ]] || { echo "--package is required" >&2; exit 1; }

# cygpatch's behavior (fuzz, -N, reverse detection) is GNU patch's;
# macOS's own patch is BSD's.
if command -v gpatch >/dev/null; then
  gpatch=gpatch
elif patch --version 2>/dev/null | grep -q 'GNU patch'; then
  gpatch=patch
else
  echo "GNU patch is required (brew install gpatch)" >&2
  exit 1
fi
source "$here/patch_lib.sh"

# Applies the bumped recipe's patches in <dir>/<package> to its GIT_REV,
# in a scratch directory. Prints a report; returns 1 when a patch fails
# or is already in the source.
check_patches() {
  local top="$1" chk cyg pf module entry file f out status=0
  local SRC_URI SRC_DIR PATCH_URI GIT_URI GIT_TAG GIT_BRANCH GIT_REV GIT_MODULE GIT_SUBDIR
  cyg="$(ls "$top"/*.cygport)"
  pf="$(basename "$cyg" .cygport)"
  eval "$(recipe_vars "$cyg" "$version" "$pf")"
  chk="$(mktemp -d)"
  module="${GIT_MODULE:-$(basename "${GIT_URI%/}" .git)}"
  SRC_DIR="$module${GIT_SUBDIR:+/$GIT_SUBDIR}"
  mkdir -p "$chk/origsrc/$module" "$chk/patches"
  if ! { git -C "$chk/origsrc/$module" init -q &&
         git -C "$chk/origsrc/$module" fetch -q --depth 1 "${GIT_URI/#git:\/\/github.com\//https://github.com/}" "$GIT_REV" &&
         git -C "$chk/origsrc/$module" checkout -q -f FETCH_HEAD; } 2>"$chk/git.log"; then
    echo "couldn't fetch $GIT_URI at $GIT_REV:"; sed 's/^/  /' "$chk/git.log"
    rm -rf "$chk"; return 1
  fi
  if grep -qE '^(src_unpack_hook|src_patch_hook|src_patch_apply_hook)\(\)|^DISTCLEANFILES=' "$cyg"; then
    echo "note: the recipe defines $(grep -oE '^(src_unpack_hook|src_patch_hook|src_patch_apply_hook)\(\)|^DISTCLEANFILES' "$cyg" | tr '\n' ' ')-- not run here, so results may differ from cygport's"
  fi
  set -f
  local patch_entries
  read -r -a patch_entries <<<"$PATCH_URI"
  set +f
  for entry in "${patch_entries[@]}"; do
    if [[ "$entry" == *://* ]]; then
      file="$(fetch "$entry" "$chk/patches")" || { echo "FAILS: PATCH_URI $entry ($file)"; status=1; continue; }
    elif [[ -f "$top/$entry" ]]; then
      file="$top/$entry"
    else
      echo "FAILS (no such file in the package dir): $entry"; status=1; continue
    fi
    out="$(cd "$chk/origsrc/$SRC_DIR" && cygpatch "$file" "PATCH_URI $entry")"
    printf '%s\n' "$out"
    grep -qE '^(FAILS|ALREADY IN SOURCE)' <<<"$out" && status=1
  done
  cp -R "$chk/origsrc" "$chk/src"
  for f in "$pf.cygwin.patch" "$pf.src.patch"; do
    [[ -f "$top/$f" ]] || continue
    out="$(cd "$chk/src/$SRC_DIR" && cygpatch "$top/$f" "$f")"
    printf '%s\n' "$out"
    grep -qE '^(FAILS|ALREADY IN SOURCE)' <<<"$out" && status=1
  done
  [[ ${#patch_entries[@]} -gt 0 || -f "$top/$pf.src.patch" || -f "$top/$pf.cygwin.patch" ]] || echo "no patches"
  rm -rf "$chk"
  return "$status"
}

git -C "$ports" fetch -q --no-write-fetch-head origin
cygport="$(git -C "$ports" ls-tree --name-only origin/master "$package/" | grep '\.cygport$')" ||
  { echo "No .cygport for $package on origin/master" >&2; exit 1; }
content="$(git -C "$ports" show "origin/master:$cygport")"

git_uri="$(sed -nE 's/^GIT_URI="?([^"]*)"?$/\1/p' <<<"$content")"
old_rev="$(sed -nE 's/^GIT_REV="?([0-9a-f]{40})"?$/\1/p' <<<"$content")"
git_branch="$(sed -nE 's/^GIT_BRANCH="?([^"]*)"?$/\1/p' <<<"$content")"
[[ -n "$git_uri" && -n "$old_rev" ]] ||
  { echo "$cygport has no GIT_URI with a literal 40-hex GIT_REV -- not a git snapshot this script handles" >&2; exit 1; }

# GIT_URI usually spells the repo via ${PN}.
git_uri="${git_uri//\$\{PN\}/$package}"
git_uri="${git_uri//\$PN/$package}"
[[ "$git_uri" =~ github\.com[/:]([^/]+)/([^/]+)$ ]] ||
  { echo "GIT_URI $git_uri isn't on GitHub -- resolve HEAD by hand" >&2; exit 1; }
repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"

ref="${git_branch:-$(gh api "repos/$repo" --jq .default_branch)}"
read -r new_rev new_date < <(gh api "repos/$repo/commits/$ref" --jq '.sha + " " + .commit.committer.date')
date_utc="$(TZ=UTC date -j -f '%Y-%m-%dT%H:%M:%SZ' "$new_date" +%Y%m%d 2>/dev/null ||
            date -u -d "$new_date" +%Y%m%d)"

old_basename="${cygport##*/}"
old_basename="${old_basename%.cygport}"
old_version="${old_basename#"$package"-}"
old_version="${old_version%-*}"
[[ "$old_version" == *+git* ]] ||
  { echo "Current version $old_version isn't <base>+git<date>" >&2; exit 1; }
head_version="${old_version%%+git*}+git${date_utc}"

if [[ "$new_rev" == "$old_rev" ]]; then
  echo "$package is already at $repo's $ref HEAD ($new_rev, $old_version)" >&2
  exit 1
fi
if [[ -n "$version" && "$version" != "$head_version" ]]; then
  echo "Requested $version, but $repo's $ref HEAD is $new_rev from $new_date, i.e. $head_version" >&2
  exit 1
fi
version="$head_version"
branch="dorgann/$package-$version"

shim="$(cd "$(dirname "$0")/bin" && pwd)"

if [[ -n "$dry_run" ]]; then
  echo "$package: $old_version ($old_rev) -> $version ($new_rev, $repo $ref)" >&2
  scratch="$(mktemp -d)"
  git -C "$ports" archive origin/master "$package" | tar -x -C "$scratch"
  PATH="$shim:$PATH" bash "$dorgann/scripts/bump_version.sh" --dir "$scratch/$package" --version "$version" --git-rev "$new_rev" >/dev/null
  echo "== Patches (on $new_rev) ==" >&2
  check_rc=0
  check_patches "$scratch/$package" >&2 || check_rc=$?
  rm -rf "$scratch"
  echo "$branch"
  (( check_rc == 0 )) || exit 4
  exit 0
fi

if git -C "$ports" ls-remote --exit-code --heads origin "$branch" >/dev/null; then
  echo "$branch already exists -- dispatch with --branch instead" >&2
  exit 1
fi
wt="$worktrees/$package-$version"
if [[ -e "$wt" ]]; then
  echo "$wt already exists -- remove it (git -C $ports worktree remove) or use it" >&2
  exit 1
fi

mkdir -p "$worktrees"
git -C "$ports" worktree add -q -B "$branch" "$wt" origin/master
cd "$wt"
PATH="$shim:$PATH" bash "$dorgann/scripts/bump_version.sh" --dir "$package" --version "$version" --git-rev "$new_rev" >&2
cygport="$(cd "$package" && ls ./*.cygport 2>/dev/null | head -n 1)"
[[ -n "$cygport" ]] && bash "$here/format_build_requires.sh" --dir "$package" --file "${cygport#./}" >/dev/null 2>&1 || true
git add -A -- "$package"
git commit -q -m "$package-$version"
echo "worktree: $wt" >&2
echo "== Patches (on $new_rev) ==" >&2
if ! check_patches "$wt/$package" >&2; then
  echo "not pushed: fix the patches in $wt, commit, then git -C $wt push -u origin $branch" >&2
  echo "$branch"
  exit 4
fi
git push -q origin "$branch"
echo "$branch"
