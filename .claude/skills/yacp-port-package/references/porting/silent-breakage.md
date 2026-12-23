# Green build, broken package

Problems the build says nothing about: it succeeds, and the package is
wrong. Read this in the preflight and when drafting a new recipe, and run
the "Look for" of each entry that could apply.

## Code guarded with `__linux__` that Cygwin needs

A `.src.patch` or distro patch wraps `#if defined(__linux__)` around more
than an `#include`: the code that used a macro from the header goes too,
so a value is never set or a feature is gone.

- Look for: `+#if.*__linux__` in the `.src.patch` and `PATCH_URI` patches;
  read what each guard encloses.
- Fix: when only a macro is missing (e.g. `KERNEL_VERSION` from
  `<linux/version.h>`), define it under `#ifndef` as the Linux header does
  and keep the code.

## Vendored header compiled against the system library

The option selecting a system library changes only the link: a source file
still has `#include "3rdparty/<lib>/<lib>.h"`. ABI mismatch, SIGSEGV at
run time.

- Look for: Audit recipe reporting a vendored header as compiled although
  the system library is linked; `grep` the include path.
- Fix: patch the include to `<lib.h>`. Don't add the vendored license.

## Weak data tables in headers read the wrong address

`const T table[] __attribute__((weak)) = {...}` in a header builds, but on
PE/COFF references read from a wrong address: garbage values.

- Look for: `__attribute__((weak))` (or a macro for it) on data.
- Fix: `static const`. When a checksum test differs for table-driven data,
  compute it locally from the tables before blaming a missing feature.

## Template static data members: one copy per DLL and per exe

A static data member of a class template defined in a header exists in the
DLL and again in each program (ELF merges them). What the DLL initializes
is zero in the program: wrong results, or "invalid value" errors.

- Look for: static members of templates that the library initializes;
  compare data symbols of the DLL and a test program with `nm`.
- Fix: in the public header, under `__CYGWIN__` and not while building the
  DLL, `extern template` for those members only (a whole-class explicit
  instantiation compiles unused, broken members).

## Large file support lost in an old configure test

Cygwin has no `off64_t`, `open64` or `lseek64` (`off_t` is 64-bit). A
hand-written test for them fails, and the package is limited to 2 GB.

- Look for: `off64_t`/`open64` in `configure.ac`/`configure.in`; "Large
  File Support not present" in the configure log.
- Fix: make Cygwin define upstream's LFS macro and use
  `off_t`/`open`/`lseek` (`*.h.in` changes go in a `PATCH_URI` patch).
  Then check the tests' default data sizes, which may grow.

## Bundled libltdl hides the DLL's own API

A DLL that whole-archives libtool's convenience libltdl exports only the
libltdl symbols (its export marks turn auto-export off, as far as the fix
shows). Green as long as nothing in the build links against the DLL.

- Look for: `libltdl` in a library's `_LIBADD`; examples or tools a
  `.src.patch` removes from `SUBDIRS`; `nm usr/lib/lib*.dll.a` without the
  library's own symbols.
- Fix: `-Wl,--export-all-symbols` in that library's `_LDFLAGS`.

## A Makefile's OpenMP probe finds nothing

A probe such as `$(CC) -x c -fopenmp -o /dev/null -` can report no OpenMP
on CI, and the build goes on without it (the `/dev/null` cause is
inferred, not confirmed). (as of 2026-12)

- Look for: `-fopenmp` in the compile log of a Makefile package that has an
  OpenMP probe.
- Fix: set the Makefile's OpenMP variable explicitly.

## Fortran `MPI_IN_PLACE` is not recognized (Open MPI)

`mpi_allreduce`, `mpi_iallreduce`, `mpi_reduce` given `MPI_IN_PLACE` from
Fortran return wrong values with `ierr` 0: the sentinel is a common block,
one copy per DLL and exe. `MPI_STATUSES_IGNORE` is likely affected too
(read from the code, not reproduced). The C `MPI_IN_PLACE` works.
(as of 2026-12, Open MPI 4.1.6)

- Look for: `MPI_IN_PLACE`, `MPI_STATUSES_IGNORE` in Fortran sources.
- Fix: `ld --wrap` the Fortran symbols with a C shim that replaces this
  image's sentinel with C `MPI_IN_PLACE`; link it into every image and keep
  it out of the DLL's exports.

## `-lmimalloc` does not replace `malloc`

`cygmimalloc-3.dll` exports only `mi_*`, no `malloc`/`free`.
(as of 2026-12, mimalloc 3.7.2)

- Look for: a bundled mimalloc override swapped for the system library.
- Fix: `-include stdlib.h -include string.h -include mimalloc-override.h`
  and `-lmimalloc`. Not for a library whose callers `free()` its results.

## `'windows'` / `_WIN32` gates skip Cygwin, whose ABI is Win64 PE

meson's `host_machine.system()` is `cygwin` and `_WIN32` is undefined.

- dllexport flags gated on `'windows'` are skipped, so ld auto-exports, and
  nasm symbols land in the import library as data with no thunk
  (`__imp_X` without `T X`): programs fail with `Invalid relocation`.
  Fix: `in ['windows', 'cygwin']`, and `__CYGWIN__` on the dllexport macro.
- `#ifdef _WIN32` choosing calling-convention facts (callee-saved rdi/rsi,
  shared integer/FP argument slots) takes the SysV branch. Fix: include
  `__CYGWIN__`.
- Look for: `'windows'` and `_WIN32` in projects with x86_64 assembly.

## `TCP_FASTOPEN` without `MSG_FASTOPEN`

`setsockopt(TCP_FASTOPEN)` succeeds, but there is no `MSG_FASTOPEN` or
`TCP_FASTOPEN_CONNECT`: code that skips `connect()` and relies on
`sendto()` fails over TCP. (as of 2026-12)

- Look for: a TCP Fast Open option; failures in TCP queries only.
- Fix: turn the option off. In a kept build tree, also `-U` the cached
  `check_symbol_exists` result.

## libserialport cannot list ports

For Cygwin, libserialport is built without enumeration:
`sp_list_ports` returns `SP_ERR_SUPP`, and no port has USB metadata (read
from the 0.1.2 source, not run). A program that autodetects a device
builds green and never finds it.

- Look for: `sp_list_ports`, `sp_get_port_usb_vid_pid`.
- Fix: let the user name the port and open it with `sp_get_port_by_name`.

## A runtime dependency disappears on a version update

A library the old package linked is no longer used (the new version looks
for it differently, or it isn't available), and the build stays green
without the feature.

- Look for: "Runtime requirements" in the new README against the old one.
- Fix: find the lookup in the build files and add the dependency, or report
  the lost feature when nothing provides it.
