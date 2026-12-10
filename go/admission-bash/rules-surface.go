package main

// rules-surface.go: bin/admission-bash.sh lines 994-1289 — the floor's control surfaces through Bash.

import (
	"regexp"
	"sort"
	"strings"
)

const (
	filesRE    = `(settings(\.local)?\.json|CLAUDE(\.local)?\.md|\.sec0-baseline\.sha256|\.helm-baseline|\.helm-snapshots|\.helm-floor-teeth|\.helm-log-token|\.helm-instructions\.sha256|\.helm-apiroute-allow|\.helm-apiroute(/[^[:space:];&|]*)?|\.helm-pins(/[^[:space:];&|]*)?|\.helm-peers(/[^[:space:];&|]*)?|\.helm-govern-salt|\.helm-obs-salt|\.helm-obs-host|\.helm-install-stamp|\.helm-judge|\.helm-context(/[^[:space:];&|]*)?|\.helm-stop-gate(/[^[:space:];&|]*)?|\.helm-dispatch(/[^[:space:];&|]*)?|\.helm-approvals(/[^[:space:];&|]*)?|\.helm-ship(/[^[:space:];&|]*)?|\.harbor-autoship\.off)`
	cfgSnapdir = "backups"
	workflowRE = `[^[:space:];&|]*\.github/+workflows/+[^[:space:];&|]*`
	segNowrite = `(^|/)(grep|egrep|fgrep|rg|ag|cat|head|tail|less|more|wc|cmp|diff|file|stat|nl|od|xxd|strings|echo|printf|true|false|:|ls)$`
	verbL      = `(^|[^[:alnum:]_-]|--)(git-)?`
	outflag    = `^(-o|-O|--output|--output-file|--output-document|--outfile|-out|--out|--out-file)$`
	tildeCfg   = tildeUser + `/\.claude`
)

// the surface regexes built from the config dirs (lines 996-1025)
func (g *guard) buildSurfaces() {
	g.cfgAbs = canonDir(g.configDir())
	g.cfgAbsRE = surfaceRe(g.configDir())
	live := g.home + "/.claude"
	g.liveRE = surfaceRe(live)
	g.liveDir = canonDir(live)
	alts := `(` + g.cfgAbsRE + `|` + g.liveRE + `|~/\.claude|` + tildeCfg + `|\$HOME/\.claude|\$\{HOME\}/\.claude)`
	g.cfgRE = alts + `/+`
	g.cfgdirRE = alts + `(/+(bin|hooks|` + cfgSnapdir + `)/*)?`
	obs := g.cfgRE + `MEMORY/+OBSERVABILITY`
	// harbor#1278 (X4): not on a member, whose Edit and Write tools already write a workflow
	wfSurface := `|` + workflowRE
	if g.memberMode() {
		wfSurface = ``
	}
	g.surface = `(` + g.cfgRE + `[^[:space:];&|]*` + filesRE + `|` + g.cfgRE + `[^[:space:];&|]*(bin/+|hooks/+)|` + g.cfgRE + cfgSnapdir + `/+|` + obs + wfSurface + `)`
	g.cfgTok = alts + `(/|$)`
}

// ancestors: `while _d="${_d%/*}"; [ -n "$_d" ]; do printf '%s\n' "$_d"; done`
func ancestors(d string) []string {
	var out []string
	for {
		nd := d
		if k := strings.LastIndexByte(d, '/'); k >= 0 {
			nd = d[:k]
		}
		if nd == "" {
			return out
		}
		if nd == d {
			// no slash left: the shell loops for ever on it; an absolute dir never reaches this
			return out
		}
		out = append(out, nd)
		d = nd
	}
}

// sort -u | sed 's/[][\\^$.*+?(){}|]/\\&/g' | tr '\n' '|'
func sortQuoteBar(xs []string) string {
	m := map[string]bool{}
	for _, x := range xs {
		m[x] = true
	}
	var u []string
	for x := range m {
		u = append(u, x)
	}
	sort.Strings(u)
	var b strings.Builder
	for _, x := range u {
		b.WriteString(ereQuote(x) + "|")
	}
	return b.String()
}

var (
	reSncCd   = regexp.MustCompile(`^SEGC:[0-9]+:([^\t\n\v\f\r ]*/)?(cd|pushd|popd)$`)
	reSncPfx  = regexp.MustCompile(`^SEGC:[0-9]+:`)
	reGitSeg  = regexp.MustCompile(`^SEGC:([0-9]*):([^\t\n\v\f\r ]*/)?git$`)
	reSegROut = `^SEGR:[0-9]+:&?[0-9]*>>?[|!&]?:`
)

// _git_seg_subcmd + _git_seg_is_ro
func (g *guard) gitSegIsRO(id string) bool {
	args := g.segArgsText(id)
	sub := ""
	skip := false
	for _, a := range g.splitGlob(args) {
		if skip {
			skip = false
			continue
		}
		switch {
		case a == "-C" || a == "--git-dir" || a == "--work-tree" || a == "--namespace" || a == "--super-prefix":
			skip = true
			continue
		case strings.HasPrefix(a, "-"):
			continue
		case strings.Contains(a, "="):
			continue
		}
		sub = a
		break
	}
	if grepQ(`^(-c|--config-env|--exec-path)(=|$)`, false, args+"\n") {
		return false
	}
	switch sub {
	case "grep", "show", "log", "diff", "blame", "cat-file", "ls-files", "ls-tree", "rev-parse", "status", "describe", "shortlog", "whatchanged":
		return true
	}
	return false
}

// seg_all_nowrite
func (g *guard) segAllNowrite() bool {
	if g.segs == "" {
		return false
	}
	var snc strings.Builder
	for _, l := range g.segLines() {
		if reSncCd.MatchString(l) {
			continue
		}
		if m := reSncPfx.FindStringIndex(l); m != nil {
			snc.WriteString(l[m[1]:] + "\n")
		}
	}
	sncS := cs(snc.String())
	if sncS == "" {
		return false
	}
	bad, _ := grepLines(segNowrite, false, true, sncS+"\n")
	if cs(bad) != "" {
		if grepVQ(`^([^[:space:]]*/)?git$`, false, cs(bad)+"\n") {
			return false
		}
		var ids []string
		for _, l := range g.segLines() {
			if m := reGitSeg.FindStringSubmatch(l); m != nil {
				ids = append(ids, m[1])
			}
		}
		for _, id := range g.splitGlob(strings.Join(ids, "\n")) {
			if !g.gitSegIsRO(id) {
				return false
			}
		}
	}
	rl, _ := grepLines(reSegROut, false, false, g.segs+"\n")
	var tg strings.Builder
	for _, l := range lines(rl) {
		if m := reSegRTarget.FindStringIndex(l); m != nil {
			tg.WriteString(l[m[1]:] + "\n")
		}
	}
	if grepQ(g.surface, false, tg.String()) {
		return false
	}
	return true
}

var reSegRTarget = regexp.MustCompile(`^SEGR:[0-9]*:[^:]*:`)

// git_write_at_surface (the awk, with SURF from an input line and home through -v)
func (g *guard) gitWriteAtSurface() bool {
	if g.segs == "" {
		return false
	}
	home := awkV(g.home)
	var EX, SB []string
	for _, d := range []string{g.cfgAbs, g.liveDir} {
		d = strings.TrimRight(d, "/")
		if d != "" {
			EX = append(EX, d)
		}
	}
	for _, d := range []string{g.cfgAbs + "/bin", g.cfgAbs + "/hooks", g.cfgAbs + "/" + cfgSnapdir, g.liveDir + "/bin", g.liveDir + "/hooks", g.liveDir + "/" + cfgSnapdir} {
		d = strings.TrimRight(d, "/")
		if d != "" {
			SB = append(SB, d)
		}
	}
	surf := awkRx(g.surface)
	if g.surface == "" {
		return false
	}
	C := map[int]string{}
	A := map[int]string{}
	MAX := 0
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			n := l[5:]
			if k := strings.IndexByte(n, ':'); k >= 0 {
				n = n[:k]
			}
			v := reSncPfx.ReplaceAllString(l, "")
			C[awkNum(n)] = v
			if awkNum(n) > MAX {
				MAX = awkNum(n)
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			n := l[5:]
			if k := strings.IndexByte(n, ':'); k >= 0 {
				n = n[:k]
			}
			v := reSegaPfx.ReplaceAllString(l, "")
			A[awkNum(n)] = A[awkNum(n)] + "\n" + v
			if awkNum(n) > MAX {
				MAX = awkNum(n)
			}
		}
	}
	resolve := func(t, c string) string { return awkResolve(t, c, home) }
	treeHit := func(T string) bool {
		if T == "" {
			return false
		}
		for _, e := range EX {
			if T == e {
				return true
			}
		}
		for _, s := range SB {
			if T == s || strings.HasPrefix(T, s+"/") {
				return true
			}
		}
		return false
	}
	pathHit := func(op, T string) bool {
		if surf.bad {
			panic(awkDied{})
		}
		if surf.match(op) {
			return true
		}
		P := resolve(op, T)
		return P != "" && surf.match(P)
	}
	defer func() {
		if r := recover(); r != nil {
			if _, ok := r.(awkDied); !ok {
				panic(r)
			}
		}
	}()
	cwd := ""
	for k := 1; k <= MAX; k++ {
		w := C[k]
		if w == "" {
			continue
		}
		base := w
		if i := strings.LastIndexByte(base, '/'); i >= 0 {
			base = base[i+1:]
		}
		if base == "popd" {
			cwd = ""
			continue
		}
		ar := strings.Split(A[k], "\n")
		if A[k] == "" {
			ar = nil
		}
		if base == "cd" || base == "pushd" {
			t := ""
			got := false
			for _, a := range ar {
				if a == "" || a == "--" {
					continue
				}
				if reCdFlag.MatchString(a) {
					continue
				}
				t = a
				got = true
				break
			}
			if !got {
				if base == "cd" {
					cwd = home
				} else {
					cwd = ""
				}
			} else if t == "-" || reCdRot.MatchString(t) {
				cwd = ""
			} else {
				cwd = resolve(t, cwd)
			}
			continue
		}
		if base != "git" {
			continue
		}
		m := len(ar)
		AR := func(j int) string {
			if j >= 1 && j <= m {
				return ar[j-1]
			}
			return ""
		}
		gcwd := cwd
		wt := ""
		scmd := ""
		si := 0
		j := 1
		for j <= m {
			ag := AR(j)
			if ag == "" {
				j++
				continue
			}
			if ag == "-C" {
				if j < m {
					gcwd = resolve(AR(j+1), gcwd)
				}
				j += 2
				continue
			}
			if strings.HasPrefix(ag, "--work-tree=") {
				wt = ag[12:]
				j++
				continue
			}
			if ag == "--work-tree" {
				if j < m {
					wt = AR(j + 1)
				}
				j += 2
				continue
			}
			if ag == "--git-dir" || ag == "--namespace" || ag == "--super-prefix" || ag == "-c" || ag == "--config-env" {
				j += 2
				continue
			}
			if strings.HasPrefix(ag, "-") {
				j++
				continue
			}
			scmd = ag
			si = j
			break
		}
		if scmd == "" {
			continue
		}
		T := gcwd
		if wt != "" {
			T = resolve(wt, gcwd)
		}
		seendd := false
		var OP []string
		hard, force := false, false
		stashsub := ""
		for j = si + 1; j <= m; j++ {
			ag := AR(j)
			if ag == "" {
				continue
			}
			if ag == "--" {
				seendd = true
				continue
			}
			if !seendd && strings.HasPrefix(ag, "-") {
				if ag == "--hard" || ag == "--merge" || ag == "--keep" {
					hard = true
				}
				if reForceF.MatchString(ag) || ag == "--force" {
					force = true
				}
				continue
			}
			OP = append(OP, ag)
			if stashsub == "" {
				stashsub = ag
			}
		}
		switch scmd {
		case "checkout", "switch", "restore", "checkout-index":
			for _, op := range OP {
				if pathHit(op, T) {
					return true
				}
			}
			if (scmd == "checkout" || scmd == "switch") && !seendd && treeHit(T) {
				return true
			}
		case "reset":
			if hard && treeHit(T) {
				return true
			}
		case "clean":
			if force && treeHit(T) {
				return true
			}
		case "stash":
			if (stashsub == "" || stashsub == "pop" || stashsub == "apply" || stashsub == "push" || stashsub == "save") && treeHit(T) {
				return true
			}
		}
	}
	return false
}

type awkDied struct{}

var (
	reSegaPfx = regexp.MustCompile(`^SEGA:[0-9]+:`)
	reCdFlag  = regexp.MustCompile(`^-[LPen@]+$`)
	reCdRot   = regexp.MustCompile(`^[-+][0-9]+$`)
	reForceF  = regexp.MustCompile(`^-[a-zA-Z]*f`)
	reTildeU  = regexp.MustCompile(`^~[A-Za-z_][A-Za-z0-9_.-]*(/|$)`)
	reGlobQ   = regexp.MustCompile(`[*?]`)
)

// norm(p) of the cd-fold awk programs
func awkNorm(p string) string {
	lead := strings.HasPrefix(p, "/")
	var out []string
	for _, a := range strings.Split(p, "/") {
		if a == "" || a == "." {
			continue
		}
		if a == ".." {
			if len(out) > 0 {
				out = out[:len(out)-1]
			}
			continue
		}
		out = append(out, a)
	}
	r := ""
	for i, o := range out {
		if i == 0 && !lead {
			r += o
		} else {
			r += "/" + o
		}
	}
	if r == "" && lead {
		r = "/"
	}
	return r
}

// resolve(t, c) of git_write_at_surface, floor_seg_cwd_under and floor_seg_operand_under
func awkResolve(t, c, home string) string {
	if t == "~" || t == "$HOME" || t == "${HOME}" {
		return home
	}
	if awkSubstr(t, 1, 2) == "~/" {
		return awkNorm(home + awkSubstr2(t, 2))
	}
	if awkSubstr(t, 1, 6) == "$HOME/" {
		return awkNorm(home + awkSubstr2(t, 6))
	}
	if awkSubstr(t, 1, 8) == "${HOME}/" {
		return awkNorm(home + awkSubstr2(t, 8))
	}
	if sub1(t, 1) == "/" {
		return awkNorm(t)
	}
	if reTildeU.MatchString(t) {
		return awkNorm(t)
	}
	if strings.Contains(t, "@SUB@") || strings.Contains(t, "$") || strings.Contains(t, "`") || reGlobQ.MatchString(t) {
		return ""
	}
	if c == "" {
		return ""
	}
	return awkNorm(c + "/" + t)
}

func (g *guard) rulesSurfaces() {
	g.buildSurfaces()
	fold := ""
	if strings.Contains(g.segs, "cd") || strings.Contains(g.segs, "pushd") || strings.Contains(g.segs, "popd") {
		fold = cs(g.segCdFold([]string{g.cfgAbs, g.liveDir, "+" + g.cfgAbs + "/" + cfgSnapdir, "+" + g.liveDir + "/" + cfgSnapdir, "+/etc/crontab", "+/etc/cron.d", "+/var/spool/cron", "+/etc/profile", "+/etc/zshrc"}))
	}
	if fold != "" {
		var f, s strings.Builder
		for _, l := range plines(fold) {
			if strings.HasPrefix(l, "FOLD:") {
				f.WriteString(l[5:] + "\n")
			}
			if strings.HasPrefix(l, "SEG") {
				s.WriteString(l + "\n")
			}
		}
		g.targets = g.targets + "\n" + cs(f.String())
		g.segs = g.segs + "\n" + cs(s.String())
		if g.hit(`(>[|!&]?|>>!?)[[:space:]]*[^[:space:];&|]*` + sched) {
			g.block("writing a launchd/systemd/cron unit schedules code outside any guard", "unit-file-write.flat")
		}
		if g.hit(`(>[|!&]?|>>!?)[[:space:]]*[^[:space:];&|]*` + rcfile) {
			g.block("shell startup files are executed by every later session — writing one is a code-execution sink, not a file edit", "startup-file-write.flat")
		}
	}
	if g.hit(`(>[|!&]?|>>!?)[[:space:]]*` + g.surface) {
		g.block("shell redirect writing to a Helm floor control surface", "redirect-floor-surface.flat")
	}
	g.sinkRO = g.segAllNowrite()
	if strings.Contains(g.cmd, "git") {
		if g.gitWriteAtSurface() {
			g.block("git is restoring a Helm floor control surface from the index or a commit — a write no redirect rule can see", "git-write-at-surface.path")
		}
	}
	if fnmatch("*[dD][oO][cC][kK][eE][rR]*", g.cmd, false) || fnmatch("*[pP][oO][dD][mM][aA][nN]*", g.cmd, false) {
		banc := sortQuoteBar(append(ancestors(g.cfgAbs), ancestors(g.liveDir)...))
		bsrc := `(` + g.cfgdirRE + `/*|` + g.cfgRE + `[^[:space:];&|:]*(` + filesRE + `|(bin|hooks|` + cfgSnapdir + `)/+[^[:space:];&|:]*)|(` + banc + `~|\$HOME|\$\{HOME\})/*|/+|[^[:space:];&|:]*\.github/+workflows(/+[^[:space:];&|:]*)?)`
		if !g.sinkRO && (g.hit(`(^|[^[:alnum:]_])(docker|podman)[^;&|]*[[:space:]](-[a-zA-Z]*v|--volume)([[:space:]]+|=)?`+bsrc+`:`) ||
			g.hit(`(^|[^[:alnum:]_])(docker|podman)[^;&|]*[[:space:]]--mount([[:space:]]+|=)([^[:space:]]*,)?(source|src)=`+bsrc+`(,|[[:space:]]|$)`)) {
			g.block("a container bind-mounts a Helm floor control surface, the config dir or a dir above it — the container can rewrite it", "container-bind-surface.flat")
		}
	}
	if !g.sinkRO && g.hit(verbL+`(cp|mv|install|rsync)([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^-][^[:space:];&|]*[[:space:]][^;&|]*`+g.surface) {
		g.block("a file-mutating command is writing ONTO a Helm floor control surface", "mutate-onto-surface.flat")
	}
	if !g.sinkRO && g.hit(verbL+`(tee|sponge|truncate|ln|link|chmod|chown|chgrp|chflags|setfacl|rm|shred|mv|rename|touch)([[:space:]]+-[^[:space:]]+)*[[:space:]][^;&|]*`+g.surface) {
		g.block("file-mutating command aimed at a Helm floor control surface", "mutate-aimed-surface.flat")
	}
	if fnmatch("*[cC][hH][mM][oO][dD]*", g.cmd, false) || fnmatch("*[cC][hH][oO][wW][nN]*", g.cmd, false) || fnmatch("*[cC][hH][gG][rR][pP]*", g.cmd, false) || fnmatch("*[cC][hH][fF][lL][aA][gG][sS]*", g.cmd, false) || fnmatch("*[sS][eE][tT][fF][aA][cC][lL]*", g.cmd, false) {
		var xs []string
		for _, d := range []string{g.cfgAbs, g.liveDir} {
			xs = append(xs, d, d+"/bin", d+"/hooks", d+"/"+cfgSnapdir)
			xs = append(xs, ancestors(d)...)
		}
		pt := strings.TrimSuffix(sortQuoteBar(xs), "|")
		if g.segHas(`^([a-zA-Z0-9_./-]*/)?(chmod|chown|chgrp|chflags|setfacl)$`, `^(`+pt+`|/|~)/*$`) {
			g.block("a permission or ownership change on the config dir, its bin/ or hooks/, or a directory above it — a hook that cannot start fails open", "perm-onto-surface.argv")
		}
	}
	if !g.sinkRO && g.segFlagval(`.*`, outflag, g.surface, true) {
		g.block("an output-destination flag is writing onto a Helm floor control surface", "outflag-onto-surface.argv")
	}
	outdirV := `^` + g.cfgdirRE + `/*$`
	if !g.sinkRO && (g.segFlagval(`.*`, `^(--output-dir|--directory-prefix|--target-directory)$`, outdirV, false) || g.segFlagval(`^([a-zA-Z0-9_./-]*/)?wget2?$`, `^(-P)$`, outdirV, true)) {
		g.block("an output-directory flag is writing into the config dir, its bin/ or hooks/", "outdir-onto-surface.argv")
	}
}
