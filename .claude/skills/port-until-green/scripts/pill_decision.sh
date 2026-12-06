#!/usr/bin/env bash
# Decides, from the filled-in Final report, whether the status pill may be
# cleared (SKILL.md, "Status pill"): only when nothing is left for the
# user. It keeps the pill when the report
#
#   - is a stop (its title says Stopped) or has "### Diagnosis and next step"
#   - has "### Left as is" (a WARNING, dependency or test left to the user)
#   - has a Merge row that says "Not yet"
#   - has a `cygport check` row that says FAILED
#   - links a compare URL (a new package's draft awaiting review)
#   - asks the user something: a line, outside code blocks, ending in ? or ？
#
# The report is read in report_draft.sh's shape: its headings and the
# table's Item names as the draft writes them (the cells may be in any
# language). Fill the draft in a file, decide, then translate it for the
# user. A <<...>> still in it is refused: the decision would read a
# draft, not the report.
#
# Usage: pill_decision.sh --report FILE [--apply]
# Output: "clear" or "keep: <reasons>". --apply also clears the pill
# (cmux_status.sh --clear) when the answer is clear. Exit 0 either way;
# 1 when the report can't be read or still has <<...>>.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
report="" apply=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --report) report="$2"; shift 2 ;;
    --apply) apply=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -f "$report" ]] || { echo "--report: no such file: $report" >&2; exit 1; }

# The report without its code blocks, which may quote anything.
text="$(awk '/^```/ { code = !code; next } !code' "$report")"

if grep -q '<<' <<<"$text"; then
  echo "the report still has <<...>> placeholders: fill them in or drop their sections first" >&2
  grep -n '<<' <<<"$text" | head -n 5 >&2
  exit 1
fi
grep -qE '^## (Done|Stopped):' <<<"$text" ||
  { echo "no \"## Done:\" or \"## Stopped:\" title: is this report_draft.sh's shape?" >&2; exit 1; }

row() { # <Item> -> its Result cell
  awk -F'|' -v item="$1" '{ c = $2; gsub(/^[ \t]+|[ \t]+$/, "", c) } c == item { r = $3; gsub(/^[ \t]+|[ \t]+$/, "", r); print r; exit }' <<<"$text"
}

reasons=()
grep -qE '^## Stopped:' <<<"$text" && reasons+=("the report is a stop")
grep -qE '^### Diagnosis and next step' <<<"$text" && reasons+=("it has a diagnosis and next step")
grep -qE '^### Left as is' <<<"$text" && reasons+=("it leaves something as is")
merge="$(row Merge)"
[[ -n "$merge" ]] || reasons+=("no Merge row")
[[ "$merge" == "Not yet"* ]] && reasons+=("Merge: $merge")
[[ "$(row '`cygport check`')" == FAILED* ]] && reasons+=("cygport check FAILED")
grep -qE 'github\.com/[^ ]+/compare/' <<<"$text" && reasons+=("a draft awaits review (compare URL)")
question="$(grep -nE '[?？][[:space:]]*$' <<<"$text" | head -n 1 || true)"
[[ -n "$question" ]] && reasons+=("it asks the user something (line ${question%%:*})")

if (( ${#reasons[@]} )); then
  echo "keep: $(IFS=';'; echo "${reasons[*]}" | sed 's/;/; /g')"
  exit 0
fi
echo "clear"
if [[ -n "$apply" ]]; then
  bash "$here/cmux_status.sh" --clear
fi
