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
# of a pipeline too, e.g. `printf | grep -q`)
leave() {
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
  dollar_quote && printf '%s\n' "$NORM" | grep -Eq '(^|[[:space:]])(-c|--config)|GIT_CONFIG_' && return 0
  return 1
}
# dollar_quote: the raw command may hold a $'..' or $"..": a $ right before a quote that the shell reads as one. A $
# inside single quotes, or one that ends a double-quoted text ('done$', "foo$"), is a plain character, not one. Where
# the quotes cannot be followed with certainty (a heredoc, a comment, a backtick, "$( )", an open quote at the end),
# any $ before a quote counts, as before.
dollar_quote() {
  printf '%s\n' "$RAW" | grep -Eq "[\$]['\"]" || return 1
  [ "$PARSED" = "1" ] || return 0   # the raw JSON (no jq, no node): its quotes are not the command's
  printf '%s\n' "$RAW" | grep -Eq '<<|#|`' && return 0
  printf '%s\n' "$RAW" | awk -v sq="'" '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      q = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == sq) { if (c == sq) q = ""; continue }
        if (c == "\\") { i++; continue }
        if (q == "\"") {
          if (bd > 0) {   # inside "${ }": bash reads $'..' there (extquote), so any quote in it cannot be followed
            if (c == sq || c == "\"") exit 0
            if (c == "$" && substr(s, i + 1, 1) == "{") { bd++; i++ }
            else if (c == "}") bd--
            continue
          }
          if (c == "\"") q = ""
          else if (c == "$" && substr(s, i + 1, 1) == "(") exit 0   # a command inside "$( )" has quotes of its own
          else if (c == "$" && substr(s, i + 1, 1) == "{") { bd = 1; i++ }
          continue
        }
        if (c == "$" && (substr(s, i + 1, 1) == sq || substr(s, i + 1, 1) == "\"")) exit 0
        if (c == sq || c == "\"") q = c
      }
      exit (q == "" ? 1 : 0)
    }'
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
  CDSEEN=0; seg '^(cd|pushd|popd)([[:space:]]|$)' >/dev/null && CDSEEN=1   # a relative -C then means another folder
  PSENV=0; match 'GIT_(ICASE|GLOB|NOGLOB)_PATHSPECS=' && PSENV=1   # git then matches other files than the listing
  seg "^['\"]?([^[:space:]'\"]*/)?git['\"]?[[:space:]]" | awk -v root="$ROOT" -v envreloc="$ENVRELOC" -v cdseen="$CDSEEN" -v psenv="$PSENV" '
    BEGIN { sq = "\047"; dq = "\042"; git = "GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false --no-pager --literal-pathspecs " }
    function shellquote(s) { gsub(sq, sq dq sq dq sq, s); return sq s sq }
    function count_lines(cmd, l, k) {
      cmd = cmd " 2>/dev/null"
      while ((cmd | getline l) > 0) k++
      close(cmd)
      return k
    }
    function list_paths(cmd, path, k) {
      cmd = cmd " 2>/dev/null"
      while ((cmd | getline path) > 0) { sub(/^"/, "", path); sub(/"$/, "", path); print path; k++ }
      close(cmd)
      return k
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
      # cdir: the folder the -C options lead to, when only plain -C words relocate git; else dirbad (cannot be followed)
      cdir = ""; dirbad = envreloc || psenv
      for (i = 2; i <= n && args[i] ~ /^-/; i++) {
        if (args[i] ~ /^(-C$|--(git-dir|work-tree)(=|$))/) relocated = 1
        if (args[i] ~ /^--(git-dir|work-tree)(=|$)/) dirbad = 1
        if (args[i] == "-C") {
          v = args[i + 1]
          if (v == "" || v ~ /[$`~*?[\\]/ || (v !~ /^\// && cdseen)) dirbad = 1
          else cdir = (v ~ /^\// || cdir == "") ? v : cdir "/" v
        }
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

      paths = literal = rev = ""; has_rev = after_dash = m = 0; indirect = 0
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
          if (relocated && word ~ /^\//) indirect = 1   # an absolute path from another folder: not followed
          sub(/\/+$/, "", word)
          if (word ~ /(^|\/)\.git$/) word = word "/hooks"
          paths = paths word "\n"
          literal = literal " " shellquote(word); lit[++m] = word
        }
      }
      if (!has_rev) next
      # relocated (-C, --git-dir, --work-tree, GIT_DIR=...): only plain -C words can be followed. A switch of the whole
      # tree is judged as without -C when its word is a commit in the -C folder (a brace word or a file name that git
      # would restore from the index is not); each named path is listed there, by its name from the top of the tree,
      # and one that lists nothing (a word the shell or git reads differently) cannot be judged
      if (relocated && (dirbad || cdir == "")) indirect = 1
      if (indirect) { print ".githooks"; next }   # the selection could include any guardrail
      if (relocated) {
        g = "GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -C " shellquote(cdir) " -c core.fsmonitor=false --no-pager --literal-pathspecs "
        if (literal == "") {
          if (!count_lines(g "rev-parse --verify --quiet " shellquote(rev "^{commit}"))) print ".githooks"
          next
        }
        printf "%s", paths
        for (p = 1; p <= m; p++) {
          k = list_paths(g "ls-tree -r --full-name --name-only --end-of-options " shellquote(rev) " -- " shellquote(lit[p]))
          if (cmd == "restore") k += list_paths(g "ls-files --full-name -- " shellquote(lit[p]))
          if (!k) { print ".githooks"; break }   # nothing listed for this path: cannot be judged
        }
      } else if (literal != "") {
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

# installing a package by name: does it exist, and is it older than a few weeks? (dep-check.sh, next to this script;
# it fails open, and a crash of it does not block). Its notes (not checked, check the spelling) come on its stdout and
# go out with the guard's own; a block reason comes on its stderr.
DEP_CHECK="$(dirname "$0")/dep-check.sh"
if [ -f "$DEP_CHECK" ] && seg "^['\"]?([^[:space:]'\"]*/)?(npm|pnpm|yarn|bun|(pip|python)(3(\.[0-9]+)*)?|uv|poetry|composer|php)['\"]?[[:space:]]" >/dev/null; then
  DEP_RC=0; DEP_NOTES="$(printf '%s\n' "$SEGS" | sh "$DEP_CHECK")" || DEP_RC=$?
  [ -n "$DEP_NOTES" ] && hint "$DEP_NOTES"
  [ "$DEP_RC" = "2" ] && leave 2
  [ "$DEP_RC" = "3" ] && hint_once nocurl "curl not found in the hook PATH — the package check is off, installs are not checked. Install curl."
fi

leave 0
