package main

// devtools.go: comparison modes used while porting; not part of the hook path.

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func devMain(args []string) bool {
	if len(args) < 1 {
		return false
	}
	switch args[0] {
	case "--normalize":
		b, _ := readAllStdin()
		os.Stdout.WriteString(normalizeAwk(string(b)))
		return true
	case "--panic-probe":
		// the hook never passes this: it proves the recovery in runGuardWith on the real binary
		os.Exit(runGuardWith(func() { panic("panic probe") }))
		return true
	case "--rxoracle":
		rxOracle(args[1], args[2])
		return true
	case "--dump":
		g := newGuard()
		b, _ := readAllStdin()
		g.in = cs(strings.ReplaceAll(string(b), "\x00", ""))
		g.dumpMode = true
		g.tool = g.field(".tool_name")
		if g.tool != "Bash" && g.tool != "Monitor" {
			os.Stdout.WriteString("@@NOTSHELL\n")
			return true
		}
		if g.field(".tool_input.command") == "" {
			os.Stdout.WriteString("@@EMPTY\n")
			return true
		}
		g.preamble()
		fmt.Printf("@@CMD\n%s\n@@TARGETS\n%s\n@@PTS\n%s\n@@SEGS\n%s\n", g.cmd, g.targets, g.pts, g.segs)
		if g.heredocInertOnly(true) {
			fmt.Println("@@INERT 1")
		} else {
			fmt.Println("@@INERT 0")
		}
		return true
	case "--normalize-dir": // <in-dir> <out-dir>
		ents, _ := os.ReadDir(args[1])
		os.MkdirAll(args[2], 0o755)
		for _, e := range ents {
			b, _ := os.ReadFile(filepath.Join(args[1], e.Name()))
			os.WriteFile(filepath.Join(args[2], strings.TrimSuffix(e.Name(), ".txt")+".go.txt"), []byte(normalizeAwk(string(b))), 0o644)
		}
		return true
	}
	fmt.Fprintln(os.Stderr, "unknown dev mode")
	return true
}
