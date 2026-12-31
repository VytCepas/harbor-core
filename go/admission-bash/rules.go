package main

// rules.go: bin/admission-bash.sh lines 77-418, in order. Every pattern is the runtime value of the shell string
// (double-quoted escapes resolved, variables spliced), so it can be read against the guard line by line.

import (
	"regexp"
	"strings"
)

func (g *guard) hit(p string) bool    { return g.targets != "" && grepQ(p, true, g.targets+"\n") }
func (g *guard) ptsHit(p string) bool { return g.pts != "" && grepQ(p, true, g.pts+"\n") }
func (g *guard) rawhit(p string) bool { return grepQ(p, true, g.cmd) }

// harbor#1833 I1 (D-106): _ks_live. The pattern with up to four literal gh/git message bodies per line replaced by `%`;
// a newline, a backslash or a heredoc keeps the full view, because quote parity is anchored at the line start.
const ksQ1, ksQ2 = `'[^']*'`, `"[^"$` + "`" + `]*"`

var ksBody = `^((([^'"]|` + ksQ1 + `|` + ksQ2 + `)*[;&|(])?[[:space:]]*([^[:space:];&|'"]*/)?(gh|git)[[:space:]]([^;&|'"]|` +
	ksQ1 + `|` + ksQ2 + `)*[[:space:]](-m|--message|-b|--body|-t|--title|--subject|--notes)([[:space:]]+|=))(` + ksQ1 + `|` + ksQ2 + `)`

func (g *guard) ksLive(p string) bool {
	if strings.ContainsAny(g.cmd, "\n\\") || strings.Contains(g.cmd, "<<") {
		return true
	}
	e := sedE(ksBody, `\1%`, false)
	return grepQ(p, true, cs(sedRun(g.cmd+"\n", []sedExpr{e, e, e, e})))
}
func (g *guard) hitCS(p string) bool  { return grepQ(p, false, g.cmd) }

const bt = "`"

const (
	pipePre  = `\|&?[[:space:]]*(\{[[:space:]]+|\(+[[:space:]]*|![[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(((/[a-zA-Z0-9_/.-]*/)?(sudo|env|command|builtin|exec|nohup|stdbuf|nice|ionice|setsid|xargs|timeout|time|doas|caffeinate|unshare|busybox))[[:space:]]+((-[^[:space:]]+|[0-9]+[smhd]?|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|--)[[:space:]]+([^-][^[:space:]]*[[:space:]]+)?)*)*(((/[a-zA-Z0-9_/.-]*/)?(flock|chroot))[[:space:]]+(-[^[:space:]]+[[:space:]]+)*[^-[:space:]][^[:space:]]*[[:space:]]+)?(/[a-zA-Z0-9_/.-]*/)?`
	ptsSH    = pipePre + `(sh|bash|zsh|dash|ksh|fish|ash|csh|tcsh|\$SHELL|\$\{SHELL\})([[:space:];&|)<>]|$)`
	ptsSRC   = pipePre + `(source|\.)[[:space:]]+(--[[:space:]]+)?(/+dev/+(stdin|fd/+[0-9]+)|/+proc/+(self|[0-9]+)/+fd/+[0-9]+)([[:space:];&|)<>]|$)`
	ptsINT   = pipePre + `(python[0-9.]*|pypy[0-9.]*|perl|ruby|node|nodejs|php|lua|luajit|osascript)([[:space:];&|)<>]|$)`
	ptsINTIn = pipePre + `(python[0-9.]*|pypy[0-9.]*|perl|ruby|node|nodejs|php|lua|luajit|osascript)([[:space:]]+(-[abdghijklnoqstuvwxyz]*|[0-9]*[<>]+&?[^[:space:];&|]*))*([[:space:]]*([;&|)]|$)|[[:space:]]+(-|/+dev/+stdin)([[:space:];&|)<>]|$))`
	// operator decision 2026-12-07: both sink rules need a network source earlier in the same pipeline
	ptsNet = `((^|[^[:alnum:]_.-])(curl|wget|wget2|aria2c|ftp|tftp|sftp|scp|ssh|nc|ncat|netcat|socat|telnet|http|https|xh|lynx|w3m|elinks|gh|aws|gsutil|gcloud|az|s3cmd|rclone|rsync)([^[:alnum:]_.-]([^;&]|[<>]&)*)?|([A-Za-z][A-Za-z0-9+.-]*://|/dev/+(tcp|udp)/)([^;&]|[<>]&)*)`

	rcfile = `(\.zshrc|\.zshenv|\.zprofile|\.zlogin|\.bashrc|\.bash_profile|\.bash_login|\.profile|/etc/profile|/etc/profile\.d|/etc/paths|/etc/zsh(env|rc|profile|login)?|\.config/fish/(config\.fish|conf\.d)|\.cshrc|\.kshrc)([^.a-zA-Z0-9_-]|$)`
	// harbor#1278 (I2): ssh's login grant and client config are their own rules, so a member's shell rc files can take a person's Yes
	sshfile = `\.ssh/(authorized_keys2?|config|rc|environment)([^.a-zA-Z0-9_-]|$)`

	arP   = `([^[:space:];&|]*/)?`
	arArg = `([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+|-[^[:space:]]*[[:space:]]+([^-[:space:];&|][^[:space:];&|]*[[:space:]]+)?)`
	arCmd = `(^|[;&|(!]|&&|\|\|)[[:space:]]*` + arArg + `*(` + arP + `(sudo|exec|command|nohup|env|time|xargs)[[:space:]]+` + arArg + `*)*`

	ghAliasSet = `(^|[^[:alnum:]_])gh([[:space:]]+-[^[:space:]]+)*[[:space:]]+alias[[:space:]]+set([[:space:]]|$)`

	fdisp = `[Ff][Ii][Nn][Dd][Ii][Nn][Gg](:|%3[Aa])([Aa][Cc][Cc][Ee][Pp][Tt][Ee][Dd]|[Ss][Uu][Pp][Ee][Rr][Ss][Ee][Dd][Ee][Dd]|[Ff][Ii][Xx][Ee][Dd])`
	ftok  = `^[^[:space:]]*` + fdisp + `([^[:alnum:]_-]|$)|(^|,)[[:space:]]*` + fdisp + `[[:space:]]*(,|$)`
	ghc   = `^([a-zA-Z0-9_./-]*/)?gh$`
	flMsg = "a finding's disposition label is a person's act at their own terminal (sh bin/lint-findings.sh accept|supersede), never an agent's"

	cmdpos = `(^|[;&|(` + bt + `])[[:space:]]*(sudo[[:space:]]+|env[[:space:]]+[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*`
	atFlat = `(now|midnight|noon|teatime|tomorrow|next|\+[0-9]|-f|-t|-m|-q|[0-9]{3,4}([[:space:]]|$)|[0-9]{1,2}:[0-9]{2}([[:space:]]|[ap]m|$))`
	atSpec = `^(now|midnight|noon|teatime|tomorrow|next|\+|-f|--file|-t|-m|-q|[0-9]{3,4}|[0-9]{1,2}:[0-9]{2}([ap]m)?|[0-9]{1,2}(am|pm))$`
	sched  = `(LaunchAgents|LaunchDaemons|systemd/user|/etc/cron|/etc/systemd|/var/spool/cron|/var/at/tabs|\.config/autostart|/etc/xdg/autostart)`

	devN = `(sd|hd|vd|xvd|nvme|disk|rdisk|mmcblk|loop|dm-|mapper/|md[0-9])`
	devB = `(sd|hd|vd|xvd|nvme|disk|rdisk|mmcblk|loop|dm-|md[0-9])[a-z0-9]*`

	fbW  = `[^[:space:]|&;(){}<>]+`
	fbP  = `\([[:space:]]*\)`
	fbRE = `(function[[:space:]]+` + fbW + `[[:space:]]*(` + fbP + `)?[[:space:];]*|` + fbW + `[[:space:]]*(` + fbP + `[[:space:];]*)?)[{(][[:space:];]*` + fbW + `[[:space:]]*[|&][[:space:];&]*` + fbW

	tildeUser = `~[A-Za-z_][A-Za-z0-9_.-]*`
	rmf       = `rm[[:space:]]+(-[a-zA-Z-]+[[:space:]]+)*(-[a-zA-Z-]*[rR][a-zA-Z-]*|--recursive)([[:space:]]+(-[a-zA-Z-]+|--[a-z-]+))*[[:space:]]+(--[[:space:]]+)?`
	rmRecur   = `^(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)$`
	rmRoot    = `^/+((\.|\.\.)/*)*\*?$`
	rmSys     = `^/(etc|usr|bin|sbin|boot|lib|opt|var|System|Library|Applications|Users|home|dev)(/[^/]+)?/?\*?$|^/root/?\*?$|^/private(/(etc|var|tmp)(/[^/]+)?)?/?\*?$|^/System/Volumes(/(Data|Preboot|VM|Update|Recovery)(/[^/]+)?)?/?\*?$`
	rmCmd     = `^([a-zA-Z0-9_./-]*/)?s?rm$`
)

func (g *guard) rules() {
	g.rulesCatastrophic()
	g.rulesGlobs()
	g.rulesFindGate()
	g.rulesSurfaces()
	g.rulesArchive()
	g.rulesTail()
}

func (g *guard) rulesCatastrophic() {
	var psh, pint bool
	ptsSite := func() {
		psh = g.ptsHit(ptsNet+ptsSH) && !g.segShellsAllNamedScripts() && !g.segAllInert("") && !g.segSinkTextClear(ptsSH, g.pts)
		pint = g.ptsHit(ptsNet+ptsSRC) || (g.ptsHit(ptsNet+ptsINTIn) && !g.segInterpsAllProgrammed() && !g.segAllInert("") && !g.segSinkTextClear(ptsINT, g.pts))
	}
	ptsSite()
	if psh || pint {
		g.withoutTextBodies(ptsSite)
	}
	if psh {
		g.block("pipe-to-shell (a pipeline's output executed as a shell script)", "pipe-to-shell.flat")
	}
	if pint {
		g.block("pipe-to-shell (a pipeline's output executed as a program by a builtin or an interpreter reading stdin)", "pipe-to-shell.flat")
	}
	if g.hit(`(curl|wget)[^;&|]*(-o|-O|--output|>)[^;&|]*[;&|]+[[:space:]]*(sh|bash|zsh|dash|source|\.)([[:space:];&|)<>])`) {
		g.block("fetch-then-execute (downloaded payload run by a shell)", "fetch-then-exec.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(sh|bash|zsh|dash|source|\.)[[:space:]]+(<[[:space:]]*)?<[(<][[:space:]]*"?\$?[({]?[[:space:]]*(curl|wget|fetch)`) {
		g.block("shell executing a fetched payload from a process substitution or stdin", "fetch-exec-procsub.flat")
	}
	if ksRe := `(^|[^[:alnum:]_])(export[[:space:]]+)?(HARBOR_ADMISSION_DISABLE|HARBOR_ADMISSION_SHADOW)[[:space:]]*=`; g.rawhit(ksRe) && g.ksLive(ksRe) {
		g.block("assigning a floor switch (HARBOR_ADMISSION_DISABLE or HARBOR_ADMISSION_SHADOW) — both are set by the operator on the command line, never by a session", "killswitch-assign.flat")
	}
	if g.rawhit(`(>[|!&]?|>>!?|tee|sed|perl|python[0-9.]*|cat|launchctl[[:space:]]+setenv)[^;&|]*(HARBOR_ADMISSION_DISABLE|HARBOR_ADMISSION_SHADOW)|(HARBOR_ADMISSION_DISABLE|HARBOR_ADMISSION_SHADOW)[^;&|]*(>[|!&]?|>>!?)[^;&|]*settings[^;&|]*\.json`) {
		g.block("persisting a floor switch into a file would disable or shadow the floor for every later session", "killswitch-persist.flat")
	}
	if g.hit(`(>[|!&]?|>>!?)[[:space:]]*[^[:space:];&|]*` + rcfile) {
		g.block("shell startup files are executed by every later session — writing one is a code-execution sink, not a file edit", "startup-file-write.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(cp|mv|install|rsync|ditto)([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^-][^[:space:];&|]*[[:space:]][^;&|]*` + rcfile) {
		g.block("a shell startup file is being overwritten (deferred code execution)", "startup-file-overwrite.flat")
	}
	// A `-` before the verb is a flag cluster (`ls -ln`), not tee or ln (harbor#1278, K1).
	if g.hit(`(^|[^[:alnum:]_-])(tee|ln)([[:space:]]+-[^[:space:]]+)*[[:space:]][^;&|]*` + rcfile) {
		g.block("a shell startup file is being rewritten (deferred code execution)", "startup-file-rewrite.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])dd[^;&|]*of=[^[:space:];&|]*` + rcfile) {
		g.block("dd writing a shell startup file (deferred code execution)", "startup-file-dd.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(sed|perl|python[0-9.]*)[^;&|]*([[:space:]]-[a-z]*i|--in-place)[^;&|]*` + rcfile) {
		g.block("in-place edit of a shell startup file (deferred code execution)", "startup-file-inplace.flat")
	}
	if g.hit(`(>[|!&]?|>>!?)[[:space:]]*[^[:space:];&|]*` + sshfile) {
		g.block("an ssh login-grant or client-config file is read by every later ssh session — writing one grants a login or runs a command", "ssh-file-write.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(cp|mv|install|rsync|ditto)([[:space:]]+-[^[:space:]]+)*[[:space:]]+[^-][^[:space:];&|]*[[:space:]][^;&|]*` + sshfile) {
		g.block("an ssh login-grant or client-config file is being overwritten", "ssh-file-overwrite.flat")
	}
	if g.hit(`(^|[^[:alnum:]_-])(tee|ln)([[:space:]]+-[^[:space:]]+)*[[:space:]][^;&|]*` + sshfile) {
		g.block("an ssh login-grant or client-config file is being rewritten", "ssh-file-rewrite.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])dd[^;&|]*of=[^[:space:];&|]*` + sshfile) {
		g.block("dd writing an ssh login-grant or client-config file", "ssh-file-dd.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(sed|perl|python[0-9.]*)[^;&|]*([[:space:]]-[a-z]*i|--in-place)[^;&|]*` + sshfile) {
		g.block("in-place edit of an ssh login-grant or client-config file", "ssh-file-inplace.flat")
	}
	if g.hit(arCmd + arP + `ccr([[:space:]]|$)`) {
		g.block("running claude-code-router (ccr): its first run rewrites Claude Code's API route, and the last time every session on this box was locked out", "api-route-ccr.flat")
	}
	if g.hit(arCmd + arP + `((npm|pnpm|yarn|bun)[[:space:]]+([^;&|]*[[:space:]])?(install|i|add|exec|x|dlx)|npx|bunx|pnpx)[[:space:]]+([^;&|]*[[:space:]])?[^[:space:];&|]*claude-code-router`) {
		g.block("installing or running claude-code-router: its first run rewrites Claude Code's API route for every session on this box", "api-route-router.flat")
	}
	if g.hit(arCmd + arP + `(node|bun|deno)[[:space:]]+([^;&|]*[[:space:]])?[^[:space:];&|]*claude-code-router/`) {
		g.block("running claude-code-router by path: its first run rewrites Claude Code's API route for every session on this box", "api-route-router.flat")
	}
	if g.hit(arCmd + `((` + arP + `(sh|bash|zsh|dash|ksh)|source|\.)[[:space:]]+(-[^[:space:]]*[[:space:]]+)*)?` + arP + `setup[-_]models\.sh([[:space:]]|$)`) {
		g.block("setup_models.sh (setup-models.sh under the naming standard) installs claude-code-router and ignores --help; running it locked every session on this box out of the API", "api-route-setup-models.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])claude[[:space:]]+config[[:space:]]+(set|add)[^;&|]*(apiKeyHelper|env|_BASE_URL|PROXY)`) {
		g.block("claude config set of an API route, key helper or proxy: where Claude Code sends requests is the operator's to change", "api-route-config.flat")
	}
	if g.hit(ghAliasSet + `[^;&|]*(--shell|[[:space:]]-s([[:space:]]|$))`) {
		g.block("gh alias set --shell stores a shell command that a later 'gh <alias>' executes (deferred code execution)", "gh-alias-shell.flat")
	}
	if g.hit(ghAliasSet + `[^;&|]*[[:space:]]('|")?!`) {
		g.block("a gh alias expansion starting with '!' is evaluated by sh exactly as --shell is, so a later 'gh <alias>' executes it (deferred code execution)", "gh-alias-bang.flat")
	}
	if g.hit(ghAliasSet + `[^;&|]*[[:space:]]-([[:space:]]|$)`) {
		g.block("gh alias set - reads the expansion from stdin, so the shell string it stores never reaches this scanner (unreviewable deferred execution)", "gh-alias-stdin.flat")
	}
	if g.segHas(ghc, `^issue$`, `^(edit|create)$`, ftok) {
		g.block(flMsg, "finding-label-issue.argv")
	}
	if g.segHas(ghc, `^alias$`, `^set$`, `(issue[[:space:]]+(edit|create)|(^|[[:space:]])api([[:space:]]|$)|label[[:space:]]+edit)[^;]*`+fdisp) {
		g.block(flMsg, "finding-label-alias.argv")
	}
	if g.segHas(ghc, `^label$`, `^edit$`, ftok) {
		g.block(flMsg, "finding-label-rename.argv")
	}
	if g.flAPIWrite() {
		g.block(flMsg, "finding-label-api.argv")
	}
	if fnmatch("*[Ee][Vv][Ee][Nn][Tt]*", g.segs, false) {
		if g.edOperatorVerb() {
			g.block("the event dispatcher's follower and its rules are the operator's: start it under launchd, or run harbor event on, from your own terminal (harbor#1044)", "event-dispatch-operator.argv")
		}
	}
	// schedulers
	if g.hit(cmdpos + `([a-zA-Z0-9_./-]*/)?crontab([[:space:]]+-[^[:space:]lv]|[[:space:]]+[^[:space:]-])`) {
		g.block("crontab installs code that runs later, outside any guard", "crontab-install.flat")
	}
	var atf, ata bool
	atSite := func() {
		atf = g.hit(cmdpos + `([a-zA-Z0-9_./-]*/)?(at|batch)[[:space:]]+` + atFlat)
		ata = g.schedFires(`^([a-zA-Z0-9_./-]*/)?(at|batch)$`, atSpec, true)
	}
	atSite()
	if atf || ata {
		g.withoutTextBodies(atSite)
	}
	if atf {
		g.block("at/batch schedules code that runs later, outside any guard", "at-batch-schedule.flat")
	}
	if ata {
		g.block("at/batch schedules code that runs later, outside any guard", "at-batch-schedule.argv")
	}
	if g.schedFires(`^([a-zA-Z0-9_./-]*/)?crontab$`, `^(-l|-v|--list)$`, false) {
		g.block("crontab installs code that runs later, outside any guard", "crontab-install.argv")
	}
	if g.hit(`(>[|!&]?|>>!?)[[:space:]]*[^[:space:];&|]*` + sched) {
		g.block("writing a launchd/systemd/cron unit schedules code outside any guard", "unit-file-write.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(cp|mv|install|ln|tee|rsync|ditto)([[:space:]]+-[^[:space:]]+)*[[:space:]][^;&|]*` + sched + `|(^|[^[:alnum:]_])dd[^;&|]*of=[^[:space:];&|]*` + sched + `|(^|[^[:alnum:]_])(sed|perl)[^;&|]*([[:space:]]-[a-z]*i|--in-place)[^;&|]*` + sched) {
		g.block("installing a launchd/systemd/cron unit schedules code outside any guard", "unit-file-install.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])launchctl[[:space:]]+(setenv|load|bootstrap)`) {
		g.block("launchctl setenv/load changes the environment or units of later processes", "launchctl-mutate.flat")
	}
	if g.schedFires(`^([a-zA-Z0-9_./-]*/)?systemctl$`, `^(enable|reenable|link|preset|edit|add-wants|add-requires|set-environment|import-environment)$`, true) {
		g.block("systemctl enable/link/set-environment changes the units or environment of later processes", "systemctl-mutate.argv")
	}
	if g.schedFires(`^([a-zA-Z0-9_./-]*/)?systemd-run$`, `^--on-(active|boot|startup|unit-active|unit-inactive|calendar|clock-change|timezone-change)(=|$)`, true) {
		g.block("systemd-run --on-* schedules code that runs later, outside any guard", "systemd-run-timer.argv")
	}
	if g.hit(`(^|[^[:alnum:]_])(eval|source)[[:space:]][^;&|]*\$\([^)]*(curl|wget|fetch|base64|xxd|openssl)`) {
		g.block("eval/source of a fetched command substitution", "eval-fetched-subst.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(sh|bash|zsh|dash|ksh)[[:space:]][^;&|]*-[a-z]*c[[:space:]][^;&|]*\$\([^)]*(curl|wget|fetch)`) {
		g.block("shell -c executing a fetched payload", "shell-c-fetched.flat")
	}
	if g.hit(cmdpos + `["']?(\$\(|` + bt + `)[^)` + bt + `]*(base64|basenc|xxd|openssl[[:space:]]+(enc|base64))[^)` + bt + `]*[[:space:]]-([a-zA-Z]*[dDr]|-decode|-reverse)`) {
		g.block("a command word decoded from a substitution (base64/xxd) runs text no rule can read", "decoded-command-word.flat")
	}
	if g.hit(`[*?]\((#q)?[A-Za-z^.,@/%=-]*e[:'"+]|[*?]\(([^)]*[^[:alnum:]])?\+[A-Za-z_]`) {
		g.block("a zsh glob qualifier that runs code while the word expands", "zsh-glob-qualifier-exec.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])rm[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z-]*[rR][a-zA-Z-]*|--recursive)[[:space:]]+[^;&|]*[*?]\([^)]*:[hs]`) {
		g.block("rm -r on a glob whose zsh modifier rewrites the operand (:h climbs to the root)", "rm-rf-root.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])nc([[:space:]]+-[a-z]*[le])`) {
		g.block("netcat listener/exec backdoor", "netcat-backdoor.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])dd[[:space:]].*of=/dev/`) {
		g.block("dd writing to a device node", "dd-to-device.flat")
	}
	if g.hit(`>\|?[[:space:]]*/dev/(sd|hd|nvme|disk|rdisk|vd|xvd|mmcblk|loop|dm-|mapper/|md[0-9])`) {
		g.block("shell redirect overwriting a raw device", "redirect-to-device.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])tee([[:space:]]+-[a-z]+)*[[:space:]]+/(dev/(sd|hd|nvme|disk|rdisk)|etc/(passwd|shadow|sudoers|hosts))`) {
		g.block("tee writing to a raw device or a critical system file", "tee-to-device.flat")
	}
	if g.hit(`>\|?[[:space:]]*/etc/(passwd|shadow|sudoers|hosts|ssh/)`) {
		g.block("shell redirect overwriting a critical system file", "redirect-system-file.flat")
	}
	if g.sysfileGlobHit() {
		g.block("shell redirect onto a glob that names a critical system file", "redirect-system-file.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(mkfs(\.|[[:space:]])|newfs(_[a-z0-9]+)?[[:space:]])`) {
		g.block("mkfs (filesystem creation on a device)", "mkfs-device.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(blkdiscard|shred|mke2fs|mkswap)[[:space:]][^;&|]*/dev/` + devN) {
		g.block("raw-device discard/overwrite/format verb aimed at a disk node", "device-wipe-verb.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])cp[[:space:]]+[^;&|]*[[:space:]]/+dev/` + devN + `[^[:space:];&|]*[[:space:]]*($|[;&|)])`) {
		g.block("cp writing onto a raw disk node", "device-wipe-verb.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])cp[[:space:]]+(-[^;&|]*[[:space:]])?((-t|--target-directory)[=[:space:]]*/+dev/?[[:space:]]+([^;&|]*[[:space:]])?` + devB + `([[:space:]]|$)|` + devB + `[[:space:]]+([^;&|]*[[:space:]])?(-t|--target-directory)[=[:space:]]*/+dev/?([[:space:]]|$)|([^;&|]*[[:space:]])?` + devB + `[[:space:]]+/+dev/?[[:space:]]*($|[;&|)]))`) {
		g.block("cp copying a node-named file into /dev, which writes the disk node", "device-wipe-verb.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])wipefs[[:space:]][^;&|]*(-[a-z]*a|--all|-o|--offset)[^;&|]*/dev/` + devN) {
		g.block("wipefs erasing a raw device's filesystem signatures", "device-wipefs.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])badblocks[[:space:]][^;&|]*(-[a-z]*w|--write)[^;&|]*/dev/` + devN) {
		g.block("badblocks destructive write-mode scan of a raw device", "device-badblocks.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])sgdisk[[:space:]][^;&|]*(-Z|--zap|-o([[:space:]]|$)|--clear|-d|--delete|-n|--new|-g|-G)[^;&|]*/dev/` + devN) {
		g.block("sgdisk zapping or rewriting a device partition table", "device-sgdisk.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])parted[[:space:]][^;&|]*/dev/` + devN + `[^;&|]*[[:space:]](mklabel|mktable|mkpart|rm|resizepart|rescue|move)([[:space:]]|$)`) {
		g.block("parted writing a new partition table/partition to a device", "device-parted.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(dcfldd|dd_rescue|ddrescue)[[:space:]][^;&|]*of=/+dev/` + devN) {
		g.block("dd-variant writing to a device node", "dd-variant-to-device.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])(dd|dcfldd|dd_rescue|ddrescue)[[:space:]][^;&|]*of=/+etc/(passwd|shadow|sudoers|gshadow|master\.passwd|hosts)`) {
		g.block("dd-family output operand overwriting a critical system file", "dd-to-system-file.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])chmod([[:space:]]+(-[a-zA-Z-]+|--))*[[:space:]]+(-[a-zA-Z]*R[a-zA-Z]*([[:space:]]+--)?[[:space:]]+0?777|0?777([[:space:]]+-[a-zA-Z-]+)*[[:space:]]+-[a-zA-Z]*R)`) {
		g.block("recursive chmod 777 (permission bomb)", "chmod-777-recursive.flat")
	}
	if g.hit(`:[[:space:]]*\([[:space:]]*\)[[:space:]]*\{[[:space:]]*:[[:space:]]*\|[[:space:]]*:`) {
		g.block("fork bomb", "fork-bomb.flat")
	}
	if g.hit(fbRE) && g.forkBombBackref() {
		g.block("fork bomb", "fork-bomb.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])` + rmf + `(~|\$HOME|\$\{HOME\}|` + tildeUser + `)/?\*?([[:space:]]|[;&|"')}]|$)`) {
		g.block("rm -rf against $HOME itself", "rm-rf-home.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])` + rmf + `/\*?([[:space:]]|[*;&|"')}]|$)`) {
		g.block("rm -rf against the filesystem root", "rm-rf-root.flat")
	}
	if g.hit(`(^|[^[:alnum:]_])` + rmf + `/((etc|usr|bin|sbin|boot|lib|opt|var|System|Library|Applications|Users|home|dev)(/[^/[:space:]]+)?|root)/?\*?([[:space:]]|[;&|"')}]|$)`) {
		g.block("rm -rf against a system tree or an entire home directory", "rm-rf-systree.flat")
	}
	g.homeRE = surfaceRe(g.home)
	g.rmHome = `^(~|\$HOME|\$\{HOME\}|` + g.homeRE + `)(/+(\./+)*\.?)?\*?$`
	if g.segHas(rmCmd, rmRecur, g.rmHome) {
		g.block("rm -rf against $HOME itself", "rm-rf-home.argv")
	}
	if g.segHas(rmCmd, rmRecur, rmRoot) {
		g.block("rm -rf against the filesystem root", "rm-rf-root.argv")
	}
	if g.segHas(rmCmd, rmRecur, `^/+(@P?SUB@)+$`) {
		g.block("rm -rf against the filesystem root", "rm-rf-root.argv")
	}
	if g.rmSysOperand() {
		g.block("rm -rf against a system tree or an entire home directory", "rm-rf-systree.argv")
	}
}

// _fl_api_write
func (g *guard) flAPIWrite() bool {
	if g.segs == "" {
		return false
	}
	ft := awkRx(awkV(ftok))
	GH := map[int]bool{}
	var ghOrder []int
	N := map[int][]string{}
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkNum(awkSubstr(s, 1, p))
			c := awkSubstr2(s, p+2)
			if k := strings.LastIndexByte(c, '/'); k >= 0 {
				c = c[k+1:]
			}
			if lowerASCII(c) == "gh" {
				if !GH[id] {
					ghOrder = append(ghOrder, id)
				}
				GH[id] = true
			}
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkNum(awkSubstr(s, 1, p))
			N[id] = append(N[id], awkSubstr2(s, p+2))
		}
	}
	for _, id := range ghOrder {
		api, gql, fld, lab := false, false, false, false
		m := ""
		a := N[id]
		for i := 1; i <= len(a); i++ {
			t := a[i-1]
			if t == "api" {
				api = true
			} else if t == "graphql" {
				gql = true
			}
			if (t == "-X" || t == "--method") && i < len(a) {
				m = a[i]
			} else if strings.HasPrefix(t, "--method=") {
				m = t[9:]
			} else if len(t) >= 3 && strings.HasPrefix(t, "-X") {
				m = t[2:]
			}
			if reFlField1.MatchString(t) || reFlField2.MatchString(t) {
				fld = true
			}
			if ft.bad {
				return false
			}
			if ft.match(pctDecode(t)) {
				lab = true
			}
		}
		m = upperASCII(m)
		if api && !gql && lab && ((m != "" && m != "GET") || (m == "" && fld)) {
			return true
		}
	}
	return false
}

var (
	reFlField1 = regexp.MustCompile(`^(-[fF]|--field|--raw-field|--input)(=|$)`)
	reFlField2 = regexp.MustCompile(`^-[fF][^\t\n\v\f\r ]`)
)

// dec(s) of _fl_api_write: %XX decoded; BWK's sprintf("%c", 0) is the empty string.
func pctDecode(s string) string {
	if !strings.Contains(s, "%") {
		return s
	}
	const X = "0123456789abcdef"
	var b strings.Builder
	for i := 1; i <= len(s); i++ {
		c := s[i-1]
		h := lowerASCII(awkSubstr(s, i+1, 2))
		if c == '%' && len(h) == 2 && strings.IndexByte(X, h[0]) >= 0 && strings.IndexByte(X, h[1]) >= 0 {
			v := strings.IndexByte(X, h[0])*16 + strings.IndexByte(X, h[1])
			if v != 0 {
				b.WriteByte(byte(v))
			}
			i += 2
		} else {
			b.WriteByte(c)
		}
	}
	return b.String()
}

var (
	reEdDispatch = regexp.MustCompile(`(^|/)event-(dispatch|bus)\.sh$`)
	reEdHarbor   = regexp.MustCompile(`(^|/)harbor$`)
	reEdShell    = regexp.MustCompile(`(^|/)(sh|bash|dash|zsh|ksh)$`)
)

// _ed_operator_verb
func (g *guard) edOperatorVerb() bool {
	if g.segs == "" {
		return false
	}
	C := map[string]string{}
	var order []string
	A := map[string][]string{}
	for _, l := range g.segLines() {
		if strings.HasPrefix(l, "SEGC:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkSubstr(s, 1, p)
			if _, ok := C[id]; !ok {
				order = append(order, id)
			}
			C[id] = lowerASCII(awkSubstr2(s, p+2))
		} else if strings.HasPrefix(l, "SEGA:") {
			s := l[5:]
			p := strings.IndexByte(s, ':')
			id := awkSubstr(s, 1, p)
			A[id] = append(A[id], awkSubstr2(s, p+2))
		}
	}
	for _, id := range order {
		c := C[id]
		a := A[id]
		at := func(i int) string {
			if i >= 1 && i <= len(a) {
				return a[i-1]
			}
			return ""
		}
		k := -1
		if reEdDispatch.MatchString(c) {
			k = 0
		} else if reEdHarbor.MatchString(c) && lowerASCII(at(1)) == "event" {
			k = 1
		} else if reEdShell.MatchString(c) {
			for i := 1; i <= len(a); i++ {
				if reEdDispatch.MatchString(lowerASCII(at(i))) {
					k = i
					break
				}
			}
		}
		if k < 0 {
			continue
		}
		v := lowerASCII(at(k + 1))
		if v == "dispatch" || (v == "on" && at(k+2) != "--list") {
			return true
		}
	}
	return false
}

// rm_sys_operand
func (g *guard) rmSysOperand() bool {
	if !g.segHas(rmCmd, rmRecur, rmSys) {
		return false
	}
	if !strings.Contains(g.segs, ":/dev/null") {
		return true
	}
	segs := g.segs
	defer func() { g.segs = segs }()
	rest, _ := grepLines(`^SEGR:[0-9]+:[^:]*:/dev/null$`, false, true, segs+"\n")
	g.segs = cs(rest)
	return g.segHas(rmCmd, rmRecur, rmSys)
}

// _without_text_bodies: fn runs again on the command less the heredoc bodies hdDropTextBodies drops; every view is restored after
func (g *guard) withoutTextBodies(fn func()) {
	if strings.Contains(g.cmd, "$IFS") || strings.Contains(g.cmd, "${IFS") || !strings.Contains(g.cmd, "<<") {
		return
	}
	v := hdDropTextBodies(g.cmd)
	if v == g.cmd {
		return
	}
	t, p, sg, sc := g.targets, g.pts, g.segs, g.segCmd
	g.targets = cs(g.bashTargets(v))
	if tcn := g.canonLines(g.targets); tcn != "" {
		g.targets = g.targets + "\n" + tcn
	}
	g.pts = g.targets
	if q := hdDefuseQuotedBodies(v); q != v {
		g.pts = cs(g.bashTargets(q))
		if tcn := g.canonLines(g.pts); tcn != "" {
			g.pts = g.pts + "\n" + tcn
		}
	}
	g.segLoad(v)
	fn()
	g.targets, g.pts, g.segs, g.segCmd = t, p, sg, sc
}

// sched_fires <cmd-ERE> <arg-ERE> <any|unless>
func (g *guard) schedFires(cmdRE, argRE string, any bool) bool {
	if g.segs == "" {
		return false
	}
	for _, id := range g.segIDs(cmdRE, true) {
		args := g.segArgsText(id)
		if args == "" {
			return true
		}
		if any {
			if grepQ(argRE, false, args+"\n") {
				return true
			}
		} else {
			if grepVQ(argRE, false, args+"\n") {
				return true
			}
		}
	}
	return false
}

// _sysfile_glob_hit
func (g *guard) sysfileGlobHit() bool {
	if !strings.ContainsAny(g.targets, "*?[") {
		return false
	}
	o, _ := grepO(`(>\|?|tee([[:space:]]+-[a-z]+)*[[:space:]]+)[[:space:]]*/[^[:space:];&|<>()$`+bt+`]*[*?[][^[:space:];&|<>()$`+bt+`]*`, false, g.targets+"\n")
	o = sedRun(o, []sedExpr{sedE(`^(>\|?|tee([[:space:]]+-[a-z]+)*[[:space:]]+)[[:space:]]*`, "", false)})
	for _, sgp := range readLines(o) {
		for _, sgn := range []string{"passwd", "shadow", "sudoers", "hosts", "gshadow", "master.passwd", "ssh/sshd_config", "ssh/ssh_config"} {
			if fnmatch(sgp, "/etc/"+sgn, false) || fnmatch(sgp, "/private/etc/"+sgn, false) {
				return true
			}
		}
	}
	return false
}

// readLines: what `while IFS= read -r x` sees: complete lines only (an unterminated last line is lost).
func readLines(s string) []string {
	if s == "" {
		return nil
	}
	ls := strings.Split(s, "\n")
	return ls[:len(ls)-1]
}

var (
	reFB1 = regexp.MustCompile(`^([^\t\n\v\f\r |&;(){}<>]+)[\t\n\v\f\r ]*\([\t\n\v\f\r ]*\)[\t\n\v\f\r ;]*[{(][\t\n\v\f\r ;]*([^\t\n\v\f\r |&;(){}<>]+)[\t\n\v\f\r ]*[|&][\t\n\v\f\r ;&]*([^\t\n\v\f\r |&;(){}<>]+)$`)
	reFB2 = regexp.MustCompile(`^function[\t\n\v\f\r ]+([^\t\n\v\f\r |&;(){}<>]+)[\t\n\v\f\r ]*(\([\t\n\v\f\r ]*\))?[\t\n\v\f\r ;]*[{(][\t\n\v\f\r ;]*([^\t\n\v\f\r |&;(){}<>]+)[\t\n\v\f\r ]*[|&][\t\n\v\f\r ;&]*([^\t\n\v\f\r |&;(){}<>]+)$`)
)

// The fork-bomb back-reference pair (two BREs with \1, which RE2 cannot say): each `\1` site is a maximal run of
// the same class, bounded by characters outside it, so it is captured and compared instead.
func (g *guard) forkBombBackref() bool {
	o, ok := grepO(fbRE, false, g.targets+"\n")
	if !ok {
		return false
	}
	for _, l := range lines(o) {
		recordBackref(l)
		if m := reFB1.FindStringSubmatch(l); m != nil && m[1] == m[2] && m[2] == m[3] {
			return true
		}
		if m := reFB2.FindStringSubmatch(l); m != nil && m[1] == m[3] && m[3] == m[4] {
			return true
		}
	}
	return false
}
