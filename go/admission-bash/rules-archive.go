package main

// rules-archive.go: bin/admission-bash.sh lines 1290-1789 — archives, extractors, in-place editors, plutil,
// interpreters and editors at a surface, tar/jq/dd, and the config dir's own redirects.

import (
	"regexp"
	"strconv"
	"strings"
)

const (
	tarXnoo   = `([[:space:]]+(-?[a-np-zA-NP-Z]{0,4}x[a-np-zA-NP-Z]{0,4}|--(extract|get))([[:space:]]|=|$))`
	tarXtok   = `^(-?[a-zA-Z]*x[a-zA-Z]*|--(extract|get)(=.*)?)$`
	extractor = `^([a-zA-Z0-9_./-]*/)?(unzip|ditto|patch|cpio|pax)$`
	archCmd   = `^SEGC:[0-9]+:([a-zA-Z0-9_./-]*/)?(tar|bsdtar|gtar|unzip|ditto|cpio|pax|patch)$`
	ipf       = `(-i([^[:alnum:]/-]|$)|-[[:alpha:]]*i([^[:alnum:]/-]|$)|--in-?place)`
	pluSeg    = `^SEGC:[0-9]+:([a-zA-Z0-9_./-]*/)?plutil$`
	pluWmode  = `^(-replace|-insert|-remove|-convert|-create)$`
	awkWrite  = `(print|printf)[^>|]*(>[^&]|\|)|system[[:space:]]*\(|^-i[[:space:]]*inplace$|^inplace$|^--inplace`
	tarCtok   = `^(-[A-Za-z]*[cru][A-Za-z]*|--(create|append|update|catenate|concatenate))$`
	cfgSessW  = `(MEMORY|projects)(/|$)`
)

// floor_seg_unwrap <cmd-ERE>
func (g *guard) segUnwrap(re string) {
	if g.segs == "" {
		return
	}
	rx := awkRx(re)
	base := func(t string) string {
		if k := strings.LastIndexByte(t, '/'); k >= 0 {
			t = t[k+1:]
		}
		return lowerASCII(t)
	}
	stop := func(t string) bool { return reUwStop.MatchString(base(t)) }
	shell := func(t string) bool { return reUwShell.MatchString(base(t)) }
	for round := 1; round <= 3; round++ {
		// the awk
		CW := map[int]string{}
		A := map[int][]string{}
		R := map[int][]string{}
		DONE := map[int]bool{}
		MAX := 0
		idof := func(l string) (int, string) {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			return awkNum(awkSubstr(s, 1, p)), awkSubstr2(s, p+2)
		}
		for _, l := range g.segLines() {
			switch {
			case strings.HasPrefix(l, "SEGW:"):
				id, _ := idof(l)
				if id > MAX {
					MAX = id
				}
			case strings.HasPrefix(l, "SEGC:"):
				id, v := idof(l)
				CW[id] = v
				if id > MAX {
					MAX = id
				}
			case strings.HasPrefix(l, "SEGA:"):
				id, v := idof(l)
				A[id] = append(A[id], v)
			case strings.HasPrefix(l, "SEGR:"):
				id, v := idof(l)
				R[id] = append(R[id], v)
			case strings.HasPrefix(l, "SEGU:"):
				id, _ := idof(l)
				DONE[id] = true
			}
		}
		var out strings.Builder
		nid := MAX
		died := false
		for id := 1; id <= MAX && !died; id++ {
			c, ok := CW[id]
			if !ok || DONE[id] {
				continue
			}
			if rx.bad {
				died = true
				break
			}
			if rx.match(lowerASCII(c)) || stop(c) || shell(c) {
				continue
			}
			a := A[id]
			for k := 1; k <= len(a); k++ {
				t := a[k-1]
				if stop(t) {
					break
				}
				if rx.match(lowerASCII(t)) {
					nid++
					ns := strconv.Itoa(nid)
					out.WriteString("SEGU:" + strconv.Itoa(id) + ":\n")
					out.WriteString("SEGW:" + ns + ":" + t + "\n")
					out.WriteString("SEGC:" + ns + ":" + t + "\n")
					for m := k + 1; m <= len(a); m++ {
						out.WriteString("SEGA:" + ns + ":" + a[m-1] + "\n")
					}
					for _, r := range R[id] {
						out.WriteString("SEGR:" + ns + ":" + r + "\n")
					}
					break
				}
				if shell(t) {
					for m := k + 1; m <= len(a); m++ {
						if reUwCode.MatchString(a[m-1]) {
							if m < len(a) && round < 3 {
								out.WriteString("SEGU:" + strconv.Itoa(id) + ":\n")
								out.WriteString("BODY:" + a[m] + "\n")
							}
							break
						}
						if !strings.HasPrefix(a[m-1], "-") {
							break
						}
					}
					break
				}
			}
		}
		if died {
			return
		}
		suwo := cs(out.String())
		if suwo == "" {
			return
		}
		var add strings.Builder
		var bodies []string
		for _, l := range plines(suwo) {
			if strings.HasPrefix(l, "BODY:") {
				bodies = append(bodies, l[5:])
			} else {
				add.WriteString(l + "\n")
			}
		}
		suwadd := cs(add.String())
		suwmax := -1
		for _, l := range append(plines(g.segs), plines(suwadd)...) {
			if m := reUwMax.FindStringSubmatch(l); m != nil {
				if v := awkNum(m[1]); v > suwmax {
					suwmax = v
				}
			}
		}
		if suwmax < 0 {
			suwmax = 0
		}
		suwb := cs(joinNL(bodies))
		if suwb != "" {
			var bb strings.Builder
			off := suwmax
			for _, body := range readLines(suwb + "\n") {
				for _, l := range lines(normalizeAwk(body)) {
					if !strings.HasPrefix(l, "SEG") {
						continue
					}
					f := strings.Split(l, ":")
					if len(f) >= 2 {
						f[1] = strconv.Itoa(awkNum(f[1]) + off)
					}
					if f[0] == "SEGF" && len(f) >= 3 {
						f[2] = strconv.Itoa(awkNum(f[2]) + off)
					}
					bb.WriteString(strings.Join(f, ":") + "\n")
				}
				off += 1000
			}
			suwadd = suwadd + "\n" + cs(bb.String())
		}
		g.segs = g.segs + "\n" + suwadd
		if suwb == "" {
			return
		}
	}
}

var (
	reUwStop  = regexp.MustCompile(`^(echo|printf|grep|egrep|fgrep|rg|ag|ack|comm|man|which|whereis|whatis|apropos|type|tldr|find)$`)
	reUwShell = regexp.MustCompile(`^(sh|bash|zsh|ksh|dash|ash|busybox)$`)
	reUwCode  = regexp.MustCompile(`^(-[a-zA-Z]*c|--command)$`)
	reUwMax   = regexp.MustCompile(`^SEG[WC]:([0-9][0-9]*):`)
	reSegcNum = regexp.MustCompile(`^SEGC:([0-9][0-9]*):`)
)

// _arch_ids
func (g *guard) archIDs() []string {
	sel, _ := grepLines(archCmd, false, false, g.segs+"\n")
	var ids []int
	seen := map[int]bool{}
	for _, l := range lines(sel) {
		if m := reSegcNum.FindStringSubmatch(l); m != nil {
			v := awkNum(m[1])
			if !seen[v] {
				seen[v] = true
				ids = append(ids, v)
			}
		}
	}
	sortInts(ids)
	out := make([]string, len(ids))
	for i, v := range ids {
		out[i] = strconv.Itoa(v)
	}
	return out
}

func (g *guard) archCmdOf(id string) string {
	v := g.segVals("SEGC", id)
	if len(v) == 0 {
		return ""
	}
	return v[0]
}
func (g *guard) archRd(id string) string { return cs(joinNL(g.segRedirTargets(id))) }
func (g *guard) archRdOut(id string) string {
	sel, _ := grepLines(`^SEGR:`+id+`:(>|>>|>\||[0-9]+>>?):`, false, false, g.segs+"\n")
	var b strings.Builder
	for _, l := range lines(sel) {
		if m := reSegRTarget.FindStringIndex(l); m != nil {
			b.WriteString(l[m[1]:] + "\n")
		}
	}
	return cs(b.String())
}
func (g *guard) archNamesCfg(t string) bool {
	return grepQ(g.cfgTok, false, t+"\n"+g.expandPaths(t)+"\n")
}

// arch_dests <letter> <long-ERE> <dashless-first-arg>
func archDests(text, l, long string, bare bool) string {
	var b strings.Builder
	take := false
	n := 0
	for _, t := range plines(text) {
		if t == "" {
			continue
		}
		n++
		if take {
			b.WriteString(t + "\n")
			take = false
			continue
		}
		re := `^(-[A-Za-z]*` + l + `|` + long + `)$`
		if bare && n == 1 {
			re = `^(-?[A-Za-z]*` + l + `|` + long + `)$`
		}
		if fnmatch("--*=*", t, false) {
			if grepQ(`^(`+long+`)=`, false, t) {
				b.WriteString(t[strings.IndexByte(t, '=')+1:] + "\n")
			}
			continue
		}
		if grepQ(re, false, t) {
			take = true
		} else if fnmatch("-*"+l+"[![:alpha:]]*", t, false) && grepQ(`^-[A-Za-z]*`+l+`[^A-Za-z]`, false, t) {
			b.WriteString(sedRun(t+"\n", []sedExpr{sedE(`^-[A-Za-z]*`+l, "", false)}))
		}
	}
	return cs(b.String())
}

func archLastOperand(text string) string {
	alo := ""
	for _, t := range plines(text) {
		if t == "" || strings.HasPrefix(t, "-") {
			continue
		}
		alo = t
	}
	return alo
}

type archClass struct {
	ro, cwd bool
	dest    string
}

// arch_seg_class <cmd-basename> <args>
func archSegClass(name, args string) (archClass, bool) {
	c := archClass{cwd: true}
	switch name {
	case "tar", "bsdtar", "gtar":
		if !grepQ(tarXtok, false, args+"\n") {
			c.ro = true
		}
		c.dest = archDests(args, "C", "--directory", true)
	case "unzip":
		if grepQ(`^-[A-Za-z]*[ltvzpc][A-Za-z]*$`, false, args+"\n") {
			c.ro = true
		}
		c.dest = archDests(args, "d", "--directory", false)
	case "cpio":
		if grepQ(`^(-[A-Za-z]*t[A-Za-z]*|--list)$`, false, args+"\n") {
			c.ro = true
		}
		c.dest = archDests(args, "D", "--directory", false)
	case "pax":
		if grepQ(`^-[A-Za-z]*r[A-Za-z]*$`, false, args+"\n") {
			if grepQ(`^-[A-Za-z]*w[A-Za-z]*$`, false, args+"\n") {
				c.cwd = false
				c.dest = archLastOperand(args)
			}
		} else {
			c.ro = true
		}
	case "ditto":
		c.cwd = false
		c.dest = archLastOperand(args)
	default:
		return c, false
	}
	return c, true
}

func (g *guard) archSegOutbound(name, args string) bool {
	c, ok := archSegClass(name, args)
	if !ok {
		return false
	}
	if c.dest != "" {
		if grepQ(g.cfgTok, false, c.dest+"\n"+g.expandPaths(c.dest)+"\n") {
			return false
		}
		return true
	}
	return c.ro || c.cwd
}

func (g *guard) archCfgOutbound() bool {
	if g.segs == "" {
		return false
	}
	seen := false
	for _, id := range g.archIDs() {
		args := g.segArgsText(id)
		all := args + "\n" + g.archRd(id)
		if !g.archNamesCfg(all) {
			continue
		}
		seen = true
		if g.archNamesCfg(g.archRdOut(id)) {
			return false
		}
		if !g.archNamesCfg(args) {
			continue
		}
		if !g.archSegOutbound(gbase(g.archCmdOf(id)), args) {
			return false
		}
	}
	return seen
}

func (g *guard) archAnyWritesCwd() bool {
	if g.segs == "" {
		return false
	}
	for _, id := range g.archIDs() {
		c, ok := archSegClass(gbase(g.archCmdOf(id)), g.segArgsText(id))
		if !ok {
			return true
		}
		if !c.ro && c.dest == "" {
			return true
		}
	}
	return false
}

// plu_o_values, plu_split, plu_classify
func pluOValues(args string) string {
	var b strings.Builder
	take := false
	for _, t := range plines(args) {
		if take {
			b.WriteString(t + "\n")
			take = false
			continue
		}
		if t == "-o" {
			take = true
		}
	}
	return b.String()
}

func pluSplit(args string) string {
	var b strings.Builder
	post, skip := false, false
	for _, t := range plines(args) {
		if t == "" {
			continue
		}
		if skip {
			skip = false
			b.WriteString("M:" + t + "\n")
			continue
		}
		switch t {
		case "-replace", "-insert", "-remove", "-convert", "-create", "-extract":
			post = true
			skip = true
			b.WriteString("M:" + t + "\n")
			continue
		}
		if post {
			switch t {
			case "-array", "-dict":
				b.WriteString("M:" + t + "\n")
				continue
			case "-bool", "-integer", "-float", "-string", "-date", "-data", "-xml", "-json", "-plist":
				skip = true
				b.WriteString("M:" + t + "\n")
				continue
			}
		}
		b.WriteString("O:" + t + "\n")
	}
	return b.String()
}

func (g *guard) pluClassify() string {
	if g.segs == "" {
		return ""
	}
	sel, _ := grepLines(pluSeg, false, false, g.segs+"\n")
	var ids []int
	seen := map[int]bool{}
	for _, l := range lines(sel) {
		if m := reSegcNum.FindStringSubmatch(l); m != nil {
			v := awkNum(m[1])
			if !seen[v] {
				seen[v] = true
				ids = append(ids, v)
			}
		}
	}
	sortInts(ids)
	var b strings.Builder
	for _, idn := range ids {
		id := strconv.Itoa(idn)
		args := g.segArgsText(id)
		plout := cs(pluOValues(args))
		if plout != "" {
			for _, l := range plines(plout) {
				b.WriteString("W:" + l + "\n")
			}
		}
		mode := ""
		if grepQ(pluWmode, false, args+"\n") {
			sel, _ := grepLines(pluWmode, false, false, args+"\n")
			mode = lines(sel)[0]
		}
		div := false
		if mode == "-convert" && plout != "" {
			div = true
			if grepQ(`^-e$`, false, args+"\n") {
				div = false
			}
		}
		if mode != "" && !div {
			b.WriteString("X\n")
			sp := cs(pluSplit(args))
			for _, l := range plines(sp) {
				if strings.HasPrefix(l, "O:") {
					b.WriteString("W:" + l[2:] + "\n")
				}
			}
			for _, l := range plines(sp) {
				if strings.HasPrefix(l, "M:") {
					b.WriteString(l + "\n")
				}
			}
			for _, t := range g.segRedirTargets(id) {
				b.WriteString("W:" + t + "\n")
			}
		} else {
			b.WriteString("D\n")
		}
	}
	return b.String()
}

func sortInts(a []int) {
	for i := 1; i < len(a); i++ {
		for j := i; j > 0 && a[j] < a[j-1]; j-- {
			a[j], a[j-1] = a[j-1], a[j]
		}
	}
}

// seg_surface_read_only <surface-ERE>
func (g *guard) segSurfaceReadOnly(sre string) bool {
	if g.segs == "" {
		return false
	}
	srx := awkRx(sre)
	nwr := awkRx(segNowrite)
	word := map[string]string{}
	seen := map[string]bool{}
	var seenOrder []string
	unresolved, wordhit, arghit := false, false, false
	for _, l := range g.segLines() {
		m := reSegCA.FindStringIndex(l)
		if m == nil {
			continue
		}
		tag := l[3:4]
		val := l[m[1]:]
		n := awkSubstr(l, 6, m[1]-6)
		if strings.Contains(val, "$") || strings.Contains(val, "`") {
			unresolved = true
		}
		if srx.bad {
			return false
		}
		if tag == "C" {
			word[n] = val
			if srx.match(val) {
				wordhit = true
			}
		} else if srx.match(val) {
			arghit = true
			if !seen[n] {
				seenOrder = append(seenOrder, n)
			}
			seen[n] = true
		}
	}
	if unresolved || wordhit || !arghit {
		return false
	}
	for _, n := range seenOrder {
		if nwr.bad || !nwr.match(word[n]) {
			return false
		}
	}
	return true
}

var reSegCA = regexp.MustCompile(`^SEG[CA]:[0-9]+:`)

// seg_tool_at_surface <cmd-ERE> [<arg-ERE>]
func (g *guard) segToolAtSurface(cmdRE, argRE string) bool {
	for _, id := range g.segIDs(cmdRE, true) {
		tsa := g.segArgsText(id)
		if argRE != "" && !grepQ(argRE, false, tsa+"\n") {
			continue
		}
		if grepQ(g.surface, true, tsa+"\n"+g.expandPaths(tsa)+"\n") {
			return true
		}
	}
	return false
}

// tar_archive_at_surface
func (g *guard) tarArchiveAtSurface() bool {
	if !fnmatch("*[tT][aA][rR]*", g.segs, false) {
		return false
	}
	for _, id := range g.segIDs(`^([a-zA-Z0-9_./-]*/)?(tar|bsdtar|gtar)$`, true) {
		tca := g.segArgsText(id)
		first := plines(tca)[0]
		if grepQ(tarCtok, false, tca+"\n") || grepQ(`^[A-Za-z]*[cru][A-Za-z]*$`, false, first+"\n") {
			tcf := archDests(tca, "f", "--file", true)
			if tcf != "" && grepQ(g.surface, true, tcf+"\n"+g.expandPaths(tcf)+"\n") {
				return true
			}
		}
	}
	return false
}

// cfg_redirect_outside_allowlist
func (g *guard) cfgRedirectOutsideAllowlist() bool {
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
	in, ok := grepLines("^"+g.cfgRE, false, false, tg.String())
	if !ok {
		return false
	}
	return grepVQ("^"+g.cfgRE+cfgSessW, false, in)
}

func (g *guard) rulesArchive() {
	if fnmatch("*[tT][aA][rR]*", g.segs, false) || fnmatch("*[uU][nN][zZ][iI][pP]*", g.segs, false) || fnmatch("*[cC][pP][iI][oO]*", g.segs, false) || fnmatch("*[pP][aA][xX]*", g.segs, false) {
		g.segUnwrap(`^([^:]*/)?(tar|bsdtar|gtar|unzip|cpio|pax)$`)
	}
	archOut := g.archCfgOutbound()
	if !archOut {
		if g.segHas(`^([a-zA-Z0-9_./-]*/)?(tar|bsdtar|gtar)$`, tarXtok, g.cfgTok) {
			g.block("an archive is being extracted into the Helm config directory", "extract-into-cfg.argv")
		}
		if g.segHas(extractor, g.cfgTok) {
			g.block("an extractor is writing into the Helm config directory", "extractor-writes-cfg.argv")
		}
		if g.hit(cmdpos + `(tar|bsdtar|gtar)` + tarXnoo + `[^;&|]*(` + g.cfgRE + `|` + g.cfgdirRE + `([[:space:]/]|$))`) {
			g.block("an archive is being extracted into the Helm config directory", "extract-into-cfg.flat")
		}
		if g.hit(cmdpos + `(unzip|ditto|patch|cpio|pax)([[:space:]]|$)[^;&|]*(` + g.cfgRE + `|` + g.cfgdirRE + `([[:space:]/]|$))`) {
			g.block("an extractor is writing into the Helm config directory", "extractor-writes-cfg.flat")
		}
	}
	if fnmatch("*[tT][aA][rR]*", g.cmd, false) || fnmatch("*[uU][nN][zZ][iI][pP]*", g.cmd, false) || fnmatch("*[cC][pP][iI][oO]*", g.cmd, false) || fnmatch("*[pP][aA][xX]*", g.cmd, false) || fnmatch("*[dD][iI][tT][tT][oO]*", g.cmd, false) {
		aanc := uniqSorted(append(ancestors(g.cfgAbs), ancestors(g.liveDir)...))
		if g.archAncDest(aanc) {
			g.block("an archive is being extracted into the root, the home dir or a dir above the config dir — its members can land in the config dir", "extract-over-cfg-ancestor.argv")
		}
		var ar strings.Builder
		for _, a := range aanc {
			if a == "" {
				continue
			}
			ar.WriteString(ereQuote(a) + "|")
		}
		adest := `["']?((` + ar.String() + `~|\$HOME|\$\{HOME\})(/+\.\.?)*/*|/+(\.\.?/*)*)["']?`
		adir := `(-[a-zA-Z]*C[[:space:]]*|--directory[=[:space:]]+)` + adest
		axd := `[[:space:]]+(-[a-np-zA-NP-Z]*x[a-np-zA-NP-Z]*|--(extract|get))([[:space:]]|=|$)`
		if g.hit(cmdpos+`(tar|bsdtar|gtar)(`+tarXnoo+`|[^;&|]*`+axd+`)([^;&|]*[[:space:]])?`+adir+`([[:space:]]|$)`) ||
			g.hit(cmdpos+`(tar|bsdtar|gtar)[^;&|]*[[:space:]]`+adir+`([[:space:]][^;&|]*)?`+axd) ||
			g.hit(cmdpos+`(tar|bsdtar|gtar)([[:space:]]+-?|[^;&|]*[[:space:]]-)[a-np-zA-NP-Z]*x[a-np-zA-NP-Z]*C[[:space:]]*`+adest+`([[:space:]]|$)`) {
			g.block("an archive is being extracted into the root, the home dir or a dir above the config dir — its members can land in the config dir", "extract-over-cfg-ancestor.flat")
		}
	}
	if g.hit(`(^|[^[:alnum:]_])(sed|perl|python[0-9.]*|yq|gojq)[^;&|]*`+ipf+`[^;&|]*`+g.surface) && g.hitCS(ipf) {
		g.block("in-place edit of a Helm floor control surface", "inplace-floor-surface.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])dasel[^;&|]*[[:space:]](put|delete)[^;&|]*` + g.surface) {
		g.block("dasel is rewriting a Helm floor control surface in place", "dasel-at-surface.flat")
	}
	pluC := cs(g.pluClassify())
	var wt, mt strings.Builder
	for _, l := range plines(pluC) {
		if strings.HasPrefix(l, "W:") {
			wt.WriteString(l[2:] + "\n")
		}
		if strings.HasPrefix(l, "M:") {
			mt.WriteString(l[2:] + "\n")
		}
	}
	g.pluWT = cs(wt.String())
	pluMT := cs(mt.String())
	pluRO := false
	if pluC != "" {
		hasX := false
		for _, l := range plines(pluC) {
			if l == "X" {
				hasX = true
			}
		}
		pluRO = !hasX
	}
	metaOnly := false
	if pluMT != "" && grepQ(g.cfgTok, false, pluMT+"\n"+g.expandPaths(pluMT)+"\n") {
		if !(g.pluWT != "" && grepQ(g.cfgTok, false, g.pluWT+"\n"+g.expandPaths(g.pluWT)+"\n")) {
			metaOnly = true
		}
	}
	if g.pluWT != "" && grepQ(g.cfgTok, false, g.pluWT+"\n"+g.expandPaths(g.pluWT)+"\n") {
		g.block("plutil is rewriting a file inside the Helm config directory in place", "plutil-writes-cfg.argv")
	}
	if !pluRO && !g.sinkRO && !metaOnly {
		if g.hit(cmdpos + `plutil([[:space:]]+-[^[:space:]]+)*[[:space:]]+(-replace|-insert|-remove|-convert|-create)([[:space:]]|$)[^;&|]*` + g.surface) {
			g.block("plutil is rewriting a Helm floor control surface in place", "plutil-writes-cfg.flat")
		}
	}
	if !g.sinkRO && !g.segSurfaceReadOnly(g.surface) {
		if g.hit(`(^|[^[:alnum:]_])(python[0-9.]*|node|nodejs|ruby|perl|php|osascript|bun|deno)[[:space:]].*` + g.surface) {
			g.block("an interpreter is being pointed at a Helm floor control surface", "interpreter-at-surface.flat")
		}
	}
	if g.segToolAtSurface(`^([a-zA-Z0-9_./-]*/)?(ex|ed|vi|vim|nvim)$`, "") {
		g.block("a scriptable editor is being pointed at a Helm floor control surface", "editor-at-surface.argv")
	}
	if g.segToolAtSurface(`^([a-zA-Z0-9_./-]*/)?(awk|gawk|mawk|nawk)$`, awkWrite) {
		g.block("an awk program that writes or runs commands is being pointed at a Helm floor control surface", "awk-write-at-surface.argv")
	}
	if g.segDegraded() {
		if g.hit(cmdpos + `([a-zA-Z0-9_./-]*/)?(ex|ed|vi|vim|nvim)[[:space:]].*` + g.surface) {
			g.block("a scriptable editor is being pointed at a Helm floor control surface", "editor-at-surface.flat")
		}
		if g.hit(cmdpos + `([a-zA-Z0-9_./-]*/)?(awk|gawk|mawk|nawk)[[:space:]].*((print|printf)[^>|]*(>[^&]|\|)|system[[:space:]]*\(|-i[[:space:]]*inplace|--inplace).*` + g.surface) {
			g.block("an awk program that writes or runs commands is being pointed at a Helm floor control surface", "awk-write-at-surface.flat")
		}
	}
	if g.hit(`(^|[^[:alnum:]_])dd[^;&|]*` + g.surface) {
		g.block("dd rewrite aimed at a Helm floor control surface", "dd-at-surface.flat")
	}
	if g.tarArchiveAtSurface() {
		g.block("tar is writing its archive onto a Helm floor control surface", "tar-archive-at-surface.argv")
	}
	if g.hit(cmdpos + `([a-zA-Z0-9_./-]*/)?(tar|bsdtar|gtar)[[:space:]]+-?[a-su-wyz]*[cru][a-su-wyz]*f[[:space:]]+` + g.surface) {
		g.block("tar is writing its archive onto a Helm floor control surface", "tar-archive-at-surface.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])jq[^;&|]*` + g.surface + `[^;&|]*(--in-?place|[^[:alnum:]_./]-i([[:space:]]|$)|\| *sponge)`) {
		g.block("jq rewriting a Helm floor control surface", "jq-rewrites-surface.flat")
	}
	if g.hit(verbL + `(cp|mv|install|rsync)([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^-][^[:space:];&|]*[[:space:]][^;&|]*` + g.cfgdirRE + `/*([[:space:]]|[;&|"')}]|$)`) {
		g.block("a file-mutating command is writing INTO the Helm config directory", "mutate-into-cfg.flat")
	}
	if g.hit(verbL + `(rm|shred|truncate|ln|mv)([[:space:]]+-[^[:space:]]+)*[[:space:]][^;&|]*` + g.cfgdirRE + `/*([[:space:]]|[;&|"')}]|$)`) {
		g.block("a destructive command is aimed at the Helm config directory itself", "destructive-at-cfg.flat")
	}
	cfgdirTok := `^(` + g.cfgAbsRE + `|` + g.liveRE + `|~/\.claude|` + tildeCfg + `|\$HOME/\.claude|\$\{HOME\}/\.claude)(/+(bin|hooks|` + cfgSnapdir + `))?/*$`
	if g.segHas(`^([a-zA-Z0-9_./-]*/)?(rm|shred|truncate|ln|mv)$`, cfgdirTok) {
		g.block("a destructive command is aimed at the Helm config directory itself", "destructive-at-cfg.argv")
	}
	if g.cfgRedirectOutsideAllowlist() {
		rtail := "only MEMORY/ and projects/ are session-writable"
		if strings.Contains(g.cmd, "session-titles/") {
			rtail = "a session title is written with the file-write tool (Write) on its session-titles/ path, not a shell redirect"
		}
		g.block("shell redirect writing inside the Helm config directory — §3 private state; "+rtail, "redirect-into-cfg.path")
	}
}

func uniqSorted(xs []string) []string {
	m := map[string]bool{}
	var u []string
	for _, x := range xs {
		if !m[x] {
			m[x] = true
			u = append(u, x)
		}
	}
	sortStrings(u)
	return u
}

// arch_anc_dest
func (g *guard) archAncDest(aanc []string) bool {
	if g.segs == "" {
		return false
	}
	set := map[string]bool{}
	for _, a := range aanc {
		set[a] = true
	}
	for _, id := range g.archIDs() {
		c, ok := archSegClass(gbase(g.archCmdOf(id)), g.segArgsText(id))
		if !ok || c.ro {
			continue
		}
		for _, aad := range readLines(c.dest + "\n") {
			if !(strings.HasPrefix(aad, "/") || strings.HasPrefix(aad, "~") || strings.HasPrefix(aad, "$HOME") || strings.HasPrefix(aad, "${HOME")) {
				continue
			}
			aad = canonDir(g.expandPaths(aad + "/"))
			if aad == "/" {
				return true
			}
			if set[aad] {
				return true
			}
		}
	}
	return false
}
