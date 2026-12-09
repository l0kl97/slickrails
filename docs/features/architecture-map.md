# Architecture map (ARCHITECTURE.md template)

**Status:** active · **As of:** 2026-12-09 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
Agents work best in repos with a few deep modules (about 7-8): a small interface, tests at the interface, boundaries
checked by a tool. slickrails gets an `ARCHITECTURE.md` template now; an optional boundary check (`CHECK_ARCH`) follows
in a later ticket, so leave a natural place for it but do not build it. Nothing is enforced: for repos without a module
map everything is a recommendation.

## Decisions
- Recommendation, not default: `init` never creates the file unasked, it names it in one line. A map written by a
  template nobody filled in is noise for agents.
- `--with-architecture` copies the template to the repo root and never overwrites (an existing map is the team's, so no
  `.slickrails-new` and no manifest entry either).
- One new line in the rules block (read the map before cross-module changes). The block goes to CLAUDE.md and AGENTS.md
  from the same template, so Claude and Codex both get it. Existing blocks are not rewritten (init leaves a present block).
- `status` / `doctor` print "Module map: present / missing" as information (`info` line in doctor), never PROBLEM/WARN,
  so the exit code does not change.
- Boundary check later (`CHECK_ARCH`, separate ticket): it will read the "May depend on" column; the template does not mention it yet.
- Sources: deep modules (Ousterhout) and the deletion test / tests at the interface (Pocock's `codebase-design`, MIT)
  are ideas we took, in our own words; credit and license notice in `docs/research/architecture-sources.md`.
- Two rules beyond the ticket's two: the deletion test (it is what makes a module deep, one line) and "a new
  dependency updates the table in the same PR" (otherwise the map goes stale, and the later boundary check reads it).

## Where it lives
- `templates/architecture.md`, `templates/de/architecture.md` — the template (about 25 lines).
- `install.sh` — flag, copy/keep/recommend block after the rules block; doctor line.
- `scripts/status.sh` — the "Module map" row. `bin/slickrails` — usage text.
- `templates/claude-md-section.md` (+ `de/`) — the one rule line.
- `tests/run.sh` — section "architecture:".

## How to test it
1. `sh install.sh <empty repo>`: no ARCHITECTURE.md, one "Recommended" line. Add `--with-architecture` (and `--lang de`): file appears.
2. Put your own ARCHITECTURE.md there and rerun with the flag: untouched, init says so.
3. `slickrails status` / `doctor`: "Module map" present or missing, exit code the same.
4. Suite: `SLICKRAILS_TESTS_SHARD=k/3 sh tests/run.sh` in a throwaway clone.

## Limits & open items
- Existing projects keep their old rules block; they get the line only after deleting the block and re-running init.
- No enforcement of the map yet (`CHECK_ARCH`, later ticket).

## History
- 2026-12-09: created
