#!/usr/bin/env bash
# Records that a package's updates are blocked (doc/spec.md 4.7), once the
# user has chosen to skip the update: files the `update-blocked` Issue in
# yacp-dev/dist that check_update_blocked.sh refuses later dispatches on,
# closes the draft PR pointing at it, and deletes dorgann/<pkg>-<ver>
# (on GitHub and in $PORTS_DIR; the closed PR keeps its diff).
#
# Without --apply it only prints the Issue draft and what it would do,
# for the user to see first; nothing is changed. With --apply it does it
# all, in that order.
#
# The Issue body has the shape of the earlier ones: the dorgann-meta
# comment, the Package/Current/Blocked by table, the standard paragraph,
# "## Why" from --why-file, "## To unblock" with the --unblock steps
# (what resolves the blocking dependency, nothing about the bump itself)
# followed by "Close this Issue." and a bare "Bump <pkg>.", and the
# "Found by:" line, to which the closed draft PR is added.
#
# Usage:
#   block_update.sh --package P --version V --blocked-by TEXT --why-file FILE \
#     --unblock STEP [--unblock STEP ...] --found-by TEXT [--apply]
#   TEXT for --blocked-by goes into the title ("<pkg>: update blocked by
#   TEXT") and the table, e.g. 'Boost >= 1.70'. --found-by is the run URL
#   with what it attempted and how it failed, or e.g. 'preflight of 1.2.3
#   (no build was run and no PR was opened)'.
# Output: the draft (and, with --apply, the Issue URL and each step done).
# Refuses, changing nothing, when an open update-blocked Issue already
# names the package, or when the local branch has commits GitHub's lacks.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dist_repo="yacp-dev/dist"
ports_repo="yacp-dev/ports"
package="" version="" blocked_by="" why_file="" found_by="" apply=""
unblock=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --blocked-by) blocked_by="$2"; shift 2 ;;
    --why-file) why_file="$2"; shift 2 ;;
    --unblock) unblock+=("$2"); shift 2 ;;
    --found-by) found_by="$2"; shift 2 ;;
    --apply) apply=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$package" && -n "$version" ]] || { echo "--package and --version are required" >&2; exit 1; }
[[ -n "$blocked_by" ]] || { echo "--blocked-by is required" >&2; exit 1; }
[[ -n "$why_file" && -s "$why_file" ]] || { echo "--why-file must name a non-empty file" >&2; exit 1; }
(( ${#unblock[@]} )) || { echo "--unblock is required: the dependency work that resolves the blocker" >&2; exit 1; }
[[ -n "$found_by" ]] || { echo "--found-by is required" >&2; exit 1; }
for step in "${unblock[@]}"; do
  if [[ "$step" =~ ^[Bb]ump[[:space:]] || "$step" =~ ^[Cc]lose\ this\ Issue ]]; then
    echo "--unblock lists only the dependency work: \"Close this Issue.\" and \"Bump $package.\" are added" >&2
    exit 1
  fi
done

# Already blocked?
needle="\"package\":\"$package\""
existing="$(gh issue list -R "$dist_repo" --label update-blocked --state open --limit 200 --json url,body |
  jq -r --arg needle "$needle" '.[] | select(.body | contains($needle)) | .url' | head -n 1)"
[[ -z "$existing" ]] || { echo "$package is already blocked by $existing" >&2; exit 1; }

# The version in ports, for the table.
ports="$("$here/ports_dir.sh")"
git -C "$ports" fetch -q --no-write-fetch-head origin
current_cygport="$(git -C "$ports" ls-tree --name-only origin/master "$package/" | grep '\.cygport$' || true)"
[[ -n "$current_cygport" ]] || { echo "No .cygport for $package on $ports_repo master" >&2; exit 1; }
current="$(basename "$current_cygport" .cygport)"
current="${current%-*}"
current="${current#"$package"-}"

branch="dorgann/$package-$version"
remote_sha="$(git -C "$ports" ls-remote --heads origin "$branch" | cut -f1)"
pr="$(gh pr list -R "$ports_repo" --head "$branch" --state open --json number --jq '.[0].number // empty')"

# A local branch with commits GitHub's lacks would lose them: refuse
# before changing anything. The bot squashes and force-pushes the branch
# on every run, so a local branch that was pushed is seldom an ancestor
# of GitHub's; what tells unpushed work is a local commit newer than
# GitHub's tip (the squash comes after whatever was pushed before it).
local_sha="$(git -C "$ports" rev-parse -q --verify "refs/heads/$branch" || true)"
delete_local=""
if [[ -n "$local_sha" ]]; then
  if [[ -n "$remote_sha" ]] && git -C "$ports" cat-file -e "$remote_sha^{commit}" 2>/dev/null; then
    remote_time="$(git -C "$ports" log -1 --format=%ct "$remote_sha")"
    newer="$(git -C "$ports" log --format='%ct %h %s' "origin/master..$local_sha" |
      awk -v t="$remote_time" '$1 > t { $1 = ""; sub(/^ /, ""); print }')"
  elif [[ -n "$remote_sha" ]]; then
    echo "GitHub's $branch (${remote_sha:0:7}) isn't fetched in $ports -- can't compare the local branch" >&2
    exit 1
  else
    newer="$(git -C "$ports" log --format='%h %s' "origin/master..$local_sha")"
  fi
  if [[ -n "$newer" ]]; then
    echo "local $branch has commits GitHub's lacks -- push or drop them first:" >&2
    printf '  %s\n' "$newer" >&2
    exit 1
  fi
  delete_local=1
  if git -C "$ports" worktree list --porcelain | grep -qx "branch refs/heads/$branch"; then
    echo "$branch is checked out in a worktree -- remove it first (worktree.sh --remove)" >&2
    exit 1
  fi
fi

title="$package: update blocked by $blocked_by"
found_line="Found by: $found_by"
[[ "$found_line" == *. ]] || found_line+="."
[[ -n "$pr" ]] && found_line+=" The draft PR $ports_repo#$pr was closed."

body="$(
  printf '<!-- dorgann-meta: {"package":"%s"} -->\n\n' "$package"
  printf '| Field      | Value |\n|------------|-------|\n'
  printf '| Package    | %s |\n| Current    | %s |\n| Blocked by | %s |\n\n' "$package" "$current" "$blocked_by"
  printf 'While this Issue is open, build-package refuses to bump %s (doc/spec.md 4.7). Close it once the blocker is resolved.\n\n' "$package"
  printf '## Why\n\n'
  sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' "$why_file"
  printf '\n## To unblock\n\n'
  n=0
  for step in "${unblock[@]}"; do
    n=$((n + 1))
    step="${step%.}."
    printf '%d. %s\n' "$n" "$step"
  done
  printf '%d. Close this Issue.\n%d. Bump %s.\n\n' $((n + 1)) $((n + 2)) "$package"
  printf '%s\n' "$found_line"
)"

echo "== Issue draft ($dist_repo, label update-blocked) =="
echo "Title: $title"
echo
printf '%s\n' "$body"
echo
echo "== Then =="
if [[ -n "$pr" ]]; then
  echo "close $ports_repo#$pr with the comment \"Blocked by <Issue URL>\""
else
  echo "(no open PR for $branch)"
fi
if [[ -n "$remote_sha" ]]; then
  echo "delete $branch on GitHub (${remote_sha:0:7})"
else
  echo "(no $branch on GitHub)"
fi
[[ -n "$delete_local" ]] && echo "delete $branch in $ports (${local_sha:0:7})"

if [[ -z "$apply" ]]; then
  echo
  echo "Nothing changed: rerun with --apply once the user has seen the draft."
  exit 0
fi

echo
url="$(gh issue create -R "$dist_repo" --title "$title" --label update-blocked --body "$body")"
echo "filed: $url"
if [[ -n "$pr" ]]; then
  gh pr close "$pr" -R "$ports_repo" --comment "Blocked by $url" >/dev/null
  echo "closed: $ports_repo#$pr"
fi
if [[ -n "$remote_sha" ]]; then
  gh api -X DELETE "repos/$ports_repo/git/refs/heads/$branch" >/dev/null
  echo "deleted on GitHub: $branch"
fi
if [[ -n "$delete_local" ]]; then
  git -C "$ports" branch -q -D "$branch"
  echo "deleted in $ports: $branch (was ${local_sha:0:12}; git -C \"$ports\" branch $branch $local_sha restores it)"
fi
