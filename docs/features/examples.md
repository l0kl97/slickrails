# Examples to try (examples/)

**Status:** active · **As of:** 2026-11-28 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
From a trial run of 1.6.0 with only the README as a guide: there is no example repository and no filled-in feature
dossier to look at. The issue: "Whoever wants to look at slickrails before pulling it into their own repo can try it
on a small example and sees what a good feature dossier looks like." Wanted: `examples/node-pnpm/` and
`examples/python/`, each a tiny project with a test, set up with the current kit (installed files visible), a filled-in
dossier, an `examples/README.md` that replays it in three steps (copy, `git init`, a secret commit and a red push), a
test in the kit so the examples do not fall behind silently, and nothing of it in the sparse checkout of
`bootstrap.sh`. The maintainer added: the installed files come from a script that runs `install.sh` in a throwaway
repository, so they can be rebuilt with one command after later merges; no `slickrails demo` command for now.

## Decisions
- **Generated, not hand-copied.** `scripts/build-examples.sh` copies each example's own files into a throwaway repo,
  runs `install.sh --review off` there and puts the result back. Everything the installer writes is removed before
  (`.slickrails/`, `.githooks/`, `.github/`, `.claude/`, `.codex/`, `CLAUDE.md`, `AGENTS.md`, the two files in
  `docs/features/`), and the block it appends to `.gitignore` is cut off, so a rebuild never mixes old and new.
- **The test rebuilds and compares** instead of checking hashes in the manifest: it also sees a template the
  installer started or stopped placing, and the files outside the manifest (`config.sh`, `STATUS.md`, the rules
  block). The date in `STATUS.md` is the build day and is compared as a placeholder. Two installs cost about two
  seconds. The manifest's first line must name the current `VERSION` as well.
- **`--review off`** for the build: otherwise `config.sh` would depend on whether the builder has the claude or codex
  CLI installed.
- **Two different small features** (a URL slug, a duration parser) instead of one in two languages: each dossier
  shows decisions with rejected alternatives and a bugfix in the history (symptom → cause → fix), the part readers
  should copy.
- **The README walk-through is a test too**, on a copy of the Python example: first commit, blocked secret
  (the fake key is assembled with `printf`, so neither the kit nor the walk-through contains one), blocked push with
  a red test, push after the fix. Skipped where pytest is missing; the Node example would need pnpm.
- Rejected for now: a `slickrails demo` command that sets up a throwaway repo and plays the flow (maintainer's call).

## Where it lives
- `examples/node-pnpm/`, `examples/python/`: the examples (own files: code, tests, `docs/features/<slug>.md`,
  `.gitignore` lines; the rest is generated)
- `examples/README.md`: what is in them, the three steps, the rebuild for maintainers
- `scripts/build-examples.sh`: the build (`[out-dir]`, default `examples/`)
- `bootstrap.sh`: `!/examples/` in the sparse-checkout file; `bin/slickrails` (`upgrade`) brings an older sparse file
  of a bootstrap install to the same list and applies it
- `tests/run.sh`: section "examples/" (rebuild and compare, tampered copies are caught, manifest version, dossiers
  filled in, README walk-through), section "build-examples.sh: when it stops" (failed `install.sh`, invalid target,
  no examples), the bootstrap test (no `examples/` in the clone) and section "upgrade (sparse)"

## How to test it
1. `sh tests/run.sh` (the examples section, plus "bootstrap: the clone leaves the examples (examples/) out" and the
   "upgrade (sparse)" section).
2. By hand: follow `examples/README.md` in a temporary folder.
3. After a template change: `sh tests/run.sh` is red on the examples until `sh scripts/build-examples.sh` ran.

## Limits & open items
- An install whose sparse file was edited by hand gets the bootstrap list back on the next `slickrails upgrade`.
- A file under `examples/` edited inside the kit stays on disk after the upgrade (git does not remove a modified file
  when it leaves the sparse checkout; it warns).
- The examples' own CI workflows never run (GitHub runs only the root `.github/`).
- Without pnpm the Node example's checks cannot run; the walk-through test uses the Python example only.

## History
- 2026-11-28: created (SLI-187).
- 2026-11-28: old installs and the build's failure paths (SLI-231, from the review of PR 22). Symptom: an install
  made by `bootstrap.sh` before SLI-187 has a sparse file without `!/examples/`; `slickrails upgrade` (`git pull
  --ff-only`) checked the examples out into the kit, about 4,000 lines. Cause: bootstrap writes the sparse file only
  at the first clone, upgrade never looked at it again. Fix: after the pull, `upgrade` writes today's list when the
  kit is a sparse checkout with a different file and applies it (`git read-tree -mu HEAD`); a full clone is left as
  it is. If applying fails (another git holds the index), the old file goes back and the upgrade fails, so the next
  run tries again. Repro test first: an install with the old sparse file, upstream adds `examples/`, upgrade → it was
  in the kit. `build-examples.sh`: a target that is a file or cannot be created ended with a bare `mkdir` error, now
  with a message naming it; tests for a failed `install.sh` (no example rewritten, not even the ones built before),
  an invalid target and no examples.
