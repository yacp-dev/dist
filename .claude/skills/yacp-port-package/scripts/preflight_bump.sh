#!/usr/bin/env bash
# Bumps a package to a new version on a local dorgann/<pkg>-<ver> branch
# and checks, before any CI run, what the workflow's mechanical bump
# would get wrong: patches that no longer apply, a SOVERSION that moved,
# a LICENSE that's missing. A --version equal to master's is a rebuild
# (rebuild/gcc-rebuild): only the release is bumped, the way the
# workflow's Bump release does, and the same checks run against the
# current source -- what went stale in the recipe since it was last
# bumped doesn't surface in a green run either. Fixing those first and pushing
# the branch makes the first dispatch a branch rebuild (doc/spec.md 4.6)
# of a recipe that already accounts for them, instead of a run that
# fails on them.
#
# Steps:
#   1. A worktree <session scratchpad>/worktrees/<pkg>-<ver> (see
#      worktree_root.sh) on a new dorgann/<pkg>-<ver> branch from
#      origin/master, with the files renamed by dorgann's own
#      scripts/bump_version.sh, or bump_release.sh for a rebuild (the same
#      bump the workflow does), committed
#      as <pkg>-<ver> but NOT pushed: fixes go on top, then the caller
#      pushes and dispatches.
#      gitweb.gentoo.org URLs in the recipe are then rewritten to the
#      GitHub mirror pinned to a commit (gentoo_github_urls.sh), committed
#      as <pkg>-<ver> (take Gentoo patches from GitHub): gitweb's 503s
#      fail runs on their own.
#      git.pld-linux.org file URLs likewise (pld_github_urls.sh), as
#      <pkg>-<ver> (take PLD patches from GitHub): that gitweb serves a
#      bot challenge page instead of the file.
#      Fedora URLs on a branch are pinned to a commit (fedora_pin_urls.sh),
#      as <pkg>-<ver> (pin Fedora patch in PATCH_URI): a branch moves on.
#      Debian URLs with variables (${PN}, ${PV}, ...) are expanded to
#      literal values (debian_expand_urls.sh), as <pkg>-<ver> (expand
#      variables in Debian PATCH_URI): Debian versions rarely track PV.
#      A git recipe with neither GIT_TAG nor GIT_REV gets GIT_REV, the
#      commit its version was named from (pin_git_rev.sh), as <pkg>-<ver>
#      (pin GIT_REV): unpinned, it builds whatever HEAD is.
#   2. The new version's source, from the bumped recipe's SRC_URI (or
#      GIT_URI + GIT_TAG), unpacked into <work>/origsrc/ like cygport's
#      prep does.
#   2b. For a recipe that takes more archives than the first in SRC_URI,
#      the submodule commits among them against the ones the new tag
#      records (check_submodule_pins.sh): old ones often still build.
#   3. The patches applied the way cygport's cygpatch does (-N, -p0..5,
#      GNU patch): PATCH_URI in order in origsrc/<SRC_DIR>, then the tree
#      copied to src/ and the .src.patch applied there. Each one is
#      reported as applied, already in the source (applies in reverse:
#      drop it), or failing (rebase it). origsrc/ and src/ are left as
#      the starting point for regenerating the .src.patch.
#   4. The DLLs the current runtime packages ship (master's README file
#      list and the recipe's *_CONTENTS), next to every SOVERSION-setting
#      line in the new source's build files, with the libtool/CMake/meson
#      number worked out where it's a literal.
#   5. Whether LICENSE, LICENSE_SPDX and LICENSE_URI are set, whether LICENSE
#      is an expression publish's mksetupini accepts, whether
#      LICENSE_URI exists in the new source, and the license texts (as
#      audit_recipe.sh recognizes them) of licenses LICENSE lacks, marked
#      when added or changed since the current version, plus the ones the
#      new version dropped (the current source is downloaded for that;
#      not for a rebuild, where it's the same source).
#   6. The recipe's lines naming a versioned Python (python39-devel,
#      python39-${PN}, usr/lib/python3.9) other than the one Cygwin curr's
#      python3-devel pulls in, and python CONTENTS not pinned to it. A
#      build on a superseded Python goes green, so no run would say so.
#   6b. Whether SUMMARY is over 80 characters, and if so, the short
#      descriptions GitHub, the homepage, Debian and Repology give
#      (summary_candidates.sh). Debian's description of the whole package,
#      when it fits, is adopted and committed as <pkg>-<ver> (shorten
#      SUMMARY) (adopt_debian_summary.sh); otherwise they are candidates.
#   6c. dorgann's audit/recipe_lint.sh on the bumped recipe and the new
#      source, the same checks as Audit recipe's Recipe section (the
#      .src.patch is also searched for the version before the bump).
#   7. For a cmake recipe, the -D<VAR> it passes that no build file in the
#      patched source reads (unused_cmake_args.sh). CMake only warns about
#      them in the compile log, which nobody reads on a green run. Also
#      whether the source still needs -DCMAKE_POLICY_VERSION_MINIMUM=3.5
#      (a cmake_minimum_required below 3.5 anywhere in it), and the
#      other way round, a flag it no longer needs (cmake_min_version.sh).
#   8. BUILD_REQUIRES names that neither Cygwin curr nor dist.yacp.dev has,
#      with the ports directory that may build each.
#   9. For a version update, the BUILD_REQUIRES packages dist.yacp.dev
#      provides, with dist's version next to upstream's newest (Repology)
#      and any dorgann/<dep>-* branch: one upstream has moved past may
#      have to be ported first.
#
# Only reports, beyond the bump and the fixes committed above; nothing is
# pushed. Git snapshots (literal GIT_REV) go through git_snapshot_bump.sh
# instead.
#
# Usage:
#   preflight_bump.sh --package knot --version 3.5.2 --work /path/to/scratch/knot-3.5.2
#                     [--source URL]
# --source overrides the primary source URL, for a recipe whose SRC_URI
# comes from a cygclass (github, pypi, ...) or doesn't resolve here.
# Output: the report on stdout; the worktree path on its first line.

set -euo pipefail

ports="$("$(dirname "$0")/ports_dir.sh")"
worktrees="$("$(dirname "$0")/worktree_root.sh")"
here="$(cd "$(dirname "$0")" && pwd)"
dorgann="$(cd "$here/../../../.." && pwd)"
package=""
version=""
work=""
source_override=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --work) work="$2"; shift 2 ;;
    --source) source_override="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$package" ]] || { echo "--package is required" >&2; exit 1; }
[[ -n "$version" ]] || { echo "--version is required" >&2; exit 1; }
[[ -n "$work" ]] || { echo "--work is required" >&2; exit 1; }

# cygpatch's behavior (fuzz, -N, reverse detection) is GNU patch's;
# macOS's own patch is BSD's.
if command -v gpatch >/dev/null; then
  gpatch=gpatch
elif patch --version 2>/dev/null | grep -q 'GNU patch'; then
  gpatch=patch
else
  echo "GNU patch is required (brew install gpatch)" >&2
  exit 1
fi

# recipe_vars, mirror_url, fetch and cygpatch, shared with git_snapshot_bump.sh.
source "$here/patch_lib.sh"

# identify_license_text and friends, shared with the recipe audit.
source "$dorgann/scripts/license_text.sh"

branch="dorgann/$package-$version"
wt="$worktrees/$package-$version"

git -C "$ports" fetch -q --no-write-fetch-head origin
if git -C "$ports" ls-remote --exit-code --heads origin "$branch" >/dev/null; then
  echo "$branch already exists -- dispatching $package-$version rebuilds it" >&2
  exit 1
fi
[[ ! -e "$wt" ]] || { echo "$wt already exists -- remove it (git -C $ports worktree remove) or use it" >&2; exit 1; }
[[ ! -e "$work" ]] || { echo "$work already exists -- pick a new --work directory" >&2; exit 1; }

old_cygport="$(git -C "$ports" ls-tree --name-only origin/master "$package/" | grep '\.cygport$')" ||
  { echo "No .cygport for $package on origin/master" >&2; exit 1; }

old_pf="$(basename "$old_cygport" .cygport)"
old_version="${old_pf%-*}"
old_version="${old_version#"$package"-}"
rebuild=""
[[ "$version" == "$old_version" ]] && rebuild=1

if [[ -z "$rebuild" ]] && git -C "$ports" show "origin/master:$old_cygport" | grep -qE '^GIT_REV="?[0-9a-f]{40}"?[[:space:]]*$'; then
  echo "$package is a git snapshot (literal GIT_REV) -- use git_snapshot_bump.sh" >&2
  exit 1
fi

# 1. Bump.
mkdir -p "$worktrees"
git -C "$ports" worktree add -q -B "$branch" "$wt" origin/master
if [[ -n "$rebuild" ]]; then
  bash "$dorgann/scripts/bump_release.sh" --dir "$wt/$package" >/dev/null
else
  PATH="$here/bin:$PATH" bash "$dorgann/scripts/bump_version.sh" --dir "$wt/$package" --version "$version" >/dev/null
fi

top="$wt/$package"
cygport="$(cd "$top" && ls ./*.cygport 2>/dev/null | head -n 1)"
[[ -n "$cygport" ]] && bash "$here/format_build_requires.sh" --dir "$top" --file "${cygport#./}" >/dev/null 2>&1 || true

git -C "$wt" add -A -- "$package"
git -C "$wt" commit -q -m "$package-$version"

top="$wt/$package"
cygport="$(cd "$top" && ls ./*.cygport)"
cygport="$top/${cygport#./}"
pf="$(basename "$cygport" .cygport)"

echo "worktree: $wt"
echo "branch:   $branch (committed locally, not pushed)"
[[ -n "$rebuild" ]] && echo "rebuild:  $version is master's version -- release bumped to ${pf##*-}"
echo "work:     $work"

# 1b. gitweb.gentoo.org -> GitHub mirror, before anything downloads a
# patch: gitweb answers 503 often enough to fail a run on its own.
if grep -q 'gitweb\.gentoo\.org' "$cygport"; then
  echo
  echo "== Gentoo URLs =="
  gentoo_rc=0
  bash "$here/gentoo_github_urls.sh" --file "$cygport" 2>&1 || gentoo_rc=$?
  if ! git -C "$wt" diff --quiet -- "$package"; then
    git -C "$wt" add -A -- "$package"
    git -C "$wt" commit -q -m "$package-$version (take Gentoo patches from GitHub)"
    echo "committed: $package-$version (take Gentoo patches from GitHub)"
  fi
  (( gentoo_rc == 0 )) || echo "WARNING: some gitweb.gentoo.org URLs are left (above) -- rewrite them by hand"
fi

# 1c. git.pld-linux.org -> GitHub mirror: gitweb there serves a bot
# challenge page instead of the file, so the patch is HTML.
if grep -qE 'git\.pld-linux\.org/[^[:space:]"]*[?;&]f=' "$cygport"; then
  echo
  echo "== PLD URLs =="
  pld_rc=0
  bash "$here/pld_github_urls.sh" --file "$cygport" 2>&1 || pld_rc=$?
  if ! git -C "$wt" diff --quiet -- "$package"; then
    git -C "$wt" add -A -- "$package"
    git -C "$wt" commit -q -m "$package-$version (take PLD patches from GitHub)"
    echo "committed: $package-$version (take PLD patches from GitHub)"
  fi
  (( pld_rc == 0 )) || echo "WARNING: some git.pld-linux.org URLs are left (above) -- rewrite them by hand"
fi

# 1d. Fedora URLs on a branch (raw/rawhide/f/, blob/) -> pinned to the
# commit that serves the same file now, so the download can't change
# under the recipe. Pinning changes nothing about this build, so it is
# committed; a file Fedora changed since the recipe took it is flagged.
if grep -qE 'src\.fedoraproject\.org/rpms/[^/]+/(blob/|raw/([^/]{0,39}|[^/]*[^0-9a-f/][^/]*)/f/)' "$cygport"; then
  echo
  echo "== Fedora URLs =="
  fedora_rc=0
  fedora_out="$(bash "$here/fedora_pin_urls.sh" --file "$cygport" 2>&1)" || fedora_rc=$?
  printf '%s\n' "$fedora_out"
  if ! git -C "$wt" diff --quiet -- "$package"; then
    git -C "$wt" add -A -- "$package"
    git -C "$wt" commit -q -m "$package-$version (pin Fedora patch in PATCH_URI)"
    echo "committed: $package-$version (pin Fedora patch in PATCH_URI)"
  fi
  if grep -q 'changed since the recipe' <<<"$fedora_out"; then
    echo "WARNING: Fedora changed a file above since the recipe took it -- check it is the same patch (Patches below tells whether it applies)"
  fi
  (( fedora_rc == 0 )) || echo "WARNING: some Fedora URLs are left on a branch (above) -- pin them by hand"
fi

# 1d2. Debian URLs with variables (${PN}, ${PV}, ...) -> literal values:
# Debian versions rarely track PV, so variables break on bumps or point
# at the wrong Debian revision.
if grep -qE 'sources\.debian\.org/[^[:space:]"'\'']*\$' "$cygport"; then
  echo
  echo "== Debian URLs =="
  debian_rc=0
  bash "$here/debian_expand_urls.sh" --file "$cygport" 2>&1 || debian_rc=$?
  if ! git -C "$wt" diff --quiet -- "$package"; then
    git -C "$wt" add -A -- "$package"
    git -C "$wt" commit -q -m "$package-$version (expand variables in Debian PATCH_URI)"
    echo "committed: $package-$version (expand variables in Debian PATCH_URI)"
  fi
  (( debian_rc == 0 )) || echo "WARNING: some Debian URLs still contain variables (above) -- expand them by hand"
fi

# 1e. inherit git with neither GIT_TAG nor GIT_REV builds whatever HEAD
# is at build time: pin it to the commit the version was named from
# (pin_git_rev.sh), so the source and patch checks below read that tree.
if grep -qE '^inherit[[:space:]].*\bgit\b' "$cygport" && ! grep -qE '^GIT_(TAG|REV)=' "$cygport"; then
  echo
  echo "== Git HEAD =="
  pin_rc=0
  bash "$here/pin_git_rev.sh" --file "$cygport" 2>&1 || pin_rc=$?
  if ! git -C "$wt" diff --quiet -- "$package"; then
    git -C "$wt" add -A -- "$package"
    git -C "$wt" commit -q -m "$package-$version (pin GIT_REV)"
    echo "committed: $package-$version (pin GIT_REV)"
  fi
  case "$pin_rc" in
    0) ;;
    3) echo "WARNING: the version names no commit -- pin it by hand (pin_git_rev.sh --rev, or GIT_TAG)" ;;
    *) echo "WARNING: couldn't pin GIT_REV (above) -- pin it by hand" ;;
  esac
fi

# 2. Source, read through recipe_vars (patch_lib.sh).
eval "$(recipe_vars "$cygport" "$version" "$pf")"

inherits="$(sed -nE 's/^inherit[[:space:]]+//p' "$cygport" | tr '\n' ' ')"

mkdir -p "$work/dl" "$work/origsrc" "$work/patches"



echo
echo "== Source =="
source_ok=""
if [[ " $inherits " == *" git "* ]]; then
  [[ -n "$GIT_URI" ]] || { echo "inherit git, but GIT_URI didn't resolve"; }
  module="${GIT_MODULE:-$(basename "${GIT_URI%/}" .git)}"
  SRC_DIR="$module${GIT_SUBDIR:+/$GIT_SUBDIR}"
  if [[ -n "$GIT_REV" ]]; then
    mkdir -p "$work/origsrc/$module"
    if git -C "$work/origsrc/$module" init -q &&
       git -C "$work/origsrc/$module" fetch -q --depth 1 "$GIT_URI" "$GIT_REV" 2>"$work/dl/git-clone.log" &&
       git -C "$work/origsrc/$module" checkout -q -f FETCH_HEAD 2>>"$work/dl/git-clone.log"; then
      echo "git $GIT_URI rev $GIT_REV -> origsrc/$module"
      source_ok=1
    else
      echo "git fetch of $GIT_URI at rev $GIT_REV FAILED:"
      sed 's/^/  /' "$work/dl/git-clone.log"
    fi
  elif [[ -z "$GIT_TAG" ]]; then
    echo "inherit git without GIT_TAG (GIT_BRANCH=${GIT_BRANCH:-<default>}): the version doesn't pick the source -- check by hand"
  elif git clone -q --depth 1 --branch "$GIT_TAG" "$GIT_URI" "$work/origsrc/$module" 2>"$work/dl/git-clone.log"; then
    echo "git $GIT_URI tag $GIT_TAG -> origsrc/$module"
    source_ok=1
  else
    echo "git clone of $GIT_URI at tag $GIT_TAG FAILED (the tag may be named differently):"
    sed 's/^/  /' "$work/dl/git-clone.log"
  fi
else
  set -f
  read -r -a src_entries <<<"$SRC_URI"
  set +f
  # cygport's unpack copies a file that isn't an archive into ${SRC_DIR}
  # (`cp -t ${SRC_DIR}`), so a .src.patch hunk on it names
  # origsrc/<SRC_DIR>/<file>. Copied once SRC_DIR is known.
  plain_files=()
  [[ -n "$source_override" ]] && src_entries=("$source_override" "${src_entries[@]:1}")
  if [[ ${#src_entries[@]} -eq 0 || "${src_entries[*]}" == *'$'* ]]; then
    echo "SRC_URI didn't resolve here (inherit: ${inherits:-none}; SRC_URI='$SRC_URI') -- rerun with --source <URL>"
  else
    source_ok=1
    for entry in "${src_entries[@]}"; do
      if file="$(fetch "$entry" "$work/dl" "$top")"; then
        echo "$entry -> ${file##*/}"
        case "$file" in
          *.asc|*.md5|*.sig|*.sign) ;;
          *.tar|*.tar.*|*.tgz|*.tbz|*.tbz2|*.txz|*.zip) tar -xf "$file" -C "$work/origsrc" ;;
          *) plain_files+=("$file") ;;
        esac
      else
        echo "FAILS: $entry ($file)"
        source_ok=""
      fi
    done
  fi
  SRC_DIR="${SRC_DIR:-$package-$version}"
  if [[ ${#plain_files[@]} -gt 0 && -d "$work/origsrc/$SRC_DIR" ]]; then
    cp "${plain_files[@]}" "$work/origsrc/$SRC_DIR/"
  fi
fi
if [[ -n "$source_ok" && ! -d "$work/origsrc/$SRC_DIR" ]]; then
  echo "SRC_DIR $SRC_DIR is not in the unpacked source (top level: $(ls "$work/origsrc" | tr '\n' ' ')) -- SRC_DIR needs fixing"
  source_ok=""
fi
[[ -n "$source_ok" ]] && echo "S = origsrc/$SRC_DIR"

# 2b. Submodule archives in SRC_URI, against the tag being built.
set -f
read -r -a uri_entries <<<"$SRC_URI"
set +f
if [[ " $inherits " != *" git "* && ${#uri_entries[@]} -gt 1 ]]; then
  echo
  echo "== Submodules =="
  pins_rc=0
  pins_out="$(bash "$here/check_submodule_pins.sh" --recipe "$cygport" 2>&1)" || pins_rc=$?
  printf '%s\n' "${pins_out:-no submodules at the new tag}"
  case "$pins_rc" in
    0) ;;
    1) echo "WARNING: a submodule commit is stale (above) -- update it in the recipe" ;;
    *) echo "WARNING: couldn't check every submodule (above) -- check by hand" ;;
  esac
fi

# The current version's source too, for the license texts the new one
# adds, changes or drops (5.). Only the primary source; a --source URL
# is reused with the version swapped. Prints its $S, or nothing.
old_source() {
  local SRC_URI SRC_DIR PATCH_URI GIT_URI GIT_TAG GIT_BRANCH GIT_MODULE GIT_SUBDIR module entry file
  git -C "$ports" show "origin/master:$old_cygport" > "$work/old.cygport"
  eval "$(recipe_vars "$work/old.cygport" "$old_version" "$old_pf")"
  mkdir -p "$work/old/dl" "$work/old/origsrc"
  if [[ " $(sed -nE 's/^inherit[[:space:]]+//p' "$work/old.cygport" | tr '\n' ' ') " == *" git "* ]]; then
    [[ -n "$GIT_URI" && -n "$GIT_TAG" ]] || return 0
    module="${GIT_MODULE:-$(basename "${GIT_URI%/}" .git)}"
    git clone -q --depth 1 --branch "$GIT_TAG" "$GIT_URI" "$work/old/origsrc/$module" 2>/dev/null || return 0
    SRC_DIR="$module${GIT_SUBDIR:+/$GIT_SUBDIR}"
  else
    set -f
    entry="${SRC_URI%% *}"
    set +f
    [[ -n "$source_override" ]] && entry="${source_override//"$version"/"$old_version"}"
    [[ -n "$entry" && "$entry" != *'$'* ]] || return 0
    file="$(fetch "$entry" "$work/old/dl")" || return 0
    case "$file" in
      *.tar|*.tar.*|*.tgz|*.tbz|*.tbz2|*.txz|*.zip) tar -xf "$file" -C "$work/old/origsrc" || return 0 ;;
      *) return 0 ;;
    esac
    SRC_DIR="${SRC_DIR:-$package-$old_version}"
  fi
  [[ -d "$work/old/origsrc/$SRC_DIR" ]] && echo "$work/old/origsrc/$SRC_DIR"
  return 0
}
old_s=""
[[ -n "$source_ok" && -z "$rebuild" ]] && old_s="$(old_source)"


# 3. Patches (cygpatch, patch_lib.sh).
echo
echo "== Patches =="
if grep -qE '^(src_unpack_hook|src_patch_hook|src_patch_apply_hook)\(\)|^DISTCLEANFILES=' "$cygport"; then
  echo "note: the recipe defines $(grep -oE '^(src_unpack_hook|src_patch_hook|src_patch_apply_hook)\(\)|^DISTCLEANFILES' "$cygport" | tr '\n' ' ')-- not run here, so results may differ from cygport's"
fi
if [[ -z "$source_ok" ]]; then
  echo "skipped: no source"
else
  set -f
  read -r -a patch_entries <<<"$PATCH_URI"
  set +f
  for entry in "${patch_entries[@]}"; do
    if [[ "$entry" == *://* ]]; then
      file="$(fetch "$entry" "$work/patches")" || { echo "FAILS: PATCH_URI $entry ($file)"; continue; }
    elif [[ -f "$top/$entry" ]]; then
      file="$top/$entry"
    else
      echo "FAILS (no such file in the package dir): $entry"
      continue
    fi
    case "$file" in
      *.tar.*|*.tgz|*.tbz2) echo "skipped (patch tarball, check by hand): $entry"; continue ;;
      *.gz) gunzip -c "$file" > "${file%.gz}"; file="${file%.gz}" ;;
      *.bz2) bunzip2 -c "$file" > "${file%.bz2}"; file="${file%.bz2}" ;;
      *.xz) xz -dc "$file" > "${file%.xz}"; file="${file%.xz}" ;;
      *.zst) zstd -qdc "$file" > "${file%.zst}"; file="${file%.zst}" ;;
    esac
    (cd "$work/origsrc/$SRC_DIR" && cygpatch "$file" "PATCH_URI $entry")
  done
  [[ ${#patch_entries[@]} -eq 0 ]] && echo "no PATCH_URI"

  rsync -a --delete "$work/origsrc/" "$work/src/"
  decomposed_patch=""
  for f in "$pf.cygwin.patch" "$pf.src.patch"; do
    if [[ -f "$top/$f" ]]; then
      if [[ "$f" == "$pf.src.patch" ]] && python3 "$here/decompose_patch.py" --patch "$top/$f" --check-only 2>/dev/null; then
        decomposed="$(python3 "$here/decompose_patch.py" \
          --patch "$top/$f" \
          --dest "$top" \
          --cygport "$cygport" \
          --apply-to "$work/src/$SRC_DIR" \
          --apply-to "$work/origsrc/$SRC_DIR" \
          --drop-patch 2>/dev/null)"
        git -C "$wt" add -A -- "$package"
        git -C "$wt" commit -q -m "$package-$version (decompose $f into SRC_URI)"
        echo "decomposed into SRC_URI: $f (only new files; cygport would misapply at -p0) -> added $decomposed to SRC_URI, dropped $f"
        decomposed_patch="$f"
      else
        (cd "$work/src/$SRC_DIR" && cygpatch "$top/$f" "$f")
      fi
    fi
  done
  [[ -f "$top/$pf.src.patch" || -f "$top/$pf.cygwin.patch" || -n "$decomposed_patch" ]] || echo "no .src.patch"
  echo "(origsrc/ has PATCH_URI applied, src/ also the .src.patch where it applied)"
fi

# 4. SOVERSION.
echo
echo "== SOVERSION =="
echo "current DLLs (master README file list):"
git -C "$ports" show "origin/master:$package/README" 2>/dev/null |
  grep -oE 'usr/bin/cyg[^[:space:]]*\.dll' | sort -u | sed 's/^/  /' || true
# *_CONTENTS, one line each (they're usually spread over several).
contents="$(perl -0ne 'while (/^(\w+_CONTENTS)="([^"]*)"/mg) { my ($n, $v) = ($1, $2); $v =~ s/\s+/ /g; $v =~ s/^ | $//g; print "$n=\"$v\"\n" }' "$cygport")"
echo "CONTENTS naming usr/bin in the recipe:"
grep 'usr/bin' <<<"$contents" | sed 's/^/  /' || echo "  (none)"
grep -E '^lib' <<<"$contents" | grep -vE '_(devel|doc)_CONTENTS=' |
  grep -E 'usr/bin(/\*\.dll|/)?["[:space:]]' >/dev/null &&
  echo "  -> a runtime package's DLL isn't pinned: pin it to usr/bin/cyg*-N.dll"
if [[ -n "$source_ok" ]]; then
  echo "SOVERSION settings in the new source (vendored/test dirs left out):"
  (cd "$work/origsrc/$SRC_DIR" &&
    grep -rnE --include='CMakeLists.txt' --include='*.cmake' --include='meson.build' \
      --include='configure.ac' --include='configure.in' --include='Makefile.am*' --include='*.pro' \
      -e 'SOVERSION|soversion|-version-info|-release [^ ]|LT_(CURRENT|REVISION|AGE|VERSION)|_(CURRENT|AGE|SO_?VERSION|ABI_VERSION)[[:space:]]*[=,(]|^[[:space:]]*VERSION[[:space:]]*=' . 2>/dev/null |
    grep -vE '^\./(third_party|thirdparty|vendor|external|extern|deps|3rdparty|test|tests)/' |
    head -n 40 | sed 's/^/  /' | grep . ||
    echo "  (none found: upstream sets no SOVERSION, or sets it somewhere else)") || true
  # A literal libtool -version-info C:R:A gives cyg<name>-(C-A).dll.
  (cd "$work/origsrc/$SRC_DIR" &&
    grep -rhoE --include='Makefile.am*' -e '-version-info[[:space:]]+[0-9]+:[0-9]+:[0-9]+' . 2>/dev/null |
    sort -u | while read -r _ cra; do
      IFS=: read -r c _ a <<<"$cra"
      echo "  libtool -version-info $cra -> DLL suffix -$((c - a))"
    done) || true
fi
# An override in the recipe or the .src.patch decides the DLL name instead
# of upstream's.
overrides="$(cat "$cygport" "$top/$pf.src.patch" 2>/dev/null |
  grep -nE '^\+?.*(SOVERSION|soversion|-version-info)' | grep -vE '^[0-9]+:-' || true)"
if [[ -n "$overrides" ]]; then
  echo "SOVERSION in the recipe / .src.patch (an override to check against upstream's):"
  sed 's/^[0-9]*:/  /' <<<"$overrides"
fi

# 5. LICENSE.
echo
echo "== LICENSE =="
for v in LICENSE LICENSE_SPDX LICENSE_URI; do
  grep -qE "^$v=" "$cygport" && echo "$v set" || echo "$v MISSING"
done
# publish's mksetupini refuses the whole dist over a LICENSE that isn't an
# SPDX expression it parses (check_license_expression.sh), after a green build.
license_expr="$(sed -nE 's/^LICENSE="?([^"]*)"?$/\1/p' "$cygport")"
if [[ -n "$license_expr" ]]; then
  le_rc=0
  le_out="$(bash "$dorgann/scripts/check_license_expression.sh" "$license_expr")" || le_rc=$?
  case "$le_rc" in
    0) echo "LICENSE \"$license_expr\" is accepted by mksetupini" ;;
    1) echo "LICENSE \"$license_expr\" is NOT accepted by mksetupini (publish would fail): $le_out" ;;
    *) echo "LICENSE can't be checked against mksetupini (pip install license-expression)" ;;
  esac
fi
license_uri="$(sed -nE 's/^LICENSE_URI="?([^"]*)"?$/\1/p' "$cygport")"
if [[ -n "$license_uri" && "$license_uri" != *://* && -n "$source_ok" ]]; then
  [[ -e "$work/origsrc/$SRC_DIR/$license_uri" ]] &&
    echo "LICENSE_URI $license_uri exists in the new source" ||
    echo "LICENSE_URI $license_uri is NOT in the new source"
fi

# License texts whose license LICENSE doesn't include, marked when the
# new version added or changed them since the current one, and the ones
# it dropped (a license LICENSE may no longer need). A vendored library's
# text counts only if the build compiles what it covers (yacp-port-package's
# "Missing LICENSE"), which only the build files tell: a vendored library
# can be compiled for releases before the recipe's LICENSE said so.
# Unrecognized texts below the top level are
# left out, as audit_recipe.sh does: at that depth LICENSE* matches
# source files too.
license_texts() {
  local root="$1" f rel ids
  while IFS= read -r -d '' f; do
    rel="${f#"$root"/}"
    ids="$(identify_license_text "$f" | sort -u | tr '\n' ' ')"
    ids="${ids% }"
    [[ -z "$ids" && "$rel" == */* ]] && continue
    printf '%s\t%s\n' "$rel" "${ids:-unrecognized}"
  done < <(license_text_files "$root")
}
if [[ -n "$source_ok" ]]; then
  license="$(sed -nE 's/^LICENSE="?([^"]*)"?$/\1/p' "$cygport")"
  declare -A recipe_base=() old_texts=()
  while IFS=$'\t' read -r _ id; do
    recipe_base["$(license_base "$id")"]=1
  done < <(printf 'recipe\t%s\n' "$license" | spdx_ids)
  license_texts "$work/origsrc/$SRC_DIR" > "$work/license-texts.new"
  if [[ -n "$old_s" ]]; then
    license_texts "$old_s" > "$work/license-texts.old"
    while IFS=$'\t' read -r rel ids; do
      old_texts["$rel"]="$ids"
    done < "$work/license-texts.old"
  elif [[ -z "$rebuild" ]]; then
    echo "(the $old_version source didn't download: nothing marked new or gone)"
  fi
  lacking=""
  while IFS=$'\t' read -r rel ids; do
    missing=""
    for id in $ids; do
      [[ "$id" == unrecognized || -n "${recipe_base[$(license_base "$id")]:-}" ]] || missing+=" $id"
    done
    mark=""
    if [[ -n "$old_s" ]]; then
      if [[ -z "${old_texts[$rel]+x}" ]]; then
        mark=" (new since $old_version)"
      elif [[ "${old_texts[$rel]}" != "$ids" ]]; then
        mark=" (changed since $old_version, was ${old_texts[$rel]})"
      fi
      unset 'old_texts[$rel]'
    fi
    if [[ -n "$missing" ]]; then
      lacking+="  $rel$mark: $ids -- LICENSE lacks${missing}"$'\n'
    elif [[ "$ids" == unrecognized ]]; then
      lacking+="  $rel$mark: unrecognized -- read it"$'\n'
    fi
  done < "$work/license-texts.new"
  if [[ -n "$lacking" ]]; then
    echo "license texts of licenses LICENSE doesn't include (one counts only if the build compiles what it covers -- see the build files):"
    printf '%s' "$lacking"
  else
    echo "every recognized license text's license is in LICENSE"
  fi
  for rel in "${!old_texts[@]}"; do
    echo "  $rel (gone since $old_version): ${old_texts[$rel]} -- check LICENSE still needs it"
  done
fi

# 6. Python. Cygwin curr's default Python is what python3-devel depends
# on (python312-devel at the time of writing); anything older in the
# recipe builds fine, so only this tells.
echo
echo "== Python =="
if ! grep -q 'python' "$cygport"; then
  echo "the recipe doesn't name python"
else
  default_py="$(curl -sL --retry 2 https://ftp.iij.ad.jp/pub/cygwin/x86_64/setup.xz | xz -dc 2>/dev/null |
    awk '/^@ /{f=($2=="python3-devel"); next} f&&/^\[/{exit} f&&/^depends2:/{print; exit}' |
    grep -oE 'python3[0-9]+-devel' | head -n 1)" || true
  default_py="${default_py%-devel}"
  if [[ -z "$default_py" ]]; then
    echo "couldn't read python3-devel's dependency from Cygwin's setup.xz -- check by hand"
  else
    default_dotted="3.${default_py#python3}"
    echo "Cygwin curr's python3-devel: $default_py"
    # pythonNN / python3.N, as package names, variable names or paths.
    stale="$(grep -nE 'python3\.?[0-9]+' "$cygport" | while IFS= read -r line; do
      for v in $(grep -oE 'python3\.?[0-9]+' <<<"${line#*:}" | sed -E 's/python3\.?/3/'); do
        if [[ "$v" != "${default_py#python}" ]]; then echo "  $line"; break; fi
      done
    done)" || true
    if [[ -n "$stale" ]]; then
      echo "lines naming another Python:"
      printf '%s\n' "$stale"
      echo "  -> switch to python3-devel and $default_py-\${PN} (its *_CONTENTS/*_SUMMARY too, no OBSOLETES)"
    else
      echo "no other Python named"
    fi
    if grep -E 'usr/lib/python3(\*|/|["[:space:]])' <<<"$contents" >/dev/null; then
      echo "  -> a python package's CONTENTS isn't pinned: pin it to usr/lib/python$default_dotted"
    fi
  fi
fi

# 6b. SUMMARY: over 80 characters, the short descriptions upstream and the
# distros give (summary_candidates.sh); Debian's whole-package one is
# adopted and committed, the rest left for the user (adopt_debian_summary.sh).
echo
echo "== SUMMARY =="
summary_rc=0
bash "$here/adopt_debian_summary.sh" --recipe "$cygport" --package "$package" || summary_rc=$?
if ! git -C "$wt" diff --quiet -- "$package"; then
  git -C "$wt" add -A -- "$package"
  git -C "$wt" commit -q -m "$package-$version (shorten SUMMARY)"
  echo "committed: $package-$version (shorten SUMMARY)"
fi
case "$summary_rc" in
  0|3) ;;
  *) echo "couldn't check SUMMARY -- check by hand" ;;
esac

# 6c. What ports' recipes keep a certain way and no build checks: the
# same audit/recipe_lint.sh as Audit recipe's Recipe section, so these
# are fixed before the first run rather than warned about after it.
echo
echo "== Recipe lint =="
lint_args=(--recipe "$cygport")
[[ -z "$rebuild" ]] && lint_args+=(--old-version "$old_version")
[[ -n "$source_ok" && -d "$work/src/$SRC_DIR" ]] && lint_args+=(--source "$work/src/$SRC_DIR")
if lint_out="$(bash "$dorgann/scripts/audit/recipe_lint.sh" "${lint_args[@]}" 2>&1)"; then
  lint_warn="$(awk -F'\t' '$1 == "warn" { print "WARNING: " $2 }' <<<"$lint_out")"
  if [[ -n "$lint_warn" ]]; then
    printf '%s\n' "$lint_warn"
  else
    echo "no findings"
  fi
else
  echo "recipe_lint.sh failed -- check by hand:"
  sed 's/^/  /' <<<"$lint_out"
fi

# 7. CMake options, read against src/ so that a variable only the
# .src.patch reads (e.g. -DSOVERSION) counts as read.
if [[ " $inherits " == *" cmake "* ]]; then
  echo
  echo "== CMake options =="
  if [[ -z "$source_ok" ]]; then
    echo "skipped: no source"
  else
    unused="$(bash "$here/unused_cmake_args.sh" --recipe "$cygport" --source "$work/src/$SRC_DIR" ${old_s:+--old-source "$old_s"})"
    if [[ -n "$unused" ]]; then
      echo "-D variables no build file reads (a name built from other variables doesn't show here):"
      sed 's/^/  /' <<<"$unused"
    else
      echo "every -D variable is read by a build file"
    fi
    echo
    echo "CMAKE_POLICY_VERSION_MINIMUM (CMake 4 refuses a minimum below 3.5):"
    bash "$here/cmake_min_version.sh" --recipe "$cygport" --source "$work/src/$SRC_DIR" | sed 's/^/  /'
  fi
fi

# 7b. gettext.
# - autotools: cygport's autotools cygclass copies
#   /usr/share/gettext/config.rpath when configure.ac mentions one of these
#   macros, so a missing gettext-devel fails `cygport compile` on the first
#   run. It greps the text, so a macro in a comment or inside m4_ifdef counts
#   too (e.g. `#AM_ICONV`), and that is what is matched here. Read against
#   src/ (the .src.patch may add the macro itself).
#   With gettext-devel installed, autopoint also runs when configure.ac has
#   AM_GNU_GETTEXT_VERSION, and it stops on an optional (m4_ifdef) or old
#   AM_GNU_GETTEXT without `external` (autopoint 0.26).
# - cmake: find_package(Gettext/Xgettext) and GETTEXT_PROCESS_PO_FILES /
#   GETTEXT_CREATE_TRANSLATIONS invoke msgfmt/xgettext from the `gettext`
#   package. When missing, CMake often skips translations quietly instead of
#   failing the build.
if [[ -n "$source_ok" ]]; then
  build_requires_gettext="$(perl -0ne '
    while (/^BUILD_REQUIRES\+?=(?:"((?:[^"\\]|\\.)*)"|'\''([^'\'']*)'\''|(\S*))/mg) {
      print(($1 // $2 // $3), "\n");
    }' "$cygport" | tr -s ' \t' '\n\n')"
  gettext_printed=""

  if [[ -f "$work/src/$SRC_DIR/configure.ac" ]]; then
    configure_ac="$work/src/$SRC_DIR/configure.ac"
    gettext_macros="$(grep -oE 'AM_GNU_GETTEXT_VERSION|AM_GNU_GETTEXT|AM_ICONV|AC_GGZ_INTL' "$configure_ac" |
      grep -vx 'AM_GNU_GETTEXT_VERSION' | sort -u | paste -sd' ' -)" || true
    autopoint_version="$(grep -c 'AM_GNU_GETTEXT_VERSION' "$configure_ac" || true)"
    if [[ -n "$gettext_macros" || "$autopoint_version" != 0 ]]; then
      echo
      echo "== gettext =="
      gettext_printed=1
      echo "configure.ac mentions: ${gettext_macros:-(only AM_GNU_GETTEXT_VERSION)} (comments and m4_ifdef included: cygport greps the text)"
      grep -nE 'AM_GNU_GETTEXT|AM_ICONV|AC_GGZ_INTL' "$configure_ac" | sed 's/^/  configure.ac:/'
      if [[ -d "$work/src/$SRC_DIR/po" ]]; then
        echo "po/ exists: the source uses gettext for real"
      else
        echo "no po/ directory"
      fi
      if grep -qx 'gettext-devel' <<<"$build_requires_gettext"; then
        echo "gettext-devel is in BUILD_REQUIRES"
      else
        echo "  -> add gettext-devel to BUILD_REQUIRES (cygport copies /usr/share/gettext/config.rpath for it)"
      fi
      if [[ "$autopoint_version" != 0 ]]; then
        echo "  -> AM_GNU_GETTEXT_VERSION: autopoint runs with gettext-devel installed and may stop (\"AM_GNU_GETTEXT without 'external' argument is no longer supported\"); if the source doesn't really use gettext (no po/), the .src.patch removes the gettext block from configure.ac, and gettext-devel stays only for config.rpath while a macro (even in a comment) remains"
      fi
    fi
  fi

  cmake_gettext_hits="$(find "$work/src/$SRC_DIR" -maxdepth 3 -type f \( -name 'CMakeLists.txt' -o -name '*.cmake' \) \
    ! -path '*/3rdparty/*' ! -path '*/vendor/*' ! -path '*/vendored/*' ! -path '*/third_party/*' \
    -exec grep -nHiE 'find_package[[:space:]]*\([[:space:]]*(Gettext|Xgettext)\b|GETTEXT_(PROCESS_PO_FILES|CREATE_TRANSLATIONS)\b' {} + 2>/dev/null |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' |
    sed "s|^$work/src/$SRC_DIR/|  |" | head -n 10)" || true
  if [[ -n "$cmake_gettext_hits" ]]; then
    if [[ -z "$gettext_printed" ]]; then
      echo
      echo "== gettext =="
      gettext_printed=1
    fi
    echo "CMake build files use Gettext:"
    echo "$cmake_gettext_hits"
    if [[ -d "$work/src/$SRC_DIR/po" ]] || find "$work/src/$SRC_DIR" -maxdepth 3 -name '*.po' -print -quit 2>/dev/null | grep -q .; then
      echo "po/ or *.po files exist: translations are built when gettext is installed"
    else
      echo "no po/ or *.po files found"
    fi
    if grep -qx 'gettext' <<<"$build_requires_gettext"; then
      echo "gettext is in BUILD_REQUIRES"
    elif grep -qx 'gettext-devel' <<<"$build_requires_gettext"; then
      echo "gettext-devel is in BUILD_REQUIRES (note: Audit prefers \`gettext\` when only msgfmt/xgettext commands are used)"
    else
      echo "  -> add gettext to BUILD_REQUIRES (CMake uses msgfmt/xgettext to build translations)"
    fi
  fi
fi

# 8. BUILD_REQUIRES that nothing provides. setup only warns about a name
# neither the Cygwin mirror nor dist.yacp.dev has, and the run then stops
# at Verify extra dependencies: a ports recipe nobody published, or a
# package gone from the mirror, shows here first. [test] versions aren't
# installed, so they don't count.
build_requires="$(perl -0ne '
  while (/^BUILD_REQUIRES\+?=(?:"((?:[^"\\]|\\.)*)"|'\''([^'\'']*)'\''|(\S*))/mg) {
    print(($1 // $2 // $3), "\n");
  }' "$cygport" | tr -s ' \t\n' '\n' | grep -v '^\$' | grep -v '^$' | sort -u)" || true
dist_ini="$(curl -sfL --retry 2 https://dist.yacp.dev/x86_64/setup.ini)" || dist_ini=""
echo
echo "== Unavailable BUILD_REQUIRES =="
# The mirror now and then serves a truncated setup.xz: retry.
cygwin_ini=""
for _ in 1 2 3; do
  cygwin_ini="$(curl -sfL https://ftp.iij.ad.jp/pub/cygwin/x86_64/setup.xz | xz -dc 2>/dev/null)" && [[ -n "$cygwin_ini" ]] && break
  cygwin_ini=""; sleep 5
done
if [[ -z "$build_requires" ]]; then
  echo "no BUILD_REQUIRES"
elif [[ -z "$cygwin_ini" || -z "$dist_ini" ]]; then
  echo "couldn't read the Cygwin mirror's or dist.yacp.dev's package list -- check by hand (dep_available.sh)"
else
  # Names of packages with a curr version in either list.
  available="$(printf '%s\n%s\n' "$cygwin_ini" "$dist_ini" | awk '
    /^@ / { pkg = $2; curr = 1; next }
    /^\[/ { curr = 0 }
    curr && /^version:/ { print pkg }')"
  ports_dirs="$(git -C "$ports" ls-tree -d --name-only origin/master)"
  unavailable=""
  while read -r dep; do
    if [[ "$dep" == *'$'* ]]; then
      echo "$dep: has a variable -- check by hand"
      continue
    fi
    grep -qxF -- "$dep" <<<"$available" && continue
    unavailable=1
    line="$dep: neither Cygwin curr nor dist.yacp.dev has it"
    # libfoo++7-devel -> foo: the ports directory that may build it.
    stem="${dep%-devel}"; stem="$(sed -E 's/[0-9_.]+$//; s/\+\+$//' <<<"$stem")"
    dir="$(grep -ixF -e "$stem" -e "${stem#lib}" <<<"$ports_dirs" | head -n 1)" || dir=""
    [[ -n "$dir" ]] && line+="; ports has $dir/ (if it builds this package, it isn't published)"
    echo "$line"
  done <<<"$build_requires"
  if [[ -n "$unavailable" ]]; then
    echo "  -> don't dispatch: the run would stop at Verify extra dependencies (see Step 1b)"
  else
    echo "Cygwin curr or dist.yacp.dev has each BUILD_REQUIRES package"
  fi
fi

# 9. yacp dependencies. A BUILD_REQUIRES package that dist.yacp.dev
# provides was ported by us, so it's only as new as our last port of it.
# Where upstream has released since, the new version of this package may
# well need it (a lockstep release, or a raised minimum in the build files),
# and building against the old
# one costs a run, or builds green against the wrong one. Not for a
# rebuild: the version's dependencies were met when it was last built.
if [[ -z "$rebuild" ]]; then
  echo
  echo "== yacp dependencies =="
  if [[ -z "$dist_ini" ]]; then
    echo "couldn't read dist.yacp.dev's setup.ini -- check by hand"
  elif [[ -z "$build_requires" ]]; then
    echo "no BUILD_REQUIRES"
  else
    # "<binary pkg> <curr version> <source pkg>" for each BUILD_REQUIRES
    # entry dist provides; the source package is the release/ directory.
    provided="$(awk -v want="$(tr '\n' ' ' <<<"$build_requires")" '
      BEGIN { n = split(want, w, " "); for (i = 1; i <= n; i++) wanted[w[i]] = 1 }
      /^@ / { pkg = $2; ver = ""; done = 0; next }
      /^\[/ { done = 1 }
      !done && /^version:/ && ver == "" { ver = $2 }
      !done && /^install:/ && (pkg in wanted) { split($2, p, "/"); print pkg, ver, p[3]; done = 1 }
    ' <<<"$dist_ini")"
    if [[ -z "$provided" ]]; then
      echo "no BUILD_REQUIRES package comes from dist.yacp.dev"
    else
      behind=""
      while read -r src; do
        bins="$(awk -v s="$src" '$3 == s { printf "%s%s", sep, $1; sep = ", " }' <<<"$provided")"
        dist_ver="$(awk -v s="$src" '$3 == s { v = $2; sub(/-[^-]*$/, "", v); print v; exit }' <<<"$provided")"
        ports_cygport="$(git -C "$ports" ls-tree --name-only origin/master "$src/" | grep '\.cygport$' | head -n 1)" || ports_cygport=""
        ports_ver="$(basename "$ports_cygport" .cygport)"; ports_ver="${ports_ver%-*}"; ports_ver="${ports_ver#"$src"-}"
        repology="$(tr '[:upper:]' '[:lower:]' <<<"$src")"
        sleep 1  # Repology asks for at most one request a second
        newest="$(curl -sL --retry 2 "https://repology.org/api/v1/project/$repology" |
          perl -MJSON::PP -0e 'my $d = eval { decode_json(<STDIN>) } || []; @$d or exit; my %v; $v{$_->{version}} = 1 for grep { $_->{status} eq "newest" } @$d; print %v ? join("\n", keys %v) : "-"' |
          sort -V | tail -n 1)" || newest=""
        branches="$(git -C "$ports" ls-remote --heads origin "dorgann/$src-*" | sed 's|.*refs/heads/||' | tr '\n' ' ')"
        line="$src ($bins): dist $dist_ver"
        [[ -n "$ports_ver" && "$ports_ver" != "$dist_ver" ]] && line+=", ports master $ports_ver (not published)"
        if [[ -z "$newest" ]]; then
          line+=", no Repology project '$repology' (it may go by another name) -- check upstream by hand"
        elif [[ "$newest" == "-" ]]; then
          line+=", Repology's '$repology' marks no version newest -- check upstream by hand"
        else
          line+=", upstream $newest"
          if [[ "$(printf '%s\n%s\n' "$dist_ver" "$newest" | sort -V | tail -n 1)" != "$dist_ver" ]]; then
            line+="  <- BEHIND"
            behind=1
          fi
        fi
        [[ -n "$branches" ]] && line+="; branches: $branches"
        echo "$line"
      done < <(awk '{ print $3 }' <<<"$provided" | sort -u)
      if [[ -n "$behind" ]]; then
        echo "  -> a dependency marked BEHIND may be what $package-$version needs (a lockstep release, a raised"
        echo "     minimum version in its build files, NEWS): if so, port it first, before dispatching this one"
      fi
    fi
  fi
fi

# 10. Known check issues (recent merged PRs' `cygport check result`
# comments). Knowing a test already hung on an earlier version saves
# repeating a `-f check_timeout_minutes=` probe.
echo
echo "== Known check issues =="
if command -v gh >/dev/null 2>&1; then
  pr_notes="$(gh pr list -R yacp-dev/ports --state merged --search "$package- in:title" --limit 3 --json number,url,title --jq '.[] | "\(.number)\t\(.url)\t\(.title)"' 2>/dev/null || true)"
  found_pr_check=""
  if [[ -n "$pr_notes" ]]; then
    while IFS=$'\t' read -r pr_num pr_url pr_title; do
      [[ -n "$pr_num" ]] || continue
      comment_head="$(gh pr view "$pr_num" -R yacp-dev/ports --json comments --jq '[.comments[].body | select(contains("cygport check` result") or contains("cygport check result"))] | last // empty' 2>/dev/null | head -n 5 || true)"
      if [[ -n "$comment_head" ]]; then
        found_pr_check=1
        echo "previous PR #$pr_num ($pr_title) $pr_url:"
        sed 's/^/  /' <<<"$comment_head"
      fi
    done <<<"$pr_notes"
  fi
  if [[ -z "$found_pr_check" ]]; then
    echo "no recent merged PR check-failure comments"
  fi
fi
