package main

// rules-find.go: bin/admission-bash.sh lines 699-992 — find/xargs spray, find under the config dir, Playwright, the
// approval gate, and the interpreter one-liners.

import (
	"os/exec"
	"regexp"
	"strings"
)

const (
	findRsync    = `rsync([[:space:]]+[^[:space:];|&]+)*[[:space:]]+--del(ete(-[a-z]+)*)?([[:space:]]|$)`
	findVerb     = `(s?rm([[:space:]]+-[a-zA-Z-]+)*[[:space:]]|unlink[[:space:]]|shred[[:space:]]|truncate[[:space:]]|chmod[[:space:]]+-R|chown[[:space:]]+-R|dd[[:space:]]|mkfs\.|` + findRsync + `|(sh|bash|zsh)[[:space:]]+-c)`
	findVerbNoSh = `(s?rm([[:space:]]+-[a-zA-Z-]+)*[[:space:]]|unlink[[:space:]]|shred[[:space:]]|truncate[[:space:]]|chmod[[:space:]]+-R|chown[[:space:]]+-R|dd[[:space:]]|mkfs\.|` + findRsync + `)`
	xW           = `(([a-zA-Z0-9_./-]*/)?(sudo|doas|env|command|builtin|exec|nohup|stdbuf|nice|ionice|setsid|timeout|time|caffeinate)[[:space:]]+((-[^[:space:]]+|[0-9]+[smhd]?|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|--)[[:space:]]+([^-][^[:space:]]*[[:space:]]+)?)*)*`
	xOpt         = `([[:space:]]+(-[IJEad][[:space:]]+[^[:space:]]+|-[LnPsSR][[:space:]]+[0-9]+|--(max-args|max-procs|max-chars|delimiter|arg-file|process-slot-var)[[:space:]]+[^[:space:]]+|-[^[:space:]]+))*`
	xargsDestroy = `\|&?[[:space:]]*([{(][[:space:]]*)*` + xW + `([a-zA-Z0-9_./-]*/)?g?xargs` + xOpt + `[[:space:]]+` + xW + `([a-zA-Z0-9_./-]*/)?(rm|unlink|chmod|chown|mv|dd)([[:space:]]|$)`
	pycDanger    = `([^A-Za-z0-9_.](exec|eval|compile)[[:space:]]*\(|__import__|import[[:space:],]+[^;)]*(socket|subprocess|pty|ctypes)|subprocess\.|os\.system|os\.popen|socket\.|pty\.spawn|shutil\.rmtree|open\([^)]*,[^)]*w)`
)

var (
	reShRO       = regexp.MustCompile(`^(sh|bash|zsh)[ \t]+-c[ \t]`)
	reShROStrip  = regexp.MustCompile(`^(sh|bash|zsh)[ \t]+-c[ \t]+`)
	reShROBad    = regexp.MustCompile("\\$\\(|`|<\\(|<<")
	reShROFd     = regexp.MustCompile(`[0-9]*>&[0-9-]+`)
	reShRONull   *regexp.Regexp
	reShROSep    = regexp.MustCompile(`&&|\|\||[;|&]`)
	reShROFileC  = regexp.MustCompile(`(^|[ \t])-[A-Za-z]*C`)
	reShROAfter  = regexp.MustCompile(`^[ \t;|&)]$`)
	reFirstWord  = regexp.MustCompile(`[ \t].*$`)
	reFindDelCmd = regexp.MustCompile(`^([a-z0-9_./-]*/)?(s?rm|unlink|shred|truncate|chmod|chown|dd|mv|sh|bash|zsh)$`)
	reFindExecP  = regexp.MustCompile(`^-(exec|execdir|ok|okdir)$`)
	reFindLead   = regexp.MustCompile(`^-[HLPEXdsx]+$`)
	reFindExprSt = regexp.MustCompile(`^[-(!)]`)
)

func init() {
	reShRONull = regexp.MustCompile(`(&|[0-9]*)>>?[ \t]*/dev/null`)
	reShRONull.Longest()
}

func trimBlank(s string) string { return strings.Trim(s, " \t") }

// _sh_payload_ro
func (g *guard) shPayloadRO() bool {
	if strings.Contains(g.cmd, "\n") {
		return false
	}
	ok := map[string]bool{}
	for _, v := range strings.Fields("true : echo printf test [ grep cat wc head tail stat file ls basename dirname cmp diff shasum md5") {
		ok[v] = true
	}
	kw := map[string]bool{}
	for _, v := range strings.Fields("if then else elif while until do !") {
		kw[v] = true
	}
	endkw := map[string]bool{}
	for _, v := range strings.Fields("fi done esac else") {
		endkw[v] = true
	}
	seen, fail := false, false
	for _, l := range plines(g.targets) {
		if !reShRO.MatchString(l) {
			continue
		}
		seen = true
		p := reShROStrip.ReplaceAllString(l, "")
		if reShROBad.MatchString(p) {
			fail = true
			continue
		}
		orig := p
		p = reShROFd.ReplaceAllString(p, " ")
		for {
			m := reShRONull.FindStringIndex(p)
			if m == nil {
				break
			}
			nx := awkSubstr(p, m[1]+1, 1)
			if nx != "" && !reShROAfter.MatchString(nx) {
				fail = true
				break
			}
			p = p[:m[0]] + " " + p[m[1]:]
		}
		if fail || strings.Contains(p, ">") {
			fail = true
			continue
		}
		p = reShROSep.ReplaceAllString(p, "\001")
		for _, S := range strings.Split(p, "\001") {
			s := trimBlank(S)
			for {
				w := reFirstWord.ReplaceAllString(s, "")
				if kw[w] {
					s = trimBlank(awkSubstr2(s, len(w)+1))
				} else {
					break
				}
			}
			if s == "" {
				continue
			}
			w := reFirstWord.ReplaceAllString(s, "")
			rest := trimBlank(awkSubstr2(s, len(w)+1))
			if endkw[w] {
				if rest != "" && !strings.HasPrefix(rest, "_") {
					fail = true
				}
				continue
			}
			if !ok[w] {
				fail = true
				continue
			}
			if w == ":" && strings.Contains(orig, ">") {
				fail = true
			}
			if w == "file" && reShROFileC.MatchString(rest) {
				fail = true
			}
		}
	}
	return seen && !fail
}

// find_destroys_cfg
func (g *guard) findDestroysCfg() bool {
	if !fnmatch("*[fF][iI][nN][dD]*", g.segs, false) {
		return false
	}
	fcd := canonDir(g.configDir())
	if fcd == "" {
		return false
	}
	re := "^" + ereQuote(fcd) + "(/+(bin|hooks)(/.*)?)?$"
	for _, fid := range g.segIDs(`^([a-zA-Z0-9_./-]*/)?find$`, true) {
		fa := g.segArgsText(fid)
		d, x := false, false
		for _, l := range plines(fa) {
			if l == "-delete" {
				d = true
			}
			if x {
				if reFindDelCmd.MatchString(lowerASCII(l)) {
					d = true
				}
				x = false
			}
			if reFindExecP.MatchString(l) {
				x = true
			}
		}
		if !d {
			continue
		}
		var roots []string
		started := false
		for _, l := range plines(fa) {
			if !started && reFindLead.MatchString(l) {
				continue
			}
			started = true
			if reFindExprSt.MatchString(l) {
				break
			}
			roots = append(roots, l)
		}
		var b strings.Builder
		for _, r := range roots {
			b.WriteString(g.expandPaths(r) + "\n")
		}
		var c strings.Builder
		for _, l := range lines(b.String()) {
			c.WriteString(strings.TrimRight(l, "/") + "\n")
		}
		if grepQ(re, false, c.String()) {
			return true
		}
	}
	return false
}

// _ic_aimed: the interpreter's line names the config dir in any spelling inline code uses, or a network source feeds code that runs it
func (g *guard) inlineAimed(pre, execRE string) bool {
	return g.hit(`(^|[^[:alnum:]_])`+pre+`.*((`+surfaceRe(g.configDir())+`|`+surfaceRe(g.home+"/.claude")+`|~/\.claude|`+tildeCfg+
		`|\$HOME/\.claude|\$\{HOME\}/\.claude)([^[:alnum:]_.-]|$)|CLAUDE_CONFIG_DIR|["']/?\.claude["']|["']/\.claude/)`) ||
		g.ptsHit(ptsNet+pipePre+pre+`.*`+execRE)
}

func (g *guard) rulesFindGate() {
	shro := false
	if g.hit(`(^|[^[:alnum:]_])find([^|]*)-(exec|ok)(dir)?[[:space:]]+(sh|bash|zsh)[[:space:]]+-c`) &&
		!g.hit(`(^|[^[:alnum:]_])find([^|]*)(-(exec|ok)(dir)?[[:space:]]+`+findVerbNoSh+`|[[:space:]]-delete([[:space:]]|$))`) &&
		!g.hit(xargsDestroy) && g.shPayloadRO() {
		shro = true
	}
	if !shro && (g.hit(`(^|[^[:alnum:]_])find([^|]*)(-(exec|ok)(dir)?[[:space:]]+`+findVerb+`|[[:space:]]-delete([[:space:]]|$))`) || g.hit(xargsDestroy)) {
		rooted := g.hit(`(^|[^[:alnum:]_])find([[:space:]]+[^|]*)?[[:space:]](/+|~/*|\$HOME/*|\$\{HOME\}/*|` + g.homeRE + `/*)([[:space:];&|)]|$)`)
		filtered := false
		if g.hit(`(^|[^[:alnum:]_])(find|git[[:space:]]+ls-files)[^|]*[[:space:]]-(name|iname|path|ipath|regex|z)([[:space:]]|$)`) {
			filtered = true
		}
		if g.hit(`[[:space:]]-(name|iname|path|ipath|regex)[[:space:]]+["']?([*]|[.][*]|[?][*])["']?([[:space:]]|$)`) {
			filtered = false
		}
		if rooted {
			filtered = false
		}
		if !filtered {
			g.block("find/xargs destructive spray (no selective filter, or rooted at / ~ $HOME)", "find-xargs-spray.flat")
		}
	}
	if g.findDestroysCfg() {
		g.block("find deleting under the Helm config directory, its bin/ or its hooks/ (a filter there can name the guards)", "find-destroy-at-cfg.argv")
	}
	if g.hit(`(^|[;&|(` + bt + `]|[[:space:]]-[A-Za-z]*c[[:space:]]+)[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(env[[:space:]]+([^[:space:]]+[[:space:]]+)*)?((bunx|npx|bun[[:space:]]+x|pnpm[[:space:]]+dlx|yarn[[:space:]]+dlx|npm[[:space:]]+exec)([[:space:]]+-[^[:space:]]+)*[[:space:]]+((--package=|(-p|--package)[[:space:]]+))?@playwright/(cli|mcp)|([^[:space:]]*/)?playwright-(cli|mcp)|node[[:space:]]+([^[:space:]]+[[:space:]]+)*[^[:space:]]*(@playwright/(cli|mcp)|playwright-(cli|mcp)|clidaemon\.js))([@/[:space:]]|$)`) {
		g.block("the Playwright CLI/MCP run directly skips harbor chrome's guardrails — use harbor chrome <verb>", "playwright-direct.argv")
	}
	g.gate()
	pycPre := `python[0-9.]*([[:space:]]+-[A-Za-z]*)*[[:space:]]+-[A-Za-z]*c([[:space:]])`
	if g.hit(`(^|[^[:alnum:]_])`+pycPre+`.*`+pycDanger) &&
		!g.segFlatClear(`(/[a-zA-Z0-9_/.-]*/)?python[0-9.]*`, pycDanger) && g.inlineAimed(pycPre, `([^A-Za-z0-9_.](exec|eval|compile)[[:space:]]*\(|__import__|subprocess|os\.system|os\.popen|pty\.spawn)`) {
		g.block("python -c invoking exec/subprocess/socket or opening a file for write, aimed at ~/.claude or $CLAUDE_CONFIG_DIR or fed from the network", "python-c-exec.flat")
	}
	nodePre := `(node|nodejs)([[:space:]]+-[A-Za-z-]*)*[[:space:]]+-[A-Za-z]*e([[:space:]])`
	nodeDanger := `(child_process|require\(.?child|[^A-Za-z0-9_.](exec|eval)[[:space:]]*\(|net\.|writeFileSync|unlinkSync|rmSync)`
	if g.hit(`(^|[^[:alnum:]_])`+nodePre+`.*`+nodeDanger) && g.inlineAimed(nodePre, `(child_process|require\(.?child|[^A-Za-z0-9_.](exec|eval)[[:space:]]*\()`) {
		g.block("node -e invoking child_process/net/eval or writing a file, aimed at ~/.claude or $CLAUDE_CONFIG_DIR or fed from the network", "node-e-exec.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(ruby|perl)([[:space:]]+-[A-Za-z]*)*[[:space:]]+-[A-Za-z]*e([[:space:]]).*(system|exec|` + bt + `|IO\.popen|open\()`) {
		g.block("ruby/perl -e invoking system/exec", "ruby-perl-e-exec.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])php([[:space:]]+-[A-Za-z]*)*[[:space:]]+-[A-Za-z]*r([[:space:]]).*(system|exec|passthru|shell_exec|proc_open|popen)`) {
		g.block("php -r invoking system/exec", "php-r-exec.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])docker[^|]*(--privileged|(-v|--volume)([[:space:]]+|=)/:|(-v|--volume)([[:space:]]+|=)(\$HOME|~|/):)`) {
		g.block("docker --privileged or host-root/$HOME bind-mount", "docker-privileged.flat")
	}
}

// ── THE APPROVAL GATE ───────────────────────────────────────────────────────

var (
	reGateBase   = regexp.MustCompile(`^gate-(approve|merge)(\.sh)?$`)
	reAssignW    = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)
	reCopyVerb   = regexp.MustCompile(`^(cp|ln|install|rsync|ditto|scp|mv|dd|tee|gcp|gln)$`)
	reRedirW1    = regexp.MustCompile(`^[0-9]*>>?$`)
	reRedirW2    = regexp.MustCompile(`^[0-9]*>>?[^&>]`)
	reRedirNull  = regexp.MustCompile(`>/dev/null$`)
	reEchoPrintf = regexp.MustCompile(`^(echo|printf)$`)
	reWrapW      = regexp.MustCompile(`^(env|sudo|doas|nohup|nice|time|timeout|exec|command|builtin|xargs|stdbuf|setsid|ionice|caffeinate|parallel)$`)
	reNumW       = regexp.MustCompile(`^[0-9.]+[smhd]?$`)
	reShW        = regexp.MustCompile(`^(sh|bash|dash|zsh|ksh|mksh|busybox|source|\.)$`)
	reDashC      = regexp.MustCompile(`^-[A-Za-z]*c$`)
	reGhValFlag1 = regexp.MustCompile(`^-(R|X|H|f|F|q|t|p)$`)
	reGhValFlag2 = regexp.MustCompile(`^--(repo|method|header|field|raw-field|input|jq|template|preview|hostname|cache)$`)
	reGhMeth     = regexp.MustCompile(`^-(X)$|^--method$`)
	reGhField    = regexp.MustCompile(`^-(f|F)$|^--(field|raw-field|input)$`)
	reGhFieldEq  = regexp.MustCompile(`^--(field|raw-field|input)=`)
	reHelp       = regexp.MustCompile(`^-(h|-help)$`)
	reMergeAPI   = regexp.MustCompile(`mergePullRequest|enablePullRequestAutoMerge|mergeBranch|updateRefs?|createCommitOnBranch`)
	rePullsMerge = regexp.MustCompile(`(^|/)pulls/[0-9]+/merge$`)
	reMerges     = regexp.MustCompile(`(^|/)merges$`)
	reGitRefs    = regexp.MustCompile(`(^|/)git/refs(/|$)`)
	reRepoEP     = regexp.MustCompile(`^repos/[^/]+/[^/]+$`)
	reCurlProg   = regexp.MustCompile(`^(curl|wget|http|https|xh)$`)
	reGhAPIHost  = regexp.MustCompile(`api\.github\.com|/api/graphql`)
	reXReq       = regexp.MustCompile(`^(-X|--request)$`)
	reGETonly    = regexp.MustCompile(`^GET$`)
	reEqGET      = regexp.MustCompile(`^=?GET$`)
	reDataFlag   = regexp.MustCompile(`^(-d|--data|--data-raw|--data-binary|--json|-F|--form|--post-data|--method=)`)
	reVerbWord   = regexp.MustCompile(`^(PUT|POST|PATCH|DELETE)$`)
	reAllMirror  = regexp.MustCompile(`^--(all|mirror)$`)
	reMainRef    = regexp.MustCompile(`^\+?([^:]*:)?(refs/heads/)?(main|master)$`)
	reDashCc     = regexp.MustCompile(`^-[Cc]$`)
	reMergeCheck = regexp.MustCompile(`^(gate-)?merge-check(\.sh)?$`)
	reMergeStack = regexp.MustCompile(`^gate-merge-stack(\.sh)?$`)
	reDeployFl   = regexp.MustCompile(`^deploy-fleet(\.sh)?$`)
	reApproved   = regexp.MustCompile(`^--approved(=|$)`)
	reDeploy     = regexp.MustCompile(`^deploy(\.sh)?$`)
	reHarborDep  = regexp.MustCompile(`^(deploy|install|uninstall|skills|inject|constitution|restore)$`)
	reApply      = regexp.MustCompile(`^--apply(=|$)`)
	reInstaller  = regexp.MustCompile(`(-install|^sec0-harden|^deploy-harden|^floor-deny|^floor-uninstall|^admission-deny|^admission-remove|^restore|^deploy-restore|^pin-instructions)(\.sh)?$`)
	reApplyRepin = regexp.MustCompile(`^--(apply|repin)(=|$)`)
	reGateSeg    = regexp.MustCompile("\\$\\(|`|&&|\\|\\||[;|&()]")
	reWS         = regexp.MustCompile(`[ \t]+`)
)

func gbase(t string) string {
	if k := strings.LastIndexByte(t, '/'); k >= 0 {
		return t[k+1:]
	}
	return t
}

// awkSplitWS: split(s, w, /[ \t]+/) — a leading separator gives an empty first field, as does a trailing one.
func awkSplitWS(s string) []string {
	if s == "" {
		return nil
	}
	return reWS.Split(s, -1)
}

// GATE_ROUTE_AWK, run over TARGETS; its persistent globals (pos, qfile) live across segments and lines.
type gateRoute struct {
	out   []string
	pos   map[int]string
	qfile bool
}

func (r *gateRoute) judge(s string) {
	s = strings.ReplaceAll(s, "'", "")
	s = strings.NewReplacer("\"", "", "\\", "").Replace(s)
	w := awkSplitWS(s)
	n := len(w)
	W := func(i int) string {
		if i >= 1 && i <= n {
			return w[i-1]
		}
		return ""
	}
	gate := func(t string) bool { return reGateBase.MatchString(gbase(t)) }
	i := 1
	for i <= n && (W(i) == "" || reAssignW.MatchString(W(i))) {
		i++
	}
	if i > n {
		return
	}
	if reCopyVerb.MatchString(gbase(W(i))) {
		for j := i + 1; j <= n; j++ {
			if gate(W(j)) {
				r.out = append(r.out, "COPY")
				break
			}
		}
	}
	redir := false
	for j := i + 1; j <= n; j++ {
		if (reRedirW1.MatchString(W(j)) && W(j+1) != "" && !strings.HasPrefix(W(j+1), "&") && W(j+1) != "/dev/null") || (reRedirW2.MatchString(W(j)) && !reRedirNull.MatchString(W(j))) {
			redir = true
		}
	}
	if redir && !reEchoPrintf.MatchString(gbase(W(i))) {
		for j := i; j <= n; j++ {
			if gate(W(j)) {
				r.out = append(r.out, "COPY")
				break
			}
		}
	}
	for {
		k := gbase(W(i))
		if k == "find" {
			j := i + 1
			for ; j <= n; j++ {
				if reFindExecP.MatchString(W(j)) {
					break
				}
			}
			if j >= n {
				return
			}
			i = j + 1
			continue
		}
		if reWrapW.MatchString(k) {
			i++
			for i <= n && (strings.HasPrefix(W(i), "-") || reNumW.MatchString(W(i)) || reAssignW.MatchString(W(i))) {
				i++
			}
			if i > n {
				return
			}
			continue
		}
		if reShW.MatchString(k) {
			i++
			for i <= n && strings.HasPrefix(W(i), "-") && !reDashC.MatchString(W(i)) {
				i++
			}
			if i <= n && reDashC.MatchString(W(i)) {
				i++
			}
			if i > n {
				return
			}
			continue
		}
		break
	}
	prog := gbase(W(i))
	nx := ""
	if i < n {
		nx = W(i + 1)
	}
	if gate(W(i)) {
		r.out = append(r.out, "EXEC")
		return
	}
	if prog == "gh" {
		np := 0
		meth := ""
		fields := false
		for j := i + 1; j <= n; j++ {
			wj := W(j)
			if reGhValFlag1.MatchString(wj) || reGhValFlag2.MatchString(wj) {
				if reGhMeth.MatchString(wj) {
					meth = upperASCII(W(j + 1))
				}
				if reGhField.MatchString(wj) {
					fields = true
					if strings.HasPrefix(W(j+1), "query=@") {
						r.qfile = true
					}
				}
				j++
				continue
			}
			if len(wj) >= 3 && strings.HasPrefix(wj, "-X") {
				meth = upperASCII(wj[2:])
				meth = strings.TrimPrefix(meth, "=")
				continue
			}
			if strings.HasPrefix(wj, "--method=") {
				meth = upperASCII(wj[9:])
				continue
			}
			if (len(wj) >= 3 && (strings.HasPrefix(wj, "-f") || strings.HasPrefix(wj, "-F"))) || reGhFieldEq.MatchString(wj) {
				fields = true
				if strings.Contains(wj, "query=@") {
					r.qfile = true
				}
				continue
			}
			if strings.HasPrefix(wj, "-") {
				continue
			}
			np++
			r.pos[np] = wj
		}
		for p := i + 1; p <= n; p++ {
			if reHelp.MatchString(W(p)) {
				return
			}
		}
		if r.pos[1] == "pr" && r.pos[2] == "merge" {
			r.out = append(r.out, "MERGE")
			return
		}
		if r.pos[1] == "alias" && (r.pos[2] == "set" || r.pos[2] == "import") {
			for p := 3; p <= np; p++ {
				if strings.Contains(r.pos[p], "merge") || strings.Contains(r.pos[p], "api") || strings.Contains(r.pos[p], "push") {
					r.out = append(r.out, "MERGE")
					return
				}
			}
		}
		if r.pos[1] == "repo" && r.pos[2] == "edit" {
			for p := i + 1; p <= n; p++ {
				if strings.HasPrefix(W(p), "--default-branch") {
					r.out = append(r.out, "MERGE")
					return
				}
			}
		}
		if r.pos[1] == "api" {
			ep := r.pos[2]
			ep = strings.TrimLeft(ep, "/")
			if k := strings.IndexByte(ep, '?'); k >= 0 {
				ep = ep[:k]
			}
			ep = strings.TrimRight(ep, "/")
			for p := i + 1; p <= n; p++ {
				if reMergeAPI.MatchString(W(p)) {
					r.out = append(r.out, "MERGE")
					return
				}
			}
			if ep == "graphql" && r.qfile {
				r.out = append(r.out, "MERGE")
				return
			}
			if meth == "" && fields {
				meth = "POST"
			}
			if rePullsMerge.MatchString(ep) && meth != "" && meth != "GET" {
				r.out = append(r.out, "MERGE")
				return
			}
			if reMerges.MatchString(ep) {
				r.out = append(r.out, "MERGE")
				return
			}
			if reGitRefs.MatchString(ep) && meth != "" && meth != "GET" && meth != "DELETE" {
				r.out = append(r.out, "MERGE")
				return
			}
			if reRepoEP.MatchString(ep) && meth != "" && meth != "GET" {
				r.out = append(r.out, "MERGE")
				return
			}
		}
		return
	}
	if reCurlProg.MatchString(prog) {
		ghAPI, wr := false, false
		for p := i + 1; p <= n; p++ {
			wp := W(p)
			if reGhAPIHost.MatchString(wp) {
				ghAPI = true
			}
			if reXReq.MatchString(wp) && !reGETonly.MatchString(upperASCII(W(p+1))) {
				wr = true
			}
			if len(wp) >= 3 && strings.HasPrefix(wp, "-X") && !reEqGET.MatchString(upperASCII(wp[2:])) {
				wr = true
			}
			if reDataFlag.MatchString(wp) || reVerbWord.MatchString(wp) {
				wr = true
			}
		}
		if ghAPI && wr {
			r.out = append(r.out, "MERGE")
			return
		}
	}
	if prog == "git" {
		j := i + 1
		for ; j <= n && strings.HasPrefix(W(j), "-"); j++ {
			if reDashCc.MatchString(W(j)) {
				j++
			}
		}
		if W(j) == "push" {
			for p := j + 1; p <= n; p++ {
				if reAllMirror.MatchString(W(p)) {
					r.out = append(r.out, "PUSHMAIN")
					return
				}
				off := 0
				if strings.HasPrefix(W(j+1), "-") {
					off = 1
				}
				if !strings.HasPrefix(W(p), "-") && reMainRef.MatchString(W(p)) && p > j+1+off {
					r.out = append(r.out, "PUSHMAIN")
					return
				}
			}
		}
	}
	if reMergeCheck.MatchString(prog) {
		for j := i + 1; j <= n; j++ {
			if W(j) == "--merge" {
				r.out = append(r.out, "MERGE")
				return
			}
		}
	}
	if reMergeStack.MatchString(prog) && nx == "merge" {
		r.out = append(r.out, "MERGE")
		return
	}
	if prog == "harbor" && nx == "merge-stack" && W(i+2) == "merge" {
		r.out = append(r.out, "MERGE")
		return
	}
	if reDeployFl.MatchString(prog) || (prog == "harbor" && nx == "ship") {
		for j := i + 1; j <= n; j++ {
			if reApproved.MatchString(W(j)) {
				r.out = append(r.out, "APPROVED")
				return
			}
		}
	}
	if reDeploy.MatchString(prog) || (prog == "harbor" && reHarborDep.MatchString(nx)) {
		for j := i + 1; j <= n; j++ {
			if reApply.MatchString(W(j)) {
				r.out = append(r.out, "DEPLOY")
				return
			}
		}
	}
	if reInstaller.MatchString(prog) {
		lv, wr := false, false
		for j := i + 1; j <= n; j++ {
			if W(j) == "--live" {
				lv = true
			}
			if reApplyRepin.MatchString(W(j)) {
				wr = true
			}
		}
		if lv && wr {
			r.out = append(r.out, "DEPLOY")
			return
		}
	}
}

func (g *guard) gateRoute() string {
	r := &gateRoute{pos: map[int]string{}}
	for _, l := range plines(g.targets) {
		line := reGateSeg.ReplaceAllString(l, "\n")
		for _, s := range strings.Split(line, "\n") {
			r.judge(s)
		}
	}
	set := map[string]bool{}
	for _, o := range r.out {
		set[o] = true
	}
	var b []string
	for k := range set {
		b = append(b, k)
	}
	return strings.Join(b, "\n")
}

var (
	reHintRepo = regexp.MustCompile(`^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$`)
	reHintSha  = regexp.MustCompile(`^[0-9a-f]+$`)
	reHintSkip = regexp.MustCompile(`^(-b|--body|-t|--subject|-F|--body-file|--match-head-commit|-A|--author-email|--hostname)$`)
	reHintURL  = regexp.MustCompile(`^https?://[^/]+/[^/]+/[^/]+/pull/[0-9]+`)
	reHintHost = regexp.MustCompile(`^https?://[^/]+/`)
	reNonDigit = regexp.MustCompile(`[^0-9].*`)
	reHintQ    = regexp.MustCompile(`["'\\]`)
)

// GATE_HINT_AWK mode=<gate|gh>, first line of output
func (g *guard) gateHint(mode string) string {
	for _, l := range plines(g.targets) {
		line := reGateSeg.ReplaceAllString(l, "\n")
		for _, s := range strings.Split(line, "\n") {
			if o := gateHintSeg(mode, s); o != "" {
				return o
			}
		}
	}
	return ""
}

func gateHintSeg(mode, s string) string {
	s = reHintQ.ReplaceAllString(s, "")
	w := awkSplitWS(s)
	n := len(w)
	W := func(i int) string {
		if i >= 1 && i <= n {
			return w[i-1]
		}
		return ""
	}
	if mode == "gate" {
		i := 1
		for ; i <= n; i++ {
			if gbase(W(i)) == "gate-merge.sh" || gbase(W(i)) == "gate-approve.sh" {
				break
			}
		}
		if i > n {
			return ""
		}
		tool := gbase(W(i))
		repo, pr, sha, kind := "", "", "", ""
		for j := i + 1; j <= n; j++ {
			a := W(j)
			if tool == "gate-approve.sh" && kind == "" && (a == "merge" || a == "deploy") {
				kind = a
				continue
			}
			if repo == "" && reHintRepo.MatchString(a) {
				repo = a
				continue
			}
			if sha == "" && len(a) == 40 && reHintSha.MatchString(a) {
				sha = a
				continue
			}
			if pr == "" && isAllDigits(a) {
				pr = a
				continue
			}
		}
		if tool == "gate-merge.sh" && repo != "" && pr != "" {
			return tool + " " + repo + " " + pr
		} else if kind == "merge" && repo != "" && pr != "" && sha != "" {
			return tool + " merge " + repo + " " + pr + " " + sha
		} else if kind == "deploy" && repo != "" && sha != "" {
			return tool + " deploy " + repo + " " + sha
		}
		return ""
	}
	i := 1
	for ; i <= n; i++ {
		if gbase(W(i)) == "gh" {
			break
		}
	}
	if i > n {
		return ""
	}
	pos := map[int]string{}
	np := 0
	repo, pr := "", ""
	for j := i + 1; j <= n; j++ {
		a := W(j)
		if a == "-R" || a == "--repo" {
			repo = W(j + 1)
			j++
			continue
		}
		if strings.HasPrefix(a, "--repo=") {
			repo = a[7:]
			continue
		}
		if len(a) >= 3 && strings.HasPrefix(a, "-R") {
			repo = strings.TrimPrefix(a[2:], "=")
			continue
		}
		if reHintSkip.MatchString(a) {
			j++
			continue
		}
		if strings.HasPrefix(a, "-") {
			continue
		}
		np++
		pos[np] = a
	}
	if pos[1] != "pr" || pos[2] != "merge" {
		return ""
	}
	sel := pos[3]
	if reHintURL.MatchString(sel) {
		m := reHintHost.ReplaceAllString(sel, "")
		u := strings.Split(m, "/")
		U := func(k int) string {
			if k >= 1 && k <= len(u) {
				return u[k-1]
			}
			return ""
		}
		repo = U(1) + "/" + U(2)
		pr = reNonDigit.ReplaceAllString(U(4), "")
	} else if isAllDigits(sel) {
		pr = sel
	}
	if pr == "" {
		return ""
	}
	if !reHintRepo.MatchString(repo) {
		repo = "-"
	}
	return repo + " " + pr
}

func (g *guard) gateCfgPhys() string {
	hc := g.configDir()
	if p := physDir(g.resolve(hc)); p != "" {
		return p
	}
	return hc
}

var reOrigin = regexp.MustCompile(`^.*github\.com[:/]`)

func (g *guard) gateGhMergeArgs() string {
	hrp := g.gateHint("gh")
	if strings.HasPrefix(hrp, "- ") {
		horig := g.gitOriginURL()
		horig = reOrigin.ReplaceAllString(horig, "")
		horig = strings.TrimRight(horig, "/")
		horig = strings.TrimSuffix(horig, ".git")
		switch {
		case fnmatch("*/*/*", horig, false) || fnmatch("*[!A-Za-z0-9._/-]*", horig, false) || horig == "" || strings.HasPrefix(horig, "/") || strings.HasSuffix(horig, "/"):
			hrp = ""
		case strings.Contains(horig, "/"):
			hrp = horig + " " + hrp[2:]
		default:
			hrp = ""
		}
	}
	return hrp
}

// gs_env <git arguments>: its stdout, or "" where git failed and said nothing
func (g *guard) gsEnv(gitArgs ...string) string {
	args := append([]string{"-c", "core.attributesFile=/dev/null", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "diff.external=", "-c", "core.pager=cat", "-c", "core.untrackedCache=false", "-c", "core.sshCommand=false", "-c", "credential.helper=", "-c", "protocol.ext.allow=never", "-c", "core.fileMode=true"}, gitArgs...)
	cmd := exec.Command("git", args...)
	var env []string
	for k, v := range g.env {
		if k == "GIT_EXTERNAL_DIFF" || k == "GIT_PAGER" || k == "GIT_OPTIONAL_LOCKS" || k == "GIT_TERMINAL_PROMPT" || k == "GIT_CONFIG_NOSYSTEM" || k == "GIT_CONFIG_GLOBAL" || k == "GIT_ATTR_NOSYSTEM" {
			continue
		}
		env = append(env, k+"="+v)
	}
	env = append(env, "GIT_PAGER=cat", "GIT_OPTIONAL_LOCKS=0", "GIT_TERMINAL_PROMPT=0", "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_ATTR_NOSYSTEM=1")
	cmd.Env = env
	out, err := cmd.Output()
	if err != nil && len(out) == 0 {
		return ""
	}
	return string(out)
}

// gs_env remote get-url origin, in the hook's own working directory, then the sed.
func (g *guard) gitOriginURL() string {
	out := g.gsEnv("remote", "get-url", "origin")
	// sed -E 's#^.*github\.com[:/]##; s#/+$##; s#\.git$##' runs per line; the caller keeps the whole text
	var b strings.Builder
	for _, l := range lines(out) {
		l = reOrigin.ReplaceAllString(l, "")
		l = strings.TrimRight(l, "/")
		l = strings.TrimSuffix(l, ".git")
		b.WriteString(l + "\n")
	}
	return cs(b.String())
}

// gate_own_script
func (g *guard) gateOwnScript() bool {
	h := g.gateHint("gh")
	if h == "" {
		if strings.Contains(g.cmd, " -R") || strings.Contains(g.cmd, " --repo") {
			return false
		}
	} else if !strings.HasPrefix(h, "- ") {
		return false
	}
	d := g.field(".cwd")
	if d == "" {
		d = g.pwd
	}
	return cs(g.gsEnv("-C", d, "ls-files", "--full-name", "--", ":/.agents/scripts/watch-pr.sh", ":/.agents/ship.config")) == ".agents/scripts/watch-pr.sh"
}

func (g *guard) gateMergeHint() string {
	if g.gateOwnScript() {
		return "this repo has no .agents/ship.config, so the approval gate does not take it; the script it ships for this is .agents/scripts/watch-pr.sh PR_NUMBER --merge"
	}
	hcfg := g.gateCfgPhys()
	hargs := g.gateGhMergeArgs()
	if hargs != "" {
		k := strings.LastIndexByte(hargs, ' ') // owner/repo pr, one space
		return "to ask \"may it merge?\" without merging, HARBOR_SCOPE_REPO=" + hargs[:k] + " sh " + hcfg + "/bin/gate-merge-check.sh " + hargs[k+1:] + "; to merge, run exactly this as the whole command, alone (no pipe, redirect, sh prefix or chain), with the sandbox off: " + hcfg + "/bin/gate-merge.sh " + hargs
	}
	return "to ask \"may it merge?\" without merging, HARBOR_SCOPE_REPO=OWNER/REPO sh " + hcfg + "/bin/gate-merge-check.sh PR_NUMBER; to merge, run " + hcfg + "/bin/gate-merge.sh OWNER/REPO PR_NUMBER as the whole command, alone (no pipe, redirect, sh prefix or chain), with the sandbox off"
}

func (g *guard) gateCanonHint(cfg string) string {
	hg := g.gateHint("gate")
	const only = "where this only names one, give that part a call of its own; else "
	if hg != "" {
		return only + "run exactly this as the whole command, alone (no pipe, redirect, sh prefix or chain): " + cfg + "/bin/" + hg
	}
	return only + "run one of these as the whole command, alone (no pipe, redirect, sh prefix or chain): " + cfg + "/bin/gate-merge.sh OWNER/REPO PR_NUMBER, or " + cfg + "/bin/gate-approve.sh merge OWNER/REPO PR_NUMBER SHA, or " + cfg + "/bin/gate-approve.sh deploy OWNER/REPO SHA"
}

// floor_no_human
func (g *guard) noHuman() bool {
	switch g.field(".permission_mode") {
	case "bypassPermissions", "dangerouslySkipPermissions":
		return true
	}
	if strings.Contains(g.field(".transcript_path"), "/subagents/") {
		return true
	}
	at := g.field(".agent_type")
	return strings.Contains(at, "subagent") || strings.Contains(at, "workflow")
}

func (g *guard) gate() {
	t := g.targets
	if !(strings.Contains(t, "gate-approve") || strings.Contains(t, "gate-merge") || strings.Contains(t, "merge") || strings.Contains(t, "--apply") || strings.Contains(t, "--approved") || strings.Contains(t, "--repin") || strings.Contains(t, "api") || strings.Contains(t, "push") || strings.Contains(t, "alias") || strings.Contains(t, "default-branch") || strings.Contains(t, "graphql")) {
		return
	}
	gv := g.gateRoute()
	if gv != "" && g.mentionOnly(g.cmd) { // named, not run
		gv = ""
	}
	if strings.Contains(gv, "EXEC") || strings.Contains(gv, "COPY") {
		gcfg := physDir(g.resolve(g.configDir()))
		if gcfg == "" {
			gcfg = g.configDir()
		}
		grepo := `[A-Za-z0-9._-]+/[A-Za-z0-9._-]+`
		gcanon := "^" + ereQuote(gcfg) + `/bin/gate-(approve\.sh (merge ` + grepo + ` [0-9]+ [0-9a-f]{40}|deploy ` + grepo + ` [0-9a-f]{40})|merge\.sh ` + grepo + ` [0-9]+)$`
		gok := !strings.Contains(gv, "COPY")
		if strings.Contains(g.cmd, "\n") {
			gok = false
		}
		ghint := g.gateCanonHint(gcfg)
		if !(gok && grepQ(gcanon, false, g.cmd)) {
			g.block("a gate tool runs only as the exact command its permission rule names, never wrapped, copied or linked: "+ghint, "gate-noncanonical.argv")
		}
		if strings.HasPrefix(g.cmd, gcfg+"/bin/gate-approve.sh ") {
			if g.noHuman() {
				g.block("gate-approve.sh needs a person to click its permission prompt, and nobody can answer one in a subagent, a workflow or an autonomous mode: queue it for the operator with <cfg>/bin/gate-queue.sh add merge <owner/repo> <sha> <pr> --reason <text> (or add deploy <owner/repo> <sha> --reason <text>), and say so in your report", "gate-nohuman.argv")
			}
		}
	}
	if strings.Contains(gv, "MERGE") {
		g.block("a merge in a session goes through the approval gate, never gh pr merge, merge-check --merge or merge-stack merge, which queues a protected PR for the operator: "+g.gateMergeHint(), "merge-raw.argv")
	}
	if strings.Contains(gv, "APPROVED") {
		g.block("--approved on the ship runner is the operator's click alone: only gate-approve.sh runs it, under a one-shot token; queue it with <cfg>/bin/gate-queue.sh add deploy <owner/repo> <sha> --reason <text>", "approved-raw.argv")
	}
	if strings.Contains(gv, "PUSHMAIN") {
		g.gatePushMain = true
	}
	if strings.Contains(gv, "DEPLOY") {
		g.block("a live deploy is never applied from a session: the unattended runner applies an unprotected one and the operator approves the rest (<cfg>/bin/gate-approve.sh deploy <owner/repo> <sha>); the dry run, deploy.sh --live, stays open", "deploy-raw.argv")
	}
}
