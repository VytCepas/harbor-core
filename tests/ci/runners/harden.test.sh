#!/usr/bin/env sh
# harbor#1895: a job in one runner reaches no other runner's job hook, a public repo gets no self-hosted
# runner, `harden` drops the container's extra rights, and a container made the old way is shown and replaced.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/ci/ci-runners-fixture.sh"
row() { jq -r --arg r "$1" ".[] | select(.repo == \$r) | $2" "$FX/list.json"; }
list() { run list --json > "$FX/list.json"; }
conf() { printf '%s\n' "$1" >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"; }
created() { grep '^run -d' "$FX/docker.log" 2>/dev/null | grep -- "--name $1 " || :; }
binds() { created "$1" | grep -o -e '-v [^ ]*' | sed 's/^-v //' | tr '\n' ' ' | sed 's/ $//'; }
ran() { grep -c '^run -d' "$FX/docker.log" 2>/dev/null || :; }
HOOKS="$T_TMP/hook"; OWN="$EVENTS.d"
fresh() { reset; rm -rf "$HOOKS" "$OWN" "$EVENTS"; mkdir -p "$EVENTS"; }

t_section "A: the hook is read-only and outside what a job can write; each runner has its own events folder"
fresh; run up --apply >/dev/null
t_eq "alpha-linux binds its own events folder and the hook folder read-only, nothing else" "$OWN/alpha-linux:/gov-events $HOOKS:/gov-hook:ro" "$(binds alpha-linux)"
t_eq "beta-linux has a folder of its own" "$OWN/beta-linux:/gov-events $HOOKS:/gov-hook:ro" "$(binds beta-linux)"
t_has "job-started names the read-only hook" "$(created alpha-linux)" "ACTIONS_RUNNER_HOOK_JOB_STARTED=/gov-hook/ci-governor-hook.sh"
t_has "job-completed names the read-only hook" "$(created alpha-linux)" "ACTIONS_RUNNER_HOOK_JOB_COMPLETED=/gov-hook/ci-governor-hook.sh"
t_eq "the hook is installed there, equal to bin's" yes "$(cmp -s "$T_ROOT/bin/ci-governor-hook.sh" "$HOOKS/ci-governor-hook.sh" && echo yes)"
t_eq "...readable by the runner user" -rw-r--r-- "$(ls -l "$HOOKS/ci-governor-hook.sh" | cut -c1-10)"
t_eq "the host made the trigger before the first job, so the listener can follow it" yes "$([ -f "$OWN/alpha-linux/trigger" ] && echo yes)"
t_eq "with no old container, no hook is written into the old shared folder" no "$([ -e "$EVENTS/ci-governor-hook.sh" ] && echo yes || echo no)"
fresh; mkdir -p "$OWN/alpha-linux/jobs"; : > "$OWN/alpha-linux/jobs/left"; echo keep > "$T_TMP/victim"; ln -s "$T_TMP/victim" "$OWN/alpha-linux/trigger"
run up --apply >/dev/null
t_eq "a new container starts with an empty folder: an earlier job's link and markers are gone" "keep no no" \
  "$(cat "$T_TMP/victim") $([ -L "$OWN/alpha-linux/trigger" ] && echo yes || echo no) $([ -e "$OWN/alpha-linux/jobs/left" ] && echo yes || echo no)"

t_section "A: the old shared folder is hostile: the host follows no link a job planted there"
fresh; echo keep > "$T_TMP/victim"; echo stale > "$EVENTS/ci-governor-hook.sh"; ln -s "$T_TMP/victim" "$EVENTS/ci-governor-hook.sh.new"
run up --apply >/dev/null
t_eq "a planted .new link does not overwrite what it points at" keep "$(cat "$T_TMP/victim")"
t_eq "...and the copy old containers run is still refreshed" yes "$(cmp -s "$T_ROOT/bin/ci-governor-hook.sh" "$EVENTS/ci-governor-hook.sh" && echo yes)"
fresh; mkdir -p "$T_TMP/vdir"; ln -s "$T_TMP/vdir" "$EVENTS/ci-governor-hook.sh"; run up --apply >/dev/null
t_eq "a link to a folder is replaced, nothing is written into the folder" "0 no" \
  "$(ls -A "$T_TMP/vdir" | wc -l | tr -d ' ') $([ -L "$EVENTS/ci-governor-hook.sh" ] && echo yes || echo no)"
fresh; echo keep > "$T_TMP/victim"; ln -s "$T_TMP/victim" "$EVENTS/trigger"; run up --apply >/dev/null
t_eq "the wake line is not appended through a planted trigger link" keep "$(cat "$T_TMP/victim")"

t_section "B: a public repo gets no runner, and an unreadable visibility is refused too"
fresh; echo public > "$FX/vis.alpha"; echo fail > "$FX/vis.beta"; list
t_eq "list: alpha is refused as public" public "$(row alpha .verdict)"
t_eq "list: beta is refused as unreadable, its real verdict kept" "missing visibility-unread" "$(row beta '"\(.verdict) \(.refused)"')"
t_eq "control: held, private, is missing" missing "$(row held .verdict)"
OUT="$(run list)"
t_has "list names the reason for public" "$OUT" "alpha: public repo, gets no self-hosted runner"
t_has "...and for unreadable" "$OUT" "beta: visibility unreadable from GitHub, refused"
OUT="$(run up --apply)"; RC=$?
t_eq "up creates only the private one" "1 yes" "$(ran) $([ -n "$(created held-linux)" ] && echo yes)"
t_has "up names the public refusal" "$OUT" "alpha: public repo, gets no self-hosted runner"
t_has "up names the unreadable refusal" "$OUT" "beta: visibility unreadable from GitHub, refused"
t_eq "an unread repo that should have been created fails up" 1 "$RC"
t_eq "no registration token was asked for a refused repo" held "$(cat "$FX/token.asked")"
fresh; echo public > "$FX/vis.alpha"; run up --apply >/dev/null; RC=$?
t_eq "a public refusal alone does not" 0 "$RC"
fresh; echo public > "$FX/vis.alpha"; container alpha-linux port-linux-runner:local exited; run up --apply >/dev/null
t_eq "a stopped runner of a public repo is not started" 0 "$(grep -c '^start alpha-linux' "$FX/docker.log" || :)"
fresh; echo public > "$FX/vis.alpha"; container alpha-linux port-linux-runner:local exited; printf 'at 1\nstopped alpha-linux\n' > "$CACHE/ci-runners-off.stamp"; run up --apply >/dev/null
t_eq "...nor brought back after a manual down" 0 "$(grep -c '^start alpha-linux' "$FX/docker.log" || :)"
fresh; echo public > "$FX/vis.alpha"; container alpha-linux port-linux-runner:local running; runner alpha online false; stale alpha-linux
OUT="$(run up)"
t_has "a dry run says it would stop a public repo's running runner" "$OUT" "would stop alpha-linux"
run refresh --apply >/dev/null
t_eq "refresh leaves it: nothing removed, nothing created" 0 "$(grep -c -e '^rm ' -e '^run -d' "$FX/docker.log" || :)"
fresh; echo public > "$FX/vis.harbor"; OUT="$(run up --apply --include-governance)"
t_eq "a public governance repo gets no governance runner" "" "$(created harbor-linux)"
t_has "...and says why" "$OUT" "public repo"

t_section "B: switch"
sw() { fresh; container alpha-linux port-linux-runner:local running; runner alpha online false
  printf '{"unread":false,"runner":"self-hosted","used":1,"allowance":2,"at":%s}\n' "$NOW" > "$CACHE/runner-switch.json"; }
sw; run switch --apply >/dev/null
t_eq "control: a private repo is switched" self-hosted "$(cat "$FX/var/alpha" 2>/dev/null)"
sw; echo public > "$FX/vis.alpha"; OUT="$(run switch --apply)"
t_eq "a public repo is not" "" "$(cat "$FX/var/alpha" 2>/dev/null)"
t_has "...with the reason" "$OUT" "alpha: public repo"
sw; echo fail > "$FX/vis.alpha"; OUT="$(run switch --apply)"
t_eq "an unreadable one is not" "" "$(cat "$FX/var/alpha" 2>/dev/null)"
t_has "...with the reason" "$OUT" "visibility unreadable"
sw; echo public > "$FX/vis.alpha"; echo self-hosted > "$FX/var/alpha"; run switch --apply >/dev/null
t_eq "a public repo already set to self-hosted is unset" "delete alpha" "$(cat "$FX/writes.log")"

t_section "C: harden is off unless a config row turns it on"
fresh; run up --apply >/dev/null
t_hasnt "off by default: no capability change" "$(created alpha-linux)" "--cap-drop"
t_hasnt "...and no no-new-privileges" "$(created alpha-linux)" "no-new-privileges"
fresh; conf "harden all on"; conf "harden beta off"; run up --apply >/dev/null
t_has "on: no new privileges" "$(created alpha-linux)" "--security-opt no-new-privileges"
t_has "on: every capability dropped" "$(created alpha-linux)" "--cap-drop ALL"
t_hasnt "a runner's own row wins over all" "$(created beta-linux)" "--cap-drop"

t_section "E: a container made the old way is shown, never recreated by itself; refresh replaces it"
old() { fresh; container alpha-linux port-linux-runner:local running; runner alpha online false 21; old_box alpha-linux; }
old; OUT="$(run list)"
t_has "list shows the old mount and the command" "$OUT" "alpha-linux: old hook mount"
list; t_eq "...and in JSON" "old hook mount" "$(row alpha .outdated)"
run up --apply >/dev/null
t_eq "up leaves it" 0 "$(grep -c '^rm ' "$FX/docker.log" || :)"
run tick >/dev/null
t_eq "tick reports it once and leaves it" "1 0" "$(run tick >/dev/null; grep -c 'outdated: alpha-linux' "$CACHE/checks.log") $(grep -c '^rm ' "$FX/docker.log" || :)"
old; run refresh --apply >/dev/null
t_eq "refresh replaces it with the read-only hook" "rm -f alpha-linux|$OWN/alpha-linux:/gov-events $HOOKS:/gov-hook:ro" "$(grep '^rm ' "$FX/docker.log")|$(binds alpha-linux)"
list; t_eq "...after which nothing is outdated" null "$(row alpha .outdated)"
fresh; container alpha-linux port-linux-runner:local running; runner alpha online false; conf "harden all on"; list
t_eq "turning harden on marks a running container" "extra rights differ from the config" "$(row alpha .outdated)"
fresh; container alpha-linux port-linux-runner:local running; runner alpha online false; : > "$FX/inspect.fail.alpha-linux"; list
t_eq "an inspect that fails is said, not read as old" "setup unread" "$(row alpha .outdated)"
OUT="$(run refresh --apply)"
t_has "refresh says so" "$OUT" "alpha-linux: setup unread"
t_eq "...and does not replace it" 0 "$(grep -c '^rm ' "$FX/docker.log" || :)"
fresh; container harbor-linux port-linux-runner:local running; runner harbor online false 55; old_box harbor-linux
OUT="$(run list)"; t_has "a governance runner is shown too" "$OUT" "harbor-linux: old hook mount"
run refresh --apply --include-governance >/dev/null
t_eq "...and replaced on --include-governance, with its own folder" "$OWN/harbor-linux:/gov-events $HOOKS:/gov-hook:ro" "$(binds harbor-linux)"
t_section "a public repo's runner is stopped once idle, never cut (harbor#1895)"
pub() { fresh; echo public > "$FX/vis.alpha"; container alpha-linux port-linux-runner:local running; runner alpha online false 21; }
acts() { grep -E '^(update --restart|stop) ' "$FX/docker.log" | tr '\n' ',' ; }
pub; run up --apply >/dev/null
t_eq "up: no restart policy, then stopped" "update --restart no alpha-linux,stop alpha-linux," "$(acts)"
t_has "...and the log names it" "$(cat "$CACHE/checks.log")" "alpha-linux stopped: VytCepas/alpha is public"
pub; run tick >/dev/null
t_eq "tick does the same" "update --restart no alpha-linux,stop alpha-linux," "$(acts)"
pub; : > "$FX/busy.alpha-linux"; run up --apply >/dev/null
t_eq "a running job is not cut: only the restart policy changes" "update --restart no alpha-linux," "$(acts)"
t_has "...and the log says which" "$(cat "$CACHE/checks.log")" "alpha-linux is running a job"
rm -f "$FX/busy.alpha-linux"; run up --apply >/dev/null
t_has "...stopped by the next run once idle" "$(cat "$FX/stops.log" 2>/dev/null)" "alpha-linux"
rm -f "$FX/vis.alpha"; run up --apply >/dev/null
t_eq "private again: started with the restart policy back" "unless-stopped 1" "$(cat "$FX/restart.alpha-linux") $(grep -c '^start alpha-linux' "$FX/docker.log")"
fresh; container alpha-linux port-linux-runner:local exited; runner alpha offline false; : > "$FX/restart.alpha-linux"; run up --apply >/dev/null
t_eq "a restart policy that cannot be read is set, not taken as right" "unless-stopped" "$(cat "$FX/restart.alpha-linux")"
pub; echo fail > "$FX/vis.alpha"; run up --apply >/dev/null; run tick >/dev/null
t_eq "an unread repo's runner is never stopped" "" "$(acts)"

t_section "one failed visibility read does not replace the verdict (harbor#1895)"
fresh; echo fail-once > "$FX/vis.alpha"; list
t_eq "the read is tried once more" "missing null" "$(row alpha '"\(.verdict) \(.refused)"')"
fresh; container alpha-linux port-linux-runner:local exited; run tick >/dev/null; echo fail > "$FX/vis.alpha"; run tick >/dev/null
t_eq "a stopped container is still drift" 0 "$(grep -c 'drift cleared' "$CACHE/checks.log" || :)"
t_eq "...in the cache too, beside the refusal" "alpha-linux|alpha-linux" "$(jq -r '"\(.stopped|join(" "))|\(.refused|join(" "))"' "$CACHE/ci-runners.json")"
fresh; echo fail > "$FX/vis.held"; container held-linux port-linux-runner:local exited; conf "hold held elsewhere"
printf 'at 1\nstopped held-linux\n' > "$CACHE/ci-runners-off.stamp"; OUT="$(run up --apply)"; RC=$?
t_eq "a container skipped as unread keeps the manual-off stamp, and up fails" "kept 1 0" \
  "$([ -f "$CACHE/ci-runners-off.stamp" ] && echo kept) $RC $(grep -c '^start held-linux' "$FX/docker.log" || :)"

t_section "harden rows: a name's own row first, and a row that says nothing is named"
fresh; conf "harden alpha on"; conf "harden alpha-linux off"; run up --apply >/dev/null
t_hasnt "the container's own row wins over its group's" "$(created alpha-linux)" "--cap-drop"
fresh; conf "harden alpha yes"; conf "harden alpah on"; OUT="$(run list)"
t_has "list: a value that is not on or off" "$OUT" "harden alpha yes: not on or off"
t_has "list: an unknown name" "$OUT" "harden alpah: no container, group or all"
OUT="$(run up)"
t_has "up warns too" "$OUT" "harden alpah: no container, group or all"
fresh; conf "harden all on"; conf "harden harbor off"; conf "harden beta-linux on"; OUT="$(run list)"
t_hasnt "control: all, a group and a container are known" "$OUT" "harden "

t_section "switch: a public repo that cannot be unset fails the run"
sw; echo public > "$FX/vis.alpha"; echo self-hosted > "$FX/var/alpha"; : > "$FX/vardel.fail"; run switch --apply >/dev/null; RC=$?
t_eq "switch exits non-zero" 1 "$RC"

t_eq "no stub was called off script" 0 "$(nlines "$FX/unexpected.log")"
t_done
