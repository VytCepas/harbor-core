package main

// pattern.go: POSIX ERE as the guard's tools read it, run on Go's RE2.
//
// Two dialects reach this file:
//   engTRE  /usr/bin/grep -E (BSD grep 2.6.0) and /usr/bin/sed -E: macOS libc regcomp (TRE), REG_EXTENDED.
//           A backslash inside a bracket is literal; an empty alternative or group is a compile error (grep exits 2).
//   engBWK  a dynamic regex in BWK awk 20200816: a backslash inside a bracket escapes; an empty alternative is fatal.
// Both run in the C locale, so a byte is a character: input and pattern bytes >= 0x80 are carried as the Latin-1 rune
// of the same value, which keeps `[^x]`, `.` and bounded repeats one byte wide, as they are there.
// Matching is a boolean per line almost everywhere; where the span matters (sed s///, grep -o, awk match()) the
// regexp is put in leftmost-longest mode, POSIX's rule.

import (
	"regexp"
	"strconv"
	"strings"
	"sync"
)

type engine int

const (
	engTRE engine = iota
	engBWK
)

type rx struct {
	re      *regexp.Regexp
	bad     bool // the tool refuses the pattern (grep: exit 2; awk: fatal)
	src     string
	eng     engine
	icase   bool
	longest bool
}

type rxKey struct {
	eng     engine
	pat     string
	icase   bool
	longest bool
}

var (
	rxMu    sync.Mutex
	rxCache = map[rxKey]*rx{}
)

func getRx(eng engine, pat string, icase, longest bool) *rx {
	k := rxKey{eng, pat, icase, longest}
	rxMu.Lock()
	r := rxCache[k]
	rxMu.Unlock()
	if r != nil {
		return r
	}
	r = &rx{src: pat, eng: eng, icase: icase, longest: longest}
	g, ok := translateERE(eng, pat)
	if !ok {
		r.bad = true
	} else {
		prefix := "(?s)"
		if icase {
			prefix = "(?is)"
		}
		re, err := regexp.Compile(prefix + g)
		if err != nil {
			r.bad = true
		} else {
			if longest {
				re.Longest()
			}
			r.re = re
		}
	}
	rxMu.Lock()
	rxCache[k] = r
	rxMu.Unlock()
	return r
}

func isASCII(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] >= 0x80 {
			return false
		}
	}
	return true
}

// toL1 maps every byte to the rune of the same value.
func toL1(s string) string {
	if isASCII(s) {
		return s
	}
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		b.WriteRune(rune(s[i]))
	}
	return b.String()
}

// fromL1 is toL1's inverse.
func fromL1(s string) string {
	if isASCII(s) {
		return s
	}
	b := make([]byte, 0, len(s))
	for _, r := range s {
		b = append(b, byte(r))
	}
	return string(b)
}

func (r *rx) match(s string) bool {
	if r.bad {
		return false
	}
	recordMatch(r, s)
	return r.re.MatchString(toL1(s))
}

// litRune writes byte c as a Go-regexp literal.
func litByte(b *strings.Builder, c byte) {
	switch {
	case c >= 0x80:
		b.WriteString(`\x{` + strconv.FormatInt(int64(c), 16) + `}`)
	case isAlnum(c) || c == '_' || c == ' ':
		b.WriteByte(c)
	case c == '\n':
		b.WriteString(`\n`)
	case c == '\t':
		b.WriteString(`\t`)
	case c < 0x20 || c == 0x7f:
		b.WriteString(`\x{` + strconv.FormatInt(int64(c), 16) + `}`)
	default:
		b.WriteByte('\\')
		b.WriteByte(c)
	}
}

var posixClasses = map[string]bool{"alnum": true, "alpha": true, "blank": true, "cntrl": true, "digit": true, "graph": true,
	"lower": true, "print": true, "punct": true, "space": true, "upper": true, "xdigit": true}

// translateERE returns the Go form of a POSIX ERE, or ok=false where the tool itself refuses it.
func translateERE(eng engine, p string) (string, bool) {
	var out strings.Builder
	type grp struct{ atoms, start int }
	stack := []grp{{0, 0}} // branch atom counts and group start offsets, outermost first
	lastAtom := -1         // start offset in out of the last quantifiable atom, -1 when none
	lastQuant := false
	n := len(p)
	atom := func(start int) {
		stack[len(stack)-1].atoms++
		lastAtom = start
		lastQuant = false
	}
	for i := 0; i < n; i++ {
		c := p[i]
		switch c {
		case '\\':
			if i+1 >= n {
				return "", false
			}
			i++
			d := p[i]
			start := out.Len()
			if eng == engBWK {
				switch d {
				case 'n':
					d = '\n'
				case 't':
					d = '\t'
				case 'f':
					d = '\f'
				case 'r':
					d = '\r'
				case 'b':
					d = '\b'
				case 'v':
					d = '\v'
				case 'a':
					d = 7
				}
			}
			litByte(&out, d)
			atom(start)
		case '[':
			start := out.Len()
			j := i + 1
			neg := false
			if j < n && p[j] == '^' {
				neg = true
				j++
			}
			var cls strings.Builder
			first := true
			closed := false
			for j < n {
				d := p[j]
				if d == ']' && !first {
					closed = true
					break
				}
				first = false
				if d == '[' && j+1 < n && (p[j+1] == ':' || p[j+1] == '.' || p[j+1] == '=') {
					kind := p[j+1]
					end := strings.Index(p[j+2:], string([]byte{kind, ']'}))
					if end < 0 {
						return "", false
					}
					name := p[j+2 : j+2+end]
					j = j + 2 + end + 2
					if kind == ':' {
						if !posixClasses[name] {
							return "", false
						}
						cls.WriteString("[:" + name + ":]")
					} else {
						for k := 0; k < len(name); k++ {
							litByte(&cls, name[k])
						}
					}
					continue
				}
				lo := d
				adv := 1
				if eng == engBWK && d == '\\' && j+1 < n {
					lo = p[j+1]
					adv = 2
				}
				// a range?
				if j+adv+1 < n && p[j+adv] == '-' && p[j+adv+1] != ']' {
					hi := p[j+adv+1]
					hadv := 1
					if eng == engBWK && hi == '\\' && j+adv+2 < n {
						hi = p[j+adv+2]
						hadv = 2
					}
					if hi < lo {
						if eng == engTRE {
							return "", false
						}
					} else {
						litByte(&cls, lo)
						cls.WriteByte('-')
						litByte(&cls, hi)
					}
					j += adv + 1 + hadv
					continue
				}
				litByte(&cls, lo)
				j += adv
			}
			if !closed {
				return "", false
			}
			out.WriteByte('[')
			if neg {
				out.WriteByte('^')
			}
			out.WriteString(cls.String())
			out.WriteByte(']')
			i = j
			atom(start)
		case '(':
			stack = append(stack, grp{0, out.Len()})
			out.WriteString("(")
			lastAtom = -1
			lastQuant = false
		case ')':
			if len(stack) == 1 {
				// an unmatched `)` is an ordinary character
				start := out.Len()
				out.WriteString(`\)`)
				atom(start)
				continue
			}
			top := stack[len(stack)-1]
			if top.atoms == 0 && eng == engTRE {
				return "", false
			}
			stack = stack[:len(stack)-1]
			out.WriteByte(')')
			atom(top.start)
		case '|':
			if stack[len(stack)-1].atoms == 0 {
				return "", false
			}
			out.WriteByte('|')
			stack[len(stack)-1].atoms = 0
			lastAtom = -1
			lastQuant = false
		case '*', '+', '?', '{':
			q := string(c)
			adv := 0
			if c == '{' {
				m := reInterval.FindString(p[i:])
				if m == "" {
					start := out.Len()
					out.WriteString(`\{`)
					atom(start)
					continue
				}
				q = m
				if strings.HasPrefix(m, "{,") {
					q = "{0" + m[1:]
				}
				adv = len(m) - 1
			}
			if lastAtom < 0 {
				if c == '{' {
					return "", false
				}
				// a repetition with nothing to repeat: TRE refuses it at the start of a branch
				return "", false
			}
			if lastQuant {
				s := out.String()
				out.Reset()
				out.WriteString(s[:lastAtom] + "(?:" + s[lastAtom:] + ")")
			}
			out.WriteString(q)
			lastQuant = true
			i += adv
		case '^', '$':
			start := out.Len()
			out.WriteByte(c)
			stack[len(stack)-1].atoms++
			lastAtom = -1
			_ = start
			lastQuant = false
		case '.':
			start := out.Len()
			out.WriteByte('.')
			atom(start)
		default:
			start := out.Len()
			litByte(&out, c)
			atom(start)
		}
	}
	if len(stack) != 1 {
		return "", false
	}
	if stack[0].atoms == 0 && strings.HasSuffix(out.String(), "|") {
		return "", false
	}
	if n == 0 {
		return "", true
	}
	return out.String(), true
}

var reInterval = regexp.MustCompile(`^\{([0-9]+(,[0-9]*)?|,[0-9]+)\}`)

// ── tool-shaped helpers ──────────────────────────────────────────────────────

// lines splits text the way grep, sed and awk read a stream: a final newline ends the last line, no input is no line.
func lines(s string) []string {
	if s == "" {
		return nil
	}
	s = strings.TrimSuffix(s, "\n")
	return strings.Split(s, "\n")
}

// cs is a command substitution: every trailing newline removed.
func cs(s string) string { return strings.TrimRight(s, "\n") }

// grepQ: `printf … | grep [-i]Eq -- pat` over the bytes given.
func grepQ(pat string, icase bool, input string) bool {
	r := getRx(engTRE, pat, icase, false)
	if r.bad {
		return false
	}
	for _, l := range lines(input) {
		if r.match(l) {
			return true
		}
	}
	return false
}

// grepVQ: grep -[i]Evq — some line does NOT match.
func grepVQ(pat string, icase bool, input string) bool {
	r := getRx(engTRE, pat, icase, false)
	if r.bad {
		return false
	}
	for _, l := range lines(input) {
		if !r.match(l) {
			return true
		}
	}
	return false
}

// grepLines: grep -E (or -Ev) printing the selected lines, each newline-terminated; ok=false when grep refuses the pattern.
func grepLines(pat string, icase, invert bool, input string) (string, bool) {
	r := getRx(engTRE, pat, icase, false)
	if r.bad {
		return "", false
	}
	var b strings.Builder
	for _, l := range lines(input) {
		if r.match(l) != invert {
			b.WriteString(l)
			b.WriteByte('\n')
		}
	}
	return b.String(), true
}

// grepO: grep -oE: every leftmost-longest non-empty match on every line, one per output line.
func grepO(pat string, icase bool, input string) (string, bool) {
	r := getRx(engTRE, pat, icase, true)
	if r.bad {
		return "", false
	}
	var b strings.Builder
	for _, l := range lines(input) {
		recordMatch(r, l)
		ll := toL1(l)
		for _, m := range r.re.FindAllStringIndex(ll, -1) {
			if m[1] > m[0] {
				b.WriteString(fromL1(ll[m[0]:m[1]]))
				b.WriteByte('\n')
			}
		}
	}
	return b.String(), true
}

// sedSub: one `s/pat/repl/[g]` (ERE when ere, BRE otherwise) over one line, POSIX leftmost-longest; repl is sed's
// replacement text (& and \n are live). ok=false where sed refuses the expression.
func sedSubLine(r *rx, line, repl string, global bool) string {
	if r.bad {
		return line
	}
	recordMatch(r, line)
	ll := toL1(line)
	idx := r.re.FindAllStringSubmatchIndex(ll, -1)
	if len(idx) == 0 {
		return line
	}
	if !global {
		idx = idx[:1]
	}
	var b strings.Builder
	last := 0
	prevEnd := -1
	for _, m := range idx {
		if m[0] == m[1] && m[0] == prevEnd {
			continue
		}
		b.WriteString(ll[last:m[0]])
		b.WriteString(expandSedRepl(repl, ll, m))
		last = m[1]
		prevEnd = m[1]
	}
	b.WriteString(ll[last:])
	return fromL1(b.String())
}

func expandSedRepl(repl, s string, m []int) string {
	if !strings.ContainsAny(repl, "&\\") {
		return toL1(repl)
	}
	var b strings.Builder
	for i := 0; i < len(repl); i++ {
		c := repl[i]
		if c == '&' {
			b.WriteString(s[m[0]:m[1]])
			continue
		}
		if c == '\\' && i+1 < len(repl) {
			i++
			d := repl[i]
			if d >= '1' && d <= '9' {
				g := int(d - '0')
				if 2*g+1 < len(m) && m[2*g] >= 0 {
					b.WriteString(s[m[2*g]:m[2*g+1]])
				}
				continue
			}
			if d == 'n' {
				b.WriteByte('\n')
				continue
			}
			b.WriteString(toL1(string([]byte{d})))
			continue
		}
		b.WriteString(toL1(string([]byte{c})))
	}
	return b.String()
}

// sedRun applies a list of substitutions to every line of input, as `sed -E -e … -e …` does, and reproduces the
// output's final-newline rule (BSD sed keeps a missing one missing).
type sedExpr struct {
	r      *rx
	repl   string
	global bool
}

func sedRun(input string, exprs []sedExpr) string {
	if input == "" {
		return ""
	}
	trail := strings.HasSuffix(input, "\n")
	ls := lines(input)
	for i, l := range ls {
		for _, e := range exprs {
			l = sedSubLine(e.r, l, e.repl, e.global)
		}
		ls[i] = l
	}
	out := strings.Join(ls, "\n")
	if trail {
		out += "\n"
	}
	return out
}

func sedE(pat, repl string, global bool) sedExpr {
	return sedExpr{getRx(engTRE, pat, false, true), repl, global}
}

// awkRx: a dynamic regex in BWK awk.
func awkRx(pat string) *rx { return getRx(engBWK, pat, false, false) }

// awkV applies BWK's -v escape processing to a value.
func awkV(v string) string {
	if !strings.Contains(v, "\\") {
		return v
	}
	var b strings.Builder
	for i := 0; i < len(v); i++ {
		c := v[i]
		if c != '\\' || i+1 >= len(v) {
			b.WriteByte(c)
			continue
		}
		i++
		d := v[i]
		switch d {
		case 'n':
			b.WriteByte('\n')
		case 't':
			b.WriteByte('\t')
		case 'f':
			b.WriteByte('\f')
		case 'r':
			b.WriteByte('\r')
		case 'b':
			b.WriteByte('\b')
		case 'v':
			b.WriteByte('\v')
		case 'a':
			b.WriteByte(7)
		case '\\':
			b.WriteByte('\\')
		case '"':
			b.WriteByte('"')
		default:
			if d >= '0' && d <= '7' {
				n := 0
				k := 0
				for k < 3 && i < len(v) && v[i] >= '0' && v[i] <= '7' {
					n = n*8 + int(v[i]-'0')
					i++
					k++
				}
				i--
				b.WriteByte(byte(n))
			} else {
				b.WriteByte(d)
			}
		}
	}
	return b.String()
}
