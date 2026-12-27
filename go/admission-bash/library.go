package main

// library.go: the parts of bin/library-admission.sh that admission-bash.sh reaches, with the shell's own rules kept:
// a command substitution drops every trailing newline (cs), `printf '%s\n' "$x" | tool` reads x as lines, a tool's
// regex dialect is its own (pattern.go).

import (
	"bytes"
	"encoding/json"
	"os"
	"os/user"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

type guard struct {
	argv0    string // $0 as the hook command named the guard
	dir      string // DIR: the guard's directory, logical (cd && pwd)
	in       string // FLOOR_IN
	val      any    // FLOOR_IN parsed (nil when jq would fail)
	parsed   bool
	tool     string
	cmd      string
	subject  string // FLOOR_OBS_SUBJECT
	targets  string
	pts      string
	segs     string // FLOOR_SEGS
	segCmd   string // FLOOR_SEG_CMD
	home     string
	maxNorm  int
	shadowed bool // FLOOR_SHADOWED
	env      map[string]string
	envSet   map[string]bool
	stderr   bytes.Buffer
	stdout   bytes.Buffer
	pwd      string

	// argtab cache (_floor_seg_argtab)
	tabKey   string
	tabValid bool
	tabRC    bool
	tabIDs   []string
	tabArgs  []string

	gatePushMain bool
	dumpMode     bool
	surfaceState
	lastDecideID string
	liveDir      string
	sessionDir   string // _fir_start: where the session stands, physical
}

type exitCode int

func (g *guard) getenv(k string) string { return g.env[k] }
func (g *guard) isset(k string) bool    { return g.envSet[k] }

// ${VAR:-default}
func (g *guard) envOr(k, d string) string {
	if v := g.env[k]; v != "" {
		return v
	}
	return d
}

// floor_config_dir
func (g *guard) configDir() string {
	cd := g.envOr("CLAUDE_CONFIG_DIR", g.home+"/.claude")
	for strings.HasSuffix(cd, "/") && cd != "/" {
		cd = strings.TrimSuffix(cd, "/")
	}
	return cd
}

// floor_port_root
func (g *guard) portRoot() string {
	pr := g.getenv("PORT_ROOT")
	if pr == "" {
		if g.getenv("HOME") == "" {
			return ""
		}
		pr = g.home + "/port"
	}
	for strings.HasSuffix(pr, "/") && pr != "/" {
		pr = strings.TrimSuffix(pr, "/")
	}
	return pr
}

// floor_ere_quote: sed 's/[][\\^$.*+?(){}|]/\\&/g' (per line; the value is a path)
func ereQuote(s string) string {
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		c := s[i]
		if strings.IndexByte("[]\\^$.*+?(){}|", c) >= 0 {
			b.WriteByte('\\')
		}
		b.WriteByte(c)
	}
	return b.String()
}

// ── jq ───────────────────────────────────────────────────────────────────────
func (g *guard) parse() {
	if g.parsed {
		return
	}
	g.parsed = true
	if g.in == "" {
		return
	}
	dec := json.NewDecoder(strings.NewReader(g.in))
	dec.UseNumber()
	var v any
	if err := dec.Decode(&v); err != nil {
		return
	}
	g.val = v
	if v == nil {
		g.val = jsonNull{}
	}
}

type jsonNull struct{}

// floor_field '<.a.b>': `jq -r '<path> // empty'`, its output through a command substitution.
func (g *guard) field(path string) string {
	g.parse()
	if g.val == nil {
		return ""
	}
	cur := g.val
	for _, k := range strings.Split(strings.TrimPrefix(path, "."), ".") {
		m, ok := cur.(map[string]any)
		if !ok {
			// jq: indexing a non-object (other than null) is an error; null gives null
			return ""
		}
		cur = m[k]
	}
	var s string
	switch v := cur.(type) {
	case nil:
		return ""
	case string:
		s = v
	case bool:
		if !v {
			return ""
		}
		s = "true"
	case json.Number:
		s = v.String()
	default:
		b, _ := json.MarshalIndent(v, "", "  ")
		s = string(b)
	}
	s = strings.ReplaceAll(s, "\x00", "")
	return cs(s)
}

// ── HOME spellings, collapse, canonical lines ───────────────────────────────

var (
	reHomeParamGate = regexp.MustCompile(`\$\{HOME[%#/:^,+]`)
)

// floor_home_param
func (g *guard) homeParam(c string) string {
	if !reHomeParamGate.MatchString(c) {
		return c
	}
	out := sedRun(c, []sedExpr{sedE(`\$\{HOME(%%?|##?|\/[\/#%]?|:\+|\+|:[0-9[:space:]]|\^\^?|,,?)[^}]*\}`, "${HOME}", true)})
	return out
}

var userName string

func (g *guard) idUn() string {
	if userName == "" {
		if u, err := user.Current(); err == nil {
			userName = u.Username
		}
	}
	return userName
}

// floor_home_sed [expr]: per line, in order; `p` (the only extra expression used) prints the raw line first.
func (g *guard) homeSedExprs() []sedExpr {
	h := g.home
	return []sedExpr{
		{getRx(engTRE, `\$\{HOME:*[-=?][^}]*\}`, false, true), h, true},
		{getRx(engTRE, `\$\{HOME\}`, false, true), h, true},
		{getRx(engTRE, `\$HOME`, false, true), h, true},
		{getRx(engTRE, `~`+bre2ereLiteral(g.idUn())+`/`, false, true), h + "/", true},
		{getRx(engTRE, `~/`, false, true), h + "/", true},
	}
}

// bre2ereLiteral: the user name is spliced into a BRE; an ordinary login name is literal there.
func bre2ereLiteral(s string) string { return ereQuote(s) }

func (g *guard) homeSed(input string) string { return sedRun(input, g.homeSedExprs()) }

// homeSedP: floor_home_sed p — each line printed raw, then expanded.
func (g *guard) homeSedP(input string) string {
	if input == "" {
		return ""
	}
	trail := strings.HasSuffix(input, "\n")
	ls := lines(input)
	ex := g.homeSedExprs()
	var b strings.Builder
	for i, l := range ls {
		b.WriteString(l + "\n")
		for _, e := range ex {
			l = sedSubLine(e.r, l, e.repl, e.global)
		}
		b.WriteString(l)
		if i < len(ls)-1 || trail {
			b.WriteString("\n")
		}
	}
	return b.String()
}

// FLOOR_COLLAPSE_AWK's fc(s, only): the collapsed spelling and whether it changed.
func fcRootNext(c string) bool {
	t := strings.TrimRight(c, "\"'")
	if t == "" {
		return true
	}
	return strings.IndexByte(" \t\n\r\v\f;&|<>()`=:", t[len(t)-1]) >= 0
}

func fc(s string) (string, bool) {
	ch := false
	var P []string
	var S []string
	var B []bool
	if strings.Contains(s, "//") || strings.Contains(s, "/./") || strings.Contains(s, "/../") {
		P = strings.Split(s, "/")
		n := len(P)
		rb := -1
		for i := 2; i < n; i++ {
			c := P[i-1]
			if c == "" || c == "." {
				ch = true
				continue
			}
			if c == ".." {
				sp := len(S)
				if sp > 0 && S[sp-1] != ".." {
					ch = true
					if !B[sp-1] {
						S = S[:sp-1]
						B = B[:sp-1]
					}
					continue
				}
				if sp == 0 {
					if rb < 0 {
						if fcRootNext(P[0]) {
							rb = 1
						} else {
							rb = 0
						}
					}
					if rb == 1 {
						ch = true
						continue
					}
				}
				S = append(S, c)
				B = append(B, false)
				continue
			}
			S = append(S, c)
			B = append(B, fcRootNext(c))
		}
	}
	if !ch {
		return s, false
	}
	var b strings.Builder
	b.WriteString(P[0])
	for _, x := range S {
		b.WriteString("/" + x)
	}
	b.WriteString("/" + P[len(P)-1])
	return b.String(), true
}

// floor_collapse_dots <text>
func collapseDots(t string) string {
	if !strings.Contains(t, "//") && !strings.Contains(t, "/./") && !strings.Contains(t, "/../") {
		return t
	}
	var b strings.Builder
	for _, l := range lines(t) {
		r, _ := fc(l)
		b.WriteString(r + "\n")
	}
	return cs(b.String())
}

// floor_canon_lines <lines>
func (g *guard) canonLines(t string) string {
	if !strings.Contains(t, "//") && !strings.Contains(t, "/./") && !strings.Contains(t, "/../") {
		return ""
	}
	fcl := cs(g.homeSedP(t + "\n"))
	if fcl == "" {
		// sed p
		var b strings.Builder
		for _, l := range lines(t + "\n") {
			b.WriteString(l + "\n" + l + "\n")
		}
		fcl = cs(b.String())
	}
	var b strings.Builder
	r := ""
	for nr, l := range lines(fcl + "\n") {
		if (nr+1)%2 == 1 {
			r = l
			if c, ok := fc(r); ok {
				b.WriteString(c + "\n")
			}
			continue
		}
		if l != r {
			if c, ok := fc(l); ok {
				b.WriteString(c + "\n")
			}
		}
	}
	return cs(b.String())
}

// floor_canon_dir <dir>
func canonDir(d string) string {
	if d == "" {
		return ""
	}
	fcd := collapseDots(d + "/")
	if fcd == "" {
		fcd = d
	}
	for strings.HasSuffix(fcd, "/") && fcd != "/" {
		fcd = strings.TrimSuffix(fcd, "/")
	}
	return fcd
}

// floor_surface_re <dir>
func surfaceRe(d string) string {
	fsr := canonDir(d)
	if fsr == d {
		return ereQuote(d)
	}
	return "(" + ereQuote(d) + "|" + ereQuote(fsr) + ")"
}

var (
	reDotDotEnd = regexp.MustCompile(`/\.\.$`)
	reDotEnd    = regexp.MustCompile(`/\.$`)
)

// floor_expand_paths <text>
func (g *guard) expandPaths(t string) string {
	fep := cs(g.homeSed(t))
	if strings.Contains(fep, "/.") {
		var b strings.Builder
		for _, l := range lines(fep + "\n") {
			l = reDotDotEnd.ReplaceAllString(l, "/../")
			l = reDotEnd.ReplaceAllString(l, "/./")
			b.WriteString(l + "\n")
		}
		fep = cs(b.String())
	}
	return collapseDots(fep)
}

// floor_expand_vars <text>
func (g *guard) expandVars(t string) string {
	if !strings.Contains(t, "=") {
		return t
	}
	o, _ := grepO(`[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]+`, false, t)
	ls := lines(o)
	if len(ls) > 8 {
		ls = ls[:8]
	}
	// set -- $(…) with IFS=newline: empty fields drop, each word is then a glob
	var words []string
	for _, l := range ls {
		if l == "" {
			continue
		}
		words = append(words, g.globWord(l)...)
	}
	for _, a := range words {
		nm := a
		if k := strings.IndexByte(a, '='); k >= 0 {
			nm = a[:k]
		}
		v := a
		if k := strings.IndexByte(a, '='); k >= 0 {
			v = a[k+1:]
		}
		if nm == "" {
			continue
		}
		if strings.ContainsAny(v, "\\&|") {
			continue
		}
		// sed "s|\${N}|V|g; s|\$N|V|g" (BRE; N is a name, so both are literal)
		ex := []sedExpr{
			{getRx(engTRE, `\$\{`+ereQuote(nm)+`\}`, false, true), v, true},
			{getRx(engTRE, `\$`+ereQuote(nm), false, true), v, true},
		}
		t = cs(sedRun(t, ex))
	}
	return t
}

var (
	rePeel1 = `^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+[[:space:]]+`
	rePeel2 = `^[[:space:]]*(sudo|env|nohup|command|builtin|exec|stdbuf|nice|ionice)[[:space:]]+([^[:space:]|&;<>)])`
	rePeel3 = `^[[:space:]]*timeout[[:space:]]+[0-9]+[smhd]?[[:space:]]+`
)

// floor_peel <cmd>
func floorPeel(c string) string {
	ex := []sedExpr{sedE(rePeel1, "", false), sedE(rePeel2, `\2`, false), sedE(rePeel3, "", false)}
	for i := 0; i < 3; i++ {
		p := cs(sedRun(c, ex))
		if p == c {
			break
		}
		c = p
	}
	return c
}

// floor_is_executor <cmd>
func isExecutor(c string) bool {
	if grepQ(`(^|[^[:alnum:]_])(/[a-zA-Z0-9_./-]*/)?(bash|sh|zsh|dash|ksh|busybox)[[:space:]]+([^[:space:]]+[[:space:]]+)*--?[a-zA-Z-]*c([[:space:]]|=|$)`, true, c) {
		return true
	}
	if grepQ(`(^|[^[:alnum:]_])(eval|trap|xargs|watch|timeout|nohup|setsid|flock|unshare|chroot|env)([[:space:]]|$)`, true, c) {
		return true
	}
	if grepQ(`(^|[^[:alnum:]_])find([[:space:]]).*-exec`, true, c) {
		return true
	}
	if grepQ(`(^|[^[:alnum:]_])(/[a-zA-Z0-9_./-]*/)?(python[0-9.]*|node|nodejs|ruby|perl|php|osascript)[[:space:]]+([^[:space:]]+[[:space:]]+)*--?[a-zA-Z-]*(c|e|r)([[:space:]]|=|$)`, true, c) {
		return true
	}
	if grepQ(`(^|[^[:alnum:]_])(ssh|awk|make|systemd-run|docker|kubectl)([[:space:]])`, true, c) {
		return true
	}
	if grepQ(`(^|[^[:alnum:]_])sed([[:space:]])`, true, c) && grepQ(`([^[:alnum:][:space:]]e|(^|[[:space:]])e)([[:space:]]|$)`, true, c) {
		return true
	}
	return false
}

// sedTag: `printf '%s\n' "$norm" | sed -n 's/^TAG://p'` — each matching line, newline-terminated.
func sedTag(norm, tag string) string {
	var b strings.Builder
	for _, l := range lines(norm + "\n") {
		if strings.HasPrefix(l, tag) {
			b.WriteString(l[len(tag):] + "\n")
		}
	}
	return b.String()
}

// floor_bash_targets <cmd> (output before the caller's command substitution)
func (g *guard) bashTargets(c string) string {
	if len(c) > g.maxNorm {
		return c + "\n" + g.expandPaths(c) + "\n"
	}
	btin := c
	if strings.Contains(c, "<<") {
		btin = hdLiteralizeBodies(c)
	}
	norm := cs(normalizeAwk(btin))
	if norm == "" {
		return c + "\n"
	}
	var out strings.Builder
	data := floorPeel(cs(sedTag(norm, "DATA:")))
	data = hdStripBody(data, c)
	out.WriteString(data + "\n")
	out.WriteString(collapseDots(data) + "\n")
	rawdata := cs(sedTag(norm, "DATA:"))
	exp := cs(g.expandVars(rawdata))
	if exp != rawdata {
		out.WriteString(exp + "\n")
	}
	hp := g.expandPaths(exp)
	if hp != exp {
		out.WriteString(hp + "\n")
	}
	out.WriteString(sedTag(norm, "SUB:"))
	out.WriteString(sedTag(norm, "EXPD:"))
	out.WriteString(sedTag(norm, "VALU:"))
	if strings.Contains(norm, "FEXEC:") {
		fx := cs(sedTag(norm, "FEXEC:"))
		out.WriteString(fx + "\n")
		fxe := g.expandPaths(fx)
		if fxe != fx {
			out.WriteString(fxe + "\n")
		}
	}
	if isExecutor(data) {
		out.WriteString(floorPeel(cs(sedTag(norm, "CODE:"))) + "\n")
	}
	return out.String()
}

// floor_seg_load <cmd>
func (g *guard) segLoad(c string) {
	g.segs = ""
	g.segCmd = c
	if len(c) > g.maxNorm {
		return
	}
	slin := c
	if strings.Contains(c, "<<") {
		slin = hdLiteralizeBodies(c)
	}
	var b strings.Builder
	for _, l := range lines(normalizeAwk(slin)) {
		if strings.HasPrefix(l, "SEG") {
			b.WriteString(l + "\n")
		}
	}
	g.segs = cs(b.String())
}

// awkNum: awk's numeric value of a string (leading decimal digits; "" is 0).
func awkNum(s string) int {
	i := 0
	for i < len(s) && (s[i] == ' ' || s[i] == '\t') {
		i++
	}
	j := i
	if j < len(s) && (s[j] == '+' || s[j] == '-') {
		j++
	}
	for j < len(s) && isDigit(s[j]) {
		j++
	}
	n, _ := strconv.Atoi(s[i:j])
	return n
}

// ── files ────────────────────────────────────────────────────────────────────

func isRegular(p string) bool { // [ -f p ]: follows links
	st, err := os.Stat(p)
	return err == nil && st.Mode().IsRegular()
}
func isDir(p string) bool {
	st, err := os.Stat(p)
	return err == nil && st.IsDir()
}
func isLink(p string) bool {
	st, err := os.Lstat(p)
	return err == nil && st.Mode()&os.ModeSymlink != 0
}
func exists(p string) bool { _, err := os.Stat(p); return err == nil }

// physDir: `CDPATH= cd -P -- d && pwd -P`, "" on failure.
func physDir(d string) string {
	if d == "" {
		return ""
	}
	r, err := filepath.EvalSymlinks(d)
	if err != nil || !isDir(r) {
		return ""
	}
	a, err := filepath.Abs(r)
	if err != nil {
		return ""
	}
	return a
}
