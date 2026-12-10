#!/bin/sh
# slickrails installer — pulls the slickrails standard into a repo.
#
#   sh <kit>/install.sh [target-dir] [--lang de] [--agent claude|codex|both] [--review auto|claude|codex|off]
#                    [--github-review] [--status-mod] [--with-architecture] [--verbose]  # install/update (idempotent)
#   sh <kit>/install.sh doctor                     # check the environment
#   sh <kit>/install.sh version                    # print the kit version
#
# Existing files in the target are NEVER overwritten (divergent updates land
# as *.slickrails-new next to the original), so project-specific tweaks survive.

set -eu

KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
say()  { printf '%s\n' "slickrails: $*"; }
warn() { printf '%s\n' "slickrails: WARN — $*" >&2; }

doctor_git() { git --no-pager -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }

doctor_checkout_changes() (
  BASE_OID="$1"
  FILEMODE="$(doctor_git config --get --bool --default true core.fileMode)" || return 1
  SYMLINKS="$(doctor_git config --get --bool --default true core.symlinks)" || return 1
  ENTRIES="$(mktemp "${TMPDIR:-/tmp}/slickrails-doctor.XXXXXX")" || return 1
  trap 'rm -f "$ENTRIES"' EXIT

  # Include both sides so that deleted and untracked paths are compared. Keep names NUL-delimited
  # until the comparison is complete, and check enumeration errors before consuming the list.
  doctor_git ls-tree -r --name-only -z "$BASE_OID" -- .githooks .slickrails/config.sh > "$ENTRIES" || return 1
  if [ -e .githooks ] || [ -L .githooks ]; then
    find .githooks ! -type d -print0 >> "$ENTRIES" || return 1
  fi
  if [ -e .slickrails/config.sh ] || [ -L .slickrails/config.sh ]; then
    printf '%s\0' .slickrails/config.sh >> "$ENTRIES" || return 1
  fi

  export GIT_LITERAL_PATHSPECS=1
  # shellcheck disable=SC2016 # variables in the worker are expanded by its own shell
  xargs -0 sh -c '
    checkout_git() { git --no-pager -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }
    linked_parent() {
      dir=$1
      while [ "${dir%/*}" != "$dir" ]; do
        dir=${dir%/*}
        [ ! -L "$dir" ] || return 0
      done
      return 1
    }

    baseline=$1 filemode=$2 symlinks=$3
    shift 3
    tab=$(printf "\t")
    for path do
      case "$path" in .githooks|.githooks/*|.slickrails/config.sh) ;; *) continue;; esac
      entry=$(checkout_git ls-tree "$baseline" -- "$path") || exit 255
      want=${entry%%"$tab"*}
      want_mode=${want%% *}

      mode= oid=
      if linked_parent "$path"; then
        mode=indirect
      elif [ -L "$path" ]; then
        mode=120000
        target=$(readlink -n "$path" && printf .) || exit 255
        oid=$(printf %s "${target%.}" | checkout_git hash-object --no-filters --stdin) || exit 255
      elif [ -f "$path" ]; then
        mode=100644
        case "$want_mode/$symlinks" in
          120000/false) mode=120000;;
          *) if [ "$filemode" = false ]; then
               [ "$want_mode" != 100755 ] || mode=100755
             else
               executable=$(find "$path" -prune -perm -100 -print) || exit 255
               [ -z "$executable" ] || mode=100755
             fi;;
        esac
        oid=$(checkout_git hash-object --no-filters -- "$path") || exit 255
      elif [ -e "$path" ]; then
        mode=other
      fi
      if [ "$mode${oid:+ blob $oid}" != "$want" ]; then
        printf "%s" "$path" | tr "\r\n" "??"
        printf "\n"
      fi
    done
  ' sh "$BASE_OID" "$FILEMODE" "$SYMLINKS" < "$ENTRIES"
)

doctor_compare_checkout() (
  cd "$1" || return 1
  # Read local objects and worktree bytes only. Index refresh and worktree diff can run repo programs.
  # Block transports on older Git versions that ignore GIT_NO_LAZY_FETCH.
  export GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL='' GIT_OPTIONAL_LOCKS=0
  REMOTES="$(doctor_git remote)" || return 1
  [ -n "$REMOTES" ] || return 0
  DEFAULT_HEAD="$(doctor_git symbolic-ref --quiet refs/remotes/origin/HEAD)" || DEFAULT_HEAD=refs/remotes/origin/HEAD
  for DEFAULT_REF in "$DEFAULT_HEAD" refs/remotes/origin/main refs/remotes/origin/master refs/heads/main refs/heads/master; do
    REF_RC=0
    BASE_OID="$(doctor_git rev-parse --verify --quiet "$DEFAULT_REF")" || REF_RC=$?
    case "$REF_RC" in 0) ;; 1) continue;; *) return 1;; esac
    CHANGED="$(doctor_checkout_changes "$BASE_OID")" || return 1
    [ -n "$CHANGED" ] || return 0
    PATHS="$(printf '%s\n' "$CHANGED" | sort -u | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')"
    BASE="${DEFAULT_REF#refs/remotes/}"; BASE="${BASE#refs/heads/}"
    say "  WARN     Checkout content at $PATHS differs from $BASE (hooks of this checkout run on commit/checkout). For foreign PR review, use git -c core.hooksPath=/dev/null with fetch, checkout or worktree add."
    return 0
  done
)

doctor_checkout_warning() {
  doctor_compare_checkout "$1" 2>/dev/null ||
    say "  WARN     Checkout comparison could not run. Check the local default branch and checkout files."
}

# sync_kit_sparse: a bootstrap install is a sparse checkout of the kit. One made before a directory joined the
# left-out ones has an older sparse file, and `slickrails upgrade` (git pull) checks that directory out (examples/ in
# installs from before it existed). This brings the file to what bootstrap.sh writes today and applies it. It lives
# here, not in bin/slickrails, because an old install runs its old bin/slickrails for the upgrade, and the only new
# code that one reaches after the pull is `install.sh version`; init calls it too. Does nothing (and says nothing)
# for a full clone, a kit that is no git checkout, or a sparse file that is not one of the old bootstrap lists
# (current, or one's own). Local changes in the kit's index, or in the directories that would go, stop it before
# anything changes (applying would drop them).
# Returns 1 when it could not apply the file; the next run tries again.
KIT_SPARSE_NOW='/*
!/assets/
!/demo/
!/examples/'
# every list an earlier bootstrap.sh wrote (1.4.0 to 1.6.0: before examples/ existed). Only these are replaced; a
# sparse file of one's own (a kit developer's, cone mode, ...) is left as it is.
KIT_SPARSE_OLD='/*
!/assets/
!/demo/'
kit_git() { ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY; git -C "$KIT_DIR" "$@" ); }
sync_kit_sparse() {
  [ -e "$KIT_DIR/.git" ] || return 0
  [ "$(kit_git config --bool core.sparseCheckout 2>/dev/null)" = "true" ] || return 0
  KS_FILE="$(kit_git rev-parse --git-path info/sparse-checkout 2>/dev/null)" || return 0
  case "$KS_FILE" in /*) ;; *) KS_FILE="$KIT_DIR/$KS_FILE";; esac
  [ -f "$KS_FILE" ] && [ "$(cat "$KS_FILE")" = "$KIT_SPARSE_OLD" ] || return 0
  KS_GONE="assets demo examples"
  if ! kit_git diff --cached --quiet 2>/dev/null; then
    printf '%s\n' "slickrails: the kit at $KIT_DIR has staged changes, so its sparse file (README media and examples/" \
      "slickrails: stay out) was not updated; commit or unstage them ('git -C \"$KIT_DIR\" status') and run 'slickrails upgrade' again" >&2
    return 1
  fi
  # shellcheck disable=SC2086 # the list is three fixed words
  if ! kit_git diff --quiet -- $KS_GONE 2>/dev/null; then
    printf '%s\n' "slickrails: the kit at $KIT_DIR has local changes in a directory that would go ($KS_GONE), so its" \
      "slickrails: sparse file was not updated; undo or save them ('git -C \"$KIT_DIR\" status') and run 'slickrails upgrade' again" >&2
    return 1
  fi
  # backup first, then the new list; either one failing (a kit the user cannot write, a full disk) leaves the old
  # file as it was, with one line instead of the tools' messages, and the next run tries again
  KS_NOWRITE="slickrails: could not write the sparse file of the kit at $KIT_DIR (no write access?), so examples/ may stay in the kit; run 'slickrails upgrade' again as the kit's owner"
  if ! cp "$KS_FILE" "$KS_FILE.old" 2>/dev/null; then
    rm -f "$KS_FILE.old" 2>/dev/null
    printf '%s\n' "$KS_NOWRITE" >&2
    return 1
  fi
  if ! { printf '%s\n' "$KIT_SPARSE_NOW" > "$KS_FILE"; } 2>/dev/null; then
    mv -f "$KS_FILE.old" "$KS_FILE" 2>/dev/null
    printf '%s\n' "$KS_NOWRITE" >&2
    return 1
  fi
  if ! kit_git read-tree -mu HEAD; then
    # the old file goes back, so the next run sees the difference and tries again
    mv "$KS_FILE.old" "$KS_FILE"
    echo "slickrails: could not apply the new sparse file in $KIT_DIR (see git's message above);" \
         "run 'slickrails upgrade' again once that is fixed" >&2
    return 1
  fi
  rm -f "$KS_FILE.old"
  KS_LEFT=""
  for KS_D in $KS_GONE; do [ -e "$KIT_DIR/$KS_D" ] && KS_LEFT="$KS_LEFT $KS_D/"; done
  if [ -z "$KS_LEFT" ]; then
    say "sparse checkout updated (README media and examples/ stay out of the kit)" >&2
  else
    say "sparse checkout updated; still in the kit, because of files git does not track:$KS_LEFT (delete them by hand if you do not need them)" >&2
  fi
}

# is_our_hooks_path <value>: does core.hooksPath point at this repo's .githooks (however it is spelled)?
# Runs relative to the current directory (the repo root).
is_our_hooks_path() {
  [ "$1" = ".githooks" ] && return 0
  [ -d "$1" ] && [ -d .githooks ] && [ "$(cd "$1" && pwd -P)" = "$(cd .githooks && pwd -P)" ]
}

# hooks_unchained <value>: which slickrails hooks the hook manager in core.hooksPath does NOT call, comma-separated
# (empty = all four chained). Per hook: <dir>/<hook> needs a line that calls .githooks/<hook> before any '#' (a comment
# that mentions it is no call). Husky 9 sets core.hooksPath=.husky/_ but runs .husky/<hook>, so for a path ending in /_
# the hook in the folder above counts too. Shared by doctor and init, so both say the same. Runs relative to the
# current directory (the repo root).
hooks_unchained() {
  HC_P="${1%/}"; HC_MISS=""
  for HC_H in pre-commit commit-msg pre-push post-merge; do
    grep -qs "^[^#]*\.githooks/$HC_H" "$HC_P/$HC_H" && continue
    case "$HC_P" in */_) grep -qs "^[^#]*\.githooks/$HC_H" "${HC_P%/_}/$HC_H" && continue;; esac
    HC_MISS="$HC_MISS${HC_MISS:+, }$HC_H"
  done
  printf '%s' "$HC_MISS"
}

# default_hooks_dir: git's default hook folder (as git rev-parse --git-path hooks spells it) when another tool keeps
# hooks there (lefthook, pre-commit: they leave core.hooksPath empty), else nothing. Executable files count, *.sample
# does not. Shared by doctor and init, so both treat that folder the same. Runs relative to the current directory
# (the repo root).
default_hooks_dir() {
  DH_P="$(git rev-parse --git-path hooks 2>/dev/null || true)"
  [ -n "$DH_P" ] || return 0
  for DH_F in "$DH_P"/*; do
    case "$DH_F" in *.sample) continue;; esac
    if [ -f "$DH_F" ] && [ -x "$DH_F" ]; then printf '%s' "$DH_P"; return 0; fi
  done
}

# has_hook <settings-file> <event> <script>: is a command hook that RUNS .slickrails/<script> configured for <event>?
# Structural, with jq or node: the command must be the script itself (optionally behind sh/bash, in quotes, with a
# path in front); a foreign hook that merely mentions the script name or path, e.g. `echo .slickrails/<script>`, or
# runs it with extra arguments, does not count (a duplicate hook is better than a missing one).
# Returns 0 = yes, 1 = no, 2 = cannot tell (neither jq nor node): never guess "yes" from a text search.
# The Codex template's root lookup in front (HOOK_ROOT_PREFIX, ends quietly outside a git repo) is part of that form.
# shellcheck disable=SC2016 # literal text of the hook command, expanded by the agent's shell, not here
HOOK_ROOT_PREFIX='R="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0; '
has_hook() {
  if command -v jq >/dev/null 2>&1; then
    jq -e --arg ev "$2" --arg n "$3" --arg pre "$HOOK_ROOT_PREFIX" '
      # the script path: behind an optional interpreter, ONE token — either a single quoted string (a path may contain
      # spaces) or an unquoted word without spaces; anything else (extra arguments, echo ...) is null
      def scriptpath: ltrimstr($pre) | sub("^(sh|bash|/bin/sh|/bin/bash) +"; "")
        | if test("^\"([^\"\\\\]|\\\\.)*\"$") then .[1:-1] elif contains(" ") then null else . end;
      try ([((.hooks // {})[$ev] // [])[]? | .hooks[]? | .command // empty]
           | any(scriptpath | . != null and (endswith("/.slickrails/" + $n) or . == ".slickrails/" + $n))) catch false' \
      "$1" >/dev/null 2>&1
  elif command -v node >/dev/null 2>&1; then
    node -e '
      const [f, ev, n, pre] = process.argv.slice(1);
      // behind an optional interpreter ONE token: a single quoted string (may contain spaces) or a word without spaces
      const norm = (c) => {
        const r = (c.startsWith(pre) ? c.slice(pre.length) : c).replace(/^(sh|bash|\/bin\/sh|\/bin\/bash) +/, "");
        if (/^"([^"\\]|\\.)*"$/.test(r)) return r.slice(1, -1);   // escapes such as \" inside the quotes belong to the token
        return r.includes(" ") ? null : r;
      };
      try {
        const s = JSON.parse(require("fs").readFileSync(f, "utf8"));
        const list = Array.isArray((s.hooks || {})[ev]) ? s.hooks[ev] : [];
        const hit = list.some((e) => Array.isArray(e && e.hooks) && e.hooks.some((h) => {
          if (!h || typeof h.command !== "string") return false;
          const c = norm(h.command);
          return c !== null && (c.endsWith("/.slickrails/" + n) || c === ".slickrails/" + n);
        }));
        process.exit(hit ? 0 : 1);
      } catch (e) { process.exit(1); }
    ' "$1" "$2" "$3" "$HOOK_ROOT_PREFIX" 2>/dev/null
  else
    return 2
  fi
}

# widen_guard_matcher <file> <template>: an install from before the write protection runs the guard on `Bash` only;
# such an entry gets the template's matcher (Claude Code: Bash plus the edit tools). Other matchers stay as they are.
widen_guard_matcher() {
  WM="$(sed -n 's/.*"matcher": *"\([^"]*\)".*/\1/p' "$2" | head -n 1)"
  [ -n "$WM" ] && [ "$WM" != "Bash" ] || return 0
  WT="$1.slickrails-tmp"; rm -f "$WT"
  if command -v jq >/dev/null 2>&1; then
    OLD='.matcher == "Bash" and any(.hooks[]?; (.command // "") | test("/\\.slickrails/bash-guard\\.sh"))'
    jq -e "any(.hooks.PreToolUse[]?; $OLD)" "$1" >/dev/null 2>&1 \
      && { jq --arg m "$WM" ".hooks.PreToolUse |= map(if $OLD then .matcher = \$m else . end)" "$1" > "$WT" 2>/dev/null || rm -f "$WT"; }
  elif command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("fs"); const [f, m, out] = process.argv.slice(1);
      const s = JSON.parse(fs.readFileSync(f, "utf8")); let n = 0;
      for (const e of s.hooks.PreToolUse) if (e.matcher === "Bash" && (e.hooks || []).some((h) => /\/\.slickrails\/bash-guard\.sh/.test(h.command || ""))) { e.matcher = m; n++; }
      if (n) fs.writeFileSync(out, JSON.stringify(s, null, 2) + "\n");
    ' "$1" "$WM" "$WT" 2>/dev/null || rm -f "$WT"
  fi
  if [ -s "$WT" ]; then
    cat "$WT" > "$1"   # write through: keeps a symlink and the file mode
    say "  ~ $1: the Bash guard now also covers $WM (guardrail files are write-protected)"
  fi
  rm -f "$WT"
}

# replace_old_codex_cmds <file>: the Codex template before SLI-210 ran `sh "$(git rev-parse --show-toplevel)/…"`,
# which fails outside a git repo; has_hook counts it as installed. Exactly that JSON string value is swapped for the
# current template's (plain text, so it works without jq or node); a command the team wrote itself stays as it is.
# shellcheck disable=SC2016 # literal JSON text of the hook commands
replace_old_codex_cmds() {
  for RO_S in session-check.sh bash-guard.sh; do
    RO_OLD='"sh \"$(git rev-parse --show-toplevel)/.slickrails/'"$RO_S"'\""'
    grep -qF "$RO_OLD" "$1" 2>/dev/null || continue
    RO_TMP="$1.slickrails-tmp"
    # awk -v would expand the backslashes, ENVIRON keeps them; a match right behind a backslash is inside a string
    RO_OLD="$RO_OLD" RO_NEW='"R=\"$(git rev-parse --show-toplevel 2>/dev/null)\" || exit 0; sh \"$R/.slickrails/'"$RO_S"'\""' \
      awk 'BEGIN { o = ENVIRON["RO_OLD"]; n = ENVIRON["RO_NEW"] }
           { s = $0; out = ""
             while ((i = index(s, o)) > 0) {
               out = out substr(s, 1, i - 1) ((i > 1 && substr(s, i - 1, 1) == "\\") ? o : n); s = substr(s, i + length(o))
             }
             print out s }' "$1" > "$RO_TMP" \
      && ! cmp -s "$RO_TMP" "$1" && cat "$RO_TMP" > "$1" \
      && say "  ~ $1: the old hook command for .slickrails/$RO_S now also ends quietly outside a git repository"
    rm -f "$RO_TMP"   # cat above writes through: keeps a symlink and the file mode
  done
}

# install_hooks_file <file> <template> <agent label>: put the slickrails Stop gate and Bash guard into an agent's hooks
# file (Claude Code: .claude/settings.json, Codex: .codex/hooks.json). A missing or empty file becomes the template; an
# existing one is merged (jq, else node) without touching anything else; a file that cannot be merged is left alone.
install_hooks_file() {
  HF="$1"; HT="$2"; HL="$3"
  if [ ! -s "$HF" ]; then
    # missing or empty: the template is the whole file (written through a symlink if there is one)
    mkdir -p "$(dirname "$HF")"
    cp "$HT" "$HF"
    added "$HF ($HL: Stop hook — blocks while checks are red; Bash guard)"
    return 0
  fi
  replace_old_codex_cmds "$HF"
  NEED_STOP=1; NEED_GUARD=1
  has_hook "$HF" Stop session-check.sh && NEED_STOP=0
  has_hook "$HF" PreToolUse bash-guard.sh && NEED_GUARD=0
  [ "$NEED_GUARD" = "0" ] && widen_guard_matcher "$HF" "$HT"
  if [ "$NEED_STOP" = "0" ] && [ "$NEED_GUARD" = "0" ]; then return 0; fi
  REASON=""
  TMP="$HF.slickrails-tmp"
  rm -f "$TMP"
  if command -v jq >/dev/null 2>&1; then
    if ! jq -e . "$HF" >/dev/null 2>&1; then
      REASON="is not valid JSON"
    elif ! jq --argjson ns "$NEED_STOP" --argjson ng "$NEED_GUARD" --slurpfile t "$HT" '
           .hooks = (.hooks // {})
           | if $ns == 1 then .hooks.Stop = ((.hooks.Stop // []) + $t[0].hooks.Stop) else . end
           | if $ng == 1 then .hooks.PreToolUse = ((.hooks.PreToolUse // []) + $t[0].hooks.PreToolUse) else . end
         ' "$HF" > "$TMP" 2>/dev/null || [ ! -s "$TMP" ]; then
      REASON="has an unexpected shape (hooks, hooks.Stop and hooks.PreToolUse must be objects/arrays)"
    fi
  elif command -v node >/dev/null 2>&1; then
    if ! node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$HF" 2>/dev/null; then
      REASON="is not valid JSON"
    elif ! node -e '
           const fs = require("fs"); const [sp, tp, ns, ng, out] = process.argv.slice(1);
           const s = JSON.parse(fs.readFileSync(sp, "utf8")), t = JSON.parse(fs.readFileSync(tp, "utf8"));
           if (s.hooks === undefined || s.hooks === null) s.hooks = {};
           if (typeof s.hooks !== "object" || Array.isArray(s.hooks)) throw new Error("hooks");
           const add = (ev) => {
             if (s.hooks[ev] === undefined || s.hooks[ev] === null) s.hooks[ev] = [];
             if (!Array.isArray(s.hooks[ev])) throw new Error(ev);
             s.hooks[ev] = s.hooks[ev].concat(t.hooks[ev]);
           };
           if (ns === "1") add("Stop");
           if (ng === "1") add("PreToolUse");
           fs.writeFileSync(out, JSON.stringify(s, null, 2) + "\n");
         ' "$HF" "$HT" "$NEED_STOP" "$NEED_GUARD" "$TMP" 2>/dev/null; then
      REASON="has an unexpected shape (hooks, hooks.Stop and hooks.PreToolUse must be objects/arrays)"
    fi
  else
    REASON="cannot be merged here (neither jq nor node is installed)"
  fi
  if [ -z "$REASON" ]; then
    cat "$TMP" > "$HF"   # write through: keeps a symlink and the file mode
    rm -f "$TMP"
    say "  ~ $HF: slickrails hooks merged in (your other settings and hooks are untouched)"
  else
    rm -f "$TMP"
    warn "$HF $REASON — left untouched. Merge the hooks by hand (template: templates/$(basename "$HT") in the kit)."
  fi
  return 0
}

# ------------------------------------------------------------ arguments -----
TARGET=""
LANG_CODE="en"
VERBOSE=0   # --verbose lists every file the installer adds
GITHUB_REVIEW=0   # --github-review: also the server-side AI review on GitHub (claude-review.yml; App + secret, Actions minutes)
WITH_ARCH=0       # --with-architecture: also copy the module-map template to ARCHITECTURE.md (a recommendation otherwise, never unasked)
STATUS_MOD=0      # --status-mod: offer the slickrails-status mod for Claude Code to everyone who opens the repo
SLICKRAILS_MARKETPLACE="${SLICKRAILS_MARKETPLACE:-l0kl97/slickrails}"   # the GitHub repo that holds the mod's marketplace
REVIEW="${SLICKRAILS_REVIEW:-auto}"   # local AI review before every push: auto (the claude or codex CLI found here) | claude | codex | off
AGENT="both"   # which agent's session hooks to install: claude | codex | both (both is the default: detecting the Codex CLI is unreliable, it often lives inside an app bundle)
while [ $# -gt 0 ]; do
  case "$1" in
    doctor)
      say "Environment check:"
      for tool in git node gh gitleaks; do
        if command -v "$tool" >/dev/null 2>&1; then
          say "  ok       $tool ($(command -v "$tool"))"
        else
          case "$tool" in
            git)      say "  MISSING  git — required";;
            node)     say "  missing  node — needed for Node projects";;
            gh)       say "  missing  gh — needed for branch protection (brew install gh)";;
            gitleaks) say "  missing  gitleaks — pre-commit falls back to simple patterns (brew install gitleaks)";;
          esac
        fi
      done
      # Repo check — only inside a repo that has the kit installed. It checks the installation, not behavior,
      # and it never runs project code (config.sh is read as text, not sourced).
      DOC_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
      if [ -n "$DOC_ROOT" ] && [ -f "$DOC_ROOT/.slickrails/config.sh" ]; then
        PROBLEMS=0
        say ""
        say "Repo check ($DOC_ROOT):"
        doctor_checkout_warning "$DOC_ROOT"
        DOC_HP="$(git -C "$DOC_ROOT" config core.hooksPath 2>/dev/null || true)"
        # no core.hooksPath, but another tool's hooks in git's default folder (lefthook, pre-commit): init leaves it so
        # and names the chaining line, so the hooks there are what runs — read them like a foreign core.hooksPath
        DOC_DEF=""
        [ -n "$DOC_HP" ] || DOC_DEF="$(cd "$DOC_ROOT" && default_hooks_dir)"
        if [ -n "$DOC_DEF" ]; then
          DOC_MISS="$(cd "$DOC_ROOT" && hooks_unchained "$DOC_DEF")"
          if [ -z "$DOC_MISS" ]; then
            say "  ok       git's default hook folder $DOC_DEF calls .githooks/* (chained; core.hooksPath is not needed; not verified that it runs)"
          else
            say "  PROBLEM  git's default hook folder $DOC_DEF holds another tool's hooks — the slickrails git hooks are NOT active (NOT chained: $DOC_MISS); call .githooks/<hook> from that hook manager"
            PROBLEMS=1
          fi
        elif [ -z "$DOC_HP" ]; then
          if [ -n "${CI:-}" ]; then
            say "  WARN     core.hooksPath is not set (CI: git hooks are not expected on a build machine)"
          else
            say "  PROBLEM  core.hooksPath is not set in this clone — the slickrails git hooks are NOT active. It is local git config and not cloned: run  git config core.hooksPath .githooks"
            PROBLEMS=1
          fi
        elif ( cd "$DOC_ROOT" && is_our_hooks_path "$DOC_HP" ); then
          say "  ok       core.hooksPath = $DOC_HP (the git hooks are active in this clone)"
        else
          DOC_MISS="$(cd "$DOC_ROOT" && hooks_unchained "$DOC_HP")"
          if [ -z "$DOC_MISS" ]; then
            say "  ok       core.hooksPath = $DOC_HP, and it calls .githooks/* (chained; not verified that it runs)"
          else
            say "  PROBLEM  core.hooksPath = $DOC_HP — the slickrails git hooks are NOT active (NOT chained: $DOC_MISS); call .githooks/<hook> from that hook manager"
            PROBLEMS=1
          fi
        fi
        for DOC_HOOK in pre-commit pre-push commit-msg; do
          if [ ! -x "$DOC_ROOT/.githooks/$DOC_HOOK" ]; then
            say "  PROBLEM  .githooks/$DOC_HOOK is missing or not executable"
            PROBLEMS=1
          fi
        done
        DOC_CFG="$DOC_ROOT/.slickrails/config.sh"
        if ! sh -n "$DOC_CFG" 2>/dev/null; then
          say "  PROBLEM  .slickrails/config.sh has a syntax error — the hooks cannot read it"
          PROBLEMS=1
        elif grep -Eq "^[[:space:]]*CHECK_TEST=(\"[^\"]+\"|'[^']+'|[^\"'[:space:]#]+)" "$DOC_CFG"; then
          say "  ok       .slickrails/config.sh defines checks"
        elif grep -Eq "^[[:space:]]*(CHECK_TYPECHECK|CHECK_SESSION)=(\"[^\"]+\"|'[^']+'|[^\"'[:space:]#]+)" "$DOC_CFG"; then
          # every hook passes while no test runs: said each time doctor runs, not only once at the install
          say "  PROBLEM  CHECK_TEST in .slickrails/config.sh is empty — it checks nothing, no test runs in the hooks or in CI. Set it to the project's test command"
          PROBLEMS=1
        else
          say "  PROBLEM  no checks configured in .slickrails/config.sh (CHECK_TYPECHECK/CHECK_TEST/CHECK_SESSION are empty) — nothing is checked, and the setup check in CI fails"
          PROBLEMS=1
        fi
        # Would the checks run in a hook? An app starts hooks without the shell profile: resolve the first word of
        # every check the way the hooks do (env.sh) in a bare environment. config.sh stays text: each value is read
        # from it, never run. A miss is a WARN: the real host may hand over more than env -i does. The env.sh is the
        # kit's own: the repo's .slickrails/env.sh belongs to the repo and is never run (SLI-333).
        DOC_ENV="$KIT_DIR/templates/env.sh"
        if [ ! -f "$DOC_ENV" ]; then
          say "  WARN     kit env.sh missing, PATH probe skipped ($DOC_ENV; the kit is incomplete) — run: slickrails upgrade"
        elif [ -f "$DOC_ROOT/.slickrails/env.sh" ] && ! cmp -s "$DOC_ROOT/.slickrails/env.sh" "$DOC_ENV"; then
          say "  WARN     .slickrails/env.sh differs from the kit (an older or edited copy) — not run, the PATH check below uses the kit's own; slickrails init offers the kit's version"
        fi
        doc_cfg_value() { sed -n "s/^[[:space:]]*$1=//p" "$DOC_CFG" | tail -1 | sed -e 's/^"\(.*\)"[[:space:]]*$/\1/' -e "s/^'\(.*\)'[[:space:]]*\$/\1/"; }
        # SLICKRAILS_EXTRA_PATH is the repo's choice too: it never goes on the PATH the probe runs with (env.sh's awk,
        # sed, git, the login shell). doctor only looks into its folders itself ([ -f ] && [ -x ], nothing is started).
        # A relative entry is a folder of the repo, as in the hooks (they run from the repo root); symlinks and .. are
        # resolved, so a hit says whether the tool comes from the repo.
        DOC_ROOT_P="$(cd -P "$DOC_ROOT" 2>/dev/null && pwd -P)"
        DOC_XDIRS=""
        DOC_IFS="$IFS"; IFS=:; set -f   # split at ':' only, no globbing of an entry like /opt/*
        for DOC_X in $(doc_cfg_value SLICKRAILS_EXTRA_PATH); do
          IFS="$DOC_IFS"
          [ -n "$DOC_X" ] || continue
          case "$DOC_X" in /*) ;; *) DOC_X="$DOC_ROOT_P/$DOC_X";; esac
          DOC_XR="$(cd -P "$DOC_X" 2>/dev/null && pwd -P)" || DOC_XR=""
          [ -n "$DOC_XR" ] && DOC_XDIRS="$DOC_XDIRS$DOC_XR:"   # not a folder here: holds no tool on this machine
          IFS=:
        done
        IFS="$DOC_IFS"; set +f
        [ -f "$DOC_ENV" ] && for DOC_VAR in CHECK_SESSION CHECK_TYPECHECK CHECK_TEST CHECK_LINT_STAGED CHECK_ARCH; do
          DOC_VAL="$(doc_cfg_value "$DOC_VAR")"
          [ -n "$DOC_VAL" ] || continue
          # a hook puts EXTRA_PATH in front: a plain name found there wins (looked up, never run)
          DOC_RES=""
          DOC_W="$(printf '%s\n' "$DOC_VAL" | awk '{ for (i = 1; i <= NF; i++) { if ($i ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue; print $i; exit } }')"
          case "$DOC_W" in ""|*[!A-Za-z0-9._+-]*) ;; *)
            DOC_IFS="$IFS"; IFS=:; set -f
            for DOC_X in $DOC_XDIRS; do
              if [ -f "$DOC_X/$DOC_W" ] && [ -x "$DOC_X/$DOC_W" ]; then DOC_RES="$DOC_W $DOC_X/$DOC_W"; break; fi
            done
            IFS="$DOC_IFS"; set +f;;
          esac
          # shellcheck disable=SC2016  # $1/$2 belong to the inner sh
          [ -n "$DOC_RES" ] || DOC_RES="$(cd "$DOC_ROOT" && env -i HOME="${HOME:-}" SHELL="${SHELL:-}" PATH=/usr/bin:/bin \
            SLICKRAILS_LOGIN_SHELL_TIMEOUT="${SLICKRAILS_LOGIN_SHELL_TIMEOUT:-3}" \
            sh -c '. "$1"; slickrails_resolve "$2"' _ "$DOC_ENV" "$DOC_VAL" 2>/dev/null | tail -1)"
          DOC_W="${DOC_RES%% *}"; DOC_P="${DOC_RES#* }"; [ "$DOC_P" = "$DOC_RES" ] && DOC_P=""
          if [ -z "$DOC_W" ]; then continue
          elif [ -n "$DOC_P" ]; then
            case "$DOC_P" in
              "$DOC_ROOT_P"/*) say "  ok       $DOC_VAR: $DOC_W -> ${DOC_P#"$DOC_ROOT_P"/} (repo folder, not run by doctor)";;
              *) say "  ok       $DOC_VAR: $DOC_W -> $DOC_P (found without your shell profile)";;
            esac
          else say "  WARN     $DOC_VAR: '$DOC_W' is not found when an app starts the hook without your shell profile — the check would fail with 'command not found'. Fix: add its directory to SLICKRAILS_EXTRA_PATH in .slickrails/config.sh"
          fi
        done
        # an older config.sh (never overwritten) may predate the local review; say so when a reviewer CLI is here
        if ! grep -Eq '^[[:space:]]*CHECK_PREPUSH_REVIEW=("1"|'"'"'1'"'"'|1)' "$DOC_CFG"; then
          for DOC_CLI in claude codex; do
            if command -v "$DOC_CLI" >/dev/null 2>&1; then
              say "  WARN     the local AI review before push is off, but the $DOC_CLI CLI is here (no API key needed): set CHECK_PREPUSH_REVIEW=\"1\" in .slickrails/config.sh"
              break
            fi
          done
        fi
        for DOC_AGENT in "Claude Code:.claude/settings.json" "Codex:.codex/hooks.json"; do
          DOC_NAME="${DOC_AGENT%%:*}"; DOC_FILE="${DOC_AGENT#*:}"; DOC_SET="$DOC_ROOT/$DOC_FILE"
          if [ "$DOC_NAME" = "Codex" ] && [ ! -f "$DOC_SET" ]; then
            say "  WARN     Codex hooks are not installed ($DOC_FILE is missing) — fine for a Claude-only setup, otherwise run: slickrails init --agent codex"
            continue
          fi
          for DOC_PAIR in "Stop:session-check.sh:$DOC_NAME Stop hook" "PreToolUse:bash-guard.sh:$DOC_NAME Bash guard (no --no-verify)"; do
            DOC_EV="${DOC_PAIR%%:*}"; DOC_REST="${DOC_PAIR#*:}"; DOC_SCRIPT="${DOC_REST%%:*}"; DOC_LABEL="${DOC_REST#*:}"
            DOC_HH=0
            [ -f "$DOC_SET" ] && { has_hook "$DOC_SET" "$DOC_EV" "$DOC_SCRIPT" || DOC_HH=$?; } || DOC_HH=1
            if [ "$DOC_HH" = "2" ]; then
              say "  WARN     cannot verify the $DOC_LABEL in $DOC_FILE (needs jq or node)"
            elif [ "$DOC_HH" != "0" ]; then
              say "  PROBLEM  $DOC_LABEL is not configured in $DOC_FILE (re-run the installer)"
              PROBLEMS=1
            elif [ ! -x "$DOC_ROOT/.slickrails/$DOC_SCRIPT" ]; then
              say "  PROBLEM  $DOC_LABEL is configured, but .slickrails/$DOC_SCRIPT is missing or not executable"
              PROBLEMS=1
            else
              say "  ok       $DOC_LABEL is configured"
            fi
          done
        done
        # kit updates that wait next to an edited file (init leaves them for the human): until decided, that file is
        # on an older kit version
        DOC_NEW="$(cd "$DOC_ROOT" && find . -name '*.slickrails-new' -not -path './.git/*' -not -path '*/node_modules/*' | sed 's|^\./||' | sort)"
        if [ -n "$DOC_NEW" ]; then
          say "  WARN     $(printf '%s\n' "$DOC_NEW" | grep -c .) open .slickrails-new — a newer kit file waits next to yours:"
          printf '%s\n' "$DOC_NEW" | while read -r DOC_F; do say "           $DOC_F"; done
          say "           next, for each file F: look: diff F F.slickrails-new · take it: mv F.slickrails-new F · keep yours: rm F.slickrails-new"
        fi
        # Self-test: installed is not the same as working. The guard and the pre-commit hook get a probe each (the
        # pre-commit one in a scratch repo, so neither this repo nor its config.sh is touched). Only the kit's own bytes
        # are run: doctor (and status) in a foreign clone must not execute that clone's code.
        for DOC_F in .slickrails/bash-guard.sh:bash-guard.sh .githooks/pre-commit:hooks/pre-commit; do
          if [ -x "$DOC_ROOT/${DOC_F%%:*}" ] && ! cmp -s "$DOC_ROOT/${DOC_F%%:*}" "$KIT_DIR/templates/${DOC_F#*:}"; then
            say "  WARN     ${DOC_F%%:*} differs from the kit — not probed (doctor runs only the kit's own code); slickrails init offers the kit's version"
          fi
        done
        if [ -x "$DOC_ROOT/.slickrails/bash-guard.sh" ] && cmp -s "$DOC_ROOT/.slickrails/bash-guard.sh" "$KIT_DIR/templates/bash-guard.sh"; then
          # (from outside the repo: the guard switches inactive git hooks on, a check must not change what it checks)
          probe_guard() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" | ( cd "${TMPDIR:-/tmp}" && sh "$DOC_ROOT/.slickrails/bash-guard.sh" ) >/dev/null 2>&1; }
          DOC_P1=0; probe_guard 'git commit --no-verify -m probe' || DOC_P1=$?
          DOC_P2=0; probe_guard 'git status' || DOC_P2=$?
          if [ "$DOC_P1" != "2" ]; then say "  PROBLEM  Bash guard lets a --no-verify probe through (exit $DOC_P1)"; PROBLEMS=1
          elif [ "$DOC_P2" != "0" ]; then say "  PROBLEM  Bash guard blocks a harmless git status (exit $DOC_P2)"; PROBLEMS=1
          else say "  ok       Bash guard blocks a --no-verify probe and lets git status through"; fi
        fi
        if [ -x "$DOC_ROOT/.githooks/pre-commit" ] && cmp -s "$DOC_ROOT/.githooks/pre-commit" "$KIT_DIR/templates/hooks/pre-commit"; then
          DOC_SCR="$(mktemp -d "${TMPDIR:-/tmp}/slickrails-probe.XXXXXX")"; DOC_P3=0
          ( cd "$DOC_SCR" && unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE && git init -q . \
            && printf 'key = "%s%s"\n' "sk-" "slickrailsdoctorprobe0000000000" > probe.js && git add probe.js \
            && sh "$DOC_ROOT/.githooks/pre-commit" ) >/dev/null 2>&1 || DOC_P3=$?
          rm -rf "$DOC_SCR"
          if [ "$DOC_P3" = "0" ]; then say "  PROBLEM  pre-commit lets a staged test key through"; PROBLEMS=1
          else say "  ok       pre-commit blocks a staged test key"; fi
        fi
        if [ -f "$DOC_ROOT/ARCHITECTURE.md" ]; then say "  info     Module map: present (ARCHITECTURE.md)"
        else say "  info     Module map: missing (recommendation, not a problem: slickrails init --with-architecture)"; fi
        if [ -n "$(doc_cfg_value CHECK_ARCH)" ]; then say "  info     Boundary check: on (CHECK_ARCH in .slickrails/config.sh)"
        else say "  info     Boundary check: off (optional: CHECK_ARCH in .slickrails/config.sh)"; fi
        say ""
        say "Not verified: that the hooks actually run in your agent. Claude Code asks you to trust a project's"
        say "hooks on first use; Codex asks for a hook trust review (/hooks) and loads project hooks only if the project's"
        say ".codex/ layer is trusted; neither is checked here. 'ok' means installed (the probe lines: also answered right when called directly)."
        exit "$PROBLEMS"
      fi
      # A checkout can remove config.sh, which is itself a difference worth reporting.
      [ -z "$DOC_ROOT" ] || doctor_checkout_warning "$DOC_ROOT"
      exit 0;;
    version)
      # a side effect on purpose: old installs reach the sparse sync only through this (see sync_kit_sparse)
      KS_RC=0; sync_kit_sparse || KS_RC=1
      cat "$KIT_DIR/VERSION" 2>/dev/null || echo "unknown"
      exit "$KS_RC";;
    --lang)
      shift; LANG_CODE="${1:-en}";;
    --agent|--agent=*)
      case "$1" in --agent=*) AGENT="${1#--agent=}";; *) shift; AGENT="${1:-}";; esac
      case "$AGENT" in claude|codex|both) ;; *) warn "--agent must be claude, codex or both (got '$AGENT')"; exit 1;; esac;;
    --verbose|-v)
      VERBOSE=1;;
    --github-review)
      GITHUB_REVIEW=1;;
    --status-mod)
      STATUS_MOD=1;;
    --with-architecture)
      WITH_ARCH=1;;
    --review|--review=*)
      case "$1" in --review=*) REVIEW="${1#--review=}";; *) shift; REVIEW="${1:-}";; esac
      case "$REVIEW" in auto|claude|codex|off) ;; *) warn "--review must be auto, claude, codex or off (got '$REVIEW')"; exit 1;; esac;;
    -*)
      warn "unknown option: $1"; exit 1;;
    *)
      TARGET="$1";;
  esac
  shift
done
# init reaches an old install's kit as well (its message says what is wrong; the install into the project goes on)
sync_kit_sparse || true

# Resolve a text template honoring --lang (code templates are always English).
tpl() { # tpl <name>
  if [ "$LANG_CODE" != "en" ] && [ -f "$KIT_DIR/templates/$LANG_CODE/$1" ]; then
    printf '%s' "$KIT_DIR/templates/$LANG_CODE/$1"
  else
    printf '%s' "$KIT_DIR/templates/$1"
  fi
}

RULEBOOK="$KIT_DIR/SLICKRAILS.md"
[ "$LANG_CODE" != "en" ] && [ -f "$KIT_DIR/SLICKRAILS.$LANG_CODE.md" ] && RULEBOOK="$KIT_DIR/SLICKRAILS.$LANG_CODE.md"

# ---------------------------------------------------------------- target ----
TARGET="${TARGET:-$(pwd)}"
TARGET="$(cd "$TARGET" && pwd)"
cd "$TARGET"

if [ ! -d .git ]; then
  say "Not a git repo — initializing ($TARGET)"
  git init -q
fi

say "Installing slickrails into: $TARGET (lang: $LANG_CODE)"

# --------------------------------------------------------- stack detection --
# One adapter per stack in stacks/ (detect, checks, CI template, audit); stacks/lib.sh finds the ones this repo uses,
# in the root and one folder down. Only those end up in config.sh and CI.
STACKS_DIR="$KIT_DIR/stacks"
[ -f "$STACKS_DIR/lib.sh" ] || { warn "the kit at $KIT_DIR is incomplete: stacks/lib.sh is missing (a half upgrade, or a copy without stacks/). Run: slickrails upgrade"; exit 1; }
. "$STACKS_DIR/lib.sh"
STACKS=""; STACKS_ODD=""; STACKS_MOBILE=""; stacks_detect   # sets STACKS, STACKS_WEAK, STACKS_ALSO, STACKS_ODD, STACKS_MOBILE (stacks/lib.sh)
case "$STACKS" in
  *" "*|*:[!.]*|*:.?*) say "Detected stacks: $(stacks_label "$STACKS")";;
  *) say "Detected stack: ${STACKS%%:*}";;
esac
# files of a stack in the root that bring nothing to check, next to a stack that does: said, not silently dropped
for SW in $STACKS_WEAK; do
  case "$SW" in node) SW_WHY="package.json has no test or typecheck script";; *) SW_WHY="$SW files in the root, but nothing to check";; esac
  say "$SW_WHY — not checked as a $SW project ($(stacks_label "$STACKS") found)"
done
for SA in $STACKS_ALSO; do
  warn "${SA%%:*} is in several folders: $(stacks_dir "${SA#*:}")/ is not checked. Add it to .slickrails/config.sh by hand if it has its own tests."
done
for SA in $STACKS_MOBILE; do say "$SA/: mobile platform folder, not checked"; done
for SA in $STACKS_ODD; do
  warn "${SA%%:*} in $(stacks_dir "${SA#*:}")/ is not checked: the folder's name has a quote, \$, a backtick, a backslash, &, |, a tab or a newline, which config.sh cannot hold safely. Rename it, or add its commands to .slickrails/config.sh by hand."
done
for SE in $STACKS; do [ "${SE%%:*}" = node ] && node_prepare "$(stacks_dir "${SE#*:}")"; done
# one word for config.sh's message and STATUS.md: the stack, or the stacks joined by +
STACK="$(stacks_names "$STACKS" | tr ' ' '+')"

HAS_PLAYWRIGHT=0
if [ -f package.json ] && grep -q '"@playwright/test"' package.json 2>/dev/null; then
  HAS_PLAYWRIGHT=1
fi

# Copies only if the destination doesn't exist. A file that differs is replaced when it is still what an earlier
# install placed from the same template (.slickrails/manifest holds hash, path and template: that is the update
# path), and gets a .slickrails-new next to it when someone edited it or the template is another one (--lang, stack). New files are counted and only listed with --verbose; the rest is always said.
ADDED=0; REPLACED=0; KEPT=0
IS_UPDATE=0; [ -f .slickrails/config.sh ] && IS_UPDATE=1   # every release so far wrote config.sh: an install is there
MANIFEST=".slickrails/manifest"; PLACED=""; KIT_VERSION="$(cat "$KIT_DIR/VERSION" 2>/dev/null || echo unknown)"
RELEASES="$KIT_DIR/templates/release-hashes"   # every released template's hash (scripts/release-hashes.sh): installs without a manifest
added() { ADDED=$((ADDED + 1)); [ "$VERBOSE" = "1" ] && say "  + $1"; return 0; }
# The Dependabot variants (templates/dependabot/<ecosystems>.yml) and the full templates/dependabot.yml are one template
# family: an unedited file of any of them is the kit's, whatever ecosystems the repo had when it was placed. So are the
# CI templates (SLI-328): an earlier release's one-stack ci-<stack>.yml, the ci.yml put together from a stack's piece
# (ci-stacks/<stack>.yml) and the one for several stacks (ci-stacks) — an unedited ci.yml of any of them is replaced
template_family() {
  case "$1" in templates/dependabot/*/*|templates/workflows/ci-stacks/*/*) echo "$1";;   # a subfolder is not the family (as in FAMILY_AWK)
    templates/dependabot.yml|templates/dependabot/*.yml) echo "templates/dependabot.yml";;
    templates/workflows/ci-*.yml|templates/workflows/ci-stacks) echo "templates/workflows/ci";; *) echo "$1";; esac
}
FAMILY_AWK='function fam(t) { if (t == "templates/dependabot.yml" || t ~ /^templates\/dependabot\/[^\/]*\.yml$/) return "templates/dependabot.yml"
  if (t == "templates/workflows/ci-stacks" || t ~ /^templates\/workflows\/ci-[^\/]*\.yml$/ || t ~ /^templates\/workflows\/ci-stacks\/[^\/]*\.yml$/) return "templates/workflows/ci"
  return t }'
place() { # place <src> <dest> [template]: [template] names a source init made from templates (a Dependabot variant)
  SRC="$1"; DEST="$2"
  mkdir -p "$(dirname "$DEST")"
  FROM="${3:-${SRC#"$KIT_DIR"/}}"   # which template: another language or stack is another file, not an update
  FAM="$(template_family "$FROM")"   # ...but the Dependabot variants are one file: a change of ecosystems is an update
  # the line this file gets in the manifest when it ends up as the kit's version (a kept file keeps its old line)
  NOW="$(git hash-object "$SRC") $DEST $FROM $KIT_VERSION"
  if [ ! -f "$DEST" ]; then
    cp "$SRC" "$DEST"
    added "$DEST"
  elif cmp -s "$SRC" "$DEST"; then
    :
  elif [ "$(awk -v d="$DEST" -v f="$FAM" "$FAMILY_AWK"' $2 == d && fam($3) == f { print $1 }' "$MANIFEST" 2>/dev/null)" = "$(git hash-object "$DEST")" ]; then
    cat "$SRC" > "$DEST"   # write through: keeps the file mode
    say "  ~ $DEST updated (it was unchanged since the last install)"; REPLACED=$((REPLACED + 1))
  # (the list has CRLF line ends in a Windows checkout of the kit: the CR is not part of the release)
  elif REL="$(awk -v h="$(git hash-object "$DEST")" -v f="$FAM" "$FAMILY_AWK"' { sub(/\r$/, "") } $1 == h && fam($2) == f { print $3; exit }' "$RELEASES" 2>/dev/null)" && [ -n "$REL" ]; then
    cat "$SRC" > "$DEST"   # an install from before the manifest: still the unedited template of a release
    say "  ~ $DEST updated (it was the unchanged file of slickrails $REL)"; REPLACED=$((REPLACED + 1))
  else
    cp "$SRC" "$DEST.slickrails-new"; KEPT=$((KEPT + 1))
    # why it is kept: the manifest knows what the last install placed here; without it, nobody knows who changed it
    WAS="$(awk -v d="$DEST" '$2 == d { print $1 " " $3; exit }' "$MANIFEST" 2>/dev/null || true)"
    if [ -z "$WAS" ]; then
      warn "$DEST: origin unknown (not the unedited file of any slickrails release; maybe edited) — kept; the new version is at $DEST.slickrails-new."
    elif [ "$(template_family "${WAS#* }")" != "$FAM" ]; then
      warn "$DEST came from another template (another --lang) — kept; the new version is at $DEST.slickrails-new."
    else
      warn "$DEST was changed by you since the last install — kept; the new version is at $DEST.slickrails-new."
    fi
    # not on this kit version: the manifest keeps what it knew (the last install's hash), or nothing
    NOW="$(awk -v d="$DEST" '$2 == d' "$MANIFEST" 2>/dev/null || true)"
  fi
  [ -n "$NOW" ] && PLACED="$PLACED$NOW
"
  return 0
}

# ------------------------------------------------- bundled under .slickrails --
# Older installs kept the rulebook and the status in the project root and a copy of the branch-protection script in
# scripts/. They move into .slickrails/ (with the user's edits); an unchanged script copy goes, `slickrails protect`
# runs the kit's own. Never in the kit's own repo, where the root files are the sources.
mkdir -p .slickrails
if [ "$TARGET" != "$KIT_DIR" ]; then
  for MOVE in "SLICKRAILS.md:.slickrails/SLICKRAILS.md" "SLICKRAILS-STATUS.md:.slickrails/STATUS.md"; do
    FROM="${MOVE%%:*}"; TO="${MOVE#*:}"
    if [ -f "$FROM" ] && [ ! -e "$TO" ]; then mv "$FROM" "$TO"; say "  ~ moved $FROM → $TO (commit the move)"; MOVED=1; fi
  done
  # what an older install wrote still names the old paths: the rules block for the agents and the CI workflows
  if [ "${MOVED:-0}" = "1" ]; then
    for F in CLAUDE.md AGENTS.md .github/workflows/*.yml; do
      # shellcheck disable=SC2016  # the backticks are literal Markdown, not command substitution
      [ -f "$F" ] && grep -Eq '(^|[^/])SLICKRAILS-STATUS\.md|`SLICKRAILS\.md`' "$F" || continue
      # shellcheck disable=SC2016  # literal Markdown backticks again
      sed -E -e 's#(^|[^/])SLICKRAILS-STATUS\.md#\1.slickrails/STATUS.md#g' -e 's#`SLICKRAILS\.md`#`.slickrails/SLICKRAILS.md`#g' \
        "$F" > "$F.slickrails-tmp" && cat "$F.slickrails-tmp" > "$F"; rm -f "$F.slickrails-tmp"
      say "  ~ $F now points at the moved files"
    done
  fi
  if [ -f scripts/setup-branch-protection.sh ]; then
    if cmp -s "$KIT_DIR/scripts/setup-branch-protection.sh" scripts/setup-branch-protection.sh; then
      rm scripts/setup-branch-protection.sh; rmdir scripts 2>/dev/null || true
      say "  ~ removed scripts/setup-branch-protection.sh (now: slickrails protect)"
    else
      say "  ! scripts/setup-branch-protection.sh is no longer needed (slickrails protect runs the kit's) — delete it unless you changed it on purpose"
    fi
  fi
fi

# -------------------------------------------------------------- rulebook ----
place "$RULEBOOK" ".slickrails/SLICKRAILS.md"

# ------------------------------------------------------------ .slickrails ---
mkdir -p .slickrails
[ -f .slickrails/rules.md ] || { cp "$(tpl rules.md)" .slickrails/rules.md; added .slickrails/rules.md; }
# a stack's review rules, only where the stack is, once (the marker): the AI review reads rules.md
case " $STACKS" in *" php:"*)
  if ! grep -q '<!-- slickrails:php -->' .slickrails/rules.md 2>/dev/null; then
    [ -z "$(tail -c 1 .slickrails/rules.md)" ] || echo >> .slickrails/rules.md
    cat "$(tpl rules-php.md)" >> .slickrails/rules.md; say "  ~ .slickrails/rules.md: PHP review rules added (PHPStan baseline, Blade {!! !!})"
  fi;;
esac
[ -f .slickrails/review-learnings.md ] || { cp "$KIT_DIR/templates/review-learnings.md" .slickrails/review-learnings.md; added .slickrails/review-learnings.md; }

if [ ! -f .slickrails/config.sh ]; then
  stacks_commands "$STACKS"
  CHECK_TYPECHECK="$STACKS_TYPECHECK"; CHECK_TEST="$STACKS_TEST"
  # The local AI review follows what is installed here: claude or codex reviews with the user's own login (no API key).
  # --agent codex prefers codex when both are there. Only decided when config.sh is written (it is never overwritten).
  REVIEW_ON="0"; REVIEW_WITH="auto"
  if [ "$REVIEW" != "off" ]; then
    HAS_CLAUDE=0; command -v claude >/dev/null 2>&1 && HAS_CLAUDE=1
    HAS_CODEX=0; { command -v codex >/dev/null 2>&1 \
      || [ -x "${SLICKRAILS_CODEX_APP:-/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex}" ]; } && HAS_CODEX=1
    case "$REVIEW" in
      claude) [ "$HAS_CLAUDE" = "1" ] && REVIEW_WITH=claude;;
      codex)  [ "$HAS_CODEX" = "1" ] && REVIEW_WITH=codex;;
      *)      if [ "$AGENT" = "codex" ] && [ "$HAS_CODEX" = "1" ]; then REVIEW_WITH=codex
              elif [ "$HAS_CLAUDE" = "1" ]; then REVIEW_WITH=claude
              elif [ "$HAS_CODEX" = "1" ]; then REVIEW_WITH=codex; fi;;
    esac
    if [ "$REVIEW_WITH" != "auto" ]; then
      REVIEW_ON="1"; say "  + local AI review before every push, with your $REVIEW_WITH CLI (no API key; off: CHECK_PREPUSH_REVIEW=\"0\")"
    else
      say "  - local AI review stays off: no claude or codex CLI found (install one, then set CHECK_PREPUSH_REVIEW=\"1\")"
    fi
  fi
  cat > .slickrails/config.sh <<EOF
# slickrails: checks for this repo's git hooks (generated by install.sh).
# Empty string = check skipped. Commands run in the repo root.
CHECK_TYPECHECK="$CHECK_TYPECHECK"
CHECK_TEST="$CHECK_TEST"
CHECK_LINT_STAGED="$STACKS_STAGED"
# Optional boundary check: module dependencies against ARCHITECTURE.md, in pre-push and CI. Empty = off.
# slickrails status suggests a tool for your stack; docs/features/boundary-check.md shows how only NEW violations fail.
CHECK_ARCH=""
# Optional: what the Claude Code Stop hook runs (defaults to typecheck + tests).
#CHECK_SESSION=""
# "1" = when a session changed documentation only (.md/.markdown/.rst/.adoc; not .mdx), the Stop hook runs only
# CHECK_TYPECHECK. Off by default: leave it off if your docs are built (a Markdown blog). pre-push always runs everything.
CHECK_SESSION_DOCS_ONLY="0"
# Hooks find pnpm, nvm/volta/mise node etc. on their own; a tool elsewhere: its directory here (in front of PATH).
#SLICKRAILS_EXTRA_PATH=""
# AI review of the outgoing diff on every push, with the local claude or codex CLI (your login, no API key).
CHECK_PREPUSH_REVIEW="$REVIEW_ON"
# Which CLI reviews: auto (claude, else codex) | claude | codex
REVIEW_CLI="$REVIEW_WITH"
# Review strictness for all AI reviews: quiet (high-risk only) | chill | assertive.
REVIEW_PROFILE="chill"
# A failed or invalid AI review is reported as ERROR, never as PASS. warn = the push proceeds unreviewed; block = it stops.
REVIEW_ON_ERROR="warn"
EOF
  # several stacks or a folder: which ones, so a later init can tell a new stack from one the team took out of the
  # checks (a one-stack config.sh stays as it always was; there the manifest's CI template says the stack)
  # (and with the team's own ci.yml, where the manifest gets no CI line to tell the stack by)
  # (and for a root stack without a CI template of its own, which the manifest cannot name either)
  case "$STACKS" in
    *" "*|*:[!.]*|*:.?*) stacks_record "$STACKS";;
    generic:.) if [ -f .github/workflows/ci.yml ]; then stacks_record "$STACKS"; fi;;
    *) if [ -f .github/workflows/ci.yml ] || [ ! -f "$STACKS_DIR/../templates/workflows/ci-stacks/${STACKS%%:*}.yml" ]; then stacks_record "$STACKS"; fi;;
  esac
  # a check a stack cannot set up (PHPStan without its config): a line in config.sh and in this output
  stacks_note_config "$STACKS"
  say "  + .slickrails/config.sh (stack: $STACK — adjust as needed)"
  # nothing to check found for this stack (Python without tests/, a yarn project without a test script, …): every hook
  # would pass, and the setup check in CI fails until a check is named — said now, not on the first PR
  if [ -z "$CHECK_TYPECHECK" ] && [ -z "$CHECK_TEST" ]; then
    warn "no test or typecheck command found for this $STACK project — .slickrails/config.sh checks nothing, so every hook passes."
    warn "Set CHECK_TEST (and CHECK_TYPECHECK) there. Until then the 'slickrails setup' step in CI fails (repository variable SLICKRAILS_SETUP_CHECK=warn reports only)."
  elif [ -z "$CHECK_TEST" ]; then
    # a typecheck alone (a yarn/bun project without a test script, …): same words as doctor, which reports it as a problem
    warn "CHECK_TEST in .slickrails/config.sh is empty — it checks nothing, no test runs in the hooks or in CI. Set it to the project's test command (slickrails doctor reports this as a problem)."
  fi
else
  # config.sh is the team's: a stack that came after the last init adds its commands behind the existing ones, every
  # other value stays as it is (stacks_add in stacks/lib.sh)
  STACKS_HAD="$(stacks_recorded)"
  if [ "$STACKS_HAD" = "?" ]; then
    # what an earlier init set up is unknown (an older kit): nothing is added, today's stacks become the record
    stacks_record "$STACKS"
    say "  ~ .slickrails/config.sh: stacks recorded as found now ($(stacks_label "$STACKS")); what the earlier install set up is unknown, so no check was added — make sure config.sh covers them"
  else
    STACKS_NEW="$(stacks_new "$STACKS" "$STACKS_HAD")"
    [ -n "$STACKS_NEW" ] && stacks_add "$STACKS_NEW" "$STACKS_HAD"
    stacks_late "$STACKS" "$STACKS_HAD" | while IFS= read -r SL_LINE; do warn "$SL_LINE"; done
  fi
fi

# ----------------------------------------------------------------- hooks ----
mkdir -p .githooks
place "$KIT_DIR/templates/hooks/pre-commit" ".githooks/pre-commit"
place "$KIT_DIR/templates/hooks/pre-push"   ".githooks/pre-push"
place "$KIT_DIR/templates/hooks/commit-msg" ".githooks/commit-msg"
place "$KIT_DIR/templates/hooks/post-merge" ".githooks/post-merge"
chmod +x .githooks/pre-commit .githooks/pre-push .githooks/commit-msg .githooks/post-merge 2>/dev/null || true
# core.hooksPath is a single setting: switching it silently would switch off another hook manager (Husky, ...).
CUR_HOOKS_PATH="$(git config core.hooksPath 2>/dev/null || true)"
# The same for hooks of another tool in git's default folder (lefthook and pre-commit write to .git/hooks and leave
# core.hooksPath empty): setting core.hooksPath would switch them off. Executable files there, not *.sample, count.
HM_WHAT="core.hooksPath is"
if [ -z "$CUR_HOOKS_PATH" ]; then
  CUR_HOOKS_PATH="$(default_hooks_dir)"
  [ -z "$CUR_HOOKS_PATH" ] || HM_WHAT="git's default hook folder,"
fi
# HOOKS_OWN: core.hooksPath is .githooks (a fresh clone gets it back from the agents' guard); HOOKS_ACTIVE: the slickrails
# hooks run, directly or chained into the other manager's hooks (the same check as doctor)
HOOKS_ACTIVE=1; HOOKS_OWN=0
if [ -z "$CUR_HOOKS_PATH" ] || is_our_hooks_path "$CUR_HOOKS_PATH"; then
  HOOKS_OWN=1
  git config core.hooksPath .githooks
  say "  ~ core.hooksPath = .githooks"
elif HOOKS_MISS="$(hooks_unchained "$CUR_HOOKS_PATH")"; [ -z "$HOOKS_MISS" ]; then
  say "  = $HM_WHAT $CUR_HOOKS_PATH, and it calls .githooks/* (chained; not verified that it runs)"
else
  HOOKS_ACTIVE=0
  warn "$HM_WHAT '$CUR_HOOKS_PATH' (another hook manager?) — the slickrails git hooks are NOT active (NOT chained: $HOOKS_MISS)."
  HM_DIR="${CUR_HOOKS_PATH%/}"; case "$HM_DIR" in */_) HM_DIR="${HM_DIR%/_}";; esac   # Husky 9 runs .husky/<hook>
  warn "The hook files are in .githooks/. Either call each of them (pre-commit, commit-msg, pre-push, post-merge) from your hook manager (e.g. 'sh .githooks/pre-commit \"\$@\"' in $HM_DIR/pre-commit, the same for the other three), or switch with 'git config core.hooksPath .githooks' (that disables the other hooks)."
fi
# ------------------------------------------------------------- workflows ----
# One ci.yml put together from the stacks' CI pieces (stacks_ci), each stack set up in its folder, the checks once.
# When they cannot all be put together (a stack without a piece, an odd folder name): the root's stack alone (with
# several in the root: the last in STACK_ORDER, as before the adapters), which is said. A stack alone in a folder gets
# one only when its adapter says so (<name>_ci_folder). The manifest names the piece (ci-stacks for several stacks); the CI
# templates are one family (template_family), so an unedited ci.yml of any of them, an older ci-<stack>.yml too, is replaced.
STACKS_CI_MISSING=""; STACKS_CI_ODD=""; CI_FROM=""; CI_ONE=""
CI_GEN="$(mktemp "${TMPDIR:-/tmp}/slickrails-ci.XXXXXX")"
case "$STACKS" in *" "*) stacks_ci "$STACKS" "$CI_GEN" && CI_FROM="templates/workflows/ci-stacks";; esac
CI_MISS="$STACKS_CI_MISSING"; CI_ODD="$STACKS_CI_ODD"
if [ -z "$CI_FROM" ]; then
  for SE in $STACKS; do [ "${SE#*:}" = "." ] && CI_ONE="$SE"; done
  case "$STACKS" in *" "*|*:.) ;; *) command -v "${STACKS%%:*}_ci_folder" >/dev/null 2>&1 && CI_ONE="$STACKS";; esac
  [ -n "$CI_ONE" ] && [ "$CI_ONE" != generic:. ] && stacks_ci "$CI_ONE" "$CI_GEN" && CI_FROM="templates/workflows/ci-stacks/${CI_ONE%%:*}.yml"
fi
# the folders a ci.yml init put together works in (its first line says so): the team's own may name a folder only the
# runner has (a second checkout, a build/ a step makes), even with the kit's first line pasted in further down. CRLF, a
# trailing comment or spaces, either quote are taken off.
ci_dirs() {
  ! head -n 1 .github/workflows/ci.yml 2>/dev/null | grep -q 'put together by slickrails init' || sed -n "s/^ *working-directory: *//p" .github/workflows/ci.yml | tr -d '\r' |
    sed "s/[[:space:]]#.*//; s/[[:space:]]*\$//; s/^'\(.*\)'\$/\1/; s/^\"\(.*\)\"\$/\1/" | sort -u
}
CI_DIRS_WAS="$(ci_dirs)"
[ -z "$CI_FROM" ] || place "$CI_GEN" ".github/workflows/ci.yml" "$CI_FROM"
# an unedited ci.yml just replaced while a folder it set up is gone: the new one drops that folder, which is said
if [ -n "$CI_FROM" ] && [ -n "$CI_DIRS_WAS" ] && cmp -s "$CI_GEN" .github/workflows/ci.yml; then
  printf '%s\n' "$CI_DIRS_WAS" | while IFS= read -r CI_WD; do case "$CI_WD" in ''|*'$'*) continue;; esac; [ -d "$CI_WD" ] ||
    say "  ~ .github/workflows/ci.yml no longer sets up $CI_WD/ (the folder is gone)"; done
fi
# a one-stack ci.yml just replaced by the one for several stacks: its manifest line named the stack an earlier init set
# up, the new one names none, so that goes into config.sh (else status could no longer tell a stack init did not add)
if [ "$CI_FROM" = templates/workflows/ci-stacks ] && [ -n "${STACKS_HAD:-}" ] && [ "$STACKS_HAD" != "?" ] \
  && cmp -s "$CI_GEN" .github/workflows/ci.yml && ! grep -q '^[[:space:]]*SLICKRAILS_STACKS=' .slickrails/config.sh; then
  stacks_record "$STACKS_HAD"
  say "  ~ .slickrails/config.sh: recorded the stack the old ci.yml set up ($(stacks_label "$STACKS_HAD"))"
fi
rm -f "$CI_GEN"
[ "$STACKS" = "generic:." ] && warn "Unknown stack — no ci.yml installed (write one by hand; the kit's pieces are in templates/workflows/ci-stacks/)."
CI_MISS="${CI_MISS:-$STACKS_CI_MISSING}"; CI_ODD="${CI_ODD:-$STACKS_CI_ODD}"
[ -z "$CI_MISS" ] || warn "CI: the kit has no CI piece for $CI_MISS yet, so no ci.yml for all stacks could be put together."
[ -z "$CI_ODD" ] || warn "CI: the folder $CI_ODD has a ':' or '#' in its name, which a ci.yml cannot carry safely, so no ci.yml for all stacks could be put together. Renaming it helps."
[ "$CI_ONE" = "$STACKS" ] || [ "$CI_FROM" = templates/workflows/ci-stacks ] || case "$STACKS" in
  *" "*|*:[!.]*|*:.?*)
    if [ -n "$CI_FROM" ]; then
      warn "CI: .github/workflows/ci.yml sets up ${CI_ONE%%:*} in the root only, but runs every check in .slickrails/config.sh ($(stacks_label "$STACKS")). Add the setup for the others to it (their pieces are in the kit's templates/workflows/ci-stacks/), or CI turns red."
    else
      warn "CI: no ci.yml installed — this repo has $(stacks_label "$STACKS"), and a stack alone in a folder gets none. Write .github/workflows/ci.yml by hand (the pieces: the kit's templates/workflows/ci-stacks/); the git hooks check all of them."
    fi;;
esac
# a folder the ci.yml init put together works in that is not there (deleted or renamed after init; place keeps that
# ci.yml): its steps fail
ci_dirs | while IFS= read -r CI_WD; do case "$CI_WD" in ''|*'$'*) continue;; esac; [ -d "$CI_WD" ] ||
    warn "CI: .github/workflows/ci.yml sets up $CI_WD/, which is gone — those steps fail and CI turns red. Put ci.yml together again (move ci.yml.slickrails-new over it, if init left one there) or take those steps out."; done
place "$KIT_DIR/templates/workflows/security.yml"      ".github/workflows/security.yml"
# composer audit, only where PHP is (a workflow of its own: security.yml stays what every repo gets)
# PHP: composer audit in CI, unless a workflow of the repo's own runs it already (a second one is noise)
case " $STACKS" in *" php:"*)
  OWN_AUDIT=""
  for AUDIT_WF in .github/workflows/*.yml .github/workflows/*.yaml; do
    [ -f "$AUDIT_WF" ] && [ "$AUDIT_WF" != .github/workflows/security-php.yml ] && grep -q 'composer audit' "$AUDIT_WF" && { OWN_AUDIT="$AUDIT_WF"; break; }
  done
  if [ -n "$OWN_AUDIT" ]; then say "  = composer audit already runs in $OWN_AUDIT — no security-php.yml added"
  else place "$KIT_DIR/templates/workflows/security-php.yml" ".github/workflows/security-php.yml"; fi;;
esac
# The AI review runs locally before every push (ai-review.sh); the same review on GitHub is opt-in
[ "$GITHUB_REVIEW" = "1" ] && place "$KIT_DIR/templates/workflows/claude-review.yml" ".github/workflows/claude-review.yml"
place "$KIT_DIR/templates/workflows/pr-size.yml"       ".github/workflows/pr-size.yml"
# Dependabot only for the ecosystems this repo has (all in the root, where the entries look): an npm or pip entry with
# nothing to check runs red on every schedule. Each combination is its own template, so place() keeps its rules.
DEP_ECOS=""
ls .github/workflows/* >/dev/null 2>&1 && DEP_ECOS="actions"
# Every adapter's audit part looks at the root's files, a stack or not: a package.json for Prettier has real
# dependencies too. The variant's name lists the ecosystems in a fixed order (actions-npm-pip).
ECOS=" "; for SA in $STACK_ORDER; do ECOS="$ECOS$("${SA}_audit" .) "; done
for SA_E in npm pip; do case "$ECOS" in *" $SA_E "*) DEP_ECOS="${DEP_ECOS:+$DEP_ECOS-}$SA_E";; esac; done
# Composer: in the PHP project's folder (laravel/ -> directory "/laravel"), else in the root when composer.json is there.
# Its entry goes behind the variant of the other ecosystems; the file is made here and recorded as the variant
# actions-composer-npm and so on (one template family, see template_family).
DEP_COMPOSER=""
for SE in $STACKS; do [ "${SE%%:*}" = php ] && DEP_COMPOSER="$(stacks_dir "${SE#*:}")"; done
[ -z "$DEP_COMPOSER" ] && case "$ECOS" in *" composer "*) DEP_COMPOSER=".";; esac
if [ -n "$DEP_COMPOSER" ]; then
  DEP_DIR="/"; [ "$DEP_COMPOSER" = "." ] || DEP_DIR="/$DEP_COMPOSER"
  case "$DEP_ECOS" in   # the variant's name in the fixed order actions-composer-npm-pip
    "") DEP_NAME="composer";; actions) DEP_NAME="actions-composer";; actions-*) DEP_NAME="actions-composer-${DEP_ECOS#actions-}";;
    *) DEP_NAME="composer-$DEP_ECOS";;
  esac
  DEP_TMP="$(mktemp "${TMPDIR:-/tmp}/slickrails-dependabot.XXXXXX")"
  DEP_ENTRY="$(awk -v d="$DEP_DIR" 'f { sub(/directory: "\/"/, "directory: \"" d "\""); print } /^updates:/ { f = 1 }' "$KIT_DIR/templates/dependabot/composer.yml")"
  case "$DEP_ECOS" in
    "")              sed -n '1,/^updates:/p' "$KIT_DIR/templates/dependabot/composer.yml" > "$DEP_TMP";;
    actions-npm-pip) cat "$KIT_DIR/templates/dependabot.yml" > "$DEP_TMP";;
    *)               cat "$KIT_DIR/templates/dependabot/$DEP_ECOS.yml" > "$DEP_TMP";;
  esac
  printf '%s\n' "$DEP_ENTRY" >> "$DEP_TMP"
  place "$DEP_TMP" ".github/dependabot.yml" "templates/dependabot/$DEP_NAME.yml"; rm -f "$DEP_TMP"
else case "$DEP_ECOS" in
  "")              ;;   # nothing Dependabot could update
  actions-npm-pip) place "$KIT_DIR/templates/dependabot.yml"              ".github/dependabot.yml";;
  *)               place "$KIT_DIR/templates/dependabot/$DEP_ECOS.yml"    ".github/dependabot.yml";;
esac; fi
if [ "$HAS_PLAYWRIGHT" = "1" ]; then
  place "$KIT_DIR/templates/workflows/smoke-playwright.yml" ".github/workflows/smoke.yml"
elif case " $STACKS " in *" node:. "*) true;; *) false;; esac; then
  case "$NODE_PM" in pnpm) PW_ADD="pnpm create playwright";; yarn) PW_ADD="yarn create playwright";; bun) PW_ADD="bun create playwright";;
    *) PW_ADD="npm init playwright@latest";; esac
  warn "No @playwright/test in this project — smoke workflow not installed (rule 2: critical flows need a browser test)."
  warn "Add it: $PW_ADD, write a smoke test for one critical flow, then run slickrails init again (it adds .github/workflows/smoke.yml)."
fi

# ----------------------------------------------- docs layer (rule 11) -------
mkdir -p docs/features
[ -f docs/features/README.md ]    || { cp "$(tpl docs-readme.md)" docs/features/README.md; added docs/features/README.md; }
[ -f docs/features/_TEMPLATE.md ] || { cp "$(tpl feature-dossier.md)" docs/features/_TEMPLATE.md; added docs/features/_TEMPLATE.md; }
place "$(tpl pr-template.md)" ".github/PULL_REQUEST_TEMPLATE.md"
# CODEOWNERS for sensitive paths: every line commented out until the repo names real people (enforced only with
# CODEOWNER_REVIEWS=1 slickrails protect). An existing CODEOWNERS anywhere GitHub looks is left alone.
if [ ! -f .github/CODEOWNERS ] && [ ! -f CODEOWNERS ] && [ ! -f docs/CODEOWNERS ]; then
  cp "$KIT_DIR/templates/codeowners" .github/CODEOWNERS; added .github/CODEOWNERS
fi

# ------------------------------------------ AI-session enforcement ----------
place "$KIT_DIR/templates/session-check.sh" ".slickrails/session-check.sh"
place "$KIT_DIR/templates/ai-review.sh"     ".slickrails/ai-review.sh"
place "$KIT_DIR/templates/bash-guard.sh"    ".slickrails/bash-guard.sh"
place "$KIT_DIR/templates/dep-check.sh"     ".slickrails/dep-check.sh"
place "$KIT_DIR/templates/setup-check.sh"   ".slickrails/setup-check.sh"
place "$KIT_DIR/templates/env.sh"           ".slickrails/env.sh"   # sourced by the hooks: their PATH
# a stack's helper, only where the stack is: php's checks run through it (says clearly when php or composer is missing)
case " $STACKS" in *" php:"*) place "$KIT_DIR/templates/php-check.sh" ".slickrails/php-check.sh"; chmod +x .slickrails/php-check.sh 2>/dev/null || true;; esac
chmod +x .slickrails/session-check.sh .slickrails/ai-review.sh .slickrails/bash-guard.sh .slickrails/dep-check.sh .slickrails/setup-check.sh 2>/dev/null || true

# Agent hook configuration: the same Stop gate and Bash guard for Claude Code and for the Codex CLI.
case "$AGENT" in
  claude|both)
    install_hooks_file ".claude/settings.json" "$KIT_DIR/templates/claude-settings.json" "Claude Code"
    # --status-mod: Claude Code offers the slickrails marketplace and its status mod to everyone who trusts the repo
    if [ "$STATUS_MOD" = "1" ]; then
      SM_TMP=".claude/settings.json.slickrails-tmp"
      if command -v jq >/dev/null 2>&1; then
        jq --arg repo "$SLICKRAILS_MARKETPLACE" '.extraKnownMarketplaces.slickrails = {source: {source: "github", repo: $repo}}
             | .enabledPlugins["slickrails-status@slickrails"] = true' .claude/settings.json > "$SM_TMP" 2>/dev/null || rm -f "$SM_TMP"
      elif command -v node >/dev/null 2>&1; then
        node -e 'const fs=require("fs"),[f,r,o]=process.argv.slice(1),s=JSON.parse(fs.readFileSync(f,"utf8"));
          s.extraKnownMarketplaces=Object.assign({},s.extraKnownMarketplaces,{slickrails:{source:{source:"github",repo:r}}});
          s.enabledPlugins=Object.assign({},s.enabledPlugins,{"slickrails-status@slickrails":true});
          fs.writeFileSync(o,JSON.stringify(s,null,2)+"\n")' .claude/settings.json "$SLICKRAILS_MARKETPLACE" "$SM_TMP" 2>/dev/null || rm -f "$SM_TMP"
      fi
      if [ -s "$SM_TMP" ]; then cat "$SM_TMP" > .claude/settings.json; say "  ~ .claude/settings.json offers the slickrails-status mod ($SLICKRAILS_MARKETPLACE)"
      else warn "could not add the status mod to .claude/settings.json (needs jq or node) — install it by hand: /plugin install slickrails-status@slickrails"; fi
      rm -f "$SM_TMP"
    fi;;
esac
case "$AGENT" in
  codex|both)
    install_hooks_file ".codex/hooks.json" "$KIT_DIR/templates/codex-hooks.json" "Codex"
    say "  Codex: review and trust the new project hooks once (run /hooks in the Codex CLI) — until then they are skipped."
    say "         Project hooks load only if the project's .codex/ layer is trusted.";;
esac

# -------------------------------------------------------------- .gitignore --
GI_NEW=0; [ -f .gitignore ] || GI_NEW=1
touch .gitignore
if ! grep -qE '^\.env$' .gitignore; then
  printf '\n# slickrails\n.env\n.env.*\n!.env.example\n' >> .gitignore
  if [ "$GI_NEW" = "1" ]; then say "  + .gitignore with .env rules"; else say "  ~ .gitignore extended with .env rules"; fi
fi
# a kit update waiting next to an edited file is the human's decision, not something to commit by accident (git add -A)
if ! grep -qxF '*.slickrails-new' .gitignore; then
  [ -n "$(tail -c 1 .gitignore)" ] && printf '\n' >> .gitignore   # a last line without newline stays intact
  printf '# slickrails: kit updates waiting next to an edited file (slickrails doctor lists them)\n*.slickrails-new\n' >> .gitignore
  say "  ~ .gitignore ignores *.slickrails-new"
fi
# Agent worktrees (Claude Code puts them under .claude/worktrees/): not ignored, they make every tree look changed to
# the Stop gate and to `git add -A`. Any spelling of the rule counts as present.
if ! grep -qE '^/?\.claude/worktrees(/|/\*\*?)?[[:space:]]*$' .gitignore; then
  printf '\n# slickrails: agent worktrees\n.claude/worktrees/\n' >> .gitignore
  say "  ~ .gitignore ignores .claude/worktrees/ (agent worktrees)"
fi

# ---------------------------------------------------------------- STATUS ----
if [ ! -f .slickrails/STATUS.md ]; then
  TODAY="$(date +%Y-%m-%d)"
  HOOKS_MARK="☑"; [ "$HOOKS_ACTIVE" = "1" ] || HOOKS_MARK="☐"
  # rule 6 (AI review before merge) is in place when the local review runs before every push
  REVIEW_MARK="☐"; grep -Eq '^[[:space:]]*CHECK_PREPUSH_REVIEW=("1"|1)' .slickrails/config.sh 2>/dev/null && REVIEW_MARK="☑"
  sed -e "s/__DATE__/$TODAY/g" \
      -e "s/__HOOKS__/$HOOKS_MARK/g" \
      -e "s/__REVIEW__/$REVIEW_MARK/g" \
      -e "s/__WORKFLOWS__/☑/g" \
      -e "s/__STACK__/$STACK/g" \
      "$(tpl slickrails-status.md)" > .slickrails/STATUS.md
  added .slickrails/STATUS.md
fi
# Hooks inactive: record it once (also on a rerun after a hook manager appeared). The status file is the user's
# document, so a line is added but never removed; `slickrails doctor` shows the current truth.
if [ "$HOOKS_ACTIVE" != "1" ] && [ -f .slickrails/STATUS.md ] && ! grep -qE 'NOT active|NICHT aktiv' .slickrails/STATUS.md; then
  TODAY="$(date +%Y-%m-%d)"
  if [ "$LANG_CODE" = "de" ]; then
    printf '%s\n' "- $TODAY: Git-Hooks sind NICHT aktiv — Hooks eines anderen Werkzeugs in '$CUR_HOOKS_PATH'. Hooks aus .githooks/ dort einhaengen oder 'git config core.hooksPath .githooks' setzen." >> .slickrails/STATUS.md
  else
    printf '%s\n' "- $TODAY: git hooks are NOT active — another tool's hooks are in '$CUR_HOOKS_PATH'. Call the hooks in .githooks/ from there, or run 'git config core.hooksPath .githooks'." >> .slickrails/STATUS.md
  fi
fi

# ------------------------------------------------- agent rules block --------
# The same binding block goes into CLAUDE.md (Claude Code) and AGENTS.md
# (the cross-tool convention read by Codex, Cursor, and others).
for AGENT_FILE in CLAUDE.md AGENTS.md; do
  if [ -f "$AGENT_FILE" ] && grep -q 'slickrails:start' "$AGENT_FILE"; then
    : # block already present
  else
    { [ -f "$AGENT_FILE" ] && printf '\n'; cat "$(tpl claude-md-section.md)"; } >> "$AGENT_FILE"
    say "  ~ $AGENT_FILE extended with the slickrails rules block"
  fi
done

# Module map: a recommendation, only placed on request, and never over a file that is there (it is the team's, not the kit's).
# Anything of that name counts as there: a folder (cp would put the template inside it) or a link, dangling ones too.
if [ -e ARCHITECTURE.md ] || [ -L ARCHITECTURE.md ]; then
  [ "$WITH_ARCH" = "1" ] && say "  ARCHITECTURE.md exists — kept as it is (not overwritten)"
elif [ "$WITH_ARCH" = "1" ]; then
  cp "$(tpl architecture.md)" ARCHITECTURE.md
  say "  + ARCHITECTURE.md (module map template: fill in your modules)"
else
  say "Recommended: a module map for your agents (ARCHITECTURE.md). Add the template with: slickrails init --with-architecture"
fi

# what was placed, for the next run: a file that still has this hash then was not edited and can be updated. The
# version column is per file: a kept file keeps the line of the version it is on (or has none when that is unknown).
{ printf '# slickrails %s — what the installer placed: hash, file, template, kit version of the file. Commit it; do not edit.\n' "$KIT_VERSION"
  printf '%s' "$PLACED"; } > "$MANIFEST"

# Hooks inactive (another hook manager owns core.hooksPath): this, not a commit step, is how init ends — a commit now
# runs none of the slickrails checks. Husky 9 sets core.hooksPath=<dir>/_ and runs <dir>/<hook>, Husky 5-8 sets <dir>
# and git runs <dir>/<hook> itself. The line adds a call to the slickrails hook at the end of each, next to what is
# already there: only once (rerun safe), and a hook it creates gets a shebang and +x (git skips it otherwise). <dir> comes
# from core.hooksPath, so Husky in a subfolder (monorepo) gets it in its own folder.
hooks_off_close() { # hooks_off_close <commit command>
  say ""
  say "!! The slickrails git hooks are NOT active: $HM_WHAT '$CUR_HOOKS_PATH' (another hook manager)."
  say "   Until they are chained in, no slickrails check runs on your commits and pushes. Before you commit:"
  case "$CUR_HOOKS_PATH" in
    .husky|.husky/|.husky/_|.husky/_/|*/.husky|*/.husky/|*/.husky/_|*/.husky/_/)
      HK_DIR="${CUR_HOOKS_PATH%/}"; HK_DIR="${HK_DIR%/_}"
      say "   Husky: run this one line in the repo root; it adds the slickrails hooks to $HK_DIR/, next to yours:"
      say "     for h in pre-commit commit-msg pre-push post-merge; do f=\"$HK_DIR/\$h\"; [ -f \"\$f\" ] || { printf '#!/bin/sh\\n' > \"\$f\"; chmod +x \"\$f\"; }; grep -qs \"^[^#]*\\.githooks/\$h\" \"\$f\" || printf '\\nsh .githooks/%s \"\$@\"\\n' \"\$h\" >> \"\$f\"; done";;
    *)
      say "   Call them from that hook manager: in its pre-commit hook ($CUR_HOOKS_PATH/) add  sh .githooks/pre-commit \"\$@\""
      say "   and the same for commit-msg, pre-push and post-merge.";;
  esac
  say "   Then commit: $1"
  say "   Or use only the slickrails hooks: git config core.hooksPath .githooks (the other manager's hooks then stop running)."
  say "   Until one of these is done, the slickrails git hooks are NOT active."
}

# Self-check: can an agent test, typecheck and start each stack here (stacks_selfcheck in stacks/lib.sh)
stacks_selfcheck "$STACKS"
say ""
say "Self-check (can agents check their own work here?):"
printf '%s' "$SELFCHECK_TEXT" | while IFS= read -r SC_LINE; do say "  $SC_LINE"; done

say ""
# An update: what happened to the kit files, and what is left to decide. The first-install text does not apply.
if [ "$IS_UPDATE" = "1" ]; then
  OPEN="$(find . -name '*.slickrails-new' -not -path './.git/*' -not -path '*/node_modules/*' | sed 's|^\./||' | sort)"
  N_OPEN="$(printf '%s' "$OPEN" | grep -c . || true)"
  say "Updated to slickrails $KIT_VERSION: $REPLACED replaced, $KEPT kept (edited or of unknown origin), $N_OPEN open .slickrails-new, $ADDED new."
  if [ "$N_OPEN" -gt 0 ]; then
    printf '%s\n' "$OPEN" | while read -r F; do say "  ! $F"; done
    say "  Next, for each file F: look: diff F F.slickrails-new · take it: mv F.slickrails-new F · keep yours: rm F.slickrails-new"
  fi
  UPDATE_COMMIT="git add -A && git commit -m \"Update slickrails to $KIT_VERSION\" -m \"Why: the newer kit brings its fixes and checks to this repo (see the slickrails CHANGELOG)\" -m \"What: $REPLACED unedited kit files replaced, $ADDED added\""
  if [ "$HOOKS_ACTIVE" = "1" ]; then say "  Then commit the update: $UPDATE_COMMIT"; else hooks_off_close "$UPDATE_COMMIT"; fi
  exit 0
fi
say "Done: $ADDED files added (list them: git status; or run with --verbose)."
# Next steps: only the ones that apply to this repo
ON_GITHUB=0; case "$(git remote get-url origin 2>/dev/null || true)" in *github.com*) ON_GITHUB=1;; esac
N=0; step() { N=$((N + 1)); say "  $N. $1"; shift; for L in "$@"; do say "     $L"; done; }
say "Next steps:"
step "Check .slickrails/config.sh: are the checks right for this repo?"
# without gitleaks the pre-commit hook only knows a handful of key patterns (templates/hooks/pre-commit)
command -v gitleaks >/dev/null 2>&1 || step "Install gitleaks: brew install gitleaks   (other systems: https://github.com/gitleaks/gitleaks#installing)" \
     "without it the pre-commit hook only catches a few key formats (OpenAI, AWS, GitHub, Slack, Google, private keys);" \
     "other tokens, passwords and connection strings get committed unnoticed."
step "Read the slickrails block in CLAUDE.md and AGENTS.md (between slickrails:start and slickrails:end):" \
     "these are the rules your coding agents work by. Project-specific review points go in .slickrails/rules.md."
FIRST_COMMIT="git add -A && git commit -m \"Install slickrails\" -m \"Why: every change in this repo goes through the same checks: git hooks, CI and the AI review\" -m \"What: git hooks, CI workflows, the feature-dossier docs layer and the rules block for coding agents\""
[ "$HOOKS_ACTIVE" = "1" ] && step "Commit. The first commit is big, so the commit-msg hook wants a body:" "$FIRST_COMMIT"
if [ "$ON_GITHUB" = "1" ]; then
  if command -v gh >/dev/null 2>&1; then
    step "After the first push, protect main on GitHub: slickrails protect   (without the slickrails command: sh $KIT_DIR/scripts/setup-branch-protection.sh)"
  else
    step "After the first push, protect main on GitHub. That needs the gh CLI, which is not installed:" \
         "brew install gh   (other systems: https://cli.github.com), then gh auth login, then slickrails protect"
  fi
  if [ "$GITHUB_REVIEW" = "1" ]; then
    step "For the AI review on GitHub (claude-review.yml): install the Claude GitHub App (https://github.com/apps/claude)" \
         "and set ONE repo secret, CLAUDE_CODE_OAUTH_TOKEN ('claude setup-token') or ANTHROPIC_API_KEY;" \
         "'/install-github-app' in Claude Code does both."
  else
    step "Optional: the same AI review server-side on GitHub too (App + secret, uses Actions minutes): slickrails github-review"
  fi
else
  step "Optional, with a GitHub remote: the AI review server-side on GitHub too: slickrails github-review"
fi
[ "$STATUS_MOD" = "1" ] || step "Optional: slickrails in Claude Code's status line (guard, review, checks, open rules):" \
     "/plugin marketplace add $SLICKRAILS_MARKETPLACE  then  /plugin install slickrails-status@slickrails   (for the whole team: --status-mod)"
case "$AGENT" in
  claude) TRUST_WHO="Claude Code asks";; codex) TRUST_WHO="Codex asks (/hooks)";; *) TRUST_WHO="Claude Code / Codex ask (Codex: /hooks)";;
esac
step "$TRUST_WHO once whether to trust this project's hooks. If you decline, they stay off: no Stop gate" \
     "(the checks before an agent ends its turn) and no Bash guard (it stops --no-verify and destructive commands)."
# with another hook manager in core.hooksPath the guard leaves it alone: no promise that the hooks come on by themselves
if [ "$HOOKS_OWN" = "1" ]; then
  step "Fresh clones: git does not copy core.hooksPath. An agent's first tool call switches the hooks on;" \
       "by hand: git config core.hooksPath .githooks. Update this repo to a newer kit: slickrails upgrade, then slickrails init."
else
  step "Update this repo to a newer kit: slickrails upgrade, then slickrails init."
fi
step "Optional: a step-by-step process on top of these checks (spec, tickets, TDD, review): slickfab, https://github.com/l0kl97/slickfab"
[ "$HOOKS_ACTIVE" = "1" ] || hooks_off_close "$FIRST_COMMIT"
