#!/usr/bin/env sh
# toolchain-owner.test.sh (harbor#1818) — context.toolchain-owner through the real engine, and its matcher alone. A Write or Edit that adds
# pip, python -m venv, pipx or an npm-family command to a build surface of a repo that declares uv or bun its dependency owner
# gets a note naming the uv or bun form (warn), or is refused (block). The near-misses stay silent: `uv pip`, `bunx`, a
# pip-audit-style name, a comment, a line the file already had, a file that is no build surface, a repo that declares no owner.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"
M="$U/toolchain-match.sh"
mkdir -p "$BOX" "$CFG/bin"
cp "$U/toolchain-owner.md" "$U/toolchain-owner.sh" "$U/toolchain-match.sh" "$U/route-lib.sh" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"

mkrepo() { # <dir> <shape>: uv = uv.lock; bun = a bun.lock beside clients/ts/package.json; line = only the AGENTS.md line; none
  mkdir -p "$1/clients/ts"; git -C "$1" init -q . 2>/dev/null
  printf '{"name":"c","scripts":{"build":"tsc"},"dependencies":{"npm-run-all":"^4"}}\n' > "$1/clients/ts/package.json"
  printf 'FROM python:3.12\n# pip install is prose here\nRUN pip install -r old.txt\n' > "$1/Dockerfile"
  case "$2" in
    uv)   : > "$1/uv.lock" ;;
    bun)  : > "$1/clients/ts/bun.lock" ;;
    line) printf -- '- **Ownership boundaries** — uv/bun own dependencies, `just` owns commands.\n' > "$1/AGENTS.md" ;;
  esac
  git -C "$1" add -A 2>/dev/null; git -C "$1" -c user.email=t@t -c user.name=t commit -qm fixture 2>/dev/null
}
UV="$T/uv"; BUN="$T/bun"; LINE="$T/line"; NONE="$T/none"
mkrepo "$UV" uv; mkrepo "$BUN" bun; mkrepo "$LINE" line; mkrepo "$NONE" none

ctl() { printf 'context.toolchain-owner\t%s\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\ttoolchain-owner\tx\n' "$1" > "$T/controls.tsv"
        HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS; }
N=0
call() { # <repo> <tool> <path> <new> [old]
  N=$((N + 1))
  jq -nc --arg t "$2" --arg f "$1/$3" --arg c "$4" --arg o "${5:-}" --arg s "t$N" \
    'if $t == "Edit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,old_string:$o,new_string:$c}}
     elif $t == "MultiEdit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,
       tool_input:{file_path:$f,edits:[{old_string:"a",new_string:"echo ok"},{old_string:$o,new_string:$c}]}}
     else {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,content:$c}} end' > "$T/in.json"
  OUT="$(CLAUDE_PROJECT_DIR="$1" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
}
note()     { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
decision() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null; }
reason()   { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null; }
fires()  { call "$@"; t_has "fires: $2 $3 adds '$4'" "$(note)" '[context:toolchain-owner]'; }
silent() { call "$@"; t_eq "silent: $2 $3 '$4'" "" "$(note)$(decision)"; }

t_section "warn: a note naming the owner's form, never a refusal"
ctl warn
fires "$UV" Write Dockerfile.dev 'FROM python:3.12
RUN pip install -r requirements.txt'
t_has "  it names uv's form" "$(note)" 'uv sync'
t_has "  and says whose yes a new package waits for (a permission rule asks for it, harbor#1936)" "$(note)" "waits for the operator's yes"
t_has "  and the signal the repo declared" "$(note)" 'uv.lock'
t_eq "  and refuses nothing" "" "$(decision)"
fires "$UV" Edit justfile '    python3 -m venv .venv' 'x'
t_has "  python -m venv names uv venv" "$(note)" 'uv venv'
fires "$UV" Write scripts/setup.sh '"$v/bin/pip" install -q dist/*.whl'
fires "$UV" Edit .github/workflows/ci.yml '        run: pipx run build' 'x'
fires "$BUN" Edit .github/workflows/ci.yml '        run: npm ci --ignore-scripts' 'x'
t_has "  npm ci names the frozen bun install" "$(note)" 'bun install --frozen-lockfile'
t_has "  and the bun lockfile as the signal" "$(note)" 'clients/ts/bun.lock'
fires "$BUN" Write clients/ts/package.json '{"name":"c","scripts":{"build":"npm run typecheck && tsc"}}'
t_has "  npm run names bun run" "$(note)" 'bun run'
fires "$BUN" Edit justfile '    npm add left-pad' 'x'
t_has "  npm add names bun add, and whose yes it waits for (harbor#1936)" "$(note)" "bun add, which waits for the operator's yes"
fires "$BUN" Edit Makefile '	npx tsc -p .' 'x'
fires "$BUN" Edit .github/workflows/publish.yml '          NPM_CONFIG_USERCONFIG="$RUNNER_TEMP/.npmrc" npm publish --ignore-scripts' 'x'
t_has "  npm publish names bun publish" "$(note)" 'bun publish'
fires "$LINE" Edit justfile '    cd clients/ts && npm ci' 'x'
t_has "  the AGENTS.md line declares bun where no bun.lock exists" "$(note)" 'AGENTS.md: uv/bun own dependencies'
fires "$BUN" Write clients/ts/package-lock.json '{"lockfileVersion": 3}'
t_has "  npm's lockfile beside a bun-owned package.json" "$(note)" 'npm-family'

t_section "silent: the allowed forms and the near-misses"
silent "$UV" Write Dockerfile.dev 'RUN uv pip install --system -r requirements.txt'
silent "$UV" Edit justfile '    uv venv && uvx pip-audit --disable-pip -r r.txt' 'x'
silent "$UV" Edit justfile '    uv run --with pip-licenses pip-licenses --from=mixed' 'x'
silent "$UV" Edit justfile '# pip install would be wrong here' 'x'
silent "$UV" Edit .github/workflows/ci.yml '      - name: pip install, the old way' 'x'
silent "$UV" Write README.md 'Run pip install -r requirements.txt'
silent "$UV" Write Dockerfile 'FROM python:3.12
# pip install is prose here
RUN pip install -r old.txt
EXPOSE 8080'
silent "$UV" Edit Dockerfile 'RUN pip install -r old.txt --no-cache-dir' 'RUN pip install -r old.txt --no-cache-dir'
silent "$BUN" Edit .github/workflows/ci.yml '        run: bunx tsc && bun run build' 'x'
silent "$BUN" Write clients/ts/package.json '{"name":"c","scripts":{"build":"tsc"},"dependencies":{"npm-run-all":"^4"}}'
silent "$BUN" Edit .github/workflows/ci.yml '          cache: npm' 'x'
silent "$UV" Edit .github/workflows/ci.yml '        run: npm ci' 'x'
silent "$NONE" Write Dockerfile.dev 'RUN pip install -r requirements.txt'
silent "$NONE" Edit justfile '    npm ci' 'x'

t_section "block: the same text is a refusal"
ctl block
call "$UV" Write Dockerfile.dev 'RUN pip install -r requirements.txt'
t_eq "a pip line where uv owns is denied under a block row" deny "$(decision)"
t_has "  and the reason names uv's form" "$(reason)" 'uv sync'
call "$UV" Write Dockerfile.dev 'RUN uv pip install -r requirements.txt'
t_eq "  the uv form passes under the same row" "" "$(decision)"
t_red context.toolchain-owner

t_section "the matcher alone: owners, and a repo scan"
t_eq "owners: uv.lock" "uv	uv.lock" "$(sh "$M" owners "$UV")"
t_eq "owners: a bun.lock below the top" "bun	clients/ts/bun.lock" "$(sh "$M" owners "$BUN")"
t_eq "owners: the AGENTS.md line names both" "uv	AGENTS.md: uv/bun own dependencies
bun	AGENTS.md: uv/bun own dependencies" "$(sh "$M" owners "$LINE")"
t_eq "owners: nothing declared, nothing printed" "" "$(sh "$M" owners "$NONE")"
t_exit "scan: the committed pip line in a uv repo is a finding (exit 1)" 1 sh "$M" scan "$UV"
t_has "  and names its line" "$(sh "$M" scan "$UV")" 'Dockerfile:3	uv	pip'
t_exit "scan: a repo with no declared owner is clean (exit 0)" 0 sh "$M" scan "$NONE"
t_exit "scan: not a work tree cannot be judged (exit 3)" 3 sh "$M" scan "$T/nowhere"
t_exit "usage: an unknown verb is exit 2" 2 sh "$M" frobnicate

t_section "the review's findings (harbor#1818): each arm went red before its fix"
ctl warn
# S1: the note names the command and its line, never the written text itself.
call "$UV" Write Dockerfile.dev 'FROM python:3.12
RUN pip install zz-written-text-marker'
t_has "S1: the note names the command" "$(note)" '`pip`'
t_has "S1: and its line in the written text" "$(note)" 'line 2'
t_hasnt "S1: and never echoes the written text" "$(note)" 'zz-written-text-marker'
# R1: pnpx passes the payload gate and reaches the matcher.
fires "$BUN" Edit Makefile '	pnpx tsc -p .' 'x'
t_has "R1: pnpx names the bun forms" "$(note)" 'bunx'
# T1: a MultiEdit is judged on every edit's new text.
fires "$UV" MultiEdit justfile '    pip install -r r.txt' 'x'
# T2: npm's lockfile is news only at its birth.
mkdir -p "$BUN/web"; printf '{"name":"w"}\n' > "$BUN/web/package.json"; printf '{}\n' > "$BUN/web/package-lock.json"
silent "$BUN" Write web/package-lock.json '{"lockfileVersion": 3}'
# T3, T6: yarn and pnpm, and the yarn.lock and pnpm-lock.yaml births.
fires "$BUN" Edit .github/actions/setup/action.yml '      run: yarn install --frozen-lockfile' 'x'
t_has "T3: yarn names the bun forms" "$(note)" 'bun install / bun run / bunx'
fires "$BUN" Edit build.mk '	pnpm run build' 'x'
fires "$BUN" Write clients/ts/yarn.lock '# yarn lockfile v1'
fires "$BUN" Write clients/ts/pnpm-lock.yaml 'lockfileVersion: 9'
# T4, C9: python -m pip is one finding, named as such.
fires "$UV" Edit Containerfile 'RUN python -m pip install -r r.txt' 'x'
t_has "T4: python -m pip is named" "$(note)" '`python -m pip`'
t_hasnt "C9: and counted once, not twice" "$(note)" 'such lines'
# T5: an Edit inside package.json's scripts is judged as a fragment.
fires "$BUN" Edit clients/ts/package.json '    "build": "npm run typecheck && tsc",' '    "build": "tsc",'
# T6: the other surfaces.
fires "$UV" Edit app.dockerfile 'RUN pip install x' 'x'
fires "$UV" Edit scripts/setup.bash 'pip install x' 'x'
fires "$UV" Edit .justfile '    pip install x' 'x'
# T7: the fix text of pipx and npx.
call "$UV" Edit .github/workflows/ci.yml '        run: pipx run build' 'x'
t_has "T7: pipx names uvx" "$(note)" 'uvx / uv tool install'
call "$BUN" Edit Makefile '	npx tsc -p .' 'x'
t_has "T7: npx names bunx" "$(note)" 'Use: bunx.'
# C7: a trailing comment is prose.
silent "$UV" Edit Dockerfile.dev 'RUN echo hi # pip install foo' 'x'
# C8: an option before npm's verb.
call "$BUN" Edit justfile '    npm --silent ci' 'x'
t_has "C8: npm --silent ci is still npm ci" "$(note)" 'bun install --frozen-lockfile'
silent "$BUN" Edit justfile '    npm --version' 'x'
# C4: regex alternation is text; a real pipe still counts.
silent "$BUN" Edit scripts/guard.sh '  hit "((npm|pnpm|yarn)[[:space:]]+install|npx|bunx|pnpx)"' 'x'
silent "$BUN" Edit scripts/guard.sh '  case "$x" in *a|npm publish|b*) : ;; esac' 'x'
fires "$BUN" Edit scripts/guard.sh '  cat list | npx sort-cli' 'x'
# C3: a brace inside a JSON string does not end package.json's scripts block.
t_eq "C3: description text after a quoted brace is not a script" "" \
  "$(printf '{\n  "scripts": {"a": "echo {", "b": "tsc"},\n  "description": "run npm install first"\n}\n' | sh "$M" lines bun "$BUN" clients/ts/package.json)"
t_has "C3: a script after a quoted brace is still judged" \
  "$(printf '{\n  "scripts": {\n    "a": "echo {",\n    "b": "npm run x"\n  }\n}\n' | sh "$M" lines bun "$BUN" clients/ts/package.json)" 'package.json:4'
# C5: a path is reported as given, never escape-processed.
t_has "C5: a backslash in a path stays a backslash" "$(printf 'RUN pip install x\n' | sh "$M" lines uv "$UV" 'odd\tdir/Dockerfile')" 'odd\tdir/Dockerfile:1'

t_section "test fixtures are exempt (harbor#1818 follow-up); a real build surface still warns"
ctl warn
silent "$UV" Write tests/ci/fixtures/Dockerfile 'RUN pip install x'
silent "$UV" Write tests/fixtures/setup.sh 'pip install x'
silent "$UV" Write pkg/testdata/justfile '    pip install x'
silent "$UV" Write testdata/Dockerfile 'RUN pip install x'
silent "$UV" Write test/fixtures/Dockerfile 'RUN pip install x'
silent "$UV" Write test/unit/fixtures/justfile '    pip install x'
# no filename pattern: a case `*` crosses `/`, so a fixture-looking name on a real build surface still warns
fires "$UV" Write .github/workflows/ci.fixture.yml '        run: pip install x'
fires "$UV" Write deploy/api.fixture.v2/Dockerfile 'RUN pip install x'
fires "$UV" Write Dockerfile 'RUN pip install x'
fires "$UV" Write justfile '    pip install x'
fires "$UV" Write fixtures/Dockerfile 'RUN pip install x'

t_section "a failure is said, never passed silently (R2, C1, C2, C6)"
AWKF="$T/awkfail"; GITF="$T/gitfail"; mkdir -p "$AWKF" "$GITF"
printf '#!/bin/sh\nexit 2\n' > "$AWKF/awk"; chmod +x "$AWKF/awk"
printf '#!/bin/sh\nfor a; do [ "$a" = --show-toplevel ] && { echo "fatal: detected dubious ownership in repository" >&2; exit 128; }; done\nexec %s "$@"\n' "$(command -v git)" > "$GITF/git"
chmod +x "$GITF/git"
jq -nc --arg f "$UV/Dockerfile.dev" '{hook_event_name:"PreToolUse",tool_name:"Write",session_id:"al",tool_input:{file_path:$f,content:"RUN pip install x"}}' > "$T/al.json"
alarm() { t_has "$1: says it did not judge" "$2" 'not judged'; t_has "$1: names the control" "$2" 'context.toolchain-owner'
          t_hasnt "$1: and refuses nothing" "$2" 'HARBOR-DECISION'; }
NOM="$T/nomatch"; mkdir -p "$NOM"; cp "$U/toolchain-owner.sh" "$U/route-lib.sh" "$NOM/"
alarm "R2 no matcher" "$(HARBOR_CONTEXT_MODE=block sh "$NOM/toolchain-owner.sh" < "$T/al.json" 2>&1)"
NOL="$T/nolib"; mkdir -p "$NOL"; cp "$U/toolchain-owner.sh" "$U/toolchain-match.sh" "$NOL/"
alarm "R2 no route-lib" "$(HARBOR_CONTEXT_MODE=block sh "$NOL/toolchain-owner.sh" < "$T/al.json" 2>&1)"
alarm "C1 awk fails" "$(HARBOR_CONTEXT_MODE=block PATH="$AWKF:$PATH" sh "$U/toolchain-owner.sh" < "$T/al.json" 2>&1)"
alarm "C2 git fails inside a repo" "$(HARBOR_CONTEXT_MODE=block PATH="$GITF:$PATH" sh "$U/toolchain-owner.sh" < "$T/al.json" 2>&1)"
mkdir -p "$T/plain"
jq -nc --arg f "$T/plain/Dockerfile" '{hook_event_name:"PreToolUse",tool_name:"Write",session_id:"np",tool_input:{file_path:$f,content:"RUN pip install x"}}' > "$T/np.json"
t_eq "C2: a file in no repo at all stays silent" "" "$(sh "$U/toolchain-owner.sh" < "$T/np.json" 2>&1)"
t_exit "C6: a failing awk in a scan is unchecked (exit 3), never findings" 3 env PATH="$AWKF:$PATH" sh "$M" scan "$UV"

t_done
