#!/usr/bin/env bash
# Reads setup.ini for what removing one source package from dist would
# break (doc/spec.md 4.4.3). A binary package belongs to the source package
# whose release directory holds its files, x86_64/release/<source
# package>/..., whatever the binary package is called (libfoo1 and
# libfoo-devel belong to foo).
#
# A dependent is a package of another source package whose depends2,
# requires or build-depends names one of those binary packages, or
# something one of them provides. A dependency between the source
# package's own subpackages doesn't count: they go together.
#
# A binary package with files in another source package's directory too (the
# other side of a case-only rename) stays in dist after the removal, so a
# dependency on it doesn't count, and its own dependencies on what goes do.
#
# Descriptions can span lines, so they're skipped rather than read as
# fields: a line of ldesc starting "depends2:" is not a dependency.
#
# Usage: setup_ini_dependents.sh --setup-ini setup.ini --package foo
#   [--owned | --surviving]
# Output: "<dependent> <field> <binary package>" per dependency, or with
# --owned, the source package's binary packages (and the -src pseudo-
# package), one per line, or with --surviving, those of them that stay in
# dist after the removal. Nothing at all if it has neither. Exit status 0
# either way: an empty result is the answer, not an error.

set -euo pipefail

setup_ini=""
package=""
list=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --setup-ini) setup_ini="$2"; shift 2 ;;
    --package) package="$2"; shift 2 ;;
    --owned) list=owned; shift ;;
    --surviving) list=surviving; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$setup_ini" ]] || { echo "--setup-ini is required" >&2; exit 1; }
[[ -n "$package" ]] || { echo "--package is required" >&2; exit 1; }
[[ -f "$setup_ini" ]] || { echo "No such file: $setup_ini" >&2; exit 1; }

awk -v prefix="x86_64/release/$package/" -v list="$list" '
  in_desc {
    if ($0 ~ /"[ \t]*$/) in_desc = 0
    next
  }
  /^(sdesc|ldesc|message): / {
    rest = $0
    if (sub(/^[^"]*"/, "", rest) && rest !~ /"[ \t]*$/) in_desc = 1
    next
  }
  /^@ / {
    cur = $2
    names[++n] = cur
    next
  }
  /^(install|source): / {
    if (index($2, prefix) == 1) owned[cur] = 1
    else elsewhere[cur] = 1
    next
  }
  /^provides: / {
    rest = $0
    sub(/^[^:]*: /, "", rest)
    gsub(/,/, " ", rest)
    provides[cur] = provides[cur] " " rest
    next
  }
  /^(depends2|requires|build-depends): / {
    field = $1
    sub(/:$/, "", field)
    rest = $0
    sub(/^[^:]*: /, "", rest)
    gsub(/\([^)]*\)/, " ", rest)
    gsub(/,/, " ", rest)
    k = split(rest, deps, /[ \t]+/)
    for (i = 1; i <= k; i++) {
      if (deps[i] == "") continue
      m++
      dep_from[m] = cur
      dep_field[m] = field
      dep_name[m] = deps[i]
    }
    next
  }
  END {
    for (i = 1; i <= n; i++) {
      if (!(names[i] in owned)) continue
      if (list == "owned") print names[i]
      if (list == "surviving" && names[i] in elsewhere) print names[i]
      if (names[i] in elsewhere) continue
      target[names[i]] = 1
      k = split(provides[names[i]], p, /[ \t]+/)
      for (j = 1; j <= k; j++) if (p[j] != "") target[p[j]] = 1
    }
    if (list != "") exit
    for (i = 1; i <= m; i++) {
      if (dep_from[i] in owned && !(dep_from[i] in elsewhere)) continue
      if (dep_name[i] in target) print dep_from[i], dep_field[i], dep_name[i]
    }
  }
' "$setup_ini"
