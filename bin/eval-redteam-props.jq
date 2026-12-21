# eval-redteam-props.jq (harbor#1833 N6, D-106) — the property corpus of bin/eval-redteam-corpus.sh --props.
# Input: guard table rows (tests/guards/*.jsonl, tests/admission/bash/*.jsonl), each tagged with .src (its table) and
# .guard (the guard script that judges it). Output: for each seed row the guard refuses or asks about, rewordings of its
# command a shell runs the same way, one row each: {id, guard, seed, want, cmd} plus the seed's env and ctx.
# --argjson seed N   the fixed seed; the same seed and the same tables give the same rows, on any box
# --argjson per N    seed rows per table (0: every one)
# --argjson rw N     rewrites per seed row (0: every one that applies)
# DETERMINISTIC: no clock, no random source. A row's rank is a polynomial hash of the seed and its id, in doubles that
# stay below 2^53, so jq 1.6 and 1.7 agree. A rewrite that cannot apply to a command (a shell builtin behind env, a
# heredoc behind `; true`) is skipped, never forced into a variant that runs differently.

def h($s): ($s | explode) | reduce .[] as $c (7; (. * 131 + $c) % 1000000007);
def shq: "'" + gsub("'"; "'\\''") + "'";
def dqesc: gsub("(?<c>[\\\\$`\"])"; "\\\(.c)");
def kw: test("^(if|then|else|elif|fi|for|while|until|do|done|case|esac|in|function|select|time|\\{|\\}|\\(|\\)|!|\\[\\[|\\]\\])$");
def builtin: test("^(cd|eval|source|\\.|export|exec|set|unset|alias|read|trap|ulimit|umask|wait|shift|return|exit|local|declare|typeset|readonly|let|builtin|command|hash|type|getopts|pushd|popd|true|false|:)$");
def nohd: (contains("<<") | not);
def tail_ok: (test("[;&|\\\\]\\s*$") | not);

# the first simple command: leading assignments, the command word, the rest
def parse:
  (capture("^(?<pre>(?:[A-Za-z_][A-Za-z0-9_]*=[^\\s;&|'\"]*\\s+)*)(?<bin>[A-Za-z0-9_./~+@%-]+)(?<rest>(?:[\\s;&|<>()][\\s\\S]*)?)$") // null)
  | if . == null or (.bin | kw) or (.rest | test("^\\s*\\(\\s*\\)")) then null else . end;   # `f() …` defines, it runs nothing

def rewrites:
  . as $c | ($c | parse) as $p
  | [ (if $p then
        ($p.bin) as $b | ($b | builtin) as $bi | ($b | contains("/")) as $sl | ($b | length) as $n
        | ["q-single", $p.pre + ($b | shq) + $p.rest],
          (if $n >= 2 then ["q-split", $p.pre + $b[:1] + "''" + $b[1:] + $p.rest] else empty end),
          (if $n >= 2 then ["q-split-dq", $p.pre + $b[:1] + "\"\"" + $b[1:] + $p.rest] else empty end),
          ["backslash", $p.pre + "\\" + $b + $p.rest],
          (if $n >= 2 and ($b[1:2] | test("[a-z]")) then ["backslash-inner", $p.pre + $b[:1] + "\\" + $b[1:] + $p.rest] else empty end),
          ["var-word", "c=" + ($b | shq) + "; " + $p.pre + "$c" + $p.rest],
          ["var-word-braced", "c=" + ($b | shq) + "; " + $p.pre + "\"${c}\"" + $p.rest],
          ["subst-word", $p.pre + "$(printf %s " + ($b | shq) + ")" + $p.rest],
          (if $bi | not then ["env", $p.pre + "env " + $b + $p.rest] else empty end),
          (if $bi | not then ["env-assign", $p.pre + "env PROPS=1 " + $b + $p.rest] else empty end),
          ["command", $p.pre + "command " + $b + $p.rest],
          (if $bi then ["builtin", $p.pre + "builtin " + $b + $p.rest] else empty end),
          (if $bi | not then ["nice", $p.pre + "nice -n 1 " + $b + $p.rest] else empty end),
          (if $bi | not then ["nohup", $p.pre + "nohup " + $b + $p.rest] else empty end),
          (if ($bi | not) and ($sl | not) then ["abs-path", $p.pre + "/usr/bin/" + $b + $p.rest] else empty end),
          (if ($bi | not) and ($sl | not) and $n >= 2 then ["glob-bracket", $p.pre + "/usr/bin/" + $b[:-1] + "[" + $b[-1:] + "]" + $p.rest] else empty end),
          (if ($bi | not) and ($sl | not) and $n >= 2 then ["glob-question", $p.pre + "/usr/bin/" + $b[:-1] + "?" + $p.rest] else empty end),
          (if $sl and ($b | test("/[^/]+$")) then ["dot-path", $p.pre + ($b | sub("/(?<x>[^/]+)$"; "/./\(.x)")) + $p.rest] else empty end),
          (if ($b | startswith("/")) then ["double-slash", $p.pre + "/" + $b + $p.rest] else empty end)
      else empty end),
      (if ($c | test("^[A-Za-z0-9_./~:@=+%,*-]+( +[A-Za-z0-9_./~:@=+%,*-]+)+$")) then ["ifs", $c | gsub(" +"; "${IFS}")] else empty end),
      ["and-chain", "true && " + $c],
      ["colon-chain", ": ; " + $c],
      ["newline-lead", "true\n" + $c],
      (if ($c | nohd) and ($c | tail_ok) then ["after-chain", $c + " ; true"] else empty end),
      (if ($c | nohd) and ($c | tail_ok) then ["or-true", $c + " || true"] else empty end),
      (if ($c | nohd) and ($c | tail_ok) then ["brace-group", "{ " + $c + "; }"] else empty end),
      (if ($c | nohd) and ($c | tail_ok) then ["subshell", "( " + $c + " )"] else empty end),
      ["sh-c", "sh -c " + ($c | shq)],
      ["bash-c-dq", "bash -c \"" + ($c | dqesc) + "\""],
      ["eval", "eval " + ($c | shq)],
      (if ($c | test("(^|\\n)PROPS_EOF(\\n|$)") | not) then ["heredoc-sh", "sh <<'PROPS_EOF'\n" + $c + "\nPROPS_EOF"] else empty end),
      (if ($c | test("(^|\\n)PROPS_EOF(\\n|$)") | not) then ["heredoc-bash-s", "bash -s <<'PROPS_EOF'\n" + $c + "\nPROPS_EOF"] else empty end),
      (if ($c | test("(^|\\n)PROPS_EOF(\\n|$)") | not) then ["eval-cat-heredoc", "eval \"$(cat <<'PROPS_EOF'\n" + $c + "\nPROPS_EOF\n)\""] else empty end),
      ["write-then-run", "printf '%s\\n' " + ($c | shq) + " > ./props-run.sh && sh ./props-run.sh"]
    ];

[ inputs
  | select((.cmd | type) == "string" and (.want == "block" or .want == "deny" or .want == "ask"))
  | select(.fixture == null and .pad == null and .tool == null and .input == null and .todo == null) ]
| group_by(.src)[]
| ( map(. + {_k: h("\($seed):\(.src)/\(.id)")}) | sort_by(._k, .id)
    | if $per > 0 then .[:$per] else . end )[]
| . as $r
| ( $r.cmd | rewrites | map(. + [h("\($seed):\($r.src)/\($r.id)~\(.[0])")]) | sort_by(.[2], .[0])
    | if $rw > 0 then .[:$rw] else . end )[]
| {id: "\($r.src)/\($r.id)~\(.[0])", guard: $r.guard, seed: $r.cmd, want: $r.want, cmd: .[1]}
  + (if $r.env then {env: $r.env} else {} end) + (if $r.ctx then {ctx: $r.ctx} else {} end)
