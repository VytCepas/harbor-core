#!/usr/bin/env sh
# bin/skill-catalog.sh (harbor#646, harbor#1149): the TRACKED book lists only the skills the checkout tracks and is the same
# bytes on every machine; the INSTALLED book lists everything the config dir holds, its CLI table and the private layer's
# router rows included. The generator runs from a copy of the tree, so the real tracked book is never touched.
. "$(dirname "$0")/../../lib/core.sh"; t_init
R="$T_TMP/root"; mkdir -p "$R/bin" "$R/skills/skill-catalog" "$R/skills/alpha" "$R/skills/beta" "$R/vendor/skills/vend" "$R/contracts" "$T_TMP/neutral"
cp "$T_ROOT/bin/skill-catalog.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/scope-roots.sh" "$T_ROOT/bin/deploy-install-lib.sh" "$R/bin/"
cp "$T_ROOT/bin/skill-install.sh" "$T_ROOT/bin/skill-collision-verify.sh" "$T_ROOT/bin/library-fs.sh" "$R/bin/"
cp "$T_ROOT/contracts/roots.tsv" "$T_ROOT/contracts/catalog-non-tools.tsv" "$R/contracts/"
printf 'skill\tsituation\tfallback\nalpha\tAlpha work\tdo alpha by hand\nbeta\tBeta work\t-\nmissing\tA skill nobody ships\t-\nskill-catalog\tThe catalog\t-\n' > "$R/contracts/skill-book-router.tsv"
printf -- '---\nname: alpha\ndescription: "Alpha. USE WHEN alpha work."\ndisable-model-invocation: true\n---\n' > "$R/skills/alpha/SKILL.md"
printf -- '---\nname: beta\ndescription: "Beta from skills. USE WHEN beta work."\n---\n' > "$R/skills/beta/SKILL.md"
printf -- '---\nname: vend\ndescription: "Vendored. USE WHEN vend work."\n---\n' > "$R/vendor/skills/vend/SKILL.md"
# The box: a skill nothing tracks, a tool, a directory in the tool dir, and a checkout that carries its own .claude/skills.
SK="$HOME/.claude/skills"; mkdir -p "$SK/boxonly" "$SK/skill-catalog" "$HOME/.local/bin/__pycache__"
printf -- '---\nname: boxonly\ndescription: "Box only. USE WHEN boxonly work."\n---\n' > "$SK/boxonly/SKILL.md"
# What skill-install.sh --all leaves in the config dir: the installed skills, ahead of the book (a name in both trees is a collision now, see the DEFECTS section below).
cp -R "$R/vendor/skills/vend" "$SK/"; cp -R "$R/skills/alpha" "$R/skills/beta" "$SK/"
printf '#!/bin/sh\n' > "$HOME/.local/bin/tool"; chmod +x "$HOME/.local/bin/tool"
GOV="$T_TMP/gov"; mkdir -p "$GOV/.claude/skills/gamma"
printf -- '---\nname: gamma\ndescription: "Gamma. USE WHEN gamma work."\n---\n' > "$GOV/.claude/skills/gamma/SKILL.md"
NOPRIV="$T_TMP/nopriv"; mkdir -p "$NOPRIV"
TRACKED="$R/skills/skill-catalog/SKILL.md"; LIVEBOOK="$SK/skill-catalog/SKILL.md"
# The book is itself a skill, so it is in its own tables once installed: seed both copies as skills-install leaves them.
cp "$T_ROOT/skills/skill-catalog/SKILL.md" "$TRACKED"; cp "$T_ROOT/skills/skill-catalog/SKILL.md" "$LIVEBOOK"
book() { (cd "$1" && unset CLAUDE_CONFIG_DIR && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-catalog.sh" ${2:+"$2"} 2>&1); }
inst() { (cd "$R" && unset CLAUDE_CONFIG_DIR && HARBOR_SCOPE_PRIVATE="${PRIVDIR:-$NOPRIV}" sh "$R/bin/skill-catalog.sh" install "$@" 2>&1); }

t_section "the tracked book is written from a neutral cwd"
t_has "write succeeds" "$(book "$T_TMP/neutral")" "ok: wrote skills/skill-catalog/SKILL.md"
T1="$(cat "$TRACKED")"

t_section "the tracked book lists the skills the checkout tracks, and only those"
t_has "a skill/ skill has its row, in the hidden table" "$T1" '| `alpha` | core | Alpha.'
t_has "a skills/ skill is listed" "$T1" '| `beta` | core | Beta from skills.'
t_hasnt "a vendor/skills skill is not listed: that tree is dev-layer, absent from the export" "$T1" '`vend`'
t_eq "a name in skills/ is listed once" 1 "$(grep -c '^- `beta` ' "$TRACKED")"
# Positive control: without skills/beta the book has no beta row at all, so the vendored one never stands in.
mv "$R/skills/beta" "$T_TMP/beta-held"; book "$R" >/dev/null
t_hasnt "...and a checkout without skills/beta lists no beta" "$(cat "$TRACKED")" 'Beta from'
mv "$T_TMP/beta-held" "$R/skills/beta"; book "$R" >/dev/null
t_eq "...and putting skills/beta back restores the book" "$T1" "$(cat "$TRACKED")"
t_hasnt "a skill only the box holds is not in the tracked book" "$T1" 'boxonly'
t_hasnt "a repo-scoped skill never enters the book (harbor#646)" "$T1" 'gamma'
t_hasnt "the tracked book carries no tool: ~/.local/bin is the box's" "$T1" '| `tool` |'
t_has "...and says so" "$T1" 'The tracked book lists none'

t_section "the tracked book is the same bytes whatever machine writes it"
OTHER="$T_TMP/otherhome"; mkdir -p "$OTHER/.claude/skills/zzz" "$OTHER/.local/bin"
printf -- '---\nname: zzz\ndescription: "Zzz. USE WHEN zzz work."\n---\n' > "$OTHER/.claude/skills/zzz/SKILL.md"; printf '#!/bin/sh\n' > "$OTHER/.local/bin/othertool"; chmod +x "$OTHER/.local/bin/othertool"
(cd "$GOV" && HOME="$OTHER" CLAUDE_CONFIG_DIR="$OTHER/.claude" HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-catalog.sh" >/dev/null 2>&1)
t_eq "another HOME, config dir, cwd and tool dir: byte-identical" "$T1" "$(cat "$TRACKED")"
t_exit "--check from \$HOME" 0 book "$HOME" --check
t_exit "--check from the generator's repo root" 0 book "$R" --check
t_exit "--check from a checkout with its own .claude/skills" 0 book "$GOV" --check
t_has "a current book says so" "$(book "$GOV" --check)" "ok: current"
t_eq "--check never writes" "$T1" "$(cat "$TRACKED")"

t_section "a stale tracked book fails with its fix, and a new tracked skill makes it stale"
printf 'stale\n' >> "$TRACKED"
t_exit "--check on a stale book" 1 book "$R" --check
t_has "the stale FAIL names its fix" "$(book "$R" --check)" "fix: sh bin/skill-catalog.sh"
book "$R" >/dev/null
t_exit "regenerated, it is current again" 0 book "$R" --check
mkdir -p "$R/skills/delta"; printf -- '---\nname: delta\ndescription: "Delta. USE WHEN delta work."\n---\n' > "$R/skills/delta/SKILL.md"
t_exit "a core skill with no router row is a defect, never a stale book (--check exits 3)" 3 book "$R" --check
t_has "...and it says which skill needs the row" "$(book "$R" --check)" 'the skill `delta` has no situation row in contracts/skill-book-router.tsv'
cp "$R/contracts/skill-book-router.tsv" "$T_TMP/router.delta"; printf 'delta\tDelta work\t-\n' >> "$R/contracts/skill-book-router.tsv"
t_exit "a skill the repo gained since the last write makes --check red" 1 book "$R" --check
book "$R" >/dev/null; t_has "...and the write adds its row" "$(cat "$TRACKED")" '| `delta` |'
rm -rf "$R/skills/delta"; cp "$T_TMP/router.delta" "$R/contracts/skill-book-router.tsv"; book "$R" >/dev/null
t_eq "...and dropping it takes the row out again" "$T1" "$(cat "$TRACKED")"
SUM0="$(cksum < "$TRACKED")"
t_exit "a mistyped flag is a usage error (exit 2)" 2 book "$R" --chekc
t_exit "install is not the default: a stray word is a usage error" 2 book "$R" extra
t_eq "...and a typo leaves the book it was asked to check untouched" "$SUM0" "$(cksum < "$TRACKED")"

t_section "the start-here rows follow the book: a row whose skill is not listed is not printed"
t_has "a listed skill is routed" "$T1" '| Alpha work | `alpha` |'
t_has "...in the file's order" "$T1" '| Beta work | `beta` |'
t_hasnt "a routed skill nobody ships is dropped" "$T1" 'A skill nobody ships'
t_hasnt "the worked example that names two siblings is dropped with them" "$T1" 'both look right'
# Positive controls: the same phrases print once the skills they need are tracked.
for _s in missing measurement-debug reporting-apis; do
  mkdir -p "$R/skills/$_s"; printf -- '---\nname: %s\ndescription: "Stand-in. USE WHEN %s work."\n---\n' "$_s" "$_s" > "$R/skills/$_s/SKILL.md"
done
book "$R" >/dev/null; T1B="$(cat "$TRACKED")"
t_has "...a routed skill's row prints once the checkout ships it" "$T1B" 'A skill nobody ships'
t_has "...and the worked example prints once both siblings are tracked" "$T1B" 'both look right'
rm -rf "$R/skills/missing" "$R/skills/measurement-debug" "$R/skills/reporting-apis"; book "$R" >/dev/null
t_eq "...and dropping them restores the book" "$T1" "$(cat "$TRACKED")"

t_section "install: a dry run writes nothing and says what it would do"
SEED="$(cksum < "$LIVEBOOK")"
t_has "the dry run says it would update" "$(inst --live)" "would update"
t_eq "...and writes nothing: the installed book is the seed" "$SEED" "$(cksum < "$LIVEBOOK")"
t_exit "--check on the seed (the core book skills-install leaves) is red: it lacks the box's skills" 1 inst --check --live
t_exit "a target is required" 2 inst
t_exit "the tracked file is not a target: --dir onto the live dir without --live is refused" 1 inst --dir "$HOME/.claude"

t_section "install: the installed book lists the box's skills, the tracked ones and the CLIs"
SUMT="$(cksum < "$TRACKED")"
t_exit "install --apply --live exits 0" 0 inst --apply --live
B1="$(cat "$LIVEBOOK")"
t_has "the box's own skill has its row" "$B1" '| `boxonly` | box | Box only.'
t_has "...and a line in the trigger index with the installed path" "$B1" '- `boxonly` — `~/.claude/skills/boxonly/SKILL.md` — boxonly work.'
t_has "the box's skill is listed in the table of skills in the listing" "$B1" '| `boxonly` | box | Box only.'
t_has "an executable gets a CLI row" "$B1" '| `tool` |'
t_hasnt "a directory gets no CLI row" "$B1" '__pycache__'
t_eq "the tracked book was not touched by the install" "$SUMT" "$(cksum < "$TRACKED")"
t_exit "--check agrees" 0 inst --check --live
t_has "a second --apply finds it current" "$(inst --apply --live)" "installed book: current"
LIVEIDX="${SK%/skills}/INDEX.md"
t_has "the install also puts INDEX.md in the config dir" "$(cat "$LIVEIDX" 2>/dev/null)" '# Moment index'
t_exit "...and --check is current for both files" 0 inst --check --live
cp "$LIVEIDX" "$T_TMP/liveidx.keep"; printf 'edit\n' >> "$LIVEIDX"
t_exit "RED: a drifted installed INDEX.md makes --check stale" 1 inst --check --live
inst --apply --live >/dev/null; t_eq "...and an --apply writes it back" "$(cat "$T_TMP/liveidx.keep")" "$(cat "$LIVEIDX")"
# a guard accepts a gate tool by its physical path alone, so the installed index spells it (harbor#1936); the tracked one keeps the placeholder
_cfgp="$(CDPATH='' cd -P -- "${SK%/skills}" && pwd -P)"; cp "$R/contracts/skill-book-router.tsv" "$T_TMP/router.keep"
sed -e 's|do alpha by hand|run `<config dir>/bin/a.sh` or `<config dir>/bin/b.sh`|' -e 's|Beta work|Beta work with <config dir>/bin/c.sh|' "$T_TMP/router.keep" > "$R/contracts/skill-book-router.tsv"
inst --apply --live >/dev/null; t_has "the installed index spells the config dir, each time" "$(cat "$LIVEIDX")" "run \`$_cfgp/bin/a.sh\` or \`$_cfgp/bin/b.sh\`"
t_has "...and so does the installed book" "$(cat "$LIVEBOOK")" "Beta work with $_cfgp/bin/c.sh"
t_exit "...and --check holds both to that" 0 inst --check --live
book "$R" >/dev/null; t_has "...while the tracked one keeps the placeholder" "$(cat "$R/docs/agent/INDEX.md")" 'run `<config dir>/bin/a.sh` or `<config dir>/bin/b.sh`'
cat "$T_TMP/router.keep" > "$R/contracts/skill-book-router.tsv"; inst --apply --live >/dev/null; book "$R" >/dev/null
mkdir -p "$SK/laterskill"; printf -- '---\nname: laterskill\ndescription: "Later. USE WHEN later work."\ndisable-model-invocation: true\n---\n' > "$SK/laterskill/SKILL.md"
t_exit "a skill installed since makes --check red" 1 inst --check --live
t_has "...and the fix is the install" "$(inst --check --live)" "install --apply --live"
inst --apply --live >/dev/null; t_has "...and the install adds the row" "$(cat "$LIVEBOOK")" '| `laterskill` |'
rm -rf "$SK/laterskill"; inst --apply --live >/dev/null
t_eq "...and removing it takes the row out: the book is the one it was" "$B1" "$(cat "$LIVEBOOK")"
BL="$(git hash-object "$LIVEBOOK")"
t_eq "the install manifest records the installed bytes" "$BL" "$(awk '$3 == "skills/skill-catalog/SKILL.md" { b = $1 } END { print b }' "$HOME/.claude/.harbor-manifest")"
t_eq "the pre-run copy of the book is kept" yes "$(find "$HOME/.claude/backups/skill-catalog" -name SKILL.md 2>/dev/null | grep -q . && echo yes || echo no)"

t_section "install: skills-install composes the book instead of copying the tracked one over it (harbor#1149)"
# The tracked book lists what the checkout ships and the composed one what the box holds. skills-install used to treat the book as an
# ordinary payload: its listing called the composed book DRIFTED after every deploy, and the one-skill apply the contract documents
# replaced it with the tracked one, so every box and pack row and the whole CLI table were gone until the next deploy.
sk() { (cd "$R" && unset CLAUDE_CONFIG_DIR && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-install.sh" "$@" --live 2>&1); }
COMP="$(cat "$LIVEBOOK")"
t_has "the composed book carries what only the box holds (the control for the assertions below)" "$COMP" '| `boxonly` |'
t_has "...and its CLI table" "$COMP" '| `tool` |'
t_exit "the dry run over the composed book exits 0" 0 sk skill-catalog
t_has "...and says it is current, not drifted" "$(sk skill-catalog)" "skill-catalog: current"
t_has "the listing says current too" "$(sk)" "skill-catalog: current"
t_hasnt "...and never drifted" "$(sk)" "skill-catalog: DRIFTED"
t_exit "the one-skill apply over the composed book exits 0" 0 sk skill-catalog --apply
t_eq "...and leaves the composed book as it was: the tracked book was not installed over it" "$COMP" "$(cat "$LIVEBOOK")"
mkdir -p "$SK/laterskill"; printf -- '---\nname: laterskill\ndescription: "Later. USE WHEN later work."\ndisable-model-invocation: true\n---\n' > "$SK/laterskill/SKILL.md"
t_has "a skill installed since makes the book drifted, as the generator says" "$(sk skill-catalog)" "skill-catalog: would update (drifted)"
t_exit "...the dry run still exits 0, a plan being no refusal" 0 sk skill-catalog
t_has "...and the listing calls a stale book DRIFTED, so the 'never drifted' check above can fail" "$(sk)" "skill-catalog: DRIFTED"
sk skill-catalog --apply >/dev/null
t_has "...and the one-skill apply adds its row" "$(cat "$LIVEBOOK")" '| `laterskill` |'
t_has "...keeping the box's own rows and the CLI table" "$(cat "$LIVEBOOK")" '| `boxonly` |'
t_exit "...so the generator agrees" 0 inst --check --live
t_eq "the manifest records the composed bytes after the one-skill apply" "$(git hash-object "$LIVEBOOK")" "$(awk '$3 == "skills/skill-catalog/SKILL.md" { b = $1 } END { print b }' "$HOME/.claude/.harbor-manifest")"
rm -rf "$SK/laterskill"; inst --apply --live >/dev/null
t_eq "...and removing the skill and composing again is the book it was" "$COMP" "$(cat "$LIVEBOOK")"
# A live file whose bytes no commit and no install record holds is still refused: the manifest row the install writes is what lets
# the composed book through, and a hand edit has no row.
cp "$LIVEBOOK" "$T_TMP/composed.keep"; printf 'a hand edit\n' >> "$LIVEBOOK"
t_exit "a hand edit the manifest has never seen is still refused" 1 sk skill-catalog
t_exit "...and the refused apply is a refusal too (exit 1)" 1 sk skill-catalog --apply
t_has "...and the refused apply wrote nothing: the hand edit is still there" "$(cat "$LIVEBOOK")" "a hand edit"
cp "$T_TMP/composed.keep" "$LIVEBOOK"
cp "$R/contracts/skill-book-router.tsv" "$T_TMP/router.keep"; printf 'exampletool\n' >> "$R/contracts/skill-book-router.tsv"
t_exit "a router the generator cannot read fails the one-skill apply" 1 sk skill-catalog --apply
t_has "...saying the installed book was not touched" "$(sk skill-catalog --apply)" "so it was not touched"
t_eq "...and the installed book is as it was" "$COMP" "$(cat "$LIVEBOOK")"
t_has "the listing says it cannot tell, rather than drifted" "$(sk)" "cannot say whether the installed book is current"
cp "$T_TMP/router.keep" "$R/contracts/skill-book-router.tsv"
# --all installs the book LAST: vend sits after skill-catalog in the loop, and the book lists what the run installed.
skall() { (cd "$R" && unset CLAUDE_CONFIG_DIR && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-install.sh" "$@" 2>&1); }
FRESH="$HOME/freshcfg"; mkdir -p "$FRESH"
t_exit "--all onto an empty config dir exits 0" 0 skall --all --apply --dir "$FRESH"
t_has "the book --all composed lists a skill installed after it in the loop" "$(cat "$FRESH/skills/skill-catalog/SKILL.md")" '| `vend` |'
t_has "...and one installed before it" "$(cat "$FRESH/skills/skill-catalog/SKILL.md")" '| `alpha` |'
t_exit "...and it is what the generator writes for that dir" 0 inst --check --dir "$FRESH"
t_eq "a second --all finds the book current and rewrites nothing" "$(cksum < "$FRESH/skills/skill-catalog/SKILL.md")" "$(skall --all --apply --dir "$FRESH" >/dev/null; cksum < "$FRESH/skills/skill-catalog/SKILL.md")"

t_section "install: a config dir that is not the live one is shown by its own path"
SCRATCH="$HOME/scratchcfg"; mkdir -p "$SCRATCH/skills/solo"
printf -- '---\nname: solo\ndescription: "Solo. USE WHEN solo work."\n---\n' > "$SCRATCH/skills/solo/SKILL.md"
t_exit "--dir onto a scratch config dir" 0 inst --apply --dir "$SCRATCH"
t_exit "...and a first install is a fixed point: the book it wrote lists itself, so --check finds it current" 0 inst --check --dir "$SCRATCH"
t_has "...with its own row" "$(cat "$SCRATCH/skills/skill-catalog/SKILL.md")" '| `skill-catalog` |'
t_has "its rows carry its path, \$HOME shortened" "$(cat "$SCRATCH/skills/skill-catalog/SKILL.md")" '`~/scratchcfg/skills/solo/SKILL.md`'
t_hasnt "...and it holds nothing of the live box" "$(cat "$SCRATCH/skills/skill-catalog/SKILL.md")" 'boxonly'
t_exit "a CLAUDE_CONFIG_DIR that disagrees with the target is a usage error (exit 2)" 2 env CLAUDE_CONFIG_DIR="$T_TMP/elsewhere" HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-catalog.sh" install --apply --live
t_exit "an install into a config dir with no skills dir is refused" 1 inst --apply --dir "$T_TMP/emptycfg"

t_section "the private layer's router rows: replace in place, append, and refuse what cannot be read"
PRIVDIR="$T_TMP/priv"; mkdir -p "$PRIVDIR"
printf '# private rows\nskill\tsituation\nalpha\tAlpha work, the private way\nboxonly\tBox only work\nnotinstalled\tNot installed anywhere\n' > "$PRIVDIR/skill-book-router.tsv"
inst --apply --live >/dev/null; B2="$(cat "$LIVEBOOK")"
t_has "a private row replaces the text of core's row for the same skill" "$B2" '| Alpha work, the private way | `alpha` |'
t_hasnt "...and the core text is gone from the table" "$B2" '| Alpha work | `alpha` |'
t_has "a private row for another skill is appended" "$B2" '| Box only work | `boxonly` |'
t_hasnt "a private row for a skill that is not installed is dropped" "$B2" 'Not installed anywhere'
# Positive control: install that skill and the same row prints.
mkdir -p "$SK/notinstalled"; printf -- '---\nname: notinstalled\ndescription: "Late. USE WHEN late work."\n---\n' > "$SK/notinstalled/SKILL.md"
inst --apply --live >/dev/null
t_has "...and the same private row prints once its skill is installed" "$(cat "$LIVEBOOK")" '| Not installed anywhere | `notinstalled` |'
rm -rf "$SK/notinstalled"; inst --apply --live >/dev/null
t_eq "replaced rows keep their place: alpha stays above beta" "alpha beta boxonly" "$(printf '%s\n' "$B2" | awk -F'`' '/^\| (Alpha|Beta|Box)/ { printf "%s ", $2 }' | sed 's/ $//')"
inst --apply --live >/dev/null
printf 'skill\tsituation\nalpha\n' > "$PRIVDIR/skill-book-router.tsv"
SUMB="$(cksum < "$LIVEBOOK")"
t_exit "a private row with a missing column refuses the whole read (exit 1)" 1 inst --apply --live
t_has "...naming the file and the line" "$(inst --apply --live)" "skill-book-router.tsv line 2: expected 2 columns, got 1"
t_eq "...and the installed book is as it was" "$SUMB" "$(cksum < "$LIVEBOOK")"
# --check has three answers (0 current, 1 stale, 3 cannot say): a row the generator cannot read is not a stale book, and lint T9 and X8
# send the reader of a stale book to a regenerate that would fail with the real error.
t_exit "--check over the unreadable row says it cannot answer (exit 3), not stale (exit 1)" 3 inst --check --live
t_has "...and names the row" "$(inst --check --live)" "skill-book-router.tsv line 2: expected 2 columns, got 1"
printf 'skill\tsituation\nalpha\tAlpha work\n' > "$PRIVDIR/skill-book-router.tsv"
printf 'zzz-late\n' >> "$LIVEBOOK"
t_exit "...while a book that is merely stale stays exit 1, so the two answers differ" 1 inst --check --live
inst --apply --live >/dev/null
cp "$R/contracts/skill-book-router.tsv" "$T_TMP/router.keep"; printf 'exampletool\n' >> "$R/contracts/skill-book-router.tsv"
t_exit "the tracked --check over an unreadable core row exits 3 as well" 3 book "$R" --check
t_has "...naming the line" "$(book "$R" --check)" "skill-book-router.tsv line 6: expected 2 columns, got 1"
t_exit "...the write mode keeps the standard's exit 1" 1 book "$R"
t_eq "...and the tracked book was not touched" "$T1" "$(cat "$TRACKED")"
cp "$T_TMP/router.keep" "$R/contracts/skill-book-router.tsv"
t_exit "...restored, the tracked --check is current again" 0 book "$R" --check
t_exit "an install --check into a config dir with no skills dir cannot answer (exit 3)" 3 inst --check --dir "$T_TMP/emptycfg"
t_exit "...and an --apply there is still the install standard's refusal (exit 1)" 1 inst --apply --dir "$T_TMP/emptycfg"
printf 'skill\tsituation\nalpha\tA\nalpha\tB\n' > "$PRIVDIR/skill-book-router.tsv"
t_has "a skill twice in one file is refused" "$(inst --apply --live)" "repeats the skill of line 2"
printf 'skill\tsituation\nbad name\tA\n' > "$PRIVDIR/skill-book-router.tsv"
t_has "a skill that is not a name is refused" "$(inst --apply --live)" "the skill is not"
printf 'skill\tstuff\nalpha\tA\n' > "$PRIVDIR/skill-book-router.tsv"
t_has "a wrong header is refused" "$(inst --apply --live)" "the header is not skill, situation"
printf 'skill\tsituation\nalpha\tAlpha work, the private way\n' > "$PRIVDIR/skill-book-router.tsv"
(cd "$R" && HARBOR_SCOPE_PRIVATE="$PRIVDIR" sh "$R/bin/skill-catalog.sh" >/dev/null 2>&1)
t_eq "the TRACKED book never reads the private layer: byte-identical with a router file present" "$T1" "$(cat "$TRACKED")"
unset PRIVDIR

t_section "a sibling's CLI contract: the tool from the private cli-contracts.tsv, the path from the registry (harbor#966, #1273)"
PRIV="$T_TMP/priv2"; mkdir -p "$PRIV"; printf 'calrepo\tcal-checkout\tworkload\t-\ntagrepo\ttag-checkout\tworkload\t-\n' > "$PRIV/repos.tsv"
printf '# c\ntool\trepo\tfile\tnote\ncal-read\tcalrepo\tAGENTS.md\t-\ntagx\ttagrepo\t-\t+ the `tagx` skill\ntagx-auth\t-\t-\tthe `tagx` skill access section\n' > "$PRIV/cli-contracts.tsv"
reg() { (cd "$R" && unset CLAUDE_CONFIG_DIR && PORT_ROOT="$T_TMP/pr" HARBOR_SCOPE_PRIVATE="$PRIV" sh "$R/bin/skill-catalog.sh" install --apply --live "$@" 2>&1); }
mkdir -p "$T_TMP/pr"
for _t in cal-read tagx tagx-auth; do printf '#!/bin/sh\n' > "$HOME/.local/bin/$_t"; chmod +x "$HOME/.local/bin/$_t"; done
reg >/dev/null
t_has "a registered repo gives its AGENTS.md" "$(cat "$LIVEBOOK")" "| \`cal-read\` | cli | \`$T_TMP/pr/cal-checkout/AGENTS.md\` |"
t_has "a repo row with no file gives its directory and the note" "$(cat "$LIVEBOOK")" "\`$T_TMP/pr/tag-checkout/\` + the \`tagx\` skill"
t_has "a row with no repo is its note" "$(cat "$LIVEBOOK")" "| \`tagx-auth\` | cli | the \`tagx\` skill access section |"
printf 'other\tx\tworkload\t-\n' > "$PRIV/repos.tsv"
t_exit "an unregistered sibling still writes the book" 0 reg
t_has "an unregistered repo is named, not guessed" "$(cat "$LIVEBOOK")" "repo \`calrepo\` not registered on this box"
t_hasnt "and no literal path is left in its place" "$(cat "$LIVEBOOK")" "/pr/calrepo"
printf 'tool\trepo\tfile\ncal-read\tcalrepo\tAGENTS.md\n' > "$PRIV/cli-contracts.tsv"
t_exit "a cli-contracts.tsv that does not read refuses the book" 1 reg
t_has "...naming the file" "$(reg)" "cli-contracts.tsv line 1: the header is not tool, repo, file, note"
EMPTY="$T_TMP/emptypriv"; mkdir -p "$EMPTY"
reg0() { (cd "$R" && unset CLAUDE_CONFIG_DIR && PORT_ROOT="$T_TMP/pr" HARBOR_SCOPE_PRIVATE="$EMPTY" sh "$R/bin/skill-catalog.sh" install --apply --live "$@" 2>&1); }
t_exit "with no private layer the book is still written" 0 reg0
t_has "no private layer: a sibling's tool has no contract, and says so" "$(cat "$LIVEBOOK")" "| \`cal-read\` | cli | **none yet** |"
t_hasnt "no private layer: nothing is called unregistered" "$(cat "$LIVEBOOK")" "not registered on this box"

t_section "tier is derived from where a skill lives; a non-tool leaves the CLI table (harbor#1010)"
printf '#!/bin/sh\n' > "$HOME/.local/bin/helper.sh"; printf '#!/bin/sh\n' > "$HOME/.local/bin/python3.12"; chmod +x "$HOME/.local/bin/helper.sh" "$HOME/.local/bin/python3.12"
t_exit "the book is written with a script and an interpreter on the tool dir" 0 reg0
TB="$(cat "$LIVEBOOK")"
t_has "a skills/ skill is tier core" "$TB" '| `alpha` | core |'
t_has "a vendor/skills/ skill is tier vendored" "$TB" '| `vend` | vendored |'
t_has "a skill nothing here tracks is tier box" "$TB" '| `boxonly` | box |'
t_has "a real tool is a cli row" "$TB" '| `tool` | cli |'
t_hasnt "a script is not a tool row" "$TB" '| `helper.sh` |'
t_hasnt "an interpreter is not a tool row" "$TB" '| `python3.12` |'
t_has "...and both are named once under the table, so nothing is silently dropped" "$TB" 'Not tools, so not rows (contracts/catalog-non-tools.tsv): `helper.sh`, `python3.12`'
t_eq "the retired alias bin/skill-book.sh and its skill stub are gone" "" "$(find "$T_ROOT/bin/skill-book.sh" "$T_ROOT/skills/skill-book" 2>/dev/null)"

t_section "manifest drift: every installed skill has a manifest row, and every skill row an installed skill (harbor#1010)"
MFD="$T_TMP/mfcfg"; mkdir -p "$MFD/skills/one" "$MFD/skills/two" "$MFD/.harbor-packs"
for _s in one two; do printf -- '---\nname: %s\ndescription: "X. USE WHEN x."\n---\n' "$_s" > "$MFD/skills/$_s/SKILL.md"; done
mfi() { (cd "$R" && unset CLAUDE_CONFIG_DIR && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-catalog.sh" install --manifest --dir "$MFD" 2>&1); }
mfx() { mfi >/dev/null; echo $?; }
t_eq "no manifest at all is unchecked (3), never a green" 3 "$(mfx)"
printf '# .harbor-manifest\nabc 100644 skills/one/SKILL.md skills-install deadbeef\n' > "$MFD/.harbor-manifest"
printf 'F\tskills/two/SKILL.md\n' > "$MFD/.harbor-packs/pk.tsv"
t_eq "one skill in the deploy manifest and one in a pack's is clean" 0 "$(mfx)"
t_has "...and says how many it judged" "$(mfi)" 'every one of the 2 installed skill(s) has a manifest row'
mkdir -p "$MFD/skills/three"; printf -- '---\nname: three\ndescription: "X. USE WHEN x."\n---\n' > "$MFD/skills/three/SKILL.md"
t_eq "a hand-installed skill with no row is red" 1 "$(mfx)"
t_has "...and named" "$(mfi)" 'installed skill three has no row'
rm -rf "$MFD/skills/three"; printf 'abc 100644 skills/ghost/SKILL.md skills-install deadbeef\n' >> "$MFD/.harbor-manifest"
t_eq "a manifest row whose skill is gone is red" 1 "$(mfx)"
t_has "...and named" "$(mfi)" 'manifest row for skill ghost names a skill that is not installed'
printf 'abc 100644 skills/alpha/SKILL.md skills-install deadbeef\n' >> "$MFD/.harbor-manifest"
MFO="$(mfi)"
t_eq "each finding carries its own fix line (the contract warning never prints)" 0 "$(printf '%s\n' "$MFO" | grep -c 'no fix line followed')"
t_has "a stale row for a skill the checkout no longer ships is fixed by the prune" "$MFO" "fix: sh bin/deploy.sh --prune --apply --dir"
t_has "a row for a skill the checkout still ships is fixed by reinstalling it" "$(printf '%s\n' "$MFO" | grep -- '--only skills --dir')" "mfcfg' alpha"

t_section "a malformed skill is a visible defect, never a blank cell (harbor#158 b)"
book "$R" >/dev/null; CLEAN="$(cat "$TRACKED")"
t_hasnt "a clean checkout prints no DEFECTS section" "$CLEAN" '## DEFECTS'
mkdir -p "$R/skills/nodesc" "$R/skills/nofm" "$R/skills/wrongname"
printf -- '---\nname: nodesc\n---\nbody\n' > "$R/skills/nodesc/SKILL.md"
printf 'no frontmatter at all\n' > "$R/skills/nofm/SKILL.md"
printf -- '---\nname: other\ndescription: "Wrong name. USE WHEN wrong."\n---\n' > "$R/skills/wrongname/SKILL.md"
t_exit "writing the book over malformed skills exits 1" 1 book "$R"
t_exit "--check over them is 3: the generator cannot say, which is not STALE" 3 book "$R" --check
MAL="$(cat "$TRACKED")"
t_has "the book names a skill with no description in a DEFECTS section" "$MAL" '**malformed** — skills/nodesc has no single-line description'
t_has "...one with no frontmatter" "$MAL" 'skills/nofm/SKILL.md has no YAML frontmatter'
t_has "...and one whose name is not its directory" "$MAL" 'skills/wrongname declares name: other'
t_eq "the DEFECTS section sits above the first table" 1 "$(awk '/^## DEFECTS/ { d = NR } /^## Start here/ { s = NR } END { print (d > 0 && d < s) }' "$TRACKED")"
t_has "the FAIL line carries a fix line (the logging contract)" "$(book "$R" --check)" 'fix: fix the skill it names'
rm -rf "$R/skills/nodesc" "$R/skills/nofm" "$R/skills/wrongname"; book "$R" >/dev/null
t_eq "...and removing them restores the clean book" "$CLEAN" "$(cat "$TRACKED")"

t_section "two skills with one directory name collide loudly (harbor#158 c)"
mkdir -p "$R/vendor/skills/beta"; printf -- '---\nname: beta\ndescription: "Beta from vendor. USE WHEN vendor beta work."\n---\n' > "$R/vendor/skills/beta/SKILL.md"
t_exit "a name in skills/ and vendor/skills/ fails the check" 3 book "$R" --check
t_has "...and says which two" "$(book "$R" --check)" 'the directory name beta is taken more than once: skills/beta, vendor/skills/beta'
t_has "...and that both declare the same name" "$(book "$R" --check)" 'two directories declare name: beta: skills/beta, vendor/skills/beta'
rm -rf "$R/vendor/skills/beta"; book "$R" >/dev/null
t_exit "...and removing the copy clears it" 0 book "$R" --check
# Case collisions exist only on a case-sensitive disk; on a case-insensitive one ALPHA would BE alpha, so the probe skips.
if [ ! -d "$R/skills/ALPHA" ]; then
  mkdir -p "$R/skills/ALPHA"; printf -- '---\nname: ALPHA\ndescription: "Cased. USE WHEN cased."\n---\n' > "$R/skills/ALPHA/SKILL.md"
  t_has "two names that differ only by case collide too" "$(book "$R" --check)" 'the directory name alpha is taken more than once'
  rm -rf "$R/skills/ALPHA"; book "$R" >/dev/null
fi

t_section "the tracked book is a pure function of the checkout: T9 reads no mutable host state (harbor#158 e)"
# Poison every host input the installed book reads: a broken skill and a collision in the live config dir, a tool dir with a tool, a private layer.
POI="$T_TMP/poison"; mkdir -p "$POI/.claude/skills/hostbad" "$POI/.claude/skills/Alpha" "$POI/.local/bin" "$POI/priv"
printf 'not a skill\n' > "$POI/.claude/skills/hostbad/SKILL.md"; printf '#!/bin/sh\n' > "$POI/.local/bin/hosttool"; chmod +x "$POI/.local/bin/hosttool"
printf 'skill\tsituation\nhostbad\tpoisoned\n' > "$POI/priv/skill-book-router.tsv"
t_eq "the clean tracked book is current" "$CLEAN" "$(cat "$TRACKED")"
t_exit "--check ignores a poisoned HOME, config dir, tool dir and private layer" 0 sh -c "cd '$R' && HOME='$POI' CLAUDE_CONFIG_DIR='$POI/.claude' HARBOR_SCOPE_LOCAL_BIN='$POI/.local/bin' HARBOR_SCOPE_PRIVATE='$POI/priv' sh '$R/bin/skill-catalog.sh' --check >/dev/null 2>&1"
# The control: the same poison is real, because the INSTALLED book does read it.
(cd "$R" && HOME="$POI" CLAUDE_CONFIG_DIR="$POI/.claude" HARBOR_SCOPE_LOCAL_BIN="$POI/.local/bin" HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R/bin/skill-catalog.sh" install --apply --live >/dev/null 2>&1)
t_has "control: the installed book lists the host's tool, so the poison above reaches a generator that reads the host" "$(cat "$POI/.claude/skills/skill-catalog/SKILL.md" 2>/dev/null)" 'hosttool'
t_hasnt "the tracked book names neither the host's broken skill nor its tool" "$(cat "$TRACKED")" 'hostbad'

t_section "commands and tools: every verb and Agent-facing tool has a row, and every row has something behind it (harbor#1010)"
R2="$T_TMP/root2"; rm -rf "$R2"; cp -R "$R" "$R2"
cp "$T_ROOT/bin/skill-catalog.sh" "$R2/bin/"
printf '#!/bin/sh\nVERBS="\nalpha\talpha.sh\tno\tthe alpha thing\nbeta\tbeta.sh\tno\tthe beta thing\n"\n' > "$R2/bin/harbor"
printf '#!/bin/sh\n' > "$R2/bin/waiter.sh"; printf '#!/bin/sh\n' > "$R2/bin/quiet.sh"; printf '#!/bin/sh\n' > "$R2/bin/late.sh"
CLI0='| Script | Why |\n|---|---|\n| `waiter.sh` | **Agent-facing.** waits |\n| `quiet.sh` | internal, nobody calls it |\n'
LATE_MARK='| `late.sh` | **Agent-facing.** registered |\n'
LATE_ROW='tool\tlate.sh\tbe late\tyou are late\tsh bin/late.sh\t-\n'
# mk <extra rows>: the agent-tools.tsv with full coverage of the fixture (alpha, beta, beta sub, waiter.sh) plus the extra rows.
mk() { printf 'kind\tname\tsituation\tuse_when\tinvocation\tfallback\nverb\talpha\tdo alpha\tyou need alpha\tharbor alpha --now\t-\nverb\tbeta\tdo beta\tyou need beta\tharbor beta\t-\nverb\tbeta sub\tdo beta sub\tyou need beta sub\tharbor beta sub X\t-\ntool\twaiter.sh\twait on a thing\tyou wait on a thing\tsh bin/waiter.sh <id> --timeout N\twait by hand\n' > "$R2/contracts/agent-tools.tsv"; printf "$1" >> "$R2/contracts/agent-tools.tsv"; }
cli() { printf "$CLI0$1" > "$R2/contracts/cli.md"; }
cov() { (cd "$R2" && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R2/bin/skill-catalog.sh" --coverage 2>&1); }
bk() { (cd "$R2" && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R2/bin/skill-catalog.sh" "$@" 2>&1); }
mk ''; cli ''
t_exit "complete coverage is green" 0 cov
bk >/dev/null; C2="$(cat "$R2/skills/skill-catalog/SKILL.md")"
t_has "a verb is a row with its use-when and exact invocation" "$C2" '| `harbor alpha` | do alpha: you need alpha | `harbor alpha --now` |'
t_has "a sub-verb row is listed under its verb" "$C2" '| `harbor beta sub` | do beta sub: you need beta sub | `harbor beta sub X` |'
t_has "an Agent-facing tool is a row" "$C2" '| `waiter.sh` | wait on a thing: you wait on a thing | `sh bin/waiter.sh <id> --timeout N` |'
t_hasnt "a script cli.md does not mark is not a row" "$C2" 'quiet.sh'
t_has "the trigger index carries the invocation on the verb's own line" "$C2" '- `harbor alpha` — do alpha: you need alpha — `harbor alpha --now`'
# RED: a tool registered Agent-facing in cli.md with no row.
cli "$LATE_MARK"
t_exit "a script marked Agent-facing with no row is red" 1 cov
t_has "...and says which one and where to fix it" "$(cov)" '`late.sh` is marked Agent-facing in contracts/cli.md and has no row in contracts/agent-tools.tsv'
t_exit "...and the generated book refuses it (--check exits 3, never offers a regenerate)" 3 bk --check
mk "$LATE_ROW"
t_exit "...and adding its row turns it green" 0 cov
# RED: a verb in bin/harbor with no row.
cp "$R2/bin/harbor" "$T_TMP/harbor.keep"
printf '#!/bin/sh\nVERBS="\nalpha\talpha.sh\tno\tthe alpha thing\nbeta\tbeta.sh\tno\tthe beta thing\ngamma\tgamma.sh\tno\ta new verb\n"\n' > "$R2/bin/harbor"
t_has "a verb of bin/harbor with no row is red" "$(cov)" 'the harbor verb `gamma` has no row'
cp "$T_TMP/harbor.keep" "$R2/bin/harbor"
# RED: a row whose script or verb does not exist, or that lies about itself.
mk "$LATE_ROW"'tool\tgone.sh\tbe gone\tit is gone\tsh bin/gone.sh\t-\n'
t_has "a row naming a script that does not exist is red" "$(cov)" 'bin/gone.sh does not exist'
mk "$LATE_ROW"'verb\tnosuch\twant nothing\tyou want nothing\tharbor nosuch\t-\n'
t_has "a row naming a verb bin/harbor lacks is red" "$(cov)" 'nosuch is not a verb of bin/harbor'
mk "$LATE_ROW"'tool\tquiet.sh\tbe quiet\tnot marked\tsh bin/quiet.sh\t-\n'
t_has "a row for a script cli.md does not mark Agent-facing is red" "$(cov)" 'contracts/cli.md does not mark it Agent-facing'
mk 'tool\tlate.sh\tbe late\tyou are late\tsh bin/other.sh\t-\n'
t_has "an invocation that does not run its own tool is red" "$(cov)" 'its invocation does not run late'
mk "$LATE_ROW"'verb\talpha\tdup\tdup\tharbor alpha\t-\n'
t_has "a repeated row is red" "$(cov)" 'verb alpha repeats line'
rm -f "$R2/contracts/agent-tools.tsv"
t_exit "with no agent-tools.tsv there is nothing to judge (exit 3)" 3 cov
bk >/dev/null; t_hasnt "...and the tracked book carries no commands section" "$(cat "$R2/skills/skill-catalog/SKILL.md")" '## Commands and tools —'

t_section "the moment index: one row per moment, generated, and red when stale (harbor 1.1)"
mk ''; cli ''; bk >/dev/null
IDX="$R2/docs/agent/INDEX.md"
t_has "the write makes docs/agent/INDEX.md" "$(cat "$IDX")" '# Moment index'
t_has "a tool row with a fallback is a moment: situation, one owner, one fallback" "$(cat "$IDX")" '| wait on a thing | `sh bin/waiter.sh <id> --timeout N` | wait by hand |'
t_has "a router row with a fallback is a moment too" "$(cat "$IDX")" '| alpha work | `alpha` skill (read `~/.claude/skills/alpha/SKILL.md`) | do alpha by hand |'
t_hasnt "a row whose fallback is - is catalog-only" "$(cat "$IDX")" 'do beta'
t_exit "current index: --check is green" 0 bk --check
cp "$IDX" "$T_TMP/idx.keep"; printf 'a hand edit\n' >> "$IDX"
t_exit "a hand-edited index is stale (--check exits 1)" 1 bk --check
t_has "...and says which file" "$(bk --check)" 'docs/agent/INDEX.md'
cp "$T_TMP/idx.keep" "$IDX"; t_exit "...restored, green again" 0 bk --check
rm -f "$IDX"; t_exit "an absent index is stale too" 1 bk --check
bk >/dev/null
printf 'tool\tsecond.sh\twait on a thing\tyou wait too\tsh bin/second.sh\tby hand\n' > "$T_TMP/dup.row"
printf '#!/bin/sh\n' > "$R2/bin/second.sh"; cli '| `second.sh` | **Agent-facing.** second |\n'; mk "$(cat "$T_TMP/dup.row")\n"
t_has "two index rows for one moment are a defect" "$(cov)" 'one row per moment'
rm -f "$R2/bin/second.sh"; cli ''; mk ''
printf 'kind\tname\tuse_when\tinvocation\nverb\talpha\tyou need alpha\tharbor alpha\n' > "$R2/contracts/agent-tools.tsv"
t_has "the old four-column agent-tools.tsv is refused by header" "$(cov)" 'the header is not kind, name, situation, use_when, invocation, fallback'
mk ''

t_section "commands are in the catalog and covered both ways; a PATH tool is invoked by its PATH name (harbor 1.1)"
mkdir -p "$R2/commands"; printf -- '---\ndescription: Do the gamma thing\n---\nbody\n' > "$R2/commands/gamma.md"
t_has "a command with no router row is red" "$(cov)" 'the command `/gamma` has no situation row'
cp "$R2/contracts/skill-book-router.tsv" "$T_TMP/router2.keep"
printf '/gamma\tDo the gamma thing\tuse it by hand\n' >> "$R2/contracts/skill-book-router.tsv"
t_exit "with its row, coverage is green" 0 cov
bk >/dev/null; C3="$(cat "$R2/skills/skill-catalog/SKILL.md")"
t_has "the book lists the command with its file" "$C3" '| `/gamma` | core | Do the gamma thing | `~/.claude/commands/gamma.md` |'
t_has "the start-here table routes the situation to /gamma" "$C3" '| Do the gamma thing | `/gamma` |'
t_has "the index carries it" "$(cat "$R2/docs/agent/INDEX.md")" '| do the gamma thing | `/gamma` (`~/.claude/commands/gamma.md`) | use it by hand |'
printf '/nosuch\tA command that is gone\t-\n' >> "$R2/contracts/skill-book-router.tsv"
t_has "a router row for a /command commands/ lacks is dangling" "$(cov)" 'commands/nosuch.md does not exist'
cp "$T_TMP/router2.keep" "$R2/contracts/skill-book-router.tsv"; rm -rf "$R2/commands"
printf 'waiter\tHARBOR_SCOPE_REPO\tbin/waiter.sh\n' > "$R2/contracts/shims.tsv"
t_has "a tool on PATH invoked as sh bin/<it>.sh is red" "$(cov)" 'it is on PATH as `waiter`'
mk ''; printf 'tool\twaiter.sh\twait on a thing\tyou wait on a thing\twaiter <id> --timeout N\twait by hand\n' > "$T_TMP/w.row"
{ sed -n 1p "$R2/contracts/agent-tools.tsv"; sed -n '2,4p' "$R2/contracts/agent-tools.tsv"; cat "$T_TMP/w.row"; } > "$T_TMP/at.new"; cat "$T_TMP/at.new" > "$R2/contracts/agent-tools.tsv"
t_exit "...and by its PATH name it is green" 0 cov

t_section "drift.index-owners: every index owner resolves, one OK or NO line per row (harbor 1.1)"
own() { (cd "$R2" && HARBOR_SCOPE_PRIVATE="$NOPRIV" sh "$R2/bin/skill-catalog.sh" --owners "$@" 2>&1); }
printf '#!/bin/sh\n' > "$R2/bin/waiter.sh"
t_exit "every owner resolves in the checkout" 0 own
t_has "...one OK line per row" "$(own)" 'OK	waiter is on PATH through contracts/shims.tsv	wait on a thing'
printf '' > "$R2/contracts/shims.tsv"
t_exit "RED: a PATH name no shim declares" 1 own
t_has "...names the moment" "$(own)" 'NO	waiter is on PATH through contracts/shims.tsv	wait on a thing'
printf 'waiter\tHARBOR_SCOPE_REPO\tbin/waiter.sh\n' > "$R2/contracts/shims.tsv"
t_exit "restored, green again" 0 own
t_exit "--live also asks the box: a PATH name not installed is red" 1 own --live
rm -f "$R2/bin/waiter.sh"
t_exit "RED: a shim whose script is gone" 1 own
t_section "the shipped rows: a fix starts at test-strength, and each Yard twin says where it applies (harbor#1811)"
SIT="$(awk -F'\t' '$1 == "test-strength" { print $2 }' "$T_ROOT/contracts/skill-book-router.tsv")"
t_eq "the test-strength row opens with the START of a fix or new behaviour" "Start a bug fix or new behaviour" "$(printf '%s' "$SIT" | cut -c1-32)"
book "$T_TMP/neutral" >/dev/null
twin() { awk -F' *[|] *' -v y="\`$1\`" '$2 == y && NF == 6 && $4 != "" && $5 != "" { print $3 }' "$TRACKED"; }  # <yard skill> -> Harbor's side, only when both "where" cells are filled
t_eq "verify-test-strength: its Harbor side, and where each applies" '`test-strength`' "$(twin verify-test-strength)"
t_eq "review" '`audit-review-fanout`' "$(twin review)"
t_eq "save-memory" '`harbor memory <words>` (a command)' "$(twin save-memory)"
t_eq "status" '`harbor status`, `status-suggest-scan`' "$(twin status)"
t_done
