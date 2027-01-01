---
name: yacp-port-package
description: >-
  Drive a yacp-dev/ports package update to a passing PR. Dispatches
  yacp-dev/dist's build-package workflow for the named package
  (creating the dorgann/<pkg>-<ver> branch, or rebuilding the one
  already there), and when the Windows/Cygwin build fails, investigates
  the log, fixes the recipe on that branch, commits, pushes and re-runs
  until it passes. Takes one argument: <pkg> (update to Repology's
  newest), <pkg>-<ver> (update to that version, or bump the release if
  it's the current one), or <pkg>-<ver>-<rel> (current release: build
  and deploy to dist; next release: gcc rebuild). Use this whenever the
  user names a ports/yacp package and wants it bumped, built, its PR
  made green, or its draft dorgann PR fixed — e.g. "/yacp-port-package
  knot", "ngtcp2 の PR 作って", "Catch2 のビルド直して" — even if
  they don't say "skill" or "workflow".
argument-hint: "<pkg> | <pkg>-<ver> | <pkg>-<ver>-<rel>"
---

# yacp-port-package

Get one package in [yacp-dev/ports](https://github.com/yacp-dev/ports) to a
ready (non-draft) PR, by looping: build on dorgann's CI → read the failure →
fix the recipe on the branch → build again.

One argument, whose shape decides what to do (Step 1 resolves it):

| Argument | Meaning |
|---|---|
| `<pkg>` | Update to the newest upstream version, found via Repology. Already current → say so and stop. |
| `<pkg>-<ver>` | Update to `<ver>`. Equal to the version in ports → bump only the release (`1bl1` → `1bl2`). |
| `<pkg>-<ver>-<rel>` | Equal to ports' version and release → build it as is and deploy it to dist (no PR). Same version, release one higher → gcc rebuild (`Rebuild with gcc-x.y.z`). Anything else → tell the user to give `<pkg>` or `<pkg>-<ver>` instead, and stop. |

`<pkg>` is the package's directory name in ports (`Catch2`; the resolver
also accepts `catch2`). A package not in ports yet takes `<pkg>-<ver>`
too: see "New packages" below.

## How the pieces fit (read once)

The build only runs on dorgann's `windows-latest` CI (`.github/workflows/build-package.yml`
in this repo, yacp-dev/dist). There's no local Cygwin, so every build
attempt is a workflow run, ~5–30 min each. Key behaviors:

- The workflow takes one `target` input, in the same three shapes as this
  skill's argument, and resolves it with the same
  `scripts/resolve_target.sh` (doc/spec.md 4.3) — except a bare `<pkg>`,
  which it refuses: Repology is looked up here, in Step 1.
- A `<pkg>-<ver>` dispatch bumps the recipe (or only its release). On
  success the workflow opens the PR on `dorgann/<pkg>-<ver>`; on failure
  it pushes the same branch as a **draft** PR — as long as the bump
  itself succeeded — and puts undefined-macro diagnostics in the run summary.
  No Issue is filed: the branch and draft PR are the record of a failed
  version.
- If `dorgann/<pkg>-<ver>` already exists, the dispatch automatically
  switches to branch-rebuild mode: it overlays the branch's changes onto
  master and rebuilds. So after pushing a fix, just dispatch the same
  target again. A version update or rebuild uses this from the start:
  the preflight (Step 1b) bumps the recipe here, fixes what it can tell
  will fail, and pushes the branch before the first dispatch. The workflow
  never bumps a version itself: a `bump` run with no branch is refused
  (**Require existing branch for version bump**). Only a release rebuild
  with no branch (`rebuild`/`gcc-rebuild`) still gets its own bump,
  `Bump release`.
- **The bot rewrites the branch on every run** (peter-evans/create-pull-request
  squashes everything into one `<pkg>-<ver>` commit and force-pushes). Your
  local branch is therefore stale after each run — always refresh it
  with `scripts/worktree.sh` (Step 4) before editing, or your push will
  be rejected or will clobber the bot's commit. For that reason the
  worktree lives only while you are editing and waiting on runs: remove
  it whenever you stop for the user, and recreate it for the next edit
  (Step 4, "Worktree lifetime").
- See `doc/spec.md` 4.5–4.6 for the full design if something here surprises you.

Helpers bundled with this skill (paths relative to this SKILL.md):

- `scripts/dispatch_build.sh --target T [-f key=val ...] [--wait]` — dispatches,
  prints `<run id> <run url>` (with `--wait`, chains directly into `wait_run.sh`).
- `scripts/dispatch_diagnose.sh --run ID --script FILE [--packages P] [--timeout MIN] [--wait]` —
  runs a diagnostic script in the build tree a run with a failed check
  kept, without rebuilding (doc/spec.md 4.9; "Test suite failures").
- `scripts/run_decision.sh --target T [-f key=val ...]` — rerun, wait or
  dispatch (Step 2).
- `scripts/repology_newest.sh --package P [--current V]` — the newest
  version on Repology, with ports-to-Repology names from
  `repology_names.tsv` (Step 1).
- `scripts/gcc_changed.sh --package P` — whether gcc changed since the
  README's build (Step 1, `gcc-rebuild`).
- `scripts/dep_available.sh --file F | --package P [--min V]` — whether
  the Cygwin mirror or dist.yacp.dev provides a dependency (Step 4).
- `scripts/publish_dist.sh --run ID [--dry-run]` — publishes a green
  deploy run's dist artifact ("Deploying", Step 2).
- `scripts/regen_src_patch.sh prepare|write ...` — rebases a `.src.patch`
  onto a new source in `cygport diff`'s shape (Step 4).
- `scripts/branch_state.sh --package P --version V` — the branch, PR,
  newest run and local-only commits, with a verdict (Step 1).
- `scripts/wait_run.sh --run ID [--attempt N] [--interval SECS]` — waits
  for a run of either workflow (one API call every 90 s), prints
  `<conclusion> <run url>`, exits 0 only on success. `--attempt N` waits
  for attempt N, after a re-run.
- `scripts/rerun_run.sh --run ID [--wait]` — re-runs a completed run's failed
  jobs and prints `<run id> <attempt>` for `wait_run.sh --attempt`
  (with `--wait`, chains directly into `wait_run.sh --attempt`) (Step 2).
- `scripts/failure_summary.sh --run ID --out DIR` — failed steps, the
  audit's diagnostics, the full failed log saved to `DIR` (Step 3).
- `scripts/run_log.sh --run ID` — the run's full log, from the jobs'
  own logs when `gh run view --log` leaves `Audit recipe` out (exit 3:
  neither has it). The three summary scripts read through it.
- `scripts/check_summary.sh --run ID` — the `cygport check` verdict,
  diagnostic, skipped and unfinished tests, and a timeout (Step 2).
- `scripts/success_checks.sh --run ID --package P --version V` — every
  check of a green run: PR, `cygport check`, recipe, Audit warnings, PR
  body (Step 2).
- `scripts/preflight_bump.sh --package P --version V --work DIR [--source URL]` —
  the bump in its own worktree, not pushed, and a report of what would
  fail (Step 1b).
- `scripts/summary_candidates.sh --recipe F [--package P]` — whether
  `SUMMARY` is over 80 characters, with shorter descriptions from GitHub,
  the homepage, Debian and Repology (Step 1b, "SUMMARY").
- `scripts/adopt_debian_summary.sh --recipe F [--package P] [--dry-run]` —
  the same, adopting Debian's whole-package description when one fits
  (Step 1b, "SUMMARY").
- `scripts/check_submodule_pins.sh --recipe F [--repo URL] [--ref TAG]` —
  the submodule commits in `SRC_URI` against the ones the tag records
  (Step 1b, "Submodules").
- `scripts/unused_cmake_args.sh --recipe F --source DIR [--old-source DIR]`,
  `scripts/cmake_min_version.sh --recipe F --source DIR` — run by the
  preflight; usable on their own.
- `scripts/worktree.sh --package P --version V [--remove]` — this
  session's worktree of the branch, created or refreshed without losing
  local work (Step 4).
- `scripts/git_snapshot_bump.sh --package P [--version V] [--dry-run]` —
  a git snapshot to upstream HEAD (Step 1).
- `scripts/distro_patches.sh --project NAME --version V --out DIR` — the
  distros' patches with pinned URLs ("Distro patches", Step 2).
- `scripts/gentoo_github_urls.sh --file F [--dry-run]` — rewrites a
  recipe's `gitweb.gentoo.org` URLs to the GitHub mirror, pinned to a
  commit ("Where things go in a recipe", Step 4).
- `scripts/pld_github_urls.sh --file F [--dry-run]` — the same for
  `git.pld-linux.org` file URLs, to `pld-linux/<package>` on GitHub.
- `scripts/fedora_pin_urls.sh --file F [--dry-run]` — pins a recipe's
  Fedora URLs on a branch (`raw/rawhide/f/`, `blob/`) to a commit.
- `scripts/debian_expand_urls.sh --file F [--dry-run]` — expands `${PN}`,
  `${PV}`, etc. in a recipe's Debian `PATCH_URI` URLs to literal values.
- `scripts/block_update.sh --package P --version V --blocked-by T --why-file F --unblock S ... --found-by T [--apply]` —
  the `update-blocked` Issue, closing the draft PR and deleting the
  branch ("Stopping"); without `--apply`, only the draft.
- `scripts/pin_git_rev.sh --file F [--rev SHA] [--dry-run]` — adds the
  `GIT_REV` a git recipe without `GIT_TAG`/`GIT_REV` was named from
  (Step 1b, "Git HEAD").
- `scripts/merge_pr.sh <PR | pkg-ver | branch>` — rebase & merge on GitHub,
  delete remote branch, pull master in `$PORTS_DIR`, and delete the local
  branch unless it holds unpushed work ("Merging").
- `scripts/format_build_requires.sh --dir DIR --file FILE` — rewrites
  `BUILD_REQUIRES`, `PATCH_URI`, `CYGCMAKE_ARGS`, and `DOCS` into one entry
  per tab-indented line.
- `scripts/add_build_requires.sh --file F PKG ...` — adds packages to
  `BUILD_REQUIRES` in that form (sorted place in a sorted list, else the
  end; a new one after the LICENSE block). Use it for every addition
  below.
- `scripts/new_recipe.sh --package P --version V --source URL --homepage URL [--replaces OLD] [--dry-run]` —
  a draft recipe for a package not in ports ("New packages", Step 1).
- `scripts/decompose_patch.py --patch P [--dest DIR] [--cygport FILE] [--drop-patch]` —
  decomposes a new-file-only `.src.patch` into individual files and adds them
  to `SRC_URI` (Step 1b).
- `scripts/tab_name.sh "<pkg>-<ver>"` — names this session's Herdr tab
  ("Tab name"; a no-op outside the Herdr app).
- `scripts/report_draft.sh --package P --version V [--target T] [--reused RUN] [--publish-run RUN]` —
  the Final report with every fact GitHub and ports hold filled in
  ("Final report").

### Tab name

Run `scripts/tab_name.sh <pkg>-<ver>` once, at the start of Step 1b, or
of Step 2 when Step 1b is skipped, so the user can tell which package
each session is about. Leave the name as is for the rest of the run: no
per-phase updates, and no clearing at the end.

### Porting notes

`references/porting/` holds Cygwin pitfalls, one `##` heading per symptom;
`grep` for the error text, or read the file for where you are:

| When | Read |
|---|---|
| Drafting a new recipe, or a dependency looks unavailable | `unavailable.md` |
| Preflight, and drafting a new recipe | `silent-breakage.md` (green builds that are broken: run each "Look for" that applies) |
| `cygport prep` or configure/CMake/meson fails | `configure.md` |
| Compile or link fails | `compile-link.md` |
| Install or package fails, or files are missing | `package.md` |
| `cygport check` crashes, hangs or doesn't start | `check-startup.md` |
| `cygport check` gives results unlike Linux | `check-results.md` |

A new pitfall that would help another package goes into one of these files,
not into session memory: a symptom heading, the cause, the fix, "(as of
YYYY-MM)" when it depends on a version, "inferred" when it wasn't
confirmed, and no name of the package that showed it. Show the user the
entry before committing it.

## Step 1: Resolve the argument

```bash
bash scripts/resolve_target.sh --repo yacp-dev/ports --target <arg>
```

(dorgann's own `scripts/`, run from the repo root — the workflow's gate
job runs the same script.) It finds the package as the longest ports directory name the argument
starts with (package names can contain dashes), then splits the rest into
`<ver>[-<rel>]`. Act on its `mode=`:

- **`latest`** (`<pkg>`) → `scripts/repology_newest.sh --package <pkg>
  --current <current_version>`. `current: ... up to date` → tell the
  user and stop; `current: bump` → carry on as `bump` with its
  `version:`. `current: ... is newer than ...` → Repology doesn't mark
  the series ports follows newest: never go back to the older version;
  check upstream's releases by hand (its `devel:` line is a lead), and
  say which version you took and why, or that ports is up to date.
  Its `project:` is the Repology name for
  `distro_patches.sh` later. No project (exit 3) → try the candidates it
  lists or a shorter name, and once one fits, add it to
  `scripts/repology_names.tsv` and immediately commit and push any `.tsv`
  diff in dorgann (`yacp-port-package: add repology_names.tsv entries`).
  Several `newest:` lines, none, or one
  that looks like a distro fork/prerelease → ask the user instead of
  guessing — a wrong version means a wrong PR. Follow a `note:`. (Git
  snapshots: see below.)
- **`bump`** (`<pkg>-<ver>`, `<ver>` differs from ports) → a version
  update to `<ver>`.
- **`rebuild`** (`<pkg>-<ver>`, `<ver>` equals ports) → bump only the
  release, e.g. `1bl1` → `1bl2`. `generate_readme.sh` writes `Rebuild with
  gcc-<ver>` if the gcc differs from the one in the README's build
  requirements, `Repackage` if those name no compiler (nothing compiled:
  a script, header-only or data package), else `Rebuild`. For a package
  that ships only Perl scripts (nothing compiled, `perl_base` in runtime
  requirements), pass `-f changelog_message="Repackage with perl-${perl_ver}"`
  (the upstream version of `perl_base`, e.g. `5.44.0`). A rebuild for a fix the packages
  ship (a `.pc`, `REQUIRES`, a missing file) says what it fixes
  instead, unless gcc changed: see `changelog_message` in Step 2.
- **`gcc-rebuild`** (`<pkg>-<ver>-<rel>`, same version, `<rel>` is ports'
  release + 1) → the same release bump, taken as a rebuild for a newer
  gcc. The changelog message comes from `scripts/changelog_message.sh`,
  which writes `Rebuild with gcc-<ver>` only when gcc actually changed, so
  check that first: `scripts/gcc_changed.sh --package <pkg>`. `same` or
  `unknown` → it would only say `Rebuild`, `none` → `Repackage` (no
  gcc to rebuild with); tell the user (with its reason) and ask whether
  to go ahead.
- **`deploy`** (`<pkg>-<ver>-<rel>` equal to ports) → build the committed
  recipe as is and publish it to dist. No branch, no PR.
- **`invalid`** (exit status 2) → pass its `message=` on to the user: give
  `<pkg>` or `<pkg>-<ver>` instead. Stop.
- **`new`** (`<pkg>-<ver>`, `<pkg>` only on `dorgann/<pkg>-<ver>`) → a
  draft recipe the user has reviewed (see "New packages"). Skip Step 1b
  and go to Step 2: the dispatch rebuilds that branch.
- **`No package in yacp-dev/ports matches`** (exit status 1) → if the
  user means a package that isn't in ports yet, see "New packages".

### New packages

A package not in ports yet gets a draft recipe, pushed for the user to
review on GitHub before anything is built (doc/spec.md 4.8):

1. Generate the skeleton from `templates/recipe.in` (no xezat needed),
   in a new worktree on `dorgann/<pkg>-<ver>` from master, committed as
   `<pkg>-<ver>` but not pushed:
   `scripts/new_recipe.sh --package <pkg> --version <ver> --source <SRC_URI> --homepage <HOMEPAGE> [--category C] [--summary S] [--description D] [--replaces OLD]`
   For a rename (the new package continues `OLD`), pass `--replaces OLD`: it
   copies `OLD/README` into the new directory, so the Port Notes carry over
   (`generate_readme.sh` reads the package directory's README), and deletes
   the `OLD` directory on the same branch. When `<ver>` matches `OLD`'s
   current version in ports, bump the release number (`1bl1` → `1bl2`;
   `new_recipe.sh` does this automatically) so subpackage releases do not
   collide with `OLD`'s. dist keeps `OLD` until it is
   unpublished ("After merging a rename", under "Merging").
   It refuses if the package is already in ports or the branch is on
   origin. `--dry-run` prints the recipe without touching git. Then fit
   the skeleton to the new source, read from the scratchpad: `SRC_DIR`
   if the tarball's top directory isn't `${P}`, the build system's
   cygclass, `inherit` (with a literal `GIT_REV` when it inherits git,
   as "Git HEAD" under Step 1b says), git submodules as under "Where
   things go in a recipe" (Step 4), the runtime package named after upstream's
   SOVERSION with its DLL pinned (`usr/bin/cyg*-N.dll`), only
   `*_CONTENTS` the install will actually produce, `BUILD_REQUIRES` for
   the `*-devel` libraries and non-default tools the build files need
   (each available, as in "Checking a dependency is unavailable"; omit
   tools `cygport` and `autotools` already bring in such as `gcc-core`,
   `gcc-g++`, `make`, `autoconf`, `automake`, `libtool`, and
   `pkg-config`), and `LICENSE` as in "Missing LICENSE", with the text
   of every license it names in `DOCS` only when `cygport` does not
   install it by default (`cygport` postinst already installs `AUTHORS`,
   `BUGS`, `ChangeLog`, `COPYING`, `COPYRIGHT`, `HACKING`, `INSTALL`,
   `LICENSE`, `NEWS`, `README`, `THANKS`, `TODO`, so omit those from
   `DOCS`). The manual pages of C functions (`usr/share/man/man3`)
   go in the `-devel` package, as in other distributions; the main
   package then lists `usr/share/doc` and the other man directories
   (`usr/share/man/man1`), not `usr/share`. A `CMakeLists.txt` you
   write for it generates any `.pc` with `file(WRITE ...)`, as in "A
   `.pc` yacp-dev writes itself" (Step 4): no `.pc`/`.pc.in` file.
   `DESCRIPTION` is folded at 80 columns (`new_recipe.sh` does it; the
   recipe lint warns about a hand edit that doesn't).
   `SUMMARY` is at most 80 characters (the value, without `SUMMARY="`):
   take it from the GitHub description or the homepage when one fits,
   and otherwise shorten it as under "SUMMARY" in Step 1b
   (`scripts/adopt_debian_summary.sh --recipe <cygport>`), giving the
   candidates in step 3's report when it adopts none.
   The template's `lib<name>0` names assume a plain `lib`-prefixed
   runtime; fix them when upstream says otherwise. Keep the main package
   when the install has no programs: it takes `usr/share` (not `-devel`),
   without the `usr/bin/*.exe` line, and its `*_SUMMARY` says
   `(licensing & readmes)` instead of `(utilities)`. Follow ports' style
   (a similar recipe there is the best reference). Run
   `scripts/audit/recipe_lint.sh --recipe <cygport> --source <src>` and
   `awk -f scripts/audit/recipe_order.awk <cygport>` before committing so
   new recipes pass the same checks as `preflight_bump.sh` and `Audit
   recipe`. No README:
   `generate_readme.sh` writes it on the first green build.
   Each DLL with its own SOVERSION gets its own runtime package, and
   `-devel` is split the same way, even where Debian keeps one `-dev`.
   Subpackage summaries read `${SUMMARY} (runtime)` / `(development)`, a
   qualifier after ` / ` (`(runtime / C++)`, not `(C++ runtime)`);
   `(licensing & readmes)` is only for a package holding nothing but docs.
   For a daemon or plugin host, read the distros' postinst/install scripts
   and PKGBUILD `package()`: driver registration or key setup done there
   leaves a green package that doesn't work without it.
   When the install puts generically named files directly in `/usr/bin` or
   `/usr/include`, follow "Generic names directly in `/usr/bin` or
   `/usr/include`" (Step 4) and give the proposal in step 3's report.
2. Commit the fitted recipe on that branch, then push it. No PR, no
   dispatch.
3. Stop and give the user the compare URL
   (`https://github.com/yacp-dev/ports/compare/master...dorgann/<pkg>-<ver>`)
   with what you decided and why. Then remove the worktree as in Step 4
   ("Worktree lifetime"); a review fix recreates it.

Once the user OKs it, `/yacp-port-package <pkg>-<ver>` resolves to `new`
and carries on from Step 2 like any branch rebuild.

For `bump` (and `latest` carried on as one):

1. Check whether the package's updates are blocked:
   `bash scripts/check_update_blocked.sh --repo yacp-dev/dist --package <pkg>`
   (dorgann's own `scripts/`, run from the repo root). If it prints an
   Issue URL, the workflow will skip the build anyway (doc/spec.md 4.7):
   tell the user the Issue and its blocker, and stop. (`rebuild`,
   `gcc-rebuild` and `deploy` build the version already in ports, which a
   blocker doesn't affect.)
2. See what already exists:
   `scripts/branch_state.sh --package <pkg> --version <ver>`. It prints
   the branch, other `dorgann/<pkg>-*` branches (worth mentioning to the
   user, but the version from the argument or Repology is the target),
   the PR, the newest run of the target, local-only commits in the
   worktree, and a verdict:
   - `new-branch` → Step 1b before dispatching.
   - `wait <id>` → wait for that run instead of dispatching again.
   - `reuse <id>` → green and built the branch as it stands: **don't
     build again** (a rebuild of an unchanged branch only burns 5–30
     min). Skip Step 1b and the dispatch and go straight to Step 2's
     **Success** checks on that run, ending with the Final report's
     merge verdict. Dispatch again only when a check turns up something
     to fix, or when the user asks for a rebuild.
   - `investigate <id>` → red: Step 3 with that run.
   - `push ...` → push the worktree's commits, then Step 2.
   - `build <reason>` → skip Step 1b; Step 2 (`run_decision.sh`).
   The same goes for `new` (a reviewed draft that may already have a run).

For `rebuild` and `gcc-rebuild`, do 2. too: a rebuild goes through
Step 1b as well.

For every mode except `deploy`, get the local yacp-dev/ports clone with
`ports=$(scripts/ports_dir.sh)` (from `$PORTS_DIR`, cloned there if
missing; if it says PORTS_DIR is unset, ask the user where the clone
is) and `git -C "$ports" fetch origin`. Don't check out branches or edit
files in `$ports` itself: other sessions share it, and a `checkout`
or `reset --hard` there can wipe their work. Branch work goes in a
per-session worktree (Step 4).

**Git snapshots** (`inherit git` with a literal `GIT_REV`, versioned
`<base>+git<YYYYMMDD>`, e.g. `foo-0.0.0+git20251223`) take a different
path: they track upstream HEAD, not releases, so in `latest` mode skip
the Repology lookup (pass no `--version` below), and don't bump them
with the workflow's version bump either. (A git recipe with neither
`GIT_REV` nor `GIT_TAG` isn't a snapshot: see "Git HEAD" under Step 1b.)
`bump_version.sh` only
renames files and substitutes the version string — `GIT_REV` would stay at
the old commit, and the run would build the old source under the new
version and *succeed*, producing a wrong PR that looks right. Instead:

```bash
scripts/git_snapshot_bump.sh --package <pkg> [--version <ver>] --dry-run   # check first
scripts/git_snapshot_bump.sh --package <pkg> [--version <ver>]
```

It resolves the upstream HEAD from `GIT_URI` (GitHub only; honors
`GIT_BRANCH`), names the version from the HEAD commit's UTC committer date,
creates and pushes `dorgann/<pkg>-<ver>` with the files renamed via
dorgann's own `bump_version.sh` and `GIT_REV` updated, and prints the
branch. It does this in a new worktree, `<scratchpad>/worktrees/<pkg>-<ver>`
(path on stderr), and leaves it there: that's the `$wt` of Step 4, where
any fix to the branch goes. If the user gave a version that doesn't match HEAD's date, it
refuses — ask which commit they meant. Then dispatch `<pkg>-<ver>`
(Step 2), but only once that branch is pushed: it's the existing branch
that makes the run a branch rebuild; without it the workflow refuses a bump.
Before pushing, it checks the patches against the new HEAD as cygport
applies them (`PATCH_URI`, then the `.src.patch`), and prints the result
under `== Patches ==`; `--dry-run` runs the same check. A patch that
`FAILS` or is `ALREADY IN SOURCE` keeps the branch from being pushed
(exit 4, the bump committed in the worktree): fix it there as under
Patches in Step 1b, commit, push with `git -C "$wt" push -u origin
dorgann/<pkg>-<ver>`, then dispatch.

Tell the user in one line what you settled on (mode, package, version,
new vs. existing branch) before dispatching.

## Step 1b: Preflight (version updates and rebuilds without a branch)

For `bump` (and `latest` carried on as one), `rebuild` and `gcc-rebuild`
when Step 1 found no `dorgann/<pkg>-<ver>` branch; not for git
snapshots, which `git_snapshot_bump.sh` handles. `bump_version.sh` only
renames files, so whatever the new version breaks in the recipe — a
patch upstream merged or that no longer applies, a SOVERSION bump, a
`PATCH_URI` pinned to the old version — costs a whole run to find out.
A rebuild keeps the source, but not the recipe's view of it: what went
stale since its last bump (unused CMake `-D` variables, a superseded
Python, a LICENSE gap) builds green, so no run says so. Most of
it shows without building:

```bash
scripts/preflight_bump.sh --package <pkg> --version <ver> --work <scratchpad>/<pkg>-<ver>-preflight
```

It creates the worktree `<scratchpad>/worktrees/<pkg>-<ver>` (Step 4's `$wt`) on
a new `dorgann/<pkg>-<ver>` branch, with the same bump the workflow would
make (for a rebuild, `bump_release.sh`'s: `1bl1` → `1bl2`), committed as
`<pkg>-<ver>` but not pushed. Then it downloads the new
source and prints a report. Go through it, fixing on the branch (for a
rebuild, the source is the current one: the patches and SOVERSION are
normally fine as they are):

- **Unavailable BUILD_REQUIRES** — go through this and the next first:
  they can make the rest moot. A name neither Cygwin curr nor
  dist.yacp.dev has stops the run at **Verify extra dependencies**. A
  misspelling → fix it. Otherwise confirm with `dep_available.sh`, don't
  push or dispatch, and stop as under "Unavailable dependency" (Step 3).
  Where ports has a recipe for it, publishing it is the likely fix: check
  that recipe's own dependencies the same way, list the whole chain in
  build order, and ask before deploying any of it.
- **yacp dependencies** (version updates only). Each `BUILD_REQUIRES`
  package that
  dist.yacp.dev provides is listed by its source package, with dist's
  version, ports master's if it's newer and unpublished, upstream's
  newest from Repology, and any `dorgann/<dep>-*` branch. For one
  marked `BEHIND`, find out whether `<pkg>-<ver>` needs the newer one:
  a lockstep release (samtools/bcftools and htslib share version
  numbers), a minimum version in the build files
  (`PKG_CHECK_MODULES`, `find_package(... <ver>)`, meson
  `dependency(..., version:)`), NEWS, or what distros require
  (AUR's `depends=`, Gentoo's `DEPEND`). If it does, don't push or
  dispatch: stop and tell the user `<dep>-<newest>` has to be ported
  first (its branch, if one is listed, may already be on the way),
  leaving this worktree and branch local. One it doesn't need is fine
  as it is; say so in the one-line summary. Where Repology has no
  project under that name or marks nothing newest, check upstream's
  releases by hand (the name may differ, e.g. `gtest` for googletest).
  **Never auto-deploy a dependency**: When porting or repackaging a
  dependency first to unblock a package, **NEVER deploy it to dist (`publish_dist.sh`)
  automatically**. Once the dependency's PR is green and ready, stop and
  present the PR to the user, prompting them to merge it into ports master.
  Do not proceed to deploy it or build downstream packages until the user
  confirms or merges it.
- **Source** — `SRC_URI didn't resolve` (a cygclass sets it, e.g.
  `inherit github`) → rerun with `--source <url>` after removing the
  worktree and branch it made. A download or `git clone` that fails,
  or an `SRC_DIR` that isn't in the tarball, means the recipe needs a
  fix for the new version (a renamed tag or tarball layout): fix
  `SRC_URI`/`GIT_TAG`/`SRC_DIR`, then go on with the rest by hand
  against that source.
- **Submodules** — `== Submodules ==` compares each submodule archive in
  `SRC_URI` with the commit the new tag records (a bump leaves the old
  ones, which often still build). `STALE:` → put the recorded commit in
  the recipe, in one commit, `<pkg>-<ver> (update submodule commits)`.
  `not taken:` → nothing to do for one the build doesn't use (a system
  library, an option that's off); one the new version added and the build
  uses goes into `SRC_URI`. `check by hand:` → not a submodule: take the
  commit or version from the build file that names it. A branch that
  already existed gets no preflight: run
  `scripts/check_submodule_pins.sh --recipe <cygport>`.
- **Git HEAD** — a recipe that `inherit git`s with neither `GIT_REV` nor
  `GIT_TAG` builds whatever the branch's HEAD is whenever it is built,
  so its version names no particular source (when the pin below fails,
  preflight prints `inherit git without GIT_TAG (GIT_BRANCH=<default>):
  the version doesn't pick the source`). Pin it: `GIT_REV="<sha>"` on
  the line right after `GIT_URI`, the same way ports' other git recipes
  do (full 40-digit SHA), the commit the version was named from. The
  preflight does this itself before the source download (`== Git HEAD
  ==`, committed as `<pkg>-<ver> (pin GIT_REV)`), so the Source and
  Patches sections then read the pinned tree: `scripts/pin_git_rev.sh
  --file <cygport>` takes, for a `+git<YYYYMMDD>` version, the newest
  commit on the branch dated that day (UTC or the committer's own date;
  the newest before it when none is). A note that the branch `has moved
  on since` is for the one-line summary: the pin stays the version's
  commit, and pinning the tip would be a git snapshot update, which
  `git_snapshot_bump.sh` (Step 1) does only when the user asks. A
  version without a `+git` date names no commit (exit 3, nothing
  written): use `GIT_TAG` if it lists a tag matching the version,
  otherwise ask the user which commit and pass `--rev <sha>`. Also run
  it for a new package's draft recipe that inherits git, and on a branch
  that already existed (then check the patches against the pinned commit
  by hand, as under Patches).
- **Patches**, each in the order cygport applies them:
  - `applies` → nothing to do.
  - `ALREADY IN SOURCE` → upstream has it: drop it from `PATCH_URI`, or
    from the `.src.patch` (regenerated as in Step 4).
  - `FAILS` on a `PATCH_URI` patch (its download or its hunks) →
    usually a URL built from `${PV}` or a distro branch that moved on:
    take the distro's revision for the new version (`distro_patches.sh`,
    below), or drop it if upstream took it, possibly in another form
    (look at the failing hunk against the new source). Gone everywhere →
    check the new source still needs it before dropping it. Don't rebase a
    distro patch by hand into `PATCH_URI`; if it's really needed and
    nobody carries it for this version, fold it into the `.src.patch` and
    say so in the report.
  - `FAILS` on the `.src.patch` → rebase it as in Step 4 (".src.patch no
    longer applies"). The work dir already holds `origsrc/` (with
    `PATCH_URI` applied) and `src/` laid out the way that recipe expects;
    `src/` is unpatched where the patch failed.
  - `decomposed into SRC_URI` (or a `.src.patch` consisting only of new
    files) → when a `.src.patch` only adds new files (e.g. `CMakeLists.txt`,
    `*.pc.in`), cygport's patchlevel loop (0..5) erroneously succeeds at
    `-p0`, placing files into `${S}/src/${SRC_DIR}/...` instead of the
    source root `${S}`. Preflight automatically decomposes the patch into
    individual files in the package directory, adds them to `SRC_URI` in
    the recipe, removes the `.src.patch`, and commits the change as
    `<pkg>-<ver> (decompose .src.patch into SRC_URI)`. By hand (a branch
    that already existed): `scripts/decompose_patch.py --patch "$patch"
    --cygport "$cygport" --drop-patch`, then commit.
  - **`.src.patch` creates `configure.ac` and `Makefile.am` from scratch**
    (the recipe lint flags it) → convert the recipe to CMake, as under
    "The `.src.patch` adds new `configure.ac` and `Makefile.am`" in Step 4.
  - A `note:` about hooks (`src_unpack_hook`, `DISTCLEANFILES`, ...)
    means cygport changes the tree before patching in ways the script
    doesn't reproduce: treat a `FAILS` there as a lead, not a result.
- **SOVERSION** — compare the current DLLs with what the new source sets
  (for libtool, the computed `-version-info` suffix; for CMake/meson, the
  `SOVERSION`/`soversion` value, following its variables in the build
  file). If it changed, rename the runtime `PKG_NAMES` entry and its
  `*_CONTENTS`/`*_SUMMARY` variables (the ABI bump fix in Step 4). If the
  DLL isn't pinned (`a runtime package's DLL isn't pinned`), pin it to
  `usr/bin/cyg*-N.dll` in its own commit, `<pkg>-<ver> (pin SOVERSION in
  runtime CONTENTS)`. Follow upstream's SOVERSION: drop an override in
  the recipe or `.src.patch` (e.g. `-DSOVERSION=`) where upstream sets its
  own, and rename the runtime package after upstream's number, first
  checking that nothing in ports or on dist depends on the old name. If
  you can't tell the new number with confidence, leave the name as it is:
  with the DLL pinned, a wrong guess fails `cygport package` with
  "Packages are missing files", which says which DLL it built.
- **LICENSE** — anything `MISSING`, or a `LICENSE_URI` that isn't in the
  new source → see "Missing LICENSE" below. Each license text listed
  with `LICENSE lacks` (usually a vendored library's, under `3rdparty/`,
  `vendor/`, ...) → check whether the build compiles what it covers,
  for the options the recipe passes (`USE_VENDORED_*=OFF` and the like
  leave it out), and add its license to `LICENSE` if so, in the same
  `<pkg>-<ver> (fix LICENSE)` commit. The gap may predate this version: what's marked `new
  since`/`changed since` arrived with it, the rest was already missing.
  A text `gone since` the current version may leave a license in
  `LICENSE` that nothing ships any more. A `LICENSE ... is NOT accepted
  by mksetupini` line means publish would refuse the whole dist after a
  green build (a deprecated SPDX id such as
  `GPL-2.0-with-classpath-exception`): rewrite it as a valid SPDX
  expression (`GPL-2.0-only WITH Classpath-exception-2.0`), in
  `LICENSE` and `LICENSE_SPDX`, in the same `(fix LICENSE)` commit. The
  recipe audit's Recipe section warns about the same thing.
- **Python** —
  - **Bindings subpackages** (`lines naming another Python`, e.g. `python39-devel`
    while Cygwin curr's `python3-devel` pulls in `python312-devel`) →
    switch `BUILD_REQUIRES` to `python3-devel`, rename the bindings
    subpackage to the default's name (`python39-${PN}` →
    `python312-${PN}`, with its `*_CONTENTS`/`*_SUMMARY`; no `OBSOLETES`,
    the old package stays in dist) and pin its CONTENTS to
    `usr/lib/python3.N` (log4cplus in ports), in its own commit,
    `<pkg>-<ver> (switch to python3)`. A build on the old Python goes
    green, so no run would point it out. A branch that already existed
    gets no preflight: compare its `pythonXY-*` entries by hand with what
    curr's `python3-devel` depends on (the default moves over time).
  - **Pure Python packages (`inherit python-wheel`)** → yacp builds only
    the newest default Python (currently 3.12), with no virtual
    meta-package: follow "In a pure Python package" under "Where things
    go in a recipe" (Step 4). The recipe lint checks all but
    `BUILD_REQUIRES`.
- **SUMMARY** — `summary: N chars (over 80)` → the value of `SUMMARY`
  is too long. The preflight runs `scripts/adopt_debian_summary.sh`:
  Debian's description of the package as a whole (the binary package
  named like the source, or all of them once their role -- `-dev`,
  shared library, a binding -- is taken off), when it fits, is adopted
  with a capital first letter and committed as `<pkg>-<ver> (shorten
  SUMMARY)`, unless it says much less than the current `SUMMARY` or has
  a word no dictionary knows (a typo?). Say so in the one-line summary
  and the final report. `not adopted` (exit 3) leaves `SUMMARY` to the
  user; when it names the Debian text it would have given, offer that
  first, with the reason it gives (what it leaves out, the doubtful
  word) and a corrected or fuller version of it. In the one-line
  summary before dispatching (and in the final report's `Left as is`),
  give up to three candidates of at most 80 characters from its
  `candidate (...)` lines (GitHub, the homepage, Debian, Repology),
  those marked `fits` that describe the package as a whole, and, when
  none says what upstream's own text does, a shortened version of
  upstream's wording, each with its length and source. Once the user
  picks one, commit it as `<pkg>-<ver> (shorten SUMMARY)`. Always
  capitalize the first letter of `SUMMARY` (unless it starts with a
  lowercase proper name or command name). Other `*_SUMMARY` variables
  that only append to `${SUMMARY}` follow it. When `DESCRIPTION` reuses
  `${SUMMARY}` (e.g. `DESCRIPTION="${SUMMARY}"`), keep the original
  longer text in `DESCRIPTION` instead of letting it shrink with
  `SUMMARY` (folded at 80 columns if needed).
- **gettext** —
  - **autotools**: `configure.ac` (as patched) mentions `AM_GNU_GETTEXT`,
    `AM_ICONV` or `AC_GGZ_INTL` (cygport greps the text, so a comment or an
    `m4_ifdef` counts) and `BUILD_REQUIRES` lacks `gettext-devel` → add it
    (one commit, `<pkg>-<ver> (add gettext-devel to BUILD_REQUIRES)`). The
    autotools cygclass copies `/usr/share/gettext/config.rpath` for those
    macros, and without it `cygport compile` fails on the first run. With
    `gettext-devel` installed, `autopoint` also runs when there is an
    `AM_GNU_GETTEXT_VERSION`, and autopoint 0.26 stops on an
    `AM_GNU_GETTEXT` without `external`. When the source
    doesn't really use gettext (the report says `no po/`, nothing in the
    code includes libintl), remove the gettext block from `configure.ac` in
    the `.src.patch`, and keep `gettext-devel` for `config.rpath` for as long
    as any of the macros (a comment too) is left.
  - **CMake**: `CMakeLists.txt` or `*.cmake` calls `find_package(Gettext)`,
    `find_package(Xgettext)`, `GETTEXT_PROCESS_PO_FILES`, or
    `GETTEXT_CREATE_TRANSLATIONS`, and `BUILD_REQUIRES` lacks `gettext` →
    add `gettext` (not `gettext-devel`, unless autotools also needs it) so
    translations (`.mo`) are built instead of silently skipped
    (`<pkg>-<ver> (add gettext to BUILD_REQUIRES for translations)`).
- **CMake options** — each `-D` variable listed there is one no build
  file in the patched source reads (`unused_cmake_args.sh`). Before
  dropping it, grep the source for the option's stem: a name built from
  other variables (`${PROJECT_NAME}_BUILD_TESTS`) doesn't show up as a
  word. Then drop it from `CYGCMAKE_ARGS` in its own commit,
  `<pkg>-<ver> (drop unused CYGCMAKE_ARGS)`. The final word is CMake's
  own `Manually-specified variables were not used by the project`
  warning in the `cygport compile` log (cygport's own
  `CMAKE_Fortran_*`/`CMAKE_LEGACY_CYGWIN_WIN32` there aren't the
  recipe's). The same section says whether the source needs
  `-DCMAKE_POLICY_VERSION_MINIMUM:STRING=3.5` (a `cmake_minimum_required`
  below 3.5) or the recipe's flag is no longer needed: add or drop it
  (formatting `CYGCMAKE_ARGS` as a multiline, tab-indented list, as in
  "Where things go in a recipe").
- **configure options** (`== Recipe lint ==` flags
  `--enable-maintainer-mode`; look at the rest of `CYGCONF_ARGS`
  yourself) — drop `--enable-maintainer-mode`: it dates from packaging
  locally, to have edited autotools files regenerated, and isn't needed
  any more. Drop too an option that has no effect on this build, checked
  in `configure.ac` (e.g. `--enable-boost` where Boost is only a fallback
  for a standard header the current gcc has). One commit, `<pkg>-<ver>
  (drop unneeded CYGCONF_ARGS)`, removing `CYGCONF_ARGS` if nothing is
  left.
- **.pc files** (version updates and gcc rebuilds — `gcc-rebuild`, or a
  `rebuild` whose gcc changed) — a `.pc`/`.pc.in` of yacp-dev's that is
  `configure_file()`d (the recipe lint flags it) → convert it as in "A
  `.pc` yacp-dev writes itself" (Step 4), same contents, the file and its
  `SRC_URI` entry dropped, in one commit, `<pkg>-<ver> (write <pkg>.pc
  from CMakeLists.txt)`. A `.pc.in` upstream ships stays as it is.
- **meson build directory** — `inherit meson` recipes build in
  `${S}/_build.${CHOST}`, not `${S}/${CHOST}` (older `meson.cygclass`
  used `${S}/${CHOST}`, so existing `src_test()`/`src_install()` hooks on
  a rebuild often fail with `No such file or directory`). `recipe_lint.sh`
  flags `${S}/${CHOST}` in a meson recipe; update it to
  `${S}/_build.${CHOST}` before dispatching (`<pkg>-<ver> (fix meson
  build dir in src_test)`).
- **Recipe lint** — `== Recipe lint ==` runs dorgann's
  `scripts/audit/recipe_lint.sh`, the same checks as Audit recipe's
  `== Recipe ==` section, so each `WARNING:` there would come back after
  the run. Each warning says what to do; fix each in its own commit,
  `<pkg>-<ver> (<what>)` (the rules behind them are in this file:
  "Where things go in a recipe" and the fixes in Step 4). A lowercase
  `SUMMARY` that is a proper or command name, or a version in the
  `.src.patch` that isn't the package's, stays: say so in the one-line
  summary.
- **Known check issues** — `== Known check issues ==` lists any
  `## \`cygport check\` result` comment on the package's recent merged
  PRs. Do not disable or skip those tests preemptively (keep running
  them so an upstream fix is noticed), but if the run times out at the
  same test, treat it as a known hang and skip the
  `-f check_timeout_minutes=` extension probe.

Also go through "Distro patches" (under Step 2) now, so they're in the
first run rather than added after it.

Leave what only a build can show (new build dependencies, compile and
test failures) to the run: don't guess them from the source. Commit each
fix on its own, as `<pkg>-<ver> (<what>)`, then push and go to Step 2:

```bash
git -C "$wt" push -u origin dorgann/<pkg>-<ver>
```

The dispatch then finds the branch and rebuilds it. If nothing needed
fixing, push the bump commit alone: the run builds exactly that bump. Say
in one line what the preflight found and fixed before dispatching.

## Step 2: Build

```bash
scripts/dispatch_build.sh --target <pkg>-<ver> --wait          # bump, rebuild
scripts/dispatch_build.sh --target <pkg>-<ver>-<rel> --wait    # gcc-rebuild, deploy
```

Before the first dispatch, Step 1's check for an existing green run
applies: one that already built the branch's current head is judged, not
rebuilt. (`run_decision.sh` below only answers "build again after a fix";
its `dispatch run N succeeded` is not a reason to rebuild an unchanged
branch.)

To build again after a fix, ask `scripts/run_decision.sh` first, with the
same `-f` arguments you'd dispatch with:

```bash
scripts/run_decision.sh --target <pkg>-<ver> [-f changelog_message="..."]
```

- `rerun <id>` → `scripts/rerun_run.sh --run <id> --wait` (run in the
  background so dispatch/rerun and wait never split across turns). Same run,
  attempt N+1. The branch's recipe is fetched afresh, so
  the fix is in; nothing under `.github/` or `scripts/` changed on main and
  the inputs are the same, so the run's own code is still right. Not
  `gh run rerun` and a plain `wait_run.sh`: that wait can return the
  previous attempt's result.
- `wait <id>` → a run is still queued or in progress: wait on it, don't
  start another.
- `dispatch <reason>` → `dispatch_build.sh` as above (a new run). The
  reason says why: inputs changed, dorgann's workflow or scripts changed on
  main, the last run succeeded, or no earlier run is recorded.

It reads the record `dispatch_build.sh` writes for each run (main SHA and
inputs, in `~/.local/state/yacp-port-package/runs/`), so a run dispatched
before that existed counts as no record: dispatch.

For `latest`, pass the version found in Step 1. A `rebuild`/`gcc-rebuild`
run creates `dorgann/<pkg>-<ver>` like a bump does, so on failure it's
fixed and re-run the same way (`<pkg>-<ver>` re-runs either); the
changelog message is decided again from the files on each run. For
`deploy`, see "Deploying" below instead of the rest of this step.

A rebuild done to fix what the packages ship, not for a new gcc
(a broken `.pc`, a missing dependency of the `-devel` package), gets a changelog line saying so rather than
`Rebuild` (or `Repackage`, which `changelog_message.sh` writes instead of
`Rebuild` for a package with nothing compiled). For a package that ships
only Perl scripts (nothing compiled), pass
`-f changelog_message="Repackage with perl-${perl_ver}"` (using the
installed `perl_base` upstream version, e.g. `5.44.0`), even if an older
README listed `gcc-core` under `Build requirements`. When gcc changed too (a `gcc-rebuild`, or `gcc_changed.sh`
says `changed`), `Rebuild with gcc-<ver>` wins: pass no
`changelog_message`, whatever else the branch fixes (a `.pc`
rewrite or a smoke test goes in under `Rebuild with gcc-<ver>` too).
Otherwise pass `-f changelog_message="Fix <what>"` on every dispatch,
since each run writes the README's entry anew. Keep it short, in the
style of ports' READMEs (`Fix uvwasi.pc`, `Fix *.cmake`). Fixes the
preflight makes on its own (unused `-D` variables, LICENSE) don't
change the packages and leave the message alone. A version update keeps
the automatic `Version bump.`: pass no `changelog_message`, even when the
branch also fixes a `.pc` or `REQUIRES`.

Always pass `--wait` to `dispatch_build.sh` / `rerun_run.sh` and run that
single command in the background (with `WaitMsBeforeAsync` ~5000 ms,
`NotificationTimeoutSeconds` ~1800) so the dispatch and `wait_run.sh`
never split into two separate tool calls where the wait could be
forgotten. The run id and URL appear in the background task's initial
log output; write the run URL in the message too, on a line of its own,
since the user doesn't see tool output. Don't use `gh run watch`: its
3-second refresh burns through the GitHub API rate limit that concurrent sessions
share. For a `bump`, `rebuild` or `gcc-rebuild` whose branch already
existed, if its `PATCH_URI` doesn't have them yet, use the wait to go
through "Distro patches" below; its result goes onto the branch once
this run is done, whichever way it ends. One that went through Step 1b
already has them.

- **Success** → before calling it done, run
  `scripts/success_checks.sh --run <id> --package <pkg> --version <ver>`
  and deal with every section it prints. One commit per fix
  (`<pkg>-<ver> (fix <what>)` unless named below), then re-run:
  - `== PR`: a `DRAFT` or missing PR is not done.
  - `== Check` (`cygport check` is continue-on-error, so a green run says
    nothing about it): `check: FAILED` → "Test suite failures"; `check:
    empty` → "Empty test suite"; a `check-skipped:` list after any
    verdict → "Skipped tests" as well.
  - `== Recipe`: a missing `LICENSE*` → "Missing LICENSE"; `inherit git`
    with no pin → "Git HEAD" under Step 1b (the run built whatever HEAD
    was); `summary: N chars (over 80)` → "SUMMARY" under Step 1b
    (`adopt_debian_summary.sh --recipe <cygport>`, else propose the
    candidates; the PR stays ready, so it doesn't hold up the merge
    verdict once the user has seen them).
  - `== Generated files`: drop those hunks from the `.src.patch` and add
    the names to `DIFF_EXCLUDES`, `<pkg>-<ver> (drop generated files from
    .src.patch)`.
  - `== README files`: files the package no longer ships. Explain every
    one before calling the PR ready: upstream removed or renamed it (say
    so in the report), or the build lost it (fix it). A lowercase doc file
    once installed as `LICENSE` or the like is no longer matched: name it
    as the source does in `DOCS`.
  - `== Audit` and `== PR body`, by section:

    | Section / block | What it means → the fix |
    |---|---|
    | `== Recipe ==` | A `HOMEPAGE` that redirects → the URL the warning names (a redirect that only changes the GitHub user changes `SRC_URI` too, and so does a change of letter case alone, which GitHub doesn't redirect: `gh api repos/<owner>/<repo> --jq .full_name`). An invalid `CATEGORY`. A `BUILD_REQUIRES` package that isn't installed → a misspelling or not a Cygwin package: correct or drop it. A `LICENSE` mksetupini rejects → as under LICENSE in Step 1b. Anything else (URLs, recipe order, the recipe lint's) → what the warning names, as under "Recipe lint" in Step 1b. |
    | `== *-config ==`, `== *.pc ==` | Version, prefix or `-l` libraries wrong, or it names the build tree → fix it in `src_install` or a `PATCH_URI` patch. An import library without any `*.pc` → ask the user whether to generate a `.pc`, recommending it when a small patch does it (one import library, or one `.pc` covers them all): CMake config files can't be used from other build systems. With many `.pc` files needed, the patch may not be worth it ("A `.pc` yacp-dev writes itself", Step 4). |
    | `== AppStream ==` | A file in `/usr/share/appdata` → move it to `/usr/share/metainfo`. |
    | `== Duplicate files ==` | "Upstream's install duplicates" (Step 4). |
    | `== FHS paths ==` | A directory the FHS doesn't have (`usr/etc`, `usr/man`, `usr/lib64`, ...) → install into the one the warning names. |
    | `== man3 ==` | "man3 belongs in -devel" (Step 4). |
    | `== Lost programs ==` | A program or DLL the previous release shipped is gone → find why in the `cygport install` log and fix the recipe, `<pkg>-<ver> (fix install)`. One upstream dropped or renamed on purpose stays: say so in the report. |
    | `== Import libraries ==` | An import library with no code thunks: the DLL was linked with LTO, and its programs fail at startup with `Invalid relocation`. Turn LTO off in the recipe (meson `-Db_lto=false`, `-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF`, or `export CFLAGS="${CFLAGS} -fno-lto"`), `<pkg>-<ver> (disable LTO)`. |
    | `== LICENSE ==` | "Missing LICENSE". |
    | `== Package size ==` | A tarball over GitHub's 100 MiB file limit, which publish can't push → "Files over 100 MiB"; ask the user before the PR is merged. |
    | `== Runtime requirements ==` | The README lists no runtime requirements, or will once an import library's DLL can't be found → "README's runtime requirements empty" (Step 4); a shipped binary imports a DLL that isn't installed → "A shipped binary imports a DLL that isn't installed" (Step 4). |
    | `== CMake config requirements ==` | A package `find_package()` of an installed CMake config needs and its subpackage doesn't require → add it to that `<sub>_REQUIRES`, `<pkg>-<ver> (fix <sub> REQUIRES)`. |
    | `.src.patch lost changes` (PR body, from `Copy build results back`) | The committed recipe no longer reproduces this build → move the named files' changes into a `PATCH_URI` patch ("Source doesn't build on Cygwin", Step 4). |
    | `Build-time downloads` | Below. |
    | `Dependencies the build didn't find` | Below. |

    **Build-time downloads** (`== Build-time downloads ==`: a
    FetchContent `_deps/<name>-src`, an ExternalProject download, or
    `Cloning into`/cargo/go/pip/wget lines in the logs): the build
    fetched something itself. Add it to `SRC_URI`, pinned to the commit
    or version upstream's build files name (the audit quotes the
    `FetchContent_Declare()`), with `#/<name>-<rev>.tar.gz`, and put it
    where the build takes a local copy instead of downloading --
    `FETCHCONTENT_SOURCE_DIR_<NAME>` in `CYGCMAKE_ARGS`, or a source
    directory upstream falls back to, moved there from a
    `src_unpack_hook` (which needs `CYGPORT_USE_UNSTABLE_API=1` right
    above it, or cygport skips it with a warning in the `cygport prep`
    log). One commit, `<pkg>-<ver> (take <name> from SRC_URI)`, dropping
    `git` from `BUILD_REQUIRES` if only the clone needed it. Its license
    still counts if it's compiled.

    **Dependencies the build didn't find**: Cygwin or dist.yacp.dev
    packages that provide something the build looked for and went without
    (the audit's section says which pkg-config module or CMake package
    each is for; one ports has but dist.yacp.dev doesn't publish is
    `unpublished`, as under "Checking a dependency is unavailable"). Find the
    lookup in the build files and what it gates: one that builds more of
    the package -- a plugin, a backend, a feature upstream turns on when
    it's found -- or its tests goes into `BUILD_REQUIRES`, `<pkg>-<ver>
    (add <what> to BUILD_REQUIRES for <feature>)`. Leave out one the
    recipe turned off on purpose (a `-D...=OFF`, a `--disable-...`), one
    only a fallback probes after what it found first
    (`pkg_search_module(... a b)`), and one for an example or another OS;
    say which and why in the report.
  - Distro patches still to be added → commit them now and re-run.
  - **Generic names in `/usr/bin` and `/usr/include`** (`Audit recipe`
    doesn't flag them): read the branch README's file list and, for any,
    follow "Generic names directly in `/usr/bin` or `/usr/include`" (Step 4).
  - **Shadowed doc files with extensions** (`README.md` beside a
    `README`, ...): cygport installs the extensionless one and skips the
    other (`- /usr/share/doc/<pkg>/<file>` in `Show diff`). `== Recipe ==`
    warns about one in `${S}` that `DOCS` doesn't name; one a build
    generates (a `README` from `prebuild.sh`) shows only in `Show diff`.
    If it is real documentation, not a copy or `INSTALL` boilerplate, add
    it to `DOCS` in one commit, `<pkg>-<ver> (install <file> in DOCS)`,
    and re-run.

  Then write the final report in the format of "Final report" below,
  filling every row of its table; the license, the dependencies added
  and left out, and the distro patches taken and skipped go in the
  License and Dependencies rows and the `Preflight and patches` and
  `Left as is` sections, each with why.
- **Failure** → Step 3. Distro patches waiting to be added go onto the
  branch with the first fix (Step 4), in their own commit.

### Distro patches

For a version update (`bump`, `latest`) and for a rebuild (`rebuild`,
`gcc-rebuild`); not for `deploy`, which doesn't touch the recipe, or git
snapshots. Debian, Fedora, Gentoo, AUR and PLD often carry fixes for the very
version being packaged — upstream backports, CVE fixes, fixes for a newer
gcc — that Cygwin needs just as much. A rebuild keeps the version but
not the distros' view of it: they may have picked up fixes since the
version was packaged, and a rebuild for a newer gcc is just when their
gcc fixes matter. Gather them:

```bash
scripts/distro_patches.sh --project <repology name> --version <ver> --out <scratchpad>/<pkg>-distro
```

`<repology name>` is `repology_newest.sh`'s `project:` (Step 1). Repology only
supplies the distros' source package names: the versions are read from
each distro directly, since Repology can lag. It prints, per
distro, the packaging revision it used, the lines saying how the patches
are applied (Debian `series`, Fedora spec `Patch`/`%if` lines, Gentoo
ebuild `PATCHES`, AUR `source=`, PLD spec `Patch` lines), and each patch's
local file and pinned URL. A distro with no package at this version gets
its newest one in the same major (`1.5.6` → `1.5.7`), marked `(not
<ver>: …)` in the header: that patch was written for another version, so
it's tried like any other, and it's taken only when it applies (or it's
already upstream, which drops it). AUR has only each package's current
PKGBUILD, and PLD's spec is read from the master branch of the
`pld-linux` GitHub mirror. Nothing listed → no distro has this major
version either; move on. Read each patch (its
header, then the diff) and **skip** it when:

- **it removes tests or weakens them** — skips, deletes or disables a
  test, marks it XFAIL, lowers what it checks, or drops it from the
  suite ("skip memory-hungry tests", "disable network
  tests"). A longer timeout isn't a weakening, but it's a CI
  matter, not the recipe's.
- **it doesn't concern Cygwin x86_64** — another architecture or OS
  (arm, ppc, s390x, riscv, alpha, i386/32-bit, big-endian, Hurd,
  kFreeBSD), Linux-only machinery (systemd, SELinux, seccomp,
  `/proc`, glibc-only APIs, Linux headers), or the distro's own
  packaging policy (FHS paths, Debian's added man pages, branding,
  reproducible-build tweaks, unbundling, default config, hardening
  flags). Only Fedora's `%if` branches that a Cygwin build would take
  count.
- **it's already there** — the change is in the new upstream source
  (`patch -p1 -R -f --dry-run` succeeds) or already in `PATCH_URI` (a
  still-applying old-version URL of the same patch is fine as it is; one
  that fails is Step 4's business). The same fix carried by two distros
  is taken once. One the recipe's `.src.patch` already makes is *not*
  skipped: the `.src.patch` is for changes nobody else provides, so take
  the distro patch and drop the same change from the `.src.patch`.

What's left is usually an upstream backport, a security fix, or a build
fix for a newer toolchain or for portability. Don't take one you can't
explain; when in doubt, skip it and say so in the report. Then check
each candidate applies, in the order cygport would apply it: extract the
new source, apply the recipe's `PATCH_URI` patches (`-N -f`, as in Step
4), then the candidates in their distro's order, then the `.src.patch`.
A candidate that doesn't apply, or that breaks the `.src.patch` other
than where the two make the same change, is reported, not rebased —
it's an extra, not the job. Where they do make the same change, remove
those lines from the `.src.patch` hunk (keep the rest of it) and check
again that it applies on top of the candidate.

Add the ones that apply to the end of `PATCH_URI` with the pinned URL
the script printed, as it is (never a branch URL, `gitweb.gentoo.org` or
`git.pld-linux.org`, and never `${PN}`/`${PV}` variables in Debian URLs:
see "Where things go in a recipe"). Commit them on
their own, as `<pkg>-<ver> (add distro patches)`, with one line per
patch in the body saying what it fixes. If a later run fails because of
one, drop it rather than fixing it, and say so in the report. On a
re-run of a branch whose `PATCH_URI` already adds URLs pinned for this
version to master's, this was done before; don't repeat it. (Pinned URLs
already in master's `PATCH_URI` — as a rebuild usually has, from the
version's original bump — don't count: they're the "already there" case
above, and the newer revisions may carry more.)

### Files over 100 MiB

`== Package size ==` names each tarball publish can't push to `gh-pages`.
The run is green, but the PR must not be merged as it is: say so. First
shrink a source package that holds more than the build uses (a release
tarball instead of a git clone with every submodule). For what is still
over, **ask the user which to do**; don't pick one yourself:

- **Split the package** (e.g. the data into a `<pkg>-data` subpackage) so
  that every tarball fits. Say how you would split it and the sizes you
  expect. Splitting can't shrink the source package: when that one is
  over, say that splitting alone won't do.
- **Set `YACP_NO_REDISTRIBUTE=1`**, with a comment in the recipe giving
  the size and the limit. Nothing is published to dist, the source package
  included.

After either one, build again: a PR body written before it still names a
dist artifact that publish would pick up once the PR is merged. A recipe
that already sets `YACP_NO_REDISTRIBUTE=1` needs no question.

### Test suite failures

The PR is already ready at this point, so this is about whether the
package actually works, not about getting it built. The diagnostic from
`check_summary.sh` shows the totals, up to 3 distinct failing tests' log blocks,
`cygcheck` of its executable, and a direct run of it; a `src_test` with no
test runner's results gets the end of what it printed instead. Classify by how it
failed:

| How it failed | Likely cause | What to do |
|---|---|---|
| Every test fails the same way at startup (exit 127, `Cygwin runtime failure`, `error while loading shared libraries`) | The executables can't start at all — and the packaged ones likely can't either | Read the loader message. `cygcheck` naming a DLL "not found" → the in-tree DLL's directory isn't on `PATH` in `src_test` (e.g. `PATH=${B}/src:${PATH} ninja_test`). `Invalid relocation ... doesn't fit into 32 bits` → the exe reaches into the DLL through a 32-bit pseudo-relocation, usually because the import library marks functions as DATA. Confirm before changing anything: `gh run download <id> -R yacp-dev/dist`, unpack the `-devel` tarball, and `nm usr/lib/lib<name>.dll.a | grep -c ' T '` — zero code thunks (only `__imp_`/`__nm_` symbols) confirms it. One known cause is upstream forcing `-flto` into its own compile flags (`export CFLAGS="${CFLAGS} -fno-lto"` overrides it, since cygport's flags come later on the command line). Fix on the branch (Step 4) — this counts as an attempt. |
| Some tests fail, others pass | Real behavior differences on Cygwin, or tests that need what a CI runner lacks (network, display, root) | Read the failing block and the test's source. Fix only when the cause is clear and Cygwin-specific (the same bar as a source patch); otherwise list the failing tests and their errors in the report and leave it to the user. When the code is right and only the test's expectation is glibc-specific (e.g. getopt's wording: glibc `invalid option -- 'j'`, Cygwin `unknown option -- j`), the user prefers patching the test to accept Cygwin's output under a Cygwin check (`uname -o` = `Cygwin`) over leaving it failing. |
| Tests about file permissions/ownership fail | The CI runner's NTFS ACLs: files and dirs created without an explicit mode lose all "other" bits there (seen in the dist artifact's own tarballs: `drwxrwx---`, `-rw-r-----`) | Environmental — report it as such, don't patch. To confirm, `tar tvJf` the artifact's tarballs and look at modes of files that weren't `install -m`'d. |
| Timeout (`check-timeout:`; `check-unfinished:` names the ctest tests it cut off) | A hanging test, or a suite that's just slow | The check log shows which: stuck on one test, or still passing tests when the time ran out. A hang → report it (unless Step 1b already identified it as a known hang from a previous PR comment, in which case skip extending `-f check_timeout_minutes=`; recording the hang in the PR comment below lets future bumps/rebuilds skip the timeout probe). Slow → find out how long it takes with `-f check_timeout_minutes=` on one run, then set `YACP_CHECK_TIMEOUT_MINUTES=<minutes>` in the recipe (a little over that; at most 180), with a comment giving the time, in one commit, `<pkg>-<ver> (set check timeout)`, so every later build gets it. |

A guess that a re-run doesn't confirm is a wrong guess: revert it on the
branch rather than leaving it in the recipe alongside the real fix.

When a system library the recipe deliberately swapped in for a bundled
one behaves differently (e.g. it validates or clamps input the bundled
copy didn't), explain the difference and offer to update the expected
values (computed independently, checked to reproduce the old ones against
the bundled code; no test removed or disabled) rather than reverting.

A test link failing with `cannot find -l<lib>-static`, for a static
library the recipe turns off → link the shared one: one `.src.patch`
hunk, `add_library(<lib>-static ALIAS <lib>)` where the build skips the
static target (no platform guard), with the DLL's directory on `PATH` in
`src_test`. Don't build the static library just to delete it again.

A `check: passed` whose log shows only progress marks and no totals can
hide failures: read the test script's exit path, and if it always exits
0, have `src_test` grep its report for the failure count.

To look into a failing test (gdb, the test again with other arguments
or seeds, `nm`/`objdump` of what was built), don't push a diagnostic
`src_test` and rebuild: a run whose check failed keeps its build tree
for 3 days, and `scripts/dispatch_diagnose.sh --run <id> --script
<file> --wait` (in the background, like a build) runs a bash script
in it, in `${B}` with `S`, `B`, `W` and `DIAG_OUT` set and gdb
installed, in minutes instead of a full build. Write the script to the
scratchpad; read its output in the `Run diagnostic script` step of
`gh run view <diagnose run id> -R yacp-dev/dist --log`, and what it
wrote to `DIAG_OUT` with `gh run download <diagnose run id> -R
yacp-dev/dist -n diagnose-<build run id>-out`. Write its run URL in
the message, as for a build. cygport maps the compiled sources to
`/usr/src/debug/<PF>/` in the debug info, so give gdb `-ex 'set
substitute-path /usr/src/debug/<PF> '"$S"` to have it list them.
Only a question about a changed recipe or compile flag (another
configure option, a static build) needs a diagnostic `src_test` on the
branch, reverted before the final build.

Build again after the fix (Step 2's `run_decision.sh`); the bot updates the same PR. Don't
disable or skip tests to make check pass — a failing test that tells the
truth is more useful than a passing one that doesn't.

When tests are left failing, record the investigation as a PR comment
(draft it in English and show it to the user before posting; no
"Generated with Claude Code" line). Use this template, one row per
distinct cause rather than per test:

````markdown
## `cygport check` result

Run: <run URL>

<N> passed, <N> failed, <N> skipped (<N> tests). <"The failures are not fixed in this PR." / "All failures are explained below.">

### Still failing

| Test | Symptom |
|---|---|
| `<test>` | `<exact error line>` |

**Cause <A>** (<tests>): <what the evidence shows>.
- Confirmed: <what was checked, e.g. a diagnostic run, a log line, a file in the artifact>.
- Not confirmed: <what is a guess, and what would confirm it>.

### Not examined

- `<test>`: <reason it was not looked at>.

### Not patched

<why no source or test change was made, e.g. the cause is the CI environment, or it is unconfirmed>
````

Keep what a diagnostic run confirmed apart from what was only read off
the log. Don't describe fixes already made on the branch (they belong in
the commit messages and the PR description), and don't mention upstream
issues or suggest reporting upstream. Never write `#` before a test number
(e.g., write `Test 629` or `Tests 630–785`, not `#629` or `#630–#785`),
because GitHub turns `#N` into a link to an unrelated PR or issue.

### Empty test suite

`check: empty` means check passed without running a single test:
src_test printed nothing, or cygtest/ctest/meson/automake/pytest/googletest said
there were none (the reason is in parentheses). Whether that's right
depends on upstream, so look at the source before reporting it:

- Upstream has no tests (no `test`/`tests`/`t` directory, no
  `check`/`test` target, no `enable_testing()`/`add_test`, no meson
  `test()`, no pytest/unittest files) → add a smoke-test `src_test`
  without asking (the user removes it if unwanted): one commit,
  `<pkg>-<ver> (add smoke test)`, re-run, and the result should be
  `check: passed`. Start `src_test`'s body with the comment
  `# smoke test` (with what it asserts), so `check_summary.sh` reports
  `check-tests: smoke test`, and say in the report that it was added: it
  checks that things start, not that they work. Run from the build
  directory (`${S}/_build.${CHOST}` for meson, `${B}` otherwise) with the
  DLL's directory on `PATH`, prefixed with `verbose` so the check log
  shows what ran, and check both the exit status and a message.
  - The package has a program (exe or script) that can run → run one,
    one that loads the package's DLL, not every program there is. One
    `check_summary.sh` lists under `check-smoke-test:` (exits 0 on
    `--version`/`--help`) gets `verbose ./${PN}.exe --version`. One not
    listed often prints its usage and exits non-zero without arguments
    (e.g. usage on stderr, exit 1): read its `main()` and usage path (or
    the build files for a script), and expect exactly that exit code and
    a line of its usage text (e.g. `verbose ./${PN}.exe -v`).
  - No such program, but an import library (`.dll.a`) → write a small C
    (or C++, to match the API) program that calls a function or two
    needing no input, display or network (a version string, create and
    destroy a context), checks what they return and prints a message.
    Write it in `src_test` with `cat > smoke.c <<-'EOF'`, tab-indented
    so no `}` lands in column 0 (a longer one can be a new source file in
    the `.src.patch`), then compile, link and run it: `verbose ${CC}
    ${CFLAGS} -I<headers> smoke.c -o smoke.exe <path to .dll.a>
    ${LDFLAGS} || error "cannot link smoke.c"`. `src_test` runs before
    `cygport install`, so take headers and libraries from `${S}`/`${B}`,
    not `${D}`.
  - Neither, or nothing plain to assert (it needs input, a display, a
    network, or just hangs) → say so and leave the suite empty.
- Upstream has no test target but ships a test program the build doesn't
  compile (`examples/*_test.c`) → read whether it asserts anything, and
  propose a test made from it (fixed or given expected values as needed);
  on the user's OK, add it in the `.src.patch` and build and run it from
  `src_test`.
- Upstream has tests the build doesn't reach → fix it on the branch
  (Step 4; counts as an attempt) when the fix is a recipe change: a
  configure option that turns them on (`-DBUILD_TESTING=ON`,
  `-D<PROJECT>_BUILD_TESTS=ON`, `-Dtests=true`, `--enable-tests`), or a
  src_test that runs the target upstream actually has (`make check` in
  a subdirectory, a test script). Don't add `BUILD_REQUIRES` for a
  test framework that isn't in Cygwin; report it instead.
- A recipe whose src_test is deliberately `:`, with a comment saying
  why (needs network, hangs on Cygwin), stays that way.

A re-run that turns `empty` into `FAILED` goes on to "Test suite
failures"; one that gets `passed` is done.

### Skipped tests

A skipped test counts as passed, or isn't counted, so `check: passed`
can hide part of the suite not running. `check_summary.sh` lists them
after the verdict (`check-skipped: N test(s)`, from `Audit recipe`'s
Check section): ctest's `***Skipped`/`***Not Run`, meson's and automake's
`SKIP`, googletest's `[  SKIPPED ]` lines, pytest's skipped totals, and each
ctest test whose own output
says it skipped. cygport's steps run with the Windows directories left
out of `PATH` (`scripts/cygwin_path.sh`), so a tool the recipe doesn't
install makes a test skip itself (or fail as `command not found`)
instead of running a same-named Windows one. For each skipped test, find
why (the line it printed, the test script, or the build file that disabled it):

- A tool or library the test looks for and Cygwin has (a script's
  `command -v`, a `find_program()`/`find_package()` that drops the test)
  → add it to `BUILD_REQUIRES` in one commit, `<pkg>-<ver> (add <what>
  to BUILD_REQUIRES for tests)`, and re-run. Check its curr version has what the test calls.
- Disabled because an upstream option that's off by default isn't on →
  turning it on adds a feature, not a test: say so in the report and
  leave it to the user.
- Needs what the runner lacks (network, display, root), another OS, or
  a dependency Cygwin doesn't have → list it in the report.

### Missing LICENSE

Without `LICENSE`, cygport logs `*** Warning: LICENSE not defined` at
every step, and `Audit recipe`'s `== Recipe ==` section warns
`LICENSE is not defined` / `LICENSE_URI is not defined`. Fill in whichever of the
three is missing (keep any that are already there), from the new
version's source: the tarball from `SRC_URI`, extracted into the
scratchpad. Don't let a missing license hold up a red build. If you're
committing a fix anyway (Step 4), add the license in that commit or in
one next to it. On a branch you create yourself (Step 1b, a manual bump, a
git snapshot), add it before the first dispatch. Not for `deploy`, which
doesn't touch the recipe.

`LICENSE` covers what the binary packages ship, and only that: the
files they install, and the sources compiled into their binaries. Code
the build leaves out -- a backend it doesn't enable, a vendored
library it doesn't compile, tests, examples, the build system's own
scripts -- doesn't count, whatever its license. Which sources were compiled
is what the debuginfo package's `usr/src/debug/<PF>/` lists (`tar tJf`
its tarball from the run's dist artifact), or, before a green run, what
the build files compile for the options the recipe passes. A vendored
library's own license text (`vendor/<lib>/LICENSE`) counts when its
sources are among them.

Work out the license from, in this order of trust:

1. The `SPDX-License-Identifier:` headers across the shipped files
   (`grep -rhoE 'SPDX-License-Identifier: [A-Za-z0-9.+-]+' . | sort | uniq -c`
   over the whole tree, then drop what only unshipped files carry).
2. A License section in the README, which often says which part is
   under which license (e.g. library LGPL-2.1-or-later, tools
   GPL-2.0-or-later).
3. The license text files themselves (`COPYING`, `COPYING.LIB`,
   `LICENSE*`), by their headings, to tell the version apart. Use
   `-or-later` only when the headers or the README say "or (at your
   option) any later version"; otherwise use `-only`.
4. Build metadata (meson `license:`, `pyproject.toml`, `Cargo.toml`,
   `package.json`, `*.gemspec`) last: it is often vague or out of
   date (`'GPL2'` in a meson.build).

Then write it in the recipe's style, after `DESCRIPTION` and before
`BUILD_REQUIRES`, the way `libiscsi` in ports does:

```
LICENSE="GPL-2.0-or-later AND LGPL-2.1-or-later"
LICENSE_SPDX="SPDX-License-Identifier: GPL-2.0-or-later AND LGPL-2.1-or-later"
LICENSE_URI="COPYING"
```

- `LICENSE` must be a valid SPDX expression (nothing checks it
  automatically any more; Audit recipe compares it with the source). Join licenses with `AND`
  when different parts carry different ones, and with `OR` only when
  upstream offers a choice.
- `LICENSE_SPDX` is `SPDX-License-Identifier: ` followed by the same
  expression.
- `LICENSE_URI` is one path relative to `${S}` (Audit recipe checks
  that it exists; it can't take a list), or an `https://` URL. Use the main
  license text file: `COPYING` or `LICENSE` in most recipes. When the
  source sits in a subdirectory (`SRC_DIR`), the path is relative to
  that. If the source contains no standalone license text file (the license
  is only stated in source file header comments, build scripts, or a README,
  which cygport should not install as a license file), point `LICENSE_URI`
  to the license on the SPDX website (`https://spdx.org/licenses/<id>.html`
  or `https://spdx.org/licenses/<id>.txt`, e.g.
  `https://spdx.org/licenses/MIT.txt`). Verify that the URL answers 200
  without redirect.

If the source contradicts itself (the headers don't match the license
file) or uses a custom or non-SPDX license, don't guess. Leave `LICENSE`
out, insert a brief comment in the recipe at the position where `LICENSE`
would go (after `DESCRIPTION`, separated by a blank line) explaining why
it cannot be expressed in SPDX (and when you determine this, add the
comment right away — before dispatching if found in preflight, or as
`<pkg>-<ver> (document missing LICENSE)`), and tell the user what you
found, with a recommendation: see how other distros label it (Debian's
`copyright`, Gentoo's `LICENSE`, Repology, AUR) and what `LicenseRef-*`
ports already uses, and propose a `LICENSE`/`LICENSE_SPDX` (a license
specific to one package: `LicenseRef-<pkg>`). The user decides before it
is committed. When the license is clear but the source lacks a standalone
license file, use the SPDX website URL above rather than leaving it out or
pointing to a code or build file.
A license that forbids redistributing binaries (non-commercial only, "may
not be redistributed without approval") also needs `YACP_NO_REDISTRIBUTE=1`
in the recipe, with a comment saying why, once the user has decided on the
`LICENSE` value: the run then uploads no dist artifact (the repository is
public), so there is nothing to merge-publish or `deploy`. Propose it; don't
add it unasked.

Commit as `<pkg>-<ver> (add LICENSE)` and re-run the same target.
Afterwards, `success_checks.sh` shows whether Audit recipe still warns
about `LICENSE`/`LICENSE_URI` or in its `== LICENSE ==` section, which
applies the same shipped-files rule and says which licenses it left out
as unshipped.

### Deploying

A `deploy` run builds the recipe exactly as committed and uploads
the dist artifact, without bumping anything or touching ports. Once
`wait_run.sh` reports success, publish that artifact with
`scripts/publish_dist.sh --run <id>`, which prints the publish run's id
and URL; wait for it with `wait_run.sh` too. Then the Final report
(`report_draft.sh --target <pkg>-<ver>-<rel> --publish-run <id>`).

**Do not deploy unmerged dependencies**: `scripts/publish_dist.sh` is strictly
for publishing an already-merged recipe when explicitly requested via `<pkg>-<ver>-<rel>`
or deploy mode. When repackaging or updating a dependency package to satisfy another
package's build requirements, **never call `publish_dist.sh` on your own initiative**.
Instead, drive the dependency's PR to green/ready, stop, and ask the user to merge
the dependency's PR into master first.

If the build fails, don't fix anything: the recipe is the one already
merged in ports, and a fix needs a new release. Report the failure
(Step 3's `failure_summary.sh` for the cause) and suggest
`<pkg>-<ver>` to rebuild it with the fix as the next release.

## Step 3: Investigate

```bash
scripts/failure_summary.sh --run <id> --out <scratchpad>/<pkg>
```

Read the diagnostic first: when `cygport compile` fails on undefined
autoconf macros, the workflow lists them, which is more direct than the
log. A patch that doesn't apply shows up in the `cygport prep` log as
`*** ERROR: patch <name> will not apply`; find which hunks fail by
applying it to the new source yourself in Step 4. Then grep the saved log around the failed step (`error:`,
`Error`, `undefined reference`, `not found`, `FAILED`, `Hunk`, `*** `), and
read enough context to be sure of the cause — the first error, not the
last; later ones are often fallout. Errors that were retried and recovered
from (e.g. mirror `connection error` lines in the Cygwin install step,
which then went on to succeed) are noise, not the cause — check that the
step they appear in is actually the one that failed.
Classify it, because the response differs:

| Kind | Typical signs | What to do |
|---|---|---|
| Transient | mirror `connection error`, `download error`, HTTP 5xx, runner lost | No commit. Re-run the same run's failed jobs: `scripts/rerun_run.sh --run <id>`. It stays one run with attempt N+1, and uses the same commit and inputs, which is what a transient retry needs. Doesn't count toward the attempt limit, but give up after 3 in a row and report. Wait on the same run id again, with the attempt it printed (`wait_run.sh --run <id> --attempt <attempt>`). |
| Dependency not installed | **Verify extra dependencies** failed: `Not installed: ...` | With `HTTP status 404 fetching ...` in the install step's log, a download failed (a stale index right after a publish): handle as transient and re-run. Otherwise no package list has the name: a misspelling → fix `BUILD_REQUIRES`; a package nobody provides → as "Unavailable dependency" below, or drop it if the build never used it. |
| Unavailable dependency | the new version needs a library/program (or a minimum version of one) that neither the Cygwin mirror's curr nor dist.yacp.dev provides — e.g. `Dependency "rest-1.0" not found` with only `rest-0.7` packaged, `find_package(Boost 1.70 ...)` with curr at 1.66 | **Stop the loop now**, even on the first attempt — no recipe fix can supply it. Confirm first (see "Checking a dependency is unavailable" in Step 4); a `[test]` version doesn't count. Don't work around it by patching out the check, dropping the version requirement, or disabling the feature/tests that need it — that's the user's call. Report as under "Stopping". |
| Recipe (ports) | missing header/library/program, `.src.patch` hunk fails in `cygport prep`, file list / `PKG_NAMES` mismatch after an ABI soname bump, new configure option, test-only failure | Fix on the branch (Step 4). |
| dorgann | a step in the workflow itself or `scripts/*.sh` misbehaves regardless of the recipe (e.g. a script crashes, wrong path handling, `generate_readme.sh` writes a wrong README) | Don't edit dorgann — its changes affect every package, so the user wants to review them. If the bug's damage is in the branch content and can be undone there (e.g. `bump_version.sh` mangled a file during the preflight's one-time bump; branch-rebuild runs don't re-bump), fix it on the branch like a recipe fix and carry on, then report the dorgann bug with evidence and a proposed fix at the end. If it would recur on every run, **stop** and report. |
| No branch | the run was refused by **Require existing branch for version bump** (a `bump` target with no `dorgann/<pkg>-<ver>` on yacp), or failed before `Detect existing cygport`/`Bump release` succeeded, so no branch/draft PR exists | A refusal means Step 1b never pushed the branch: go back to Step 1b. If it's transient, re-run it with `--failed` (as in the Transient row). If it's the bump itself — here, or `preflight_bump.sh` failing in `bump_version.sh`/`bump_release.sh` — (e.g. the version string doesn't appear in the cygport), the fix is a manual bump: create the branch yourself from master in a worktree (`git -C "$ports" worktree add -B dorgann/<pkg>-<ver> <scratchpad>/worktrees/<pkg>-<ver> origin/master`, the path written out literally) with the renamed cygport, push, then dispatch `<pkg>-<ver>` again. |

## Step 4: Fix, commit, push

Work in a worktree of your own, not in `$ports` (see Step 1):

```bash
wt=$(scripts/worktree.sh --package <pkg> --version <ver>)
```

Run it before every edit, including after Step 1b or
`git_snapshot_bump.sh` (which made the worktree): it creates
`<scratchpad>/worktrees/<pkg>-<ver>` (`scripts/worktree_root.sh`; a
hook refuses `git worktree add` outside this session's scratchpad) or
resets it to the branch the bot
force-pushed, and refuses — listing them — when uncommitted changes or
unpushed commits would be lost.

**Worktree lifetime.** The worktree exists only while you edit and loop:

- Whenever you stop with the user as the next actor — a green run
  waiting to be merged, a new-package draft awaiting review, a stop for
  a decision, a question — run `scripts/worktree.sh --package <pkg>
  --version <ver> --remove` **before** the final report or question.
  Everything must already be pushed (`--remove` refuses otherwise, and
  lists what would be lost; push, or say why you can't).
- When the user's reply needs a recipe edit, recreate it first with
  `scripts/worktree.sh` (no flags), then edit, commit, push, dispatch.
  Recreating costs seconds and starts from what the bot last pushed, so
  there is no stale checkout to forget to refresh.
- Within a fix loop (failed run → fix → push → next run) keep it; remove
  it only when the loop ends.
- Scratch material (extracted sources, logs) belongs in the scratchpad
  outside the worktree, so it survives removal.

Edit only files under the package directory. Common fixes:

- **Missing build dependency** → add the package to `BUILD_REQUIRES`
  (`scripts/add_build_requires.sh --file <cygport> <pkg>`). The
  workflow installs whatever `BUILD_REQUIRES` lists (via `cygport vars`,
  see `scripts/cygport_depends.sh`) from both the Cygwin mirror and
  dist.yacp.dev, so this is the fix — not `-f cygwin_packages=`, which
  wouldn't persist into the recipe. Find the right package name by
  searching https://cygwin.com/packages/ for the missing file. If no
  package provides it (or not a new enough version), it's an unavailable
  dependency — stop (Step 3), don't keep trying.

  **Checking a dependency is unavailable.**
  `scripts/dep_available.sh --file <what the build wants> [--min <ver>]`
  (a `.pc`, `Config.cmake` or header; the package name may not match),
  or `--package <name>` for a dist.yacp.dev package, whose file lists
  aren't searchable. It checks both package lists the workflow installs
  from (curr only: `[test]` versions aren't installed) and ports.
  `available` → add that package; `unavailable` → stop (Step 3);
  `unpublished <dir>` → ports has a recipe nobody published: worth
  saying in the report, since publishing it is then the fix.

  **A curr version that can't be built against** (a `-devel` package that
  moved to another API series under the same name, so the file the build
  wants is only in an older version): `package-grep` lists the versions
  that have the file. After asking the user, pin that one in the recipe,
  after `BUILD_REQUIRES`, with a comment saying why, whether or not
  `BUILD_REQUIRES` names the package:
  `YACP_CYGWIN_PINS="<pkg>=<version>-<release>"` (several separated by
  spaces). On each version bump and rebuild, check whether it is still
  needed.
- **Runtime dependency / `REQUIRES`** wrong → fix `REQUIRES`. One used
  only at run time (a module an installed script loads, not touched by
  build or tests) goes in `REQUIRES`, not in `BUILD_REQUIRES` for
  cygport's scan to find.
- **ABI bump** (`libfoo1.so` → `libfoo2`, file list mismatches) → rename the
  `PKG_NAMES` entry and its `*_CONTENTS`/`*_SUMMARY` variables. A renamed
  subpackage, for this or any other reason, gets no `OBSOLETES`: the old
  package stays in dist, and its absence isn't a question for the report.
- **`cygport package`: "Packages are missing files"** → first check that
  every `*_CONTENTS`/`*_SUMMARY` variable name matches its `PKG_NAMES`
  entry as cygport expands it (`${PV}`, `${PV[1]}`, ... with `-+.` turned
  into `_`; e.g. `lib${PN}_${PV}` → `libCatch2_3_16_1_CONTENTS`). A name
  that doesn't match leaves its files in no package. Only then suspect an
  actual file list change.
- **`.src.patch` no longer applies** → rebase it with
  `scripts/regen_src_patch.sh` (no Cygwin here, so it reproduces `cygport
  diff`'s shape with plain `diff`). Download the new source tarball from
  `SRC_URI` into the scratchpad, then
  `regen_src_patch.sh prepare --source <tarball> --work <dir> --patch <old .src.patch> [--pre-patch <PATCH_URI patch> ...]`;
  resolve the hunks it lists as rejected by hand in `src/` (drop hunks
  upstream already merged) and delete the `.rej` files; then
  `regen_src_patch.sh write --work <dir> --out <pkg>-<ver>-<rel>.src.patch`,
  removing the old-version patch file if one remains. Leave out generated
  files, and any `Binary files ... differ` line (`copy_results_back.sh` drops
  them from the patch the bot commits, with a notice; a binary a `src_test`
  copies into `${S}` is the usual source). A package with no `.src.patch` yet gets a new one the same way
  (`prepare` without `--patch`, edit `src/`, `write`). Once a run
  succeeds, the copy-back step replaces it with the real `cygport diff`
  output on the branch.
- **A `PATCH_URI` patch fails, or a bump crosses versions it was written
  for** (often Debian/Fedora patches pinned to an old version, e.g.
  `.../debian/1.0.2-3/debian/patches/...`) → for each such patch, and each
  hunk of the `.src.patch` while you're at it, establish whether it's still
  needed: is the change already in the new upstream source? Does it still
  apply? Does the distro have a newer version of the patch
  (`distro_patches.sh`)?
  Test each against the extracted new source in `PATCH_URI` order, always
  with `-N -f` — without them `patch` asks "Reversed (or previously
  applied) patch detected! Assume -R?" and, non-interactively, says yes,
  silently un-applying it:
  - `patch -p1 -N -f --dry-run` succeeds → still needed; apply it for real
    so later patches see the same tree cygport will.
  - `patch -p1 -R -f --dry-run` succeeds → already upstream; drop it. (This
    is what cygport's own "patch X already applied; skipping" means.)
  - Neither → read the patch and grep the source: upstream often merged an
    equivalent change that differs only in whitespace or context (then
    drop it), or the code moved (then rebase it into the `.src.patch`).
  Drop a patch only when upstream has it or the problem it fixed is gone,
  and say which in the commit message and the final report — the user
  wants to know why each patch went or stayed.
- **Source doesn't build on Cygwin** → prefer recipe-side settings
  (such as `export CPPFLAGS="${CPPFLAGS} -D_GNU_SOURCE"`, `CYGCMAKE_ARGS`,
  `CYGCONF_ARGS`, or compiler flags) over patching the source whenever
  possible. Only resort to `.src.patch` or `PATCH_URI` when settings in the
  recipe cannot solve it (e.g. hardcoded code or build logic that must be
  modified directly). When a source patch is truly necessary, prefer the
  smallest change that's clearly correct (a `__CYGWIN__` guard, a missing
  include) over disabling features.
  A change to a file `cygport diff` excludes -- in an autotools
  package `*.h.in`, `config.h` and generated files such as `configure`
  or `Makefile.in` (the list is `pkg_pkg.cygpart`'s `default_excludes`,
  plus the recipe's `DIFF_EXCLUDES`) -- goes in a patch
  file of its own in the package directory instead, listed in
  `PATCH_URI` (`git diff`-style `a/`/`b/` paths relative to `${S}`, a
  few header lines saying why). In the `.src.patch` it builds green
  once, then the copy-back step regenerates the patch without it and the
  next build fails.
- **A `.src.patch` hunk misuses a CMake command to override a variable**
  (`set(FOO ...)` turned into `option(FOO "<path>")`, or similar, so that
  `-DFOO=` from `CYGCMAKE_ARGS` is honored) → `option()` declares a boolean
  with a help string, not a path, so this is not good CMake. Patch the
  `set()` to the value Cygwin needs (e.g. `set(CMAKE_MODULES_INSTALL_DIR
  "${CMAKE_INSTALL_LIBDIR}/cmake/<pkg>")`, as distros do), or to
  `if(NOT DEFINED FOO)` around it, and drop the `-D` it was meant for.
  Check for this on every bump and in the preflight's Patches review, even
  on a green build.
- **A huge `.src.patch`** (the recipe lint: `the .src.patch is N lines in M
  files`, or paths that `nest the source directory in itself`; the copy-back
  step annotates the same) → the build generated or extracted files into the
  source tree (a test suite CMake unpacks, a generated header), and
  `cygport diff` recorded them. A patch of only added files also applies one
  level deeper on every build (`src/<dir>/src/<dir>/...`), so it grows each
  run. Name the generated files or directory in `DIFF_EXCLUDES` (right after
  `DOCS`), and delete the `.src.patch` from the branch in the same commit:
  left there, the next build applies it again. One commit,
  `<pkg>-<ver> (exclude <what> from diff)`.
- **The `.src.patch` hardcodes the package version** (e.g. a hunk setting
  `AC_INIT([foo], [1.6.0])`; the bump doesn't touch it, so it goes stale
  silently) → drop that hunk. When the new source already carries the
  right version, that is all: no hook as a guard. Only when it is still
  wrong, substitute `${PV}` in `origsrc` from a `src_patch_hook`, so
  `cygport diff` doesn't pick it back up
  (`movit`, `portage-utils` and `libklvanc` in ports do this):
  `CYGPORT_USE_UNSTABLE_API=1`, then `cd ${origsrcdir}/${SRC_DIR}` and a
  `sed -i` on the file. Check for this on every bump, even a green one.
- **The `.src.patch` adds new `configure.ac` and `Makefile.am`** →
  convert the recipe to CMake instead of maintaining the legacy autotools patch.
  Switch to `inherit cmake` (and `inherit git` on its own line if needed), drop the `.src.patch`,
  provide `CMakeLists.txt` in the package directory, and list it in `SRC_URI`.
  Embed the `.pc` generation directly inside `CMakeLists.txt` with `file(WRITE ...)`
  and install it to `${CMAKE_INSTALL_LIBDIR}/pkgconfig`.
- **A `.pc` yacp-dev writes itself** → whenever yacp-dev writes a
  `CMakeLists.txt` of its own (in `SRC_URI`, or created by the
  `.src.patch`) and the package needs a `.pc` upstream doesn't ship,
  generate the `.pc` inside that `CMakeLists.txt` with `file(WRITE ...)`.
  Never add a new `.pc` or `.pc.in` file (in `SRC_URI` or the
  `.src.patch`), and no `configure_file()` of one. The same goes for a
  `.pc` the `.src.patch` adds to upstream's `CMakeLists.txt`. Do not
  wrap the `.pc` generation in `if(CYGWIN)` (or similar platform
  guards): generate and install it unconditionally.
  Escape the `${...}` that pkg-config expands (`\${prefix}`), let CMake
  expand the rest, and give it `Requires` (or `Requires.private`) for what its
  public headers include:

  ```cmake
  include(GNUInstallDirs)
  file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/<pkg>.pc"
  "prefix=${CMAKE_INSTALL_PREFIX}
  exec_prefix=\${prefix}
  libdir=\${exec_prefix}/${CMAKE_INSTALL_LIBDIR}
  includedir=\${prefix}/${CMAKE_INSTALL_INCLUDEDIR}

  Name: <pkg>
  Description: <summary>
  Version: ${PROJECT_VERSION}
  Requires: <dep>
  Libs: -L\${libdir} -l<name>
  Cflags: -I\${includedir}
  ")
  install(FILES "${CMAKE_CURRENT_BINARY_DIR}/<pkg>.pc"
          DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig)
  ```

  `Version:` takes whichever variable holds the version (`PROJECT_VERSION`,
  or a `-DVERSION:STRING=${PV}` the recipe passes). A recipe already in
  ports that does it the old way (a `.pc`/`.pc.in` in `SRC_URI` or created
  by the `.src.patch`, `configure_file()`d by a `CMakeLists.txt` of
  yacp-dev's) gets converted on its next version bump or gcc rebuild:
  see ".pc files" in Step 1b.
- **A `.pc` the `.src.patch` adds lacks `Requires`/`Requires.private`**
  for a library the package depends on (check on every bump or rebuild) →
  propose the line to the user before adding it: `Requires.private` when
  the public headers don't include that library's and the DLL links it,
  `Requires` when users need it directly. cygport derives the package
  dependency from it, so no `<sub>_REQUIRES` is needed.
- **README's runtime requirements empty** (`Audit recipe` warns, `Update
  README` logs `which: no <dll>`) → `cygport dep` stopped at a
  DLL it couldn't find and printed nothing. Usually that's an import
  library installed next to a dlopen()ed plugin (`usr/share/<pkg>/plugins/lib*_dyn.dll.a`): nothing links
  against a plugin, so remove them in `src_install` after the install
  call (`verbose rm -f ${D}/usr/share/<dir>/*.dll.a`) rather than pointing
  `DEPS_PATH` at them. Check first that the DLL is really only loaded at
  runtime (`dlopen`/`LoadLibrary`, a plugin directory) and that no
  installed CMake/pkg-config file names the import library. A DLL other
  packages do link against belongs in `usr/bin`, with its import library
  in `usr/lib`.
- **A shipped binary imports a DLL that isn't installed** (`Audit recipe`'s
  `== Runtime requirements ==`: `import cygpq-5.dll, which isn't installed`)
  → add the DLL's runtime package to `BUILD_REQUIRES`, since its `-devel`
  package doesn't pull it in (`libpq5`, next to `libpq-devel`).
- **Upstream's install duplicates a file cygport installs itself**
  (`Audit recipe`'s `== Duplicate files ==`: a `LICENSE`, `COPYING`,
  `README` under `usr/share/<name>/`, with the same content as cygport's
  copy in `usr/share/doc/${PN}/`) → remove upstream's copy in `src_install`
  after the install call (e.g. `verbose rm -rf ${D}/usr/share/doc/${PN}1`), along with a directory that leaves empty,
  unless the program reads that path at runtime (leave it and say so in
  the report). One commit, `<pkg>-<ver> (drop duplicate <file>)`.
- **Generic names directly in `/usr/bin` or `/usr/include`** (a file whose
  name says nothing about its package and another could well use. Programs
  and scripts: `test`, `demo`, `bench`, `server`, `convert`, `testXXX`, short
  abbreviations, typical of installed examples and test drivers. Headers, or
  a directory of them: `config.h`, `version.h`, `common.h`, `types.h`,
  `util.h`, `log.h`, `include/`, `utils/`, typical of an `install()` of a
  whole source directory. Nothing in Audit flags them, so read the
  `/usr/bin` and `/usr/include` entries of the README's file list, or before
  a build the `install()` rules) → check before calling the PR ready, green
  or not, and tell the user; don't leave it silently. Look up:
  - what other distributions do with these files (AUR `package()`/`prepare()`,
    Debian `rules`/`*.install`, Fedora spec, Gentoo ebuild, Homebrew): not
    installed, renamed with a prefix, or moved (a program to
    `/usr/libexec/<pkg>`, a header to `/usr/include/<pkg>`); say which of
    them you checked and which don't package it;
  - whether the name already collides, in Cygwin's package search and ports'
    README file lists. No collision found doesn't settle it.

  Then propose a measure, recommending the distros' one where there is one,
  and ask before changing the recipe: don't install them (e.g. an upstream
  `..._examples=OFF` option, or headers that are private to the build);
  prefix a program's name; move a program to `/usr/libexec/<pkg>`, or the
  headers to `/usr/include/<pkg>` (`CMAKE_INSTALL_INCLUDEDIR`,
  `--includedir`), checking that the `.pc` and CMake config files then point
  there and that the headers still find each other, and saying what it does
  to users' `#include` lines. A name that is the package's documented
  interface and distros ship as is (its command, its public header) stays;
  say so. On a version update, names already in ports' README count too.
- **man3 belongs in -devel** (`Audit recipe`'s `== man3 ==`: a package
  other than `-devel` ships `usr/share/man/man3/*`) → add
  `usr/share/man/man3` to the `<pkg>_devel_CONTENTS`, and give the package
  that listed `usr/share` the directories it keeps instead
  (`usr/share/doc`, `usr/share/man/man1`, ...: look at what the install
  produces), as `RdRand` in ports does. Pages of scripting-language modules
  (`.3pm`, `.3perl`, `.3tcl`) stay where they are. One commit,
  `<pkg>-<ver> (move man3 to -devel)`.
- **License texts not shipped** (the recipe's `LICENSE` names a license whose
  text upstream keeps in a directory cygport doesn't install, e.g.
  `LICENSES/<id>.txt` of a REUSE tree) → list the text of each license
  `LICENSE` names in `DOCS`, one per line, and none of an unshipped one
  (an autotools GPL text). One commit, `<pkg>-<ver> (install license texts)`.
- **A file installed straight into `/etc`** → leave it as it is. It's no
  Audit warning: only a config the user edits belongs under `/etc/defaults`
  (`make_etc_defaults /etc/<file>` in `src_install`; with a Ninja build,
  `ninja_install` rather than `cyginstall`), and definition or data files
  (colorschemes, profiles, ...) look the same from the installed tree. Never
  add `make_etc_defaults` on your own: only when the user has confirmed it
  for that package, whether they asked for it or said yes to your question.
  If a file looks like a config, say so in the report and ask.
- **A `src_test` that copies test data into `${S}`** (an out-of-tree build
  whose tests read `$(srcdir)`) → remove the copies right after the test
  command, whether it passed or not, so `cygport diff` doesn't record them
  as binary files in the `.src.patch` (the reverse of the copy: `cygtest ||
  status=$?`, `verbose rm -f ${S}/tests/<data>`, `return ${status}`).
- **cygport's flags don't reach the compiler** (no `-ggdb -O2` on the
  compile lines, "No debug files, skipping debuginfo subpackage", no
  compiler in the README's build requirements): a Makefile doing
  `CFLAGS := ...`, or `set(CMAKE_CXX_FLAGS "...")` → fix it even on a
  green build (append instead; a distro patch doing `CFLAGS +=` counts),
  confirm in the compile log and by the `-debuginfo` package, and check
  the Audit LICENSE section again.
- **Only `cygport check` fails** → that step doesn't block the PR; if the
  run failed anyway, look for the real failing step instead. Test suite
  failures on a green run are handled under Step 2.

Keep fixes minimal and in the style of the existing recipe. Don't
"fix" things the log doesn't show are broken.

Prefix `rm`, `rmdir`, `cp`, `mv` and `mkdir` in `src_install` with
`verbose`, so cygport logs each (the recipe lint checks it).

**Where things go in a recipe.** Whenever you add or touch one of these,
and in a recipe you've just bumped even if a run didn't complain:

- The first `SRC_URI` entry (the main source) never gets a `#/<name>` rename:
  cygport puts the whole `SRC_URI` entry, `#/` included, into the README. Use
  the URL as is (`.../archive/refs/tags/v${PV}.tar.gz`); the tarball name
  doesn't matter, since `SRC_DIR` is the extracted directory. Renames are
  for additional entries only (e.g. FetchContent sources above).
- A source with git submodules (`.gitmodules`) the build needs, which
  the tag's tarball leaves empty:
  - By default, take the tag's tarball and add an archive of each needed
    submodule to `SRC_URI`, at the commit the tag records, as a `*_REV`
    variable with `#/<name>-<rev>.tar.gz`, and move it into place in
    `src_unpack_hook` (libjxl in ports is a model). Leave out those the
    build doesn't use. A nested submodule gets an entry of its own.
    `scripts/check_submodule_pins.sh --recipe <cygport>` checks the
    commits.
  - Use `inherit git` instead when there are many submodules, or many of
    them move with every release. cygport fetches only the direct ones
    (`git submodule update` without `--recursive`), so it doesn't help
    with nested ones. Don't set `GIT_BRANCH` beside `GIT_TAG` or
    `GIT_REV`: cygport checks out the tag first, then the branch, and
    only then `GIT_REV`, so `GIT_REV` would be ignored.
  - Don't rewrite an existing recipe from one way to the other just for
    uniformity.
- Source and patch information at the top: `PATCH_URI` on the line right
  after `SRC_URI`, no blank line between them, then the blank line before
  `CATEGORY`. A cygclass that sets `SRC_URI` itself (`inherit git` and the
  like) needs extra sources added after the `inherit`, as `SRC_URI+=`;
  `PATCH_URI` still stays at the top, right after the last source variable
  (`GIT_REV`, `GIT_TAG`, ...).
- Distro files pinned to a commit, never on a branch or a host that
  fails runs on its own. The preflight rewrites each kind and commits it;
  on a branch that already existed, run the script and commit the same
  way:
  - Fedora: `.../raw/<commit>/f/...`, not `raw/rawhide/f/`, which moves on
    (`scripts/fedora_pin_urls.sh --file <cygport>`, `<pkg>-<ver> (pin
    Fedora patch in PATCH_URI)`). A line it marks `changed since the
    recipe's last change on master` is a patch Fedora changed after the
    recipe took it: check it is still the same patch, and if not, take
    the commit the recipe meant instead.
  - Gentoo: the GitHub mirror, `raw.githubusercontent.com/gentoo/gentoo/<commit>/...`
    (`gentoo/guru` for GURU), never `gitweb.gentoo.org`, whose 503s fail
    runs (`scripts/gentoo_github_urls.sh --file <cygport>`, `<pkg>-<ver>
    (take Gentoo patches from GitHub)`).
  - PLD: `raw.githubusercontent.com/pld-linux/<package>/<commit>/...`, never
    `git.pld-linux.org`, which serves a bot challenge page instead of the
    file (`scripts/pld_github_urls.sh --file <cygport>`, `<pkg>-<ver>
    (take PLD patches from GitHub)`).
  - Debian: use literal package names and Debian versions in `PATCH_URI`
    (e.g. `https://sources.debian.org/data/main/v/velvet/1.2.10%2Bdfsg1-9/debian/patches/...`),
    never `${PN}`, `${PN:0:1}`, or `${PV}` — Debian versions rarely stay
    in sync with yacp's `PV` (`scripts/debian_expand_urls.sh --file <cygport>`,
    `<pkg>-<ver> (expand variables in Debian PATCH_URI)`).
- `LICENSE`, `LICENSE_SPDX`, `LICENSE_URI` after `DESCRIPTION`, one blank
  line between, and before `BUILD_REQUIRES`.
- Build-flag variables (`CFLAGS`, `CXXFLAGS`, `CPPFLAGS`, `LDFLAGS`,
  etc.): always use `export <VAR>="${<VAR>} ..."` (e.g. `export
  CFLAGS="${CFLAGS} -fno-strict-aliasing"`), declaring `export` and
  appending after the existing value; avoid `+=`.
- `BUILD_REQUIRES`, `PATCH_URI`, `CYGCMAKE_ARGS`, and `DOCS` are always formatted
  as multiline, tab-indented lists with one entry per line — even when there is
  only a single entry (never on one line like `CYGCMAKE_ARGS="-DFOO=bar"`).
  Every `-D` entry in `CYGCMAKE_ARGS` includes its CMake cache type
  (`-D<VAR>:<TYPE>=<VALUE>`, e.g. `:BOOL=ON`, `:STRING=bar`, `:PATH=/usr/...`):

  ```
  CYGCMAKE_ARGS="
  	-DFOO:STRING=bar
  "
  ```
- When inheriting multiple cygclasses, write each on its own `inherit` line
  (e.g. `inherit cmake` and `inherit git`, not `inherit cmake git`).
- `CYGCMAKE_ARGS` goes right after `inherit cmake`. A DLL that upstream
  installs into `lib/` (`RUNTIME DESTINATION ${CMAKE_INSTALL_LIBDIR}`) is
  fixed at the `install()` rule (`${CMAKE_INSTALL_BINDIR}`, in the
  `.src.patch`), not moved in `src_install`.
- A runtime package's `*_CONTENTS` pins the SOVERSION
  (`usr/bin/cyg*-N.dll`, N from the DLL name in the README's file list),
  also where no preflight ran (git snapshots, an existing branch) and the
  build is green: `<pkg>-<ver> (pin SOVERSION in runtime CONTENTS)`.
- No unversioned DLL: when upstream sets no SOVERSION, add one in the
  `.src.patch`, the next number after the previous DLL in ports (propose it
  when that isn't obvious), and name the runtime package after it. A number
  yacp-dev added earlier stays, even across a major version; mention an ABI
  change and let the user decide.
- A custom `src_compile` for CMake stays close to the cygclass's default
  (`: ${CYGCMAKE_GENERATOR=Ninja}`, `cygcmake`, `cygninja`, not
  `cygmake`). `${srcdir}` is empty while the recipe is read: paths using it
  go inside functions, not in `CYGCMAKE_ARGS`.
- `SRC_DIR` goes right after `SRC_URI`; `DOCS` right before `PKG_NAMES`,
  after the `src_*` functions.
- `BUILD_REQUIRES` omits compiler and standard `autotools` / `cygport`
  tools (`gcc-core`, `gcc-g++`, `make`, `autoconf`, `automake`,
  `libtool`, `pkg-config`), listing only the `*-devel` libraries and
  non-default tools the build needs.
- `DOCS` omits files `cygport` postinst already installs by default
  (`AUTHORS`, `BUGS`, `ChangeLog`, `COPYING`, `COPYRIGHT`, `HACKING`,
  `INSTALL`, `LICENSE`, `NEWS`, `README`, `THANKS`, `TODO`).
- A `README.md` with real content (not a stub or badges only) is listed in
  `DOCS`. When `README` is a symlink to it, cygport installs it as
  `README`: add no entry.
- In a pure Python package (`inherit python-wheel`):
  - Set `PYTHON_WHEEL_VERSIONS="3.12"` on the line immediately before `inherit python-wheel` (yacp only targets the newest default Python 3.12, no multi-version builds).
  - Drop the virtual meta-package at the end of the recipe:
    `PKG_NAMES=${PKG_NAMES//python3-${PYTHON_WHEEL_NAME}/}` (so only `python312-<pkg>` is produced).
  - Install the Cygwin README in `src_install()`:
    `newins ${C}/README ${PN}.README` under `insinto /usr/share/doc/Cygwin`.
  - Add `usr/share/doc/Cygwin` and `usr/bin` (if CLI scripts are installed) to `python312_<pkg>_CONTENTS`.
  - `BUILD_REQUIRES`: `python312-pip`, `python312-wheel` and the build
    backend (`python312-hatchling` with `python312-trove_classifiers`,
    `python312-flit-core`, `python312-setuptools`, ...).
- In a Rust / Cargo package (`Cargo.toml` in `${S}`, e.g. `bat`, `eza`, `fclock` in ports):
  - `BUILD_REQUIRES`: `cargo` (add `git` only if `Cargo.toml` or `Cargo.lock` has git dependencies).
  - For a single-binary crate, drop the template's `PKG_NAMES` and `lib<name>*` variables.
  - Leave `src_compile()` as `:` and build/install in `src_install()`, exporting `CARGO_HOME="${B}/cargo-home"` and `CARGO_TARGET_DIR="${B}/cargo-target"` in both `src_install()` and `src_test()`.
  - Define a `cargo_retry()` helper to work around proc-macro DLL address-space collisions on Cygwin CI (`rustc` forks to run the linker, which can fail with `"address space needed by ... is already occupied"`):
    ```bash
    cargo_retry()
    {
    	"$@" || {
    		find "${CARGO_TARGET_DIR}" -name '*.dll' > "${B}/dlls.txt"
    		rebase -b 0x400000000 -T "${B}/dlls.txt"
    		"$@"
    	}
    }
    ```
  - Check whether upstream ships `Cargo.lock`:
    - If `Cargo.lock` is present, pass `--locked` to `cargo install` and `cargo test`.
    - If `Cargo.lock` is absent, omit `--locked` and add `Cargo.lock` to `DIFF_EXCLUDES` (tab-indented multiline list) so `cygport diff` does not record the generated lockfile as a new-file-only `.src.patch`.
  - In `src_install()`: `cargo_retry cargo install --path "${S}" --root "${D}/usr" --force --no-track` (plus `--locked` when applicable).
  - In `src_test()` (when unit/integration tests exist): `cd "${S}"` and `cargo_retry cargo test --release` (plus `--locked` when applicable).
- `src_compile`, `src_test`, and `src_install` go before `PKG_NAMES`
  (following cygport's execution order: `compile` → `test` → `install` →
  `package`). Everything else in the order cygport uses it; each
  `<sub>_REQUIRES` at the end, after the last `*_SUMMARY`. Show where a
  new variable would go before writing it.

`Audit recipe`'s `== Recipe ==` warns about `PATCH_URI`'s place, the
blank line before `LICENSE` and each `<sub>_REQUIRES`'s place
(`audit/recipe_order.awk`), a position inherited from master included;
fix those as `<pkg>-<ver> (fix recipe order)`. The recipe lint warns
about the rest it can check.

Commit following ports' convention — `<pkg>-<ver> (fix <what>)`, e.g.
`foo-1.2.3 (fix BUILD_REQUIRES)` — and push:

```bash
git commit -am "<pkg>-<ver> (fix BUILD_REQUIRES)"   # git add new files first
git push origin dorgann/<pkg>-<ver>
```

Then back to Step 2: `run_decision.sh` for `<pkg>-<ver>`, then rerun or dispatch.

## Stopping

- **Success** → report as in Step 2.
- **Dependency package ported / repackaged**: When you have completed porting
  or repackaging a dependency needed by another package and its PR is green/ready,
  **do not deploy it automatically**. Stop and report the dependency PR to the user,
  prompting them to review and merge the PR. Wait for user instruction before
  continuing with the dependent package.
- **10 non-transient failed attempts** (counting the first build) → stop.
- **Same error twice in a row after a fix meant for it** → step back and
  rethink rather than repeating the same fix; if you still have no new idea,
  stop.
- **dorgann-side cause, or a decision only the user can make** (which
  upstream to follow, dropping a subpackage, disabling a feature) → stop
  and ask.
- **Unavailable dependency** (Step 3), or otherwise blocked on something
  outside the recipe → stop at once, regardless of how many attempts are
  left, and report: what the new version requires (with the upstream
  build file line), what Cygwin curr and dist.yacp.dev have instead (and
  any `[test]` version), whether ports has an unpublished recipe for it,
  and the recipe changes already worked out on the branch. Then ask
  whether to skip the update.
  If the user chooses to skip the update, record it so later dispatches
  are refused, with `scripts/block_update.sh`. Write the Issue's "Why"
  into a file in the scratchpad: what the new version requires (the
  build file line), and what Cygwin curr and dist.yacp.dev have instead.
  Then run it without `--apply`:

  ```bash
  scripts/block_update.sh --package <pkg> --version <ver> \
    --blocked-by '<dep> >= <ver>' --why-file <scratchpad>/<pkg>-why.md \
    --unblock 'Port <dep> >= <ver> to yacp-dev/ports and publish it on dist.yacp.dev' \
    --found-by '<run URL> (attempted <ver>, failed with `<error>`)'
  ```

  It prints the Issue draft in the shape of the earlier ones
  (yacp-dev/dist#91 is the model) and what it would do next. Show the
  user that draft before going on. `--unblock` lists only what resolves
  the blocking dependency (port or publish it). The script adds "Close
  this Issue." and a bare "Bump <pkg>." itself, and refuses a bump step
  of yours: recipe changes for the bump (patches, DLL names,
  `BUILD_REQUIRES`, `LICENSE`) are the next bump's business. Once the
  user OKs the draft, rerun it with `--apply`. That files the Issue
  (label `update-blocked`, `dorgann-meta` comment), closes the draft PR
  with `Blocked by <Issue URL>`, and deletes the branch on GitHub and in
  `$ports`. The closed PR keeps its diff. It refuses, changing nothing,
  when the package is already blocked, when the branch is checked out in
  a worktree (remove it first, Step 4), or when the local branch has a
  commit newer than GitHub's.

Never stop with a pushed recipe edit that no run has built: the bot
squashes the branch into one commit only on a run. Dispatch it, or say so
and ask for the rebuild.

When stopping without success, report in the format of "Final report"
below (a lean report is fine, but always include the PR/Run links and
the attempts list): the branch and draft PR URL, the
last run URL, each attempt's error and what you tried, your best current
diagnosis, and what you'd try next. Leave the branch in a pushed state
— don't leave local-only changes, and remove the worktree (Step 4,
"Worktree lifetime") before reporting.

## Final report

End every run — on success and on stopping alike, and also when Step 1
stops early (already up to date, blocked, invalid) — with this shaped
report, in the conversation's language. One report, not a running log:
the conversation already holds the details, the report is the summary.

Start from the draft, so no row is left out and its facts are read off
GitHub rather than remembered:

```bash
scripts/report_draft.sh --package <pkg> --version <ver> [--target <pkg>-<ver>-<rel>] [--reused <run id>] [--publish-run <run id>]
```

It fills in the PR and Run lines, Target, `cygport check`, Merge (ready
only when the newest run succeeded on the branch's current head, the PR
isn't a draft, check passed or is empty, and `success_checks.sh` leaves
nothing to look at), License, Dependencies, and one Attempts item per
run attempt with its failed step. Save it in the scratchpad and replace
every `<<...>>` there with what the session knows, or drop the section
it stands for. Correct a fact only when you know better (say why in the
report). Then give the report to the user in the conversation's
language, headings included.

```markdown
## <Done|Stopped>: <pkg>-<ver>

**PR**: <url>
**Run**: <url> (<N> attempts | <publish run URL> for deploy)

| Item | Result |
|---|---|
| Target | <mode and what it means: 1.9 → 1.10 version update / release rebuild / gcc rebuild / deploy> |
| Branch | <created new / existed, what was pushed> |
| `cygport check` | <passed / passed (smoke test: when check_summary.sh says `check-tests: smoke test`) / FAILED / empty / not reached> |
| Merge | <Ready to merge: green run on the branch's current head, PR not draft, check passed/empty-with-reason, no Audit WARNING left unexplained / Not yet: what blocks it> |
| Build | <built now / reused run <id> (green, built the current head; not rebuilt)> |
| License | <the `LICENSE` value, and whether it was already there / filled in by you (with the source of the decision) / n/a: reason> |
| Dependencies | <added to `BUILD_REQUIRES` (each with the feature it enables) / none added; ones left out go under "Left as is"> |

### Attempts and fixes

<Hierarchical list per attempt (top-level numbered item for the attempt and
run/step, nested bullets for each distinct issue and its fix) — e.g.:
1. Run `<id>` (`<failing step or check>`):
   - `<short error or warning>`
     - **Fix**: `<what was changed>` (`<commit message>`)
When the first run passed:
1. Run `<id>`: passed on the first attempt.
   - `<one line on why, e.g. preflight had cleared the risk>`>

### Preflight and patches

<What the preflight found and fixed on the branch, what was clean; patches
dropped/rebased and distro patches taken/skipped, each with the why.>
<Omit the section when everything was clean and there were no patches.>

### Left as is

<Every WARNING left without a fix and every dependency left out of
`BUILD_REQUIRES`, one line each with the reason; likewise skipped tests
left failing, with the cause. Omit when empty.>

### Diagnosis and next step

<Stopped only: the current best diagnosis, what to try next, and the
decision needed from the user. Always include it on stop; omit on success.>
```

- Every row of the table is required. When one doesn't apply, write
  `n/a` and the reason (e.g. `deploy` doesn't touch the recipe:
  `License: n/a: deploy`); never drop a row. Only sections may be
  dropped, and a lean report on a stop still keeps the whole table.
- Drop a whole section rather than leaving an empty heading.

### Merging

When the user asks to merge the ready PR (e.g. "マージして", "merge PR", "マージお願いします"):
run `scripts/merge_pr.sh <PR or branch>` (rebase merge on GitHub,
remote branch deleted, `$PORTS_DIR`'s master fast-forwarded, local branch
deleted when all its commits were pushed or its files match master), and
report the result. Actions deploys a merged package to dist by itself:
don't offer or mention a manual `deploy` run.

**After merging a rename** (a `--replaces OLD` PR, or any that moves a
recipe to a new ports directory): publishing replaces only the release
directory of the package's own name, so `OLD` stays on dist. Once the
new name is listed on dist.yacp.dev, propose unpublishing `OLD` and, on
the user's OK, run
`gh workflow run unpublish.yml -R yacp-dev/dist -f package=OLD` and wait
for it with `wait_run.sh`. It refuses while another package depends on
`OLD`. Subpackages renamed within the same source package need nothing.
