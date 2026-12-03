#!/usr/bin/env bash
# The folder this session's worktrees of the ports clone go in: the
# Claude Code session's own scratchpad, so no session touches another's
# checkout and none is left behind next to the clone. A PreToolUse hook
# (~/.claude/hooks/session_worktree.py) refuses `git worktree add`
# anywhere else.
#
#   /private/tmp/claude-<uid>/s/<12 digits>/scratchpad/worktrees
#   /private/tmp/claude-<uid>/<project>/<session>/scratchpad/worktrees
#
# Claude Code uses the first (short) form or the second (older) one; the
# 12 digits are the first 8 bytes of the SHA-256 of the lowercased
# session id, big-endian, modulo 10^12.
#
# PORTS_WORKTREES_DIR overrides it (outside Claude Code).
#
# Usage:
#   root=$(scripts/worktree_root.sh)
# Output: the folder (stdout; not created); exit 1 when no session is found.

set -euo pipefail

if [[ -n "${PORTS_WORKTREES_DIR:-}" ]]; then
  echo "$PORTS_WORKTREES_DIR"
  exit 0
fi

# Antigravity (agy) session
if [[ -n "${ANTIGRAVITY_CONVERSATION_ID:-}" ]]; then
  app_data="${ANTIGRAVITY_APP_DATA_DIR:-$HOME/.gemini/antigravity-cli}"
  echo "$app_data/brain/$ANTIGRAVITY_CONVERSATION_ID/scratch/worktrees"
  exit 0
fi

sid="${CLAUDE_CODE_SESSION_ID:-}"
[[ -n "$sid" ]] || { echo "not in a Claude Code or Antigravity session; set PORTS_WORKTREES_DIR" >&2; exit 1; }

tmp_root="/private/tmp/claude-$(id -u)"
hex=$(printf '%s' "$sid" | tr '[:upper:]' '[:lower:]' | shasum -a 256 | cut -c1-16)
# bash arithmetic is signed 64-bit, so the unsigned remainder is built in
# two halves, shifting by 16 bits twice so nothing overflows.
mod=1000000000000
short=$(printf '%012d' $(( ((16#${hex:0:8} * 65536 % mod) * 65536 + 16#${hex:8:8}) % mod )))
if [[ -d "$tmp_root/s/$short/scratchpad" ]]; then
  echo "$tmp_root/s/$short/scratchpad/worktrees"
  exit 0
fi

shopt -s nullglob
found=("$tmp_root"/*/"$sid"/scratchpad)
(( ${#found[@]} == 1 )) || { echo "no scratchpad for session $sid under $tmp_root" >&2; exit 1; }
echo "${found[0]}/worktrees"
