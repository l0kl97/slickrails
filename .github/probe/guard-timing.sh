#!/bin/bash
# Measurement only (a draft PR that is never merged): the Bash guard of release 1.9.1 against the one on main, on the
# same Windows runner in the same job, alternating, with a package check stub that answers at once.
set -u
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
W="$RUNNER_TEMP/probe"; mkdir -p "$W/repo"; cd "$W/repo" && git init -q && git commit -q --allow-empty -m init
for v in v1.9.1 main; do
  mkdir -p "$W/$v"; git -C "$GITHUB_WORKSPACE" show "$([ "$v" = main ] && echo origin/main || echo "$v"):templates/bash-guard.sh" > "$W/$v/bash-guard.sh"
  printf '#!/bin/sh\ncat >/dev/null; exit 0\n' > "$W/$v/dep-check.sh"
  mkdir -p "$W/$v-split"; cp "$W/$v/bash-guard.sh" "$W/$v-split/bash-guard.sh"
  # the split series: the stub notes when it starts and ends and takes 6 s, as a slow registry would
  printf '#!/bin/sh\nperl -MTime::HiRes=time -e %s > "%s/start"\ncat >/dev/null; sleep 6\nperl -MTime::HiRes=time -e %s > "%s/end"\nexit 0\n' \
    "'printf \"%d\\n\", time * 1000'" "$W/$v-split" "'printf \"%d\\n\", time * 1000'" "$W/$v-split" > "$W/$v-split/dep-check.sh"
done
json() { jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}'; }
printf '%s' 'git status --short' | json > "$W/c1"; printf '%s' 'npm install lodash' | json > "$W/c2"
printf 'cat > notes.txt <<%s\nline one\nline two\n%s' "'TXT'" 'TXT' | json > "$W/c3"
names=("" "git status" "npm install (stub)" "heredoc")
: > "$W/times"
for i in $(seq 1 12); do
  for c in 1 2 3; do
    for v in v1.9.1 main; do
      t0=$(ms); sh "$W/$v/bash-guard.sh" < "$W/c$c" > /dev/null 2>&1; rc=$?; t1=$(ms)
      printf '%s\t%s\t%d\t%d\n' "${names[$c]}" "$v" $((t1 - t0)) "$rc" >> "$W/times"
    done
  done
done
echo "command / version / calls / median ms / max ms / exit codes"
for c in 1 2 3; do for v in v1.9.1 main; do
  ts="$(awk -F'\t' -v n="${names[$c]}" -v v="$v" '$1 == n && $2 == v { print $3 }' "$W/times" | sort -n)"
  k=$(printf '%s\n' "$ts" | wc -l | tr -d ' '); med=$(printf '%s\n' "$ts" | sed -n "$(( (k + 1) / 2 ))p"); mx=$(printf '%s\n' "$ts" | tail -n 1)
  rcs="$(awk -F'\t' -v n="${names[$c]}" -v v="$v" '$1 == n && $2 == v { print $4 }' "$W/times" | sort | uniq -c | tr -s ' ' | tr '\n' ' ')"
  printf '%-20s %-7s %3d %6d %6d  exit:%s\n' "${names[$c]}" "$v" "$k" "$med" "$mx" "$rcs"
done; done
echo; echo "split, npm install with a 6 s package check: ms from the guard's start to the check's start / after the check's end to the guard's end / total"
for i in 1 2 3 4 5; do for v in v1.9.1 main; do
  d="$W/$v-split"; rm -f "$d/start" "$d/end"
  t0=$(ms); sh "$d/bash-guard.sh" < "$W/c2" > /dev/null 2>&1; t1=$(ms)
  printf '%-7s before %5d  after %5d  total %5d\n' "$v" $(( $(cat "$d/start") - t0 )) $(( t1 - $(cat "$d/end") )) $((t1 - t0))
done; done
echo; echo "raw:"; cat "$W/times"
