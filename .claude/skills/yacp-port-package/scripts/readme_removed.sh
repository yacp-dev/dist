#!/usr/bin/env bash
# The files a package README lists in OLD ("Files included in the binary
# package") and not in NEW, one per line. Runs of digits (versions,
# SOVERSIONs, dates) compare equal, so a bump alone removes nothing.
#
# Usage:
#   readme_removed.sh OLD NEW

set -euo pipefail

[[ $# -eq 2 && -f "$1" && -f "$2" ]] || { echo "usage: readme_removed.sh OLD NEW" >&2; exit 1; }

awk '
  function key(p) { gsub(/[0-9]+([.+_][0-9]+)*/, "N", p); return p }
  FNR == 1 { file++; on = 0 }
  /^Files included in the binary package/ { on = 1; next }
  on && /^---/ { on = 0 }
  !on || $1 !~ /^\// { next }
  { sub(/^[[:space:]]+/, "") }
  file == 1 { new[key($0)] = 1; next }
  !(key($0) in new) { print "  " $0 }
' "$2" "$1"
