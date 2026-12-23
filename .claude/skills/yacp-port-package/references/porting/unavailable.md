# Features and dependencies Cygwin doesn't have

Check here before drafting a recipe or chasing a missing dependency. Versions
move: re-check an entry before giving up on a package.

## HDF5 Fortran bindings (`hdf5.mod` not found)

`libhdf5.settings` says `Fortran: OFF`; upstream may silently FetchContent a
whole HDF5 instead. (as of 2026-12, HDF5 2.2.0 and 1.14.6)

## Python 2

No `python2` in Cygwin, dist.yacp.dev or ports, so build scripts that need it
can't run. Raise it before drafting. (as of 2026-12)

## Ruby `ffi` gem

Build it from the `.gem` in `SRC_URI` into `${B}` (`gem install --local
--install-dir ... -- --enable-system-libffi`, `ruby-devel libffi-devel make`,
`GEM_PATH`). Check that generated data files have content: a green build can
ship empty ones. (as of 2026-12)

## pandoc

Man pages built only with pandoc are skipped. Don't add it or propose
building them; mention it in the report. (as of 2026-12)

## epoll / kqueue

No `sys/epoll.h` or `sys/event.h`. ports' `cygepoll` is unpublished, and its
`epoll_create` returns no real fd, so `close(epfd)` closes something else
(read from its source). Offer a `poll()` rewrite, fixing cygepoll, or
skipping; the user chooses. (as of 2026-12)

## Process-shared pthread primitives

`pthread_{mutex,cond}attr_setpshared(PTHREAD_PROCESS_SHARED)` is `EINVAL`.
Software locking in shared memory builds green and fails at run time.

## Passing file descriptors (`SCM_RIGHTS`)

`sendmsg` succeeds, `recvmsg` gets no control message. Report such test
failures as a Cygwin limitation; don't patch or disable the tests.

## `SOCK_SEQPACKET`, `MSG_WAITALL`

`AF_UNIX` `SOCK_SEQPACKET` is `EINVAL`, and blocking `recv` with
`MSG_WAITALL` spins once the peer closes. `RLIMIT_NOFILE` can't be lowered.

- Fix: `SOCK_DGRAM` (or framed stream) and a read loop under `__CYGWIN__`.
  Look for leftover processes when steps after the tests time out.

## gpgme's CMS protocol (`Not implemented`)

gpgme can't pass fds to `gpgsm`: CMS/S/MIME never works on a green build.

- Fix: propose another back-end (e.g. OpenSSL) if the package has one.

## CMAC in mbedtls

`MBEDTLS_CMAC_C` is off: no `mbedtls_cipher_cmac_*`. Also
`mbedtls_cipher_finish(ctx, NULL, NULL)` now writes through NULL. A macOS
clang build of this version gives wrong RSA results: verify on CI.
(as of 2026-12, mbedtls 2.23.0)
