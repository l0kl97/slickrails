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
# generic is the fallback with no parts. Only the adapters a repo uses end up in its config.sh and its CI; the git
# hooks run config.sh and know nothing of adapters, so an unused adapter costs a hook nothing.

# Detection order. It also decides, as it did before the adapters, which stack's CI template a root with several
# stacks gets: the last one in this list.
STACK_ORDER="python swift go rust ruby jvm node"
for STACK_FILE in $STACK_ORDER generic; do . "$STACKS_DIR/$STACK_FILE.sh"; done

# A folder in a "<name>:<dir>" word has its spaces as %20 (and % as %25), so the list splits on spaces.
stacks_dir() { printf '%s' "$1" | sed 's/%20/ /g; s/%25/%/g'; }

# stacks_detect: sets STACKS to the stacks in use, as "<name>:<dir>" words (dir . = root), root ones first.
# Looks in the root and in the folders one level down (not hidden ones, node_modules, vendor, or a leading -, which
# cd would read as an option). A stack in the root is not looked for again in a folder; one found in several folders
# is taken from the first and the others are named in STACKS_ALSO. A folder whose name has a quote, $, a backtick, a
# backslash or a tab cannot be written into config.sh safely: its stack is named in STACKS_ODD, not added.
# STACKS_WEAK names the stacks whose files are in the root but that were not counted (nothing to check, another
# stack found).
stacks_detect() {
  STACKS=""; STACKS_WEAK=""; STACKS_ALSO=""; STACKS_ODD=""
  for SD_S in $STACK_ORDER; do
    SD_RC=0; "${SD_S}_detect" . || SD_RC=$?
    case "$SD_RC" in 0) STACKS="$STACKS $SD_S:.";; 2) STACKS_WEAK="$STACKS_WEAK $SD_S";; esac
  done
  for SD_D in */; do
    SD_D="${SD_D%/}"
    [ -d "$SD_D" ] && [ ! -L "$SD_D" ] || continue
    case "$SD_D" in node_modules|vendor|-*) continue;; esac
    SD_E="$(printf '%s' "$SD_D" | sed 's/%/%25/g; s/ /%20/g')"
    for SD_S in $STACK_ORDER; do
      "${SD_S}_detect" "$SD_D" || continue
      case "$SD_D" in *[\'\"\$\`\\"$(printf '\t')"]*) STACKS_ODD="$STACKS_ODD $SD_S:$(printf '%s' "$SD_D" | tr -c '[:alnum:]._ -' '?' | sed 's/ /%20/g')"; continue;; esac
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
      case "$SD_PICK $STACKS_WEAK " in "node "*" python "*) SD_PICK=python;; esac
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
  STACKS_ODD="${STACKS_ODD# }"; STACKS="${STACKS# }"; STACKS_WEAK="$(printf '%s' "$STACKS_WEAK" | sed 's/^ *//; s/ *$//')"; STACKS_ALSO="${STACKS_ALSO# }"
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

# stacks_commands <stacks>: sets STACKS_TYPECHECK and STACKS_TEST, each stack's command joined with &&; one in a
# folder runs there: (cd web && pnpm run --if-present test). node_prepare must have run for a node stack.
stacks_commands() {
  STACKS_TYPECHECK=""; STACKS_TEST=""
  for SC_E in $1; do
    SC_S="${SC_E%%:*}"; SC_D="$(stacks_dir "${SC_E#*:}")"
    SC_T="$("${SC_S}_typecheck" "$SC_D")"; SC_X="$("${SC_S}_test" "$SC_D")"
    if [ "$SC_D" != "." ]; then
      # a name with a space or another sign the shell reads is quoted (quotes and $ never get here, see stacks_detect)
      SC_Q="$SC_D"; case "$SC_D" in *[!A-Za-z0-9._/-]*) SC_Q="'$SC_D'";; esac
      [ -n "$SC_T" ] && SC_T="(cd $SC_Q && $SC_T)"
      [ -n "$SC_X" ] && SC_X="(cd $SC_Q && $SC_X)"
    fi
    [ -n "$SC_T" ] && STACKS_TYPECHECK="${STACKS_TYPECHECK:+$STACKS_TYPECHECK && }$SC_T"
    [ -n "$SC_X" ] && STACKS_TEST="${STACKS_TEST:+$STACKS_TEST && }$SC_X"
  done
  return 0
}

# stacks_recorded: prints the stack names an earlier init set up checks for, or "?" when that cannot be told.
# SLICKRAILS_STACKS in config.sh says it (written for several stacks, a folder, or when init added a stack); a
# config.sh without it is from a one-stack install: the CI template in the manifest names the stack, no CI template
# means none (generic). Without a manifest (an older install) nobody knows.
stacks_recorded() {
  SR_V="$(sed -n 's/^[[:space:]]*SLICKRAILS_STACKS="\([^"]*\)".*/\1/p' .slickrails/config.sh 2>/dev/null | tail -n 1)"
  if [ -n "$SR_V" ]; then stacks_names "$SR_V"; return 0; fi
  [ -f .slickrails/manifest ] || { echo "?"; return 0; }
  sed -n 's|^[0-9a-f]* \.github/workflows/ci\.yml templates/workflows/ci-\([a-z]*\)\.yml.*|\1|p' .slickrails/manifest | head -n 1
}
