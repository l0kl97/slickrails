#!/bin/sh
# slickrails: PreToolUse hook for Claude Code and Codex — stops an agent from bypassing the guardrails or destroying
# work. A written rule ("never --no-verify") is an instruction; this makes the obvious cases fail on the spot.
# It is a hint, not a boundary: an agent can still get around it (a script that contains the command, a shell
# variable holding it, a path spelled differently). The server-side checks (CI, branch protection) are what hold.
#
# Blocks (exit 2), for a Bash call:
#   bypass       `git ... --no-verify` (also abbreviated: git accepts unique prefixes), `git commit -n`, a
#                `SLICKRAILS_SKIP=` assignment, switching git hooks off through core.hooksPath
#   guardrails   writing to the files that hold them (rm/mv/cp/tee/sed -i/..., git output or revision paths, or a `>` onto
#                .slickrails/*.sh, .githooks/, .git/hooks/, .claude/settings(.local).json, .codex/hooks.json)
#   destructive  git reset --hard, git clean -f, git push --force (any forced push onto main/master), git checkout/
#                restore of everything, rm -r on / ~ $HOME . .. * .git, database resets and DROP/TRUNCATE
# and for an edit tool (Edit, Write, MultiEdit, NotebookEdit): a file_path that is one of the guardrail files.
# With jq (or node) the hook JSON is parsed and quoted text (commit messages, echo strings) is not taken for a
# command; without both the raw JSON is matched, which also catches mentions inside quotes.
# The way out belongs to the human (an agent cannot set the hook's environment from inside a Bash call): start the
# agent with SLICKRAILS_ALLOW_BYPASS=1 (bypass, guardrails) or SLICKRAILS_ALLOW_DESTRUCTIVE=1, or run the
# destructive command yourself (Claude Code: `! <command>`).

set -u

# The guard's start: the package check's lookups end 8 s after it (6 s when it runs in the foreground, see its call),
# inside the hook's timeout of 10 s (a hook past its timeout does not block). Set here on every call and handed to
# dep-check only, so no inherited value counts.
GUARD_START="$(date +%s)"
IN="$(cat 2>/dev/null || true)"

# hint <lines>: a note for agent and human. Every note is collected here and handed out when the guard ends (leave):
# stderr of a hook that exits 0 reaches neither Claude nor Codex, so on exit 0 the notes are hook JSON on stdout —
# systemMessage for the human, additionalContext for the agent (both hosts read that shape); on exit 2 they join the
# block reason on stderr, which the agent reads.
HINTS=""; HINT_NAMES=""; MARK=""; SID=""
hint() { HINTS="${HINTS:+$HINTS
}$1"; }
# hint_once <name> <text>: a note at most once per session. The session is the hook JSON's session_id, else the host
# process that runs the hooks (host_key). The marker lives in the git dir, outside a repo in the user's cache folder
# (never in the current folder); with neither, the note comes every time rather than never. It is written only once
# the note is out, so a note that never left does not use up the session's one.
hint_once() {
  SID="$(printf '%s' "$IN" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$SID" ] || SID="$(host_key)"
  if HD="$(git rev-parse --git-common-dir 2>/dev/null)"; then MARK="$HD/slickrails-hint"
  else
    CD="${HOME:+$HOME/.cache}"
    case "${XDG_CACHE_HOME:-}" in
      /*) CD="$XDG_CACHE_HOME";;
      [A-Za-z]:[\\/]*) command -v cygpath >/dev/null 2>&1 && CD="$XDG_CACHE_HOME";;
    esac
    MARK="${CD:+$CD/slickrails/hint}"
  fi
  [ -n "$MARK" ] && [ "$(cat "$MARK-$1" 2>/dev/null)" = "$SID" ] && return 0
  hint "slickrails: $2"; HINT_NAMES="$HINT_NAMES $1"
}
# host_key: the first ancestor of this hook that is no shell (the host may start it through sh -c, env, a launcher
# script) — its PID and start time, so a reused PID is another session. Without ps -o (Git Bash): the parent's PID.
host_key() {
  HP="$PPID"; HN=0
  while [ "$HN" -lt 10 ]; do
    HC="$(ps -o comm= -p "$HP" 2>/dev/null)" || break
    case "${HC##*/}" in
      sh|-sh|bash|-bash|dash|-dash|zsh|-zsh|ash|ksh|mksh|busybox|env) ;;
      "") break;;
      *) printf 'host-%s-%s' "$HP" "$(ps -o lstart= -p "$HP" 2>/dev/null | tr -d ' ')"; return 0;;
    esac
    HP="$(ps -o ppid= -p "$HP" 2>/dev/null | tr -d ' ')"
    case "$HP" in ""|0|1) break;; esac
    HN=$((HN + 1))
  done
  printf 'host-%s' "$PPID"
}
# mark_used: the notes are out, so each one's marker gets this session (a cache folder is made if it is not there)
mark_used() {
  [ -n "$MARK" ] || return 0
  mkdir -p "$(dirname "$MARK")" 2>/dev/null
  for N in $HINT_NAMES; do printf '%s\n' "$SID" > "$MARK-$N" 2>/dev/null; done
}
# a JSON string body from stdin, without jq or node (one of the notes is that neither is there)
json_str() {
  tr -d '\r' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g' | tr -d '\001-\010\013-\037' \
    | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }'
}
# leave <rc>: every way out of the guard, so the notes go along (no EXIT trap: bash as sh runs it in the forked side
# of a pipeline too, e.g. `printf | grep -q`). The package check in the background (see below) is never left behind:
# a pass waits for its verdict first (it may still block), any other way out stops it and removes its files.
leave() {
  [ "$1" = "0" ] && dep_finish
  dep_stop
  if [ -n "$HINTS" ]; then
    if [ "$1" = "0" ]; then
      J="$(printf '%s\n' "$HINTS" | json_str)"
      printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$J" "$J" \
        && mark_used
    elif printf '%s\n' "$HINTS" >&2; then
      mark_used
    fi
  fi
  exit "$1"
}
# The package check (dep-check.sh) runs in the background beside the new scan: DEP_PID is its process, DEP_DIR the
# temporary folder with its input, notes (stdout), block reason (stderr). dep_verdict takes its verdict as 1.9.0 did:
# the notes go out with the guard's own, exit 2 blocks with its reason, exit 3 is the curl note, anything else (a
# crash) passes. dep_finish waits for it and takes its verdict; it comes before every message of the new scan and the
# safety net and before a pass, so the package check's verdict comes first. dep_stop ends it by its PID (only on a way
# out that has not waited for it, or when the host stops the guard) and removes the folder.
DEP_PID=""; DEP_DIR=""; DEP_RC=0; DEP_NOTES=""
dep_verdict() {
  [ -n "$DEP_NOTES" ] && hint "$DEP_NOTES"
  [ "$DEP_RC" = "2" ] && leave 2
  [ "$DEP_RC" = "3" ] && hint_once nocurl "curl not found in the hook PATH — the package check is off, installs are not checked. Install curl."
  return 0
}
dep_finish() {
  [ -n "$DEP_PID" ] || return 0
  DEP_RC=0; wait "$DEP_PID" || DEP_RC=$?
  DEP_PID=""
  DEP_NOTES="$(cat "$DEP_DIR/out" 2>/dev/null)"
  cat "$DEP_DIR/err" >&2 2>/dev/null
  dep_stop
  dep_verdict
}
dep_stop() {
  if [ -n "$DEP_PID" ]; then kill "$DEP_PID" 2>/dev/null; wait "$DEP_PID" 2>/dev/null; DEP_PID=""; fi
  if [ -n "$DEP_DIR" ]; then rm -rf "$DEP_DIR"; DEP_DIR=""; fi
  return 0
}

# A fresh clone has no active git hooks: core.hooksPath is local git config and is never cloned. An agent's first tool
# call in such a clone switches them on. Only when nothing is set (another hook manager's path is left alone), and
# only in the repository this guard belongs to: a foreign repo the agent cloned and entered keeps its hooks off.
# Hooks of another tool in git's default folder (.git/hooks, not *.sample) would stop running: then only a note.
foreign_default_hooks() {
  FD="$(git rev-parse --git-path hooks 2>/dev/null)" || return 1
  for F in "$FD"/*; do case "$F" in *.sample) continue;; esac; [ -f "$F" ] && [ -x "$F" ] && return 0; done
  return 1
}
ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$ROOT" ] && [ "$(cd "$ROOT" 2>/dev/null && pwd -P)" = "$(cd "$(dirname "$0")/.." 2>/dev/null && pwd -P)" ] \
   && [ -f "$ROOT/.githooks/pre-commit" ] && [ -z "$(git config core.hooksPath 2>/dev/null || true)" ]; then
  if foreign_default_hooks; then
    hint_once hookschain "the slickrails git hooks are NOT active: $(git rev-parse --git-path hooks) has another tool's hooks, which core.hooksPath would switch off. The guard does not let you write there: ask the human to add sh .githooks/<hook> \"\$@\" to each $(git rev-parse --git-path hooks)/<hook> (e.g. sh .githooks/pre-commit \"\$@\"; the same for commit-msg, pre-push, post-merge)."
  else
    git config core.hooksPath .githooks 2>/dev/null \
      && hint "slickrails: the git hooks were not active in this clone — switched on (core.hooksPath = .githooks)."
  fi
fi

# Parse tool, file path and command out of the hook JSON with jq or node (one line each for tool and path, the rest is
# the command: it may span lines); only if neither can, match the raw JSON. \r: jq on Windows ends lines with \r\n.
PARSED=0; TOOL=""; CMD=""; FPATH=""
if command -v jq >/dev/null 2>&1; then
  OUT="$(printf '%s' "$IN" | jq -r 'def s: if type == "string" then . else "" end;
    (.tool_name | s | gsub("\n"; " ")), (.tool_input.file_path // .tool_input.notebook_path | s | gsub("\n"; " ")),
    (.tool_input.command | s)' 2>/dev/null)" && PARSED=1
elif command -v node >/dev/null 2>&1; then
  OUT="$(printf '%s' "$IN" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{try{const o=JSON.parse(d)||{},i=o.tool_input||{},s=(v)=>typeof v==="string"?v:"";process.stdout.write([s(o.tool_name).replace(/\n/g," "),s(i.file_path||i.notebook_path).replace(/\n/g," "),s(i.command)].join("\n"))}catch(e){process.exit(1)}})' 2>/dev/null)" && PARSED=1
else
  hint_once noparser "jq and node not found in the hook PATH — the guard matches the raw hook JSON (quoted text can block too). Install jq."
fi
if [ "$PARSED" = "1" ]; then
  TOOL="$(printf '%s\n' "$OUT" | sed -n 1p | tr -d '\r')"; FPATH="$(printf '%s\n' "$OUT" | sed -n 2p | tr -d '\r')"
  CMD="$(printf '%s\n' "$OUT" | sed '1,2d')"
fi

BYPASS_OK=0; [ "${SLICKRAILS_ALLOW_BYPASS:-0}" = "1" ] && BYPASS_OK=1
DESTROY_OK=0; [ "${SLICKRAILS_ALLOW_DESTRUCTIVE:-0}" = "1" ] && DESTROY_OK=1

# the guardrail files: as a whole path (edit tools) and as a word inside a command (followed by a quote, space or end)
GUARD_PATH='(^|/)(\.slickrails/[^/]*\.sh|\.githooks(/.*)?|\.git/hooks(/.*)?|\.claude/settings(\.local)?\.json|\.codex/hooks\.json)$'
# (the folders count as a whole too: rm -rf .slickrails takes every guardrail with it)
# (a glob inside them counts as the folder, unless it ends in a foreign extension: .slickrails/* yes, .slickrails/*.bak no)
GUARD_WORD='(^|[[:space:]"'"'"'/=>])(\.(slickrails|githooks|claude|codex)/[^[:space:]"'"'"']*[*?[]([^[:space:]"'"'"'.]*|[^[:space:]"'"'"']*\.(sh|json))|\.slickrails(/([^/[:space:]"'"'"']*\.sh)?)?|\.githooks(/[^[:space:]"'"'"']*)?|\.git/hooks(/[^[:space:]"'"'"']*)?|\.claude(/settings(\.local)?\.json|/)?|\.codex(/hooks\.json|/)?)(["'"'"'[:space:]]|$)'
# git's own hook folder runs whatever lands there, and one executable file in it keeps the switch-on above from ever
# happening: .git/hooks counts as a guardrail. Where it is not ./.git/hooks (a worktree, a separate git dir) its
# absolute path counts too. Taken from --git-common-dir, not --git-path hooks: that one follows core.hooksPath.
GCD="$(git rev-parse --git-common-dir 2>/dev/null)" || GCD=""
for D0 in "$(cd "$GCD" 2>/dev/null && pwd)" "$(cd "$GCD" 2>/dev/null && pwd -P)"; do
  [ -n "$GCD" ] && [ -n "$D0" ] || continue
  # Git for Windows: the MSYS shell spells it /d/a/x/.git, git.exe and the edit tools D:/a/x/.git; both count
  DM=""; command -v cygpath >/dev/null 2>&1 && DM="$(cygpath -m "$D0" 2>/dev/null)"
  for D in "$D0" "$DM"; do
    [ -n "$D" ] || continue
    D="$(printf '%s/hooks' "$D" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
    # Windows drive paths are case-insensitive throughout. Keep the POSIX path patterns case-sensitive.
    case "$D" in [A-Za-z]:/*)
      D="$(printf '%s\n' "$D" | LC_ALL=C awk '{
        for (i = 1; i <= length($0); i++) {
          c = substr($0, i, 1)
          if (c ~ /[A-Za-z]/) printf "[%s%s]", toupper(c), tolower(c)
          else printf "%s", c
        }
      }')";;
    esac
    GUARD_PATH="$GUARD_PATH|^$D(/.*)?\$"
    GUARD_WORD="$GUARD_WORD|(^|[[:space:]\"'=>])$D(/[^[:space:]\"']*)?([\"'[:space:]]|\$)"
  done
done

# normpath: the same folder has more than one spelling (.git//hooks, .git/./hooks): fold /./ and // before a match
normpath() { sed -e ':d' -e 's#/\./#/#g' -e 'td' -e 's#//*#/#g'; }

block_guardrails() {
  dep_finish
  {
    echo "slickrails: blocked — $1 is one of the files that hold the guardrails (hooks, checks, agent hook settings)."
    echo "Changing them is the human's call: ask them to edit it, or to start the session with SLICKRAILS_ALLOW_BYPASS=1."
  } >&2
  leave 2
}

# edit tools: only the target path matters
case "$TOOL" in
  Edit|Write|MultiEdit|NotebookEdit)
    [ "$BYPASS_OK" = "1" ] && leave 0
    printf '%s' "$FPATH" | tr '\134' '/' | normpath | grep -Eq "$GUARD_PATH" && block_guardrails "$FPATH"
    leave 0;;
esac
if [ "$PARSED" = "0" ] && printf '%s' "$IN" | grep -Eq '"tool_name"[[:space:]]*:[[:space:]]*"(Edit|Write|MultiEdit|NotebookEdit)"'; then
  [ "$BYPASS_OK" = "1" ] && leave 0
  printf '%s' "$IN" | normpath | grep -Eq '(\.slickrails/[^/"]*\.sh|\.githooks/[^"]*|\.git/hooks/[^"]*|\.claude/settings(\.local)?\.json|\.codex/hooks\.json)"' \
    && block_guardrails "a guardrail file"
  leave 0
fi
# Size limit, before both passes: their reading grows with the size of the command, the 1.9.0 pass on some shapes
# faster than the size (100 KB of a[1<<2]=5 on one line take it about 14 s, on 1.9.0 too), the new scan and the safety
# net too (the net reads every heredoc body as commands, in four ways). At 32 KB the whole guard takes about 2 s on a
# current laptop for the slowest shapes measured (prose: 0.5 s), well under the hook timeout of 10 s on a slower
# machine too. A larger command is blocked at once (fail-closed), with the way out: the content goes to a file. Agents
# rarely send one. Without jq and node the command is not parsed: then the raw hook JSON is measured (both passes
# read that instead), which is a little larger than the command, so near the limit it blocks a little earlier.
GUARD_MAX=32768
if [ "$PARSED" = "1" ]; then CMD_BYTES="$(printf '%s' "$CMD" | wc -c | tr -d ' ')"
else CMD_BYTES="$(printf '%s' "$IN" | wc -c | tr -d ' ')"; fi
if [ "${CMD_BYTES:-0}" -gt "$GUARD_MAX" ]; then
  {
    echo "slickrails: blocked — this command is too large for the check ($CMD_BYTES bytes, the limit is $GUARD_MAX bytes)."
    echo "Instead, write the content to a file first and use the file: the edit tool writes it (not a heredoc), then"
    echo "pass the file (git commit -F <file>, gh pr create --body-file <file>) or run it (python3 <file>, sh <file>)."
  } >&2
  leave 2
fi

# Two passes. First the scan and the checks of release 1.9.0, unchanged (v19_scan below), and the package check on
# its reading, as 1.9.0 calls it (in the background); then the new scan and its checks and the safety net for
# heredocs. The guard blocks when either pass blocks, so every command 1.9.0 blocked stays blocked: where the new scan
# reads a line more lightly (a heredoc body 1.9.0 read as commands, a delimiter it did not take), a command only gets
# through when the old scan finds nothing either, and where the two read a heredoc differently, the lines one of them
# hides the other one sees. The ways out (SLICKRAILS_ALLOW_BYPASS, SLICKRAILS_ALLOW_DESTRUCTIVE) count in both alike.
# The 1.9.0 pass runs first and blocks at once, with its own message: a hook that runs past its timeout does not
# block (the command runs), so what 1.9.0 blocked never waits for the slower steps after it.
# The body below is lines 189 to 542 of templates/bash-guard.sh at v1.9.0, character for character (check:
# diff <(git show v1.9.0:templates/bash-guard.sh | sed -n 189,542p) <(sed -n '/^v19_scan() {$/,/^} # v19_scan$/p' <this file> | sed '1d;$d')).
# It runs in a subshell: the functions it defines (scan_command, match, seg, ...) and the variables it sets (TEXT,
# SEGS, WHAT, ...) stay there and change nothing in this file. Its block message goes straight to stderr, as in
# 1.9.0; its stdout carries only its simple commands (SEGS) back out, for the package check below.
v19_scan() {
# What is left of a command once everything that is not a shell word is gone: text inside '...' and "...", comments,
# and heredoc bodies (commit messages are usually written that way). One pass that follows the shell's own rules:
# quotes and backslash escapes are tracked, `<<` only opens a heredoc outside quotes and comments (`<<<` is a
# here-string and opens none), `<<WORD` ends at a line that is exactly WORD, `<<-WORD` at a line that is WORD after
# leading TABs, several heredocs on one line are consumed in order. Output: the remaining words, one line per command
# line (a line ending in \ or inside an open quote continues), so a pattern never runs from one command into the next.
# `scan_command redir` prints only the targets of > outside quotes (a quoted target is kept whole).
# `scan_command keep` keeps the quoted text (paths and SQL often sit in quotes) and puts every simple command on its
# own line: ; & | ( ) outside quotes end one, inside quotes they are text (psql -c "BEGIN; DROP TABLE x").
scan_command() {
  awk -v mode="${1:-}" '
    # put: quoted text is kept in keep mode, and in redir mode while a redirect target is being read
    function put(s) { if (keep || (rd && tgt == 2)) out = out s }
    BEGIN { SQ = "\047"; DQ = "\042"; inq = ""; out = ""; hdcount = 0; hdi = 0
            keep = (mode == "keep"); rd = (mode == "redir"); tgt = 0 }
    {
      if (hdcount > 0) {                       # inside heredoc bodies: drop lines until the terminator
        t = $0
        if (hddash[hdi]) sub(/^\t+/, "", t)
        if (t == hd[hdi]) { hdi++; if (hdi > hdcount) { hdcount = 0; hdi = 0 } }
        next
      }
      line = $0; L = length(line); i = 1; cont = 0
      while (i <= L) {
        c = substr(line, i, 1)
        if (inq == SQ) { put(c); if (c == SQ) inq = ""; i++; continue }
        if (inq == DQ) {
          if (c == "\\") { put(substr(line, i, 2)); i += 2; continue }
          put(c); if (c == DQ) inq = ""; i++; continue
        }
        if (c == "\\") { if (i == L) cont = 1; i += 2; continue }
        if (c == SQ || c == DQ) { if (rd && tgt == 1) tgt = 2; put(c); inq = c; i++; continue }
        if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;&|(]/)) break
        if (c == "<" && substr(line, i, 2) == "<<") {
          if (substr(line, i, 3) == "<<<") { i += 3; continue }
          j = i + 2; dash = 0
          if (substr(line, j, 1) == "-") { dash = 1; j++ }
          while (substr(line, j, 1) ~ /[ \t]/) j++
          rest = substr(line, j); word = ""; q = substr(rest, 1, 1)
          if (q == SQ || q == DQ) {
            k = index(substr(rest, 2), q)
            if (k > 0) { word = substr(rest, 2, k - 1); j += k + 1 }
          } else if (match(rest, /^\\?[A-Za-z_][A-Za-z0-9_]*/)) {
            word = substr(rest, 1, RLENGTH); sub(/^\\/, "", word); j += RLENGTH
          }
          if (word != "") { hdcount++; hd[hdcount] = word; hddash[hdcount] = dash; i = j; continue }
          i += 2; continue
        }
        if (keep && c ~ /[;&|()]/) { out = out "\n"; i++; continue }   # a separator outside quotes ends a command
        if (rd) {   # only the word after a > outside quotes, one per line (2>&1: the & ends it)
          if (c == ">") { if (tgt == 2) out = out "\n"; tgt = 1 }
          else if (c ~ /[ \t;&|()<]/) { if (tgt == 2) out = out "\n"; if (c != " " && c != "\t") tgt = 0; else if (tgt == 2) tgt = 0 }
          else if (tgt >= 1) { tgt = 2; out = out c }
          i++; continue
        }
        out = out c; i++
      }
      if (rd && tgt == 2 && !cont && inq == "") { out = out "\n"; tgt = 0 }
      out = out ((cont || inq != "") ? " " : "\n")   # a line is a command, unless it continues (\ or an open quote)
      if (hdcount > 0 && hdi == 0) hdi = 1
    }
    END { printf "%s\n", out }'
}

if [ "$PARSED" = "1" ]; then
  TEXT="$(printf '%s\n' "$CMD" | scan_command)"
  KEEP="$(printf '%s\n' "$CMD" | scan_command keep)"
  REDIR="$(printf '%s\n' "$CMD" | scan_command redir)"   # the targets of > outside quotes, one per line
else
  TEXT="$IN"
  KEEP="$(printf '%s' "$IN" | sed 's/.*"command"[[:space:]]*:[[:space:]]*"//' | awk '{ gsub(/[;&|()]/, "\n"); print }')"
  REDIR="$(printf '%s\n' "$KEEP" | sed -n 's/.*>[[:space:]]*//p')"
fi
# simple commands, one per line, without leading assignments and wrappers (sudo, env, command, exec, nohup, time)
SEGS="$(printf '%s\n' "$KEEP" | sed -E -e 's/^[[:space:]]*//' \
  -e ':w' -e "s/^(([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^[:space:]\"'])*|sudo|env|command|exec|nohup|time)[[:space:]]+)//" -e 'tw')"

GIT='(^|[^[:alnum:]_.-])git[[:space:]]'   # the word git (not lazygit, not .github), followed by a space
match() { printf '%s' "$TEXT" | grep -Eq "$1"; }
imatch() { printf '%s' "$TEXT" | grep -Eiq "$1"; }   # case-insensitive, for git config keys (git reads them in any case)
seg()   { printf '%s\n' "$SEGS" | grep -E "$1"; }   # the simple commands that match <regex>

# Hooks switched off for one command (core.hooksPath override) is a bypass, with ONE exception: review roles
# (slickfab) fetch and check out a foreign PR with the hooks off so its hooks never run. Allowed is only the literal
# line `git -c core.hooksPath=/dev/null <read-only subcommand> <plain words>` (one space between words, no quote, $, \,
# variable or other option), several joined by " && ". No -u/--u/--r/--e/--t/-c/--c word for fetch, clone and ls-remote:
# options that run a program (--upload-pack, --receive-pack, --exec), take a template, or store config in the clone,
# also as git's unambiguous prefixes. Beyond that, the options are an ALLOWLIST per subcommand (see OK[] below): every
# word that starts with - must be listed for the subcommand as the exact whole word, else blocked (so --output=<file>,
# --out, --ext-diff, --textconv, --filters, --no-index, --separate-git-dir, --pathspec-from-file ... never pass, and an
# option nobody thought of is blocked too). Words after "--" are paths and must not start with -. diff takes no
# absolute, ~ or .. path (git would then read arbitrary files like --no-index). worktree only add, list, remove, prune.
# The destination of worktree add/remove and clone (git writes the foreign revision there: ~/.config/git/config or
# .claude/settings.json would be code execution) is ONE plain relative component, [A-Za-z0-9_][A-Za-z0-9._-]*, or the
# review worktree names .slickfab-review-* / .slickfab-verify-*: no slash, no ~, no leading dot (.claude .codex .git
# .config ...). worktree remove takes only those two names (git finds the worktree by path suffix, so a plain name could
# remove one elsewhere). clone without a directory word is judged by the name git derives from the URL (last component,
# trailing / and .git cut off). No --force for fetch, checkout, switch (overwrites a branch, discards local changes).
# Option values (--depth N, -b NAME) are not positional words; --depth=N is not on the list (only the separate form).
# It is checked on the raw command, not on what the scans leave of it.
hookspath_bare() {
  [ "$PARSED" = "1" ] || return 1
  printf '%s\n' "$CMD" | sed "s/$(printf '\r')\$//" | awk '
    BEGIN { re = "^git -c core[.]hooksPath=/dev/null (fetch|clone|checkout|switch|worktree|status|log|diff|show|ls-files|ls-remote|rev-parse|cat-file|merge-base)( [A-Za-z0-9._/@:+=,-]+)*$"
      # allowed options per subcommand (exact words, each space-delimited); what a review role needs, nothing that
      # writes a file or starts a program. A word is listed only if the forms of the review roles use it.
      OK["status"]    = " --short -s --branch -b --porcelain "
      OK["log"]       = " --oneline --stat --name-only --name-status --numstat --shortstat --graph --decorate --no-decorate --no-color --abbrev-commit --first-parent --no-merges --merges --reverse --follow -n -p -C -M "
      OK["diff"]      = " --quiet --exit-code --stat --name-only --name-status --numstat --shortstat --summary --cached --staged --no-color -p -C -M "
      OK["show"]      = " --stat --name-only --name-status --numstat --shortstat --summary --oneline --no-color --abbrev-commit -s -p -C -M "
      OK["rev-parse"] = " --show-toplevel --abbrev-ref --short --verify --quiet --is-inside-work-tree "
      OK["ls-files"]  = " -c -o -m -d -s --cached --others --modified --deleted --stage --exclude-standard --full-name "
      OK["cat-file"]  = " -p -t -s -e "
      OK["merge-base"] = " --is-ancestor --all "
      OK["fetch"]     = " --depth --no-tags --tags --quiet -q --prune -p --all "
      OK["clone"]     = " --depth --quiet -q --single-branch --no-tags --no-checkout -n -b --no-local "
      OK["ls-remote"] = " --heads --tags --refs --quiet -q "
      OK["checkout"]  = " --detach --quiet -q "
      OK["switch"]    = " --detach --quiet -q "
      OK["worktree"]  = " --detach --force -f --quiet -q --porcelain --dry-run -n -v --no-checkout " }
    { n = split($0, P, " && ")
      for (i = 1; i <= n; i++) {
        split(P[i], W, " ")
        # one optional `-C <plain path>` right after the override, read-only subcommands only:
        # no colon (so no ::), no .. segment, no second -C, no --git-dir/--work-tree; the rest is checked as a bare form
        if (W[4] == "-C") {
          pth = W[5]
          if (index(P[i], "git -c core.hooksPath=/dev/null -C ") != 1 || P[i] ~ /  /) bad = 1
          if (pth !~ /^[A-Za-z0-9._\/@+=,][A-Za-z0-9._\/@+=,-]*$/ || ("/" pth "/") ~ /\/[.][.]\//) bad = 1
          if (W[6] !~ /^(status|log|diff|show|rev-parse|ls-files|cat-file|merge-base)$/) bad = 1
          for (j = 6; j in W; j++) if (W[j] ~ /^(-C|--git-dir|--work-tree)/) bad = 1
          P[i] = W[1] " " W[2] " " W[3]
          for (j = 6; j in W; j++) P[i] = P[i] " " W[j]
          split(P[i], W, " ")
        }
        if (P[i] !~ re || P[i] ~ /::/) bad = 1   # <helper>::<address> runs git-remote-<helper> from PATH
        if (W[4] == "fetch" || W[4] == "clone" || W[4] == "ls-remote")   # -u/-c also bundled (-lu, -nc)
          for (j = 5; j in W; j++) {
            if (W[j] ~ /^(-[A-Za-z]*[uc]|--u|--r|--e|--t|--c)/) bad = 1
            # a colon before any slash is a URL scheme (git-remote-<scheme> from PATH) or host:path (ssh from PATH)
            if (W[j] ~ /^[^\/]*:/ && W[j] !~ /^https:\/\//) bad = 1
            if (W[j] ~ /^[+]/) bad = 1   # a refspec with + forces the update like --force (overwrites a local branch)
          }
        # option allowlist: every word that starts with - must be listed for the subcommand, as the exact whole word
        # (so no --opt=value, no abbreviation); after "--" a word starting with - is blocked too
        after = 0
        for (j = 5; j in W; j++) {
          if (!after && W[j] == "--") { after = 1; continue }
          if (W[j] !~ /^-/) {
            # diff reads any file when a path lies outside the repository (--no-index by itself)
            if (W[4] == "diff" && (W[j] ~ /^[\/~]/ || ("/" W[j] "/") ~ /\/[.][.]\//)) bad = 1
            continue
          }
          if (after || index(OK[W[4]], " " W[j] " ") == 0 && !(W[4] == "log" && W[j] ~ /^-[0-9]+$/)) bad = 1
        }
        if (W[4] == "worktree" && W[5] !~ /^(add|list|remove|prune)$/) bad = 1   # not move (relocates), lock, repair
        # destination: git writes the content of the revision there, so it must be ONE plain relative component (no slash, no
        # leading dot) or the review worktree name .slickfab-review-*; clone also names it from the URL when none is given
        if ((W[4] == "worktree" && (W[5] == "add" || W[5] == "remove")) || W[4] == "clone") {
          np = 0; delete POS
          for (j = (W[4] == "clone" ? 5 : 6); j in W; j++) {
            if (W[4] == "clone" && (W[j] == "--depth" || W[j] == "-b")) { j++; continue }   # the value is no positional
            if (W[j] ~ /^-/) continue
            POS[++np] = W[j]
          }
          if (W[4] == "clone") {
            if (np < 1 || np > 2) bad = 1
            dest = POS[2]
            if (np == 1) { dest = POS[1]; sub(/\/+$/, "", dest); sub(/^.*\//, "", dest); sub(/[.]git$/, "", dest) }
          } else {
            if (np < 1 || (W[5] == "remove" && np > 1)) bad = 1
            dest = POS[1]
          }
          review = (dest ~ /^[.]slickfab-(review|verify)-[A-Za-z0-9._-]*$/)
          if (dest !~ /^[A-Za-z0-9_][A-Za-z0-9._-]*$/ && !review) bad = 1
          if (W[4] == "worktree" && W[5] == "remove" && !review) bad = 1   # git finds the worktree by path suffix
        }
      } }
    END { exit (NR != 1 || bad) }'
}
# Everything else that carries the key, in any spelling: on a copy of the raw command with backslash-newline joined and
# every backslash, quote and $ deleted (so core.hooks\Path or 'core.hooks'Path is core.hooksPath), the key next to
# -c / --config / --config-env or in a GIT_CONFIG_* assignment; and $'..' / $".." (hex or octal escapes cannot be read)
# on a line with such an option or variable. A commit message that merely mentions the key is none of these.
hookspath_override() {
  RAW="$IN"; [ "$PARSED" = "1" ] && RAW="$CMD"
  NORM="$(printf '%s\n' "$RAW" | sed -e ':a' -e '/\\$/{' -e 'N' -e 's/\\\n//' -e 'ba' -e '}' -e "s/[\\\\'\"\$]//g")"
  imatch 'core\.hookspath=' && return 0
  # -c also bundled (-nc), --config also abbreviated (--conf): git takes both, and clone writes the key into the clone
  printf '%s\n' "$NORM" | grep -Eiq '(^|[[:space:]])(-[a-z]*c|--c[a-z-]*)[[:space:]=]*core\.hookspath' && return 0
  printf '%s\n' "$NORM" | grep -Eiq 'GIT_CONFIG_[A-Z0-9_]*=.*core\.hookspath' && return 0
  printf '%s\n' "$RAW" | grep -Eq "[\$]['\"]" && printf '%s\n' "$NORM" | grep -Eq '(^|[[:space:]])(-c|--config)|GIT_CONFIG_' && return 0
  return 1
}

WHAT=""
if   match "${GIT}[^|;&]*--no-ver[a-z]*";                                           then WHAT="--no-verify"
elif match "${GIT}[^|;&]*commit[^|;&]*[[:space:]]-[a-zA-Z]*n";                      then WHAT="git commit -n (= --no-verify)"
elif match 'SLICKRAILS_SKIP=';                                                      then WHAT="SLICKRAILS_SKIP"
elif ! hookspath_bare && hookspath_override;                                        then WHAT="core.hooksPath override"
elif imatch "${GIT}[^|;&]*config[^|;&]*--unset(-all)?[^|;&]*core\\.hooksPath";      then WHAT="unsetting core.hooksPath"
elif imatch "${GIT}[^|;&]*config[^|;&]*core\\.hooksPath[[:space:]]+[^[:space:]&|;]" \
     && ! imatch 'core\.hooksPath[[:space:]]+(\./)?\.githooks/?([[:space:]&|;]|$)'; then WHAT="redirecting core.hooksPath"
fi

if [ -n "$WHAT" ] && [ "$BYPASS_OK" = "0" ]; then
  {
    echo "slickrails: blocked — this command bypasses the git hooks ($WHAT)."
    echo "Fix what the hook complains about instead. If a human decided to bypass on purpose, they start the"
    echo "session with SLICKRAILS_ALLOW_BYPASS=1 in the environment and give the reason in the commit message."
  } >&2
  leave 2
fi

# Git output and revision paths use whole arguments from the quote-keeping scan.
git_write_paths() {
  ENVRELOC=0; match 'GIT_(DIR|WORK_TREE|COMMON_DIR|INDEX_FILE)=' && ENVRELOC=1
  seg "^['\"]?([^[:space:]'\"]*/)?git['\"]?[[:space:]]" | awk -v root="$ROOT" -v envreloc="$ENVRELOC" '
    BEGIN { sq = "\047"; dq = "\042"; git = "GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false --no-pager --literal-pathspecs " }
    function shellquote(s) { gsub(sq, sq dq sq dq sq, s); return sq s sq }
    function list_paths(cmd, path) {
      cmd = cmd " 2>/dev/null"
      while ((cmd | getline path) > 0) { sub(/^"/, "", path); sub(/"$/, "", path); print path }
      close(cmd)
    }
    {
      n = 0; word = quote = ""; started = 0
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (quote != "") {
          if (c == quote) { quote = ""; continue }
          if (quote == dq && c == "\\" && substr($0, i+1, 1) ~ /["\\$`]/) c = substr($0, ++i, 1)
        } else {
          if (c ~ /[[:space:]]/) {
            if (started) args[++n] = word
            word = ""; started = 0; continue
          }
          started = 1
          if (c == sq || c == dq) { quote = c; continue }
        }
        word = word c
      }
      if (started && quote == "") args[++n] = word

      relocated = envreloc   # GIT_DIR=/GIT_WORK_TREE= in front of git relocate it like -C (the scan drops them)
      for (i = 2; i <= n && args[i] ~ /^-/; i++) {
        if (args[i] ~ /^(-C$|--(git-dir|work-tree)(=|$))/) relocated = 1
        if (args[i] ~ /^(-C|-c|--git-dir|--work-tree|--namespace|--config-env)$/) i++
      }
      if (i > n) next
      cmd = args[i++]
      for (j = i; j <= n && args[j] != "--"; j++) {
        word = opt = args[j]; sub(/=.*/, "", opt)
        if ((opt ~ /^--o/ && index("--output", opt) == 1) || (cmd == "archive" && word ~ /^-v*o/)) {
          if (relocated) { print ".githooks"; next }
          sub(/^(--[^=]*=?|-v*o)/, "", word)
          if (word == "" && opt == args[j] && j < n) word = args[++j]
          if (word == "") continue
          sub(/(\/+\.?)+$/, "", word)
          print word; print word "/hooks"   # the Git directory is a parent of its hooks
          if (word ~ /^(\.\/)*\.?$/ || index(root "/", word "/") == 1) print ".githooks"
          else list_paths(git "ls-files -co -- " shellquote(word))
        } else if (word ~ /^(-S|-G|--grep|--author|--committer|--since|--until|--after|--before|--max-count|--skip)$/) j++
      }
      if (cmd != "checkout" && cmd != "restore") next

      paths = literal = rev = ""; has_rev = after_dash = 0; indirect = relocated
      for (; i <= n; i++) {
        word = args[i]
        if (!after_dash && word == "--") {
          if (cmd == "checkout" && !has_rev) break   # paths from the index
          after_dash = 1
        } else if (!after_dash && word ~ /^-./) {
          opt = word; sub(/=.*/, "", opt)
          if (cmd == "restore" && ((opt ~ /^--so/ && index("--source", opt) == 1) || word ~ /^-[qSWmp]*s/)) {
            has_rev = 1
            rev = word; sub(/^(--[^=]*=?|-[qSWmp]*s)/, "", rev)
            if (word == opt && rev == "") rev = args[++i]
          } else if (cmd == "checkout" && word ~ /^(-[qfm]*[bB]|--orphan($|=))/) break
          else if (opt ~ /^--no-ov/ && index("--no-overlay", opt) == 1) indirect = 1
          else if (opt ~ /^--pathspec-fr/ && index("--pathspec-from-file", opt) == 1) {
            indirect = 1
            if (word == opt) i++
          } else if (word == "--conflict") i++
        } else if (cmd == "checkout" && !has_rev) {
          rev = word; has_rev = 1
        } else {
          if (word ~ /^(\.\/+)*\.?\/?$/ || word ~ /^:/ || word ~ /[*?[$`\\]/ || word ~ /(^|\/)\.\.(\/|$)/) indirect = 1
          sub(/\/+$/, "", word)
          if (word ~ /(^|\/)\.git$/) word = word "/hooks"
          paths = paths word "\n"
          literal = literal " " shellquote(word)
        }
      }
      if (!has_rev) next
      if (indirect) print ".githooks"   # the selection could include any guardrail
      else if (literal != "") {
        printf "%s", paths
        # A plain directory can contain protected files in the source tree or the current index.
        list_paths(git "ls-tree -r --name-only --end-of-options " shellquote(rev) " --" literal)
        if (cmd == "restore") list_paths(git "ls-files --" literal)
      }
    }'
}

# writing to a guardrail file: a writing command, Git write target, or redirect that names one
if [ "$BYPASS_OK" = "0" ]; then
  if seg '^((rm|mv|cp|tee|truncate|chmod|chown|ln|install|dd|unlink)[[:space:]]|sed[[:space:]].*-i|perl[[:space:]].*-[a-zA-Z]*i)' \
       | normpath | grep -Eq "$GUARD_WORD" \
     || printf '%s\n' "$REDIR" | normpath | grep -Eq "$GUARD_WORD" \
     || git_write_paths | normpath | sed 's#/*$##' | grep -Eq "$GUARD_PATH|(^|/)\.(slickrails|claude|codex)$"; then
    block_guardrails "the target of this command"
  fi
fi

# commands that lose uncommitted work, history or data
# discards_all: a git checkout/restore of everything, judged per simple command (quoted text is already gone from
# TEXT, so its separators are real): --staged/-S alone only unstages, with --worktree/-W it discards too
discards_all() {
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*(checkout|restore).*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -Ev "[[:space:]](--staged|-[a-zA-Z]*S[a-zA-Z]*)([[:space:]]|\$)" | grep -q . && return 0
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*restore.*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -E "[[:space:]](--worktree|-[a-zA-Z]*W[a-zA-Z]*)([[:space:]]|\$)" | grep -q .
}
WHAT=""
# (matched on the rm command with its quotes taken out: "$HOME"/ and "$HOME"/* are $HOME/ and $HOME/*)
DANGER_TARGET="[[:space:]](/|/\\*|~|~/|~/\\*|\\\$HOME|\\\$\\{HOME\\}|\\\$HOME/\\*?|\\\$\\{HOME\\}/\\*?|\\.|\\./|\\./\\*|\\.\\.|\\.\\./|\\*|\\.git|\\./\\.git)/?([[:space:]]|\$)"
if   match "${GIT}[^|;&]*reset[^|;&]*--hard";                                       then WHAT="git reset --hard"
elif match "${GIT}[^|;&]*clean[^|;&]*[[:space:]](-[a-zA-Z]*f|--force)";             then WHAT="git clean -f"
elif match "${GIT}[^|;&]*push[^|;&]*[[:space:]](--force|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|\$)"; then
  WHAT="git push --force (use --force-with-lease)"
elif match "${GIT}[^|;&]*push[^|;&]*(--force-with-lease|--force-if-includes|[[:space:]]\\+[^[:space:]])" \
     && match "${GIT}[^|;&]*push[^|;&]*[[:space:]:+](main|master)([[:space:]]|\$)"; then WHAT="a forced push onto main"
elif discards_all; then
  WHAT="discarding every uncommitted change"
elif seg '^rm[[:space:]]' | grep -E '[[:space:]](-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]|$)' \
     | tr -d "\"'" | grep -Eq "$DANGER_TARGET";                                                   then WHAT="rm -r on a root, home or repository folder"
elif match 'migrate:(fresh|reset|refresh)|db:(drop|reset)|prisma[[:space:]]+migrate[[:space:]]+reset|--force-reset|manage\.py[[:space:]]+(flush|reset_db)|(^|[[:space:]])dropdb[[:space:]]'; then
  WHAT="a database reset"
elif seg '^(psql|mysql|mariadb|sqlite3|mongosh|sqlcmd|clickhouse-client)[[:space:]]' \
     | grep -Eiq 'drop[[:space:]]+(database|table|schema)|truncate[[:space:]]';     then WHAT="DROP/TRUNCATE on a database"
fi

if [ -n "$WHAT" ] && [ "$DESTROY_OK" = "0" ]; then
  {
    echo "slickrails: blocked — this command can destroy work or data ($WHAT)."
    echo "Find a reversible way (a new commit, git stash, --force-with-lease, a migration that can be rolled back)."
    echo "If it is really meant, the human runs it themselves (Claude Code: ! <command>) or starts the session"
    echo "with SLICKRAILS_ALLOW_DESTRUCTIVE=1."
  } >&2
  leave 2
fi
} # v19_scan
V19_RC=0; V19_SEGS="$( (HINTS=""; v19_scan >/dev/null; printf '%s\n' "$SEGS"; exit 0) )" || V19_RC=$?
# Exit 2 is a block of the 1.9.0 pass. Any other exit than 0 or 2 (a crash of the subshell) goes on to the checks
# below, like 1.9.0, which also lets a command through when it crashes.
[ "$V19_RC" = "2" ] && leave 2

# installing a package by name: does it exist, and is it older than a few weeks? (dep-check.sh, next to this script;
# it fails open, and a crash of it does not block). Its notes (not checked, check the spelling) come on its stdout and
# go out with the guard's own; a block reason comes on its stderr. It runs on the 1.9.0 pass's commands (SEGS), in the
# order the shell runs them, exactly as 1.9.0 calls it, so its budget of a few seconds is spent on the same lookups
# as in 1.9.0. It runs in the background while the new scan and the safety net read (its budget of up to 7 s and
# their up to about 2.3 s one after the other could pass the hook timeout on a slow machine, and a hook that times
# out does not block); the guard waits for it before it says anything else (dep_finish), so its verdict comes first,
# as when it ran before them. Without a temporary folder it runs here, before them, as before; there it gets a guard
# start 2 s earlier, so those 2 s are kept for the new scan and the net that follow: its lookups end by the start + 6 s
# (about 7 s with whole seconds), and with their up to about 2.3 s the guard ends after about 9.3 s.
DEP_CHECK="$(dirname "$0")/dep-check.sh"
if [ -f "$DEP_CHECK" ] && printf '%s\n' "$V19_SEGS" | grep -E "^['\"]?([^[:space:]'\"]*/)?(npm|pnpm|yarn|bun|(pip|python)(3(\.[0-9]+)*)?|uv|poetry|composer|php)['\"]?[[:space:]]" >/dev/null; then
  DEP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/slickrails-dep.XXXXXX" 2>/dev/null)" || DEP_DIR=""
  if [ -n "$DEP_DIR" ] && [ -d "$DEP_DIR" ] && printf '%s\n' "$V19_SEGS" > "$DEP_DIR/in"; then
    trap 'dep_stop; exit 129' HUP; trap 'dep_stop; exit 130' INT; trap 'dep_stop; exit 143' TERM
    SLICKRAILS_GUARD_START="$GUARD_START" sh "$DEP_CHECK" < "$DEP_DIR/in" > "$DEP_DIR/out" 2> "$DEP_DIR/err" &
    DEP_PID=$!
  else
    dep_stop
    DEP_RC=0; DEP_NOTES="$(printf '%s\n' "$V19_SEGS" | SLICKRAILS_GUARD_START="$((GUARD_START - 2))" sh "$DEP_CHECK")" || DEP_RC=$?
    dep_verdict
  fi
fi

# What is left of a command once everything that is not a shell word is gone: text inside '...' and "...", comments,
# and heredoc bodies (commit messages are usually written that way). One pass that follows the shell's own rules:
# quotes and backslash escapes are tracked, `<<` only opens a heredoc outside quotes and comments (`<<<` is a
# here-string and opens none), `<<WORD` ends at a line that is exactly WORD, `<<-WORD` at a line that is WORD after
# leading TABs, several heredocs on one line are consumed in order. Output: the remaining words, one line per command
# line (a line ending in \ continues it, an open quote too), so a pattern never runs from one command into the next.
# Words are read the way the shell reads them, so a spelling the shell runs is the spelling the checks see:
#  - a backslash outside quotes keeps the next character (g\it is git, r\m is rm); an escaped ; & | ( ) < > ' " is a
#    plain character of the word and comes out as _, so it neither ends the command, starts a redirect nor opens a quote
#  - quoted text that is one plain word ('git', "--no-verify", --no-'verify') is what the shell runs after quote
#    removal and stays in, without its quotes; quoted text with a space or anything else (a message) stays out
#  - a heredoc delimiter is the whole shell word after <<, with its quotes and backslashes removed (EOF-1, E\OF, 'EO'F); one
#    with a $ or ` in it ($'..', $(..), ${..}, `..`, also inside "..") is left unread; the bodies start after the
#    whole command line (a line that goes on with \ or an open quote is still command)
#  - << is no heredoc where the shell reads none (else a "body" would hide real lines): inside $(( )), (( )), $[ ] and
#    ${ }, in the index of an assignment word (a[1<<2]=5, read up to its ] like bash; at the command position, which
#    also holds after time -p, at the start of a backtick and after function NAME) and in the list of an array
#    assignment (a=(x<<y)); and a heredoc inside $( ), <( ) or >( ) that closes on the same line takes no body from the
#    lines after it. Where bash and zsh differ, zsh decides (Claude Code runs the user's shell): a ( or { inside an
#    argument or assignment word (echo x(a<<b), x={1<<2}) that closes on the same line holds no heredoc
#  - inside $'..' a backslash escapes the next character: an escaped ' is text and closes no quote
#  - >| and >& (also zsh's >!) are redirects (the word after them is the target) and 2>&1, &> do not end the command
# A spelling it cannot read keeps its lines visible, so in doubt the checks see more, not less.
# `scan_command redir` prints only the targets of > outside quotes (a quoted target is kept whole).
# `scan_command body` prints only the lines it took as heredoc bodies (terminators left out), for the safety net below.
# `scan_command keep` keeps the quoted text (paths and SQL often sit in quotes) and puts every simple command on its
# own line: ; & | ( ) outside quotes end one, inside quotes they are text (psql -c "BEGIN; DROP TABLE x").
scan_command() {
  awk -v mode="${1:-}" '
    # put: quoted text is kept in keep mode, in redir mode while a redirect target is being read, and in the plain
    # mode when the quoted part is one plain word (qe, see the quote below)
    function put(s, isq) { if (keep || (rd && tgt == 2)) out = out s; else if (!keep && !rd && qe && !isq) out = out s }
    # word(s): a character of a word outside quotes
    function word(s) { if (rd) { if (tgt >= 1) { tgt = 2; out = out s } } else out = out s }
    # qclose(p, an): where the quote opened at p ($'..' if an) closes on this line (0: it runs on into the next line)
    function qclose(p, an,   k) {
      if (substr(line, p, 1) == SQ && !an) { for (k = p + 1; k <= L; k++) if (substr(line, k, 1) == SQ) return k; return 0 }
      if (substr(line, p, 1) == SQ) { for (k = p + 1; k <= L; k++) { if (substr(line, k, 1) == "\\") k++; else if (substr(line, k, 1) == SQ) return k }; return 0 }
      for (k = p + 1; k <= L; k++) { if (substr(line, k, 1) == "\\") k++; else if (substr(line, k, 1) == DQ) return k }
      return 0
    }
    # prev(p): the character before p as the shell sees it ("x" for an escaped one, a blank at a fresh line)
    function prev(p) { if (p == 1) return (joined ? jc : " "); if (p - 1 == esc) return "x"; return substr(line, p - 1, 1) }
    # wch(x): x belongs to the word being read; it starts at the command position if cp is set when it begins
    function wch(x) { if (!wn) wcp = cp; wpid = wid; wid = (wn ? wid && x ~ /^[A-Za-z0-9_]$/ : x ~ /^[A-Za-z_]$/); wb = wb x; wn++ }
    # endword(): the word wb ends; the next one stands at the command position after an assignment or a keyword
    # that puts a command after it, after the options of time (bash: time -p -- cmd), and after the word that
    # follows function or coproc (its name: the { or command after it starts a command)
    function endword(   t, n) {
      if (!wn) return
      t = n = 0
      if (rt) { rt = 0; cp = 0 }
      else if (wb ~ /^[0-9]*[<>&]/) { rt = (wb ~ /^[0-9]*[<>&][<>&|!]*$/); cp = 0 }   # bash: after a redirect a[..]= is a word
      else if (wcp && (tm && wb ~ /^-(p|-)$/ || nm)) { cp = 1; t = tm }
      else {
        cp = (wcp && (wb ~ /^[A-Za-z_][A-Za-z0-9_]*([[].*[]])?[+]?=/ || wb ~ /^(if|then|else|elif|do|while|until|time|function|coproc|!|[{])$/))
        t = (cp && wb == "time"); n = (cp && wb ~ /^(function|coproc)$/)
      }
      tm = t; nm = n; wb = ""; wn = wid = 0; wcp = 0
    }
    # fresh(): a new command starts here (after ; & | ( ) or a new line)
    function fresh() { wb = ""; wn = wid = 0; wcp = 0; rt = 0; cp = 1; tm = 0; nm = 0 }
    # ansiq(p): the quote at p opens $'..': an odd run of unescaped $ stands in front of it ($$ is the process ID,
    # an escaped \$ is a plain $)
    function ansiq(p,   n, k, b) {
      n = 0; for (k = p - 1; k >= 1 && substr(line, k, 1) == "$"; k--) n++
      b = 0; for (; k >= 1 && substr(line, k, 1) == "\\"; k--) b++
      if (n && b % 2) n--   # the first $ of the run is escaped
      return n % 2
    }
    # pclose(p): where the ( or { at p is closed again on this line, quoted and escaped brackets skipped (0: not here).
    # One walk per line answers it for every bracket on the line (a walk per bracket costs the square of the line):
    # the walk starts at the first bracket asked about, and its steps depend only on the position (an escape skips
    # one character, a quote up to where it closes), so from every bracket it reaches it goes on exactly as a walk
    # from that bracket would. A bracket it did not reach (inside what the walk took for a quote) gets its own walk.
    function pclose(p) {
      if (pwr != NR || p < pws) pwalk(p)
      return (p in pcl) ? pcl[p] : pclose1(p)
    }
    function pwalk(p,   k, x, n1, n2) {
      pwr = NR; pws = p; split("", pcl); n1 = n2 = 0
      for (k = p; k <= L; k++) {
        x = substr(line, k, 1)
        if (x == "\\") k++
        else if (x == SQ || x == DQ) { k = qclose(k, x == SQ && ansiq(k)); if (!k) break }
        else if (x == "(") { pcl[k] = 0; po[++n1] = k }
        else if (x == "{") { pcl[k] = 0; pb[++n2] = k }
        else if (x == ")") { if (n1) pcl[po[n1--]] = k }
        else if (x == "}") { if (n2) pcl[pb[n2--]] = k }
      }
    }
    function pclose1(p,   o, d, k, x) {
      o = substr(line, p, 1); d = 0
      for (k = p; k <= L; k++) {
        x = substr(line, k, 1)
        if (x == "\\") k++
        else if (x == SQ || x == DQ) { k = qclose(k, x == SQ && ansiq(k)); if (!k) return 0 }
        else if (x == o) d++
        else if (x == (o == "(" ? ")" : "}")) { if (--d == 0) return k }
      }
      return 0
    }
    # stack of open $(( (( $[ ${ (a k b), plain ( (p) and the list of an array assignment (c): << inside a b k c is
    # no heredoc
    function top() { return sn ? st[sn] : "" }
    function push(x) { st[++sn] = x; if (x != "p") nk++ }
    function pop() { if (sn) { if (st[sn] != "p") nk--; sn-- } }
    BEGIN { SQ = "\047"; DQ = "\042"; inq = ""; out = ""; hdcount = 0; hdi = 0; sn = nk = 0; joined = 0; bq = 0
            keep = (mode == "keep"); rd = (mode == "redir"); tgt = 0; pr = (mode != "body") }
    {
      sub(/\r$/, "")                           # jq on Windows ends lines with \r\n
      if (hdcount > 0 && hdi > 0) {            # inside heredoc bodies: drop lines until the terminator
        t = $0
        if (hddash[hdi]) sub(/^\t+/, "", t)
        if (t == hd[hdi]) { hdi++; if (hdi > hdcount) { hdcount = 0; hdi = 0 } }
        else if (mode == "body") print
        next
      }
      line = $0; L = length(line); i = 1; cont = 0; esc = 0; skipo = skipc = 0; skipb = 0; zend = 0
      if (!joined && inq == "") fresh()   # a new command line
      while (i <= L) {
        if (++fl == 256) { if (pr) printf "%s", out; out = ""; fl = 0 }   # out goes out in pieces
        c = substr(line, i, 1)
        if (inq == SQ) {
          if (ansi && c == "\\") {   # $'..': a backslash escapes the next character, an escaped quote closes nothing
            nc = substr(line, i + 1, 1); if (nc == SQ || nc == DQ) nc = "_"
            put(c nc); i += 2; continue
          }
          put(c, c == SQ); if (c == SQ) inq = ""; i++; continue
        }
        if (inq == DQ) {
          if (c == "\\") {
            if (keep || rd) put(substr(line, i, 2))
            else put(substr(line, i + 1, 1) ~ /[\\"$`]/ ? substr(line, i + 1, 1) : substr(line, i, 2))
            i += 2; continue
          }
          put(c, c == DQ); if (c == DQ) inq = ""; i++; continue
        }
        if (c == "\\") {
          if (i == L) { cont = 1; i++; continue }
          nc = substr(line, i + 1, 1); if (nc ~ /[;&|()<>"\047]/) nc = "_"
          wch("\\"); word(nc); esc = i + 1; i += 2; continue
        }
        if (c == SQ || c == DQ) {
          if (rd && tgt == 1) tgt = 2
          wch(c)
          ansi = (c == SQ && ansiq(i))   # $'..' reads backslash escapes
          e = qclose(i, ansi); qe = (e > 0 && substr(line, i + 1, e - i - 1) ~ /^[A-Za-z0-9_.\/:@%+,=*~^-]*$/)
          put(c, 1); inq = c; i++; continue
        }
        if (c == "#" && prev(i) ~ /[ \t;&|(]/) break
        # where the next word stands: at the command position (a NAME[..]= or NAME=( there is an assignment) or not
        if (c ~ /[ \t]/ && top() != "k") endword()
        # a backtick starts a command of its own (bash and zsh); when it closes, the outer word goes on with it
        else if (c == "`" && !bq) { bwb = wb; bwn = wn; bwcp = (!wn ? cp : wcp); bcp = cp; fresh(); bq = 1 }
        else if (c == "`") { endword(); wb = bwb "`"; wn = bwn + 1; wid = 0; wcp = bwcp; cp = bcp; tm = nm = 0; bq = 0 }
        else if (c == ";" || c == ")" || (c == "|" && prev(i) != ">") || \
                 (c == "&" && prev(i) !~ /[<>]/ && substr(line, i + 1, 1) != ">")) fresh()
        else if (c != "(") wch(c)
        # what is open around here: $(( (( $[ ${ and ( ... (only to know where << is no heredoc)
        if (c == "$" && substr(line, i + 1, 1) == "{") { push("b"); skipb = i + 1 }
        else if (c == "$" && substr(line, i + 1, 1) == "[") { push("k"); skipb = i + 1 }
        # the index of an assignment word (a[1<<2]=5) is arithmetic in bash, read up to its ] across lines
        else if (c == "[" && wcp && wpid) push("k")
        # inside them a [ or { opens a pair of its own (a[1], ${x:-{a}}): more open only means fewer heredocs
        else if (i != skipb && c ~ /[[{]/ && nk > 0) push(c == "[" ? "k" : "b")
        # zsh: a { that is no brace group (echo {a <<b}, x={1<<2}) and closes on this line holds no heredoc
        else if (c == "{" && i != skipb && substr(line, i + 1, 1) !~ /[ \t]/ && (k = pclose(i)) > zend) zend = k
        else if (c == "(") {
          if (i == skipo) ;
          else if (substr(line, i + 1, 1) == "(") { push("a"); skipo = i + 1 }
          # bash and zsh: the list of an array assignment (a=(1<<2), a+=( [i<<j]=5 )) holds no heredoc
          else if (wcp && wb ~ /^[A-Za-z_][A-Za-z0-9_]*[+]?=$/) push("c")
          # $( ), <( ), >( ) that close on this line read no heredoc body from the lines after them (bash and zsh),
          # nor does a ( inside an argument word in zsh (echo x(a<<b)); a subshell ( cat <<b ) does
          else if ((prev(i) ~ /[$<>]/ || (wn ? !wcp : !cp)) && (k = pclose(i)) > 0) { push("p"); if (k > zend) zend = k }
          else push("p")
          fresh()
        } else if (c == ")") {
          if (i == skipc) ;
          else if (top() == "a") { pop(); if (substr(line, i + 1, 1) == ")") skipc = i + 1 }
          else if (top() == "p" || top() == "c") pop()
        } else if (c == "}" && top() == "b") pop()
        else if (c == "]" && top() == "k") pop()
        if (c == "<" && substr(line, i, 2) == "<<") {
          if (substr(line, i, 3) == "<<<") { i += 3; continue }
          if (nk > 0 || i < zend) { i += 2; continue }
          # the delimiter: one shell word, its quotes and backslashes removed; an open quote leaves it unread
          j = i + 2; dash = 0
          if (substr(line, j, 1) == "-") { dash = 1; j++ }
          while (substr(line, j, 1) ~ /[ \t]/) j++
          w = ""; bad = 0
          while (j <= L) {
            d = substr(line, j, 1)
            if (d ~ /[ \t;&|()<>]/) break
            if (d == "\\") { if (j == L) { bad = 1; break }; w = w substr(line, j + 1, 1); j += 2; continue }
            # an unquoted $ or ` starts a unit the shell reads whole ($'..' $".." $( ) ${ } `..`), with escapes and
            # nesting this reader does not follow: leave the delimiter unread
            if (d == "$" || d == "`") { bad = 1; break }
            if (d == SQ || d == DQ) {
              k = (d == SQ) ? index(substr(line, j + 1), SQ) : 0
              if (d == SQ) { if (!k) { bad = 1; break }; w = w substr(line, j + 1, k - 1); j += k + 1; continue }
              for (k = j + 1; k <= L && substr(line, k, 1) != DQ; k++) {
                if (substr(line, k, 1) == "\\" && substr(line, k + 1, 1) ~ /[\\"$`]/) k++
                else if (substr(line, k, 1) ~ /[$`]/) { bad = 1; break }   # $( ) and `..` in "..": the same
                w = w substr(line, k, 1)
              }
              if (bad || k > L) { bad = 1; break }
              j = k + 1; continue
            }
            w = w d; j++
          }
          if (!bad && w != "") { hdcount++; hd[hdcount] = w; hddash[hdcount] = dash; i = j; continue }
          i += 2; continue
        }
        # >| >! (zsh) >& <& go on as one redirect, &> starts one: their | ! & end no command (an escaped > is none)
        if (((c == "|" || c == "!") && prev(i) == ">") || (c == "&" && (prev(i) ~ /[<>]/ || substr(line, i + 1, 1) == ">"))) {
          if (rd && c == "&" && prev(i) != ">") { if (tgt == 2) out = out "\n"; tgt = 0 }
          i++; continue
        }
        if (keep && c ~ /[;&|()]/) { out = out "\n"; i++; continue }   # a separator outside quotes ends a command
        if (rd) {   # only the word after a > outside quotes, one per line (2>&1: the target is 1)
          if (c == ">") { if (tgt == 2) out = out "\n"; tgt = 1 }
          else if (c ~ /[ \t;&|()<]/) { if (tgt == 2) out = out "\n"; if (c != " " && c != "\t") tgt = 0; else if (tgt == 2) tgt = 0 }
          else if (tgt >= 1) { tgt = 2; out = out c }
          i++; continue
        }
        out = out c; i++
      }
      if (rd && tgt == 2 && !cont && inq == "") { out = out "\n"; tgt = 0 }
      # a line is a command, unless it continues: backslash-newline joins the words (the shell drops both), a newline
      # inside an open quote is part of the quoted text
      out = out (cont ? "" : (inq != "" ? " " : "\n"))
      joined = cont; jc = (L > 1 ? prev(L) : " ")
      if (hdcount > 0 && hdi == 0 && !cont && inq == "") hdi = 1   # the bodies start after the whole command line
      if (pr) printf "%s", out; out = ""
    }
    END { if (pr) printf "%s\n", out }'
}

if [ "$PARSED" = "1" ]; then
  TEXT="$(printf '%s\n' "$CMD" | scan_command)"
  KEEP="$(printf '%s\n' "$CMD" | scan_command keep)"
  REDIR="$(printf '%s\n' "$CMD" | scan_command redir)"   # the targets of > outside quotes, one per line
else
  TEXT="$IN"
  KEEP="$(printf '%s' "$IN" | sed 's/.*"command"[[:space:]]*:[[:space:]]*"//' | awk '{ gsub(/[;&|()]/, "\n"); print }')"
  REDIR="$(printf '%s\n' "$KEEP" | sed -n 's/.*>[[:space:]]*//p')"
fi
# simple commands, one per line, without leading assignments, wrappers (sudo, env, command, exec, nohup, time) and the
# shell words that put a command after them (if then else elif do while until ! {); the command name is the bare name
# the shell finds (/bin/rm, 'rm', zsh's =rm, "/usr/bin/psql" are rm and psql), so every check that starts at ^rm sees it
segments() { awk '
  BEGIN { sq = "\047"; dq = "\042" }
  { s = $0
    while (1) {
      sub(/^[ \t]+/, "", s)
      w = ""; q = ""; n = length(s)   # the first word, quotes kept, up to a blank outside quotes
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (q == "") { if (c ~ /[ \t]/) break; if (c == sq || c == dq) q = c } else if (c == q) q = ""
        w = w c
      }
      rest = substr(s, i)
      if (rest != "" && w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { s = rest; continue }
      base = w; gsub(/["\047]/, "", base); sub(/^=/, "", base); sub(/^.*\//, "", base)   # zsh: =rm is the path of rm
      if (rest != "" && base ~ /^(sudo|env|command|exec|nohup|time|if|then|else|elif|do|while|until|!|\{)$/) { s = rest; continue }
      print base rest; break
    } }'; }
SEGS="$(printf '%s\n' "$KEEP" | segments)"
# unquoted: the same lines with every quote taken out, as the shell does to a word (.git''hooks is .githooks)
unquoted() { tr -d "\"'"; }

GIT='(^|[^[:alnum:]_.-])git[[:space:]]'   # the word git (not lazygit, not .github), followed by a space
match() { printf '%s' "$TEXT" | grep -Eq "$1"; }
imatch() { printf '%s' "$TEXT" | grep -Eiq "$1"; }   # case-insensitive, for git config keys (git reads them in any case)
seg()   { printf '%s\n' "$SEGS" | grep -E "$1"; }   # the simple commands that match <regex>

# Hooks switched off for one command (core.hooksPath override) is a bypass, with ONE exception: review roles
# (slickfab) fetch and check out a foreign PR with the hooks off so its hooks never run. Allowed is only the literal
# line `git -c core.hooksPath=/dev/null <read-only subcommand> <plain words>` (one space between words, no quote, $, \,
# variable or other option), several joined by " && ". No -u/--u/--r/--e/--t/-c/--c word for fetch, clone and ls-remote:
# options that run a program (--upload-pack, --receive-pack, --exec), take a template, or store config in the clone,
# also as git's unambiguous prefixes. Beyond that, the options are an ALLOWLIST per subcommand (see OK[] below): every
# word that starts with - must be listed for the subcommand as the exact whole word, else blocked (so --output=<file>,
# --out, --ext-diff, --textconv, --filters, --no-index, --separate-git-dir, --pathspec-from-file ... never pass, and an
# option nobody thought of is blocked too). Words after "--" are paths and must not start with -. diff takes no
# absolute, ~ or .. path (git would then read arbitrary files like --no-index). worktree only add, list, remove, prune.
# The destination of worktree add/remove and clone (git writes the foreign revision there: ~/.config/git/config or
# .claude/settings.json would be code execution) is ONE plain relative component, [A-Za-z0-9_][A-Za-z0-9._-]*, or the
# review worktree names .slickfab-review-* / .slickfab-verify-*: no slash, no ~, no leading dot (.claude .codex .git
# .config ...). worktree remove takes only those two names (git finds the worktree by path suffix, so a plain name could
# remove one elsewhere). clone without a directory word is judged by the name git derives from the URL (last component,
# trailing / and .git cut off). No --force for fetch, checkout, switch (overwrites a branch, discards local changes).
# Option values (--depth N, -b NAME) are not positional words; --depth=N is not on the list (only the separate form).
# It is checked on the raw command, not on what the scans leave of it.
hookspath_bare() {
  [ "$PARSED" = "1" ] || return 1
  printf '%s\n' "$CMD" | sed "s/$(printf '\r')\$//" | awk '
    BEGIN { re = "^git -c core[.]hooksPath=/dev/null (fetch|clone|checkout|switch|worktree|status|log|diff|show|ls-files|ls-remote|rev-parse|cat-file|merge-base)( [A-Za-z0-9._/@:+=,-]+)*$"
      # allowed options per subcommand (exact words, each space-delimited); what a review role needs, nothing that
      # writes a file or starts a program. A word is listed only if the forms of the review roles use it.
      OK["status"]    = " --short -s --branch -b --porcelain "
      OK["log"]       = " --oneline --stat --name-only --name-status --numstat --shortstat --graph --decorate --no-decorate --no-color --abbrev-commit --first-parent --no-merges --merges --reverse --follow -n -p -C -M "
      OK["diff"]      = " --quiet --exit-code --stat --name-only --name-status --numstat --shortstat --summary --cached --staged --no-color -p -C -M "
      OK["show"]      = " --stat --name-only --name-status --numstat --shortstat --summary --oneline --no-color --abbrev-commit -s -p -C -M "
      OK["rev-parse"] = " --show-toplevel --abbrev-ref --short --verify --quiet --is-inside-work-tree "
      OK["ls-files"]  = " -c -o -m -d -s --cached --others --modified --deleted --stage --exclude-standard --full-name "
      OK["cat-file"]  = " -p -t -s -e "
      OK["merge-base"] = " --is-ancestor --all "
      OK["fetch"]     = " --depth --no-tags --tags --quiet -q --prune -p --all "
      OK["clone"]     = " --depth --quiet -q --single-branch --no-tags --no-checkout -n -b --no-local "
      OK["ls-remote"] = " --heads --tags --refs --quiet -q "
      OK["checkout"]  = " --detach --quiet -q "
      OK["switch"]    = " --detach --quiet -q "
      OK["worktree"]  = " --detach --force -f --quiet -q --porcelain --dry-run -n -v --no-checkout " }
    { n = split($0, P, " && ")
      for (i = 1; i <= n; i++) {
        split(P[i], W, " ")
        # one optional `-C <plain path>` right after the override, read-only subcommands only:
        # no colon (so no ::), no .. segment, no second -C, no --git-dir/--work-tree; the rest is checked as a bare form
        if (W[4] == "-C") {
          pth = W[5]
          if (index(P[i], "git -c core.hooksPath=/dev/null -C ") != 1 || P[i] ~ /  /) bad = 1
          if (pth !~ /^[A-Za-z0-9._\/@+=,][A-Za-z0-9._\/@+=,-]*$/ || ("/" pth "/") ~ /\/[.][.]\//) bad = 1
          if (W[6] !~ /^(status|log|diff|show|rev-parse|ls-files|cat-file|merge-base)$/) bad = 1
          for (j = 6; j in W; j++) if (W[j] ~ /^(-C|--git-dir|--work-tree)/) bad = 1
          P[i] = W[1] " " W[2] " " W[3]
          for (j = 6; j in W; j++) P[i] = P[i] " " W[j]
          split(P[i], W, " ")
        }
        if (P[i] !~ re || P[i] ~ /::/) bad = 1   # <helper>::<address> runs git-remote-<helper> from PATH
        if (W[4] == "fetch" || W[4] == "clone" || W[4] == "ls-remote")   # -u/-c also bundled (-lu, -nc)
          for (j = 5; j in W; j++) {
            if (W[j] ~ /^(-[A-Za-z]*[uc]|--u|--r|--e|--t|--c)/) bad = 1
            # a colon before any slash is a URL scheme (git-remote-<scheme> from PATH) or host:path (ssh from PATH)
            if (W[j] ~ /^[^\/]*:/ && W[j] !~ /^https:\/\//) bad = 1
            if (W[j] ~ /^[+]/) bad = 1   # a refspec with + forces the update like --force (overwrites a local branch)
          }
        # option allowlist: every word that starts with - must be listed for the subcommand, as the exact whole word
        # (so no --opt=value, no abbreviation); after "--" a word starting with - is blocked too
        after = 0
        for (j = 5; j in W; j++) {
          if (!after && W[j] == "--") { after = 1; continue }
          if (W[j] !~ /^-/) {
            # diff reads any file when a path lies outside the repository (--no-index by itself)
            if (W[4] == "diff" && (W[j] ~ /^[\/~]/ || ("/" W[j] "/") ~ /\/[.][.]\//)) bad = 1
            continue
          }
          if (after || index(OK[W[4]], " " W[j] " ") == 0 && !(W[4] == "log" && W[j] ~ /^-[0-9]+$/)) bad = 1
        }
        if (W[4] == "worktree" && W[5] !~ /^(add|list|remove|prune)$/) bad = 1   # not move (relocates), lock, repair
        # destination: git writes the content of the revision there, so it must be ONE plain relative component (no slash, no
        # leading dot) or the review worktree name .slickfab-review-*; clone also names it from the URL when none is given
        if ((W[4] == "worktree" && (W[5] == "add" || W[5] == "remove")) || W[4] == "clone") {
          np = 0; delete POS
          for (j = (W[4] == "clone" ? 5 : 6); j in W; j++) {
            if (W[4] == "clone" && (W[j] == "--depth" || W[j] == "-b")) { j++; continue }   # the value is no positional
            if (W[j] ~ /^-/) continue
            POS[++np] = W[j]
          }
          if (W[4] == "clone") {
            if (np < 1 || np > 2) bad = 1
            dest = POS[2]
            if (np == 1) { dest = POS[1]; sub(/\/+$/, "", dest); sub(/^.*\//, "", dest); sub(/[.]git$/, "", dest) }
          } else {
            if (np < 1 || (W[5] == "remove" && np > 1)) bad = 1
            dest = POS[1]
          }
          review = (dest ~ /^[.]slickfab-(review|verify)-[A-Za-z0-9._-]*$/)
          if (dest !~ /^[A-Za-z0-9_][A-Za-z0-9._-]*$/ && !review) bad = 1
          if (W[4] == "worktree" && W[5] == "remove" && !review) bad = 1   # git finds the worktree by path suffix
        }
      } }
    END { exit (NR != 1 || bad) }'
}
# Everything else that carries the key, in any spelling: on a copy of the raw command with backslash-newline joined and
# every backslash, quote and $ deleted (so core.hooks\Path or 'core.hooks'Path is core.hooksPath), the key next to
# -c / --config / --config-env or in a GIT_CONFIG_* assignment; and $'..' / $".." (hex or octal escapes cannot be read)
# on a line with such an option or variable. A commit message that merely mentions the key is none of these.
hookspath_override() {
  RAW="$IN"; [ "$PARSED" = "1" ] && RAW="$CMD"
  NORM="$(printf '%s\n' "$RAW" | sed -e ':a' -e '/\\$/{' -e 'N' -e 's/\\\n//' -e 'ba' -e '}' -e "s/[\\\\'\"\$]//g")"
  imatch 'core\.hookspath=' && return 0
  # -c also bundled (-nc), --config also abbreviated (--conf): git takes both, and clone writes the key into the clone
  printf '%s\n' "$NORM" | grep -Eiq '(^|[[:space:]])(-[a-z]*c|--c[a-z-]*)[[:space:]=]*core\.hookspath' && return 0
  printf '%s\n' "$NORM" | grep -Eiq 'GIT_CONFIG_[A-Z0-9_]*=.*core\.hookspath' && return 0
  printf '%s\n' "$RAW" | grep -Eq "[\$]['\"]" && printf '%s\n' "$NORM" | grep -Eq '(^|[[:space:]])(-c|--config)|GIT_CONFIG_' && return 0
  return 1
}

WHAT=""
if   match "${GIT}[^|;&]*--no-ver[a-z]*";                                           then WHAT="--no-verify"
elif match "${GIT}[^|;&]*commit[^|;&]*[[:space:]]-[a-zA-Z]*n";                      then WHAT="git commit -n (= --no-verify)"
elif match 'SLICKRAILS_SKIP=';                                                      then WHAT="SLICKRAILS_SKIP"
elif ! hookspath_bare && hookspath_override;                                        then WHAT="core.hooksPath override"
elif imatch "${GIT}[^|;&]*config[^|;&]*--unset(-all)?[^|;&]*core\\.hooksPath";      then WHAT="unsetting core.hooksPath"
elif imatch "${GIT}[^|;&]*config[^|;&]*core\\.hooksPath[[:space:]]+[^[:space:]&|;]" \
     && ! imatch 'core\.hooksPath[[:space:]]+(\./)?\.githooks/?([[:space:]&|;]|$)'; then WHAT="redirecting core.hooksPath"
fi

if [ -n "$WHAT" ] && [ "$BYPASS_OK" = "0" ]; then
  dep_finish
  {
    echo "slickrails: blocked — this command bypasses the git hooks ($WHAT)."
    echo "Fix what the hook complains about instead. If a human decided to bypass on purpose, they start the"
    echo "session with SLICKRAILS_ALLOW_BYPASS=1 in the environment and give the reason in the commit message."
  } >&2
  leave 2
fi

# Git output and revision paths use whole arguments from the quote-keeping scan.
git_write_paths() {
  ENVRELOC=0; match 'GIT_(DIR|WORK_TREE|COMMON_DIR|INDEX_FILE)=' && ENVRELOC=1
  seg "^['\"]?([^[:space:]'\"]*/)?git['\"]?[[:space:]]" | awk -v root="$ROOT" -v envreloc="$ENVRELOC" '
    BEGIN { sq = "\047"; dq = "\042"; git = "GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false --no-pager --literal-pathspecs " }
    function shellquote(s) { gsub(sq, sq dq sq dq sq, s); return sq s sq }
    function list_paths(cmd, path) {
      cmd = cmd " 2>/dev/null"
      while ((cmd | getline path) > 0) { sub(/^"/, "", path); sub(/"$/, "", path); print path }
      close(cmd)
    }
    {
      n = 0; word = quote = ""; started = 0
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (quote != "") {
          if (c == quote) { quote = ""; continue }
          if (quote == dq && c == "\\" && substr($0, i+1, 1) ~ /["\\$`]/) c = substr($0, ++i, 1)
        } else {
          if (c ~ /[[:space:]]/) {
            if (started) args[++n] = word
            word = ""; started = 0; continue
          }
          started = 1
          if (c == sq || c == dq) { quote = c; continue }
        }
        word = word c
      }
      if (started && quote == "") args[++n] = word

      relocated = envreloc   # GIT_DIR=/GIT_WORK_TREE= in front of git relocate it like -C (the scan drops them)
      for (i = 2; i <= n && args[i] ~ /^-/; i++) {
        if (args[i] ~ /^(-C$|--(git-dir|work-tree)(=|$))/) relocated = 1
        if (args[i] ~ /^(-C|-c|--git-dir|--work-tree|--namespace|--config-env)$/) i++
      }
      if (i > n) next
      cmd = args[i++]
      for (j = i; j <= n && args[j] != "--"; j++) {
        word = opt = args[j]; sub(/=.*/, "", opt)
        if ((opt ~ /^--o/ && index("--output", opt) == 1) || (cmd == "archive" && word ~ /^-v*o/)) {
          if (relocated) { print ".githooks"; next }
          sub(/^(--[^=]*=?|-v*o)/, "", word)
          if (word == "" && opt == args[j] && j < n) word = args[++j]
          if (word == "") continue
          sub(/(\/+\.?)+$/, "", word)
          print word; print word "/hooks"   # the Git directory is a parent of its hooks
          if (word ~ /^(\.\/)*\.?$/ || index(root "/", word "/") == 1) print ".githooks"
          else list_paths(git "ls-files -co -- " shellquote(word))
        } else if (word ~ /^(-S|-G|--grep|--author|--committer|--since|--until|--after|--before|--max-count|--skip)$/) j++
      }
      if (cmd != "checkout" && cmd != "restore") next

      paths = literal = rev = ""; has_rev = after_dash = 0; indirect = relocated
      for (; i <= n; i++) {
        word = args[i]
        if (!after_dash && word == "--") {
          if (cmd == "checkout" && !has_rev) break   # paths from the index
          after_dash = 1
        } else if (!after_dash && word ~ /^-./) {
          opt = word; sub(/=.*/, "", opt)
          if (cmd == "restore" && ((opt ~ /^--so/ && index("--source", opt) == 1) || word ~ /^-[qSWmp]*s/)) {
            has_rev = 1
            rev = word; sub(/^(--[^=]*=?|-[qSWmp]*s)/, "", rev)
            if (word == opt && rev == "") rev = args[++i]
          } else if (cmd == "checkout" && word ~ /^(-[qfm]*[bB]|--orphan($|=))/) break
          else if (opt ~ /^--no-ov/ && index("--no-overlay", opt) == 1) indirect = 1
          else if (opt ~ /^--pathspec-fr/ && index("--pathspec-from-file", opt) == 1) {
            indirect = 1
            if (word == opt) i++
          } else if (word == "--conflict") i++
        } else if (cmd == "checkout" && !has_rev) {
          rev = word; has_rev = 1
        } else {
          if (word ~ /^(\.\/+)*\.?\/?$/ || word ~ /^:/ || word ~ /[*?[$`\\]/ || word ~ /(^|\/)\.\.(\/|$)/) indirect = 1
          sub(/\/+$/, "", word)
          if (word ~ /(^|\/)\.git$/) word = word "/hooks"
          paths = paths word "\n"
          literal = literal " " shellquote(word)
        }
      }
      if (!has_rev) next
      if (indirect) print ".githooks"   # the selection could include any guardrail
      else if (literal != "") {
        printf "%s", paths
        # A plain directory can contain protected files in the source tree or the current index.
        list_paths(git "ls-tree -r --name-only --end-of-options " shellquote(rev) " --" literal)
        if (cmd == "restore") list_paths(git "ls-files --" literal)
      }
    }'
}

# writing to a guardrail file: a writing command, Git write target, or redirect that names one
if [ "$BYPASS_OK" = "0" ]; then
  # (each as written and with its quotes taken out: a path split by quotes is the same path)
  WRITES="$(seg '^((rm|mv|cp|tee|truncate|chmod|chown|ln|install|dd|unlink)[[:space:]]|sed[[:space:]].*-i|perl[[:space:]].*-[a-zA-Z]*i)')"
  if printf '%s\n%s\n' "$WRITES" "$REDIR" | normpath | grep -Eq "$GUARD_WORD" \
     || printf '%s\n%s\n' "$WRITES" "$REDIR" | unquoted | normpath | grep -Eq "$GUARD_WORD" \
     || git_write_paths | normpath | sed 's#/*$##' | grep -Eq "$GUARD_PATH|(^|/)\.(slickrails|claude|codex)$"; then
    block_guardrails "the target of this command"
  fi
fi

# commands that lose uncommitted work, history or data
# discards_all: a git checkout/restore of everything, judged per simple command (quoted text is already gone from
# TEXT, so its separators are real): --staged/-S alone only unstages, with --worktree/-W it discards too
discards_all() {
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*(checkout|restore).*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -Ev "[[:space:]](--staged|-[a-zA-Z]*S[a-zA-Z]*)([[:space:]]|\$)" | grep -q . && return 0
  printf '%s\n' "$TEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' \
    | grep -E "${GIT}.*restore.*[[:space:]](\\.|:/|\\*)([[:space:]]|\$)" \
    | grep -E "[[:space:]](--worktree|-[a-zA-Z]*W[a-zA-Z]*)([[:space:]]|\$)" | grep -q .
}
# (matched on the rm command with its quotes taken out: "$HOME"/ and "$HOME"/* are $HOME/ and $HOME/*)
DANGER_TARGET="[[:space:]](/|/\\*|~|~/|~/\\*|\\\$HOME|\\\$\\{HOME\\}|\\\$HOME/\\*?|\\\$\\{HOME\\}/\\*?|\\.|\\./|\\./\\*|\\.\\.|\\.\\./|\\*|\\.git|\\./\\.git)/?([[:space:]]|\$)"
DB_RESET='migrate:(fresh|reset|refresh)|db:(drop|reset)|prisma[[:space:]]+migrate[[:space:]]+reset|--force-reset|manage\.py[[:space:]]+(flush|reset_db)|(^|[[:space:]/])dropdb[[:space:]]'
# destroys: WHAT = what in TEXT and SEGS loses work or data (empty if nothing). GIT says where git may stand, DB_FIRST
# which lines count for a database reset (every line here, only a known runner in the safety net below)
DB_FIRST=''
destroys() {
WHAT=""
if   match "${GIT}[^|;&]*reset[^|;&]*--hard";                                       then WHAT="git reset --hard"
elif match "${GIT}[^|;&]*clean[^|;&]*[[:space:]](-[a-zA-Z]*f|--force)";             then WHAT="git clean -f"
elif match "${GIT}[^|;&]*push[^|;&]*[[:space:]](--force|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|\$)"; then
  WHAT="git push --force (use --force-with-lease)"
elif match "${GIT}[^|;&]*push[^|;&]*(--force-with-lease|--force-if-includes|[[:space:]]\\+[^[:space:]])" \
     && match "${GIT}[^|;&]*push[^|;&]*[[:space:]:+](main|master)([[:space:]]|\$)"; then WHAT="a forced push onto main"
elif discards_all; then
  WHAT="discarding every uncommitted change"
elif seg '^rm[[:space:]]' | grep -E '[[:space:]](-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]|$)' \
     | tr -d "\"'" | grep -Eq "$DANGER_TARGET";                                                   then WHAT="rm -r on a root, home or repository folder"
elif printf '%s' "$TEXT" | grep -E "$DB_FIRST" | grep -Eq "$DB_RESET";            then WHAT="a database reset"
elif seg '^(psql|mysql|mariadb|sqlite3|mongosh|sqlcmd|clickhouse-client)[[:space:]]' \
     | grep -Eiq 'drop[[:space:]]+(database|table|schema)|truncate[[:space:]]';     then WHAT="DROP/TRUNCATE on a database"
fi
}
destroys

if [ -n "$WHAT" ] && [ "$DESTROY_OK" = "0" ]; then
  dep_finish
  {
    echo "slickrails: blocked — this command can destroy work or data ($WHAT)."
    echo "Find a reversible way (a new commit, git stash, --force-with-lease, a migration that can be rolled back)."
    echo "If it is really meant, the human runs it themselves (Claude Code: ! <command>) or starts the session"
    echo "with SLICKRAILS_ALLOW_DESTRUCTIVE=1."
  } >&2
  leave 2
fi

# Safety net for heredocs: the lines the scan took as heredoc bodies still go through the critical and the destructive
# checks, read as commands. A delimiter the scan reads wrong (where the shell opens no heredoc, or ends it elsewhere)
# then hides nothing that matters. Only a command counts (the command name first, wrappers and assignments skipped,
# a line split at ; & | ( ) like a command line), so prose that mentions one ("Why: git push --force was wrong")
# passes; a body that holds the command itself as text is blocked, and the way out is a file instead of a heredoc. A
# database reset counts only behind a known runner (npx prisma migrate reset, not "we ran prisma migrate reset").
# Bodies inside bodies are read too.
heredoc_net() {
  [ "$PARSED" = "1" ] || return 1
  NB="$(printf '%s\n' "$CMD" | scan_command body)"; NKEEP=""; NREDIR=""; NTEXT=""; n=0
  while [ -n "$NB" ] && [ "$n" -lt 4 ]; do
    NKEEP="$NKEEP
$(printf '%s\n' "$NB" | scan_command keep)"
    NTEXT="$NTEXT
$(printf '%s\n' "$NB" | scan_command)"
    NREDIR="$NREDIR
$(printf '%s\n' "$NB" | scan_command redir)"
    NB="$(printf '%s\n' "$NB" | scan_command body)"; n=$((n + 1))
  done
  [ -n "$NKEEP" ] || return 1
  NSEGS="$(printf '%s\n' "$NKEEP" | segments)"
  # two kinds, each with its own way out, both always checked: NETBY a bypass (SLICKRAILS_ALLOW_BYPASS), NETDE a
  # destructive command (SLICKRAILS_ALLOW_DESTRUCTIVE); a hit of one kind never ends the check of the other
  NETBY=""; NETDE=""
  # an assignment of SLICKRAILS_SKIP in front of a command, or exported
  if printf '%s\n' "$NKEEP" | awk '{ sub(/^[ \t]+/, ""); w = $1
       if (w ~ /^SLICKRAILS_SKIP=/ || ((w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w ~ /^(export|env|sudo|declare|typeset|readonly|local)$/) && $0 ~ /SLICKRAILS_SKIP=/)) f = 1 }
       END { exit !f }'; then NETBY="SLICKRAILS_SKIP"
  elif printf '%s\n' "$NSEGS" | grep -Eq '^git[[:space:]].*--no-ver[a-z]*'; then NETBY="--no-verify"
  elif printf '%s\n' "$NSEGS" | grep -Eq '^git[[:space:]].*commit.*[[:space:]]-[a-zA-Z]*n'; then NETBY="git commit -n (= --no-verify)"
  elif printf '%s\n' "$NSEGS" | grep -Eiq '^git[[:space:]].*(-[a-z]*c|--c[a-z-]*)[[:space:]=]*core\.hookspath|^git[[:space:]].*config.*core\.hookspath' \
       || printf '%s\n' "$NKEEP" | grep -Eiq 'GIT_CONFIG_[A-Z0-9_]*=.*core\.hookspath'; then NETBY="core.hooksPath"
  else
    NW="$(printf '%s\n' "$NSEGS" | grep -E '^((rm|mv|cp|tee|truncate|chmod|chown|ln|install|dd|unlink)[[:space:]]|sed[[:space:]].*-i|perl[[:space:]].*-[a-zA-Z]*i)')"
    if printf '%s\n%s\n' "$NW" "$NREDIR" | normpath | grep -Eq "$GUARD_WORD|(^|[[:space:]/])\.git/config([[:space:]]|\$)" \
       || printf '%s\n%s\n' "$NW" "$NREDIR" | unquoted | normpath | grep -Eq "$GUARD_WORD|(^|[[:space:]/])\.git/config([[:space:]]|\$)"; then
      NETBY="writing a guardrail file or .git/config"
    fi
  fi
  # the destructive checks, on the body's commands: git must be the command name, quoted text is out as in TEXT
  S_TEXT="$TEXT"; S_SEGS="$SEGS"; S_GIT="$GIT"
  TEXT="$(printf '%s\n' "$NTEXT" | awk '{ gsub(/[;&|()]/, "\n"); print }' | segments)"; SEGS="$NSEGS"; GIT='^git[[:space:]]'
  DB_FIRST='^(npx|pnpx|bunx|npm|pnpm|yarn|bun|deno|php|artisan|sail|rails|rake|bundle|python[0-9.]*|manage\.py|prisma|dropdb)([[:space:]]|$)'
  destroys
  TEXT="$S_TEXT"; SEGS="$S_SEGS"; GIT="$S_GIT"; DB_FIRST=''
  NETDE="$WHAT"
  # a forced push onto main, also with --force-with-lease, --mirror or a +refspec
  if [ -z "$NETDE" ] && printf '%s\n' "$NSEGS" | grep -E '^git[[:space:]].*push' \
       | grep -E '[[:space:]](--force|-[a-zA-Z]*f[a-zA-Z]*|--force-with-lease[^[:space:]]*|--force-if-includes|--mirror)([[:space:]]|$)|[[:space:]]\+[^[:space:]]' \
       | grep -Eq '[[:space:]:+/](main|master)([[:space:]]|$)'; then NETDE="a forced push onto main"; fi
  return 0
}
NETBY=""; NETDE=""; NETWHAT=""; heredoc_net
if [ -n "$NETBY" ] && [ "$BYPASS_OK" = "0" ]; then NETWHAT="$NETBY"
elif [ -n "$NETDE" ] && [ "$DESTROY_OK" = "0" ]; then NETWHAT="$NETDE"
fi
if [ -n "$NETWHAT" ]; then
  dep_finish
  {
    echo "slickrails: blocked — a heredoc body holds a command the guard does not let through ($NETWHAT)."
    echo "The guard reads heredoc bodies as commands too, in case the shell ends the heredoc elsewhere. If the body is"
    echo "only text (a commit message, a note), write it to a file first and pass the file (git commit -F <file>)."
  } >&2
  leave 2
fi

leave 0
