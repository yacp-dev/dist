# Sourced by audit_recipe.sh: the "*-config", "*.pc", "AppStream" and
# "Duplicate files" sections, on what the packages install for other builds to use. These
# checks (but the build-tree one) used to be the Validate build step
# (validate_recipe.sh, which replaced `xezat validate`). They read $D, so
# audit_recipe.sh runs them only once `cygport package` succeeded.
#
# Each section's header is printed only when it has a warning.

# Where a -l library may live, as xezat looked it up (missing_libs adds the
# -L directories the .pc / *-config names): $D/usr/lib, then
# /usr/lib, /usr/lib/w32api and the compiler's own library directory --
# gcc-core's /usr/lib/gcc/<target>/<major>, taken from gcc itself so it
# doesn't need the version parsed out of cygcheck's output.
installed_lib_dirs() {
  local libgcc
  lib_dirs=("$D/usr/lib" /usr/lib /usr/lib/w32api)
  libgcc="$(gcc -print-libgcc-file-name 2>/dev/null)"
  [[ "$libgcc" == /* ]] && lib_dirs+=("$(dirname "$libgcc")")
}

# Prints "<owner> --libs: -l<name> not found ..." for each -l in <libs>
# that's in none of lib_dirs nor in a -L directory <libs> names itself
# (looked up under $D as well, where the package installs it).
missing_libs() { # <owner> <libs>
  local owner="$1" opt lib dir
  local -a dirs=("${lib_dirs[@]}")
  for opt in $2; do
    [[ "$opt" == -L/* ]] && dirs+=("$D${opt#-L}" "${opt#-L}")
  done
  for opt in $2; do
    [[ "$opt" == -l* ]] || continue
    lib="${opt#-l}"
    for dir in "${dirs[@]}"; do
      [[ -f "$dir/lib$lib.dll.a" || -f "$dir/lib$lib.a" ]] && continue 2
    done
    echo "$owner --libs: -l$lib not found (looked in ${dirs[*]})"
  done
}

# Each $D/usr/bin/*-config: --version is $PV, --libs' -l libraries
# exist. One that answers neither --version nor --libs isn't a
# pkg-config-style script (some are named *-config for something else)
# and is skipped.
audit_config_scripts() {
  local -a lib_dirs found=()
  local config name version version_rc libs libs_rc pv="${PV%%+*}" line
  shopt -s nullglob
  local -a configs=("$D"/usr/bin/*-config)
  shopt -u nullglob
  (( ${#configs[@]} > 0 )) || return 0
  installed_lib_dirs

  local before detail
  for config in "${configs[@]}"; do
    before=${#found[@]}
    name="$(basename "$config")"
    version="$(timeout 5 "$config" --version </dev/null 2>/dev/null)"
    version_rc=$?
    libs="$(timeout 5 "$config" --libs </dev/null 2>/dev/null)"
    libs_rc=$?
    if (( version_rc != 0 && libs_rc != 0 )); then
      ok "*-config: $name answers neither --version nor --libs, skipped as not pkg-config style"
      continue
    fi
    if (( version_rc == 0 )); then
      version="${version//$'\r'/}"
      [[ "$version" == "$pv" ]] || found+=("$name --version is '$version', not \$PV ($pv)")
    fi
    if (( libs_rc == 0 )); then
      while IFS= read -r line; do
        [[ -n "$line" ]] && found+=("$line")
      done < <(missing_libs "$name" "$libs")
    fi
    if (( ${#found[@]} == before )); then
      detail=""
      (( version_rc == 0 )) && detail+=" --version $version"
      (( libs_rc == 0 )) && detail+=" --libs $libs"
      ok "*-config: $name$detail"
    fi
  done

  (( ${#found[@]} > 0 )) || return 0
  say ""
  say "== *-config =="
  for line in "${found[@]}"; do
    warn "$line"
  done
}

# Each *.pc under $D (usr/lib/pkgconfig, usr/share/pkgconfig), two ways.
#
# Read with pkg-config, $D's directories first in PKG_CONFIG_PATH: the
# version must be $PV, the prefix /usr, --libs must resolve (a Requires
# that isn't found is warned with pkg-config's own message) and its -l
# libraries exist. The system's own .pc files stay visible behind $D's,
# as they'd be for the package's users, so a Requires on something
# installed resolves the same way. Not PKG_CONFIG_SYSROOT_DIR (it would
# rewrite the system's -L paths into $D) nor PKG_CONFIG_LIBDIR (it hides
# the system's .pc files).
#
# And by line: one that names the build tree ($S, $B, $D, $C) or a
# /cygdrive, /home or /tmp path -- prefix, libdir, Libs, Cflags -- works
# on this build and nowhere else, so the .pc itself has to be fixed (a
# ${prefix}-relative path, or a patch of the .pc in src_patch or
# src_install), not the build output.
audit_pc_files() {
  local -a lib_dirs pats=() found=()
  local -A seen=()
  local p pcdir pcfile pc_path="" name modversion prefix libs hits hit line before pv="${PV%%+*}"
  shopt -s nullglob
  local -a pcfiles=("$D"/usr/lib/pkgconfig/*.pc "$D"/usr/share/pkgconfig/*.pc)
  local -a import_libs=("$D"/usr/lib/lib*.dll.a)
  shopt -u nullglob
  if (( ${#pcfiles[@]} == 0 )); then
    if (( ${#import_libs[@]} > 0 )); then
      local -a names=()
      for p in "${import_libs[@]}"; do
        names+=("${p#"$D"/}")
      done
      say ""
      say "== *.pc =="
      warn "import library (${names[*]}) installed without any *.pc under usr/lib/pkgconfig or usr/share/pkgconfig -- ask the user whether to generate a .pc"
    fi
    return 0
  fi

  for pcdir in "$D/usr/lib/pkgconfig" "$D/usr/share/pkgconfig"; do
    [[ -d "$pcdir" ]] && pc_path="${pc_path:+$pc_path:}$pcdir"
  done
  if ! command -v pkg-config >/dev/null 2>&1; then
    found+=("pkg-config is not installed, *.pc files under \$D can't be read with it")
  else
    installed_lib_dirs
    for pcfile in "${pcfiles[@]}"; do
      name="$(basename "$pcfile" .pc)"
      [[ -n "${seen[$name]:-}" ]] && continue
      seen[$name]=1
      before=${#found[@]}
      if ! modversion="$(PKG_CONFIG_PATH="$pc_path" pkg-config --modversion "$name" 2>"$tmp/pc-err")"; then
        found+=("$name.pc: pkg-config can't read it: $(tr '\n' ' ' < "$tmp/pc-err")")
        continue
      fi
      [[ "$modversion" == "$pv" ]] || found+=("$name.pc: modversion is '$modversion', not \$PV ($pv)")
      prefix="$(PKG_CONFIG_PATH="$pc_path" pkg-config --variable=prefix "$name" 2>/dev/null)"
      [[ -z "$prefix" || "$prefix" == /usr ]] || found+=("$name.pc: prefix = $prefix, not /usr")
      if ! libs="$(PKG_CONFIG_PATH="$pc_path" pkg-config --libs --print-errors "$name" 2>"$tmp/pc-err")"; then
        found+=("$name.pc: --libs failed: $(tr '\n' ' ' < "$tmp/pc-err")")
        continue
      fi
      while IFS= read -r line; do
        [[ -n "$line" ]] && found+=("$line")
      done < <(missing_libs "$name.pc" "$libs")
      (( ${#found[@]} > before )) || ok "*.pc: $name.pc version $modversion, prefix ${prefix:-(none)}, --libs ${libs:-(none)}"
    done
  fi

  for p in "$S" "$B" "$D" "$C"; do
    [[ -n "$p" && "$p" != / ]] && pats+=("$p")
  done
  printf '%s\n' "${pats[@]}" > "$tmp/pc-patterns"
  for pcfile in "${pcfiles[@]}"; do
    hits="$( { grep -nF -f "$tmp/pc-patterns" "$pcfile"; grep -nE '/cygdrive/|/home/|/tmp/' "$pcfile"; } 2>/dev/null | sort -t: -k1,1n -u)"
    [[ -n "$hits" ]] || ok "*.pc: ${pcfile#"$D"/} names nothing of the build tree"
    while IFS= read -r hit; do
      [[ -n "$hit" ]] || continue
      found+=("${pcfile#"$D"/}:${hit%%:*} names the build tree: ${hit#*:} -- fix the .pc itself (a \${prefix}-relative path, or a patch of it in src_patch or src_install)")
    done <<< "$hits"
  done

  (( ${#found[@]} > 0 )) || return 0
  say ""
  say "== *.pc =="
  for line in "${found[@]}"; do
    warn "$line"
  done
}

# Nothing left in the legacy AppStream path /usr/share/appdata.
audit_appstream() {
  local file printed=0
  for file in "$D"/usr/share/appdata/*; do
    [[ -e "$file" ]] || continue
    if (( ! printed )); then
      say ""
      say "== AppStream =="
      printed=1
    fi
    warn "usr/share/appdata/$(basename "$file") is in the legacy AppStream path -- install it into /usr/share/metainfo"
  done
  (( printed )) || ok "AppStream: nothing in the legacy path usr/share/appdata"
}

# Nothing of CMake's in usr/share/cmake. CMake finds a package's
# <name>Config.cmake under <prefix>/share/cmake/<name>*/ as well as
# <prefix>/lib/cmake/<name>*/, but Cygwin packages keep them in
# usr/lib/cmake, so a file in usr/share/cmake is what an install that
# defaulted to the architecture-independent directory left. (usr/share/
# cmake-X.Y is CMake's own, and isn't looked at.)
audit_cmake_share() {
  local entry printed=0
  for entry in "$D"/usr/share/cmake/*; do
    [[ -e "$entry" ]] || continue
    if (( ! printed )); then
      say ""
      say "== CMake files =="
      printed=1
    fi
    warn "usr/share/cmake/$(basename "$entry") is in usr/share/cmake -- install it into /usr/lib/cmake (the package's own *_INSTALL_CMAKEDIR / CMAKE_INSTALL_PACKAGEDIR option, or move it in src_install)"
  done
  (( printed )) || ok "CMake files: nothing in usr/share/cmake"
}

# Nothing in a directory the FHS doesn't have, as the file lists of the
# packages would show: the top level of $D may hold bin, etc, lib, sbin,
# usr, var, opt and srv (the rest -- dev, home, proc, tmp, ... -- is the
# system's, not a package's), and usr/ only bin, include, lib, libexec,
# local, sbin, share and src, plus the <arch>-pc-cygwin* trees of a cross
# toolchain. The usual slips are named with where the files belong:
# usr/etc, usr/doc, usr/man, usr/info, usr/tmp, usr/var, usr/home,
# usr/lib64, usr/locale. Only the first level is looked at, and one entry
# is one warning however much is under it.
audit_fhs_paths() {
  local entry name hint printed=0
  local -a found=()
  for entry in "$D"/*; do
    [[ -e "$entry" ]] || continue
    name="$(basename "$entry")"
    case "$name" in
      bin|etc|lib|sbin|usr|var|opt|srv) ;;
      *) found+=("$name is not an FHS directory a package installs into") ;;
    esac
  done
  for entry in "$D"/usr/*; do
    [[ -e "$entry" ]] || continue
    name="$(basename "$entry")"
    case "$name" in
      bin|include|lib|libexec|local|sbin|share|src|*-pc-cygwin*) continue ;;
      etc)     hint="install it into /etc" ;;
      doc)     hint="install it into /usr/share/doc" ;;
      man)     hint="install it into /usr/share/man" ;;
      info)    hint="install it into /usr/share/info" ;;
      locale)  hint="install it into /usr/share/locale" ;;
      tmp)     hint="a package doesn't ship temporary files" ;;
      var)     hint="install it into /var" ;;
      home)    hint="a package doesn't ship home directories" ;;
      lib64|lib32) hint="install it into /usr/lib" ;;
      *)       hint="" ;;
    esac
    found+=("usr/$name is not an FHS directory${hint:+ -- $hint}")
  done
  if (( ${#found[@]} == 0 )); then
    ok "FHS paths: only FHS directories at the top of \$D and of usr/"
    return 0
  fi
  say ""
  say "== FHS paths =="
  for entry in "${found[@]}"; do
    warn "$entry"
  done
}

# Files a package installs straight into /etc. Only a config a user edits
# has to survive an update, and then Cygwin packages install it under
# /etc/defaults/etc and let a postinstall script copy it to /etc only when it
# isn't there yet (cygport's `make_etc_defaults /etc/<file>` in src_install
# does both). Whether a file is such a config can't be told from the
# installed tree -- definition and data files (colorschemes, profiles, ...)
# go straight into /etc too -- so this is no warning: the files are listed
# among the oks for a human to look over, and make_etc_defaults is applied
# only once the user has confirmed it for that package.
# Left out: /etc/defaults itself and the setup scripts, and directories
# whose files a package owns outright and are meant to be replaced on
# update (profile.d, bash_completion.d, ld.so.conf.d).
audit_etc_defaults() {
  local file
  local -a found=()
  [[ -d "$D/etc" ]] || { ok "etc/defaults: nothing installed in /etc"; return 0; }
  while IFS= read -r -d '' file; do
    found+=("${file#"$D"/}")
  done < <(find "$D/etc" \( -path "$D/etc/defaults" -o -path "$D/etc/postinstall" \
    -o -path "$D/etc/preremove" -o -path "$D/etc/setup" -o -path "$D/etc/profile.d" \
    -o -path "$D/etc/bash_completion.d" -o -path "$D/etc/ld.so.conf.d" \) -prune \
    -o \( -type f -o -type l \) -print0 | sort -z)
  if (( ${#found[@]} == 0 )); then
    ok "etc/defaults: nothing a user could edit is installed directly into /etc"
    return 0
  fi
  for file in "${found[@]}"; do
    ok "etc/defaults: $file is installed directly into /etc (make_etc_defaults only if it is a user-editable config, and only after the user has confirmed it)"
  done
}

# The files PKG_IGNORE keeps out of every package, relative to $D, expanded
# as cygport's own package check does: from inside $D, globs and whole
# directories included. An empty list must not reach find, which would then
# print everything.
pkg_ignored_files() {
  [[ "${PKG_IGNORE:-}" == *[![:space:]]* ]] || return 0
  (cd "$D" && find $PKG_IGNORE ! -type d -print 2>/dev/null)
}

# A file upstream's install left that has the same content as one cygport
# put in usr/share/doc/$PN itself (e.g. usr/share/<name>/LICENSE),
# under any name. Empty files say nothing, usr/share/doc/$PN's own tree is
# upstream's documentation, and usr/src holds the debuginfo sources. A file
# in PKG_IGNORE ships in no package, so it duplicates nothing.
audit_duplicate_docs() {
  local doc_dir="$D/usr/share/doc/$PN" doc size file printed=0 checked=0
  [[ -d "$doc_dir" ]] || return 0
  local -A ignored=()
  while IFS= read -r file; do
    ignored["${file//\/\//\/}"]=1 # "dir//file" from a PKG_IGNORE "dir/"
  done < <(pkg_ignored_files)
  while IFS= read -r -d '' doc; do
    [[ -z "${ignored["${doc#"$D"/}"]:-}" ]] || continue
    size="$(wc -c <"$doc" | tr -d '[:space:]')"
    checked=$((checked + 1))
    while IFS= read -r -d '' file; do
      [[ -z "${ignored["${file#"$D"/}"]:-}" ]] || continue
      cmp -s "$doc" "$file" || continue
      if (( ! printed )); then
        say ""
        say "== Duplicate files =="
        printed=1
      fi
      warn "${file#"$D"/} is a copy of ${doc#"$D"/}, which cygport installs itself -- remove it in src_install"
    done < <(find "$D" \( -path "$doc_dir" -o -path "$D/usr/src" -o -path "$D/usr/share/doc/Cygwin" \) -prune \
      -o -type f -size "${size}c" -print0)
  done < <(find "$doc_dir" -maxdepth 1 -type f -size +0 -print0)
  (( printed )) || ok "Duplicate files: none of the $checked file(s) in usr/share/doc/$PN has a copy elsewhere"
}

# The manual pages of C functions (usr/share/man/man3) belong in the -devel
# package, with the headers and import libraries they document, as other
# distributions do. Reads the subpackages' tarballs from cygport's dist, so
# it runs after `cygport package`, and only when there is a -devel package
# to move them to. Pages of scripting-language modules (.3pm, .3perl, .3tcl)
# document no C interface and are left alone.
audit_man3_in_devel() {
  local distdir hint sub tarball file printed=0 have_devel=0 checked=0
  local -a subs=() tarballs=() found=()
  distdir="$(dirname "$D")/dist/$PN"
  [[ -d "$distdir" ]] || return 0
  while IFS= read -r -d '' hint; do
    sub="$(basename "$hint")"
    sub="${sub%-"$PVR"*}"
    tarball="${hint%.hint}.tar.xz"
    [[ -f "$tarball" ]] || continue
    subs+=("$sub")
    tarballs+=("$tarball")
    [[ "$sub" == *-devel ]] && have_devel=1
  done < <(find "$distdir" \( -name "*-$PVR.hint" -o -name "*-$PVR-*.hint" \) -not -name "*-src.hint" \
             -not -name "*-debuginfo-*" -print0 2>/dev/null)
  (( have_devel )) || return 0
  local i
  for i in "${!subs[@]}"; do
    sub="${subs[$i]}"
    [[ "$sub" == *-devel ]] && continue
    while IFS= read -r file; do
      checked=$((checked + 1))
      case "$file" in
        *.3pm|*.3pm.*|*.3perl|*.3perl.*|*.3tcl|*.3tcl.*) continue ;;
      esac
      found+=("$sub installs $file -- manual pages of C functions go in the -devel package (add usr/share/man/man3 to its CONTENTS, and list the other man directories, not usr/share, in $sub's)")
    done < <(tar tJf "${tarballs[$i]}" 2>/dev/null | grep -E '(^|/)usr/share/man/man3/[^/]+$')
  done
  if (( ${#found[@]} == 0 )); then
    ok "man3: no manual page of a C function outside the -devel package"
    return 0
  fi
  say ""
  say "== man3 =="
  for file in "${found[@]}"; do
    warn "$file"
  done
}

# Programs and DLLs the previous release shipped in usr/bin or usr/sbin
# that this build doesn't, by the file lists of the two READMEs: HEAD's
# (the package directory's on the default branch) and $C/README, which
# Update README has just written. A build that installed nothing of the
# program, or lost a part of it, otherwise stays green. A DLL's version
# and a Python minor version are folded, so an ABI bump isn't a loss.
audit_lost_programs() {
  local previous current lost
  say ""
  say "== Lost programs =="
  previous="$(git -C . show HEAD:./README 2>/dev/null || true)"
  if [[ -z "$previous" || ! -f "$C/README" ]]; then
    say "no previous README to compare with"
    return
  fi
  current="$(cat "$C/README")"
  lost="$(awk '
    { sub(/\r$/, "") }
    !/^[[:space:]]+\/usr\/s?bin\// { next }
    {
      name = $0; sub(/^[[:space:]]+/, "", name); key = name
      sub(/-[0-9]+\.dll$/, "-N.dll", key)
      gsub(/python3\.[0-9]+/, "python3.N", key)
    }
    NR == FNR { now[key] = 1; next }
    !(key in now) { print name }
  ' <(printf '%s\n' "$current") <(printf '%s\n' "$previous"))"
  if [[ -z "$lost" ]]; then
    ok "every usr/bin and usr/sbin file of the previous README is still shipped"
    return
  fi
  warn "$(wc -l <<<"$lost" | tr -d ' ') file(s) the previous release shipped are gone: $(head -n 10 <<<"$lost" | paste -sd ' ' -) -- check the install step, or say why they were dropped"
}
