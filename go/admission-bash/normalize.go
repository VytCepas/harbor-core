package main

// normalize.go: a port of bin/admission-normalize.awk (BWK awk 20200816 semantics: bytes, uninitialised = "").
// Function names follow the awk ones so the two can be read side by side.

import (
	"strconv"
	"strings"
)

type nseg struct {
	toks []string // physical storage: entries past n stay, as awk array elements do after SEGN shrinks
	n    int
	rop  []string
	rtg  []string
	rn   int
}

type normalizer struct {
	out strings.Builder

	// segment table
	segs             map[int]*nseg
	nseg             int
	segcOf           map[int]string
	segiOf           map[int]int
	subR, subA, subZ map[int]int
	roots            []string // ROOTS[1..]
	subOf            map[[2]int]int
	subN             map[int]int
	evs, ibs         map[int]bool
	posleft          int
	acnul            bool
	subbytes, submax int
	bail             bool
	subs             []string
	tc               []byte // TC[1..TL] as tc[0..TL-1]
	tl               int
	tpm              map[int]int
	tbn, tsq, tdq    []int
	rootIdx          int
}

func (z *normalizer) seg(id int) *nseg {
	s := z.segs[id]
	if s == nil {
		s = &nseg{}
		z.segs[id] = s
	}
	return s
}
func (s *nseg) tok(k int) string {
	if k >= 1 && k <= len(s.toks) {
		return s.toks[k-1]
	}
	return ""
}
func (s *nseg) setTok(k int, v string) {
	for len(s.toks) < k {
		s.toks = append(s.toks, "")
	}
	s.toks[k-1] = v
}
func (z *normalizer) segN(id int) int {
	if s := z.segs[id]; s != nil {
		return s.n
	}
	return 0
}
func (z *normalizer) segTok(id, k int) string {
	if s := z.segs[id]; s != nil {
		return s.tok(k)
	}
	return ""
}

// ── character helpers ───────────────────────────────────────────────────────
func isspacechar(c string) bool { return c == " " || c == "\t" || c == "\n" }

func issink(w string) bool {
	switch w {
	case "echo", "printf", "grep", "egrep", "fgrep", "rg", "ag", "ack", "comm":
		return true
	}
	return false
}
func ismsgflag(w string) bool {
	switch w {
	case "-m", "--message", "--body", "--body-file", "--title", "--notes", "--description", "--subject", "-e", "--pattern", "--regexp":
		return true
	}
	return false
}
func ismsgcmd(w string) bool {
	switch w {
	case "git", "gh", "glab", "hub", "jj", "svn", "hg", "grep", "egrep", "fgrep", "rg", "ag", "sed", "awk":
		return true
	}
	return false
}
func ismsgflag2(w, c string) bool {
	return ismsgflag(w) || (ismsgcmd(c) && (w == "-b" || w == "-d" || w == "-s" || w == "-t"))
}

func isAwkSpace(b byte) bool { // [[:space:]] in the C locale
	return b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == '\v' || b == '\f'
}
func trimAwkSpace(t string) string {
	i := 0
	for i < len(t) && isAwkSpace(t[i]) {
		i++
	}
	t = t[i:]
	j := len(t)
	for j > 0 && isAwkSpace(t[j-1]) {
		j--
	}
	return t[:j]
}
func removeQuotes(t string) string {
	if !strings.ContainsAny(t, "'\"") {
		return t
	}
	var b strings.Builder
	for i := 0; i < len(t); i++ {
		if t[i] != '\'' && t[i] != '"' {
			b.WriteByte(t[i])
		}
	}
	return b.String()
}
func isAlpha(b byte) bool    { return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') }
func isDigit(b byte) bool    { return b >= '0' && b <= '9' }
func isAlnum(b byte) bool    { return isAlpha(b) || isDigit(b) }
func isWordChar(b byte) bool { return isAlnum(b) || b == '_' }

// subst_value(b) — a conservative guess at what a substitution EMITS.
func substValue(b string) string {
	t := trimAwkSpace(b)
	t = removeQuotes(t)
	if (strings.HasPrefix(t, "echo") && len(t) > 4 && isAwkSpace(t[4])) || (strings.HasPrefix(t, "printf") && len(t) > 6 && isAwkSpace(t[6])) {
		// sub(/^(echo|printf)[[:space:]]+(-[a-zA-Z]+[[:space:]]+)?/, "", t)
		i := 4
		if strings.HasPrefix(t, "printf") {
			i = 6
		}
		for i < len(t) && isAwkSpace(t[i]) {
			i++
		}
		if i < len(t) && t[i] == '-' {
			k := i + 1
			for k < len(t) && isAlpha(t[k]) {
				k++
			}
			if k > i+1 && k < len(t) && isAwkSpace(t[k]) {
				for k < len(t) && isAwkSpace(t[k]) {
					k++
				}
				i = k
			}
		}
		t = t[i:]
		// if (t ~ /^%[a-zA-Z][[:space:]]/) sub(/^%[a-zA-Z][[:space:]]+/, "", t)
		if len(t) >= 3 && t[0] == '%' && isAlpha(t[1]) && isAwkSpace(t[2]) {
			k := 2
			for k < len(t) && isAwkSpace(t[k]) {
				k++
			}
			t = t[k:]
		}
		return t
	}
	// n2 = split(t, parts, /[[:space:]]+/); last field
	if t == "" {
		return ""
	}
	k := len(t)
	for k > 0 && !isAwkSpace(t[k-1]) {
		k--
	}
	return t[k:]
}

// ch_load: the matching `)` of each `(`, the next backtick, the next quote and the next unescaped `"`.
// Indices are 1-based as in awk; slices have room for n+2.
func chLoad(s string, want int) (pm map[int]int, bn, sq, dq []int) {
	n := len(s)
	pm = map[int]int{}
	var stk []int
	for i := 1; i <= n; i++ {
		c := s[i-1]
		if c == '(' {
			stk = append(stk, i)
		} else if c == ')' && len(stk) > 0 {
			pm[stk[len(stk)-1]] = i
			stk = stk[:len(stk)-1]
		}
	}
	if want < 2 {
		return
	}
	bn = make([]int, n+2)
	kb := 0
	for i := n; i >= 1; i-- {
		if s[i-1] == '`' {
			kb = i
		}
		bn[i] = kb
	}
	if want < 3 {
		return
	}
	br := make([]int, n+2)
	b := 0
	for i := 1; i <= n; i++ {
		br[i] = b
		if s[i-1] == '\\' {
			b++
		} else {
			b = 0
		}
	}
	sq = make([]int, n+2)
	dq = make([]int, n+2)
	kq, kd := 0, 0
	for i := n; i >= 1; i-- {
		if s[i-1] == '\'' {
			kq = i
		}
		if s[i-1] == '"' && br[i]%2 == 0 {
			kd = i
		}
		sq[i] = kq
		dq[i] = kd
	}
	return
}

func at(s string, i int) string { // awk C[i] after split(s, C, "")
	if i >= 1 && i <= len(s) {
		return s[i-1 : i]
	}
	return ""
}
func awkSubstr(s string, m, n int) string { // BWK substr: m clamped to 1 without adjusting n
	k := len(s)
	if m <= 0 {
		m = 1
	} else if m > k {
		m = k + 1
	}
	if n < 0 {
		n = 0
	} else if n > k+1-m {
		n = k + 1 - m
	}
	return s[m-1 : m-1+n]
}
func awkSubstr2(s string, m int) string { return awkSubstr(s, m, len(s)+1) }

// valu_of(s) — rewrite every $( … ) inside s to a guess at its output.
func valuOf(s2 string) string {
	pm, _, _, _ := chLoad(s2, 1)
	L2 := len(s2)
	p2 := 1
	var out strings.Builder
	for p2 <= L2 {
		if s2[p2-1] == '$' && at(s2, p2+1) == "(" {
			q2 := pm[p2+1]
			if q2 == 0 {
				q2 = L2 + 1
			}
			out.WriteString(substValue(awkSubstr(s2, p2+2, q2-p2-2)))
			p2 = q2 + 1
			continue
		}
		a2 := p2
		p2++
		for p2 <= L2 && s2[p2-1] != '$' {
			p2++
		}
		out.WriteString(s2[a2-1 : p2-1])
	}
	return out.String()
}

// strip_comments(s)
func stripComments(s string) string {
	if !strings.Contains(s, "#") || strings.Contains(s, "<<") {
		return s
	}
	n := len(s)
	var st []byte
	prev := byte('\n')
	var out strings.Builder
	from := 1
	i := 1
	for i <= n {
		c := s[i-1]
		var top byte
		if len(st) > 0 {
			top = st[len(st)-1]
		}
		nx := byte(0)
		if i < n {
			nx = s[i]
		}
		if top == 'S' {
			if c == '\'' {
				st = st[:len(st)-1]
			}
			prev = 'x'
			i++
			continue
		}
		if c == '\\' {
			i += 2
			prev = 'x'
			continue
		}
		if top == 'A' {
			if c == '\'' {
				st = st[:len(st)-1]
			}
			prev = 'x'
			i++
			continue
		}
		if top == 'D' {
			if c == '"' {
				st = st[:len(st)-1]
			} else if c == '`' {
				st = append(st, 'B')
			} else if c == '$' && nx == '(' {
				st = append(st, 'P')
				i++
			}
			prev = 'x'
			i++
			continue
		}
		if c == '\'' {
			st = append(st, 'S')
		} else if c == '"' {
			st = append(st, 'D')
		} else if c == '$' && nx == '\'' {
			st = append(st, 'A')
			i++
		} else if c == '$' && nx == '(' {
			st = append(st, 'P')
			i++
		} else if c == '(' {
			st = append(st, 'P')
		} else if c == ')' {
			if top == 'P' {
				st = st[:len(st)-1]
			}
		} else if c == '`' {
			if top == 'B' {
				st = st[:len(st)-1]
			} else {
				st = append(st, 'B')
			}
		} else if c == '#' && (prev == ' ' || prev == '\t' || prev == '\n') {
			if len(st) > 0 {
				return s
			}
			out.WriteString(s[from-1 : i-1])
			for i <= n && s[i-1] != '\n' {
				i++
			}
			from = i
			prev = 'x'
			continue
		}
		prev = c
		i++
	}
	if len(st) > 0 {
		return s
	}
	out.WriteString(awkSubstr2(s, from))
	return out.String()
}

func isredir(w string) bool   { return reIsredir.MatchString(w) }
func isredirop(w string) bool { return reIsredirop.MatchString(w) }

// ansi_c_decode(s)
func (z *normalizer) ansiCDecode(s string) string {
	L := len(s)
	p := 1
	var out strings.Builder
	for p <= L {
		ch := s[p-1]
		if ch != '\\' || p == L {
			a := p
			p++
			for p <= L && s[p-1] != '\\' {
				p++
			}
			out.WriteString(s[a-1 : p-1])
			continue
		}
		nx := s[p]
		if nx == 'x' || nx == 'X' {
			hex := ""
			k := p + 2
			for k <= L && len(hex) < 2 && isHexDigit(s[k-1]) {
				hex += s[k-1 : k]
				k++
			}
			if hex != "" {
				if strings.Trim(hex, "0") == "" {
					z.acnul = true
					return out.String()
				}
				v, _ := strconv.ParseInt(hex, 16, 32)
				out.WriteString(numchar(int(v)))
				p = k
				continue
			}
		}
		if nx >= '0' && nx <= '7' {
			oct := ""
			k := p + 1
			for k <= L && len(oct) < 3 && s[k-1] >= '0' && s[k-1] <= '7' {
				oct += s[k-1 : k]
				k++
			}
			v := 0
			for j := 0; j < len(oct); j++ {
				v = v*8 + int(oct[j]-'0')
			}
			if v == 0 {
				z.acnul = true
				return out.String()
			}
			out.WriteString(numchar(v))
			p = k
			continue
		}
		if nx == 'n' || nx == 't' || nx == 'r' {
			out.WriteString(" ")
			p += 2
			continue
		}
		out.WriteByte(nx)
		p += 2
	}
	return out.String()
}
func isHexDigit(b byte) bool { return isDigit(b) || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F') }
func numchar(v int) string {
	if v < 32 || v > 126 {
		return " "
	}
	return string([]byte{byte(v)})
}

// extract_subs(s, arr)
func (z *normalizer) extractSubs(s string) {
	pm, bn, _, _ := chLoad(s, 2)
	L := len(s)
	p, hi := 1, L
	var spp, sph []int
	for {
		if p > hi {
			if len(spp) == 0 {
				return
			}
			p = spp[len(spp)-1]
			hi = sph[len(sph)-1]
			spp = spp[:len(spp)-1]
			sph = sph[:len(sph)-1]
			continue
		}
		if s[p-1] == '$' && p < hi && s[p] == '(' {
			q := pm[p+1]
			if q == 0 || q > hi {
				q = hi + 1
			}
			b := awkSubstr(s, p+2, q-p-2)
			z.subs = append(z.subs, b)
			z.subbytes += len(b)
			if z.subbytes > z.submax {
				z.bail = true
				return
			}
			spp = append(spp, q+1)
			sph = append(sph, hi)
			p += 2
			hi = q - 1
			continue
		}
		if s[p-1] == '`' {
			q := bn[p+1]
			if q == 0 || q > hi {
				q = hi + 1
			}
			b := awkSubstr(s, p+1, q-p-1)
			z.subs = append(z.subs, b)
			z.subbytes += len(b)
			if z.subbytes > z.submax {
				z.bail = true
				return
			}
			p = q + 1
			continue
		}
		p++
	}
}

// ── the structured segment table ────────────────────────────────────────────
func iswrapper(w string) bool { return reIswrapper.MatchString(w) }
func isreserved(w string) bool {
	switch w {
	case "if", "then", "elif", "else", "fi", "while", "until", "for", "do", "done", "case", "esac", "in", "!":
		return true
	}
	return false
}
func isassign(w string) bool { return reIsassign.MatchString(w) }
func valflag(wrap, f string) bool {
	switch {
	case strings.HasSuffix(wrap, "sudo") || strings.HasSuffix(wrap, "doas"):
		return inSet(f, "-u", "-g", "-p", "-C", "-D", "-R", "-T", "-h")
	case strings.HasSuffix(wrap, "nice") || strings.HasSuffix(wrap, "ionice"):
		return inSet(f, "-n", "-c", "-p", "-t")
	case strings.HasSuffix(wrap, "timeout"):
		return inSet(f, "-s", "-k")
	case strings.HasSuffix(wrap, "env"):
		return f == "-u" || f == "-C" || reEnvS.MatchString(f)
	case strings.HasSuffix(wrap, "stdbuf"):
		return inSet(f, "-i", "-o", "-e")
	case strings.HasSuffix(wrap, "xargs"):
		return inSet(f, "-n", "-P", "-I", "-i", "-d", "-s", "-a", "-E", "-L")
	case strings.HasSuffix(wrap, "parallel"):
		return inSet(f, "-j", "-a", "-n", "-N", "-S", "-P", "-L", "-I", "--jobs", "--arg-file", "--max-args", "--sshlogin", "--delimiter")
	case strings.HasSuffix(wrap, "arch"):
		return f == "-arch"
	case strings.HasSuffix(wrap, "script"):
		return f == "-F" || f == "-t"
	}
	return false
}
func inSet(s string, xs ...string) bool {
	for _, x := range xs {
		if s == x {
			return true
		}
	}
	return false
}
func poswrap(wrap string) int {
	if strings.HasSuffix(wrap, "script") || strings.HasSuffix(wrap, "gcx") {
		return 1
	}
	return 0
}

func (z *normalizer) segTokAppend(id int, t string) {
	s := z.seg(id)
	s.n++
	s.setTok(s.n, t)
}
func (z *normalizer) segRed(id int, op, tgt string) {
	s := z.seg(id)
	s.rn++
	for len(s.rop) < s.rn {
		s.rop = append(s.rop, "")
		s.rtg = append(s.rtg, "")
	}
	s.rop[s.rn-1] = op
	s.rtg[s.rn-1] = tgt
}
func (z *normalizer) subrec(par, sid, a, zz int) {
	z.subR[sid] = len(z.roots)
	z.subA[sid] = a
	z.subZ[sid] = zz
	z.subN[par] = z.subN[par] + 1
	z.subOf[[2]int{par, z.subN[par]}] = sid
}
func (z *normalizer) subbody(sid int) string {
	r, ok := z.subR[sid]
	if !ok {
		return ""
	}
	return awkSubstr(z.roots[r-1], z.subA[sid], z.subZ[sid]-z.subA[sid]+1)
}

func (z *normalizer) tokenize(s string, id int) {
	z.roots = append(z.roots, s)
	z.loadT(s)
	z.tkRun(id)
}
func (z *normalizer) loadT(s string) {
	z.tc = []byte(s)
	z.tl = len(s)
	z.tpm, z.tbn, z.tsq, z.tdq = chLoad(s, 3)
}

type tkFrame struct {
	k              byte
	lo, hi, p, cur int
	buf            string
	has            bool
	pend           string
	ls             bool
	app            string
}

func (z *normalizer) TC(i int) string {
	if i >= 1 && i <= z.tl {
		return string(z.tc[i-1 : i])
	}
	return ""
}

const tkSpecial = "\\$`<>'\" \t\n;&|(){}"

func (z *normalizer) tkRun(id0 int) {
	R := z.roots[len(z.roots)-1]
	var fr []tkFrame
	K := byte('T')
	lo, hi, p, cur := 1, z.tl, 1, id0
	buf := ""
	has := false
	pend := ""
	ls := true
	_ = lo
	for {
		if p > hi {
			if K == 'T' && has {
				z.segFlushTok(cur, buf, pend)
			}
			if len(fr) == 0 {
				return
			}
			cb := buf
			f := fr[len(fr)-1]
			fr = fr[:len(fr)-1]
			K, lo, hi, p, cur, buf, has, pend, ls = f.k, f.lo, f.hi, f.p, f.cur, f.buf, f.has, f.pend, f.ls
			if f.app == "DQ" {
				buf = buf + cb
				has = true
			} else {
				buf = buf + f.app
				if K == 'T' {
					has = true
				}
			}
			continue
		}
		ch := z.TC(p)
		nx := ""
		if p < hi {
			nx = z.TC(p + 1)
		}

		if K == 'D' {
			if ch == "\\" && p < hi {
				buf += nx
				p += 2
				continue
			}
			if (ch == "$" && nx == "(") || ch == "`" {
				var a, j int
				if ch == "`" {
					a = p + 1
					j = z.tbn[a]
				} else {
					a = p + 2
					j = z.tpm[p+1]
				}
				if j == 0 || j > hi {
					j = hi + 1
				}
				z.nseg++
				sid := z.nseg
				z.subrec(cur, sid, a, j-1)
				fr = append(fr, tkFrame{K, lo, hi, j + 1, cur, buf, has, pend, ls, "@SUB@"})
				K = 'T'
				lo, hi, p, cur = a, j-1, a, sid
				buf, has, pend, ls = "", false, "", true
				continue
			}
			a := p
			p++
			for p <= hi && z.tc[p-1] != '\\' && z.tc[p-1] != '$' && z.tc[p-1] != '`' {
				p++
			}
			buf += R[a-1 : p-1]
			continue
		}

		if ch == "\\" && p < hi {
			if nx == "\n" {
				p += 2
				continue
			}
			buf += nx
			has = true
			p += 2
			continue
		}

		if ch == "$" && nx == "\"" {
			p++
			continue
		}
		if ch == "$" && nx == "'" {
			j := p + 2
			for j <= hi && z.tc[j-1] != '\'' {
				if z.tc[j-1] == '\\' && j < hi {
					j += 2
					continue
				}
				j++
			}
			z.acnul = false
			buf += z.ansiCDecode(awkSubstr(R, p+2, j-p-2))
			has = true
			p = j + 1
			if z.acnul {
				for p <= hi && !strings.ContainsRune(" \t\n;&|<>()", rune(z.tc[p-1])) {
					p++
				}
			}
			continue
		}

		if ch == "$" {
			if j := ifsLen(R, p, hi); j > 0 {
				if has && openBrace(buf) {
					buf += "@IFS@"
					p += j
					continue
				}
				if has {
					pend = z.segFlushTok(cur, buf, pend)
					buf = ""
					has = false
					ls = false
				}
				p += j
				continue
			}
		}

		if (ch == "$" && nx == "(") || ch == "`" || ((ch == "<" || ch == ">") && nx == "(") {
			var a, j int
			if ch == "`" {
				a = p + 1
				j = z.tbn[a]
			} else {
				a = p + 2
				j = z.tpm[p+1]
			}
			if j == 0 || j > hi {
				j = hi + 1
			}
			z.nseg++
			sid := z.nseg
			app := "@PSUB@"
			if ch == "$" || ch == "`" {
				z.subrec(cur, sid, a, j-1)
				app = "@SUB@"
			}
			fr = append(fr, tkFrame{K, lo, hi, j + 1, cur, buf, has, pend, ls, app})
			lo, hi, p, cur = a, j-1, a, sid
			buf, has, pend, ls = "", false, "", true
			continue
		}

		if ch == "'" {
			j := z.tsq[p+1]
			if j == 0 || j > hi {
				j = hi + 1
			}
			buf += awkSubstr(R, p+1, j-p-1)
			has = true
			p = j + 1
			continue
		}

		if ch == "\"" {
			j := z.tdq[p+1]
			if j == 0 || j > hi {
				j = hi + 1
			}
			fr = append(fr, tkFrame{K, lo, hi, j + 1, cur, buf, has, pend, ls, "DQ"})
			K = 'D'
			lo = p + 1
			hi = j - 1
			p = lo
			buf = ""
			continue
		}

		if ch == ">" || ch == "<" || (ch == "&" && nx == ">") {
			op := ""
			if has && isAllDigits(buf) {
				op = buf
				buf = ""
				has = false
			} else if has {
				z.segFlushTok(cur, buf, pend)
				pend = ""
				buf = ""
				has = false
				ls = false
			}
			op += ch
			p++
			if ch == "<" {
				for p <= hi && z.tc[p-1] == '<' {
					op += "<"
					p++
				}
			}
			for p <= hi && strings.ContainsRune(">&|0123456789", rune(z.tc[p-1])) {
				op += string(z.tc[p-1 : p])
				p++
			}
			if strings.HasSuffix(op, ">") && p <= hi && z.tc[p-1] == '!' {
				op += "!"
				p++
			}
			if reDupOp.MatchString(op) {
				pend = ""
				continue
			}
			pend = op
			continue
		}

		if isspacechar(ch) {
			if has {
				pend = z.segFlushTok(cur, buf, pend)
				buf = ""
				has = false
				ls = false
			}
			if ch == "\n" {
				z.nseg++
				cur = z.nseg
				pend = ""
				ls = true
			}
			p++
			continue
		}

		if ch == ";" || ch == "&" || ch == "|" || ch == "(" || ch == ")" ||
			(ch == "{" && !has && p < hi && (isspacechar(nx) || strings.Contains(";&|()", nx) && nx != "")) ||
			(ch == "}" && !has && ls && (p == hi || isspacechar(nx) || strings.Contains(";&|()", nx) && nx != "")) {
			if has {
				pend = z.segFlushTok(cur, buf, pend)
				buf = ""
				has = false
			}
			ls = true
			if ch == "{" || ch == "}" {
				p++
			} else {
				for p <= hi && strings.ContainsRune(";&|()", rune(z.tc[p-1])) {
					p++
				}
			}
			z.nseg++
			cur = z.nseg
			pend = ""
			continue
		}

		a := p
		p++
		for p <= hi && strings.IndexByte(tkSpecial, z.tc[p-1]) < 0 {
			p++
		}
		buf += R[a-1 : p-1]
		has = true
	}
}

func isAllDigits(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if !isDigit(s[i]) {
			return false
		}
	}
	return true
}

// ifs_len(R, p, hi)
func ifsLen(R string, p, hi int) int {
	l := hi - p + 1
	if l > 64 {
		l = 64
	}
	s := awkSubstr(R, p, l)
	if strings.HasPrefix(s, "$IFS") && (len(s) == 4 || !isWordChar(s[4])) {
		return 4
	}
	if m := reIfsBrace.FindStringIndex(s); m != nil {
		return m[1]
	}
	return 0
}

func (z *normalizer) segFlushTok(id int, t, pend string) string {
	if pend != "" {
		z.segRed(id, pend, t)
		return ""
	}
	z.segTokAppend(id, t)
	return ""
}

func isinterp(w string) bool   { return reIsinterp.MatchString(w) }
func iscodeflag(w string) bool { return reIscodeflag.MatchString(w) }
func fishglued(w string) string {
	if strings.HasPrefix(w, "--command=") {
		return w[10:]
	}
	if !reFishGlued.MatchString(w) {
		return ""
	}
	p := strings.IndexByte(w, 'c')
	return w[p+1:]
}
func isenvsplit(w string) bool { return reIsenvsplit.MatchString(w) }
func isenv(w string) bool      { return reIsenv.MatchString(w) }

func isbrace(t string) bool {
	if !reBraceClass.MatchString(t) {
		return false
	}
	p := strings.IndexByte(t, '{') + 1
	if p == 0 {
		return false
	}
	q := strings.IndexByte(t, '}') + 1
	if q <= p+1 {
		return false
	}
	mid := t[p : q-1]
	if !strings.Contains(mid, ",") {
		return false
	}
	if strings.Contains(mid, "{") {
		return false
	}
	if strings.Contains(t[q:], "{") {
		return false
	}
	if strings.Contains(t[:p-1], "}") {
		return false
	}
	return true
}
func openBrace(b string) bool {
	d := 0
	for i := 1; i <= len(b); i++ {
		c := b[i-1]
		// substr(b, i - 1, 1) with i == 1 is BWK's substr(b, 0, 1): the first char
		var prev byte
		if i == 1 {
			prev = b[0]
		} else {
			prev = b[i-2]
		}
		if c == '{' && prev != '$' {
			d++
		} else if c == '}' && d > 0 {
			d--
		}
	}
	return d > 0
}
func addw(w string, nw []string) []string {
	for _, pc := range strings.Split(w, "@IFS@") {
		if pc != "" {
			nw = append(nw, pc)
		}
	}
	return nw
}

func (z *normalizer) segExpandBraces() {
	for i6 := 1; i6 <= z.nseg; i6++ {
		n6 := z.segN(i6)
		if n6 == 0 {
			continue
		}
		s := z.segs[i6]
		var nw []string
		ch6 := false
		for k6 := 1; k6 <= n6; k6++ {
			t6 := s.tok(k6)
			if !isbrace(t6) {
				if !strings.Contains(t6, "@IFS@") {
					nw = append(nw, t6)
					continue
				}
				ch6 = true
				nw = addw(t6, nw)
				continue
			}
			p6 := strings.IndexByte(t6, '{') + 1
			q6 := strings.IndexByte(t6, '}') + 1
			pre := t6[:p6-1]
			mid := t6[p6 : q6-1]
			suf := t6[q6:]
			parts := strings.Split(mid, ",")
			ch6 = true
			for _, pt := range parts {
				if pre+pt+suf != "" {
					nw = addw(pre+pt+suf, nw)
				}
			}
		}
		if ch6 {
			for k6 := 1; k6 <= len(nw); k6++ {
				s.setTok(k6, nw[k6-1])
			}
			s.n = len(nw)
		}
	}
}

func isexecprim(w string) bool    { return w == "-exec" || w == "-execdir" || w == "-ok" || w == "-okdir" }
func isfindvalprim(w string) bool { return reFindValPrim.MatchString(w) }
func isnameprim(w string) bool {
	return inSet(w, "-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename")
}
func isunivpat(p string) bool { return p == "*" || p == ".*" || p == "?*" || p == "**" || p == "" }
func substBrace(t, ph string) string {
	if !strings.Contains(t, "{}") {
		return t
	}
	return strings.ReplaceAll(t, "{}", ph)
}
func sane(t string) string {
	if !strings.ContainsAny(t, "\n\r") {
		return t
	}
	b := []byte(t)
	for i := range b {
		if b[i] == '\n' || b[i] == '\r' {
			b[i] = ' '
		}
	}
	return string(b)
}

func (z *normalizer) segExpandFind() {
	nfex := 0
	for i5 := 1; i5 <= z.nseg && nfex < 8192; i5++ {
		if z.segN(i5) == 0 {
			continue
		}
		t5 := z.segcOf[i5]
		if k := strings.LastIndexByte(t5, '/'); k >= 0 {
			t5 = t5[k+1:]
		}
		if lowerASCII(t5) != "find" {
			continue
		}
		s := z.segs[i5]
		var roots []string
		rseen := map[string]bool{}
		k5 := z.segiOf[i5] + 1
		for k5 <= s.n {
			t5 = s.tok(k5)
			if t5 == "-f" {
				if k5 < s.n && !rseen[s.tok(k5+1)] {
					rseen[s.tok(k5+1)] = true
					roots = append(roots, s.tok(k5+1))
				}
				k5 += 2
				continue
			}
			if t5 == "-D" {
				k5 += 2
				continue
			}
			if reFindLeadOpt.MatchString(t5) || reFindO.MatchString(t5) {
				k5++
				continue
			}
			if t5 == "--" {
				k5++
				break
			}
			break
		}
		for k5 <= s.n {
			t5 = s.tok(k5)
			if strings.HasPrefix(t5, "-") || t5 == "(" || t5 == ")" || t5 == "!" {
				break
			}
			if !rseen[t5] {
				rseen[t5] = true
				roots = append(roots, t5)
			}
			k5++
		}
		if len(roots) == 0 {
			roots = append(roots, ".")
		}
		var pats []string
		for k5 = z.segiOf[i5] + 1; k5 < s.n; k5++ {
			if isnameprim(s.tok(k5)) && !isunivpat(s.tok(k5+1)) {
				pats = append(pats, s.tok(k5+1))
			}
		}
		if len(pats) == 0 {
			pats = append(pats, "")
		}
		k5 = z.segiOf[i5] + 1
		for k5 <= s.n {
			if isfindvalprim(s.tok(k5)) {
				k5 += 2
				continue
			}
			if !isexecprim(s.tok(k5)) {
				k5++
				continue
			}
			var cargv []string
			k5++
			for k5 <= s.n {
				t5 = s.tok(k5)
				if t5 == ";" || t5 == "+" {
					k5++
					break
				}
				cargv = append(cargv, t5)
				k5++
			}
			argc := len(cargv)
			if argc == 0 {
				continue
			}
			hit5 := false
			phpos := "none"
			for j5 := 1; j5 <= argc; j5++ {
				if strings.Contains(cargv[j5-1], "{}") {
					hit5 = true
					phpos = "last"
					for n5 := j5 + 1; n5 <= argc; n5++ {
						if !strings.HasPrefix(cargv[n5-1], "-") {
							phpos = "mid"
						}
					}
				}
			}
			for m5 := 1; m5 <= len(roots) && nfex < 8192; m5++ {
				if roots[m5-1] == "" {
					continue
				}
				for p5 := 1; p5 <= len(pats) && nfex < 8192; p5++ {
					pat := pats[p5-1]
					var ph string
					if pat == "" {
						ph = roots[m5-1] + "/"
					} else if pat[0] == '/' || pat[0] == '~' {
						ph = pat
					} else {
						ph = roots[m5-1] + "/" + pat
					}
					kid := 0
					if z.nseg < 256 {
						z.nseg++
						kid = z.nseg
					}
					line := ""
					ccmd := cargv[0]
					if k := strings.LastIndexByte(ccmd, '/'); k >= 0 {
						ccmd = ccmd[k+1:]
					}
					for j5 := 1; j5 <= argc; j5++ {
						t5 = cargv[j5-1]
						if hit5 {
							t5 = substBrace(cargv[j5-1], ph)
						}
						if kid != 0 {
							z.segTokAppend(kid, t5)
						}
						if j5 > 1 && ismsgflag2(cargv[j5-2], ccmd) {
							continue
						}
						if line == "" {
							line = t5
						} else {
							line = line + " " + t5
						}
					}
					if issink(ccmd) {
						line = ""
					}
					if kid != 0 {
						z.out.WriteString("SEGF:" + strconv.Itoa(kid) + ":" + strconv.Itoa(i5) + ":" + phpos + ":" + sane(roots[m5-1]) + "\n")
					}
					if line != "" {
						z.out.WriteString("FEXEC:" + sane(line) + "\n")
						nfex++
					}
					if !hit5 {
						break
					}
				}
				if !hit5 {
					break
				}
			}
		}
	}
}

func (z *normalizer) segExpandInterpreters() {
	limit := z.nseg + 256
	n0 := z.nseg
	for i3 := 1; i3 <= z.nseg && z.nseg < limit; i3++ {
		if z.segN(i3) == 0 {
			continue
		}
		if i3 > n0 {
			z.segResolve1(i3)
		}
		if z.segcOf[i3] == "eval" {
			arg := z.evalBody(i3)
			if arg == "" {
				continue
			}
			z.nseg++
			first := z.nseg
			z.tokenize(arg, z.nseg)
			for q3 := first; q3 <= z.nseg; q3++ {
				z.evs[q3] = true
			}
			continue
		}
		if z.segcOf[i3] == "trap" {
			arg := z.trapBody(i3)
			if arg == "" || arg == "@SUB@" || arg == "@PSUB@" {
				continue
			}
			z.nseg++
			first := z.nseg
			z.tokenize(arg, z.nseg)
			for q3 := first; q3 <= z.nseg; q3++ {
				z.evs[q3] = true
			}
			continue
		}
		s := z.segs[i3]
		envseg := false
		for k3 := 1; k3 <= s.n; k3++ {
			if isenv(s.tok(k3)) {
				envseg = true
				break
			}
		}
		if !isinterp(z.segcOf[i3]) && !envseg {
			continue
		}
		for k3 := 1; k3 <= s.n; k3++ {
			w := s.tok(k3)
			var arg string
			if envseg && isenvsplit(w) {
				if strings.HasPrefix(w, "--split-string=") {
					arg = w[15:]
				} else {
					arg = s.tok(k3 + 1)
				}
			} else if !envseg && iscodeflag(w) {
				arg = s.tok(k3 + 1)
			} else if !envseg && reFishCmd.MatchString(z.segcOf[i3]) && fishglued(w) != "" {
				arg = fishglued(w)
			} else {
				continue
			}
			if arg == "" || arg == "@SUB@" || arg == "@PSUB@" {
				continue
			}
			z.nseg++
			first := z.nseg
			z.tokenize(arg, z.nseg)
			for q3 := first; q3 <= z.nseg; q3++ {
				z.ibs[q3] = true
			}
			if z.evs[i3] {
				for q3 := first; q3 <= z.nseg; q3++ {
					z.evs[q3] = true
				}
			}
			break
		}
	}
}

func (z *normalizer) trapBody(id int) string {
	k := z.segiOf[id] + 1
	if z.segTok(id, k) == "--" {
		k++
	}
	if k >= z.segN(id) {
		return ""
	}
	t := z.segTok(id, k)
	if t == "-" || reDashLetters.MatchString(t) || isAllDigits(t) {
		return ""
	}
	return t
}

func (z *normalizer) evalBody(id int) string {
	s := z.seg(id)
	ns := 0
	for k := 1; k <= s.n; k++ {
		ns += strings.Count(s.tok(k), "@SUB@")
	}
	nr := 0
	for k := 1; k <= s.rn; k++ {
		if strings.Contains(s.rtg[k-1], "@SUB@") {
			nr++
		}
	}
	subok := nr == 0 && ns == z.subN[id]
	var o strings.Builder
	first := true
	ns = 0
	for k := 1; k <= s.n; k++ {
		t := s.tok(k)
		sb := ""
		for {
			p := strings.Index(t, "@SUB@")
			if p < 0 {
				break
			}
			ns++
			b := ""
			if subok {
				b = z.subbody(z.subOf[[2]int{id, ns}])
			}
			rep := "@SUB@"
			if reEvalEcho.MatchString(b) {
				rep = substValue(b)
			}
			sb += t[:p] + rep
			t = t[p+5:]
		}
		sb += t
		if k <= z.segiOf[id] {
			continue
		}
		if !first {
			o.WriteString(" ")
		}
		o.WriteString(sb)
		first = false
	}
	ostr := o.String()
	t := strings.ReplaceAll(strings.ReplaceAll(ostr, "@PSUB@", ""), "@SUB@", "")
	if reEvalWord.MatchString(t) {
		return ostr
	}
	return ""
}

func (z *normalizer) segResolve() {
	for i4 := 1; i4 <= z.nseg; i4++ {
		z.segResolve1(i4)
	}
}
func (z *normalizer) segResolve1(i4 int) {
	z.segcOf[i4] = ""
	z.segiOf[i4] = 1
	if z.segN(i4) == 0 {
		return
	}
	s := z.segs[i4]
	idx := 1
	c := ""
	lastwrap := ""
	z.posleft = 0
	for idx <= s.n {
		w := s.tok(idx)
		if isassign(w) {
			idx++
			continue
		}
		if iswrapper(w) {
			lastwrap = w
			z.posleft = poswrap(w)
			idx++
			continue
		}
		if c == "" && isreserved(w) {
			idx++
			continue
		}
		if c == "" && z.posleft > 0 && !strings.HasPrefix(w, "-") {
			z.posleft--
			idx++
			continue
		}
		if c == "" && strings.HasPrefix(w, "-") {
			if valflag(lastwrap, w) {
				idx += 2
			} else {
				idx++
			}
			continue
		}
		if c == "" && lastwrap != "" && isAllDigits(w) {
			idx++
			continue
		}
		c = w
		break
	}
	if c == "" && !isassign(s.tok(1)) {
		c = s.tok(1)
		idx = 1
	}
	z.segcOf[i4] = c
	z.segiOf[i4] = idx
}

func (z *normalizer) segEmit() {
	for i2 := 1; i2 <= z.nseg; i2++ {
		s := z.segs[i2]
		if s == nil || (s.n == 0 && s.rn == 0) {
			continue
		}
		raw1 := ""
		if s.n > 0 {
			raw1 = s.tok(1)
		}
		c := z.segcOf[i2]
		idx := z.segiOf[i2]
		ids := strconv.Itoa(i2)
		if raw1 != "" {
			z.out.WriteString("SEGW:" + ids + ":" + sane(raw1) + "\n")
		}
		if z.evs[i2] {
			z.out.WriteString("SEGE:" + ids + ":\n")
		}
		if z.ibs[i2] {
			z.out.WriteString("SEGI:" + ids + ":\n")
		}
		if c != "" {
			z.out.WriteString("SEGC:" + ids + ":" + sane(c) + "\n")
		}
		for k2 := idx + 1; k2 <= s.n; k2++ {
			z.out.WriteString("SEGA:" + ids + ":" + sane(s.tok(k2)) + "\n")
		}
		for k2 := 1; k2 <= s.rn; k2++ {
			z.out.WriteString("SEGR:" + ids + ":" + sane(s.rop[k2-1]) + ":" + sane(s.rtg[k2-1]) + "\n")
		}
	}
}

func neutralize(s string) string {
	if !strings.ContainsAny(s, "|;&<>") {
		return s
	}
	b := []byte(s)
	for i := range b {
		switch b[i] {
		case '|', ';', '&', '<', '>':
			b[i] = '_'
		}
	}
	return string(b)
}

// gsub(/\$\([^)]*\)/, " ", x); gsub(/`[^`]*`/, " ", x)
func dropInlineSubs(x string) string {
	if strings.Contains(x, "$(") {
		x = reDollarParen.ReplaceAllString(x, " ")
	}
	if strings.Contains(x, "`") {
		x = reBacktickPair.ReplaceAllString(x, " ")
	}
	return x
}

const mainSpecial = "\n \t;&|\\$<>`'\""

// normalizeAwk runs the program over its whole input, records split on \003 as RS = "\003" does.
func normalizeAwk(input string) string {
	var out strings.Builder
	if input == "" {
		return ""
	}
	recs := strings.Split(input, "\003")
	if strings.HasSuffix(input, "\003") {
		recs = recs[:len(recs)-1]
	}
	for _, r := range recs {
		z := &normalizer{}
		z.record(r)
		out.WriteString(z.out.String())
	}
	return out.String()
}

func (z *normalizer) record(rec string) {
	cmd := stripComments(rec)
	n := len(cmd)
	var data, code, expd, valu strings.Builder
	z.segs = map[int]*nseg{}
	z.segcOf = map[int]string{}
	z.segiOf = map[int]int{}
	z.subR, z.subA, z.subZ = map[int]int{}, map[int]int{}, map[int]int{}
	z.roots = nil
	z.subOf = map[[2]int]int{}
	z.subN = map[int]int{}
	z.evs, z.ibs = map[int]bool{}, map[int]bool{}
	z.nseg = 1
	segFirst, prevTok, curTok := "", "", ""
	z.loadT(cmd)
	z.roots = append(z.roots, cmd)
	z.subbytes = 0
	z.submax = 2*n + 65536
	z.bail = false
	z.subs = nil
	TC := func(i int) string { return z.TC(i) }
	tpm, tbn := z.tpm, z.tbn

	i := 1
	for i <= n {
		c := TC(i)
		if c == "\n" {
			segFirst, prevTok, curTok = "", "", ""
		} else if isspacechar(c) {
			if curTok != "" {
				if segFirst == "" {
					segFirst = curTok
				}
				prevTok = curTok
				curTok = ""
			}
		} else if c == ";" || c == "&" || c == "|" {
			if curTok != "" && segFirst == "" {
				segFirst = curTok
			}
			segFirst, prevTok, curTok = "", "", ""
		}

		if c == "\\" && i < n {
			nxt := TC(i + 1)
			if nxt == "\n" {
				i += 2
				continue
			}
			data.WriteString(nxt)
			code.WriteString(nxt)
			expd.WriteString(nxt)
			valu.WriteString(nxt)
			curTok += nxt
			i += 2
			continue
		}
		if c == "$" && TC(i+1) == "\"" {
			i++
			continue
		}
		if c == "$" && TC(i+1) == "'" {
			j := i + 2
			for j <= n && TC(j) != "'" {
				if TC(j) == "\\" && j < n {
					j += 2
					continue
				}
				j++
			}
			z.acnul = false
			dec := z.ansiCDecode(awkSubstr(cmd, i+2, j-i-2))
			data.WriteString(dec)
			code.WriteString(dec)
			expd.WriteString(dec)
			valu.WriteString(dec)
			curTok += dec
			i = j + 1
			if z.acnul {
				for i <= n && !strings.Contains(" \t\n;&|<>()", TC(i)) {
					i++
				}
			}
			continue
		}
		if c == "$" && TC(i+1) == "(" {
			j := tpm[i+1]
			if j == 0 {
				j = n + 1
			}
			body := awkSubstr(cmd, i+2, j-i-2)
			z.subs = append(z.subs, body)
			z.subbytes += len(body)
			z.extractSubs(body)
			if z.bail {
				break
			}
			pad := " "
			if (i > 1 && isWordCharS(TC(i-1))) || (j < n && isWordCharS(TC(j+1))) {
				pad = ""
			}
			data.WriteString(pad)
			code.WriteString(pad)
			ib := removeQuotes(body)
			expd.WriteString(" $( " + ib + " ) ")
			valu.WriteString(substValue(ib))
			i = j + 1
			continue
		}
		if (c == "<" || c == ">") && TC(i+1) == "(" {
			j := tpm[i+1]
			if j == 0 {
				j = n + 1
			}
			body := awkSubstr(cmd, i+2, j-i-2)
			z.subs = append(z.subs, body)
			piece := c + "( " + body + " )"
			data.WriteString(piece)
			code.WriteString(piece)
			expd.WriteString(piece)
			valu.WriteString(piece)
			i = j + 1
			continue
		}
		if c == "`" {
			j := tbn[i+1]
			if j == 0 {
				j = n + 1
			}
			body := awkSubstr(cmd, i+1, j-i-1)
			z.subs = append(z.subs, body)
			valu.WriteString(substValue(body))
			pad := " "
			if (i > 1 && isWordCharS(TC(i-1))) || (j < n && isWordCharS(TC(j+1))) {
				pad = ""
			}
			data.WriteString(pad)
			code.WriteString(pad)
			ib := removeQuotes(body)
			expd.WriteString(" $( " + ib + " ) ")
			valu.WriteString(substValue(ib))
			i = j + 1
			continue
		}
		if c == "'" || c == "\"" {
			qch := c
			j := i + 1
			var body strings.Builder
			for j <= n {
				cj := TC(j)
				if cj == "\\" && qch == "\"" && j < n {
					if TC(j+1) == "$" {
						body.WriteString("\002")
						j += 2
						continue
					}
					body.WriteString(TC(j + 1))
					j += 2
					continue
				}
				if cj == qch {
					break
				}
				a := j
				j++
				for j <= n && TC(j) != qch && (qch == "'" || TC(j) != "\\") {
					j++
				}
				body.WriteString(cmd[a-1 : j-1])
			}
			bodyS := body.String()
			if qch == "\"" {
				z.extractSubs(bodyS)
				if z.bail {
					break
				}
			}
			clean := strings.ReplaceAll(bodyS, "\002", "$")
			before := " "
			if i > 1 {
				before = TC(i - 1)
			}
			after := " "
			if j < n {
				after = TC(j + 1)
			}
			adjacent := (!isspacechar(before) && before != "|" && before != ";" && before != "&" && before != ">" && before != "<") ||
				(!isspacechar(after) && after != "|" && after != ";" && after != "&")
			drop := false
			redirctx := isredir(prevTok) || reCurTokRedir.MatchString(curTok) || strings.HasSuffix(curTok, "<")
			if !adjacent && !redirctx && (issink(segFirst) || ismsgflag2(prevTok, segFirst)) {
				drop = true
			}
			cc := dropInlineSubs(clean)
			code.WriteString(cc)
			if !drop {
				data.WriteString(neutralize(cc))
			}
			expd.WriteString(neutralize(clean))
			valu.WriteString(neutralize(valuOf(clean)))
			curTok += clean
			i = j + 1
			continue
		}
		if !strings.Contains(mainSpecial, c) {
			a := i
			i++
			for i <= n && strings.IndexByte(mainSpecial, cmd[i-1]) < 0 {
				i++
			}
			c = cmd[a-1 : i-1]
			data.WriteString(c)
			code.WriteString(c)
			expd.WriteString(c)
			valu.WriteString(c)
			curTok += c
			continue
		}
		data.WriteString(c)
		code.WriteString(c)
		expd.WriteString(c)
		valu.WriteString(c)
		if !isspacechar(c) && c != ";" && c != "&" && c != "|" {
			curTok += c
		}
		i++
	}
	if z.bail {
		return
	}
	nl := func(s string) string { return strings.ReplaceAll(s, "\n", " ; ") }
	z.out.WriteString("DATA:" + nl(data.String()) + "\n")
	z.out.WriteString("CODE:" + nl(code.String()) + "\n")
	for _, s3 := range z.subs {
		z.out.WriteString("SUB:" + removeQuotes(nl(s3)) + "\n")
	}
	if len(z.subs) > 0 {
		z.out.WriteString("EXPD:" + nl(expd.String()) + "\n")
		z.out.WriteString("VALU:" + nl(valu.String()) + "\n")
	}
	z.roots = z.roots[:1]
	z.loadT(cmd)
	z.tkRun(1)
	z.segExpandBraces()
	z.segResolve()
	z.segExpandFind()
	z.segResolve()
	z.segExpandInterpreters()
	z.segExpandBraces()
	z.segResolve()
	z.segEmit()
}

func isWordCharS(c string) bool { return len(c) == 1 && isWordChar(c[0]) }
