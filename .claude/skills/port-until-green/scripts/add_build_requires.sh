#!/usr/bin/env bash
# Adds packages to a recipe's BUILD_REQUIRES, in yacp's form: one package
# per tab-indented line.
#
#   - An existing BUILD_REQUIRES is first put into that form
#     (format_build_requires.sh); one that script leaves alone (a
#     comment, a quote, a substitution in it) is refused, not guessed at.
#   - A list already in C sort order gets each package at its sorted
#     place, so it stays sorted; any other list gets them at the end, its
#     own order kept.
#   - A package already listed is left where it is.
#   - A recipe without BUILD_REQUIRES gets one, sorted, after the LICENSE block
#     (LICENSE, LICENSE_SPDX, LICENSE_URI), or after DESCRIPTION when
#     there is none, with a blank line before it, where ports' recipes
#     keep it.
#
# It doesn't check that the packages exist: dep_available.sh does that,
# and Audit recipe warns about one setup couldn't install.
#
# Usage: add_build_requires.sh --file path/to/<pkg>-<ver>-<rel>.cygport PKG [PKG ...]
# Output: "added: <pkg>" or "already there: <pkg>" for each.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
file=""
pkgs=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) file="$2"; shift 2 ;;
    -*) echo "Unknown argument: $1" >&2; exit 1 ;;
    *) pkgs+=("$1"); shift ;;
  esac
done
[[ -f "$file" ]] || { echo "--file: no such file: $file" >&2; exit 1; }
(( ${#pkgs[@]} )) || { echo "no package to add" >&2; exit 1; }
for p in "${pkgs[@]}"; do
  [[ "$p" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || { echo "not a package name: $p" >&2; exit 1; }
done

if grep -qE '^BUILD_REQUIRES=' "$file"; then
  err="$(bash "$here/format_build_requires.sh" --dir "$(dirname "$file")" --file "$(basename "$file")" 2>&1 >/dev/null)" || true
  if grep -q 'Leaving BUILD_REQUIRES' <<<"$err"; then
    echo "BUILD_REQUIRES isn't a plain list ($err) -- add the packages by hand" >&2
    exit 1
  fi
fi

perl - "$file" "${pkgs[@]}" <<'EOF'
use strict; use warnings;
my ($file, @add) = @ARGV;
open my $fh, "<", $file or die "$file: $!";
my @l = <$fh>;
close $fh;

# The last line of the assignment starting at line $i (values can span
# lines; the end is the line closing its quote).
sub end_of {
  my $i = shift;
  my ($v) = $l[$i] =~ /^[A-Za-z_][A-Za-z0-9_]*=(.*)$/s;
  return $i unless defined $v && $v =~ /^"/;
  my $rest = substr($v, 1);
  while (1) {
    return $i if $rest =~ /(?<!\\)"/;
    return $i if ++$i > $#l;
    $rest = $l[$i];
  }
}

my ($start) = grep { $l[$_] =~ /^BUILD_REQUIRES=/ } 0 .. $#l;
my @have;
if (defined $start) {
  my $end = end_of($start);
  if ($l[$start] =~ /^BUILD_REQUIRES=""\s*$/) {
    @have = ();
  } elsif ($l[$start] =~ /^BUILD_REQUIRES="\s*$/ && $l[$end] =~ /^"\s*$/) {
    for my $i ($start + 1 .. $end - 1) {
      my ($p) = $l[$i] =~ /^\t(\S+)\s*$/ or die "unexpected BUILD_REQUIRES line: $l[$i]";
      push @have, $p;
    }
  } else {
    die "BUILD_REQUIRES at line " . ($start + 1) . " isn't one package per line -- add the packages by hand\n";
  }
  my $sorted = join("\0", @have) eq join("\0", sort @have);
  my @list = @have;
  for my $p (@add) {
    if (grep { $_ eq $p } @list) { print "already there: $p\n"; next }
    if ($sorted && @list) {
      my $at = 0;
      $at++ while $at < @list && $list[$at] lt $p;
      splice @list, $at, 0, $p;
    } else {
      push @list, $p;
    }
    print "added: $p\n";
  }
  splice @l, $start, $end - $start + 1, "BUILD_REQUIRES=\"\n", (map { "\t$_\n" } @list), "\"\n";
} else {
  my ($anchor) = reverse grep { $l[$_] =~ /^LICENSE(_SPDX|_URI)?=/ } 0 .. $#l;
  ($anchor) = grep { $l[$_] =~ /^DESCRIPTION=/ } 0 .. $#l unless defined $anchor;
  die "neither LICENSE nor DESCRIPTION to put BUILD_REQUIRES after -- add it by hand\n" unless defined $anchor;
  my $end = end_of($anchor);
  my %seen;
  my @list = sort grep { !$seen{$_}++ } @add;
  print "added: $_\n" for @list;
  my @block = ("BUILD_REQUIRES=\"\n", (map { "\t$_\n" } @list), "\"\n");
  # One blank line on each side, reusing one already there.
  if ($end + 1 <= $#l && $l[$end + 1] =~ /^\s*$/) {
    splice @l, $end + 1, 0, "\n", @block;
  } else {
    splice @l, $end + 1, 0, "\n", @block, "\n";
  }
}

open $fh, ">", $file or die "$file: $!";
print $fh @l;
close $fh;
EOF
