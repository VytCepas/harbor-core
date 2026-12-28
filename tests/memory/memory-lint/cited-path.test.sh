#!/usr/bin/env sh
# cited-path.test.sh (harbor#643) — memory-lint.sh check memory.cited-path: a cited absolute, ~ or <repo>/ path that is not there is reported; a
# pattern, a URL, a placeholder, a path the note calls gone and a repo that is not checked out are not. All fixtures.
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/memory-lint.sh"
H="$T_TMP/home"; S="$T_TMP/store"; A="$T_TMP/abs"
mkdir -p "$H/port/here/bin" "$H/App Support/inner" "$S" "$A"; : > "$H/port/here/bin/tool.sh"; : > "$A/real"
run() { HOME="$H" PORT_ROOT="$H/port" sh "$TOOL" --root "$S" "$@" 2>"$T_TMP/err"; }
note() { printf '# n\n\n%s\n' "$1" > "$S/n.md"; }
reported() { note "$2"; t_has "$1" "$(run)" "CITED-PATH [check:memory.cited-path] n.md:3 cites $3"; }
quiet() { note "$2"; t_hasnt "$1" "$(run; echo end)" "CITED-PATH"; }

t_section "a path that is not there is reported, with its note and line"
reported "~ in code" 'run `~/port/here/bin/gone.sh` first' '~/port/here/bin/gone.sh'
reported "absolute in prose, with a line suffix" "see $A/nope.txt:12." "$A/nope.txt"
reported "a markdown link" '[x](~/port/here/nope.md#part)' '~/port/here/nope.md'
reported "a gone folder directly under HOME" 'the worktree at `~/old-ci` holds it' '~/old-ci'
reported "after a flag" 'pass --root=~/port/here/nodir/' '~/port/here/nodir'

t_section "what is there is quiet"
quiet "a file that exists" 'run `~/port/here/bin/tool.sh`, then '"$A/real"'.'
quiet "a name with a space, cut by the token" 'under `~/App Support/inner` it lives'

t_section "what follows a path is not part of it, and a URL query holds no citation"
mkdir -p "$H/Joe's" "$H/a—b" "$H/port/here/Joe's"; : > "$H/Joe's/notes.md"; : > "$H/a—b/c.md"
quiet "an apostrophe inside a name" "read ~/Joe's/notes.md first"
quiet "a possessive" "~/port/here/bin/tool.sh's flags and ~/port/here/bin’s"
quiet "a folder whose own name ends in it" "under ~/port/here/Joe's now"
quiet "an em dash" 'run ~/port/here/bin/tool.sh—then stop, or ~/port/here/bin.—and so'
quiet "an em dash inside a real name" 'see ~/a—b/c.md'
quiet "single quotes" "run '~/port/here/bin/tool.sh' now"
reported "a gone path with a possessive" "~/port/here/gone.sh's flags" '~/port/here/gone.sh'
reported "a gone path before an em dash" '~/port/here/gone.sh—then' '~/port/here/gone.sh'
quiet "gone, said after an em dash" '~/port/here/gone.sh—removed'
quiet "a query" "https://x.test/?p=$A/nope&q=~/port/here/nope and <http://x.test/#f=$A/nope>"
reported "a path beside a URL" 'https://x.test/?p=1 then ~/port/here/nope' '~/port/here/nope'

t_section "exemptions, each with a clean case"
quiet "a repo that is not checked out" 'see `~/port/elsewhere/bin/x.sh`'
t_has "and it is counted, not passed" "$(cat "$T_TMP/err")" "1 cited path(s) unchecked"
quiet "a glob" '`~/port/here/*.log` and `~/port/here/x?.sh`'
quiet "a brace set" '`~/port/here/{a,b}.sh`'
quiet "a placeholder" '`~/port/<repo>/bin`, `~/port/here/$NAME`, ~/port/here/YYYY-MM-DD-x, /path/to/file, ~/port/here/...'
quiet "a server's system path" 'on the box: /etc/nothing/app.conf and /var/nothing/here'
quiet "the stock example path" '`~/path/to/file`'
quiet "a truncated prefix" 'files named `~/port/here/run-`'
quiet "a URL" 'https://example.com/a/b and file:///no/such/file and http://x.test/~/y'
quiet "a path the note says is gone" '`~/port/here/old.sh` was removed in May'
quiet "no longer exists" '`~/port/here/old.sh` no longer exists'
quiet "struck through" '~~`~/port/here/old.sh`~~'
quiet "a slash command and a route" 'type /loop or call /nothere/api/v1'

t_section "a path relative to a repo under PORT_ROOT (harbor#643)"
mkdir -p "$H/port/repo/.git" "$H/port/repo/bin" "$H/port/repo/dir" "$H/port/group/inner/.git"; : > "$H/port/repo/bin/there.sh"
reported "a gone file" 'run `repo/bin/gone.sh` first' 'repo/bin/gone.sh'
reported "a gone folder, written with its slash" 'see repo/audits/day-one/.' 'repo/audits/day-one'
reported "under a folder that holds repos" 'see `group/inner/x.sql`' 'group/inner/x.sql'
quiet "what is there" '`repo/bin/there.sh`, `repo/dir/` and repo/bin/there.sh.'
quiet "a branch, a slug or a word pair" 'branch repo/fix-thing, owner/repo/x.sh, repo/v1.2 and read/write'
quiet "a folder that holds no checkout" '`here/bin/nope.sh`'
quiet "gone, said on the line" '`repo/bin/gone.sh` was deleted'
reported "a gone folder in single quotes" "see 'repo/audits/day-two/'" 'repo/audits/day-two'
mkdir -p "$H/port/my other/.git" "$H/port/other"
quiet "under a folder with a space, which a citation cannot name" 'see `my other/bin/gone.sh`'
note '`repo/bin/gone.sh`'; t_eq "JSON carries it as cited" "repo/bin/gone.sh" "$(run --json | jq -r '.cited_paths[0].cites')"

t_section "report-only, switchable, and in the JSON"
note '`~/port/here/nope`'
run --strict >/dev/null; t_eq "--strict does not fail on it" 0 $?
t_has "a WARN that names the check" "$(cat "$T_TMP/err")" "  WARN: [check:memory.cited-path] 1 cited path(s) not there"
t_eq "JSON carries it" "~/port/here/nope" "$(run --json | jq -r '.cited_paths[0].cites')"
t_hasnt "switched off" "$(HARBOR_MEMORY_CITED_PATHS=0 run; echo end)" "CITED-PATH"

t_section "a note or folder that cannot be read is counted, and hides no other note"
if [ "$(id -u)" = 0 ]; then echo "  SKIP: root reads every file"; else
  note '`~/port/here/nope`'; printf 'x\n' > "$S/a.md"; mkdir -p "$S/shut"; chmod 000 "$S/a.md" "$S/shut"
  t_has "the readable note is still judged" "$(run)" "n.md:3 cites ~/port/here/nope"
  t_has "the other two are counted" "$(cat "$T_TMP/err")" "2 note(s) or folder(s) could not be read"
  chmod 755 "$S/shut"; rmdir "$S/shut"; rm -f "$S/a.md"
fi
t_red check.memory-cited-path
t_done
