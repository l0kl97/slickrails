# Review rule: tightened access needs a way for existing users

**Status:** active · **As of:** 2026-12-03 · **Built by:** Atlas with Claude Code (SLI-308)

## The ask (plain language)
"A change that restricts access can lock existing users out after the deploy, although code and tests are green.
Example: downloads now need role X, but no existing user has X; after the deploy nobody can download anything. The
mistake is not in the code but in what is missing: a migration, a seed or a role assignment. The AI review should
recognise changes that tighten access and ask how existing users keep or get it. Without an answer, it is a finding.
For every stack."

## Decisions
- **In the reviewer prompt, not in `rules.md`.** The rule must run in every repo: `ai-review.sh` (local, claude and
  codex, also behind the gate) and `claude-review.yml` (CI) carry it. `rules.md` is the team's own file; `init` does not
  rewrite it, so a rule there would only reach new installs.
- **What counts as tightening:** a new or stricter check through role, policy, gate, middleware, guard, row-level
  security or permission config that takes away access existing users had. Written without framework names, so it
  holds for any stack.
- **What counts as an answer:** a migration, seed, role assignment or feature flag, or a sentence that the exclusion
  is intended, in the diff, the PR description (CI), the commit messages (locally) or the feature dossier.
- **The local review now gets the commit messages of the push.** Locally there is no PR description; the commit body
  is where the author says why (rule: commit bodies tell why + what). Capped at 20 000 bytes.
- **No finding** for a new feature nobody could use before, or for a pure loosening.
- Rejected: a deterministic grep for `has_role`/`can(`/`policy` in the diff. Every stack spells it differently, and
  telling "new feature" from "tightened" needs the before and after, which the reviewer has.

## Where it lives
- `templates/ai-review.sh`: the sentence in `PROMPT`, the commit messages in `INPUT`
- `templates/workflows/claude-review.yml`: the same rule as a review focus point
- `tests/run.sh`, section "AI review rule: tightened access": the rule and the messages reach the reviewer
- `tests/benchmark/ai-cases/perm-tighten-no-migration` (fault) and `clean-perm-*` (with migration, intended, new
  feature, loosening); `before.txt` holds the code as it was

## How to test it
1. `sh tests/run.sh`: the three SLI-308 cases (offline, stub reviewer).
2. The verdict itself, with the real reviewer (costs tokens):
   `BENCH_AI=1 sh tests/benchmark/run.sh --layer L2 --reps 3`. Expected: `perm-tighten-no-migration` FAIL with a
   finding about existing users, the four `clean-perm-*` PASS.
   Last run 2026-12-03 on `b220189`, L2 with the real reviewer, 1 repetition: 5/5 faults caught, 0/6 false alarms,
   0 invalid.

## Limits & open items
- The verdict is the model's: the rule makes the question explicit, it cannot prove the answer is right.
- The commit messages (and in CI the PR description) come from the author under review: an agent can claim there that
  an exclusion is intended, and the reviewer accepts it. Accepted, because the diff is just as author-controlled; the
  human decides whether the stated intent is true (read the claim in the commit body).
- L2 was measured with 1 repetition only; a run with `--reps 3` is still open.

## History
- 2026-12-03: created (SLI-308).
- 2026-12-03: review of PR #48: the L2 result recorded; the limit "commit messages come from the author" written down.
