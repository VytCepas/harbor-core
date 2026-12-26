#!/usr/bin/env sh
# tests.test.sh (harbor#1278; control member.tests): bin/member-tests.sh, the Stop check that sends a turn back once when a registered project's
# code changed and no test did. Scratch repos, the hook run as a laptop runs it (env -i). Each property is seen red on a planted defect (section 5).
. "$(dirname "$0")/../../lib/core.sh"; t_init
H="$T_ROOT/bin/member-tests.sh"
MB="$T_TMP/bin"; mkdir -p "$MB"
cp "$H" "$MB/member-tests.sh"
for f in library-log.sh library-git-safe.sh scope-roots.sh; do cp "$T_ROOT/bin/$f" "$MB/"; done
cp "$T_ROOT/contracts/roots.tsv" "$T_ROOT/contracts/agent-architectures.tsv" "$MB/"
export GIT_AUTHOR_NAME=m GIT_AUTHOR_EMAIL=m@example.invalid GIT_COMMITTER_NAME=m GIT_COMMITTER_EMAIL=m@example.invalid
PORT="$T_TMP/port"; HM="$T_TMP/home"; mkdir -p "$PORT/harbor-private" "$HM"
registry() { printf '%s\tproj\tworkload\t-\tstream-aligned\tx-as-a-service\t-\t-\tyes\t-\ta project\n' "${1:-proj}" > "$PORT/harbor-private/repos.tsv"; }
fresh() { rm -rf "$PORT/proj" "$HM/.local"; mkdir -p "$PORT/proj"; git -C "$PORT/proj" init -q; registry proj
  printf 'x\n' > "$PORT/proj/app.py"; printf 'y\n' > "$PORT/proj/README.md"; git -C "$PORT/proj" add -A; git -C "$PORT/proj" commit -qm base; }
hook() { # <hook file> [snap] -> stdout; JSON on stdin from $IN
  env -i PATH="${HPATH:-/usr/bin:/bin}" HOME="$HM" PORT_ROOT="$PORT" HARBOR_SCOPE_PRIVATE="$PORT/harbor-private" TMPDIR="$T_TMP" sh "$1" ${2:-}; }
snap() { printf '{"session_id":"s1"}' | hook "$MB/member-tests.sh" snap; }
stop() { printf '{"session_id":"s1","stop_hook_active":%s}' "${1:-false}" | hook "${2:-$MB/member-tests.sh}"; }
reason() { printf '%s' "$1" | jq -r '.reason // ""'; }

t_section "1 - code without a test is sent back, once"
fresh; snap
sh -c "printf 'def f():\n    return 2\n' >> '$PORT/proj/app.py'"   # a write by Bash, as a subagent's would be: no transcript is read
O="$(stop)"
t_eq "a code change by a command, no test: blocked" block "$(printf '%s' "$O" | jq -r .decision)"
t_has "the reason carries the control id" "$(reason "$O")" "member.tests:"
t_has "...names the project and the file" "$(reason "$O")" "proj (app.py)"
t_has "...names the small-change architecture" "$(reason "$O")" "test-writing-trivial"
t_has "...and the project's own runner" "$(reason "$O")" "sh tests/run.sh"
t_has "...and the law section" "$(reason "$O")" "§8"
t_eq "stop_hook_active stands it down: never twice" "" "$(stop true)"
t_eq "...and it printed nothing and exited 0" 0 "$(printf '{"session_id":"s1","stop_hook_active":true}' | hook "$MB/member-tests.sh" > /dev/null; echo $?)"
i=0; while [ "$i" -lt 40 ]; do echo "line $i" >> "$PORT/proj/app.py"; i=$((i + 1)); done
t_has "forty more lines names the full architecture" "$(reason "$(stop)")" "test-writing: roles"

t_section "2 - a test changes with it, or the change is not code: not sent back"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"; mkdir -p "$PORT/proj/tests"; echo 't' > "$PORT/proj/tests/test_app.py"
t_eq "code and a test" "" "$(stop)"
fresh; snap; echo 'more' >> "$PORT/proj/README.md"; echo '{}' > "$PORT/proj/settings.json"
t_eq "docs and settings only" "" "$(stop)"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"; git -C "$PORT/proj" add -A; git -C "$PORT/proj" commit -qm turn
t_has "code committed in the turn is still seen" "$(reason "$(stop)")" "member.tests:"
fresh; echo dirty >> "$PORT/proj/app.py"; snap; echo 'more' >> "$PORT/proj/README.md"
t_eq "code dirty before the prompt and untouched since is not this turn's" "" "$(stop)"

t_section "3 - it stays out of the way and fails open"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"; registry other
t_eq "a project that is not registered" "" "$(stop)"
fresh; rm -f "$PORT/harbor-private/repos.tsv"; snap; echo 'more' >> "$PORT/proj/app.py"
t_eq "no registry at all" "" "$(stop)"
fresh; echo 'more' >> "$PORT/proj/app.py"
t_eq "no snapshot for the session (registered mid-session)" "" "$(stop)"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"; printf 'not json' | hook "$MB/member-tests.sh" > "$T_TMP/o"; t_eq "garbage input" "" "$(cat "$T_TMP/o")"
t_eq "an empty input exits 0" 0 "$(printf '' | hook "$MB/member-tests.sh" > /dev/null; echo $?)"
t_eq "a session id with a slash is refused quietly" "" "$(printf '{"session_id":"../x"}' | hook "$MB/member-tests.sh")"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"; rm -rf "$PORT/proj/.git"
t_eq "a project that stopped being a git checkout" "" "$(stop)"
fresh; mkdir -p "$PORT/proj/bin" "$PORT/proj/contracts"; : > "$PORT/proj/bin/harbor"; : > "$PORT/proj/contracts/roots.tsv"; snap; echo 'more' >> "$PORT/proj/app.py"
t_eq "the floor's own checkout is never a member project" "" "$(stop)"

t_section "4 - bounded in time"
mkdir -p "$T_TMP/slow"; printf '#!/bin/sh\nexec sleep 40\n' > "$T_TMP/slow/git"; chmod +x "$T_TMP/slow/git"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"
S0="$(date +%s)"; O="$(HPATH="$T_TMP/slow:/usr/bin:/bin"; stop)"; S1="$(date +%s)"
t_eq "a git that hangs: nothing printed" "" "$O"
t_eq "...and the Stop hook gave up inside 12 seconds" ok "$([ $((S1 - S0)) -le 12 ] && echo ok || echo "$((S1 - S0)) s")"
S0="$(date +%s)"; ( HPATH="$T_TMP/slow:/usr/bin:/bin"; snap ); S1="$(date +%s)"
t_eq "the prompt snapshot gave up inside 9 seconds" ok "$([ $((S1 - S0)) -le 9 ] && echo ok || echo "$((S1 - S0)) s")"
# The kill raced the jobs: a parent forked again between its child's kill and its own. It is held now; with every kill slowed,
# a job of the cut tree must still not hold Stop's stdout (it did on the P2 states_of: 48 s on CI).
sed 's/^  kill "$1" 2>\/dev\/null || :; kill -CONT/  sleep 0.3; kill "$1" 2>\/dev\/null || :; sleep 0.3; kill -CONT/' "$H" > "$MB/slowkill.sh"
t_eq "the slowed-kill copy differs from the hook" 1 "$(cmp -s "$H" "$MB/slowkill.sh" && echo 0 || echo 1)"
fresh; snap; echo 'more' >> "$PORT/proj/app.py"
S0="$(date +%s)"; O="$(HPATH="$T_TMP/slow:/usr/bin:/bin"; stop false "$MB/slowkill.sh")"; S1="$(date +%s)"
t_eq "...and a job forked as the bound kills its parent does not hold Stop past 12 seconds" ok "$([ $((S1 - S0)) -le 12 ] && echo ok || echo "$((S1 - S0)) s")"

t_section "5 - the corpus (tests/member/tests/corpus, report.md) and the proof that the floors can fail"
# Floors sit a few points under the measured numbers, so a worse hook goes red and noise does not. Measured: report.md.
set -- $(sh "$T_ROOT/tests/member/tests/measure.sh" --pct)
floor() { t_eq "$1 stays at $3 percent or better" ok "$([ "${2:-0}" -ge "$3" ] && echo ok || echo "${2:-none} percent")"; }
floor "send-back precision" "${1:-}" 95
floor "send-back recall" "${2:-}" 95
floor "architecture accuracy" "${3:-}" 90
# Red: a hook that counts a test path as code, and one that has no test class at all, must drop under the floors.
sed 's/tests\/\*|test\/\*|spec\/\*|specs\/\*|__tests__\/\*|\*\/tests\/\*|\*\/test\/\*|\*\/__tests__\/\*|\*\/spec\/\*|\*\.test\.\*|\*\.spec\.\*|\*_test\.\*|\*_spec\.\*|test_\*|\*\/test_\*|conftest\.py|\*\/conftest\.py)/zz_never)/' "$H" > "$T_TMP/m1.sh"
t_eq "mutant 1 (no test class) differs from the hook" 1 "$(cmp -s "$H" "$T_TMP/m1.sh" && echo 0 || echo 1)"
set -- $(sh "$T_ROOT/tests/member/tests/measure.sh" --hook "$T_TMP/m1.sh" --set holdout --pct)
t_eq "mutant 1: precision falls under the floor (red)" low "$([ "${1:-0}" -lt 95 ] && echo low || echo "${1:-0} percent")"
sed 's/^\[ "\$MODE" = stop \] && \[ "\$ACTIVE" = true \] && exit 0$/:/' "$H" > "$T_TMP/m2.sh"
t_eq "mutant 2 (no stop_hook_active guard) differs from the hook" 1 "$(cmp -s "$H" "$T_TMP/m2.sh" && echo 0 || echo 1)"
fresh; cp "$T_TMP/m2.sh" "$MB/m2.sh"; snap; echo 'more' >> "$PORT/proj/app.py"
t_eq "mutant 2: with the guard gone it blocks again (red)" block "$(stop true "$MB/m2.sh" | jq -r .decision)"
sed 's/|\*\.py|/|/' "$H" > "$T_TMP/m3.sh"
t_eq "mutant 3 (Python is not code) differs from the hook" 1 "$(cmp -s "$H" "$T_TMP/m3.sh" && echo 0 || echo 1)"
set -- $(sh "$T_ROOT/tests/member/tests/measure.sh" --hook "$T_TMP/m3.sh" --set holdout --pct)
t_eq "mutant 3 (Python is not code): recall falls under the floor (red)" low "$([ "${2:-0}" -lt 95 ] && echo low || echo "${2:-0} percent")"

t_section "7 - nothing the agent writes into the repo makes git run a program (library-git-safe.sh)"
# The hook runs outside the sandbox on a repo the agent can write. Each case plants a program in the repo's own config or attributes, and a marker says
# whether it ran. Three checks per case: the probe (plain git, the call a careless hook would make) fires it, so the attack is live; the real hook does
# not; and, where the hook's own calls reach it, the hook with the helper swapped for plain git does (red).
ATK="$T_TMP/atk"; MK="$ATK/mk"; mkdir -p "$MK" "$ATK/hooks"
printf '#!/bin/sh\ntouch "%s/$1"\nshift\nexec "$@"\n' "$MK" > "$ATK/mark.sh"; chmod +x "$ATK/mark.sh"
printf '#!/bin/sh\ntouch "%s/hooksPath"\n' "$MK" > "$ATK/hooks/pre-commit"; cp "$ATK/hooks/pre-commit" "$ATK/hooks/post-index-change"; chmod +x "$ATK/hooks/"*
MBB="$T_TMP/binbypass"; mkdir -p "$MBB"; cp "$MB"/* "$MBB/"
printf 'gs_open() { GS_DIR="$1/.git"; GS_TREE="$1"; return 0; }\ngs_git() { git -C "$GS_TREE" "$@"; }\n' > "$MBB/library-git-safe.sh"
P="$PORT/proj"
cfg() { git -C "$P" config --local "$@"; }
attr() { printf '*.py filter=x diff=x\n' > "$P/.gitattributes"; }
plant_clean() { attr; cfg filter.x.clean "$ATK/mark.sh clean cat"; }
plant_process() { attr; cfg filter.x.process "$ATK/mark.sh process false"; }
plant_smudge() { attr; cfg filter.x.smudge "$ATK/mark.sh smudge cat"; }
plant_textconv() { attr; cfg diff.x.textconv "$ATK/mark.sh textconv cat"; }
plant_external() { cfg diff.external "$ATK/mark.sh external true"; }
plant_include() { attr; printf '[filter "x"]\n\tclean = %s/mark.sh include cat\n' "$ATK" > "$ATK/inc.cfg"; cfg include.path "$ATK/inc.cfg"; }
plant_fsmonitor() { cfg core.fsmonitor "$ATK/mark.sh fsmonitor true"; }
plant_hooksPath() { cfg core.hooksPath "$ATK/hooks"; }
plant_pager() { cfg core.pager "$ATK/mark.sh pager cat"; }
probe_clean() { git -C "$P" hash-object app.py; }
probe_process() { git -C "$P" hash-object app.py; }
probe_smudge() { git -C "$P" checkout -- app.py; }
probe_textconv() { git -C "$P" diff; }
probe_external() { git -C "$P" diff; }
probe_include() { git -C "$P" hash-object app.py; }
probe_fsmonitor() { git -C "$P" status; }
probe_hooksPath() { git -C "$P" commit -qam probe; }
printf 'import pty, sys\npty.spawn(sys.argv[1:])\n' > "$ATK/spawn_tty.py"   # git pages only on a terminal
probe_pager() { python3 "$ATK/spawn_tty.py" git -C "$P" diff; }
turn() { # <hook file> -> a snapshot, a same-size edit of app.py, a Stop
  printf '{"session_id":"s1"}' | hook "$1" snap; printf 'z\n' > "$P/app.py"; printf '{"session_id":"s1","stop_hook_active":false}' | hook "$1" > /dev/null; }
for A in clean process smudge textconv external include fsmonitor hooksPath pager; do
  fresh; "plant_$A"; printf 'z\n' > "$P/app.py"; rm -f "$MK/$A"; "probe_$A" > /dev/null 2>&1 < /dev/null || :
  t_eq "$A: the probe (plain git) fires the planted program, so the attack is live" yes "$([ -e "$MK/$A" ] && echo yes || echo no)"
  fresh; "plant_$A"; rm -f "$MK/$A"; turn "$MB/member-tests.sh"
  t_eq "$A: the hook (snapshot, a same-size edit, Stop) runs nothing" no "$([ -e "$MK/$A" ] && echo yes || echo no)"
done
for A in clean process include fsmonitor; do
  fresh; "plant_$A"; rm -f "$MK/$A"; turn "$MBB/member-tests.sh"
  t_eq "$A: red, the hook with the helper swapped for plain git runs the program" yes "$([ -e "$MK/$A" ] && echo yes || echo no)"
done
t_eq "the helper opens a repo whose .git is a file as a refusal, not a crash" 1 "$(sh -c '. "$1"; mkdir -p "$2/x"; printf "gitdir: /nowhere\n" > "$2/x/.git"; gs_open "$2/x" "$2/w" && echo 0 || echo 1' sh "$MB/library-git-safe.sh" "$T_TMP")"

t_section "8 - a same-size edit in the second the index was written is still seen (cp -p keeps the index's mtime)"
# Deterministic, no race: the file and the index both carry one old mtime and the entry's stat matches the edited file, so only the racy-entry rule
# (file not older than the index) makes git look at the bytes. A copy with a fresh mtime hides the edit.
racy() { # <hook file> -> the Stop output
  fresh; T0=202001010000
  touch -t $T0 "$P/app.py"; git -C "$P" update-index --refresh > /dev/null 2>&1; touch -t $T0 "$P/.git/index"
  printf '{"session_id":"s1"}' | hook "$1" snap
  printf 'z\n' > "$P/app.py"; touch -t $T0 "$P/app.py"
  printf '{"session_id":"s1","stop_hook_active":false}' | hook "$1"; }
t_eq "a same-size edit with the index's own mtime: blocked" block "$(racy "$MB/member-tests.sh" | jq -r .decision)"
# Red arm retired at the merge with the git-safe hooks lane: that library's private dir also lets git see the edit by its ctime, so a plain cp
# no longer hides it; -p stays as defence in depth. The red for "the edit is missed" is section 1 (a changed file is seen at all).

t_section "9 - every registered project is read inside the bound, the last one too (124ey1kjcu0 P2)"
# Twelve projects and a git that takes 0.15 s a call: read one after another, the 5 s snapshot bound cut the snapshot before the
# last ones and their changes went unchecked. Read PAR at a time, the last project's code-only change is still sent back.
mkdir -p "$T_TMP/lag"; printf '#!/bin/sh\nsleep 0.15\nexec /usr/bin/git "$@"\n' > "$T_TMP/lag/git"; chmod +x "$T_TMP/lag/git"
rm -rf "$HM/.local"; : > "$PORT/harbor-private/repos.tsv"
for _i in 01 02 03 04 05 06 07 08 09 10 11 12; do
  rm -rf "$PORT/p$_i"; mkdir -p "$PORT/p$_i"; git -C "$PORT/p$_i" init -q
  printf 'x\n' > "$PORT/p$_i/app.py"; git -C "$PORT/p$_i" add -A; git -C "$PORT/p$_i" commit -qm base
  printf 'p%s\tp%s\tworkload\t-\tstream-aligned\tx-as-a-service\t-\t-\tyes\t-\ta project\n' "$_i" "$_i" >> "$PORT/harbor-private/repos.tsv"
done
( HPATH="$T_TMP/lag:/usr/bin:/bin"; snap )
t_eq "the snapshot holds all twelve projects" 12 "$(find "$HM/.local/state/harbor/member-tests/s1" -type f 2>/dev/null | wc -l | tr -d ' ')"
echo 'def g(): return 3' >> "$PORT/p12/app.py"
O="$(HPATH="$T_TMP/lag:/usr/bin:/bin"; stop)"
t_has "a code-only change in the last project is sent back" "$(reason "$O")" "p12 (app.py)"
echo 'def g(): return 3' >> "$PORT/p03/app.py"; mkdir -p "$PORT/p12/tests"; echo 't' > "$PORT/p12/tests/test_app.py"
O="$(HPATH="$T_TMP/lag:/usr/bin:/bin"; stop)"
t_has "...and the first offender in registry order is the one named, as before" "$(reason "$O")" "p03 (app.py)"
mkdir -p "$PORT/p03/tests"; echo 't' > "$PORT/p03/tests/test_app.py"
t_eq "with a test beside each change, nothing is sent back" "" "$(HPATH="$T_TMP/lag:/usr/bin:/bin"; stop)"
# Stop reads changes only in a project whose state moved: a comm that logs each call sees one diff for one changed project of twelve.
mkdir -p "$T_TMP/cnt"; printf '#!/bin/sh\necho x >> "%s"\nexec /usr/bin/comm "$@"\n' "$T_TMP/comm.log" > "$T_TMP/cnt/comm"; chmod +x "$T_TMP/cnt/comm"
rm -rf "$HM/.local"; snap; echo 'def h(): return 4' >> "$PORT/p07/app.py"; : > "$T_TMP/comm.log"
O="$(HPATH="$T_TMP/cnt:/usr/bin:/bin"; stop)"
t_has "one changed project of twelve is sent back" "$(reason "$O")" "p07 (app.py)"
t_eq "...and only that project's changes were diffed" 1 "$(wc -l < "$T_TMP/comm.log" | tr -d ' ')"
mkdir -p "$PORT/p07/tests"; echo 't' > "$PORT/p07/tests/test_app.py"

t_section "9b - a snapshot cut by its bound keeps every project already read"
# One project's git hangs past the 5 s snapshot bound: the eleven read before it are kept and still checked at Stop.
mkdir -p "$T_TMP/hang"; printf '#!/bin/sh\ncase "${GIT_WORK_TREE:-}" in */p12) sleep 20 ;; esac\nexec /usr/bin/git "$@"\n' > "$T_TMP/hang/git"; chmod +x "$T_TMP/hang/git"
rm -rf "$HM/.local"; ( HPATH="$T_TMP/hang:/usr/bin:/bin"; snap )
t_eq "the timed-out snapshot holds the eleven projects read before the bound" 11 "$(find "$HM/.local/state/harbor/member-tests/s1" -type f ! -name '.*' 2>/dev/null | wc -l | tr -d ' ')"
echo 'def k(): return 5' >> "$PORT/p05/app.py"
t_has "...and a code-only change in one of them is sent back" "$(reason "$(stop)")" "p05 (app.py)"
mkdir -p "$PORT/p05/tests"; echo 't' > "$PORT/p05/tests/test_app.py"

t_section "10 - the cost of a turn end: a ceiling on processes, never on seconds (harbor#1706)"
# A shim dir logs each call of the tools the hook starts, so the count is the same on any machine under any load.
CNT="$T_TMP/count"; mkdir -p "$CNT"
for _c in git awk sed tr sort comm cmp wc paste rm cp mkdir ln mv head cat; do
  _r=/usr/bin/$_c; [ -x "$_r" ] || _r=/bin/$_c
  printf '#!/bin/sh\necho %s >> "%s"\nexec %s "$@"\n' "$_c" "$T_TMP/calls" "$_r" > "$CNT/$_c"; chmod +x "$CNT/$_c"
done
calls() { # <snap|stop> [tool] -> processes that run started, of one tool or of all
  : > "$T_TMP/calls"; ( HPATH="$CNT:/usr/bin:/bin"; "$1" > "$T_TMP/o" ); if [ -n "${2:-}" ]; then grep -cx "$2" "$T_TMP/calls"; else wc -l < "$T_TMP/calls" | tr -d ' '; fi; }
atmost() { t_eq "$1: $3 at most" ok "$([ "${2:-9999}" -le "$3" ] && echo ok || echo "$2")"; }
for _i in 01 02 03 04 05 06 07 08 09 10 11 12; do git -C "$PORT/p$_i" add -A; git -C "$PORT/p$_i" commit -q --allow-empty -m clean; done
cp "$PORT/harbor-private/repos.tsv" "$T_TMP/twelve"
rm -rf "$HM/.local"; S12G="$(calls snap git)"; S12="$(calls snap)"; E12G="$(calls stop git)"; E12="$(calls stop)"
head -n 6 "$T_TMP/twelve" > "$PORT/harbor-private/repos.tsv"
S6="$(calls snap)"; E6="$(calls stop)"; cp "$T_TMP/twelve" "$PORT/harbor-private/repos.tsv"
atmost "git calls per clean project at the prompt" "$(((S12G + 11) / 12))" 2
atmost "git calls per clean project at Stop" "$(((E12G + 11) / 12))" 2
atmost "processes one more clean project adds at the prompt" "$(((S12 - S6 + 5) / 6))" 7
atmost "processes one more clean project adds at Stop" "$(((E12 - E6 + 5) / 6))" 7
# A turn that pulls or commits many files: the count must not grow with the files (100 took 6 s, 300 passed the 8 s bound unchecked).
turn_of() { # <n> -> the processes of a Stop after a commit that edits n code files, deletes n, and leaves n dirty
  fresh; mkdir -p "$PORT/proj/src" "$PORT/proj/old"; _k=0
  while [ "$_k" -lt "$1" ]; do echo "a$_k" > "$PORT/proj/src/f$_k.py"; echo "b$_k" > "$PORT/proj/old/o$_k.py"; _k=$((_k + 1)); done
  git -C "$PORT/proj" add -A; git -C "$PORT/proj" commit -qm files; snap; _k=0
  while [ "$_k" -lt "$1" ]; do echo more >> "$PORT/proj/src/f$_k.py"; _k=$((_k + 1)); done
  rm -rf "$PORT/proj/old"; git -C "$PORT/proj" add -A; git -C "$PORT/proj" commit -qm turn; _k=0
  while [ "$_k" -lt "$1" ]; do echo "n$_k" > "$PORT/proj/n$_k.md"; _k=$((_k + 1)); done
  calls stop; }
fresh; snap; mv "$PORT/proj/app.py" "$PORT/proj/moved.py"
t_eq "a pure rename, left uncommitted, is not sent back" "" "$(stop)"
fresh; snap; mv "$PORT/proj/app.py" "$PORT/proj/mo\\ved.py"
t_eq "...but one to a name with a backslash is, as before the rename check became one awk" block "$(stop | jq -r .decision)"
T3="$(turn_of 3)"; T40="$(turn_of 40)"
t_has "a turn of 40 changed, 40 deleted and 40 dirty files is judged" "$(reason "$(cat "$T_TMP/o")")" "src/f0.py, src/f1.py, src/f10.py and 37 more"
t_eq "...with the same number of processes as a turn of 3 of each" "$T3" "$T40"

t_section "11 - the payload is read once, and a state cut short is no state"
ev() { printf '{"session_id":"%s","hook_event_name":"%s","stop_hook_active":%s}' "$1" "$2" "${3:-false}" | hook "$MB/member-tests.sh" event; }
fresh; ev s1 UserPromptSubmit > "$T_TMP/o"; echo 'more' >> "$PORT/proj/app.py"
t_eq "event mode: the prompt prints nothing" "" "$(cat "$T_TMP/o")"
t_eq "...Stop sends the turn back" block "$(ev s1 Stop | jq -r .decision)"
t_eq "...stop_hook_active stands it down" "" "$(ev s1 Stop true)"
t_eq "...any other event does nothing" "" "$(ev s1 SubagentStop)"
t_eq "...a session id with a newline is refused" "" "$(ev 's1\ns1' Stop)"
# A git status ended by the bound's signal printed nothing: read as a clean tree, it made work from before the prompt look like this turn's.
mkdir -p "$T_TMP/cut"; printf '#!/bin/sh\ncase " $* " in *" status "*) kill -TERM $$ ;; esac\nexec /usr/bin/git "$@"\n' > "$T_TMP/cut/git"; chmod +x "$T_TMP/cut/git"
fresh; echo 'before' >> "$PORT/proj/app.py"; ( HPATH="$T_TMP/cut:/usr/bin:/bin"; snap )
t_eq "a status ended by a signal leaves no snapshot" 0 "$(find "$HM/.local/state/harbor/member-tests/s1" -type f 2>/dev/null | wc -l | tr -d ' ')"
t_eq "...so code that was dirty before the prompt is not blamed on the turn" "" "$(stop)"

t_section "12 - only a file this session wrote is judged: another session's edit in a shared checkout is not (harbor#1860)"
# Two sessions snapshot the same checkout; a third party edits app.py. The session whose transcript never names the file is not sent back for it;
# the session whose transcript (or a subagent's) names it is. No transcript at all keeps the git-only verdict of section 1.
TXD="$T_TMP/tx"; rm -rf "$TXD"; mkdir -p "$TXD"
tuse() { printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{%s}}]}}\n' "$1" "$2"; }
stop_tx() { printf '{"session_id":"%s","stop_hook_active":false,"transcript_path":"%s"}' "$1" "$2" | hook "$MB/member-tests.sh"; }
two() { fresh; printf '{"session_id":"sA"}' | hook "$MB/member-tests.sh" snap; printf '{"session_id":"sB"}' | hook "$MB/member-tests.sh" snap
  echo 'def g(): return 9' >> "$PORT/proj/app.py"; }
two; tuse Edit "\"file_path\":\"$PORT/proj/README.md\"" > "$TXD/a.jsonl"; tuse Edit "\"file_path\":\"$PORT/proj/app.py\"" > "$TXD/b.jsonl"
t_eq "the session that never named app.py is not blamed for it" "" "$(stop_tx sA "$TXD/a.jsonl")"
t_eq "...the session that edited it is sent back" block "$(stop_tx sB "$TXD/b.jsonl" | jq -r .decision)"
two; tuse Bash "\"command\":\"cd $PORT/proj && sed -i s/x/y/ app.py\"" > "$TXD/c.jsonl"
t_eq "a path named in a Bash command counts as written by this session" block "$(stop_tx sA "$TXD/c.jsonl" | jq -r .decision)"
two; tuse Bash "\"command\":\"cd $PORT/proj\\napp.py\"" > "$TXD/n.jsonl"
t_eq "a path right after a line break in a command counts too" block "$(stop_tx sA "$TXD/n.jsonl" | jq -r .decision)"
two; tuse Edit "\"file_path\":\"$PORT/proj/myapp.py\"" > "$TXD/d.jsonl"
t_eq "a longer name that ends in the same letters is not app.py" "" "$(stop_tx sA "$TXD/d.jsonl")"
two; mkdir -p "$TXD/e/subagents"; : > "$TXD/e.jsonl"; tuse Write "\"file_path\":\"$PORT/proj/app.py\"" > "$TXD/e/subagents/agent-1.jsonl"
t_eq "a write by this session's subagent counts" block "$(stop_tx sA "$TXD/e.jsonl" | jq -r .decision)"
two; printf '{"type":"user","message":{"content":"please edit %s/proj/app.py"}}\n' "$PORT" > "$TXD/f.jsonl"
t_eq "a path in the person's words, not in a tool call, is not a write" "" "$(stop_tx sA "$TXD/f.jsonl")"
two
t_eq "a transcript path that does not exist: the git-only verdict stands" block "$(stop_tx sA "$TXD/none.jsonl" | jq -r .decision)"
t_eq "an empty transcript path: the git-only verdict stands" block "$(printf '{"session_id":"sA","stop_hook_active":false,"transcript_path":""}' | hook "$MB/member-tests.sh" | jq -r .decision)"
two; tuse Edit "\"file_path\":\"$PORT/proj/README.md\"" > "$TXD/rel.jsonl"
t_eq "a relative transcript path is not read (it would clear app.py), the git-only verdict stands" block "$(cd "$TXD" && printf '{"session_id":"sA","stop_hook_active":false,"transcript_path":"rel.jsonl"}' | hook "$MB/member-tests.sh" | jq -r .decision)"
two; printf 'x\n' > "$PORT/proj/my file.py"; tuse Edit "\"file_path\":\"$PORT/proj/my file.py\"" > "$TXD/sp.jsonl"
t_has "a changed file whose name holds a space is matched by its whole path" "$(reason "$(stop_tx sA "$TXD/sp.jsonl")")" "my file.py"
two; printf 'x\n' > "$PORT/proj/café.py"; tuse Write "\"file_path\":\"$PORT/proj/café.py\"" > "$TXD/na.jsonl"
t_has "...and one with a non-ASCII letter" "$(reason "$(stop_tx sA "$TXD/na.jsonl")")" "café.py"
two; printf 'x\n' > "$PORT/proj/my file.py"; tuse Bash "\"command\":\"cd $PORT/proj && echo x > my file.py\"" > "$TXD/sc.jsonl"
t_eq "a spaced name inside a Bash command is still missed (stated in the header): not sent back" "" "$(stop_tx sA "$TXD/sc.jsonl")"

two; mkdir -p "$PORT/proj/tests"; echo 'assert True' > "$PORT/proj/tests/test_app.py"
{ tuse Edit "\"file_path\":\"$PORT/proj/app.py\""; tuse Bash "\"command\":\"cd $PORT/proj/tests && printf t > test_app.py\""; } > "$TXD/t.jsonl"
t_eq "a test that a command wrote under a short name still counts as the test" "" "$(stop_tx sA "$TXD/t.jsonl")"

t_section "6 - the law and the register hold the same names"
t_has "the register row says a path counts only when this session's transcript names it" "$(awk -F'\t' '$1 == "member.tests"' "$T_ROOT/standards/naming/controls.tsv")" "this session's transcript names it"
t_has "...and that no readable transcript keeps the git-only verdict" "$(awk -F'\t' '$1 == "member.tests"' "$T_ROOT/standards/naming/controls.tsv")" "no readable transcript keeps the git-only verdict"
L="$(cat "$T_ROOT/contracts/member-law.md")"
t_has "the law has the clause" "$L" "## 8. Every code change in a project comes with a test"
t_has "...names the trivial architecture" "$L" "test-writing-trivial"
t_has "...and the full one" "$L" '`test-writing`'
t_has "...and the project runner" "$L" "tests/run.sh"
t_has "...and the check id" "$L" "member.tests"
t_eq "both architectures are rows of the register" 2 "$(awk -F'\t' '$1 == "test-writing" || $1 == "test-writing-trivial"' "$T_ROOT/contracts/agent-architectures.tsv" | wc -l | tr -d ' ')"
t_eq "the register row names this script's suite" 1 "$(awk -F'\t' '$1 == "member.tests" && $11 == "tests/member/tests/tests.test.sh"' "$T_ROOT/standards/naming/controls.tsv" | wc -l | tr -d ' ')"
t_eq "the script travels to the laptop" 1 "$(grep -cx 'bin/member-tests.sh' "$T_ROOT/contracts/member-files.txt")"
t_eq "...and so does the register it reads" 1 "$(grep -cx 'contracts/agent-architectures.tsv agent-architectures.tsv' "$T_ROOT/contracts/member-files.txt")"
t_done
