# Working on dorgann

## Committing

- Commit and push straight to `main` once the change is checked locally
  (run the script, `bash -n`, read the diff). No feature branch or PR.
- This is for dorgann only: ask before pushing to another repository.
- A port in progress doesn't edit dorgann on its own (see
  `yacp-port-package`): propose the change first.

## GitHub identity

Agent sessions act as `yacp-dev[bot]`: `.claude/bot/session_env.sh` (a
SessionStart hook) puts its `gh` first on `PATH` and sets git's identity and
credentials. It needs `YACP_APP_KEY_REF` in the `env` of
`.claude/settings.local.json`. Other agents are started through
`.claude/bot/run.sh <agent>`, which sets up the same.

- If `gh` or git would act as anyone else, stop and say so.
- If no token can be had (1Password not approved, say), stop and ask. Don't
  fall back to the user's `gh` login or SSH key.

## No local paths

Don't write local checkout locations into `SKILL.md`, scripts or comments.

- The yacp-dev/ports clone is `PORTS_DIR`, set in the `env` of
  `.claude/settings.local.json` (not committed). Scripts get it from
  `.claude/skills/yacp-port-package/scripts/ports_dir.sh`; documents write
  `$ports`. If it is unset, ask where the clone is instead of guessing.
- A worktree's place comes from `worktree_root.sh` in the same directory.

## No provenance in rules and comments

`SKILL.md`, scripts, workflows and `doc/spec.md` don't cite which package's
build led to a rule.

- State the rule on its own, or with a generic example; no "before that, X
  failed" asides, and no real patch file names as examples.
- Fine: CLI usage examples (`--package foo`), a recipe in ports named as a
  model to copy, names needed to explain the point (a package whose upstream
  name differs).
- `doc/spec.md`'s history keeps the story, without the package names.
- Commit messages may name the package.
