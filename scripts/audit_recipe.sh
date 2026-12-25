#!/usr/bin/env bash
# The one report on what a build-package run's build left for the next
# build to fix. The first section is about what the recipe says, and
# needs no build: no BOM, a valid CATEGORY, HOMEPAGE and LICENSE_URI
# answering 200 (a redirect named with the URL to set), LICENSE set,
# every BUILD_REQUIRES package installed, and PATCH_URI, *_REQUIRES and
# LICENSE where recipes keep them (audit/recipe_vars.sh). Two are
# about the build itself, from its logs: the autoconf macros a failed
# `cygport compile` couldn't find (audit/undefined_macros.sh), and what
# `cygport check` did -- failed, ran no tests, passed, and which tests it
# skipped (audit/check.sh). The rest is about what the build made, once
# the package was built:
#
# What the packages install for other builds to use (audit/
# installed_files.sh): each *-config's --version and --libs, each *.pc
# as pkg-config reads it (version, prefix, --libs) and any line of it
# naming the build tree, nothing in the legacy AppStream path, nothing
# of CMake's in usr/share/cmake (it belongs in usr/lib/cmake), nothing in
# a directory the FHS doesn't have (usr/etc, usr/doc, ...), and no
# copy of a file cygport installs itself into usr/share/doc/$PN.
#
# Whether each tarball cygport package made fits GitHub's 100 MiB file
# limit, which publish has to push it under (audit/package_sizes.sh).
#
# Whether each import library has code thunks for its functions: a DLL
# linked with LTO exports them all as DATA, and programs calling them fail
# at startup (audit/import_libraries.sh).
#
# And six cross-checks of the recipe against the build: whether LICENSE
# matches what the source itself says, whether every BUILD_REQUIRES
# package is actually used by the build, what the build looked for that
# a Cygwin package not in BUILD_REQUIRES has, whether README's runtime
# requirements came out at all, whether each installed CMake package
# config's dependencies are in its subpackage's requires, and what the
# build downloaded for itself (FetchContent, ExternalProject,
# git/meson/cargo/go/pip/wget/curl in the logs) instead of taking it
# from SRC_URI. The Recipe section only checks that LICENSE is set and
# that each BUILD_REQUIRES package is installed -- a recipe carried over
# from an old version keeps both long after upstream has relicensed or
# dropped a dependency.
#
# LICENSE is compared against the SPDX-License-Identifier headers across
# $S, REUSE's LICENSES/*.txt, and the license texts in $S (and
# LICENSE_URI), told apart by their own wording. A license text can't say
# -only from -or-later, so those are only compared against the headers.
# An "or later" notice in a compiled source's header ("License: GPL
# version 2 or later", the GNU "any later version" paragraph) counts as
# what the source says, for that version and newer ones; and a LICENSE
# "-or-later" covers a license text of a newer version beside it
# (GPL-2.0-or-later with a GPL-3.0 COPYING).
# LICENSE describes what the binary packages ship, and only that: a
# license counts, both ways, when a shipped file carries it -- one
# installed into $D, or a source file the build compiled (cygport copies
# those into $D/usr/src/debug/$PF for the debuginfo package). Files of a
# backend the build leaves out don't count. The texts at
# the top of $S are the project's own and always count, except for a
# section that names its own files on a "Files:" line (e.g. an MIT
# one for a docs script): that counts when one of those files ships. A text
# further down (vendor/libbacktrace/LICENSE) counts when a compiled
# source sits below it, as does one in a <name>-src directory CMake's
# FetchContent cloned into $B,
# and a REUSE text when a shipped header names it, or a whole license
# text in a compiled source's header comment with no SPDX line (unless
# it sits in an #if branch the build's config.h leaves out). A header a
# compiled source #includes but debuginfo doesn't list (only tables or
# macros, no code lines) is read too, only to support what LICENSE says.
# With no binaries
# in $D, $D is all that ships; with binaries but no $D/usr/src/debug --
# no debuginfo -- what was compiled is unknown, and all of $S counts.
#
# For BUILD_REQUIRES, each package's installed file list
# (/etc/setup/<pkg>.lst.gz, plus the /usr/bin alternatives links to its
# files, and for a meta package that ships only docs its requires' lists)
# is matched against evidence of use, strongest
# first: a binary in $D (or, for test-only dependencies, in the build
# trees: $B and meson's ${S}/_build.${CHOST}) importing
# one of its DLLs; one of its files showing up in the compiler's own
# dependency output (.d/.deps files, `ninja -t deps`); one of its
# commands, .pc/m4/cmake names or -l flags appearing in the build logs;
# one of its commands named in the strings of a binary in $D or $B (one
# run through system() that no log shows, like `dot`); once
# cygport check ran, one of its commands that a test script checks for,
# spawns or names by path (`type telnet`, expect's `spawn telnet`,
# `[ -x /usr/bin/pgrep ]`, `command -v nc`) or whose Python module it
# imports (`import numpy as np`). The last three are weak --
# configure's "checking for foo... no" mentions a tool it then doesn't
# use, a command name can be just a word in a string, and a test that
# checks for a command may skip itself without it -- but a package with
# none of them is most likely left over. Building fine without a package still doesn't
# prove it unused (configure may silently drop a feature), so this only
# warns; a human (or yacp-port-package) confirms by rebuilding without it
# and comparing the package contents.
#
# For the runtime requirements, generate_readme.sh writes what `cygport dep`
# prints, and `cygport dep` prints nothing -- exit status 0 -- once one
# `which` in it fails under cygport's `set -e`. The one known to fail is
# for an import library whose DLL isn't in $D/usr/bin, $DEPS_PATH or
# /usr/bin: a package installed its dlopen()ed plugins' .dll.a next to them
# in usr/share/<pkg>/plugins. Such an
# import library is of no use anyway (nothing links against a plugin),
# so it's flagged on its own, besides an empty list in $C/README for a
# package that ships binaries.
#
# Meant to run after generate_readme.sh whether or not the build got that far
# (if: always()), while $S/$B/$D, the logs and $C/README are still on
# disk: each section looks only at what's there. The Recipe section
# always runs, the Check section when --check-outcome is success or
# failure (steps.check.outcome), the rest when --package-outcome is
# success (cygport package's
# steps.<id>.outcome) -- an install that failed halfway leaves a $D
# that says nothing. Never fails the build: every finding is a warning.
#
# Usage:
#   audit_recipe.sh --dir yacp/googletest --file googletest-1.18.0-1bl1.cygport \
#     [--check-outcome success|failure|skipped|] [--package-outcome success|...] \
#
# Output: prints the report to stdout; if GITHUB_OUTPUT is set, also
# writes it to a temp file and appends `report_file=<path>` there, plus
# `oks_file=<path>` and `oks_count=<n>` for what it found fine,
# `warnings=<n>` when there was at least one warning,
# `candidates=<pkg> ...` when the build missed a dependency Cygwin or
# dist.yacp.dev has,
# `downloads=<name> ...` when it downloaded something itself,
# `check=failed|empty|passed|unknown` when check ran, with
# `check_empty_reason=<reason>` for empty, `check_skipped=<n>` when it
# skipped tests, `check_tests=<runner n/m passed>` when the runner printed
# totals, `check_upstream_tests=<evidence>` when a check that ran no tests
# has an upstream suite in $S, and `open=true` when any of these (or an undefined
# macro) is worth opening the report for.

set -uo pipefail # NOT -e: greps finding nothing are the common case here

# CI's Cygwin bash (5.2.21) hangs on a here-string just over 64 KiB, as a
# check log's body can be; in bash 5.0 mode it goes through a temp file.
# Exported for the child bash the Check section runs in.
export BASH_COMPAT=50

dir=""
cygport_file=""
check_outcome=""
package_outcome=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --file) cygport_file="$2"; shift 2 ;;
    --check-outcome) check_outcome="$2"; shift 2 ;;
    --package-outcome) package_outcome="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$dir" ]] || { echo "--dir is required" >&2; exit 1; }
[[ -n "$cygport_file" ]] || { echo "--file is required" >&2; exit 1; }

# spdx_ids, license_base, identify_license_text -- shared with
# yacp-port-package's preflight_bump.sh.
source "$(dirname "$0")/license_text.sh"
source "$(dirname "$0")/cygwin_path.sh"
source "$(dirname "$0")/audit/undefined_macros.sh"
source "$(dirname "$0")/audit/check.sh"
source "$(dirname "$0")/audit/active_source.sh"
source "$(dirname "$0")/audit/recipe_vars.sh"
source "$(dirname "$0")/audit/installed_files.sh"
source "$(dirname "$0")/audit/package_sizes.sh"
source "$(dirname "$0")/audit/import_libraries.sh"

cd "$dir"
[[ -f "$cygport_file" ]] || { echo "No such file: $dir/$cygport_file" >&2; exit 1; }

# `cygport <file> vars <NAME>` prints a `NAME=...` declaration for each.
vars_decl="$(cygport "$cygport_file" vars PN PV PVR CATEGORY S B D C logdir checklog workdir BUILD_REQUIRES DEPS_PATH HOMEPAGE LICENSE LICENSE_URI PKG_IGNORE 2>/dev/null)"
if [[ -z "$vars_decl" ]]; then
  echo "audit_recipe.sh: 'cygport $cygport_file vars ...' returned nothing -- nothing to audit" >&2
  exit 0
fi
PN="" PV="" PVR="" CATEGORY="" S="" B="" D="" C="" logdir="" checklog="" workdir="" BUILD_REQUIRES="" DEPS_PATH="" HOMEPAGE="" LICENSE="" LICENSE_URI="" PKG_IGNORE=""
eval "$vars_decl"

# Where the build ran: $B, and for meson ${S}/_build.${CHOST}, which isn't
# under $B -- its .ninja_deps and meson-log.txt are only there (without
# them, a header the compiler read goes unseen).
build_trees=()
[[ -n "$B" && -d "$B" ]] && build_trees+=("$B")
if [[ -n "$S" ]]; then
  for f in "$S"/_build.*; do
    [[ -d "$f" ]] && build_trees+=("$f")
  done
fi
unset f

# The PATH cygport itself runs with, which is where cygport dep looks for
# a DLL: .cygportrc's, with what /etc/profile.d adds for installed packages
# (lapack's /usr/lib/lapack; see configure_cygport.sh). This script is a
# non-login shell, so its own PATH doesn't have those. In a subshell, so
# this script keeps its own PATH; if cygport prints nothing, it's that one.
cygport_path="$(eval "$(cygport "$cygport_file" vars PATH 2>/dev/null)"; printf '%s' "$PATH")"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# A check log too large to read in time (see cut_log_lines in
# audit/check.sh): the sections read a bounded copy instead -- its first and
# last 16 MB, lines cut at AUDIT_LOG_LINE_BYTES. Through checklog_read, not
# by reassigning checklog: `cygport vars` declares that one readonly, and the
# assignment failed while the sections went on reading the real log.
checklog_read="$checklog"
checklog_note=""
if [[ -f "$checklog" ]]; then
  checklog_size="$(wc -c < "$checklog" 2>/dev/null | tr -d ' ')"
  if (( ${checklog_size:-0} > ${CHECK_LOG_LIMIT_BYTES:-33554432} )); then
    cut_log_lines "$checklog" > "$tmp/check.log"
    checklog_note="the check log is $((checklog_size / 1048576)) MB: this section reads its first and last $((${CHECK_LOG_LIMIT_BYTES:-33554432} / 2097152)) MB, lines cut at ${AUDIT_LOG_LINE_BYTES:-4096} bytes"
    checklog_read="$tmp/check.log"
  fi
  unset checklog_size
fi

report=()
warnings=0
say() { report+=("$*"); }
warn() { report+=("WARNING: $*"); warnings=$((warnings + 1)); }
# What a section checked and found fine, for a human to look over for a
# false negative. Kept out of report (so out of the PR body and the
# sections a reader greps for), printed last, folded, and handed to the
# run summary's own folded block as oks_file.
oks=()
ok() { oks+=("ok: $*"); }
print_oks() {
  (( ${#oks[@]} > 0 )) || return 0
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::group::Checked, nothing to report (${#oks[@]})"
  else
    echo "-- checked, nothing to report (${#oks[@]}) --"
  fi
  printf '%s\n' "${oks[@]}"
  [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::endgroup::"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    local oks_file
    oks_file="$(mktemp)"
    printf '%s\n' "${oks[@]}" > "$oks_file"
    echo "oks_file=$oks_file" >> "$GITHUB_OUTPUT"
    echo "oks_count=${#oks[@]}" >> "$GITHUB_OUTPUT"
  fi
  return 0
}

# A top-level license text made of sections, each saying which files it
# covers with a "Files:" line (Debian copyright style), e.g.
# Apache-2.0 for the project, then MIT for a docs script and the
# Unlicense for a stylesheet directory. A section counts when one of its files
# ships -- compiled, or installed into $D under the same name -- and,
# like the rest, when what ships is unknown. The text before the first
# "Files:" line is the project's own and always counts. Sections are
# split at "Files:" lines and at lines of ---------- or ==========.
# Called from audit_license, whose locals it fills in.
audit_license_sections() {
  local f="$1" rel="$2" sec scope ids id pat m hit
  rm -rf "$tmp/sections"
  mkdir "$tmp/sections"
  awk -v dir="$tmp/sections" '
    BEGIN { n = 0 }
    function next_section() { n++; content = 0 }
    /^(----------|==========)/ { next_section(); files = 0; next }
    /^Files:[[:space:]]/ {
      if (content) next_section()
      sub(/^Files:[[:space:]]*/, "")
      print > (dir "/" n ".files"); files = 1; next
    }
    files && /^[[:space:]]+[^[:space:]]/ { print > (dir "/" n ".files"); next }
    { files = 0; print > (dir "/" n); if ($0 ~ /[^[:space:]]/) content = 1 }
  ' "$f"

  for sec in $(find "$tmp/sections" -type f ! -name '*.files' -print | sed 's#.*/##' | sort -n); do
    sec="$tmp/sections/$sec"
    ids="$(identify_license_text "$sec" | sort -u | tr '\n' ' ')"
    ids="${ids% }"
    [[ -n "$ids" ]] || continue
    if [[ -f "$sec.files" ]]; then
      scope="$(tr -s '[:space:]' ' ' < "$sec.files")"
      scope="${scope# }"
      scope="${scope% }"
      if [[ -n "$shipped_known" ]]; then
        hit=""
        for pat in $scope; do
          while IFS= read -r m; do
            if grep -qxF "$m" "$tmp/compiled" || grep -qxF "${m##*/}" "$tmp/installed_names"; then
              hit="$m"
              break 2
            fi
          done < <(cd "$S" && compgen -G "$pat" | while IFS= read -r m; do
                     if [[ -d "$m" ]]; then find "$m" -type f; else printf '%s\n' "$m"; fi
                   done)
        done
        if [[ -z "$hit" ]]; then
          say "License text $rel (Files: $scope): $ids -- none of these files ships, LICENSE needn't include it"
          continue
        fi
        say "License text $rel (Files: $scope): $ids (shipped: e.g. $hit)"
      else
        say "License text $rel (Files: $scope): $ids"
      fi
    else
      say "License text $rel: $ids"
    fi
    for id in $ids; do
      text_ids["$(license_base "$id")"]="$rel"
      text_names["$(license_base "$id")"]="$id"
      found_base["$(license_base "$id")"]=1
    done
  done
}

# The headers the compiled sources #include "..." (directly or through one
# another) that $tmp/compiled doesn't list, as paths into $S or $B, one per
# line. cygport lists a debuginfo source by the line numbers of the code in
# it, so a header holding only tables or macros isn't there, though it was
# compiled in. An include is looked up beside its includer, then at the top
# of $S. #if isn't evaluated: what this finds may only support LICENSE.
# One awk per level of inclusion, since forks are slow on Cygwin.
included_headers() {
  local -A seen=()
  local -a level=() next=()
  local rel f inc cand
  while IFS= read -r rel; do
    if [[ -f "$S/$rel" ]]; then f="$S/$rel"; else f="$B/$rel"; fi
    seen["$f"]=1
    level+=("$f")
  done < "$tmp/compiled"
  while (( ${#level[@]} )); do
    next=()
    while IFS=$'\t' read -r f inc; do
      for cand in "${f%/*}/$inc" "$S/$inc"; do
        [[ -f "$cand" ]] || continue
        # a/b/../c.h -> a/c.h, so that each file is read once.
        while [[ "$cand" =~ ^(.*)/([^/]+)/\.\./(.*)$ && "${BASH_REMATCH[2]}" != .. ]]; do
          cand="${BASH_REMATCH[1]}/${BASH_REMATCH[3]}"
        done
        cand="${cand//\/.\//\/}"
        if [[ -z "${seen[$cand]:-}" ]]; then
          seen["$cand"]=1
          next+=("$cand")
          printf '%s\n' "$cand"
        fi
        break
      done
    done < <(printf '%s\0' "${level[@]}" | LC_ALL=C xargs -0 -r awk '
               /^[ \t]*#[ \t]*include[ \t]*"/ {
                 sub(/^[^"]*"/, ""); sub(/".*/, ""); print FILENAME "\t" $0
               }' 2>/dev/null)
    level=("${next[@]}")
  done
}

audit_license() {
  say ""
  say "== LICENSE =="
  if [[ -z "$LICENSE" ]]; then
    say "LICENSE isn't set in the recipe (see yacp-port-package's \"Missing LICENSE\")"
    return
  fi
  say "Recipe: LICENSE=\"$LICENSE\" LICENSE_URI=\"$LICENSE_URI\""

  declare -A recipe=() recipe_base=()
  local id
  while IFS=$'\t' read -r _ id; do
    recipe["${id,,}"]="$id"
    recipe_base["$(license_base "$id")"]=1
  done < <(printf 'recipe\t%s\n' "$LICENSE" | spdx_ids)

  # "<file>\t<id>" for every SPDX header, then files per id.
  grep -rIoE --null --exclude-dir=.git --exclude-dir=CYGWIN-PATCHES \
    'SPDX-License-Identifier:[[:space:]]*[A-Za-z0-9.+() -]+' "$S" 2>/dev/null \
    | tr '\0' '\t' \
    | sed -E 's/\tSPDX-License-Identifier:[[:space:]]*/\t/' \
    | spdx_ids | sort -u > "$tmp/header_files"
  cut -f2 "$tmp/header_files" | sort | uniq -c | sort -rn > "$tmp/headers"

  # The same for the files the packages ship (see the top of this file),
  # and the compiled sources among them, as paths relative to $S -- or
  # to $B, for sources fetched into the build tree (cygport maps both to
  # /usr/src/debug/$PF).
  declare -A shipped=()
  local shipped_known=""
  : > "$tmp/compiled"
  if [[ -d "$D/usr/src/debug" ]]; then
    shipped_known=1
    find "$D/usr/src/debug" -mindepth 2 -type f 2>/dev/null | while IFS= read -r f; do
      f="${f#"$D"/usr/src/debug/*/}"
      [[ -f "$S/$f" || -f "$B/$f" ]] && printf '%s\n' "$f"
    done | sort -u > "$tmp/compiled"
  elif [[ -z "$(find "$D" -path "$D/usr/lib/debug" -prune -o -type f \
         \( -iname '*.dll' -o -iname '*.exe' -o -iname '*.so' -o -iname '*.a' \) -print 2>/dev/null | head -1)" ]]; then
    shipped_known=1
  fi
  if [[ -n "$shipped_known" ]]; then
    while read -r count id; do
      shipped["$id"]="$count"
    done < <(find "$D" -path "$D/usr/lib/debug" -prune -o -type f -print0 2>/dev/null \
      | xargs -0 -r grep -HIoE --null 'SPDX-License-Identifier:[[:space:]]*[A-Za-z0-9.+() -]+' 2>/dev/null \
      | tr '\0' '\t' \
      | sed -E 's/\tSPDX-License-Identifier:[[:space:]]*/\t/' \
      | spdx_ids | sort -u | cut -f2 | sort | uniq -c)
  fi

  # A license only a shipped file outside $S carries (a generated
  # header installed into $D) is checked like the rest.
  for id in "${!shipped[@]}"; do
    cut -f2 "$tmp/header_files" | grep -qxF "$id" || printf '%s %s\n' "${shipped[$id]}" "$id" >> "$tmp/headers"
  done

  # What the packages are found to carry: the shipped headers' licenses
  # and the license texts that count. LICENSE is checked against these
  # both ways. Without shipped_known, every header in $S counts.
  declare -A found_base=() shipped_base=() found_orlater=()
  local count
  for id in "${!shipped[@]}"; do
    shipped_base["$(license_base "$id")"]=1
  done
  if [[ -s "$tmp/headers" ]]; then
    say "SPDX-License-Identifier headers in the source:"
    while read -r count id; do
      if [[ -n "$shipped_known" ]]; then
        say "  $id: $count file(s), ${shipped[$id]:-none} of them shipped"
        [[ -n "${shipped[$id]:-}" ]] && found_base["$(license_base "$id")"]=1
      else
        say "  $id: $count file(s)"
        found_base["$(license_base "$id")"]=1
      fi
    done < "$tmp/headers"
  else
    say "No SPDX-License-Identifier headers in the source"
  fi

  # License texts: REUSE's LICENSES/<id>.txt are named after their id;
  # the rest are told apart by their wording.
  local texts=() f
  shopt -s nullglob nocaseglob
  for f in "$S"/COPYING* "$S"/LICENSE* "$S"/LICENCE* "$S"/COPYRIGHT* "$S"/UNLICENSE*; do
    [[ -f "$f" ]] && texts+=("$f")
  done
  shopt -u nocaseglob
  # Texts named after their license (LGPL_V2, ASF-2.0).
  while IFS= read -r -d '' f; do
    texts+=("$f")
  done < <(license_named_text_files "$S")
  if [[ -n "$LICENSE_URI"&& "$LICENSE_URI" != http*://* && -f "$S/$LICENSE_URI" ]]; then
    texts+=("$S/$LICENSE_URI")
  fi
  local reuse=("$S"/LICENSES/*.txt)
  shopt -u nullglob

  # Basenames of what $D installs, to tell whether a file a license text
  # section names (below) ships without being compiled: a header, a doc.
  find "$D" \( -path "$D/usr/lib/debug" -o -path "$D/usr/src/debug" \) -prune -o -type f -print 2>/dev/null \
    | sed 's#.*/##' | sort -u > "$tmp/installed_names"

  declare -A seen_text=() text_ids=() text_names=() header_base=()
  local ids rel base
  while read -r count id; do
    header_base["$(license_base "$id")"]=1
  done < "$tmp/headers"
  for f in "${texts[@]}"; do
    rel="${f#"$S"/}"
    [[ -n "${seen_text[$rel]:-}" ]] && continue
    seen_text["$rel"]=1
    if grep -qE '^Files:[[:space:]]' "$f"; then
      audit_license_sections "$f" "$rel"
      continue
    fi
    ids="$(identify_license_text "$f" | sort -u | tr '\n' ' ')"
    ids="${ids% }"
    # A text the packages don't install (e.g. upstream's
    # LICENSE-THIRD-PARTY, listing only what isn't built here) says nothing
    # about what they carry. LICENSE_URI is the license text cygport ships.
    if [[ -n "$shipped_known" && "$rel" != "$LICENSE_URI" && "$rel" != */* ]] \
         && ! grep -qxF -- "$rel" "$tmp/installed_names"; then
      say "License text $rel: ${ids:-(not recognized)} -- not installed by the packages, LICENSE needn't include it"
      continue
    fi
    say "License text $rel: ${ids:-(not recognized)}"
    for id in $ids; do
      # A text naming several licenses says which part is under which,
      # so one whose headers are all in unshipped files doesn't
      # count.
      base="$(license_base "$id")"
      if [[ "$ids" == *" "* && -n "$shipped_known" && -n "${header_base[$base]:-}" && -z "${shipped_base[$base]:-}" ]]; then
        say "  $id: its SPDX headers are all in files the packages don't ship -- not counted from this text"
        continue
      fi
      text_ids["$(license_base "$id")"]="$rel"
      text_names["$(license_base "$id")"]="$id"
      found_base["$(license_base "$id")"]=1
    done
  done

  # License texts further down, usually of vendored code: they count
  # when a compiled source sits below them. Unrecognized ones are left
  # out -- at that depth, LICENSE* also matches source files. The same
  # goes for code CMake's FetchContent cloned at configure time, into
  # <name>-src under $B.
  local dir covered
  while IFS= read -r -d '' f; do
    if [[ "$f" == "$S"/* ]]; then
      rel="${f#"$S"/}"
    else
      rel="${f#"$B"/}"
    fi
    [[ -n "${seen_text[$rel]:-}" ]] && continue
    seen_text["$rel"]=1
    ids="$(identify_license_text "$f" | sort -u | tr '\n' ' ')"
    ids="${ids% }"
    [[ -n "$ids" ]] || continue
    dir="${rel%/*}"
    if [[ ! -s "$tmp/compiled" ]]; then
      say "License text $rel: $ids (not checked: which of the source the packages carry is unknown)"
      continue
    fi
    covered="$(awk -v d="$dir/" 'index($0, d) == 1 { print; exit }' "$tmp/compiled")"
    if [[ -z "$covered" ]]; then
      say "License text $rel: $ids -- nothing below $dir/ is compiled into the packages, LICENSE needn't include it"
      continue
    fi
    say "License text $rel: $ids (compiled into the packages: e.g. $covered)"
    for id in $ids; do
      text_ids["$(license_base "$id")"]="$rel"
      text_names["$(license_base "$id")"]="$id"
      found_base["$(license_base "$id")"]=1
    done
  done < <(find "$S" -mindepth 2 \( -name .git -o -name CYGWIN-PATCHES -o -path "$S/LICENSES" \) -prune -o -type f \
             \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYRIGHT*' -o -iname 'UNLICENSE*' \) \
             -print0 2>/dev/null | sort -z
           [[ -n "$B" && "$B" != "$S" ]] \
             && find "$B" -name .git -prune -o -type f -path "$B/*-src/*" \
                  \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYRIGHT*' -o -iname 'UNLICENSE*' \) \
                  -print0 2>/dev/null | sort -z)

  # A license whose whole text is in a compiled source's header comment,
  # with no SPDX line or license file to go with it. Only the top of the file is
  # read; GNU notices ("either version 3 of the License") aren't the
  # license text and aren't recognized. grep picks the candidates first,
  # since a fork per compiled source is slow on Cygwin. Lines in an #if
  # branch the build's configuration leaves out don't count
  # (audit/active_source.sh).
  if [[ -s "$tmp/compiled" ]]; then
    local license_words='General Public License|GPL|Permission is hereby granted|Redistribution and use in source|Apache License|Mozilla Public License|Permission to use, copy, modify|provided .as-is.|Boost Software License|unencumbered software|Eclipse Public License|Artistic License|CC0 1\.0|PYTHON SOFTWARE FOUNDATION|CeCILL|under the (terms of the )?MIT [Ll]icen[cs]e|Permission is granted to anyone to use this software'
    declare -A header_text_count=() header_text_example=() notice_count=() notice_example=()
    declare -A name_notice_count=() name_notice_example=()
    while IFS= read -r -d '' f; do
      if [[ "$f" == "$S"/* ]]; then
        rel="${f#"$S"/}"
      else
        rel="${f#"$B"/}"
      fi
      active_source "$f" "$tmp/active_source"
      head -n 80 "$tmp/active_source" > "$tmp/header_text"
      for id in $(identify_license_text "$tmp/header_text" | sort -u); do
        header_text_count["$id"]=$((${header_text_count[$id]:-0} + 1))
        [[ -n "${header_text_example[$id]:-}" ]] || header_text_example["$id"]="$rel"
      done
      # The GNU paragraph sits below a longer preamble (mt19937.c's is at
      # line 78 and runs to 90), so it gets a wider window.
      head -n 120 "$tmp/active_source" > "$tmp/header_notice"
      for id in $(identify_license_notice "$tmp/header_notice" | sort -u); do
        notice_count["$id"]=$((${notice_count[$id]:-0} + 1))
        [[ -n "${notice_example[$id]:-}" ]] || notice_example["$id"]="$rel"
      done
      for id in $(identify_license_name_notice "$tmp/header_notice" | sort -u); do
        name_notice_count["$id"]=$((${name_notice_count[$id]:-0} + 1))
        [[ -n "${name_notice_example[$id]:-}" ]] || name_notice_example["$id"]="$rel"
      done
    done < <(while IFS= read -r rel; do
               if [[ -f "$S/$rel" ]]; then
                 printf '%s\0' "$S/$rel"
               else
                 printf '%s\0' "$B/$rel"
               fi
             done < "$tmp/compiled" \
             | xargs -0 -r grep -lIE --null -- "$license_words" 2>/dev/null)
    for id in "${!header_text_count[@]}"; do
      say "License text in compiled sources' headers: $id: ${header_text_count[$id]} file(s), e.g. ${header_text_example[$id]}"
      text_ids["$(license_base "$id")"]="the header of ${header_text_example[$id]}"
      text_names["$(license_base "$id")"]="$id"
      found_base["$(license_base "$id")"]=1
    done

    # The same, and SPDX lines, in the headers debuginfo leaves out. These
    # only count toward what LICENSE says: nothing says an #if didn't drop
    # the #include.
    declare -A included_count=() included_example=()
    local -a included=()
    mapfile -t included < <(included_headers)
    if (( ${#included[@]} )); then
      while IFS= read -r -d '' f; do
        rel="${f#"$S"/}"
        rel="${rel#"$B"/}"
        active_source "$f" "$tmp/active_source"
        head -n 80 "$tmp/active_source" > "$tmp/header_text"
        for id in $( { identify_license_text "$tmp/header_text"
                       awk -F '\t' -v f="$f" '$1 == f { print $2 }' "$tmp/header_files"
                     } | sort -u); do
          included_count["$id"]=$((${included_count[$id]:-0} + 1))
          [[ -n "${included_example[$id]:-}" ]] || included_example["$id"]="$rel"
        done
      done < <(printf '%s\0' "${included[@]}" \
               | xargs -0 -r grep -lIE --null -- "SPDX-License-Identifier|$license_words" 2>/dev/null)
    fi
    for id in "${!included_count[@]}"; do
      [[ -n "${recipe_base[$(license_base "$id")]:-}" ]] || continue
      say "License of headers the compiled sources include: $id: ${included_count[$id]} file(s), e.g. ${included_example[$id]}"
      found_base["$(license_base "$id")"]=1
    done
  fi

  # An "or later" notice in a compiled source's header names a license
  # LICENSE may carry, or one with a newer version (a GPL-2.0-or-later
  # header allows GPL-3.0-or-later). It doesn't ask for one, so it only
  # counts toward what LICENSE says.
  for id in "${!notice_count[@]}"; do
    say "License notice in compiled sources' headers: $id: ${notice_count[$id]} file(s), e.g. ${notice_example[$id]}"
    found_orlater["$(license_base "$id")"]=1
    found_base["$(license_base "$id")"]=1
  done
  # A one-line notice naming the license ("Licensed under the MIT
  # License") counts toward what LICENSE says the same way.
  for id in "${!name_notice_count[@]}"; do
    say "License notice in compiled sources' headers: $id: ${name_notice_count[$id]} file(s), e.g. ${name_notice_example[$id]}"
    found_base["$(license_base "$id")"]=1
  done

  for f in "${reuse[@]}"; do
    id="$(basename "$f" .txt)"
    if [[ -n "$shipped_known" && -z "${shipped_base[$(license_base "$id")]:-}" ]]; then
      if [[ -n "${recipe_base[$(license_base "$id")]:-}" ]]; then
        say "License text ${f#"$S"/} (no shipped file's header names it)"
      else
        say "License text ${f#"$S"/} -- no shipped file's header names it, LICENSE needn't include it"
      fi
      continue
    fi
    say "License text ${f#"$S"/}"
    text_ids["$(license_base "$id")"]="${f#"$S"/}"
    text_names["$(license_base "$id")"]="$id"
    found_base["$(license_base "$id")"]=1
  done

  # Something the source says that LICENSE doesn't.
  local base r example
  while read -r count id; do
    base="$(license_base "$id")"
    if [[ -n "$shipped_known" && -z "${shipped[$id]:-}" ]]; then
      if [[ -z "${recipe[${id,,}]:-}" ]]; then
        example="$(awk -F '\t' -v id="$id" '$2 == id { print $1; exit }' "$tmp/header_files")"
        say "The $id headers ($count file(s), e.g. ${example#"$S"/}) are all in files the packages don't ship -- LICENSE needn't include it"
      fi
      continue
    fi
    if [[ -z "${recipe_base[$base]:-}" ]]; then
      warn "the source has $id headers ($count file(s)) but LICENSE doesn't include it"
    elif [[ -z "${recipe[${id,,}]:-}" && "${id,,}" != "$base" ]]; then
      for r in "${recipe[@]}"; do
        [[ "$(license_base "$r")" == "$base" ]] && warn "the source has $id headers ($count file(s)) but LICENSE says $r"
      done
    fi
  done < "$tmp/headers"
  for base in "${!text_ids[@]}"; do
    [[ -n "${recipe_base[$base]:-}" ]] && continue
    # LGPL-3.0 is written as additional permissions on top of GPL-3.0, so
    # LGPL-3.0 projects ship the GPL-3.0 text too (COPYING next to
    # COPYING.LESSER).
    if [[ "$base" == gpl-3.0 && -n "${recipe_base[lgpl-3.0]:-}" ]]; then
      say "${text_ids[$base]} is the GPL-3.0 text that LGPL-3.0 builds on -- fine"
      continue
    fi
    # GPL-2.0-or-later offers GPL-3.0: its text beside it is fine.
    if license_or_later_covers "$base" "${recipe[@]}"; then
      say "${text_ids[$base]} is a ${text_names[$base]} license text that LICENSE's \"or later\" license covers -- fine"
      continue
    fi
    warn "${text_ids[$base]} is a ${text_names[$base]} license text but LICENSE doesn't include it"
  done

  # Something LICENSE says that the source doesn't.
  if [[ ${#found_base[@]} -eq 0 ]]; then
    say "Couldn't tell any license from the source -- check LICENSE by hand"
    return
  fi
  local where="in the source" rb
  [[ -n "$shipped_known" ]] && where="of what the packages ship"
  for r in "${recipe[@]}"; do
    # A LicenseRef names a license SPDX doesn't list (e.g. a
    # public-domain file), which no text here identifies.
    if [[ "$r" == LicenseRef-* ]]; then
      say "LICENSE has $r -- not an SPDX license, check it by hand"
      continue
    fi
    [[ -n "${found_base[$(license_base "$r")]:-}" ]] && continue
    # An "or later" notice allows a newer version too.
    rb="$(license_base "$r")"
    covered=""
    for id in "${!found_orlater[@]}"; do
      [[ "${id%-*}" == "${rb%-*}" ]] && license_version_le "${id##*-}" "${rb##*-}" && covered=1
    done
    [[ -n "$covered" ]] && continue
    warn "LICENSE has $r but no header or license text $where says so"
  done
}

# Each package's requires, from the setup.ini files in setup's package
# cache: "<name> <dep> <dep> ...", one line per setup.ini entry. Read
# once into $tmp/setup_requires; empty when there's no cache.
setup_requires_table() {
  if [[ ! -f "$tmp/setup_requires" ]]; then
    : > "$tmp/setup_requires"
    local cache ini
    cache="$(awk '/^last-cache/ { getline; sub(/^[[:space:]]+/, ""); print; exit }' /etc/setup/setup.rc 2>/dev/null)"
    if [[ -n "$cache" ]]; then
      cache="$(cygpath -u "$cache" 2>/dev/null)"
      while IFS= read -r -d '' ini; do
        case "$ini" in *.xz) xz -dc "$ini" ;; *) cat "$ini" ;; esac 2>/dev/null | awk '
          /^@ / { name = $2; first = 1; next }
          /^\[/ { first = 0 }
          first && /^(depends2|requires):/ {
            sub(/^[^:]*:[[:space:]]*/, ""); gsub(/,/, " ")
            # Version constraints, "foo (>= 1.0)".
            gsub(/\([^)]*\)/, "")
            print name, $0
          }' >> "$tmp/setup_requires"
      done < <(find "$cache" -maxdepth 4 \( -path '*/x86_64/setup.xz' -o -path '*/x86_64/setup.ini' \) -print0 2>/dev/null)
    fi
  fi
  cat "$tmp/setup_requires"
}

# The DLL an import library stands for. Some packages ship the DLL itself
# under the import library's name (a copy of cygfoo-0.dll as
# usr/lib/libfoo.dll.a: ld links against a DLL directly), which
# `dlltool -I` can't read, not being an archive; its export table names
# the DLL instead.
implib_dll() {
  local implib="$1"
  if [[ "$(head -c 2 "$implib" 2>/dev/null)" == MZ ]]; then
    objdump -p "$implib" 2>/dev/null \
      | sed -nE 's/^Name[[:space:]]+[0-9a-fA-F]+[[:space:]]+([^[:space:]]+\.dll)$/\1/Ip' | head -n 1
  else
    dlltool -I "$implib" 2>/dev/null
  fi
}

# cygport's autotools.cygclass copies gettext's config.rpath next to each
# configure.ac that mentions AM_GNU_GETTEXT, AM_ICONV or AC_GGZ_INTL, and
# fails without it. The copy shows in no log, binary or compiler dependency.
# $1 is the installed config.rpath, $2 the source tree; prints the first
# such configure script, relative to $2, or returns 1.
rpath_copied_for() {
  local copy dir f
  while IFS= read -r -d '' copy; do
    cmp -s "$1" "$copy" || continue
    dir="${copy%/*}"
    for f in "$dir/configure.ac" "$dir/configure.in"; do
      if grep -qsE 'AM_GNU_GETTEXT|AM_ICONV|AC_GGZ_INTL' "$f"; then
        echo "${f#"$2"/}"
        return 0
      fi
    done
  done < <(find "$2" -type f -name config.rpath -print0 2>/dev/null)
  return 1
}

audit_build_requires() {
  say ""
  say "== BUILD_REQUIRES =="
  if [[ -z "${BUILD_REQUIRES// /}" ]]; then
    say "BUILD_REQUIRES is empty"
    return
  fi

  # DLLs that the binaries import, from $D and (tests, helper tools
  # built and run during the build) $B, and the strings in them, for
  # commands they run through system()/exec without the build logging it.
  local tree dirs
  for tree in D B; do
    if [[ "$tree" == D ]]; then
      dirs=()
      [[ -d "$D" ]] && dirs=("$D")
    else
      dirs=("${build_trees[@]}")
    fi
    if (( ${#dirs[@]} > 0 )); then
      find "${dirs[@]}" -type f \( -iname '*.dll' -o -iname '*.exe' -o -iname '*.so' \) -print0 2>/dev/null \
        | xargs -0 -r objdump -p 2>/dev/null \
        | sed -n 's/^[[:space:]]*DLL Name: //p' | tr '[:upper:]' '[:lower:]' | sort -u > "$tmp/imports.$tree"
      find "${dirs[@]}" -type f \( -iname '*.dll' -o -iname '*.exe' -o -iname '*.so' \) -print0 2>/dev/null \
        | xargs -0 -r strings -a 2>/dev/null | sort -u > "$tmp/strings.$tree"
    else
      : > "$tmp/imports.$tree"
      : > "$tmp/strings.$tree"
    fi
  done

  # Files outside the build tree that the compiler read, from its own
  # dependency output, with /x/../ collapsed.
  {
    if (( ${#build_trees[@]} > 0 )); then
      find "${build_trees[@]}" -type f \( -name '*.d' -o -path '*/.deps/*' -o -name '*.Po' -o -name '*.Plo' \
        -o -name compiler_depend.make -o -name depend.make \) -print0 2>/dev/null \
        | xargs -0 -r grep -ohE '/usr/[^[:space:]:\\]+' 2>/dev/null
      if command -v ninja >/dev/null; then
        find "${build_trees[@]}" -name .ninja_deps -print0 2>/dev/null | while IFS= read -r -d '' f; do
          ninja -C "$(dirname "$f")" -t deps 2>/dev/null | grep -oE '/usr/[^[:space:]]+'
        done
      fi
    fi
  } | sed -E ':a; s#/[^/]+/\.\./#/#; ta' | sort -u > "$tmp/deps"

  # Logs to look for names in: cygport's own, the build systems' own,
  # and aclocal.m4 (autoreconf copies the m4 files it uses into it).
  local corpus=() f
  shopt -s nullglob
  corpus+=("$logdir"/*.log "$S"/aclocal.m4)
  shopt -u nullglob
  if (( ${#build_trees[@]} > 0 )); then
    while IFS= read -r -d '' f; do
      corpus+=("$f")
    done < <(find "${build_trees[@]}" -maxdepth 4 -type f \( -name config.log -o -name meson-log.txt -o -name CMakeCache.txt \
      -o -name CMakeConfigureLog.yaml -o -name CMakeOutput.log -o -name aclocal.m4 \) -print0 2>/dev/null)
  fi

  # Test scripts, when cygport check ran: a test suite often drives a
  # command it checks for and spawns itself, which neither a log nor a
  # binary names (`type telnet`, then expect's `spawn telnet ...`).
  # Besides the usual test directories,
  # a *.test anywhere is one.
  local scripts=()
  shopt -s nullglob
  local checklogs=("$logdir"/*-check.log)
  shopt -u nullglob
  if (( ${#checklogs[@]} > 0 )); then
    while IFS= read -r -d '' f; do
      scripts+=("$f")
    done < <(find "$S" ${B:+"$B"} -type f -size -1024k \
      \( -regex '.*/\(t\|tests?\|testsuite\|checks?\)/.*' -o -name '*.test' \) -print0 2>/dev/null)
  fi

  # The recipe's own src_test: it runs a command the tests need (a Tcl
  # test suite's tclsh) from the recipe, not from a script in the source,
  # so no test script, log or binary names it.
  local src_test_body="$tmp/src_test.sh"
  : > "$src_test_body"
  if (( ${#checklogs[@]} > 0 )); then
    awk '/^src_test\(\)/ {f=1} f {print} f && /^}/ {exit}' "$cygport_file" > "$src_test_body"
  fi

  # Commands an alternatives link puts in /usr/bin, which no file list
  # has: python312's postinstall makes /usr/bin/python3 ->
  # /etc/alternatives/python3 -> /usr/bin/python3.12. "<target>\t<link>",
  # .exe dropped, for the target selected now.
  local link target
  : > "$tmp/alternatives"
  while IFS= read -r link; do
    target="$(readlink "$(readlink "$link")" 2>/dev/null)" || continue
    printf '%s\t%s\n' "${target%.exe}" "${link%.exe}" >> "$tmp/alternatives"
  done < <(find /usr/bin -maxdepth 1 -lname '/etc/alternatives/*' 2>/dev/null)

  # Every package's requires, for what a BUILD_REQUIRES package pulls in.
  local -A requires_of=()
  local name rest
  while read -r name rest; do
    requires_of["$name"]+=" $rest"
  done < <(setup_requires_table)

  # The files of an installed package, into $2; 1 when it has no file list.
  pkg_files() {
    local p="$1" out="$2" dep
    [[ -f "/etc/setup/$p.lst.gz" ]] || return 1
    gzip -dc "/etc/setup/$p.lst.gz" | grep -v '/$' | sed 's#^#/#' > "$out"
    # A meta package that ships only its docs (python3: a man page, with
    # python312 required) is used when what it requires is: its requires'
    # files count as its own.
    if ! grep -qvE '^/usr/share/(doc|man)/' "$out"; then
      for dep in ${requires_of[$p]:-}; do
        [[ -f "/etc/setup/$dep.lst.gz" ]] || continue
        gzip -dc "/etc/setup/$dep.lst.gz" | grep -v '/$' | sed 's#^#/#' >> "$out"
      done
    fi
    # The alternatives links to its files.
    sed 's/\.exe$//' "$out" \
      | awk -F'\t' 'NR == FNR { f[$0] = 1; next } $1 in f { print $2 }' - "$tmp/alternatives" > "$out.alt"
    cat "$out.alt" >> "$out"
    sort -u -o "$out" "$out"
  }

  # The packages the given ones require, themselves included, transitively.
  requires_closure() {
    local -A seen=()
    local queue=("$@") p q
    while [[ ${#queue[@]} -gt 0 ]]; do
      p="${queue[0]}"
      queue=("${queue[@]:1}")
      [[ -n "${seen[$p]:-}" ]] && continue
      seen["$p"]=1
      echo "$p"
      for q in ${requires_of[$p]:-}; do
        [[ -n "${seen[$q]:-}" ]] || queue+=("$q")
      done
    done
  }

  # How the build used the package whose files are in $tmp/files:
  # "used -- <why>" or "probably used -- <why>" on stdout, or 1 when
  # nothing shows it. Run in a command substitution.
  pkg_usage() {
    local tree dll implib hit

    # In a file, not a process substitution: break 2 would leave that
    # running past the script's exit, reading $tmp after the trap removed it.
    {
      grep -E '^/usr/lib/[^/]+\.dll\.a$' "$tmp/files" | while IFS= read -r implib; do
        implib_dll "$implib"
      done
      # A runtime package ships the DLL with no import library (libpq5).
      sed -nE 's#^/usr/bin/([^/]+\.dll)$#\1#Ip' "$tmp/files"
    } > "$tmp/dlls"

    hit=""
    for tree in D B; do
      while IFS= read -r dll; do
        if grep -qxF "${dll,,}" "$tmp/imports.$tree"; then
          hit="$dll"
          break 2
        fi
      done < "$tmp/dlls"
    done
    if [[ -n "$hit" ]]; then
      if [[ "$tree" == D ]]; then
        echo "used -- the package's binaries import $hit"
      else
        echo "used -- binaries in the build tree (tests?) import $hit, the package's own don't"
      fi
      return 0
    fi

    hit="$(comm -12 "$tmp/files" "$tmp/deps")"
    if [[ -n "$hit" ]]; then
      echo "used -- the build reads $(head -1 <<< "$hit")$( (( $(wc -l <<< "$hit") > 1 )) && echo " and $(( $(wc -l <<< "$hit") - 1 )) more file(s)")"
      return 0
    fi

    if grep -qxF /usr/share/gettext/config.rpath "$tmp/files" \
        && hit="$(rpath_copied_for /usr/share/gettext/config.rpath "$S")"; then
      echo "used -- cygport copied its config.rpath for $hit"
      return 0
    fi

    # One of its files named by its full path in a build log: data a tool
    # reads, which no compiler dependency output lists (a DocBook
    # stylesheet passed to xsltproc). -w keeps /usr/bin/foo from matching
    # /usr/bin/foobar, and a path under another prefix from matching.
    hit=""
    if (( ${#corpus[@]} > 0 )); then
      hit="$(grep -ohFw -f "$tmp/files" "${corpus[@]}" 2>/dev/null | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')"
    fi
    if [[ -n "$hit" ]]; then
      echo "used -- the build logs name its file $hit"
      return 0
    fi

    # Names the package's files go by in a build log; 3+ characters, so
    # a short name doesn't match everything.
    sed -nE \
      -e 's#^/usr/bin/([^/]+)$#\1#p' \
      -e 's#^/usr/(lib|share)/pkgconfig/([^/]+)\.pc$#\2#p' \
      -e 's#^/usr/share/aclocal/([^/]+)\.m4$#\1#p' \
      -e 's#^/usr/lib/cmake/([^/]+)/.*#\1#p' \
      -e 's#^/usr/lib/python3[^/]*/site-packages/([^/.]+)(/|\.py$).*#\1#p' \
      -e 's#^/usr/lib/lib([^/]+)\.(dll\.)?a$#-l\1#p' \
      "$tmp/files" | sed 's/\.exe$//' | awk 'length >= 3' | sort -u > "$tmp/names"
    hit=""
    if [[ -s "$tmp/names" && ${#corpus[@]} -gt 0 ]]; then
      hit="$(grep -ohFw -f "$tmp/names" "${corpus[@]}" 2>/dev/null | sort | uniq -c | sort -rn | head -3 | awk '{print $2}' | tr '\n' ' ')"
    fi
    if [[ -n "$hit" ]]; then
      echo "probably used -- the build logs mention ${hit% } (weak: a configure check that came out \"no\" counts too)"
      return 0
    fi

    # Its commands named in a binary's strings: run at runtime or by a
    # test (a system("dot ..."), which no log shows).
    sed -nE 's#^/usr/bin/([^/]+)$#\1#p' "$tmp/files" | grep -viE '\.dll$' | sed 's/\.exe$//' \
      | sort -u > "$tmp/tools"
    awk 'length >= 3' "$tmp/tools" > "$tmp/commands"
    hit=""
    if [[ -s "$tmp/commands" ]]; then
      for tree in D B; do
        hit="$(grep -ohFw -f "$tmp/commands" "$tmp/strings.$tree" 2>/dev/null | sort | uniq -c | sort -rn | head -3 | awk '{print $2}' | tr '\n' ' ')"
        [[ -n "$hit" ]] && break
      done
    fi
    if [[ -n "$hit" ]]; then
      if [[ "$tree" == D ]]; then
        echo "probably used -- the package's binaries name its command(s) ${hit% } (weak: run at runtime, or just a word in a string)"
      else
        echo "probably used -- binaries in the build tree (tests?) name its command(s) ${hit% } (weak: just a word in a string counts too)"
      fi
      return 0
    fi

    # Its commands checked for or spawned by a test script, or named by
    # their path (`[ -x /usr/bin/pgrep ]`), or the interpreter of one, by
    # path or through env (`#!/usr/bin/env ruby`). What has
    # to precede the name keeps a short one from matching any word, so this
    # takes the 1- and 2-letter commands too (netcat's nc).
    hit=""
    if [[ -s "$tmp/tools" && ${#scripts[@]} -gt 0 ]]; then
      local cmd_re
      cmd_re="$(sed 's/[][\.*^$+?(){}|]/\\&/g' "$tmp/tools" | paste -sd '|' -)"
      hit="$(grep -ohIE "(^|[^[:alnum:]_-])((spawn|command[[:space:]]+-v|which|type([[:space:]]+-[pP])?|hash|env)[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*|(/usr)?/bin/)($cmd_re)([^[:alnum:]_.-]|$)" \
          "${scripts[@]}" 2>/dev/null \
        | sed -E 's/^[^[:alnum:]_-]//; s/[^[:alnum:]_.-]$//; s#.*[[:space:]/]##' \
        | sort | uniq -c | sort -rn | head -3 | awk '{print $2}' | tr '\n' ' ')"
    fi
    if [[ -n "$hit" ]]; then
      echo "probably used -- the test scripts check for, spawn, run or name ${hit% } (weak: a test that skips itself without it counts too)"
      return 0
    fi

    # Its Python modules imported by a test script (`import numpy as np`,
    # `from numpy.fft import fft`): a test-only module, which no log,
    # binary or command names.
    hit=""
    if [[ ${#scripts[@]} -gt 0 ]]; then
      sed -nE 's#^/usr/lib/python3[^/]*/site-packages/([[:alpha:]_][[:alnum:]_]*)(/|\.py$).*#\1#p' "$tmp/files" \
        | grep -v '^__' | sort -u > "$tmp/pymods"
      if [[ -s "$tmp/pymods" ]]; then
        local mod_re
        mod_re="$(paste -sd '|' "$tmp/pymods")"
        hit="$(grep -ohIE "^[[:space:]]*(import|from)[[:space:]]+($mod_re)([[:space:].,;]|$)" \
            "${scripts[@]}" 2>/dev/null \
          | sed -E 's/^[[:space:]]*(import|from)[[:space:]]+//; s/[[:space:].,;]$//' \
          | sort | uniq -c | sort -rn | head -3 | awk '{print $2}' | tr '\n' ' ')"
      fi
    fi
    if [[ -n "$hit" ]]; then
      echo "probably used -- the test scripts import its Python module(s) ${hit% } (weak: a test that isn't run counts too)"
      return 0
    fi

    # Its commands run by the recipe's src_test: at the start of a command
    # (after `;`, `&&`, `|`, variable assignments, or cygport's
    # `verbose`), e.g. `FOO_BIN_DIR=... tclsh tests/test_helper.tcl`.
    hit=""
    if [[ -s "$tmp/tools" && -s "$src_test_body" ]]; then
      local cmd_re
      cmd_re="$(sed 's/[][\.*^$+?(){}|]/\\&/g' "$tmp/tools" | paste -sd '|' -)"
      hit="$(grep -ohE "(^|[;&|(])[[:space:]]*([[:alpha:]_][[:alnum:]_]*=[^[:space:]]*[[:space:]]+)*(verbose[[:space:]]+)?($cmd_re)([[:space:];&|)]|$)" \
          "$src_test_body" 2>/dev/null \
        | sed -E 's/^[;&|(]//; s/^[[:space:]]+//; s/^([[:alpha:]_][[:alnum:]_]*=[^[:space:]]*[[:space:]]+)*//; s/^verbose[[:space:]]+//; s/[[:space:];&|)]+$//' \
        | sort | uniq -c | sort -rn | head -3 | awk '{print $2}' | tr '\n' ' ')"
    fi
    if [[ -n "$hit" ]]; then
      echo "used -- the recipe's src_test runs ${hit% }"
      return 0
    fi
    return 1
  }

  # What is installed whatever this package does: what cygport pulls in,
  # and what BUILD_REQUIRES names itself.
  local pkg other dep msg via via_msg
  local -A pulled=()
  while read -r other; do
    pulled["$other"]=1
  done < <(requires_closure cygport)
  for other in $BUILD_REQUIRES; do
    pulled["$other"]=1
  done

  for pkg in $BUILD_REQUIRES; do
    if ! pkg_files "$pkg" "$tmp/files"; then
      say "$pkg: no file list at /etc/setup/$pkg.lst.gz -- not installed?"
      continue
    fi
    if msg="$(pkg_usage)"; then
      say "$pkg: $msg"
      continue
    fi

    # Not used itself, but through what it requires (gettext-devel pulls
    # in gettext, whose msgfmt the build runs): that requirement is what
    # BUILD_REQUIRES should name. One cygport pulls in or BUILD_REQUIRES
    # already names needs no entry of its own.
    via=""
    for dep in ${requires_of[$pkg]:-}; do
      [[ -n "${pulled[$dep]:-}" ]] && continue
      pkg_files "$dep" "$tmp/files" || continue
      if via_msg="$(pkg_usage)"; then
        via="$dep"
        break
      fi
    done
    if [[ -n "$via" ]]; then
      warn "$pkg: no evidence of use, but its requirement $via is ${via_msg%% -- *}: ${via_msg#* -- } -- list $via in BUILD_REQUIRES instead"
    else
      warn "$pkg: no evidence of use -- no DLL of it imported, none of its files read by the compiler, not mentioned in the build logs or the test scripts"
    fi
  done
}

# What the build looked for and didn't find, that a Cygwin package
# provides: an optional dependency missing from BUILD_REQUIRES leaves
# out part of the package without failing anything (e.g. a
# plugin built only when pkg-config finds ffmpeg). Read
# from pkg-config's "Package 'x' not found" / "No package 'x' found",
# meson's "Dependency x found: NO" and CMake's "Could not find a package
# configuration file provided by "X"", in the compile log (configure
# runs there for cmake and meson) and config.log / meson-log.txt, and
# looked up with cygcheck -p, which searches the file lists of every
# package on cygwin.com.
# Candidates, not warnings: adding one changes what the package ships.
# What cygwin.com doesn't have is looked for in yacp-dev/ports' READMEs
# (yacp_provider), whose file lists are dist.yacp.dev's packages'.

# Package names in dist.yacp.dev's setup.ini, from setup's package
# cache (the workflow installs from dist.yacp.dev), one per line. Read
# once into $tmp/dist_packages; empty when there's no cache.
dist_packages() {
  if [[ ! -f "$tmp/dist_packages" ]]; then
    : > "$tmp/dist_packages"
    local cache ini
    cache="$(awk '/^last-cache/ { getline; sub(/^[[:space:]]+/, ""); print; exit }' /etc/setup/setup.rc 2>/dev/null)"
    if [[ -n "$cache" ]]; then
      cache="$(cygpath -u "$cache" 2>/dev/null)"
      while IFS= read -r -d '' ini; do
        case "$ini" in *.xz) xz -dc "$ini" ;; *) cat "$ini" ;; esac 2>/dev/null \
          | sed -n 's/^@ //p' >> "$tmp/dist_packages"
      done < <(find "$cache" -maxdepth 4 -path '*dist.yacp.dev*' \( -path '*/x86_64/setup.xz' -o -path '*/x86_64/setup.ini' \) -print0 2>/dev/null)
    fi
  fi
  cat "$tmp/dist_packages"
}

# Says which yacp-dev/ports package ships what cygwin.com has no package
# for -- "<kind> <name>" as in audit_missing_deps -- reading the file
# lists in the READMEs of the ports checkout $dir sits in, and whether
# dist.yacp.dev publishes it.
yacp_provider() {
  local kind="$1" name="$2" re ports_root found pkg installed="" published=""
  ports_root="$(dirname -- "$dir")"
  re="$(printf '%s' "$name" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
  if [[ "$kind" == pc ]]; then
    re="^/usr/(lib|share)/pkgconfig/$re\\.pc\$"
  else
    re="^/usr/(lib|share)/([^/]*/){1,2}(${re}Config|${re,,}-config)\\.cmake\$"
  fi
  # "<subpackage> <ports directory>", from each README's "(<subpackage>)"
  # sections of indented file paths.
  found="$(find "$ports_root" -mindepth 2 -maxdepth 2 -name README -print0 2>/dev/null \
    | xargs -0 awk -v re="$re" '
        FNR == 1 { pkg = ""; n = split(FILENAME, p, "/"); d = p[n - 1] }
        /^\([^)]+\)$/ { pkg = substr($0, 2, length($0) - 2); next }
        pkg != "" && /^  \// { f = $0; sub(/^  /, "", f); if (f ~ re) print pkg, d }
      ' 2>/dev/null | sort -u)"
  if [[ -z "$found" ]]; then
    say "$name ($kind): not in any Cygwin or yacp-dev/ports package"
    return
  fi
  while read -r pkg _; do
    if [[ -f "/etc/setup/$pkg.lst.gz" ]]; then
      installed="$pkg"
    elif dist_packages | grep -qxF "$pkg"; then
      published+="$pkg "
    fi
  done <<< "$found"
  if [[ -n "$installed" ]]; then
    say "$name ($kind): in $installed (dist.yacp.dev), which is installed -- a version requirement it doesn't meet?"
  elif [[ -n "$published" ]]; then
    say "$name ($kind): dist.yacp.dev has it in ${published% } -- not in BUILD_REQUIRES"
    candidates+=($published)
  else
    say "$name ($kind): yacp-dev/ports has it in $(awk '{ printf "%s%s (%s)", sep, $1, $2; sep = ", " }' <<< "$found"), not published on dist.yacp.dev"
  fi
}

audit_missing_deps() {
  say ""
  say "== Dependencies the build didn't find =="

  local logs=() f
  shopt -s nullglob
  logs+=("$logdir"/*-compile.log)
  shopt -u nullglob
  if (( ${#build_trees[@]} > 0 )); then
    while IFS= read -r -d '' f; do
      logs+=("$f")
    done < <(find "${build_trees[@]}" -maxdepth 4 -type f \( -name config.log -o -name meson-log.txt \) -print0 2>/dev/null)
  fi
  if [[ ${#logs[@]} -eq 0 ]]; then
    say "no compile log to read"
    return
  fi

  # "pc <name>" or "cmake <Name>", one per line.
  {
    grep -ohE "Package '[^']+'(, required by '[^']*',)? not found|No package '[^']+' found" "${logs[@]}" 2>/dev/null \
      | sed -E "s/^[^']*'([^']+)'.*/pc \1/"
    grep -ohE "[Dd]ependency [^ ]+ found: NO" "${logs[@]}" 2>/dev/null \
      | sed -E 's/^[Dd]ependency ([^ ]+) found: NO/pc \1/'
    grep -ohE 'Could not find a package configuration file provided by "[^"]+"' "${logs[@]}" 2>/dev/null \
      | sed -E 's/.*"([^"]+)"/cmake \1/'
    grep -ohE 'Could NOT find (Gettext|Xgettext)\b' "${logs[@]}" 2>/dev/null \
      | sed -E 's/.*Could NOT find /cmake-gettext /'
  } | sort -u > "$tmp/missing"
  if [[ ! -s "$tmp/missing" ]]; then
    say "nothing the build looked for went missing"
    return
  fi
  if ! command -v cygcheck >/dev/null; then
    say "no cygcheck to look them up with"
    return
  fi

  local kind name re pkgs pkg installed
  while read -r kind name; do
    # Basic regular expressions, as cygwin.com's package-grep takes, with
    # no ^ to anchor them: usr/lib or usr/share leaves out the mingw64
    # cross packages' sys-root. A CMake config sits one or two
    # directories down (lib/cmake/<name>/, share/<name>/cmake/).
    if [[ "$kind" == cmake-gettext ]]; then
      pkgs="gettext"
    else
      re="$(printf '%s' "$name" | sed 's/[][\.*^$]/\\&/g')"
      if [[ "$kind" == pc ]]; then
        re="usr/\\(lib\\|share\\)/pkgconfig/$re\\.pc\$"
      else
        re="usr/\\(lib\\|share\\)/\\([^/]*/\\)\\{1,2\\}\\(${re}Config\\|${re,,}-config\\)\\.cmake\$"
      fi
      cygcheck -p "$re" > "$tmp/found" 2>/dev/null
      if ! grep -qE '^Found [0-9]+ match' "$tmp/found"; then
        say "$name ($kind): cygcheck -p couldn't look it up"
        continue
      fi
      pkgs="$(sed -nE 's/^[^ ]+ - ([^:]+): .*/\1/p' "$tmp/found" | sort -u | tr '\n' ' ')"
      pkgs="${pkgs% }"
      if [[ -z "$pkgs" ]]; then
        yacp_provider "$kind" "$name"
        continue
      fi
    fi
    installed=""
    for pkg in $pkgs; do
      [[ -f "/etc/setup/$pkg.lst.gz" ]] && installed="$pkg"
    done
    if [[ -n "$installed" ]]; then
      say "$name ($kind): in $installed, which is installed -- a version requirement it doesn't meet?"
      continue
    fi
    say "$name ($kind): Cygwin has it in $pkgs -- not in BUILD_REQUIRES"
    candidates+=($pkgs)
  done < "$tmp/missing"
}

# What the build downloaded for itself instead of taking it from SRC_URI:
# it isn't in the source package, the build needs the network, and
# nothing pins what it got beyond what upstream's build files say.
# A build can clone a dependency with FetchContent at configure time (and
# fail while git isn't installed). Evidence, from the
# strongest:
#   - a FetchContent <name>-src directory under $B's _deps/ -- only a
#     download fills that one; FETCHCONTENT_SOURCE_DIR_<NAME> or an
#     upstream fallback to a source directory (e.g. ext/<name>)
#     leaves it out. Its URL and tag come from the FetchContent_Declare()
#     in $S, with upstream's own variables left unexpanded.
#   - an ExternalProject's *-gitinfo.txt / *-urlinfo.txt naming a remote
#     URL (FetchContent's own populate projects left out).
#   - download lines in the compile and check logs: git's "Cloning
#     into", meson's wrap downloads, cargo, go, pip, wget and curl.
#     pip's "Collecting <requirement or URL>" only: a program's own
#     "Collecting <words>..." progress line is not a download.
# Each is a warning; the names go to `downloads=` for the PR body.
audit_build_downloads() {
  say ""
  say "== Build-time downloads =="

  local found=() d name decl info f lines
  if [[ -d "$B" ]]; then
    while IFS= read -r -d '' d; do
      name="$(basename "$d")"
      name="${name%-src}"
      # FetchContent lowercases the name for its directories.
      decl="$(find "$S" \( -name CMakeLists.txt -o -name '*.cmake' \) -type f -print0 2>/dev/null |
        FC_NAME="$name" xargs -0 perl -0ne '
          while (/FetchContent_Declare\s*\(\s*\Q$ENV{FC_NAME}\E(?![\w.+-])(.*?)\)/sgi) {
            my $b = $1;
            my @v = $b =~ /\b((?:GIT_REPOSITORY|GIT_TAG|URL|URL_HASH)\s+[^\s)]+)/g;
            print join(" ", @v), "\n";
          }' 2>/dev/null | head -n 1)"
      warn "FetchContent downloaded $name into ${d#"$B"/}${decl:+ ($decl)} -- fetch it in SRC_URI (pinned) and point the build at the unpacked copy (FETCHCONTENT_SOURCE_DIR_${name^^}, or a source directory upstream falls back to)"
      found+=("$name")
    done < <(find "$B" -maxdepth 6 -type d -path '*/_deps/*-src' -print0 2>/dev/null)

    while IFS= read -r -d '' f; do
      [[ "$f" == */_deps/* ]] && continue
      info="$(grep -hE '^(repository|urls?)=' "$f" 2>/dev/null | head -n 1)"
      [[ "$info" == *://* ]] || continue
      name="$(basename "$f")"
      name="${name%-gitinfo.txt}"
      name="${name%-urlinfo.txt}"
      warn "ExternalProject downloaded $name (${info#*=}) -- fetch it in SRC_URI (pinned) and pass the unpacked copy to the build instead"
      found+=("$name")
    done < <(find "$B" -maxdepth 8 -type f \( -name '*-gitinfo.txt' -o -name '*-urlinfo.txt' \) -path '*-stamp/*' -print0 2>/dev/null)
  fi

  local logs=()
  shopt -s nullglob
  logs+=("$logdir"/*-compile.log)
  # The bounded copy when the real check log is too large (above).
  [[ -f "$checklog_read" ]] && logs+=("$checklog_read")
  shopt -u nullglob
  if [[ ${#logs[@]} -gt 0 ]]; then
    # Bounded: a check log of hundreds of MB must not hold the step up
    # (see audit/check.sh); the scan is cut off, not the audit.
    timeout -k 5 120 grep -hE "^Cloning into '|Downloading [^ ]+ source from |Downloading [^ ]+ patch from |^ *Downloading crates|^ *Updating crates\.io index|^ *Updating git repository|^go: downloading |^Collecting ([A-Za-z0-9][A-Za-z0-9_.-]*(\[[^]]*\])?( ?[<>=!~;@].*| \(from .*)?|(git\+)?https?://.*)[[:space:]]*$|^--[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8}--  https?://|^ *% Total +% Received" "${logs[@]}" > "$tmp/dl-lines" 2>/dev/null
    dl_rc=$?
    if (( dl_rc == 124 || dl_rc == 137 )); then
      warn "searching the build logs for downloads didn't finish in 120s (a log too large to read?) -- skipped"
    fi
    lines="$(perl -pe 's/\e\[[0-9;]*m//g' "$tmp/dl-lines" | sort | uniq -c | sort -rn | head -n 10)"
    if [[ -n "$lines" ]]; then
      warn "the build logs show downloads -- whatever they fetch belongs in SRC_URI:"
      while IFS= read -r f; do
        say "  $f"
      done <<<"$lines"
      found+=("(see the logs)")
    fi
  fi

  if [[ ${#found[@]} -eq 0 ]]; then
    say "nothing downloaded during the build"
  fi
  downloads+=("${found[@]}")
}

audit_runtime_requires() {
  say ""
  say "== Runtime requirements =="

  # Import libraries whose DLL cygport dep's `which` can't find. A
  # cross toolchain's sys-root holds another host's libraries.
  local implib dll d found
  while IFS= read -r -d '' implib; do
    dll="$(implib_dll "$implib" | head -n 1)"
    [[ -n "$dll" ]] || continue
    found=""
    for d in /usr/bin ${DEPS_PATH//:/ }; do
      if [[ -e "$D$d/$dll" || -e "$d/$dll" ]]; then
        found=1
        break
      fi
    done
    [[ -n "$found" ]] && continue
    warn "${implib#"$D"/}: import library of $dll, which isn't in usr/bin -- next to a dlopen()ed plugin it's of no use (remove it in src_install), and cygport dep can't resolve it, which leaves README's runtime requirements empty"
  done < <(find "$D" -type f -name '*.dll.a' -not -path '*/sys-root/*' -print0 2>/dev/null)

  # DLLs the shipped binaries import that aren't installed: cygport dep
  # doesn't see them, so no package requires them. libpq-devel doesn't
  # pull in libpq5, and libpq.a is the import library of cygpq-5.dll.
  find "$D" -type f \( -iname '*.exe' -o -iname '*.dll' \) -not -path '*/usr/src/debug/*' -print0 2>/dev/null \
    | xargs -0 -r objdump -p 2>/dev/null \
    | sed -n 's/^[[:space:]]*DLL Name: //p' | sort -u > "$tmp/runtime_imports"
  local search_dirs
  IFS=: read -r -a search_dirs <<<"/usr/bin:${DEPS_PATH:+$DEPS_PATH:}$cygport_path"
  while IFS= read -r dll; do
    [[ "${dll,,}" == cyg*.dll ]] || continue
    found=""
    for d in "${search_dirs[@]}"; do
      if [[ -e "$d/$dll" ]]; then
        found=1
        break
      fi
    done
    [[ -n "$found" || -n "$(find "$D" -iname "$dll" -print -quit 2>/dev/null)" ]] && continue
    warn "the packages' binaries import $dll, which isn't installed, so no package requires it -- add its runtime package to BUILD_REQUIRES"
  done < "$tmp/runtime_imports"

  # A script with a python shebang, with no python3 installed: cygport
  # adds python3 to the requires only for an existing /usr/bin/python3
  # (an alternatives symlink the python3 package sets up), and its
  # `cygport dep` runs the interpreter to read the script's version, so
  # without one the requirement is lost -- or the whole list, silently.
  # It isn't in the base toolchain: a recipe whose package ships such a
  # script says so in BUILD_REQUIRES. Same prunes as cygport's own search.
  if [[ ! -e /usr/bin/python3 ]]; then
    local pyscr
    while IFS= read -r pyscr; do
      [[ -n "$pyscr" ]] || continue
      warn "${pyscr#"$D"/} has a python shebang, but python3 isn't installed, so cygport can't add it to the requires (and cygport dep can't read the script) -- add python3 to BUILD_REQUIRES"
    done < <(find "$D" \( -path "$D/usr/share/doc" -o -path "$D/usr/lib/pypy" -o -path "$D/usr/lib/python[23].*" \
                         -o -path "$D/usr/share/gdb" -o -path "$D/usr/share/help" -o -path '*/usr/src/debug' \) -prune \
               -o -type f -executable -name '[!.]*' ! -name '*-gdb.py' ! -name '*.exe' ! -name '*.dll' \
               -exec sed -sne '1{/^#!.*python/F}' '{}' + 2>/dev/null)
  fi

  # Empty: cygport_prep.sh's stand-in, not yet written by generate_readme.sh.
  if [[ ! -s "$C/README" ]]; then
    say "no README in \$C to check"
    return
  fi
  local requires
  requires="$(awk '/^Runtime requirements:/ { f = 1; next } f && /^[[:space:]]*$/ { exit } f' "$C/README")"
  if [[ -n "$requires" ]]; then
    say "README lists $(printf '%s\n' "$requires" | wc -l | tr -d ' ') runtime requirement(s)"
  elif [[ -n "$(find "$D" -type f \( -iname '*.exe' -o -iname '*.dll' \) -not -path '*/usr/src/debug/*' -print -quit 2>/dev/null)" ]]; then
    warn "README's runtime requirements are empty, though the packages ship binaries -- cygport dep printed nothing (look for \"which: no\" in Update README's log)"
  else
    say "README lists no runtime requirements (no binaries shipped)"
  fi
}

# What a consumer's find_package() of each CMake package config in $D
# needs installed, against what the subpackage shipping it requires.
# cygport derives a -devel package's requires from its .pc Requires/Libs,
# .la and .dll.a files, never from a CMake config's find_dependency()
# calls or the files its imported targets link: a config can find OpenSSL
# while its .pc names only bson2, so the -devel package requires none of
# them and a consumer's find_package() fails. Each config is loaded in a
# bare project
# (-D<Name>_DIR at it, $D/usr on CMAKE_PREFIX_PATH for its siblings),
# and what that touched -- the files CMake read (--trace), the paths in
# its cache and in the imported targets' properties -- beyond what the
# same project without find_package() touches is looked up: under $D in
# the subpackages' tarballs, elsewhere with cygcheck -f. Each package
# found must be in the subpackage's requires, directly or through
# theirs (setup.ini's, from setup's package cache).
audit_cmake_requires() {
  say ""
  say "== CMake config requirements =="

  local configs=() f
  while IFS= read -r -d '' f; do
    configs+=("$f")
  done < <(find "$D/usr" -type f \( -name '*Config.cmake' -o -name '*-config.cmake' \) \
             -not -path '*/sys-root/*' -not -path '*/usr/src/debug/*' -not -path '*/usr/share/doc/*' -print0 2>/dev/null | sort -z)
  if [[ ${#configs[@]} -eq 0 ]]; then
    say "no CMake package config installed"
    return
  fi
  if ! command -v cmake >/dev/null || ! command -v cygcheck >/dev/null; then
    say "no cmake or cygcheck to load them with"
    return
  fi

  # The subpackages, their files and their requires, from cygport's dist.
  local distdir hint sub tarball
  distdir="$(dirname "$D")/dist/$PN"
  : > "$tmp/sub_files"
  declare -A sub_requires=()
  while IFS= read -r -d '' hint; do
    # <sub>-<PVR>-<arch>.hint, or <sub>-<PVR>.hint from an older cygport.
    sub="$(basename "$hint")"
    sub="${sub%-"$PVR"*}"
    sub_requires["$sub"]="$(sed -n 's/^requires: *//p' "$hint")"
    tarball="${hint%.hint}.tar.xz"
    [[ -f "$tarball" ]] || continue
    tar tJf "$tarball" 2>/dev/null | grep -v '/$' | sed "s#^#$sub\t/#" >> "$tmp/sub_files"
  done < <(find "$distdir" \( -name "*-$PVR.hint" -o -name "*-$PVR-*.hint" \) -not -name "*-src.hint" \
             -not -name "*-debuginfo-*" -print0 2>/dev/null)
  if [[ ${#sub_requires[@]} -eq 0 ]]; then
    say "no hints in $distdir -- run after cygport package"
    return
  fi

  # Installed packages by their full names, as cygcheck -f prints them.
  declare -A pkg_of=()
  local name full
  while read -r name full _; do
    pkg_of["${full%.tar.*}"]="$name"
  done < <(tail -n +2 /etc/setup/installed.db 2>/dev/null)

  # Every package's requires, for the transitive ones.
  declare -A deps_of=()
  while read -r name full; do
    deps_of["$name"]+=" $full"
  done < <(setup_requires_table)
  for sub in "${!sub_requires[@]}"; do
    deps_of["$sub"]="${sub_requires[$sub]}"
  done

  closure() {
    local -A seen=()
    local queue=("$1") p q
    while [[ ${#queue[@]} -gt 0 ]]; do
      p="${queue[0]}"
      queue=("${queue[@]:1}")
      [[ -n "${seen[$p]:-}" ]] && continue
      seen["$p"]=1
      for q in ${deps_of[$p]:-}; do
        [[ -n "${seen[$q]:-}" ]] || queue+=("$q")
      done
    done
    printf '%s\n' "${!seen[@]}"
  }

  # What a bare project touches: the files it read, its cache's paths,
  # and its imported targets' properties. $1 is the config to load, or
  # empty for the baseline.
  touched() {
    local cfg="$1" work="$2" pkgname=""
    mkdir -p "$work/src"
    {
      echo 'cmake_minimum_required(VERSION 3.21)'
      echo 'project(probe LANGUAGES C CXX)'
      if [[ -n "$cfg" ]]; then
        pkgname="$(basename "$cfg" .cmake)"
        case "$pkgname" in
          *-config) pkgname="${pkgname%-config}" ;;
          *) pkgname="${pkgname%Config}" ;;
        esac
        # A lowercase <name>-config.cmake is also found for a
        # find_package(<Name>), and the config may build its other
        # files' names from ${CMAKE_FIND_PACKAGE_NAME} (e.g.
        # foo-config.cmake including Foo-targets.cmake): take the
        # spelling of its targets file when that differs only in case.
        # A <Name>Config.cmake is only found under its own spelling
        # (COTPConfig.cmake beside cotpTargets.cmake).
        local alt=""
        [[ "$cfg" == *-config.cmake ]] && \
          alt="$(find "$(dirname "$cfg")" -maxdepth 1 -type f \( -name '*-targets.cmake' -o -name '*Targets.cmake' \) \
                   -exec basename {} \; \
                   | sed -E 's/(-targets|Targets)\.cmake$//' \
                   | awk -v want="$(tr '[:upper:]' '[:lower:]' <<<"$pkgname")" 'tolower($0) == want { print; exit }')"
        [[ -n "$alt" ]] && pkgname="$alt"
        echo "find_package($pkgname REQUIRED CONFIG)"
      fi
      cat <<'EOF'
get_directory_property(targets IMPORTED_TARGETS)
set(out "")
foreach(t IN LISTS targets)
  get_target_property(cfgs ${t} IMPORTED_CONFIGURATIONS)
  set(props INTERFACE_LINK_LIBRARIES INTERFACE_INCLUDE_DIRECTORIES INTERFACE_LINK_DIRECTORIES IMPORTED_LOCATION IMPORTED_IMPLIB)
  if(cfgs)
    foreach(c IN LISTS cfgs)
      string(TOUPPER "${c}" c)
      list(APPEND props IMPORTED_LOCATION_${c} IMPORTED_IMPLIB_${c} IMPORTED_LINK_INTERFACE_LIBRARIES_${c})
    endforeach()
  endif()
  foreach(p IN LISTS props)
    get_target_property(v ${t} ${p})
    if(v)
      string(APPEND out "${v}\n")
    endif()
  endforeach()
endforeach()
file(WRITE "${CMAKE_BINARY_DIR}/targets.txt" "${out}")
EOF
    } > "$work/src/CMakeLists.txt"
    local args=(-S "$work/src" -B "$work/build" --trace-format=json-v1 --trace-redirect="$work/trace.json"
                -DCMAKE_PREFIX_PATH="$D/usr")
    command -v ninja >/dev/null && args+=(-G Ninja)
    [[ -n "$cfg" ]] && args+=("-D${pkgname}_DIR=$(dirname "$cfg")")
    cmake "${args[@]}" > "$work/log" 2>&1
    local rc=$?
    {
      grep -oE '"file":"[^"]+"' "$work/trace.json" 2>/dev/null | sed -E 's/^"file":"(.*)"$/\1/'
      sed -nE 's/^[^#/][^:=]*:(FILEPATH|PATH)=//p' "$work/build/CMakeCache.txt" 2>/dev/null | tr ';' '\n'
      tr ';' '\n' < "$work/build/targets.txt" 2>/dev/null
    } | grep -oE '/[^;<>$"[:space:]]+' \
      | sed -E 's#^/lib/#/usr/lib/#; s#^/bin/#/usr/bin/#; :a; s#/[^/]+/\.\./#/#; ta' \
      | while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f"; done | sort -u > "$work/files"
    return $rc
  }

  # A consumer's project() has a compiler, so what the compilers bring
  # in is there without any requires: a find_dependency(OpenMP)
  # reads gcc-core's libgomp.dll.a, which no bare project does.
  # gcc-g++ and gcc-fortran depend on gcc-core through its "provides: gcc14".
  declare -A compiler_pkgs=()
  while IFS= read -r name; do
    compiler_pkgs["$name"]=1
  done < <(closure gcc-core; closure gcc-g++)

  touched "" "$tmp/cmprobe/base" > /dev/null 2>&1
  if [[ ! -s "$tmp/cmprobe/base/files" ]]; then
    say "a bare CMake project doesn't configure -- nothing to compare against ($(grep -m1 -E 'Error|error' "$tmp/cmprobe/base/log"))"
    return
  fi

  local i=0 cfg rel owner owners reqs missing p why
  declare -A owner_cache=()
  for cfg in "${configs[@]}"; do
    i=$((i + 1))
    rel="${cfg#"$D"/}"
    sub="$(awk -F'\t' -v f="/$rel" '$2 == f { print $1; exit }' "$tmp/sub_files")"
    if [[ -z "$sub" ]]; then
      say "$rel: in no subpackage"
      continue
    fi
    if ! touched "$cfg" "$tmp/cmprobe/$i"; then
      say "$rel ($sub): find_package() fails in a bare project, here where its build requirements are installed -- $(grep -m1 -A2 'CMake Error' "$tmp/cmprobe/$i/log" | tr -s '[:space:]' ' ')"
      continue
    fi

    # Owning package of each file it touched that the baseline didn't.
    declare -A why_of=()
    while IFS= read -r f; do
      case "$f" in "$tmp"/*|"$B"/*|"$S"/*) continue ;; esac
      if [[ "$f" == "$D"/* ]]; then
        owner="$(awk -F'\t' -v f="${f#"$D"}" '$2 == f { print $1; exit }' "$tmp/sub_files")"
      else
        if [[ -z "${owner_cache[$f]+x}" ]]; then
          full="$(cygcheck -f "$f" 2>/dev/null | head -n 1 | tr -d '\r')"
          owner_cache["$f"]=""
          [[ -n "$full" ]] && owner_cache["$f"]="${pkg_of[$full]:-$(sed -E 's/-[0-9][^-]*-[0-9][^-]*(-x86_64)?$//' <<< "$full")}"
        fi
        owner="${owner_cache[$f]}"
      fi
      [[ -n "$owner" && "$owner" != "$sub" && "$owner" != cmake ]] || continue
      [[ -z "${compiler_pkgs[$owner]:-}" ]] || continue
      [[ -n "${why_of[$owner]:-}" ]] || why_of["$owner"]="${f#"$D"}"
    done < <(comm -13 "$tmp/cmprobe/base/files" "$tmp/cmprobe/$i/files")

    if [[ ${#why_of[@]} -eq 0 ]]; then
      say "$rel ($sub): needs nothing beyond what any CMake project does"
      unset why_of
      continue
    fi
    reqs="$(closure "$sub")"
    missing=()
    for owner in $(printf '%s\n' "${!why_of[@]}" | sort); do
      grep -qxF "$owner" <<< "$reqs" || missing+=("$owner")
    done
    owners="$(printf '%s\n' "${!why_of[@]}" | sort | tr '\n' ' ')"
    if [[ ${#missing[@]} -eq 0 ]]; then
      say "$rel ($sub): needs ${owners% } -- all required"
    else
      # Only what adding brings in the rest: a -devel missing
      # libfoo-devel misses what libfoo-devel requires too, and adding
      # libfoo-devel alone covers those.
      local -A brings=()
      local q
      for p in "${missing[@]}"; do
        reqs="$(closure "$p")"
        for q in "${missing[@]}"; do
          [[ "$q" != "$p" ]] && grep -qxF "$q" <<< "$reqs" && brings["$p"]+=" $q"
        done
      done
      for p in "${missing[@]}"; do
        for q in "${!brings[@]}"; do
          # A cycle keeps both.
          [[ " ${brings[$q]} " == *" $p "* && " ${brings[$p]:-} " != *" $q "* ]] && continue 2
        done
        warn "$rel ($sub): find_package() needs $p (for ${why_of[$p]})$([[ -n "${brings[$p]:-}" ]] && echo ", and through it${brings[$p]}"), which $sub doesn't require -- add $p to ${sub//[-+.]/_}_REQUIRES"
      done
      unset brings
    fi
    unset why_of
  done
}

macro_errors=0
check_verdict="" check_empty_reason="" check_skipped="" check_tests="" check_upstream_tests=""
build_requires_warnings=0
candidates=()
downloads=()

audit_recipe_vars
audit_undefined_macros
audit_check
if [[ "$package_outcome" != success ]]; then
  echo "audit_recipe.sh: cygport package didn't succeed (outcome '${package_outcome:-none}') -- recipe sections skipped" >&2
elif [[ ! -d "$S" || ! -d "$D" ]]; then
  echo "audit_recipe.sh: \$S ('$S') or \$D ('$D') isn't there -- recipe sections skipped" >&2
else
  audit_config_scripts
  audit_pc_files
  audit_appstream
  audit_cmake_share
  audit_fhs_paths
  audit_etc_defaults
  audit_duplicate_docs
  audit_man3_in_devel
  audit_lost_programs
  audit_import_thunks
  audit_package_sizes
  audit_license
  before=$warnings
  audit_build_requires
  build_requires_warnings=$((warnings - before))
  audit_missing_deps
  audit_build_downloads
  audit_runtime_requires
  audit_cmake_requires
fi

# The sections each start with a blank line.
[[ ${#report[@]} -gt 0 && -z "${report[0]}" ]] && report=("${report[@]:1}")
if (( ${#report[@]} == 0 )); then
  echo "audit_recipe.sh: nothing to report" >&2
  print_oks
  exit 0
fi

if (( build_requires_warnings > 0 )); then
  report+=("" "$warnings warning(s). A build that passes without a BUILD_REQUIRES package can still have lost a feature: compare the package contents before dropping it.")
elif (( warnings > 0 )); then
  report+=("" "$warnings warning(s).")
fi

printf '%s\n' "${report[@]}"
print_oks

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  output="$(mktemp)"
  printf '%s\n' "${report[@]}" > "$output"
  echo "report_file=$output" >> "$GITHUB_OUTPUT"
  if (( warnings > 0 )); then
    echo "warnings=$warnings" >> "$GITHUB_OUTPUT"
  fi
  if (( ${#candidates[@]} > 0 )); then
    echo "candidates=$(printf '%s\n' "${candidates[@]}" | sort -u | tr '\n' ' ' | sed 's/ $//')" >> "$GITHUB_OUTPUT"
  fi
  if (( ${#downloads[@]} > 0 )); then
    echo "downloads=$(printf '%s\n' "${downloads[@]}" | sort -u | tr '\n' ' ' | sed 's/ $//')" >> "$GITHUB_OUTPUT"
  fi
  if [[ -n "$check_verdict" ]]; then
    echo "check=$check_verdict" >> "$GITHUB_OUTPUT"
  fi
  if [[ -n "$check_empty_reason" ]]; then
    echo "check_empty_reason=$check_empty_reason" >> "$GITHUB_OUTPUT"
  fi
  if [[ -n "$check_skipped" ]]; then
    echo "check_skipped=$check_skipped" >> "$GITHUB_OUTPUT"
  fi
  if [[ -n "$check_tests" ]]; then
    echo "check_tests=$check_tests" >> "$GITHUB_OUTPUT"
  fi
  if [[ -n "$check_upstream_tests" ]]; then
    echo "check_upstream_tests=$check_upstream_tests" >> "$GITHUB_OUTPUT"
  fi
  if (( warnings > 0 || ${#candidates[@]} > 0 || ${#downloads[@]} > 0 )) ||
    [[ -n "$check_skipped" || "$check_verdict" == failed || "$check_verdict" == empty ]]; then
    echo "open=true" >> "$GITHUB_OUTPUT"
  fi
fi
exit 0
