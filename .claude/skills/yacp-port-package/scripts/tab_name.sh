#!/usr/bin/env bash
# Names the Herdr desktop app tab this session runs in after the package it
# is porting, so concurrent sessions can be told apart in the tab bar and
# the agents list.
#
# Does nothing (and exits 0) outside the Herdr app, or if the app's CLI
# fails: the name is a convenience and must never break the loop.
#
# Usage:
#   tab_name.sh "<pkg>-<ver>"

[[ -n "${1:-}" ]] || { echo "Usage: tab_name.sh <text>" >&2; exit 1; }
[[ -n "${HC_TERMINAL_ID:-}" ]] || exit 0
app="$(command -v herdr-app || echo "$HOME/.local/bin/herdr-app")"
[[ -x "$app" ]] || exit 0

# tab.rename without an id renames whichever tab is being looked at, so
# look up the tab that holds this terminal.
tab="$("$app" ls 2>/dev/null | jq -r --arg t "$HC_TERMINAL_ID" \
  'first(.spaces[].tabs[] | select(any(.terminals[]; .terminal == $t)) | .id) // empty' 2>/dev/null)"
[[ -n "$tab" ]] || exit 0

"$app" do tab.rename "$(jq -nc --arg id "$tab" --arg name "$1" '{id: $id, name: $name}')" >/dev/null 2>&1
exit 0
