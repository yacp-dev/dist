#!/usr/bin/env bash
# Checks on a .cygport (and the .src.patch next to it) that need no
# build: things ports' recipes keep a certain way, which a green build
# says nothing about. Run by audit/recipe_vars.sh (Audit recipe's Recipe
# section) and by yacp-port-package's preflight_bump.sh, so a bump hears
# about them before the first run as well as after every one.
#
#   - CYGCONF_ARGS passes --enable-maintainer-mode (a leftover of local
#     packaging; nothing needs it now)
#   - a Fedora URL on a branch (raw/rawhide/f/, raw/f42/f/) instead of a
#     commit, which moves on under the recipe, or a blob/ (HTML) one
#   - the first SRC_URI entry has a #/<name> rename, which cygport copies
#     into the README as is
#   - a DESCRIPTION line is wider than 80 columns
#   - DESCRIPTION does not end with punctuation (expected to be a sentence)
#   - SUMMARY starts with a lowercase letter (fine for a proper or
#     command name, so only a warning)
#   - a python-wheel recipe misses one of yacp's rules: one Python in
#     PYTHON_WHEEL_VERSIONS on the line before the inherit, the
#     python3-<name> meta package dropped from PKG_NAMES, the Cygwin
#     README installed in src_install, usr/share/doc/Cygwin in a CONTENTS
#   - a meson recipe references ${S}/${CHOST} (old meson.cygclass layout)
#     instead of ${S}/_build.${CHOST}
#   - src_install runs rm/cp/mv/mkdir/rmdir without `verbose`
#   - a Ninja build's own src_install calls cyginstall (the Makefile
#     install), or ninja_install/meson_install without a cd first (the
#     override replaces the cygclass's cd along with the rest)
#   - BUILD_REQUIRES names gcc-core or gcc-g++ (cygport depends on them), or
#     cmake or ninja in a recipe that inherits cmake (the cygclass brings
#     them)
#   - `verbose` on a command whose stdout is redirected or piped: the
#     command line it echoes goes there too
#   - the .src.patch records a generated file (install-sh, po/stamp-po;
#     a recorded stamp-po keeps the .mo files from being built)
#   - the .src.patch adds a line with the version in it (the bump doesn't
#     touch it, so it goes stale silently)
#   - the .src.patch creates configure.ac and Makefile.am (a build system
#     of yacp-dev's own: CMake is the way now)
#   - the .src.patch is huge (over 2000 lines or 100 files: files the
#     build generated or extracted into the source tree, which
#     DIFF_EXCLUDES should leave out), or has paths that nest the source
#     directory in itself (new files under src/<dir>/src/<dir>/...: a
#     patch that only adds files applies one level deeper on every build,
#     so it grows each run)
#   - a .pc/.pc.in yacp-dev adds (in SRC_URI or new in the .src.patch)
#     is configure_file()d (it belongs in a file(WRITE) in CMakeLists.txt)
#   - with --source: a doc file with an extension (README.md) that cygport
#     skips because the same name without one (README) exists, and DOCS
#     doesn't name it
#   - with --source: a build file passes -Wl,-z,..., which Cygwin's PE
#     linker rejects (unrecognized option '-z'). A line naming CYGWIN, or
#     one the .src.patch removes, is taken as handled; a guard elsewhere
#     (if(LINUX), a link check) is not seen, so read the line
#
# Usage:
#   recipe_lint.sh --recipe foo-1.2.3-1bl1.cygport [--source DIR] [--old-version V]
# DIR is the source tree (${S}); --old-version adds the version before a
# bump to what the .src.patch is searched for.
# Output: "warn<TAB><message>" or "ok<TAB><message>" per line. Exit 0
# unless the arguments are wrong.

set -euo pipefail

recipe="" source_dir="" old_version=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --recipe) recipe="$2"; shift 2 ;;
    --source) source_dir="$2"; shift 2 ;;
    --old-version) old_version="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
[[ -n "$recipe" && -f "$recipe" ]] || { echo "--recipe FILE is required" >&2; exit 1; }
[[ -z "$source_dir" || -d "$source_dir" ]] || source_dir=""

pkgdir="$(cd "$(dirname "$recipe")" && pwd)"
pf="$(basename "$recipe" .cygport)"
rest="${pf%-*}"
pv="${rest##*-}"

LINT_PKGDIR="$pkgdir" LINT_PV="$pv" LINT_OLD_PV="$old_version" LINT_SOURCE="$source_dir" \
  perl -CSD -Mutf8 - "$recipe" <<'EOF'
use strict; use warnings;
use File::Find;
my ($recipe) = @ARGV;
my ($pkgdir, $pv, $old_pv, $src) = @ENV{qw(LINT_PKGDIR LINT_PV LINT_OLD_PV LINT_SOURCE)};
open my $fh, "<:encoding(UTF-8)", $recipe or die "$recipe: $!";
my @lines = <$fh>;
close $fh;
chomp @lines;
my $text = join "\n", @lines;

sub warn_ { print "warn\t$_[0]\n" }
sub ok_   { print "ok\t$_[0]\n" }

# A line without its comment (a # at the start or after a blank).
sub code { my $l = shift; $l =~ s/(^|\s)#.*//; $l }

# Top-level assignments: name, operator, value, first and last line (1-based).
my @assign;
for (my $i = 0; $i < @lines; $i++) {
  next unless $lines[$i] =~ /^([A-Za-z_][A-Za-z0-9_]*)(\+?=)(.*)$/;
  my ($name, $op, $v) = ($1, $2, $3);
  my $first = $i;
  if ($v =~ /^"/) {
    my $val = substr($v, 1);
    until ($val =~ /(?<!\\)"/) {
      last if $i + 1 >= @lines;
      $i++;
      $val .= "\n" . $lines[$i];
    }
    $val =~ s/(?<!\\)".*//s;
    $v = $val;
  } else {
    $v = code($v);
  }
  push @assign, { name => $name, op => $op, value => $v, first => $first + 1, last => $i + 1 };
}
sub values_of { my $n = shift; map { $_->{value} } grep { $_->{name} eq $n } @assign }

# --enable-maintainer-mode
my @mm = grep { code($lines[$_ - 1]) =~ /--enable-maintainer-mode\b/ } 1 .. @lines;
if (@mm) {
  warn_("CYGCONF_ARGS passes --enable-maintainer-mode (line " . join(", ", @mm) . ") -- drop it: it dates from local packaging and nothing needs it now");
} else {
  ok_("Recipe: no --enable-maintainer-mode");
}

# CYGCMAKE_ARGS -D flags without :<TYPE>=.
my $cmake_args = join " ", values_of("CYGCMAKE_ARGS");
if ($cmake_args =~ /\S/) {
  my @untyped;
  for my $tok (split /\s+/, $cmake_args) {
    next unless $tok =~ /^-D([A-Za-z0-9_]+)=(.*)$/;
    push @untyped, $tok;
  }
  if (@untyped) {
    warn_("CYGCMAKE_ARGS has -D without :<TYPE>= (" . join(", ", @untyped) . ") -- include the CMake cache type, e.g. :BOOL=ON, :STRING=..., :PATH=...");
  } else {
    ok_("Recipe: CYGCMAKE_ARGS -D flags specify types");
  }
}

# Fedora URLs on a branch.
my %fed;
for my $l (@lines) {
  next if $l =~ /^\s*#/;
  while ($l =~ m{(https?://src\.fedoraproject\.org/rpms/[^/\s"]+/(raw|blob)/([^/\s"]+)/f/[^\s"#]*)}g) {
    $fed{$1} = 1 unless $2 eq "raw" && $3 =~ /^[0-9a-f]{40}$/;
  }
}
if (%fed) {
  warn_("$_ is on a Fedora branch, which moves on (or is blob/, the HTML page) -- pin it to a commit, .../raw/<commit>/f/... (yacp-port-package\x27s fedora_pin_urls.sh rewrites it)") for sort keys %fed;
} else {
  ok_("Recipe: no Fedora URL on a branch");
}

# Debian URLs with variables.
my %deb;
for my $l (@lines) {
  next if $l =~ /^\s*#/;
  while ($l =~ m{(https?://sources\.debian\.org/[^\s"#\x27]*)}g) {
    my $u = $1;
    $deb{$u} = 1 if $u =~ /\$/;
  }
}
if (%deb) {
  warn_("$_ uses variables in a Debian URL -- write literal package name and Debian version instead (yacp-port-package\x27s debian_expand_urls.sh rewrites it)") for sort keys %deb;
} else {
  ok_("Recipe: no variables in Debian URLs");
}

# First SRC_URI entry.
my ($src_uri) = map { $_->{value} } grep { $_->{name} eq "SRC_URI" && $_->{op} eq "=" } @assign;
if (defined $src_uri) {
  my ($first) = split " ", $src_uri;
  if (defined $first && $first =~ m{#/}) {
    warn_("the first SRC_URI entry $first has a #/ rename -- cygport copies it into the README as is: use the URL alone (renames are for the other entries)");
  } else {
    ok_("Recipe: the first SRC_URI entry has no #/ rename");
  }
}

# DESCRIPTION width.
for my $a (grep { $_->{name} eq "DESCRIPTION" } @assign) {
  my @wide;
  for my $n ($a->{first} .. $a->{last}) {
    (my $l = $lines[$n - 1]) =~ s/\t/        /g;
    push @wide, "$n (" . length($l) . ")" if length($l) > 80;
  }
  if (@wide) {
    warn_("DESCRIPTION is wider than 80 columns on line " . join(", ", @wide) . " -- fold it at spaces, continuation lines unindented");
  } else {
    ok_("Recipe: DESCRIPTION fits in 80 columns");
  }
  (my $desc = $a->{value}) =~ s/^\s+|\s+$//g;
  if ($desc ne "" && $desc !~ /\$\{?SUMMARY\}?/) {
    if ($desc =~ /(?:[.!?]["'\)]?|https?:\/\/\S+)$/) {
      ok_("Recipe: DESCRIPTION ends with punctuation");
    } else {
      warn_("DESCRIPTION does not end with a period -- write it as a full sentence");
    }
  }
}

# SUMMARY capital.
for my $s (values_of("SUMMARY")) {
  if ($s =~ /^\p{Ll}/) {
    warn_("SUMMARY starts with a lowercase letter (\"" . substr($s, 0, 30) . "...\") -- capitalize it, unless it is a proper or command name written that way");
  } else {
    ok_("Recipe: SUMMARY starts with a capital");
  }
}

# python-wheel.
my ($inherit_wheel) = grep { $lines[$_] =~ /^inherit\b.*\bpython-wheel\b/ } 0 .. $#lines;
if (defined $inherit_wheel) {
  my $before = $inherit_wheel > 0 ? $lines[$inherit_wheel - 1] : "";
  my $w0 = 0;
  if ($before !~ /^PYTHON_WHEEL_VERSIONS="?[0-9]+\.[0-9]+"?\s*$/) {
    warn_("python-wheel: set PYTHON_WHEEL_VERSIONS to the one default Python (\"3.12\") on the line right before `inherit python-wheel`, not a range");
    $w0++;
  }
  if ($text !~ /PKG_NAMES=\$\{PKG_NAMES\/\/python3-/) {
    warn_("python-wheel: drop the python3-<name> meta package at the end: PKG_NAMES=\${PKG_NAMES//python3-\${PYTHON_WHEEL_NAME}/}");
    $w0++;
  }
  if ($text !~ /newins\s+["]?\$\{?C\}?\/README\b/) {
    warn_("python-wheel: python-wheel installs no Cygwin README -- in src_install, insinto /usr/share/doc/Cygwin and newins \${C}/README \${PN}.README");
    $w0++;
  }
  if (!grep { $_->{name} =~ /_CONTENTS$/ && $_->{value} =~ m{usr/share/doc/Cygwin} } @assign) {
    warn_("python-wheel: no *_CONTENTS lists usr/share/doc/Cygwin (and usr/bin, if it installs console scripts)");
    $w0++;
  }
  ok_("Recipe: python-wheel recipe follows yacp's rules") unless $w0;
}

# meson build directory.
if (grep { $lines[$_] =~ /^inherit\b.*\bmeson\b/ } 0 .. $#lines) {
  my @old_meson = grep { code($lines[$_ - 1]) =~ m{\$\{?S\}?/\$\{?CHOST\}?\b} } 1 .. @lines;
  if (@old_meson) {
    warn_("meson: build directory is \${S}/_build.\${CHOST}, not \${S}/\${CHOST} (line " . join(", ", @old_meson) . ")");
  } else {
    ok_("Recipe: meson build directory is not \${S}/\${CHOST}");
  }
}

# BUILD_REQUIRES that something else already brings.
my %br = map { $_ => 1 } split " ", join(" ", values_of("BUILD_REQUIRES"));
my @brought = grep { $br{$_} } qw(gcc-core gcc-g++);
push @brought, grep { $br{$_} } qw(cmake ninja)
  if grep { code($_) =~ /^inherit\b.*\bcmake\b/ } @lines;
if (@brought) {
  warn_("BUILD_REQUIRES lists " . join(", ", @brought) . " -- drop: cygport depends on the compiler, and inherit cmake brings cmake and ninja");
} else {
  ok_("Recipe: BUILD_REQUIRES lists no compiler or build system tool already brought in");
}

# verbose with stdout redirected or piped.
my (@echoed, $joined, $start);
for my $i (0 .. $#lines) {
  $start //= $i + 1;
  $joined .= $lines[$i];
  next if $joined =~ s/\\$/ /;
  # Quoted text may hold > or |; empty it before looking.
  (my $c = $joined) =~ s/\\.//g;
  $c =~ s/'[^']*'|"[^"]*"/""/g;
  $c = code($c);
  for my $seg (split /&&|\|\||;|\bthen\b|\bdo\b|\{/, $c) {
    next unless $seg =~ /^\s*(?:(?:if|!)\s+)*verbose\s(.*)$/s;
    my $rest = $1;
    $rest =~ s{(?:1|&)?>>?\s*/dev/null\b}{}g;
    push @echoed, $start if $rest =~ /\||&>|(?<![0-9<>=&-])>(?![&(])|(?<![0-9])1>(?!&)/;
  }
  ($joined, $start) = (undef, undef);
}
if (@echoed) {
  warn_("verbose on a command with stdout redirected or piped, on line " . join(", ", @echoed) . " -- the echoed command line goes there too: drop verbose");
} else {
  ok_("Recipe: no verbose on redirected or piped output");
}

# verbose in src_install.
my ($si) = grep { $lines[$_] =~ /^src_install\s*\(\)/ } 0 .. $#lines;
if (defined $si) {
  my @bare;
  for (my $i = $si + 1; $i < @lines && $lines[$i] !~ /^\}/; $i++) {
    my $c = code($lines[$i]);
    for my $seg (split /&&|\|\||;|\bthen\b|\bdo\b/, $c) {
      push @bare, $i + 1 if $seg =~ /^\s*(rm|cp|mv|mkdir|rmdir)\s/;
    }
  }
  my %seen; @bare = grep { !$seen{$_}++ } @bare;
  if (@bare) {
    warn_("src_install runs rm/cp/mv/mkdir/rmdir without verbose on line " . join(", ", @bare) . " -- prefix them with verbose so cygport logs each");
  } else {
    ok_("Recipe: src_install prefixes file operations with verbose");
  }
}

# A Ninja build's own src_install.
my @code = map { code($_) } @lines;
my $meson = grep { /^inherit\b.*\bmeson\b/ } @code;
my $makefiles = grep { /\bcygmake\b|CYGCMAKE_GENERATOR=.*Makefiles/ } @code;
if (defined $si && !$makefiles && grep { /^inherit\b.*\b(cmake|meson|ninja)\b/ } @code) {
  my ($cd, @bad) = (0);
  for (my $i = $si + 1; $i < @lines && $lines[$i] !~ /^\}/; $i++) {
    for my $seg (split /&&|\|\||;|\bthen\b|\bdo\b/, $code[$i]) {
      $cd = 1 if $seg =~ /^\s*(?:\(\s*)?(?:cd|pushd)\s/;
      if ($seg =~ /(?:^|\s)cyginstall\b/) {
        push @bad, "cyginstall on line " . ($i + 1);
      } elsif (!$cd && $seg =~ /(?:^|\s)(ninja_install|meson_install|cygninja\b.*\binstall)\b/ && $seg !~ /\s-C\s*"?\$/) {
        push @bad, "$1 without a cd before it on line " . ($i + 1);
      }
    }
  }
  if (@bad) {
    my $fix = $meson ? "cd \${S}, then meson_install" : "cd \${B}, then ninja_install";
    warn_("src_install of a Ninja build runs " . join(", ", @bad) . " -- write $fix (cyginstall is the Makefile install, and the override drops the cygclass\x27s cd)");
  } else {
    ok_("Recipe: src_install of the Ninja build installs as Ninja does");
  }
}

# The .src.patch.
my (@new_files, @version_hits, @pc_configure, @nested_files, %generated);
my ($patch_lines, $patch_files, %patch_dirs) = (0, 0);
my @patches = glob("$pkgdir/*.src.patch");
my @versions = grep { defined && $_ ne "" && /\./ } ($pv, $old_pv);
my %vseen; @versions = grep { !$vseen{$_}++ } @versions;
for my $p (@patches) {
  open my $ph, "<:raw", $p or next;
  my ($prev, $file) = ("", "");
  my $n = 0;
  (my $pname = $p) =~ s{.*/}{};
  while (my $l = <$ph>) {
    $n++;
    chomp $l;
    # A file header is a "--- " line followed by a "+++ " line; either
    # alone may be a removed "-- ..." or an added "++ ..." line.
    if ($l =~ /^\+\+\+ (\S+)/ && $prev =~ /^--- (\S+)(.*)$/) {
      my ($old, $stamp) = ($1, $2 // "");
      ($file = (split " ", substr($l, 4))[0]) =~ s{^(src|b)/}{};
      my $is_new = $old eq "/dev/null" || $stamp =~ /1970-01-01/;
      push @new_files, $file if $is_new;
      $patch_files++;
      $generated{$1} = 1 if $file =~ m{(?:^|/)(install-sh|po/stamp-po)$};
      # Only a new file: one an adds-only patch misplaced is never in
      # origsrc, while a change to upstream's own src/<dir>/ (a
      # subdirectory named like the source directory) is no nesting.
      push @nested_files, $file if $is_new && $file =~ m{^([^/]+)/src/\1/};
      { my @c = split m{/}, $file; $patch_dirs{join("/", @c[0 .. ($#c < 3 ? $#c - 1 : 2)])}++ if @c > 1; }
      $prev = $l;
      next;
    }
    $prev = $l;
    next unless $l =~ /^\+/ && $l !~ /^\+\+\+ /;
    for my $v (@versions) {
      push @version_hits, "$pname:$n ($file)" if $l =~ /(?<![0-9A-Za-z.])\Q$v\E(?![0-9A-Za-z])/;
    }
    push @pc_configure, "$pname:$n" if $l =~ /configure_file\s*\([^)]*\.pc\b/;
  }
  $patch_lines += $n;
  close $ph;
}
if (@patches) {
  if ($patch_lines > 2000 || $patch_files > 100) {
    my @top = (sort { $patch_dirs{$b} <=> $patch_dirs{$a} || $a cmp $b } keys %patch_dirs)[0 .. 2];
    @top = grep { defined } @top;
    warn_("the .src.patch is $patch_lines lines in $patch_files files (most in " . join(", ", map { "$_ ($patch_dirs{$_})" } @top) . ") -- files the build generated or extracted into the source tree: leave them out with DIFF_EXCLUDES and delete the .src.patch (yacp-port-package Step 4, \"A huge .src.patch\")");
  } else {
    ok_("Recipe: the .src.patch is $patch_lines lines in $patch_files files");
  }
  if (%generated) {
    warn_("the .src.patch records generated file(s) " . join(", ", sort keys %generated) . " -- drop their hunks and add the names to DIFF_EXCLUDES (a recorded stamp-po leaves usr/share/locale out of a green build)");
  }
  if (@nested_files) {
    warn_("the .src.patch has " . scalar(@nested_files) . " paths that nest the source directory in itself (e.g. $nested_files[0]) -- a patch that only adds files applies one level deeper on every build, so it grows each run: delete it and leave generated files out with DIFF_EXCLUDES");
  }
  if (@version_hits) {
    my @shown = @version_hits[0 .. ($#version_hits < 4 ? $#version_hits : 4)];
    warn_("the .src.patch adds lines with the version (" . join(", ", @versions) . ") in them: " . join(", ", @shown) . (@version_hits > 5 ? ", ..." : "") . " -- the bump never changes them: substitute \${PV} from a src_patch_hook instead, or keep the version out");
  } else {
    ok_("Recipe: the .src.patch adds no line with the version in it");
  }
  my %base = map { (my $b = $_) =~ s{.*/}{}; ($b => 1) } @new_files;
  if ($base{"configure.ac"} && $base{"Makefile.am"}) {
    warn_("the .src.patch creates configure.ac and Makefile.am -- a build system of yacp-dev's own: write a CMakeLists.txt instead (yacp-port-package Step 1b, Patches)");
  }
}

# A .pc yacp-dev adds that is configure_file()d.
my @our_pc = grep { /\.pc(\.in)?$/ } @new_files;
for my $f (glob("$pkgdir/*.pc $pkgdir/*.pc.in")) {
  (my $b = $f) =~ s{.*/}{};
  push @our_pc, $b if $text =~ /\Q$b\E/;
}
for my $f (glob("$pkgdir/CMakeLists.txt $pkgdir/*.cmake")) {
  open my $ch, "<", $f or next;
  my $n = 0;
  (my $b = $f) =~ s{.*/}{};
  while (<$ch>) { $n++; push @pc_configure, "$b:$n" if /configure_file\s*\([^)]*\.pc\b/ }
  close $ch;
}
if (@our_pc && @pc_configure) {
  warn_("yacp-dev adds " . join(", ", @our_pc) . " and configure_file()s it (" . join(", ", @pc_configure) . ") -- write the .pc with file(WRITE ...) in CMakeLists.txt instead and drop the file (yacp-port-package Step 4, \"A .pc yacp-dev writes itself\")");
} elsif (@our_pc) {
  ok_("Recipe: yacp-dev's " . join(", ", @our_pc) . " is not configure_file()d");
}

# Doc files cygport skips for a same-named one without an extension.
if ($src ne "") {
  my $docs = join " ", values_of("DOCS");
  my @stems = qw(README NEWS ChangeLog CHANGELOG Changelog CHANGES AUTHORS THANKS TODO HISTORY CONTRIBUTORS CREDITS BUGS FAQ NOTES HACKING);
  my @skipped;
  opendir my $dh, $src or die "$src: $!";
  my @entries = sort readdir $dh;
  closedir $dh;
  for my $e (@entries) {
    next unless $e =~ /^(.+)\.(md|markdown|rst|txt|adoc|asciidoc|org)$/;
    my $stem = $1;
    next unless grep { $_ eq $stem } @stems;
    # dodoc takes the first non-empty one of FILE, FILE.md, FILE.rst,
    # FILE.txt: an empty FILE (the autotools cygclass touches README, NEWS,
    # ... for automake) hides nothing.
    next unless -f "$src/$stem" && !-z "$src/$stem";
    next if -l "$src/$e" || !-f "$src/$e" || -z "$src/$e";
    next if system("cmp", "-s", "$src/$stem", "$src/$e") == 0;
    next if $docs =~ /(^|\s)\Q$e\E(\s|$)/;
    push @skipped, "$e (beside $stem)";
  }
  if (@skipped) {
    warn_("cygport installs the extensionless file and skips " . join(", ", @skipped) . " -- if it is real documentation (not a copy or boilerplate), add it to DOCS");
  } else {
    ok_("Recipe: no doc file is shadowed by one without an extension");
  }
}

# ELF-only -z linker options in the build files.
if ($src ne "") {
  my %removed;
  for my $p (@patches) {
    open my $ph, "<:raw", $p or next;
    while (my $l = <$ph>) {
      next unless $l =~ /^-(?!-- )(.*)$/;
      (my $t = $1) =~ s/^\s+|\s+$//g;
      $removed{$t} = 1;
    }
    close $ph;
  }
  my @z;
  find({ no_chdir => 1, wanted => sub {
    return unless -f $_ && m{(?:^|/)(?:CMakeLists\.txt|[^/]+\.cmake|(?:GNU)?[Mm]akefile(?:\.(?:am|in))?|[^/]+\.mk|configure\.(?:ac|in)|meson\.build)$};
    open my $bh, "<:raw", $_ or return;
    (my $rel = $_) =~ s{^\Q$src\E/*}{};
    my $n = 0;
    while (my $l = <$bh>) {
      $n++;
      next unless $l =~ /-Wl,(?:[^\s"']*,)?-z\b/;
      (my $t = $l) =~ s/^\s+|\s+$//g;
      next if $t =~ /^(?:#|dnl\b)/ || $t =~ /CYGWIN/i || $removed{$t};
      push @z, "$rel:$n";
    }
    close $bh;
  } }, $src);
  if (@z) {
    @z = sort @z;
    my @shown = @z[0 .. ($#z < 4 ? $#z : 4)];
    warn_("the build files pass -Wl,-z,... (" . join(", ", @shown) . (@z > 5 ? ", ..." : "") . "), which Cygwin\x27s linker rejects -- unless a guard keeps it off Cygwin, leave it out in the .src.patch (references/porting/compile-link.md)");
  } else {
    ok_("Recipe: no unguarded -Wl,-z linker option in the build files");
  }
}
EOF
