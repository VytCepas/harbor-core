#!/usr/bin/env sh
# O-18i..t (harbor#1249): the wrapper runs a step again that a full machine spoiled, and only then. Split from
# ledger.test.sh when that file passed the 500-line budget; the sink setup below is the same lines as there.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/fixture.sh"

t_section "O-18i..t (harbor#1249): what the wrapper retries, and what it denies at once"
OHOST="$(. "$SRC/library-admission.sh" 2>/dev/null; floor_host_token)"
ODIR="$CFG/MEMORY/OBSERVABILITY/$OHOST"
OSINK="$ODIR/guard-decisions.jsonl"
orec()  { [ -f "$OSINK" ] && wc -l < "$OSINK" | tr -d ' ' || echo 0; }
olast() { tail -1 "$OSINK" 2>/dev/null; }
oopen()  { chmod 0700 "$ODIR" 2>/dev/null || :; }   # the 0500 host dir, opened for bookkeeping only
oclose() { chmod 0500 "$ODIR" 2>/dev/null || :; }
otrunc() { oopen; : > "$OSINK" 2>/dev/null || :; oclose; }
CLAUDE_CONFIG_DIR="$CFG" sh "$CFG/bin/admission-observe.sh" </dev/null >/dev/null 2>&1
t_exit "O-18 the SessionStart writer created the sink" 0 test -f "$OSINK"
_eg="$CFG/bin/eintr-guard.sh"; _ec="$TMP/eintr-count"
_E='library-admission.sh: line 1: printf: write error: Interrupted system call'
# O-18i..q (harbor#1249): a step that a full machine spoiled is run again only where the whole payload is still there.
# The wrapper copy reads through stubs; each stub counts its runs. Under sh and, where there is one, dash.
_wc="$CFG/bin/wrapper-copy.sh"; _cs="$TMP/cat-stub"; _ms="$TMP/mktemp-stub"; _pp="$TMP/ppids"
sed -e "s|^_cat=/bin/cat;|_cat=$_cs;|" -e "s|exec /usr/bin/mktemp|exec $_ms|" -e "s|_ef=\"\$(/usr/bin/mktemp|_ef=\"\$($_ms|" \
  "$SRC/admission-hook.sh" > "$_wc"
printf '#!/bin/sh\necho "mktemp $PPID" >> "%s"\nexec "$(command -v mktemp)" "$@"\n' "$_pp" > "$_ms"; chmod 0755 "$_ms"
_wt="$CFG/bin/wrapper-no-tmp.sh"; sed "s|/usr/bin/mktemp|$TMP/no-mktemp/mktemp|g" "$SRC/admission-hook.sh" > "$_wt"
mkdir -p "$TMP/no-mktemp"; printf '#!/bin/sh\nexit 1\n' > "$TMP/no-mktemp/mktemp"; chmod 0755 "$TMP/no-mktemp/mktemp"
cat_stub() { # <what the first $2 reads of stdin do> <how many>; later reads, and a read of a file, are a real cat
  printf '#!/bin/sh\n[ $# -eq 0 ] || { echo "file $PPID" >> "%s"; exec /bin/cat "$@"; }\necho "cat $PPID" >> "%s"\n[ "$(grep -c ^cat "%s")" -gt %s ] || { %s; }\nexec /bin/cat\n' \
    "$_pp" "$_pp" "$_pp" "$2" "$1" > "$_cs"; chmod 0755 "$_cs"
}
_ok="$(bash_j 'git status')"
wc_run() { # <payload> -> "<rc> <reads of stdin>"
  otrunc; : > "$_pp"; printf '%s' "$1" > "$TMP/wc.in"
  CLAUDE_CONFIG_DIR="$CFG" "$_wsh" "$_wc" "$CFG/bin/admission-bash.sh" < "$TMP/wc.in" >/dev/null 2>&1
  echo "$? $(grep -c ^cat "$_pp")"
}
gd_stub() { # <guard file> <first rc> <stderr> <how many runs fail> <final rc>
  printf '#!/bin/sh\necho run >> "%s"\nif [ "$(grep -c . "%s")" -le %s ]; then [ -z "%s" ] || echo "%s" >&2; exit %s; fi\nexit %s\n' \
    "$_ec" "$_ec" "$4" "$3" "$3" "$2" "$5" > "$1"; chmod 0755 "$1"
}
gd_run() { # <guard file> [wrapper] -> "<rc> <guard runs>"
  otrunc; : > "$_ec"
  printf '%s' "$_ok" | CLAUDE_CONFIG_DIR="$CFG" "$_wsh" "${2:-$CFG/bin/admission-hook.sh}" "$1" >/dev/null 2>&1
  echo "$? $(grep -c . "$_ec")"
}
_F='g.sh: fork: Resource temporarily unavailable'; _bg="$CFG/bin/binary-guard"
for _wsh in sh dash; do
  command -v "$_wsh" >/dev/null 2>&1 || { echo "  SKIP: O-18i..q under $_wsh — not on this host"; continue; }
  cat_stub : 0; : > "$_pp"
  # The shell prints its own pid, then becomes the wrapper: a second fork would put another pid between it and the child.
  _wp="$(printf '%s' "$_ok" | CLAUDE_CONFIG_DIR="$CFG" sh -c 'echo $$; exec "$@" >/dev/null 2>&1' _ "$_wsh" "$_wc" "$CFG/bin/admission-bash.sh")"
  t_eq "O-18i $_wsh: cat has no second fork that can fail"    "cat $_wp"    "$(grep '^cat' "$_pp")"
  t_eq "O-18i $_wsh: nor has the read of the guard's stderr"  "file $_wp"   "$(grep '^file' "$_pp")"
  t_eq "O-18i $_wsh: mktemp has no second fork that can fail" "mktemp $_wp" "$(grep '^mktemp' "$_pp")"
  for _rc in 126 127; do
    cat_stub "exit $_rc" 1
    t_eq "O-18j $_wsh: a cat that did not start ($_rc) is retried and the call allowed" "0 2" "$(wc_run "$_ok")"
    t_eq "O-18j $_wsh: ...with no wrapper record" 0 "$(grep -c '"g":"wrapper"' "$OSINK")"
    t_eq "O-18j $_wsh: ...and a call the guard refuses is still refused after the retry" "2 2" "$(wc_run "$CATA")"
    t_has "O-18j $_wsh: ...by the guard, not the wrapper" "$(olast)" '"g":"bash","d":"block"'
  done
  cat_stub 'exit 126' 9
  t_eq "O-18k $_wsh: a cat that never starts is denied after two retries" "2 3" "$(wc_run "$_ok")"
  t_has "O-18k $_wsh: ...as wrapper-no-input" "$(olast)" '"r":"wrapper-no-input"'
  # stdin holds a call the guard refuses, then a harmless one. The stub eats the first: a retry would judge only the rest.
  for _how in 'read -r _x; exit 1' 'read -r _x; kill -9 $$' 'read -r _x; exit 128'; do
    cat_stub "$_how" 1
    t_eq "O-18l $_wsh: a cat that may have read part is denied, never retried ($_how)" "2 1" "$(wc_run "$CATA
$_ok")"
    t_has "O-18l $_wsh: ...as wrapper-no-input" "$(olast)" '"r":"wrapper-no-input"'
  done
  cat_stub 'read -r _x; echo part; exit 126' 1
  t_eq "O-18m $_wsh: a 126 that did hand over bytes is denied, never retried" "2 1" "$(wc_run "$CATA
$_ok")"
  cat_stub 'read -r _x; printf "%s" "$_x"; exit 1' 1
  t_eq "O-18m $_wsh: a whole object from a cat that failed is denied, never judged" "2 1" "$(wc_run "$_ok
$CATA")"
  t_has "O-18m $_wsh: ...as wrapper-no-input" "$(olast)" '"r":"wrapper-no-input"'

  for _final in 0 2; do
    gd_stub "$_eg" 0 "$_F" 1 "$_final"
    t_eq "O-18n $_wsh: an allow after a failed fork is re-run and the second verdict ($_final) holds" "$_final 2" "$(gd_run "$_eg")"
    gd_stub "$_eg" 128 '' 1 "$_final"
    t_eq "O-18n $_wsh: an exit 128 is re-run and the second verdict ($_final) holds" "$_final 2" "$(gd_run "$_eg")"
  done
  t_eq "O-18n $_wsh: a recovered run takes no ledger record" 0 "$(orec)"
  gd_stub "$_eg" 1 'g.sh: /tmp/y: Too many open files' 1 0
  t_eq "O-18n $_wsh: an exit 1 for want of descriptors is re-run" "0 2" "$(gd_run "$_eg")"
  gd_stub "$_eg" 0 "$_F" 9 0
  t_eq "O-18o $_wsh: an allow that never comes clean is denied after two retries" "2 3" "$(gd_run "$_eg")"
  t_has "O-18o $_wsh: ...as wrapper-resource-fail" "$(olast)" '"r":"wrapper-resource-fail-eintr-guard"'
  gd_stub "$_eg" 128 '' 9 0
  t_eq "O-18o $_wsh: an exit 128 that stays is denied after two retries" "2 3" "$(gd_run "$_eg")"
  t_has "O-18o $_wsh: ...as wrapper-no-verdict" "$(olast)" '"r":"wrapper-no-verdict-eintr-guard-128"'
  # A guard's stderr that cannot be read may hold a fork failure: its 0 is no verdict.
  printf '#!/bin/sh\n[ $# -eq 0 ] || exit 1\nexec /bin/cat\n' > "$_cs"; gd_stub "$_eg" 0 '' 0 0
  t_eq "O-18s $_wsh: an allow whose stderr cannot be read is denied after two retries" "2 3" "$(gd_run "$_eg" "$_wc")"
  t_has "O-18s $_wsh: ...as wrapper-resource-fail" "$(olast)" '"r":"wrapper-resource-fail-eintr-guard"'
  t_eq "O-18t $_wsh: with no temp file for that stderr the call is denied and no guard runs" "2 0" "$(PATH="$TMP/no-mktemp:$PATH" gd_run "$_eg" "$_wt")"
  t_has "O-18t $_wsh: ...as wrapper-no-tmp" "$(olast)" '"r":"wrapper-no-tmp"'
  gd_stub "$_eg" 2 "$_F" 1 0
  t_eq "O-18p $_wsh: a guard's 2 is a verdict whatever its stderr says: one run" "2 1" "$(gd_run "$_eg")"
  gd_stub "$_eg" 137 '' 1 0
  t_eq "O-18p $_wsh: a killed guard is denied with no retry" "2 1" "$(gd_run "$_eg")"
  gd_stub "$_bg" 128 '' 1 0
  t_eq "O-18q $_wsh: a binary guard that could not be forked is re-run" "0 2" "$(gd_run "$_bg")"
  gd_stub "$_bg" 1 "$_E" 1 0
  t_eq "O-18q $_wsh: a binary guard's exit 1 with the sh-only text is not" "2 1" "$(gd_run "$_bg")"
  # O-18r: an advisory hook is not pure. annotate-web marks the context as labelled, prints, and a second run then prints nothing.
  adv_stub() { # <runs that fail with no output> <rc of the run that prints> <its stderr>
    printf '#!/bin/sh\necho run >> "%s"; n="$(grep -c . "%s")"\n[ "$n" -gt %s ] || { echo "%s" >&2; exit 0; }\n[ "$n" -eq %s ] || exit 0\necho label-$n\n[ -z "%s" ] || echo "%s" >&2\nexit %s\n' \
      "$_ec" "$_ec" "$1" "$_F" "$(($1 + 1))" "$3" "$3" "$2" > "$_eg"
  }
  adv_run() { # [flag] -> "<rc> <guard runs> <stdout>"
    otrunc; : > "$_ec"
    _ao="$(printf '%s' "$_ok" | CLAUDE_CONFIG_DIR="$CFG" "$_wsh" "$CFG/bin/admission-hook.sh" ${1:+"$1"} "$_eg" 2>/dev/null)"
    echo "$? $(grep -c . "$_ec") $_ao"
  }
  adv_stub 0 0 "$_F"
  t_eq "O-18r $_wsh: a spoiled advisory run that printed is delivered, not repeated" "0 1 label-1" "$(adv_run --advisory)"
  t_has "O-18r $_wsh: ...and recorded" "$(olast)" '"r":"wrapper-resource-fail-eintr-guard"'
  t_eq "O-18r $_wsh: control: blocking mode still repeats it and takes the second run" "0 2 " "$(adv_run)"
  adv_stub 0 128 ''
  t_eq "O-18r $_wsh: the same for an exit 128" "0 1 label-1" "$(adv_run --advisory)"
  t_has "O-18r $_wsh: ...recorded as no verdict" "$(olast)" '"r":"wrapper-no-verdict-eintr-guard-128"'
  adv_stub 1 0 ''
  t_eq "O-18r $_wsh: a spoiled advisory run that printed nothing is repeated" "0 2 label-2" "$(adv_run --advisory)"
  adv_stub 2 0 "$_F"
  t_eq "O-18r $_wsh: the last run allowed is delivered too" "0 3 label-3" "$(adv_run --advisory)"
done
rm -f "$_eg" "$_ec" "$_wc" "$_bg" "$_cs" "$_ms" "$_pp" "$TMP/wc.in"

ff_sealed
t_done
