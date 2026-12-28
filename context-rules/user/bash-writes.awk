# bash-writes.awk (harbor#1801) — which files a Bash command writes, and what text. The one answer behind hl_writes (route-lib.sh).
#
#   printf '%s\n' "$cmd" | BW_CWD=<cwd> BW_DIR=<dir> awk -f bash-writes.awk
# One line a file, <n> TAB <absolute path>, and the text the call adds in <dir>/<n> (absent: not readable, or BW_DIR is empty). A bound
# that was hit is a first line, 0 TAB <why>; what was read before it still counts. A write whose file it cannot name is one line,
# ? TAB <why>, never the command's text: the engine counts it (harbor#1934).
#
# Reads: a heredoc, echo or printf into `>`, `>>` or tee; `sed -i`; Python (`python - <<E`, `python -c`) that writes a path it
# names as a literal. Counted in 613 bench calls: 114 heredoc redirects, 63 Python heredocs, 13 sed -i, 2 printf.
# SILENT, NEVER GUESSED: a path with a variable or glob in it ($HOME and ~ aside), a relative path after an unreadable cd, a path
# computed at run time, and every line of a command whose quotes or brackets do not close here. Not read: perl -i, cp, mv, patch, node.
# The floor's parser (floor_seg_load) is not used: it blanks the quotes in a heredoc body and keeps no text, and the text is the point.
# evals/quality metrics.py judges the same shapes in Python for the bench; the two agree on them (harbor#1801's evidence).

function flushword(   t) {
  if (!inw[d]) return
  t = w[d]; w[d] = ""; inw[d] = 0
  if (pend[d] == "") { W[d, ++nw[d]] = t; return }
  if (pend[d] == "<<" || pend[d] == "<<-") { HQ[++hn] = t; HT[hn] = (pend[d] == "<<-"); hd[d] = hn }
  else if (pend[d] != "skip") { rt[d] = t; ra[d] = (pend[d] == ">>") }
  pend[d] = ""
}
function fresh() { nw[d] = 0; rt[d] = ""; ra[d] = 0; hd[d] = 0; w[d] = ""; inw[d] = 0; pend[d] = "" }
# A finished simple command waits in the queue until the line's heredoc bodies are read.
function finish(pipe,   i) {
  flushword(); pend[d] = ""
  if (nw[d] || rt[d] != "") {
    cn++; cw[cn] = nw[d]; for (i = 1; i <= nw[d]; i++) CW[cn, i] = W[d, i]
    ct[cn] = rt[d]; ca[cn] = ra[d]; ch[cn] = hd[d]; cp[cn] = piped[d]; ck[cn] = ""
  }
  piped[d] = pipe; nw[d] = 0; rt[d] = ""; ra[d] = 0; hd[d] = 0
}
function mark(k) { cn++; ck[cn] = k; cw[cn] = 0; ct[cn] = ""; ch[cn] = 0; cp[cn] = 0 }
function push() { mark("("); qs[d] = q; q = ""; d++; piped[d] = 0; fresh() }
function pop() { finish(0); mark(")"); d--; q = qs[d] }
function add(s) { w[d] = w[d] s; inw[d] = 1 }

function scan(s,   n, i, c, c2, k, r) {
  n = length(s)
  for (i = 1; i <= n; i++) {
    if ((q == "\047" && match(substr(s, i), /^[^\047]+/)) || (q == "\"" && match(substr(s, i), /^[^"\\$]+/))) { add(substr(s, i, RLENGTH)); i += RLENGTH - 1; continue }   # a run, not a character
    c = substr(s, i, 1)
    if (q == "\047") { if (c == q) q = ""; else add(c); continue }
    if (c == "\\") {
      if (i == n) { cont = 1; return }
      c2 = substr(s, ++i, 1)
      if (q == "\"" && c2 !~ /["\\$`]/) add(c)
      add(c2); continue
    }
    c2 = substr(s, i + 1, 1)
    if (c == "$" && c2 == "(") {
      if (substr(s, i + 2, 1) == "(" && (k = index(substr(s, i), "))"))) { add("$"); i += k; continue }
      add("$"); push(); i++; continue
    }
    if (q == "\"") { if (c == q) q = ""; else add(c); continue }
    if (c == "\"" || c == "\047") { q = c; inw[d] = 1; continue }
    if (c == " " || c == "\t") { flushword(); continue }
    if (c == "#" && !inw[d]) return
    if (c == ";") { finish(0); continue }
    if (c == "|") { if (c2 == "|") { finish(0); i++ } else { finish(1); if (c2 == "&") i++ } continue }
    if (c == "&") {
      if (c2 == ">") continue          # &> and &>>: the redirect that follows
      finish(0); if (c2 == "&") i++; continue
    }
    if (c == "(") {
      if (c2 == "(" && !inw[d] && (k = index(substr(s, i), "))"))) { i += k; continue }
      push(); continue
    }
    if (c == ")") { if (d > 0) pop(); else finish(0); continue }
    if (c == ">" || c == "<") {
      r = ""
      if (inw[d] && w[d] ~ /^[0-9]+$/) { r = w[d]; w[d] = ""; inw[d] = 0 } else flushword()
      if (c2 == "(") { add("$"); push(); i++; continue }
      if (c == "<") {
        if (substr(s, i, 3) == "<<<") { pend[d] = "skip"; i += 2 }
        else if (substr(s, i, 3) == "<<-") { pend[d] = "<<-"; i += 2 }
        else if (c2 == "<") { pend[d] = "<<"; i++ }
        else { pend[d] = "skip"; if (c2 == "&" || c2 == ">") i++ }
        continue
      }
      pend[d] = ">"
      if (c2 == ">") { pend[d] = ">>"; i++ } else if (c2 == "|") i++; else if (c2 == "&") { pend[d] = "skip"; i++ }
      if (r != "" && r != "1") pend[d] = "skip"
      continue
    }
    add(c)
  }
}

# The path a word names, absolute, or "" when this cannot know it.
function resolve(p) {
  if (p == "~" || p ~ /^~\//) p = ENVIRON["HOME"] substr(p, 2)
  else if (p ~ /^[$]HOME\//) p = ENVIRON["HOME"] substr(p, 6)
  else if (p ~ /^[$][{]HOME[}]\//) p = ENVIRON["HOME"] substr(p, 8)
  if (p == "" || p ~ /[$`*?~\t\n]|\[/) return ""
  if (p !~ /^\//) { if (cwd == "") return ""; p = cwd "/" p }
  while (sub(/\/[.]\//, "/", p) || sub(/\/\/+/, "/", p)) { }
  while (match(p, /\/[^\/]+\/[.][.](\/|$)/)) p = substr(p, 1, RSTART) substr(p, RSTART + RLENGTH)
  return (p ~ /^\/dev\// && p !~ /^\/dev\/shm\//) ? "" : p   # a device; /dev/shm holds plain files
}
function emit(p, append, text, known,   n, raw) {
  raw = p; p = resolve(p)
  if (p == "") { if (raw != "" && raw !~ /^\/dev\//) miss = "a path with a variable or a glob, or in an unknown folder"; return }
  if (!(p in PN)) { PN[p] = ++pn; PP[pn] = p }
  n = PN[p]
  if (!append) { PT[n] = ""; PK[n] = 0 }
  if (known) { PT[n] = PT[n] text; PK[n] = 1; if (text !~ /\n$/) PT[n] = PT[n] "\n" }
}
function unesc(s, more,   o, k, c) {   # more: what else a backslash protects here
  o = ""
  while ((k = index(s, "\\")) > 0) {
    c = substr(s, k + 1, 1); o = o substr(s, 1, k - 1); s = substr(s, k + 2)
    if (c == "n") o = o "\n"; else if (c == "t") o = o "\t"; else if (c == "\n") o = o ""
    else if (c == "\\" || c == "\047" || c == "\"" || c == "/" || (more != "" && index(more, c))) o = o c; else o = o "\\" c
  }
  return o s
}

# What a sed script puts in: each s/// replacement, and the text of a, i and c. A command it does not know ends the reading.
function field(s, from, dl,   i, c) {   # end of the field that starts at `from`: the index of its closing delimiter, or 0
  for (i = from; i <= length(s); i++) { c = substr(s, i, 1); if (c == "\\") i++; else if (c == dl) return i }
  return 0
}
function sedtext(s,   o, c, a, b, dl, t) {
  o = ""
  while (s != "") {
    sub(/^[ \t\n;{}]+/, "", s)
    if (match(s, /^[0-9,$!~+]+/)) { s = substr(s, RLENGTH + 1); continue }
    c = substr(s, 1, 1)
    if (c == "/") { a = field(s, 2, "/"); if (!a) return o; s = substr(s, a + 1); continue }
    if (c == "s" || c == "y") {
      dl = substr(s, 2, 1); a = field(s, 3, dl); if (!a) return o
      b = field(s, a + 1, dl); if (!b) return o
      if (c == "s") o = o unesc(substr(s, a + 1, b - a - 1), dl "&") "\n"
      s = substr(s, b + 1); sub(/^[gpIiMme0-9]+/, "", s); continue
    }
    if (c == "a" || c == "i" || c == "c") { t = substr(s, 2); sub(/^[ \t]*\\?\n?/, "", t); return o unesc(t) "\n" }
    if (c ~ /[dDpPnNgGhHxqQ=]/) { s = substr(s, 2); continue }
    return o
  }
  return o
}
function sed(c, h,   i, a, inp, script, has, nf, F) {
  for (i = h + 1; i <= cw[c]; i++) {
    a = CW[c, i]
    if (a ~ /^-[A-Za-z]*i/ || a ~ /^--in-place/) { inp = 1; if (a ~ /i$/ && i < cw[c] && CW[c, i + 1] ~ /^([.~][A-Za-z0-9._~-]*|bak|orig|old)?$/) i++; continue }   # BSD: -i <suffix>
    if (a == "-e" || a == "--expression") { script = script CW[c, ++i] "\n"; has = 1; continue }
    if (a == "-f") { i++; has = 1; continue }
    if (a ~ /^-./) continue
    if (!has) { script = a; has = 1; continue }
    F[++nf] = a
  }
  if (inp) for (i = 1; i <= nf; i++) if (there(F[i])) emit(F[i], 1, sedtext(script), 1)
}
function there(p,   l, r) {   # sed -i creates nothing: a file on disk, one this command wrote before, or a path emit cannot name
  p = resolve(p); if (p == "" || (p in PN)) return 1
  r = (getline l < p); close(p); return r >= 0
}

# Python, by its string literals: the skeleton is the code with literal k replaced by \001k\001.
function pylex(code,   n, i, c, t, r, p, o) {
  sn = 0; o = ""; n = length(code); i = 1
  while (i <= n) {
    if (match(substr(code, i, 4096), /^[^"\047#]+/)) { o = o substr(code, i, RLENGTH); i += RLENGTH; continue }
    c = substr(code, i, 1)
    if (c == "#") { while (i <= n && substr(code, i, 1) != "\n") i++; continue }
    r = (o ~ /(^|[^A-Za-z0-9_])[bBfFuU]?[rR][bBfF]?$/); sub(/[rRbBfFuU]+$/, "", o)
    t = c; if (substr(code, i, 3) == c c c) t = c c c
    i += length(t); p = i
    while (i <= n && substr(code, i, length(t)) != t) { if (substr(code, i, 1) == "\\") i++; else if (length(t) == 1 && substr(code, i, 1) == "\n") return ""; i++ }
    if (i > n) return ""
    S[++sn] = r ? substr(code, p, i - p) : unesc(substr(code, p, i - p)); i += length(t)
    o = o "\001" sn "\001"
  }
  return o "\n"
}
function lit(s,   a) { split(s, a, "\001"); return a[2] + 0 }   # the first literal in a piece of skeleton
function name(at, k,   p) {   # literal k is a path named at statement `at`: a new segment when it is not the path named last
  p = S[k]; isp[k] = 1
  if (!(p in np)) { np[p] = 1; paths[++nq] = p }
  if (!ns || SP[ns] != p) { SA[++ns] = at; SP[ns] = p }
}
function owner(at,   i, o) { o = 0; for (i = 1; i <= ns && SA[i] <= at; i++) o = i; return o }   # the segment a statement is in
# A write call in s that opens or writes `what` (a regex for the literal or the variable).
function writes(s, what) {
  return wmode(s, "open[(][ ]*" what "[ ]*,[ ]*(mode=)?") \
      || s ~ ("(Path[(][ ]*" what "[ ]*[)]|(^|[^A-Za-z0-9_.])" what ")[.]write_(text|bytes)[(]") \
      || wmode(s, "(Path[(][ ]*" what "[ ]*[)]|(^|[^A-Za-z0-9_.])" what ")[.]open[(][ ]*(mode=)?")
}
function wmode(s, pre,   k) {
  while (match(s, pre "\001[0-9]+\001")) {
    k = substr(s, RSTART, RLENGTH); match(k, /\001[0-9]+\001$/); k = lit(substr(k, RSTART))
    ism[k] = 1
    if (S[k] ~ /^[wax][bt+]*$/) return 1
    match(s, pre "\001[0-9]+\001"); s = substr(s, RSTART + RLENGTH)
  }
  return 0
}
function python(code,   all, sk, L, n, i, j, l, v, k, f, ind, x, at, fn, P1, wr, WA, own, body, disk, t, amb, pre, y) {
  if (code !~ /write_text|write_bytes|open[(]/) return
  if (length(code) > 65536) { over = "a Python program past 64 KB"; return }   # a second of CPU
  sk = pylex(code); if (sk == "") return
  split("", isp); split("", ism); split("", np); nq = ns = 0; amb = 0
  gsub(/[ \t]*=[ \t]*/, "=", sk); gsub(/pathlib[.]/, "", sk)
  all = sk; n = split(sk, L, "\n")
  # A helper that writes the path it is given: def sub(f, old, new): … Path(f) … write_text. Its calls name the path.
  for (i = 1; i <= n; i++) if (match(L[i], /^def [A-Za-z_][A-Za-z0-9_]*[(][ ]*[A-Za-z_][A-Za-z0-9_]*/)) {
    x = substr(L[i], 5, RLENGTH - 4); f = x; sub(/[(].*/, "", f); sub(/^.*[(][ ]*/, "", x)
    body = L[i]; L[i] = ""
    for (j = i + 1; j <= n && (L[j] ~ /^[ \t]/ || L[j] == ""); j++) { body = body "\n" L[j]; L[j] = "" }
    if (writes(body, x)) fn[f] = 1
    else if (match(body, "[A-Za-z_][A-Za-z0-9_]*=Path[(]" x "[)]")) { v = substr(body, RSTART, RLENGTH); sub(/=.*/, "", v); if (writes(body, v)) fn[f] = 1 }
    i = j - 1
  }
  # Statement by statement: a path is named, then written. `at` counts statements.
  sk = ""; for (i = 1; i <= n; i++) sk = sk L[i] ((L[i] ~ /;$/) ? "" : ";")
  n = split(sk, L, ";")
  for (at = 1; at <= n; at++) {
    l = L[at]; ST[at] = l
    for (f in fn) if (match(l, "(^|[^A-Za-z0-9_.])" f "[(][ ]*\001[0-9]+\001")) { k = lit(substr(l, RSTART)); name(at, k); wr[S[k]] = 1; WA[S[k], at] = 1 }
    if (match(l, /^[ \t]*[A-Za-z_][A-Za-z0-9_]*=(Path[(][ ]*)?\001[0-9]+\001[ )]*$/)) {
      v = l; sub(/=.*/, "", v); gsub(/[ \t]/, "", v); k = lit(l); P1[v] = k
      if (l ~ /=Path[(]/) name(at, k); else { if (sk ~ ("(open|Path)[(][ ]*" v "[ ]*[,)]")) name(at, k); else delete P1[v] }   # opened somewhere below: a path
      continue
    }
    y = l
    while (match(y, /(open|Path)[(][ ]*\001[0-9]+\001/)) {
      k = lit(substr(y, RSTART)); y = substr(y, RSTART + RLENGTH); name(at, k)   # before writes(), whose own match() moves RSTART
      if (writes(l, "\001" k "\001")) { wr[S[k]] = 1; WA[S[k], at] = 1 }
    }
    if (match(l, /^[ \t]*[A-Za-z_][A-Za-z0-9_]*=/)) { v = substr(l, 1, RLENGTH - 1); gsub(/[ \t]/, "", v); t = v } else t = ""
    for (v in P1) if (writes(l, v)) { wr[S[P1[v]]] = 1; WA[S[P1[v]], at] = 1 }
    if (t != "" && (t in P1)) delete P1[t]          # the name now holds something else
  }
  for (j = 1; j <= nq; j++) if (paths[j] in wr) break
  if (j > nq) { if (all ~ /[.]write_(text|bytes)[(]/ || wmode(all, "open[(][^\n]*,[ ]*(mode=)?") || wmode(all, "[.]open[(][ ]*(mode=)?")) miss = "a path Python computes"; return }
  # A literal belongs to the path named last before it. Files read together and written later are interleaved: whose text is
  # whose is then unknown, so every path is reported without its text.
  if (nq > 1) {
    for (j = 1; j <= nq; j++) for (at = 1; at <= n; at++) if ((paths[j], at) in WA) { i = owner(at); if (SP[i] == paths[j]) own[i] = 1; else amb = 1 }
    for (i = 1; i <= ns; i++) if ((SP[i] in wr) && !(i in own)) amb = 1
  }
  for (j = 1; j <= nq; j++) {
    t = paths[j]; if (!(t in wr)) continue
    if (amb) { emit(t, 1, "", 0); continue }
    x = resolve(t); disk = ""; if (x != "") { while ((getline l < x) > 0) disk = disk l "\n"; close(x) }
    if (x != "" && (x in PN)) disk = disk PT[PN[x]]
    body = ""
    for (at = 1; at <= n; at++) if (nq == 1 || ((i = owner(at)) && SP[i] == t)) {
      l = ST[at]
      while (match(l, /\001[0-9]+\001/)) {
        k = lit(substr(l, RSTART)); pre = substr(l, 1, RSTART - 1); l = substr(l, RSTART + RLENGTH)
        # Not added text: a path, a mode, what is searched for or printed, and what the file already holds (the text replaced).
        if ((k in isp) || (k in ism) || pre ~ /([.](replace|index|rindex|find|count|split|startswith|endswith|partition|encode)|re[.][a-z]+|print|assert)[ ]*[(]?[ ]*$/) continue
        if (S[k] == "" || index(disk, S[k])) continue
        body = body S[k]; if (body !~ /\n$/) body = body "\n"
      }
    }
    emit(t, 1, body, 1)
  }
}
# One finished command, its heredoc bodies read.
function judge(c,   h, b, i, a, T, known, code) {
  if (ck[c] == "(") { cs[++cd] = cwd; return }
  if (ck[c] == ")") { if (cd > 0) cwd = cs[cd--]; return }
  for (h = 1; h <= cw[c]; h++) {
    a = CW[c, h]
    if (a ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || a ~ /^(if|then|elif|else|do|while|until|!|[{]|time|command|exec|nohup|env|sudo)$/) continue
    if (a == "timeout") { h++; continue }
    if (a == "uv" && CW[c, h + 1] == "run") {
      for (h += 2; h <= cw[c] && CW[c, h] ~ /^-/; h++) if (CW[c, h] ~ /^(--with|--project|--python|--directory|--group|--extra|-p)$/) h++
      h--; continue
    }
    break
  }
  b = h <= cw[c] ? CW[c, h] : ""; sub(/^.*\//, "", b)
  if (b == "[[") return
  if (b == "cd" || b == "pushd") {   # an option it does not know, `-`, or two operands: the folder is unknown
    for (i = h + 1; i <= cw[c] && CW[c, i] ~ /^-[LPe]+$/; i++) ;
    if (CW[c, i] == "--") i++; else if (CW[c, i] ~ /^[-+]/) { cwd = ""; return }
    if (i > cw[c]) cwd = (b == "cd") ? ENVIRON["HOME"] : ""; else cwd = (i == cw[c] && CW[c, i] != "-") ? resolve(CW[c, i]) : ""
    return
  }
  T = ""; known = 0
  if (b == "cat" && ch[c] && (h == cw[c] || (h + 1 == cw[c] && CW[c, h + 1] == "-"))) { T = HB[ch[c]]; known = 1 }
  else if (b == "echo" || b == "printf") {
    for (i = h + 1; i <= cw[c]; i++) {
      a = CW[c, i]; if (a ~ /^-[neE]+$/ || a == "--") continue
      if (b == "printf") { if (T == "" && !known && i < cw[c] && a ~ /%/) {   # a format: its own words are written too
          known = 1; gsub(/%[-+ #0-9.*]*[A-Za-z%]/, "", a); a = unesc(a); if (a ~ /[^ \t\n]/) T = a "\n"; continue } T = T unesc(a) "\n" }
      else T = T (known ? " " : "") a
      known = 1
    }
  }
  else if (b == "tee") {
    if (ch[c]) { T = HB[ch[c]]; known = 1 } else if (cp[c] && c > 1) { T = CO[c - 1]; known = CK[c - 1] }
    a = 0; for (i = h + 1; i <= cw[c]; i++) if (CW[c, i] ~ /^(-[a-z]*a|--append)/) a = 1
    for (i = h + 1; i <= cw[c]; i++) if (CW[c, i] !~ /^-/) emit(CW[c, i], a, T, known)
  }
  else if (b == "sed" || b == "gsed") sed(c, h)
  else if (b ~ /^(python|pypy)[0-9.]*$/) {
    code = ""
    for (i = h + 1; i <= cw[c]; i++) {
      a = CW[c, i]
      if (a == "-c") { code = CW[c, i + 1]; break }
      if (a == "-") { i = cw[c] + 1; break }
      if (a !~ /^-/ || a == "-m") break
    }
    if (i > cw[c] && ch[c]) code = HB[ch[c]]
    if (code != "") python(code)
  }
  CO[c] = T; CK[c] = known
  if (ct[c] != "") emit(ct[c], ca[c], T, known)
}

BEGIN { cwd = ENVIRON["BW_CWD"]; q = ""; d = 0; fresh(); piped[0] = 0 }
hr < hn {   # in the bodies of the heredocs opened on the line above
  l = $0; if (HT[hr + 1]) sub(/^\t+/, "", l)
  if (l == HQ[hr + 1]) { hr++; if (hr == hn) { for (jc = jd + 1; jc <= cn; jc++) judge(jc); jd = cn } } else HB[hr + 1] = HB[hr + 1] l "\n"
  next
}
{
  # Bounds on the work: a hook that outruns its 10 s loses every pack's answer. What was read before one is kept.
  if (length($0) > 16384) { over = "a line past 16 KB"; exit }
  if (length(w[d]) > 65536) { over = "a quoted text past 64 KB"; exit }
  cont = 0; scan($0)
  if (cont) next
  if (q != "") { add("\n"); next }
  finish(0)
  if (hr == hn) { for (jc = jd + 1; jc <= cn; jc++) judge(jc); jd = cn }
}
END {
  if (over == "") { if (q != "" || d > 0) { print "?\tquotes or brackets that do not close"; exit } finish(0) }
  if (over == "" || hr == hn) for (jc = jd + 1; jc <= cn; jc++) judge(jc)
  if (over != "") print "0\t" over
  if (miss != "") print "?\t" miss
  for (n = 1; n <= pn; n++) {
    print n "\t" PP[n]
    if (PK[n] && ENVIRON["BW_DIR"] != "") { t = PT[n]; sub(/\n$/, "", t); print t > (ENVIRON["BW_DIR"] "/" n); close(ENVIRON["BW_DIR"] "/" n) }
  }
}
