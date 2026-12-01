# Prints a C/C++ source with the lines the preprocessor certainly drops
# blanked, so a license comment in a branch the build left out isn't
# taken for one in the compiled code. Line numbers are kept.
#
#   awk -v macros=FILE -f active_lines.awk SOURCE
#
# FILE holds "D <name> [<value>]" for a macro the build's generated
# headers define, and "U <name>" for one they leave undefined
# (autoheader's and CMake's "/* #undef <name> */"). Only conditions made
# of those, and of literal 0/1, are evaluated: #ifdef X, #ifndef X,
# #if [!]X, #if [!]defined(X), #if 0/1, with #elif and #else following
# from the branches before them. Anything else is unknown and its lines
# are kept, as are those of any branch that may be taken. #define and
# #undef in the source update what's known when they're certainly
# compiled, and make the macro unknown when that is uncertain.

function trim(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
}

# 1 true, 0 false, -1 unknown
function eval_cond(e,    neg, name, r) {
  gsub(/\/\*.*\*\//, "", e)
  sub(/\/\/.*/, "", e)
  e = trim(e)
  neg = 0
  while (substr(e, 1, 1) == "!") {
    neg = !neg
    e = trim(substr(e, 2))
  }
  # "(X)", but not "(X) && (Y)"
  if (e ~ /^\(.*\)$/ && e !~ /^\(.*\).*\(/)
    return negate(eval_cond(substr(e, 2, length(e) - 2)), neg)
  if (e ~ /^defined[ \t]*\([ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*\)$/ ||
      e ~ /^defined[ \t]+[A-Za-z_][A-Za-z0-9_]*$/) {
    name = e
    sub(/^defined[ \t(]*/, "", name)
    sub(/[ \t)]*$/, "", name)
    r = (name in def) ? def[name] : -1
    return negate(r, neg)
  }
  if (e ~ /^[0-9]+$/)
    return negate(e + 0 != 0, neg)
  if (e ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
    if (!(e in def))
      return -1
    if (def[e] == 0)
      return negate(0, neg)       # undefined: #if X is 0
    if (val[e] ~ /^[0-9]+$/)
      return negate(val[e] + 0 != 0, neg)
    return -1
  }
  return -1
}

function negate(r, neg) {
  if (r == -1 || !neg)
    return r
  return !r
}

# 0 when some level is certainly false, 1 when all are certainly true,
# -1 otherwise
function active(    i, r) {
  r = 1
  for (i = 1; i <= depth; i++) {
    if (branch[i] == 0)
      return 0
    if (branch[i] == -1)
      r = -1
  }
  return r
}

function open_level(c) {
  depth++
  branch[depth] = c
  taken[depth] = c          # 1 once a branch is certainly taken, -1 maybe
}

function next_branch(c) {
  if (depth == 0)
    return
  if (taken[depth] == 1)
    branch[depth] = 0
  else if (taken[depth] == 0)
    branch[depth] = c
  else
    branch[depth] = (c == 0) ? 0 : -1
  if (branch[depth] == 1)
    taken[depth] = 1
  else if (branch[depth] == -1)
    taken[depth] = -1
}

BEGIN {
  while (macros != "" && (getline m < macros) > 0) {
    split(m, f, " ")
    if (f[1] == "D") {
      def[f[2]] = 1
      val[f[2]] = f[3]
    } else if (f[1] == "U") {
      def[f[2]] = 0
    }
  }
}

{
  line = $0
  if (line !~ /^[ \t]*#/) {
    print (active() == 0) ? "" : line
    next
  }
  d = line
  sub(/^[ \t]*#[ \t]*/, "", d)
  kw = d
  sub(/[^A-Za-z].*/, "", kw)
  rest = trim(substr(d, length(kw) + 1))
  was = active()

  if (kw == "ifdef" || kw == "ifndef") {
    name = rest
    sub(/[^A-Za-z0-9_].*/, "", name)
    c = (name in def) ? def[name] : -1
    open_level(kw == "ifdef" ? c : negate(c, 1))
  } else if (kw == "if") {
    open_level(eval_cond(rest))
  } else if (kw == "elif") {
    next_branch(eval_cond(rest))
  } else if (kw == "else") {
    next_branch(1)
  } else if (kw == "endif") {
    if (depth > 0)
      depth--
  } else if ((kw == "define" || kw == "undef") && was != 0) {
    name = rest
    sub(/[^A-Za-z0-9_].*/, "", name)
    if (was == -1) {
      delete def[name]
    } else if (kw == "define") {
      def[name] = 1
      v = rest
      sub(/^[A-Za-z0-9_]+/, "", v)
      val[name] = (v ~ /^[ \t]/) ? trim(v) : ""
    } else {
      def[name] = 0
    }
  }
  print (was == 0) ? "" : line
}
