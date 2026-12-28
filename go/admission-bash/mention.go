package main

// mention.go: floor_mention_view and floor_mention_only (bin/library-admission.sh), the proof that a command only reads
// or prints, so a gate tool or a merge named in it is text. The reasons are beside the sh functions.

import (
	"regexp"
	"strings"
)

type mentionDoc struct {
	delim  string
	quoted bool
	dash   bool
}

type mentionScan struct {
	s    string
	i    int // 0-based; the sh twin counts from 1
	docs []mentionDoc
}

func (m *mentionScan) at(i int) byte { // 0 past either end, as an unset awk array cell is ""
	if i < 0 || i >= len(m.s) {
		return 0
	}
	return m.s[i]
}

func isOneOf(c byte, set string) bool { return c != 0 && strings.IndexByte(set, c) >= 0 }

func (m *mentionScan) opener() bool {
	m.i += 2
	d := mentionDoc{}
	if m.at(m.i) == '-' {
		d.dash = true
		m.i++
	}
	for isOneOf(m.at(m.i), " \t") {
		m.i++
	}
	var dw []byte
	for m.i < len(m.s) {
		c := m.s[m.i]
		if isOneOf(c, " \t\n;&|<>()") {
			break
		}
		if c == '$' || c == '`' {
			return false
		}
		if c == '\\' {
			d.quoted = true
			if m.i+1 < len(m.s) {
				dw = append(dw, m.s[m.i+1])
			}
			m.i += 2
			continue
		}
		if c == '\'' || c == '"' {
			d.quoted = true
			b := m.i + 1
			for b < len(m.s) && m.s[b] != c {
				if m.s[b] == '\n' || m.s[b] == '\\' {
					return false
				}
				dw = append(dw, m.s[b])
				b++
			}
			if b >= len(m.s) {
				return false
			}
			m.i = b + 1
			continue
		}
		dw = append(dw, c)
		m.i++
	}
	if len(dw) == 0 {
		return false
	}
	d.delim = string(dw)
	m.docs = append(m.docs, d)
	return true
}

var reMentionExpands = regexp.MustCompile(`\$[(\[{]`)

// bodies: i is at the newline that ends the opener line; it is left at the one that ends the last terminator.
func (m *mentionScan) bodies() bool {
	for _, d := range m.docs {
		found := false
		for m.i < len(m.s) {
			m.i++
			a := m.i
			for m.i < len(m.s) && m.s[m.i] != '\n' {
				m.i++
			}
			l := ""
			if a < len(m.s) {
				l = m.s[a:m.i]
			}
			x := l
			if d.dash {
				x = trimLeadTabs(x)
			}
			if x == d.delim {
				found = true
				break
			}
			if !d.quoted && (reMentionExpands.MatchString(l) || strings.Contains(l, "`") || strings.HasSuffix(l, "\\")) {
				return false
			}
		}
		if !found {
			return false
		}
	}
	m.docs = nil
	return true
}

var reMentionCommandV = regexp.MustCompile(`^command[ \t]+-[vV][ \t]+`)

// mentionView: floor_mention_view; ok is its exit 0.
func mentionView(cmd string) (string, bool) {
	if k := strings.IndexByte(cmd, 3); k >= 0 { // awk's record separator
		if k != len(cmd)-1 {
			return "", false
		}
		cmd = cmd[:k]
	}
	m := &mentionScan{s: cmd}
	n := len(cmd)
	st := []byte{'T'}
	top := func() byte { return st[len(st)-1] }
	var o strings.Builder
	ws := true
	for m.i < n {
		i := m.i
		c, nx := cmd[i], m.at(i+1)
		if c == '`' {
			return "", false
		}
		if c == '$' && nx == '(' {
			if top() == 'P' || m.at(i+2) == '(' {
				return "", false
			}
			st = append(st, 'P')
			o.WriteString("$(")
			m.i += 2
			ws = true
			continue
		}
		if c == '$' && nx == '[' { // the old spelling of $(( )): a << in it opens no heredoc
			return "", false
		}
		if c == '$' && nx == '{' {
			k := i + 2
			for b := m.at(k); b == '_' || b >= '0' && b <= '9' || b >= 'A' && b <= 'Z' || b >= 'a' && b <= 'z'; b = m.at(k) {
				k++
			}
			if k == i+2 || m.at(k) != '}' {
				return "", false
			}
			o.WriteString(cmd[i : k+1])
			m.i = k + 1
			ws = false
			continue
		}
		if top() == 'D' {
			if c == '\\' {
				o.WriteString(cmd[i:min(i+2, n)])
				m.i += 2
				continue
			}
			if c == '"' {
				st = st[:len(st)-1]
			}
			o.WriteByte(c)
			m.i++
			continue
		}
		if c == '\\' {
			if top() == 'P' {
				return "", false
			}
			if nx == '\n' {
				m.i += 2
				continue
			}
			o.WriteString(cmd[i:min(i+2, n)])
			m.i += 2
			ws = false
			continue
		}
		if c == '$' && (nx == '\'' || nx == '"') {
			return "", false
		}
		if c == '\'' {
			if top() == 'P' {
				return "", false
			}
			k := strings.IndexByte(cmd[i+1:], '\'')
			if k < 0 {
				return "", false
			}
			k += i + 1
			o.WriteString(cmd[i : k+1])
			m.i = k + 1
			ws = false
			continue
		}
		if c == '"' {
			if top() == 'P' {
				return "", false
			}
			st = append(st, 'D')
			o.WriteByte(c)
			m.i++
			ws = false
			continue
		}
		if c == '(' {
			return "", false
		}
		if c == ')' {
			if top() != 'P' || len(m.docs) > 0 {
				return "", false
			}
			st = st[:len(st)-1]
			o.WriteByte(c)
			m.i++
			ws = false
			continue
		}
		if (c == '<' || c == '>') && nx == '(' {
			return "", false
		}
		if c == '<' && nx == '<' {
			if m.at(i+2) == '<' {
				o.WriteString("<<<")
				m.i += 3
				ws = false
				continue
			}
			if !m.opener() {
				return "", false
			}
			o.WriteByte(' ')
			ws = true
			continue
		}
		if c == '#' && ws {
			for m.i < n && cmd[m.i] != '\n' {
				m.i++
			}
			continue
		}
		if c == '\n' {
			if len(m.docs) > 0 && !m.bodies() {
				return "", false
			}
			o.WriteByte('\n')
			m.i++
			ws = true
			continue
		}
		if ws && c == 'c' {
			k := i
			for k < n && k < i+64 && !isOneOf(cmd[k], "\n;&|<>") {
				k++
			}
			if l := reMentionCommandV.FindStringIndex(cmd[i:k]); l != nil {
				o.WriteString("which ")
				m.i += l[1]
				ws = true
				continue
			}
		}
		o.WriteByte(c)
		m.i++
		ws = isOneOf(c, " \t;&|")
	}
	if len(st) != 1 || len(m.docs) > 0 {
		return "", false
	}
	return o.String(), true
}

const mentionHiddenRE = `(^|[^[:alnum:]_.-])(script|parallel|gcx|busybox|toybox|sudo|doas|arch|setsid|caffeinate|stdbuf|ionice|exec|builtin)([[:space:]]|$)`

var (
	reMnDoc     = regexp.MustCompile(`\.(md|markdown|txt|text|rst|adoc|log|out|csv|tsv|jsonl|diff|patch)$`)
	reMnSedAddr = regexp.MustCompile(`^[0-9$,;pdq= ]+$|^/[^/]*/(,(/[^/]*/|[0-9$]+))?[pd]$`)
	reMnSedSub  = regexp.MustCompile(`(?s)^s[^A-Za-z0-9 \\]`)
	reMnSedFlag = regexp.MustCompile(`^[gpI0-9]*$`)
	reMnReader  = regexp.MustCompile(`^(echo|printf|cat|head|tail|wc|cut|tr|comm|basename|dirname|ls|pwd|cd|pushd|popd|true|false|:|test|\[|\[\[|which|type|whereis|where|whence|diff|cmp|stat|file|nl|od|strings|date|sleep|mkdir|jq|set|exit|done|fi|grep|egrep|fgrep)$`)
	reMnOperand = regexp.MustCompile(`(?s)^-.`)
	reMnSearch  = regexp.MustCompile(`^--(pre|pager|hostname-bin)`)
	reMnSort    = regexp.MustCompile(`^(-[A-Za-z]*[oT]|--(out|comp|temp|files0))`)
	reMnAwk     = regexp.MustCompile(`^[gmn]?awk$`)
	reMnAwkRun  = regexp.MustCompile(`^-|system|getline|[|>@]`)
	reMnSed     = regexp.MustCompile(`^g?sed$`)
	reMnSedOpt  = regexp.MustCompile(`^-[nErsu]+$`)
	reMnFindOut = regexp.MustCompile(`^-(delete|fprint|fprintf|fprint0|fls)$`)
	reMnFindRun = regexp.MustCompile(`^-(exec|execdir|ok|okdir)$`)
	reMnFindKid = regexp.MustCompile(`^(grep|egrep|fgrep|cat|head|tail|wc|ls|echo|basename|dirname)$`)
	reMnGitRun  = regexp.MustCompile(`^(-c|--config-env|--exec-path|--open-files-in-pager|--ext-diff|--textconv|--output|--upload-pack|--receive-pack)`)
	reMnGitOpen = regexp.MustCompile(`^-[A-Za-z]*O`)
	reMnGitVerb = regexp.MustCompile(`^(grep|show|log|diff|blame|ls-files|ls-tree|rev-parse|status|describe|shortlog|add|commit|tag|notes)$`)
	reMnGhVerb  = regexp.MustCompile(`^(issue|pr|release|gist) (create|comment|edit|view|list|status|checks|diff|close|reopen|review)$`)
	reMnIn      = regexp.MustCompile(`^[0-9]*<$`)
	reMnInAny   = regexp.MustCompile(`^[0-9]*(<|<<<)$`)
	reMnNames   = regexp.MustCompile(`^(echo|printf|which|type|whereis|where|whence|test|\[|\[\[|ls|basename|dirname|cd)$`)
	reMnFindAny = regexp.MustCompile(`^-(exec|ok)`)
	reMnGrep    = regexp.MustCompile(`^([ef]?grep|rg)$`)
	reMnPatOpt  = regexp.MustCompile(`^(-[A-Za-z]*[ef]|--(regexp|file)(=|$))`)
	reMnPatNext = regexp.MustCompile(`^-[A-Za-z]*e$`)
	reMnAssign  = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)
	reMnWrapper = regexp.MustCompile(`^(env|command|g?timeout|time|g?xargs|nice|nohup|do|then|else|elif|if|while|until|!)$`)
	reMnBinDir  = regexp.MustCompile(`^((/usr)?(/local)?/bin/|/opt/homebrew/bin/)`)
)

func mnGate(t string) bool { return reGateBase.MatchString(gbase(t)) }

func mnSedOK(t string) bool {
	if reMnSedAddr.MatchString(t) {
		return true
	}
	if !reMnSedSub.MatchString(t) {
		return false
	}
	dl, c := t[1], 0
	for j := 2; j < len(t); j++ {
		if t[j] == '\\' {
			j++
			continue
		}
		if t[j] == dl {
			if c++; c == 2 {
				return reMnSedFlag.MatchString(t[j+1:])
			}
		}
	}
	return false
}

type mnSeg struct {
	word, cmd string
	args      []string
	redirs    [][2]string
}

type mnTable struct {
	assign, out bool
}

func (s *mnSeg) arg(k int) string {
	if k < len(s.args) {
		return s.args[k]
	}
	return ""
}

func (t *mnTable) argsOK(s *mnSeg, c string) bool {
	if reMnReader.MatchString(c) {
		return true
	}
	if s.word != s.cmd {
		return false
	}
	switch {
	case c == "uniq":
		p := 0
		for _, a := range s.args {
			if !reMnOperand.MatchString(a) {
				p++
			}
		}
		return p < 2
	case inSet(c, "rg", "ag", "ack"), c == "sort":
		re := reMnSearch
		if c == "sort" {
			re = reMnSort
		}
		for _, a := range s.args {
			if re.MatchString(a) {
				return false
			}
		}
		return true
	case c == "tee":
		for _, a := range s.args {
			if !strings.HasPrefix(a, "-") {
				if !reMnDoc.MatchString(a) {
					return false
				}
				t.out = true
			}
		}
		return true
	case reMnAwk.MatchString(c):
		if len(s.args) == 0 {
			return false
		}
		for k := 0; k < len(s.args); k++ {
			a := s.args[k]
			if strings.HasPrefix(a, "-F") {
				if a == "-F" {
					k++
				}
				continue
			}
			if a == "-v" {
				continue
			}
			if reMnAwkRun.MatchString(a) {
				return false
			}
		}
		return true
	case reMnSed.MatchString(c):
		sc := false
		for _, a := range s.args {
			if strings.HasPrefix(a, "-") {
				if !reMnSedOpt.MatchString(a) {
					return false
				}
				continue
			}
			if !sc {
				if !mnSedOK(a) {
					return false
				}
				sc = true
			}
		}
		return sc
	case c == "find":
		for k, a := range s.args {
			if reMnFindOut.MatchString(a) || reMnFindRun.MatchString(a) && !reMnFindKid.MatchString(s.arg(k+1)) {
				return false
			}
		}
		return true
	case c == "git", c == "gh":
		if t.assign {
			return false
		}
		git := c == "git"
		w2, p, want := "", 0, 2
		if git {
			want = 1
		}
		for k := 0; k < len(s.args); k++ {
			a := s.args[k]
			if git && (reMnGitRun.MatchString(a) || w2 == "grep" && reMnGitOpen.MatchString(a)) {
				return false
			}
			if p == want {
				continue
			}
			if git && a == "-C" || !git && (a == "-R" || a == "--repo") {
				k++
				continue
			}
			if strings.HasPrefix(a, "-") {
				return false
			}
			if p++; p > 1 {
				w2 += " "
			}
			w2 += a
		}
		if git {
			return reMnGitVerb.MatchString(w2)
		}
		return reMnGhVerb.MatchString(w2)
	}
	return false
}

// mnCopies: the segment reads a gate file whole: the name is an operand, not a search pattern or a printed word.
func mnCopies(s *mnSeg, c string) bool {
	for _, r := range s.redirs {
		if reMnIn.MatchString(r[0]) && mnGate(r[1]) {
			return true
		}
	}
	if reMnNames.MatchString(c) {
		return false
	}
	if c == "find" {
		run := false
		for _, a := range s.args {
			run = run || reMnFindAny.MatchString(a)
		}
		if !run {
			return false
		}
	}
	if reMnGrep.MatchString(c) {
		ex, pat := false, false
		for _, a := range s.args {
			ex = ex || reMnPatOpt.MatchString(a)
		}
		for k := 0; k < len(s.args); k++ {
			a := s.args[k]
			if reMnPatNext.MatchString(a) || a == "--regexp" {
				k++
				continue
			}
			if strings.HasPrefix(a, "-") && !pat {
				continue
			}
			if !ex && !pat {
				pat = true
				continue
			}
			if mnGate(a) {
				return true
			}
		}
		return false
	}
	for _, a := range s.args {
		if mnGate(a) {
			return true
		}
	}
	return false
}

// mentionOnly: floor_mention_only. The sh twin runs in a subshell, so the caller's table is put back here.
func (g *guard) mentionOnly(cmd string) bool {
	if strings.Contains(cmd, "$IFS") || strings.Contains(cmd, "${IFS") {
		return false
	}
	if len(cmd) > g.maxNorm {
		return false
	}
	v, ok := mentionView(cmd)
	v = cs(mentionZone(v))
	if !ok || v == "" {
		return false
	}
	hid := grepQ(mentionHiddenRE, false, v)
	segs, segCmd := g.segs, g.segCmd
	g.segLoad(v)
	tab := g.segs
	g.segs, g.segCmd = segs, segCmd
	if tab == "" {
		return false
	}
	seen := map[int]*mnSeg{}
	max := 0
	for _, l := range plines(tab) {
		if len(l) < 5 || l[:3] != "SEG" || l[4] != ':' {
			continue
		}
		if l[3] == 'E' || l[3] == 'I' {
			return false
		}
		if strings.IndexByte("WCAR", l[3]) < 0 {
			continue
		}
		q := strings.IndexByte(l[5:], ':')
		if q < 0 {
			continue
		}
		id, val := awkNum(l[5:5+q]), l[5+q+1:]
		if id > max {
			max = id
		}
		s := seen[id]
		if s == nil {
			s = &mnSeg{}
			seen[id] = s
		}
		switch l[3] {
		case 'W':
			s.word = val
		case 'C':
			s.cmd = val
		case 'A':
			s.args = append(s.args, val)
		case 'R':
			if k := strings.IndexByte(val, ':'); k >= 0 {
				s.redirs = append(s.redirs, [2]string{val[:k], val[k+1:]})
			} else {
				s.redirs = append(s.redirs, [2]string{"", val})
			}
		}
	}
	t := &mnTable{}
	named, subst, anyCmd, copied := false, false, false, false
	for i := 1; i <= max; i++ {
		s := seen[i]
		if s == nil {
			continue
		}
		if reMnAssign.MatchString(s.word) || s.word == "for" {
			t.assign = true
		} else if s.word != s.cmd && !reMnWrapper.MatchString(gbase(s.word)) {
			return false
		}
		if s.word != s.cmd && hid {
			return false
		}
		for _, a := range s.args {
			named = named || mnGate(a)
			subst = subst || strings.Contains(a, "@SUB@")
		}
		for _, r := range s.redirs {
			if strings.Contains(r[0], ">") {
				if r[1] != "/dev/null" {
					t.out = true
					if !reMnDoc.MatchString(r[1]) {
						return false
					}
				}
			} else if !reMnInAny.MatchString(r[0]) {
				return false
			}
		}
	}
	for i := 1; i <= max; i++ {
		s := seen[i]
		if s == nil || s.word == "for" {
			continue
		}
		if s.cmd == "" { // a bare `< f > g` copies f in zsh
			copied = copied || mnCopies(s, "")
			continue
		}
		c := reMnBinDir.ReplaceAllString(s.cmd, "")
		anyCmd = true
		if !t.argsOK(s, c) {
			return false
		}
		copied = copied || mnCopies(s, c)
	}
	return anyCmd && !(t.out && (copied || t.assign || subst && named))
}

var reMnZone = regexp.MustCompile(`(^|[ \t\n\v\f\r(])TZ=[A-Z][A-Za-z]*/[A-Z][A-Za-z_]* date([ \t\v\f\r)]|$)`)

// mentionZone: `TZ=Area/City date` read as a plain date, the first on each line, as the sh twin's sed does.
func mentionZone(v string) string {
	l := strings.Split(v, "\n")
	for i, s := range l {
		if m := reMnZone.FindStringSubmatchIndex(s); m != nil {
			l[i] = s[:m[3]] + "date" + s[m[4]:]
		}
	}
	return strings.Join(l, "\n")
}
