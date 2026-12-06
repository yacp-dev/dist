#!/usr/bin/env bash
# Expands cygport variables (${PN}, ${PN:0:1}, ${PV}, ${P}, ...) in a
# recipe's Debian patch URLs (sources.debian.org) to literal values:
#
#   https://sources.debian.org/data/main/${PN:0:1}/${PN}/${PV}-1/debian/patches/foo.patch
#     -> https://sources.debian.org/data/main/f/foo/1.2.3-1/debian/patches/foo.patch
#
# Debian versions rarely stay in sync with yacp's PV, so keeping ${PV}
# or ${PN} in Debian URLs makes version bumps break or point at the wrong
# Debian revision, and prevents copy-pasting the URL directly.
#
# ${PN}, ${PV}, ${P}, ${PF}, ${PR}, ${PVR} and substring expansions like
# ${PN:0:1} are expanded from the .cygport's file name. Only the URL part
# before any #/<name> rename is rewritten. A URL with anything else to
# expand is left as is and reported on stderr (exit status 1).
# Comment lines are ignored.
#
# Usage: debian_expand_urls.sh --file path/to/<pkg>-<ver>-<rel>.cygport [--dry-run]
# Prints "<old> -> <new>" for each URL rewritten (or that would be, with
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

expand_debian_url() {
  local s="$1" v val off len
  for v in PN PV P PF PR PVR; do
    s="${s//\$\{$v\}/${!v}}"
    s="${s//\$$v/${!v}}"
  done
  while [[ "$s" =~ \$\{(PN|PV|P|PF|PR|PVR):([0-9]+):([0-9]+)\} ]]; do
    v="${BASH_REMATCH[1]}"
    off="${BASH_REMATCH[2]}"
    len="${BASH_REMATCH[3]}"
    val="${!v}"
    s="${s//\$\{${v}:${off}:${len}\}/${val:${off}:${len}}}"
  done
  printf '%s' "$s"
}

status=0
while IFS= read -r url; do
  [[ -n "$url" ]] || continue
  [[ "$url" == *'$'* ]] || continue
  new="$(expand_debian_url "$url")"
  if [[ "$new" == *'$'* ]]; then
    echo "left as is (can't expand $new): $url" >&2
    status=1
    continue
  fi
  [[ "$new" != "$url" ]] || continue
  echo "$url -> $new"
  [[ -n "$dry_run" ]] && continue
  OLD="$url" NEW="$new" perl -pi -e 's/\Q$ENV{OLD}\E(?=[\s"\x27#]|$)/$ENV{NEW}/g' "$file"
done < <(grep -vE '^[[:space:]]*#' "$file" | grep -oE 'https?://sources\.debian\.org/[^[:space:]"#'\'']+' | sort -u)

exit "$status"
