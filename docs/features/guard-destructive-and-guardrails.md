# Bash guard: destructive commands and write-protected guardrails

**Status:** active · **As of:** 2027-01-02 · **Built by:** the maintainer with Claude Code

## The ask (plain language)
The maintainer looked at Code Guardian (Provimedia, a paid skill package for Claude Code/Codex) and asked whether buying it
would help improve slickrails. The answer was no: its public technical docs show the architecture, the detection
rules are not public and could not be copied anyway. Two ideas from those docs were taken over, built from scratch:
"hard blocks for deletion, deploy and migration" and "write protection for the gate scripts and the settings that
hold permissions". The maintainer: "setzt das bitte um … keinen Code Bloat … effizienz und sicherheit".

## Decisions
- **One script, not two.** `bash-guard.sh` looks at `tool_name`: Bash calls are checked for bypasses, writes to
  guardrail files and destructive commands; edit tools only for their `file_path`. A second hook script would mean a
  second install/merge/doctor path for the same idea.
- **Block, not ask.** Claude Code could answer `permissionDecision: "ask"`, Codex cannot be relied on to; exit 2 works
  for both. The human's way out: run the command themselves (`! <command>` in Claude Code, which is not hooked) or
  start the session with `SLICKRAILS_ALLOW_DESTRUCTIVE=1`. Guardrail writes use the existing `SLICKRAILS_ALLOW_BYPASS=1`
  (they are a bypass).
- **What counts as destructive** is limited to things that lose work or data with no easy undo: `git reset --hard`,
  `git clean -f`, `git push --force` (`--force-with-lease` stays allowed, except onto main/master), `git checkout/restore`
  of everything (`--staged` only unstages and passes), `rm -r` on `/ ~ $HOME . .. * .git`, framework database resets,
  `DROP`/`TRUNCATE` through a database client. `rm -rf node_modules`, `git branch -D` (reflog) and ordinary migrations
  pass: a guard that blocks daily work gets switched off.
- **Which files are guardrails:** `.slickrails/*.sh` (incl. `config.sh`, which decides what the checks run),
  `.githooks/`, git's own hook folder (`.git/hooks/`, wherever `--git-common-dir` puts it),
  `.claude/settings(.local).json`, `.codex/hooks.json`. Not `rules.md` and `review-learnings.md`: they
  are meant to be edited, by agents too. Not `.github/workflows/`: changing CI is normal work and is visible in review.
- **Quoted text:** bypass and destructive git checks ignore quoted text such as commit messages. Paths and SQL often
  sit in quotes, so the guardrail/rm/SQL checks use a second scan that keeps quotes and splits into simple commands.
- **Git write targets (SLI-344).** For any Git subcommand, the guard checks `--output` and its prefixes, plus `-o` on
  archive. It checks each destination as one path, including parent directories of guardrails. Pickaxe options consume
  their search arguments. With `-C`, `--git-dir` or `--work-tree`, the guard blocks the output option regardless of the
  destination. Checking prefixes conservatively can block an abbreviated command that Git itself would reject.
  Revision-backed path selections must be plain paths. The guard blocks root selections, globs, pathspec magic, and
  pathspec files or stdin. It checks literal directories for guardrail files in the source tree and, for restore, the
  index. A revision checkout or restore with `-C`, `--git-dir`, `--work-tree` or `--no-overlay` is blocked because the
  options can change where paths resolve or delete files absent from the source. Lookups use the hook's repository
  context. Shell state changes elsewhere in a command are outside that lookup.
  Plain branch checkouts and restores from the index, including `git checkout -- <hook>` and `git restore <hook>`,
  pass. For several index paths, use `git checkout -- <paths>` so the first path cannot be read as a revision.
  Format-patch's `-o` selects a directory for generated filenames.
- **The hooks-off override (SLI-343): one literal form is allowed, nothing else.** Review roles (slickfab) fetch and
  check out a foreign PR with the hooks switched off for that one command, so the PR's own hooks never run on the
  reviewer's machine. The guard lets exactly this line through, checked on the raw command string (not on what the scans
  leave of it): `git -c core.hooksPath=/dev/null <subcommand> <plain words>`, with the subcommand one of `fetch`,
  `clone`, `checkout`, `switch`, `worktree`, `status`, `log`, `diff`, `show`, `ls-remote`, `rev-parse`, `cat-file`,
  `merge-base`; plus one optional `-C <plain path>` right after the override for the read-only subcommands `status`, `log`,
  `diff`, `show`, `rev-parse`, `ls-files`, `cat-file`, `merge-base` only (no colon, no `..` segment, no second `-C`,
  no `--git-dir`/`--work-tree`; `ls-files` also joins the plain list); one space between words, the key spelled `core.hooksPath`, the value `/dev/null`, words made of
  `A-Za-z0-9._/@:+=,-` only. Several such forms joined by ` && ` pass if every part matches. No quotes, `$`, backslash,
  variables, `-C`, `--git-dir`, `--no-pager`, pipes, `;` or newlines. For `fetch`, `clone` and `ls-remote` no word that
  starts with `-u`, `--u`, `--r`, `--e`, `--t`, `-c` or `--c`: git takes any unambiguous prefix of a long option, and
  `--upload-pack`, `--receive-pack`, `--exec` run a program, `--template` brings config and hooks, `clone -c` stores
  config in the new repo. That also blocks `fetch --unshallow` (it starts with `--u`): accepted, reviewers need not.
  Why so literal: config, variables and options change what an allowed read command runs (`core.fsmonitor`,
  `filter.*.smudge`, `core.sshCommand`, `GIT_ALLOW_PROTOCOL=ext`, `--exec-path`, `GIT_CONFIG_GLOBAL`, `HOME`, `PATH`,
  pagers), git passes the override on to those programs, and the shell can spell a key in more ways than a pattern
  can follow; earlier versions tried to judge options and variables one by one and kept losing to new spellings.
  Everything else that carries the key is blocked, as before: on a copy of the raw command with backslash-newline
  joined and every backslash, quote and `$` deleted, the key (any case) next to `-c`, `--config`, `--config-env` or in
  a `GIT_CONFIG_*` assignment; and `$'..'` / `$".."` (hex or octal escapes cannot be read) on a line with such an
  option or variable. A commit message that merely mentions the key, or a multi-line `-m $'a\nb'`, passes.
- **Existing installs:** the installer widens an existing guard entry with matcher `Bash` to the template's matcher and
  writes only when such an entry exists (no reformatting of untouched files). Codex's template stays `Bash`.
- **Two passes for a Bash call.** The new command scan closes bypasses that 1.9.0 missed, but each review of it found
  another spot where it reads a heredoc differently from bash or zsh, and some of those let through commands 1.9.0
  blocked. So the scan and checks of 1.9.0 run as a pass of their own, unchanged (`v19_scan`, lines 189 to 542 of
  the 1.9.0 guard character for character, run in a subshell so its functions and variables touch nothing else).
  The guard blocks when either pass blocks. The ways out count in both passes alike. Goal of the new scan: close
  bypasses; it never opens one against 1.9.0, by construction.
- **Order: size limit, the 1.9.0 pass, its package check, then the new pass.** A hook that runs past its timeout
  (10 s in `templates/claude-settings.json`) does not block: the command runs. So nothing slow may come before what
  1.9.0 decides. Order: the edit-tool paths (as before), the size limit, the 1.9.0 pass, the package check started
  in the background, then the new scan and its checks, and the heredoc net last. The 1.9.0 pass blocks at once, with
  its own message (it is the message 1.9.0 showed for that command); the new pass's message comes only for what
  1.9.0 lets through. The size
  limit comes first because the 1.9.0 pass itself grows faster than the size on some shapes (100 KB of `a[1<<2]=5`
  on one line: about 14 s, on 1.9.0 too, so 1.9.0 let that through by timeout). The 1.9.0 pass hands its commands
  out on stdout; its block message keeps stderr.
- **The package check runs exactly as 1.9.0 calls it.** Once, right after the 1.9.0 pass, on that pass's commands
  in the order the shell runs them, with nothing merged or dropped: it follows `cd` from line to line (a private
  registry's `.npmrc` in a folder turns the check off there), and its budget of a few seconds goes to the same
  lookups as in 1.9.0. The new scan does not call it. A merged and deduplicated list of both passes' commands (round
  5) lost a repeated `cd` (`cd corp && cd sub && cd .. && cd .. && npm install x` read as an install in `corp/`) and
  could spend the budget on extra names; that is gone. The price: an install that only the new scan reads (after
  `cat <<EOF-1`) is not checked, as in 1.9.0. The package check gets the same input in the same order as in 1.9.0
  (compared on every package-check row of the suite); how it reads registry settings and when its lookups end have
  changed since (see `package-check.md`). If the 1.9.0 subshell ends with anything other than 0 or 2 (a crash),
  the guard goes on with the new pass: 1.9.0 lets a command through when it crashes too.
- **The package check runs beside the new pass.** Its lookups end 8 s after the guard started (run on its own, 7 s
  from its own start; `BUDGET` in `dep-check.sh`), the new scan and the net take up to about 2.3 s; one after the
  other they could pass the 10 s hook timeout on a slow machine,
  and then the blocks only the new pass finds would be lost. So the guard starts the package check in the background
  right after the 1.9.0 pass (same input, same order, its stdout, stderr and exit code go to a temporary folder, `$TMPDIR/slickrails-dep.*`) and
  runs the new scan and the net meanwhile: the run time is the longer of the two, not their sum. Decision on the
  order of verdicts: the package check's comes first, as when it ran before the new pass. Before the new pass or the
  net print a block message, and before the guard passes, it waits for the package check (`dep_finish`) and takes
  its verdict as before: notes go out with the guard's own (once), exit 2 blocks with its reason, exit 3 is the curl
  note, anything else (a crash) passes. So when both block, the package check's message comes, and the new pass's
  never; the new pass's message comes only when the package check lets the command through. The guard never leaves
  it behind: every way out either waited for it or ends it by its PID (`dep_stop`), and removes the folder; a HUP,
  INT or TERM from the host does the same. Without a temporary folder (`mktemp` fails) the package check runs before
  the new pass, as before (fail-safe, never a pass), and its lookups end 6 s after the guard started, so the new pass
  still has time before the hook timeout. Left open: a host that kills the guard with SIGKILL leaves the
  package check to end by itself within its budget, and its temporary folder behind.
- **Size limit: a command over 32768 bytes is blocked before any scan.** It is blocked (fail-closed) with the way
  out for text: write the content to a file with the edit tool and pass the file (a commit message, a PR body). The
  guard never reads what is inside a file it is handed, so a script written that way is outside its view, like any
  script (see Limits). The block message still names running the file too; changing it is a template change, left
  for a later release. No way out lifts the limit; the
  human runs such a command themselves (Claude Code: `! <command>`). Measured is the command; without jq and node,
  where nothing is parsed, the raw hook JSON (both passes read that then), so near the limit an unparsed call is
  blocked a little earlier. The limit is chosen by measurement (bash 3.2 and dash, one-true-awk, Apple M-series
  laptop): just under it, the slowest shapes measured take the whole guard 0.5 to 2.3 s (one line of `a[1<<2]=5`:
  2.3 s, `{` unclosed: 1.8 s, nested `$(`: 1.5 s, quotes, brackets, backticks, heredocs: under 1.2 s), unparsed at
  most 1.1 s, so a machine twice as slow stays under 5 s. Above the limit every shape is blocked in under 0.1 s.
  Commands above 32 KB are rare: 1 in about 74,000 Bash calls in a sample of agent sessions. Price against 1.9.0:
  that one is a new false block. Cost of the two passes: a 300-line prose heredoc (29 KB) takes 0.8 s (1.9.0: 0.2 s).
- **The scan reads in linear time.** Several parts of the reader grew with the square of the input: the output was
  one string grown a character at a time over the whole command (3000 lines of heredoc: 4 s per reading), each `(`
  or `{` looked for its closer to the end of the line (8 KB of nested `$(`: 44 s), and the open brackets and the
  current word were strings tested whole for every character. Now the output goes out per line (and in pieces within
  a long one), one walk per line finds every bracket's closer (a bracket the walk did not reach, inside what it took
  for a quote, still gets its own walk, so the answer is the same), the open brackets are an array with a count,
  and the word keeps its length and whether it is a name so far as it grows. What the scan reads is unchanged.

## Where it lives
- `templates/bash-guard.sh` (copied to `.slickrails/bash-guard.sh`) — the checks.
- `templates/claude-settings.json` — matcher `Bash|Edit|Write|MultiEdit|NotebookEdit`.
- `install.sh` `widen_guard_matcher` — upgrade of a Bash-only entry.
- `tests/run.sh` section "the guard, round 2" — every pattern with a pass control next to it.
- `tests/fixtures/guard-blocks-1.9.0.tsv` — the Bash calls 1.9.0's suite saw blocked (and 1.9.0 blocks from a fresh
  repo); a loop in `tests/run.sh` checks that each one is still blocked.
- `GUARD_MAX` in `templates/bash-guard.sh` — the size limit; the timed rows (`gt`) in "the guard, round 2".

## How to test it
1. `sh tests/run.sh` — the guard cases (`bash-guard: …`) and `installer: an old Bash-only guard is widened …`.
2. By hand: `printf '{"tool_name":"Bash","tool_input":{"command":"git reset --hard"}}' | sh .slickrails/bash-guard.sh; echo $?` → 2.

## Limits & open items
- Pattern-based: a destructive command inside a script, an alias or a variable is not seen; neither is a write through
  an interpreter's inline code. CI and branch protection stay the boundary.
- A path is folded before the guardrail match (`/./` and `//` become `/`), so `.git//hooks` and `.git/./hooks` are
  the folder. Not seen: a path reached through a symlink, a change of folder, a variable, a glob or a command
  substitution — the same pattern-based limit as for `.githooks`.
- Codex's `apply_patch` edits are not hooked; the widened Claude matcher is tested against JSON fixtures, not yet in a
  real Claude Code session.
- git's hook folder outside `./.git/hooks` (worktree, separate git dir) is matched in the spelling git gives for it
  (and its symlink-free form; on Windows also the drive-letter form `cygpath -m` gives, D:/a/x/.git next to /d/a/x/.git);
  a drive letter in another case is not seen; the same folder reached through another symlink or a
  path relative to it is not seen. Copying a file out of a guardrail folder is blocked like any `cp` that names one.
- Known limit (same before SLI-343): a wrapper that takes the git command as a string is not looked into. Other config that runs a program (`core.sshCommand`, `core.fsmonitor`, aliases) is not judged.
- Known limit: a program already set in the repo's or user's git config (`core.pager`, `core.fsmonitor` and the like) still runs under the bare form and inherits the switch-off, whether it was written by an earlier `git config` call or by editing `.git/config` directly; the guard cannot see either.
- Known limit: a key built from a shell variable is not seen; a pattern guard cannot evaluate the shell.
- Known false block (fails safe): `$'..'` or `$".."` quoting on a line with any `-c` or `--config` word or a
  `GIT_CONFIG_` variable is blocked, also another program's (`python3 -c $'print(1)'`): the command name itself could
  be a command name written with escapes, which a pattern guard cannot read. `python3 -c "..."` is not affected.
- Known false block (fails safe): a commit message that contains the literal option form, `git commit -m 'explain -c core.hooksPath=/dev/null'`,
  is blocked, because the quoted-key check reads the quote-keeping scan. Rephrase the message.
- Known false blocks (fail safe): `git checkout .githooks/pre-commit .githooks/pre-push` is an index restore, but the
  guard reads the first path as a revision. Use `git checkout -- <paths>` to identify the index source. The guard also
  blocks `git checkout HEAD -- 'tests/*.sh'` because revision globs are rejected regardless of what they match.
- Without jq and node the raw JSON is matched: edit-tool paths are still caught, quoted-text handling is coarser.
- The command scan reads words the way the shell does (backslash keeps the next character, quote removal, the whole
  heredoc delimiter word, `>|`/`>&` as redirects, the bare command name behind a path or quotes), but it stays a
  heuristic word parser, not a shell. Where it cannot tell, it keeps lines visible rather than hiding them: an unread
  heredoc delimiter (open quote) opens no heredoc, `<<` inside `$(( ))`, `(( ))`, `$[ ]` and `${ }` opens none
  (dash would read `$[1<<3]` as a heredoc; bash and zsh do not, and treating it as text only shows more).
- `<<` opens a heredoc only where the shell reads one, because a wrong guess either way can hide a command: a
  heredoc the shell does not read hides the lines after it, and a real heredoc read as commands lets an apostrophe in
  its body (`don't`) open a quote that runs over the commands after it. So `[` is not treated as a bracket pair in
  general (`echo [` before a real heredoc stays a heredoc), only the index of an assignment word at the command
  position (`a[i<<j]=5`, read up to its `]` across lines, as bash does) and the list of an array assignment
  (`a=(x<<y)`). A heredoc inside `$( )`, `<( )` or `>( )` that closes on the same line takes no body from the next
  lines in either shell. The command position holds where the shell puts a command: after `;`, `&`, `|`, `|&`, `(`
  and a new line, after `if then else elif do while until ! {`, after `time` and its options `-p` and `--`, after
  `coproc`, after the name that follows `function` or `coproc`, and at the start of a backtick (bash and zsh run it
  as a command of its own; when the backtick closes, the outer word goes on).
- Safety net for heredocs: the lines the scan takes as heredoc bodies still go through the critical checks, read as
  commands: `--no-verify` and `git commit -n`, `SLICKRAILS_SKIP=` in front of a command or exported, a
  `core.hooksPath` override or `git config core.hooksPath`, a forced push onto main or master, and rm, mv, cp, tee,
  sed -i, a redirect and the like onto a guardrail path or `.git/config`. They also go through the destructive
  checks: git reset --hard, git clean -f, a forced push onto any branch, discarding every change, rm -r on a root,
  home or repository folder, DROP/TRUNCATE through a database client, and a database reset behind a known runner
  (`npx`, `pnpm`, `php`, `rails`, `python`, `manage.py`, `prisma`, `dropdb` and the like). A delimiter read wrong then
  hides none of them, whatever the next misread is. A command counts with its name first (after assignments and
  wrappers), git as the command name; a body line is split at `;`, `&`, `|`, `(` and `)` outside quotes like a
  command line. So prose that mentions one (`Why: git push --force onto main was wrong`, `The old script ran prisma
  migrate reset`) passes. Deliberate false blocks: a body that holds the command itself as a line (a note with
  `git push --no-verify` or `git reset --hard` on its own line, `rm -rf ~` in a script written with `cat <<EOF`) is
  blocked; the block message says the way out, write the text to a file first and pass the file
  (`git commit -F <file>`). The net also checks text that only looks like a command: the split at `(` makes the
  quoted string of a call its own command, so `print("rm -rf .githooks")` or `os.system("git commit --no-verify")`
  in a python or node heredoc is blocked too (fail safe; `os.system` really runs it). That holds for the bypasses
  and guardrail writes; the destructive checks read a body without its quoted text, as they read a command line, so
  a destructive command inside a quoted string of code in a body is not caught. Nested bodies are read up to
  four levels deep. Both kinds are always checked, each with its own way out: `SLICKRAILS_ALLOW_BYPASS=1` lets only
  the bypasses and guardrail writes through, `SLICKRAILS_ALLOW_DESTRUCTIVE=1` only the destructive commands, so a
  body with `--no-verify` and then `git reset --hard` stays blocked under the first, and the other way round.
- Known limits where bash and zsh read the same line differently, decided for zsh (Claude Code runs the user's
  shell, zsh on macOS): where braces, parentheses or an index inside a word, some bash 4+ grammar or a test
  expression decide whether `<<` opens a heredoc, the scan follows zsh, so under bash a line can be read differently
  from how it runs. Such a misread hides lines only where the 1.9.0 pass hides them too (see "Two passes"). The
  escapes of `$'..'` are followed to find where the quote ends, not decoded.
- Known false blocks (fail safe): a quoted plain word is read without its quotes, as the shell runs it, so
  `git log --grep="--no-verify"` or `git commit -m "--no-verify"` is blocked like the option itself, and
  `git checkout main -- "."` is blocked as discarding everything (it does). A quoted text with a space in it (a normal
  commit message) stays out. Search with `grep -rn -- --no-verify` instead.
- Every false block of 1.9.0 stays (its pass runs unchanged): a heredoc body it reads as commands, a line after a
  delimiter it does not take (`<<2`), and the like. What the new scan reads more lightly only lets a command
  through when the 1.9.0 pass finds nothing in it either.
- New false blocks against the previous parser, all on purpose (in doubt, block):
  - `git log --grep='--no-verify'`: the quoted plain word is read like the option. Telling a `--grep` value from a
    real `--no-verify` would need git's option parser per subcommand; one blocked search is cheaper than a miss.
  - an argument that only holds `SLICKRAILS_SKIP=1` as text (`printf '%s\n' 'SLICKRAILS_SKIP=1'`): the quoted word is
    kept, and the check does not ask whether it is an assignment. `env 'SLICKRAILS_SKIP=1' git push` is the same
    word and does skip the hooks, so the check stays as broad as the word.
  - a file name with an apostrophe in it, such as `> ".git'hooks"`: guardrail paths are also matched with every
    quote taken out, so that `.git''hooks` and `.git"hooks"` are caught; a real apostrophe in the name goes with them.
  - a heredoc delimiter split by a line continuation (`cat <<E\` + newline + `OF`): a delimiter that ends in `\` is
    left unread, so the body is checked as commands. Following continuations inside the delimiter word would add
    another path through the reader for a spelling no one writes by accident.
- Not recognized yet, planned for a later change: a command behind a wrapper that takes options of its own or runs
  it later, a command handed as a string to another shell or an evaluating builtin, a command run by a tool that
  runs other commands, precommand modifiers of the shell, a command inside a function defined on the same line, and
  git aliases. Where a heredoc starts, those wrappers and function definitions are already read (see the command
  position above).
- Known limits: commands inside a command substitution within double quotes are read as quoted text, and escape
  sequences inside a command name are not decoded.
- Open, found in a review before 1.10.0 and the same in 1.9.1 (not fixed in 1.10.0): some spellings of a
  destructive database statement, of switching the hooks off through git's config and of a forced push onto the
  main branch are not caught yet.
- Open, found in the release review of 1.10.0 and the same in 1.9.1: after a line that the new scan reads
  differently from bash or zsh (a few rare constructs), only the checks of 1.9.0 apply to the rest of the command,
  so some spellings that the new scan catches elsewhere are not caught there.
- The guard is a help, not a sandbox: it catches the usual mistakes of an agent at work, not someone who sets out to
  get around it. CI and branch protection are the boundary.

## History
- 2026-10-29: created
- 2026-10-29: symptom (found by the real claude review of the PR stack): `git push origin feat` with `rm -f tmp.txt` on the next line was blocked as a forced push, `git checkout feat` + `ls .` as discarding every change → cause: the scanner joined all lines into one, so `[^|;&]*` ran from one command into the next → fix: one output line per command line (a trailing `\` or an open quote continues); tests for both, and that `--no-verify`/`--force` after a line continuation are still blocked.
- 2026-10-29: symptom (full real claude review of the stack): `psql -c "BEGIN; DROP TABLE users"` passed → cause: commands were split on `;` inside quotes too, so the DROP landed in a piece without psql → fix: the scanner ends a simple command only at a separator outside quotes.
- 2026-10-29: symptom (full real claude review): `rm -rf .slickrails`, `mv .slickrails /tmp/x`, `rm -rf .claude` passed → cause: the write protection matched single files only → fix: the folders count as a whole (at the start of a word); adding a file elsewhere under `.claude/` still passes.
- 2026-10-29: symptom (full real claude review): a commit message with `> .slickrails/config.sh` inside quotes was blocked, and a real redirect onto a quoted path with a space was missed → cause: the redirect check ran on the scan that keeps quoted text, and a target ended at the first space → fix: a redir scan prints only targets of > outside quotes, quoted targets whole.
- 2026-10-29: symptom (full real claude review): `git restore --staged --worktree .` passed, `git restore -S .` was blocked → cause: the unstage exemption looked for the word --staged only → fix: --staged/-S without --worktree/-W unstages, anything else on `.` discards.
- 2026-10-29: symptom (real claude review): `git restore --staged a; git restore .` and `rm -rf .slickrails/*` passed → cause: the unstage exemption looked at the whole line, and a glob matched neither the folder nor the file form → fix: discarding is judged per simple command; a glob in a guardrail folder counts as the folder unless it ends in a foreign extension.
- 2026-11-02: symptom (real claude review): `rm -rf "$HOME"/` and `rm -rf "$HOME"/*` passed → cause: the target pattern allowed quotes only around the whole target → fix: the rm command is matched with its quotes taken out.
- 2026-12-03: symptom (the maintainer reading the guard before the dogfood sync): an agent could put an executable file into `.git/hooks` (`cp x .git/hooks/pre-commit`, a redirect, a Write) and the guard let it through; from then on the switch-on in a fresh clone only gives a one-time note ("another tool's hooks") and never sets `core.hooksPath`, so the slickrails hooks stay off in that clone for good → cause: git's own hook folder was not among the guardrail files (GUARD_PATH/GUARD_WORD knew `.githooks`, not `.git/hooks`) → fix: writing into `.git/hooks/` counts as writing a guardrail, through the shell and the edit tools; where the folder is not `./.git/hooks` (a worktree, a separate git dir) its absolute path from `git rev-parse --git-common-dir` counts too (not `--git-path hooks`, which follows `core.hooksPath`). Reading, listing and copying out of it still pass; a folder that only starts like it (`hooks-old`) is not it.
- 2026-12-03: symptom (follow-up of the entry above): with another tool's hooks in `.git/hooks` the guard's note told the agent to call `.githooks/<hook>` from them, a write the guard now blocks → cause: the note was written when the agent could still edit `.git/hooks` → fix: the note says the guard does not allow it and asks the agent to have the human add `sh .githooks/<hook> "$@"` to each hook there.
- 2026-12-03: symptom (review of PR #47, finding 4): `cp x .git//hooks/pre-commit` and `cp x .git/./hooks/pre-commit`
  passed, while `./.githooks//pre-commit` was blocked → cause: `.git/hooks` is two path segments and the match took
  them as written → fix: commands, redirect targets and edit-tool paths are folded (`/./`, `//` → `/`) before the
  guardrail match; reading `.git//hooks/…` still passes. The symlink route stays a known limit.
- 2026-12-03: symptom (windows CI of PR #47, run 47061034024): writing into the hook folder of a separate git dir passed
  on Windows only (three tests red, every `.git/hooks` form in the repo green) → cause: git.exe prints the folder as
  `D:/a/x/gh-sep.d`, the guard took its absolute path from the MSYS shell's `pwd` (`/d/a/x/gh-sep.d`), so a command or
  edit-tool path in git's spelling never matched → fix: where `cygpath` exists, the `cygpath -m` form of each spelling
  counts too; elsewhere nothing changes. A stand-in `cygpath` in tests/run.sh makes the case red on macOS/Linux.
- 2026-12-03 (SLI-334, comment): symptom: a separate git dir's hook folder written with a lower-case drive letter
  (`d:/a/x/.git/hooks`) was not recognised on Windows → cause: the pattern held the drive letter as `cygpath -m`
  prints it (upper case), and Windows paths ignore case → fix: the drive letter of each spelling matches in either
  case (`[Dd]:`); tests with the stand-in `cygpath`, command and edit tool.
- 2026-12-04 (SLI-343): symptom: reviewers in a slickrails repo could not run `git -c core.hooksPath=/dev/null fetch`
  or `checkout` (blocked), so they could not look at a foreign PR without running its hooks; and the same bypass through
  `GIT_CONFIG_COUNT/KEY_0/VALUE_0` or `GIT_CONFIG_PARAMETERS`, or with the key in lower case (`core.hookspath`), was not
  blocked at all -> cause: one rule blocked the text `core.hooksPath=` for every subcommand, matched case-sensitively, and
  the environment forms were never looked at -> fix: the override is judged per git command against the read-only list
  above; the environment forms and any key case are covered. Tests for each subcommand, the options before it, mixed
  lines and the environment forms.
- 2026-12-04 (SLI-343, review): symptom: `git clone -c core.hooksPath=/dev/null u z && cd z && git commit -m x`,
  `git -c core.hooksPath=/dev/null fetch --upload-pack='git commit -m x' .` and `git -c "core.hooksPath=/dev/null" commit -m x`
  all passed -> cause: clone is on the read-only list but stores its own `-c` in the new repo; an option that runs a program
  inherits the override; the key check read quote-stripped text -> fix: an override after `clone` and the program-running
  options are blocked, the `-c`/`--config` forms are also recognised with a quoted key. Tests for each, plus a commit
  message that mentions the setting (still passes).
- 2026-12-04 (SLI-341): symptom — a Windows hook path such as `D:/A/.GIT/HOOKS` passed the guard.
  Cause — only the drive letter matched either case. Fix — match ASCII letters in either case throughout
  the drive-qualified hook folder. Tests use the stand-in `cygpath` for a copy, a redirect and a Write.
- 2026-12-04 (SLI-343, re-review): symptom: `git -c"core.hooksPath=/dev/null" commit -m x` (quote glued to `-c`) passed -> cause:
  the quoted-key check wanted whitespace after `-c` -> fix: whitespace after `-c` / `--config` is optional. Tests, double- and single-quoted.
- 2026-12-04 (SLI-343, maintainer): symptom: `git -c core.hooksPath=/dev/null -c core.fsmonitor='git commit -qm x' status`
  (also `filter.x.smudge` on checkout, `core.sshCommand` on fetch, `GIT_SSH_COMMAND`, `GIT_PAGER`, a second key in
  `GIT_CONFIG_PARAMETERS`) committed without hooks -> cause: allowed read commands start programs through other config and
  variables, and those inherit the override -> fix: with the override only the bare form passes (rule above); the old
  `-c a=b -c core.hooksPath=...` allow case now blocks.
- 2026-12-04 (SLI-343, adversarial review): symptom: `GIT_ALLOW_PROTOCOL=ext git -c ... ls-remote "ext::sh -c ..."`,
  `git --exec-path=/tmp/ep -c ... ls-remote https://x/y` (also `GIT_EXEC_PATH`), `GIT_CONFIG_GLOBAL=g`, `HOME`, `PATH=/evil:$PATH`
  and `clone --template` ran a program under the override -> cause: the rule listed variables and skipped every
  unknown option, so anything not listed got through -> fix: allowlists instead: no variable on the line except the
  hooksPath forms, and only `-C`, `--git-dir`, `--work-tree`, `--no-pager`, `-P`, `-c core.hooksPath=` before the
  subcommand; `clone --template` is blocked.
- 2026-12-04 (SLI-343, review): symptom: `git -c core.hooks\Path=/dev/null commit -m x` (also `core.hooksPat\h`, `core.hooks"P"ath`,
  `'core.hooks'Path`, `core.hooksPath"="...`, and `GIT_CONFIG_KEY_0=core.hooks\Path`) committed without its hook -> cause: the
  detection gate read the raw text, but the shell joins those pieces into the key, so the line was neither judged nor
  blocked -> fix: the override check (gate, hooksPath-only rule for env keys and -c values, option allowlist) works on a
  copy of the line with every backslash and quote deleted; the -c anchoring keeps a commit message that only mentions the
  setting at exit 0.
- 2026-12-04 (SLI-343, maintainer decision): symptom: five review rounds each found another way to start a program or
  spell the key under the relaxed rule (`-c core.fsmonitor=...`, `GIT_ALLOW_PROTOCOL=ext`, `--exec-path`, `GIT_CONFIG_GLOBAL`,
  `clone -c`/`--template`/`--u=x`, split keys, `$'\x50'`, backslash-newline, `--config-env`) -> cause: the rule judged
  commands, options and variables one by one on scans that had already dropped or rewritten quoting -> fix: replaced by
  the one literal form above, matched on the raw command; every other carrier of the key is blocked on a normalized
  copy, plus `$'`/`$"` next to a config option or variable (fail closed). The per-command judging, the option and
  variable allowlists and the extra scan mode are gone. `fetch --unshallow` is blocked on purpose.
- 2026-12-04 (SLI-343, final review): symptom: `git -c core.hooksPath=/dev/null fetch evil::x` ran `git-remote-evil`
  from a directory on PATH, which inherited the switch-off and committed without the hook (proven); `clone -lu./x`
  and `clone -nc ...` hid `-u`/`-c` behind another short option; `git config core.hookspath /tmp/x` (lower case)
  passed the config rules, also before SLI-343 -> cause: `:` is a plain word character for refspecs, the option check
  looked only at the first letter, and the config rules compared the key case-sensitively -> fix: a bare form with
  `::` anywhere is not bare, a short-option bundle containing `u` or `c` is blocked for fetch, clone and ls-remote,
  and the config rules match the key in any case.
- 2026-12-04 (SLI-343, AI review on push): symptom: `git clone -nc CORE.hooksPath=/dev/null ./src z` and
  `git clone --conf CORE.hooksPath=... u z` passed (git writes the key lower-cased into the clone's .git/config) ->
  cause: the plain check compared `core.` case-sensitively, the normalized one knew only `-c`/`--config` as whole
  words -> fix: the plain check ignores case, and the normalized one also takes a bundle ending in `c` and any
  abbreviation of `--config`.
- 2026-12-04 (SLI-344). Git could overwrite guardrail files through direct file output or by taking paths from an older
  revision. The guard checked shell redirects and a list of writing commands that excluded Git. It now extracts those
  Git targets from the quote-aware command scan and runs them through the existing guardrail path checks.
- 2026-12-04 (SLI-344 review). The initial Git check missed abbreviated options and pathspecs that could select
  guardrail files indirectly. It also mistook parts of quoted destinations and pickaxe arguments for write targets.
  The guard now checks whole output arguments and rejects indirect revision pathspecs before Git can expand them.
- 2026-12-04 (SLI-344 second review). Reflog output and context-relative Git writes passed because the output check
  listed subcommands and checked paths without accounting for Git's directory overrides. Revision checkout with
  `--no-overlay` could also delete guardrail files absent from the source. The guard now checks output options across
  Git subcommands and blocks output or revision restores with directory overrides, as well as `--no-overlay` with a
  revision.
- 2026-12-04 (SLI-346, AI review on push): symptom: `git -c core.hooksPath=/dev/null fetch evil://x` passed as the bare
  form; git hands an unknown scheme to `git-remote-evil` from PATH, which inherits the switch-off (the same hole the
  `::` rule closed), and `<host>:<path>` or `ssh://` start ssh from PATH -> cause: the rule listed one dangerous URL
  form instead of allowing the safe one -> fix: for fetch, clone and ls-remote a word with a colon before its first
  slash must start with `https://`. Refspecs like `pull/7/head:pr7` still pass; `main:local` is blocked (it looks like
  `<host>:<path>` to the guard).
- 2026-12-04 (SLI-344, maintainer sync): symptom: the guard's own `git ls-files`/`ls-tree` calls ran a `core.fsmonitor`
  set in the repo config on each judged command -> cause: the calls used the repo's config as is -> fix: they run with
  `-c core.fsmonitor=false --no-pager`, `GIT_NO_LAZY_FETCH=1` and `GIT_OPTIONAL_LOCKS=0`.
- 2026-12-04 (SLI-344, AI review on push): symptom: `git checkout HEAD~1 -- '\.githooks/pre-commit'` and
  `GIT_DIR=... GIT_WORK_TREE=.githooks git checkout HEAD -- pre-commit` still overwrote a hook -> cause: the backslash
  was not counted as a pathspec special (git matches `\.` as `.`), and the command scan drops leading variable
  assignments, so the environment form of `-C`/`--work-tree` went unseen -> fix: a backslash makes a revision pathspec
  indirect, and `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR` or `GIT_INDEX_FILE` on the line count as a relocation.
- 2026-12-06 (SLI-356): ask: the review and verify roles of slickfab run `-C <review-worktree> status|log|diff` against a foreign
  checkout; `diff` and `status` write the index and trigger post-index-change there, so they need the override, but the
  guard blocked `-C` after it -> decision: allow exactly one `-C <plain path>` directly after the override, only for
  read-only subcommands (not fetch, clone, ls-remote, checkout, switch, worktree), path without colon or `..` segment, and
  `ls-files` in both forms (maintainer: one rule for every read-only subcommand) -> fix: `hookspath_bare` checks the `-C` prefix and path, then the rest as the bare form.
- 2026-12-10 (external review of the guard): symptom: four spellings made the command scan read another command than
  the shell runs. `g\it push --force`, `git commit --no-\verify` and `r\m -rf .githooks` passed because a backslash
  outside quotes dropped the escaped character with it; `cat <<EOF-1 … EOF-1` hid every line after it because the
  delimiter was read only up to the `-` (`EOF`), so the body never ended; `printf … >| .githooks/pre-push` passed because
  the `|` of `>|` ended the redirect target; `/bin/rm`, `'rm'`, `/usr/bin/sed -i` and `/usr/bin/psql` passed the checks
  that start at the bare name. -> cause: the scan modelled only the common spellings of a word. -> fix: a backslash
  keeps the next character (an escaped `; & | ( ) < >` comes out as `_`, a plain character); quoted text that is one
  plain word stays in without its quotes, so `--no-'verify'`, `"--no-verify"` and `'git'` are seen; the heredoc
  delimiter is the whole shell word with quotes and backslashes removed (`EOF-1`, `E\OF`, `'EO'F`), and `<<` inside
  arithmetic or `${ }` opens no heredoc; `>|`, `>&`, `<&` and `&>` are redirects that end no command (so `2>&1 --force`
  is still a forced push); each simple command's name is the bare name behind a path or quotes, after assignments,
  wrappers (also `/usr/bin/env`) and `if`/`then`/`do`/`!`; guardrail paths are also matched with their quotes taken out
  (`.git''hooks`). Found along the way and closed with it: a `#` after an escaped blank started a comment and hid the
  rest of the line.
- 2026-12-10 (AI review on push of the parser fix): symptom: `cat <<$'EOF' … EOF` followed by `git push --force` passed
  -> cause: the new delimiter reader kept the `$` of `$'..'`/`$".."` as a plain character (`$EOF`), while bash ends the
  heredoc at `EOF`; the body never ended for the guard and hid every later line -> fix: a delimiter with `$'` or `$"`
  in it is left unread (no heredoc, the lines stay visible); the escapes of `$'..'` cannot be decoded reliably anyway.
- 2026-12-10 (AI review on the second push, plus the same family checked by hand): symptom: `cat <<$(x)`,
  `` cat <<`a b` `` and `cat <<${x:-a b}` (each closed by that exact line) hid every later command, and so did a
  heredoc line that goes on: `cat <<EOF \` followed by `; git push --force` -> cause: bash reads `$( )`, `${ }` and
  backticks in a delimiter as one unit, which the reader cut short, and the guard started the body on the next physical
  line although the shell starts it after the whole command line (the continuation case was older than this change)
  -> fix: a delimiter with a `$` or a backtick anywhere in it (also inside `".."`, where bash and zsh even disagree) is
  left unread, and the bodies start only after a line that neither ends in `\` nor leaves a quote open.
- 2026-12-10 (same family, checked by hand): symptom: `echo $[ a[1] << 3 ]` followed by a forced push passed -> cause:
  the `]` of the array index closed `$[` for the guard, so the shift counted as a heredoc -> fix: inside `$(( ))`,
  `$[ ]` and `${ }` a `[` or `{` opens a pair of its own; more open pairs only mean fewer heredocs, never more.
- 2026-12-10 (AI review on the third push): symptom: `X=\' rm -rf .githooks` passed -> cause: the quote-keeping scan
  wrote the escaped `'` as a plain quote, the command-name step read it as an opening quote that never closed, so the
  assignment stayed on the line and checks anchored at `^rm` missed it -> fix: an escaped `'` or `"` comes out as `_`,
  like the escaped separators: a plain character of the word that opens no quote.
- 2026-12-10 (review of the parser change): symptom: `a[1<<2]=5` followed by a forced push passed, new against the
  previous parser; `echo $'a\'b' && git push --force origin main #'` passed; `echo x >! .githooks/pre-push` and
  `=rm -rf .githooks` passed in zsh -> cause: the new delimiter reader takes any word, so `<<2]=5` inside an array
  index opened a heredoc that bash never reads; inside `$'..'` the escaped `'` closed the quote for the scan, so the
  real closing quote opened a new one over the rest of the line; zsh's `>!`, `>>!`, `&>!` (like `>|`) were not read
  as redirects, and zsh's `=rm` (the path of rm) was not taken as rm -> fix: the scan tracks whether a word stands
  at the command position, so the index of an assignment word and the list of an array assignment hold no heredoc;
  inside `$'..'` a backslash escapes the next character; `!` after `>` belongs to the redirect; a leading `=` is
  dropped from the command name. Checking the same family against both shells found more: a heredoc inside a
  one-line `$( )` or `<( )` hid the next lines (older than this change), and zsh reads no heredoc inside `( )` or
  `{ }` of an argument word. The simpler rule "every `[` opens a pair" was tried and dropped: `echo [` before a real
  heredoc with `don't` in its body then hid the command after it.
- 2026-12-10 (decision after the parser review): ask: a heredoc delimiter the scan reads wrong should hide nothing
  that matters, whatever the next misread is -> decision: the lines taken as heredoc bodies also go through the
  critical checks (hooks bypass, SLICKRAILS_SKIP, hooksPath, a forced push onto main, writes onto guardrail paths
  and `.git/config`), read as commands; the price is a rare false block for a body that holds such a command as a
  line, with a file as the way out. Four parser tests whose bodies held such a command now carry a forced push onto
  a feature branch instead, so they keep testing where a body ends. Found while testing it: zsh ends a `$( )` at
  the `)` of a case pattern and reads no heredoc in `[[ a<<y ]]`; both stay misreads, and the net covers them.
- 2026-12-11 (AI review on push): symptom: `echo $$'a\' && git push --force origin main #'` passed -> cause: the
  `$'..'` reading took any `'` after a `$` as ANSI-C quoting, but `$$` is the process ID, so bash reads a plain quote
  that closes at the second `'`; the scan kept the quote open and dropped the rest of the line -> fix: only an odd
  run of unescaped `$` in front of the quote opens `$'..'` (`$$$'..'` and `\$$'..'` do, `$$'..'` and `\$'..'` do
  not), in the quote reader and in the bracket search alike. `$".."` gets no special reading in the scan (only the
  heredoc delimiter reader, which leaves any `$` unread), so nothing changes there.
- 2026-12-11 (re-review of the parser change): symptom: `time -p a[1<<2]=5` (bash) and `` echo ` a[1<<2]=5 ` `` (bash
  and zsh) followed by git reset --hard, git clean -f, rm -rf ~, DROP TABLE or a forced push onto a feature branch
  passed, where main blocked them -> cause: the command position was lost after an option of `time` and at the
  start of a backtick, so the index read as an argument and `<<2]=5` opened a heredoc the shell never reads; the net
  left the destructive checks out, so the lines after it went unchecked. Checking the other places where a command
  starts found the same for `function f { a[1<<2]=5; }` and `coproc a[1<<2]=5` -> fix: `time -p`, `time --`, the
  start of a backtick, the word after `function` or `coproc` keep the command position (after a closed backtick the
  outer word goes on); and, decided to close the whole class, the net reads heredoc bodies with the destructive
  checks too, with git as the command name and a database reset only behind a known runner, so prose about them
  passes. Price: more false blocks for a body that holds such a command as a line (way out: a file). The parser
  tests whose body held a forced push onto a feature branch now hold prose that mentions it; the net was found to
  catch quoted commands in a script's function call as well, now described above.
- 2026-12-11 (AI review on push): symptom: with `SLICKRAILS_ALLOW_BYPASS=1`, a heredoc body with
  `git commit --no-verify` and then `git reset --hard` passed; with `SLICKRAILS_ALLOW_DESTRUCTIVE=1`, a forced push
  onto main and then `rm -rf .githooks` passed -> cause: the net stopped at its first hit and took that hit's way
  out for the whole body, so a command of the other kind after it was never checked -> fix: the net checks both
  kinds every time and each way out lets only its own kind through. The main checks already kept the kinds apart
  (the bypass block, the guardrail writes and the destructive checks run one after the other); tests pin that down.
- 2026-12-11 (third re-review of the parser change): symptom: `time -p a[1<<X ]=5`, `coproc a[1<<X ]=5`,
  `time -- -p a[1<<X ]=5` and `( a[1<<X ]=5 )` with `don't` in the following line, then `X`, then a forced push onto
  main, `--no-verify`, `rm -rf .githooks` or `git reset --hard`, passed in zsh (and bash 3.2), where 1.9.0 blocked
  them; so did `[[ x == y<<2 ]]` or `declare a=(x<<2` across lines followed by `nice git ...`, `timeout 9 git ...` or
  a backtick -> cause: the new scan read an index where zsh reads a heredoc (the apostrophe in the body then opened
  a quote over the commands after it), or a heredoc where zsh reads none (the net reads git only as the command
  name, 1.9.0's checks anywhere on the line). Each round had found another such spot -> fix: instead of another
  rule for one more spelling, the scan and checks of 1.9.0 run unchanged as a second pass, and the guard blocks
  when either blocks, so no command 1.9.0 blocked can pass. Tests: every Bash call 1.9.0's suite saw blocked
  (512, in a fixture) and the rows of both findings. The heredoc net stays.
- 2026-12-11 (fourth re-review of the parser change): symptom: a prose heredoc of 3000 lines kept the guard busy
  for 11 to 14 s, past the hook timeout of 10 s, so a row only 1.9.0 reads right after it (`time -p a[1<<X ]=5`,
  `don't`, `X`, a forced push onto main), or an install of a package published today, ran where 1.9.0 blocked it
  -> cause: the 1.9.0 pass and the package check ran after the heredoc net, and the net's reading grew with the
  square of the body (the reader built its output as one string, a character at a time); more such spots were found
  while measuring (8 KB of nested `$(` on one line: 44 s) -> fix: the 1.9.0 pass runs first and blocks at once, the
  package check runs before the net, the reader is linear (see "The scan reads in linear time"), and the new scan
  and the net read at most 32768 bytes (a larger command is blocked, with the way out). Tests: timed rows for the
  3000-line heredoc with both commands after it (blocked within 10 s), the heredoc alone (blocked as too large
  within 5 s), a 300-line heredoc (passes), the limit at 32768 and 32769 bytes, with both ways out set, nested `$(`
  and `a[` on one line, and the package check after a heredoc.
- 2026-12-11 (lead check of the fifth round): symptom: after `time -p a[1<<X ]=5`, `don't`, `X` (or `coproc`), an
  install of a package published today passed, where 1.9.0 checked and blocked it -> cause: the package check read
  only the new scan's commands, and the new scan's misread hid the install line -> fix: the 1.9.0 pass hands its
  commands out of its subshell on stdout, and the package check reads both lists, each line once. Tests: both rows
  with the curl stub.
- 2026-12-11 (fifth re-review and second look): symptom: 100 KB of `a[1<<2]=5` followed by a deletion of
  `.githooks` kept the guard busy for about 14 s, past the hook timeout, before the size limit could block it; and
  `cd corp && cd sub && cd .. && cd .. && npm install <young package>` passed where 1.9.0 blocked it -> cause: the
  size limit came after the 1.9.0 pass, whose reading grows faster than the size on that shape (as in 1.9.0); and
  the package check read both passes' commands merged and deduplicated, which dropped the second `cd ..` and put the
  install into `corp/`, whose `.npmrc` names a private registry -> fix: the size limit comes first, then the 1.9.0
  pass and the package check on its commands, unchanged and in order, as 1.9.0 calls it; the new scan no longer
  calls the package check. Tests: the 100 KB row (blocked as too large within 5 s), the `cd` row with the curl stub;
  the two rows of the previous entry still block, through 1.9.0's reading.
- 2026-12-11 (AI review on push, confirmed by the lead): symptom: an install, then a heredoc only the new scan reads
  right (`cat <<EOF-1`), then a forced push or the deletion of a guardrail file: the package check (up to 7 s) ran
  before the new scan and the net (up to about 2.3 s), so on a slow machine the sum passed the 10 s hook timeout,
  and a hook that times out does not block (no regression against 1.9.0, but the new blocks were lost) -> cause: the
  package check ran in series before the new pass -> fix: it runs in the background beside the new pass, and the
  guard waits for its verdict before any message of the new pass and before a pass (see "The package check runs
  beside the new pass"). Tests: a copy of the guard next to a package check stub: a 6 s stub and a new scan slowed by
  3 s block in under 9 s; a stub block still blocks with its message and comes first when the new scan blocks too;
  notes come out once; a crash passes; exit 3 gives the curl note; no process of the stub (nor its sleep) is left
  after a block; no temporary file is left (in a TMPDIR of the test's own); without mktemp the stub runs first and still blocks. The notes, block
  reasons and registry requests of all 160 package-check rows of the suite are byte for byte those of main.
- 2027-01-01 (false blocks reported from a project): symptom: read-only pipelines with a `$` that ends a quoted
  pattern next to a `-c` (`cut -c`, `grep -c`) were blocked as a core.hooksPath override, and revision checkouts with
  `-C` were blocked even where the same command without `-C` passes. Two fixes were built and dropped. The `-C` fix
  was taken out before the merge: two review rounds found words the shell or git reads differently than the guard.
  The `$` fix (count only a `$` the shell reads before a quote) was merged and then taken back before any release:
  a command that an inner shell reads a second time (a shell started with a command string, or `eval`) turns a `$`
  the outer shell only passes on into a real `$'..'`, so the fix let such commands through where 1.9.0 blocked them.
  The guard is byte for byte that of 1.9.0 again. Both false blocks stay known limits; a fix for them has to work
  without rebuilding the shell's reading of the words. Tests: the inner-shell forms block, the reported pipelines and
  the `-C` checkouts block as known limits, and a real `$'..'` without jq and node blocks.
- 2027-01-02 (docs, before 1.10.0): the Limits named ready-made spellings that get past the checks, and the size
  limit's way out read as advice to put executable content into a file -> the limits are named as classes, the way
  out is for text passed as a file (a script's content is outside the guard's view either way), the gaps found in a
  review before 1.10.0 are listed as open, and the dossier says the guard is a help, not a sandbox.
