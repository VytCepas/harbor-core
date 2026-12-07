package main

// oracle.go: `--rxoracle <log> <outdir>` groups the rxlog build's (dialect, pattern, subject) records by pattern and
// writes, per pattern, the raw pattern, its subjects and the Go verdicts, for check-regex.sh to put to the real tools.

import (
	"bufio"
	"os"
	"strconv"
	"strings"
)

func rxOracle(logPath, out string) {
	f, err := os.Open(logPath)
	if err != nil {
		os.Stderr.WriteString(err.Error() + "\n")
		os.Exit(1)
	}
	defer f.Close()
	type grp struct {
		kind, pat string
		subj      []string
		seen      map[string]bool
	}
	gs := map[string]*grp{}
	var order []string
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 1<<20), 1<<26)
	for sc.Scan() {
		p := strings.SplitN(sc.Text(), "\t", 3)
		if len(p) != 3 {
			continue
		}
		pat, e1 := strconv.Unquote(p[1])
		sub, e2 := strconv.Unquote(p[2])
		if e1 != nil || e2 != nil {
			continue
		}
		key := p[0] + "\x00" + pat
		g := gs[key]
		if g == nil {
			g = &grp{kind: p[0], pat: pat, seen: map[string]bool{}}
			gs[key] = g
			order = append(order, key)
		}
		if !g.seen[sub] {
			g.seen[sub] = true
			g.subj = append(g.subj, sub)
		}
	}
	os.MkdirAll(out, 0o755)
	for i, key := range order {
		g := gs[key]
		base := out + "/" + strconv.Itoa(i+1)
		os.WriteFile(base+".kind", []byte(g.kind+"\n"), 0o644)
		os.WriteFile(base+".pat", []byte(g.pat), 0o644)
		os.WriteFile(base+".subj", []byte(strings.Join(g.subj, "\n")+"\n"), 0o644)
		var v strings.Builder
		if g.pat == "@@BACKREF@@" {
			// verdict of the capture-and-compare emulation, per candidate line
			for n, s := range g.subj {
				m1 := reFB1.FindStringSubmatch(s)
				m2 := reFB2.FindStringSubmatch(s)
				if (m1 != nil && m1[1] == m1[2] && m1[2] == m1[3]) || (m2 != nil && m2[1] == m2[3] && m2[3] == m2[4]) {
					v.WriteString(strconv.Itoa(n+1) + "\n")
				}
			}
			os.WriteFile(base+".go", []byte(v.String()), 0o644)
			continue
		}
		eng := engTRE
		if strings.HasPrefix(g.kind, "B") {
			eng = engBWK
		}
		icase := strings.Contains(g.kind, "i")
		longest := strings.Contains(g.kind, "L")
		r := getRx(eng, g.pat, icase, longest)
		if r.bad {
			os.WriteFile(base+".go", []byte("BAD\n"), 0o644)
			continue
		}
		for n, s := range g.subj {
			if longest {
				ll := toL1(s)
				for _, m := range r.re.FindAllStringIndex(ll, -1) {
					if m[1] > m[0] {
						v.WriteString(strconv.Itoa(n+1) + ":" + fromL1(ll[m[0]:m[1]]) + "\n")
					}
				}
			} else if r.re.MatchString(toL1(s)) {
				v.WriteString(strconv.Itoa(n+1) + "\n")
			}
		}
		os.WriteFile(base+".go", []byte(v.String()), 0o644)
	}
}
