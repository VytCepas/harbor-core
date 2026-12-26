#!/usr/bin/env sh
# ci-runners-provision-lib.sh (harbor#1060) — container lifecycle: sync_hook, `up`, `refresh`, the governance runners, `down`, `tidy`.
# One file on purpose (lint-module-shape --seam: the container helpers up, refresh, down and tidy share are private to it). Sourced by ci-runners.sh, never run: it sets no shell option and reads the entry point's variables ($T, $CONF, $GH, $DOCKER, ...).
# platform: macOS-only — the manual power verbs name Homebrew's login job for Colima (brew services); the container verbs run anywhere docker does.
. "$(dirname -- "$0")/library-log.sh"   # a second source keeps the run's counts (library-log.sh)

# Every container runs the job hook from $HOOKS, mounted read-only, so this copy is the one they run: kept equal to
# the hook beside this script on each up --apply and tick. A container made before harbor#1895 runs the copy in the
# shared events folder, which is refreshed where one already is.
sync_hook() {
  _src="$(dirname -- "$0")/ci-governor-hook.sh"
  [ -f "$_src" ] && [ -d "$EVENTS" ] || return 0
  mkdir -p "$HOOKS" && chmod 0755 "$HOOKS" || { log_fail "could not make $HOOKS"; log_fix "mkdir -p $HOOKS"; return 1; }
  put_hook "$_src" "$HOOKS" || return 1
  [ ! -e "$EVENTS/ci-governor-hook.sh" ] && [ ! -L "$EVENTS/ci-governor-hook.sh" ] || put_hook "$_src" "$EVENTS"
}
# put_hook <source> <folder> — the folder may be a job's to write: the copy is written beside the events folder, where no
# container reaches, then renamed over the name, so no link a job planted is read through or written through.
put_hook() {
  _dst="$2/ci-governor-hook.sh"
  # a plain file only is compared: reading a planted pipe would hang the tick
  [ ! -L "$_dst" ] && [ -f "$_dst" ] && cmp -s "$1" "$_dst" && return 0
  _tmp="$(mktemp "${EVENTS%/*}/.hook.XXXXXX")" || _tmp=""
  # -T (GNU) or -h (BSD): a link to a folder is replaced, never entered
  if [ -n "$_tmp" ] && { [ -L "$_dst" ] || [ ! -d "$_dst" ]; } && cat "$1" > "$_tmp" && chmod 0644 "$_tmp" \
     && { mv -fT "$_tmp" "$_dst" 2>/dev/null || mv -fh "$_tmp" "$_dst"; }; then
    logline "job hook installed in $2"; log_ok "job hook installed in $2"
  else [ -z "$_tmp" ] || rm -f "$_tmp"; log_fail "could not install the job hook into $2"; log_fix "ls -la $2; cp $1 $_dst"; return 1; fi
}

# ── up: the missing containers, as provision.sh made them ─────────────────────────────────────
create_ok() { # <name> <slug> — what create needs before it may touch anything
  slug_ok "$2" "$1" || return 1
  mounts_ok "$1" || return 1
  "$DOCKER" image inspect "$IMAGE" >/dev/null 2>&1 \
    || { log_fail "$1: image $IMAGE is not on this box"; log_fix "set image <name> in $CONF (or HARBOR_CI_IMAGE), or build runners/linux"; return 1; }
  [ -d "$EVENTS" ] || { log_fail "$1: the governor's events dir $EVENTS does not exist"; log_fix "mkdir -p $EVENTS"; return 1; }
}
# labels_for <name> — what a container registers with: a governance runner is also `harbor-pool`, a gate runner `harbor-gate` (harbor#1286)
labels_for() { case "$1" in harbor-linux|harbor-linux-[0-9]) printf '%s,harbor-pool' "$LABELS" ;; harbor-gate|harbor-gate-[0-9]) printf '%s,harbor-gate' "$LABELS" ;; *) printf '%s' "$LABELS" ;; esac; }
create() { # <slug> <name>
  create_ok "$2" "$1" || return 1
  "$GH" api -X POST "$(api_base "$1")/actions/runners/registration-token" > "$T/tok.json" 2>/dev/null \
    && jq -r '.token // empty' "$T/tok.json" > "$T/tok" 2>/dev/null && [ -s "$T/tok" ] \
    || { rm -f "$T/tok.json" "$T/tok"; log_fail "$2: GitHub gave no registration token for $1"; log_fix "gh auth status"; return 1; }
  { printf 'RUNNER_URL=https://github.com/%s\nRUNNER_NAME=%s\nRUNNER_LABELS=%s\nRUNNER_TOKEN=' "$1" "$2" "$(labels_for "$2")"; cat "$T/tok"; } > "$T/env"
  rm -f "$T/tok.json" "$T/tok"
  _slug="$1"; _c="$2"; set --    # the read-only mounts become this function's arguments: sh has no arrays
  [ -n "${GOV_MEM:-}" ] || while IFS="$TAB" read -r r h p _w; do [ "$r" != "$(grp_of "$_c")" ] || set -- "$@" -v "$h:$p:ro"; done < "$T/mounts.tsv"
  _nm=$(($# / 2))
  ! hardened "$_c" || set -- "$@" --security-opt no-new-privileges --cap-drop ALL
  # a new container starts with an empty events folder of its own: nothing an earlier job left is carried over
  _ev="$RUNNER_EVENTS/$_c"; rm -rf "$_ev"
  { mkdir -p "$_ev" && : > "$_ev/trigger" && chmod 0755 "$RUNNER_EVENTS" "$_ev" && chmod 0644 "$_ev/trigger" && sync_hook; } \
    || { rm -f "$T/env"; log_fail "$_c: could not prepare $_ev and $HOOKS"; log_fix "ls -la $RUNNER_EVENTS $HOOKS"; return 1; }
  # GOV_MEM/GOV_CPUS: harbor-linux's own values (harbor#1083); a fleet container takes the config's (LIMITS)
  _cpu="${GOV_CPUS:-$(cpus_for "$_c")}"; _mem="${GOV_MEM:-$(mem_for "$_c")}"
  if "$DOCKER" run -d --name "$_c" --restart unless-stopped --cpus "$_cpu" --memory "$_mem" --env-file "$T/env" \
       --log-opt "max-size=$LOGSIZE" --log-opt "max-file=$LOGFILES" \
       -v "$_ev:/gov-events" -v "$HOOKS:/gov-hook:ro" "$@" \
       -e ACTIONS_RUNNER_HOOK_JOB_STARTED=/gov-hook/ci-governor-hook.sh \
       -e ACTIONS_RUNNER_HOOK_JOB_COMPLETED=/gov-hook/ci-governor-hook.sh \
       "$IMAGE" >/dev/null 2>&1; then rm -f "$T/env"
  else rm -f "$T/env"; log_fail "$_c: docker run failed"; log_fix "docker logs $_c; docker ps -a"; return 1; fi
  logline "$_c created for $_slug (image $IMAGE$([ "$_nm" = 0 ] || echo ", $_nm read-only mounts")$(! hardened "$_c" || echo ', no extra rights')) at cpus $_cpu, memory $_mem"; log_ok "$_c created for $_slug"
}
do_up() {
  FAILED=0
  [ "$APPLY" = 0 ] || sync_hook || FAILED=1
  harden_warn
  public_off || FAILED=1
  while IFS="$TAB" read -r repo slug w c cstate _i _r busy _id _v verdict; do
    # an unread repo: nothing is created or started, and one that should have been counts as failed
    if { [ "$w" = 1 ] || [ "$verdict" = org ]; } && unread "$slug"; then
      log_skip "$repo: $(refusal visibility-unread)"
      case "$w:$verdict" in 1:missing|1:stopped) FAILED=1 ;; esac
      continue
    fi
    case "$verdict" in
      missing) if [ "$KNOWNONLY" = 1 ] && new_project "$slug"; then   # harbor#1425: a new project waits for a person
                 log_skip "$repo: new to the project list"; logline "$slug is new to the project list: an automatic start creates no runner for it; a person runs: harbor runners up --apply"
               elif [ "$APPLY" = 1 ]; then create "$slug" "$c" || FAILED=1
               elif mounts_ok "$c"; then log_note "would create $c for $slug (image $IMAGE, $NMOUNTS read-only mounts) at cpus $(cpus_for "$c"), memory $(mem_for "$c")"; else FAILED=1; fi ;;
      stopped) [ "$busy" = true ] && continue
               if [ "$APPLY" = 1 ]; then
                 if start_box "$c"; then logline "$c started"; log_ok "$c started"; else log_fail "$c would not start"; log_fix "docker logs $c"; FAILED=1; fi
               else log_note "would start $c"; fi ;;
      public) log_skip "$repo: $(refusal public)"
              [ "$cstate" = absent ] || log_fix "sh $0 down $repo --apply removes its stopped container and registration" ;;
      hold) log_skip "$repo is on hold ($(awk -v r="$repo" '$1 == "hold" && $2 == r { $1 = ""; $2 = ""; sub(/^ +/, ""); print; exit }' "$CONF"))" ;;
    esac
  done < "$T/rows.tsv"
  limits_up || FAILED=1
  if [ "$INCGOV" = 1 ]; then gov_up || FAILED=1; fi
  [ "$APPLY" = 1 ] || log_note "dry run: pass --apply to do it"
  [ "$FAILED" = 0 ]
}

# new_project <slug> — asked for by the current list alone (no `repo` or `org` config line) and absent from the cached list, read
# at any age only as "known before". No readable cache: everything counts as known.
new_project() {
  case "$1" in */*) ;; *) return 1 ;; esac
  [ ! -f "$CONF" ] || ! awk -v s="$1" '$1 == "repo" && $2 == s { f = 1 } END { exit !f }' "$CONF" || return 1
  fleet_list_ok "$SNAP" || return 1
  _np="$(awk -F'\t' -v s="$1" '$2 == s { print $3; exit }' "$T/desired.tsv")"
  ! jq -e --arg p "$_np" 'any(.[]; .descriptor.path == $p)' "$SNAP" >/dev/null 2>&1
}
# start_box <container> — public_off leaves the restart policy at no; a started runner gets create's policy back
start_box() {
  [ "$("$DOCKER" inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$1" 2>/dev/null | tr -d ' \r\n')" = unless-stopped ] \
    || "$DOCKER" update --restart unless-stopped "$1" >/dev/null 2>&1 || log_warn "$1: its restart policy could not be set to unless-stopped"
  "$DOCKER" start "$1" >/dev/null 2>&1
}
# public_off — the runners of a repo that is public now (harbor#1895): no restart at the next VM start, and stopped once
# idle; a running job is not cut. Only a repo GitHub says is public, never an unread one. `up` and `tick` run it.
public_off() {
  _pf=0
  awk -F'\t' '$3 == 1 && $5 != "absent" && $11 == "public" { print $4 "\t" $5 "\t" $2 "\t" $8 "\t" $9 }' "$T/rows.tsv" > "$T/pub.tsv"
  [ ! -s "$T/gov.tsv" ] || [ "$(vis "$GOV_REPO")" != public ] \
    || awk -F'\t' '$5 != "absent" { print $4 "\t" $5 "\t" $2 "\t" $8 "\t" $9 }' "$T/gov.tsv" >> "$T/pub.tsv"
  while IFS="$TAB" read -r c st slug busy rid; do
    pol="$("$DOCKER" inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$c" 2>/dev/null | tr -d ' \r\n' || :)"
    [ "$pol" != no ] || [ "$st" = running ] || continue
    if [ "$APPLY" != 1 ]; then log_note "would stop $c once idle and set its restart policy to no: $slug is public"; continue; fi
    if [ "$pol" != no ]; then
      if "$DOCKER" update --restart no "$c" >/dev/null 2>&1; then logline "$c restart policy set to no: $slug is public"
      else log_fail "$c: docker would not set its restart policy to no"; log_fix "docker update --restart no $c"; _pf=1; fi
    fi
    [ "$st" = running ] || continue
    if [ "$busy" = true ] || ! still_idle "$c" "$slug" "$rid"; then
      logline "$c is running a job, or cannot be told idle: $slug is public, it is stopped once idle"; log_skip "$c: not stopped yet ($slug is public)"
    elif "$DOCKER" stop "$c" >/dev/null 2>&1; then logline "$c stopped: $slug is public"; log_ok "$c stopped ($slug is public)"
    else log_fail "$c would not stop"; log_fix "docker stop $c"; _pf=1; fi
  done < "$T/pub.tsv"
  return "$_pf"
}

live_state() { "$DOCKER" inspect --format '{{.State.Status}}' "$1" 2>/dev/null | tr -d ' \r\n' || :; }   # running, exited, ... now

# limits_up — an ADOPTED runner whose memory cap differs from its explicitly configured value (mem_want) is set to it LIVE,
# docker update with swap 2x (as docker run makes it), never a recreate. A raise goes in even under a job (a cgroup limit
# raised kills nothing); a lowering (or capping an uncapped one) never under a job, nor below what it uses now, both read again just before: refused,
# said, the rest carried on. Governance runners only with --include-governance (and only a limits line names them).
limits_up() {
  _lf=0
  { awk -F'\t' '$3 == 1 && $5 != "absent" && $11 != "hold" { print $4 "\t" $5 "\t" $8 }' "$T/rows.tsv"
    [ "$INCGOV" = 0 ] || awk -F'\t' '$5 != "absent" { print $4 "\t" $5 "\t" $8 }' "$T/gov.tsv"; } > "$T/lim.tsv"
  while IFS="$TAB" read -r c st busy; do
    w="$(mem_want "$c")"; [ -n "$w" ] || continue
    wb="$(bytes "$w")"; h="$(mem_have "$c")"
    case "$h" in ''|*[!0-9]*) log_warn "$c: its memory cap could not be read; left as it is"; continue ;; esac
    [ "$h" != "$wb" ] || continue
    _hs="$(gib "$h")"; [ "$h" != 0 ] || _hs="no cap"
    if [ "$h" = 0 ] || [ "$wb" -lt "$h" ]; then
      # the rows are from the start of the run: up may have started this container since, and a job may have come; look again
      st="$(live_state "$c")"
      case "$st" in '') log_fail "$c: memory $_hs -> $w is a lowering and the container's state could not be read: refused"; log_fix "docker inspect $c"; _lf=1; continue ;; esac
      [ "$st" != running ] || ! "$DOCKER" top "$c" 2>/dev/null | grep -q 'Runner\.Worker' || busy=true
      if [ "$busy" = true ]; then log_fail "$c: memory $_hs -> $w is a lowering and it is running a job: refused"; log_fix "sh $0 up --apply when it is idle"; _lf=1; continue; fi
      if [ "$st" = running ]; then
        u="$(mem_used "$c")"
        case "$u" in ''|*[!0-9]*) log_fail "$c: memory $_hs -> $w is a lowering and what it uses now could not be read: refused"; log_fix "docker stats --no-stream $c"; _lf=1; continue ;; esac
        [ "$wb" -ge "$u" ] || { log_fail "$c: memory $_hs -> $w is below what it uses now ($(gib "$u")): refused"; log_fix "a limits value of at least $(gib "$u") in $CONF, or sh $0 up --apply when it uses less"; _lf=1; continue; }
      fi
    fi
    if [ "$APPLY" != 1 ]; then log_note "would set $c memory $_hs -> $w live (docker update, no recreate)"; continue; fi
    if "$DOCKER" update --memory "$wb" --memory-swap "$((wb * 2))" "$c" >/dev/null 2>&1; then
      logline "$c memory $_hs -> $w (docker update, live$([ "$busy" != true ] || echo ', under a job'))"; log_ok "$c memory $_hs -> $w, live"
    else log_fail "$c: docker update refused memory $w"; log_fix "docker update --memory $wb --memory-swap $((wb * 2)) $c"; _lf=1; fi
  done < "$T/lim.tsv"
  return "$_lf"
}

# still_idle <container> <slug> <rid> — read again right before a `docker rm -f`: the rows were read once at the start, and a
# runner idle then can have taken a job since. Busy on docker, busy on GitHub, or GitHub not answering all say no.
still_idle() {
  if "$DOCKER" top "$1" 2>/dev/null | grep -q 'Runner\.Worker'; then return 1; fi
  [ "$3" != - ] || return 0
  "$GH" api "$(api_base "$2")/actions/runners" > "$T/si.json" 2>/dev/null && jq -e '.runners | type == "array"' "$T/si.json" >/dev/null 2>&1 || return 1
  [ "$(jq -r --argjson i "$3" '[.runners[] | select(.id == $i)][0].busy // false | tostring' "$T/si.json")" = false ]
}

# ── refresh: a container on a stale image is recreated as up makes it, never under a job (harbor#1075) ──
do_refresh() {
  FAILED=0; N=0; _new="$(tag_id)"
  while IFS="$TAB" read -r repo slug w c cstate _i runner busy rid _v verdict; do
    case "$verdict" in hold|public) continue ;; esac
    [ "$w" = 1 ] && [ "$cstate" != absent ] || continue
    ow="$(outdated_why "$c")"
    if ! is_stale "$c"; then
      case "$ow" in '') continue ;; 'setup unread') log_skip "$c: setup unread (docker inspect failed), left as it is"; continue ;; esac
    fi
    if unread "$slug"; then log_skip "$c: $slug: $(refusal visibility-unread)"; continue; fi
    N=$((N + 1)); _old="$(box_id "$c")"
    if [ "$runner" = unknown ]; then log_fail "$c: GitHub did not answer, so it cannot be told whether the runner is busy"; log_fix "gh auth status"; FAILED=1; break; fi
    [ "$busy" != true ] || { log_skip "$c is running a job; left on image $(sid "$_old"), try again when it is idle"; continue; }
    create_ok "$c" "$slug" || { FAILED=1; break; }
    if [ "$APPLY" != 1 ]; then log_note "would recreate $c for $slug: image $(sid "$_old") -> $(sid "$_new") ($IMAGE, $NMOUNTS read-only mounts)"; continue; fi
    still_idle "$c" "$slug" "$rid" || { log_skip "$c took a job since the list was read; left as it is, try again when it is idle"; continue; }
    "$DOCKER" rm -f "$c" >/dev/null 2>&1 || { log_fail "$c would not be removed"; log_fix "docker rm -f $c"; FAILED=1; break; }
    [ "$rid" = - ] || "$GH" api -X DELETE "$(api_base "$slug")/actions/runners/$rid" >/dev/null 2>&1 \
      || log_warn "$c removed, but its registration $rid on $slug is still there; the new one replaces it"
    create "$slug" "$c" || { log_fail "$c was removed and not recreated; the rest are untouched"; log_fix "sh $0 up --apply"; FAILED=1; break; }
    logline "$c refreshed: image $(sid "$_old") -> $(sid "$_new")"
  done < "$T/rows.tsv"
  [ "$N" != 0 ] || log_note "no container is on a stale image or an old setup"
  if [ "$INCGOV" = 1 ] && [ "$FAILED" = 0 ]; then gov_refresh || FAILED=1
  elif [ "$INCGOV" = 0 ] && [ -n "$(awk -F'\t' '$12 == "stale" { print $4; exit }' "$T/gov.tsv")" ]; then
    log_note "$(awk -F'\t' '$12 == "stale" { print $4; exit }' "$T/gov.tsv") (governance) is on an older image too; refresh leaves it unless --include-governance is given"
  fi
  [ "$APPLY" = 1 ] || [ "$N" = 0 ] || log_note "dry run: pass --apply to do it"
  [ "$FAILED" = 0 ]
}
# gov_ref <name> <state> — the values a governance runner is made with, in GOV_MEM/GOV_CPUS: what the container has
# now, or when it is absent what harbor-linux has (harbor-linux-2 is made as harbor-linux is), else the defaults (harbor#1083)
cpus_for_gate() { _cg="$(limit "$1" cpus)"; case "$_cg" in ''|.*|*.*.*|*[!0-9.]*) _cg=1 ;; esac; printf '%s' "$_cg"; }
gov_ref() {
  _rf="$1"; [ "$2" != absent ] || _rf=harbor-linux
  if is_gate "$1"; then   # harbor#1286: a gate runner is small and fixed: cpus 1, memory 2g unless a limits line says otherwise
    GOV_MEM="$(mem_want "$1")"; GOV_MEM="${GOV_MEM:-2g}"; GOV_CPUS="$(cpus_for_gate "$1")"; return 0
  fi
  GOV_MEM="$("$DOCKER" inspect --format '{{.HostConfig.Memory}}' "$_rf" 2>/dev/null || :)"
  case "$GOV_MEM" in ''|0|*[!0-9]*) GOV_MEM=4g ;; *) GOV_MEM="${GOV_MEM}b" ;; esac
  _gl="$(mem_want "$1")"; [ -z "$_gl" ] || GOV_MEM="$_gl"   # a limits line naming it (or `harbor`) wins
  GOV_CPUS="$(awk -F= '{ gsub(/[ \t]/, "") } $1 == "linux_min" { v = $2 } END { print v }' "$CFG/.harbor-ci-governor" 2>/dev/null || :)"
  case "$GOV_CPUS" in ''|.*|*.*.*|*[!0-9.]*) GOV_CPUS=1 ;; esac
}
# up --include-governance: a governance runner that is absent is created, a stopped idle one started; nothing running is touched,
# so no queue check is needed. Each is registered on the governance repo by its own name (harbor-linux-2 is not harbor-linux).
gov_up() {
  _f=0
  while IFS="$TAB" read -r _r _s _w _c gs _i runner busy _id _v _vd gst; do
    case "$gs" in
      absent) create_ok "$_c" "$GOV_REPO" || { _f=1; continue; }
              gov_ref "$_c" "$gs"
              if [ "$APPLY" != 1 ]; then log_note "would create $_c for $GOV_REPO: labels $(labels_for "$_c"), image $IMAGE, cpus $GOV_CPUS, memory $GOV_MEM, events $RUNNER_EVENTS/$_c:/gov-events"; continue; fi
              create "$GOV_REPO" "$_c" || _f=1 ;;
      running) ;;
      *) [ "$busy" = true ] && continue
         slug_ok "$GOV_REPO" "$_c" || { _f=1; continue; }
         if [ "$APPLY" = 1 ]; then
           if "$DOCKER" start "$_c" >/dev/null 2>&1; then logline "$_c started"; log_ok "$_c started"; else log_fail "$_c would not start"; log_fix "docker logs $_c"; _f=1; fi
         else log_note "would start $_c"; fi ;;
    esac
  done < "$T/gov.tsv"
  return "$_f"
}
# A governance runner runs harbor's own required checks, so it is recreated only when stale AND idle AND GitHub shows no queued
# or in-progress run of the governance repo (an idle runner can still be the one a queued check is waiting for).
# It keeps what it has: its memory; --cpus is the governor's idle floor (linux_min), which
# the governor moves live from the next tick; the hooks and the restart policy are what create sets (harbor#1083).
# One row at a time; the first failure stops the rest.
gov_refresh() {
  while IFS="$TAB" read -r _r _s _w _c gs _i runner busy rid _v _vd gst; do gov_refresh_one || return 1; done < "$T/gov.tsv"
}
gov_refresh_one() {
  # an absent runner (say, after a create that failed) is made again the same way, with the defaults for what it cannot read
  if [ "$gst" != stale ] && [ "$gs" != absent ] && ! is_outdated "$_c"; then
    if [ "$(outdated_why "$_c")" = 'setup unread' ]; then log_skip "$_c: setup unread (docker inspect failed), left as it is"
    else log_note "$_c is on the current image and setup"; fi
    return 0
  fi
  if [ "$runner" = unknown ]; then log_fail "$_c: GitHub did not answer, so it cannot be told whether the runner is busy"; log_fix "gh auth status"; return 1; fi
  [ "$busy" != true ] || { log_skip "$_c is running a job; left as it is"; return 0; }
  _q=0
  for _st in queued in_progress; do
    "$GH" api "repos/$GOV_REPO/actions/runs?status=$_st&per_page=1" > "$T/q.json" 2>/dev/null && jq -e '.workflow_runs | type == "array"' "$T/q.json" >/dev/null 2>&1 \
      || { log_fail "$_c: GitHub did not answer for the $_st runs of $GOV_REPO, so it cannot be told its checks are idle"; log_fix "gh auth status"; return 1; }
    _q=$((_q + $(jq '.workflow_runs | length' "$T/q.json")))
  done
  [ "$_q" = 0 ] || { log_skip "$_c: $GOV_REPO has queued or in-progress runs; left as it is, try again when they are done"; return 0; }
  create_ok "$_c" "$GOV_REPO" || return 1
  _old="$(box_id "$_c")"; _new="$(tag_id)"
  gov_ref "$_c" "$gs"
  if [ "$APPLY" != 1 ]; then
    log_note "would recreate $_c for $GOV_REPO: image $(sid "$_old") -> $(sid "$_new"), cpus $GOV_CPUS, memory $GOV_MEM, events $RUNNER_EVENTS/$_c:/gov-events"; return 0
  fi
  [ "$gs" = absent ] || still_idle "$_c" "$GOV_REPO" "$rid" || { log_skip "$_c took a job since the list was read; left as it is"; return 0; }
  [ "$gs" = absent ] || "$DOCKER" rm -f "$_c" >/dev/null 2>&1 || { log_fail "$_c would not be removed"; log_fix "docker rm -f $_c"; return 1; }
  [ "$rid" = - ] || "$GH" api -X DELETE "$(api_base "$GOV_REPO")/actions/runners/$rid" >/dev/null 2>&1 \
    || log_warn "$_c removed, but its registration $rid on $GOV_REPO is still there; the new one replaces it"
  create "$GOV_REPO" "$_c" || { log_fail "$_c was removed and not recreated: harbor's own checks have no runner"; log_fix "sh $0 refresh --apply --include-governance (it is made again when absent)"; return 1; }
  logline "$_c refreshed (governance): image $(sid "$_old") -> $(sid "$_new")"
}

# ── down: the container and its registration, never under a running job ───────────────────────
do_down() {
  c="$TARGET-linux"; slug="$OWNER/$TARGET"
  load_fleet; _m="$(awk -F'\t' -v r="$TARGET" '$1 == r { print $2 "\t" $4; exit }' "$T/desired.tsv")"
  if [ -n "$_m" ]; then slug="${_m%%"$TAB"*}"; c="${_m#*"$TAB"}"
  else   # an org runner above `runners N` (N was lowered): <org>-K is <org>-linux-K, registered at the org
    for _o in $ORGS; do case "$TARGET" in "$(orgrow "$_o")"-[2-9]) c="$(orgrow "$_o")-linux-${TARGET##*-}"; slug="$_o" ;; esac; done
  fi
  "$DOCKER" ps -a --format '{{.Names}} {{.Image}} {{.State}}' > "$T/ps.txt" 2>/dev/null || { log_fail "docker did not answer"; log_fix "colima status"; exit 2; }
  have=0; awk -v n="$c" '$1 == n { f = 1 } END { exit !f }' "$T/ps.txt" && have=1
  "$GH" api "$(api_base "$slug")/actions/runners" > "$T/r.json" 2>/dev/null && jq -e '.runners | type == "array"' "$T/r.json" >/dev/null 2>&1 \
    || { log_fail "$c: GitHub did not answer, so it cannot be told whether the runner is busy"; log_fix "gh auth status"; return 1; }
  set -- $(jq -r --arg n "$c" '[.runners[] | select(.name == $n)][0] // empty | [.id, (.busy | tostring)] | @tsv' "$T/r.json")
  rid=""; busy=false; [ "$#" -ge 2 ] && { rid="$1"; busy="$2"; }
  [ "$have" = 1 ] && "$DOCKER" top "$c" 2>/dev/null | grep -q 'Runner\.Worker' && busy=true
  [ "$have" = 1 ] || [ -n "$rid" ] || { log_skip "$c: no container and no registration, nothing to remove"; return 0; }
  [ "$busy" = false ] || { log_fail "$c is running a job; nothing was removed"; log_fix "wait for it to finish: sh $0 list"; return 1; }
  if [ "$APPLY" != 1 ]; then
    log_note "would remove $c$([ -n "$rid" ] && echo " and its registration $rid on $slug")"; log_note "dry run: pass --apply to do it"; return 0
  fi
  [ "$have" = 0 ] || "$DOCKER" rm -f "$c" >/dev/null 2>&1 || { log_fail "$c would not be removed"; log_fix "docker rm -f $c"; return 1; }
  [ -z "$rid" ] || "$GH" api -X DELETE "$(api_base "$slug")/actions/runners/$rid" >/dev/null 2>&1 \
    || { log_warn "$c removed, but its registration $rid on $slug is still there"; log_fix "gh api -X DELETE $(api_base "$slug")/actions/runners/$rid"; }
  logline "$c removed ($slug)"; log_ok "$c removed"
}

# ── power: Colima and the runners by hand (operator decision 2026-12-05) ─────────────────────────
# Measured the same day: the VM took 114% CPU right after boot, ten runner containers (restart unless-stopped) starting with it, one already in
# a mutation job. Nothing starts them at login now; `down` stops runner containers FIRST (a stopped container stays stopped when the VM comes
# back, whoever starts the VM) and then the VM, `up --apply` starts the VM and every runner `down` stopped. The stamp is that decision: it names
# the containers, `tick` shrinks to standby while it stands (ci-runners-watch-lib.sh), and `up` removes it once everything it names is back.
COLIMA="${HARBOR_CI_COLIMA:-colima}"
OFF_STAMP="$CACHE_DIR/ci-runners-off.stamp"
AUTOSTART="${HARBOR_CI_AUTOSTART_PLIST:-$HOME/Library/LaunchAgents/sh.brew.colima.plist}"   # Homebrew's login job: `colima start -f`, KeepAlive
runner_name() { case "$1" in *-linux|*-linux-[0-9]|harbor-gate|harbor-gate-[0-9]) return 0 ;; esac; return 1; }
# the login job brings Colima back at every login, and back again after `colima stop` (KeepAlive): said, never removed from here
autostart_warn() {
  [ -f "$AUTOSTART" ] || return 0
  log_warn "Colima still starts at login, and again when stopped: $AUTOSTART is installed, so the runners are not manual yet"
  log_fix "brew services stop colima   # removes the login job; look first that no runner is running a job: sh $0 down"
}
stamp_names() { awk '$1 == "stopped" { print $2 }' "$OFF_STAMP" 2>/dev/null || :; }
# _off_write <file of names> — the stamp: when, which containers were stopped, and the repos whose queue the standby tick reads (when the fleet is readable)
_off_write() {
  rm -f "$T/ss"; if (load_fleet) >/dev/null 2>&1; then standby_slugs; fi
  { printf 'at %s\n' "$NOW"; while read -r _c; do printf 'stopped %s\n' "$_c"; done < "$1"
    [ ! -s "$T/ss" ] || while read -r _c; do printf 'repo %s\n' "$_c"; done < "$T/ss"; } > "$OFF_STAMP.$$" && mv -f "$OFF_STAMP.$$" "$OFF_STAMP" \
    || { rm -f "$OFF_STAMP.$$"; log_warn "could not write $OFF_STAMP"; }
}

# power_on — `up` when docker does not answer: start Colima (a dry run says so and stops there: no container list to read yet), and bring back the
# governance and gate runners too when the box was switched off. 0 ready, 1 Colima would not start.
power_on() {
  if "$DOCKER" ps -q >/dev/null 2>&1; then [ ! -f "$OFF_STAMP" ] || INCGOV=1; return 0; fi
  INCGOV=1
  # shellcheck disable=SC2034 # POWER_SKIP: read by ci-runners.sh
  if [ "$APPLY" != 1 ]; then log_note "docker does not answer: would start Colima ($COLIMA start), then every runner"; log_note "dry run: pass --apply to do it"; POWER_SKIP=1; return 0; fi
  _nm=""; [ ! -r "$NET_MODE" ] || read -r _ne _nm _nw < "$NET_MODE" 2>/dev/null || :
  [ "$_nm" != metered ] || log_warn "the network is metered: every job downloads its toolchain again, over mobile data"
  log_note "starting Colima"
  "$COLIMA" start > "$T/colima.out" 2>&1 || { log_fail "$COLIMA start failed: $(tail -n 1 "$T/colima.out")"; log_fix "$COLIMA status; $COLIMA start"; return 1; }
  "$DOCKER" ps -q >/dev/null 2>&1 || { log_fail "Colima started and docker still does not answer"; log_fix "$COLIMA status; docker context ls"; return 1; }
  logline "Colima started by hand"; log_ok "Colima started"
}
# restart_stamped — after `up --apply`: every container the stamp names that is still stopped is started (an extra the fleet does not list is
# never created by up, only by the operator), then the stamp goes. A dry run changes nothing.
restart_stamped() {
  [ -f "$OFF_STAMP" ] || return 0
  if [ "$APPLY" != 1 ]; then log_note "the runners were switched off by hand ($(stamp_names | tr '\n' ' ')): up --apply brings them back"; return 0; fi
  _rf=0
  for _c in $(stamp_names); do
    _st="$(live_state "$_c")"
    case "$_st" in running) continue ;; esac
    case "$(box_vis "$_c")" in
      public) log_skip "$_c: its repo is public, not started"; continue ;;
      unread) log_skip "$_c: its repo's visibility is unread, not started; the manual-off stamp stays"; _rf=1; continue ;;
    esac
    if [ -z "$_st" ]; then   # unreadable, or gone: only a docker that lists its containers without it says gone
      if "$DOCKER" ps -a --format '{{.Names}}' > "$T/pa.txt" 2>/dev/null && ! awk -v n="$_c" '$1 == n { f = 1 } END { exit !f }' "$T/pa.txt"; then
        log_note "$_c is gone (removed since), nothing to start"; continue
      fi
      log_fail "$_c: its state could not be read, so it is not known to be running"; log_fix "docker inspect $_c; docker start $_c"; _rf=1; continue
    fi
    if start_box "$_c"; then logline "$_c started"; log_ok "$_c started"; else log_fail "$_c would not start"; log_fix "docker logs $_c"; _rf=1; fi
  done
  [ "$_rf" = 0 ] || return 1
  rm -f "$OFF_STAMP"; logline "runners back on (switched off by hand earlier)"; log_ok "the runners are back; the manual-off stamp is cleared"
}

# do_down_all — `down` with no name: every running runner container is stopped, then Colima, unless a job is running (--force ends it).
# One docker read; GitHub is not asked, so it works with no network. A container whose process list cannot be read counts as running a job.
do_down_all() {
  FAILED=0
  if ! "$DOCKER" ps -a --format '{{.Names}} {{.Image}} {{.State}}' > "$T/ps.txt" 2>/dev/null; then
    # a docker that does not answer is not a VM that is off: only colima's own "is not running" says so; anything else is unknown, and no stamp
    "$COLIMA" status > "$T/cs.out" 2>&1 && _cs=0 || _cs=$?
    if [ "$_cs" = 0 ] || ! grep -qi 'is not running' "$T/cs.out"; then
      log_fail "docker does not answer and Colima is not known to be down ($COLIMA status: $(tail -n 1 "$T/cs.out" | cut -c1-120)); nothing was stopped, no stamp left"
      log_fix "$COLIMA status; docker ps"; return 1
    fi
    log_note "Colima is not running: nothing to stop"
    [ "$APPLY" = 1 ] || { log_note "dry run: pass --apply to leave the stamp"; return 0; }
    : > "$T/dn.done"; _off_write "$T/dn.done"; log_ok "stamp left: ticks stay light until sh $0 up --apply"; autostart_warn; return 0
  fi
  : > "$T/dn.run"; : > "$T/dn.busy"; : > "$T/dn.other"
  while read -r c _i st; do
    [ "$st" = running ] || continue
    runner_name "$c" || { echo "$c" >> "$T/dn.other"; continue; }
    echo "$c" >> "$T/dn.run"
    if "$DOCKER" top "$c" > "$T/dn.top" 2>/dev/null; then
      ! grep -q 'Runner\.Worker' "$T/dn.top" || echo "$c" >> "$T/dn.busy"
    else echo "$c (process list unread)" >> "$T/dn.busy"; fi
  done < "$T/ps.txt"
  if [ -s "$T/dn.busy" ] && [ "$FORCE" = 0 ]; then
    log_fail "running a job: $(tr '\n' ',' < "$T/dn.busy" | sed 's/,$//; s/,/, /g'); nothing was stopped"
    log_fix "wait and look again: sh $0 down; or end the job: sh $0 down --apply --force"; return 1
  fi
  [ ! -s "$T/dn.busy" ] || log_warn "--force: ending the job of $(tr '\n' ',' < "$T/dn.busy" | sed 's/,$//; s/,/, /g')"
  _n="$(wc -l < "$T/dn.run" | tr -d ' ')"
  if [ -s "$T/dn.other" ]; then _vm=other; else _vm=stop; fi
  if [ "$APPLY" != 1 ]; then
    log_note "would stop $_n runner container(s): $(tr '\n' ' ' < "$T/dn.run")"
    if [ "$_vm" = stop ]; then log_note "then stop Colima"; else log_note "Colima stays up: it also runs $(tr '\n' ' ' < "$T/dn.other")"; fi
    log_note "dry run: pass --apply to do it"; autostart_warn; return 0
  fi
  : > "$T/dn.done"
  while read -r c; do
    if "$DOCKER" stop "$c" >/dev/null 2>&1; then echo "$c" >> "$T/dn.done"; logline "$c stopped (runners off by hand)"; else log_fail "$c would not stop"; log_fix "docker stop $c"; FAILED=1; fi
  done < "$T/dn.run"
  _off_write "$T/dn.done"
  log_ok "$(wc -l < "$T/dn.done" | tr -d ' ') of $_n runner container(s) stopped"
  if [ "$FAILED" != 0 ]; then log_skip "Colima left up: a runner did not stop"
  elif [ "$_vm" = other ]; then log_skip "Colima left up: it also runs $(tr '\n' ' ' < "$T/dn.other")(stop them, then $COLIMA stop)"
  elif "$COLIMA" stop >/dev/null 2>&1; then logline "Colima stopped (runners off by hand)"; log_ok "Colima stopped"
  else log_fail "$COLIMA stop failed"; log_fix "$COLIMA stop"; FAILED=1; fi
  log_note "start again with sh $0 up --apply, or harbor runners up --apply; queued CI waits until then, tick will say so"
  autostart_warn
  [ "$FAILED" = 0 ]
}


# ── tidy: what a runner container leaves behind, weekly (check ci.runner-tidy, harbor#1060, operator decision 2026-11-23) ──
# Measured that day: the VM's data disk held 99 GB, a trim returned 74. Always safe: staging, old versions, old diag logs, an over-cap json log;
# only an idle runner (read inside it, before each directory) loses caches, never on a metered network. Why and what: docs/reference/check-rows/ci-runner-tidy.txt
DATADISK="${HARBOR_CI_DATADISK:-$HOME/.colima/_lima/_disks/colima/datadisk}"
TIDY_STAMP="$CACHE_DIR/ci-runner-tidy.stamp"
NET_MODE="${HARBOR_STATUS_DIR:-$HOME/.local/state/harbor}/net/mode"   # status-network.sh's file: `epoch metered|unmetered why`
tidyline() { printf '[check:ci.runner-tidy] %s %s\n' "$(iso "$NOW")" "$1" >> "$LOG" 2>/dev/null || :; }   # one line a run, under its own id
dfmt() { date -r "$2" "+$1" 2>/dev/null || date -d "@$2" "+$1"; }    # BSD, then GNU
# tidy_due — NOW is past the latest Sunday 04:00 (local) and no completed run is as new as that. With no stamp at all (a first
# install, or a box that never ran it) the stamp is seeded with NOW and the answer is no: the first run is the next Sunday's, never a surprise on a weekday.
tidy_due() {
  [ -r "$TIDY_STAMP" ] || { printf '%s\n' "$NOW" > "$TIDY_STAMP"; return 1; }
  _dw="$(dfmt %u "$NOW")"; _h="$(dfmt %H "$NOW")"; _m="$(dfmt %M "$NOW")"; _s="$(dfmt %S "$NOW")"
  _want=$(( NOW - (_dw % 7) * 86400 - (${_h#0} * 3600 + ${_m#0} * 60 + ${_s#0}) + 4 * 3600 ))
  [ "$_want" -le "$NOW" ] || _want=$((_want - 7 * 86400))
  _st=0; [ ! -r "$TIDY_STAMP" ] || read -r _st < "$TIDY_STAMP" 2>/dev/null || :
  case "$_st" in ''|*[!0-9]*) _st=0 ;; esac
  [ "$_st" -lt "$_want" ]
}
# the script that runs INSIDE one container (docker exec -i <c> sh -s -- apply|dry caches|nocaches); RUNNER_HOME is for tests
tidy_script() {
  cat > "$T/tidy-inner.sh" <<'INNER'
R="${RUNNER_HOME:-/home/${RUNNER_USER:-runner}}"; DRY=0; [ "${1:-}" != dry ] || DRY=1; CACHES=0; [ "${2:-}" != caches ] || CACHES=1
[ -d "$R" ] || { echo "tidy none no-home"; exit 0; }
act() { [ "$DRY" = 1 ] || rm -rf "$@"; }
busy() { ps -eo comm= | grep -qx Runner.Worker; }
b="$(readlink -f "$R/bin" 2>/dev/null)"; e="$(readlink -f "$R/externals" 2>/dev/null)"; b="${b##*/}"; e="${e##*/}"
case "$b:$e" in bin.*:externals.*) ;; *) echo "tidy none no-live-symlinks"; exit 0 ;; esac
v=0
for d in "$R"/bin.* "$R"/externals.*; do
  [ -d "$d" ] || continue
  [ "${d##*/}" != "$b" ] && [ "${d##*/}" != "$e" ] || continue
  act "$d"; v=$((v + 1))
done
u=0
for p in "$R/_work/_update" "$R/_work/_update.sh"; do
  [ -e "$p" ] || continue
  # staging touched in the last 10 minutes may be a self-update in flight
  if [ -n "$(find "$p" -mmin -10 2>/dev/null | head -n 1)" ]; then continue; fi
  act "$p"; u=$((u + 1))
done
t="${TMPDIR:-/tmp}/tidy.$$"; f=0
find "$R/_diag" -type f -name '*.log' -mmin +4320 > "$t" 2>/dev/null
while IFS= read -r l; do act "$l"; f=$((f + 1)); done < "$t"
rm -f "$t"
c=off
if [ "$CACHES" = 1 ]; then
  c=0
  for d in "$R/.cache" "$R/.npm" "$R/_work/_tool" "$R/.bun/install/cache"; do
    [ -e "$d" ] || continue
    if busy; then c=busy; break; fi
    act "$d"; c=$((c + 1))
  done
fi
echo "tidy update=$u versions=$v diag=$f caches=$c"
INNER
}
# tidy_log <container> — its json log, in the VM, truncated when over the cap it is created with
tidy_log() {
  _lp="$("$DOCKER" inspect --format '{{.LogPath}}' "$1" 2>/dev/null | tr -d '\r\n')" || _lp=""
  case "$_lp" in
    *[!A-Za-z0-9/._-]*|*..*) _lp="" ;;
    /var/lib/docker/containers/*/*-json.log) ;;
    *) _lp="" ;;
  esac
  [ -n "$_lp" ] || { log_note "$1: no json log path to read"; return 0; }
  _sz="$("$COLIMA" ssh -- sudo stat -c %s "$_lp" 2>/dev/null </dev/null | tr -d ' \r\n')" || _sz=""
  case "$_sz" in ''|*[!0-9]*) log_warn "$1: its json log size could not be read through $COLIMA"; return 0 ;; esac
  _cap="$(bytes "$LOGSIZE")"
  [ "$_sz" -gt "$_cap" ] || return 0
  if [ "$APPLY" != 1 ]; then log_note "would truncate $1's json log: $((_sz / 1048576)) MB over the $LOGSIZE cap"; return 0; fi
  if "$COLIMA" ssh -- sudo truncate -s 0 "$_lp" >/dev/null 2>&1 </dev/null; then
    LOGFREED=$((LOGFREED + _sz / 1048576)); log_ok "$1: json log truncated, $((_sz / 1048576)) MB"
  else log_fail "$1: its json log would not be truncated"; log_fix "$COLIMA ssh -- sudo truncate -s 0 $_lp"; return 1; fi
}
tidy_one() { # <container>
  _mode=apply; [ "$APPLY" = 1 ] || _mode=dry
  _out="$(DEXEC_SEC=600 dexec -i "$1" sh -s -- "$_mode" "$TIDY_CACHES" < "$T/tidy-inner.sh" 2>/dev/null)" \
    || { log_fail "$1: the tidy script did not run in it"; log_fix "docker exec $1 ls $RUNNER_HOME"; return 1; }
  _res="$(printf '%s\n' "$_out" | awk '$1 == "tidy" { l = $0 } END { print l }')"
  [ -n "$_res" ] || { log_fail "$1: the tidy script answered nothing"; log_fix "docker exec $1 ls $RUNNER_HOME"; return 1; }
  case "$_res" in *busy*) log_skip "$1 is running a job: ${_res#tidy }" ;; *) log_ok "$1: $([ "$APPLY" = 1 ] || printf 'would remove, ')${_res#tidy }" ;; esac
  tidy_log "$1"
}
do_tidy() {
  FAILED=0; LOGFREED=0
  if [ "$IFDUE" = 1 ] && ! tidy_due; then return 0; fi
  "$DOCKER" ps -a --format '{{.Names}} {{.Image}} {{.State}}' > "$T/ps.txt" 2>/dev/null || { log_fail "docker did not answer"; log_fix "colima status"; return 1; }
  if [ "$APPLY" = 1 ]; then   # one run at a time: a hand-typed tidy beside the tick's
    _lk="$CACHE_DIR/ci-runner-tidy.lock"
    if ! ( set -C; echo $$ > "$_lk" ) 2>/dev/null; then
      _hp="$(head -c 32 "$_lk" 2>/dev/null || :)"; case "$_hp" in ''|*[!0-9]*) _hp="" ;; esac
      if [ -n "$_hp" ] && kill -0 "$_hp" 2>/dev/null; then log_skip "another tidy is running (pid $_hp)"; return 0; fi
      rm -f "$_lk"; ( set -C; echo $$ > "$_lk" ) 2>/dev/null || return 0
    fi
    trap 'rm -f "$_lk"; rm -rf "$T"' EXIT INT TERM
  fi
  TIDY_CACHES=caches
  _nm=""; [ ! -r "$NET_MODE" ] || read -r _ne _nm _nw < "$NET_MODE" 2>/dev/null || :
  if [ "$_nm" = metered ]; then TIDY_CACHES=nocaches; log_skip "the network is metered: caches are left, a cache removed is a download again"; fi
  tidy_script
  _b="$(du -sk "$DATADISK" 2>/dev/null | awk '{ print $1 }')" || _b=""
  N=0
  while read -r c _i st; do
    case "$c" in *-linux|*-linux-[0-9]|harbor-gate|harbor-gate-[0-9]) ;; *) continue ;; esac
    [ "$st" = running ] || { log_skip "$c is $st"; continue; }
    N=$((N + 1)); tidy_one "$c" || FAILED=1
  done < "$T/ps.txt"
  [ "$N" != 0 ] || log_note "no runner container is running"
  if [ "$APPLY" != 1 ]; then log_note "dry run: pass --apply to do it (it ends with fstrim in the VM)"; return "$FAILED"; fi
  if _ft="$("$COLIMA" ssh -- sudo fstrim -v /var/lib/docker 2>&1 </dev/null)"; then log_ok "VM trimmed: ${_ft:-done}"
  else log_fail "fstrim in the VM failed, so the Mac keeps what was deleted: ${_ft:-no output}"; log_fix "$COLIMA ssh -- sudo fstrim -v /var/lib/docker"; FAILED=1; fi
  _a="$(du -sk "$DATADISK" 2>/dev/null | awk '{ print $1 }')" || _a=""
  case "$_b:$_a" in
    *[!0-9:]*|:*|*:) _m="unmeasured (no datadisk at $DATADISK)" ;;
    *) _m="$(( (_b - _a) / 1024 )) MB freed on the Mac (datadisk $((_b / 1024)) -> $((_a / 1024)) MB)" ;;
  esac
  tidyline "$N runners, $LOGFREED MB of json logs truncated, $_m$([ "$TIDY_CACHES" = caches ] || echo ', caches left (metered)')"
  log_ok "$_m"
  printf '%s\n' "$NOW" > "$TIDY_STAMP"
  return "$FAILED"
}
