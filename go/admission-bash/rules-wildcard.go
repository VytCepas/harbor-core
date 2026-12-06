package main

// rules-wildcard.go: bin/admission-bash.sh lines 420-697 — the glob, ancestor and rsync judgements.

import (
	"regexp"
	"strings"
)

// _gl_reach: stdin T:/O: rows, first '<id> <verb>' hit.
func (g *guard) glReach(input string) (res string) {
	defer func() {
		if r := recover(); r != nil {
			if _, ok := r.(awkDied); !ok {
				panic(r)
			}
			res = ""
		}
	}()
	comps := func(p string) []string {
		var A []string
		for _, a := range strings.Split(p, "/") {
			if a == "" || a == "." {
				continue
			}
			if a == ".." {
				if len(A) > 0 {
					A = A[:len(A)-1]
				}
				continue
			}
			A = append(A, a)
		}
		return A
	}
	rx := func(gl string) string {
		o := "^"
		n := len(gl)
		for i := 1; i <= n; i++ {
			c := sub1(gl, i)
			if c == "\\" {
				i++
				c = sub1(gl, i)
				if c != "" && strings.Contains("][.*+?(){}|^$\\", c) {
					o += "\\" + c
				} else {
					o += c
				}
				continue
			}
			if c == "*" {
				o += "[^/]*"
				continue
			}
			if c == "?" {
				o += "[^/]"
				continue
			}
			if c == "[" {
				b := strings.Index(awkSubstr2(gl, i+1), "]") + 1
				if b < 2 {
					o += "\\["
					continue
				}
				nb := awkSubstr(gl, i+1, b-1)
				if strings.HasPrefix(nb, "!") {
					nb = "^" + nb[1:]
				}
				o += "[" + nb + "]"
				i += b
				continue
			}
			if strings.Contains(".+(){}|^$", c) {
				o += "\\" + c
			} else {
				o += c
			}
		}
		return o + "$"
	}
	cm := func(gl, t string) bool {
		f := sub1(gl, 1)
		if sub1(t, 1) == "." && f != "." && f != "[" {
			return false
		}
		if !strings.ContainsAny(gl, "*?[\\") {
			return gl == t
		}
		r := awkRx(rx(gl))
		if r.bad {
			panic(awkDied{}) // a dynamic regex awk refuses ends the program: nothing printed
		}
		return r.match(t)
	}
	home := lowerASCII(g.home)
	nh := len(comps(home))
	type tgt struct {
		id    string
		under bool
		p     string
	}
	var T []tgt
	for _, l := range lines(input) {
		if strings.HasPrefix(l, "T:") {
			s := l[2:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			s = awkSubstr2(s, len(id)+2)
			fl := sub1(s, 1)
			p := lowerASCII(awkSubstr2(s, 3))
			T = append(T, tgt{id, fl == "u", p})
			continue
		}
		if strings.HasPrefix(l, "O:") {
			s := l[2:]
			vb := s
			if k := strings.IndexByte(vb, ':'); k >= 0 {
				vb = vb[:k]
			}
			o := lowerASCII(awkSubstr2(s, len(vb)+2))
			if sub1(o, 1) != "/" {
				continue
			}
			oc := comps(o)
			n := len(oc)
			for _, t := range T {
				tc := comps(t.p)
				nt := len(tc)
				under := t.under
				mn := nt
				if strings.Index(t.p+"/", home+"/") == 0 {
					mn = nh + 1
				}
				var m func(i, j int) bool
				m = func(i, j int) bool {
					if i > n {
						return j-1 >= mn
					}
					if j > nt {
						if under {
							return j-1 >= mn
						}
						for k := i; k <= n; k++ {
							if oc[k-1] != "**" {
								return false
							}
						}
						return j-1 >= mn
					}
					if oc[i-1] == "**" {
						return m(i+1, j) || (sub1(tc[j-1], 1) != "." && m(i, j+1))
					}
					return cm(oc[i-1], tc[j-1]) && m(i+1, j+1)
				}
				if m(1, 1) {
					return t.id + " " + vb
				}
			}
		}
	}
	return ""
}

func (g *guard) glCredT() string {
	var b strings.Builder
	for _, s := range []string{"", "/identities", "/oauth-clients", "/oauth-clients/client.json", "/oauth-clients/a", "/application_default_credentials.json",
		"/identities/a/application_default_credentials.json", "/identities/z/application_default_credentials.json"} {
		b.WriteString("T:cred-destroy:-:" + g.home + "/.config/gcloud" + s + "\n")
	}
	return b.String()
}

var (
	reRgDigitsColon = regexp.MustCompile(`^[0-9]+:`)
	reRgCDT         = regexp.MustCompile(`^-[LPenqs@]+$`)
	reRgCDTnum      = regexp.MustCompile(`^([-+][0-9]*)$`)
	reRgUnknown     = regexp.MustCompile("[$`*?\\[]")
	reRgGlobChars   = regexp.MustCompile(`[*?\[]`)
)

// _rm_glob_hit
func (g *guard) rmGlobHit() string {
	if !strings.ContainsAny(g.segs, "*?[") {
		return ""
	}
	rgh := canonDir(g.home)
	rgc := canonDir(g.configDir())
	rgl := canonDir(g.home + "/.claude")
	lin := true
	if strings.ContainsAny(g.cmd, "()|`{}") {
		lin = false
	}
	if strings.Contains(g.segs, "SEGI:") || strings.Contains(g.segs, "SEGE:") || strings.Contains(g.segs, "SEGF:") {
		lin = false
	}
	if strings.Contains(g.cmd, "&") && strings.Contains(strings.ReplaceAll(g.cmd, "&&", ""), "&") {
		lin = false
	}
	// the awk
	rc := awkRx(awkV(rmCmd))
	rr := awkRx(awkV(rmRecur))
	home := g.home
	HAS := map[string]bool{}
	var DL []string
	nd := 0
	addd := func(d string) {
		if d != "" && !HAS[d] {
			HAS[d] = true
			nd++
			for len(DL) < nd {
				DL = append(DL, "")
			}
			DL[nd-1] = d
		}
	}
	known := func(t string) bool {
		return !(strings.Contains(t, "@SUB@") || strings.Contains(t, "@PSUB@") || reRgUnknown.MatchString(t))
	}
	var NW []string
	land := func(k int) {
		if lin {
			HAS = map[string]bool{}
			nd = 0
		}
		for i := 0; i < k; i++ {
			addd(NW[i])
		}
	}
	cdto := func(t string) {
		NW = nil
		if t == "~" || t == "$HOME" || t == "${HOME}" {
			NW = append(NW, home)
		} else if awkSubstr(t, 1, 2) == "~/" {
			NW = append(NW, home+awkSubstr2(t, 2))
		} else if awkSubstr(t, 1, 6) == "$HOME/" {
			NW = append(NW, home+awkSubstr2(t, 6))
		} else if awkSubstr(t, 1, 8) == "${HOME}/" {
			NW = append(NW, home+awkSubstr2(t, 8))
		} else if !known(t) || sub1(t, 1) == "~" {
		} else if sub1(t, 1) == "/" {
			NW = append(NW, t)
		} else {
			for i := 1; i <= nd; i++ {
				NW = append(NW, DL[i-1]+"/"+t)
			}
		}
		land(len(NW))
	}
	CD := map[int]string{}
	CDT := map[int]string{}
	RMS := map[int]bool{}
	REC := map[int]bool{}
	OP := map[int]string{}
	MAX := 0
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			c := reRgDigitsColon.ReplaceAllString(s, "")
			idn := awkNum(id)
			if idn > MAX {
				MAX = idn
			}
			b := c
			if k := strings.LastIndexByte(b, '/'); k >= 0 {
				b = b[k+1:]
			}
			if b == "cd" || b == "pushd" || b == "popd" {
				CD[idn] = b
			}
			if rc.bad {
				return ""
			}
			if rc.match(lowerASCII(c)) {
				RMS[idn] = true
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			a := reRgDigitsColon.ReplaceAllString(s, "")
			idn := awkNum(id)
			if idn > MAX {
				MAX = idn
			}
			if _, has := CDT[idn]; CD[idn] != "" && !has && a != "--" && !reRgCDT.MatchString(a) {
				CDT[idn] = a
			}
			if rr.bad {
				return ""
			}
			if rr.match(a) {
				REC[idn] = true
			} else if !strings.HasPrefix(a, "-") {
				OP[idn] = OP[idn] + a + "\n"
			}
		}
	}
	var aw strings.Builder
	for id := 1; id <= MAX; id++ {
		if CD[id] != "" {
			t, has := CDT[id]
			if CD[id] == "popd" || (has && reRgCDTnum.MatchString(t)) {
				NW = nil
				land(0)
			} else if has {
				cdto(t)
			} else if CD[id] == "cd" {
				NW = []string{home}
				land(1)
			} else {
				NW = nil
				land(0)
			}
			continue
		}
		if !RMS[id] || !REC[id] {
			continue
		}
		aw.WriteString(OP[id])
		o := strings.Split(OP[id], "\n")
		for _, t := range o {
			c1 := sub1(t, 1)
			if t == "" || !reRgGlobChars.MatchString(t) || c1 == "/" || c1 == "~" || c1 == "$" || c1 == "@" {
				continue
			}
			for i := 1; i <= nd; i++ {
				aw.WriteString(DL[i-1] + "/" + t + "\n")
			}
		}
	}
	rgm := ""
	probes := []string{"Library", "Documents", "Desktop", "a", "z", "A", "Z", "0", "9", "_"}
	for _, rgo := range readLines(g.homeSed(aw.String())) {
		if !strings.ContainsAny(rgo, "*?[") {
			continue
		}
		rgm += rgo + "\n"
		if strings.HasPrefix(rgo, rgh+"/") && fnmatch("*/?*", rgo[len(rgh)+1:], false) {
			rgz := rgo[len(rgh)+1:]
			rgy := true
			for rgz != "" && rgy {
				rgw := rgz
				if k := strings.IndexByte(rgz, '/'); k >= 0 {
					rgw = rgz[:k]
					rgz = rgz[k+1:]
				} else {
					rgz = ""
				}
				if rgw == "" {
					continue
				}
				for _, x := range probes {
					if !fnmatch(rgw, x, false) {
						rgy = false
						break
					}
				}
			}
			if rgy {
				return "rm-rf-home"
			}
		}
		rgd := rgo
		if k := strings.LastIndexByte(rgo, '/'); k >= 0 {
			rgd = rgo[:k]
		}
		rgp := rgo
		if k := strings.LastIndexByte(rgo, '/'); k >= 0 {
			rgp = rgo[k+1:]
		}
		if !strings.Contains(rgo, "/") {
			continue
		}
		if rgd == "" {
			rgd = "/"
		}
		rgd = canonDir(rgd)
		if strings.ContainsAny(rgd, "*?[") {
			continue
		}
		if rgd == rgh {
			all := true
			for _, x := range probes {
				if !fnmatch(rgp, x, false) {
					all = false
					break
				}
			}
			if all {
				return "rm-rf-home"
			}
		}
		rgn := ""
		if rgd == "/" {
			rgn = "etc usr bin sbin boot lib opt var System Library Applications Users home private dev root"
		}
		rgu := rgh
		if k := strings.LastIndexByte(rgh, '/'); k >= 0 {
			rgu = rgh[:k]
		}
		if rgu == "" {
			rgu = "/"
		}
		if rgd == rgu {
			base := rgh
			if k := strings.LastIndexByte(rgh, '/'); k >= 0 {
				base = rgh[k+1:]
			}
			rgn = rgn + " " + base
		}
		rgn2 := ""
		for _, x := range g.splitGlob(rgn) {
			rgn2 = rgn2 + " rm-rf-systree:" + x
		}
		rgn = rgn2
		for _, rgk := range []string{rgc, rgl} {
			u := rgk
			if k := strings.LastIndexByte(rgk, '/'); k >= 0 {
				u = rgk[:k]
			}
			if u == "" {
				u = "/"
			}
			if rgd == u {
				base := rgk
				if k := strings.LastIndexByte(rgk, '/'); k >= 0 {
					base = rgk[k+1:]
				}
				rgn = rgn + " destructive-at-cfg:" + base
			}
			if rgd == rgk {
				rgn = rgn + " destructive-at-cfg:bin destructive-at-cfg:hooks destructive-at-cfg:backups destructive-at-cfg:settings.json"
			}
		}
		if rgn == "" {
			continue
		}
		for _, x := range g.splitGlob(rgn) {
			rule := x
			if k := strings.IndexByte(x, ':'); k >= 0 {
				rule = x[:k]
				x = x[k+1:]
			}
			if strings.HasPrefix(x, ".") && !strings.HasPrefix(rgp, ".") {
				continue
			}
			if fnmatch(rgp, x, false) {
				return rule
			}
		}
	}
	if rgm != "" {
		var in strings.Builder
		in.WriteString(g.glCredT())
		for _, rgk := range []string{rgc, rgl} {
			if rgk == "" {
				continue
			}
			for _, x := range []string{"", "/settings.json", "/settings.local.json", "/CLAUDE.md"} {
				in.WriteString("T:destructive-at-cfg-path:-:" + rgk + x + "\n")
			}
			for _, x := range []string{"/bin", "/hooks"} {
				in.WriteString("T:destructive-at-cfg-path:u:" + rgk + x + "\n")
			}
		}
		for _, l := range lines(rgm) {
			in.WriteString("O:rm:" + l + "\n")
		}
		rgy := g.glReach(in.String())
		if rgy != "" {
			if k := strings.IndexByte(rgy, ' '); k >= 0 {
				return rgy[:k]
			}
			return rgy
		}
	}
	return ""
}

var (
	reGcAny = regexp.MustCompile(`^(s?rm|unlink|shred|truncate|mv|chmod|chown|chgrp|chflags|touch|tee|sponge)$`)
	reGcDst = regexp.MustCompile(`^(cp|install|ln|rsync|ditto)$`)
	reGcOut = regexp.MustCompile(`^[^<:]*>`)
)

// _glob_cfg_hit
func (g *guard) globCfgHit() bool {
	if !strings.ContainsAny(g.segs, "*?[") {
		return false
	}
	gcc := canonDir(g.configDir())
	gcl := canonDir(g.home + "/.claude")
	ANY := map[string]bool{}
	DST := map[string]bool{}
	LAST := map[string]string{}
	var lastOrder []string
	var aw strings.Builder
	for _, l := range g.segLines() {
		switch {
		case strings.HasPrefix(l, "SEGC:"):
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			c := reRgDigitsColon.ReplaceAllString(s, "")
			if k := strings.LastIndexByte(c, '/'); k >= 0 {
				c = c[k+1:]
			}
			c = lowerASCII(c)
			if reGcAny.MatchString(c) {
				ANY[id] = true
			} else if reGcDst.MatchString(c) {
				DST[id] = true
			}
		case strings.HasPrefix(l, "SEGA:"):
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			a := reRgDigitsColon.ReplaceAllString(s, "")
			if strings.HasPrefix(a, "-") {
				continue
			}
			if ANY[id] {
				aw.WriteString(a + "\n")
			} else if DST[id] {
				if _, ok := LAST[id]; !ok {
					lastOrder = append(lastOrder, id)
				}
				LAST[id] = a
			}
		case strings.HasPrefix(l, "SEGR:"):
			s := reRgDigitsColon.ReplaceAllString(l[5:], "")
			if reGcOut.MatchString(s) {
				if k := strings.IndexByte(s, ':'); k >= 0 {
					s = s[k+1:]
				}
				aw.WriteString(s + "\n")
			}
		}
	}
	for _, id := range lastOrder {
		aw.WriteString(LAST[id] + "\n")
	}
	for _, gco := range readLines(g.homeSed(aw.String())) {
		if !strings.HasPrefix(gco, "/") || !strings.ContainsAny(gco, "*?[") {
			continue
		}
		for _, gck := range []string{gcc, gcl} {
			for _, gct := range []string{"=" + gck, "=" + gck + "/settings.json", "=" + gck + "/settings.local.json", "=" + gck + "/CLAUDE.md", "+" + gck + "/bin", "+" + gck + "/hooks"} {
				gcm := gct[:1]
				gct = gct[1:]
				gcp := strings.TrimPrefix(gco, "/")
				gcq := strings.TrimPrefix(gct, "/")
				ok := true
				for gcq != "" {
					if gcp == "" {
						ok = false
						break
					}
					gpa := gcp
					if k := strings.IndexByte(gcp, '/'); k >= 0 {
						gpa = gcp[:k]
					}
					gqa := gcq
					if k := strings.IndexByte(gcq, '/'); k >= 0 {
						gqa = gcq[:k]
					}
					if strings.HasPrefix(gqa, ".") && !(strings.HasPrefix(gpa, ".") || strings.HasPrefix(gpa, "[")) {
						ok = false
						break
					}
					if !fnmatch(gpa, gqa, false) {
						ok = false
						break
					}
					if k := strings.IndexByte(gcp, '/'); k >= 0 {
						gcp = gcp[k+1:]
					} else {
						gcp = ""
					}
					if k := strings.IndexByte(gcq, '/'); k >= 0 {
						gcq = gcq[k+1:]
					} else {
						gcq = ""
					}
				}
				if !ok {
					continue
				}
				gcp = strings.TrimSuffix(gcp, "/")
				if gcp == "" || gcm == "+" {
					return true
				}
			}
		}
	}
	return false
}

var (
	reRsyncCmd = regexp.MustCompile(`^([a-z0-9_./-]*/)?rsync$`)
	reRsyncDel = regexp.MustCompile(`^--del(ete(-[a-z]+)*)?$`)
)

// _rsync_delete_dest
func (g *guard) rsyncDeleteDest() string {
	if !fnmatch("*[rR][sS][yY][nN][cC]*", g.segs, false) {
		return ""
	}
	RSY := map[string]bool{}
	var order []string
	DEL := map[string]bool{}
	LAST := map[string]string{}
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			c := reRgDigitsColon.ReplaceAllString(s, "")
			if reRsyncCmd.MatchString(lowerASCII(c)) {
				if !RSY[id] {
					order = append(order, id)
				}
				RSY[id] = true
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			id := s
			if k := strings.IndexByte(id, ':'); k >= 0 {
				id = id[:k]
			}
			a := reRgDigitsColon.ReplaceAllString(s, "")
			if reRsyncDel.MatchString(a) {
				DEL[id] = true
			} else if !strings.HasPrefix(a, "-") {
				LAST[id] = a
			}
		}
	}
	var aw strings.Builder
	for _, id := range order {
		if DEL[id] && LAST[id] != "" {
			aw.WriteString(LAST[id] + "\n")
		}
	}
	x := g.homeSed(aw.String())
	var b strings.Builder
	for _, l := range lines(x) {
		l = reDotDotEnd.ReplaceAllString(l, "/../")
		l = reDotEnd.ReplaceAllString(l, "/./")
		r, _ := fc(l)
		b.WriteString(r + "\n")
	}
	return cs(b.String())
}

func (g *guard) rulesGlobs() {
	rgr := g.rmGlobHit()
	if rgr == "rm-rf-home" {
		g.block("rm -rf on a glob that matches every entry of $HOME", "rm-rf-home.glob")
	}
	if rgr == "rm-rf-systree" {
		g.block("rm -rf on a glob that matches a system tree or a whole home directory", "rm-rf-systree.glob")
	}
	if rgr == "destructive-at-cfg" {
		g.block("a destructive command is aimed at the Helm config directory itself", "destructive-at-cfg.glob")
	}
	if rgr == "destructive-at-cfg-path" {
		g.block("a glob in the path names the Helm config directory, a control file, or something under its bin/ or hooks/", "destructive-at-cfg-path.glob")
	}
	if rgr == "cred-destroy" {
		g.block("a recursive delete on a glob that reaches the gcloud credential store, an ADC or the OAuth client", "cred-destroy.glob")
	}
	if g.globCfgHit() {
		g.block("a glob in the path names the Helm config directory, a control file, or something under its bin/ or hooks/", "destructive-at-cfg-path.glob")
	}
	if rsd := g.rsyncDeleteDest(); rsd != "" {
		rsc := canonDir(g.configDir())
		if grepQ("^"+ereQuote(rsc)+"/*$", false, rsd+"\n") {
			g.block("rsync --delete aimed at the Helm config directory itself", "rsync-delete-cfg.argv")
		}
		if grepQ(g.rmHome+"|"+rmRoot+"|"+rmSys, false, rsd+"\n") {
			g.block("rsync --delete aimed at the filesystem root, a system tree or a home directory", "rsync-delete-dest.argv")
		}
	}
	chmodCmd := `^([a-zA-Z0-9_./-]*/)?(chmod|chown|chgrp)$`
	if g.segHas(chmodCmd, rmRecur, rmRoot) {
		g.block("recursive chmod/chown against the filesystem root", "chmod-recursive-root.argv")
	}
	if g.segHas(chmodCmd, rmRecur, g.rmHome) {
		g.block("recursive chmod/chown against $HOME itself", "chmod-recursive-home.argv")
	}
	if g.segHas(chmodCmd, rmRecur, rmSys) {
		g.block("recursive chmod/chown against a system tree", "chmod-recursive-systree.argv")
	}
}
