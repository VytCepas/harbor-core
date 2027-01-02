package main

// route.go: the bash half of floor_route (bin/library-admission.sh), the "do instead" clause of a refusal, and the
// footnote floor_block prints after it. tests/admission/refusal/route.test.sh compares the two tables clause by clause.

import "strings"

const (
	routeSurface = "to READ it, use the file-read tool, cat or jq; to CHANGE a .github/workflows file, use the file-edit tool; to change anything in the config dir, edit its source in the Harbor checkout, and the operator installs it (harbor deploy --live shows the plan)"
	routeOutside = "work in a directory you created outside the config dir; to change a file in the config dir, edit its source in the Harbor checkout, and the operator installs it (harbor deploy --live shows the plan)"

	// floor_route_text: printed where the refused command holds a heredoc
	routeText = "If the heredoc only names this as text, put that text in its file with the file-write or file-edit tool.\n"

	footNobody = "Do not reword, wrap or reroute this for the same effect. Nobody can answer a prompt in this run: take the step named above if there is one, else report the rule id and stop.\n"
	footEdit   = "Do not reword or reroute this for the same effect. (if this refusal is wrong: the operator can make this one edit themselves, in their own editor or terminal, which is not a tool call, so no guard sees it; the rule id above is what to report)\n"
	footBang   = "Do not reword, wrap or reroute this for the same effect. (if this refusal is wrong: the operator can run this one command as \"! <command>\" at the prompt, which is not a tool call, so no guard sees it; the rule id above is what to report)\n"
)

// bashRoutes: patterns in the sh table's order, the first match wins; `*` stands for any text, as in a case pattern.
var bashRoutes = []struct{ rules, text string }{
	{"merge-raw|gate-noncanonical|gate-nohuman|approved-raw|deploy-raw|playwright-direct|argv-blind-filesystem", ""},
	{"pipe-to-shell|fetch-then-exec|fetch-exec-procsub|shell-c-fetched|eval-fetched-subst|decoded-command-word", "save it to a file, read the file, then run it by its path in a separate call if it is what you expect"},
	{"killswitch-*", "leave the switches alone; if a rule is wrong, report its id; to look for one in files, search for its name alone, without the value"},
	{"startup-file-*|ssh-file-*", "propose the line to the operator, who adds it"},
	{"api-route-*", "leave the API route as it is, and propose any change to the operator"},
	{"gh-alias-*", "run the gh command itself each time, so it can be read"},
	{"finding-label-*", "leave the label, and say in your report which disposition you propose and why"},
	{"event-dispatch-operator", "to wait for an event in this session, use harbor event wait"},
	{"crontab-install|at-batch-schedule|unit-file-*|systemd-run-timer|launchctl-mutate|systemctl-mutate", "a recurring job needs the explicit yes of the operator, so propose it in four lines (job, schedule, identity, where it runs) and stop; a one-off wait in this session is wait-for, a background run or harbor event wait"},
	{"zsh-glob-qualifier-exec", "list the files with find, then run the command on the names"},
	{"netcat-backdoor", "to test whether a port answers, use curl or nc -z HOST PORT"},
	{"dd-to-device|redirect-to-device|tee-to-device|mkfs-device|device-*|dd-variant-to-device", "write to an ordinary file instead; a disk or device operation belongs to the operator, so hand them the exact command"},
	{"redirect-system-file|dd-to-system-file", "write your version to a file you created, and hand the operator the exact change"},
	{"chmod-777-recursive|chmod-recursive-*", "set the mode or owner only on the exact paths you created, by name"},
	{"fork-bomb", "run a bounded number of jobs, for example with xargs -P 4"},
	{"rm-rf-*|find-xargs-spray|rsync-delete-dest", "list the exact paths you created and remove those by name"},
	{"destructive-at-cfg|destructive-at-cfg-path|find-destroy-at-cfg|rsync-delete-cfg|cd-bridge-*", "name only paths you created this session, outside the config dir; moving or deleting anything in it belongs to the operator"},
	{"cred-*", "leave the store in place; removing, moving or replacing it belongs to the operator"},
	{"python-c-exec|node-e-exec", "to read a file there, use the file-read tool, cat or jq; give code that touches no file there a call of its own; save anything fetched to a file and read it before you use it"},
	{"ruby-perl-e-exec|php-r-exec", "run the command itself in the shell, not through a one-liner; give a one-liner that runs none a call of its own"},
	{"docker-privileged", "mount only the project directory, and drop the privileged flag"},
	{"container-bind-surface", "mount only the project directory"},
	{"redirect-into-cfg|cd-cfg-then-redirect", "write a memory note or a session title with the file-write tool, not a shell redirect; anything else in the config dir changes through its source in the Harbor checkout, and the operator installs it (harbor deploy --live shows the plan)"},
	{"mutate-into-cfg|extract-*|extractor-writes-cfg|outdir-onto-surface|cd-cfg-then-*", routeOutside},
	{"redirect-floor-surface|inplace-floor-surface|git-write-at-surface|mutate-*-surface|perm-onto-surface|outflag-onto-surface", routeSurface},
	{"interpreter-at-surface", "where the interpreter has nothing to do with this path, give the two a call each; to read the file, use the file-read tool, cat or jq, or cp it to a temp folder and run a script on the copy in the next call; to change a .github/workflows file, use the file-edit tool; the config dir changes only through its source in the Harbor checkout"},
	{"dasel-at-surface|editor-at-surface|awk-write-at-surface|dd-at-surface|tar-archive-at-surface|jq-rewrites-surface|plutil-writes-cfg", routeSurface},
	{"force-push|force-push-protected", "rewriting a pushed branch belongs to the operator; to publish your work, rebase onto the remote branch and push normally (gate-push -u origin), and to replace a shared branch, ask"},
}

func bashRoute(rule string) string {
	for _, r := range bashRoutes {
		for _, p := range strings.Split(r.rules, "|") {
			a, b, star := strings.Cut(p, "*")
			if p == rule || star && len(rule) >= len(a)+len(b) && strings.HasPrefix(rule, a) && strings.HasSuffix(rule, b) {
				return r.text
			}
		}
	}
	return ""
}

func (g *guard) footnote() string {
	if g.noHuman() {
		return footNobody
	}
	if inSet(g.tool, "Write", "Edit", "MultiEdit", "NotebookEdit") {
		return footEdit
	}
	return footBang
}
