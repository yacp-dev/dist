# Compile and link failures

## Stop finding errors one run at a time

For old or unmaintained sources, after the first compile failure: download
`cygwin-devel`, `gcc-core`, `gcc-g++` and the dependencies' `-devel`
tarballs from the mirror, extract them in the scratchpad, and run
`clang --target=x86_64-pc-cygwin -nostdinc -isystem ...` over all sources.
`nm` on the objects shows missing link libraries.

## `too many arguments to function` in old C

configure sets `CC="gcc -std=gnu23"`, where `void (*f)()` takes no
arguments; gcc 14 also rejects implicit int and declarations.
(as of 2026-12)

- Fix: `export CFLAGS="${CFLAGS} -std=gnu89"`. Then `grep` the green log for implicit
  declarations of pointer-returning functions.
- A compiler package records `$CC` in its binary: pass
  `ac_cv_prog_cc_c23=no` in `CYGCONF_ARGS` instead.

## `unknown type name 'wint_t'` in a gnulib package

configure reports no clean `__STDC_VERSION_STDDEF_H__`, and the generated
`lib/stddef.h` swallows `__need_wint_t`. (as of 2026-12, gcc 14)

- Fix: `gl_cv_clean_version_stddef=yes` in `CYGCONF_ARGS` (some gnulib
  versions: `gl_cv_stddef_idempotent=yes`).

## apertium: `UtfConverter` / `StringUtils` not found

Dropped in apertium 3.9. (as of 2026-12)

- Fix: move to `icu::UnicodeString` (`-licuuc`); libapertium may then be
  unneeded. `grep` for those headers when rebuilding old consumers.

## `redeclaration of enumerator`, or another name clash with a `w32api` header

A library header (`libusb.h`, ...) includes `windows.h` on Cygwin, which
pulls in `winscard.h`, `winioctl.h`, ..., and their names collide with the
source's.

- Fix in the recipe, not in the source:
  `export CFLAGS="${CFLAGS} -DWIN32_LEAN_AND_MEAN"` (and `CXXFLAGS`).
- Patch the source instead when:
  - an installed header includes that library header (users hit the clash,
    and the recipe's flag doesn't reach them);
  - part of the build needs a header the macro leaves out of `windows.h`;
  - the source has an unguarded `#define WIN32_LEAN_AND_MEAN` (redefinition,
    fatal with `-Werror`; `-DWIN32_LEAN_AND_MEAN=` matches an empty one).

## `expected unqualified-id before numeric constant` for `_X`, `_N`, ...

`<ctype.h>` defines the macros `_U _L _N _S _P _C _X _B`.

- Fix: rename the identifiers (don't `#undef`); `grep -rnwE '_[ULNSPCXB]'`
  over the whole tree at once.

## `undefined reference to __imp__ZTV...`

Cygwin isn't `_WIN32`, so `#ifndef _WIN32` export macros can fall to
`dllimport`.

- Fix: add `!defined(__CYGWIN__)` (or the reverse) to the guard.

## `'RTLD_NEXT' undeclared`

Cygwin has no `RTLD_NEXT` under any feature macro.

- Fix: none; don't try `_GNU_SOURCE`. Report the interposer code or tests as
  a Cygwin limitation.

## `'strdup' has not been declared` / implicit declaration under `-std=c++*` or `-std=c*`

Strict standard modes (`-std=c++17`, `-std=c11`, etc.) define
`__STRICT_ANSI__`, so newlib hides POSIX/GNU extensions such as `strdup`
unless a feature macro is active before the first standard header is
included (an in-source `#define _POSIX_C_SOURCE ...` placed after earlier
headers is too late).

- First check whether `_GNU_SOURCE` is defined; if not, try
  `CXXFLAGS="${CXXFLAGS} -D_GNU_SOURCE"` (or `CFLAGS`) before patching
  the source.

## ncurses: `invalid use of undefined type 'struct term'`

With `NCURSES_INTERNALS`, `term.h` leaves `struct term` opaque.
(as of 2026-12, ncurses 6.5)

- Fix: cast `cur_term` to `TERMTYPE *` for `->type`; replace `->Nttyb` with a
  saved `tcgetattr` copy and `def_prog_mode()`.

## `conflicting types for 'select'`, `redefinition of struct sockaddr`

`CHECK_INCLUDE_FILE(windows.h/winsock.h/winsock2.h)` succeeds through
w32api, and the code then includes winsock.

- Fix: `-DHAVE_WINDOWS_H:INTERNAL=0` (and `HAVE_WINSOCK_H`,
  `HAVE_WINSOCK2_H`) in `CYGCMAKE_ARGS`.
- Related traps: `if(WIN32)` selecting a static build leaves `dllimport`
  macros dangling (`WIN32 OR CYGWIN`); an imported SHARED target needs
  `IMPORTED_IMPLIB`.

## `undefined reference to GC_throw_bad_alloc`

`gc_cpp.h` users need `-lgccpp` before `-lgc`. (as of 2026-12, gc 8.2)

## libyaz consumers: missing ICU headers or `-lgcrypt`

`libyaz-devel` doesn't pull them in: add `libicu-devel`,
`libgcrypt-devel`, `libgpg-error-devel`. Audit's "no evidence of use" for
the last two is a false positive. (as of 2026-12)

## qhull is silently turned off

There is no shared non-reentrant libqhull, so `find_library(qhull)` fails on
an otherwise working build. (as of 2026-12, qhull 2020.2)

- Fix: `-DQHULL_LIBRARY:FILEPATH=/usr/lib/libqhullstatic.a`, add `Qhull` to
  `LICENSE`, ship `/usr/share/doc/qhull/COPYING.txt`, drop `-lqhull` from the
  installed `.pc`.

## A tool or compiler the recipe never listed isn't found

Recipes from before dorgann were built locally with tools already installed
(e.g. `Unknown compiler gfortran`): a recipe gap, not a CI regression.

- Fix: compare the README's "Build requirements" and add what's missing
  (`gcc-fortran` yes; `gcc-core`/`gcc-g++` no).
- Those builds were in a **Release** configuration: a file the old README
  lists and CI no longer installs may come from a `CONFIGURATIONS` /
  `$<CONFIG:...>` install rule. Fix the rule in the `.src.patch` rather than
  forcing `CMAKE_BUILD_TYPE`.

## A loaded module crashes on its first call into the program

The modules link against the program's import library, which names the
executable as it was linked, not as it is installed, so Windows loads a
second image with its imports unresolved.

- Look for: `objdump -p <module>.dll | grep 'DLL Name'` naming an `.exe`
  that isn't installed.
- Fix: link the program with a `.def` file holding
  `NAME "<installed>.exe"`.

## `ld: unrecognized option '-z'`

The build passes ELF linker options (`-Wl,-z,defs`, `-z,now`, `-z,relro`,
...), which the PE linker doesn't accept.

- Look for: `-Wl,-z` in the build files (`recipe_lint.sh --source` warns).
- Fix: leave them out on Cygwin where the build adds them (CMake:
  `$<NOT:$<PLATFORM_ID:CYGWIN>>`, or `if(NOT CYGWIN)`), in the
  `.src.patch`. When they come from `LDFLAGS` or a variable the recipe can
  set, override that instead.
