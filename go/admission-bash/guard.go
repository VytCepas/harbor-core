package main

// guard.go: bin/admission-bash.sh's own flow. The rules are in rules.go, in the file's order; a floor_block that exits
// unwinds here as a panic carrying the exit code.

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

type guardExit struct{ code int }

func newGuard() *guard {
	g := &guard{env: map[string]string{}, envSet: map[string]bool{}}
	for _, kv := range os.Environ() {
		if k := strings.IndexByte(kv, '='); k > 0 {
			g.env[kv[:k]] = kv[k+1:]
			g.envSet[kv[:k]] = true
		}
	}
	g.home = g.env["HOME"]
	g.argv0 = os.Args[0]
	g.pwd = logicalPwd(g.env["PWD"])
	d := "."
	if k := strings.LastIndexByte(g.argv0, '/'); k >= 0 {
		d = g.argv0[:k]
	}
	if d == "" {
		d = "/"
	}
	if !strings.HasPrefix(d, "/") {
		d = g.pwd + "/" + d
	}
	g.dir = filepath.Clean(d)
	// FLOOR_MAX_NORM
	g.maxNorm = 32768
	if v := g.env["FLOOR_MAX_NORM"]; v != "" && isAllDigits(v) {
		if n, err := strconv.Atoi(v); err == nil && n >= 4096 {
			g.maxNorm = n
		}
	}
	return g
}

// logicalPwd: $PWD when it names the current directory, else the physical one (what the shell starts with).
func logicalPwd(envPwd string) string {
	wd, _ := os.Getwd()
	if envPwd != "" && strings.HasPrefix(envPwd, "/") {
		a, e1 := os.Stat(envPwd)
		b, e2 := os.Stat(".")
		if e1 == nil && e2 == nil && os.SameFile(a, b) {
			return envPwd
		}
	}
	return wd
}

func runGuard() int { return runGuardWith(nil) }

// runGuardWith runs the guard, with probe (if any) called first: the panic probe's way into this same recovery.
// A panic is a guard that reached no verdict: one line on stderr and exit 2, a deny, never a goroutine dump.
func runGuardWith(probe func()) (code int) {
	defer func() {
		if r := recover(); r != nil {
			msg := strings.Join(strings.Fields(fmt.Sprint(r)), " ")
			if len(msg) > 200 {
				msg = msg[:200]
			}
			os.Stderr.WriteString("HELM FLOOR [bash:guard-crash]: BLOCKED — the admission-bash binary failed internally (" + msg + "), so it reached no verdict; the sh guard admission-bash.sh is the fallback\n")
			code = 2
		}
	}()
	g := newGuard()
	if g.env["HARBOR_ADMISSION_DISABLE"] == "1" {
		return 0
	}
	if probe != nil {
		probe()
	}
	b, err := io.ReadAll(os.Stdin)
	if err != nil {
		return 0
	}
	g.in = cs(strings.ReplaceAll(string(b), "\x00", ""))
	code = g.run()
	os.Stdout.Write(g.stdout.Bytes())
	os.Stderr.Write(g.stderr.Bytes())
	return code
}

func (g *guard) run() (code int) {
	defer func() {
		if r := recover(); r != nil {
			if e, ok := r.(guardExit); ok {
				code = e.code
				return
			}
			panic(r)
		}
	}()
	if !g.preamble() {
		return 0
	}
	g.rules()
	g.logDecision("bash", "allow", "bash-clean.meta")
	return 0
}

// preamble: lines 17-72. false means the guard has already exited 0.
func (g *guard) preamble() bool {
	g.tool = g.field(".tool_name")
	if g.tool != "Bash" && g.tool != "Monitor" {
		return false
	}
	g.cmd = g.field(".tool_input.command")
	if g.cmd == "" {
		return false
	}
	g.subject = g.cmd
	if strings.Contains(g.cmd, "<<") {
		g.cmd = cs(hdDocView(g.cmd))
	}
	g.cmd = cs(g.homeParam(g.cmd))
	g.targets = cs(g.bashTargets(g.cmd))
	if tcn := g.canonLines(g.targets); tcn != "" {
		g.targets = g.targets + "\n" + tcn
	}
	if strings.Contains(g.cmd, "$IFS") || strings.Contains(g.cmd, "${IFS") {
		tif := cs(sedRun(g.targets+"\n", []sedExpr{
			sedE(`\$\{IFS(:[0-9]+(:[0-9]+)?|[%#][%#]?[^}]*)?\}`, " ", true),
			sedE(`\$IFS([^A-Za-z0-9_])`, ` \1`, true),
			sedE(`\$IFS([^A-Za-z0-9_])`, ` \1`, true),
			sedE(`\$IFS$`, " ", false),
		}))
		if tif != g.targets {
			g.targets = g.targets + "\n" + tif
		}
	}
	g.pts = g.targets
	if strings.Contains(g.cmd, "<<") && !(strings.Contains(g.cmd, "$IFS") || strings.Contains(g.cmd, "${IFS")) {
		ptsc := hdDefuseQuotedBodies(g.cmd)
		if ptsc != g.cmd {
			g.pts = cs(g.bashTargets(ptsc))
			if tcn := g.canonLines(g.pts); tcn != "" {
				g.pts = g.pts + "\n" + tcn
			}
		}
	}
	g.segLoad(g.cmd)
	if g.dumpMode {
		return true
	}
	if g.heredocInertOnly(true) {
		return false
	}
	return true
}
