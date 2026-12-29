# Sourced by audit_recipe.sh: the "Check" section, on what `cygport
# check` did. That step is continue-on-error (build-package.yml), so a
# failing test suite leaves the run -- and the step's own conclusion --
# green, and neither a pass nor a failure says how much of the suite
# ran. The section starts with one verdict line:
#
#   check: FAILED      the step failed (or timed out); then why, below,
#                      with a "check-unfinished:" line for each ctest test
#                      that didn't finish and for those that never ran
#   check: FAILED (N of M unit tests failed, though cygport check passed)
#                      a test driver that exits 0 on failures and only
#                      prints "unit testing failed: N"
#   check: FAILED (N googletest run(s) ended without a summary, though cygport check passed)
#                      a test program that exits 0 partway through
#   check: empty (<reason>)
#                      it passed without running any tests
#   check: passed
#                      then a "check-tests:" line: the runner's totals,
#                      or "smoke test" when src_test only runs the program
#   check: unknown (...)
#                      no check log to read
#
# and, whichever it is, ends with the tests it skipped
# ("check-skipped: N test(s)" and one line per test).
#
# Expects $checklog, $workdir and $B (cygport vars), $cygport_file in the
# current directory and $check_outcome (steps.check.outcome). Sets check_verdict (failed, empty, passed or
# unknown, empty when check didn't run), check_empty_reason and
# check_skipped (the number of skipped tests, empty for none).

# --- Why it failed ------------------------------------------------------
#
# The reason sits in a test log that never leaves the runner: meson's
# testlog.txt, ctest's LastTest.log, automake's test-suite.log. In one
# case all tests failed with exit status 127 and nothing in the job log said why, even though meson had already put
# the build root (where the DLL was) on PATH.
#
# Exit status 127 on Cygwin means the program couldn't be started at all
# -- most often a DLL it needs isn't found -- so besides the test log,
# this runs `cygcheck` on the first failing test executable (with the
# PATH meson ran it with, when the check log shows it), which names any
# DLL that can't be found, and then runs that executable once directly
# to capture what the loader itself says. A summary and the first few
# distinct failures, not the whole log.

# The blocks of a test log that belong to failing tests: up to 3, each
# capped at 40 lines (the first and last 20 of a longer one -- an abort
# or crash message comes last). meson's testlog.txt separates tests with
# "==== N/M ====" lines and records "result: exit status <n>" (or e.g.
# "result: timeout"; 77 is a skip); ctest's LastTest.log starts each test
# with "N/M Testing: name" and says "Test Failed" -- or, for a test
# judged by PASS_/FAIL_REGULAR_EXPRESSION, "Test Fail Reason:" instead,
# which went unshown before -- its "----" lines
# also come *inside* a test, around the output, so splitting on them
# left only the "Test Failed" tail ("Subprocess aborted" and not a line of
# why); automake's per-test .log files are named in
# test-suite.log's own FAIL lines, so its head is enough.
#
# A block whose content -- minus the lines that differ per test anyway
# (name, timing, command), and with the test's own name and any .exe path
# masked out of the rest -- repeats an earlier one is counted instead of
# shown: when a whole suite fails for one reason (e.g. a loader error naming
# each test's own .exe), three copies of
# it would crowd out nothing but themselves.
#
# For testlog.txt, which blocks failed is taken from meson's own verdict
# in the check log ("58/320 suite - name  FAIL  ..."), passed in as the
# test numbers: the block's "result:" line can't tell, since it says
# "exit status 1" for a should_fail test meson counts as EXPECTEDFAIL
# too (a should_fail test filled a slot while real failures showed none).
# Without those numbers, "result:" is only looked for in
# the block's header -- a test's stdout can have a "result:" line of its
# own.
# A log read in bounded time, whatever its size: every line cut to
# AUDIT_LOG_LINE_BYTES, and a file over CHECK_LOG_LIMIT_BYTES read only at
# its first and last half of that (tail -c seeks), with a marker between.
# A test whose message was a printf padded past its width (GBs of spaces
# on one line) made the check log and test-suite.log 1.2 GB each; one pass
# over such a file on the Cygwin runner took minutes, and the Check section
# and the download scan ran out their timeouts on it.
cut_log_lines() {
  local size limit="${CHECK_LOG_LIMIT_BYTES:-33554432}"
  size="$(wc -c < "$1" 2>/dev/null | tr -d ' ')"
  if (( ${size:-0} > limit )); then
    { head -c "$((limit / 2))" "$1"; printf '\n[... %s bytes of this log left out ...]\n' "$((size - limit))"; tail -c "$((limit / 2))" "$1"; } |
      LC_ALL=C cut -b "1-${AUDIT_LOG_LINE_BYTES:-4096}"
  else
    LC_ALL=C cut -b "1-${AUDIT_LOG_LINE_BYTES:-4096}" "$1"
  fi
}

check_failure_blocks() {
  local log="$1" failed_nums="${2:-}" sep bad_re hdr_name=""
  case "$log" in
    */testlog.txt)
      sep='^=+ [0-9]+/[0-9]+ =+$'
      bad_re='^result:'
      ;;
    */LastTest.log)
      sep='^[0-9]+/[0-9]+ Testing: '
      bad_re='Test Failed|^Test Fail Reason:'
      ;;
    */test-suite.log)
      # automake's parallel harness: one "FAIL: name" / "=====" section per
      # test that didn't pass (SKIP and XFAIL ones too, which aren't shown).
      sep='^(PASS|FAIL|ERROR|XPASS|SKIP|XFAIL): [^ ]'
      bad_re='^(FAIL|ERROR|XPASS): [^ ]'
      # The test's name is the header's second word ("FAIL: name").
      hdr_name=1
      ;;
    *)
      cut_log_lines "$log" | head -n 40
      return
      ;;
  esac
  cut_log_lines "$log" | awk -v sep="$sep" -v bad_re="$bad_re" -v failed_nums="$failed_nums" -v hdr_name="$hdr_name" -v max=3 -v cap=40 '
    BEGIN { n = split(failed_nums, f, " "); for (i = 1; i <= n; i++) failed[f[i]] = 1 }
    function flush(  i, half) {
      if (!bad) return
      if (key in seen) { dup++; return }
      seen[key] = 1
      half = int(cap / 2)
      for (i = 1; i <= lines; i++) {
        if (lines > cap && i == half + 1) {
          printf "... (%d lines omitted)\n", lines - 2 * half
          i = lines - half + 1
        }
        print buf[i]
      }
      if (++shown >= max) { done = 1 }
    }
    $0 ~ sep {
      flush(); if (done) exit; delete buf; key = ""; name = ""; lines = 0; bad = 0; body = 0
      # meson "==== 58/320 ====": the test number
      if (n) { num = $0; sub(/^=+ /, "", num); sub(/\/.*/, "", num); bad = (num in failed) }
      if (hdr_name) { name = $2; gsub(/[][\\.^$*+?(){}|]/, "\\\\&", name) }
    }
    # meson "---- stdout ----"/"---- stderr ----" end the header
    /^-+ std(out|err) -+$/ { body = 1 }
    # meson "test:  suite:name", ctest "N/M Test: name"
    /^test:/ || /^[0-9]+\/[0-9]+ Test:/ {
      name = $NF; sub(/.*:/, "", name)
      # gsub() below takes it as a regex; names like "c++" must stay literal.
      gsub(/[][\\.^$*+?(){}|]/, "\\\\&", name)
    }
    {
      buf[++lines] = $0
      # ctest: "Test time =   5.58 sec", "\"name\" time elapsed: 00:00:05"
      if ($0 !~ /^(test|start time|duration|command|[0-9]+\/[0-9]+ Test|Start testing|End testing|Test time|"[^"]*" (start|end) time):/ && $0 !~ /^Test time = |^"[^"]*" time elapsed:/ && $0 !~ sep && !(hdr_name && /^=+$/)) {
        line = $0
        gsub(/[^ ]*\.exe/, "<exe>", line)
        if (name != "") gsub(name, "<test>", line)
        key = key line "\n"
      }
    }
    !n && !body && $0 ~ bad_re && !/exit status (0|77)[[:space:]]*$/ { bad = 1 }
    END {
      if (!done) flush()
      if (dup) printf "\n(%d more failing test(s) with the same output as one above)\n", dup
    }'
}

# A function rather than one big $( ... ): bash's parser misreads an
# apostrophe inside a command substitution (in a comment, or in a
# ${var:+...} word) as an opening quote -- Cygwin's bash failed this way
# with "bad substitution" on a real run, /bin/bash 3.2 with "unexpected
# EOF".
check_failure_diagnostic() {
  # In a $(...) subshell, so this PATH stays here: the direct run below
  # sees the PATH cygport check ran with (Windows directories left out,
  # see cygwin_path.sh), so it fails the same way.
  restrict_path_to_cygwin 2>/dev/null
  echo "cygport check failed. From $checklog:"
  echo
  # Totals first -- meson ("Ok:"/"Fail:"/"Timeout:"), ctest ("% tests
  # passed"), automake ("# FAIL:"/"# ERROR:"), googletest ("[  PASSED  ]
  # N tests."; prove's "Files=2, Tests=10" and "Result: FAIL") -- then the first few
  # failing tests, since a suite where everything fails would otherwise
  # bury the totals under dozens of near-identical lines.
  totals="$(grep -E '^(Ok|Fail|Expected Fail|Unexpected Pass|Skipped|Timeout): |tests passed|^# (TOTAL|PASS|FAIL|ERROR|XPASS):|^\[(=+| +PASSED +| +FAILED +| +SKIPPED +)\] [0-9]+ tests?|^Files=[0-9]+, Tests=[0-9]+|^Result: (PASS|FAIL|NOTESTS)' "${checklog_read:-$checklog}" | head -n 20)"
  [[ -z "$totals" ]] || echo "$totals"
  failing="$(grep -E '^ *[0-9]+/[0-9]+ .* (FAIL|TIMEOUT|ERROR|UNEXPECTEDPASS) |\*\*\*(Failed|Exception|Timeout)|^(FAIL|ERROR): |^\[  FAILED  \] [A-Za-z_]|^[^ ]+ +\(Wstat: [0-9]+ .*(Failed|Parse errors|Non-zero)' "${checklog_read:-$checklog}" |
    # googletest prints each failed test twice, with and without "(N ms)".
    sed -E 's/^(\[  FAILED  \] [^ ]+) \([0-9]+ ms\)$/\1/' | awk '!seen[$0]++')"
  if [[ -n "$failing" ]]; then
    echo
    head -n 10 <<<"$failing"
    count="$(wc -l <<<"$failing")"
    (( count > 10 )) && echo "... and $((count - 10)) more"
  fi

  shopt -s nullglob globstar
  test_logs=("$workdir"/**/meson-logs/testlog.txt "$workdir"/**/Testing/Temporary/LastTest.log "$workdir"/**/test-suite.log)
  # meson's verdict lines (" 58/320 suite - name  FAIL  0.45s ..."): the
  # test numbers, for picking testlog.txt's blocks (see check_failure_blocks).
  meson_failed="$(grep -E '^ *[0-9]+/[0-9]+ ' <<<"${failing:-}" | sed -E 's|^ *([0-9]+)/.*|\1|' | tr '\n' ' ')"
  # Every log with failures, not only the first: a recursive automake
  # build has a test-suite.log per directory, and stopping at the first
  # one hid the failures of every other directory. A
  # test-suite.log counts only when its own totals say something failed,
  # so a directory that passed isn't shown.
  local shown_logs=0 any_block=""
  for log in "${test_logs[@]}"; do
    case "$log" in
      */testlog.txt) block="$(check_failure_blocks "$log" "$meson_failed")" ;;
      */test-suite.log)
        cut_log_lines "$log" | head -n 20 | grep -qE '^# (FAIL|ERROR|XPASS): +[1-9]' || continue
        block="$(check_failure_blocks "$log")"
        # The serial harness, or a log without per-test sections: its head.
        [[ -n "$block" ]] || block="$(cut_log_lines "$log" | head -n 40)"
        ;;
      *) block="$(check_failure_blocks "$log")" ;;
    esac
    [[ -n "$block" ]] || continue
    any_block+="$block"$'\n'
    echo
    echo "--- failures in $log (first 3 distinct) ---"
    echo "$block"
    (( ++shown_logs >= 4 )) && break
  done
  # All shown blocks, for the executable lookup below.
  block="$any_block"

  # No test runner's results anywhere: a src_test that runs its own
  # commands, so what it printed is all there is to go on (e.g.
  # `./prog.exe --version` exits 42, and this section said nothing else).
  if [[ -z "$totals$failing${block:-}" ]]; then
    echo "--- end of $checklog (no test runner's results in it) ---"
    check_log_body | tail -n 20
  fi

  # meson prints each failing test's full environment and command on a
  # ">>> VAR=... /path/to/test.exe" line; otherwise fall back to the
  # first path that exists in the failing blocks (ctest's "Command:"
  # line) or the check log. Blocks come first and the toolchain's own
  # programs are skipped: the check log's compile lines name
  # /usr/bin/gcc.exe, which the diagnostic ran in place of
  # the test. ctest names the test without .exe
  # ("Command: \"/.../build/tests/main\""), so each path is also tried
  # with it added.
  cmd_line="$(grep -m1 -E '^>>> .*\.exe' "${checklog_read:-$checklog}")"
  exe="$(grep -oE '/[^ ]+\.exe' <<<"${cmd_line:-}" | tail -n1)"
  test_path="$(grep -oE '(^| )PATH=[^ ]+' <<<"${cmd_line:-}" | sed -E 's/^ ?PATH=//')"
  if [[ -z "$exe" ]]; then
    while IFS= read -r candidate; do
      [[ "$candidate" == /usr/* || "$candidate" == /bin/* ]] && continue
      for path in "$candidate.exe" "$candidate"; do
        [[ -f "$path" ]] && { exe="$path"; break 2; }
      done
    done < <(cat - "${checklog_read:-$checklog}" <<<"${block:-}" \
      | grep -oE '^Command: "[^"]+"|/[^ "]+\.exe' \
      | sed -E 's/^Command: "(.*)"$/\1/' \
      | awk '!seen[$0]++')
  fi
  if [[ -n "$exe" && -f "$exe" ]]; then
    echo
    echo "--- cygcheck $exe${test_path:+ (with the PATH meson gave the test)} ---"
    # Absolute paths: the test's own PATH needn't include /usr/bin.
    PATH="${test_path:-$PATH}" /usr/bin/cygcheck "$exe" 2>&1 | head -n 40
    echo
    echo "--- running $exe directly${test_path:+ (with the PATH meson gave the test)} ---"
    # -k: a test that handles SIGTERM can go on running after it
    # (e.g. a scheduler starts a shutdown that
    # waits on services nobody runs, and the step hung until the 6-hour
    # job limit). Into a file rather than $(...): a process the test left
    # behind would hold the pipe open, and $(...) waits for its EOF.
    run_log="$(mktemp)"
    (cd "$(dirname "$exe")" && PATH="${test_path:-$PATH}" /usr/bin/timeout -k 5 20 "$exe" </dev/null >"$run_log" 2>&1)
    run_status=$?
    head -n 20 "$run_log"
    rm -f "$run_log"
    echo "exit status: $run_status"
  fi
}


# --- Whether it ran anything --------------------------------------------
#
# A check that runs nothing passes just the same, so a green check says
# nothing about whether the recipe's src_test reaches upstream's test
# suite at all: cygport's default src_test (cygtest) only tries `make
# check` and `make test`, and a recipe whose src_test is `:` or that
# inherits a cygclass the suite isn't wired into passes without running
# anything. Recognized as "ran no tests":
#   - src_test printed nothing (the check log is only __log_init's
#     header: the cygport version and the PF/S/B/... = lines)
#   - cygtest's "No testsuite detected."
#   - top-level make's "Nothing to be done for 'check'/'test'" (a
#     recursive make prints it as make[N] for each subdirectory without
#     tests, even when another one runs the suite)
#   - ctest's "No tests were found", meson's "No tests defined.",
#     automake's "# TOTAL: 0", pytest's "collected 0 items"/"no tests ran",
#     googletest's "Running 0 tests", prove's "Files=2, Tests=0" (every
#     file skipped itself: "t/x.t .. skipped: TEST_X must be set")
#   - a recursive automake `make check` where no directory it entered has
#     anything to run (check_automake_runs_nothing; coreutils' man/ check
#     and gettext's po/ count as nothing)
#   - a qmake SUBDIRS `make check` that only recurses
#     (check_qmake_runs_nothing)
# A suite that ran but printed none of the totals these runners print
# isn't guessed at.
#
# The log alone can't tell that last case. automake's check depends on all,
# so a directory's all-local recipe prints its commands under `make check`
# as a test would (e.g. libtool --mode=execute copying a test binary that
# `make check` never runs), and make[N]'s "Nothing to be done" lines
# say nothing about the directories that printed something. What automake
# generated can: a directory with TESTS, check_PROGRAMS, check-local or the
# like has a recipe under check-am, or its own check rule.
#
# $1 is a Makefile. True when automake generated it and its check does
# nothing but go on to check-am or check-recursive. Written with $(MAKE)
# in the recipe when the directory has BUILT_SOURCES. A check-am that only
# builds check_PROGRAMS and the like (no TESTS) runs nothing either. Nor
# does a check-local that is only coreutils' man/ one (packages derived
# from coreutils carry it): it compares the list of man pages with the
# list of programs, and tests none of them.
automake_makefile_runs_no_tests() {
  awk '
    NR == 1 && !/^# Makefile\.in generated by automake/ { exit 1 }
    rule == "check-am" && /^\t\$\(MAKE\) \$\(AM_MAKEFLAGS\)( \$\(check_[A-Z]+\))+[ \t]*$/ { next }
    rule == "check-am" && /^\t\$\(MAKE\) \$\(AM_MAKEFLAGS\) check-local[ \t]*$/ { local_run = 1; next }
    rule == "check-local" && /^\t/ { local_bad = 1 }
    rule != "" && /^\t/ {
      if (rule != "check" || $0 !~ /^\t\$\(MAKE\) \$\(AM_MAKEFLAGS\) check-(am|recursive)[ \t]*$/) { bad = 1 }
      next
    }
    { rule = "" }
    /^check-local:/ {
      rule = "check-local"
      n = split($0, dep)
      for (i = 2; i <= n; i++) {
        if (dep[i] != "check-x-vs-1" && dep[i] != "check-programs-vs-x") local_bad = 1
      }
      if (n > 1) local_man = 1
      next
    }
    /^check-am:/ {
      rule = "check-am"; seen = 1
      if ($0 !~ /^check-am:[ \t]*all-am[ \t]*$/) bad = 1
      next
    }
    /^check:/ {
      rule = "check"
      if ($0 !~ /^check:[ \t]*(\$\(BUILT_SOURCES\)|check-am|check-recursive)?[ \t]*$/) bad = 1
    }
    END { exit (bad || !seen || (local_run && (local_bad || !local_man))) }
  ' "$1"
}

# $1 is a Makefile. True when it is gettext's po/ one (not automake's, from
# po/Makefile.in.in) and its check does nothing but build ("check: all",
# without a recipe). Every package with translations has one.
gettext_po_makefile_runs_no_tests() {
  awk '
    NR == 1 && !/^# Makefile for PO directory in any package using GNU gettext/ { exit 1 }
    rule && /^\t/ { bad = 1; next }
    { rule = 0 }
    /^check:/ { rule = 1; seen = 1; if ($0 !~ /^check:[ \t]*all[ \t]*$/) bad = 1 }
    END { exit (bad || !seen) }
  ' "$1"
}

# The directories `make check` went into, as make names them.
check_entered_dirs() {
  sed -nE "s/^make(\[[0-9]+\])?: Entering directory [\`']([^']+)'\$/\2/p" <<<"$1" | sort -u
}

# $1 is what src_test printed. True when it's cygport's own src_test running
# a recursive automake `make check` and neither $B nor any directory make
# entered has anything to run. A recipe's src_test may run more than make,
# and a directory that isn't automake's (or gettext's po/) may run anything,
# so both count as running something. Nor does this see a single-directory package, where make
# enters nothing: without an all-local there, "Nothing to be done" says so.
check_automake_runs_nothing() {
  local dir entered=0
  grep -qE '^[[:space:]]*(function[[:space:]]+)?src_test[[:space:]]*(\(\)|\{|$)' "${cygport_file:-}" 2>/dev/null && return 1
  automake_makefile_runs_no_tests "$B/Makefile" 2>/dev/null || return 1
  while IFS= read -r dir; do
    entered=1
    automake_makefile_runs_no_tests "$dir/Makefile" 2>/dev/null ||
      gettext_po_makefile_runs_no_tests "$dir/Makefile" 2>/dev/null || return 1
  done < <(check_entered_dirs "$1")
  (( entered ))
}

# $1 is what src_test printed. True when it is qmake's recursive `make check`
# (a SUBDIRS project) with no testcase anywhere: nothing but the lines that
# recurse into each subproject and make[N]'s own, with at least one "Nothing
# to be done". A testcase runs its program, which adds some other line.
check_qmake_runs_nothing() {
  local recurse="^(cd [^ ]+ && )?\( test -e Makefile[^ ]* \|\| [^ ]*qmake[^ ]* .*&& [^ ]*make -f Makefile[^ ]* check[[:space:]]*$"
  local dirs="^make(\[[0-9]+\])?: (Entering|Leaving) directory "
  local nothing="^make\[[0-9]+\]: Nothing to be done for [\`'\"]check['\"]"
  grep -qE "$recurse" <<<"$1" && grep -qE "$nothing" <<<"$1" || return 1
  ! grep -vE -e "$recurse" -e "$dirs" -e "$nothing" -e '^[[:space:]]*$' <<<"$1" | grep -q .
}

# $1 is what src_test printed (check_log_body); prints the reason, or
# nothing.
check_empty_reason_of() {
  local body="$1"
  # Not "${body//[[:space:]]/}": bash's global substitution is quadratic in
  # the string, minutes for a 2.5 MB log. grep -q stops at the first
  # non-space character.
  if ! grep -q '[^[:space:]]' <<<"$body"; then
    echo "src_test printed nothing"
  elif grep -q 'No testsuite detected' <<<"$body"; then
    echo "cygtest found no check or test target"
  elif grep -qE "^make: Nothing to be done for [\`'\"](check|test)['\"]" <<<"$body"; then
    echo "make's check/test target does nothing"
  elif grep -q 'No tests were found' <<<"$body"; then
    echo "ctest found no tests"
  elif grep -q '^No tests defined\.' <<<"$body"; then
    echo "meson found no tests"
  elif grep -qE '^# TOTAL: 0$' <<<"$body" && ! grep -qE '^# TOTAL: [1-9]' <<<"$body"; then
    echo "automake's test suite has no tests"
  elif grep -qE 'collected 0 items|no tests ran' <<<"$body"; then
    echo "pytest collected no tests"
  elif grep -qE '^\[=+\] Running 0 tests' <<<"$body" && ! grep -qE '^\[=+\] Running [1-9]' <<<"$body"; then
    echo "googletest ran no tests"
  elif grep -qE '^Files=[0-9]+, Tests=0,' <<<"$body" && ! grep -qE '^Files=[0-9]+, Tests=[1-9]' <<<"$body"; then
    echo "prove ran no tests"
  elif check_automake_runs_nothing "$body"; then
    echo "automake's Makefiles have no tests"
  elif check_qmake_runs_nothing "$body"; then
    echo "qmake's Makefiles have no tests"
  fi
}

# $1 is what src_test printed. Prints how many googletest runs started
# ("Running N tests from ...") and never reached their "N tests from ...
# ran." line, or nothing. googletest prints that line however the tests
# turned out, so without it the program ended partway through, and one
# that does so with exit status 0 (e.g. after a failed fork) passes
# cygport check. Counted rather than paired, since programs run in
# parallel interleave their lines. A log cut in the middle
# (cut_log_lines) can have lost either line, so there only a start with no
# end anywhere after it counts.
check_gtest_unfinished() {
  awk '
    /^\[=+\] Running [1-9][0-9]* tests? from / { started++; open = 1 }
    /^\[=+\] [0-9]+ tests? from .* ran\./ { ended++; open = 0 }
    /^\[\.\.\. [0-9]+ bytes of this log left out/ { cut = 1 }
    END {
      if (cut) { if (open) print 1 }
      else if (started > ended) print started - ended
    }' <<<"$1"
}

# The ctest tests of a run that stopped partway -- the step timed out on a
# hung one, say: each that started without reporting a result, then how
# many never started. A failed test's diagnostic says nothing about these.
# Each "Test project" line begins a run of its own numbering.
check_ctest_unfinished() {
  awk '
    function flush(   n, hung) {
      for (n in name) { print name[n] " did not finish"; hung++ }
      if (total > ran + hung) print total - ran - hung " of " total " test(s) never ran"
      split("", name); total = ran = 0
    }
    /^Test project / { flush() }
    /^ *Start +[0-9]+: / { n = $2; sub(/:$/, "", n); name[n + 0] = $3 }
    /^ *[0-9]+\/[0-9]+ +Test +#[0-9]+: / {
      split($1, of, "/"); total = of[2] + 0
      n = $0; sub(/^[^#]*#/, "", n); delete name[n + 0]; ran++
    }
    END { flush() }' <<<"$1"
}

# What src_test printed: everything after __log_init's header, whose
# last variable line is MAKEOPTS, with inform()'s colors stripped.
check_log_body() {
  awk 'header_done { print; next } /^MAKEOPTS = / { header_done = 1 }' "${checklog_read:-$checklog}" |
    perl -pe 's/\e\[[0-9;]*m//g'
}

# --- What it skipped ----------------------------------------------------
#
# A skipped test passes (or isn't counted) just the same, so nothing else
# on the run says the suite didn't cover it -- and a skip is often a
# missing BUILD_REQUIRES in disguise: a test script that looks for a tool
# and exits 0 when it's absent ("Missing foo, test skipped", which ctest
# counts as Passed), or
# a test upstream's build disables when an optional dependency isn't
# there ("Not Run (Disabled)" without libxml2).
#
# Read from the check log:
#   - ctest's "***Skipped" and "***Not Run (Disabled)" verdicts
#   - meson's SKIP verdicts
#   - automake's "SKIP: <test>" lines
#   - googletest's "[  SKIPPED ] Suite.name" lines
#   - pytest's "N skipped" totals
#   - prove's "t/x.t .. skipped: reason" lines (whole files)
# and from ctest's LastTest.log, which keeps every test's output (the
# check log only has the verdicts): each test whose output says skip,
# skipped or skipping, with the first two such lines. Shell trace lines
# (`set -x`'s "+ ...") are left out, since they echo the message before
# the script prints it, and so are totals of "0 skipped" or "skipped: 0".
check_skipped_tests() {
  perl -pe 's/\e\[[0-9;]*m//g' "${checklog_read:-$checklog}" | awk '
    # ctest: " 60/63 Test #60: test_cmd_stdin ......***Not Run (Disabled)   0.00 sec"
    # A plain "Not Run" is ctest not finding the executable ("Unable to
    # find executable: foo"): a failure, already in the totals, not a skip.
    /Test +#[0-9]+: .*\*\*\*(Skipped|Not Run \(Disabled\))/ {
      name = $0; sub(/.*Test +#[0-9]+: /, "", name); sub(/ .*/, "", name)
      why = $0; sub(/.*\*\*\*/, "", why); sub(/ +[0-9.]+ sec.*/, "", why)
      print name ": " why; next
    }
    # meson: " 3/12 suite - name   SKIP   0.01s   exit status 77"
    /^ *[0-9]+\/[0-9]+ .* SKIP / {
      line = $0; sub(/^ *[0-9]+\/[0-9]+ /, "", line); sub(/ +SKIP .*/, "", line)
      print line ": SKIP (meson)"; next
    }
    # automake: "SKIP: t/foo.sh"
    /^SKIP: / { name = $0; sub(/^SKIP: /, "", name); print name ": SKIP (automake)"; next }
    # googletest: "[  SKIPPED ] Suite.name (0 ms)" (and again in its
    # "listed below" summary; the totals line starts with a digit)
    /^\[  SKIPPED \] [A-Za-z_]/ { print $4 ": SKIP (gtest)"; next }
    # prove: "t/01-trivial-log.t .. skipped: The TEST_X variable must be set"
    # (a whole file skipping itself; subtests skipped inside a file that ran
    # show only with prove -v)
    /^[^ ]+ \.+ skipped(:|$)/ {
      name = $1; why = $0; sub(/^[^ ]+ \.+ skipped:? ?/, "", why)
      print name ": SKIP (prove)" (why != "" ? " " why : ""); next
    }
    # pytest: "=== 10 passed, 2 skipped in 1.23s ==="
    /^=+ .*[0-9]+ skipped/ { line = $0; gsub(/^=+ | =+$/, "", line); print "pytest: " line; next }
  '

  local log
  shopt -s nullglob globstar
  for log in "$workdir"/**/Testing/Temporary/LastTest.log; do
    cut_log_lines "$log" | perl -pe 's/\e\[[0-9;]*m//g' | awk '
      /^[0-9]+\/[0-9]+ Testing: / { name = $0; sub(/^[0-9]+\/[0-9]+ Testing: /, "", name); out = 0; n = 0; next }
      /^Output:$/ { out = 1; next }
      /^<end of output>$/ { out = 0; next }
      out && !/^\++ / && n < 2 {
        l = tolower($0)
        # Totals saying none did (doctest: "0 failed | 0 skipped",
        # TAU: "Total suites skipped:       0", munit: "0 (0%) test skipped").
        if (l ~ /(^|[^0-9])0 skipped/) next
        if (l ~ /(^|[^0-9])0 \(0%\) tests? skipped/) next
        if (l ~ /skipped: *0([^0-9a-z.]|$)/) next
        # An option prompt or usage text ("[select 0 to skip]", "(null to
        # skip)") says nothing about this run.
        if (l ~ /to skip/) next
        # A test case named after its parameters ("OP(n=1,skip=0,k=2): OK"):
        # "skip" there is a parameter name, not a verdict.
        gsub(/[(,]skip=[0-9]+[,)]/, ",", l)
        if (l ~ /(^|[^a-z_])skip(ped|ping|s)?([^a-z_]|$)/) {
          print name ": " $0; n++
        }
      }
    '
  done
  shopt -u nullglob globstar
}

# --- How many tests, and whether upstream has any ----------------------
#
# The totals the test runner printed, as one short string for the run
# summary ("ctest 97/101 passed", "meson 12/12 passed", "automake 8/8
# passed", "gtest 120/123 passed", "prove 10/10 passed"); empty when the log has none of these runners' totals.
check_test_counts() {
  local line total failed ok
  perl -pe 's/\e\[[0-9;]*m//g' "${checklog_read:-$checklog}" | awk '
    # ctest prints "100% tests passed out of 81" when nothing failed (no
    # failed count), and "97% tests passed, 3 tests failed out of 101" otherwise.
    /^[0-9]+% tests passed out of [0-9]+/ {
      t = $0; sub(/.*out of /, "", t); sub(/[^0-9].*/, "", t)
      ctest = t "/" t " passed"
    }
    /tests passed, [0-9]+ tests? failed out of [0-9]+/ {
      f = $0; sub(/.*passed, /, "", f); sub(/ test.*/, "", f)
      t = $0; sub(/.*out of /, "", t); sub(/[^0-9].*/, "", t)
      ctest = (t - f) "/" t " passed"
    }
    /^Ok: +[0-9]+/ { mok = $2; m += $2; meson = 1 }
    /^(Expected Fail|Fail|Unexpected Pass|Skipped|Timeout): +[0-9]+/ { m += $NF; meson = 1 }
    /^Expected Fail: +[0-9]+/ { mxfail = $NF }
    # A recursive build prints one "Testsuite summary" block per directory
    # with tests: summed over those. The same totals also come up in
    # copies of a test-suite.log (its header), which are not counted; a
    # log with no summary block keeps the last totals it shows.
    /Testsuite summary for / { insum = 1 }
    /^# TOTAL: [0-9]+/ { at = $3; auto = 1; if (insum) { sat += $3; summed = 1 } }
    /^# PASS: +[0-9]+/ { ap = $3; if (insum) sap += $3 }
    /^# XFAIL: +[0-9]+/ { axfail = $3; if (insum) saxfail += $3 }
    /^# ERROR: +[0-9]+/ { insum = 0 }
    # the automake serial harness (and old automake) has no "# TOTAL" block, only
    # "All 5 tests passed" / "1 of 5 tests failed" (or, with XFAIL,
    # "All 5 tests behaved as expected" / "1 of 5 tests did not behave as
    # expected"), between "====" lines.
    /^(=+ )?All [0-9]+ tests? (passed|behaved as expected)/ {
      n = $0; sub(/^(=+ )?All /, "", n); sub(/ .*/, "", n); st = n; sp = n; serial = 1
    }
    /^(=+ )?[0-9]+ of [0-9]+ tests? (failed|did not behave as expected)/ {
      f = $0; sub(/^(=+ )?/, "", f); sub(/ of .*/, "", f)
      n = $0; sub(/^(=+ )?[0-9]+ of /, "", n); sub(/ .*/, "", n); st = n; sp = n - f; serial = 1
    }
    # Per-test verdict lines ("PASS: t/foo.sh"), for logs with neither summary.
    /^(PASS): / { lp++; lt++ }
    /^(XFAIL): / { lxfail++; lt++ }
    /^(FAIL|XPASS|ERROR|SKIP): / { lt++ }
    # googletest, summed over every test executable that ran:
    #   "[==========] 123 tests from 10 test suites ran. (45 ms total)"
    #   "[  PASSED  ] 120 tests."
    /^\[=+\] [0-9]+ tests? from .* ran\./ {
      n = $0; sub(/^\[=+\] /, "", n); sub(/ .*/, "", n); gt += n; gtest = 1
    }
    /^\[ +PASSED +\] [0-9]+ tests?\./ {
      n = $0; sub(/^\[ +PASSED +\] /, "", n); sub(/ .*/, "", n); gp += n
    }
    # prove: "Files=2, Tests=10,  1 wallclock secs (...)" is the total over
    # the files that ran (a file that skipped itself adds none), and the
    # failures come from the per-file lines of the Test Summary Report:
    #   "t/02-signals.t (Wstat: 256 (exited 1) Tests: 5 Failed: 2)"
    /^Files=[0-9]+, Tests=[0-9]+/ {
      n = $2; sub(/^Tests=/, "", n); sub(/,$/, "", n); pt += n; prove = 1
    }
    /^[^ ]+ +\(Wstat: .* Tests: [0-9]+ Failed: [0-9]+\)/ {
      f = $0; sub(/.* Failed: /, "", f); sub(/\).*/, "", f); pf += f
    }
    END {
      if (summed) { at = sat; ap = sap; axfail = saxfail }
      if (ctest != "") print "ctest " ctest
      else if (meson) print "meson " mok "/" m " passed" (mxfail > 0 ? " (" mxfail " expected fail" (mxfail > 1 ? "s" : "") ")" : "")
      else if (auto && at > 0) print "automake " ap "/" at " passed" (axfail > 0 ? " (" axfail " expected fail" (axfail > 1 ? "s" : "") ")" : "")
      else if (serial && st > 0) print "automake " sp "/" st " passed"
      else if (lt > 0) print "automake " lp "/" lt " passed" (lxfail > 0 ? " (" lxfail " expected fail" (lxfail > 1 ? "s" : "") ")" : "")
      else if (gtest && gt > 0) print "gtest " gp "/" gt " passed"
      else if (prove && pt > 0) print "prove " (pt - pf) "/" pt " passed"
    }'
}

# What in $S says upstream has a test suite: prints a short evidence
# string, or nothing. Only meant for a check that ran no tests, to tell
# "upstream has none" from "src_test doesn't reach them". Bash and grep
# only, over the top two levels of the tree (and tests/, test/ below
# it): a hint for a human, not a proof.
check_upstream_tests_hint() {
  local f
  [[ -d "${S:-}" ]] || return 0
  for f in "$S"/CMakeLists.txt "$S"/*/CMakeLists.txt; do
    [[ -f "$f" ]] || continue
    if grep -qiE '^[[:space:]]*(enable_testing|include[[:space:]]*\([[:space:]]*CTest|add_test)[[:space:]]*\(' "$f" 2>/dev/null; then
      echo "${f#"$S"/} calls enable_testing()/add_test()"; return 0
    fi
  done
  for f in "$S"/meson.build "$S"/*/meson.build; do
    [[ -f "$f" ]] || continue
    if grep -qE '^[[:space:]]*test[[:space:]]*\(' "$f" 2>/dev/null; then
      echo "${f#"$S"/} calls test()"; return 0
    fi
  done
  for f in "$S"/Makefile.am "$S"/*/Makefile.am; do
    [[ -f "$f" ]] || continue
    if grep -qE '^[[:space:]]*(TESTS|check_PROGRAMS|check_SCRIPTS)[[:space:]]*\+?=' "$f" 2>/dev/null; then
      echo "${f#"$S"/} defines TESTS/check_PROGRAMS"; return 0
    fi
  done
  for f in "$S"/tests "$S"/test "$S"/t; do
    if [[ -d "$f" ]] && [[ -n "$(ls -A "$f" 2>/dev/null)" ]]; then
      echo "${f#"$S"/}/ exists"; return 0
    fi
  done
  return 0
}

# For a check that ran no tests and where upstream has none either: the
# executables in $D/usr/bin that start and answer `--version` or `--help`
# with exit status 0 and some output, one "<exe> <flag>" per line (at
# most 5): candidates for a smoke-test src_test. An exe that happens to
# ignore its arguments and run for real is cut off by the timeout and left
# out. Each runs in a scratch directory: one that ignores the flag may
# write files where it runs, and the package directory's get committed.
check_smoke_candidates() {
  local f flag found=0 out scratch
  [[ -d "${D:-}/usr/bin" ]] || return 0
  scratch="$(mktemp -d)" || return 0
  for f in "$D"/usr/bin/*.exe; do
    [[ -f "$f" ]] || continue
    for flag in --version --help; do
      out="$(cd "$scratch" && PATH="$D/usr/bin:$PATH" timeout -k 2 10 "$f" "$flag" </dev/null 2>&1)" || continue
      [[ -n "$out" ]] || continue
      echo "$(basename "$f" .exe) $flag"
      found=$((found + 1))
      break
    done
    (( found < 5 )) || break
  done
  rm -rf "$scratch"
  return 0
}

# Whether the recipe's src_test is only a smoke test: it says so with a
# `# smoke test` comment (e.g. one that builds its own program), or its
# commands are all `verbose ./<exe> ...` (or `verbose ${B}/...`) runs of
# a built program with a version or help flag (not a test program), at
# least one, plus `cd`, `export` and comments -- no test runner (cygtest,
# make check, ctest, meson test, a test script). Reads the recipe in $cygport_file.
check_is_smoke_test() {
  [[ -f "${cygport_file:-}" ]] || return 1
  awk '
    /^src_test[[:space:]]*\(\)/ { on = 1; next }
    on && /^\}/ { exit }
    on {
      line = $0
      sub(/^[[:space:]]+/, "", line); sub(/[[:space:]]+$/, "", line)
      if (line ~ /^# smoke test/) { marked = 1; next }
      if (line == "" || line == "{" || line ~ /^#/) next
      if (line ~ /^(cd|export)[[:space:]]/) next
      if (line ~ /^verbose[[:space:]]+(\.\/|\$\{?B\}?\/|\$\{?S\}?\/)[^[:space:]|;&]*[[:space:]]+(-V|-v|-h|--version|--help|-\?)$/ && line !~ /[;&|]/ && tolower(line) !~ /(test|check)[^[:space:]\/]*[[:space:]]/) { runs++; next }
      bad = 1
    }
    END { exit !(marked || (runs > 0 && !bad)) }
  ' "$cygport_file"
}

# --- The section --------------------------------------------------------

# Appends each line of $1 to the report.
say_lines() {
  local line
  while IFS= read -r line; do
    say "$line"
  done <<<"$1"
}

# The section's work, run in a child bash by audit_check (below) with
# `say` writing to a file: it reads the whole check log several times,
# and a log of hundreds of MB would otherwise hold the Audit recipe step
# until its own timeout, losing every other section with it.
audit_check_body() {
  local body unit failed total skipped count lines max_lines=30 smoke unfinished
  check_verdict="" check_empty_reason="" check_skipped="" check_tests="" check_upstream_tests=""
  say ""
  say "== Check =="
  if [[ ! -f "${checklog:-}" ]]; then
    check_verdict=unknown
    say "check: unknown (no check log at '${checklog:-(unset)}' -- check never got as far as running src_test, or timed out before cygport created it)"
    return 0
  fi
  [[ -z "${checklog_note:-}" ]] || say "note: $checklog_note"

  if [[ "$check_outcome" == failure ]]; then
    check_verdict=failed
    say "check: FAILED"
    say ""
    say_lines "$(check_failure_diagnostic)"
    unfinished="$(check_ctest_unfinished "$(check_log_body)")"
    if [[ -n "$unfinished" ]]; then
      say ""
      say_lines "$(sed 's/^/check-unfinished: /' <<<"$unfinished")"
    fi
  else
    body="$(check_log_body)"
    check_empty_reason="$(check_empty_reason_of "$body")"
    unfinished="$(check_gtest_unfinished "$body")"
    unit="$(grep '^unit testing ' <<<"$body")"
    failed="$(sed -n 's/^unit testing failed: *//p' <<<"$unit")"
    if [[ -n "$check_empty_reason" ]]; then
      check_verdict=empty
      check_upstream_tests="$(check_upstream_tests_hint)"
      say "check: empty ($check_empty_reason) -- see whether upstream has a test suite src_test doesn't reach"
      [[ -z "$check_upstream_tests" ]] || say "check-upstream-tests: upstream has tests that were not run ($check_upstream_tests)"
      if [[ -z "$check_upstream_tests" ]]; then
        smoke="$(check_smoke_candidates)"
        if [[ -n "$smoke" ]]; then
          say "check-smoke-test: upstream has no tests; these installed programs run and exit 0, so src_test could call them as a smoke test:"
          say_lines "$(sed 's/^/  /' <<<"$smoke")"
        fi
      fi
      say ""
      say "--- end of $checklog ---"
      say_lines "$(tail -n 20 <<<"$body")"
    elif [[ -n "$failed" && "$failed" != 0 ]]; then
      check_verdict=failed
      total="$(sed -n 's/^unit testing total : *//p' <<<"$unit")"
      say "check: FAILED ($failed of $total unit tests failed, though cygport check passed)"
      say ""
      say_lines "$unit"
    elif [[ -n "$unfinished" ]]; then
      check_verdict=failed
      say "check: FAILED ($unfinished googletest run(s) ended without a summary, though cygport check passed)"
      say ""
      say "--- end of $checklog ---"
      say_lines "$(tail -n 20 <<<"$body")"
    else
      check_verdict=passed
      say "check: passed"
    fi
  fi

  check_tests="$(check_test_counts)"
  # A passing src_test that only starts the program has no runner totals
  # to show; say what it is, so "passed" isn't read as a test suite.
  if [[ -z "$check_tests" && "$check_verdict" == passed ]] && check_is_smoke_test; then
    check_tests="smoke test"
  fi
  [[ -z "$check_tests" ]] || say "check-tests: $check_tests"

  skipped="$(check_skipped_tests | awk '!seen[$0]++')"
  [[ -n "$skipped" ]] || return 0
  # Tests, not lines: LastTest.log can give one test two lines.
  count="$(sed 's/: .*//' <<<"$skipped" | sort -u | wc -l | tr -d ' ')"
  lines="$(wc -l <<<"$skipped" | tr -d ' ')"
  check_skipped="$count"
  say ""
  say "check-skipped: $count test(s) -- a tool or library missing from BUILD_REQUIRES may be why"
  say_lines "$(head -n "$max_lines" <<<"$skipped")"
  (( lines > max_lines )) && say "... and $((lines - max_lines)) more line(s)"
  return 0
}

# --- Bounded ------------------------------------------------------------
#
# audit_check_body in a child bash under timeout(1), so a check log too
# large to read in time costs this section only: what it had printed by
# then is kept, and the verdict is `unknown`, not `passed`. The seconds
# come from AUDIT_CHECK_TIMEOUT_SECONDS (default 300). The child needs
# the cygport variables exported, and gets say() as a file append; the
# verdict variables come back through a file. An absolute path, since
# audit_recipe.sh has changed to the package directory by the time the child
# sources it, and a relative BASH_SOURCE wouldn't survive that.
check_sh="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

audit_check() {
  local out vars rc line secs="${AUDIT_CHECK_TIMEOUT_SECONDS:-300}"
  check_verdict="" check_empty_reason="" check_skipped="" check_tests="" check_upstream_tests=""
  case "$check_outcome" in
    success|failure) ;;
    *) return 0 ;;  # never ran (an earlier step failed), or cancelled
  esac
  out="$(mktemp)"
  vars="$(mktemp)"
  export checklog checklog_read checklog_note workdir B S D logdir cygport_file check_outcome
  timeout -k 5 "$secs" bash -c '
    source "$1"; source "$2"
    out_file=$3; say() { printf "%s\n" "$*" >> "$out_file"; }
    audit_check_body
    printf "check_verdict=%q\ncheck_empty_reason=%q\ncheck_skipped=%q\ncheck_tests=%q\ncheck_upstream_tests=%q\n" \
      "$check_verdict" "$check_empty_reason" "$check_skipped" "$check_tests" "$check_upstream_tests" > "$4"
  ' _ "$(dirname "$check_sh")/../cygwin_path.sh" "$check_sh" "$out" "$vars"
  rc=$?
  while IFS= read -r line; do
    say "$line"
  done < "$out"
  if (( rc == 124 || rc == 137 )); then
    check_verdict=unknown check_empty_reason="" check_skipped="" check_tests="" check_upstream_tests=""
    say ""
    warn "the Check section didn't finish in ${secs}s (a check log too large to read?) -- the test side of the audit was cut off; what the section printed so far is above"
  else
    # shellcheck disable=SC1090
    [[ -s "$vars" ]] && source "$vars"
  fi
  rm -f "$out" "$vars"
  return 0
}
