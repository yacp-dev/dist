# Install and package failures, missing contents

## Pinned `cyg*-N.dll` missing: only a static library was built

cygport doesn't set `BUILD_SHARED_LIBS`, so a plain `add_library()` is
static. Upstream replacing explicit `_shared` targets changes this silently.

- Look for: `add_library` in the new source, on a bump.
- Fix: `-DBUILD_SHARED_LIBS:BOOL=ON`.

## `diff: recursive directory loop` / `*** ERROR: diff failed`

A symlink in the source points to its own directory. `DIFF_EXCLUDES`
matches basenames only, so it may drop real directories too.

- Fix: `CYGPORT_USE_UNSTABLE_API=1` and
  `src_unpack_hook() { verbose rm -f <symlink>; }`.

## `insopts: command not found`; installed files are 0644

cygport has no `insopts`; `doins` always installs 0644, and the build stays
green.

- Fix: `verbose chmod 600 ${D}/etc/<file>` (before `make_etc_defaults`,
  which keeps the mode). Check the mode in the tarball.

## Man pages via docbook2X or a2x fail, or are silently skipped

- asciidoc with db2x needs `asciidoc`, `docbook2X`, `docbook-xml45` and
  `libiconv` (`/usr/bin/iconv`, exit 127). Audit's "no evidence of use" for
  the last two is a false positive.
- `a2x` needs `docbook-xml45` too (`xmllint --nonet` exit 3).
- meson may skip man pages on a green build.

## License texts in subdirectories aren't shipped

`LICENSE_URI="<subdir>/LICENSE.md"` installs neither it nor its siblings,
and the audit stays clean. (as of 2026-12)

- Fix: `newdoc <path> LICENSE.<name>.md` in `src_install`; check the
  README's file list.

## Audit reports GPL-3.0 text in `COPYING` that the headers contradict

`COPYING` is a symlink to automake's copy in the upstream tree; it says
nothing about the project's license.

- Look for: `git ls-files -s COPYING` (mode 120000).
- Fix: take the license from the source headers, use an https
  `LICENSE_URI`, and, with the user's OK, stop shipping the generated file
  (`rm -f ${S}/COPYING` in `src_install`; removing it from `${D}` doesn't
  stick).
