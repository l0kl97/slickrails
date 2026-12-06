#!/bin/sh
# slickrails gate — a local gate remote, the core idea of kunchenguid/no-mistakes without daemon, TUI or agent pipeline.
#
#   slickrails gate init [remote]   add a `gate` remote in front of <remote> (default: origin)
#   slickrails gate status          show where the gate forwards to
#   slickrails gate remove          remove the `gate` remote and the local gate repository
#
# After `init`, push to `gate` instead of `origin`:  git push gate <branch>
# The gate checks out the PUSHED commit into a disposable worktree, runs the project's own checks there
# (.slickrails/config.sh of that commit: CHECK_TYPECHECK, CHECK_TEST, optional AI review) and forwards the push
# to the real remote only when everything is green. A rejected push never reaches the real remote, the working
# copy (dirty or not) is irrelevant. Opt-in; `origin` and the pre-push hook keep working as before.

set -eu

KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
say()  { printf '%s\n' "slickrails gate: $*"; }
die()  { printf '%s\n' "slickrails gate: $*" >&2; exit 1; }

CMD="${1:-status}"
[ $# -gt 0 ] && shift

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"
cd "$ROOT"
COMMON="$(cd "$(git rev-parse --git-common-dir)" && pwd)"
GATE="$COMMON/slickrails-gate.git"

case "$CMD" in
  init)
    TARGET_NAME="${1:-origin}"
    [ "$TARGET_NAME" = "gate" ] && die "the gate cannot forward to itself — name the real remote, e.g. 'slickrails gate init origin'"
    # what `git push <remote>` really writes to: the push URL (remote.<name>.pushurl), not the fetch URL
    URLS="$(git remote get-url --push --all "$TARGET_NAME" 2>/dev/null)" || die "remote '$TARGET_NAME' does not exist — the gate needs a real remote to forward to"
    [ "$(printf '%s\n' "$URLS" | wc -l | tr -d ' ')" -le 1 ] || die "remote '$TARGET_NAME' has several push URLs — the gate forwards to exactly one place; keep one push URL or name another remote"
    URL="$URLS"
    # a relative local path would not resolve from inside the gate repository
    case "$URL" in
      /*|*://*|*@*:*) ;;
      *) [ -d "$URL" ] && URL="$(cd "$URL" && pwd)";;
    esac
    if [ ! -d "$GATE" ]; then
      # the gate repository must use the same object format as the repository it guards (sha1 or sha256)
      FMT="$(git rev-parse --show-object-format 2>/dev/null || echo sha1)"
      if [ "$FMT" = "sha1" ]; then git init --bare -q "$GATE"; else git init --bare -q --object-format="$FMT" "$GATE"; fi
    fi
    mkdir -p "$GATE/hooks/slickrails"
    INIT_LOCK="$GATE/slickrails-init.lock"
    mkdir "$INIT_LOCK" || die "another gate init is running (or left $INIT_LOCK behind)"
    STAGE=""
    trap '[ -z "$STAGE" ] || rm -rf "$STAGE"; rmdir "$INIT_LOCK"' EXIT
    trap 'exit 1' INT TERM HUP
    STAGE="$(mktemp -d "$GATE/hooks/init-probe.XXXXXX")" || die "could not stage the pre-receive hook"
    cp "$KIT_DIR/templates/gate/pre-receive" "$STAGE/pre-receive"
    chmod +x "$STAGE/pre-receive"
    LIVE_HOOK="$GATE/hooks/slickrails/pre-receive"
    if [ ! -f "$LIVE_HOOK" ]; then
      if [ -x "$GATE/hooks/pre-receive" ]; then
        cp -p "$GATE/hooks/pre-receive" "$STAGE/live"
      else
        printf '#!/bin/sh\necho "slickrails gate: no verified pre-receive hook; run gate init" >&2\nexit 1\n' > "$STAGE/live"
        chmod +x "$STAGE/live"
      fi
      mv -f "$STAGE/live" "$LIVE_HOOK"
    fi
    # The receiver tests the candidate only for init's probe. Ordinary pushes still use the live hook.
    cat > "$STAGE/dispatch" <<'HOOK'
#!/bin/sh
HOOKS="$(dirname "$0")"
case "${SLICKRAILS_GATE_INIT_PROBE:-}" in
  */*/*/*) exit 1;;
  refs/slickrails/init-probe.*)
    read -r OLD NEW REF && [ "$REF" = "$SLICKRAILS_GATE_INIT_PROBE" ] || exit 1
    if read -r _; then exit 1; fi
    printf '%s %s %s\n' "$OLD" "$NEW" "$REF" | "$HOOKS/${REF##*/}/pre-receive"
    exit "$?"
    ;;
esac
exec "$HOOKS/slickrails/pre-receive"
HOOK
    chmod +x "$STAGE/dispatch"
    mv -f "$STAGE/dispatch" "$GATE/hooks/pre-receive"
    git -C "$GATE" config --local core.hooksPath hooks   # relative: git resolves it in the bare gate, so it moves with the gate

    # Clear transport overrides on the project side before using its named remote.
    for KEY in pushurl receivepack vcs proxy proxyAuthMethod mirror; do
      git config --local --unset-all "remote.gate.$KEY" || [ "$?" -eq 5 ] \
        || die "could not clear remote.gate.$KEY"
      if git config --get-all "remote.gate.$KEY" >/dev/null; then
        die "remote.gate.$KEY is still set; clear it from Git configuration and run init again"
      fi
    done
    if git config --get-all remote.gate.url >/dev/null; then
      git config --local --replace-all remote.gate.url "$GATE"
    else
      git remote add gate "$GATE"
    fi
    GATE_PUSH="$(git remote get-url --push --all gate 2>/dev/null)"
    # Git Bash converts the local path on the way into Git; compare against the stored URL.
    [ "$GATE_PUSH" = "$(git config --local --get remote.gate.url)" ] || die "the push URL of the 'gate' remote is $GATE_PUSH, not the gate ($GATE) — check url.*.insteadOf and url.*.pushInsteadOf in git config"
    PROBE_REF="refs/slickrails/${STAGE##*/}"
    # An empty tree works even before the project has its first commit. Only the receiver hook is under test.
    PROBE_OBJECT="$(git hash-object -w -t tree --stdin </dev/null)" || die "could not create the pre-receive probe object"
    PROBE_OK=0
    if ! PROBE_OUT="$(LC_ALL=C SLICKRAILS_GATE_INIT_PROBE="$PROBE_REF" git -c core.hooksPath="$STAGE/empty-hooks" \
      push --no-signed --no-follow-tags gate "$PROBE_OBJECT:$PROBE_REF" 2>&1)"; then
      case "$PROBE_OUT" in
        *"pre-receive self-test rejected $PROBE_REF"*"(pre-receive hook declined)"*) PROBE_OK=1;;
      esac
    fi
    git -C "$GATE" update-ref -d "$PROBE_REF" || die "could not clean up the pre-receive probe ref $PROBE_REF"
    [ "$PROBE_OK" = 1 ] || die "pre-receive self-test failed; check the gate repository's hook and Git configuration
$PROBE_OUT"
    git -C "$GATE" config --local slickrails.target "$URL"
    git -C "$GATE" config --local slickrails.targetName "$TARGET_NAME"
    git -C "$GATE" config --local slickrails.source "$ROOT"
    mv -f "$STAGE/pre-receive" "$LIVE_HOOK"
    say "ready. Push through the gate:  git push gate <branch>"
    say "  checks run on the pushed commit in a disposable worktree; on green it is forwarded to '$TARGET_NAME' ($URL)"
    say "  tune per repo in .slickrails/config.sh: CHECK_GATE_SETUP (e.g. npm ci), GATE_LINK_DIRS (e.g. node_modules);"
    say "  deadline in seconds: git -C '$GATE' config slickrails.timeout 900"
    ;;
  status)
    if [ -d "$GATE" ] && git remote get-url gate >/dev/null 2>&1; then
      say "active — gate repository: $GATE"
      say "  forwards to: $(git -C "$GATE" config slickrails.target) (remote '$(git -C "$GATE" config slickrails.targetName)')"
      say "  deadline: $(git -C "$GATE" config slickrails.timeout 2>/dev/null || echo 900) s"
    else
      say "not set up. Run: slickrails gate init"
    fi
    ;;
  remove)
    git remote remove gate 2>/dev/null || true
    rm -rf "$GATE"
    say "removed the 'gate' remote and the local gate repository"
    ;;
  *)
    die "unknown command '$CMD' (init | status | remove)"
    ;;
esac
