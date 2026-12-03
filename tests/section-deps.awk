# section-deps.awk: hidden dependencies between the sections of tests/run.sh (SLI-336).
# Usage: awk -f tests/section-deps.awk tests/run.sh   -> one line per finding, exit 1 if there is one.
#
# A part of the split suite (SLICKRAILS_TESTS_SHARD=k/n) runs the head before the first section header plus some
# blocks; a block is a section and the ones after it marked "(needs the section above)". A block may therefore only
# use what the head or the block itself sets: a variable it reads ($X, ${X...}) or a function it calls that only
# another block sets or defines works only while both happen to land in the same part (K17, NODE_CI, ms_yaml: red
# after a merge moved the split). A variable a head function sets (kit17 sets K17) counts once the block calls it.
# Names nothing in the file sets (HOME, TMPDIR) come from outside and do not count.
#
# Read the way sh reads it, coarsely: nothing in '...', in a quoted here-document or after a # that starts a word;
# "...", $(...) and unquoted here-documents expand. Assignments: X=..., export X=..., for X, read X, ${X:=...};
# X=... in front of a command sets it for that command only. Calls: the first word of a command.

function word_end(s, i,   c) { while (i <= length(s)) { c = substr(s, i, 1); if (c !~ /[A-Za-z0-9_]/) break; i++ } return i }
function add_def(n) { if (n in skipname) return; if (cur_fn != "") fdef[cur_fn, n] = 1; else def[blk, n] = 1; anydef[n] = 1 }
function add_use(n) { if (n ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && blk != "" && cur_fn == "") use[blk, n] = 1; usedname[n] = 1 }
function add_call(n) { if (cur_fn != "") fcall[cur_fn, n] = 1; else call[blk, n] = 1 }
# assignments in front of a command are pending until the command ends; $(...) keeps the ones outside it apart
function commit_pending(   i) { for (i = pbase[sp] + 1; i <= npend; i++) add_def(pend[i]); npend = pbase[sp] }
function cmd_start() { commit_pending(); cmdpos = 1; rd = 0; forv = 0; expo = 0; inasg = 0 }
# $... at s[i] (s[i] == "$"): records a use, returns the index after what it consumed
function dollar(s, i,   c, j, n) {
  c = substr(s, i + 1, 1)
  if (c == "{") { j = i + 2; if (substr(s, j, 1) == "#") j++
                  n = substr(s, j, word_end(s, j) - j)
                  if (n != "") { if (substr(s, j + length(n), 2) ~ /^:?=/) add_def(n); else add_use(n) }
                  return j + length(n) }
  if (c == "(") { push(substr(s, i + 2, 1) == "(" ? "A" : "P"); return i + 2 }
  if (c ~ /[A-Za-z_]/) { n = substr(s, i + 1, word_end(s, i + 1) - i - 1); add_use(n); return i + 1 + length(n) }
  return i + 2
}
# a quote or $(...) inside X=... leaves the word after it at the start of the command: save and restore that state
function push(m) { sp++; st[sp] = m; par[sp] = 0; pbase[sp] = npend; scmd[sp] = cmdpos; sasg[sp] = inasg
                   if (m == "P") { cmdpos = 1; rd = 0; forv = 0; expo = 0; inasg = 0 } }
function pop() { if (sp > 1) { npend = pbase[sp]; cmdpos = scmd[sp]; inasg = sasg[sp]; sp-- } }
# one line of shell text, outside here-documents
function scan(s,   i, j, c, L, w, nxt, hq, hw) {
  L = length(s); i = 1
  while (i <= L) {
    c = substr(s, i, 1)
    if (insq) { j = index(substr(s, i), "'"); if (!j) return; insq = 0; i += j; continue }
    if (st[sp] == "D") {
      if (c == "\\") { i += 2; continue }
      if (c == "\"") { pop(); i++; continue }
      if (c == "$") { i = dollar(s, i); continue }
      i++; continue
    }
    # P (a command context) and A ($((...))): words, quotes, operators
    if (c == "\\") { i += 2; atword = 0; continue }
    if (c == "'") { insq = 1; i++; if (!inasg) cmdpos = 0; continue }
    if (c == "\"") { if (!inasg) cmdpos = 0; push("D"); i++; continue }
    if (c == "$") { if (!inasg) cmdpos = 0; i = dollar(s, i); continue }
    if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t;&|(]/)) return
    if (c == "(") { par[sp]++; cmd_start(); i++; continue }
    # ")" closes a ( or $( or ends a case pattern; the word after a pattern is a command
    if (c == ")") { if (par[sp] > 0) { par[sp]--; cmd_start() } else if (sp > 1) { commit_pending(); pop() } else cmd_start(); i++; continue }
    if (c == "<" && substr(s, i, 2) == "<<") {
      w = substr(s, i + 2); sub(/^-/, "", w); sub(/^[ \t]*/, "", w)
      hq = (w ~ /^['"\\]/); sub(/^['"\\]/, "", w); hw = w; sub(/[^A-Za-z0-9_].*$/, "", hw)
      if (hw != "") { hd_word = hw; hd_quoted = hq; hd_dash = (substr(s, i + 2, 1) == "-"); hd_pending = 1 }
      i += 2; continue
    }
    if (c ~ /[;&|{}!]/) { if (st[sp] == "P") cmd_start(); i++; continue }
    if (c ~ /[ \t]/) { inasg = 0; i++; continue }
    if (c ~ /[A-Za-z_]/ && st[sp] == "P") {
      j = word_end(s, i); w = substr(s, i, j - i); nxt = substr(s, j, 1)
      if (nxt == "=") { if (cmdpos) { pend[++npend] = w; inasg = 1 } else if (expo) add_def(w) }
      else if (substr(s, j, 2) == "()" || substr(s, j, 3) == " ()") { if (cmdpos) fn_seen = w }
      else if (forv) { add_def(w); forv = 0 }
      else if (rd) { add_def(w) }
      else if (cmdpos) {
        if (w ~ /^(if|then|else|elif|do|while|until|time)$/) { cmd_start() }
        else if (w ~ /^(fi|done|esac|in)$/) { cmdpos = 0 }
        else if (w == "for") { cmd_start(); forv = 1; cmdpos = 0 }
        else if (w == "case") { cmdpos = 0 }
        else { npend = 0; add_call(w); cmdpos = 0; rd = (w == "read"); expo = (w ~ /^(export|readonly)$/) }
      }
      i = j; while (i <= L && substr(s, i, 1) !~ /[ \t;&|()<>"'$\\]/) i++
      continue
    }
    # any other word: up to the next blank or operator
    cmdpos = 0; i++; while (i <= L && substr(s, i, 1) !~ /[ \t;&|()<>"'$\\]/) i++
  }
}
# an unquoted here-document line: only $ expands
function scan_hd(s,   i, L, c) {
  L = length(s); i = 1
  while (i <= L) { c = substr(s, i, 1); if (c == "\\") { i += 2; continue } if (c == "$") { i = dollar(s, i); continue } i++ }
}
BEGIN { sp = 1; st[1] = "P"; cmdpos = 1; blk = ""; nb = 0; cur_fn = ""
        split("PATH HOME TMPDIR PWD OLDPWD IFS USER LOGNAME SHELL LANG LC_ALL TERM MSYS", e, " "); for (k in e) skipname[e[k]] = 1 }
{
  line = $0
  # a section header, wherever it stands: the split reads it the same way
  if (line ~ /^# ---/) {
    if (DEBUG && (insq || sp != 1 || hd_on)) print "state not clean before: " line " (insq=" insq " sp=" sp " hd=" hd_on ")" > "/dev/stderr"
    insq = 0; sp = 1; hd_on = 0; hd_pending = 0; cmd_start()
    if (line ~ /^# -+ done -+$/) { blk = "done" } else if (index(line, "(needs the section above)") && nb) { blk = nb } else blk = ++nb
    if (!(blk in blkname)) blkname[blk] = line
    next
  }
  if (hd_on) {
    t = line; if (hd_dash) sub(/^\t+/, "", t)
    if (t == hd_word) { hd_on = 0; cmd_start() } else if (!hd_quoted) scan_hd(line)
    next
  }
  # functions of the head: what they set and call belongs to them, a block gets it by calling them
  fn_seen = ""
  if (blk == "" && cur_fn == "" && match(line, /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/)) {
    cur_fn = substr(line, 1, index(line, "(") - 1); headfn[cur_fn] = 1
    multi = (line ~ /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{ *(#.*)?$/)
    scan(substr(line, RSTART + RLENGTH)); if (!multi) { cmd_start(); cur_fn = "" }
    next
  }
  if (cur_fn != "" && line ~ /^\}/) { cmd_start(); cur_fn = ""; next }
  scan(line)
  if (fn_seen != "") { if (blk == "") headfn[fn_seen] = 1; else fdefblk[blk, fn_seen] = 1; anyfn[fn_seen] = 1 }
  if (hd_pending) { hd_pending = 0; hd_on = 1 }
  if (!insq && sp == 1) cmd_start()
}
END {
  # head functions: what they set, through the head functions they call too
  do { more = 0
       for (k in fcall) { split(k, p, SUBSEP); if (p[2] in headfn) for (q in fdef) { split(q, r, SUBSEP)
         if (r[1] == p[2] && !((p[1], r[2]) in fdef)) { fdef[p[1], r[2]] = 1; more = 1 } } }
  } while (more)
  for (k in call) { split(k, p, SUBSEP); if (p[2] in headfn) for (q in fdef) { split(q, r, SUBSEP)
    if (r[1] == p[2]) def[p[1], r[2]] = 1 } }   # p[1] == "": the head itself calls it
  bad = 0
  for (k in use) { split(k, p, SUBSEP); b = p[1]; n = p[2]
    if (!(n in anydef) || ("", n) in def || (b, n) in def) continue
    from = ""; for (q in def) { split(q, r, SUBSEP); if (r[2] == n && r[1] != "" && r[1] != b) from = from " " blkname[r[1]] }
    for (q in fdef) { split(q, r, SUBSEP); if (r[2] == n) from = from " " r[1] "()" }
    out[++nout] = blkname[b] "\tuses $" n ", set only in:" from; bad = 1 }
  for (k in call) { split(k, p, SUBSEP); b = p[1]; n = p[2]
    if (b == "" || !(n in anyfn) || (n in headfn) || (b, n) in fdefblk) continue
    from = ""; for (q in fdefblk) { split(q, r, SUBSEP); if (r[2] == n) from = from " " blkname[r[1]] }
    out[++nout] = blkname[b] "\tcalls " n "(), defined only in:" from; bad = 1 }
  for (i = 1; i <= nout; i++) print out[i]
  exit bad
}
