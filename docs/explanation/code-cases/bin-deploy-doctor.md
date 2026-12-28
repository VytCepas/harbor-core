---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-doctor.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-doctor.sh, lines 5-10 (before this edit)

```text
WHY THIS EXISTS, precisely. B9 was filed because a missing `jq` made every
guard exit 0 on 'rm -rf /' — the floor did not fail loudly, it failed OPEN and
silently. B9 fixed that one dependency. Nothing enumerates the other nineteen.

So each row here names WHAT BREAKS, not just whether the binary is present. A
prober that prints "gitleaks: missing" and stops has told you the cheap half.
```

## bin/deploy-doctor.sh, lines 13-19 (before this edit)

```text
--help BEFORE ANY WORK (S4, harbor#140). Placed immediately after strict mode
so it is the first executable line: a --help that reaches an argument parser is
a --help that a script with no parser ignores, and this file had none. Measured
2026-08-20: a sweep of `bin/*.sh --help` ran past five minutes because at least
one script treated the flag as a request to do work, and five of the scripts
with no --help at all are mutators. The text is the header, read out of THIS
file at runtime, so a help message cannot drift from what the script says it is.
```

## bin/deploy-doctor.sh, lines 141-156 (before this edit)

```text
Which grep actually answers matters more than whether one exists.

ASK THE LIBRARY, DO NOT SCRAPE IT (harbor#371). This line used to
sed the FLOOR_GREP assignment out of library-admission.sh and print what was left. That
assignment is `FLOOR_GREP="${_fg:-$( [ -x /usr/bin/grep ] && echo … )}"`, so the
scrape returned the SUBSTITUTION EXPRESSION and the report printed
    FLOOR_GREP pin : $( [ -x /usr/bin/grep ] && echo /usr/bin/grep || echo grep )
where the floor actually resolves /usr/bin/grep. A report whose stated purpose
is "which grep actually answers" was printing source instead of the answer —
the same copy-versus-derive defect the T-rules police in prose, one layer down
in the tool that is supposed to detect it.

Sourced in a SUBSHELL so guard-lib's definitions cannot leak into this script,
and with a visible fallback: if the library cannot be read the line says so
rather than printing an empty pin, which would read as "unset" and is a
different and much more alarming claim.
```

## bin/deploy-doctor.sh, lines 162-169 (before this edit)

```text
THE CAVEAT IS UNCONDITIONAL, AND IT WAS NOT. It sat on the all-present branch
alone, so it printed only when nothing was missing and nothing was degraded —
and doctor-test asserts on it, which made that arm fail on every box carrying a
single gap. Backwards twice over: a reader looking at a table of mostly-`ok`
rows with one MISSING is the one most at risk of reading availability as
correctness, and a suite arm that can only pass on a perfect box is an arm that
reports the box rather than the code. Measured 2026-09-06 — doctor-test was
11/1 here and on main, for this reason alone.
```
