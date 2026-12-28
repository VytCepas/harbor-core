package main

// rules-tail.go: bin/admission-bash.sh lines 1797-1984 (the cd bridges, the gcloud store, the cd-cfg fold, B5 and
// the argv-blind backstop), with the library's cd-chain folds they call.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

func lowerASCII(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'A' && c <= 'Z' {
			b[i] = c + 32
		}
	}
	return string(b)
}

func sortStrings(a []string) {
	for i := 1; i < len(a); i++ {
		for j := i; j > 0 && a[j] < a[j-1]; j-- {
			a[j], a[j-1] = a[j-1], a[j]
		}
	}
}

func basenameAwk(w string) string { // sub(/.*\//, "", w)
	if k := strings.LastIndexByte(w, '/'); k >= 0 {
		return w[k+1:]
	}
	return w
}

var (
	reTildeClaude = regexp.MustCompile(`^~[A-Za-z_][A-Za-z0-9_.-]*/\.claude(/|$)`)
	reCdFlagQ     = regexp.MustCompile(`^-[LPenqs@]+$`)
	reAssignName  = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)
	reVarRef      = regexp.MustCompile(`^[$]([{][A-Za-z_][A-Za-z0-9_]*[}]|[A-Za-z_][A-Za-z0-9_]*)`)
	reCdUnknown   = regexp.MustCompile("[$`*?\\[]")
	reDollarBT    = regexp.MustCompile("[$`]")
	reDotDotComp  = regexp.MustCompile(`(^|/)\.\.(/|$)`)
	reAwkSpace    = regexp.MustCompile(`[ \t\n\v\f\r]`)
	reFlatChars   = regexp.MustCompile("[ \t\n\v\f\r;&|<>()`]")
	reDeclWord    = regexp.MustCompile(`^(export|declare|typeset|local|readonly)$`)
)

func init() { reVarRef.Longest() }

// awkSplitSlash: split(p, a, "/") — zero fields for "".
func awkSplitSlash(p string) []string {
	if p == "" {
		return nil
	}
	return strings.Split(p, "/")
}

func climbs(p string) bool {
	d := 0
	for _, a := range awkSplitSlash(p) {
		if a == "" || a == "." {
			continue
		}
		if a == ".." {
			d--
			if d < 0 {
				return true
			}
			continue
		}
		d++
	}
	return false
}

type segRows struct {
	max int
	C   map[int]string
	W   map[int]string
	A   map[int][]string
	RO  map[int][]string
	RX  map[int][]string
}

// floor_seg_cd_fold <dir>… [+<subtree>…]
func (g *guard) segCdFold(dirs []string) string {
	if g.segs == "" || len(dirs) == 0 {
		return ""
	}
	if !(strings.Contains(g.segs, "cd") || strings.Contains(g.segs, "pushd") || strings.Contains(g.segs, "popd")) {
		return ""
	}
	home := awkV(g.home)
	var D, LD, SD, LSD []string
	for _, d := range dirs {
		d = strings.TrimRight(d, "/")
		if d == "" {
			d = "/"
		}
		if strings.HasPrefix(d, "+") {
			SD = append(SD, d[1:])
			LSD = append(LSD, lowerASCII(d[1:]))
		} else {
			D = append(D, d)
			LD = append(LD, lowerASCII(d))
		}
	}
	R := segRows{C: map[int]string{}, W: map[int]string{}, A: map[int][]string{}, RO: map[int][]string{}, RX: map[int][]string{}}
	homeset := false
	for _, l := range g.segLines() {
		if len(l) < 5 || !strings.HasPrefix(l, "SEG") || !strings.ContainsRune("CWAR", rune(l[3])) || l[4] != ':' {
			continue
		}
		tg := l[3:4]
		s := l[5:]
		id := s
		if k := strings.IndexByte(id, ':'); k >= 0 {
			id = id[:k]
		}
		idn := awkNum(id)
		v := reRgDigitsColon.ReplaceAllString(s, "")
		if idn > R.max {
			R.max = idn
		}
		if strings.HasPrefix(v, "HOME=") {
			homeset = true
		}
		switch tg {
		case "C":
			R.C[idn] = v
		case "W":
			R.W[idn] = v
		case "A":
			R.A[idn] = append(R.A[idn], v)
		default:
			o, t := v, v
			if k := strings.IndexByte(v, ':'); k >= 0 {
				o = v[:k]
				t = v[k+1:]
			}
			R.RO[idn] = append(R.RO[idn], o)
			R.RX[idn] = append(R.RX[idn], t)
		}
	}
	if len(D) == 0 {
		return ""
	}
	home = awkNorm(home)
	var SA, LSS []string
	for _, d := range D {
		if !strings.HasPrefix(d, "/") {
			continue
		}
		P := awkSplitSlash(d)
		n := len(P)
		for j := 2; j <= n; j++ {
			a := ""
			for q := 2; q < j; q++ {
				a += "/" + P[q-1]
			}
			if a == "" {
				a = "/"
			}
			sfx := P[j-1]
			for q := j + 1; q <= n; q++ {
				sfx += "/" + P[q-1]
			}
			if sfx != "" {
				SA = append(SA, a)
				LSS = append(LSS, lowerASCII(sfx))
			}
		}
	}
	VN := map[string][]string{}
	addvar := func(a string) {
		n := a
		if k := strings.IndexByte(n, '='); k >= 0 {
			n = n[:k]
		}
		VN[n] = append(VN[n], awkSubstr2(a, len(n)+2))
	}
	for k := 1; k <= R.max; k++ {
		b := basenameAwk(R.C[k])
		if R.C[k] == "" && reAssignName.MatchString(R.W[k]) {
			addvar(R.W[k])
		} else if reDeclWord.MatchString(b) {
			for _, a := range R.A[k] {
				if reAssignName.MatchString(a) {
					addvar(a)
				}
			}
		}
	}
	inD := func(p string, ci bool) bool {
		q := p
		if ci {
			q = lowerASCII(p)
		}
		for i := range D {
			d := D[i]
			if ci {
				d = LD[i]
			}
			if q == d || strings.HasPrefix(q, d+"/") {
				return true
			}
		}
		return reTildeClaude.MatchString(q)
	}
	inS := func(p string) bool {
		q := lowerASCII(p)
		for _, s := range LSD {
			if q == s || strings.HasPrefix(q, s+"/") {
				return true
			}
		}
		return false
	}
	lands := func(c, r string) bool { return inS(r) || (inD(r, true) && !(inD(c, false) && !inS(c))) }
	near := func(p string) bool {
		if p == "/" || strings.HasPrefix(p, "~") {
			return true
		}
		q := lowerASCII(p)
		for _, d := range LD {
			if strings.HasPrefix(d+"/", q+"/") || strings.HasPrefix(q, d+"/") {
				return true
			}
		}
		for _, d := range LSD {
			if strings.HasPrefix(d+"/", q+"/") || strings.HasPrefix(q, d+"/") {
				return true
			}
		}
		return false
	}
	var CL []string
	var NEAR []bool
	HAS := map[string]bool{}
	dirty := false
	addc := func(p string) {
		if p == "" || HAS[p] {
			return
		}
		if len(CL) >= 64 {
			dirty = true
			return
		}
		HAS[p] = true
		CL = append(CL, p)
		NEAR = append(NEAR, near(p))
	}
	var cdto func(t string, depth int)
	cdto = func(t string, depth int) {
		if t == "~" || t == "$HOME" || t == "${HOME}" {
			addc(home)
			if homeset {
				dirty = true
			}
			return
		}
		if awkSubstr(t, 1, 2) == "~/" {
			addc(awkNorm(home + awkSubstr2(t, 2)))
			if homeset {
				dirty = true
			}
			return
		}
		if awkSubstr(t, 1, 6) == "$HOME/" {
			addc(awkNorm(home + awkSubstr2(t, 6)))
			if homeset {
				dirty = true
			}
			return
		}
		if awkSubstr(t, 1, 8) == "${HOME}/" {
			addc(awkNorm(home + awkSubstr2(t, 8)))
			if homeset {
				dirty = true
			}
			return
		}
		if depth == 0 {
			if m := reVarRef.FindStringIndex(t); m != nil {
				rl := m[1]
				name := strings.NewReplacer("{", "", "}", "").Replace(t[1:rl])
				rest := t[rl:]
				vs, ok := VN[name]
				if (rest != "" && rest[0] != '/') || !ok {
					dirty = true
					return
				}
				for _, v := range vs {
					cdto(v+rest, 1)
				}
				return
			}
		}
		if reCdUnknown.MatchString(t) || strings.Contains(t, "@SUB@") || strings.Contains(t, "@PSUB@") {
			dirty = true
			return
		}
		if strings.HasPrefix(t, "/") || reTildeU.MatchString(t) {
			addc(awkNorm(t))
			return
		}
		if strings.HasPrefix(t, "~") {
			dirty = true
			return
		}
		if climbs(t) {
			dirty = true
		}
		m := len(CL)
		for i := 0; i < m; i++ {
			addc(awkNorm(CL[i] + "/" + t))
		}
	}
	work := 0
	tokfold := func(t, op string) string {
		if op == "<<" || op == "<<<" {
			return ""
		}
		pre, p := "", t
		if strings.HasPrefix(p, "-") {
			i := strings.IndexByte(p, '=')
			if i < 0 {
				return ""
			}
			pre = p[:i+1]
			p = p[i+1:]
		} else if m := reAssignName.FindStringIndex(p); m != nil {
			pre = p[:m[1]]
			p = p[m[1]:]
		}
		if p == "" || p == "-" || reAwkSpace.MatchString(p) {
			return ""
		}
		switch p[0] {
		case '/', '~', '&', '$', '@', '`':
			return ""
		}
		if (reDollarBT.MatchString(p) || strings.Contains(p, "@SUB@") || strings.Contains(p, "@PSUB@")) && reDotDotComp.MatchString(p) {
			return ""
		}
		cl := climbs(p)
		for i := 0; i < len(CL) && work < 8000; i++ {
			if !cl && !NEAR[i] {
				continue
			}
			work++
			r := awkNorm(CL[i] + "/" + p)
			if lands(CL[i], r) {
				return pre + r
			}
		}
		if work >= 8000 {
			dirty = true
		}
		if dirty {
			s := awkNorm(p)
			q := lowerASCII(s)
			for i := range LSS {
				if q == LSS[i] || strings.HasPrefix(q, LSS[i]+"/") {
					return pre + awkNorm(SA[i]+"/"+s)
				}
			}
		}
		return ""
	}
	flat := func(s string) string { return reFlatChars.ReplaceAllString(s, "_") }
	var out strings.Builder
	nout := 0
	for k := 1; k <= R.max; k++ {
		w := R.C[k]
		b := basenameAwk(w)
		if b == "popd" {
			dirty = true
			continue
		}
		if b == "cd" || b == "pushd" {
			tt, got := "", false
			for _, a := range R.A[k] {
				if a == "--" || reCdFlagQ.MatchString(a) {
					continue
				}
				tt, got = a, true
				break
			}
			if !got {
				if b == "cd" {
					cdto("~", 0)
				} else {
					dirty = true
				}
			} else if tt == "-" || reCdRot.MatchString(tt) {
				dirty = true
			} else {
				cdto(tt, 0)
			}
			continue
		}
		if len(CL) == 0 && !dirty {
			continue
		}
		if w == "" && len(R.RO[k]) == 0 {
			continue
		}
		hit := false
		NA := make([]string, len(R.A[k]))
		for j, a := range R.A[k] {
			r := tokfold(a, "")
			if r != "" {
				NA[j] = r
				hit = true
			} else {
				NA[j] = a
			}
		}
		NT := make([]string, len(R.RX[k]))
		for j, x := range R.RX[k] {
			r := tokfold(x, R.RO[k][j])
			if r != "" {
				NT[j] = r
				hit = true
			} else {
				NT[j] = x
			}
		}
		if !hit {
			continue
		}
		nout++
		id := strconv.Itoa(R.max + nout)
		line := ""
		if w != "" {
			line = flat(w)
		}
		for _, a := range NA {
			line += " " + flat(a)
		}
		for j, o := range R.RO[k] {
			if o != "<<" && o != "<<<" {
				line += " " + o + " " + flat(NT[j])
			}
		}
		out.WriteString("FOLD:" + line + "\n")
		if w != "" {
			out.WriteString("SEGC:" + id + ":" + w + "\n")
		}
		for _, a := range NA {
			out.WriteString("SEGA:" + id + ":" + a + "\n")
		}
		for j, o := range R.RO[k] {
			out.WriteString("SEGR:" + id + ":" + o + ":" + NT[j] + "\n")
		}
	}
	return out.String()
}

// the C/A rows the two sibling folds read (floor_seg_cwd_under, floor_seg_operand_under)
func (g *guard) segCA() (map[int]string, map[int][]string, int) {
	C := map[int]string{}
	A := map[int][]string{}
	max := 0
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			n := l[5:]
			if k := strings.IndexByte(n, ':'); k >= 0 {
				n = n[:k]
			}
			v := reSncPfx.ReplaceAllString(l, "")
			C[awkNum(n)] = v
			if awkNum(n) > max {
				max = awkNum(n)
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			n := l[5:]
			if k := strings.IndexByte(n, ':'); k >= 0 {
				n = n[:k]
			}
			v := reSegaPfx.ReplaceAllString(l, "")
			A[awkNum(n)] = append(A[awkNum(n)], v)
			if awkNum(n) > max {
				max = awkNum(n)
			}
		}
	}
	return C, A, max
}

// split(A[k], ar, "\n") over "\n"-prefixed accumulation: a leading empty field, skipped by every caller.
func cdTarget(args []string) (string, bool) {
	for _, a := range args {
		if a == "" || a == "--" {
			continue
		}
		if reCdFlag.MatchString(a) {
			continue
		}
		return a, true
	}
	return "", false
}

// floor_seg_cwd_under <dir>…
func (g *guard) segCwdUnder(dirs ...string) bool {
	if g.segs == "" || len(dirs) == 0 {
		return false
	}
	if !(strings.Contains(g.segs, "cd") || strings.Contains(g.segs, "pushd")) {
		return false
	}
	home := awkV(g.home)
	var D []string
	for _, d := range dirs {
		d = strings.TrimRight(d, "/")
		if d != "" {
			D = append(D, d)
		}
	}
	C, A, max := g.segCA()
	if len(D) == 0 {
		return false
	}
	inside := func(p string) bool {
		for _, d := range D {
			if p == d || strings.HasPrefix(p, d+"/") {
				return true
			}
		}
		return reTildeClaude.MatchString(p)
	}
	cwd := ""
	for k := 1; k <= max; k++ {
		w := C[k]
		if w == "" {
			continue
		}
		w = basenameAwk(w)
		if w == "popd" {
			cwd = ""
			continue
		}
		if w != "cd" && w != "pushd" {
			continue
		}
		t, got := cdTarget(A[k])
		if !got {
			if w == "cd" {
				cwd = home
			} else {
				cwd = ""
			}
		} else if t == "-" || reCdRot.MatchString(t) {
			cwd = ""
		} else {
			cwd = awkResolve(t, cwd, home)
		}
		if cwd != "" && inside(cwd) {
			return true
		}
	}
	return false
}

// floor_seg_operand_under [--dest-only] <verb-ERE> <dir>…
func (g *guard) segOperandUnder(destOnly bool, verb string, dirs ...string) bool {
	if g.segs == "" || len(dirs) < 1 {
		return false
	}
	if !(strings.Contains(g.segs, "cd") || strings.Contains(g.segs, "pushd")) {
		return false
	}
	home := awkV(g.home)
	var D []string
	for _, d := range dirs {
		if !strings.HasPrefix(d, "%") {
			d = strings.TrimRight(d, "/")
		}
		if d != "" {
			D = append(D, d)
		}
	}
	C, A, max := g.segCA()
	if len(D) == 0 || verb == "" {
		return false
	}
	vrx := awkRx(verb)
	died := false
	inside := func(p string) bool {
		if p == "" {
			return false
		}
		for _, d := range D {
			switch d[0] {
			case '=':
				if p == d[1:] {
					return true
				}
				continue
			case '%':
				r := awkRx(d[1:])
				if r.bad {
					died = true
					return false
				}
				if r.match(p) {
					return true
				}
				continue
			}
			if p == d || strings.HasPrefix(p, d+"/") {
				return true
			}
		}
		return false
	}
	cwd := ""
	for k := 1; k <= max; k++ {
		w := C[k]
		if w == "" {
			continue
		}
		base := basenameAwk(w)
		if base == "popd" {
			cwd = ""
			continue
		}
		if base == "cd" || base == "pushd" {
			t, got := cdTarget(A[k])
			if !got {
				if base == "cd" {
					cwd = home
				} else {
					cwd = ""
				}
			} else if t == "-" || reCdRot.MatchString(t) {
				cwd = ""
			} else {
				cwd = awkResolve(t, cwd, home)
			}
			continue
		}
		if vrx.bad {
			return false
		}
		if !vrx.match(w) {
			continue
		}
		last := ""
		for _, a := range A[k] {
			if a == "" || a == "--" || strings.HasPrefix(a, "-") {
				continue
			}
			if destOnly {
				last = a
				continue
			}
			if inside(awkResolve(a, cwd, home)) {
				return true
			}
			if died {
				return false
			}
		}
		if destOnly && last != "" && inside(awkResolve(last, cwd, home)) {
			return true
		}
		if died {
			return false
		}
	}
	return false
}

const (
	segCwdWriter  = `^([a-zA-Z0-9_./-]*/)?(cp|mv|install|rsync|ditto|tee|sponge|truncate|ln|link|shred|rm|rename|chmod|chown|dd|touch)$`
	segCwdInplace = `^([a-zA-Z0-9_./-]*/)?(sed|perl|python[0-9.]*|yq|gojq|ruby)$`
	segInplaceTok = `^(-[A-Za-z]*i([.=].*)?|--in-?place)$`
)

var reSegfIDs = regexp.MustCompile(`^[0-9]+:[0-9]+:`)

// find_exec_writes_cwd
func (g *guard) findExecWritesCwd() bool {
	if g.segs == "" || !strings.Contains(g.segs, "SEGF:") {
		return false
	}
	RW, IP, IT := awkRx(segCwdWriter), awkRx(segCwdInplace), awkRx(segInplaceTok)
	WANT := map[int]bool{}
	CMD := map[int]string{}
	INPL := map[int]bool{}
	for _, l := range g.segLines() {
		switch {
		case strings.HasPrefix(l, "SEGF:"):
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			r := reSegfIDs.ReplaceAllString(s, "")
			p := r
			if k := strings.IndexByte(p, ':'); k >= 0 {
				p = p[:k]
			}
			root := r
			if k := strings.IndexByte(root, ':'); k >= 0 {
				root = root[k+1:]
			}
			if p != "last" {
				continue
			}
			if root == "" || root[0] == '/' || root[0] == '~' || root[0] == '$' {
				continue
			}
			WANT[awkNum(id)] = true
		case strings.HasPrefix(l, "SEGC:"):
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			CMD[awkNum(id)] = reRgDigitsColon.ReplaceAllString(s, "")
		case strings.HasPrefix(l, "SEGA:"):
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			v := reRgDigitsColon.ReplaceAllString(s, "")
			if IT.match(v) {
				INPL[awkNum(id)] = true
			}
		}
	}
	for id := range WANT {
		c := CMD[id]
		if c == "" {
			continue
		}
		if RW.match(c) {
			return true
		}
		if IP.match(c) && INPL[id] {
			return true
		}
	}
	return false
}

// _cred_glob_hit
var (
	reCgVerb = regexp.MustCompile(`^(s?rm|shred|truncate)$`)
	reCgH    = regexp.MustCompile(`\([^()]*:h[^()]*\)[^()]*$`)
	reCgHn   = regexp.MustCompile(`:h[0-9]*`)
	reAwkWS  = regexp.MustCompile(`[ \t\n]+`)
)

func init() { reCgH.Longest(); reCgHn.Longest() }

func (g *guard) credGlobHit() string {
	if g.segs == "" {
		return ""
	}
	var in strings.Builder
	in.WriteString(g.glCredT())
	V := map[string]string{}
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			c := basenameAwk(reRgDigitsColon.ReplaceAllString(s, ""))
			c = lowerASCII(c)
			if reCgVerb.MatchString(c) {
				V[id] = "rm"
			} else if c == "mv" {
				V[id] = "mv"
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			a := reRgDigitsColon.ReplaceAllString(s, "")
			if V[id] != "" && !strings.HasPrefix(a, "-") {
				in.WriteString("O:" + V[id] + ":" + a + "\n")
			}
		}
	}
	if strings.Contains(g.cmd, ":h") {
		if !g.hit(`(^|[^[:alnum:]_-])(s?rm|shred|truncate|mv)[[:space:]]`) {
			// `|| exit 0` leaves the brace group; what it printed so far still reaches _gl_reach
			return g.glReachOut(in.String())
		}
		for _, l := range plines(g.targets) {
			for _, w := range awkFieldsWS(l) {
				m := reCgH.FindStringIndex(w)
				if m == nil {
					continue
				}
				md := w[m[0]:]
				gp := w[:m[0]]
				n := 0
				for {
					mm := reCgHn.FindStringIndex(md)
					if mm == nil {
						break
					}
					d := md[mm[0]+2 : mm[1]]
					if d == "" {
						n++
					} else {
						n += awkNum(d)
					}
					md = md[mm[1]:]
				}
				p := awkSplitSlash(gp)
				out := ""
				for j := 1; j <= len(p)-n; j++ {
					if j > 1 {
						out += "/"
					}
					out += p[j-1]
				}
				if out != "" {
					in.WriteString("O:rm:" + out + "\n")
				}
			}
		}
	}
	return g.glReachOut(in.String())
}

func (g *guard) glReachOut(s string) string { return g.glReach(g.homeSed(s)) }

// awk default field split: blanks (space, tab, newline), leading ones ignored
func awkFieldsWS(l string) []string {
	return strings.FieldsFunc(l, func(r rune) bool { return r == ' ' || r == '\t' || r == '\n' })
}

// floor_in_repo
func (g *guard) inRepo() (bool, string) {
	d := g.getenv("CLAUDE_PROJECT_DIR")
	if d == "" {
		d = g.field(".cwd")
	}
	if d == "" {
		d = g.pwd
	}
	if r := physDir(d); r != "" {
		d = r
	}
	hm := g.getenv("HOME")
	if hm != "" {
		if r := physDir(hm); r != "" {
			hm = r
		}
	}
	pr := g.portRoot()
	if pr != "" {
		if r := physDir(pr); r != "" {
			pr = r
		}
	}
	g.sessionDir = d
	seen := map[string]bool{}
	for d != "" && d != "/" {
		if seen[d] {
			return false, "" // the sh walk spins on a relative "." here until the hook times out
		}
		seen[d] = true
		if hm != "" && d == hm {
			break
		}
		if pr != "" && d == pr {
			break
		}
		mk := ""
		if isDir(d+"/.agents") && !isLink(d+"/.agents") {
			for _, f := range []string{d + "/.agents/config.yaml", d + "/.agents/project-init.md"} {
				if isRegular(f) && !isLink(f) {
					mk = f
					break
				}
			}
		}
		if mk == "" && isRegular(d+"/.claude/config.yaml") && !isLink(d+"/.claude/config.yaml") {
			mk = d + "/.claude/config.yaml"
		}
		if mk != "" {
			cfg := d + "/.agents/config.yaml"
			if isRegular(cfg) && !isLink(cfg) {
				if b, err := os.ReadFile(cfg); err == nil && grepQ(`^["']?(context["']?[[:space:]]*:[[:space:]]*["']?ambient|scope["']?[[:space:]]*:[[:space:]]*["']?user)["']?([[:space:]]+#.*)?[[:space:]]*$`, false, string(b)) {
					return false, d
				}
			}
			return true, d
		}
		d = dirnameSh(d)
	}
	return false, ""
}

// dirname(1)
func dirnameSh(p string) string {
	for len(p) > 1 && strings.HasSuffix(p, "/") {
		p = p[:len(p)-1]
	}
	k := strings.LastIndexByte(p, '/')
	if k < 0 {
		return "."
	}
	p = p[:k]
	for len(p) > 1 && strings.HasSuffix(p, "/") {
		p = p[:len(p)-1]
	}
	if p == "" {
		return "/"
	}
	return p
}

// floor_repo_wires "<hook> [<hook>...]" <plugin> — any of the guard's names (yard#1146). Which install record counts
// (harbor#1919) is said beside the sh function.
func (g *guard) repoWires(hook, plugin string) bool {
	hooks := strings.Fields(hook)
	if g.memberMode() {
		return false
	}
	in, md := g.inRepo()
	if !in || g.sessionDir != md {
		return false
	}
	rw := md + "/.claude"
	if !isDir(rw) || isLink(rw) {
		return false
	}
	var files []string
	for _, f := range []string{rw + "/settings.json", rw + "/settings.local.json"} {
		if isRegular(f) && !isLink(f) {
			files = append(files, f)
		}
	}
	if len(files) == 0 {
		return false
	}
	var docs []any
	found := false
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		for _, n := range append(append([]string{}, hooks...), plugin) {
			if strings.Contains(string(b), n) {
				found = true
			}
		}
	}
	if !found {
		return false
	}
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			return false
		}
		dec := json.NewDecoder(strings.NewReader(string(b)))
		for {
			var v any
			if err := dec.Decode(&v); err != nil {
				if err.Error() == "EOF" {
					break
				}
				return false
			}
			docs = append(docs, v)
		}
	}
	// .hooks.PreToolUse[]?.hooks[]?.command // empty | strings | select(contains($h))
	for _, d := range docs {
		m, ok := d.(map[string]any)
		if !ok {
			if d == nil {
				continue
			}
			return false // .hooks on a non-object errors; jq exits non-zero
		}
		h, ok := m["hooks"]
		if !ok || h == nil {
			continue
		}
		hm, ok := h.(map[string]any)
		if !ok {
			return false
		}
		pt, ok := hm["PreToolUse"].([]any)
		if !ok {
			continue
		}
		for _, e := range pt {
			em, ok := e.(map[string]any)
			if !ok {
				continue
			}
			hs, ok := em["hooks"].([]any)
			if !ok {
				continue
			}
			for _, x := range hs {
				xm, ok := x.(map[string]any)
				if !ok {
					continue
				}
				if c, ok := xm["command"].(string); ok {
					for _, n := range hooks {
						if strings.Contains(c, n) {
							return true
						}
					}
				}
			}
		}
	}
	ep := map[string]any{}
	var order []string
	for _, d := range docs {
		m, _ := d.(map[string]any)
		v := m["enabledPlugins"]
		e, ok := v.(map[string]any)
		if !ok && v != nil && v != false {
			return false // jq cannot add it to an object and exits non-zero
		}
		if ok {
			for k, v := range e {
				if _, had := ep[k]; !had {
					order = append(order, k)
				}
				ep[k] = v
			}
		}
	}
	var keys []string
	for _, k := range order {
		if ep[k] == true && strings.HasPrefix(k, plugin+"@") {
			keys = append(keys, k)
		}
	}
	if len(keys) == 0 {
		return false
	}
	b, err := os.ReadFile(filepath.Join(g.configDir(), "plugins", "installed_plugins.json"))
	if err != nil {
		return false
	}
	var ip map[string]any
	if json.Unmarshal(b, &ip) != nil {
		return false
	}
	pl, ok := ip["plugins"].(map[string]any)
	if !ok {
		return false
	}
	for _, k := range keys {
		a, _ := pl[k].([]any)
		for _, e := range a {
			if r, ok := e.(map[string]any); ok && g.installedHere(r) {
				return true
			}
		}
	}
	return false
}

// installedHere: one record of installed_plugins.json counts for the folder the session stands in.
func (g *guard) installedHere(r map[string]any) bool {
	switch r["scope"] {
	case "user", "managed":
		return true
	case "project", "local":
		p, ok := r["projectPath"].(string)
		control := strings.ContainsFunc(p, func(c rune) bool { return c < 32 })
		return ok && !control && strings.HasPrefix(p, "/") && (p == g.sessionDir || physDir(p) == g.sessionDir)
	}
	return false
}

func (g *guard) rulesTail() {
	files := filesRE
	cfgFiles := "%^" + g.cfgAbsRE + "/+(" + files + ")$"
	liveFiles := "%^" + g.liveRE + "/+(" + files + ")$"
	if g.segOperandUnder(false, `^([a-zA-Z0-9_./-]*/)?(rm|shred|truncate)$`, "="+g.cfgAbs, "="+g.liveDir, g.cfgAbs+"/bin", g.cfgAbs+"/hooks", g.liveDir+"/bin", g.liveDir+"/hooks", cfgFiles, liveFiles) {
		g.block("a relative destroy of the config dir, a pinned surface in it, or its guards after a cd into the parent", "cd-bridge-destroy.argv")
	}
	if g.segOperandUnder(false, `^([a-zA-Z0-9_./-]*/)?mv$`, "="+g.cfgAbs, "="+g.liveDir, g.cfgAbs+"/bin", g.cfgAbs+"/hooks", g.liveDir+"/bin", g.liveDir+"/hooks", cfgFiles, liveFiles) {
		g.block("a relative mv of the config dir, a pinned surface in it, or its guards after a cd into the parent", "cd-bridge-move.argv")
	}
	if g.segOperandUnder(true, `^([a-zA-Z0-9_./-]*/)?cp$`, "="+g.cfgAbs, "="+g.liveDir, g.cfgAbs+"/bin", g.cfgAbs+"/hooks", g.liveDir+"/bin", g.liveDir+"/hooks", cfgFiles, liveFiles) {
		g.block("a relative cp ONTO the config dir, a pinned surface in it, or its guards after a cd into the parent", "cd-bridge-copy.argv")
	}
	credAbs := canonDir(g.home + "/.config/gcloud")
	credAbsRE := surfaceRe(g.home + "/.config/gcloud")
	credADC := "^" + credAbsRE + `/.*application_default_credentials\.json$`
	credAny := "^" + credAbsRE + `/?\*?$|^` + credAbsRE + `/identities/?\*?$|^` + credAbsRE + `/oauth-clients(/[^[:space:];&|]*)?$|` + credADC
	credDestroy := `^([a-zA-Z0-9_./-]*/)?(rm|shred|truncate)$`
	if g.segHas(credDestroy, credAny) {
		g.block("destroying the gcloud credential store, its identities dir, an ADC or the OAuth client", "cred-destroy.argv")
	}
	if g.segHas(`^([a-zA-Z0-9_./-]*/)?mv$`, credAny) {
		g.block("moving the gcloud credential store, an ADC or the OAuth client", "cred-move.argv")
	}
	if cgr := g.credGlobHit(); cgr != "" {
		v := cgr
		if k := strings.IndexByte(cgr, ' '); k >= 0 {
			v = cgr[k+1:]
		}
		if v == "mv" {
			g.block("moving a path whose match set holds the gcloud credential store, an ADC or the OAuth client", "cred-move.glob")
		}
		g.block("destroying a path whose match set holds the gcloud credential store, an ADC or the OAuth client", "cred-destroy.glob")
	}
	if g.segOperandUnder(false, credDestroy, "="+credAbs, "="+credAbs+"/identities", credAbs+"/oauth-clients", "%"+credADC) {
		g.block("a relative destroy of the gcloud credential store, an ADC or the OAuth client after a cd into a parent", "cred-cd-bridge-destroy.argv")
	}
	if g.segOperandUnder(false, `^([a-zA-Z0-9_./-]*/)?mv$`, "="+credAbs, "="+credAbs+"/identities", credAbs+"/oauth-clients", "%"+credADC) {
		g.block("a relative mv of the gcloud credential store, an ADC or the OAuth client after a cd into a parent", "cred-cd-bridge-move.argv")
	}
	if g.segOperandUnder(true, `^([a-zA-Z0-9_./-]*/)?cp$`, "="+credAbs, "="+credAbs+"/identities", credAbs+"/oauth-clients", "%"+credADC) {
		g.block("a relative cp ONTO the gcloud credential store, an ADC or the OAuth client after a cd into a parent", "cred-cd-bridge-copy.argv")
	}
	if g.segCwdUnder(g.cfgAbs, g.liveDir) || g.hit(`(^|[^[:alnum:]_])cd[[:space:]]+[^;&|]*(`+g.cfgAbsRE+`|`+g.liveRE+`)(/[^[:space:];&|]*)?([[:space:]]|[;&|]|$)`) {
		g.cdCfgRules()
	}
	if !g.repoWires("github_command_guard admission-github-command", "project-init-lifecycle") {
		if g.hit(`(^|[^[:alnum:]_])git([[:space:]]+-[CcP][[:space:]]*[^[:space:]]*)*[[:space:]]+push([^|]*)(--force|--force-with-lease|-f)([^|]*)[[:space:]:/](main|master|production|prod)([[:space:]]|$)`) {
			g.block("git push --force to a protected branch (no wired repo guard — floor is sole gate)", "force-push-protected.flat")
		}
		if g.hit(`(^|[^[:alnum:]_])git([[:space:]]+-[CcP][[:space:]]*[^[:space:]]*)*[[:space:]]+push([^|]*)(--force|-f)([[:space:]]|$)`) {
			g.block("git push --force (no wired repo guard — floor is sole gate)", "force-push.flat")
		}
		tpo := g.targets
		if strings.Contains(g.cmd, "push") && (strings.Contains(g.cmd, " -o ") || strings.Contains(g.cmd, " --push-option ")) {
			tpo = cs(sedRun(g.targets+"\n", []sedExpr{sedE(`[[:space:]](-o|--push-option)[[:space:]]+[^[:space:]]+`, " ", true)}))
		}
		hitPo := func(p string) bool { return tpo != "" && grepQ(p, true, tpo+"\n") }
		if hitPo(`(^|[^[:alnum:]_])git([[:space:]]+-[CcP][[:space:]]*[^[:space:]]*)*[[:space:]]+push([^|;&]*)[[:space:]]["']?\+([^[:space:]]*[:/])?(main|master|production|prod)["']?([[:space:]]|$)`) {
			g.block("git push of a +refspec to a protected branch (no wired repo guard — floor is sole gate)", "force-push-protected.flat")
		}
		if hitPo(`(^|[^[:alnum:]_])git([[:space:]]+-[CcP][[:space:]]*[^[:space:]]*)*[[:space:]]+push([^|;&]*)[[:space:]]["']?\+[^[:space:]]`) {
			g.block("git push of a +refspec, which forces it (no wired repo guard — floor is sole gate)", "force-push.flat")
		}
		if g.gatePushMain {
			g.block("a push straight to main or master skips the PR and its CI: push a branch, open its PR, then "+g.gateMergeHint(), "merge-raw.argv")
		}
	}
	if g.segDegraded() && g.hit(cmdpos+`([a-zA-Z0-9_./-]*/)?(rm|rmdir|unlink|shred|truncate|chmod|chown|chgrp|chflags|xattr|cp|mv|install|ditto|rsync|ln|dd|find)([[:space:]]|$)`) {
		g.block("the argv tokenizer could not parse this call (over the "+g.maxNormS()+"-byte normalizer cap, or nested past what it expands) and it runs a filesystem verb, so the argv rules could not judge it: split it into calls under the cap", "argv-blind-filesystem.flat")
	}
}

func (g *guard) cdCfgRules() {
	if g.segHas(`^([a-zA-Z0-9_./-]*/)?curl$`, `^(-[a-zA-Z]*[OJ][a-zA-Z]*|--remote-name(-all)?|--remote-header-name)$`) ||
		g.segFlagval(`^([a-zA-Z0-9_./-]*/)?curl$`, `^(-o|--output)$`, `^[^/~$-]`, true) ||
		(g.segHas(`^([a-zA-Z0-9_./-]*/)?wget2?$`) &&
			!g.segFlagval(`^([a-zA-Z0-9_./-]*/)?wget2?$`, `^(-O|--output-document)$`, `^(-|/.*)$`, true) &&
			!g.segHas(`^([a-zA-Z0-9_./-]*/)?wget2?$`, `^(-[a-zA-Z]*O-|--spider)$`)) {
		g.block("cd into the config dir followed by a fetch that writes its file there", "cd-cfg-then-fetch.argv")
	}
	mutv := `(tee|cp|mv|install|truncate|ln|shred|rm|dd|chmod|chown|touch)`
	mut := `(([^[:alnum:]_-]|[^[:alnum:]_]git-)` + mutv + `[[:space:]]|[^[:alnum:]_]>)`
	if g.hit(mut + `[^;&|]*(` + filesRE + `|(guard|floor|admission)-[a-z-]*\.(sh|awk)|library-admission\.sh)`) {
		g.block("cd into the config dir followed by a file-mutating command", "cd-cfg-then-mutate.flat")
	}
	if g.hit(mut + `([^;&|]*[[:space:]])?(bin|hooks)([[:space:]/]|$)`) {
		g.block("cd into the config dir followed by a file-mutating command", "cd-cfg-then-mutate.flat")
	}
	sedv := `[^[:alnum:]_]sed[[:space:]]`
	sedf := `(` + filesRE + `|(guard|floor|admission)-[a-z-]*\.(sh|awk)|library-admission\.sh)`
	sedd := `([^;&|]*[[:space:]])?(bin|hooks)([[:space:]/]|$)`
	if g.hitCS(ipf) && (g.hit(sedv+`[^;&|]*`+ipf+`[^;&|]*`+sedf) || g.hit(sedv+`[^;&|]*`+sedf+`[^;&|]*`+ipf) || g.hit(sedv+`[^;&|]*`+ipf+sedd) || g.hit(sedv+sedd+`[^;&|]*`+ipf)) {
		g.block("cd into the config dir followed by a file-mutating command", "cd-cfg-then-mutate.flat")
	}
	if g.cdCfgRedirectOutsideAllowlist() {
		g.block("cd into the config directory followed by a redirect inside it — §3 private state; only MEMORY/ and projects/ are session-writable", "cd-cfg-then-redirect.path")
	}
	if g.archAnyWritesCwd() {
		g.block("cd into the config dir followed by an archive extracted into it", "cd-cfg-then-extract.argv")
	}
	if g.pluWT != "" && grepQ(`^(\./)*(`+filesRE+`|(guard|floor|admission)-[a-z-]*\.(sh|awk)|library-admission\.sh|(bin|hooks)/+[^/]*)$`, false, g.pluWT+"\n") {
		g.block("cd into the config dir followed by plutil rewriting a floor surface", "cd-cfg-then-plutil.argv")
	}
	if g.findExecWritesCwd() {
		g.block("cd into the config dir followed by find -exec writing into it", "cd-cfg-then-find-exec.argv")
	}
}

func (g *guard) cdCfgRedirectOutsideAllowlist() bool {
	if g.segs == "" {
		return false
	}
	rl, _ := grepLines(reSegROut, false, false, g.segs+"\n")
	var tg strings.Builder
	for _, l := range lines(rl) {
		if m := reSegRTarget.FindStringIndex(l); m != nil {
			tg.WriteString(l[m[1]:] + "\n")
		}
	}
	rest, ok := grepLines(`^([/~$&]|\.\./)`, false, true, tg.String())
	if !ok {
		return false
	}
	return grepVQ(`^(\./)?`+cfgSessW, false, rest)
}

func upperASCII(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'a' && c <= 'z' {
			b[i] = c - 32
		}
	}
	return string(b)
}
