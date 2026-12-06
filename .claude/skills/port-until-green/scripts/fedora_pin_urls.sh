#!/usr/bin/env bash
# Pins a recipe's Fedora dist-git URLs to a commit:
#
#   https://src.fedoraproject.org/rpms/<pkg>/raw/<branch>/f/<path>
#   https://src.fedoraproject.org/rpms/<pkg>/blob/<branch>/f/<path>
#     -> https://src.fedoraproject.org/rpms/<pkg>/raw/<commit>/f/<path>
#
# A branch (rawhide, f42, ...) moves on, so the file a recipe downloads
# can change, or vanish, under it; blob/ is the HTML page, not the file.
# The commit is the newest one on that branch that touched the file, so
# the pinned URL serves what the branch URL serves now; when that commit
# deleted the file, its parent. master and main, which Fedora renamed,
# fall back to rawhide. A URL already on a 40-digit commit, or on a
# comment line (a reference, not a download), is left alone.
#
# The commit is printed with its date, and marked when it is newer than
# the recipe's last change on the ports clone's origin/master: the patch
# changed on Fedora's side since the recipe took it, so check it is still
# the same patch before keeping the pin.
#
# ${PN}, ${PV}, ${P}, ${PF}, ${PR}, ${PVR} in the path are expanded from
# the .cygport's file name to look the file up, and kept as written in
# the recipe. A URL with anything else to expand, an unknown branch or a
# file the branch never had is left as it is and reported on stderr
# (exit status 1).
#
# Usage: fedora_pin_urls.sh --file path/to/<pkg>-<ver>-<rel>.cygport [--dry-run]
# Prints "<old> -> <new> (<commit date>[, changed since the recipe's last
# change on master])" for each URL rewritten (or that would be, with
# --dry-run); nothing when the recipe has none.

set -euo pipefail

file=""
dry_run=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) file="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -f "$file" ]] || { echo "--file: no such file: $file" >&2; exit 1; }

PF="$(basename "$file" .cygport)"
PR="${PF##*-}"
PVR="${PF%-*}"          # <pkg>-<ver>; a version has no dash, a name may
PV="${PVR##*-}"
PN="${PVR%-*}"
P="$PN-$PV"
PVR="$PV-$PR"

expand() {
  local s="$1" v
  for v in PN PV P PF PR PVR; do
    s="${s//\$\{$v\}/${!v}}"
  done
  printf '%s' "$s"
}

# When the recipe last changed on master, to tell a patch Fedora changed
# since. Empty outside a git checkout of ports.
dir="$(cd "$(dirname "$file")" && pwd)"
recipe_date=""
if git -C "$dir" rev-parse --verify -q origin/master >/dev/null 2>&1; then
  recipe_date="$(git -C "$dir" log -1 --format=%cI origin/master -- . 2>/dev/null || true)"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# A bare clone per Fedora package (dist-git keeps the sources elsewhere,
# so it is small; the server ignores --filter).
repo_of() {
  local pkg="$1"
  if [[ ! -d "$tmp/$pkg.git" ]]; then
    git clone -q --bare "https://src.fedoraproject.org/rpms/$pkg.git" "$tmp/$pkg.git" 2>"$tmp/$pkg.err" ||
      { rm -rf "$tmp/$pkg.git"; return 1; }
  fi
  printf '%s' "$tmp/$pkg.git"
}

status=0
while IFS= read -r url; do
  [[ -n "$url" ]] || continue
  if [[ ! "$url" =~ ^https?://src\.fedoraproject\.org/rpms/([^/]+)/(raw|blob)/([^/]+)/f/(.+)$ ]]; then
    continue
  fi
  pkg="${BASH_REMATCH[1]}" kind="${BASH_REMATCH[2]}" ref="${BASH_REMATCH[3]}" path="${BASH_REMATCH[4]}"
  [[ "$kind" == raw && "$ref" =~ ^[0-9a-f]{40}$ ]] && continue
  xpkg="$(expand "$pkg")"
  xpath="$(expand "$path")"
  if [[ "$xpkg$xpath" == *'$'* ]]; then
    echo "left as is (can't expand $xpkg/$xpath): $url" >&2; status=1; continue
  fi
  repo="$(repo_of "$xpkg")" ||
    { echo "left as is (can't clone rpms/$xpkg: $(tail -n 1 "$tmp/$xpkg.err")): $url" >&2; status=1; continue; }

  branch=""
  if [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
    branch="$ref"   # a blob/ URL on a commit: only raw/ needs writing
  elif git -C "$repo" rev-parse --verify -q "refs/heads/$ref" >/dev/null; then
    branch="refs/heads/$ref"
  elif [[ "$ref" == master || "$ref" == main ]] &&
       git -C "$repo" rev-parse --verify -q refs/heads/rawhide >/dev/null; then
    branch="refs/heads/rawhide"
  else
    echo "left as is (rpms/$xpkg has no branch $ref): $url" >&2; status=1; continue
  fi

  sha="$(git -C "$repo" log -1 --format=%H "$branch" -- "$xpath" 2>/dev/null || true)"
  [[ -n "$sha" ]] || { echo "left as is (no commit on $ref touches $xpath): $url" >&2; status=1; continue; }
  if ! git -C "$repo" cat-file -e "$sha:$xpath" 2>/dev/null; then
    # The newest commit removed it: the one before still has it.
    sha="$(git -C "$repo" rev-parse -q --verify "$sha^" 2>/dev/null || true)"
    if [[ -z "$sha" ]] || ! git -C "$repo" cat-file -e "$sha:$xpath" 2>/dev/null; then
      echo "left as is (rpms/$xpkg has no $xpath before it was removed): $url" >&2; status=1; continue
    fi
  fi

  date="$(git -C "$repo" log -1 --format=%cI "$sha")"
  note="$date"
  if [[ -n "$recipe_date" ]]; then
    # ISO 8601 with offsets: compare as epoch seconds.
    if (( $(git -C "$repo" log -1 --format=%ct "$sha") > $(git -C "$dir" log -1 --format=%ct origin/master -- .) )); then
      note+=", changed since the recipe's last change on master ($recipe_date): check it is the same patch"
    fi
  fi

  new="https://src.fedoraproject.org/rpms/$pkg/raw/$sha/f/$path"
  echo "$url -> $new ($note)"
  [[ -n "$dry_run" ]] && continue
  OLD="$url" NEW="$new" perl -pi -e 's/\Q$ENV{OLD}\E(?=[\s"\x27#]|$)/$ENV{NEW}/g' "$file"
done < <(grep -vE '^[[:space:]]*#' "$file" | grep -oE 'https?://src\.fedoraproject\.org/rpms/[^[:space:]"#'\'']+' | sort -u)

exit "$status"
