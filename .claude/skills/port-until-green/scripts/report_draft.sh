#!/usr/bin/env bash
# Drafts port-until-green's Final report (SKILL.md, "Final report") from
# what GitHub and the ports clone already say, so no row is left out and
# the facts in it are read, not remembered:
#
#   - PR and Run: the branch's PR; every build-package run of the target
#     (its runs are titled "build-package <target>"), the newest last
#   - Target: the mode (resolve_target.sh) and, for a bump, old -> new
#   - cygport check: check_summary.sh on the newest run
#   - Merge: ready only when the newest run succeeded and built the
#     branch's current head (the bot's commit on it was made during that
#     run), the PR isn't a draft, check passed (or is empty), and
#     success_checks.sh leaves nothing to look at; otherwise what blocks it
#   - License: the branch's LICENSE, and whether master already had it
#   - Dependencies: the BUILD_REQUIRES entries the branch adds to master's
#   - Attempts and fixes: one item per run with its first failed step
#
# What only the session knows -- why, what was fixed, what is left -- is
# marked <<...>> for Claude to fill in or drop. The last line, after the
# report, says whether the status pill may be cleared as far as these
# facts go (a "Left as is" or an open question still keeps it).
#
# Usage:
#   report_draft.sh --package P --version V [--target T] [--reused RUN] [--publish-run RUN]
# --target defaults to <P>-<V> (pass <P>-<V>-<rel> for gcc-rebuild and
# deploy); --reused names the green run that was judged instead of
# building again; --publish-run is a deploy's publish run.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dorgann="$(cd "$here/../../../.." && pwd)"
dist_repo="yacp-dev/dist"
ports_repo="yacp-dev/ports"
package="" version="" target="" reused="" publish_run=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --target) target="$2"; shift 2 ;;
    --reused) reused="$2"; shift 2 ;;
    --publish-run) publish_run="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -n "$package" && -n "$version" ]] || { echo "--package and --version are required" >&2; exit 1; }
target="${target:-$package-$version}"
branch="dorgann/$package-$version"

# Mode and the version in ports.
resolved="$(cd "$dorgann" && bash scripts/resolve_target.sh --repo "$ports_repo" --target "$target" 2>/dev/null || true)"
mode="$(sed -n 's/^mode=//p' <<<"$resolved")"
current="$(sed -n 's/^current_version=//p' <<<"$resolved")"
current_rel="$(sed -n 's/^current_release=//p' <<<"$resolved")"
# A new package's branch resolves to new; a branch already merged makes
# a bump look like a rebuild, so say what the runs were dispatched as.
case "$mode" in
  bump) target_row="bump: $current → $version version update" ;;
  rebuild) target_row="rebuild: release rebuild of $version (master: $current-$current_rel)" ;;
  gcc-rebuild) target_row="gcc-rebuild: release rebuild of $version for a newer gcc" ;;
  deploy) target_row="deploy: build $target as committed and publish it to dist" ;;
  new) target_row="new: draft recipe for $package $version" ;;
  *) target_row="<<mode: resolve_target.sh gave '${mode:-nothing}'>>" ;;
esac

# Runs of the target, oldest first.
runs_json="$(gh run list -R "$dist_repo" -w build-package.yml -L 1000 \
  --json databaseId,displayTitle,conclusion,status,attempt,createdAt,updatedAt,url |
  jq --arg t "build-package $target" '[.[] | select(.displayTitle == $t)] | sort_by(.createdAt)')"
nruns="$(jq length <<<"$runs_json")"
last_id="$(jq -r 'last.databaseId // empty' <<<"$runs_json")"
last_url="$(jq -r 'last.url // empty' <<<"$runs_json")"
last_conclusion="$(jq -r 'last.conclusion // empty' <<<"$runs_json")"
last_status="$(jq -r 'last.status // empty' <<<"$runs_json")"
attempts="$(jq '[.[].attempt] | add // 0' <<<"$runs_json")"

# The PR and the branch head.
pr_json="$(gh pr list -R "$ports_repo" --head "$branch" --state all -L 1 \
  --json number,url,isDraft,state,headRefOid 2>/dev/null | jq '.[0] // empty')"
pr_url="$(jq -r '.url // empty' <<<"${pr_json:-{\}}")"
pr_draft="$(jq -r '.isDraft // empty' <<<"${pr_json:-{\}}")"
pr_state="$(jq -r '.state // empty' <<<"${pr_json:-{\}}")"
head_sha="$(jq -r '.headRefOid // empty' <<<"${pr_json:-{\}}")"

# cygport check on the newest run.
check_row="not reached"
check_verdict=""
if [[ -n "$last_id" && "$last_status" == completed ]]; then
  check_out="$(bash "$here/check_summary.sh" --run "$last_id" 2>/dev/null || true)"
  check_verdict="$(grep -m1 -oE '^check: [A-Za-z]+' <<<"$check_out" | sed 's/^check: //' || true)"
  case "$check_verdict" in
    passed)
      check_row="passed"
      grep -q '^check-tests:.*smoke test' <<<"$check_out" && check_row="passed (smoke test)"
      ;;
    FAILED) check_row="FAILED" ;;
    empty) check_row="$(grep -m1 '^check: empty' <<<"$check_out" | sed 's/^check: //')" ;;
    *) check_row="not reached" ;;
  esac
  skipped="$(grep -m1 -oE '^check-skipped: [0-9]+' <<<"$check_out" | grep -oE '[0-9]+' || true)"
  [[ -n "$skipped" && "$skipped" != 0 ]] && check_row+=", $skipped skipped"
fi

# Merge verdict.
blocks=()
if [[ "$mode" == deploy ]]; then
  merge_row="n/a: deploy (no PR)${publish_run:+; published by https://github.com/$dist_repo/actions/runs/$publish_run}"
else
  [[ -n "$last_id" ]] || blocks+=("no run of $target")
  [[ -z "$last_id" || "$last_status" == completed ]] || blocks+=("run $last_id is $last_status")
  [[ "$last_status" != completed || "$last_conclusion" == success ]] || blocks+=("the newest run $last_conclusion")
  [[ -n "$pr_url" ]] || blocks+=("no PR")
  [[ "$pr_draft" != true ]] || blocks+=("the PR is a draft")
  [[ -z "$pr_state" || "$pr_state" == OPEN || "$pr_state" == MERGED ]] || blocks+=("the PR is $pr_state")
  case "$check_verdict" in passed|empty|"") ;; *) blocks+=("check $check_verdict") ;; esac
  if [[ "$last_conclusion" == success && -n "$head_sha" ]]; then
    head_time="$(gh api "repos/$ports_repo/commits/$head_sha" --jq '.commit.committer.date' 2>/dev/null || true)"
    run_start="$(jq -r 'last.createdAt' <<<"$runs_json")"
    run_end="$(jq -r 'last.updatedAt' <<<"$runs_json")"
    if [[ -n "$head_time" && ( "$head_time" < "$run_start" || "$head_time" > "$run_end" ) ]]; then
      blocks+=("the branch head ${head_sha:0:7} wasn't built by run $last_id (rebuild or judge the newer run)")
    fi
    sc_out="$(bash "$here/success_checks.sh" --run "$last_id" --package "$package" --version "$version" 2>/dev/null || true)"
    todo="$(grep -oE '^to look at: [0-9]+' <<<"$sc_out" | grep -oE '[0-9]+' || true)"
    [[ -z "$todo" || "$todo" == 0 ]] || blocks+=("success_checks.sh leaves $todo to look at (Audit WARNINGs / Recipe: explain or fix each)")
  fi
  if (( ${#blocks[@]} == 0 )); then
    merge_row="Ready to merge"
    [[ "$pr_state" == MERGED ]] && merge_row="Merged"
  else
    merge_row="Not yet: $(IFS=';'; echo "${blocks[*]}" | sed 's/;/; /g')"
  fi
fi

# License and dependencies: the branch's recipe against master's.
ports="$("$here/ports_dir.sh")"
git -C "$ports" fetch -q --no-write-fetch-head origin 2>/dev/null || true
recipe_at() { # <ref> -> the package's .cygport there
  local f
  f="$(git -C "$ports" ls-tree --name-only "$1" "$package/" 2>/dev/null | grep '\.cygport$' | head -n 1)" || return 0
  [[ -n "$f" ]] && git -C "$ports" show "$1:$f"
  return 0
}
var_of() { # <name> on stdin -> its value, quotes stripped, words joined
  perl -0ne 'if (/^'"$1"'="([^"]*)"/m) { my $v = $1; $v =~ s/\s+/ /g; $v =~ s/^ | $//g; print $v } elsif (/^'"$1"'=(\S+)/m) { print $1 }'
}
master_recipe="$(recipe_at origin/master)"
branch_recipe="$(recipe_at "refs/remotes/origin/$branch")"
[[ -n "$branch_recipe" ]] || branch_recipe="$master_recipe"
if [[ "$mode" == deploy ]]; then
  license_row="n/a: deploy"
  deps_row="n/a: deploy"
  branch_row="n/a: deploy"
else
  lic_branch="$(var_of LICENSE <<<"$branch_recipe")"
  lic_master="$(var_of LICENSE <<<"$master_recipe")"
  if [[ -z "$lic_branch" ]]; then
    license_row="not set <<why: see Missing LICENSE; the recipe comment>>"
  elif [[ "$lic_branch" == "$lic_master" ]]; then
    license_row="\`$lic_branch\` (already there)"
  else
    license_row="\`$lic_branch\` (filled in${lic_master:+, was \`$lic_master\`}: <<source of the decision>>)"
  fi
  read -r -a br_branch <<<"$(var_of BUILD_REQUIRES <<<"$branch_recipe")"
  read -r -a br_master <<<"$(var_of BUILD_REQUIRES <<<"$master_recipe")"
  added=()
  for p in "${br_branch[@]}"; do
    [[ " ${br_master[*]} " == *" $p "* ]] || added+=("\`$p\` (<<what it enables>>)")
  done
  if (( ${#added[@]} )); then
    deps_row="added to \`BUILD_REQUIRES\`: $(IFS=','; echo "${added[*]}" | sed 's/,/, /g')"
  else
    deps_row="none added"
  fi
  branch_row="\`$branch\` <<created new / existed>>, <<what was pushed>>"
fi

if [[ -n "$reused" ]]; then
  build_row="reused run $reused (green, built the current head; not rebuilt)"
else
  build_row="built now"
fi

done_word="Stopped"
[[ "$merge_row" == "Ready to merge" || "$merge_row" == Merged || ( "$mode" == deploy && "$last_conclusion" == success && -n "$publish_run" ) ]] && done_word="Done"

run_line="${last_url:-<<no run>>} ($attempts attempt$([[ "$attempts" == 1 ]] || echo s))"
[[ "$mode" == deploy && -n "$publish_run" ]] && run_line="${last_url} (build), https://github.com/$dist_repo/actions/runs/$publish_run (publish)"

echo "## $done_word: $package-$version"
echo
echo "**PR**: ${pr_url:-n/a}"
echo "**Run**: $run_line"
echo
echo "| Item | Result |"
echo "|---|---|"
echo "| Target | $target_row |"
echo "| Branch | $branch_row |"
echo "| \`cygport check\` | $check_row |"
echo "| Merge | $merge_row |"
echo "| Build | $build_row |"
echo "| License | $license_row |"
echo "| Dependencies | $deps_row |"
echo
echo "### Attempts and fixes"
echo
if (( nruns == 0 )); then
  echo "<<no run of $target yet>>"
else
  # One item per attempt: a re-run of a run's failed jobs is an attempt
  # of its own (SKILL.md: reruns count as one top-level item each).
  n=0
  while read -r id last_attempt; do
    for (( at = 1; at <= last_attempt; at++ )); do
      n=$((n + 1))
      info="$(gh api "repos/$dist_repo/actions/runs/$id/attempts/$at" --jq '[.status, (.conclusion // "")] | join("\t")')"
      IFS=$'\t' read -r st co <<<"$info"
      step=""
      if [[ "$st" == completed && "$co" != success ]]; then
        step="$(gh api "repos/$dist_repo/actions/runs/$id/attempts/$at/jobs" \
          --jq '[.jobs[].steps[]? | select(.conclusion == "failure") | .name] | first // ""')"
      fi
      label="Run \`$id\`"
      (( last_attempt > 1 )) && label+=" attempt $at"
      if [[ "$st" != completed ]]; then
        echo "$n. $label: $st."
      elif [[ "$co" == success ]]; then
        if (( nruns == 1 && last_attempt == 1 )); then
          echo "$n. $label: passed on the first attempt."
          echo "   - <<one line on why, e.g. preflight had cleared the risk>>"
        else
          echo "$n. $label: passed."
        fi
      else
        echo "$n. $label (\`${step:-$co}\`):"
        echo "   - <<short error>>"
        echo "     - **Fix**: <<what was changed>> (<<commit message>>; none for a transient re-run)"
      fi
    done
  done < <(jq -r '.[] | "\(.databaseId) \(.attempt)"' <<<"$runs_json")
fi
echo
echo "### Preflight and patches"
echo
echo "<<what the preflight found and fixed, patches dropped/rebased, distro patches taken/skipped, each with why -- or drop this section>>"
echo
echo "### Left as is"
echo
echo "<<every WARNING left, dependency left out, skipped/failing test left, one line each with the reason -- or drop this section>>"
if [[ "$done_word" == Stopped ]]; then
  echo
  echo "### Diagnosis and next step"
  echo
  echo "<<the current best diagnosis, what to try next, the decision needed from the user>>"
fi
echo
if [[ "$done_word" == Done && "$check_verdict" != FAILED ]]; then
  echo "pill: may be cleared, unless the report keeps a Left as is or asks a question"
else
  echo "pill: keep (${merge_row})"
fi
