#!/usr/bin/env bash
# Everything Step 2's Success checks look at on a green build-package
# run, in one go:
#   == PR               the branch's PR and whether it's still a draft
#   == Check            check_summary.sh's output
#   == Recipe           LICENSE/LICENSE_SPDX/LICENSE_URI missing from the
#                       branch's cygport, or `inherit git` with neither
#                       GIT_REV nor GIT_TAG
#                       , and SUMMARY over 80 characters with candidates
#                       for a shorter one (summary_candidates.sh)
#   == Generated files  a .src.patch on the branch (the bot rewrites it on
#                       a green build) that records install-sh or stamp-po
#   == README files     files master's README lists and the branch's no
#                       longer does (readme_removed.sh)
#   == Audit            each section of the Audit recipe report with a
#                       WARNING: line, whole, plus "Dependencies the
#                       build didn't find" (candidates, not warnings)
#                       when it names a Cygwin package that has one;
#                       Check is left to the section above; "unknown" when
#                       the run's log has no Audit recipe output
#   == PR body          the ".src.patch lost changes" block, if any
# and a last line, "to look at: N" (0 = nothing beyond the Check verdict).
#
# Usage:
#   success_checks.sh --run 123456789 --package knot --version 3.6.2

set -euo pipefail

repo="yacp-dev/dist"
ports="yacp-dev/ports"
run="" pkg="" ver=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run) run="$2"; shift 2 ;;
    --package) pkg="$2"; shift 2 ;;
    --version) ver="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -n "$run" && -n "$pkg" && -n "$ver" ]] || { echo "--run, --package and --version are required" >&2; exit 1; }

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
branch="dorgann/$pkg-$ver"
todo=0

conclusion="$(gh run view "$run" -R "$repo" --json conclusion --jq .conclusion)"
if [[ "$conclusion" != success ]]; then
  echo "run $run: ${conclusion:-not finished} -- these checks are for a green run"
  exit 1
fi

echo "== PR"
pr="$(gh pr list -R "$ports" --head "$branch" --state open --json url,isDraft \
  --jq '.[0] | select(.) | .url + (if .isDraft then " DRAFT" else " ready" end)')"
if [[ -z "$pr" ]]; then
  echo "no open PR for $branch"; todo=$((todo + 1))
else
  echo "$pr"
  [[ "$pr" == *DRAFT ]] && todo=$((todo + 1))
fi

echo
echo "== Check"
bash "$here/check_summary.sh" --run "$run"

echo
echo "== Recipe"
cygport="$(gh api "repos/$ports/contents/$pkg?ref=${branch//+/%2B}" --jq '.[].name | select(endswith(".cygport"))' | head -n 1)"
if [[ -z "$cygport" ]]; then
  echo "no .cygport in $pkg/ on $branch"; todo=$((todo + 1))
else
  recipe="$(gh api "repos/$ports/contents/$pkg/$cygport?ref=${branch//+/%2B}" -H 'Accept: application/vnd.github.raw')"
  found=0
  for v in LICENSE LICENSE_SPDX LICENSE_URI; do
    if ! grep -qE "^$v=" <<<"$recipe"; then
      echo "$v is not defined (Missing LICENSE)"; found=1
    fi
  done
  if grep -qE '^inherit .*\bgit\b' <<<"$recipe" && ! grep -qE '^GIT_(REV|TAG)=' <<<"$recipe"; then
    echo "inherit git with neither GIT_REV nor GIT_TAG (Git HEAD, Step 1b)"; found=1
  fi
  if (( found )); then todo=$((todo + 1)); else echo "ok"; fi
  tmp_recipe="$(mktemp -d)/$pkg/$cygport"
  mkdir -p "$(dirname "$tmp_recipe")"
  printf '%s\n' "$recipe" > "$tmp_recipe"
  # Kept for == Generated files below.
  patch_name="${cygport%.cygport}.src.patch"
  gh api "repos/$ports/contents/$pkg/$patch_name?ref=${branch//+/%2B}" -H 'Accept: application/vnd.github.raw' \
    > "${tmp_recipe%/*}/$patch_name" 2>/dev/null || rm -f "${tmp_recipe%/*}/$patch_name"
  generated="$(bash "$here/../../../../scripts/audit/recipe_lint.sh" --recipe "$tmp_recipe" |
    awk -F'\t' '$1 == "warn" && $2 ~ /records generated file/ { print $2 }')"
  summary="$(bash "$here/summary_candidates.sh" --recipe "$tmp_recipe" --package "$pkg" 2>&1)" || summary="couldn't check SUMMARY: $summary"
  rm -rf "$(dirname "$(dirname "$tmp_recipe")")"
  echo "$summary"
  [[ "$summary" == "summary: "*" chars (ok)" ]] || todo=$((todo + 1))

  echo
  echo "== Generated files"
  if [[ -n "$generated" ]]; then
    echo "$generated"; todo=$((todo + 1))
  else
    echo "none in the .src.patch"
  fi
fi

echo
echo "== README files"
tmp_readme="$(mktemp -d)"
if ! gh api "repos/$ports/contents/$pkg/README?ref=master" -H 'Accept: application/vnd.github.raw' > "$tmp_readme/old" 2>/dev/null; then
  echo "no README on master (new package)"
elif ! gh api "repos/$ports/contents/$pkg/README?ref=${branch//+/%2B}" -H 'Accept: application/vnd.github.raw' > "$tmp_readme/new" 2>/dev/null; then
  echo "no README on $branch"; todo=$((todo + 1))
else
  removed="$(bash "$here/readme_removed.sh" "$tmp_readme/old" "$tmp_readme/new")"
  if [[ -n "$removed" ]]; then
    echo "listed on master, not on the branch:"
    echo "$removed"; todo=$((todo + 1))
  else
    echo "no file removed"
  fi
fi
rm -rf "$tmp_readme"

# The Audit recipe step's lines: third tab-separated field is
# "<timestamp> <line>". When GitHub's log loses the step names
# ("UNKNOWN STEP"), every line is searched for the section headers.
echo
echo "== Audit"
audit_status=0
log="$(bash "$here/run_log.sh" --run "$run")" || audit_status=$?
(( audit_status == 0 || audit_status == 3 )) || exit "$audit_status"
if awk -F'\t' '$2 == "Audit recipe" { f = 1 } END { exit !f }' <<<"$log"; then
  filter=audit
else
  filter=any
fi
audit="$(awk -F'\t' -v f="$filter" 'f == "any" || $2 == "Audit recipe" { sub(/^[^ ]+ /, "", $3); print $3 }' <<<"$log" |
  awk '
    function flush() {
      if (name != "" && name != "Check" && (warn || cand))
        { printf "%s%s", hdr, body; n++ }
      name = ""; body = ""; warn = 0; cand = 0
    }
    /^== .* ==$/ { flush(); name = substr($0, 4, length($0) - 6); hdr = $0 "\n"; next }
    /^[0-9]+ warning\(s\)/ || /^##\[/ || /^-- checked/ { flush(); next }
    name != "" {
      body = body $0 "\n"
      if ($0 ~ /^WARNING: /) warn = 1
      # A Cygwin or dist.yacp.dev package (or an unpublished ports recipe)
      # that has what the build went without.
      if (name ~ /^Dependencies the build didn/ && $0 ~ /: Cygwin has it in |: dist.yacp.dev has it in |, not published on dist.yacp.dev$|, which is installed -- /) cand = 1
    }
    END { flush(); print "sections: " n + 0 }
  ')"
sections="${audit##*sections: }"
audit="${audit%sections: *}"
if (( audit_status == 3 )); then
  # Nothing read is not "no WARNING".
  echo "unknown: the run's log has no Audit recipe output (see the step on the run's page)"
  todo=$((todo + 1))
elif (( sections > 0 )); then
  printf '%s' "$audit"
  todo=$((todo + sections))
else
  echo "no WARNING"
fi

echo
echo "== PR body"
body=""
[[ -n "$pr" ]] && body="$(gh pr view "${pr%% *}" -R "$ports" --json body --jq .body)"
lost="$(awk '/^#### \.src\.patch lost changes/ { on = 1 } on && /^#### / && !/lost changes/ { on = 0 } on' <<<"$body")"
if [[ -n "$lost" ]]; then
  echo "$lost"; todo=$((todo + 1))
else
  echo "no .src.patch lost changes"
fi

echo
echo "to look at: $todo"
