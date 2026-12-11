# Sourced by audit_recipe.sh: the "Recipe" section, on what the
# .cygport file itself says. These checks used to be the Validate build
# step (validate_recipe.sh, which replaced `xezat validate`): the file
# has no BOM, CATEGORY is one of data/categories.yml's (xezat's list,
# copied into dorgann), HOMEPAGE and LICENSE_URI answer 200 (a HOMEPAGE
# that redirects is warned with the URL to set instead), LICENSE is set
# and an expression mksetupini accepts (check_license_expression.sh: publish
# fails on the whole dist otherwise; the LICENSE section compares it with
# the source),
# every BUILD_REQUIRES package is installed (/etc/setup/installed.db,
# overridable with AUDIT_INSTALLED_DB for tests), and PATCH_URI, *_REQUIRES
# and LICENSE are where ports' recipes keep them (audit/recipe_order.awk),
# and the rest of what audit/recipe_lint.sh checks.
#
# None of this needs the build to have got anywhere, so the section runs
# whichever step failed -- a BUILD_REQUIRES package that isn't installed
# is as likely a cause of a failed build as anything. Only LICENSE_URI as
# a path needs $S, and is skipped without it (prep never ran).
#
# Prints the section header only when there's a warning.

# Resolved now: audit_recipe.sh sources this before it cd's into the
# package directory, and a relative BASH_SOURCE wouldn't survive that.
recipe_vars_categories="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/data/categories.yml"
recipe_vars_license_check="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check_license_expression.sh"
recipe_vars_order_awk="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/recipe_order.awk"
recipe_vars_lint="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/recipe_lint.sh"

audit_recipe_vars() {
  local categories="$recipe_vars_categories" installed_db cat pkg header=0
  installed_db="${AUDIT_INSTALLED_DB:-/etc/setup/installed.db}"

  rwarn() {
    if (( ! header )); then
      say ""
      say "== Recipe =="
      header=1
    fi
    warn "$*"
  }

  # HTTP status of one GET, without following redirects; 000 when the
  # server couldn't be reached at all, which is a warning of its own --
  # the network is no reason to fail anything.
  check_url() { # <label> <url>
    local label="$1" url="$2" out code target
    out="$(curl -s -o /dev/null --max-time 30 -w '%{http_code} %{redirect_url}' "$url" 2>/dev/null)"
    code="${out%% *}"
    target="${out#* }"
    [[ "$code" == "$out" ]] && target=""
    case "${code:-000}" in
      200) ok "Recipe: $label $url answers 200" ;;
      000) rwarn "$label $url: cannot reach it" ;;
      3??)
        # Only the first hop: a chain of redirects is reported as its
        # first target.
        if [[ -n "$target" ]]; then
          rwarn "$label $url redirects ($code) to $target -- set $label to that URL"
        else
          rwarn "$label $url redirects ($code) without a Location -- check where it points and set $label to that"
        fi
        ;;
      *) rwarn "$label $url returns $code, not 200" ;;
    esac
  }

  if [[ "$(head -c 3 "$cygport_file" | od -An -tx1 | tr -d ' \n')" == efbbbf ]]; then
    rwarn "$cygport_file starts with a BOM -- remove it"
  else
    ok "Recipe: $cygport_file has no BOM"
  fi

  if [[ -z "${CATEGORY// /}" ]]; then
    rwarn "CATEGORY is not defined"
  elif [[ ! -f "$categories" ]]; then
    rwarn "$categories not found, CATEGORY can't be checked"
  else
    for cat in $CATEGORY; do
      if grep -qxF -- "- ${cat,,}" "$categories"; then
        ok "Recipe: CATEGORY $cat is in data/categories.yml"
      else
        rwarn "CATEGORY is invalid: $cat (not in data/categories.yml)"
      fi
    done
  fi

  if [[ -z "$HOMEPAGE" ]]; then
    rwarn "HOMEPAGE is not defined"
  else
    check_url HOMEPAGE "$HOMEPAGE"
  fi

  if [[ -n "$LICENSE" ]]; then
    ok "Recipe: LICENSE is set ($LICENSE)"
    local le_out le_rc=0
    le_out="$(bash "$recipe_vars_license_check" "$LICENSE")" || le_rc=$?
    case "$le_rc" in
      0) ok "Recipe: LICENSE is an expression mksetupini accepts" ;;
      1) rwarn "LICENSE is not accepted by mksetupini, so publish would fail for the whole dist: $le_out" ;;
      *) rwarn "LICENSE can't be checked against mksetupini: no python with license_expression" ;;
    esac
  else
    rwarn "LICENSE is not defined (see yacp-port-package's \"Missing LICENSE\")"
  fi

  if [[ -z "$LICENSE_URI" ]]; then
    rwarn "LICENSE_URI is not defined"
  elif [[ "$LICENSE_URI" == http://* || "$LICENSE_URI" == https://* ]]; then
    check_url LICENSE_URI "$LICENSE_URI"
  elif [[ -d "$S" ]]; then
    # LICENSE_URI may list several files, space-separated
    local lu_missing=() lu
    for lu in $LICENSE_URI; do
      [[ -e "$S/$lu" ]] || lu_missing+=("$lu")
    done
    if (( ${#lu_missing[@]} )); then
      rwarn "LICENSE_URI = ${lu_missing[*]} is not found under \$S"
    else
      ok "Recipe: LICENSE_URI = $LICENSE_URI is under \$S"
    fi
  fi

  if [[ -n "${BUILD_REQUIRES// /}" ]]; then
    if [[ ! -f "$installed_db" ]]; then
      rwarn "$installed_db not found, BUILD_REQUIRES can't be checked"
    else
      local w0=$warnings
      for pkg in $BUILD_REQUIRES; do
        awk -v want="$pkg" 'NF == 3 && $1 == want { found = 1 } END { exit !found }' "$installed_db" \
          || rwarn "BUILD_REQUIRES: $pkg is not installed -- setup couldn't install it: misspelled, or not a Cygwin package?"
      done
      (( warnings > w0 )) || ok "Recipe: all $(wc -w <<<"$BUILD_REQUIRES" | tr -d ' ') BUILD_REQUIRES package(s) are installed"
    fi
  fi

  # gitweb.gentoo.org answers 503 ("No healthy backends") often enough to
  # fail cygport prep by itself; GitHub's mirror is the
  # same repository.
  local gitweb
  while IFS= read -r gitweb; do
    [[ -n "$gitweb" ]] && rwarn "$gitweb is on gitweb.gentoo.org -- take it from the GitHub mirror, pinned to a commit (https://raw.githubusercontent.com/gentoo/gentoo/<commit>/<path>; yacp-port-package's gentoo_github_urls.sh rewrites it)"
  done < <(grep -oE 'https?://gitweb\.gentoo\.org/[^[:space:]"'\'']+' "$cygport_file" | sort -u)
  grep -q 'gitweb\.gentoo\.org' "$cygport_file" || ok "Recipe: no gitweb.gentoo.org URL"

  # git.pld-linux.org serves a bot challenge page (Anubis) instead of the
  # file, so a patch from it is HTML and fails cygport prep.
  # Only file URLs (f=): a repository link as HOMEPAGE isn't downloaded.
  local pld
  while IFS= read -r pld; do
    [[ -n "$pld" ]] && rwarn "$pld is on git.pld-linux.org -- take it from the GitHub mirror, pinned to a commit (https://raw.githubusercontent.com/pld-linux/<package>/<commit>/<file>; yacp-port-package's pld_github_urls.sh rewrites it)"
  done < <(grep -oE 'https?://git\.pld-linux\.org/[^[:space:]"'\'']+' "$cygport_file" | grep -E '[?;&]f=' | sort -u)
  grep -E 'git\.pld-linux\.org/[^[:space:]"]*[?;&]f=' "$cygport_file" >/dev/null || ok "Recipe: no git.pld-linux.org file URL"

  local misplaced w1=$warnings
  while IFS= read -r misplaced; do
    [[ -n "$misplaced" ]] && rwarn "$misplaced"
  done < <(awk -f "$recipe_vars_order_awk" "$cygport_file")
  (( warnings > w1 )) || ok "Recipe: PATCH_URI, *_REQUIRES and LICENSE are where ports' recipes keep them"

  # What ports' recipes keep a certain way and a green build doesn't
  # check (audit/recipe_lint.sh, shared with yacp-port-package's
  # preflight). $S, once prep ran, adds the doc files cygport skips.
  local lint_out kind msg lint_args=(--recipe "$cygport_file")
  [[ -n "${S:-}" && -d "$S" ]] && lint_args+=(--source "$S")
  if lint_out="$(bash "$recipe_vars_lint" "${lint_args[@]}" 2>&1)"; then
    while IFS=$'\t' read -r kind msg; do
      case "$kind" in
        warn) rwarn "$msg" ;;
        ok) ok "$msg" ;;
      esac
    done <<<"$lint_out"
  else
    rwarn "recipe_lint.sh failed: $lint_out"
  fi

  unset -f rwarn check_url
}
