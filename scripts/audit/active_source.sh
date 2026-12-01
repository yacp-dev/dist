# Sourced by audit_recipe.sh: a compiled source as the build compiled it,
# as far as that can be told without the compiler. A license comment in
# an #ifdef branch the build's configuration leaves out (a fallback
# implementation used only without some library) isn't in the binary, so
# it shouldn't count toward LICENSE.
#
#   active_source FILE OUT
#
# writes FILE to OUT with the lines the preprocessor certainly drops
# blanked (audit/active_lines.awk), going by the configuration headers
# the build generated from a template in $S (config.h from config.h.in,
# foo_config.h from foo_config.h.cmake) and FILE includes directly.
# Without such a header, or for a condition that isn't settled by one,
# the lines are kept: it only ever drops what the build didn't compile.
#
# Expects $S, $tmp and build_trees (the trees the build ran in).

active_source_awk="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/active_lines.awk"

# The generated headers, once: "<basename>\t<path>" for every header in a
# build tree whose name a template in $S has with .in, .cmake or .meson
# appended.
active_source_headers() {
  [[ -f "$tmp/generated_headers" ]] && return
  : > "$tmp/generated_headers"
  local -A template=()
  local f name tree
  while IFS= read -r -d '' f; do
    name="${f##*/}"
    template["${name%.*}"]=1
  done < <(find "$S" -name .git -prune -o -type f \
             \( -name '*.h.in' -o -name '*.h.cmake' -o -name '*.h.meson' \) -print0 2>/dev/null)
  (( ${#template[@]} )) || return 0
  for tree in "${build_trees[@]}"; do
    [[ "$tree" == "$S" ]] && continue
    while IFS= read -r -d '' f; do
      name="${f##*/}"
      [[ -n "${template[$name]:-}" ]] && printf '%s\t%s\n' "$name" "$f"
    done < <(find "$tree" -name .git -prune -o -type f -name '*.h' -print0 2>/dev/null)
  done >> "$tmp/generated_headers"
}

active_source() {
  local file="$1" out="$2" inc
  active_source_headers
  if [[ ! -s "$tmp/generated_headers" ]] \
     || ! grep -qE '^[[:space:]]*#[[:space:]]*if' "$file" 2>/dev/null; then
    cp "$file" "$out"
    return
  fi
  # The generated headers FILE includes, by basename; a macro two of them
  # disagree on is left unknown.
  grep -oE '^[[:space:]]*#[[:space:]]*include[[:space:]]*["<][^">]+[">]' "$file" \
    | sed -E 's/.*["<]([^">]+)[">]$/\1/; s|.*/||' | sort -u > "$tmp/active_includes"
  awk -F '\t' 'NR == FNR { want[$1] = 1; next } $1 in want { print $2 }' \
    "$tmp/active_includes" "$tmp/generated_headers" > "$tmp/active_headers"
  if [[ ! -s "$tmp/active_headers" ]]; then
    cp "$file" "$out"
    return
  fi
  while IFS= read -r inc; do
    sed -nE \
      -e 's/^[[:space:]]*#[[:space:]]*define[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*$/D \1/p' \
      -e 's/^[[:space:]]*#[[:space:]]*define[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]+([^[:space:]].*)$/D \1 \2/p' \
      -e 's|^[[:space:]]*/\*[[:space:]]*#[[:space:]]*undef[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*\*/.*|U \1|p' \
      "$inc"
  done < "$tmp/active_headers" \
    | awk '{ k = $2; v = $0; if (k in seen && seen[k] != v) bad[k] = 1; seen[k] = v }
           END { for (k in seen) if (!(k in bad)) print seen[k] }' > "$tmp/active_macros"
  awk -v macros="$tmp/active_macros" -f "$active_source_awk" "$file" > "$out"
}
