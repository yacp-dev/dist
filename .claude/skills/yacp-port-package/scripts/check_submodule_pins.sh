#!/usr/bin/env bash
# Compares the submodule archives a recipe takes in SRC_URI with the
# commits the primary source's tag records for those submodules. A version
# update renames the recipe but leaves the submodule commits as they were,
# and the old ones often still build.
#
# The repository and tag are read from the first SRC_URI entry (a GitHub
# or GitLab archive, or a GitHub release asset). Each later entry that is
# an archive of a submodule's repository is compared with the commit
# recorded for it; submodules of a submodule the recipe takes are followed.
#
# Usage:
#   check_submodule_pins.sh --recipe FILE.cygport [--repo URL] [--ref TAG]
# --repo/--ref override what the first SRC_URI entry says.
# Output, one line each:
#   ok: <path> <commit>
#   STALE: <path>: SRC_URI takes <ref>, but <ref of the parent> records <commit>
#   not taken: <path> (<url>)
#   check by hand: <entry>   (a commit archive that is no submodule's)
# Exit status: 0 nothing stale, 1 stale, 3 couldn't tell.

set -euo pipefail

recipe=""
repo=""
ref=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --recipe) recipe="$2"; shift 2 ;;
    --repo) repo="$2"; shift 2 ;;
    --ref) ref="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 3 ;;
  esac
done

[[ -f "$recipe" ]] || { echo "--recipe must be a file" >&2; exit 3; }

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/patch_lib.sh"

pf="$(basename "$recipe" .cygport)"
stem="${pf%-*}"
version="${stem##*-}"
package="${stem%-*}"
eval "$(recipe_vars "$recipe" "$version" "$pf")"
set -f
read -r -a entries <<<"$SRC_URI"
set +f

# "<repository URL> <ref>" of an archive URL; fails for anything else.
archive_of() {
  local url="${1%%#/*}"
  if [[ "$url" =~ ^(https://github\.com/[^/]+/[^/]+)/archive/(refs/tags/)?(.+)(\.tar\.[a-z0-9]+|\.tgz|\.zip)$ ]]; then
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[3]}"
  elif [[ "$url" =~ ^(https://github\.com/[^/]+/[^/]+)/releases/download/([^/]+)/[^/]+$ ]]; then
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
  elif [[ "$url" =~ ^(https://.+)/-/archive/([^/]+)/[^/]+$ ]]; then
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
  else
    return 1
  fi
}

# host/path of a repository URL, for comparing.
normalize() {
  sed -E 's#^[a-z+]+://##; s#^git@([^:/]+):#\1/#; s#^[^/@]+@##; s#/+$##; s#\.git$##' <<<"$1" |
    tr '[:upper:]' '[:lower:]'
}

# A .gitmodules url, relative ones resolved against the parent's URL.
absolute_url() {
  local url="$1" base="${2%/}"
  base="${base%.git}"
  while [[ "$url" == ../* || "$url" == ./* ]]; do
    [[ "$url" == ../* ]] && base="${base%/*}"
    url="${url#*/}"
  done
  if [[ "$url" == "$1" ]]; then echo "$url"; else echo "$base/$url"; fi
}

if [[ -z "$repo" || -z "$ref" ]]; then
  first="$(archive_of "${entries[0]:-}")" ||
    { echo "couldn't read a repository and tag from the first SRC_URI entry (${entries[0]:-none}) -- pass --repo and --ref"; exit 3; }
  repo="${repo:-${first% *}}"
  ref="${ref:-${first##* }}"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

used=" "
stale=0
unknown=0
count=0

# check <repository URL> <ref> <path prefix>
check() {
  local url="$1" at="$2" prefix="$3" dir key path sub_url sha i taken found entry_ref full
  count=$((count + 1))
  dir="$tmp/$count"
  git init -q "$dir"
  git -C "$dir" remote add origin "$url"
  if ! git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$at" 2>"$dir.log"; then
    echo "couldn't fetch $at of $url: $(head -n 1 "$dir.log")"
    unknown=1
    return 0
  fi
  git -C "$dir" cat-file -e FETCH_HEAD:.gitmodules 2>/dev/null || return 0
  git -C "$dir" show FETCH_HEAD:.gitmodules >"$dir.modules"
  while read -r key path; do
    key="${key%.path}"
    sub_url="$(absolute_url "$(git config -f "$dir.modules" "$key.url")" "$url")"
    sha="$(git -C "$dir" ls-tree FETCH_HEAD -- "$path" | awk '$2 == "commit" { print $3 }')"
    [[ -n "$sha" ]] || continue
    # The same repository; failing that, the same name (a mirror or fork).
    taken=""
    for pass in url name; do
      for ((i = 1; i < ${#entries[@]}; i++)); do
        found="$(archive_of "${entries[i]}")" || continue
        if [[ "$pass" == url ]]; then
          [[ "$(normalize "${found% *}")" == "$(normalize "$sub_url")" ]] || continue
        else
          full="$(normalize "${found% *}")"
          [[ "${full##*/}" == "$(basename "$(normalize "$sub_url")")" ]] || continue
        fi
        taken="$i"
        entry_ref="${found##* }"
        break 2
      done
    done
    if [[ -z "$taken" ]]; then
      echo "not taken: $prefix$path ($sub_url)"
      continue
    fi
    used+="$taken "
    full="$entry_ref"
    if [[ ! "$full" =~ ^[0-9a-f]{40}$ ]]; then
      # A tag: the commit it names (the peeled line of an annotated one).
      full="$(git ls-remote "$sub_url" "refs/tags/$entry_ref" "refs/tags/$entry_ref^{}" 2>/dev/null |
        tail -n 1 | cut -f1)" || full=""
    fi
    if [[ "$full" == "$sha" ]]; then
      echo "ok: $prefix$path $sha"
    else
      echo "STALE: $prefix$path: SRC_URI takes $entry_ref, but $at records $sha"
      stale=1
    fi
    check "$sub_url" "$sha" "$prefix$path/"
  done < <(git config -f "$dir.modules" --get-regexp '^submodule\..*\.path$')
}

check "$repo" "$ref" ""

for ((i = 1; i < ${#entries[@]}; i++)); do
  [[ "$used" == *" $i "* ]] && continue
  found="$(archive_of "${entries[i]}")" || continue
  [[ "${found##* }" =~ ^[0-9a-f]{40}$ ]] && echo "check by hand: ${entries[i]} is no submodule of $repo at $ref"
done

(( stale == 0 )) || exit 1
(( unknown == 0 )) || exit 3
