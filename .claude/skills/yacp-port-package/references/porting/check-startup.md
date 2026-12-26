# check: programs don't start, crash or hang

## A test fails with exit 127 and no message

A DLL is missing (Cygwin prints nothing). If the test sets
`ENVIRONMENT "PATH=..."`, that PATH was fixed at configure time and
`src_test`'s `PATH=` has no effect.

- Look for: `set_property(TEST ... ENVIRONMENT` in the CMake files.
- Fix: add the DLL directory to that PATH in the `.src.patch`.

## A test can't find its data files through `__FILE__`

`-ffile-prefix-map` rewrites it to `/usr/src/debug/<PF>/...`, and a later
`-fmacro-prefix-map` doesn't override it.

- Fix: under `if(CYGWIN)`, pass the real path as a compile definition and use
  it instead.

## `tcgetattr: Inappropriate ioctl for device`

CI has no terminal on stdin.

- Fix (propose it): `verbose script -qec "./${PN}.exe -V" /dev/null`, with
  `util-linux` in `BUILD_REQUIRES`.

## Curses tests are skipped, or hang the check

- Suites that `exit 77` without a tty:
  `script -qec "make -k ${MAKEOPTS} check" /dev/null`, `util-linux`,
  `TERM=${TERM:-xterm}`. Without `${MAKEOPTS}` the serial build alone can
  near the timeout.
- A per-test `timeout` needs `--foreground`, else every curses test fails.
- `TESTS = $(filter-out foo, ...)` doesn't filter `foo.exe`: use
  `foo$(EXEEXT)`, or an interactive test waits for input.
- `waddnstr`/`waddnwstr` return ERR for n == 0 (ncurses 6.5): a library that
  throws on ERR aborts. (as of 2026-12)

## `undefined reference` when a test builds one program

`cygmake foo` uses make's builtin rule, without the library.

- Fix: `cygmake foo.exe` (the automake target is `foo$(EXEEXT)`).

## SIGILL (exit 132) inside a dependency's DLL

The DLL was built with `-march=native` on a runner with AVX-512.

- Look for: `%zmm*`/`%ymm16` in gdb; `-march=native`, `--enable-opt`,
  `*_NATIVE`, `OPTIMIZE_NATIVE` in the dependency's recipe and build files.
  In CMake, check the build-type guard: cygport builds `RelWithDebInfo`, so a
  `Release`-only flag never applies.
- Fix the dependency (release bump), not the consumer.

## SIGSEGV in AVX2/AVX512 code, at random

GCC keeps the Win64 stack only 16-byte aligned (GCC PR 54412) but emits
aligned vector moves to it; it depends on the runner's CPU.

- Fix: `export CFLAGS="${CFLAGS} -Wa,-muse-unaligned-vector-move"`.
- Check a DLL: disassembly with `vmovdqa*`/`vmovaps` on ymm/zmm at
  `(%rsp)`/`(%rbp)`.

## SIGSEGV in `___chkstk_ms`

Locals larger than Cygwin's 2 MB main-thread stack (Linux: 8 MB).

- Fix the library (e.g. `static` thread-local), not the test's `--stack`.
- Also: if `ninja install` re-runs slow `ALL` targets and seems hung, use
  `cmake --install`. A generator starting dozens of background jobs may need
  `xargs -P $(nproc)` (cause inferred).

## `abort` with no message when an empty `u32string`/`u16string` is freed

Strings are copy-on-write, and only `string`/`wstring` share an empty
representation across modules. An inline (implicit) destructor in the exe
frees the DLL's static one.

- Look for: under gdb (with `cygwin-debuginfo`), `free` of
  `_S_empty_rep_storage`.
- Fix: declare the destructor out of line in the library.

## Parsing a copied string fails or segfaults, only on Cygwin

A `std::string` copy can share its buffer (COW), so an in-situ parser
(rapidjson `kParseInsituFlag`) on the copy corrupts the original. (The COW
cause is inferred from the symptom.)

- Fix: give the parser a real copy (`std::vector<char>`).

## SIGSEGV at the first `EXPECT_CALL`

gtest doesn't list Cygwin for `GTEST_HAS_PTHREAD`; code linked with bare
`-lgtest -lgmock` gets 0 while the DLLs have 1. (as of 2026-12, gtest 1.18)

- Fix:
  `export CPPFLAGS="${CPPFLAGS} -DGTEST_HAS_PTHREAD=1 -D_GNU_SOURCE"`.

## `*** buffer overflow detected ***` with lengths in bounds

newlib's `__strncpy_chk` also aborts when source and destination are within
`len` of each other; it can come from a system library. (read from the
source)

- Get the backtrace and see which condition fired before patching.

## Test gets empty output and exit status 0

A double free at exit dies without flushing the buffered stdout.

- Fix: build on macOS with `-fsanitize=address
  -fsanitize-recover=address` (`ASAN_OPTIONS=halt_on_error=0`), run the same
  inputs, fix the memory bug. libtool may not relink: remove the binary.

## A string-sentinel pointer comparison fails under LTO

PE/COFF ld doesn't merge identical literals across LTO partitions:
`x == SENTINEL` is false, seen as a SIGSEGV far away.

- Look for: `strings -a prog.exe | grep -c <literal>` above 1.
- Fix: a named array (`static const char x[] = "...";`), narrower than
  `-fno-lto`.

## SIGSEGV near `main` after a constructor patches it

An exe's constructors run from `__main()`, inside `main`; a DLL's run before
`main`. A trampoline written over `main`'s entry from a static constructor
crashes on return.

## Any program using a DLL hangs at load

A global constructor that queries the system (hwloc topology, hostname) can
deadlock under the Windows loader lock; `timeout` may not kill it
(`taskkill /F` does).

- Fix: make it a function-local static.
- oneTBB 2023.2.0-1bl1 has this (TCM's hwloc loader): check dist's version
  is newer. (as of 2026-12)

## A script hangs on a here-string slightly over 64 KiB

The CI's bash hangs before the command starts. (as of 2026-12, bash 5.2.21)

- Fix: `BASH_COMPAT=50`, or `printf '%s\n' "$x" | cmd`.

## The check times out on the first test of a pipe-polling program

`poll()` never sets `POLLHUP` for a pipe: EOF is `POLLIN` and `read()` 0.
The shipped program hangs too.

- Fix: close as soon as a read sees EOF; don't wait for `POLLHUP`.

## A multithreaded `fork()` hangs

A library's `pthread_atfork` prepare handler takes all its locks (Windows
SRWLOCKs on Cygwin) and `fork()` never returns, while other threads wait on
those locks. (the mechanism inside Cygwin's fork is inferred; as of
2026-12)

- Look for: `pthread_atfork` with a prepare handler; a fork test that times
  out.
- Fix: under `__CYGWIN__`, register the child handler only, after checking
  that it works without the prepare handler.

## Getting a backtrace of a crashing server

Look into a failed run with `dispatch_diagnose.sh` first.

No `.stackdump` appears, and a gdb wrapper in place of the binary hangs the
harness.

- Start the server yourself under
  `gdb -q -batch -ex run -ex bt --args ... > gdb.log 2>&1 &`, point the suite
  at it as an external server under `timeout`, then print the log. `src_test`
  runs under `set -e`: add `|| :` to the cleanup.

## `check: passed` but the gtest suite never ran (PoCL)

`child_info_fork::abort` kills the test program, which can still exit 0.

- Look for: gtest's `[  PASSED  ]`/`[  FAILED  ]` summary at the end of the
  log. Fail `src_test` when no report is written.

## `unbuffer: command not found`

Cygwin's `expect` has no `unbuffer`.

- Fix: `stdbuf -oL cmd`.

## `venv.create(with_pip=True)` fails

`ensurepip` has no bundled wheels; `python312-pip` doesn't help, and the
real error is swallowed. (as of 2026-12)

- Fix: `venv.create(system_site_packages=True, with_pip=False)`, then the
  system pip with `--prefix <venv>`.
- Also no PyYAML for 3.12 (`python3-yaml` is an obsolete stub) and no boto3:
  install with pip.
