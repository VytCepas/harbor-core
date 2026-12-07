//go:build rxlog

package main

// The dev build records every (dialect, pattern, subject) it evaluates, for the regex oracle check (check-regex.sh).
import (
	"os"
	"strconv"
	"strings"
)

var rxLogF *os.File

func recordMatch(r *rx, s string) {
	if rxLogF == nil {
		p := os.Getenv("ABGO_RXLOG")
		if p == "" {
			return
		}
		f, err := os.OpenFile(p, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
		if err != nil {
			return
		}
		rxLogF = f
	}
	if strings.ContainsAny(s, "\n") || strings.ContainsAny(r.src, "\n") {
		return
	}
	k := "T"
	if r.eng == engBWK {
		k = "B"
	}
	if r.icase {
		k += "i"
	}
	if r.longest {
		k += "L"
	}
	rxLogF.WriteString(k + "\t" + strconv.Quote(r.src) + "\t" + strconv.Quote(s) + "\n")
}

// recordBackref logs a fork-bomb candidate line for the back-reference oracle.
func recordBackref(s string) {
	recordMatch(&rx{src: "@@BACKREF@@", eng: engTRE}, s)
}
