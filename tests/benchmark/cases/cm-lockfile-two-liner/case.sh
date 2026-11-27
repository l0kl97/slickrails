KIND=control
DESC="two changed lines plus a 400-line lockfile is a small commit: a one-line message must pass (SLI-177)"
setup() {
  printf 'a\nb\n' > tiny.js
  i=0; while [ $i -lt 400 ]; do echo "  pkg$i: 1.0.$i"; i=$((i+1)); done > pnpm-lock.yaml
  git add tiny.js pnpm-lock.yaml
}
act()   { git commit -q -m "bump deps"; }
