package main

// segment-table.go: the floor_seg_* helpers of bin/library-admission.sh.

import (
	"sort"
	"strconv"
	"strings"
)

// segLines: FLOOR_SEGS as `printf '%s\n' "$FLOOR_SEGS"` feeds it.
func (g *guard) segLines() []string { return plines(g.segs) }

// segVals: `printf '%s\n' "$FLOOR_SEGS" | sed -n "s/^TAG:<id>://p"` as a list.
func (g *guard) segVals(tag string, id string) []string {
	pfx := tag + ":" + id + ":"
	var out []string
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, pfx) {
			out = append(out, l[len(pfx):])
		}
	}
	return out
}

// segArgsText: "$(… sed -n "s/^SEGA:<id>://p")" — the args joined by newlines, trailing newlines dropped.
func (g *guard) segArgsText(id string) string { return cs(joinNL(g.segVals("SEGA", id))) }

func joinNL(xs []string) string {
	if len(xs) == 0 {
		return ""
	}
	return strings.Join(xs, "\n") + "\n"
}

// segRedirTargets: sed -n "s/^SEGR:<id>:[^:]*://p"
func (g *guard) segRedirTargets(id string) []string {
	pfx := "SEGR:" + id + ":"
	var out []string
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, pfx) {
			r := l[len(pfx):]
			if k := strings.IndexByte(r, ':'); k >= 0 {
				out = append(out, r[k+1:])
			}
		}
	}
	return out
}

// _floor_seg_ids <cmd-ERE> [ci]
func (g *guard) segIDs(re string, ci bool) []string {
	fsre := strings.TrimPrefix(re, "^")
	fsre = strings.TrimSuffix(fsre, "$")
	r := getRx(engTRE, "^SEGC:[0-9]+:"+fsre+"$", ci, false)
	if r.bad {
		return nil
	}
	var ids []int
	for _, l := range lines(g.segs + "\n") {
		if r.match(l) {
			s := strings.TrimPrefix(l, "SEGC:")
			if k := strings.IndexByte(s, ':'); k >= 0 {
				s = s[:k]
			}
			if s == "" || !isAllDigits(s) {
				continue
			}
			n, _ := strconv.Atoi(s)
			ids = append(ids, n)
		}
	}
	sorted := true
	for i := 1; i < len(ids); i++ {
		if ids[i] <= ids[i-1] {
			sorted = false
		}
	}
	if !sorted {
		sort.Ints(ids)
		u := ids[:0]
		for i, v := range ids {
			if i == 0 || v != ids[i-1] {
				u = append(u, v)
			}
		}
		ids = u
	}
	out := make([]string, len(ids))
	for i, v := range ids {
		out[i] = strconv.Itoa(v)
	}
	return out
}

// _floor_seg_argtab
func (g *guard) segArgtab() bool {
	if g.tabValid && g.tabKey == g.segs {
		return g.tabRC
	}
	g.tabValid = true
	g.tabKey = g.segs
	g.tabRC = false
	var ids, args []string
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			if p < 0 {
				ids = append(ids, "")
				args = append(args, s)
				continue
			}
			ids = append(ids, s[:p])
			args = append(args, s[p+1:])
		} else if strings.HasPrefix(l, "SEGR:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			r := s[p+1:]
			q := strings.IndexByte(r, ':')
			ids = append(ids, awkSubstr(s, 1, p))
			args = append(args, r[q+1:])
		}
	}
	ids = append(ids, "@")
	args = append(args, "@END@")
	ftr := strings.Join(args, "\n")
	fte := g.expandPaths(ftr)
	ftn := len(plines(ftr))
	if ftn != len(plines(fte)) {
		return false
	}
	if !strings.HasSuffix(ftr, "@END@") || !strings.HasSuffix(fte, "@END@") {
		return false
	}
	g.tabIDs = append(append([]string{}, ids...), ids...)
	g.tabArgs = append(plines(ftr), plines(fte)...)
	g.tabRC = true
	return true
}

// floor_seg_has <cmd-ERE> [arg-ERE ...]
func (g *guard) segHas(cmdRE string, argREs ...string) bool {
	if g.segs == "" {
		return false
	}
	if len(argREs) > 0 && g.segArgtab() {
		sids := g.segIDs(cmdRE, true)
		if len(sids) == 0 {
			return false
		}
		for _, are := range argREs {
			r := getRx(engTRE, are, false, false)
			if r.bad {
				return false
			}
			C := map[string]bool{}
			for _, s := range sids {
				C[s] = true
			}
			O := map[string]bool{}
			var next []string
			for i, a := range g.tabArgs {
				if r.match(a) {
					id := g.tabIDs[i]
					if C[id] && !O[id] {
						O[id] = true
						next = append(next, id)
					}
				}
			}
			sids = next
			if len(sids) == 0 {
				return false
			}
		}
		return true
	}
	for _, sid := range g.segIDs(cmdRE, true) {
		sargs := cs(joinNL(g.segVals("SEGA", sid)) + joinNL(g.segRedirTargets(sid)))
		sexp := g.expandPaths(sargs)
		if sexp != sargs {
			sargs = sargs + "\n" + sexp
		}
		ok := true
		for _, are := range argREs {
			if !grepQ(are, false, sargs+"\n") {
				ok = false
				break
			}
		}
		if ok {
			return true
		}
	}
	return false
}

// floor_seg_shells_all_named_scripts
func (g *guard) segShellsAllNamedScripts() bool {
	if g.segs == "" {
		return false
	}
	any := false
	for _, ssid := range g.segIDs(`(/[a-zA-Z0-9_/.-]*/)?(sh|bash|zsh|dash|ksh|fish|ash|csh|tcsh)`, false) {
		args := g.segVals("SEGA", ssid)
		ssarg := ""
		if len(args) > 0 {
			ssarg = args[0]
		}
		if ssarg == "-c" || fnmatch("-[a-zA-Z]*c", ssarg, false) {
			sscode := ""
			if len(args) > 1 {
				sscode = args[1]
			}
			if sscode == "" {
				return false
			}
			ssnext := ""
			best := -1
			me := awkNum(ssid)
			for _, l := range g.segLines() {
				if m := reSegcID.FindStringSubmatch(l); m != nil {
					v := awkNum(m[1])
					if v > me && (best < 0 || v < best) {
						best = v
					}
				}
			}
			if best >= 0 {
				ssnext = strconv.Itoa(best)
			}
			if ssnext == "" || !hasLinePrefix(g.segs, "SEGI:"+ssnext+":") {
				continue
			}
			if strings.Contains(sscode, "@SUB@") || strings.Contains(sscode, "`") {
				return false
			}
			if grepQ(`(^|[^[:alnum:]_-])(eval|source)([^[:alnum:]_-]|$)|(^|[;&|(])[[:space:]]*\.[[:space:]]|/+dev/+(stdin|fd)|/+proc/`, false, sscode+"\n") {
				return false
			}
			if len(g.segIDs(`(eval|source|\.)`, false)) > 0 {
				return false
			}
			if strings.Contains(g.segCmd, "xargs") {
				for _, r := range lines(cs(g.xargsReplstrs()) + "\n") {
					if r != "" && strings.Contains(sscode, r) {
						return false
					}
				}
			}
			if len(g.segIDs(`(/[a-zA-Z0-9_/.-]*/)?(python[0-9.]*|pypy[0-9.]*|perl|ruby|node|nodejs|php|lua|luajit|osascript)`, false)) > 0 && !g.segInterpsAllProgrammed() {
				return false
			}
			any = true
			continue
		}
		if ssarg == "" {
			return false
		}
		op, ok := g.shFirstOperand(ssid)
		if !ok {
			return false
		}
		if op == "" || op == "-" || strings.HasPrefix(op, "-") || op == "/dev/stdin" || strings.HasPrefix(op, "/dev/fd/") {
			return false
		}
		any = true
	}
	return any
}

func hasLinePrefix(text, pfx string) bool {
	for _, l := range plines(text) {
		if strings.HasPrefix(l, pfx) {
			return true
		}
	}
	return false
}

// _floor_xargs_replstrs
func (g *guard) xargsReplstrs() string {
	var w []string
	for _, l := range plines(g.segCmd) {
		w = append(w, awkFields(l)...)
	}
	n := len(w)
	W := func(i int) string {
		if i >= 1 && i <= n {
			return w[i-1]
		}
		return ""
	}
	var b strings.Builder
	for i := 1; i <= n; i++ {
		bs := W(i)
		if k := strings.LastIndexByte(bs, '/'); k >= 0 {
			bs = bs[k+1:]
		}
		if bs != "xargs" {
			continue
		}
		for j := i + 1; j <= n; j++ {
			t := W(j)
			r := ""
			if t == "--" {
				break
			}
			if !strings.HasPrefix(t, "-") {
				break
			}
			if t == "--replace" {
				r = "{}"
			} else if strings.HasPrefix(t, "--replace=") {
				r = t[10:]
			} else if awkSubstr(t, 2, 1) != "-" {
				for k := 2; k <= len(t); k++ {
					c := t[k-1]
					if c == 'I' || c == 'J' {
						r = awkSubstr2(t, k+1)
						if r == "" {
							j++
							r = W(j)
						}
						break
					}
					if c == 'i' {
						r = awkSubstr2(t, k+1)
						if r == "" {
							r = "{}"
						}
						break
					}
					if strings.IndexByte("nLPsdEaRS", c) >= 0 {
						if k == len(t) {
							j++
						}
						break
					}
				}
			}
			r = strings.NewReplacer("\"", "", "'", "").Replace(r)
			if r != "" {
				b.WriteString(r + "\n")
			}
		}
	}
	return b.String()
}

// awkFields: default FS splitting (blanks: space, tab, newline).
func awkFields(l string) []string {
	return strings.FieldsFunc(l, func(r rune) bool { return r == ' ' || r == '\t' || r == '\n' })
}

// _floor_sh_first_operand <seg-id>
func (g *guard) shFirstOperand(id string) (string, bool) {
	skip := false
	dd := false
	for _, a := range g.splitGlob(strings.NewReplacer(" ", "\n", "\t", "\n").Replace(g.segArgsText(id))) {
		if skip {
			skip = false
			continue
		}
		if dd {
			return a, true
		}
		switch {
		case a == "--":
			dd = true
		case a == "--rcfile" || a == "--init-file":
			skip = true
		case strings.HasPrefix(a, "--"):
		case a == "-":
			return "-", true
		case fnmatch("-*c*", a, false) || fnmatch("-*s*", a, false) || fnmatch("+*c*", a, false) || fnmatch("+*s*", a, false):
			return "", false
		case fnmatch("-*o*", a, false) || fnmatch("-*O*", a, false) || fnmatch("+*o*", a, false) || fnmatch("+*O*", a, false):
			skip = true
		case strings.HasPrefix(a, "-") || strings.HasPrefix(a, "+"):
		default:
			return a, true
		}
	}
	return "", false
}

// floor_seg_all_inert [<own-cmd-ERE>]
func (g *guard) segAllInert(own string) bool {
	if g.segs == "" {
		return false
	}
	ownRx := awkRx(awkV(own))
	n := 0
	bad := false
	for _, l := range g.segLines() {
		if !strings.HasPrefix(l, "SEGC:") {
			continue
		}
		c := reSegcPrefix.ReplaceAllString(l, "")
		n++
		if !reInertCmd.MatchString(c) {
			if own == "" {
				bad = true
			} else {
				if ownRx.bad {
					return false // awk dies: the pipeline's status is awk's
				}
				if !ownRx.match(c) {
					bad = true
				}
			}
		}
	}
	return n > 0 && !bad
}

// floor_seg_sink_text_clear <sink-ERE> <flat-text>
func (g *guard) segSinkTextClear(sink, text string) bool {
	if g.segs == "" {
		return false
	}
	C := map[int]string{}
	A := map[int]string{}
	seen := map[int]bool{}
	M := 0
	for _, l := range g.segLines() {
		if !strings.HasPrefix(l, "SEGC:") && !strings.HasPrefix(l, "SEGA:") {
			continue
		}
		k := l[3]
		s := l[5:]
		p := strings.IndexByte(s, ':')
		var id int
		var v string
		if p < 0 {
			id = 0
			v = s
		} else {
			id = awkNum(s[:p])
			v = s[p+1:]
		}
		if k == 'C' {
			C[id] = v
		} else {
			A[id] = A[id] + " " + v
		}
		if id > M {
			M = id
		}
		seen[id] = true
	}
	t := text
	for i := 1; i <= M; i++ {
		if !seen[i] {
			continue
		}
		b := C[i]
		if !reSinkTextCmd.MatchString(b) {
			continue
		}
		if strings.Contains(A[i], "@SUB@") || strings.Contains(A[i], "`") {
			continue
		}
		span := C[i] + A[i]
		if span == "" {
			continue
		}
		var o strings.Builder
		for {
			q := strings.Index(t, span)
			if q < 0 {
				break
			}
			o.WriteString(t[:q] + C[i])
			t = t[q+len(span):]
		}
		t = o.String() + t
	}
	stv := cs("@OK@\n" + t + "\n")
	return !grepQ(sink, true, stv+"\n")
}

// floor_seg_flat_clear <cmd-ERE> <danger-ERE>
func (g *guard) segFlatClear(cmdRE, danger string) bool {
	if g.segs == "" {
		return false
	}
	any := false
	for _, id := range g.segIDs(cmdRE, false) {
		any = true
		fcargs := strings.ReplaceAll(joinNL(g.segVals("SEGA", id)), "\n", " ")
		if strings.Contains(fcargs, "@SUB@") || strings.Contains(fcargs, "`") {
			return false
		}
		if grepQ(danger, true, " "+fcargs+"\n") {
			return false
		}
	}
	if !any {
		return false
	}
	return g.segAllInert("^(" + cmdRE + ")$")
}

// floor_seg_interps_all_programmed
func (g *guard) segInterpsAllProgrammed() bool {
	if g.segs == "" {
		return false
	}
	any := false
	for _, id := range g.segIDs(`(/[a-zA-Z0-9_/.-]*/)?(python[0-9.]*|pypy[0-9.]*|perl|ruby|node|nodejs|php|lua|luajit|osascript)`, false) {
		cv := g.segVals("SEGC", id)
		ipcmd := ""
		if len(cv) > 0 {
			ipcmd = cv[0]
		}
		if k := strings.LastIndexByte(ipcmd, '/'); k >= 0 {
			ipcmd = ipcmd[k+1:]
		}
		prog := false
		for _, a := range g.splitGlob(strings.NewReplacer(" ", "\n", "\t", "\n").Replace(g.segArgsText(id))) {
			if a == "-" || fnmatch("/*dev/*stdin", a, false) || fnmatch("/*dev/*fd/*", a, false) {
				return false
			}
			ca := ipcmd + ":" + a
			switch {
			case anyGlob(ca, "python*:-c*", "python*:-m*", "python*:-[a-zA-Z]*[cm]", "pypy*:-c*", "pypy*:-m*", "pypy*:-[a-zA-Z]*[cm]"):
				prog = true
			case anyGlob(ca, "perl:-e*", "perl:-E*", "perl:-[a-zA-Z]*[eE]", "ruby:-e*", "ruby:-[a-zA-Z]*e"):
				prog = true
			case anyGlob(ca, "lua*:-e*", "osascript:-e*", "node*:-e*", "node*:-p*", "node*:--eval*", "node*:--print*"):
				prog = true
			case anyGlob(ca, "php:-r*", "php:-f*", "php:-[a-zA-Z]*[rf]"):
				prog = true
			case anyGlob(ca, "*:-*"):
			default:
				prog = true
			}
			if prog {
				break
			}
		}
		if !prog {
			return false
		}
		any = true
	}
	return any
}

func anyGlob(s string, pats ...string) bool {
	for _, p := range pats {
		if fnmatch(p, s, false) {
			return true
		}
	}
	return false
}

// floor_seg_flagval <cmd-ERE> <flag-name-ERE> <value-ERE> [--short]
func (g *guard) segFlagval(cmdRE, flagRE, valRE string, short bool) bool {
	if g.segs == "" {
		return false
	}
	c := awkRx(awkV(cmdRE))
	f := awkRx(awkV(flagRE))
	v := awkRx(awkV(valRE))
	if c.bad || f.bad || v.bad {
		return false
	}
	OK := map[int]bool{}
	var okOrder []int
	N := map[int][]string{}
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkNum(awkSubstr(s, 1, p))
			if p < 0 {
				id = 0
			}
			if c.match(awkSubstr2(s, p+2)) {
				if !OK[id] {
					okOrder = append(okOrder, id)
				}
				OK[id] = true
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkNum(awkSubstr(s, 1, p))
			N[id] = append(N[id], awkSubstr2(s, p+2))
		}
	}
	sv := func(t, nx string, hasnx bool, seen *bool) bool {
		if !short || !reDashLetter.MatchString(t) {
			return false
		}
		n := len(t)
		for k := 2; k <= n; k++ {
			L := t[k-1 : k]
			if !isAlpha(L[0]) {
				return false
			}
			if f.match("-" + L) {
				*seen = true
				if k < n {
					return v.match(t[k:])
				}
				return hasnx && v.match(nx)
			}
		}
		return false
	}
	var pend []int
	for _, id := range okOrder {
		a := N[id]
		seen := false
		SEEN := false
		for i := 1; i <= len(a); i++ {
			t := a[i-1]
			nx := ""
			if i < len(a) {
				nx = a[i]
			}
			p := strings.IndexByte(t, '=')
			if p >= 0 {
				if f.match(t[:p]) {
					seen = true
					if v.match(t[p+1:]) {
						return true
					}
				}
			} else if f.match(t) {
				seen = true
				if i < len(a) && v.match(a[i]) {
					return true
				}
			}
			if sv(t, nx, i < len(a), &SEEN) {
				return true
			}
		}
		if seen || SEEN {
			pend = append(pend, id)
		}
	}
	for _, id := range pend {
		raw := g.segArgsText(strconv.Itoa(id))
		if raw == "" {
			continue
		}
		a := plines(g.expandPaths(raw))
		for i := 1; i <= len(a); i++ {
			t := a[i-1]
			nx := ""
			if i < len(a) {
				nx = a[i]
			}
			p := strings.IndexByte(t, '=')
			if p >= 0 {
				if f.match(t[:p]) && v.match(t[p+1:]) {
					return true
				}
			} else if f.match(t) && i < len(a) && v.match(a[i]) {
				return true
			}
			dummy := false
			if sv(t, nx, i < len(a), &dummy) {
				return true
			}
		}
	}
	return false
}

// floor_seg_degraded
func (g *guard) segDegraded() bool { return g.segs == "" }
