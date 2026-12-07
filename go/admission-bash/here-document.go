package main

// here-document.go: the floor_hd_* family of bin/library-admission.sh, each awk program ported line for line.

import (
	"regexp"
	"strings"
)

// awk's view of `printf '%s\n' "$x"`: the lines of x (an empty x is one empty line).
func plines(x string) []string { return strings.Split(x, "\n") }

func sub1(s string, i int) string { return awkSubstr(s, i, 1) }

type hdQueue struct {
	qd []string
	qq []bool
	qt []bool
}

// scanOpeners is the scan() shared by floor_hd_body_expands and floor_hd_defuse_quoted_bodies.
func (h *hdQueue) scanOpeners(s string) {
	n := len(s)
	q1 := false
	i := 1
	for i <= n {
		c := sub1(s, i)
		nx := sub1(s, i+1)
		if q1 {
			if c == "'" {
				q1 = false
			}
			i++
			continue
		}
		if c == "'" {
			q1 = true
			i++
			continue
		}
		if c == "\\" {
			i += 2
			continue
		}
		if c == "<" && awkSubstr(s, i, 3) == "<<<" {
			i += 3
			continue
		}
		if c == "<" && nx == "<" {
			i += 2
			dash := false
			if sub1(s, i) == "-" {
				dash = true
				i++
			}
			for sub1(s, i) == " " || sub1(s, i) == "\t" {
				i++
			}
			dw := ""
			dq := false
			for i <= n {
				c = sub1(s, i)
				if strings.Contains(" \t;&|<>()", c) {
					break
				}
				if c == "'" || c == "\"" || c == "\\" {
					dq = true
					i++
					continue
				}
				dw += c
				i++
			}
			if dw != "" {
				h.qd = append(h.qd, dw)
				h.qq = append(h.qq, dq)
				h.qt = append(h.qt, dash)
			}
			continue
		}
		i++
	}
}

func trimLeadTabs(x string) string { return strings.TrimLeft(x, "\t") }

var reBodyExp = regexp.MustCompile(`\$[([{]`)

// floor_hd_body_expands
func hdBodyExpands(cmd string) bool {
	if !strings.Contains(cmd, "<<") {
		return false
	}
	h := &hdQueue{}
	head := 0
	for _, l := range plines(cmd) {
		nq := len(h.qd)
		if head <= nq && head > 0 {
			x := l
			if h.qt[head-1] {
				x = trimLeadTabs(x)
			}
			if x == h.qd[head-1] {
				head++
				if head > nq {
					head = 0
				}
				continue
			}
			if !h.qq[head-1] && (reBodyExp.MatchString(l) || strings.Contains(l, "`")) {
				return true
			}
			continue
		}
		before := nq
		h.scanOpeners(l)
		if len(h.qd) > before {
			head = before + 1
		}
	}
	return false
}

// floor_hd_defuse_quoted_bodies
func hdDefuseQuotedBodies(cmd string) string {
	if !strings.Contains(cmd, "<<") {
		return cmd
	}
	if !strings.Contains(cmd, "`") && !strings.Contains(cmd, "$(") {
		return cmd
	}
	h := &hdQueue{}
	head := 0
	var out strings.Builder
	L := plines(cmd)
	for i, y := range L {
		nq := len(h.qd)
		if head > 0 && head <= nq {
			x := y
			if h.qt[head-1] {
				x = trimLeadTabs(x)
			}
			if x == h.qd[head-1] {
				head++
				if head > nq {
					head = 0
				}
			} else if h.qq[head-1] {
				y = strings.ReplaceAll(y, "`", " ")
				y = strings.ReplaceAll(y, "$(", " (")
			}
		} else {
			before := nq
			h.scanOpeners(y)
			if len(h.qd) > before {
				head = before + 1
			}
		}
		if i > 0 {
			out.WriteString("\n")
		}
		out.WriteString(y)
	}
	if head > 0 {
		return cmd
	}
	return cs(out.String())
}

var (
	reTextConsumer = regexp.MustCompile(`^(cat|tee|git|gh|jq|yq|python[0-9.]*|pypy[0-9.]*|node|nodejs|bun|deno)$`)
	reAssignWord   = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)
	reKeywordWord  = regexp.MustCompile(`^(do|then|else|elif)$`)
	rePipedOn      = regexp.MustCompile(`(^|[^|])\|([^|]|$)`)
)

// textual() of floor_hd_drop_text_bodies: the first command word of <pre> is a text consumer
func hdTextual(pre string) bool {
	for _, w := range strings.FieldsFunc(pre, func(r rune) bool { return r == ' ' || r == '\t' }) {
		if reAssignWord.MatchString(w) || reKeywordWord.MatchString(w) {
			continue
		}
		if k := strings.LastIndex(w, "/"); k >= 0 {
			w = w[k+1:]
		}
		return reTextConsumer.MatchString(w)
	}
	return false
}

// floor_hd_drop_text_bodies
func hdDropTextBodies(cmd string) string {
	if !strings.Contains(cmd, "<<") {
		return cmd
	}
	var qd []string
	var qt, qx []bool
	scan := func(s string) {
		n := len(s)
		q1 := false
		i, ss := 1, 1
		sc, sp := "", ""
		for i <= n {
			c := sub1(s, i)
			nx := sub1(s, i+1)
			if q1 {
				if c == "'" {
					q1 = false
				}
				i++
				continue
			}
			if c == "'" {
				q1 = true
				i++
				continue
			}
			if c == "\\" {
				i += 2
				continue
			}
			if c == "<" && awkSubstr(s, i, 3) == "<<<" {
				i += 3
				continue
			}
			if c == "<" && nx == "<" {
				pre := awkSubstr(s, ss, i-ss)
				i += 2
				dash := false
				if sub1(s, i) == "-" {
					dash = true
					i++
				}
				for sub1(s, i) == " " || sub1(s, i) == "\t" {
					i++
				}
				dw := ""
				dq := false
				for i <= n {
					c = sub1(s, i)
					if strings.Contains(" \t;&|<>()", c) {
						break
					}
					if c == "'" || c == "\"" || c == "\\" {
						dq = true
						i++
						continue
					}
					dw += c
					i++
				}
				if dw != "" {
					rest := awkSubstr2(s, i)
					qd = append(qd, dw)
					qt = append(qt, dash)
					qx = append(qx, dq && hdTextual(pre) && sc != "`" && !(sc == "(" && strings.ContainsAny(sp, "$<>") && sp != "") && !rePipedOn.MatchString(rest))
				}
				continue
			}
			pc := ""
			if i > 1 {
				pc = sub1(s, i-1)
			}
			// `2>&1`, `&>f` and `>|f` are redirections, not command separators
			if c != "" && strings.Contains(";&|(){}`", c) && !((c == "&" || c == "|") && (pc == "<" || pc == ">")) && !(c == "&" && nx == ">") {
				ss = i + 1
				sc = c
				sp = pc
			}
			i++
		}
	}
	head := 0
	var out strings.Builder
	wrote := false
	for _, y := range plines(cmd) {
		keep := true
		nq := len(qd)
		if head > 0 && head <= nq {
			x := y
			if qt[head-1] {
				x = trimLeadTabs(x)
			}
			if x == qd[head-1] {
				head++
				if head > nq {
					head = 0
				}
			} else if qx[head-1] {
				keep = false
			}
		} else {
			before := nq
			scan(y)
			if len(qd) > before {
				head = before + 1
			}
		}
		if keep {
			if wrote {
				out.WriteString("\n")
			}
			out.WriteString(y)
			wrote = true
		}
	}
	if head > 0 {
		return cmd
	}
	return cs(out.String())
}

// floor_hd_literalize_bodies
func hdLiteralizeBodies(cmd string) string {
	if !strings.Contains(cmd, "<<") {
		return cmd
	}
	var qd []string
	var qt []bool
	scan := func(s string) int {
		n := len(s)
		q1 := 0
		i := 1
		for i <= n {
			c := sub1(s, i)
			nx := sub1(s, i+1)
			if q1 != 0 {
				if c == "\\" && q1 == 2 {
					i += 2
					continue
				}
				if c == "'" && q1 == 1 {
					q1 = 0
				} else if c == "\"" && q1 == 2 {
					q1 = 0
				}
				i++
				continue
			}
			if c == "'" {
				q1 = 1
				i++
				continue
			}
			if c == "\"" {
				q1 = 2
				i++
				continue
			}
			if c == "\\" {
				if i == n {
					return -1
				}
				i += 2
				continue
			}
			if c == "<" && awkSubstr(s, i, 3) == "<<<" {
				i += 3
				continue
			}
			if c == "<" && nx == "<" {
				i += 2
				dash := false
				if sub1(s, i) == "-" {
					dash = true
					i++
				}
				for sub1(s, i) == " " || sub1(s, i) == "\t" {
					i++
				}
				dw := ""
				for i <= n {
					c = sub1(s, i)
					if strings.Contains(" \t;&|<>()", c) {
						break
					}
					if c == "'" || c == "\"" || c == "\\" {
						i++
						continue
					}
					dw += c
					i++
				}
				if dw != "" {
					qd = append(qd, dw)
					qt = append(qt, dash)
				}
				continue
			}
			i++
		}
		if q1 == 0 {
			return 1
		}
		return -1
	}
	L := plines(cmd)
	original := func() string { return cs(strings.Join(L, "\n")) }
	var out strings.Builder
	sep := ""
	head := 0
	i := 0
	for i < len(L) {
		nq := len(qd)
		if head > 0 && head <= nq {
			x := L[i]
			if qt[head-1] {
				x = trimLeadTabs(x)
			}
			if x == qd[head-1] {
				head++
				if head > nq {
					head = 0
				}
				out.WriteString(sep + L[i])
				sep = "\n"
				i++
				continue
			}
			y := strings.NewReplacer("'", " ", "\"", " ").Replace(L[i])
			out.WriteString(sep + y)
			sep = "\n"
			i++
			continue
		}
		before := nq
		bal := scan(L[i])
		if bal != 1 {
			return original()
		}
		out.WriteString(sep + L[i])
		sep = "\n"
		i++
		if len(qd) > before {
			head = before + 1
		}
	}
	if head > 0 {
		return original()
	}
	return cs(out.String())
}

// _floor_hd_line1_clean
func hdLine1Clean(raw string) bool {
	hdr := raw
	if k := strings.IndexByte(raw, '\n'); k >= 0 {
		hdr = raw[:k]
	}
	if len(hdr) > 4096 {
		return false
	}
	if !strings.Contains(hdr, "<<") {
		return false
	}
	if strings.ContainsAny(hdr, ";|&()`\\") || strings.Contains(hdr, "<<<") {
		return false
	}
	if !strings.ContainsAny(hdr, "\"'") {
		return true
	}
	q := byte(0)
	for i := 0; i < len(hdr); i++ {
		c := hdr[i]
		if q == 0 {
			if c == '\'' || c == '"' {
				q = c
			}
		} else if c == q {
			q = 0
		}
	}
	return q == 0
}

// floor_hd_strip_body <data-line> <raw-cmd>
func hdStripBody(hdl, raw string) string {
	if !strings.Contains(hdl, " ; ") {
		return hdl
	}
	hdo := hdl[:strings.Index(hdl, " ; ")]
	if !strings.Contains(hdo, "<<") {
		return hdl
	}
	if strings.ContainsAny(hdo, "|&;`") || strings.Contains(hdo, "$(") {
		return hdl
	}
	hdw := hdo
	if k := strings.IndexByte(hdw, ' '); k >= 0 {
		hdw = hdw[:k]
	}
	if k := strings.LastIndexByte(hdw, '/'); k >= 0 {
		hdw = hdw[k+1:]
	}
	if hdw != "cat" && hdw != "tee" {
		return hdl
	}
	if strings.Contains(hdo, ".claude") || strings.Contains(hdo, "settings.json") || strings.Contains(hdo, "hooks/") || strings.Contains(hdo, ".git/") || strings.Contains(hdo, "CLAUDE.md") {
		return hdl
	}
	if !hdLine1Clean(raw) {
		return hdl
	}
	hdd := hdo[strings.LastIndex(hdo, "<<")+2:]
	hdd = strings.TrimPrefix(hdd, "-")
	if k := strings.IndexByte(hdd, ' '); k >= 0 {
		hdd = hdd[:k]
	}
	hdd = strings.NewReplacer("\"", "", "'", "").Replace(hdd)
	if hdd == "" {
		return hdl
	}
	rest := hdl[strings.Index(hdl, " ; ")+3:]
	kept := ""
	found := false
	for rest != "" {
		var f string
		if k := strings.Index(rest, " ; "); k >= 0 {
			f = rest[:k]
			rest = rest[k+3:]
		} else {
			f = rest
			rest = ""
		}
		if found {
			kept += " ; " + f
		} else if f == hdd {
			found = true
		}
	}
	if !found {
		return hdl
	}
	body := hdl[strings.Index(hdl, " ; ")+3:]
	if strings.Contains(body, ".claude") || strings.Contains(body, "settings.json") || strings.Contains(body, "/hooks/") || strings.Contains(body, "CLAUDE.md") {
		return hdl
	}
	return hdo + kept
}

// floor_hd_drop_doc_bodies [--writers] [--pipes] <cmd>
type ddb struct {
	W, P    bool
	WD      []string // 1-based via wd()
	NW      int
	cw      string
	inw, rt bool
	NS      int
	STG     []int
	hdst    int
	OS, OE  int
	DASH    bool
	DL      string
}

func (d *ddb) wd(i int) string {
	if i >= 1 && i <= len(d.WD) {
		return d.WD[i-1]
	}
	return ""
}
func (d *ddb) pushw() {
	if d.inw {
		if d.rt {
			d.rt = false
		} else {
			d.NW++
			for len(d.WD) < d.NW {
				d.WD = append(d.WD, "")
			}
			d.WD[d.NW-1] = d.cw
		}
	}
	d.cw = ""
	d.inw = false
}

var reHasSlashEq = regexp.MustCompile(`[/=]`)

func (d *ddb) stageOK(a, z int) bool {
	w := d.wd(a)
	if reHasSlashEq.MatchString(w) {
		return false
	}
	if w == "wc" || w == "head" || w == "tail" {
		return true
	}
	if w != "gh" && w != "git" {
		return false
	}
	sc := ""
	for k := a + 1; k <= z; k++ {
		wk := d.wd(k)
		if w == "git" && (strings.HasPrefix(wk, "-c") || strings.HasPrefix(wk, "--config-env") || strings.HasPrefix(wk, "--exec-path") || strings.HasPrefix(wk, "-C")) {
			return false
		}
		if w == "git" && strings.HasPrefix(wk, "!") {
			return false
		}
		if strings.HasPrefix(wk, "-") {
			continue
		}
		sc = wk
		break
	}
	if w == "git" {
		return sc == "commit" || sc == "tag" || sc == "notes"
	}
	return sc == "issue" || sc == "pr" || sc == "release" || sc == "gist"
}

func (d *ddb) opener(s string) bool {
	L := len(s)
	p := 1
	q := 0
	nhd := 0
	d.NW = 0
	d.cw = ""
	d.inw = false
	d.rt = false
	d.NS = 0
	d.hdst = 0
	d.WD = nil
	d.STG = nil
	for p <= L {
		c := sub1(s, p)
		nx := sub1(s, p+1)
		if q == 1 {
			if c == "'" {
				q = 0
			} else {
				d.cw += c
			}
			p++
			continue
		}
		if q == 2 {
			if c == "\\" && nx != "" && strings.Contains("$`\"\\", nx) {
				d.cw += nx
				p += 2
				continue
			}
			if c == "\"" {
				q = 0
				p++
				continue
			}
			if c == "`" || (c == "$" && nx == "(") {
				return false
			}
			d.cw += c
			p++
			continue
		}
		if c == "\\" {
			if p == L {
				return false
			}
			d.cw += nx
			d.inw = true
			p += 2
			continue
		}
		if c == "'" {
			q = 1
			d.inw = true
			p++
			continue
		}
		if c == "\"" {
			q = 2
			d.inw = true
			p++
			continue
		}
		if c == "`" || c == "(" || c == ")" || c == ";" {
			return false
		}
		if c == "$" && nx == "(" {
			return false
		}
		if c == "#" && !d.inw {
			break
		}
		if c == " " || c == "\t" {
			d.pushw()
			p++
			continue
		}
		if c == "|" {
			if !d.P || nx == "|" || nx == "&" {
				return false
			}
			d.pushw()
			d.NS++
			d.STG = append(d.STG, d.NW+1)
			p++
			continue
		}
		if c == "&" && nx != ">" {
			return false
		}
		if c == "<" && awkSubstr(s, p, 3) == "<<<" {
			return false
		}
		if c == "<" && nx == "<" {
			d.pushw()
			nhd++
			d.OS = p
			d.hdst = d.NS
			p += 2
			d.DASH = false
			if sub1(s, p) == "-" {
				d.DASH = true
				p++
			}
			for sub1(s, p) == " " || sub1(s, p) == "\t" {
				p++
			}
			dw := ""
			dq := 0
			for p <= L {
				c = sub1(s, p)
				nx = sub1(s, p+1)
				if dq == 1 {
					if c == "'" {
						dq = 0
					} else {
						dw += c
					}
					p++
					continue
				}
				if dq == 2 {
					if c == "\\" && nx != "" && strings.Contains("$`\"\\", nx) {
						dw += nx
						p += 2
						continue
					}
					if c == "\"" {
						dq = 0
					} else {
						dw += c
					}
					p++
					continue
				}
				if c == "'" {
					dq = 1
					p++
					continue
				}
				if c == "\"" {
					dq = 2
					p++
					continue
				}
				if c == "\\" {
					if p == L {
						return false
					}
					dw += nx
					p += 2
					continue
				}
				if strings.Contains(" \t;&|<>()", c) {
					break
				}
				if c == "`" || (c == "$" && nx == "(") {
					return false
				}
				dw += c
				p++
			}
			if dq != 0 || dw == "" {
				return false
			}
			d.DL = dw
			d.OE = p - 1
			continue
		}
		if d.P && (c == ">" || c == "<" || c == "&") {
			return false
		}
		if c == ">" || c == "<" || c == "&" {
			if d.inw && isAllDigits(d.cw) {
				d.cw = ""
				d.inw = false
			} else {
				d.pushw()
			}
			for p <= L && strings.Contains("<>&|", sub1(s, p)) {
				p++
			}
			d.rt = true
			continue
		}
		d.cw += c
		d.inw = true
		p++
	}
	if q != 0 {
		return false
	}
	d.pushw()
	if nhd != 1 || d.NW == 0 {
		return false
	}
	if d.P {
		if d.NS == 0 || d.hdst != 0 || d.wd(1) != "cat" {
			return false
		}
		for k := 1; k <= d.NS; k++ {
			z := d.NW
			if k < d.NS {
				z = d.STG[k] - 1
			}
			if d.STG[k-1] > d.NW || !d.stageOK(d.STG[k-1], z) {
				return false
			}
		}
		return true
	}
	c := d.wd(1)
	if reHasSlashEq.MatchString(c) {
		return false
	}
	switch c {
	case "jq", "yq", "echo", "printf", "true", "false", ":":
		return true
	case "cat", "tee":
		return d.W
	}
	sub := ""
	for k := 2; k <= d.NW; k++ {
		wk := d.wd(k)
		if c == "git" && wk == "-C" {
			k++
			continue
		}
		if c == "git" && (strings.HasPrefix(wk, "-c") || strings.HasPrefix(wk, "--config-env") || strings.HasPrefix(wk, "--exec-path")) {
			return false
		}
		if strings.HasPrefix(wk, "-") {
			continue
		}
		sub = wk
		break
	}
	if c == "git" {
		for k := 2; k <= d.NW; k++ {
			if strings.HasPrefix(d.wd(k), "!") {
				return false
			}
		}
		return sub == "commit" || sub == "tag" || sub == "notes"
	}
	if c == "gh" {
		return sub == "issue" || sub == "pr" || sub == "release" || sub == "gist"
	}
	return false
}

func hdDropDocBodies(writers, pipes bool, cmd string) string {
	if !strings.Contains(cmd, "<<") {
		return cmd
	}
	d := &ddb{W: writers, P: pipes}
	LN := plines(cmd)
	N := len(LN)
	i := 1
	var o strings.Builder
	sep := ""
	for i <= N {
		if LN[i-1] == "" {
			o.WriteString(sep)
			sep = "\n"
			i++
			continue
		}
		if !d.opener(LN[i-1]) {
			break
		}
		t := 0
		for j := i + 1; j <= N; j++ {
			x := LN[j-1]
			if d.DASH {
				x = trimLeadTabs(x)
			}
			if x == d.DL {
				t = j
				break
			}
		}
		if t == 0 {
			break
		}
		o.WriteString(sep + awkSubstr(LN[i-1], 1, d.OS-1) + " " + awkSubstr2(LN[i-1], d.OE+1))
		sep = "\n"
		i = t + 1
	}
	for ; i <= N; i++ {
		o.WriteString(sep + LN[i-1])
		sep = "\n"
	}
	r := cs(o.String())
	if r != "" {
		return r
	}
	return cs(cmd)
}

var (
	reUnwrapGit = regexp.MustCompile(`(^|[^[:alnum:]_])git([[:space:]]+-[^[:space:]]+)*[[:space:]]+(commit|tag|notes)([[:space:]]|$)`)
	reUnwrapGh  = regexp.MustCompile(`(^|[^[:alnum:]_])gh([[:space:]]+-[^[:space:]]+)*[[:space:]]+(issue|pr|release|gist)([[:space:]]|$)`)
)

// floor_hd_unwrap_doc_bodies [--writers] <cmd>
func hdUnwrapDocBodies(writers bool, hu string) string {
	if !strings.Contains(hu, "<<") {
		return hu
	}
	if hdBodyExpands(hu) {
		return hu
	}
	hul := hdDropDocBodies(writers, false, hu)
	if hul != hu {
		return hul
	}
	// line 1 split
	L := plines(hu)[0]
	firstword := func(s string) string {
		q := 0
		w := ""
		for i := 1; i <= len(s); i++ {
			c := sub1(s, i)
			if q == 1 {
				if c == "'" {
					q = 0
				} else {
					w += c
				}
				continue
			}
			if q == 2 {
				if c == "\"" {
					q = 0
				} else {
					w += c
				}
				continue
			}
			if c == "'" {
				q = 1
				continue
			}
			if c == "\"" {
				q = 2
				continue
			}
			if c == " " || c == "\t" {
				if w != "" {
					return w
				}
				continue
			}
			w += c
		}
		return w
	}
	base := func(w string) string {
		if k := strings.LastIndexByte(w, '/'); k >= 0 {
			return w[k+1:]
		}
		return w
	}
	consumerFirst := func(w string) bool {
		w = base(w)
		switch w {
		case "jq", "yq", "echo", "printf", "true", "false", ":":
			return true
		case "cat", "tee":
			return writers
		}
		return false
	}
	n := len(L)
	fw := firstword(L)
	fwb := base(fw)
	q1 := false
	depth, hd0, hdsub, lastsep, subpos := 0, 0, 0, 0, 0
	pipe := false
	i := 1
	for i <= n {
		c := sub1(L, i)
		nx := sub1(L, i+1)
		if q1 {
			if c == "'" {
				q1 = false
			}
			i++
			continue
		}
		if c == "'" {
			q1 = true
			i++
			continue
		}
		if c == "\\" {
			i += 2
			continue
		}
		if c == "$" && nx == "(" {
			if depth == 0 && subpos == 0 && hd0 == 0 {
				subpos = i + 2
			}
			depth++
			i += 2
			continue
		}
		if c == "(" {
			depth++
			i++
			continue
		}
		if c == ")" {
			if depth > 0 {
				depth--
			}
			i++
			continue
		}
		if c == "<" && awkSubstr(L, i, 3) == "<<<" {
			i += 3
			continue
		}
		if c == "<" && nx == "<" {
			if depth == 0 {
				if hd0 == 0 {
					hd0 = i
				}
			} else {
				if subpos > 0 && hdsub == 0 {
					hdsub = i
				}
			}
			i += 2
			continue
		}
		if depth == 0 {
			if c == "|" && nx == "|" {
				lastsep = i + 2
				i += 2
				continue
			}
			if c == "|" {
				pipe = true
				i++
				continue
			}
			if c == "&" && nx == "&" {
				lastsep = i + 2
				i += 2
				continue
			}
			if c == "&" {
				i++
				continue
			}
			if c == ";" {
				lastsep = i + 1
				i++
				continue
			}
		}
		i++
	}
	pfx, rl1 := "", ""
	found := false
	if hd0 > 0 && lastsep > 0 && lastsep < hd0 && !pipe && subpos == 0 {
		pfx = awkSubstr(L, 1, lastsep)
		rl1 = awkSubstr2(L, lastsep+1)
		found = true
	} else if subpos > 0 && hdsub > 0 && !pipe {
		ok := consumerFirst(fw)
		if !ok && fwb == "git" && reUnwrapGit.MatchString(L) {
			ok = true
		}
		if !ok && fwb == "gh" && reUnwrapGh.MatchString(L) {
			ok = true
		}
		if ok {
			pfx = awkSubstr(L, 1, subpos-1)
			rl1 = awkSubstr2(L, subpos)
			found = true
		}
	}
	if !found {
		return hu
	}
	// _hupfx/_hurl1 come back through $(sed -n …): trailing newlines cannot occur in one line
	tail := ""
	if k := strings.IndexByte(hu, '\n'); k >= 0 {
		tail = cs(hu[k+1:])
	}
	rem := rl1
	if tail != "" {
		rem = rl1 + "\n" + tail
	}
	str := hdDropDocBodies(writers, false, rem)
	if str == rem {
		return hu
	}
	return pfx + str
}

// floor_hd_doc_view <cmd>
func hdDocView(dv string) string {
	if !strings.Contains(dv, "<<") {
		return dv
	}
	for _, s := range []string{".claude", "settings.json", "hooks/", ".git/", "CLAUDE.md"} {
		if strings.Contains(dv, s) {
			return dv
		}
	}
	if hdBodyExpands(dv) {
		return dv
	}
	dv1 := dv
	if k := strings.IndexByte(dv, '\n'); k >= 0 {
		dv1 = dv[:k]
	}
	if strings.Contains(dv1, ">") {
		return dv
	}
	if strings.Contains(dv1, "|") {
		return hdDropDocBodies(false, true, dv)
	}
	if strings.Contains(dv1, "$(cat <<") {
		dvl := ""
		for _, l := range plines(dv) {
			if strings.Trim(l, " \t") != "" { // NF > 0 under the default FS
				dvl = l
			}
		}
		switch dvl {
		case ")", ")\"", ")'":
			return hdUnwrapDocBodies(true, dv)
		}
		return dv
	}
	return dv
}

var reOneOpenerDup = regexp.MustCompile(`^[<>]&([0-9]+|-)([ \t]|$)`)

// _floor_hd_one_opener <cmd>
func hdOneOpener(cmd string) bool {
	L := plines(cmd)
	bad := false
	T := 0
	DASH := false
	DL := ""
	for nr, line := range L {
		if nr == 0 {
			s := line
			n := len(s)
			p := 1
			q := 0
			nhd := 0
		loop:
			for p <= n {
				c := sub1(s, p)
				nx := sub1(s, p+1)
				if q == 1 {
					if c == "'" {
						q = 0
					}
					p++
					continue
				}
				if q == 2 {
					if c == "\\" {
						p += 2
						continue
					}
					if c == "\"" {
						q = 0
					} else if c == "`" || (c == "$" && (nx == "(" || nx == "[")) {
						bad = true
						break loop
					}
					p++
					continue
				}
				if c == "\\" {
					if p == n {
						bad = true
						break loop
					}
					p += 2
					continue
				}
				if c == "'" {
					q = 1
					p++
					continue
				}
				if c == "\"" {
					q = 2
					p++
					continue
				}
				if strings.Contains(";|&()`", c) || (c == "$" && (nx == "(" || nx == "[" || nx == "'")) {
					bad = true
					break loop
				}
				if c == "#" && (p == 1 || sub1(s, p-1) == " " || sub1(s, p-1) == "\t") {
					break
				}
				if c == "<" && nx == "<" {
					if sub1(s, p+2) == "<" {
						bad = true
						break loop
					}
					nhd++
					p += 2
					if sub1(s, p) == "-" {
						DASH = true
						p++
					}
					for sub1(s, p) == " " || sub1(s, p) == "\t" {
						p++
					}
					dw := ""
					for p <= n {
						c = sub1(s, p)
						if strings.Contains(" \t;&|<>()", c) {
							break
						}
						if c == "$" || c == "`" {
							bad = true
							break loop
						}
						if c == "\\" {
							dw += sub1(s, p+1)
							p += 2
							continue
						}
						if c == "'" || c == "\"" {
							k := strings.Index(awkSubstr2(s, p+1), c) + 1
							if k == 0 {
								bad = true
								break loop
							}
							dw += awkSubstr(s, p+1, k-1)
							p += k + 1
							continue
						}
						dw += c
						p++
					}
					if dw == "" {
						bad = true
						break loop
					}
					DL = dw
					continue
				}
				if c == "<" || c == ">" {
					t := awkSubstr2(s, p)
					if m := reOneOpenerDup.FindStringIndex(t); m != nil {
						p += m[1]
						continue
					}
					bad = true
					break loop
				}
				p++
			}
			if bad {
				break
			}
			if q != 0 || nhd != 1 {
				bad = true
				break
			}
			continue
		}
		if T == 0 {
			x := line
			if DASH {
				x = trimLeadTabs(x)
			}
			if x == DL {
				T = nr + 1
			}
			continue
		}
		if strings.Trim(line, " \t") != "" {
			bad = true
			break
		}
	}
	return !(bad || T == 0)
}

// floor_heredoc_inert_only [--publisher-inert]
func (g *guard) heredocInertOnly(publisher bool) bool {
	if g.segs == "" || g.segCmd == "" {
		return false
	}
	if !strings.Contains(g.segCmd, "<<") {
		return false
	}
	if hdBodyExpands(g.segCmd) {
		return false
	}
	if !hdOneOpener(g.segCmd) {
		return false
	}
	syn := map[int]bool{}
	C := map[int]string{}
	MAX := 0
	D := ""
	R1 := 0
	W1 := ""
	var A []string
	for _, l := range plines(g.segs) {
		switch {
		case strings.HasPrefix(l, "SEGF:"), strings.HasPrefix(l, "SEGE:"), strings.HasPrefix(l, "SEGI:"):
			s := l[5:]
			if k := strings.IndexByte(s, ':'); k >= 0 {
				s = s[:k]
			}
			syn[awkNum(s)] = true
			continue
		case strings.HasPrefix(l, "SEGC:"):
			i := l[5:]
			n := i
			if k := strings.IndexByte(n, ':'); k >= 0 {
				n = n[:k]
			}
			v := reSegcPrefix.ReplaceAllString(l, "")
			if syn[awkNum(n)] {
				continue
			}
			C[awkNum(n)] = v
			if awkNum(n) > MAX {
				MAX = awkNum(n)
			}
		}
		if strings.HasPrefix(l, "SEGR:1:<<:") {
			D = l[len("SEGR:1:<<:"):]
		}
		if strings.HasPrefix(l, "SEGR:1:") {
			R1++
		}
		if strings.HasPrefix(l, "SEGW:1:") {
			W1 = l[len("SEGW:1:"):]
		}
		if strings.HasPrefix(l, "SEGA:1:") {
			A = append(A, l[len("SEGA:1:"):])
		}
	}
	if D == "" || MAX < 2 {
		return false
	}
	if W1 != C[1] || R1 != 1 {
		return false
	}
	w := C[1]
	if k := strings.LastIndexByte(w, '/'); k >= 0 {
		w = w[k+1:]
	}
	ok := inSet(w, "echo", "printf", "git", "jq", "yq", "true", "false", ":")
	if w == "git" {
		sc := ""
		for q := 0; q < len(A); q++ {
			if strings.HasPrefix(A[q], "-c") || strings.HasPrefix(A[q], "--config-env") || strings.HasPrefix(A[q], "--exec-path") {
				return false
			}
			if A[q] == "-C" {
				q++
				continue
			}
			if strings.HasPrefix(A[q], "-") {
				continue
			}
			sc = A[q]
			break
		}
		if sc != "commit" && sc != "tag" && sc != "notes" {
			return false
		}
	}
	if w == "yq" {
		for _, a := range A {
			if reYqWrite.MatchString(a) {
				return false
			}
		}
	}
	if !ok && publisher && w == "gh" {
		for _, a := range A {
			if strings.HasPrefix(a, "-") {
				continue
			}
			if inSet(a, "issue", "pr", "release", "gist") {
				ok = true
			}
			break
		}
	}
	return ok
}

var (
	reSegcPrefix = regexp.MustCompile(`^SEGC:[0-9]+:`)
	reYqWrite    = regexp.MustCompile(`^(-[a-zA-Z]*[is]|--inplace|--split-exp)`)
)
