#!/usr/bin/env bash
# Runs a diagnostic script in a build tree unpack_build_tree.sh put back,
# for diagnose.yml (doc/spec.md 4.9).
#
# The script runs with bash -e in ${B}, with S, B and W (the cygport work
# directory) set as in the original build, and with the PATH cygport
# runs with: the one ~/.cygportrc sets (configure_cygport.sh), /usr/bin,
# /usr/local/bin and system32, with /etc/profile read again for what
# /etc/profile.d adds for installed packages (lapack's /usr/lib/lapack,
# without which a test linking LAPACK can't start). Whatever it writes
# to $DIAG_OUT is uploaded as an artifact.
#
# The script comes from a file (--script) or from an environment
# variable (--script-env NAME): diagnose.yml passes its input that way,
# so its quotes and ${...} never go through a command line.
#
# Usage:
#   run_diagnosis.sh --tar /tmp/foo-buildtree.tar --script /tmp/diag.sh --out /tmp/diag-out
#   DIAG_SCRIPT='gdb -batch ...' run_diagnosis.sh --tar /tmp/foo-buildtree.tar --script-env DIAG_SCRIPT --out /tmp/diag-out

set -euo pipefail

tarball=""
script=""
script_env=""
out=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tar) tarball="$2"; shift 2 ;;
    --script) script="$2"; shift 2 ;;
    --script-env) script_env="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$tarball" ]] || { echo "--tar is required" >&2; exit 1; }
[[ -n "$script" || -n "$script_env" ]] || { echo "--script or --script-env is required" >&2; exit 1; }
[[ -n "$out" ]] || { echo "--out is required" >&2; exit 1; }
for v in tarball script out; do
  if [[ "${!v}" =~ ^[A-Za-z]: ]]; then
    printf -v "$v" '%s' "$(cygpath -u "${!v}")"
  fi
done
mkdir -p "$out"
if [[ -n "$script_env" ]]; then
  [[ -n "${!script_env:-}" ]] || { echo "\$$script_env is empty" >&2; exit 1; }
  script="$(dirname "$out")/diag-script.sh"
  printf '%s\n' "${!script_env:-}" > "$script"
fi
[[ -s "$script" ]] || { echo "The diagnostic script is empty" >&2; exit 1; }

DIAG_WORKDIR="" DIAG_S="" DIAG_B=""
eval "$(tar -xOf "$tarball" diag-env)"
[[ -d "$DIAG_B" ]] || { echo "No build directory at $DIAG_B: unpack the tree first" >&2; exit 1; }

echo "::group::Diagnostic script"
cat -n "$script"
echo "::endgroup::"

# As ~/.cygportrc does (configure_cygport.sh). /etc/profile cds to $HOME
# and isn't written for set -eu; its output goes to stderr.
if command -v cygpath > /dev/null; then
  PATH="/usr/bin:/usr/local/bin:$(cygpath "${SYSTEMROOT:-C:\\Windows}")/system32"
  set +eu
  # shellcheck disable=SC1091
  source /etc/profile >&2
  set -eu
  export PATH
  echo "PATH=$PATH"
fi

cd "$DIAG_B"
status=0
W="$DIAG_WORKDIR" S="$DIAG_S" B="$DIAG_B" DIAG_OUT="$out" bash -e "$script" || status=$?
echo "Diagnostic script exited with status $status"
exit "$status"
