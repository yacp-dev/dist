#!/usr/bin/env bash
# Fails when a package the workflow asked setup for isn't installed.
# setup exits 0 even when a download fails ("Download incomplete"), and
# then installs none of the packages, and cygwin-install-action passes
# that on as success: the build goes on without its dependencies and can
# come out green with features missing. A name no package list has is
# only warned about by setup, and ends up here too.
#
# Usage: verify_installed.sh PKG[=VERSION-RELEASE]...
# With a version (YACP_CYGWIN_PINS, cygport_depends.sh), that version has to
# be the one installed.
# Each argument may hold several names, separated by spaces or commas (the
# workflow's cygwin_packages input). INSTALLED_DB overrides
# /etc/setup/installed.db, for local runs.
set -euo pipefail

installed_db="${INSTALLED_DB:-/etc/setup/installed.db}"
[[ -f "$installed_db" ]] || { echo "::error::$installed_db not found" >&2; exit 1; }

read -r -d '' -a wanted <<<"${*//,/ }" || true
if (( ${#wanted[@]} == 0 )); then
  echo "No packages to verify"
  exit 0
fi

missing=()
for pkg in "${wanted[@]}"; do
  # installed.db: "<name> <tarball> <flag>", the tarball being
  # <name>-<version-release>[-<arch>].tar.<ext>.
  awk -v want="$pkg" '
    BEGIN { name = want; if (i = index(want, "=")) { name = substr(want, 1, i - 1); ver = substr(want, i + 1) } }
    NF == 3 && $1 == name {
      if (ver == "") found = 1
      else if (index($2, name "-" ver) == 1 &&
               substr($2, length(name "-" ver) + 1) ~ /^(-x86_64|-noarch)?\.tar\./) found = 1
    }
    END { exit !found }' "$installed_db" \
    || missing+=("$pkg")
done

if (( ${#missing[@]} )); then
  echo "::error::Not installed: ${missing[*]}. See the install step's log: an 'HTTP status 404' there is a failed download (a stale setup.ini right after a publish -- re-run the job); otherwise the name is misspelled or neither the Cygwin mirror nor dist.yacp.dev has it." >&2
  exit 1
fi
echo "All ${#wanted[@]} requested package(s) are installed"
