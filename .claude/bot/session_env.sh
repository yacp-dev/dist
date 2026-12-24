#!/usr/bin/env bash
# SessionStart hook: make the session's gh and git act as yacp-dev[bot], by
# appending exports to CLAUDE_ENV_FILE. Opt-in: does nothing unless run.sh
# set YACP_BOT, or when YACP_APP_KEY_REF is unset. The committer name ends in " agent", which tells an agent's commit
# from one made by the build workflow (branch_state.sh).

set -euo pipefail

[[ -n "${CLAUDE_ENV_FILE:-}" ]] || exit 0
# A resumed session applies what the hook wrote last time: drop it first.
: >"$CLAUDE_ENV_FILE"
[[ -n "${YACP_BOT:-}" && -n "${YACP_APP_KEY_REF:-}" ]] || exit 0

here="$(cd "$(dirname "$0")" && pwd)"
name="yacp-dev[bot]"
email="336985824+yacp-dev[bot]@users.noreply.github.com"

put() { printf 'export %s=%q\n' "$1" "$2" >>"$CLAUDE_ENV_FILE"; }

printf 'export PATH=%q:"$PATH"\n' "$here/bin" >>"$CLAUDE_ENV_FILE"
put GIT_AUTHOR_NAME "$name"
put GIT_AUTHOR_EMAIL "$email"
put GIT_COMMITTER_NAME "$name agent"
put GIT_COMMITTER_EMAIL "$email"
put GIT_TERMINAL_PROMPT 0

# SSH remotes become HTTPS, and the empty helper drops the ones configured
# before (keychain, the user's gh login).
n=0
config() {
  put "GIT_CONFIG_KEY_$n" "$1"
  put "GIT_CONFIG_VALUE_$n" "$2"
  n=$((n + 1))
}
config url.https://github.com/.insteadOf git@github.com:
config url.https://github.com/.insteadOf ssh://git@github.com/
config credential.https://github.com.helper ""
config credential.https://github.com.helper "!$(printf '%q' "$here/git-credential.sh")"
put GIT_CONFIG_COUNT "$n"
