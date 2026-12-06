#!/usr/bin/env bash
# Pins a recipe that `inherit git`s with neither GIT_TAG nor GIT_REV to
# one commit: adds GIT_REV="<sha>" on the line right after GIT_URI.
# Unpinned, cygport builds whatever the branch's HEAD is at build time,
# so the version names no particular source.
#
# The commit is the one the version was named from. For a
# <base>+git<YYYYMMDD> version, that is the newest commit on the branch
# (GIT_BRANCH, else the default; first parents only) dated that day,
# by its UTC or its own committer date (versions were named either way);
# when no commit is dated that day, the newest one before it (the day the
# snapshot was taken). When that isn't the branch's tip any more, it says
# so: pinning the newer tip instead would be a git snapshot update
# (git_snapshot_bump.sh), not this.
#
# A version without a +git date names no commit: then nothing is
# written, and it prints the tip and any tag that looks like the version
# (GIT_TAG is the fix then) with exit status 3. --rev <sha> pins a commit
# given by hand, either way.
#
# Works on any git host (git ls-remote / a tree-less clone, not the
# GitHub API); a git://github.com URI is looked up over https, since
# GitHub no longer serves git://. ${PN}, ${PV}, ${P} in GIT_URI and
# GIT_BRANCH are expanded from the .cygport's file name.
#
# Usage: pin_git_rev.sh --file path/to/<pkg>-<ver>-<rel>.cygport [--rev <sha>] [--dry-run]
# Prints "GIT_REV=<sha> (<committer date>, <how it was chosen>)" and
# writes it unless --dry-run; "already pinned (...)" when GIT_REV or
# GIT_TAG is set. Exit status: 0 pinned or already pinned, 1 an error,
# 3 a decision is needed (no dated version, and no --rev).

set -euo pipefail

file=""
rev=""
dry_run=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) file="$2"; shift 2 ;;
    --rev) rev="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -f "$file" ]] || { echo "--file: no such file: $file" >&2; exit 1; }
[[ -z "$rev" || "$rev" =~ ^[0-9a-f]{7,40}$ ]] || { echo "--rev must be a commit id: $rev" >&2; exit 1; }

PF="$(basename "$file" .cygport)"
PVR="${PF%-*}"          # <pkg>-<ver>; a version has no dash, a name may
PV="${PVR##*-}"
PN="${PVR%-*}"
P="$PN-$PV"

expand() {
  local s="$1" v
  for v in PN PV P; do
    s="${s//\$\{$v\}/${!v}}"
    s="${s//\$$v/${!v}}"
  done
  printf '%s' "$s"
}

# A top-level assignment's value, quotes stripped.
value_of() {
  sed -nE "s/^$1=\"?([^\"]*)\"?[[:space:]]*\$/\\1/p" "$file" | head -n 1
}

grep -qE '^inherit[[:space:]].*\bgit\b' "$file" || { echo "$file doesn't inherit git" >&2; exit 1; }
if [[ -n "$(value_of GIT_REV)" || -n "$(value_of GIT_TAG)" ]]; then
  echo "already pinned (GIT_REV=$(value_of GIT_REV) GIT_TAG=$(value_of GIT_TAG))"
  exit 0
fi
uri="$(expand "$(value_of GIT_URI)")"
[[ -n "$uri" ]] || { echo "$file has no GIT_URI" >&2; exit 1; }
grep -qE '^GIT_URI=.*[^\\]$' "$file" || { echo "GIT_URI isn't on one line -- add GIT_REV by hand" >&2; exit 1; }
branch="$(expand "$(value_of GIT_BRANCH)")"
[[ "$uri$branch" != *'$'* ]] || { echo "can't expand GIT_URI/GIT_BRANCH: $uri $branch" >&2; exit 1; }
lookup="${uri/#git:\/\/github.com\//https://github.com/}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Commits only (tree:0): dates and ids are all that's read. A server
# without filter support sends everything, which is just slower.
if ! git clone -q --bare --filter=tree:0 --single-branch ${branch:+--branch "$branch"} \
     "$lookup" "$tmp/repo.git" 2>"$tmp/clone.err"; then
  echo "can't clone $lookup${branch:+ ($branch)}: $(grep -vE '^(warning:|[[:space:]]*$)' "$tmp/clone.err" | tail -n 1 || true)" >&2
  exit 1
fi
g() { git -C "$tmp/repo.git" "$@"; }
tip="$(g rev-parse HEAD)"
ref="${branch:-$(g symbolic-ref --short HEAD 2>/dev/null || echo HEAD)}"

# A string as an ERE matching itself (package names have + and .).
ere() { sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$1"; }

describe() { # <sha> -> "<sha> <committer date>"
  g log -1 --format='%H %cI' "$1"
}

pick=""
how=""
if [[ -n "$rev" ]]; then
  if ! g cat-file -e "$rev^{commit}" 2>/dev/null; then
    g fetch -q --filter=tree:0 origin "$rev" 2>/dev/null || true
  fi
  g cat-file -e "$rev^{commit}" 2>/dev/null || { echo "$lookup has no commit $rev" >&2; exit 1; }
  pick="$(g rev-parse "$rev^{commit}")"
  how="given with --rev"
elif [[ "$PV" =~ \+git([0-9]{8})$ ]]; then
  day="${BASH_REMATCH[1]}"
  # Newest first: id, UTC day, the committer's own day.
  while read -r sha ct ciso; do
    utc="$(TZ=UTC date -r "$ct" +%Y%m%d 2>/dev/null || TZ=UTC date -d "@$ct" +%Y%m%d)"
    own="${ciso:0:4}${ciso:5:2}${ciso:8:2}"
    if [[ "$utc" == "$day" || "$own" == "$day" ]]; then
      pick="$sha"; how="the newest commit on $ref dated $day"; break
    fi
    if [[ "$utc" < "$day" && "$own" < "$day" ]]; then
      pick="$sha"; how="no commit on $ref dated $day: the newest one before it"; break
    fi
  done < <(g log --first-parent --format='%H %ct %cI' HEAD)
  [[ -n "$pick" ]] || { echo "no commit on $ref is dated $day or earlier" >&2; exit 1; }
  if [[ "$pick" != "$tip" ]]; then
    how+="; $ref has moved on since (tip $(describe "$tip")) -- pinning the tip would be a snapshot update (git_snapshot_bump.sh)"
  fi
else
  echo "version $PV has no +git<YYYYMMDD> date, so it names no commit -- nothing written"
  echo "tip of $ref: $(describe "$tip")"
  tags="$(git ls-remote --tags "$lookup" 2>/dev/null | sed -nE 's|.*refs/tags/([^^]*)$|\1|p' |
    grep -iE "^(v|$(ere "$PN")[-_]?|release[-_]?)?$(ere "$PV" | sed 's/\\\./[._]/g')$" || true)"
  if [[ -n "$tags" ]]; then
    echo "tags matching $PV (GIT_TAG is the fix then): $(tr '\n' ' ' <<<"$tags")"
  else
    echo "no tag matches $PV: pin with --rev <sha> once you know the commit"
  fi
  exit 3
fi

read -r sha date < <(describe "$pick")
echo "GIT_REV=$sha ($date, $how)"
[[ -n "$dry_run" ]] && exit 0
SHA="$sha" perl -0pi -e 's/^(GIT_URI=[^\n]*\n)/$1GIT_REV="$ENV{SHA}"\n/m' "$file"
grep -qx "GIT_REV=\"$sha\"" "$file" || { echo "couldn't write GIT_REV into $file" >&2; exit 1; }
