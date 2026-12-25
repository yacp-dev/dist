# Sourced by preflight_bump.sh and git_snapshot_bump.sh: reading a
# recipe's source and patch variables, downloading its entries, and
# applying a patch the way cygport does. The caller sets $package (the
# recipe's PN) for recipe_vars and $gpatch (GNU patch) for cygpatch.

# The variables cygport needs to place the source and the
# patches are evaluated the way cygport would see them (bin/cygport.in
# defines PN, PV as an array, P, ... before sourcing the recipe), but only
# their own assignments and those of the variables they refer to (a
# recipe's own SOME_REV in SRC_URI), not the whole recipe. Anything with a
# command substitution is left out. Prints them as assignments to eval.
recipe_vars() {
  local file="$1" ver="$2" file_pf="$3" assignments
  assignments="$(perl -0ne '
    my @all;
    while (/^(([A-Za-z_]\w*)\+?=(?:"(?:[^"\\]|\\.)*"|'\''[^'\'']*'\''|\([^)\n]*\)|(?:\$\{[^{}\n]*\}|\S)*))/mg) {
      my ($a, $name) = ($1, $2);
      push @all, [$name, $a] unless $a =~ /\$\(|`/;
    }
    my %need = map { $_ => 1 } qw(SRC_URI SRC_DIR PATCH_URI GIT_URI GIT_TAG GIT_BRANCH GIT_REV GIT_MODULE GIT_SUBDIR);
    my $more = 1;
    while ($more) {
      $more = 0;
      for (grep { $need{$_->[0]} } @all) {
        for my $ref ($_->[1] =~ /\$\{?[#!]?([A-Za-z_]\w*)/g) {
          $more = 1 unless $need{$ref}++;
        }
      }
    }
    print "$_->[1]\n" for grep { $need{$_->[0]} } @all;
  ' "$file")"
  (
    set -f
    PN="$package"
    PR="${file_pf##*-}"
    PVP=(${ver//[-._]/ })
    PV=("$ver" "${PVP[@]}")
    P="$PN-$ver"
    PVR="$ver-$PR"
    PF="$file_pf"
    PV_MAJ="${PV[1]}"
    PV_MAJ_MIN="${PV[1]}.${PV[2]:-}"
    NAME="$PN" VERSION="$ver" RELEASE="$PR"
    SRC_URI="" SRC_DIR="" PATCH_URI="" GIT_URI="" GIT_TAG="" GIT_BRANCH="" GIT_REV="" GIT_MODULE="" GIT_SUBDIR=""
    set +u
    eval "$assignments"
    for v in SRC_URI SRC_DIR PATCH_URI GIT_URI GIT_TAG GIT_BRANCH GIT_REV GIT_MODULE GIT_SUBDIR; do
      printf '%s=%q\n' "$v" "$(echo ${!v})"
    done
  )
}

# cygport's data/mirrors, default mirror of each.
mirror_url() {
  local url="$1"
  case "$url" in
    mirror://sourceforge/*) echo "https://downloads.sourceforge.net/${url#mirror://sourceforge/}" ;;
    mirror://gnu/*) echo "https://ftpmirror.gnu.org/${url#mirror://gnu/}" ;;
    mirror://savannah/*) echo "https://download.savannah.nongnu.org/releases/${url#mirror://savannah/}" ;;
    mirror://gnome/*) echo "https://download.gnome.org/${url#mirror://gnome/}" ;;
    mirror://debian/*) echo "https://deb.debian.org/debian/${url#mirror://debian/}" ;;
    mirror://*) return 1 ;;
    *) echo "$url" ;;
  esac
}

# Downloads one SRC_URI/PATCH_URI entry into a directory, honoring
# cygport's #/FILENAME fragment, and prints the local path -- or, failing
# that, why. An entry that isn't a URL is a file of the package directory,
# the third argument, and is copied from there.
fetch() {
  local entry="$1" dir="$2" local_dir="${3:-}" url name code
  if [[ "$entry" != *://* ]]; then
    [[ -n "$local_dir" && -f "$local_dir/$entry" ]] || { echo "no such file in the package dir"; return 1; }
    cp "$local_dir/$entry" "$dir/" || { echo "couldn't copy it"; return 1; }
    echo "$dir/${entry##*/}"
    return 0
  fi
  url="${entry%%#/*}"
  if [[ "$entry" == *'#/'* ]]; then name="${entry##*#/}"; else name="${url##*/}"; name="${name%%\?*}"; fi
  url="$(mirror_url "$url")" || { echo "unsupported mirror"; return 1; }
  code="$(curl -sL --retry 2 -o "$dir/$name" -w '%{http_code}' "$url")" || code="${code:-000}"
  [[ "$code" == 2* ]] || { echo "HTTP $code from $url"; return 1; }
  echo "$dir/$name"
}

# As cygpatch applies a patch: the first -pN (0..5) whose dry run
# succeeds, plain then --binary; a reverse dry run succeeding means the
# change is already in the source.
cygpatch() {
  local file="$1" label="$2" level
  for level in 0 1 2 3 4 5; do
    if "$gpatch" -N -s --dry-run -p"$level" -i "$file" &>/dev/null; then
      "$gpatch" -N -s -p"$level" --no-backup-if-mismatch -i "$file" >/dev/null
      echo "applies (-p$level): $label"
      return 0
    elif "$gpatch" -N -s --binary --dry-run -p"$level" -i "$file" &>/dev/null; then
      "$gpatch" -N -s --binary -p"$level" --no-backup-if-mismatch -i "$file" >/dev/null
      echo "applies (--binary -p$level): $label"
      return 0
    elif "$gpatch" -R -s --dry-run -p"$level" -i "$file" &>/dev/null; then
      echo "ALREADY IN SOURCE (applies in reverse, -p$level): $label -- drop it"
      return 0
    fi
  done
  echo "FAILS: $label"
  # The level whose dry run fails on the fewest hunks is the one meant.
  local best="" best_count=999999 count out
  for level in 0 1 2 3 4 5; do
    out="$("$gpatch" -N -f --dry-run -p"$level" -i "$file" 2>&1 || true)"
    grep -q "can't find file to patch\|No file to patch" <<<"$out" && continue
    count="$(grep -c 'FAILED' <<<"$out" || true)"
    if (( count < best_count )); then best="$out"; best_count="$count"; fi
  done
  [[ -n "$best" ]] && sed 's/^/    /' <<<"$best" | head -n 30
  return 0
}
