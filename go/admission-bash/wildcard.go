package main

// wildcard.go: the shell's own pattern matcher (bash 3.2 as /bin/sh, C locale): `case word in $pat)` and the pathname
// expansion an unquoted expansion goes through.

import (
	"os"
	"sort"
	"strings"
)

// fnmatch: does s match the shell pattern p? pathname=true keeps `*`, `?` and brackets off `/`.
func fnmatch(p, s string, pathname bool) bool {
	return fnm(p, 0, s, 0, pathname)
}

func fnm(p string, pi int, s string, si int, pathname bool) bool {
	for pi < len(p) {
		c := p[pi]
		switch c {
		case '*':
			for pi < len(p) && p[pi] == '*' {
				pi++
			}
			if pi == len(p) {
				if pathname {
					return !strings.Contains(s[si:], "/")
				}
				return true
			}
			for k := si; k <= len(s); k++ {
				if fnm(p, pi, s, k, pathname) {
					return true
				}
				if k < len(s) && pathname && s[k] == '/' {
					return false
				}
			}
			return false
		case '?':
			if si >= len(s) || (pathname && s[si] == '/') {
				return false
			}
			pi++
			si++
		case '[':
			if si >= len(s) {
				return false
			}
			ok, np, valid := bracketMatch(p, pi, s[si])
			if !valid {
				// a `[` with no closing `]` is an ordinary character
				if s[si] != '[' {
					return false
				}
				pi++
				si++
				continue
			}
			if !ok || (pathname && s[si] == '/') {
				return false
			}
			pi = np
			si++
		case '\\':
			if pi+1 < len(p) {
				pi++
			}
			if si >= len(s) || s[si] != p[pi] {
				return false
			}
			pi++
			si++
		default:
			if si >= len(s) || s[si] != c {
				return false
			}
			pi++
			si++
		}
	}
	return si == len(s)
}

// bracketMatch reads the bracket expression at p[pi] == '['; it returns whether ch is in it, the index after it, and
// whether it was a bracket expression at all.
func bracketMatch(p string, pi int, ch byte) (bool, int, bool) {
	i := pi + 1
	neg := false
	if i < len(p) && (p[i] == '!' || p[i] == '^') {
		neg = true
		i++
	}
	matched := false
	first := true
	for i < len(p) {
		c := p[i]
		if c == ']' && !first {
			if neg {
				return !matched, i + 1, true
			}
			return matched, i + 1, true
		}
		first = false
		if c == '[' && i+1 < len(p) && p[i+1] == ':' {
			e := strings.Index(p[i+2:], ":]")
			if e >= 0 {
				name := p[i+2 : i+2+e]
				if classHas(name, ch) {
					matched = true
				}
				i = i + 2 + e + 2
				continue
			}
		}
		if c == '\\' && i+1 < len(p) {
			i++
			c = p[i]
		}
		lo := c
		if i+2 < len(p) && p[i+1] == '-' && p[i+2] != ']' {
			hi := p[i+2]
			k := i + 3
			if hi == '\\' && i+3 < len(p) {
				hi = p[i+3]
				k = i + 4
			}
			if ch >= lo && ch <= hi {
				matched = true
			}
			i = k
			continue
		}
		if ch == lo {
			matched = true
		}
		i++
	}
	return false, pi, false
}

func classHas(name string, c byte) bool {
	switch name {
	case "alpha":
		return isAlpha(c)
	case "digit":
		return isDigit(c)
	case "alnum":
		return isAlnum(c)
	case "upper":
		return c >= 'A' && c <= 'Z'
	case "lower":
		return c >= 'a' && c <= 'z'
	case "space":
		return isAwkSpace(c)
	case "blank":
		return c == ' ' || c == '\t'
	case "punct":
		return c > 32 && c < 127 && !isAlnum(c)
	case "print":
		return c >= 32 && c < 127
	case "graph":
		return c > 32 && c < 127
	case "cntrl":
		return c < 32 || c == 127
	case "xdigit":
		return isHexDigit(c)
	}
	return false
}

func hasGlobChars(w string) bool { return strings.ContainsAny(w, "*?[") }

// globWord is pathname expansion of one field: the sorted matches, or the field itself when nothing matches.
func (g *guard) globWord(w string) []string {
	if !hasGlobChars(w) {
		return []string{w}
	}
	abs := strings.HasPrefix(w, "/")
	comps := strings.Split(w, "/")
	var cands []string
	if abs {
		cands = []string{"/"}
		comps = comps[1:]
	} else {
		cands = []string{""}
	}
	for ci, comp := range comps {
		last := ci == len(comps)-1
		var next []string
		for _, base := range cands {
			if comp == "" {
				if last {
					// a trailing slash: the match must be a directory
					dir := base
					if isDir(g.resolve(dir)) {
						next = append(next, base)
					}
				}
				continue
			}
			if !hasGlobChars(comp) {
				var p string
				if base == "" {
					p = unescapeGlob(comp)
				} else if base == "/" {
					p = "/" + unescapeGlob(comp)
				} else {
					p = base + "/" + unescapeGlob(comp)
				}
				next = append(next, p)
				continue
			}
			dir := base
			if dir == "" {
				dir = "."
			}
			ents, err := os.ReadDir(g.resolve(dir))
			if err != nil {
				continue
			}
			var names []string
			for _, e := range ents {
				names = append(names, e.Name())
			}
			names = append(names, ".", "..")
			for _, nm := range names {
				if strings.HasPrefix(nm, ".") && !strings.HasPrefix(comp, ".") {
					continue
				}
				if !fnmatch(comp, nm, true) {
					continue
				}
				var p string
				if base == "" {
					p = nm
				} else if base == "/" {
					p = "/" + nm
				} else {
					p = base + "/" + nm
				}
				if !last && !isDir(g.resolve(p)) {
					continue
				}
				next = append(next, p)
			}
		}
		cands = next
		if len(cands) == 0 {
			break
		}
	}
	var out []string
	for _, c := range cands {
		if strings.HasSuffix(w, "/") && !strings.HasSuffix(c, "/") {
			c += "/"
		}
		if exists(g.resolve(c)) || isLink(g.resolve(c)) {
			out = append(out, c)
		}
	}
	if len(out) == 0 {
		return []string{w}
	}
	sort.Strings(out)
	return out
}

func unescapeGlob(s string) string {
	if !strings.Contains(s, "\\") {
		return s
	}
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		if s[i] == '\\' && i+1 < len(s) {
			i++
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

func (g *guard) resolve(p string) string {
	if strings.HasPrefix(p, "/") {
		return p
	}
	return g.pwd + "/" + p
}

// splitGlob: an unquoted $(…) or $var in a `for` list: IFS-split (space, tab, newline), then pathname-expanded.
func (g *guard) splitGlob(s string) []string {
	var out []string
	for _, f := range strings.FieldsFunc(s, func(r rune) bool { return r == ' ' || r == '\t' || r == '\n' }) {
		out = append(out, g.globWord(f)...)
	}
	return out
}
