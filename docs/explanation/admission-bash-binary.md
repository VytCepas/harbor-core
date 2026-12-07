---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# The admission-bash binary

`go/admission-bash/` is a Go port of `bin/admission-bash.sh`, with its library and normalizer (D6).
It reads the same PreToolUse payload and gives the same exit code, stdout and stderr. It is not a second guard. It is the
sh guard's rules, compiled. Through the wrapper a Bash call costs about 0.08 CPU-s rather than about 1.6
(`sh admission-hook.sh` with each, `p2-typical`, median of 7, measured 2026-12-01 at a load average near 30).

## Built on the box, never shipped

`bin/admission-install.sh` compiles it into `<cfg>/bin/admission-bash` from the checkout it runs from, and it does so
only when all of the following hold:

- The `go` it finds (on PATH, `/opt/homebrew/bin`, `/usr/local/go/bin` or `/usr/local/bin`) reports exactly the
  `toolchain` line of `go/admission-bash/go.mod`. `GOTOOLCHAIN=local` is set, so nothing is downloaded.
- `go build` succeeds.
- The **self-check** passes. The first 24 rows of `fixtures/admission-corpus.jsonl` that name no `@HOME@` go to the
  new binary and to `admission-bash.sh`, from one disposable copy of the guard tree. Exit code, stdout and stderr must
  be byte-identical.

The self-check ignores one kind of stderr line: GNU awk's `escape sequence ... treated as plain` warnings. They are
tool noise the sh guard prints on Linux, and the binary does not. The drift suite ignores the same lines.

## The sh guard stays the fallback

When any of the conditions above fails, the installer wires `admission-hook.sh admission-bash.sh` for Bash and Monitor
and prints the reason. That covers no Go, the wrong version, a failed build, any self-check difference, an installed
copy of the installer (it carries no Go source) and `HARBOR_ADMISSION_BINARY=0`. A binary left from an earlier run is
removed with its pin.

`admission-bash.sh` is installed and content-pinned either way. It is the fallback, and it is the reference the binary is
held to. Each run of the installer rewires the two rows in place, so exactly one of the two guards runs per row.

The test harness sets `HARBOR_ADMISSION_BINARY=0` in `t_init`, so a fixture wires the same guard on every host. A suite
that tests the binary sets the knob back to 1.

## The wrapper

`bin/admission-hook.sh` runs a guard whose name is not `*.sh` and that is an executable regular file as itself. It runs
every other guard under `sh`. Every fail-closed path holds for both: a missing or empty guard denies before the branch,
and any exit other than 0 or 2 is a deny. The interrupted-`printf` retry is for sh guards only. The binary recovers its
own panics and exits 2 with one `HELM FLOOR [bash:guard-crash]` line (`admission-bash --panic-probe` exercises it).
A runtime fatal error, such as running out of memory, is not a panic. It still exits 2, with Go's trace on stderr.

## Pinned like the guards (B6)

The installer writes `<cfg>/.helm-pins/admission-bash.sha256` from the bytes it just installed.
`bin/admission-integrity.sh` checks the binary in two ways:
- **Content.** It checks the binary's content against that pin, and it checks the binary whenever it is on disk, so a
  deleted pin reads as "no content pin".
- **Kill-switch.** It checks for the kill-switch as the string `HARBOR_ADMISSION_DISABLE` in its bytes, because a
  binary has no first line.

The Bash wiring check accepts either guard. `bin/admission-verify.sh` fires the binary directly, alongside the sh guard.
`bin/admission-remove.sh` deletes the binary with the floor.

## The two cannot drift

`tests/admission/bash-binary/drift.test.sh` runs every payload of the repo's own corpora through both implementations
and fails on any difference. Its last section rewords one rule's message in a copy of the sh guard and requires the
comparison to see it. A change to `bin/admission-bash.sh`, `bin/library-admission.sh`, `bin/admission-normalize.awk` or
`go/admission-bash/` selects that suite.

The port mirrors the tools the sh guard runs on macOS, which are listed below. On a Linux runner (GNU grep, gawk, GNU
sed, dash), the corpus measured identical apart from the gawk warnings above. A rule that leans on a tool's corner case
(an empty regex alternative, an awk `-v` escape) has to be written the same way in both implementations.

- BSD grep, which is TRE
- The one-true-awk 20200816
- BSD sed
- bash 3.2 as `sh`

## Not covered

Member boxes run guards through `member-dispatch.sh`'s table, and there the sh guard stays.
