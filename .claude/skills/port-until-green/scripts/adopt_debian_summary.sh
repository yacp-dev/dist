#!/usr/bin/env bash
# Shortens a SUMMARY over 80 characters to Debian's description of the
# package, when Debian has one that fits and describes the package as a
# whole (SKILL.md, Step 1b "SUMMARY"); otherwise changes nothing and
# leaves the choice to the user.
#
# From summary_candidates.sh's Debian lines (debian/control of the newest
# source package), in this order:
#   1. the binary package named like the source package, if its
#      description fits;
#   2. else the descriptions of all its binary packages with their role
#      taken off -- a "-dev"/"-doc"/"-dbg"/"-data"/"-common" package's
#      or a language binding's ("python3-foo", "libfoo-perl", ...), and a
#      trailing ", development files", " - shared library",
#      " (documentation)" and the like -- when what is left is one text
#      that fits (libfoo-dev "Foo library, development files" and libfoo1
#      "Foo library, shared library" give "Foo library").
# The text gets a capital first letter and goes into SUMMARY="..."; the
# other *_SUMMARY variables built on ${SUMMARY} follow it. Only a
# single-line SUMMARY="..." is rewritten.
#
# Usage: adopt_debian_summary.sh --recipe F [--package P] [--debian NAME] [--dry-run]
# Output: summary_candidates.sh's report, then "adopted (<source>): <text>"
# or "not adopted: <why>". Exit status 0 when SUMMARY fits or was
# adopted (or would be, with --dry-run); 3 when the user has to choose.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
recipe="" package="" debian="" dry_run=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --recipe) recipe="$2"; shift 2 ;;
    --package) package="$2"; shift 2 ;;
    --debian) debian="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -f "$recipe" ]] || { echo "--recipe: no such file: $recipe" >&2; exit 1; }
[[ -n "$package" ]] || package="$(basename "$(cd "$(dirname "$recipe")" && pwd)")"
lower="$(tr '[:upper:]' '[:lower:]' <<<"$package")"
debian="${debian:-$lower}"

report="$(bash "$here/summary_candidates.sh" --recipe "$recipe" --package "$package" --debian "$debian")"
printf '%s\n' "$report"
grep -q '^summary: .*(over ' <<<"$report" || exit 0

pick="$(DEBIAN_SRC="$debian" perl -CSD -e '
  use strict; use warnings;
  my $src = $ENV{DEBIAN_SRC};
  my @deb;
  while (<STDIN>) {
    next unless /^candidate \(Debian (\S+) \S+, \d+ chars(?:, fits)?\): (.*)$/;
    push @deb, [$1, $2];
  }
  exit 0 unless @deb;
  # 1. The binary package named like the source package.
  for (@deb) {
    my ($bin, $text) = @$_;
    if ($bin eq $src && length($text) <= 80) { print "Debian $bin\t$text\n"; exit 0 }
  }
  # 2. Every description with its role taken off.
  my $role = qr/(?:development (?:files|headers|package)|header files|headers|static librar(?:y|ies)|shared librar(?:y|ies)|runtime(?: librar(?:y|ies)| files| support)?|librar(?:y|ies)|documentation|docs|debugging symbols|debug symbols|data files|data|common files|examples|utilities|tools|(?:python ?3?|perl|ruby|tcl|java|lua|ocaml|guile|php|r) (?:bindings?|modules?|interface|library|extension))/i;
  my %texts;
  for (@deb) {
    my ($bin, $text) = @$_;
    my $t = $text;
    1 while $t =~ s/\s*(?:[,;:]|\s-+|\s\x{2013}|\s\x{2014})\s*$role\s*$//
         || $t =~ s/\s*\(\s*$role\s*\)\s*$//;
    $t =~ s/\s+$//;
    # A binding package keeps its description only when its role came off.
    my $sub = $bin =~ /-(?:dev|doc|dbg|dbgsym|data|common|examples|tests?)$/
           || $bin =~ /^(?:python3?|ruby|lua|node|golang|r-cran|php|gir1\.2)-/
           || $bin =~ /-(?:perl|java|ocaml|tcl|guile)$/;
    next if $sub && $t eq $text;
    $texts{$t}{$bin} = 1;
  }
  my @t = keys %texts;
  if (@t == 1 && length($t[0]) <= 80 && length($t[0]) > 0) {
    print "Debian " . join(",", sort keys %{$texts{$t[0]}}) . "\t$t[0]\n";
    exit 0;
  }
  print "\t" . (@t ? scalar(@t) . " different descriptions once roles are taken off" : "only subpackage descriptions") . "\n";
' <<<"$report")"

src="${pick%%$'\t'*}"
text="${pick#*$'\t'}"
if [[ -z "$pick" ]]; then
  echo "not adopted: no Debian description -- choose with the user (SKILL.md, Step 1b \"SUMMARY\")"
  exit 3
fi
if [[ -z "$src" ]]; then
  echo "not adopted: $text -- choose with the user (SKILL.md, Step 1b \"SUMMARY\")"
  exit 3
fi
text="$(perl -CSD -pe 's/^(\p{Ll})/\u$1/' <<<"$text")"
grep -qE '^SUMMARY="[^"]*"[[:space:]]*$' "$recipe" ||
  { echo "not adopted: SUMMARY isn't a single-line SUMMARY=\"...\" -- set it by hand to: $text"; exit 3; }
echo "adopted ($src): $text"
[[ -n "$dry_run" ]] && exit 0
NEW="$text" perl -CSD -pi -e '
  if (/^SUMMARY="[^"]*"\s*$/ && !$done++) {
    (my $v = $ENV{NEW}) =~ s/([\\"\$`])/\\$1/g;
    $_ = "SUMMARY=\"$v\"\n";
  }' "$recipe"
