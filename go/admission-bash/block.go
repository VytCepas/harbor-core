package main

// block.go: floor_block and what it calls: member mode, confinement coverage, floor_decide (bin/admission-decide.sh,
// ported), shadow, and the OBSERVE-1 decision record.

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

func ruleOf(rs string) string { // ${3%.*}
	if k := strings.LastIndexByte(rs, '.'); k >= 0 {
		return rs[:k]
	}
	return rs
}

// argv0dir: ${0%/*} when $0 has a slash, else "."
func (g *guard) argv0dir() string {
	if k := strings.LastIndexByte(g.argv0, '/'); k >= 0 {
		return g.argv0[:k]
	}
	return "."
}

func (g *guard) memberMode() bool {
	p := g.argv0dir() + "/harbor-member-mode"
	return isRegular(g.resolve(p)) && !isLink(g.resolve(p))
}

// floor_block bash <message> <rule.shape>
func (g *guard) block(msg, rs string) {
	guardName := "bash"
	if g.memberMode() {
		g.memberStop(guardName, rs)
		return
	}
	rule := ruleOf(rs)
	if g.confinementCovers(guardName, rule) {
		fmt.Fprintf(&g.stderr, "HELM FLOOR [%s:%s]: COVERED — the confinement denies this target, so the sandbox decides\n", guardName, rule)
		g.logDecision(guardName, "covered", rs)
		g.shadowed = true
		return
	}
	fbv := ""
	verdict, stamp, ok := g.decide(guardName, rule, false)
	if ok {
		fbv = verdict
	} else if g.getenv("HARBOR_ADMISSION_SHADOW") == "1" && !g.shadowEnforces(guardName, rule) {
		fbv = "shadow"
	}
	if fbv == "shadow" {
		fmt.Fprintf(&g.stderr, "HELM FLOOR [%s:%s]: SHADOW — would have blocked; recorded, not enforced\n", guardName, rule)
		if stamp != "" {
			g.stderr.WriteString(stamp + "\n")
		}
		g.logDecision(guardName, "shadow", rs)
		g.shadowed = true
		return
	}
	if rt := bashRoute(rule); rt != "" {
		msg += ": " + rt
	}
	if fbv == "warn" {
		fmt.Fprintf(&g.stderr, "HELM FLOOR [%s:%s]: WARN — %s\n", guardName, rule, msg)
		if stamp != "" {
			g.stderr.WriteString(stamp + "\n")
		}
		g.logDecision(guardName, "advise", rs)
		g.shadowed = true
		return
	}
	if rs != "" {
		fmt.Fprintf(&g.stderr, "HELM FLOOR [%s:%s]: BLOCKED — %s\n", guardName, rule, msg)
	} else {
		fmt.Fprintf(&g.stderr, "HELM FLOOR [%s]: BLOCKED — %s\n", guardName, msg)
	}
	if strings.Contains(g.subject, "<<") {
		g.stderr.WriteString(routeText)
	}
	g.stderr.WriteString(g.footnote())
	if stamp != "" {
		g.stderr.WriteString(stamp + "\n")
	}
	g.logDecision(guardName, "block", rs)
	panic(guardExit{2})
}

// floor_member_stop / floor_member_report
func (g *guard) memberStop(guardName, rs string) {
	if g.memberReport(guardName, rs) {
		g.shadowed = true
		g.logDecision(guardName, "shadow", rs)
		return
	}
	g.stderr.WriteString("A safety check stopped this step.\n")
	g.logDecision(guardName, "block", rs)
	panic(guardExit{2})
}

func (g *guard) memberReport(guardName, rs string) bool {
	f := g.getenv("HARBOR_ADMISSION_MEMBER_RECORDS")
	if !strings.HasPrefix(f, "/") {
		return false
	}
	if !isRegular(f) || isLink(f) {
		return false
	}
	r := ruleOf(rs)
	if r == "" {
		r = "unclassified"
	}
	id := ""
	if _, _, ok := g.decide(guardName, r, false); ok {
		id = g.lastDecideID
	}
	ctl := id
	if ctl == "" {
		ctl = "admission." + r
	}
	for i := 0; i < len(ctl); i++ {
		c := ctl[i]
		if !((c >= 'a' && c <= 'z') || isDigit(c) || c == '.' || c == '-') {
			ctl = "admission.unclassified"
			break
		}
	}
	fh, err := os.OpenFile(f, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		return false
	}
	defer fh.Close()
	_, err = fmt.Fprintf(fh, "rule\t%s\t%s\t%s\n", guardName, r, ctl)
	return err == nil
}

// floor_shadow_enforces <guard> <rule>
func (g *guard) shadowEnforces(guardName, rule string) bool {
	if guardName == "selfedit" {
		return true
	}
	if strings.Contains(rule, "surface") || strings.HasSuffix(rule, "-cfg") || strings.Contains(rule, "-cfg-") || strings.HasPrefix(rule, "cd-bridge-") {
		return true
	}
	for _, p := range []string{"killswitch-", "ssh-file-", "api-route-"} {
		if strings.HasPrefix(rule, p) {
			return true
		}
	}
	// harbor#1278 (I2, I6): on a member a shell rc file and a finding label are not integrity
	if strings.HasPrefix(rule, "startup-file-") || strings.HasPrefix(rule, "finding-label-") {
		return !g.memberMode()
	}
	return false
}

// floor_decide <guard> <rule>: bin/admission-decide.sh beside the guard, ported. ok=false when that file is absent.
func (g *guard) decide(guardName, rule string, ask bool) (verdict, stamp string, ok bool) {
	fdd := g.getenv("FLOOR_DECIDE")
	if fdd == "" {
		fdd = g.argv0dir() + "/admission-decide.sh"
	}
	if !isRegular(g.resolve(fdd)) {
		return "", "", false
	}
	shadow := g.getenv("HARBOR_ADMISSION_SHADOW") == "1"
	enf := g.shadowEnforces(guardName, rule)
	// HERE: the decider's own directory, logical
	d := "."
	if k := strings.LastIndexByte(fdd, '/'); k >= 0 {
		d = fdd[:k]
		if d == "" {
			d = "/"
		}
	}
	here := filepath.Clean(g.resolve(d))
	reg := here + "/../standards/naming/controls.tsv"
	if isRegular(here + "/controls.tsv") {
		reg = here + "/controls.tsv"
	}
	if v := g.getenv("FLOOR_CONTROLS"); v != "" {
		reg = v
	}
	id := "admission." + rule
	mode := ""
	src := "register"
	st, err := os.Stat(g.resolve(reg))
	readable := err == nil && st.Size() > 0 && syscall.Access(g.resolve(reg), 4) == nil
	if !readable {
		src = "unreadable"
	} else {
		b, err := os.ReadFile(g.resolve(reg))
		if err != nil || st.IsDir() {
			src = "unreadable"
		} else {
			k := guardName + ":" + rule
			found, bset := false, false
			var fi, fm, bi, bm string
			for _, l := range lines(string(b)) {
				if strings.HasPrefix(l, "#") {
					continue
				}
				f := strings.Split(l, "\t")
				fld := func(n int) string {
					if n-1 < len(f) {
						return f[n-1]
					}
					return ""
				}
				if fld(3) != "admission" {
					continue
				}
				if fld(12) == k {
					fi, fm, found = fld(1), fld(2), true
					break
				}
				if fld(1) == id && (fld(12) == "-" || fld(12) == "") && !bset {
					bi, bm, bset = fld(1), fld(2), true
				}
			}
			hit := ""
			if found {
				hit = fi + "\t" + fm
			} else if bset {
				hit = bi + "\t" + bm
			}
			hit = cs(hit)
			if hit == "" {
				src = "norow"
			} else {
				id = hit[:strings.IndexByte(hit, '\t')]
				mode = hit[strings.IndexByte(hit, '\t')+1:]
			}
		}
	}
	if mode == "advisory" || mode == "inform" {
		mode = "warn"
	}
	switch mode {
	case "off", "shadow", "warn", "block":
	default:
		mode = "block"
	}
	v := ""
	switch mode {
	case "block":
		if shadow && !enf {
			v = "shadow"
		} else {
			v = "block"
		}
	case "shadow":
		if enf {
			v = "block"
		} else {
			v = "shadow"
		}
	case "off":
		if enf {
			v = "block"
		} else {
			v = "off"
		}
	case "warn":
		if enf {
			v = "block"
		} else if ask {
			v = "ask"
		} else {
			v = "warn"
		}
	}
	switch src {
	case "unreadable":
		stamp = fmt.Sprintf("(control:%s mode:%s verdict:%s) the controls register is unreadable at %s, so the rule is decided as a block row: it fails closed. Remedy: restore standards/naming/controls.tsv (installed: bin/controls.tsv beside the guards, landed by the runtime install)", id, mode, v, reg)
	case "norow":
		stamp = fmt.Sprintf("(control:%s mode:%s verdict:%s) the controls register has no admission row for this rule, so it is decided as a block row. Remedy: add the row to standards/naming/controls.tsv", id, mode, v)
	default:
		stamp = fmt.Sprintf("(control:%s mode:%s verdict:%s)", id, mode, v)
	}
	g.lastDecideID = id
	switch v {
	case "block", "shadow", "warn", "ask", "off":
	default:
		v = "block"
	}
	return v, stamp, true
}

// floor_confinement_covers <guard> <rule>
func (g *guard) confinementCovers(guardName, rule string) bool {
	if guardName != "bash" || g.tool != "Bash" {
		return false
	}
	switch rule {
	case "cd-cfg-then-fetch", "cd-cfg-then-extract", "cd-cfg-then-find-exec", "cd-cfg-then-mutate", "cd-cfg-then-plutil", "cd-cfg-then-redirect",
		"cd-bridge-copy", "cd-bridge-destroy", "cd-bridge-move", "destructive-at-cfg", "rsync-delete-cfg",
		"extract-into-cfg", "extractor-writes-cfg", "mutate-into-cfg", "plutil-writes-cfg", "redirect-into-cfg",
		"mutate-onto-surface", "mutate-aimed-surface", "redirect-floor-surface", "inplace-floor-surface", "outdir-onto-surface",
		"outflag-onto-surface", "jq-rewrites-surface", "dasel-at-surface", "dd-at-surface", "tar-archive-at-surface", "git-write-at-surface":
	default:
		return false
	}
	if strings.Contains(g.in, "dangerouslyDisableSandbox") {
		return false
	}
	if grepQ(`github.*workflows`, true, g.subject) {
		return false
	}
	fcm, fcs := "", ""
	for _, d := range []string{"/Library/Application Support/ClaudeCode", "/etc/claude-code"} {
		if isRegular(d + "/harbor-confinement") {
			fcm, fcs = d+"/harbor-confinement", d+"/managed-settings.json"
			break
		}
	}
	if fcm == "" || isLink(fcm) || isLink(fcs) {
		return false
	}
	if lsUID(fcm) != "0" || lsUID(fcs) != "0" {
		return false
	}
	b, err := os.ReadFile(fcm)
	if err != nil {
		return false
	}
	skip := false
	for _, l := range lines(string(b)) {
		if l == "skip=covered" {
			skip = true
		}
	}
	if !skip {
		return false
	}
	// managed allowWrite rows, only when the sandbox is on and fails closed
	mb, err := os.ReadFile(fcs)
	if err != nil {
		return false
	}
	var m map[string]any
	if json.Unmarshal(mb, &m) != nil {
		return false
	}
	sb, _ := m["sandbox"].(map[string]any)
	if sb == nil || sb["enabled"] != true || sb["failIfUnavailable"] != true {
		return false
	}
	var rows []string
	if fs, ok := sb["filesystem"].(map[string]any); ok {
		if aw, ok := fs["allowWrite"].([]any); ok {
			for _, r := range aw {
				if s, ok := r.(string); ok {
					rows = append(rows, s)
				} else {
					return false
				}
			}
		}
	}
	fcw := strings.Join(rows, "\n")
	fcw = fcw + "\n" + g.getenv("CLAUDE_PROJECT_DIR") + "\n" + g.pwd + "\n" + g.field(".cwd") + "\n" + g.getenv("TMPDIR") + "\n/tmp\n/private/tmp"
	live := g.liveDir
	if live == "" {
		live = g.home + "/.claude"
	}
	for _, t := range []string{g.configDir(), live} {
		if g.confUnder(t, fcw) {
			return false
		}
	}
	fcp := g.field(".cwd")
	dirs := []string{g.configDir(), live}
	if v := g.getenv("CLAUDE_PROJECT_DIR"); v != "" {
		dirs = append(dirs, v+"/.claude")
	} else {
		dirs = append(dirs, "")
	}
	dirs = append(dirs, g.pwd+"/.claude")
	if fcp != "" {
		dirs = append(dirs, fcp+"/.claude")
	}
	if confWidened(dirs) {
		return false
	}
	return true
}

func lsUID(p string) string {
	st, err := os.Lstat(p)
	if err != nil {
		return ""
	}
	if s, ok := st.Sys().(*syscall.Stat_t); ok {
		return fmt.Sprint(s.Uid)
	}
	return ""
}

func (g *guard) confUnder(dir, rows string) bool {
	fut := strings.TrimSuffix(dir, "/") + "/"
	fur := physDir(dir)
	if fur != "" {
		fur = strings.TrimSuffix(fur, "/") + "/"
	}
	for _, l := range lines(rows + "\n") {
		if l == "" {
			continue
		}
		if l == "~" {
			l = g.home
		} else if strings.HasPrefix(l, "~/") {
			l = g.home + "/" + l[2:]
		}
		if k := strings.IndexByte(l, '*'); k >= 0 {
			l = l[:k]
		}
		l = strings.TrimSuffix(l, "/")
		root := l
		if root == "" {
			root = "/"
		}
		flr := physDir(root)
		l = l + "/"
		if flr != "" {
			flr = strings.TrimSuffix(flr, "/") + "/"
		}
		for _, x := range []string{fut, fur} {
			if x == "" {
				continue
			}
			if strings.HasPrefix(x, l) {
				return true
			}
			if flr != "" && strings.HasPrefix(x, flr) {
				return true
			}
		}
	}
	return false
}

func confWidened(dirs []string) bool {
	for _, d := range dirs {
		if d == "" {
			continue
		}
		for _, f := range []string{d + "/settings.json", d + "/settings.local.json"} {
			if !exists(f) {
				continue
			}
			b, err := os.ReadFile(f)
			if err != nil {
				return true
			}
			var m map[string]any
			if json.Unmarshal(b, &m) != nil {
				return true
			}
			if _, ok := m["sandbox"]; ok {
				return true
			}
			if p, ok := m["permissions"].(map[string]any); ok {
				if ad, ok := p["additionalDirectories"].([]any); ok && len(ad) > 0 {
					return true
				}
				if al, ok := p["allow"].([]any); ok {
					for _, a := range al {
						if s, ok := a.(string); ok && (strings.HasPrefix(s, "Edit(") || strings.HasPrefix(s, "Write(")) {
							return true
						}
					}
				}
			}
		}
	}
	return false
}

// floor_log_decision <guard> <verdict> <rule.shape>
var obsGuards = " bash egress selfedit integrity web wrapper session cloud destroy deliverables prod inject govern apiroute ask "
var obsVerdicts = " block allow deny ask gate advise override armed shadow covered "
var obsShapes = " argv flat path channel content meta "
var obsTools = " Bash Write Edit MultiEdit NotebookEdit WebFetch WebSearch Task Agent ToolSearch mcp none other "

func onlyChars(s, set string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if strings.IndexByte(set, s[i]) < 0 {
			return false
		}
	}
	return true
}

func (g *guard) logDecision(guardName, verdict, rs string) {
	og := guardName
	if !onlyChars(og, "abcdefghijklmnopqrstuvwxyz0123456789-") || !strings.Contains(obsGuards, " "+og+" ") {
		og = "other"
	}
	ov := verdict
	if !onlyChars(ov, "abcdefghijklmnopqrstuvwxyz-") || !strings.Contains(obsVerdicts, " "+ov+" ") {
		ov = "other"
	}
	if ov == "allow" && g.shadowed {
		return
	}
	or := ruleOf(rs)
	osh := rs
	if k := strings.LastIndexByte(rs, '.'); k >= 0 {
		osh = rs[k+1:]
	}
	if !onlyChars(or, "abcdefghijklmnopqrstuvwxyz0123456789-") || len(or) > 40 {
		or = "unclassified"
	}
	if !onlyChars(osh, "abcdefghijklmnopqrstuvwxyz") || !strings.Contains(obsShapes, " "+osh+" ") {
		osh = "meta"
	}
	ot := g.tool
	if ot == "" {
		ot = "none"
	} else if !onlyChars(ot, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_") {
		ot = "other"
	}
	if !strings.Contains(obsTools, " "+ot+" ") {
		if strings.HasPrefix(ot, "mcp__") {
			ot = "mcp"
		} else {
			ot = "other"
		}
	}
	ocfg := g.argv0dir()
	if k := strings.LastIndexByte(ocfg, '/'); k >= 0 {
		ocfg = ocfg[:k]
	}
	for strings.HasSuffix(ocfg, "/") && ocfg != "/" {
		ocfg = strings.TrimSuffix(ocfg, "/")
	}
	if !strings.HasPrefix(ocfg, "/") {
		return
	}
	oh := "unknown-host"
	oht := ocfg + "/.helm-obs-host"
	if isRegular(oht) && !isLink(oht) {
		if b, err := os.ReadFile(oht); err == nil {
			r := string(b)
			if k := strings.IndexByte(r, '\n'); k >= 0 {
				r = r[:k]
			}
			if onlyChars(r, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") {
				oh = r
			}
		}
	}
	odir := ocfg + "/MEMORY/OBSERVABILITY/" + oh
	if syscall.Access(odir, 2) == nil {
		return
	}
	osink := odir + "/guard-decisions.jsonl"
	if !isRegular(osink) || isLink(osink) {
		return
	}
	ots := time.Now().UTC().Format("2006-01-02T15:04:05Z")
	odg := "-"
	switch ov {
	case "block", "deny", "ask", "shadow", "covered":
		odg = obsDigest(ocfg, g.subject, true)
	}
	osid := ""
	if strings.HasPrefix(g.in, `{"session_id":"`) {
		osid = g.in[len(`{"session_id":"`):]
		if k := strings.IndexByte(osid, '"'); k >= 0 {
			osid = osid[:k]
		}
	}
	if !onlyChars(osid, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") || len(osid) > 64 {
		osid = ""
	}
	osk := "-"
	if osid != "" {
		osk = obsDigest(ocfg, "sid:"+osid, true)
	}
	oc := "-"
	if ot == "Bash" {
		oc = "off"
		omk := ""
		if om := g.getenv("HARBOR_SCOPE_MANAGED_SETTINGS"); om != "" {
			dir := om
			if k := strings.LastIndexByte(om, '/'); k >= 0 {
				dir = om[:k]
			}
			if isRegular(dir + "/harbor-confinement") {
				omk = dir + "/harbor-confinement"
			}
		} else {
			for _, c := range []string{"/Library/Application Support/ClaudeCode/harbor-confinement", "/etc/claude-code/harbor-confinement", "/mnt/c/Program Files/ClaudeCode/harbor-confinement"} {
				if isRegular(c) {
					omk = c
					break
				}
			}
		}
		if omk != "" {
			oc = "confined"
		}
		if oc == "confined" && (strings.Contains(g.in, `"dangerouslyDisableSandbox":true`) || strings.Contains(g.in, `"dangerouslyDisableSandbox": true`)) {
			oc = "unconfined"
		}
		if oc == "confined" && obsExcluded(omk, g.subject) {
			oc = "excluded"
		}
	}
	ox := "-"
	if oc == "unconfined" && og == "bash" {
		ox = obsClass(g.subject)
	}
	rec := fmt.Sprintf(`{"v":1,"ts":"%s","g":"%s","d":"%s","r":"%s","s":"%s","t":"%s","h":"%s","sk":"%s","c":"%s","x":"%s"}`+"\n",
		ots, og, ov, or, osh, ot, odg, osk, oc, ox)
	f, err := os.OpenFile(osink, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		return
	}
	f.WriteString(rec)
	f.Close()
}

// obsExcluded: the sh twin's excluded test (harbor/D-100). An `exclude=<pattern>` line of the marker covers the subject
// when the subject is one plain command: `<p> *` matches <p> alone or <p> and arguments, a row with no wildcard exactly.
func obsExcluded(marker, subject string) bool {
	if subject == "" || strings.ContainsAny(subject, ";&|<>`$()\n") {
		return false
	}
	b, err := os.ReadFile(marker)
	if err != nil {
		return false
	}
	for _, l := range strings.Split(string(b), "\n") {
		p, ok := strings.CutPrefix(l, "exclude=")
		if !ok {
			continue
		}
		if base, wild := strings.CutSuffix(p, " *"); wild {
			if subject == base || strings.HasPrefix(subject, base+" ") {
				return true
			}
		} else if subject == p {
			return true
		}
	}
	return false
}

// floor_obs_digest: 16 hex of sha256(salt ":" subject[0:512]), or "-".
func obsDigest(cfg, subject string, _ bool) string {
	if subject == "" {
		return "-"
	}
	sf := cfg + "/.helm-obs-salt"
	if !isRegular(sf) || isLink(sf) {
		return "-"
	}
	b, err := os.ReadFile(sf)
	if err != nil {
		return "-"
	}
	salt := string(b)
	if k := strings.IndexByte(salt, '\n'); k >= 0 {
		salt = salt[:k]
	}
	if len(salt) != 32 || !onlyChars(salt, "0123456789abcdef") {
		return "-"
	}
	if len(subject) > 512 {
		subject = subject[:512]
	}
	h := sha256.Sum256([]byte(salt + ":" + subject))
	return hex.EncodeToString(h[:])[:16]
}

// floor_obs_class: the escape class of an unconfined call, from its first verb.
func obsClass(xs string) string {
	if strings.Contains(xs, "session-titles/") {
		return "session-title"
	}
	if fnmatch("*event-bus.sh*emit*", xs, false) || strings.Contains(xs, "harbor event emit") {
		return "event-bus"
	}
	xv := ""
	for n := 0; n < 6; n++ {
		xs = strings.TrimLeft(xs, " \t\n\r\v\f")
		k := strings.IndexAny(xs, " \t\n\r\v\f;&|<>()")
		if k < 0 {
			xv = xs
		} else {
			xv = xs[:k]
		}
		if xv == "cd" || xv == "pushd" {
			xr := xs
			if k := strings.Index(xs, "&&"); k >= 0 {
				xr = xs[k+2:]
			}
			if xr == xs {
				if k := strings.IndexByte(xs, ';'); k >= 0 {
					xr = xs[k+1:]
				}
			}
			if xr == xs {
				break
			}
			xs = xr
			continue
		}
		if fnmatch("[A-Za-z_]*=*", xv, false) {
			xr := xs
			if k := strings.IndexAny(xs, " \t\n\r\v\f"); k >= 0 {
				xr = xs[k+1:]
			}
			if xr == xs {
				break
			}
			xs = xr
			continue
		}
		break
	}
	if k := strings.LastIndexByte(xv, '/'); k >= 0 {
		xv = xv[k+1:]
	}
	switch xv {
	case "for", "while", "until", "if", "case", "{", "!", "function", "":
		return "compound"
	case "cd", "pushd", "grep", "egrep", "fgrep", "rg", "sed", "awk", "cat", "head", "tail", "ls", "find", "wc", "sort", "uniq", "jq", "diff", "cmp", "stat", "file", "echo", "printf", "test", "[", "pwd", "tr", "cut", "basename", "dirname", "realpath", "readlink", "fd", "tree", "du", "df", "which", "type", "command", "date", "env", "true", "false", "column", "less", "more", "nl", "xargs", "wait", "sleep":
		return "readonly"
	case "git", "gh":
		return "vcs"
	case "gcx", "gcloud", "bq", "cu", "stape", "gsutil", "aws", "az", "fly", "kubectl", "terraform", "firebase", "wrangler":
		return "cloud"
	case "docker", "docker-compose", "colima", "podman":
		return "container"
	case "sh", "bash", "zsh", "dash":
		return "script"
	case "python", "python3", "uv", "uvx", "node", "bun", "npm", "npx", "pnpm", "ruby", "perl", "deno", "pip", "pip3", "pytest":
		return "interp"
	case "curl", "wget", "ssh", "scp", "rsync", "nc", "ping", "dig", "nslookup":
		return "network"
	case "mkdir", "cp", "mv", "rm", "touch", "chmod", "chown", "ln", "install", "mktemp", "rmdir", "ditto", "tee":
		return "fsmutate"
	case "open", "osascript", "launchctl", "brew", "sudo", "defaults", "pkill", "kill", "killall", "ps", "lsof", "pbcopy", "pbpaste", "caffeinate", "say", "security", "codesign", "xcrun":
		return "system"
	}
	f := xs
	if k := strings.IndexAny(xs, " \t\n\r\v\f"); k >= 0 {
		f = xs[:k]
	}
	if strings.HasPrefix(f, "./") || strings.HasPrefix(f, "/") {
		return "script"
	}
	return "other"
}
