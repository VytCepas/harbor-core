# taught.awk (harbor#1936): every command between backticks in the texts a session is shown, one `file TAB command` line each.
# Not read: a rule's frontmatter, a comment line of a script or a table, and the lines of a code block.
# One word counts when it is a program on the list below or a script's path; two or more when they begin like a program, a path, or a variable
# that holds one. What is no command after all gets a `named` row. Not seen: a command that is one variable alone.
FNR == 1 { sh = FILENAME ~ /\.(sh|tsv)$/; fm = 0; code = 0; f = FILENAME }
!sh && FNR == 1 && /^---$/ { fm = 1; next }
fm { if (/^---$/) fm = 0; next }
sh && /^[ \t]*#/ { next }
!sh && /^[ \t]*```/ { code = !code; next }
code { next }
{
  s = $0; gsub(/\\`/, "`", s); n = split(s, P, "`")
  for (i = 2; i <= n; i += 2) {
    c = P[i]; sub(/^![ ]?/, "", c); w = c; while (w ~ /^[A-Z_]+=[^ ]* /) sub(/^[A-Z_]+=[^ ]* /, "", w)
    sub(/ .*/, "", w)
    if (w ~ /^(harbor|gh|git|uv|uvx|bun|bunx|npm|npx|pip|sh|bash|curl|just|cu|gcx|mx|jq|cat|grep|find|rm|ps|launchctl|docker|touch|python3?|ruff|gate-[a-z-]+(\.sh)?|ci-wait|wait-for|lint-[a-z]+|test-suite-[a-z]+|worktree)$/ \
        || w ~ /^(<config dir>|<cfg>|\{cfg\}|~|\.|\.agents|bin|\$[A-Z_a-z{}]+)?\/[^ ]*\.sh$/ || c ~ /^<config dir>\/bin\// \
        || (c ~ / / && w ~ /^((\.\/|[a-z-]+\/)*[a-z][a-z0-9_.-]*|\$[A-Z]+|'"\$[A-Z]+"')$/)) print f "\t" c
  }
}
