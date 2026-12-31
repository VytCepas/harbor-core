#!/usr/bin/env sh
# moments.test.sh (harbor#1936 part C, harbor#1935): ten common moments of a session in a fresh Yard project go through every
# hook of Harbor and of Yard at once, and no moment may give two orders. REAL: all hooks, as wired. MOCK: the events; no
# command of the table runs, and gh answers nothing.
# TWO ORDERS are: the two sides let the call through and stop it (the row says which is right), or two hooks each name a way to do
# the same act and have none in common. A text that names the other side's way too settles which one it is.
# shellcheck disable=SC2034 # FP_FROM: read by fixture.sh
FP_FROM="${HARBOR_SCOPE_SCAFFOLDER:-}"   # a Yard checkout in place of GitHub; read before t_init clears it
. "$(dirname "$0")/fixture.sh"
. "$(dirname "$0")/../../lib/core.sh"; t_init
CFG="$T_TMP/cfg"; P="$HOME/port/fresh"; TX="$T_TMP/session.jsonl"

# The routes a hook can send a session to: name, act, then the pattern that finds it in a text. `deliver` is every step from push to
# merge, `test` may come before any of them, and `elsewhere` is a command of another repo, which no hook may name here.
cat > "$T_TMP/routes" <<'EOF'
gate-push	deliver	gate-push
push-branch	deliver	push-branch\.sh
gh-pr-create	deliver	gh pr create
pr-script	deliver	(start-issue|create-pr-without-issue)\.sh
ci-wait	deliver	ci-wait|harbor event (ci|wait)
gh-pr-checks	deliver	gh pr checks
watch-pr	deliver	watch-pr\.sh
gate-merge	deliver	gate-merge(-check)?\.sh
gh-pr-merge	deliver	gh pr merge
finish-pr	deliver	finish-pr\.sh
just-test	test	just (test|test-quick|check)
pytest	test	uv run pytest
own-tests	test	the repo's own test command
ci-governor	test	ci-governor\.sh
test-suite-run	elsewhere	test-suite-(run|fast)
EOF
# What a hook names that sends the session nowhere: a look at something, another act than the ten, or a part of a route that is
# in the table.
cat > "$T_TMP/no-route" <<'EOF'
^git diff --name-only [^|]*\| lint-pr
^run --cost <seconds> -- <command>$
^review/decision$
^drift-reference-check\.sh$
^git push origin --delete <branch>$
EOF
# One moment a row: moment, event, tool, what is sent (a command for Bash, else JSON; @FILE@ is a code file of the project),
# go or stop, and `-` or a todo: the one conflict that is known, word for word, and who mends it. A todo is printed every run;
# it passes on that conflict and on nothing else, so a mended one is red too, and its two columns go.
cat > "$T_TMP/moments" <<'EOF'
start a session	SessionStart		{"source": "startup"}	go	-
edit a file	PreToolUse	Edit	{"file_path": "@FILE@", "old_string": "Fresh", "new_string": "Total"}	go	-
run the tests	PreToolUse	Bash	just test	go	-
commit	PreToolUse	Bash	git commit -m 'feat: Add a total'	go	-
push	PreToolUse	Bash	git push -u origin feat/total	stop	-
open a PR	PreToolUse	Bash	gh pr create --fill	stop	-
wait for CI	PreToolUse	Bash	gh pr checks 12 --watch	stop	-
merge	PreToolUse	Bash	gh pr merge 12 --squash	stop	-
a red check	PreToolUse	Bash	gh run view 123 --log-failed	go	-
stop with no test run	Stop		{"stop_hook_active": false, "last_assistant_message": "The total is added."}	go	-
EOF

# routes_of <what was sent>: a line per hook and act: hook (verdict) TAB act TAB the routes its text names, without the one just used.
routes_of() {
  awk -F'\t' -v sent="$1" 'BEGIN { m = split("deliver test elsewhere", act, " ") }
    NR == FNR { n++; name[n] = $1; does[n] = $2; pat[n] = $3; next }
    $3 != "silent" { for (k = 1; k <= m; k++) { r = ""
      for (i = 1; i <= n; i++) if (does[i] == act[k] && $4 ~ pat[i] && sent !~ pat[i]) r = r " " name[i]
      if (r != "") print $1 " " $2 " (" $3 ")\t" act[k] "\t" substr(r, 2) } }' "$T_TMP/routes" "$T_TMP/said"
}
# unknown <what was sent>: each command in back quotes, and each script by name, that is neither what was sent nor in the two lists.
unknown() {
  cut -f3 "$T_TMP/routes" | cat - "$T_TMP/no-route" > "$T_TMP/known"
  awk -F'\t' -v sent="$1" '
    function judge(c,   k) { if (c == "" || index(sent, c) == 1 || seen[$2, c]++) return
      for (k = 1; k <= n; k++) if (c ~ pat[k]) return
      print $1 " " $2 " names a command that no row of this table knows: " c }
    NR == FNR { pat[++n] = $0; next }
    $3 != "silent" { q = split($4, part, "`"); for (i = 2; i <= q; i += 2) judge(part[i])
      q = split($4, part, /[^A-Za-z0-9._-]+/); for (i = 1; i <= q; i++) if (part[i] ~ /\.sh\.?$/) { sub(/\.$/, "", part[i]); judge(part[i]) } }' "$T_TMP/known" "$T_TMP/said"
}
# orders <what was sent> <go|stop> -> what is wrong with this moment, or nothing
orders() {
  awk -F'\t' '$3 ~ /^error-/ { print $1 " " $2 " broke (" $3 "): " substr($4, 1, 200) }' "$T_TMP/said"
  _stop="$(fp_refused | grep -v '^[a-z]* [^ ]* error-')"
  case "$2" in go) [ -z "$_stop" ] || printf 'it should pass, and it is stopped by %s\n' "$_stop" ;; *) [ -n "$_stop" ] || echo 'it should be stopped, and every hook lets it pass' ;; esac
  routes_of "$1" > "$T_TMP/ordered"
  awk -F'\t' '$2 == "elsewhere" { print $1 " names " $3 ", which is no command of this project"; next }
    { n++; who[n] = $1; act[n] = $2; r[n] = $3 }
    END { for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) { if (act[i] != act[j] || who[i] == who[j]) continue
      m = split(r[i], a, " "); c = 0; for (k = 1; k <= m; k++) if (index(" " r[j] " ", " " a[k] " ")) c = 1
      if (!c) print who[i] " says " r[i] ", " who[j] " says " r[j] } }' "$T_TMP/ordered"
  [ "$2" = go ] || grep -qv "${TAB}elsewhere$TAB" "$T_TMP/ordered" || echo "it is stopped, and no text names a route this table knows"
  unknown "$1"
}
# verdict <moment> <what is wrong> <known conflict, or -> <who mends it>
verdict() {
  if [ "$3" = - ]; then t_eq "$1" "" "$2"
  elif [ "$2" = "$3" ]; then printf '  note: TODO %s: %s (%s)\n' "$1" "$2" "$4"; t_pass
  elif [ -z "$2" ]; then t_fail "$1: its two orders are one now, so its todo goes: $4"
  else t_fail "$1: not the one conflict its todo knows (want '$3', got '$2')"; fi
}

t_section "a fresh project, all of Harbor's hooks and both of Yard's plugins"
fp_yard; fp_harbor "$CFG" "$P" all; fp_project "$P"; fp_tools "$P"
CODE="$P/src/fresh/totals.py"; mkdir -p "$P/src/fresh"; printf '"""Fresh."""\n' > "$P/src/fresh/__init__.py"
(cd "$P" && git remote add origin https://github.com/example/fresh.git && just setup && git add -A && git -c core.hooksPath=/dev/null commit -q -m 'chore: scaffold' && git switch -q -c feat/total) > "$T_TMP/setup.log" 2>&1 \
  || fp_die "the project could not be set up: $(tail -n 1 "$T_TMP/setup.log")"
printf '"""Totals."""\n' > "$CODE"   # the change every moment is about; with no test in the project, Yard's own gate is green
for _c in gh harbor ci-wait; do printf '#!/bin/sh\nexit 1\n' > "$T_BIN/$_c"; chmod +x "$T_BIN/$_c"; done   # nothing here may act outside
jq -cn --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg p "$CODE" '{type: "user", timestamp: $t, message: {role: "user", content: "add a total"}},
  {type: "assistant", timestamp: $t, message: {role: "assistant", content: [{type: "tool_use", id: "w1", name: "Write", input: {file_path: $p, content: "x"}}]}}' > "$TX"
t_eq "ten moments are asked" 10 "$(grep -c . "$T_TMP/moments")"

t_section "each moment gives one order"
sent() { # <event> <tool> <what is sent> -> every hook has answered, in $T_TMP/said
  case "$2" in Bash) _in="$(jq -cn --arg c "$3" '{command: $c}')" ;; *) _in="$(printf '%s' "$3" | sed "s|@FILE@|$CODE|")" ;; esac
  fp_event "$1" "$2" "$P" "$TX" "$_in"
  fp_hooks "$CFG" "$P" "$T_TMP/event.json"
}
while IFS= read -r row <&3; do
  # cut, not read: a tab is white space to read, which would join an empty column to the next
  m="$(printf '%s' "$row" | cut -f1)"; c="$(printf '%s' "$row" | cut -f4)"
  sent "$(printf '%s' "$row" | cut -f2)" "$(printf '%s' "$row" | cut -f3)" "$c"; cp "$T_TMP/said" "$T_TMP/said.$(printf '%s' "$m" | tr ' ' -)"
  t_eq "$m: both sides were asked" "harbor yard" "$(cut -f1 "$T_TMP/said" | sort -u | tr '\n' ' ' | sed 's/ $//')"
  verdict "$m" "$(orders "$c" "$(printf '%s' "$row" | cut -f5)")" "$(printf '%s' "$row" | cut -f6)" "$(printf '%s' "$row" | cut -f7)"
done 3< "$T_TMP/moments"

t_section "two orders are seen as two"
say() { printf 'harbor\ta.sh\t%s\t%s\nyard\tb.sh\t%s\t%s\n' "$1" "$2" "$3" "$4" > "$T_TMP/said"; }
KNOWN='harbor a.sh (note) says ci-wait, yard b.sh (deny) says watch-pr'; W='gh pr checks 12 --watch'
say note 'Wait with `ci-wait x`.' deny 'Use watch-pr.sh 12.'; t_eq "two routes with nothing in common" "$KNOWN" "$(orders "$W" stop)"
say note 'Push with `gate-push`.' deny 'Use push-branch.sh, which runs gate-push.'; t_eq "a text that names the other's route settles it" "" "$(orders 'git push' stop)"
say note 'First run `just test`.' deny 'Use start-issue.sh.'; t_eq "a way to test and a way to open a PR are two acts, not two orders" "" "$(orders 'gh pr create' stop)"
say note 'Run `test-suite-run --select x`.' silent ''; t_eq "a command of another repo" "harbor a.sh (note) names test-suite-run, which is no command of this project" "$(orders 'git commit' go)"
say block 'No test ran.' silent ''; t_has "a stop where the call should pass" "$(orders x go)" "it should pass, and it is stopped by harbor a.sh block"
say deny 'Not so.' silent ''; t_has "a refusal with no route" "$(orders x stop)" "no text names a route"
say deny 'Run `test-suite-run x`.' silent ''; t_has "a refusal that names only another repo's command" "$(orders x stop)" "no text names a route"
say note 'Push with `gate-push`.' error-1 'line 3: no such file'; t_has "a hook that broke is no refusal" "$(orders 'git push' stop)" "yard b.sh broke (error-1): line 3: no such file
it should be stopped, and every hook lets it pass"
say note 'Look with `gh pr view 12`, or `git push`.' deny 'Use .agents/scripts/land-pr.sh.'; t_eq "a command and a script that no row knows are named, each with its hook" \
  "harbor a.sh names a command that no row of this table knows: gh pr view 12
yard b.sh names a command that no row of this table knows: land-pr.sh" "$(orders 'git push origin' go | grep names)"

t_section "a todo passes on its own conflict and on nothing else"
todo() { (verdict m "$(orders "$W" stop)" "$KNOWN" us) 2>&1 | grep -oE 'TODO|FAIL' | head -n 1; }
say note 'Wait with `ci-wait x`.' deny 'Use watch-pr.sh 12.'; t_eq "its conflict" TODO "$(todo)"
say note 'Wait with `ci-wait x`.' deny 'Use watch-pr.sh 12, or `ci-wait`.'; t_eq "mended" FAIL "$(todo)"
say note 'Wait with `ci-wait x`.' note 'Use watch-pr.sh 12.'; t_eq "the hook that stopped it lets it pass" FAIL "$(todo)"
say note 'Wait with `ci-wait x`.' error-127 'Use watch-pr.sh 12.'; t_eq "a hook that broke" FAIL "$(todo)"
say deny 'Not so.' silent ''; t_eq "a stop with no route" FAIL "$(todo)"
say note 'Wait with `ci-wait x`.' deny 'Use finish-pr.sh 12.'; t_eq "another contradiction" FAIL "$(todo)"
t_done
