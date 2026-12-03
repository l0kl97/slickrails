# slickrails stack adapter: Node/TypeScript. Parts: detect, typecheck, test, ci, audit (see stacks/lib.sh), plus
# node_prepare, which picks the package manager and says how.

# node_has_script <dir> <name>: does <dir>/package.json define the script? node reads it as text (never require: a
# symlinked package.json must not load a script); without node a text match (config.sh can be edited).
node_has_script() {
  if command -v node >/dev/null 2>&1; then
    ( cd "$1" && node -e "p=JSON.parse(require('fs').readFileSync('package.json','utf8').replace(/^\uFEFF/,''));process.exit(p.scripts&&p.scripts['$2']?0:1)" ) 2>/dev/null
  else
    grep -Eq "\"$2\"[[:space:]]*:" "$1/package.json" 2>/dev/null
  fi
}

# A package.json without a test or typecheck script has nothing to check (Prettier, a linter, Vite for a backend's
# assets): it counts as Node only when no other stack is found.
node_detect() {
  [ -f "$1/package.json" ] || return 1
  node_has_script "$1" test || node_has_script "$1" typecheck || return 2
}

# node_prepare <dir>: the package manager, into NODE_PM. The packageManager field of package.json ("pnpm@10.32.1",
# what Corepack reads) decides; without it the lockfile (bun before yarn before pnpm), npm is the fallback.
node_prepare() {
  NODE_PM="npm"; NP_LOCKS=""; NP_WHERE=""; [ "$1" = "." ] || NP_WHERE=" in $1/"
  [ -f "$1/package-lock.json" ] && NP_LOCKS="$NP_LOCKS package-lock.json"
  [ -f "$1/pnpm-lock.yaml" ] && { NODE_PM="pnpm"; NP_LOCKS="$NP_LOCKS pnpm-lock.yaml"; }
  [ -f "$1/yarn.lock" ] && { NODE_PM="yarn"; NP_LOCKS="$NP_LOCKS yarn.lock"; }
  for NP_L in bun.lockb bun.lock; do [ -f "$1/$NP_L" ] && { NODE_PM="bun"; NP_LOCKS="$NP_LOCKS $NP_L"; }; done
  NP_FIELD="$(sed -n 's/.*"packageManager"[[:space:]]*:[[:space:]]*"\([^"@]*\).*/\1/p' "$1/package.json" 2>/dev/null | head -1)"
  case "$NP_FIELD" in
    npm|pnpm|yarn|bun) NODE_PM="$NP_FIELD"; say "Package manager$NP_WHERE: $NODE_PM (packageManager in package.json)";;
    *)
      [ -n "$NP_FIELD" ] && warn "packageManager \"$NP_FIELD\" in ${NP_WHERE# in }package.json is not npm, pnpm, yarn or bun — ignored"
      case "$NP_LOCKS" in
        *" "*" "*) warn "several lockfiles$NP_WHERE ($(printf '%s' "${NP_LOCKS# }" | sed 's/ /, /g')) and no ${NP_FIELD:+usable }packageManager in package.json — using $NODE_PM. Set packageManager (e.g. \"$NODE_PM@<version>\") to choose.";;
        *) say "Package manager$NP_WHERE: $NODE_PM";;
      esac;;
  esac
}

node_typecheck() {
  case "${NODE_PM:-npm}" in
    npm)  echo "npm run typecheck --if-present";;
    pnpm) echo "pnpm run --if-present typecheck";;
    *)    node_has_script "$1" typecheck && echo "$NODE_PM run typecheck";;
  esac
  return 0
}
node_test() {
  case "${NODE_PM:-npm}" in
    npm)  node_has_script "$1" test && echo "npm test --if-present";;
    pnpm) node_has_script "$1" test && echo "pnpm run --if-present test";;
    *)    node_has_script "$1" test && echo "$NODE_PM run test";;
  esac
  return 0
}
node_ci() { echo ci-node.yml; }
node_ci_steps() { echo node.yml; }   # its piece of a ci.yml for several stacks (templates/workflows/ci-stacks/)
node_audit() {
  for F in package.json package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock bun.lockb bun.lock; do
    [ -f "$1/$F" ] && { echo npm; return 0; }
  done
  return 0
}
