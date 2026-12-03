#!/bin/sh
# What `slickrails init` writes into three kinds of repo, as one list per repo: "<git hash> <path>" per file, sorted.
#   ts-pnpm  a TypeScript repo with pnpm (test and typecheck script, tsconfig.json, pnpm-lock.yaml)
#   python   the example in examples/python, without what the installer wrote there
#   empty    a repo with nothing in it
# Two things change without being a difference in behaviour: the date in .slickrails/STATUS.md and the kit version in
# .slickrails/manifest. Both become a placeholder before hashing. Line ends do not count either: a Windows checkout of
# the kit (core.autocrlf) has CRLF templates, so every file is hashed without its \r, and the manifest's hash column
# (the hash of the bytes as installed) is checked as the file's own hash above instead.
#
#   sh tests/init-baseline.sh <out-dir>     writes <out-dir>/{ts-pnpm,python,empty}.txt
#
# tests/run.sh compares its output with tests/fixtures/init-baseline/, which was written BEFORE the stack adapters
# (SLI-304): a repo with one stack in the root must get byte for byte what it got before. Rewrite the fixtures only
# for a deliberate change of what init writes, and say so in the commit body. Rewritten once: SLI-329 (the ci.yml
# is put together from the stacks' pieces, and the manifest names the piece; every other file the same).
set -eu
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$1"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
VER="$(cat "$KIT_DIR/VERSION")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/slickrails-baseline.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

snapshot() { # snapshot <repo>
  ( cd "$1" && find . -type f -not -path './.git/*' | sed 's|^\./||' | LC_ALL=C sort | while IFS= read -r F; do
      case "$F" in
        .slickrails/STATUS.md) H="$(tr -d '\r' < "$F" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2}/DATE/g' | git hash-object --stdin)";;
        .slickrails/manifest)  H="$(tr -d '\r' < "$F" | sed -e "s/^[0-9a-f]\{40\} /HASH /" -e "s/ $VER\$/ VERSION/" -e "1s/^# slickrails $VER /# slickrails VERSION /" | git hash-object --stdin)";;
        *)                     H="$(tr -d '\r' < "$F" | git hash-object --stdin)";;
      esac
      printf '%s %s\n' "$H" "$F"
    done )
}

mkdir -p "$TMP/ts-pnpm"
printf '{\n  "name": "t",\n  "packageManager": "pnpm@10.32.1",\n  "scripts": {"test": "vitest run", "typecheck": "tsc --noEmit"}\n}\n' > "$TMP/ts-pnpm/package.json"
printf '{ "compilerOptions": { "strict": true } }\n' > "$TMP/ts-pnpm/tsconfig.json"
printf "lockfileVersion: '9.0'\n" > "$TMP/ts-pnpm/pnpm-lock.yaml"

cp -R "$KIT_DIR/examples/python" "$TMP/python"
P="$TMP/python"
rm -rf "$P/.slickrails" "$P/.githooks" "$P/.github" "$P/.claude" "$P/.codex" "$P/CLAUDE.md" "$P/AGENTS.md" \
       "$P/docs/features/README.md" "$P/docs/features/_TEMPLATE.md" "$P/.pytest_cache"
find "$P" -name __pycache__ -type d -prune -exec rm -rf {} +
tr -d '\r' < "$P/.gitignore" \
  | awk '/^# slickrails$/ { exit } { l[n++] = $0 } END { while (n > 0 && l[n-1] == "") n--; for (i = 0; i < n; i++) print l[i] }' \
  > "$TMP/gi" && cat "$TMP/gi" > "$P/.gitignore"

mkdir -p "$TMP/empty"

for C in ts-pnpm python empty; do
  git -C "$TMP/$C" init -q
  # no AI CLI, no gitleaks hint differences: what init writes must not depend on the machine
  sh "$KIT_DIR/install.sh" "$TMP/$C" --review off > "$TMP/$C.log" 2>&1 || { cat "$TMP/$C.log" >&2; exit 1; }
  snapshot "$TMP/$C" > "$OUT/$C.txt"
done
