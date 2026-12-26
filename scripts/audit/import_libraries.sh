# Sourced by audit_recipe.sh: say/warn/ok and $D come from it.
#
# Each import library under $D (*.dll.a) against an export table with no
# code: an exported function gets a thunk (`T foo` next to `__imp_foo`),
# an exported variable only `__imp_foo`. A library whose exports all come
# out as data is a DLL linked from LTO objects (upstream's -flto, meson's
# b_lto, CMake's INTERPROCEDURAL_OPTIMIZATION): a program calling one of
# its functions then reaches it through a 32-bit pseudo-relocation, and
# fails at startup with "Invalid relocation ... doesn't fit into 32
# bits". The build, the packaging and a test suite that doesn't run a
# linked program all stay green, so nothing else says so.

audit_import_thunks() {
  local implib rel counts exports thunks checked=0 printed=0
  if ! command -v nm >/dev/null; then
    say ""
    say "== Import libraries =="
    say "no nm to read them with"
    return 0
  fi
  while IFS= read -r -d '' implib; do
    rel="${implib#"$D"/}"
    # "<exports> <thunks>": the __imp_ symbols, and those of them with a
    # code thunk of the same name. Reserved names (`__...`) are left out:
    # libgcc's __gcc_register_frame and the like get exported too, built
    # without LTO, so they keep their thunks whatever the library's own
    # objects were. gfortran's module procedures, `__<module>_MOD_<name>`,
    # are reserved names too but are the library's own, so they count.
    counts="$(nm "$implib" 2>/dev/null | awk '
      NF >= 3 && $3 ~ /^__imp_/ && ($3 !~ /^__imp___/ || $3 ~ /_MOD_/) { imp[substr($3, 7)] = 1 }
      NF >= 3 && $2 == "T" { code[$3] = 1 }
      END {
        n = 0; t = 0
        for (s in imp) { n++; if (s in code) t++ }
        print n, t
      }')"
    read -r exports thunks <<< "$counts"
    (( exports > 0 )) || continue
    checked=$((checked + 1))
    (( thunks == 0 )) || continue
    if (( ! printed )); then
      say ""
      say "== Import libraries =="
      printed=1
    fi
    warn "$rel exports $exports symbol(s), none of them with a code thunk: every export is DATA, so a program calling one of its functions fails at startup with \"Invalid relocation ... doesn't fit into 32 bits\" -- the DLL was linked with LTO; turn it off in the recipe (meson -Db_lto=false, -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF, or export CFLAGS=\"\${CFLAGS} -fno-lto\"), unless the library exports only variables"
  done < <(find "$D" -path "$D/usr/src" -prune -o -type f -name '*.dll.a' -print0 2>/dev/null | sort -z)
  if (( ! printed && checked > 0 )); then
    ok "Import libraries: each of the $checked import librar(y/ies) has code thunks for its functions"
  fi
}
