#!/usr/bin/env sh
# harbor ui's Data tab (harbor#1661): /data reads only the files its register names or the command line gave it, SQLite read only, no script.
# Each guard is also deleted from a copy of the server, and the same probe must then fail: the red proofs.
# HARBOR_TEST_REQUIRE_BUN=1 turns a missing bun into a failure.
REAL_HOME="$HOME"; UI_BUN="${HARBOR_STATUS_CONSOLE_BUN:-}"; REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears them
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/lib/linux-sim.sh"; . "$T_ROOT/tests/cli/console-fixture.sh"
[ -n "$UI_BUN" ] || UI_BUN="$(command -v bun 2>/dev/null || true)"
[ -n "$UI_BUN" ] || { [ ! -x "$REAL_HOME/.bun/bin/bun" ] || UI_BUN="$REAL_HOME/.bun/bin/bun"; }
FX="$T_ROOT/tests/status/console/fixtures/data"
if [ -z "$UI_BUN" ] || [ ! -d "$T_ROOT/tools/ui/node_modules/svelte" ]; then
  echo "  SKIP the Data tab: no bun, or no tools/ui/node_modules (cd tools/ui && bun install --frozen-lockfile)"
  t_section "bun or the ui packages are absent: only an image that does not promise them may skip"
  t_eq "HARBOR_TEST_REQUIRE_BUN is off where they are absent" 0 "$REQ_BUN"
  t_done
fi

t_section "the verb: harbor ui data hands the source and table to the server"
mkdir -p "$T_TMP/echo"; printf '#!/bin/sh\nprintf "%%s|" "$@"\n' > "$T_TMP/echo/bun"; chmod +x "$T_TMP/echo/bun"
t_has "data SOURCE TABLE opens the browser there" "$(HARBOR_STATUS_CONSOLE_BUN="$T_TMP/echo/bun" sh "$T_ROOT/bin/status-console.sh" data people people --idle 5)" \
  "|--open|--data-source|people|--data-table|people|--idle|5|"
t_has "data alone opens the list of sources" "$(HARBOR_STATUS_CONSOLE_BUN="$T_TMP/echo/bun" sh "$T_ROOT/bin/status-console.sh" data)" "|--open|--data-source||--data-table||"
t_has "a path that is not a file is refused, never read as a source id" "$(HARBOR_STATUS_CONSOLE_BUN="$T_TMP/echo/bun" sh "$T_ROOT/bin/status-console.sh" data ./nope/typo.xlsx 2>&1; echo "rc=$?")" "rc=2"
t_has "data FILE hands over the file, made absolute" "$(cd "$FX" && HARBOR_STATUS_CONSOLE_BUN="$T_TMP/echo/bun" sh "$T_ROOT/bin/status-console.sh" data people.csv --idle 5)" \
  "|--open|--data-file|$FX/people.csv|--idle|5|"
ui_require_listen "the Data tab"

REG="$T_TMP/ui-data.tsv"
printf '# fixture register\npeople\tsqlite\t%s/people.db\tthe fixture db\nsheet\txlsx\t%s/book.xlsx\nlist\tcsv\t%s/people.csv\ngone\tcsv\t%s/nope.csv\nBad\tcsv\t/x\n' \
  "$FX" "$FX" "$FX" "$FX" > "$REG"
HARBOR_STATUS_CONSOLE_DATA="$REG"; export HARBOR_STATUS_CONSOLE_DATA
DB_SUM="$(cksum < "$FX/people.db")"
code() { ui_code -H "Cookie: $UI_COOKIE" "$UI_URL$1"; }  # <path> — the status of an authenticated GET
ui_tree 0; ui_start d --idle 300

t_section "the sources and their tables"
P="$(ui_get /data)"
t_has "the register's sources are listed" "$P" 'href="/data/people"'
t_has "...each with its file" "$P" "$FX/people.db"
t_has "a row it cannot use says why" "$P" "line 6: the id must be lowercase"
chmod 000 "$REG"; P="$(ui_get /data)"; chmod 600 "$REG"
t_has "a register it cannot read says so on the page, not a bare 500" "$P" "could not read $REG"
t_eq "/data without the session is refused" 403 "$(ui_code "$UI_URL/data")"
t_has "the console's tab bar links the Data tab" "$(ui_get /)" 'href="/data"'
t_has "a SQLite source lists its tables" "$(ui_get /data/people)" 'href="/data/people/people"'
t_has "...a name with a quote and a slash, encoded" "$(ui_get /data/people)" 'href="/data/people/odd%20%22name%22%2F%3F"'
t_has "an xlsx lists its sheets" "$(ui_get /data/sheet)" 'href="/data/sheet/notes"'
t_has "a file that is gone says so" "$(ui_get /data/gone)" "nope.csv does not exist"
t_eq "...and answers 422, not 200" 422 "$(code /data/gone)"
t_eq "...as its table page does" 422 "$(code /data/gone/x)"
t_eq "a source the register does not name is 404" 404 "$(code /data/nope)"
t_has "/data/ is the list, as /data is" "$(ui_get /data/)" 'href="/data/people"'
t_eq "HEAD answers as GET does" 200 "$(ui_code -I -H "Cookie: $UI_COOKIE" "$UI_URL/data/people/people")"
PATHID="$(printf '%s' "$FX/people.csv" | sed 's#/#%2F#g')"
t_eq "a file path in place of a source is 404, never read" 404 "$(code "/data/$PATHID")"

t_section "a table, a page at a time"
t_has "sorted by a column, descending" "$(ui_get '/data/people/people?sort=score&dir=desc')" "<tbody><tr><td>1</td><td>Ona</td>"
t_has "the filter's % is a literal, bound, not a wildcard" "$(ui_get '/data/people/people?q=0%25')" "1–1 of 1 matching"
t_eq "SQL in the table name is a missing table" 404 "$(code '/data/people/people%22%3B%20DROP%20TABLE%20people%3B--')"
t_has "SQL in the sort is not a column, so it is dropped" "$(ui_get '/data/people/people?sort=score%22%20DESC%3B--')" "4 of 4"
t_has "the odd-named table reads" "$(ui_get '/data/people/odd%20%22name%22%2F%3F')" "<td>weird</td>"
t_has "an xlsx sheet's markup is text" "$(ui_get /data/sheet/notes)" "<td>&lt;b>not html&lt;/b></td>"
t_has "a CSV's quoted cell keeps its quotes" "$(ui_get /data/list/people)" '<td>says "hi"</td>'
t_eq "the database file is unchanged" "$DB_SUM" "$(cksum < "$FX/people.db")"
printf 'n\nfirst\n' > "$T_TMP/live.csv"; printf 'live\tcsv\t%s/live.csv\n' "$T_TMP" >> "$REG"
t_has "a CSV is read" "$(ui_get /data/live/live)" "<td>first</td>"
printf 'n\nsecond row\n' > "$T_TMP/live.csv"
t_has "...and read again once it changes, not served from the cache" "$(ui_get /data/live/live)" "<td>second row</td>"
touch -r "$T_TMP/live.csv" "$T_TMP/when"; printf 'n\nsecond rox\n' > "$T_TMP/live.csv"; touch -r "$T_TMP/when" "$T_TMP/live.csv"
t_has "...even when a copy keeps its size and modified time" "$(ui_get /data/live/live)" "<td>second rox</td>"

t_section "the page carries no script"
H="$(curl -s -D - -o /dev/null -H "Cookie: $UI_COOKIE" "$UI_URL/data/people/people" | tr -d '\r')"
t_has "its CSP allows styles by nonce" "$H" "default-src 'none'; style-src 'nonce-"
t_hasnt "...and no script at all" "$H" "script-src"
t_has "...and forms only to itself" "$H" "form-action 'self'"
P="$(ui_get /data/people/people)"
t_has "the table page rendered (so the next check reads a page, not an error)" "$P" "<td>Ona</td>"
t_hasnt "the page has no script tag" "$P" "<script"
ui_stop

t_section "the launch link lands on the source and table asked for"
landing() { curl -s -D - -o /dev/null "$UI_URL/?token=$UI_CODE" | tr -d '\r' | sed -n 's/^[Ll]ocation: //p'; }
UI_NOEX=1 ui_start land --idle 60 --data-source people --data-table people
t_eq "the exchange lands on /data/people/people" "/data/people/people" "$(landing)"; ui_stop
UI_NOEX=1 ui_start land2 --idle 60 --data-source nope
t_eq "an unknown source lands on the list" "/data" "$(landing)"; ui_stop
t_has "...and the terminal names the sources there are" "$(cat "$T_TMP/land2.err")" "no data source nope in $REG; it has: people, sheet, list, gone"
UI_NOEX=1 ui_start land3 --idle 60
t_eq "with no source the exchange lands on the console" "/" "$(landing)"; ui_stop
unset UI_NOEX  # an assignment before a function call outlives it in sh: the starts below must swap the code for a session

t_section "a file named on the command line opens for this run only"
UI_NOEX=1 ui_start file --idle 60 --data-file "$FX/people.csv"; unset UI_NOEX
t_eq "the exchange lands on its one table, under the next free id" "/data/people-2/people" "$(landing)"; ui_stop
ui_start file2 --idle 60 --data-file "$FX/people.csv"
t_has "its rows are served" "$(ui_get /data/people-2/people)" '<td>says "hi"</td>'
t_has "it is listed beside the register's sources, under the next free id" "$(ui_get /data)" 'href="/data/people-2"'
t_has "...and says it is for this run only" "$(ui_get /data)" "this run only"; ui_stop
printf 'not a sheet' > "$T_TMP/a.xls"
UI_NOEX=1 ui_start badfile --idle 60 --data-file "$T_TMP/a.xls"; unset UI_NOEX
t_has "an old .xls is refused at launch, saying why" "$(cat "$T_TMP/badfile.err")" "the old Excel format"

t_section "red proofs"
ui_mutant dsrc 's#const src = reg.sources.find((x) => x.id === id); // guard:data-source#const src = { id, kind: "csv" as const, path: id, note: "" };#'
t_eq "the source-guard mutant differs" changed "$UI_MUT"
ui_start mdsrc --idle 60
t_eq "without the register check a file path is read" 200 "$(code "/data/$PATHID")"; ui_stop
ui_mutant dcsp "s#; style-src 'nonce-\${nonce}'; base-uri#; script-src *; style-src 'nonce-\${nonce}'; base-uri#"
t_eq "the CSP mutant differs" changed "$UI_MUT"
ui_start mdcsp --idle 60
t_has "with script allowed the CSP probe sees it" "$(curl -s -D - -o /dev/null -H "Cookie: $UI_COOKIE" "$UI_URL/data" | tr -d '\r')" "script-src"; ui_stop
ui_mutant dslash 's#url.pathname.replace(/\\/$/, "")#url.pathname#'
t_eq "the trailing-slash mutant differs" changed "$UI_MUT"
ui_start mdslash --idle 60
t_eq "without the strip /data/ is a 404" 404 "$(code /data/)"; ui_stop
ui_mutant dfall 's#^    return dataHref();$#    return "/";#'
t_eq "the fallback mutant differs" changed "$UI_MUT"
UI_NOEX=1 ui_start mdfall --idle 60 --data-source nope; unset UI_NOEX
t_eq "without the fallback an unknown source lands home" "/" "$(landing)"; ui_stop
ui_mutant dregread 's#catch (e) { return { file, sources: \[\], problems#catch (e) { throw e; return { file, sources: [], problems#' data.ts
t_eq "the register-read mutant differs" changed "$UI_MUT"
ui_start mdregread --idle 60
chmod 000 "$REG"; P="$(ui_get /data)"; chmod 600 "$REG"
t_hasnt "without the catch an unreadable register is not explained" "$P" "could not read"; ui_stop
ui_mutant dstale 's#\[s.path, table, String(Bun.hash(bytes))\]#[s.path, table]#' data.ts
t_eq "the stale-cache mutant differs" changed "$UI_MUT"
ui_start mdstale --idle 60
printf 'n\nfirst\n' > "$T_TMP/live.csv"; ui_get /data/live/live >/dev/null; printf 'n\nsecond row\n' > "$T_TMP/live.csv"
t_hasnt "without size and time in the key a changed CSV is served stale" "$(ui_get /data/live/live)" "second row"; ui_stop
ui_mutant dfile 's#^  const file = SESSION\[0\];#  const file = undefined;#'
t_eq "the file-landing mutant differs" changed "$UI_MUT"
UI_NOEX=1 ui_start mdfile --idle 60 --data-file "$FX/people.csv"; unset UI_NOEX
t_eq "without the session file the exchange lands home" "/" "$(landing)"; ui_stop
ui_mutant dland 's#location: LANDING,#location: "/",#'
t_eq "the landing mutant differs" changed "$UI_MUT"
UI_NOEX=1 ui_start mdland --idle 60 --data-source people; unset UI_NOEX
t_eq "without the landing the exchange goes home" "/" "$(landing)"; ui_stop; UI_SCRIPT=""
t_done
