# check: results differ from Linux

## Double-double or fused-result tests fail; `fma(a,b,-(a*b))` is 0

newlib's `fma()` is `(x*y)+z`, two roundings. The build is green.
(as of 2026-12)

- Size it locally: build with a `-include` shim defining `fma` that way
  (`-ffp-contract=off`).
- A fix: under `__CYGWIN__`,
  `#define fma(x,y,z) ((double)((__float128)(x)*(y)+(z)))`.

## Geometry tests off by less than 1 ulp

newlib's `atan2` and `hypot` are within 1 ulp but not correctly rounded;
glibc's `hypot` is.

- Confirm: print results in `%a` from a program run before the test target,
  and compare with mpmath.

## `nexttowardl` from `-0.0L` has the wrong sign

Only `long double`, from -0. A newlib bug; whether to work around it is the
user's call. (as of 2026-12)

## Tests depend on the order of equal elements

`qsort`/`qsort_r` order ties differently from glibc's, and `mergesort` isn't
declared.

- Fix: a stable sort (e.g. insertion sort) in the source.

## An option string is reported as a value (`Invalid address: -o`)

`getopt()` doesn't permute: parsing stops at the first operand.

- Fix: move options before operands in the test script (portable, no Cygwin
  check needed).

## NLS output shows `(null)`, garbled text, or SIGSEGV

`printf` mishandles long positional formats (`%10$` and up, `*1$` widths).
The exact trigger is unknown. (as of 2026-12)

- Look for: positional formats in the translations.
- Disabling NLS drops translations: ask the user.

## Reverse lookup of 127.0.0.1 gives the computer name

- Fix the expectation: `gethostname()` under `__CYGWIN__`.

## Send fails right after a non-blocking `connect()`

- TCP: `send` gives `ENOTCONN`: wait and retry once (never drop the retry
  entirely, nor retry forever).
- AF_UNIX stream: `send` succeeds but the connection breaks: make this
  connect blocking.
- Probe both when patching a retry condition.

## `mmap` keeps failing after a test lowered `RLIMIT_AS`

Lowering the soft limit lowers the hard limit too. (as of 2026-12,
Cygwin 3.6; 3.7's source keeps them apart)

## Small buffers or caches fail: the page size is 65536

`sysconf(_SC_PAGESIZE)` returns the allocation granularity, so rounding can
yield zero pages.

- Fix: 4096 under `__CYGWIN__` when the value only aligns buffers (not
  `mmap`).

## A child forked from a thread crashes (SIGSEGV) reading the parent's data

Cygwin's `fork()` copies the calling thread's stack, not the other threads'
stacks. A child forked from a worker thread dies when it reads an object
that lives on another thread's stack; heap objects are fine, so only some
tests fail, often as a truncated or empty pipe read in the parent.

- Look for: `fork()` in code run on a `std::thread` or pthread.
- Fix: copy what the child needs into locals before `fork()`.

## `errno` is ENOENT after a successful `gmtime_r`/`localtime_r`

Cygwin's time zone lookup leaves `errno` set although the call succeeded.
A test that expects 0 there accepts ENOENT under `__CYGWIN__` (as of 2026-12).

## A wide `printf` reports an encoding error as EOVERFLOW, not EILSEQ

`swprintf()` given an invalid multibyte `%s` argument returns -1 with
`errno == EOVERFLOW`. Expect that under `__CYGWIN__` (as of 2026-12).

## A function pointer from a DLL differs from `&func` in the program

Without `dllimport`, `&func` in an executable is the import thunk, while
the DLL sees the function itself. A test comparing them uses
`extern void *__imp_func;` and compares with `__imp_func`.

## Tests fail on SHA-1 signatures: the system crypto policy

Cygwin's OpenSSL refuses SHA-1 / MD5-SHA1 signatures
(`invalid digest`, or a library's own "pkey context" error).
(as of 2026-12, OpenSSL 3.5)

- Fix: `export OPENSSL_ENABLE_SHA1_SIGNATURES=1` in `src_test` only.

## A socketpair whose peer closed or shut down

The first write still succeeds; only the next one fails (`EPIPE`, or
`ECONNRESET` after `shutdown(SHUT_RD)`). After such a write, data already
received is lost. (as of 2026-12)

- Look for: tests expecting `EPIPE` at once, or reading after a failed write.
- Fix: in a test of `EPIPE`, write once more first. Lost data has no fix.

## `kill()` on a child that is exiting fails

It can return `ESRCH` or `EPIPE` before the child is reaped.

- Fix: in the test, accept both under `__CYGWIN__` and let `waitpid` decide.
