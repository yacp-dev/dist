#!/usr/bin/env bash
# git credential helper for github.com: answers with a yacp-dev[bot] token.
# quit=1 stops git from asking anyone else when there is none.

set -euo pipefail

[[ "${1:-}" == get ]] || exit 0
cat >/dev/null
if token="$("$(dirname "$0")/token.sh")"; then
  printf 'username=x-access-token\npassword=%s\n' "$token"
else
  echo quit=1
fi
