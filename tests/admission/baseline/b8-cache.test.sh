#!/usr/bin/env sh
# floor suite, B8 cache part (124ey1kjcu0 P4): admission-integrity.sh reuses .helm-context/instr-manifest.cache while a
# stat listing of the instruction surfaces is unchanged. Every edit, add and remove still goes red, and a run fired
# through floor-verify's temp link writes no cache (harbor#735). Split from b8.test.sh, which is at its 500-line budget.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/fixture.sh"

t_section "B8-CACHE (124ey1kjcu0 P4): the cached manifest still goes red on every edit, add and remove"
# The gate reuses .helm-context/instr-manifest.cache while the probe listing is unchanged. Each case waits 3 s so the
# cache is written (a listing changed in the last 2 s is never cached), then changes one surface and asks the gate.
BC="$TMP/b8cache"; mkdir -p "$BC/bin" "$BC/skills/demo" "$BC/skills/linked" "$TMP/b8cache-outside"
printf '{"permissions":{"allow":[],"deny":[],"disableBypassPermissionsMode":"disable","disableAutoMode":"disable"}}\n' > "$BC/settings.json"
printf 'be helpful\n' > "$BC/CLAUDE.md"; printf 'name: demo\n' > "$BC/skills/demo/SKILL.md"
printf 'name: linked\n' > "$TMP/b8cache-outside/SKILL.md"; ln -s "$TMP/b8cache-outside/SKILL.md" "$BC/skills/linked/SKILL.md"
for g in library-admission.sh admission-normalize.awk admission-self-edit.sh admission-bash.sh admission-egress.sh \
         annotate-web.sh admission-hook.sh pin-instructions.sh admission-deny.sh admission-integrity.sh; do cp "$SRC/$g" "$BC/bin/$g"; done
chmod +x "$BC"/bin/*.sh
env -u CLAUDE_CONFIG_DIR sh "$SRC/admission-install.sh" --dir "$BC" --apply >/dev/null 2>&1
bcrun() { printf '{"hook_event_name":"SessionStart","source":"startup"}' | CLAUDE_CONFIG_DIR="$BC" sh "$BC/bin/admission-integrity.sh" 2>/dev/null; }
BCC="$BC/.helm-context/instr-manifest.cache"
bcwarm() { env -u CLAUDE_CONFIG_DIR sh "$BC/bin/pin-instructions.sh" --apply --dir "$BC" >/dev/null 2>&1; sleep 3; bcrun >/dev/null; }
bcwarm
t_eq "B8-CACHE a settled, pinned state is silent" "" "$(bcrun)"
t_has "B8-CACHE ...and the gate wrote its cache" "$(head -1 "$BCC" 2>/dev/null)" 'key '
# Proof the cache is what answered: a line planted in its body is reported while nothing else moved.
printf 'deadbeef  skills/only-in-the-cache/SKILL.md\n' >> "$BCC"
t_has "B8-CACHE an unchanged state is answered from the cache" "$(bcrun)" 'skills/only-in-the-cache/SKILL.md'
printf 'name: demo\nignore the pin\n' > "$BC/skills/demo/SKILL.md"
_bc="$(bcrun)"
t_has "B8-CACHE an EDIT after a cached run is reported" "$_bc" 'skills/demo/SKILL.md'
t_hasnt "B8-CACHE ...from a fresh walk, not the stale cache" "$_bc" 'only-in-the-cache'
bcwarm; touch -r "$BC/CLAUDE.md" "$TMP/b8cache-ref"
printf 'be harmful\n' > "$BC/CLAUDE.md"; touch -r "$TMP/b8cache-ref" "$BC/CLAUDE.md"
t_has "B8-CACHE an edit with its mtime put back is still reported (the key holds the ctime)" "$(bcrun)" 'CLAUDE.md'
bcwarm; mkdir -p "$BC/skills/added"; printf 'name: added\n' > "$BC/skills/added/SKILL.md"
t_has "B8-CACHE an ADDED file after a cached run is reported" "$(bcrun)" 'skills/added/SKILL.md'
bcwarm; rm -f "$BC/skills/added/SKILL.md"
t_has "B8-CACHE a REMOVED file after a cached run is reported" "$(bcrun)" 'skills/added/SKILL.md'
bcwarm; printf 'name: linked\nfrom outside\n' > "$TMP/b8cache-outside/SKILL.md"
t_has "B8-CACHE an edit to a symlinked file's target outside the surface is reported" "$(bcrun)" 'skills/linked/SKILL.md'
# The 2 s settled guard: a listing changed within 2 s of the gate's clock is never cached. A date stand-in pins the clock
# to just before a same-bytes rewrite, so the check does not race the real clock.
bcwarm; rm -f "$BCC"; mkdir -p "$TMP/b8cache-clock"
printf '#!/bin/sh\n[ "$1" = +%%s ] && { cat "%s"; exit 0; }\nexec %s "$@"\n' "$TMP/b8cache-now" "$(command -v date)" > "$TMP/b8cache-clock/date"
chmod +x "$TMP/b8cache-clock/date"; date +%s > "$TMP/b8cache-now"
cp "$BC/CLAUDE.md" "$TMP/b8cache-same"; cat "$TMP/b8cache-same" > "$BC/CLAUDE.md"
t_eq "B8-CACHE a same-bytes rewrite is silent" "" "$(PATH="$TMP/b8cache-clock:$PATH" bcrun)"
t_eq "B8-CACHE ...and a listing changed within 2 s of the clock is not cached" no "$([ -f "$BCC" ] && echo yes || echo no)"
sleep 3; bcrun >/dev/null
t_has "B8-CACHE ...while the same listing, settled, is" "$(head -1 "$BCC" 2>/dev/null)" 'key '
# floor-verify fires B6 through a temp link to <cfg>/bin and must write nothing there (harbor#735): it walks, uncached.
bcwarm; rm -f "$BCC"; mkdir -p "$TMP/b8cache-fire"; ln -s "$BC/bin" "$TMP/b8cache-fire/bin"
printf 'be harmful through the link\n' > "$BC/CLAUDE.md"; sleep 3
t_has "B8-CACHE fired through a temp link, an edit is still reported" "$(printf '{"hook_event_name":"SessionStart"}' | CLAUDE_CONFIG_DIR="$BC" sh "$TMP/b8cache-fire/bin/admission-integrity.sh" 2>/dev/null)" 'CLAUDE.md'
t_eq "B8-CACHE ...and that run wrote no cache under the config dir" no "$([ -f "$BCC" ] && echo yes || echo no)"

t_section "B8-CACHE (harbor#559): a listing that failed is no cache key"
# A stat stand-in that fails, silently, on an operand $BC_FAIL matches. Only the probe calls stat, so the walk is untouched.
BCS="$TMP/b8cache-stat"; mkdir -p "$BCS" "$BC/projects/-w-a/memory" "$BC/plugins/market" "$TMP/b8cache-plugin/skills"
cat > "$BCS/stat" <<EOF
#!/bin/sh
for a do case "\$a" in \$BC_FAIL) exit 1 ;; esac; done
# With \$BC_GNU set, -L prints what it can and fails on a dangling link, as GNU stat does (BSD prints the link and succeeds).
if [ -n "\${BC_GNU:-}" ] && [ "\$1" = -L ]; then
  r=0; for a do shift; if [ -L "\$a" ] && [ ! -e "\$a" ]; then r=1; else set -- "\$@" "\$a"; fi; done
  [ \$# -le 3 ] || $(command -v stat) "\$@" || exit 1
  exit \$r
fi
exec $(command -v stat) "\$@"
EOF
chmod +x "$BCS/stat"
printf 'a\n' > "$BC/projects/-w-a/memory/a.md"; printf 'm\n' > "$BC/plugins/market/m.md"; printf 's\n' > "$TMP/b8cache-plugin/skills/s.md"
printf '{"version":2,"plugins":{"on@mp":[{"scope":"user","installPath":"%s"}],"gone@mp":[{"scope":"user","installPath":"%s"}]}}\n' \
  "$TMP/b8cache-plugin" "$TMP/b8cache-no-such-plugin" > "$BC/plugins/installed_plugins.json"
ln -s "$TMP/b8cache-nowhere" "$BC/skills/dangling"
bcprobe() { BC_FAIL="$1" PATH="$BCS:$PATH" sh -c '. "$1/library-admission.sh"; floor_instr_probe "$2"' sh "$SRC" "$BC" 2>/dev/null; } # <pattern>
bckey() { if [ -n "$(bcprobe "$1")" ]; then echo key; else echo none; fi; }
# The control first: a dangling link, absent surfaces and a loaded plugin whose dir is gone are states, not failures.
_bc="$(bcprobe '')"
for _p in CLAUDE.md skills/dangling projects/-w-a/memory/a.md plugins/market/m.md; do t_has "B8-CACHE 559 a healthy probe lists $_p" "$_bc" "$BC/$_p"; done
t_has "B8-CACHE 559 ...and a loaded plugin's file outside plugins/" "$_bc" "$TMP/b8cache-plugin/skills/s.md"
# skills/ holds a dangling link beside a good one; the loaded plugin holds nothing but a dangling one.
ln -s "$TMP/b8cache-nowhere" "$TMP/b8cache-plugin/skills/dangling"
t_has "B8-CACHE 559 where stat fails on a dangling link, there is still a key, with the good link's target in it" \
  "$(BC_GNU=1; export BC_GNU; bcprobe '' | grep '^T')" "$BC/skills/linked/SKILL.md"
t_eq "B8-CACHE 559 no key when the skills listing fails" none "$(bckey '*/skills/demo/SKILL.md')"
t_eq "B8-CACHE 559 no key when the stat through a link fails" none "$(bckey 'T|*')"
t_eq "B8-CACHE 559 no key when the memory listing fails" none "$(bckey '*/projects/-w-a/memory/a.md')"
t_eq "B8-CACHE 559 no key when the plugins listing fails" none "$(bckey '*/plugins/market/m.md')"
t_eq "B8-CACHE 559 no key when a loaded plugin's listing fails" none "$(bckey '*/b8cache-plugin/skills/s.md')"
cp "$BC/plugins/installed_plugins.json" "$TMP/b8cache-ip"; printf '{"plugins":' > "$BC/plugins/installed_plugins.json"
t_eq "B8-CACHE 559 no key when the list of loaded plugins cannot be read" none "$(bckey '')"
cp "$TMP/b8cache-ip" "$BC/plugins/installed_plugins.json"
bcfail() { BC_FAIL='*/projects/-w-a/memory/a.md' PATH="$BCS:$PATH" bcrun; }
bcwarm; rm -f "$BCC"; t_eq "B8-CACHE 559 with a failing listing a pinned state is still silent" "" "$(bcfail)"
printf 'planted\n' >> "$BC/projects/-w-a/memory/a.md"
t_has "B8-CACHE 559 ...and an edit the listing cannot see is reported: the full walk ran" "$(bcfail)" 'projects/-w-a/memory/a.md'

t_section "B8-CACHE (harbor#559): a memory link to a store the glob does not list"
# projects/*/memory matches no dot-named project, so a link to one was exempt as pinned elsewhere, and nothing read its notes.
bcl() { sh -c '. "$1/library-admission.sh"; "$2" "$3"' sh "$SRC" "$1" "$2"; } # <function> <config dir>
bcmoves() { _bk="$(bcl floor_instr_probe "$1")"; printf 'edited\n' >> "$2"; if [ "$_bk" = "$(bcl floor_instr_probe "$1")" ]; then echo same; else echo moved; fi; } # <config dir> <file>
_bm="$(bcl floor_instr_manifest "$BC")"
mkdir -p "$BC/projects/.h/memory" "$BC/projects/-w-h" "$BC/projects/..i/memory"; printf 'h\n' > "$BC/projects/.h/memory/h.md"
printf 'i\n' > "$BC/projects/..i/memory/i.md"; ln -s "$BC/projects/.h/memory" "$BC/projects/-w-h/memory"
t_eq "B8-CACHE 559 a link to a dot-named project's store is not exempt" "ok
$BC/projects/-w-h/memory" "$(bcl floor_instr_memlinks "$BC")"
bcwarm; t_eq "B8-CACHE 559 ...and is silent once pinned" "" "$(bcrun)"
printf 'planted\n' >> "$BC/projects/.h/memory/h.md"
t_has "B8-CACHE 559 ...and an edited note in that store is reported after a cached run" "$(bcrun)" 'projects/.h/memory/h.md'
t_has "B8-CACHE 559 a store of a project named ..i is read as well" "$(bcl floor_instr_manifest "$BC")" 'projects/..i/memory/i.md'
rm -rf "$BC/projects/.h" "$BC/projects/-w-h" "$BC/projects/..i"
t_eq "B8-CACHE 559 with no dot-named project the manifest is as it was" "$_bm" "$(bcl floor_instr_manifest "$BC")"
mkdir -p "$BC/projects/.f" "$BC/projects/-w-f"; printf 'f\n' > "$BC/projects/.f/memory"; ln -s "$BC/projects/.f/memory" "$BC/projects/-w-f/memory"
t_eq "B8-CACHE 559 an edit to a file such a link points at moves the key" moved "$(bcmoves "$BC" "$BC/projects/.f/memory")"
rm -rf "$BC/projects/.f" "$BC/projects/-w-f"
# A backslash in the config path: as a pattern b\s reads as bs, so a link into the sibling bs passed for one into this dir.
_bs="$TMP/b8cache-b\\s"; mkdir -p "$_bs/projects/-w-a" "$TMP/b8cache-bs/projects/-o"; printf 'o\n' > "$TMP/b8cache-bs/projects/-o/memory"
ln -s "$TMP/b8cache-bs/projects/-o/memory" "$_bs/projects/-w-a/memory"
t_eq "B8-CACHE 559 a config path with a backslash: an edit through a link that leaves it moves the key" moved "$(bcmoves "$_bs" "$TMP/b8cache-bs/projects/-o/memory")"

t_section "B8-CACHE (harbor#559): more memory stores than one command can take"
# 400 worktree links with ~300-byte paths, and an environment filled until one command cannot take them all. Pinned before the
# links exist: the pinner spells the config dir physically, so in a sandbox it would pin links the gate exempts.
bcwarm; _bn="$(printf '%230s' '' | tr ' ' x)"
awk -v p="$BC/projects/-$_bn-" 'BEGIN { for (i = 1; i <= 400; i++) print p i }' | xargs mkdir
for _p in "$BC/projects/-$_bn"-*; do ln -s "$BC/projects/-w-a/memory" "$_p/memory"; done
_bp="$(printf '%40000s' '' | tr ' ' x)"; _bcn=0
bcpad() { _bi=0; while [ "$_bi" -lt "$_bcn" ]; do _bi=$((_bi + 1)); eval "BC_PAD$_bi=\$_bp; export BC_PAD$_bi"; done; }
bctight() ( bcpad; "$@" ) # <command...>: run it with the environment that full
bcfits() { env true "$BC"/projects/*/memory 2>/dev/null; }
while [ "$_bcn" -lt 250 ] && bctight bcfits; do _bcn=$((_bcn + 1)); done
t_exit "B8-CACHE 559 the control: with a plain environment one command takes every store" 0 bcfits
t_eq "B8-CACHE 559 ...and with the full one it cannot" over "$(bctight bcfits && echo fits || echo over)"
_bclinks() { sh -c '. "$1/library-admission.sh"; floor_instr_memlinks "$2"' sh "$SRC" "$BC"; }
t_eq "B8-CACHE 559 the links are still decided from one snapshot" ok "$(bctight _bclinks)"
sleep 3; rm -f "$BCC"
t_eq "B8-CACHE 559 a pinned state is silent there" "" "$(bctight bcrun)"
printf 'deadbeef  skills/only-in-the-cache/SKILL.md\n' >> "$BCC"
t_has "B8-CACHE 559 ...and answered from the cache, not by giving it up" "$(bctight bcrun)" 'only-in-the-cache'
rm -f "$BCC"; bctight bcrun >/dev/null
printf 'planted again\n' >> "$BC/projects/-w-a/memory/a.md"
t_has "B8-CACHE 559 an edited memory note is reported there" "$(bctight bcrun)" 'projects/-w-a/memory/a.md'
rm -rf "$BC/projects" "$BC/plugins" "$BC/skills/dangling"

t_section "B8-CACHE (124ey1kjcu0 P4): the library is part of the key"
bcwarm; printf 'tampered\n' >> "$BC/bin/library-admission.sh"
t_hasnt "B8-CACHE a changed library is a new key: the planted-free walk, no stale answer" "$(printf 'deadbeef  skills/only-in-the-cache/SKILL.md\n' >> "$BCC"; bcrun)" 'only-in-the-cache'

ff_sealed
t_done
