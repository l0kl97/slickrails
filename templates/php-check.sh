#!/bin/sh
# slickrails: the PHP stack's checks (installed only in repos with PHP; config.sh calls it).
#   sh .slickrails/php-check.sh <php|composer|vendor/bin/...> [args]   a pre-push check (CHECK_TEST, CHECK_TYPECHECK):
#       runs it, or stops red with what is missing and how to fix it
#   sh .slickrails/php-check.sh audit                                   a pre-push check (CHECK_TYPECHECK): composer
#       audit of composer.lock unless it is unchanged against the upstream (none: nothing to do; in CI: skipped, see
#       below). Advisories are red; Packagist out of reach or slower than
#       SLICKRAILS_COMPOSER_AUDIT_TIMEOUT seconds (default 30) is said and passes (CI audits too)
#   sh .slickrails/php-check.sh staged <dir>                            the pre-commit check (CHECK_LINT_STAGED), run
#       in the repo root for the PHP project in <dir> (. = root): php -l and pint --test on its staged PHP files, and no
#       new entries in its PHPStan baseline. A missing php or pint is a yellow line, not a block: nothing could be
#       checked, which is said, and the commit goes on (the pre-push checks need them and stay red without them).

set -u

say()  { printf '%s\n' "slickrails[php]: $*" >&2; }
note() { if [ -t 2 ]; then printf '\033[33m%s\033[0m\n' "slickrails[php]: $*" >&2; else say "$*"; fi; }
FIX_PHP="fix: install PHP (e.g. brew install php, apt install php-cli) where git hooks find it — check with: command -v php"
FIX_COMPOSER="fix: install Composer (e.g. brew install composer, see getcomposer.org) where git hooks find it — check with: command -v composer"

# The audit's timeout stops the whole tree: composer is a PHP script and may have started more (as the Stop gate does,
# session-check.sh). "pid ppid" of every process: POSIX ps, else Git Bash's ps ("PID PPID PGID WINPID ...", a status
# letter in front of a stopped process). Frozen top-down, so nothing new appears between the listing and the kill.
pslist() {
  ps -A -o pid=,ppid= 2>/dev/null && return 0
  PSL="$(ps -e 2>/dev/null)" || return 1
  printf '%s\n' "$PSL" | awk 'NR > 1 { if ($1 ~ /^[0-9]+$/) print $1, $2; else print $2, $3 }'
}
children() { pslist | awk -v p="$1" '$2 == p { print $1 }'; }
descendants() { for C in $(children "$1"); do echo "$C"; descendants "$C"; done; }
freeze_tree() { kill -STOP "$1" 2>/dev/null; for C in $(children "$1"); do freeze_tree "$C"; done; }
kill_tree() {
  freeze_tree "$1"
  KIDS="$(descendants "$1")"
  for K in "$1" $KIDS; do kill -TERM "$K" 2>/dev/null; done
  for K in "$1" $KIDS; do kill -CONT "$K" 2>/dev/null; done   # a stopped process acts on TERM only once it runs again
  sleep 1
  for K in "$1" $KIDS; do kill -9 "$K" 2>/dev/null; done      # something ignores TERM
}

# ------------------------------------------------------------------- pre-push ---
if [ "${1:-}" != "staged" ]; then
  [ "$#" -gt 0 ] || { say "usage: php-check.sh <php|composer|vendor/bin/...> [args] | staged <dir>"; exit 2; }
  if [ "$1" = "audit" ]; then
    [ -f composer.lock ] || exit 0
    # in CI it is the audit workflow's job (security-php.yml or the repo's own, also on a schedule)
    if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then say "composer audit skipped in CI — the audit workflow runs it"; exit 0; fi
    # Locally the audit asks whether THIS change brings in a vulnerable dependency: only when composer.lock differs
    # from the merge base with the branch's upstream (without one: HEAD), committed or not, or is not committed yet.
    # New advisories for dependencies nobody changed are reported by CI instead of blocking every agent turn.
    # (a branch's first push has no upstream: origin's default branch then, as the Stop gate does; with none of them,
    # a repo without remote, every run audits: once too often rather than slipping through)
    UP="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" || UP=""
    if [ -z "$UP" ]; then
      for CAND in origin/HEAD origin/main origin/master; do
        git rev-parse --verify -q "$CAND" >/dev/null 2>&1 && { UP="$CAND"; break; }
      done
    fi
    if [ -n "$UP" ] && BASE="$(git merge-base HEAD "$UP" 2>/dev/null)" && git ls-files --error-unmatch composer.lock >/dev/null 2>&1 \
       && git diff --quiet "$BASE" -- composer.lock 2>/dev/null; then
      say "composer.lock unchanged since $UP — composer audit not run (CI audits it)"; exit 0
    fi
    # The exit code is the verdict (advisories, composer 2.11's filter list of malware, cooldown); abandoned packages
    # are reported, not failed (COMPOSER_AUDIT_ABANDONED=report, as CI's --abandoned=report: 2.11 fails them by
    # default with exit 1, 2.7-2.10 with 2). The JSON names the packages.
    set -- composer audit --locked --no-interaction --format=json
    AUDIT=1
  fi
  if ! command -v php >/dev/null 2>&1; then
    say "php not found in the hook PATH — '$*' cannot run ($FIX_PHP)"; exit 1
  fi
  if [ "${AUDIT:-0}" = 1 ]; then
    command -v composer >/dev/null 2>&1 || { say "composer not found in the hook PATH — '$*' cannot run ($FIX_COMPOSER)"; exit 1; }
    LIMIT="${SLICKRAILS_COMPOSER_AUDIT_TIMEOUT:-30}"
    OUT="$(mktemp "${TMPDIR:-/tmp}/slickrails-audit.XXXXXX")" || exit 1
    ERR="$OUT.err"
    COMPOSER_AUDIT_ABANDONED=report "$@" > "$OUT" 2> "$ERR" &
    PID=$!; WAITED=0; LATE=0
    while kill -0 "$PID" 2>/dev/null; do
      if [ "$WAITED" -ge "$LIMIT" ]; then kill_tree "$PID"; LATE=1; break; fi
      sleep 1; WAITED=$((WAITED + 1))
    done
    wait "$PID"; RC=$?
    if [ "$LATE" = 1 ]; then
      rm -f "$OUT" "$ERR"; note "composer audit took longer than $LIMIT s — stopped, dependencies not checked (SLICKRAILS_COMPOSER_AUDIT_TIMEOUT sets the limit)"; exit 0
    fi
    # PHP's startup warnings can come before the JSON on stdout: it starts at the first line that begins with "{".
    # json_decode prints one line per kind: A advisories, F filter (malware), C cooldown, O abandoned, each with names
    JSONF="$OUT.json"; sed -n '/^{/,$p' "$OUT" > "$JSONF"
    # shellcheck disable=SC2016 # PHP code: its $ are PHP's
    NAMES="$(php -d display_errors=stderr -r '
      $j = json_decode(stream_get_contents(STDIN), true);
      if (!is_array($j)) exit(3);
      $names = function ($x) {
        $n = [];
        foreach ((is_array($x) ? $x : []) as $k => $v) {
          if (is_string($k)) $n[] = $k;
          elseif (is_array($v) && isset($v["packageName"])) $n[] = $v["packageName"];
          elseif (is_string($v)) $n[] = $v;
        }
        return implode(" ", array_unique($n));
      };
      foreach (["advisories" => "A", "filter" => "F", "cooldown" => "C", "abandoned" => "O"] as $key => $tag) {
        echo $tag, " ", $names($j[$key] ?? []), PHP_EOL;
      }' < "$JSONF" 2>/dev/null)"; JRC=$?
    rm -f "$JSONF"
    if [ "$JRC" -ne 0 ]; then
      # no audit result: composer before 2.4 has no audit command (nothing checked, said; CI's composer is current)
      if grep -q 'Command "audit" is not defined' "$OUT" "$ERR"; then
        rm -f "$OUT" "$ERR"; note "composer too old for audit (needs 2.4+) — dependencies not checked; update composer (composer self-update)"; exit 0
      fi
      if [ "$RC" -eq 0 ]; then rm -f "$OUT" "$ERR"; exit 0; fi
      if grep -Eqi 'curl error|could not resolve|failed to open stream|connection (timed out|refused)|network is unreachable|could not be downloaded' "$OUT" "$ERR"; then
        rm -f "$OUT" "$ERR"; note "composer audit could not reach Packagist (offline?) — dependencies not checked; CI audits them"; exit 0
      fi
      say "Blocked — composer audit failed (exit $RC, no audit result). Its first lines:"
      cat "$ERR" "$OUT" | grep -v '^[[:space:]]*$' | head -5 >&2; rm -f "$OUT" "$ERR"; exit 1
    fi
    rm -f "$OUT" "$ERR"
    pick() { printf '%s\n' "$NAMES" | sed -n "s/^$1 //p"; }
    OLD="$(pick O)"
    [ -z "$OLD" ] || note "composer audit: abandoned packages: $OLD — not maintained any more; replace them when you can"
    [ "$RC" -eq 0 ] && exit 0
    WHY=""
    [ -z "$(pick A)" ] || WHY="$WHY; security advisories for: $(pick A)"
    [ -z "$(pick F)" ] || WHY="$WHY; on composer's filter list (malware): $(pick F)"
    [ -z "$(pick C)" ] || WHY="$WHY; in cooldown (released too recently): $(pick C)"
    say "Blocked — composer audit failed (exit $RC)${WHY:-; it names no package}. Details: composer audit (in $(basename "$(pwd)")/)."
    exit 1
  fi
  # a project's scripts and artisan need what composer install puts in vendor/
  NO_VENDOR="vendor/ not found in $(basename "$(pwd)")/ — run composer install there"
  case "$1" in
    composer)
      command -v composer >/dev/null 2>&1 || { say "composer not found in the hook PATH — '$*' cannot run ($FIX_COMPOSER)"; exit 1; }
      case "${2:-}" in install|update|require|config|validate|audit|"") ;; *) [ -d vendor ] || { say "$NO_VENDOR"; exit 1; };; esac
      exec "$@";;
    php)
      [ "${2:-}" = artisan ] && [ ! -f vendor/autoload.php ] && { say "$NO_VENDOR"; exit 1; }
      exec "$@";;
    vendor/bin/*)
      [ -f "$1" ] || { say "$1 not found in $(basename "$(pwd)")/ — run composer install there"; exit 1; }
      exec php "$@";;   # through php: works without the executable bit (Windows, a fresh checkout)
    *) exec "$@";;
  esac
fi

# ----------------------------------------------------------------- pre-commit ---
DIR="${2:-.}"; DIR="${DIR%/}"
PREFIX=""; [ "$DIR" = "." ] || PREFIX="$DIR/"
RC=0

# the staged PHP files of the project (Blade templates are HTML for php -l and pint skips them; vendor/ is not ours)
php_files() {
  while IFS= read -r F; do
    case "$F" in "$PREFIX"*) ;; *) continue;; esac
    case "$F" in *.blade.php|vendor/*|*/vendor/*) continue;; *.php) printf '%s\n' "$F";; esac
  done
}
FILES="$(git diff --cached --name-only -z --diff-filter=ACMR | tr '\0' '\n' | php_files)"

if [ -n "$FILES" ]; then
  if ! command -v php >/dev/null 2>&1; then
    note "php not found in the hook PATH — PHP syntax not checked ($FIX_PHP)"
  else
    # the staged content, not the working copy: that is what gets committed
    BAD=""
    while IFS= read -r F; do
      # php names the file "Standard input code": the real name goes in front (no sed, a name may hold & or |)
      OUT="$(git show ":$F" | php -l 2>&1)" || { BAD="$BAD $F"; printf '%s\n' "$OUT" | grep -v '^No syntax errors' | while IFS= read -r L; do printf '%s: %s\n' "$F" "$L"; done >&2; }
    done <<EOF
$FILES
EOF
    if [ -n "$BAD" ]; then say "Blocked — PHP syntax error in:$BAD"; RC=1; fi
    # Pint, the project's own (vendor/bin/pint) or one on the PATH; style is checked, never changed
    PINT=""
    if [ -f "${PREFIX}vendor/bin/pint" ]; then PINT="php vendor/bin/pint"; elif command -v pint >/dev/null 2>&1; then PINT="pint"; fi
    if [ -z "$PINT" ]; then
      note "pint not found (vendor/bin/pint or on the PATH) — PHP code style not checked (fix: composer require laravel/pint --dev)"
    elif DIRTY="$(printf '%s\n' "$FILES" | while IFS= read -r F; do printf '%s\0' "$F"; done \
                  | xargs -0 git --literal-pathspecs diff --name-only --)" && [ -n "$DIRTY" ]; then
      # pint reads the working copy, the commit takes the index: with both differing, pint would check the wrong file
      say "Blocked — staged PHP files have unstaged changes, so pint cannot check what gets committed: $(printf '%s' "$DIRTY" | tr '\n' ' ')— restage them (git add) or stash the rest (git stash push --keep-index)"; RC=1
    else
      # shellcheck disable=SC2086 # PINT is a command with its argument; the file names come one per line
      if ! ( cd "$DIR" && printf '%s\n' "$FILES" | while IFS= read -r F; do printf '%s\0' "${F#"$PREFIX"}"; done | xargs -0 $PINT --test >&2 ); then
        say "Blocked — pint --test found code style issues. Fix them with: (cd $DIR && $PINT) and stage the result"; RC=1
      fi
    fi
  fi
fi

# The PHPStan baseline lists errors PHPStan ignores. It may shrink (errors fixed), but more entries than in HEAD
# hide new errors. An entry ignores "count" occurrences; a baseline without counts counts its messages.
BASELINE="${PREFIX}phpstan-baseline.neon"
baseline_size() {
  awk '/^[[:space:]]*count:[[:space:]]*[0-9]+/ { sub(/^[[:space:]]*count:[[:space:]]*/, ""); c += $0 + 0; has = 1 }
       /^[[:space:]]*-?[[:space:]]*(raw)?[mM]essage:/ { m++ }
       END { print (has ? c : m + 0) }'
}
if git cat-file -e ":$BASELINE" 2>/dev/null && git cat-file -e "HEAD:$BASELINE" 2>/dev/null; then
  NEW="$(git show ":$BASELINE" | baseline_size)"; OLD="$(git show "HEAD:$BASELINE" | baseline_size)"
  if [ "$NEW" -gt "$OLD" ]; then
    say "Blocked — $BASELINE grows from $OLD to $NEW ignored errors. Fix the new PHPStan errors instead of adding them to the baseline (a smaller baseline is fine)."
    RC=1
  fi
fi

exit "$RC"
