# slickrails stack adapters: which stacks a repo uses, and the checks they bring. Sourced by install.sh and
# scripts/status.sh with STACKS_DIR set; runs in the repo root. The caller defines say and warn.
#
# Every stack is one file stacks/<name>.sh with the same parts, each taking the stack's folder (. = repo root):
#   <name>_detect <dir>     0 = the stack is there and has something to check, 2 = its files are there but nothing to
#                           check (a package.json for Prettier, Python without tests/): counted only when no other
#                           stack is found, 1 = not there
#   <name>_typecheck <dir>  prints the typecheck/build command (run inside <dir>), or nothing
#   <name>_test <dir>       prints the test command (run inside <dir>), or nothing
#   <name>_ci               prints the CI template in templates/workflows/, or nothing
#   <name>_audit <dir>      prints the Dependabot ecosystem of <dir> (npm, pip), or nothing
# and optionally:
#   <name>_staged <dir>     prints the pre-commit check of staged files (CHECK_LINT_STAGED, run in the repo root; <dir>
#                           comes quoted for the shell)
#   <name>_note <dir>       prints a line for config.sh and init's output (a check that cannot be set up, and why)
#   <name>_ci_folder        prints the CI template when it also sets up the stack in a folder (it finds the folder
#                           itself); used when that stack is the repo's only one and lives in a folder
#   <name>_ci_steps         prints its piece of a ci.yml for several stacks, a file in templates/workflows/ci-stacks/
#                           (setup, cache, install, lint in its folder; see stacks_ci). Every adapter but generic has one
# generic is the fallback with no parts. Only the adapters a repo uses end up in its config.sh and its CI; the git
# hooks run config.sh and know nothing of adapters, so an unused adapter costs a hook nothing.

# Detection order. It also decides, as it did before the adapters, which stack's CI template a root with several
# stacks gets: the last one in this list.
STACK_ORDER="python swift go rust ruby jvm php node"
for STACK_FILE in $STACK_ORDER generic; do . "$STACKS_DIR/$STACK_FILE.sh"; done

# A folder in a "<name>:<dir>" word has its spaces as %20 (and % as %25), so the list splits on spaces.
stacks_dir() { printf '%s' "$1" | sed 's/%20/ /g; s/%25/%/g'; }

# stacks_detect: sets STACKS to the stacks in use, as "<name>:<dir>" words (dir . = root), root ones first.
# Looks in the root and in the folders one level down (not hidden ones, node_modules, vendor, android, ios, or a leading -, which
# cd would read as an option). A stack in the root is not looked for again in a folder; one found in several folders
# is taken from the first and the others are named in STACKS_ALSO. A folder whose name has a quote, $, a backtick, a
# backslash, & or | (read by sed when init rewrites config.sh), a tab or a newline cannot be written into config.sh safely: its stack is named in STACKS_ODD, not added.
# STACKS_WEAK names the stacks whose files are in the root but that were not counted (nothing to check, another
# stack found).
stacks_detect() {
  STACKS=""; STACKS_WEAK=""; STACKS_ALSO=""; STACKS_ODD=""; STACKS_MOBILE=""
  SD_BAD="$(printf '\t\nx')"; SD_BAD="${SD_BAD%x}"   # a tab and a newline (x keeps the newline from $(...))
  for SD_S in $STACK_ORDER; do
    SD_RC=0; "${SD_S}_detect" . || SD_RC=$?
    case "$SD_RC" in 0) STACKS="$STACKS $SD_S:.";; 2) STACKS_WEAK="$STACKS_WEAK $SD_S";; esac
  done
  for SD_D in */; do
    SD_D="${SD_D%/}"
    [ -d "$SD_D" ] && [ ! -L "$SD_D" ] || continue
    # android/ and ios/ are a mobile app's native shells (React Native, Capacitor, Flutter), built by its own tooling:
    # not stacks of their own (a gradle test there fails without the app's setup); named in STACKS_MOBILE when an
    # adapter would have taken them
    case "$SD_D" in android|ios)
      for SD_S in $STACK_ORDER; do
        SD_RC=0; "${SD_S}_detect" "$SD_D" || SD_RC=$?
        [ "$SD_RC" = 1 ] || { STACKS_MOBILE="$STACKS_MOBILE $SD_D"; break; }
      done
      continue;;
    esac
    case "$SD_D" in node_modules|vendor|-*) continue;; esac
    SD_E="$(printf '%s' "$SD_D" | sed 's/%/%25/g; s/ /%20/g')"
    for SD_S in $STACK_ORDER; do
      "${SD_S}_detect" "$SD_D" || continue
      case "$SD_D" in *[\'\"\$\`\\\&\|"$SD_BAD"]*) STACKS_ODD="$STACKS_ODD $SD_S:$(printf '%s' "$SD_D" | tr -c '[:alnum:]._ -' '?' | sed 's/ /%20/g')"; continue;; esac
      case "$STACKS " in
        *" $SD_S:"*) case "$STACKS " in *" $SD_S:. "*) ;; *) STACKS_ALSO="$STACKS_ALSO $SD_S:$SD_E";; esac;;
        *) STACKS="$STACKS $SD_S:$SD_E";;
      esac
    done
  done
  case "$STACKS " in *":. "*) ;; *)
    if [ -n "$STACKS_WEAK" ]; then
      # a root with only files that have nothing to check is still that stack (the last in the order), as before the
      # adapters, also next to stacks in folders: a new Python project without tests/ yet keeps its CI. A package.json
      # loses to Python, which it serves (Prettier); next to any other stack it is that stack's helper (Vite for a
      # backend's assets) and not counted. The same stack in a folder has the checks: the folder's is kept.
      SD_PICK="${STACKS_WEAK##* }"
      case "$SD_PICK $STACKS_WEAK " in "node "*" python "*) SD_PICK=python;; "node "*" php "*) SD_PICK=php;; esac
      SD_KEEP=1
      [ "$SD_PICK" = node ] && [ -n "$STACKS" ] && SD_KEEP=0
      case "$STACKS " in *" $SD_PICK:"*) SD_KEEP=0;; esac
      if [ "$SD_KEEP" = 1 ]; then
        STACKS=" $SD_PICK:.$STACKS"
        STACKS_WEAK="$(printf '%s' "$STACKS_WEAK " | sed "s/ $SD_PICK / /")"
      fi
    fi;;
  esac
  [ -n "$STACKS" ] || STACKS=" generic:."
  STACKS_MOBILE="${STACKS_MOBILE# }"; STACKS_ODD="${STACKS_ODD# }"; STACKS="${STACKS# }"; STACKS_WEAK="$(printf '%s' "$STACKS_WEAK" | sed 's/^ *//; s/ *$//')"; STACKS_ALSO="${STACKS_ALSO# }"
}

# stacks_label <stacks>: "node", or "python, node in web/" for several or a folder
stacks_label() {
  SL_OUT=""
  for SL_E in $1; do
    SL_S="${SL_E%%:*}"; SL_D="$(stacks_dir "${SL_E#*:}")"
    [ "$SL_D" = "." ] || SL_S="$SL_S in $SL_D/"
    SL_OUT="${SL_OUT:+$SL_OUT, }$SL_S"
  done
  printf '%s' "$SL_OUT"
}

# stacks_names <stacks>: the stack names alone, space-separated
stacks_names() { for SN_E in $1; do printf '%s ' "${SN_E%%:*}"; done | sed 's/ $//'; }

# stacks_commands <stacks>: sets STACKS_TYPECHECK, STACKS_TEST and STACKS_STAGED, each stack's command joined with &&;
# one in a folder runs there: (cd web && pnpm run --if-present test). The staged check runs in the repo root and gets
# the folder. node_prepare must have run for a node stack.
stacks_commands() {
  STACKS_TYPECHECK=""; STACKS_TEST=""; STACKS_STAGED=""
  for SC_E in $1; do
    SC_S="${SC_E%%:*}"; SC_D="$(stacks_dir "${SC_E#*:}")"
    SC_T="$("${SC_S}_typecheck" "$SC_D")"; SC_X="$("${SC_S}_test" "$SC_D")"
    # a name with a space or another sign the shell reads is quoted (quotes and $ never get here, see stacks_detect)
    SC_Q="$SC_D"; case "$SC_D" in *[!A-Za-z0-9._/-]*) SC_Q="'$SC_D'";; esac
    if [ "$SC_D" != "." ]; then
      [ -n "$SC_T" ] && SC_T="(cd $SC_Q && $SC_T)"
      [ -n "$SC_X" ] && SC_X="(cd $SC_Q && $SC_X)"
    fi
    SC_G=""; command -v "${SC_S}_staged" >/dev/null 2>&1 && SC_G="$("${SC_S}_staged" "$SC_Q")"
    [ -n "$SC_T" ] && STACKS_TYPECHECK="${STACKS_TYPECHECK:+$STACKS_TYPECHECK && }$SC_T"
    [ -n "$SC_X" ] && STACKS_TEST="${STACKS_TEST:+$STACKS_TEST && }$SC_X"
    [ -n "$SC_G" ] && STACKS_STAGED="${STACKS_STAGED:+$STACKS_STAGED && }$SC_G"
  done
  return 0
}

# stacks_notes <stacks>: each stack's note (a check that cannot be set up), one per line, with its folder
stacks_notes() {
  for SN_E in $1; do
    SN_S="${SN_E%%:*}"; SN_D="$(stacks_dir "${SN_E#*:}")"
    command -v "${SN_S}_note" >/dev/null 2>&1 || continue
    SN_N="$("${SN_S}_note" "$SN_D")"; [ -n "$SN_N" ] || continue
    [ "$SN_D" = "." ] || SN_N="(in $SN_D/) $SN_N"
    printf '%s\n' "$SN_N"
  done
  return 0
}

# stacks_note_config <stacks>: the notes as comments at the end of config.sh, and said by init
stacks_note_config() {
  stacks_notes "$1" | while IFS= read -r SN_L; do
    [ -z "$(tail -c 1 .slickrails/config.sh)" ] || echo >> .slickrails/config.sh
    printf '# %s\n' "$SN_L" >> .slickrails/config.sh
    warn "$SN_L"
  done
}

# stacks_ci <stacks> <file>: the ci.yml for a repo with several stacks, into <file>: the head, each stack's CI piece
# (<name>_ci_steps names its file in templates/workflows/ci-stacks/) set up in its folder, in the order of <stacks>,
# then the checks from config.sh once. A stack without a piece: nothing is written, STACKS_CI_MISSING names it. A
# folder with ':' or '#' in its name (YAML would read a mapping or a comment in a path): nothing is written either,
# STACKS_CI_ODD names it.
stacks_ci() {
  SCI_DIR="$STACKS_DIR/../templates/workflows/ci-stacks"; STACKS_CI_MISSING=""; STACKS_CI_ODD=""; SCI_RUNS="ubuntu-latest"
  for SCI_E in $1; do
    case "${SCI_E#*:}" in *[:#]*) STACKS_CI_ODD="${STACKS_CI_ODD:+$STACKS_CI_ODD, }$(stacks_dir "${SCI_E#*:}")/"; continue;; esac
    SCI_P=""; command -v "${SCI_E%%:*}_ci_steps" >/dev/null 2>&1 && SCI_P="$("${SCI_E%%:*}_ci_steps")"
    if [ -z "$SCI_P" ] || [ ! -f "$SCI_DIR/$SCI_P" ]; then
      STACKS_CI_MISSING="${STACKS_CI_MISSING:+$STACKS_CI_MISSING, }$(stacks_label "$SCI_E")"; continue
    fi
    SCI_R="$(sed -n 's/^## runs-on: *//p' "$SCI_DIR/$SCI_P" | head -n 1)"; [ -z "$SCI_R" ] || SCI_RUNS="$SCI_R"
  done
  [ -z "$STACKS_CI_MISSING$STACKS_CI_ODD" ] || return 1
  {
    stacks_piece "$SCI_DIR/head.yml" __STACKS__ "$(stacks_label "$1")" __RUNS_ON__ "$SCI_RUNS"
    for SCI_E in $1; do
      SCI_D="$(stacks_dir "${SCI_E#*:}")"; SCI_W="$SCI_D"; SCI_P=""
      case "$SCI_D" in *[!A-Za-z0-9._/-]*) SCI_W="'$SCI_D'";; esac   # no quote gets here (stacks_detect)
      [ "$SCI_D" = "." ] || SCI_P="$SCI_D/"
      # the other stacks in the same folder, for a piece's "## unless <stack> here" part
      SCI_H=" "; for SCI_O in $1; do [ "${SCI_O#*:}" = "${SCI_E#*:}" ] && SCI_H="$SCI_H${SCI_O%%:*} "; done
      SCI_HERE="$SCI_H" stacks_piece "$SCI_DIR/$("${SCI_E%%:*}_ci_steps")" __STACK__ "$(stacks_label "$SCI_E")" __WD__ "$SCI_W" __DIR__/ "$SCI_P"
    done
    stacks_piece "$SCI_DIR/checks.yml"
  } > "$2"
}
# stacks_piece <file> [<placeholder> <value>]...: the piece without its notes (## at the left edge), each placeholder
# replaced by its value as plain text; the lines between "## unless <stack> here" and "## end unless" are left out
# when <stack> is in SCI_HERE (the stacks in the piece's folder, space-separated)
stacks_piece() {
  SP_F="$1"; shift
  awk 'function rep(s, a, b,   i, o) { o = ""; while (a != "" && (i = index(s, a)) > 0) { o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)) } return o s }
    BEGIN { for (i = 1; i < ARGC; i += 2) { k[++n] = ARGV[i]; v[n] = ARGV[i + 1] }; ARGC = 1 }
    /^## unless [a-z]+ here/ { split($0, u, " "); if (index(ENVIRON["SCI_HERE"], " " u[3] " ")) skip = 1; next }
    /^## end unless/ { skip = 0; next }
    /^##/ || skip { next }
    { for (j = 1; j <= n; j++) $0 = rep($0, k[j], v[j]); print }' "$@" < "$SP_F"
}

# The first kit version with stack adapters. An install by an older kit looked only at the root and picked one stack:
# what its config.sh covers cannot be told from its manifest. (The release must be at least this version.)
ADAPTERS_SINCE="1.7.0"
# stacks_version_lt <a> <b>: is version a (major.minor.patch) lower than b?
stacks_version_lt() {
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 } exit 1 }'
}

# stacks_recorded: prints the stacks an earlier init set up checks for ("<name>:<dir>" words), or "?" when that cannot
# be told. SLICKRAILS_STACKS in config.sh says it (written for several stacks, a folder, or when init added a stack); a
# config.sh without it is from a one-stack install: the CI template in the manifest names the stack, no CI template
# means none (generic). Without a manifest, with a manifest whose kit version is unreadable or older than
# ADAPTERS_SINCE, nobody knows: "?", never "new".
stacks_recorded() {
  SR_V="$(sed -n 's/^[[:space:]]*SLICKRAILS_STACKS="\([^"]*\)".*/\1/p' .slickrails/config.sh 2>/dev/null | tail -n 1)"
  if [ -n "$SR_V" ]; then printf '%s\n' "$SR_V"; return 0; fi
  [ -f .slickrails/manifest ] || { echo "?"; return 0; }
  SR_KV="$(sed -n '1s/^# slickrails \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\) .*/\1/p' .slickrails/manifest)"
  if [ -z "$SR_KV" ] || stacks_version_lt "$SR_KV" "$ADAPTERS_SINCE"; then echo "?"; return 0; fi
  SR_CI="$(sed -n 's|^[0-9a-f]* \.github/workflows/ci\.yml templates/workflows/ci-\([a-z]*\)\.yml.*|\1:.|p' .slickrails/manifest | head -n 1)"
  # no CI line but a ci.yml: the team's own workflow, which says nothing about the stack
  [ -z "$SR_CI" ] && [ -f .github/workflows/ci.yml ] && { echo "?"; return 0; }
  printf '%s\n' "$SR_CI"
}

# stacks_new <found> <recorded>: the found stacks whose name is not recorded (generic is never new)
stacks_new() {
  SN_HAD=" $(stacks_names "$2") "; SN_OUT=""
  for SN_E in $1; do
    case "$SN_HAD" in *" ${SN_E%%:*} "*) continue;; esac
    [ "${SN_E%%:*}" = generic ] || SN_OUT="${SN_OUT:+$SN_OUT }$SN_E"
  done
  printf '%s' "$SN_OUT"
}

# stacks_record <stacks>: SLICKRAILS_STACKS in config.sh, replaced or added at the end
stacks_record() {
  SR_V="$(printf '%s' "$1" | tr -s ' ' | sed 's/^ //; s/ $//')"
  if grep -q '^[[:space:]]*SLICKRAILS_STACKS=' .slickrails/config.sh; then
    # (no & or | in SR_V: stacks_detect does not take such folders)
    sed "s|^[[:space:]]*SLICKRAILS_STACKS=.*|SLICKRAILS_STACKS=\"$SR_V\"|" .slickrails/config.sh > .slickrails/config.sh.slickrails-tmp \
      && cat .slickrails/config.sh.slickrails-tmp > .slickrails/config.sh; rm -f .slickrails/config.sh.slickrails-tmp
  else
    # a config.sh the team edited may end without a newline: the record must not run onto its last line
    [ -z "$(tail -c 1 .slickrails/config.sh)" ] || echo >> .slickrails/config.sh
    printf '%s\n%s\n' "# The stacks init set up checks for (<stack>:<folder>); slickrails init adds one that appears later." \
      "SLICKRAILS_STACKS=\"$SR_V\"" >> .slickrails/config.sh
  fi
}

# stacks_appendable <KEY>: is KEY one line in the form init writes (KEY="..."), once? Anything else is the team's own.
stacks_appendable() { [ "$(grep -c "^$1=\"[^\"]*\"[[:space:]]*\$" .slickrails/config.sh)" = "1" ]; }

# stacks_append <KEY> <command>: adds the command to KEY="..." in config.sh with &&, keeping what is there (only after
# stacks_appendable said yes).
stacks_append() {
  [ -n "$2" ] || return 0
  awk -v k="$1" -v add="$2" '
    $0 ~ ("^" k "=\"[^\"]*\"[[:space:]]*$") { v = $0; sub(/^[^=]*="/, "", v); sub(/"[[:space:]]*$/, "", v)
                                              print k "=\"" (v == "" ? add : v " && " add) "\""; next }
    { print }' .slickrails/config.sh > .slickrails/config.sh.slickrails-tmp \
    && cat .slickrails/config.sh.slickrails-tmp > .slickrails/config.sh   # write through: keeps a symlink and the mode
  rm -f .slickrails/config.sh.slickrails-tmp
}

# stacks_add <new> <recorded>: stacks that came after the last init, one by one. A stack's commands go behind the
# existing ones and the stack is recorded; every other value in config.sh stays as the team left it. When a line it
# needs is in the team's own form, nothing of that stack is added (half of it would be added again next time) and it
# is not recorded, so status keeps naming it; init prints its commands to add by hand.
stacks_add() {
  SA_REC="$2"; SA_CHANGED=0
  for SA_E in $1; do
    stacks_commands "$SA_E"; SA_L="$(stacks_label "$SA_E")"; SA_BAD=""
    [ -z "$STACKS_TYPECHECK" ] || stacks_appendable CHECK_TYPECHECK || SA_BAD="CHECK_TYPECHECK"
    [ -z "$STACKS_TEST" ] || stacks_appendable CHECK_TEST || SA_BAD="${SA_BAD:+$SA_BAD and }CHECK_TEST"
    [ -z "$STACKS_STAGED" ] || stacks_appendable CHECK_LINT_STAGED || SA_BAD="${SA_BAD:+$SA_BAD and }CHECK_LINT_STAGED"
    if [ -n "$SA_BAD" ]; then
      warn "new stack $SA_L: $SA_BAD in .slickrails/config.sh is not one line KEY=\"...\", so nothing was added — add by hand:${STACKS_TYPECHECK:+ typecheck: $STACKS_TYPECHECK;}${STACKS_TEST:+ tests: $STACKS_TEST}${STACKS_STAGED:+; staged: $STACKS_STAGED}"
      continue
    fi
    stacks_append CHECK_TYPECHECK "$STACKS_TYPECHECK"; stacks_append CHECK_TEST "$STACKS_TEST"
    stacks_append CHECK_LINT_STAGED "$STACKS_STAGED"; stacks_note_config "$SA_E"
    SA_REC="$SA_REC $SA_E"; SA_CHANGED=1
    if [ -n "$STACKS_TYPECHECK$STACKS_TEST" ]; then
      say "  ~ .slickrails/config.sh: new stack $SA_L — its checks were added behind yours; your other values are unchanged"
    else
      say "  ~ .slickrails/config.sh: new stack $SA_L recorded (it brings no check command of its own)"
    fi
  done
  [ "$SA_CHANGED" = 1 ] && stacks_record "$SA_REC"
  return 0
}
