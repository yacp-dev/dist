#!/usr/bin/env bash
# Start a coding agent with its gh and git acting as yacp-dev[bot]. Started any
# other way, an agent uses the user's own login. The token is renewed about once
# an hour, which may ask for 1Password approval: don't use it for unattended work.
#
# Usage:
#   run.sh <command> [args...]
# Examples:
#   run.sh claude
#   run.sh opencode
#   run.sh agy
# The env of .claude/settings.local.json (YACP_APP_KEY_REF, PORTS_DIR) applies
# unless already set. opencode and agy would hand commands to a shared server
# that doesn't have this environment, so each gets its own (--standalone,
# --no-server).

set -euo pipefail

[[ $# -gt 0 ]] || { echo "Usage: run.sh <command> [args...]" >&2; exit 2; }

here="$(cd "$(dirname "$0")" && pwd)"
settings="$here/../settings.local.json"

if [[ -f "$settings" ]]; then
  exports="$(python3 -I -c '
import json, os, shlex, sys
for k, v in json.load(open(sys.argv[1])).get("env", {}).items():
    if k not in os.environ:
        print("export %s=%s" % (k, shlex.quote(str(v))))
' "$settings")"
  eval "$exports"
fi
[[ -n "${YACP_APP_KEY_REF:-}" ]] || { echo "run.sh: YACP_APP_KEY_REF is unset" >&2; exit 1; }

# Fail here, where 1Password can be answered, rather than inside the agent.
"$here/token.sh" >/dev/null

# tells the SessionStart hook of Claude Code to apply too
export YACP_BOT=1

envf="$(mktemp)"
CLAUDE_ENV_FILE="$envf" "$here/session_env.sh"
# shellcheck disable=SC1090
. "$envf"
rm -f "$envf"

cmd="$1"
shift
case "$(basename "$cmd")" in
  opencode)
    # only the interactive client and `run` take the flag
    if [[ "${1:-}" == run ]]; then
      shift
      set -- run --standalone "$@"
    elif [[ $# -eq 0 || "$1" == -* || -d "$1" ]]; then
      set -- --standalone "$@"
    fi
    ;;
  agy) set -- --no-server "$@" ;;
esac
exec "$cmd" "$@"
