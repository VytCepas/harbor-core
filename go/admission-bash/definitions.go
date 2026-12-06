package main

import (
	"regexp"
	"strconv"
)

var (
	reSegcID      = regexp.MustCompile(`^SEGC:([0-9][0-9]*):`)
	reInertCmd    = regexp.MustCompile(`^((/usr)?(/local)?/bin/|/opt/homebrew/bin/)?(echo|printf|grep|egrep|fgrep|rg|ag|ack|sort|uniq|wc|head|tail|cut|tr|cat|comm|basename|dirname)$`)
	reSinkTextCmd = regexp.MustCompile(`^((/usr)?(/local)?/bin/|/opt/homebrew/bin/)?(grep|egrep|fgrep|wc|head|tail|cut|tr|uniq|comm)$`)
	reDashLetter  = regexp.MustCompile(`^-[A-Za-z]`)
)

// surface state set by rulesCatastrophic and rulesSurfaces
type surfaceState struct {
	homeRE, rmHome                            string
	cfgAbs, cfgAbsRE, liveRE, cfgRE, cfgdirRE string
	surface, cfgTok, pluWT                    string
	sinkRO                                    bool
}

// maxNormS: FLOOR_MAX_NORM as the shell prints it (the env spelling when honoured).
func (g *guard) maxNormS() string {
	if v := g.env["FLOOR_MAX_NORM"]; v != "" && isAllDigits(v) && g.maxNorm != 32768 {
		return v
	}
	if v := g.env["FLOOR_MAX_NORM"]; v != "" && isAllDigits(v) {
		if n, err := strconv.Atoi(v); err == nil && n >= 4096 {
			return v
		}
	}
	return "32768"
}
