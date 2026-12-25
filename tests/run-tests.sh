#!/usr/bin/env bash
# statusline single-line integration tests: fake HOME + controlled COLUMNS run the real script, asserting alignment / fallback / content.
# All run in-process via direct calls — no export/bash -c (a prior version's exported-function env passing blew up).
# Self-locating: SL = the statusline project root (this script lives in <root>/tests/). Survives directory renames.
# Work dir is a fresh mktemp (NOT /tmp/sl-test — that hardcoded path is exactly why the old harness vanished on tmp-clear).
set -u
SL=$(cd "$(dirname "$0")/.." && pwd)
SLDIR=$(basename "$SL")   # project-dir basename, shown as the path segment; derived (not hardcoded) so the order check survives a repo rename
# The git label the statusline shows for this checkout, derived by the rule lib/collect.sh documents: the branch name, or the
# short sha when HEAD is detached. `branch --show-current` prints nothing on a detached HEAD, and the old `:-main` fallback then
# made A2 expect "main" while the line showed the sha, so every temporary worktree of a historical commit read red.
# Empty (not a git checkout) is left empty on purpose: A2 then fails with its own message instead of matching any text.
SLBR=$(git -C "$SL" symbolic-ref --short -q HEAD 2>/dev/null || git -C "$SL" rev-parse --short HEAD 2>/dev/null)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sl-test.XXXXXX")
T4UDIR=""   # T4(c)'s probe directory under /Users/Shared, outside $WORK; set only while it exists
trap 'rm -rf "$WORK"; [ -z "$T4UDIR" ] || rm -rf "$T4UDIR"' EXIT
# Wall-clock second this run began. Only T4(b) uses it: that block audits the user's REAL shared cache, and it must be able to
# tell a row THIS run could have stamped (timestamp >= HARNESS_T0) from one that was already on disk when the run started.
# Taken here, before the first frame renders, so no write by any section of this harness can predate it.
HARNESS_T0=$(date +%s)
FAKE_HOME="$WORK/home"
TP="$WORK/transcript.jsonl"
mkdir -p "$FAKE_HOME/.claude/last-msg"
printf '06-07 19:38\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"
# The shape Claude Code writes for an interactive /effort: a user record whose message.content is the command's stdout.
printf '{"type":"user","message":{"role":"user","content":"<local-command-stdout>Set effort level to ultracode (this session only): xhigh + dynamic workflow orchestration</local-command-stdout>"}}\n' > "$TP"
# Hermetic git repo for width-sensitive git-segment fixtures: a clean, commit-less repo yields a deterministic
# "branch only, no dirty, no diffstat" segment. Using the live repo ($SL) would make the segment width track this
# checkout's uncommitted diff, flaking name-budget asserts (e.g. J) whenever the working tree is dirty.
GREPO="$WORK/grepo"; git init -q "$GREPO" >/dev/null 2>&1 || mkdir -p "$GREPO"
# A pinned build is a copy of statusline-command.sh and lib/ at a commit, taken from git, or from an override directory (a tree
# holding statusline-command.sh and lib/) when one is set, and always copied under $WORK, so every run of it goes through a path
# the T4 self-audit sees.
pin_base() {  # $1=commit $2=override directory ("" = none) $3=destination → rc 0 when the three files landed
  mkdir -p "$3"
  if [ -n "$2" ]; then cp -R "$2/statusline-command.sh" "$2/lib" "$3/" 2>/dev/null
  else git -C "$SL" archive "$1" statusline-command.sh lib 2>/dev/null | tar -x -C "$3" 2>/dev/null; fi
  [ -f "$3/statusline-command.sh" ] && [ -f "$3/lib/collect.sh" ] && [ -f "$3/lib/render.sh" ]
}
# The build before change subagent-summary-resumable-gone-reused ("the base build"), for the checks its spec states against
# that build: the RU session totals, the SUB6 recompute process counts and the SUB8 boundary frames. Pinned at the commit below,
# or SL_BASE_DIR when that is set, copied to $WORK/base. Re-pin it only on purpose: those checks exist to show that this change
# left the session line and the recompute's processes as they were.
SUBBASE_REV=df20a38
SUBBASE_OK=no; pin_base "$SUBBASE_REV" "${SL_BASE_DIR:-}" "$WORK/base" && SUBBASE_OK=yes
# The build before change drop-session-segment ("the no-session base"), for the NOSESS checks its spec states against that build:
# every frame of this build equals the base build's frame for the same input with an empty session name and no registry record.
# A second pin on purpose: SUBBASE_REV above stays where it is. Pinned at the commit below, or SL_NOSESSBASE_DIR when that is set,
# copied to $WORK/nosessbase; NOSESS-0 fails when the copy is missing. Re-pinned only on purpose, like the one above.
NOSESSBASE_REV=5eeb530
NOSESSBASE_OK=no; pin_base "$NOSESSBASE_REV" "${SL_NOSESSBASE_DIR:-}" "$WORK/nosessbase" && NOSESSBASE_OK=yes

# Pull EDGE_PAD / JGAP from the script so the asserts track the real config instead of hardcoding 3 / 2.
EDGE_PAD=$(sed -n 's/^EDGE_PAD=\([0-9][0-9]*\).*/\1/p' "$SL/statusline-command.sh"); EDGE_PAD=${EDGE_PAD:-3}
JGAP=$(sed -n 's/^JGAP=\([0-9][0-9]*\).*/\1/p' "$SL/statusline-command.sh"); JGAP=${JGAP:-2}
# Which of the (at most) two output lines is the subagent summary line. Read from the script like EDGE_PAD / JGAP, so the
# helper that picks a line by its role (subpick) follows the constant; the cases that pin the shipped order (SUB1, SUB4,
# SUB5, T4(e): the session line first, the summary line second) check line positions directly. Empty (a build without the
# constant) behaves as "above", the same as any value other than "below".
SUBPOS=$(sed -n 's/^SUB_LINE_POS=\([A-Za-z]*\).*/\1/p' "$SL/statusline-command.sh")

# SET (seeded here, checked after the last section): neither command may write, create, rename or remove a settings file
# under ~/.claude. Two fixed files with a two-day-old mtime sit in the fake HOME for the whole run; every SA and SUB
# invocation (and every other frame) runs against that HOME. No "theme" key, so the palette resolves exactly as before
# (resolve_theme's fallback is "dark", which load_palette treats like the empty theme).
printf '{"permissions":{"allow":[]},"statusLine":{"type":"command","refreshInterval":60}}\n' > "$FAKE_HOME/.claude/settings.json"
printf '{"permissions":{"deny":[]}}\n' > "$FAKE_HOME/.claude/settings.local.json"
touch -t "$(date -v-2d +%Y%m%d%H%M.%S)" "$FAKE_HOME/.claude/settings.json" "$FAKE_HOME/.claude/settings.local.json"
setsnap() { local f; for f in settings.json settings.local.json; do printf '%s %s %s\n' "$f" "$(cksum < "$FAKE_HOME/.claude/$f" 2>&1)" "$(stat -f %m "$FAKE_HOME/.claude/$f" 2>&1)"; done; }
SETSNAP0=$(setsnap)

mkjson() {  # $1=cwd $2=project_dir $3=session_name → one-line statusline JSON on stdout
  jq -cn --arg cwd "$1" --arg proj "$2" --arg sn "$3" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj},
    model:{display_name:"Opus 4.8 (1M context)"},
    session_name:$sn,
    context_window:{used_percentage:6.2},
    rate_limits:{ five_hour:{used_percentage:23, resets_at:(now+3960|floor)},
                  seven_day:{used_percentage:84, resets_at:(now+112000|floor)} },
    session_id:"sl-selftest",
    transcript_path:$tp,
    effort:{level:"xhigh"},
    thinking:{enabled:true} }'
}

run() { printf '%s' "$2" | env COLUMNS="$1" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh"; }

check() {  # stdin=output, $1=exact|max|min $2=expected width → assert single line + display width (CJK=2 cells)
  # Must run via -c, NOT heredoc: a heredoc steals stdin so the data side reads nothing (already hit).
  python3 -c '
import sys, re, unicodedata
mode, want = sys.argv[1], int(sys.argv[2])
lines = sys.stdin.buffer.read().decode("utf-8").rstrip("\n").split("\n")
assert len(lines) == 1, f"FAIL expected 1 line, got {len(lines)}: {lines!r}"
plain = re.sub(r"\x1b\[[0-9;]*m", "", lines[0])
w = sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in plain)
ok = {"exact": w == want, "max": w <= want, "min": w >= want}[mode]
assert ok, f"FAIL width {w} not {mode} {want}: [{plain}]"
print(f"  width={w} [{plain[:110]}]")' "$@"
}

vw() {  # display width (strip ANSI, CJK=2 cells)
  python3 -c 'import sys,re,unicodedata
p=re.sub(r"\x1b\[[0-9;]*m","",sys.stdin.read().rstrip("\n"))
print(sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in p))'
}

J=$(mkjson "$SL" "$SL" "Consolidate statusline from two rows to one")
JCJK=$(mkjson "$GREPO" "$GREPO" "" | jq -c '.worktree={name:"把狀態列整成一行測試"}')   # B: the CJK text reaches the line as [wt:…]
JNOGIT=$(mkjson /private/tmp /private/tmp "")
# JLONG: hermetic GREPO (branch-only git, no dirty/diffstat) + a long session name. Defined here (not in J's section) so the earlier
# K / adaptive-layout sections can also use it — git + a wide session name keep the right half populated across squeezed widths.
JLONG=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:3},
    rate_limits:{ five_hour:{used_percentage:40, resets_at:(now+500|floor)},
                  seven_day:{used_percentage:86, resets_at:(now+108000|floor)} },
    effort:{level:"high"}, session_id:"sl-selftest", transcript_path:$tp,
    session_name:"Consolidate statusline from two rows to one" }')
# JXLONG: GREPO git + an extra-long session name so the right half can't fit with a >=JGAP gap at mid widths — this forces the junction
# tier (│ placed, session head-truncated with …), exercising the "shrink (truncate) before drop" path that the fixed sacrifice order needs.
JXLONG=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:3},
    rate_limits:{ five_hour:{used_percentage:40, resets_at:(now+500|floor)},
                  seven_day:{used_percentage:86, resets_at:(now+108000|floor)} },
    effort:{level:"high"}, session_id:"sl-selftest", transcript_path:$tp,
    session_name:"a very very very very very very very very very very long session name that forces right truncation" }')

fail=0
chk() { if "$@"; then :; else echo "  ★ FAIL"; fail=1; fi; }

# Sweep rate limit (CLK-SW and ST-SW): the two detached workers are called directly from a copy of lib/collect.sh, so the
# frame's time is fixed, with /bin/ps replaced by a stand-in (a PATH shim cannot see an absolute path). The stand-in logs one
# line per listing, holding what .sweep contained at that moment; SWPS picks a failing listing.
# The workers run under /bin/bash, the 3.2 target (its byte-by-byte read is also what makes the 32 byte limit measurable).
SWNOW=1798150000
SWDEAD=999999   # above the macOS pid ceiling (99998), so no process can take it while a case runs
cat > "$WORK/sweep-ps" <<'SWPSEOF'
#!/bin/bash
s=""; [ -f "$SWDIR/.sweep" ] && s=$(head -c 40 "$SWDIR/.sweep")
printf 'seen=%s\n' "$s" >> "$SWLOG"
case ${SWPS:-ok} in
  ok) exec /bin/ps "$@" ;;
  empty) exit 0 ;;
  fail) exit 1 ;;
  partial) echo 1; exit 1 ;;
esac
SWPSEOF
chmod +x "$WORK/sweep-ps"
sed "s#/bin/ps -A#$WORK/sweep-ps -A#" "$SL/lib/collect.sh" > "$WORK/swlib.sh"
sed 's/read -r -n 32 /read -r /' "$WORK/swlib.sh" > "$WORK/swlib-nocap.sh"
cat > "$WORK/sweep.sh" <<'SWDEOF'
#!/bin/bash
# $1=collect.sh copy $2=cwd|state $3=frame epoch; HOME, SWDIR, SWLOG, SWPID from the environment
. "$1"
cd "$HOME" || exit 1
[ -z "${SWPLANT:-}" ] || ln -s "$SWPLANT" "$SWDIR/.sweep.$$"
case $2 in
  cwd)   cwdmap_update /tmp/swcwd "$SWPID" "$3" ;;
  state) SESSION_STATE_CMD="$HOME/fake-state"; state_update "$SWPID" "$3" ;;
esac
SWDEOF
swsetup() {  # $1=cwd|state → fresh HOME, records directory with one record of a gone pid, empty listing log
  SWH="$WORK/swhome"; rm -rf "$SWH"; mkdir -p "$SWH/.claude"
  case $1 in cwd) SWDIR="$SWH/.claude/sl-cwd" ;; state) SWDIR="$SWH/.claude/sl-state" ;; esac
  mkdir -p "$SWDIR"; echo old > "$SWDIR/$SWDEAD"; SWLOG="$SWH/ps.log"; : > "$SWLOG"
  printf '#!/bin/bash\n[ -f "$HOME/state.fail" ] && exit 1\nprintf "RUN\\t\\tx\\n"\n' > "$SWH/fake-state"; chmod +x "$SWH/fake-state"
}
swjob() {  # $1=cwd|state $2=frame epoch $3=collect.sh copy (default swlib.sh) → whatever the job prints
  env HOME="$SWH" SWDIR="$SWDIR" SWLOG="$SWLOG" SWPID="$$" /bin/bash "$WORK/sweep.sh" "${3:-$WORK/swlib.sh}" "$1" "$2" 2>&1
}
swlistings() { grep -c '' "$SWLOG"; }
swbad() { echo "  ★ FAIL $*"; swfail=1; }
swswept() {  # $1=label $2=expected listings → that many listings, and the gone pid's record is deleted iff there was one
  [ "$(swlistings)" = "$2" ] || swbad "$1 listings $(swlistings) != $2"
  if [ "$2" = 0 ]; then [ -e "$SWDIR/$SWDEAD" ] || swbad "$1 the gone pid's record was deleted without a due sweep"
  else [ ! -e "$SWDIR/$SWDEAD" ] || swbad "$1 the gone pid's record was not deleted"; fi
}
swstamp() {  # $1=label $2=expected content → .sweep is a regular file (not a link), mode 600, holding it
  [ -f "$SWDIR/.sweep" ] && [ ! -L "$SWDIR/.sweep" ] || { swbad "$1 .sweep is not a regular file"; return; }
  [ "$(cat "$SWDIR/.sweep")" = "$2" ] || swbad "$1 .sweep holds [$(head -c 40 "$SWDIR/.sweep")] not [$2]"
  [ "$(stat -f '%Lp' "$SWDIR/.sweep")" = 600 ] || swbad "$1 .sweep mode $(stat -f '%Lp' "$SWDIR/.sweep") != 600"
}
swclean() {  # $1=label → nothing but pid records and .sweep in the records directory
  local x; x=$(ls -A "$SWDIR" | grep -v -e '^[0-9][0-9]*$' -e '^\.sweep$')
  [ -z "$x" ] || swbad "$1 left in the records directory: [$x]"
}
swmine() {  # $1=label $2=cwd|state → this pane's record was written by the job
  case $2 in
    cwd)   [ "$(cat "$SWDIR/$$" 2>/dev/null)" = /tmp/swcwd ] || swbad "$1 the pane's directory was not published" ;;
    state) case "$(cat "$SWDIR/$$" 2>/dev/null)" in "V1 "*" RUN"$'\t') ;; *) swbad "$1 the pane's state record was not written" ;; esac ;;
  esac
}
swms() { perl -MTime::HiRes=time -e 'printf "%d", time*1000'; }
sweep_cases() {  # $1=label prefix $2=cwd|state — the rules both records directories share
  local L=$1 k=$2 v age want out i c t0 capped uncapped
  # 1: a 10 s old stamp skips the sweep, the pane's record is still written
  swsetup $k; echo $((SWNOW-10)) > "$SWDIR/.sweep"; echo stale > "$SWDIR/$$"
  swjob $k $SWNOW >/dev/null
  swswept "$L-1 fresh stamp" 0; swmine "$L-1" $k
  [ "$(cat "$SWDIR/.sweep")" = $((SWNOW-10)) ] || swbad "$L-1 the fresh stamp was rewritten"
  # 2: due table
  for v in none:1 0:0 59:0 60:1; do
    age=${v%:*}; want=${v#*:}; swsetup $k; [ "$age" = none ] || echo $((SWNOW-age)) > "$SWDIR/.sweep"
    swjob $k $SWNOW >/dev/null; swswept "$L-2 age $age" "$want"
  done
  # 3: 23 panes one after another within 60 s share one listing
  swsetup $k; i=0; while [ $i -lt 23 ]; do swjob $k $((SWNOW+i*2)) >/dev/null; i=$((i+1)); done
  [ "$(swlistings)" = 1 ] || swbad "$L-3 23 jobs started $(swlistings) listings, not 1"
  # 4: unusable stamps: sweep now, print nothing, leave the frame's time
  for c in '' abc 0179814999 '1798149990 x' ' 1798149990' 'a[$(touch pwned)]' 1000000000000 $((SWNOW+1)) NUL FIFO; do
    swsetup $k
    # NUL: a fresh second followed by a NUL byte and more bytes; the first line is not just digits, so it is unusable
    case "$c" in
      FIFO) mkfifo "$SWDIR/.sweep" ;;
      NUL)  printf '%s\0junk\n' $((SWNOW-10)) > "$SWDIR/.sweep"; chmod 600 "$SWDIR/.sweep" ;;
      *)    printf '%s\n' "$c" > "$SWDIR/.sweep"; chmod 600 "$SWDIR/.sweep" ;;
    esac
    out=$(swjob $k $SWNOW)
    [ -z "$out" ] || swbad "$L-4 [$c] the job printed [$out]"
    swswept "$L-4 [$c]" 1; swstamp "$L-4 [$c]" $SWNOW; swclean "$L-4 [$c]"
    [ -z "$(find "$SWH" -name pwned)" ] || swbad "$L-4 [$c] the stamp's content was executed"
  done
  swsetup $k; mkdir "$SWDIR/.sweep"
  out=$(swjob $k $SWNOW); [ -z "$out" ] || swbad "$L-4 directory: the job printed [$out]"
  swswept "$L-4 directory" 1; swclean "$L-4 directory"
  [ -d "$SWDIR/.sweep" ] && [ -z "$(ls -A "$SWDIR/.sweep")" ] || swbad "$L-4 the directory at .sweep changed"
  # 5: a linked stamp is replaced, never followed
  swsetup $k; echo $((SWNOW-10)) > "$SWH/target"; ln -s "$SWH/target" "$SWDIR/.sweep"
  swjob $k $SWNOW >/dev/null; swswept "$L-5 link to a file" 1; swstamp "$L-5 link to a file" $SWNOW
  [ "$(cat "$SWH/target")" = $((SWNOW-10)) ] || swbad "$L-5 the link's target was changed"
  swsetup $k; mkdir "$SWH/target.d"; ln -s "$SWH/target.d" "$SWDIR/.sweep"
  swjob $k $SWNOW >/dev/null; swswept "$L-5 link to a directory" 1; swstamp "$L-5 link to a directory" $SWNOW
  [ -z "$(ls -A "$SWH/target.d")" ] || swbad "$L-5 a file was written into the link's target directory"
  # 6: a failed listing deletes nothing and the next attempt comes 60 s later
  for v in empty fail partial; do
    swsetup $k; SWPS=$v swjob $k $SWNOW >/dev/null
    [ "$(swlistings)" = 1 ] && [ -e "$SWDIR/$SWDEAD" ] || swbad "$L-6 $v: listings $(swlistings), or a record was deleted"
    swstamp "$L-6 $v" $SWNOW; swclean "$L-6 $v"
    SWPS=$v swjob $k $((SWNOW+59)) >/dev/null; [ "$(swlistings)" = 1 ] || swbad "$L-6 $v: listed again within 60 s"
    swjob $k $((SWNOW+60)) >/dev/null; swswept "$L-6 $v then 60 s later" 2
  done
  # 7: at most 32 bytes of the stamp are read; the control without the limit must be clearly slower
  swsetup $k; head -c 4000000 /dev/zero | tr '\0' 1 > "$SWH/big"
  cp "$SWH/big" "$SWDIR/.sweep"; t0=$(swms); swjob $k $SWNOW >/dev/null; capped=$(( $(swms) - t0 )); swswept "$L-7 large stamp" 1
  cp "$SWH/big" "$SWDIR/.sweep"; t0=$(swms); swjob $k $SWNOW "$WORK/swlib-nocap.sh" >/dev/null; uncapped=$(( $(swms) - t0 ))
  if cmp -s "$WORK/swlib.sh" "$WORK/swlib-nocap.sh"; then swbad "$L-7 the variant without the 32 byte limit was not made"
  else [ "$uncapped" -gt $((capped*3)) ] && [ $((uncapped-capped)) -gt 500 ] || swbad "$L-7 limited ${capped} ms, unlimited ${uncapped} ms"; fi
  # 8: whatever sits at the job's temporary name is left alone, and the sweep still runs
  swsetup $k; echo keep > "$SWH/target"; SWPLANT="$SWH/target" swjob $k $SWNOW >/dev/null
  swswept "$L-8 planted temp link" 1
  [ "$(cat "$SWH/target")" = keep ] || swbad "$L-8 the planted link's target was changed"
  [ "$(find "$SWDIR" -type l -name '.sweep.*' | grep -c '')" = 1 ] || swbad "$L-8 the planted link was removed or replaced"
  # 9: the stamp is in place before the processes are listed
  swsetup $k; swjob $k $SWNOW >/dev/null
  [ "$(cat "$SWLOG")" = "seen=$SWNOW" ] || swbad "$L-9 at listing time: [$(cat "$SWLOG")]"
  swclean "$L-9"
}

# Baseline: content width W in the separated (no-width) fallback. Boundary cases derive from W dynamically.
W=$(run 0 "$J" | vw)
echo "baseline content width W=$W (separated mode; lw+rw=$((W-EDGE_PAD)))"

echo "── A. roomy align COLUMNS=$((W+20)): single line, width exactly $((W+20-EDGE_PAD)) (right edge = COLUMNS-EDGE_PAD)"
chk check exact $((W+20-EDGE_PAD)) < <(run $((W+20)) "$J")

echo "── A2. content order dir→model→ultra→ctx→quota→time→git, and no session name (change drop-session-segment)"
plain=$(run $((W+20)) "$J" | python3 -c 'import sys,re;sys.stdout.write(re.sub(r"\x1b\[[0-9;]*m","",sys.stdin.read()))')
# An empty SLBR would turn the git slot of the pattern below into a match-anything glob, so it is a failure, not a pass.
if [ -z "$SLBR" ]; then echo "  ★ FAIL A2 could not derive this checkout's git label (is [$SL] a git checkout?)"; fail=1
else
case "$plain" in
  "$SLDIR"*"Opus 4.8(1M)"*ultra*"6%"*"77%"*"16%"*"06-07 19:38"*"$SLBR"*) echo "  order OK" ;;
  *) echo "  ★ FAIL order mismatch: [$plain]"; fail=1 ;;
esac
case "$plain" in *Consolidate*) echo "  ★ FAIL the session name is on the line: [$plain]"; fail=1 ;; esac
fi

echo "── B. CJK worktree name: aligned width exactly $((140-EDGE_PAD)) (CJK=2 cells folds correctly)"
chk check exact $((140-EDGE_PAD)) < <(run 140 "$JCJK")
case "$(run 140 "$JCJK" | sed 's/\x1b\[[0-9;]*m//g')" in *"[wt:把狀態列整成一行測試]") ;; *) echo "  ★ FAIL B the CJK worktree name is not on the line, so the width check proves nothing"; fail=1 ;; esac

echo "── B2. boundary COLUMNS=W+JGAP → gap exactly JGAP, plain whitespace no │, right-aligned, width=W-(EDGE_PAD-JGAP)"
chk check exact $((W+JGAP-EDGE_PAD)) < <(run $((W+JGAP)) "$J")

echo "── B3. boundary COLUMNS=W+1 → gap<JGAP, junction │ placed, name truncated right (width=COLUMNS-EDGE_PAD, no overflow)"
chk check exact $((W+1-EDGE_PAD)) < <(run $((W+1)) "$J")

echo "── C. COLUMNS=0 (invalid width, unmeasurable) → cannot bound, fall back to │-join (width=W)"
chk check exact "$W" < <(run 0 "$J")

echo "── D. COLUMNS=50 (full set far wider than drawable) → degrade by the fixed sacrifice order, single line ≤ drawable, core (path+ctx%) kept"
# Post-adaptive-layout: instead of char-truncating the whole left blob to exactly fill the width (old behaviour), the renderer now
# drops/compacts segments in the fixed sacrifice order until the line fits — so it may sit BELOW the drawable width (≤, not ==), and the
# path basename + ctx% (the core) always survive. Width-bounded + single-line is the invariant (the J/P/M method); exact-fill no longer is.
out_d=$(run 50 "$J")
chk check max $((50-EDGE_PAD)) <<<"$out_d"
out_dp=$(printf '%s' "$out_d" | sed 's/\x1b\[[0-9;]*m//g')
case "$out_dp" in "$SLDIR"*"6%"*) echo "  core path + ctx% retained OK" ;; *) echo "  ★ FAIL core path/ctx% lost: [$out_dp]"; fail=1 ;; esac
[ "$(printf '%s' "$out_d" | grep -c '')" -eq 1 ] || { echo "  ★ FAIL D not single line"; fail=1; }

echo "── E. non-git + no session → right part empty, print left only, single line"
out_e=$(run 140 "$JNOGIT")
chk check max $((140-1)) <<<"$out_e"
case "$out_e" in *main*) echo "  ★ FAIL should have no git segment"; fail=1 ;; *) echo "  no git segment OK" ;; esac

echo "── K. junction │ only when 'merged': roomy(gap>=JGAP) plain whitespace gap, merged (gap<JGAP) places the │ junction, │-join fallback has │"
# The junction is placed when the two halves are closer than JGAP but still leave one cell after "│ ". With the shipped JGAP=2 that
# window is empty (the roomy tier needs 2 cells, the merged tier 3), and since there is no session segment (change drop-session-segment)
# nothing on the right is … -truncated either, so the merged case runs a JGAP=5 variant copy at the width that puts the halves exactly
# 3 cells apart. roomy / fallback use JLONG. The roomy gap before the right half is plain whitespace (no │); the in-segment │ separators
# inside each half are unaffected — the marker is the gap immediately before the right half.
kbad=0
ka=$(run 200 "$JLONG" | sed 's/\x1b\[[0-9;]*m//g')   # very wide: roomy, plain whitespace gap before the right half (git), no junction
# The right half starts with the git segment "main"; the gap before it is the left/right junction region. Roomy ⇒ only spaces there
# (the │ between main and the session is the right half's INTERNAL separator, not the junction — so we test the gap before "main").
case "$ka" in *"  main"*) echo "  roomy plain-whitespace gap (no junction) OK" ;; *"│ main"*) echo "  ★ FAIL roomy placed a junction │ before the right half: [$ka]"; kbad=1 ;; *) echo "  ★ FAIL roomy unexpected layout: [$ka]"; kbad=1 ;; esac
mkdir -p "$WORK/jgap5/lib" && cp "$SL"/lib/*.sh "$WORK/jgap5/lib/"
sed 's/^JGAP=2 /JGAP=5 /' "$SL/statusline-command.sh" > "$WORK/jgap5/statusline-command.sh"
grep -q '^JGAP=5 ' "$WORK/jgap5/statusline-command.sh" || { echo "  ★ FAIL K the JGAP=5 variant was not made"; kbad=1; }
kw=$(run 0 "$JLONG" | vw)                            # fallback width = left + " │ " + right, so the halves are kw-3 cells wide together
kt=$(printf '%s' "$JLONG" | env COLUMNS=$((kw + EDGE_PAD)) HOME="$FAKE_HOME" bash "$WORK/jgap5/statusline-command.sh" | sed 's/\x1b\[[0-9;]*m//g')
case "$kt" in *" │ main") ktj=1 ;; *) ktj=0 ;; esac  # merged: 3 cells between the halves = one space + "│ "
case "$kt" in *"…"*|*Consolidate*) ktt=1 ;; *) ktt=0 ;; esac
if [ "$ktj" -eq 1 ] && [ "$ktt" -eq 0 ]; then echo "  merged: junction │ before the right half, nothing truncated, no session name OK"; else echo "  ★ FAIL merged junction=$ktj truncated-or-name=$ktt: [$kt]"; kbad=1; fi
kc=$(run 0 "$JLONG" | sed 's/\x1b\[[0-9;]*m//g')     # width unmeasurable → │-join fallback
case "$kc" in *"│"*) echo "  │-join fallback has │ OK" ;; *) echo "  ★ FAIL │-join fallback missing │"; kbad=1 ;; esac
[ "$kbad" -eq 0 ] || fail=1

echo "── F. RIGHT_ALIGN=false → output byte-for-byte identical to the 'no width' fallback"
mkdir -p "$WORK/noalign/lib" && cp "$SL"/lib/*.sh "$WORK/noalign/lib/"
sed 's/^RIGHT_ALIGN=true/RIGHT_ALIGN=false/' "$SL/statusline-command.sh" > "$WORK/noalign/statusline-command.sh"
# The two runs are independent processes that each read their own wall-clock `now`, so the rate-limit countdown token (e.g. 1H6m → 1H5m
# across a minute tick) can legitimately differ by one unit between them — that is a clock boundary, NOT a right-align divergence. Canonicalise
# every ttl token (runs of <digits><D|H|m>) before comparing so the assertion targets the right-align/fallback structure it actually tests.
ttlnorm() { sed -E 's/[0-9]+[DHm]/_/g'; }
out_f=$(printf '%s' "$J" | env COLUMNS=140 HOME="$FAKE_HOME" bash "$WORK/noalign/statusline-command.sh" | ttlnorm)
out_c=$(run 0 "$J" | ttlnorm)
if [ "$out_f" = "$out_c" ]; then echo "  identical OK"; else echo "  ★ FAIL the two fallbacks differ"; fail=1; fi

echo "── H. ESC injection: worktree name with \\u001b[1Zm → control chars stripped, exact align no wrap"
JESC=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    worktree:{name:"[1Zmhello"}, session_id:"sl-selftest", transcript_path:$tp, effort:{level:"xhigh"} }')   # the session name no longer renders
out_h=$(run 120 "$JESC")
case "$out_h" in *$'\033'"[1Z"*) echo "  ★ FAIL raw ESC leaked"; fail=1 ;; *"[1Zmhello]"*) echo "  ESC stripped OK" ;; *) echo "  ★ FAIL H the worktree name is not on the line, so nothing was tested"; fail=1 ;; esac
chk check exact $((120-EDGE_PAD)) <<<"$out_h"

echo "── L. SEC-01: last_msg file ANSI injection stripped + session_id path traversal blocked"
# L1: a raw ESC written into the last-msg file must NOT reach the output (it bypasses parse_input).
printf '06-07 19:38\033[31mINJECT\033[0m\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"
out_l1=$(run 160 "$J")
case "$out_l1" in
  *$'\033'"[31mINJECT"*) echo "  ★ FAIL raw ESC from last-msg leaked"; fail=1 ;;
  *INJECT*) echo "  last-msg ESC stripped (inert text kept) OK" ;;
  *) echo "  ★ FAIL last-msg content unexpectedly dropped: [$(printf '%s' "$out_l1" | sed 's/\x1b\[[0-9;]*m//g')]"; fail=1 ;;
esac
chk check exact $((160-EDGE_PAD)) <<<"$out_l1"   # width still exact → vis_width did not desync into a wrap
printf '06-07 19:38\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"   # restore
# L2: a session_id shaped like a traversal must make the read be skipped, so the planted secret never appears.
printf 'SECRET-TRAVERSAL-LEAK\n' > "$FAKE_HOME/secret"
JTRAV=$(echo "$J" | jq -c '.session_id="../../secret"')
out_l2=$(run 160 "$JTRAV" | sed 's/\x1b\[[0-9;]*m//g')
case "$out_l2" in *SECRET-TRAVERSAL-LEAK*) echo "  ★ FAIL path traversal: arbitrary file leaked"; fail=1 ;; *) echo "  session_id traversal blocked OK" ;; esac

echo "── M. ROB-01: perl absent on the narrow-truncation path → still single line, no overflow/wrap"
mkdir -p "$WORK/bin"
printf '#!/bin/sh\nexit 127\n' > "$WORK/bin/perl"; chmod +x "$WORK/bin/perl"   # shadow perl with a failing stub
# The long string is the path basename, cut by the core-only tier: the session name no longer renders (change drop-session-segment),
# and the right half is never … -truncated, so the path is what still reaches trunc_head's pure-bash fallback.
MDIR="$WORK/a-deliberately-long-directory-name-to-force-the-narrow-terminal-truncation-path"; mkdir -p "$MDIR"
JLONGM=$(jq -cn --arg cwd "$MDIR" --arg proj "$MDIR" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:3}, effort:{level:"high"}, session_id:"sl-selftest", transcript_path:$tp }')
mbad=0; mcut=0
for cols in 30 50 70 90 110 130; do
  o=$(printf '%s' "$JLONGM" | env PATH="$WORK/bin:$PATH" COLUMNS="$cols" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh")
  nl=$(printf '%s' "$o" | grep -c '')
  w=$(printf '%s' "$o" | vw)
  [ "$nl" -eq 1 ]            || { echo "  ★ FAIL perl-absent C=$cols not single line: $nl"; mbad=1; }
  [ "$w" -le $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL perl-absent C=$cols overflow: width=$w > $((cols-EDGE_PAD))"; mbad=1; }
  case "$o" in *"…"*) mcut=$((mcut+1)) ;; esac
done
[ "$mcut" -gt 0 ] || { echo "  ★ FAIL perl-absent: no width cut the path, so the fallback was never exercised"; mbad=1; }
[ "$mbad" -eq 0 ] && echo "  perl-absent 30..130: single line, never overflows, path cut at $mcut width(s) OK" || fail=1

echo "── I. half-width katakana (known limitation): only shrinks, never blows up — single line, width ≤120"
JKANA=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    worktree:{name:"ｾｯｼｮﾝ"}, session_id:"sl-selftest", transcript_path:$tp, effort:{level:"xhigh"} }')   # via [wt:…]: the session name no longer renders
chk check max 120 < <(run 120 "$JKANA")
case "$(run 120 "$JKANA")" in *"[wt:ｾｯｼｮﾝ]"*) ;; *) echo "  ★ FAIL I the katakana worktree name is not on the line, so the width check proves nothing"; fail=1 ;; esac

echo "── J. long name + narrow terminal (original bug scenario): sweep 80..150, never overflow, the name never on the line"
jbad=0
for cols in 80 100 110 120 125 130 135 140 145 150; do
  o=$(run "$cols" "$JLONG")
  w=$(printf '%s' "$o" | vw)
  nl=$(printf '%s' "$o" | grep -c '')
  [ "$w" -le "$cols" ]       || { echo "  ★ FAIL C=$cols overflow: width=$w"; jbad=1; }
  [ "$nl" -eq 1 ]            || { echo "  ★ FAIL C=$cols not single line: $nl"; jbad=1; }
  [ "$w" -eq $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL C=$cols width $w != edge $((cols-EDGE_PAD))"; jbad=1; }
  case "$o" in *Conso*) echo "  ★ FAIL C=$cols the session name is on the line (there is no session segment)"; jbad=1 ;; esac
done
[ "$jbad" -eq 0 ] && echo "  80..150: single line, no overflow, width=edge; name never shown OK" || fail=1

echo "── N. SEC-02: C1 controls U+0080-U+009F (8-bit CSI/OSC) stripped from a stdin string (worktree name) AND last-msg"
# U+009B == "ESC [" on a UTF-8 terminal that honors C1; it survived the old C0/DEL-only strip and could inject.
noc1() { python3 -c 'import sys; sys.exit(1 if b"\xc2\x9b" in sys.stdin.buffer.read() else 0)'; }   # exit 0 = clean
JC1=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    worktree:{name:(([155]|implode)+"2J")}, session_id:"sl-selftest", transcript_path:$tp, effort:{level:"xhigh"} }')   # the session name no longer renders
if run 160 "$JC1" | noc1; then echo "  worktree name C1 stripped OK"; else echo "  ★ FAIL C1 byte leaked from the worktree name"; fail=1; fi
case "$(run 160 "$JC1")" in *"[wt:2J]"*) ;; *) echo "  ★ FAIL N the worktree name is not on the line, so the C1 check proves nothing"; fail=1 ;; esac
chk check exact $((160-EDGE_PAD)) < <(run 160 "$JC1")   # width still exact → no vis_width desync/wrap
printf '06-07 \302\2332J\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"   # raw U+009B in the last-msg file (bypasses parse_input)
if run 160 "$J" | noc1; then echo "  last-msg C1 stripped OK"; else echo "  ★ FAIL C1 byte leaked from last-msg"; fail=1; fi
printf '06-07 19:38\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"   # restore

echo "── O. PERF-01: a multi-KB stdin string (worktree name) can't stall the frame (vis_width's ASCII strip is O(n^2); input capped at 256)"
OBIG=$(printf 'x%.0s' $(seq 1 8000))
JOBIG=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg sn "$OBIG" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus"}, worktree:{name:$sn},
    session_id:"sl-selftest", transcript_path:$tp }')
# 400 columns so the capped name (256 codepoints, [wt:…] = 261 cells) fits and renders, like the B/H/I/N vehicles.
SECONDS=0; out_o=$(run 400 "$JOBIG")
if [ "$SECONDS" -lt 3 ]; then echo "  8KB name frame ${SECONDS}s (uncapped this was ~4-5s, 20KB ~33s) OK"; else echo "  ★ FAIL 8KB name frame ${SECONDS}s — quadratic not bounded"; fail=1; fi
OCAP=$(printf 'x%.0s' $(seq 1 256))
case "$out_o" in *"[wt:$OCAP]"*) ;; *) echo "  ★ FAIL O the worktree name is not on the line capped at 256, so the timing proves nothing"; fail=1 ;; esac

echo "── P. left-only line (no git/worktree/session) is width-bounded — a long left on a narrow terminal never overflows"
printf 'a fairly long recent-activity note that pads the left part well past a narrow terminal width\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"
JLEFT=$(jq -cn --arg cwd /private/tmp/not-a-git-repo --arg tp "$TP" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"}, effort:{level:"high"},
    context_window:{used_percentage:90}, session_id:"sl-selftest", transcript_path:$tp }')   # no project_dir/session_name, fake cwd → git empty → right part empty
pbad=0
for cols in 60 80 100 120; do
  o=$(run "$cols" "$JLEFT"); w=$(printf '%s' "$o" | vw); l=$(printf '%s' "$o" | grep -c '')
  [ "$l" -eq 1 ]                  || { echo "  ★ FAIL C=$cols not single line: $l"; pbad=1; }
  [ "$w" -le $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL C=$cols left-only overflow: width=$w > $((cols-EDGE_PAD))"; pbad=1; }
done
[ "$pbad" -eq 0 ] && echo "  left-only 60..120: single line, never overflows COLUMNS-EDGE_PAD OK" || fail=1
printf '06-07 19:38\n' > "$FAKE_HOME/.claude/last-msg/sl-selftest"   # restore

echo "── Q. ROB-02: perl-absent truncation of a CJK name never emits invalid UTF-8 (no mid-char byte cut)"
# reuses the failing perl stub planted by test M at $WORK/bin/perl. The CJK text is the path basename, cut by the core-only tier
# (the session name no longer renders, change drop-session-segment); every width below cuts it at a different byte offset.
QDIR="$WORK/把狀態列整成一行測試把狀態列整成一行"; mkdir -p "$QDIR"
JQCJK=$(jq -cn --arg cwd "$QDIR" --arg proj "$QDIR" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus"},
    context_window:{used_percentage:3}, session_id:"sl-selftest", transcript_path:$tp }')
qbad=0; qcut=0
for cols in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
  o=$(printf '%s' "$JQCJK" | env PATH="$WORK/bin:$PATH" COLUMNS="$cols" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh")
  printf '%s' "$o" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || { echo "  ★ FAIL C=$cols invalid UTF-8 (mid-char cut)"; qbad=1; }
  case "$o" in *"…"*) qcut=$((qcut+1)) ;; esac
done
[ "$qcut" -gt 0 ] || { echo "  ★ FAIL Q no width cut the CJK path, so the fallback was never exercised"; qbad=1; }
[ "$qbad" -eq 0 ] && echo "  perl-absent CJK trunc 10..25: always valid UTF-8, cut at $qcut width(s) OK" || fail=1

echo "── R. trunc_head negative cap (COLUMNS 1-2): no perl 'Unrecognized switch' on stderr, still single line"
rbad=0
for cols in 1 2; do
  err=$(run "$cols" "$J" 2>&1 >/dev/null)
  [ -z "$err" ]                          || { echo "  ★ FAIL C=$cols stderr noise: [$err]"; rbad=1; }
  [ "$(run "$cols" "$J" | grep -c '')" -eq 1 ] || { echo "  ★ FAIL C=$cols not single line"; rbad=1; }
done
[ "$rbad" -eq 0 ] && echo "  COLUMNS 1-2: stderr clean, single line OK" || fail=1

echo "── S. rate-limit used_percentage>100 clamps 'remaining' to 0% (never a negative number)"
# cwd is a fixed-name, non-git directory, not "$SL": the glob below scans the whole line, and the path segment leads it, so
# a checkout named like a verifier's worktree ("wt-924c378") put a "-<digit>" ahead of the "%" and read as a negative number.
SDIR="$WORK/clamp"; mkdir -p "$SDIR"
JS=$(jq -cn --arg cwd "$SDIR" --arg proj "$SDIR" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus"},
    rate_limits:{five_hour:{used_percentage:120, resets_at:(now+100|floor)}},
    session_id:"sl-selftest", transcript_path:$tp }')
sout=$(run 200 "$JS" | sed 's/\x1b\[[0-9;]*m//g')
case "$sout" in *-[0-9]*%*) echo "  ★ FAIL negative remaining %: [$sout]"; fail=1 ;; *) echo "  no negative % OK" ;; esac

echo "── T. RATE-SYNC: per-CLASS (W5/W7) authority = the freshest observation — climb / cap-raise drop / anti-reversal / persistence / re-key / toggle / prune / legacy / roll-adoption / class-isolation / sanity-bound"
SLC="$FAKE_HOME/.claude/sl-ratelimit-cache"
nocol() { sed 's/\x1b\[[0-9;]*m//g'; }
# Fixture session ids MUST be UUID-shaped. lib/collect.sh's sid_persistable gate only lets a real Claude Code session id
# (8-4-4-4-12 lowercase hex) persist an observation into the shared cache; a readable label like "sessOld" takes the
# read-only degradation path instead, so every write scenario below would silently pass for the wrong reason. sidof()
# maps a label to a stable UUID-shaped id so the call sites keep their names; seeds and asserts call it for the same label.
sidof() {  # $1=fixture label → its stable UUID-shaped session id
  local h; h=$(printf 'sl-fixture-%s' "$1" | md5 -q)
  printf '%s-%s-%s-%s-%s' "${h:0:8}" "${h:8:4}" "${h:12:4}" "${h:16:4}" "${h:20:12}"
}
rsj() {  # $1=used% $2=resets_at $3=session_id → minimal five_hour-only json (ctx pinned 5% so the only other "%" token is the rate)
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$(sidof "${3:-sl-selftest}")" --argjson u "$1" --argjson r "$2" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{five_hour:{used_percentage:$u, resets_at:$r}}, session_id:$sid, transcript_path:$tp }'; }
# Scenarios pre-seed controlled observation epochs; the one legacy fixture also checks first_seen-based upgrade behavior.
NOW=$(jq -n 'now|floor'); RT=$((NOW + 9000))   # active window key (~2.5h to reset)
OLD=$((NOW - 5000)); RECENT=$((NOW - 100))     # an old vs a recent session's first_seen
# T1 climb: authority is an OLD session at 40; a NEW session (first_seen=now > OLD) reports higher 75 → adopt → remaining 25%
printf "S $(sidof sessOld) %s %s 40 %s - - -\nW5 %s 40 %s\n" "$OLD" "$RT" "$OLD" "$RT" "$OLD" > "$SLC"
t1=$(run 120 "$(rsj 75 "$RT" sessNew)" | nocol)
case "$t1" in *" 25%"*) echo "  T1 newer session raises (climb) → 25% OK" ;; *) echo "  ★ FAIL T1 expected 25% remaining: [$t1]"; fail=1 ;; esac
# T2 cap-raise (THE incident): authority OLD at 70; a NEW session reports LOWER 38 → adopt → remaining 62%, not the stale 30%
printf "S $(sidof sessOld) %s %s 70 %s - - -\nW5 %s 70 %s\n" "$OLD" "$RT" "$OLD" "$RT" "$OLD" > "$SLC"
t2=$(run 120 "$(rsj 38 "$RT" sessNew)" | nocol)
case "$t2" in *" 62%"*) echo "  T2 newer session lowers (cap raised) → 62%, not stale 30% OK" ;; *" 30%"*) echo "  ★ FAIL T2 stuck on stale high 70 (showed 30%): [$t2]"; fail=1 ;; *) echo "  ★ FAIL T2 expected 62%: [$t2]"; fail=1 ;; esac
# T3 older can't override + persistence: authority set by a RECENT session at 75; an OLD frozen-low session reports 40 → ignored → stays 25% (setter need not be rendering)
printf "S $(sidof sessRecent) %s %s 75 %s - - -\nS $(sidof sessOldFrozen) %s %s 40 %s - - -\nW5 %s 75 %s\n" "$RECENT" "$RT" "$RECENT" "$OLD" "$RT" "$OLD" "$RT" "$RECENT" > "$SLC"
t3=$(run 120 "$(rsj 40 "$RT" sessOldFrozen)" | nocol)
case "$t3" in *" 25%"*) echo "  T3 older session can't lower authority (no under-report) → 25% OK" ;; *" 60%"*) echo "  ★ FAIL T3 old frozen-low session overrode authority (showed 60%): [$t3]"; fail=1 ;; *) echo "  ★ FAIL T3 expected 25%: [$t3]"; fail=1 ;; esac
# T4 anti-reversal: after a newer session lowers 70→38, the OLD frozen-HIGH session rendering again must NOT bounce it back to 30%
printf "S $(sidof sessOld) %s %s 70 %s - - -\nW5 %s 70 %s\n" "$OLD" "$RT" "$OLD" "$RT" "$OLD" > "$SLC"
run 120 "$(rsj 38 "$RT" sessNew)" >/dev/null     # newer session lowers to 38 (becomes authority @ now)
t4=$(run 120 "$(rsj 70 "$RT" sessOld)" | nocol)  # the old session reports its stale 70 again
case "$t4" in *" 62%"*) echo "  T4 stale-high old session can't undo the cap-raise → still 62% OK" ;; *" 30%"*) echo "  ★ FAIL T4 reverted to stale 70 (showed 30%): [$t4]"; fail=1 ;; *) echo "  ★ FAIL T4 expected 62%: [$t4]"; fail=1 ;; esac
# T5 keying: a session reporting a NEWER window re-keys the class to its own report — it must NOT inherit the old window's value
printf "S $(sidof sessOld) %s %s 40 %s - - -\nW5 %s 40 %s\n" "$OLD" "$RT" "$OLD" "$RT" "$OLD" > "$SLC"
t5=$(run 120 "$(rsj 0 "$((NOW + 22000))" sessOther)" | nocol)
case "$t5" in *" 100%"*) echo "  T5 separate window not polluted → 100% OK" ;; *) echo "  ★ FAIL T5 window polluted: [$t5]"; fail=1 ;; esac
# T6 toggle: RL_SYNC=false must ignore the cache entirely → a frozen used=0 shows the raw 100% (cache still holds the RT authority)
printf "S $(sidof sessOld) %s %s 70 %s - - -\nW5 %s 70 %s\n" "$OLD" "$RT" "$OLD" "$RT" "$OLD" > "$SLC"
mkdir -p "$WORK/nosync/lib" && cp "$SL"/lib/*.sh "$WORK/nosync/lib/"
sed 's/^RL_SYNC=true/RL_SYNC=false/' "$SL/statusline-command.sh" > "$WORK/nosync/statusline-command.sh"
t6=$(printf '%s' "$(rsj 0 "$RT" sessOld)" | env COLUMNS=120 HOME="$FAKE_HOME" bash "$WORK/nosync/statusline-command.sh" | nocol)
case "$t6" in *" 100%"*) echo "  T6 RL_SYNC=false ignores cache (100%) OK" ;; *) echo "  ★ FAIL T6 false-path consulted cache: [$t6]"; fail=1 ;; esac
# T7 prune: a frame whose window already expired (resets_at<=now) must NOT be persisted as a W line
rm -f "$SLC"; RTpast=$((NOW - 100))
run 120 "$(rsj 90 "$RTpast" sessX)" >/dev/null
if grep -q "^W5 $RTpast " "$SLC" 2>/dev/null; then echo "  ★ FAIL T7 expired window persisted to cache"; fail=1; else echo "  T7 expired window pruned from cache OK"; fi
# T8 legacy: an old-format "<resets_at> <used>" line is ignored (dropped), not read as an authority
printf '%s 99\n' "$RT" > "$SLC"
t8=$(run 120 "$(rsj 10 "$RT" sessZ)" | nocol)
case "$t8" in *" 90%"*) echo "  T8 legacy 2-col line ignored → own 90% OK" ;; *" 1%"*) echo "  ★ FAIL T8 legacy line treated as authority (showed 1%): [$t8]"; fail=1 ;; *) echo "  ★ FAIL T8 expected 90%: [$t8]"; fail=1 ;; esac
# T9 (1.3) RL_REG_TTL clamp: an undersized OR non-numeric RL_REG_TTL must be raised to the 604800 floor, so a still-alive old session's
# registry (S) line is NOT pruned — pruning it makes that session re-rank as NEW next frame and seize authority with its frozen used%.
t9bad=0; OLDF=$((NOW-18000))   # first_seen 5h ago, still well within the 7d window
for ttl in 3600 abc; do
  mkdir -p "$WORK/ttl$ttl/lib" && cp "$SL"/lib/*.sh "$WORK/ttl$ttl/lib/"
  sed "s/^RL_REG_TTL=604800/RL_REG_TTL=$ttl/" "$SL/statusline-command.sh" > "$WORK/ttl$ttl/statusline-command.sh"
  printf "S $(sidof sOldLive) %s %s 70 %s - - -\nW5 %s 70 %s\n" "$OLDF" "$RT" "$OLDF" "$RT" "$OLDF" > "$SLC"
  printf '%s' "$(rsj 70 "$RT" sOldLive)" | env COLUMNS=120 HOME="$FAKE_HOME" bash "$WORK/ttl$ttl/statusline-command.sh" >/dev/null 2>&1
  grep -q "^S $(sidof sOldLive) " "$SLC" 2>/dev/null || { echo "  ★ FAIL T9 RL_REG_TTL=$ttl pruned a live session's registry (clamp missing)"; t9bad=1; }
done
[ "$t9bad" -eq 0 ] && echo "  T9 undersized/non-numeric RL_REG_TTL clamped to 604800 floor (live registry kept) OK" || fail=1
# T10 window-roll adoption (regression: frozen sessions went permanently stale after a roll — showed the pre-roll used% and a
# perpetual 0m countdown): a frame whose OWN resets_at expired must adopt the live per-class authority — value AND resets_at
# (countdown) — for both classes, and must sample the P series under the adopted (effective) live key.
rsj2() {  # $1=used5 $2=reset5 $3=used7 $4=reset7 $5=session_id → five_hour+seven_day json
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$(sidof "${5:-sl-selftest}")" --argjson u5 "$1" --argjson r5 "$2" --argjson u7 "$3" --argjson r7 "$4" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{five_hour:{used_percentage:$u5, resets_at:$r5}, seven_day:{used_percentage:$u7, resets_at:$r7}},
    session_id:$sid, transcript_path:$tp }'; }
RT7=$((NOW + 300000))
printf "S $(sidof sFrozen) %s %s 87 %s %s 79 %s\nS $(sidof sFresh) %s %s 3 %s %s 24 %s\nW5 %s 3 %s\nW7 %s 24 %s\n" \
  "$OLD" "$((NOW-2000))" "$OLD" "$((NOW-1000))" "$OLD" \
  "$RECENT" "$RT" "$RECENT" "$RT7" "$RECENT" "$RT" "$RECENT" "$RT7" "$RECENT" > "$SLC"
t10=$(run 200 "$(rsj2 87 $((NOW-2000)) 79 $((NOW-1000)) sFrozen)" | nocol)
t10bad=0
case "$t10" in *"2H"*" 97%"*) ;; *) echo "  ★ FAIL T10 5h did not adopt live authority value+countdown: [$t10]"; t10bad=1 ;; esac
case "$t10" in *" 76%"*) ;; *) echo "  ★ FAIL T10 7d did not adopt live authority: [$t10]"; t10bad=1 ;; esac
case "$t10" in *" 13%"*|*" 21%"*) echo "  ★ FAIL T10 frozen pre-roll used% leaked into the display: [$t10]"; t10bad=1 ;; esac
grep -q "^P $RT " "$SLC" 2>/dev/null || { echo "  ★ FAIL T10 frozen frame did not sample under the effective live key"; t10bad=1; }
[ "$t10bad" -eq 0 ] && echo "  T10 post-roll frame adopts live W5+W7 authority (value + countdown + effective-key sample) OK" || fail=1
# T11 class isolation: with only a live W7 authority, an expired 5h window must NOT cross-adopt it — the 5h segment keeps the
# frozen fallback (own value + 0m countdown, the documented no-authority residual), while 7d adopts its own class authority.
printf "S $(sidof sFrozen) %s %s 87 %s %s 79 %s\nS $(sidof sFresh) %s - - - %s 24 %s\nW7 %s 24 %s\n" \
  "$OLD" "$((NOW-2000))" "$OLD" "$((NOW-1000))" "$OLD" "$RECENT" "$RT7" "$RECENT" "$RT7" "$RECENT" > "$SLC"
t11=$(run 200 "$(rsj2 87 $((NOW-2000)) 79 $((NOW-1000)) sFrozen)" | nocol)
t11bad=0
case "$t11" in *"0m 13%"*) ;; *) echo "  ★ FAIL T11 expected frozen 5h fallback (0m 13%): [$t11]"; t11bad=1 ;; esac
case "$t11" in *" 76%"*) ;; *) echo "  ★ FAIL T11 7d did not adopt its class authority: [$t11]"; t11bad=1 ;; esac
if grep -q "^W5 " "$SLC" 2>/dev/null; then echo "  ★ FAIL T11 an expired 5h report was persisted as authority"; t11bad=1; fi
[ "$t11bad" -eq 0 ] && echo "  T11 class isolation: 5h keeps frozen fallback, 7d adopts W7 OK" || fail=1
# T12 window-key sanity bound: an absurd far-future key (>= now+691200, 8d) must be refused on load AND on report — it can never
# become an immortal authority (the real user cache carried a W 9999999999 line for over a month before this guard).
printf "S $(sidof sFroz) %s %s 10 %s - - -\nW5 9999999999 28 %s\n" "$OLD" "$RT" "$OLD" "$RECENT" > "$SLC"
t12=$(run 200 "$(rsj 10 "$RT" sFroz)" | nocol)
t12bad=0
case "$t12" in *" 90%"*) ;; *) echo "  ★ FAIL T12 absurd stored key won authority (expected own 90%): [$t12]"; t12bad=1 ;; esac
if grep -q "^W[57] 9999999999 " "$SLC" 2>/dev/null; then echo "  ★ FAIL T12 absurd authority key survived the rewrite"; t12bad=1; fi
run 200 "$(rsj 10 9999999999 sAbsRep)" >/dev/null
if grep -q "^W[57] 9999999999 " "$SLC" 2>/dev/null; then echo "  ★ FAIL T12 absurd reported key became authority"; t12bad=1; fi
[ "$t12bad" -eq 0 ] && echo "  T12 far-future keys refused on load and report (no immortal authority) OK" || fail=1
# T13 legacy/malformed migration: the one retained 3-field S fixture upgrades in place, valid 9-field S survives,
# wrong-arity S and untagged W are dropped, and the legacy session seeds W5 because no valid authority exists.
printf "S $(sidof sOld2) %s\nS sNine %s %s 20 %s - - -\nS sBroken %s %s 20\nW %s 40 %s\n" \
  "$OLD" "$RECENT" "$RT" "$RECENT" "$OLD" "$RT" "$RT" "$RECENT" > "$SLC"
t13=$(run 200 "$(rsj 75 "$RT" sOld2)" | nocol)
t13bad=0
case "$t13" in *" 25%"*) ;; *"60%"*) echo "  ★ FAIL T13 legacy W line adopted as authority (showed 60%): [$t13]"; t13bad=1 ;; *) echo "  ★ FAIL T13 expected 25%: [$t13]"; t13bad=1 ;; esac
if grep -q "^W $RT " "$SLC" 2>/dev/null; then echo "  ★ FAIL T13 legacy W line carried forward"; t13bad=1; fi
grep -q "^W5 $RT 75 " "$SLC" 2>/dev/null || { echo "  ★ FAIL T13 own report did not seed the class authority"; t13bad=1; }
awk -v r="$RT" -v fs="$OLD" -v sid="$(sidof sOld2)" '$1=="S"&&NF==11&&$2==sid&&$3==fs&&$4==r&&$5==75&&$6==fs&&$7=="-"&&$8=="-"&&$9=="-"&&$10=="-"&&$11~/^[0-9]+$/{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T13 legacy S row was not upgraded to 11 fields with first_seen observation"; t13bad=1; }
grep -q "^S sNine $RECENT $RT 20 $RECENT - - - - $RECENT$" "$SLC" || { echo "  ★ FAIL T13 valid 9-field S row did not survive"; t13bad=1; }
grep -q '^S sBroken ' "$SLC" && { echo "  ★ FAIL T13 wrong-arity S row survived"; t13bad=1; }
[ "$t13bad" -eq 0 ] && echo "  T13 legacy S upgraded; valid 9-field S kept; malformed S and untagged W dropped OK" || fail=1

# T14 older active session overrides an idle newer session when its reported pair changes.
printf "S $(sidof sActive) %s %s 40 %s %s 24 %s\nS $(sidof sIdle) %s %s 70 %s %s 24 %s\nW5 %s 70 %s\nW7 %s 24 %s\n" \
  "$OLD" "$RT" "$OLD" "$RT7" "$OLD" "$RECENT" "$RT" "$RECENT" "$RT7" "$RECENT" "$RT" "$RECENT" "$RT7" "$RECENT" > "$SLC"
t14=$(run 200 "$(rsj2 75 "$RT" 24 "$RT7" sActive)" | nocol); t14bad=0
case "$t14" in *" 25%"*) ;; *) echo "  ★ FAIL T14 older active session did not replace idle authority: [$t14]"; t14bad=1 ;; esac
if ! awk -v r="$RT" -v min="$RECENT" '$1=="W5"&&NF==4&&$2==r&&$3==75&&$4>min{ok=1} END{exit !ok}' "$SLC"; then echo "  ★ FAIL T14 W5 did not persist the changed pair with fresh observed_at"; t14bad=1; fi
if ! awk -v r="$RT" -v min="$RECENT" -v sid="$(sidof sActive)" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$4==r&&$5==75&&$6>min{ok=1} END{exit !ok}' "$SLC"; then echo "  ★ FAIL T14 active S row did not record the changed pair"; t14bad=1; fi
[ "$t14bad" -eq 0 ] && echo "  T14 older active session overrides idle newer session with freshest observation OK" || fail=1

# T17 follows T14: the idle session reports its unchanged stale pair and must not take authority back.
wbefore=$(grep "^W5 $RT " "$SLC")
t17=$(run 200 "$(rsj2 70 "$RT" 24 "$RT7" sIdle)" | nocol); t17bad=0
case "$t17" in *" 25%"*) ;; *) echo "  ★ FAIL T17 idle unchanged session re-took authority: [$t17]"; t17bad=1 ;; esac
wafter=$(grep "^W5 $RT " "$SLC")
[ "$wbefore" = "$wafter" ] || { echo "  ★ FAIL T17 W5 changed: before=[$wbefore] after=[$wafter]"; t17bad=1; }
awk -v r="$RT" -v o="$RECENT" -v sid="$(sidof sIdle)" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$4==r&&$5==70&&$6==o{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T17 idle S row refreshed its carried observation"; t17bad=1; }
[ "$t17bad" -eq 0 ] && echo "  T17 idle unchanged session cannot re-take authority OK" || fail=1

# T15 a cap increase can lower used%; the changed lower pair is still the freshest observation.
printf "S $(sidof sActive) %s %s 70 %s - - -\nS $(sidof sIdle) %s %s 70 %s - - -\nW5 %s 70 %s\n" \
  "$OLD" "$RT" "$OLD" "$RECENT" "$RT" "$RECENT" "$RT" "$RECENT" > "$SLC"
t15=$(run 200 "$(rsj 38 "$RT" sActive)" | nocol); t15bad=0
case "$t15" in *" 62%"*) ;; *) echo "  ★ FAIL T15 cap-raise drop was not adopted: [$t15]"; t15bad=1 ;; esac
awk -v r="$RT" -v min="$RECENT" '$1=="W5"&&NF==4&&$2==r&&$3==38&&$4>min{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T15 lower W5 value/observation not persisted"; t15bad=1; }
awk -v r="$RT" -v min="$RECENT" -v sid="$(sidof sActive)" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$4==r&&$5==38&&$6>min{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T15 active S row did not record the lowered pair"; t15bad=1; }
[ "$t15bad" -eq 0 ] && echo "  T15 cap-raise drop adopted by freshest observation OK" || fail=1

# T16 a changed reset key is a fresh observation and re-keys the whole class without retaining the old W5.
RTOLD=$((NOW+120)); RTNEW=$((NOW+9000))
printf "S $(sidof sActive) %s %s 87 %s - - -\nS $(sidof sIdle) %s %s 87 %s - - -\nW5 %s 87 %s\n" \
  "$OLD" "$RTOLD" "$OLD" "$RECENT" "$RTOLD" "$RECENT" "$RTOLD" "$RECENT" > "$SLC"
t16=$(run 200 "$(rsj 3 "$RTNEW" sActive)" | nocol); t16bad=0
case "$t16" in *" 97%"*) ;; *) echo "  ★ FAIL T16 rolled window was not adopted: [$t16]"; t16bad=1 ;; esac
awk -v r="$RTNEW" -v min="$RECENT" '$1=="W5"&&NF==4&&$2==r&&$3==3&&$4>min{n++} END{exit !(n==1)}' "$SLC" || { echo "  ★ FAIL T16 new W5 key/value/observation not persisted exactly once"; t16bad=1; }
awk -v r="$RTNEW" -v min="$RECENT" -v sid="$(sidof sActive)" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$4==r&&$5==3&&$6>min{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T16 active S row did not record the rolled pair"; t16bad=1; }
grep -q "^W5 $RTOLD " "$SLC" && { echo "  ★ FAIL T16 old W5 key survived window re-key"; t16bad=1; }
[ "$t16bad" -eq 0 ] && echo "  T16 window roll adopts new key and drops old class record OK" || fail=1

# T18 family (2026-09-28 incident): an idle session on an older Claude Code build re-sends its last reading as the unrounded
# product utilization*100 (e.g. 56.00000000000001). The cache stores it through awk's six-digit conversion as 56, so a pair test
# on the raw numbers saw a change on every frame and handed the idle session the class authority once a minute. Every other case
# in this section uses integer literals, which is why T17 passed while the field failed.
# ccpct() prints what each known build sends, computed in IEEE-754 doubles by jq (byte-identical to Node for these formulas):
# old = utilization*100 unrounded, new = Math.round(utilization*1000)/10. Session ids go through sidof: a non-UUID id takes the
# read-only path of the writer gate and every case below would pass vacuously on the unfixed tree.
ccpct() {  # $1=utilization $2=old|new → the used_percentage literal that build sends
  case "$2" in
    old) jq -n --argjson u "$1" '$u*100' ;;
    new) jq -n --argjson u "$1" '($u*1000|round)/10' ;;
  esac
}
rsj7() {  # $1=used7% literal $2=resets_at $3=session label → seven_day-only json (sid via sidof)
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$(sidof "$3")" --argjson u "$1" --argjson r "$2" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{seven_day:{used_percentage:$u, resets_at:$r}}, session_id:$sid, transcript_path:$tp }'; }
# Helper self-check: the literal table of the spec requirement "Pair-change test compares used% rounded to one decimal place".
t18hbad=0
while read -r hu hold hnew; do
  [ "$(ccpct "$hu" old)" = "$hold" ] || { echo "  ★ FAIL T18 helper: $hu old gave [$(ccpct "$hu" old)], want [$hold]"; t18hbad=1; }
  [ "$(ccpct "$hu" new)" = "$hnew" ] || { echo "  ★ FAIL T18 helper: $hu new gave [$(ccpct "$hu" new)], want [$hnew]"; t18hbad=1; }
done <<'CCPCT'
0.07 7.000000000000001 7
0.29 28.999999999999996 29
0.56 56.00000000000001 56
0.58 57.99999999999999 58
0.5612345 56.12345 56.1
0.5831 58.309999999999995 58.3
CCPCT
[ "$t18hbad" -eq 0 ] && echo "  T18 fixture helper reproduces both Claude Code formulas (spec table) OK" || fail=1
T18FS=$((NOW - 2000)); T18O=$((NOW - 1500))   # idle session: first seen long ago, last observed before the newer W record

# T18 the incident: a newer session holds W7 at 73; the idle session whose row records 56 renders twice with the 0.56 old literal.
t18lit=$(ccpct 0.56 old); t18bad=0; t18sid=$(sidof sIdle18)
printf "S %s %s - - - %s 73 %s\nS %s %s - - - %s 56 %s\nW7 %s 73 %s\n" \
  "$(sidof sNewer18)" "$RECENT" "$RT7" "$RECENT" "$t18sid" "$T18FS" "$RT7" "$T18O" "$RT7" "$RECENT" > "$SLC"
t18w=$(grep '^W7 ' "$SLC"); t18j=$(rsj7 "$t18lit" "$RT7" sIdle18)
case "$t18j" in *"\"used_percentage\":$t18lit,"*) ;; *) echo "  ★ FAIL T18 fixture lost the unrounded literal [$t18lit]: [$t18j]"; t18bad=1 ;; esac
for t18n in 1 2; do
  t18=$(run 200 "$t18j" | nocol)
  case "$t18" in *" 27%"*) ;; *) echo "  ★ FAIL T18 frame $t18n: idle session repeating $t18lit took the 7d authority (expected 27% left): [$t18]"; t18bad=1 ;; esac
  [ "$(grep '^W7 ' "$SLC")" = "$t18w" ] || { echo "  ★ FAIL T18 frame $t18n: W7 changed: before=[$t18w] after=[$(grep '^W7 ' "$SLC")]"; t18bad=1; }
  awk -v sid="$t18sid" -v r="$RT7" -v o="$T18O" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$7==r&&$8==56&&$9==o{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T18 frame $t18n: idle row o7 moved: [$(grep "^S $t18sid " "$SLC")]"; t18bad=1; }
done
[ "$t18bad" -eq 0 ] && echo "  T18 idle session repeating an unrounded 7d literal ($t18lit) cannot re-take the authority OK" || fail=1

# T18b the five-hour twin: a newer session holds W5 at 20; the idle session whose row records 7 renders with the 0.07 old literal.
t18blit=$(ccpct 0.07 old); t18bbad=0; t18bsid=$(sidof sIdle18b)
printf "S %s %s %s 20 %s - - -\nS %s %s %s 7 %s - - -\nW5 %s 20 %s\n" \
  "$(sidof sNewer18b)" "$RECENT" "$RT" "$RECENT" "$t18bsid" "$T18FS" "$RT" "$T18O" "$RT" "$RECENT" > "$SLC"
t18bw=$(grep '^W5 ' "$SLC")
t18b=$(run 200 "$(rsj "$t18blit" "$RT" sIdle18b)" | nocol)
case "$t18b" in *" 80%"*) ;; *) echo "  ★ FAIL T18b idle session repeating $t18blit took the 5h authority (expected 80% left): [$t18b]"; t18bbad=1 ;; esac
[ "$(grep '^W5 ' "$SLC")" = "$t18bw" ] || { echo "  ★ FAIL T18b W5 changed: before=[$t18bw] after=[$(grep '^W5 ' "$SLC")]"; t18bbad=1; }
awk -v sid="$t18bsid" -v r="$RT" -v o="$T18O" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$4==r&&$5==7&&$6==o{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T18b idle row o5 moved: [$(grep "^S $t18bsid " "$SLC")]"; t18bbad=1; }
[ "$t18bbad" -eq 0 ] && echo "  T18b idle session repeating an unrounded 5h literal ($t18blit) cannot re-take the authority OK" || fail=1

# T18c formula sweep: p = 0..100, utilization p/100, both formulas, both classes in one frame. The idle row starts with no
# recorded pair; the first frame records it, and the repeat must move neither the observation times nor either class record.
# No value is pre-selected, so the sweep encodes no assumption about which literals carry float noise.
t18cbad=0; t18cn=0; t18csid=$(sidof sSweep18)
t18csnap() { awk -v sid="$t18csid" '$1=="S"&&$2==sid{s=s $4" "$6" "$7" "$9} $1=="W5"||$1=="W7"{s=s" | "$0} END{print s}' "$SLC"; }   # one line: "r5 o5 r7 o7 | W5 ... | W7 ..."
for t18cp in $(seq 0 100); do
  t18cu=$(jq -n --argjson p "$t18cp" '$p/100')
  for t18cf in old new; do
    t18clit=$(ccpct "$t18cu" "$t18cf"); t18cn=$((t18cn + 1))
    printf "S %s %s - - - - - -\nW5 %s 50 %s\nW7 %s 50 %s\n" "$t18csid" "$OLD" "$RT" "$RECENT" "$RT7" "$RECENT" > "$SLC"
    t18cj=$(rsj2 "$t18clit" "$RT" "$t18clit" "$RT7" sSweep18)
    run 200 "$t18cj" >/dev/null; t18c1=$(t18csnap)
    run 200 "$t18cj" >/dev/null; t18c2=$(t18csnap)
    case "$t18c1" in "$RT $OLD $RT7 $OLD |"*) ;; *) echo "  ★ FAIL T18c p=$t18cp $t18cf literal=$t18clit: first frame did not record the pair: [$t18c1]"; t18cbad=1; continue ;; esac
    [ "$t18c1" = "$t18c2" ] || { echo "  ★ FAIL T18c p=$t18cp $t18cf literal=$t18clit: repeat moved an observation time or class record: [$t18c1] -> [$t18c2]"; t18cbad=1; }
  done
done
[ "$t18cbad" -eq 0 ] && echo "  T18c formula sweep: $t18cn cases (p=0..100 x old/new, both classes), no repeat re-stamps a session OK" || fail=1

# T18d a row written before rounding existed (56.1234) re-reported as 56.12345: the same tenth, so the observation is carried over
# and the row is rewritten as 56.1. Rounding only the incoming value would compare 56.1 with 56.1234 and re-stamp it once at upgrade.
t18dbad=0; t18dsid=$(sidof sB18d)
printf "S %s %s - - - %s 56.1234 %s\nW7 %s 73 %s\n" "$t18dsid" "$T18FS" "$RT7" "$T18O" "$RT7" "$RECENT" > "$SLC"
t18dw=$(grep '^W7 ' "$SLC")
run 200 "$(rsj7 56.12345 "$RT7" sB18d)" >/dev/null
[ "$(grep '^W7 ' "$SLC")" = "$t18dw" ] || { echo "  ★ FAIL T18d W7 changed: before=[$t18dw] after=[$(grep '^W7 ' "$SLC")]"; t18dbad=1; }
grep -q "^S $t18dsid $T18FS - - - $RT7 56\\.1 $T18O - [0-9][0-9]*\$" "$SLC" || { echo "  ★ FAIL T18d pre-rounding row was not carried over as 56.1: [$(grep "^S $t18dsid " "$SLC")]"; t18dbad=1; }
[ "$t18dbad" -eq 0 ] && echo "  T18d pre-rounding row (56.1234) re-reported as 56.12345 keeps its o7 and is rewritten as 56.1 OK" || fail=1

# T18e positive control: a genuine change of one tenth (56 -> 56.1) is a fresh observation, stamped now and adopted.
# It holds before and after the fix; rounding coarser than one decimal would hide the change and turn it red.
t18ebad=0; t18esid=$(sidof sA18e)
printf "S %s %s - - - %s 56 %s\nW7 %s 56 %s\n" "$t18esid" "$T18FS" "$RT7" "$T18O" "$RT7" "$T18O" > "$SLC"
t18et=$(date +%s)
run 200 "$(rsj7 56.1 "$RT7" sA18e)" >/dev/null
awk -v sid="$t18esid" -v r="$RT7" -v t="$t18et" '$1=="S"&&NF==11&&$10=="-"&&$11~/^[0-9]+$/&&$2==sid&&$7==r&&$8=="56.1"&&$9>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T18e a 0.1 change was not stamped now: [$(grep "^S $t18esid " "$SLC")]"; t18ebad=1; }
awk -v r="$RT7" -v t="$t18et" '$1=="W7"&&NF==4&&$2==r&&$3=="56.1"&&$4>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T18e W7 did not adopt 56.1 at now: [$(grep '^W7 ' "$SLC")]"; t18ebad=1; }
[ "$t18ebad" -eq 0 ] && echo "  T18e a 0.1 change (56 -> 56.1) is stamped now and adopted as W7 56.1 OK" || fail=1
rm -f "$SLC"

# T19-T22 (rate-sync-freshness-from-api-counter): the observation time comes from Claude Code's API-activity counter,
# cost.total_api_duration_ms, which moves only when a model response completed after its rate-limit headers were applied.
# A counter that did not advance means no new data, whatever the reported number does; a report with no recorded counter
# gets observation time 0 (freshness unknown). Assertions marked "(format)" pin the eleven-field row
# `S <sid> <first_seen> <r5> <u5> <o5> <r7> <u7> <o7> <api_ms> <last_seen>`; every other assertion is behavioural (the displayed
# remaining %, the W5/W7 record, a P sample, a sighting file), so a red run on the pre-change tree can be read by reason.
# Most cases seed the previous nine-field row, which both trees read, and let one frame of the code under test record the
# counter baseline before the frame that is judged; that keeps the behavioural verdict free of the format difference.
# rsjc: statusline JSON with any combination of five_hour / seven_day and a VERBATIM cost.total_api_duration_ms literal.
rsjc() {  # $1=used5 $2=reset5 $3=used7 $4=reset7 ("-" omits the class) $5=counter JSON literal or "absent" $6=label (via sidof) or raw:<sid>
  local sid
  case "$6" in raw:*) sid=${6#raw:} ;; *) sid=$(sidof "$6") ;; esac
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$sid" --arg u5 "$1" --arg r5 "$2" --arg u7 "$3" --arg r7 "$4" --arg c "$5" '
    ( (if $u5 == "-" then {} else {five_hour:{used_percentage:($u5|fromjson), resets_at:($r5|fromjson)}} end)
    + (if $u7 == "-" then {} else {seven_day:{used_percentage:($u7|fromjson), resets_at:($r7|fromjson)}} end) ) as $rl
    | { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
        session_id:$sid, transcript_path:$tp }
    + (if $rl == {} then {} else {rate_limits:$rl} end)
    + (if $c == "absent" then {} else {cost:{total_api_duration_ms:($c|fromjson)}} end)'
}
srow() { awk -v sid="$(sidof "$1")" '$1=="S"&&$2==sid' "$SLC"; }   # $1=label → that session's registry row as stored
SEEN="$SLC.seen"; T19LOCK="$SLC.lock"
t19wait() { while [ "$(date +%s)" -le "$1" ]; do sleep 0.2; done; }  # $1=epoch second → return once the clock has passed it
# Helper self-check: each counter literal reaches the script byte-for-byte, and "absent" sends no cost object.
t19hbad=0
for t19hl in 43500 0 null 12.5 '"abc"' absent; do
  t19hw="{\"total_api_duration_ms\":$t19hl}"; [ "$t19hl" = absent ] && t19hw=null
  t19hg=$(rsjc 10 "$RT" 56.00000000000001 "$RT7" "$t19hl" sHelp19 | jq -c .cost)
  [ "$t19hg" = "$t19hw" ] || { echo "  ★ FAIL T19 helper: counter literal [$t19hl] reached the script as [$t19hg], want [$t19hw]"; t19hbad=1; }
done
case "$(rsjc 10 "$RT" 56.00000000000001 "$RT7" 0 sHelp19)" in *'"used_percentage":56.00000000000001,'*) ;;
  *) echo "  ★ FAIL T19 helper lost the unrounded used% literal"; t19hbad=1 ;; esac
[ "$(rsjc - - - - absent sHelp19 | jq -c '.rate_limits')" = null ] || { echo "  ★ FAIL T19 helper: omitting both classes still sent rate_limits"; t19hbad=1; }
[ "$t19hbad" -eq 0 ] && echo "  T19 fixture helper passes every counter literal (digits, 0, null, 12.5, string, absent) through verbatim OK" || fail=1

# T19a an advanced counter stamps the report now even when the value is unchanged (spec: a busy session confirms 74).
t19abad=0; tn=$(date +%s); t19afs=$((tn-5000))
printf "S %s %s - - - %s 74 %s\nW7 %s 74 %s\n" "$(sidof sAct19a)" "$t19afs" "$RT7" $((tn-3000)) "$RT7" $((tn-100)) > "$SLC"
t19aw=$(grep '^W7 ' "$SLC")
run 200 "$(rsjc - - 74 "$RT7" 42000 sAct19a)" >/dev/null        # records the counter baseline; nothing new, nothing re-stamped
[ "$(grep '^W7 ' "$SLC")" = "$t19aw" ] || { echo "  ★ FAIL T19a the baseline frame re-stamped W7: [$(grep '^W7 ' "$SLC")]"; t19abad=1; }
t19a=$(run 200 "$(rsjc - - 74 "$RT7" 43500 sAct19a)" | nocol)     # a response arrived: the counter advanced, the value did not change
case "$t19a" in *" 26%"*) ;; *) echo "  ★ FAIL T19a expected 26% remaining: [$t19a]"; t19abad=1 ;; esac
awk -v r="$RT7" -v t="$tn" '$1=="W7"&&NF==4&&$2==r&&$3==74&&$4>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T19a an advanced counter did not re-stamp W7 (same value, new data): [$(grep '^W7 ' "$SLC")]"; t19abad=1; }
srow sAct19a | awk -v fs="$t19afs" -v r="$RT7" -v t="$tn" 'NF==11&&$3==fs&&$4=="-"&&$5=="-"&&$6=="-"&&$7==r&&$8==74&&$9>=t&&$10=="43500"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19a (format) row: [$(srow sAct19a)]"; t19abad=1; }
[ "$t19abad" -eq 0 ] && echo "  T19a an advanced counter re-stamps an unchanged 74 as a fresh observation OK" || fail=1

# T19b an idle session with an unchanged counter keeps its observation time, in any float formatting (guards E1).
t19bbad=0; tn=$(date +%s); t19bo=$((tn-3000))
printf "S %s %s - - - %s 56 %s\nW7 %s 73 %s\n" "$(sidof sIdle19b)" $((tn-5000)) "$RT7" "$t19bo" "$RT7" $((tn-100)) > "$SLC"
t19bw=$(grep '^W7 ' "$SLC")
for t19bn in 1 2 3; do                                             # frame 1 records the baseline; frames 2 and 3 repeat it
  t19bt=$(date +%s)
  t19b=$(run 200 "$(rsjc - - 56.00000000000001 "$RT7" 42000 sIdle19b)" | nocol)
  case "$t19b" in *" 27%"*) ;; *) echo "  ★ FAIL T19b frame $t19bn: idle session took the 7d authority (expected 27% left): [$t19b]"; t19bbad=1 ;; esac
  [ "$(grep '^W7 ' "$SLC")" = "$t19bw" ] || { echo "  ★ FAIL T19b frame $t19bn: W7 changed: [$(grep '^W7 ' "$SLC")]"; t19bbad=1; }
  srow sIdle19b | awk -v o="$t19bo" '$9==o{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19b frame $t19bn: o7 moved: [$(srow sIdle19b)]"; t19bbad=1; }
  srow sIdle19b | awk -v r="$RT7" -v o="$t19bo" -v t="$t19bt" 'NF==11&&$7==r&&$8==56&&$9==o&&$10=="42000"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19b frame $t19bn (format) row: [$(srow sIdle19b)]"; t19bbad=1; }
done
[ "$t19bbad" -eq 0 ] && echo "  T19b idle session repeating 56.00000000000001 with an unchanged counter keeps o7 and shows 27% OK" || fail=1

# T19c a changed pair without a counter advance does not refresh the observation (spec: a quota probe changed the reading).
t19cbad=0; tn=$(date +%s); t19cfs=$((tn-5000)); t19co=$((tn-3000))
printf "S %s %s - - - %s 70 %s\nW7 %s 73 %s\n" "$(sidof sProbe19c)" "$t19cfs" "$RT7" "$t19co" "$RT7" $((tn-100)) > "$SLC"
t19cw=$(grep '^W7 ' "$SLC")
run 200 "$(rsjc - - 70 "$RT7" 42000 sProbe19c)" >/dev/null        # baseline
t19c=$(run 200 "$(rsjc - - 75 "$RT7" 42000 sProbe19c)" | nocol)   # the value moved, the counter did not
case "$t19c" in *" 27%"*) ;; *) echo "  ★ FAIL T19c a changed pair without a counter advance took the authority (expected 27% left): [$t19c]"; t19cbad=1 ;; esac
[ "$(grep '^W7 ' "$SLC")" = "$t19cw" ] || { echo "  ★ FAIL T19c W7 changed: before=[$t19cw] after=[$(grep '^W7 ' "$SLC")]"; t19cbad=1; }
srow sProbe19c | awk -v o="$t19co" '$8==75&&$9==o{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19c the new pair was not recorded with the carried o7: [$(srow sProbe19c)]"; t19cbad=1; }
srow sProbe19c | awk -v fs="$t19cfs" -v r="$RT7" -v o="$t19co" -v t="$tn" 'NF==11&&$3==fs&&$7==r&&$8==75&&$9==o&&$10=="42000"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19c (format) row: [$(srow sProbe19c)]"; t19cbad=1; }
[ "$t19cbad" -eq 0 ] && echo "  T19c a changed pair without a counter advance keeps its o7 and leaves W7 alone OK" || fail=1

# T19d (E-clear) a new session id carrying an older reading cannot take the authority; its first advanced frame is fresh.
t19dbad=0; tn=$(date +%s)
printf "W7 %s 73 %s\n" "$RT7" $((tn-100)) > "$SLC"
t19dw=$(grep '^W7 ' "$SLC")
t19d=$(run 200 "$(rsjc - - 56 "$RT7" 0 sNew19d)" | nocol)          # /clear in an idle process: new id, counter 0, hours-old 56
case "$t19d" in *" 27%"*) ;; *) echo "  ★ FAIL T19d (E-clear) a new id with counter 0 took the authority with its old 56 (expected 27% left): [$t19d]"; t19dbad=1 ;; esac
[ "$(grep '^W7 ' "$SLC")" = "$t19dw" ] || { echo "  ★ FAIL T19d (E-clear) W7 changed: [$(grep '^W7 ' "$SLC")]"; t19dbad=1; }
t19dfs=$(srow sNew19d | awk '{print $3}')
srow sNew19d | awk -v r="$RT7" -v t="$tn" 'NF==11&&$3>=t&&$4=="-"&&$7==r&&$8==56&&$9=="0"&&$10=="0"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19d (format) first row: [$(srow sNew19d)]"; t19dbad=1; }
t19dt=$(date +%s)
t19d2=$(run 200 "$(rsjc - - 75 "$RT7" 1800 sNew19d)" | nocol)      # the first reply: counter 0 -> 1800
case "$t19d2" in *" 25%"*) ;; *) echo "  ★ FAIL T19d the first advanced frame was not adopted (expected 25% left): [$t19d2]"; t19dbad=1 ;; esac
awk -v r="$RT7" -v t="$t19dt" '$1=="W7"&&NF==4&&$2==r&&$3==75&&$4>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T19d W7 did not take 75 at now: [$(grep '^W7 ' "$SLC")]"; t19dbad=1; }
srow sNew19d | awk -v fs="$t19dfs" -v r="$RT7" -v t="$t19dt" 'NF==11&&$3==fs&&$7==r&&$8==75&&$9>=t&&$10=="1800"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19d (format) second row: [$(srow sNew19d)]"; t19dbad=1; }
[ "$t19dbad" -eq 0 ] && echo "  T19d (E-clear) a new id with counter 0 cannot take W7; its first advanced frame is adopted OK" || fail=1

# T19e (E-first) a session registered at startup, before its first reply, is fresh on its first real report.
t19ebad=0; tn=$(date +%s); t19efs=$((tn-5000))
printf "S %s %s - - - - - -\nW7 %s 70 %s\n" "$(sidof sStart19e)" "$t19efs" "$RT7" $((tn-100)) > "$SLC"
run 200 "$(rsjc - - - - 0 sStart19e)" >/dev/null                  # startup frame: no rate_limits yet, counter 0
srow sStart19e | awk -v fs="$t19efs" -v t="$tn" 'NF==11&&$3==fs&&$4=="-"&&$7=="-"&&$10=="0"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19e (format) startup row: [$(srow sStart19e)]"; t19ebad=1; }
t19e=$(run 200 "$(rsjc - - 73 "$RT7" 5200 sStart19e)" | nocol)     # first reply: first real report, counter advanced
case "$t19e" in *" 27%"*) ;; *) echo "  ★ FAIL T19e (E-first) the first real report lost to an older record (expected 27% left): [$t19e]"; t19ebad=1 ;; esac
awk -v r="$RT7" -v t="$tn" '$1=="W7"&&NF==4&&$2==r&&$3==73&&$4>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T19e (E-first) W7 did not take 73 at now: [$(grep '^W7 ' "$SLC")]"; t19ebad=1; }
srow sStart19e | awk -v fs="$t19efs" -v r="$RT7" -v t="$tn" 'NF==11&&$3==fs&&$7==r&&$8==73&&$9>=t&&$10=="5200"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19e (format) row: [$(srow sStart19e)]"; t19ebad=1; }
[ "$t19ebad" -eq 0 ] && echo "  T19e (E-first) the first report after the first reply is stamped now, not first_seen OK" || fail=1

# T19f a smaller counter (a resumed session) becomes the new baseline, and the next increase is fresh.
t19fbad=0; tn=$(date +%s); t19fo=$((tn-100))
printf "S %s %s - - - %s 73 %s\nW7 %s 73 %s\n" "$(sidof sRes19f)" $((tn-5000)) "$RT7" "$t19fo" "$RT7" "$t19fo" > "$SLC"
t19fw=$(grep '^W7 ' "$SLC")
run 200 "$(rsjc - - 73 "$RT7" 50000 sRes19f)" >/dev/null           # baseline 50000
run 200 "$(rsjc - - 73 "$RT7" 20000 sRes19f)" >/dev/null           # resumed: restored to a smaller saved counter
[ "$(grep '^W7 ' "$SLC")" = "$t19fw" ] || { echo "  ★ FAIL T19f a smaller counter counted as an advance: [$(grep '^W7 ' "$SLC")]"; t19fbad=1; }
srow sRes19f | awk -v o="$t19fo" '$9==o&&$10=="20000"{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19f (format) the smaller counter was not recorded as the baseline: [$(srow sRes19f)]"; t19fbad=1; }
t19ft=$(date +%s)
run 200 "$(rsjc - - 73 "$RT7" 20500 sRes19f)" >/dev/null           # 20000 -> 20500: a response after the resume
awk -v r="$RT7" -v t="$t19ft" '$1=="W7"&&NF==4&&$2==r&&$3==73&&$4>=t{ok=1} END{exit !ok}' "$SLC" || { echo "  ★ FAIL T19f the increase past the smaller baseline was not fresh: [$(grep '^W7 ' "$SLC")]"; t19fbad=1; }
srow sRes19f | awk -v t="$t19ft" 'NF==11&&$9>=t&&$10=="20500"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19f (format) row: [$(srow sRes19f)]"; t19fbad=1; }
[ "$t19fbad" -eq 0 ] && echo "  T19f a smaller counter becomes the baseline and the next increase is fresh OK" || fail=1

# T19g the usable/unusable counter table. A usable counter decides the observation time (here: no recorded counter yet, so the
# changed pair is carried, not stamped); an unusable one falls back to the pair-change rule (the changed pair is stamped now).
t19gbad=0
while read -r t19gl t19gpct t19gfld; do
  tn=$(date +%s); t19go=$((tn-3000))
  printf "S %s %s %s 14 %s - - -\nW5 %s 20 %s\n" "$(sidof "sTab19g$t19gl")" $((tn-5000)) "$RT" "$t19go" "$RT" $((tn-100)) > "$SLC"
  t19g=$(run 200 "$(rsjc 21 "$RT" - - "$t19gl" "sTab19g$t19gl")" | nocol)
  case "$t19g" in *" $t19gpct%"*) ;; *) echo "  ★ FAIL T19g counter [$t19gl]: expected $t19gpct% left: [$t19g]"; t19gbad=1 ;; esac
  srow "sTab19g$t19gl" | awk -v f="$t19gfld" 'NF==11&&$10==f{ok=1} END{exit !ok}' || { echo "  ★ FAIL T19g (format) counter [$t19gl] should be recorded as [$t19gfld]: [$(srow "sTab19g$t19gl")]"; t19gbad=1; }
done <<'T19G'
43500 80 43500
0 80 0
absent 79 -
null 79 -
12.5 79 -
"abc" 79 -
T19G
[ "$t19gbad" -eq 0 ] && echo "  T19g digits (incl. 0) are a usable counter; absent/null/12.5/string fall back to the pair rule and record '-' OK" || fail=1

# T20 (E5) Claude Code leaves an expired window out of the JSON. A session whose own row shows it reported that class keeps showing
# the live class authority (value and countdown); a session that never reported the class stays silent.
t20bad=0; tn=$(date +%s)
printf "S %s %s %s 10 %s %s 56 %s\nW7 %s 2 %s\n" "$(sidof sIdle20)" $((tn-5000)) "$RT" $((tn-3000)) $((tn-100)) $((tn-4000)) "$RT7" $((tn-50)) > "$SLC"
t20=$(run 200 "$(rsjc 10 "$RT" - - 42000 sIdle20)" | nocol)       # 5h object only: the weekly window rolled while it idled
case "$t20" in *"3D11H 98%"*) ;; *) echo "  ★ FAIL T20 (E5) an idle session that stopped receiving seven_day did not show the live W7 (3D11H 98%): [$t20]"; t20bad=1 ;; esac
srow sIdle20 | awk -v r=$((tn-100)) -v o=$((tn-4000)) '$7==r&&$8==56&&$9==o{ok=1} END{exit !ok}' || { echo "  ★ FAIL T20 the adopting session's own 7d triple changed: [$(srow sIdle20)]"; t20bad=1; }
mkdir "$T19LOCK" 2>/dev/null                                       # same frame, read-only (lock held): adoption is identical
t20ro=$(run 200 "$(rsjc 10 "$RT" - - 42000 sIdle20)" | nocol); rmdir "$T19LOCK" 2>/dev/null
case "$t20ro" in *"3D11H 98%"*) ;; *) echo "  ★ FAIL T20 (E5) a read-only frame did not show the live W7: [$t20ro]"; t20bad=1 ;; esac
tn=$(date +%s)
printf "S %s %s %s 40 %s - - -\nW5 %s 3 %s\n" "$(sidof sIdle20b)" $((tn-5000)) $((tn-100)) $((tn-4000)) "$RT" $((tn-50)) > "$SLC"
t20b=$(run 200 "$(rsjc - - - - 42000 sIdle20b)" | nocol)           # no rate_limits object at all
case "$t20b" in *"2H"*" 97%"*) ;; *) echo "  ★ FAIL T20 (E5) an idle session that stopped receiving five_hour did not show the live W5 (2H.. 97%): [$t20b]"; t20bad=1 ;; esac
awk -v r="$RT" -v t="$tn" '$1=="P"&&$2==r&&$3>=t&&$4==3{n++} END{exit !(n==1)}' "$SLC" || { echo "  ★ FAIL T20 (E5) no single P sample under the W5 key with the W5 value: [$(grep '^P ' "$SLC")]"; t20bad=1; }
srow sIdle20b | awk -v r=$((tn-100)) -v o=$((tn-4000)) '$4==r&&$5==40&&$6==o{ok=1} END{exit !ok}' || { echo "  ★ FAIL T20 the adopting session's own 5h triple changed: [$(srow sIdle20b)]"; t20bad=1; }
tn=$(date +%s)
printf "S %s %s %s 10 %s - - -\nW7 %s 2 %s\n" "$(sidof sOther20)" $((tn-5000)) "$RT" $((tn-3000)) "$RT7" $((tn-50)) > "$SLC"
t20c=$(run 200 "$(rsjc 10 "$RT" - - 42000 sOther20)" | nocol)     # never reported seven_day
case "$t20c" in *" 90%"*) ;; *) echo "  ★ FAIL T20 positive control: the five-hour-only session lost its own 5h segment: [$t20c]"; t20bad=1 ;; esac
case "$t20c" in *"98%"*) echo "  ★ FAIL T20 a session that never reported seven_day surfaced another session's W7: [$t20c]"; t20bad=1 ;; esac
t20d=$(run 200 "$(rsjc 10 "$RT" - - 42000 raw:sl-e5probe)" | nocol)   # refused id, no row
case "$t20d" in *" 90%"*) ;; *) echo "  ★ FAIL T20 positive control: the refused id lost its own 5h segment: [$t20d]"; t20bad=1 ;; esac
case "$t20d" in *"98%"*) echo "  ★ FAIL T20 a refused id with no row surfaced another session's W7: [$t20d]"; t20bad=1 ;; esac
[ "$t20bad" -eq 0 ] && echo "  T20 (E5) a session whose row shows the class keeps showing the live authority and sampling 5h; others stay silent OK" || fail=1

# T21 (E4) a lock-contention frame records when it first saw a new API-activity count, so a later writable frame cannot stamp
# that older reading with a later second (spec example: A's 72 seen at 1000 loses to B's 73 observed at 1030).
t21bad=0; tn=$(date +%s); t21a=$(sidof sA21); t21b=$(sidof sB21)
printf "S %s %s - - - %s 71 %s\nS %s %s - - - %s 72 %s\nW7 %s 72 %s\n" \
  "$t21a" $((tn-5000)) "$RT7" $((tn-3000)) "$t21b" $((tn-5000)) "$RT7" $((tn-100)) "$RT7" $((tn-100)) > "$SLC"
run 200 "$(rsjc - - 71 "$RT7" 40000 sA21)" >/dev/null; run 200 "$(rsjc - - 72 "$RT7" 90000 sB21)" >/dev/null   # baselines
cp "$SLC" "$WORK/t21.before"
mkdir "$T19LOCK" 2>/dev/null                                       # another writer holds the lock
t21t0=$(date +%s)
t21c1=$(run 200 "$(rsjc - - 72 "$RT7" 41000 sA21)" | nocol)       # A's response arrived; its frame is read-only
t21t1=$(date +%s); rmdir "$T19LOCK" 2>/dev/null
case "$t21c1" in *" 28%"*) ;; *) echo "  ★ FAIL T21 the contention frame did not display the authority it read (28%): [$t21c1]"; t21bad=1 ;; esac
cmp -s "$SLC" "$WORK/t21.before" || { echo "  ★ FAIL T21 the contention frame changed the shared cache"; t21bad=1; }
t21s=""; [ -f "$SEEN.$t21a" ] && read -r t21sc t21s < "$SEEN.$t21a"
if [ "${t21sc:-}" = 41000 ] && [ -n "$t21s" ] && [ "$t21s" -ge "$t21t0" ] && [ "$t21s" -le "$t21t1" ]; then :; else
  echo "  ★ FAIL T21 (E4) the contention frame did not write the sighting '41000 <second>': [$(cat "$SEEN.$t21a" 2>/dev/null)]"; t21bad=1; t21s=$t21t1; fi
[ "$(stat -f '%Lp' "$SEEN.$t21a" 2>/dev/null)" = 600 ] || { echo "  ★ FAIL T21 the sighting is not mode 600: [$(stat -f '%Lp' "$SEEN.$t21a" 2>/dev/null)]"; t21bad=1; }
t19wait "$t21s"                                                    # B's observation is strictly later than A's sighting
run 200 "$(rsjc - - 73 "$RT7" 91000 sB21)" >/dev/null
t21w=$(grep '^W7 ' "$SLC")
case "$t21w" in "W7 $RT7 73 "*) ;; *) echo "  ★ FAIL T21 B's newer 73 was not adopted: [$t21w]"; t21bad=1 ;; esac
t21c2=$(run 200 "$(rsjc - - 72 "$RT7" 41000 sA21)" | nocol)       # A's next frame is writable, same counter as the sighting
case "$t21c2" in *" 27%"*) ;; *) echo "  ★ FAIL T21 (E4) A's older 72 took the authority from B's 73 (expected 27% left): [$t21c2]"; t21bad=1 ;; esac
[ "$(grep '^W7 ' "$SLC")" = "$t21w" ] || { echo "  ★ FAIL T21 (E4) W7 moved off B's record: before=[$t21w] after=[$(grep '^W7 ' "$SLC")]"; t21bad=1; }
srow sA21 | awk -v s="$t21s" '$8==72&&$9==s{ok=1} END{exit !ok}' || { echo "  ★ FAIL T21 (E4) A's o7 is not the sighting's second $t21s: [$(srow sA21)]"; t21bad=1; }
srow sA21 | awk -v s="$t21s" 'NF==11&&$9==s&&$10=="41000"&&$11>=s{ok=1} END{exit !ok}' || { echo "  ★ FAIL T21 (format) A's row: [$(srow sA21)]"; t21bad=1; }
[ -e "$SEEN.$t21a" ] && { echo "  ★ FAIL T21 the used sighting was not removed"; t21bad=1; }
[ "$t21bad" -eq 0 ] && echo "  T21 (E4) a change first seen under lock contention keeps that second and loses to a later observation OK" || fail=1

# T21b a sighting that does not match the frame's advanced counter (another value, a future second, or malformed) is not used,
# and the writable frame removes it after its cache write.
t21bbad=0
for t21bk in other future junk; do
  tn=$(date +%s); t21bs=$(sidof "sA21b$t21bk")
  printf "S %s %s - - - %s 71 %s\nW7 %s 72 %s\n" "$t21bs" $((tn-5000)) "$RT7" $((tn-3000)) "$RT7" $((tn-100)) > "$SLC"
  run 200 "$(rsjc - - 71 "$RT7" 40000 "sA21b$t21bk")" >/dev/null  # baseline 40000
  case "$t21bk" in
    other)  printf '41000 %s\n' $((tn-2000)) > "$SEEN.$t21bs" ;;   # an older response's sighting
    future) printf '42500 %s\n' $((tn+100000)) > "$SEEN.$t21bs" ;; # right counter, a second in the future
    junk)   printf 'garbage\n' > "$SEEN.$t21bs" ;;
  esac
  t21bt=$(date +%s)
  run 200 "$(rsjc - - 72 "$RT7" 42500 "sA21b$t21bk")" >/dev/null
  srow "sA21b$t21bk" | awk -v t="$t21bt" '$8==72&&$9>=t&&$9<=t+60{ok=1} END{exit !ok}' || { echo "  ★ FAIL T21b [$t21bk] sighting was used instead of now: [$(srow "sA21b$t21bk")]"; t21bbad=1; }
  [ -e "$SEEN.$t21bs" ] && { echo "  ★ FAIL T21b [$t21bk] the unused sighting was not removed"; t21bbad=1; }
done
[ "$t21bbad" -eq 0 ] && echo "  T21b a sighting for another counter, a future second or a malformed one is ignored and removed OK" || fail=1

# T21c frames without a contended advance create no sighting; a symbolic link at the sighting path is never written through.
t21cbad=0; tn=$(date +%s); t21cs=$(sidof sC21c); rm -f "$SEEN".* 2>/dev/null   # judge only what these frames create
t21cnone() {  # $1=case label → FAIL when any sighting file exists
  for f in "$SEEN".*; do [ -e "$f" ] || [ -L "$f" ] || continue; echo "  ★ FAIL T21c [$1] created a sighting: [${f##*/}]"; t21cbad=1; rm -f "$f"; done; }
printf "S %s %s - - - %s 71 %s\nW7 %s 72 %s\n" "$t21cs" $((tn-5000)) "$RT7" $((tn-3000)) "$RT7" $((tn-100)) > "$SLC"
run 200 "$(rsjc - - 71 "$RT7" 40000 sC21c)" >/dev/null             # baseline 40000
run 200 "$(rsjc - - 72 "$RT7" 41000 sC21c)" >/dev/null; t21cnone uncontended
mkdir "$T19LOCK" 2>/dev/null
# The lock stands in for another writer for the six frames below. A frame steals a lock older than RL_LOCK_STALE (10 s), so on a
# busy machine the frames near the end used to become writers; each one therefore renews the lock first.
touch "$T19LOCK"; run 200 "$(rsjc - - 72 "$RT7" 41000 sC21c)" >/dev/null; t21cnone not-advanced
touch "$T19LOCK"; run 200 "$(rsjc - - 72 "$RT7" absent sC21c)" >/dev/null; t21cnone unusable-counter
touch "$T19LOCK"; run 200 "$(rsjc - - 72 "$RT7" 99000 raw:sl-e4probe)" >/dev/null; t21cnone refused-id
touch "$T19LOCK"; run 200 "$(rsjc - - 72 "$RT7" 99000 raw:)" >/dev/null; t21cnone empty-id
printf "S %s %s - - - %s 71 %s\n" "$(sidof sD21c)" $((tn-5000)) "$RT7" $((tn-3000)) >> "$SLC"
touch "$T19LOCK"; run 200 "$(rsjc - - 72 "$RT7" 99000 sD21c)" >/dev/null; t21cnone no-recorded-counter
printf 'keep\n' > "$WORK/t21c.target"; ln -s "$WORK/t21c.target" "$SEEN.$t21cs"
touch "$T19LOCK"; t21cl=$(run 200 "$(rsjc - - 72 "$RT7" 99000 sC21c)" | nocol)     # advanced under contention, but the path is a link
rmdir "$T19LOCK" 2>/dev/null
[ -L "$SEEN.$t21cs" ] && [ "$(cat "$WORK/t21c.target")" = keep ] || { echo "  ★ FAIL T21c a sighting was written through or over a symbolic link"; t21cbad=1; }
case "$t21cl" in *" 28%"*) ;; *) echo "  ★ FAIL T21c the frame facing a linked sighting path did not display normally: [$t21cl]"; t21cbad=1 ;; esac
printf '99000 %s\n' $((tn-2000)) > "$WORK/t21c.target"; t21ct=$(date +%s)
run 200 "$(rsjc - - 73 "$RT7" 99000 sC21c)" >/dev/null             # writable: a linked sighting that would match is not used
srow sC21c | awk -v t="$t21ct" '$9>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T21c a linked sighting was used: [$(srow sC21c)]"; t21cbad=1; }
rm -f "$SEEN.$t21cs"
[ "$t21cbad" -eq 0 ] && echo "  T21c no sighting from uncontended, non-advanced, unusable, refused or empty ids; links are never written or used OK" || fail=1

# T21d the age sweep: a sighting orphaned by a session that ended is removed once it is older than RL_REG_TTL, and only by a frame
# that wrote or removed a sighting; a young sighting of another session survives.
t21dbad=0; tn=$(date +%s); t21ds=$(sidof sA21d); rm -f "$SEEN".* 2>/dev/null
printf "S %s %s - - - %s 71 %s\nW7 %s 72 %s\n" "$t21ds" $((tn-5000)) "$RT7" $((tn-3000)) "$RT7" $((tn-100)) > "$SLC"
run 200 "$(rsjc - - 71 "$RT7" 40000 sA21d)" >/dev/null             # baseline 40000
t21dold="$SEEN.$(sidof sGone21d)"; t21dyoung="$SEEN.$(sidof sYoung21d)"
printf '5000 %s\n' $((tn-8*86400)) > "$t21dold"; touch -t "$(date -r $((tn-8*86400)) +%Y%m%d%H%M.%S)" "$t21dold"
printf '5000 %s\n' $((tn-60)) > "$t21dyoung"
run 200 "$(rsjc - - 71 "$RT7" 40000 sA21d)" >/dev/null             # neither writes nor removes a sighting: no sweep
[ -f "$t21dold" ] || { echo "  ★ FAIL T21d a frame that neither wrote nor removed a sighting ran the sweep"; t21dbad=1; }
printf '41000 %s\n' $((tn-30)) > "$SEEN.$t21ds"
run 200 "$(rsjc - - 72 "$RT7" 41000 sA21d)" >/dev/null             # consumes its own sighting, then sweeps
[ -e "$t21dold" ] && { echo "  ★ FAIL T21d an orphaned sighting older than RL_REG_TTL survived the sweep"; t21dbad=1; }
[ -f "$t21dyoung" ] || { echo "  ★ FAIL T21d the sweep removed a young sighting of another session"; t21dbad=1; }
rm -f "$SEEN".* 2>/dev/null
[ "$t21dbad" -eq 0 ] && echo "  T21d orphaned sightings older than RL_REG_TTL are swept only by a frame that wrote or removed one OK" || fail=1

# T21e a foreign object at this frame's sighting temp path (<cache>.seen.<sid>.<pid>) must not cost the contended frame its display,
# must never be moved into place or written through, and must print nothing. The reconcile core is sourced in a subshell with
# HOME=$FAKE_HOME so the pid in that path is known: $$ is this harness in the subshell as in the core.
t21ebad=0; tn=$(date +%s); t21es=$(sidof sA21e); t21et="$SEEN.$t21es.$$"; rm -f "$SEEN".* 2>/dev/null
printf "S %s %s - - - %s 71 %s\nW7 %s 72 %s\n" "$t21es" $((tn-5000)) "$RT7" $((tn-3000)) "$RT7" $((tn-100)) > "$SLC"
run 200 "$(rsjc - - 71 "$RT7" 40000 sA21e)" >/dev/null             # baseline 40000
t21ecore() {  # the core's five-field output for sA21e reporting 72 with counter 41000 while another writer holds the lock
  ( HOME="$FAKE_HOME"; export HOME; LC_ALL=C; export LC_ALL; RL_REG_TTL=604800
    . "$SL/lib/collect.sh"; RL_LOCK_TRIES=3
    session_id=$t21es now=$(date +%s) api_ms=41000 five_h="" five_reset="" seven_d=72 seven_reset=$RT7
    _reconcile_core ) 2>"$WORK/t21e.err"
}
mkdir "$T19LOCK" 2>/dev/null
for t21ek in dir link none; do
  case "$t21ek" in
    dir)  mkdir "$t21et" ;;
    link) printf 'keep\n' > "$WORK/t21e.target"; ln -s "$WORK/t21e.target" "$t21et" ;;
  esac
  t21eo=$(t21ecore)
  [ "$t21eo" = "||72|$RT7|" ] || { echo "  ★ FAIL T21e [$t21ek] the contended frame lost its display (want [||72|$RT7|]): [$t21eo]"; t21ebad=1; }
  [ -s "$WORK/t21e.err" ] && { echo "  ★ FAIL T21e [$t21ek] printed on stderr: [$(cat "$WORK/t21e.err")]"; t21ebad=1; }
  case "$t21ek" in
    dir)  [ -d "$t21et" ] || { echo "  ★ FAIL T21e [dir] the foreign directory at the temp path was moved or removed"; t21ebad=1; }
          [ -e "$SEEN.$t21es" ] && { echo "  ★ FAIL T21e [dir] a sighting appeared from a foreign temp object"; t21ebad=1; } ;;
    link) [ -L "$t21et" ] && [ "$(cat "$WORK/t21e.target")" = keep ] || { echo "  ★ FAIL T21e [link] the sighting was written through or over a link at the temp path"; t21ebad=1; }
          [ -e "$SEEN.$t21es" ] && { echo "  ★ FAIL T21e [link] a sighting appeared from a foreign temp object"; t21ebad=1; } ;;
    none) t21esc=""; [ -f "$SEEN.$t21es" ] && read -r t21esc t21ess < "$SEEN.$t21es"
          [ "$t21esc" = 41000 ] || { echo "  ★ FAIL T21e positive control: with a free temp path the sighting was not written: [$(cat "$SEEN.$t21es" 2>/dev/null)]"; t21ebad=1; }
          [ -e "$t21et" ] && { echo "  ★ FAIL T21e the sighting temp file was left behind"; t21ebad=1; } ;;
  esac
  rm -rf "$t21et" "$SEEN.$t21es"
done
rmdir "$T19LOCK" 2>/dev/null; rm -f "$SEEN".* 2>/dev/null
[ "$t21ebad" -eq 0 ] && echo "  T21e a foreign object at the sighting temp path costs no display, is never moved or written through OK" || fail=1

# T22 the eleven-field row, its upgrades, and retention measured from the session's last write.
t22bad=0; tn=$(date +%s); rm -f "$SLC"
run 200 "$(rsjc 20 "$RT" - - 5000 sFmt22)" >/dev/null
srow sFmt22 | awk -v r="$RT" -v t="$tn" 'NF==11&&$3>=t&&$4==r&&$5==20&&$10=="5000"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T22 (format) the frame's own row is not eleven fields: [$(srow sFmt22)]"; t22bad=1; }
# upgrade table: row before | frame counter | expected o5 and counter; W5 must stay the newer record in every row
while read -r t22row t22ctr t22o t22f; do
  tn=$(date +%s); t22fs=$((tn-5000)); t22sid=$(sidof "sUp22$t22row")
  case "$t22row" in
    three*) printf "S %s %s\nW5 %s 20 %s\n" "$t22sid" "$t22fs" "$RT" $((tn-100)) > "$SLC" ;;
    nine)   printf "S %s %s %s 14 %s - - -\nW5 %s 20 %s\n" "$t22sid" "$t22fs" "$RT" $((tn-4000)) "$RT" $((tn-100)) > "$SLC" ;;
  esac
  t22w=$(grep '^W5 ' "$SLC")
  run 200 "$(rsjc 14 "$RT" - - "$t22ctr" "sUp22$t22row")" >/dev/null
  [ "$(grep '^W5 ' "$SLC")" = "$t22w" ] || { echo "  ★ FAIL T22 upgrading a $t22row row handed it the authority: [$(grep '^W5 ' "$SLC")]"; t22bad=1; }
  case "$t22o" in fs) t22o=$t22fs ;; o9) t22o=$((tn-4000)) ;; esac
  srow "sUp22$t22row" | awk -v fs="$t22fs" -v r="$RT" -v o="$t22o" -v f="$t22f" -v t="$tn" 'NF==11&&$3==fs&&$4==r&&$5==14&&$6==o&&$7=="-"&&$8=="-"&&$9=="-"&&$10==f&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T22 (format) upgrade of a $t22row row with counter [$t22ctr]: [$(srow "sUp22$t22row")]"; t22bad=1; }
done <<'T22U'
three absent fs -
threec 42000 0 42000
nine 42000 o9 42000
T22U
# other sessions' rows across one rewrite: eleven kept as is, nine and three upgraded, malformed dropped
tn=$(date +%s); t22fs=$((tn-5000)); t22ls=$((tn-50))
{ printf "S eleven22 %s %s 20 %s - - - 42000 %s\n" "$t22fs" "$RT" $((tn-4000)) "$t22ls"
  printf "S nine22 %s %s 20 %s - - -\n" "$t22fs" "$RT" $((tn-4000))
  printf "S three22 %s\n" "$t22fs"
  printf "S broken22 %s %s 20\n" "$t22fs" "$RT"
  printf "S ten22 %s - - - - - - 42000\n" "$t22fs"
  printf "S badctr22 %s - - - - - - x %s\n" "$t22fs" "$t22ls"
  printf "S badls22 %s - - - - - - 42000 y\n" "$t22fs"; } > "$SLC"
run 200 "$(rsjc 20 "$RT" - - 5000 sWriter22)" >/dev/null
grep -qx "S eleven22 $t22fs $RT 20 $((tn-4000)) - - - 42000 $t22ls" "$SLC" || { echo "  ★ FAIL T22 (format) a current eleven-field row did not survive unchanged: [$(grep '^S eleven22 ' "$SLC")]"; t22bad=1; }
grep -qx "S nine22 $t22fs $RT 20 $((tn-4000)) - - - - $t22fs" "$SLC" || { echo "  ★ FAIL T22 (format) a nine-field row was not upgraded with last_seen = first_seen: [$(grep '^S nine22 ' "$SLC")]"; t22bad=1; }
grep -qx "S three22 $t22fs - - - - - - - $t22fs" "$SLC" || { echo "  ★ FAIL T22 (format) a three-field row was not upgraded: [$(grep '^S three22 ' "$SLC")]"; t22bad=1; }
grep -q '^S \(broken22\|ten22\|badctr22\|badls22\) ' "$SLC" && { echo "  ★ FAIL T22 a malformed S row survived: [$(grep '^S \(broken22\|ten22\|badctr22\|badls22\) ' "$SLC")]"; t22bad=1; }
# E3 a terminal left open for eight days: first_seen is old, last_seen is recent, so another session's rewrite keeps its row
tn=$(date +%s); t22lfs=$((tn-8*86400)); t22lo=$((tn-8*86400+50000)); t22lid=$(sidof sLong22)
printf "S %s %s - - - %s 56 %s 880000 %s\nS %s %s %s 20 %s - - - 5000 %s\nW7 %s 73 %s\n" "$t22lid" "$t22lfs" "$RT7" "$t22lo" $((tn-60)) \
  "$(sidof sWriter22)" $((tn-5000)) "$RT" $((tn-4000)) $((tn-60)) "$RT7" $((tn-100)) > "$SLC"
t22w=$(grep '^W7 ' "$SLC")
run 200 "$(rsjc 20 "$RT" - - 5000 sWriter22)" >/dev/null          # another session rewrites the cache
[ -n "$(srow sLong22)" ] || { echo "  ★ FAIL T22 (E3) a session still writing lost its row to another session's rewrite"; t22bad=1; }
t22l=$(run 200 "$(rsjc - - 56 "$RT7" 880000 sLong22)" | nocol)
case "$t22l" in *" 27%"*) ;; *) echo "  ★ FAIL T22 (E3) a session open for eight days re-took the authority with its frozen 56 (expected 27% left): [$t22l]"; t22bad=1 ;; esac
[ "$(grep '^W7 ' "$SLC")" = "$t22w" ] || { echo "  ★ FAIL T22 (E3) W7 changed: [$(grep '^W7 ' "$SLC")]"; t22bad=1; }
srow sLong22 | awk -v fs="$t22lfs" -v o="$t22lo" -v t="$tn" 'NF==11&&$3==fs&&$9==o&&$10=="880000"&&$11>=t{ok=1} END{exit !ok}' || { echo "  ★ FAIL T22 (format) E3 row: [$(srow sLong22)]"; t22bad=1; }
# E3b the same session carried over as a nine-field row (no last_seen yet) is pruned, and its next report cannot take the authority
tn=$(date +%s)
printf "S %s %s - - - %s 56 %s\nW7 %s 73 %s\n" "$(sidof sLong22b)" $((tn-8*86400)) "$RT7" $((tn-8*86400+50000)) "$RT7" $((tn-100)) > "$SLC"
t22w=$(grep '^W7 ' "$SLC")
run 200 "$(rsjc 20 "$RT" - - 5000 sWriter22)" >/dev/null
t22lb=$(run 200 "$(rsjc - - 56 "$RT7" 880000 sLong22b)" | nocol)
case "$t22lb" in *" 27%"*) ;; *) echo "  ★ FAIL T22 (E3b) a re-registered session re-took the authority with its frozen 56 (expected 27% left): [$t22lb]"; t22bad=1 ;; esac
[ "$(grep '^W7 ' "$SLC")" = "$t22w" ] || { echo "  ★ FAIL T22 (E3b) W7 changed: [$(grep '^W7 ' "$SLC")]"; t22bad=1; }
# a row not written within the retention is pruned by another session's rewrite
tn=$(date +%s)
printf "S gone22 %s %s 20 %s - - - 42000 %s\n" $((tn-700000)) "$RT" $((tn-700000)) $((tn-604900)) > "$SLC"
run 200 "$(rsjc 20 "$RT" - - 5000 sWriter22)" >/dev/null
grep -q '^S gone22 ' "$SLC" && { echo "  ★ FAIL T22 a row last written more than RL_REG_TTL ago was not pruned"; t22bad=1; }
[ -n "$(srow sWriter22)" ] || { echo "  ★ FAIL T22 positive control: the writer's own row is missing"; t22bad=1; }
[ "$t22bad" -eq 0 ] && echo "  T22 eleven-field rows, previous-format upgrades, malformed rows dropped, retention from last activity (E3) OK" || fail=1
rm -f "$SLC" "$SEEN".* 2>/dev/null; rm -rf "$T19LOCK" 2>/dev/null

echo "── T2. RATE-SYNC CONCURRENCY: mkdir-lock serialises read+awk+mv (no lost-update), lock-contention safe-skip, empty-sid read-only, torn-cache survives"
LOCK="$SLC.lock"
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
# T2.0 stale carried observation loses to a fresher authority for the same live window.
RTc=$((NOW + 9000)); OLDc=$((NOW - 5000)); NEWc=$((NOW - 100))
printf "S sNew %s %s 47 %s - - -\nS $(sidof sOldLow) %s %s 12 %s - - -\nW5 %s 47 %s\n" \
  "$NEWc" "$RTc" "$NEWc" "$OLDc" "$RTc" "$OLDc" "$RTc" "$NEWc" > "$SLC"
t20=$(run 120 "$(rsj 12 "$RTc" sOldLow)" | nocol)
case "$t20" in *" 53%"*) echo "  T2.0 old frozen-low adopts newer authority 47 → remaining 53% OK" ;;
  *" 88%"*) echo "  ★ FAIL T2.0 old session used its own frozen 12 (showed 88%): [$t20]"; fail=1 ;;
  *) echo "  ★ FAIL T2.0 expected 53% remaining: [$t20]"; fail=1 ;; esac
wline=$(grep "^W5 $RTc " "$SLC")
case "$wline" in "W5 $RTc 47 $NEWc") echo "  T2.0 persisted W5 = freshest value+auth_observed_at (47 $NEWc), stale frame didn't clobber OK" ;;
  *) echo "  ★ FAIL T2.0 W line clobbered by older session: [$wline]"; fail=1 ;; esac

# T2.1 (5.1) Two sessions render CONCURRENTLY on DIFFERENT classes (one 5h, one 7d) → both class authority lines survive
# (no lost-update from racing rewrites; same-class distinct keys converge to the newest by design, so the race is cross-class)
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
rsj7() {  # $1=used% $2=resets_at $3=session_id → seven_day-only json (mirror of rsj for the other class)
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$(sidof "${3:-sl-selftest}")" --argjson u "$1" --argjson r "$2" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{seven_day:{used_percentage:$u, resets_at:$r}}, session_id:$sid, transcript_path:$tp }'; }
WA=$((NOW + 9000)); WB=$((NOW + 300000))                             # a live 5h window and a live 7d window
N=16
for i in $(seq 1 $N); do
  run 120 "$(rsj 30 "$WA" sConcA)" >/dev/null 2>&1 &
  run 120 "$(rsj7 55 "$WB" sConcB)" >/dev/null 2>&1 &
done
wait
ca=$(grep -c "^W5 $WA " "$SLC" 2>/dev/null); ca=${ca:-0}
cb=$(grep -c "^W7 $WB " "$SLC" 2>/dev/null); cb=${cb:-0}
if [ "$ca" -ge 1 ] && [ "$cb" -ge 1 ]; then echo "  T2.1 concurrent cross-class renders: both class authorities survive (no lost-update) OK"
else echo "  ★ FAIL T2.1 lost-update under concurrency: W5-lines=$ca W7-lines=$cb"; fail=1; fi
rm -rf "$LOCK" 2>/dev/null

# T2.2 (5.1) Lock CONTENTION: a held (fresh) lock makes the frame SKIP the write, but it STILL displays the adopted authority value.
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
printf 'S sNew %s %s 47 %s - - -\nW5 %s 47 %s\n' "$NEWc" "$RTc" "$NEWc" "$RTc" "$NEWc" > "$SLC"    # cache holds authority 47
mkdir "$LOCK" 2>/dev/null                                           # another writer "holds" the lock (fresh mtime → not stealable)
szbefore=$(wc -c < "$SLC"); szbefore=${szbefore// /}; mtbefore=$(stat -f '%m' "$SLC")
t22=$(run 120 "$(rsj 12 "$RTc" sContend)" | nocol)                  # this frame can't get the lock → must read-only adopt 47
case "$t22" in *" 53%"*) echo "  T2.2 lock-contention frame still adopts authority 47 -> 53% OK" ;;
  *" 88%"*) echo "  ★ FAIL T2.2 contention frame fell back to its own 12 (showed 88%): [$t22]"; fail=1 ;;
  *) echo "  ★ FAIL T2.2 expected 53%: [$t22]"; fail=1 ;; esac
szafter=$(wc -c < "$SLC"); szafter=${szafter// /}; mtafter=$(stat -f '%m' "$SLC")
if [ "$szbefore" = "$szafter" ] && [ "$mtbefore" = "$mtafter" ]; then echo "  T2.2 contention frame did NOT rewrite the cache (skipped write) OK"
else echo "  ★ FAIL T2.2 contention frame rewrote the cache (size $szbefore-$szafter mtime $mtbefore-$mtafter)"; fail=1; fi
rm -rf "$LOCK" 2>/dev/null

# T2.3 (5.1) STALE lock (older than the steal horizon) is stolen → the frame proceeds with its write
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
printf 'S sNew %s %s 47 %s - - -\nW5 %s 47 %s\n' "$OLDc" "$RTc" "$OLDc" "$RTc" "$OLDc" > "$SLC"   # authority carries an old observation
mkdir "$LOCK" 2>/dev/null
touch -t 200001010000 "$LOCK" 2>/dev/null                          # make the lock ancient → stealable
t23=$(run 120 "$(rsj 60 "$RTc" sFresh)" | nocol)                   # a fresh session reports 60 → after stealing the lock it becomes authority
case "$t23" in *" 40%"*) echo "  T2.3 stale lock stolen → fresh session writes authority 60 → 40% OK" ;;
  *) echo "  ★ FAIL T2.3 stale lock not stolen / wrong value: [$t23]"; fail=1 ;; esac
[ -d "$LOCK" ] && { echo "  ★ FAIL T2.3 lock dir leaked after a successful write"; fail=1; } || echo "  T2.3 lock released after the serialized write OK"

# T2.4 (5.2) EMPTY session_id: read-only adopt — must display the authority but NOT rewrite the cache (inode/size/mtime unchanged)
# Built inline (NOT via rsj, whose ${3:-default} would turn an empty sid into a real one) so session_id is genuinely "".
rsjempty() {  # $1=used% $2=resets_at → five_hour-only json with an EMPTY session_id
  jq -cn --arg cwd "$SL" --arg tp "$TP" --argjson u "$1" --argjson r "$2" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{five_hour:{used_percentage:$u, resets_at:$r}}, session_id:"", transcript_path:$tp }'; }
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
printf 'S sessA %s %s 47 %s - - -\nW5 %s 47 %s\n' "$NEWc" "$RTc" "$NEWc" "$RTc" "$NEWc" > "$SLC"
inob=$(stat -f '%i' "$SLC"); szb=$(wc -c < "$SLC"); szb=${szb// /}; mtb=$(stat -f '%m' "$SLC")
t24=$(run 120 "$(rsjempty 80 "$RTc")" | nocol)                     # empty sid reporting a HIGHER 80 — must be ignored, 47 adopted
case "$t24" in *" 53%"*) echo "  T2.4 empty-sid frame adopts authority 47 (ignores its own 80) -> 53% OK" ;;
  *" 20%"*) echo "  ★ FAIL T2.4 empty-sid overrode authority with its own 80 (showed 20%): [$t24]"; fail=1 ;;
  *) echo "  ★ FAIL T2.4 expected 53%: [$t24]"; fail=1 ;; esac
inoa=$(stat -f '%i' "$SLC"); sza=$(wc -c < "$SLC"); sza=${sza// /}; mta=$(stat -f '%m' "$SLC")
cafter=$(cat "$SLC")
if [ "$inob" = "$inoa" ] && [ "$szb" = "$sza" ] && [ "$mtb" = "$mta" ]; then echo "  T2.4 empty-sid did NOT rewrite the cache (inode/size/mtime unchanged) OK"
else echo "  ★ FAIL T2.4 empty-sid rewrote the cache (inode $inob-$inoa size $szb-$sza mtime $mtb-$mta)"; fail=1; fi
case "$cafter" in "S sessA $NEWc $RTc 47 $NEWc - - -"*"W5 $RTc 47 $NEWc"*) echo "  T2.4 empty-sid left S and W lines intact OK" ;;
  *) echo "  ★ FAIL T2.4 empty-sid mutated cache contents: [$cafter]"; fail=1 ;; esac

# T2.5 (5.3) TORN / BINARY cache fixture: reconcile must not crash, frame stays single-line with a valid %, stderr clean
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
{ printf 'S sNew %s %s 47 %s - - -\nW5 %s 47 %s\n' "$NEWc" "$RTc" "$NEWc" "$RTc" "$NEWc"; printf 'W5 garbage notnum xx\nW garbage notnum xx\n'; head -c 64 /dev/urandom; printf '\nP %s notime nope\n' "$RTc"; } > "$SLC"
t25o=$(run 120 "$(rsj 33 "$RTc" sTorn)" 2>/dev/null)
t25e=$(run 120 "$(rsj 33 "$RTc" sTorn)" 2>&1 >/dev/null)
t25nl=$(printf '%s' "$t25o" | grep -c ''); t25p=$(printf '%s' "$t25o" | nocol)
t25bad=0
[ "$t25nl" -eq 1 ] || { echo "  ★ FAIL T2.5 torn cache → not single line ($t25nl)"; t25bad=1; }
[ -z "$t25e" ]     || { echo "  ★ FAIL T2.5 torn cache → stderr noise: [$t25e]"; t25bad=1; }
case "$t25p" in *%*) ;; *) echo "  ★ FAIL T2.5 torn cache → no valid % rendered: [$t25p]"; t25bad=1 ;; esac
[ "$t25bad" -eq 0 ] && echo "  T2.5 torn/binary cache survives: single line, valid %, clean stderr OK" || fail=1

# T2.6 (5.4) reconcile is BACKGROUNDED (overlapped with git): a function named reconcile_start must open an FD job and reconcile_read must reap it,
# both honouring the </dev/null hard rule (the bg job must NOT read the stdin JSON pipe). Behaviour-equivalent to the old sync path (T section above stays green).
T2C=$(grep -c 'reconcile_start\|reconcile_read' "$SL/lib/collect.sh")
[ "$T2C" -ge 2 ] && echo "  T2.6 reconcile split into start/read FD-job pair OK" || { echo "  ★ FAIL T2.6 reconcile not backgrounded (reconcile_start/reconcile_read absent)"; fail=1; }
# the bg reconcile job must redirect stdin from /dev/null (hard rule) — assert a reconcile procsub job carries </dev/null
grep -q 'exec [0-9]*< <(_reconcile.*</dev/null)' "$SL/lib/collect.sh" && echo "  T2.6 reconcile bg job has </dev/null (stdin hard rule) OK" || { echo "  ★ FAIL T2.6 reconcile bg job missing </dev/null"; fail=1; }
# T2.7 (1.1) mv guard: an awk-FAILURE frame (empty tmpfile) must NOT clobber the shared authority cache — a failing awk (here a PATH-shim
# awk that exits 0 producing nothing) leaves an empty per-pid temp; the unconditional mv would wipe what prior sessions persisted.
mkdir -p "$WORK/awkfail"; printf '#!/bin/sh\nexit 0\n' > "$WORK/awkfail/awk"; chmod +x "$WORK/awkfail/awk"
printf "S $(sidof sKeep) %s %s 47 %s - - -\nW5 %s 47 %s\n" "$RECENT" "$RT" "$RECENT" "$RT" "$RECENT" > "$SLC"; t27seed=$(cat "$SLC")
printf '%s' "$(rsj 80 "$RT" sKeep)" | env PATH="$WORK/awkfail:$PATH" COLUMNS=120 HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" >/dev/null 2>&1
t27after=$(cat "$SLC" 2>/dev/null)
[ "$t27seed" = "$t27after" ] && echo "  T2.7 awk-failure frame preserved the authority cache (mv guarded on empty tmpfile) OK" || { echo "  ★ FAIL T2.7 empty tmpfile clobbered the cache: before=[$t27seed] after=[$t27after]"; fail=1; }
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null

echo "── T3. SYNTHETIC-SID GATE (2026-08-31 incident): only a real UUID session id may persist into the shared cache"
# The incident: a demo frame rendered against the real $HOME with the made-up id `sl-sepdemo` became the freshest observation
# and won the W7 authority election, flipping every live session's 7d segment from "84% left / 6D15H" to a red "16% left / 1D7H".
# lib/collect.sh's sid_persistable now refuses to persist any session id that is not UUID-shaped (8-4-4-4-12 lowercase hex);
# such a frame takes the same read-only path as an empty sid — it adopts what it reads and writes nothing at all.
rsjraw() {  # $1=used7% $2=resets_at $3=RAW session_id (deliberately NOT run through sidof) → seven_day-only json
  jq -cn --arg cwd "$SL" --arg tp "$TP" --arg sid "$3" --argjson u "$1" --argjson r "$2" '
  { workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5},
    rate_limits:{seven_day:{used_percentage:$u, resets_at:$r}}, session_id:$sid, transcript_path:$tp }'; }
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null
RT7g=$((NOW + 500000)); AUTHOBS=$((NOW - 200))
# What a real session established: 7d used 16% → the line shows 84% remaining. A synthetic frame reporting 84% used (16% remaining,
# the incident's red number) is NEWER, so without the gate it would take authority and every session would show 16%.
printf "S %s %s - - - %s 16 %s\nW7 %s 16 %s\n" "$(sidof sReal7)" "$AUTHOBS" "$RT7g" "$AUTHOBS" "$RT7g" "$AUTHOBS" > "$SLC"
t3seed=$(cat "$SLC"); t3bad=0
for badsid in sl-sepdemo sl-live-check sl-probe sl sl-selftest E3C7E9B8-EE85-4237-B9EF-F42F666D8C91; do
  t3out=$(printf '%s' "$(rsjraw 84 "$RT7g" "$badsid")" | env COLUMNS=120 HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" | nocol)
  grep -q "^S $badsid " "$SLC" 2>/dev/null && { echo "  ★ FAIL T3 synthetic sid [$badsid] wrote its own S row into the shared cache"; t3bad=1; }
  [ "$t3seed" = "$(cat "$SLC")" ] || { echo "  ★ FAIL T3 synthetic sid [$badsid] rewrote the shared cache: [$(cat "$SLC")]"; t3bad=1; }
  case "$t3out" in *" 84%"*) ;;
    *" 16%"*) echo "  ★ FAIL T3 synthetic sid [$badsid] seized the authority — the 2026-08-31 incident reproduced (showed 16%): [$t3out]"; t3bad=1 ;;
    *) echo "  ★ FAIL T3 synthetic sid [$badsid] did not read-only-adopt the authority (expected 84% remaining): [$t3out]"; t3bad=1 ;; esac
done
# Positive control: the gate rejects by SHAPE, it does not switch syncing off — a real UUID session id must still take authority.
t3real=$(sidof sRealWriter)
t3rout=$(printf '%s' "$(rsjraw 90 "$RT7g" "$t3real")" | env COLUMNS=120 HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" | nocol)
grep -q "^S $t3real " "$SLC" 2>/dev/null || { echo "  ★ FAIL T3 a real UUID session id failed to persist (gate rejects too much)"; t3bad=1; }
case "$t3rout" in *" 10%"*) ;; *) echo "  ★ FAIL T3 real UUID session id did not take authority (expected 10% remaining): [$t3rout]"; t3bad=1 ;; esac
[ "$t3bad" -eq 0 ] && echo "  T3 synthetic session ids cannot touch the shared authority; real UUIDs still sync OK" || fail=1
rm -f "$SLC"; rm -rf "$LOCK" 2>/dev/null

echo "── T4. SANDBOX DISCIPLINE: nothing here may render the statusline against the real \$HOME"
t4bad=0
# (a) Self-audit: every invocation of either real command (statusline-command.sh, and subagent-status-line.sh by path or through
#     $SASCRIPT) in THIS harness must carry a HOME override (or go through sandbox-run.sh).
#     Backslash-continued lines are joined first, so an `env … HOME=… \` + `bash …statusline-command.sh` pair reads as one command.
t4audit() {  # $1=harness file → its un-isolated command invocations, one per line (empty = clean)
  python3 - "$1" <<'PYAUDIT'
import sys, re
joined = re.sub(r'\\\n\s*', ' ', open(sys.argv[1]).read())
bad = [l.strip() for l in joined.split('\n')
       if re.search(r'bash\s+"(\$(SL|WORK)[^"]*/(statusline-command|subagent-status-line)\.sh|\$SASCRIPT)"', l)
       and 'HOME=' not in l and 'sandbox-run.sh' not in l]
print('\n'.join(bad))
PYAUDIT
}
t4esc=$(t4audit "$SL/tests/run-tests.sh")
[ -z "$t4esc" ] || { printf '  ★ FAIL T4 harness runs the statusline or the subagent command with no HOME override:\n%s\n' "$t4esc"; t4bad=1; }
# (d) The subagent command writes under $HOME too (~/.claude/sl-subagents), so the audit must flag an un-isolated run of it,
#     by path and through $SASCRIPT. The synthetic lines are assembled with %s so this source line itself never matches.
printf 'o=$(printf x | bash "$SL/subagent-status-%s.sh")\nprintf x | bash "$%s" >/dev/null\nprintf x | env HOME="$FAKE_HOME" bash "$%s"\n' \
  line SASCRIPT SASCRIPT > "$WORK/t4d.sh"
t4d=$(t4audit "$WORK/t4d.sh")
[ "$(printf '%s' "$t4d" | grep -c 'subagent-status-line\.sh\|SASCRIPT" >')" = 2 ] && [ "$(printf '%s\n' "$t4d" | grep -c .)" = 2 ] \
  || { printf '  ★ FAIL T4(d) the audit missed an un-isolated subagent command run (or flagged an isolated one):\n%s\n' "$t4d"; t4bad=1; }
# (b) MACHINE-STATE AUDIT — the ONE check in this file that is not a hermetic code test. Everything else here renders against
#     $FAKE_HOME and asserts a property of the CODE; this block opens the user's REAL shared cache and asserts a property of the
#     MACHINE, so its verdict depends on state no test fixture controls. It is kept deliberately: it is the standing detector for
#     the 2026-08-31 incident, the only place that would notice if a frame ever again stamped a synthetic session row into the
#     file every live session reads. The judge is the production gate itself (sid_persistable, sourced in a subshell) so the
#     audit can never drift from the shipped rule. It is read-only — it never writes the real cache.
#     Being machine-state, it has two failure modes an ordinary assert does not, and both are handled explicitly:
#       * FALSE GREEN — no cache file (a fresh machine, a CI box, a different user) used to fall through this whole branch in
#         silence while the section still printed its OK line. It now prints a SKIP and the section summary says, in words, that
#         the audit did not run. A skip is never reported as a pass.
#       * FALSE RED — the delta spec is explicit that a refused id's row is never deleted or rewritten, so a LEGAL leftover row
#         written before the gate shipped may sit in this file forever. Failing on it would keep the suite red for a machine
#         state this change never claimed to repair. Attribution is therefore BY TIME: a synthetic row fails only when the newest
#         numeric stamp on it (first_seen / o5 / o7 / last_seen, i.e. fields 3, 6, 9 and 11 of "S <sid> <first_seen> <r5> <u5> <o5>
#         <r7> <u7> <o7> <api_ms> <last_seen>") is at or after HARNESS_T0, the second this run started — only then could this run have written it. Anything
#         older is reported as pre-existing residue and does not fail. Conservative edge: a synthetic row written by a CONCURRENT
#         third party mid-run is indistinguishable from one of ours and does fail — that is still a true pollution report.
#     SL_AUDIT_CACHE overrides the file inspected, so this audit is itself auditable: point it at a fixture to exercise the
#     absent-file and the old-residue branches without ever touching the real cache. Read-only; defaults to the real path.
echo "  ── T4(b) MACHINE-STATE AUDIT (not a hermetic test: reads the real shared cache, judges this machine)"
t4cache=${SL_AUDIT_CACHE:-$HOME/.claude/sl-ratelimit-cache}
t4audited=no
if ! ( . "$SL/lib/collect.sh" 2>/dev/null; type sid_persistable >/dev/null 2>&1 ); then
  echo "  ★ FAIL T4 lib/collect.sh defines no sid_persistable — the synthetic-sid write gate is gone"; t4bad=1
elif [ ! -f "$t4cache" ]; then
  echo "  SKIP T4(b) no shared cache at [$t4cache] — there is no machine state to audit here; this check did NOT run and is NOT a pass"
else
  t4audited=yes
  # Emits one "NEW:<sid>" or "OLD:<sid>" token per synthetic row: NEW = stampable by this run (fails), OLD = pre-existing (reported only).
  t4synth=$( . "$SL/lib/collect.sh" 2>/dev/null
             while read -r t4tag t4sid t4fs t4r5 t4u5 t4o5 t4r7 t4u7 t4o7 t4api t4ls; do
               [ "$t4tag" = "S" ] || continue
               sid_persistable "$t4sid" && continue
               t4newest=0
               for t4ts in "$t4fs" "$t4o5" "$t4o7" "$t4ls"; do
                 case "$t4ts" in (''|*[!0-9]*) continue ;; esac      # "-" placeholders and junk carry no attribution. The
                 # leading "(" is load-bearing: bash 3.2 (macOS /bin/bash) cannot parse a bare case pattern inside $( ).
                 [ "$t4ts" -gt "$t4newest" ] && t4newest=$t4ts
               done
               if [ "$t4newest" -ge "$HARNESS_T0" ]; then printf 'NEW:%s ' "$t4sid"; else printf 'OLD:%s ' "$t4sid"; fi
             done < "$t4cache" )
  t4new=""; t4old=""
  for t4tok in $t4synth; do
    case "$t4tok" in NEW:*) t4new="$t4new ${t4tok#NEW:}" ;; OLD:*) t4old="$t4old ${t4tok#OLD:}" ;; esac
  done
  [ -z "$t4new" ] || { echo "  ★ FAIL T4(b) a synthetic session row was stamped into the REAL shared cache DURING this run — the 2026-08-31 incident is live again:$t4new"; t4bad=1; }
  [ -z "$t4old" ] || echo "  NOTE T4(b) pre-existing synthetic rows predate this run; the gate leaves them alone by design (spec: refused ids are never deleted or rewritten), so this is not a failure:$t4old"
  [ -n "$t4new$t4old" ] || echo "  T4(b) real shared cache [$t4cache]: every S row is a real session id"
fi
# (c) scripts/sandbox-run.sh must FAIL CLOSED when the sandbox HOME would land under /Users. The probe TMPDIR is a fresh
#     directory under /Users/Shared (the world-writable sticky directory every macOS install ships), not "$SL/tests": that
#     only reached the guard while the checkout itself sat under /Users, so a verifier's worktree under /private/tmp handed
#     sandbox-run.sh a harmless TMPDIR, it rendered normally, and this case read red. /Users/Shared is also outside any real
#     $HOME, so only the /Users/* branch of the guard can refuse it; under "$SL/tests" the $REAL_HOME branch refused as well
#     and would have hidden a guard that lost its /Users/* branch. No probe directory means FAIL, never a skip.
T4UDIR=$(mktemp -d /Users/Shared/sl-t4probe.XXXXXX 2>/dev/null) || T4UDIR=""
if [ -z "$T4UDIR" ]; then
  echo "  ★ FAIL T4 could not create a probe directory under /Users/Shared, so the /Users guard of sandbox-run.sh went untested"; t4bad=1
else
  t4sb=$(printf '{}' | env TMPDIR="$T4UDIR" bash "$SL/scripts/sandbox-run.sh" --columns 80 2>&1); t4sbrc=$?
  rm -rf "$T4UDIR"; T4UDIR=""
  [ "$t4sbrc" = 2 ] || { echo "  ★ FAIL T4 sandbox-run.sh did not refuse a /Users sandbox HOME (rc=$t4sbrc): [$t4sb]"; t4bad=1; }
  case "$t4sb" in *"refusing to run"*) ;; *) echo "  ★ FAIL T4 sandbox-run.sh guard message missing: [$t4sb]"; t4bad=1 ;; esac
fi
# (c, continued) …and must still render a normal frame from its own throwaway HOME.
t4line=$(printf '%s' "$(rsj 20 "$RT" sSandbox)" | bash "$SL/scripts/sandbox-run.sh" --columns 120); t4nl=$(printf '%s' "$t4line" | grep -c '')
[ "$t4nl" -eq 1 ] || { echo "  ★ FAIL T4 sandbox-run.sh did not emit a single line ($t4nl): [$t4line]"; t4bad=1; }
case "$(printf '%s' "$t4line" | nocol)" in *%*) ;; *) echo "  ★ FAIL T4 sandbox-run.sh rendered no percentage: [$t4line]"; t4bad=1 ;; esac
# (e) --subagents SID=FILE seeds this session's subagent state in the throwaway HOME (fresh epoch when FILE holds only the
#     seven counts), so a hand-rendered frame shows the session line and below it the summary line; the same frame without
#     the option shows one line.
printf '0 0 0 2 0 0 0\n' > "$WORK/t4e.sub"
t4e=$(printf '%s' "$(rsj 20 "$RT" sSandbox)" | bash "$SL/scripts/sandbox-run.sh" --subagents "$(sidof sSandbox)=$WORK/t4e.sub" --columns 140 2>&1)
t4e1=$(printf '%s\n' "$t4e" | sed -n 1p | nocol); t4e2=$(printf '%s\n' "$t4e" | sed -n 2p | nocol)
[ "$(printf '%s\n' "$t4e" | grep -c '')" = 2 ] && [ "$t4e2" = "2 agents = 2 running" ] && case "$t4e1" in *%*) true ;; *) false ;; esac \
  || { echo "  ★ FAIL T4(e) sandbox-run.sh --subagents did not render the session line and below it the summary line: [$(printf '%s' "$t4e" | nocol)]"; t4bad=1; }
t4e0=$(printf '%s' "$(rsj 20 "$RT" sSandbox)" | bash "$SL/scripts/sandbox-run.sh" --columns 140 2>&1)
[ "$(printf '%s\n' "$t4e0" | grep -c '')" = 1 ] || { echo "  ★ FAIL T4(e) without --subagents the frame is not one line: [$(printf '%s' "$t4e0" | nocol)]"; t4bad=1; }
# The summary must state whether (b) actually ran: "OK" with the machine-state audit skipped would be the very false green above.
if [ "$t4bad" -ne 0 ]; then fail=1
elif [ "$t4audited" = yes ]; then echo "  T4 harness is HOME-isolated, real-cache audit ran and found no row this run could have written, sandbox-run.sh fails closed and renders OK"
else echo "  T4 harness is HOME-isolated, sandbox-run.sh fails closed and renders OK — machine-state audit (b) SKIPPED, not passed"; fi

echo "── U. LAST-MSG: 'HH:MM (Δ)' cache-age delta — <1m hides Δ, 5m/1h colour tiers, old format verbatim, cross-day date prefix"
NOWS=$(jq -n 'now|floor')
LMF="$FAKE_HOME/.claude/last-msg/sl-selftest"
# lmset <clock> <epoch>: write the per-session last-msg file AND set the transcript mtime to the same epoch.
# The (Δ) idle delta anchors on the transcript mtime (last activity ≈ turn end); lm_epoch still drives the clock
# label + cross-day prefix. Setting both to <epoch> keeps the delta reading as (now-epoch), so these fixtures
# assert the same outputs after the anchor moved from prompt time to last activity.
lmset() { printf '%s %s\n' "$1" "$2" > "$LMF"; touch -t "$(date -r "$2" '+%Y%m%d%H%M.%S')" "$TP" 2>/dev/null; }
lmrun() { lmset 09:30 "$(( NOWS - $1 ))"; run 200 "$J"; }                        # $1=idle sec → render with that last-activity age
pcode() { sed -E 's/.*\x1b\[([0-9;]*)m\(.*/\1/'; }    # SGR code right before the LAST "(" (the Δ segment)
strip()  { sed 's/\x1b\[[0-9;]*m//g'; }
# U1 Δ<1min suppressed → clock time only (no "(" after the time)
u1=$(lmrun 30 | strip)
case "$u1" in *"09:30 ("*) echo "  ★ FAIL U1 <1min should hide Δ: [$u1]"; fail=1 ;; *"09:30"*) echo "  U1 <1min: time only OK" ;; *) echo "  ★ FAIL U1 time missing"; fail=1 ;; esac
# U2 ~10min → minutes Δ (5m–1h yellow tier)
u2raw=$(lmrun 600); u2=$(printf '%s' "$u2raw" | strip)
case "$u2" in *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  U2 10min: (10m) Δ OK" ;; *) echo "  ★ FAIL U2 expected (10m): [$u2]"; fail=1 ;; esac
# U3 ~2h → H/m Δ (≥1h red tier)
u3raw=$(lmrun 7200); u3=$(printf '%s' "$u3raw" | strip)
case "$u3" in *"09:30 (2H0m)"*|*"09:30 (1H59m)"*) echo "  U3 2h: (2H0m) Δ OK" ;; *) echo "  ★ FAIL U3 expected (2H0m): [$u3]"; fail=1 ;; esac
# U4 the three TTL tiers (warm <5m / 5m–1h / ≥1h) must be coloured differently
cw=$(lmrun 120 | pcode); cm=$(printf '%s' "$u2raw" | pcode); cc=$(printf '%s' "$u3raw" | pcode)
if [ -n "$cw" ] && [ -n "$cm" ] && [ -n "$cc" ] && [ "$cw" != "$cm" ] && [ "$cm" != "$cc" ] && [ "$cw" != "$cc" ]; then
  echo "  U4 three cache-TTL colour tiers distinct OK"
else echo "  ★ FAIL U4 tiers not distinct: warm=[$cw] mid=[$cm] cold=[$cc]"; fail=1; fi
# U5 backward compat — old "MM-DD HH:MM" (no epoch tail) shown verbatim
printf '06-07 19:38\n' > "$LMF"
u5=$(run 200 "$J" | strip)
case "$u5" in *"06-07 19:38"*) echo "  U5 old format verbatim OK" ;; *) echo "  ★ FAIL U5 old format dropped: [$u5]"; fail=1 ;; esac
# U6 cross-day (26h ago): different local calendar day → the timestamp gains a "MM-DD" date prefix (not a bare HH:MM)
U6AGE=$(( 26*3600 )); U6EP=$(( NOWS - U6AGE )); U6MD=$(date -r "$U6EP" '+%m-%d' 2>/dev/null)
u6=$(lmrun "$U6AGE" | strip)
case "$u6" in *"$U6MD 09:30 ("*) echo "  U6 cross-day (26h) date-prefixed $U6MD 09:30 OK" ;;
  *"09:30 ("*) echo "  ★ FAIL U6 cross-day NOT date-prefixed (expected $U6MD): [$u6]"; fail=1 ;;
  *) echo "  ★ FAIL U6 time segment missing: [$u6]"; fail=1 ;; esac
# U7 10 min ago (already U2): normally same LOCAL day → BARE HH:MM, no date prefix. But within
# 10 min after local midnight, now-600 lands on YESTERDAY — the spec's normative cross-midnight-
# under-one-hour case — so the prefix is then REQUIRED. Derive the expectation from the fixture
# epoch's own calendar day instead of assuming wall-clock (the suite was flaky 00:00–00:10).
U7EP=$(( NOWS - 600 )); U7MD=$(date -r "$U7EP" '+%m-%d' 2>/dev/null)
u7=$(lmrun 600 | strip)
if [ "$U7MD" = "$(date -r "$NOWS" '+%m-%d' 2>/dev/null)" ]; then
  case "$u7" in *[0-9][0-9]-[0-9][0-9]" 09:30 ("*) echo "  ★ FAIL U7 same-day wrongly date-prefixed: [$u7]"; fail=1 ;;
    *"09:30 ("*) echo "  U7 same-day bare HH:MM (no date prefix) OK" ;;
    *) echo "  ★ FAIL U7 time segment missing: [$u7]"; fail=1 ;; esac
else
  case "$u7" in *"$U7MD 09:30 ("*) echo "  U7 cross-midnight (<1h) date-prefixed $U7MD OK" ;;
    *"09:30 ("*) echo "  ★ FAIL U7 cross-midnight NOT date-prefixed (expected $U7MD): [$u7]"; fail=1 ;;
    *) echo "  ★ FAIL U7 time segment missing: [$u7]"; fail=1 ;; esac
fi
# U8 cross-day prefix does NOT alter the delta colour tier: 26h ≥ LASTMSG_STALE → still the red (≥1h) tier, same as a bare-time ≥1h delta
u8cross=$(lmrun "$U6AGE" | pcode); u8bare=$(printf '%s' "$u3raw" | pcode)
if [ -n "$u8cross" ] && [ "$u8cross" = "$u8bare" ]; then echo "  U8 date prefix keeps the same Δ colour tier (red) OK";
else echo "  ★ FAIL U8 date prefix changed the Δ colour tier (cross=[$u8cross] bare=[$u8bare])"; fail=1; fi
# U9 REGRESSION: (Δ) anchors on the turn's last activity (transcript mtime), NOT the prompt time (lm_epoch).
# A prompt submitted 2h10m ago whose turn last wrote 90s ago must read as a warm ~(1m) idle, never a red (2H10m).
# Falsifiable: revert the render change (delta back on lm_epoch) and this asserts (2H10m) → FAIL.
printf '09:30 %s\n' "$(( NOWS - 7800 ))" > "$LMF"                 # prompt 2h10m ago (drives the clock label only)
touch -t "$(date -r "$(( NOWS - 90 ))" '+%Y%m%d%H%M.%S')" "$TP"  # last activity 90s ago (drives the idle delta)
u9=$(run 200 "$J" | strip)
case "$u9" in
  *"09:30 (1m)"*|*"09:30 (2m)"*) echo "  U9 idle anchored on transcript mtime (warm ~1m, not 2H10m) OK" ;;
  *"(1H"*|*"(2H"*) echo "  ★ FAIL U9 delta anchored on prompt time, not last activity: [$u9]"; fail=1 ;;
  *) echo "  ★ FAIL U9 expected 09:30 (1m): [$u9]"; fail=1 ;;
esac
# U10 FALLBACK: transcript_path points at a missing file → act_epoch empty → (Δ) falls back to lm_epoch (prompt
# time), reproducing pre-change behavior for hosts/renders without a usable transcript.
printf '09:30 %s\n' "$(( NOWS - 600 ))" > "$LMF"
JNOTP=$(jq -cn --arg cwd "$SL" '
  { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:6.2},
    rate_limits:{ five_hour:{used_percentage:23, resets_at:(now+3960|floor)},
                  seven_day:{used_percentage:84, resets_at:(now+112000|floor)} },
    session_id:"sl-selftest", transcript_path:"/nonexistent/sl-missing.jsonl" }')
u10=$(run 200 "$JNOTP" | strip)
case "$u10" in *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  U10 transcript-missing falls back to lm_epoch (10m) OK" ;; *) echo "  ★ FAIL U10 fallback expected 09:30 (10m): [$u10]"; fail=1 ;; esac
# U11-U14 MAIN-TRANSCRIPT-ONLY IDLE: act_epoch = the main transcript's mtime alone. Files under
# <session dir>/subagents/*.jsonl and <session dir>/subagents/workflows/*/agent-*.jsonl must NOT move (Δ): a subagent's
# requests do not refresh the main conversation's prompt cache, so anchoring on them made the colour falsely read warm.
# Own session directory under $WORK, removed afterwards.
USD="$WORK/u-sub"; UTP="$USD/sess.jsonl"; USUB="$USD/sess/subagents"
mkdir -p "$USUB/workflows/wf_1"; : > "$UTP"; : > "$USUB/agent-a1.jsonl"; : > "$USUB/workflows/wf_1/agent-w1.jsonl"
JU=$(printf '%s' "$J" | jq -c --arg tp "$UTP" '.transcript_path = $tp')
uage() { touch -t "$(date -r "$(( NOWS - $2 ))" '+%Y%m%d%H%M.%S')" "$1"; }   # $1=file $2=age in seconds
printf '09:30 %s\n' "$(( NOWS - 7200 ))" > "$LMF"
# U11 main transcript 2h old, a subagent wrote 90s ago → still the main transcript's red (2H0m), not a warm (1m)
uage "$UTP" 7200; uage "$USUB/agent-a1.jsonl" 90; uage "$USUB/workflows/wf_1/agent-w1.jsonl" 7200
u11=$(run 200 "$JU" | strip)
case "$u11" in *"09:30 (2H0m)"*) echo "  U11 newer subagent transcript does not move the idle (2H0m) OK" ;; *) echo "  ★ FAIL U11 expected 09:30 (2H0m): [$u11]"; fail=1 ;; esac
# U12 only a Workflow worker wrote recently → still (2H0m)
uage "$USUB/agent-a1.jsonl" 7200; uage "$USUB/workflows/wf_1/agent-w1.jsonl" 90
u12=$(run 200 "$JU" | strip)
case "$u12" in *"09:30 (2H0m)"*) echo "  U12 newer Workflow worker transcript does not move the idle (2H0m) OK" ;; *) echo "  ★ FAIL U12 expected 09:30 (2H0m): [$u12]"; fail=1 ;; esac
# U13 older agent files never change a fresh main transcript's anchor → (1m)
uage "$UTP" 90; uage "$USUB/workflows/wf_1/agent-w1.jsonl" 7200
u13=$(run 200 "$JU" | strip)
case "$u13" in *"09:30 (1m)"*|*"09:30 (2m)"*) echo "  U13 older agent files keep the main-transcript anchor (1m) OK" ;; *) echo "  ★ FAIL U13 expected 09:30 (1m): [$u13]"; fail=1 ;; esac
# U14 no agent transcript, only a fresh .meta.json → main transcript's (10m)
rm -f "$USUB/agent-a1.jsonl" "$USUB/workflows/wf_1/agent-w1.jsonl"; : > "$USUB/agent-a1.meta.json"
uage "$UTP" 600; uage "$USUB/agent-a1.meta.json" 30
u14=$(run 200 "$JU" | strip)
case "$u14" in *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  U14 no agent transcript → main-transcript anchor (10m) OK" ;; *) echo "  ★ FAIL U14 expected 09:30 (10m): [$u14]"; fail=1 ;; esac
rm -rf "$USD"
# U15 a numeric tail that is not a canonical epoch (a leading zero, which shell arithmetic reads as octal, or more digits
# than an epoch, which overflows) is no epoch: no arithmetic error on stderr, no bogus (Δ), the file shown verbatim like U5.
for u15t in 0899 18446744073709551000; do
  printf '09:30 %s\n' "$u15t" > "$LMF"
  u15=$(run 200 "$JNOTP" 2>"$WORK/u15.err" | strip)
  if [ -s "$WORK/u15.err" ]; then echo "  ★ FAIL U15 tail $u15t wrote stderr: [$(head -1 "$WORK/u15.err")]"; fail=1
  else case "$u15" in *"09:30 $u15t"*) echo "  U15 non-canonical tail $u15t shown verbatim, stderr empty OK" ;;
         *) echo "  ★ FAIL U15 tail $u15t expected verbatim 09:30 $u15t: [$u15]"; fail=1 ;; esac; fi
done
printf '06-07 19:38\n' > "$LMF"   # restore baseline

echo "── DUR. SESSION DURATION drives the time segment: cost.total_duration_ms → '<dur> (Δ)', replaces clock, keeps Δ, format boundaries"
# mkdur: a standard roomy frame WITH cost.total_duration_ms ($1 = ms). Same session_id so the U-section last-msg file applies.
mkdur() { jq -cn --arg cwd "$SL" --arg tp "$TP" --argjson d "$1" '
  { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:6.2},
    rate_limits:{ five_hour:{used_percentage:23, resets_at:(now+3960|floor)},
                  seven_day:{used_percentage:84, resets_at:(now+112000|floor)} },
    session_id:"sl-selftest", transcript_path:$tp, cost:{total_duration_ms:$d} }'; }
# DUR1: duration is the PRIMARY text, the absolute clock 09:30 is REPLACED, the Δ-since-last-prompt is kept → "1H15m (10m)"
lmset 09:30 "$(( NOWS - 600 ))"
d1=$(run 200 "$(mkdur 4521000)" | strip)
case "$d1" in *"1H15m (10m)"*|*"1H15m (11m)"*) echo "  DUR1 duration primary + Δ kept (1H15m (10m)) OK" ;; *) echo "  ★ FAIL DUR1 expected 1H15m (10m): [$d1]"; fail=1 ;; esac
case "$d1" in *"09:30"*) echo "  ★ FAIL DUR1 absolute clock 09:30 not replaced by duration: [$d1]"; fail=1 ;; esac
# DUR2: last prompt <1min → Δ hidden, duration alone (clock still replaced)
lmset 09:30 "$(( NOWS - 30 ))"
d2=$(run 200 "$(mkdur 4521000)" | strip)
case "$d2" in *"1H15m ("*) echo "  ★ FAIL DUR2 <1min should hide Δ: [$d2]"; fail=1 ;; *"1H15m"*) echo "  DUR2 <1min: duration only, no Δ OK" ;; *) echo "  ★ FAIL DUR2 duration missing: [$d2]"; fail=1 ;; esac
# DUR3: no last-msg file at all → duration still shows (the segment is duration-driven, not last-msg-driven)
rm -f "$LMF"
d3=$(run 200 "$(mkdur 4521000)" | strip)
case "$d3" in *"1H15m"*) echo "  DUR3 duration shows with no last-msg file OK" ;; *) echo "  ★ FAIL DUR3 duration missing with no last-msg: [$d3]"; fail=1 ;; esac
# DUR4: fmt_dur boundaries — <1h has no H (40m); >=1 day uses D/H (2D3H)
d4a=$(run 200 "$(mkdur 2400000)" | strip)     # 2,400,000 ms = 40 m
case "$d4a" in *"40m"*) echo "  DUR4a <1h → 40m OK" ;; *) echo "  ★ FAIL DUR4a expected 40m: [$d4a]"; fail=1 ;; esac
d4b=$(run 200 "$(mkdur 183600000)" | strip)   # 183,600,000 ms = 2 d 3 h
case "$d4b" in *"2D3H"*) echo "  DUR4b >=1day → 2D3H OK" ;; *) echo "  ★ FAIL DUR4b expected 2D3H: [$d4b]"; fail=1 ;; esac
# DUR5: no cost field → legacy clock fallback unchanged (the absolute clock still renders with its Δ)
lmset 09:30 "$(( NOWS - 600 ))"
d5=$(run 200 "$J" | strip)
case "$d5" in *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  DUR5 no-cost → legacy clock fallback (09:30) OK" ;; *) echo "  ★ FAIL DUR5 expected clock fallback 09:30 (10m): [$d5]"; fail=1 ;; esac
printf '06-07 19:38\n' > "$LMF"   # restore baseline

echo "── API. SESSION WALL-CLOCK is the primary; cost.total_api_duration_ms is never shown (it sums parallel subagent API time)"
# mkapi: a standard roomy frame whose cost object ($1 = whole JSON cost object) drives the time segment. Same session_id → the last-msg file applies.
mkapi() { jq -cn --arg cwd "$SL" --arg tp "$TP" --argjson c "$1" '
  { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:6.2},
    rate_limits:{ five_hour:{used_percentage:23, resets_at:(now+3960|floor)},
                  seven_day:{used_percentage:84, resets_at:(now+112000|floor)} },
    session_id:"sl-selftest", transcript_path:$tp, cost:$c }'; }
# API1 the reported case: a 23.3h session whose API counter reads 7.84h → "23H19m", never "7H50m"
rm -f "$LMF"
a1=$(run 200 "$(mkapi '{"total_duration_ms":83940000,"total_api_duration_ms":28236636}')" | strip)
case "$a1" in *"7H50m"*) echo "  ★ FAIL API1 API counter 7H50m shown: [$a1]"; fail=1 ;; *"23H19m"*) echo "  API1 session age 23H19m, API counter hidden OK" ;; *) echo "  ★ FAIL API1 expected 23H19m: [$a1]"; fail=1 ;; esac
# API2 duration + API counter + last-msg → "1H15m (10m)"; neither 3m45s nor the clock 09:30
lmset 09:30 "$(( NOWS - 600 ))"
a2=$(run 200 "$(mkapi '{"total_duration_ms":4521000,"total_api_duration_ms":225000}')" | strip)
case "$a2" in *"1H15m (10m)"*|*"1H15m (11m)"*) echo "  API2 duration primary + Δ (1H15m (10m)) OK" ;; *) echo "  ★ FAIL API2 expected 1H15m (10m): [$a2]"; fail=1 ;; esac
case "$a2" in *"3m45s"*|*"09:30"*) echo "  ★ FAIL API2 API time or clock leaked: [$a2]"; fail=1 ;; esac
# API3 API counter alone + last-msg → the clock fallback "09:30 (10m)", no 3m45s
a3=$(run 200 "$(mkapi '{"total_api_duration_ms":225000}')" | strip)
case "$a3" in *"3m45s"*) echo "  ★ FAIL API3 API counter shown as primary: [$a3]"; fail=1 ;; *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  API3 API counter alone → clock fallback OK" ;; *) echo "  ★ FAIL API3 expected 09:30 (10m): [$a3]"; fail=1 ;; esac
# API4 API counter alone, no last-msg → no time segment: the frame equals the same frame without a cost object
rm -f "$LMF"
j4=$(mkapi '{"total_api_duration_ms":225000}'); j4n=$(printf '%s' "$j4" | jq -c 'del(.cost)')
a4=$(run 200 "$j4" | strip); a4n=$(run 200 "$j4n" | strip)
if [ -n "$a4" ] && [ "$a4" = "$a4n" ]; then echo "  API4 API counter alone, no last-msg → no time segment OK"; else echo "  ★ FAIL API4 frame differs from the no-cost frame: [$a4] vs [$a4n]"; fail=1; fi
# API5 unusable duration (0 / "abc" / -5000) with a valid API counter → clock fallback, never the API time
lmset 09:30 "$(( NOWS - 600 ))"
a5ok=1
for bad in '0' '"abc"' '-5000'; do
  j5=$(mkapi "{\"total_duration_ms\":$bad,\"total_api_duration_ms\":225000}")
  a5=$(run 200 "$j5" | strip)
  case "$a5" in *"3m45s"*) echo "  ★ FAIL API5 dur=$bad showed the API time: [$a5]"; fail=1; a5ok=0 ;; *"09:30 (10m)"*|*"09:30 (11m)"*) : ;; *) echo "  ★ FAIL API5 dur=$bad expected 09:30 (10m): [$a5]"; fail=1; a5ok=0 ;; esac
done
[ "$a5ok" = 1 ] && echo "  API5 unusable duration (0/\"abc\"/-5000) → clock fallback OK"
# API6 both cost fields zero → clock fallback with its Δ
a6=$(run 200 "$(mkapi '{"total_duration_ms":0,"total_api_duration_ms":0}')" | strip)
case "$a6" in *"09:30 (10m)"*|*"09:30 (11m)"*) echo "  API6 both cost fields unusable → clock fallback 09:30 (10m) OK" ;; *) echo "  ★ FAIL API6 expected 09:30 (10m): [$a6]"; fail=1 ;; esac
# API7 cross-day prompt (26h ago) with a duration primary → the elapsed-span primary is never date-prefixed; Δ kept
lmset 12:00 "$(( NOWS - 93600 ))"
a7=$(run 200 "$(mkapi '{"total_duration_ms":97200000}')" | strip)
case "$a7" in
  *[0-9][0-9]-[0-9][0-9]\ 1D3H*) echo "  ★ FAIL API7 elapsed-span primary got a date prefix: [$a7]"; fail=1 ;;
  *"1D3H (1D2H)"*|*"1D3H (1D3H)"*) echo "  API7 cross-day duration primary: no date prefix, elapsed Δ kept OK" ;;
  *) echo "  ★ FAIL API7 expected bare 1D3H with (1D2H) Δ: [$a7]"; fail=1 ;;
esac
# API8-API10 string-typed cost fields. jq's tostring erases the type, so a string reaches the arithmetic verbatim and a
# leading zero would be read as octal ("0900000" aborts the expression and spills onto the line; "04521000" silently
# formats a wrong 20m). Each case asserts exit 0, empty stderr, and the DECIMAL reading.
runapi() {   # $1=cost object → stdout in $WORK/api.out, stderr in $WORK/api.err, exit code in ARC
  printf '%s' "$(mkapi "$1")" | env COLUMNS=200 HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" >"$WORK/api.out" 2>"$WORK/api.err"; ARC=$?
}
chkapi() {   # $1=label $2=expected substring $3=forbidden substring ("" = none)
  local out errb; out=$(strip < "$WORK/api.out"); errb=$(wc -c < "$WORK/api.err" | tr -d ' ')
  if   [ "$ARC" -ne 0 ];   then echo "  ★ FAIL $1 exited $ARC (expected 0)"; fail=1
  elif [ "$errb" != "0" ]; then echo "  ★ FAIL $1 wrote $errb bytes to stderr: [$(cat "$WORK/api.err")]"; fail=1
  elif [ -n "$3" ] && case "$out" in *"$3"*) true ;; *) false ;; esac; then echo "  ★ FAIL $1 shows forbidden [$3]: [$out]"; fail=1
  else case "$out" in *"$2"*) echo "  $1 OK" ;; *) echo "  ★ FAIL $1 expected [$2]: [$out]"; fail=1 ;; esac; fi
}
rm -f "$LMF"                                                   # bare primary, no Δ noise
# API8 the duration as a leading-zero string → decimal 4521000ms = 1H15m (octal 04521000 would render 20m)
runapi '{"total_duration_ms":"04521000"}'; chkapi API8 "1H15m" ""
# API9 a leading-zero duration that is not valid octal → decimal 900000ms = 15m, silently
runapi '{"total_duration_ms":"0900000","total_api_duration_ms":"12a"}'; chkapi API9 "15m" ""
# API10 a string API counter with a valid duration → the duration, and the API counter never appears (15m0s)
runapi '{"total_duration_ms":4521000,"total_api_duration_ms":"0900000"}'; chkapi API10 "1H15m" "15m0s"
printf '06-07 19:38\n' > "$LMF"   # restore baseline

echo "── W. TOKENS: cumulative in+out, subagent ⊂ only when >0, foreground reads cache (never blocks)"
# Seed the token cache with the transcript's REAL size/mtime so the detached bg job hits its gate (sources unchanged →
# no recompute) and the seeded token VALUES are preserved; this makes the assertions deterministic despite the bg job.
# The seeds are thirteen-field lines (no subagents, no counts, no Workflow snapshot directory → "0 0 0 0" after the
# signature, then the formula tag tf2): an eight-field or an untagged twelve-field line no longer passes the gate, so its
# values would be recomputed under the frame.
TKC="$FAKE_HOME/.claude/sl-tokens-cache"
TSZ=$(stat -f '%z' "$TP" 2>/dev/null); TMT=$(stat -f '%m' "$TP" 2>/dev/null)
printf 'T sl-selftest 562000 0 %s %s 0 0 0 0 0 0 tf2\n' "$TSZ" "$TMT" > "$TKC"      # W1: session-only → 562k, no ⊂
w1=$(run 200 "$J" | nocol)
case "$w1" in *"⊂"*) echo "  ★ FAIL W1 ⊂ shown with zero subagent: [$w1]"; fail=1 ;;
  *"562k"*) echo "  W1 session-only 562k, no ⊂ OK" ;; *) echo "  ★ FAIL W1 expected 562k: [$w1]"; fail=1 ;; esac
printf 'T sl-selftest 562000 1100000 %s %s 0 0 0 0 0 0 tf2\n' "$TSZ" "$TMT" > "$TKC"  # W2: subagent>0 → 562k ⊂1.1M
w2=$(run 200 "$J" | nocol)
case "$w2" in *"562k"*"⊂1.1M"*) echo "  W2 session 562k + subagent ⊂1.1M OK" ;; *) echo "  ★ FAIL W2 expected 562k ⊂1.1M: [$w2]"; fail=1 ;; esac
printf 'T sl-selftest 950 0 %s %s 0 0 0 0 0 0 tf2\n' "$TSZ" "$TMT" > "$TKC"           # W3: fmt_tok sub-1000 raw
w3=$(run 200 "$J" | nocol)
case "$w3" in *"950"*) echo "  W3 sub-1000 raw count OK" ;; *) echo "  ★ FAIL W3 expected raw 950: [$w3]"; fail=1 ;; esac
rm -f "$TKC"                                                              # W4: no cache → token segment omitted, frame still one line
chk check max $((200-1)) < <(run 200 "$J")
# W5: input-sanitization "A traversal transcript_path disables dependent reads", the token half (EFF-32 is the effort half).
# A transcript_path holding ".." is blanked, so the detached re-sum never reads it and no cache line appears for that sid.
# W5a is the control: the same file under its clean path IS summed within the same wait, so a missing W5 line means
# "never read", not "not written yet". The wait is the PEER-9 idiom: a detached job is a fork of the frame's own bash.
WTD="$WORK/wtok"; mkdir -p "$WTD/sub"   # sub/ must exist for sub/../s.jsonl to resolve to a real file
printf '{"message":{"id":"m1","usage":{"input_tokens":700,"output_tokens":34}}}\n' > "$WTD/s.jsonl"
wtoksettle() { local n=0; while [ "$n" -lt 20 ] && pgrep -f "$SL/statusline-command.sh" >/dev/null 2>&1; do sleep 0.1; n=$((n+1)); done; }
wtokframe() {  # $1=session_id $2=transcript_path → one frame; returns once any token job it started has finished (<=2s)
  run 200 "$(printf '%s' "$J" | jq -c --arg s "$1" --arg t "$2" '.session_id=$s | .transcript_path=$t')" >/dev/null
  wtoksettle
}
wtokline() { awk -v s="$1" '$1=="T" && $2==s' "$TKC" 2>/dev/null; }   # $1=sid → its cache line, empty when none
wtoksettle   # W4's frame started a job on the same cache lock; a job still holding it would make W5a's job skip
wtokframe sl-tokok "$WTD/s.jsonl"
case "$(wtokline sl-tokok)" in
  "T sl-tokok 734 "*) echo "  W5a clean transcript_path summed → 734 OK" ;;
  *) echo "  ★ FAIL W5a control: the clean path was not summed: [$(wtokline sl-tokok)]"; fail=1 ;;
esac
wtokframe sl-toktrav "$WTD/sub/../s.jsonl"
case "$(wtokline sl-toktrav)" in
  "") echo "  W5 traversal transcript_path never read for tokens OK" ;;
  *) echo "  ★ FAIL W5 a traversal transcript_path was summed: [$(wtokline sl-toktrav)]"; fail=1 ;;
esac
rm -f "$TKC" "$TKC".* 2>/dev/null; rm -rf "$TKC".lock 2>/dev/null

echo "── V. parse_input positional contract: each field lands in its own global (sentinel)"
# Source collect.sh and feed a JSON where every field carries a distinct value; assert each global got its own.
# A jq-array / read-block misalignment (the codebase's most fragile spot) makes one field's value land in another → caught here.
VFEED=$(jq -cn '{
  workspace:{current_dir:"S_cwd", project_dir:"S_proj"},
  model:{display_name:"S_model"}, session_name:"S_sname",
  context_window:{used_percentage:"S_used", exceeds_200k_tokens:true, context_window_size:"S_win",
                  current_usage:{input_tokens:"S_in", cache_creation_input_tokens:"S_cc",
                                 cache_read_input_tokens:"S_cr", output_tokens:"S_out"}}, worktree:{name:"S_wt"},
  effort:{level:"S_effort"}, thinking:{enabled:false},
  rate_limits:{ five_hour:{used_percentage:"S_5h", resets_at:"S_5r"},
                seven_day:{used_percentage:"S_7d", resets_at:"S_7r"} },
  session_id:"S_sid", transcript_path:"S_tp", cost:{total_duration_ms:4521000, total_api_duration_ms:987654} }')
if printf '%s' "$VFEED" | ( . "$SL/lib/collect.sh"; parse_input
   rc=0
   chkv() { [ "$2" = "$3" ] || { echo "  ★ FAIL $1=[$2] expected [$3]"; rc=1; }; }
   chkv cwd "$cwd" S_cwd;                 chkv project_dir "$project_dir" S_proj
   chkv model "$model" S_model;           chkv session_name "$session_name" S_sname
   chkv used_pct "$used_pct" S_used;      chkv worktree_name "$worktree_name" S_wt
   chkv effort "$effort" S_effort;        chkv thinking "$thinking" false
   chkv five_h "$five_h" S_5h;            chkv seven_d "$seven_d" S_7d
   chkv five_reset "$five_reset" S_5r;    chkv seven_reset "$seven_reset" S_7r
   chkv session_id "$session_id" S_sid;   chkv transcript_path "$transcript_path" S_tp
   chkv exceeds_200k "$exceeds_200k" true; chkv dur_ms "$dur_ms" 4521000
   chkv api_ms "$api_ms" 987654
   chkv ctx_in_tok "$ctx_in_tok" S_in;    chkv ctx_cc_tok "$ctx_cc_tok" S_cc
   chkv ctx_cr_tok "$ctx_cr_tok" S_cr;    chkv ctx_out_tok "$ctx_out_tok" S_out
   chkv ctx_win_size "$ctx_win_size" S_win
   case "$now" in ''|*[!0-9]*) echo "  ★ FAIL now not numeric: [$now]"; rc=1 ;; esac
   exit $rc ); then echo "  all 23 fields land in their own global OK"; else fail=1; fi

echo "── CTX. CONTEXT-METER: budget-aware red threshold (1M model not red at 85%, 200k model is) + decoupled 200k cliff marker ⚑"
# mkctx: build a statusline JSON with controllable model / used% / exceeds_200k. Width is roomy (no degrade) so the ctx% renders full.
# ctxpcode extracts the SGR colour code on the segment IMMEDIATELY preceding "N%" — that is ctx_color, so we can assert red-or-not
# without hardcoding the theme's exact red triple. RD (tokyo-night-claude) = 38;2;247;118;142 ; WH = 38;2;222;214;202.
mkctx() {  # $1=model display_name $2=used% $3=exceeds(true|false|omit)
  if [ "$3" = "omit" ]; then
    jq -cn --arg cwd "$SL" --arg m "$1" --argjson up "$2" --arg tp "$TP" \
      '{workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:$m}, context_window:{used_percentage:$up}, session_id:"sl-selftest", transcript_path:$tp}'
  else
    jq -cn --arg cwd "$SL" --arg m "$1" --argjson up "$2" --argjson ex "$3" --arg tp "$TP" \
      '{workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:$m}, context_window:{used_percentage:$up, exceeds_200k_tokens:$ex}, session_id:"sl-selftest", transcript_path:$tp}'
  fi
}
# ctxpcode: the SGR code that colours the "N%" token — grab the code from the last "\e[<code>mNN%" match. That is ctx_color.
ctxpcode() { perl -ne 'while(/\x1b\[([0-9;]*)m([0-9]+)%/g){$c=$1} END{print $c}'; }
# Derive the palette's red/normal ctx codes EMPIRICALLY (theme-agnostic): a 200k model far over threshold is guaranteed red,
# a 1M model far under threshold is guaranteed normal. No colour triple is hardcoded — the asserts track the live palette.
RDCODE=$(run 200 "$(mkctx 'Sonnet 4.6' 99 omit)" | ctxpcode)             # guaranteed-red reference (200k @99%)
NMCODE=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 10 omit)" | ctxpcode)  # guaranteed-normal reference (1M @10%)
if [ -n "$RDCODE" ] && [ -n "$NMCODE" ] && [ "$RDCODE" != "$NMCODE" ]; then echo "  CTX0 red/normal ctx colours derived OK"
else echo "  ★ FAIL CTX0 could not derive distinct red/normal colours (red=[$RDCODE] normal=[$NMCODE])"; fail=1; fi

echo "── M1-M7. 1M detection follows context_window_size, with display-name fallback and unchanged compact form"
# mk1m: one-line statusline JSON with independently controlled model and reported window. The window is deliberately
# string-typed so the render gate sees the same hostile shapes jq's tostring preserves; "omit" leaves the field absent.
# Existing mkctx/mkctxa signatures remain unchanged because their CTX fixtures exercise separate contracts.
mk1m() {  # $1=model display_name $2=context_window_size (or omit) $3=used_percentage
  jq -cn --arg m "$1" --arg win "$2" --arg up "$3" '
    { workspace:{current_dir:"/private/tmp"}, model:{display_name:$m},
      context_window: ({used_percentage:($up|tonumber)}
        + (if $win == "omit" then {} else {context_window_size:$win} end)) }'
}

m1=$(run 200 "$(mk1m 'Opus 5' 1000000 85)" | nocol)
case "$m1" in
  *"Opus 5(1M)"*) case "$m1" in *"Opus 5 (1M)"*) echo "  ★ FAIL M1 appended marker has a separating space: [$m1]"; fail=1 ;;
                     *) echo "  M1 reported 1000000 appends Opus 5(1M) with no space OK" ;; esac ;;
  *) echo "  ★ FAIL M1 missing appended marker: [$m1]"; fail=1 ;;
esac
m2=$(run 200 "$(mk1m 'Sonnet 5' 200000 85)" | nocol)
case "$m2" in *"Sonnet 5"*) case "$m2" in *"(1M)"*) echo "  ★ FAIL M2 standard window gained marker: [$m2]"; fail=1 ;;
                                      *) echo "  M2 reported 200000 leaves Sonnet 5 unmarked OK" ;; esac ;;
  *) echo "  ★ FAIL M2 model missing: [$m2]"; fail=1 ;;
esac
m3=$(run 200 "$(mk1m 'Opus 4.8 (1M context)' 1000000 85)" | nocol)
case "$m3" in *"Opus 4.8(1M)"*) case "$m3" in *"(1M)(1M)"*) echo "  ★ FAIL M3 duplicate marker: [$m3]"; fail=1 ;;
                                             *) echo "  M3 announced + reported extended window yields one marker OK" ;; esac ;;
  *) echo "  ★ FAIL M3 legacy rewrite missing: [$m3]"; fail=1 ;;
esac
m4=$(run 200 "$(mk1m 'Opus 4.8 (1M context)' omit 85)" | nocol)
case "$m4" in *"Opus 4.8(1M)"*) echo "  M4 absent size falls back to announced 1M name OK" ;;
  *) echo "  ★ FAIL M4 display-name fallback missing: [$m4]"; fail=1 ;;
esac
m5=$(run 200 "$(mk1m 'Sonnet 5' omit 85)" | nocol)
case "$m5" in *"Sonnet 5"*) case "$m5" in *"(1M)"*) echo "  ★ FAIL M5 absent size invented marker: [$m5]"; fail=1 ;;
                                      *) echo "  M5 absent size + silent name remains unmarked OK" ;; esac ;;
  *) echo "  ★ FAIL M5 model missing: [$m5]"; fail=1 ;;
esac
m6=$(run 22 "$(mk1m 'Opus 5' 1000000 85)" | nocol)
case "$m6" in *"Opus"*) case "$m6" in *"Opus 5(1M)"*) echo "  ★ FAIL M6 full model survived compact tier: [$m6]"; fail=1 ;;
                                  *) echo "  M6 compact form stays the raw leading word Opus OK" ;; esac ;;
  *) echo "  ★ FAIL M6 compact model missing: [$m6]"; fail=1 ;;
esac
m7e=$(run 200 "$(mk1m 'Opus 5' 1000000 85)" | ctxpcode)
m7s=$(run 200 "$(mk1m 'Sonnet 5' 200000 85)" | ctxpcode)
if [ "$m7e" = "$NMCODE" ] && [ "$m7s" = "$RDCODE" ] && [ "$m7e" != "$m7s" ]; then
  echo "  M7 reported window drives 92/80 threshold at identical 85% OK"
else
  echo "  ★ FAIL M7 threshold did not follow size (1M=[$m7e] normal=[$NMCODE] 200k=[$m7s] red=[$RDCODE])"; fail=1
fi

# Predicate robustness: every unusable size falls back without arithmetic diagnostics; a leading-zero decimal remains usable.
m8bad=0
for spec in 'nonnumeric|abc|Opus 4.8 (1M context)|Opus 4.8(1M)' 'leading-zero|01000000|Opus 5|Opus 5(1M)' '40-digit|9999999999999999999999999999999999999999|Sonnet 5|Sonnet 5'; do
  label=${spec%%|*}; rest=${spec#*|}; win=${rest%%|*}; rest=${rest#*|}; m8model=${rest%%|*}; want=${rest#*|}
  printf '%s' "$(mk1m "$m8model" "$win" 85)" | env COLUMNS=200 HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" >"$WORK/m8.out" 2>"$WORK/m8.err"; m8rc=$?
  m8plain=$(nocol < "$WORK/m8.out"); m8lines=$(grep -c '' "$WORK/m8.out"); m8err=$(wc -c < "$WORK/m8.err" | tr -d ' ')
  [ "$m8rc" -eq 0 ] || { echo "  ★ FAIL M8 $label exited $m8rc"; m8bad=1; }
  [ "$m8lines" -eq 1 ] || { echo "  ★ FAIL M8 $label emitted $m8lines lines"; m8bad=1; }
  [ "$m8err" = 0 ] || { echo "  ★ FAIL M8 $label wrote $m8err stderr bytes: [$(cat "$WORK/m8.err")]"; m8bad=1; }
  case "$m8plain" in *"$want"*) ;; *) echo "  ★ FAIL M8 $label fallback/decimal result missing [$want]: [$m8plain]"; m8bad=1 ;; esac
done
[ "$m8bad" -eq 0 ] && echo "  M8 nonnumeric/leading-zero/40-digit frames: one line, stderr clean, correct fallback OK" || fail=1

# CTX1 1M model at 85% → NOT red (the spec worked example)
c1=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 85 omit)" | ctxpcode)
if [ "$c1" != "$RDCODE" ]; then echo "  CTX1 1M @85% ctx% NOT red OK"; else echo "  ★ FAIL CTX1 1M @85% wrongly red ([$c1] == RD)"; fail=1; fi
# CTX2 200k model (no 1M marker) at 85% → red
c2=$(run 200 "$(mkctx 'Sonnet 4.6' 85 omit)" | ctxpcode)
if [ "$c2" = "$RDCODE" ]; then echo "  CTX2 200k @85% ctx% red OK"; else echo "  ★ FAIL CTX2 200k @85% not red ([$c2] != RD [$RDCODE])"; fail=1; fi
# CTX3 threshold is budget-driven, not a constant: identical 85% differs in colour only by the 1M marker (CTX1 vs CTX2)
if [ "$c1" != "$c2" ]; then echo "  CTX3 budget-driven threshold (1M≠200k at same 85%) OK"; else echo "  ★ FAIL CTX3 1M and 200k coloured identically at 85% ([$c1]=[$c2])"; fail=1; fi
# CTX4 over-200k indicator TRUE at 70% on a 1M model → cliff ⚑ present, % still normal (decoupled)
c4out=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 70 true)"); c4=$(printf '%s' "$c4out" | ctxpcode)
case "$c4out" in *"⚑"*) if [ "$c4" != "$RDCODE" ]; then echo "  CTX4 ⚑ shown + % normal (decoupled) OK"; else echo "  ★ FAIL CTX4 % unexpectedly red"; fail=1; fi ;;
  *) echo "  ★ FAIL CTX4 ⚑ cliff marker missing when exceeds_200k=true"; fail=1 ;; esac
# CTX5 over-200k indicator FALSE at 95% → NO ⚑ even at high %
c5out=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 95 false)")
case "$c5out" in *"⚑"*) echo "  ★ FAIL CTX5 ⚑ shown when exceeds_200k=false: present"; fail=1 ;; *) echo "  CTX5 no ⚑ when exceeds_200k=false OK" ;; esac
# CTX6 absent indicator → no ⚑ (default off)
c6out=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 95 omit)")
case "$c6out" in *"⚑"*) echo "  ★ FAIL CTX6 ⚑ shown when indicator absent"; fail=1 ;; *) echo "  CTX6 no ⚑ when indicator absent OK" ;; esac
# CTX7 decoupled matrix: 200k @85% true → BOTH red % AND ⚑ (coloring and marker independent)
c7out=$(run 200 "$(mkctx 'Sonnet 4.6' 85 true)"); c7=$(printf '%s' "$c7out" | ctxpcode)
if [ "$c7" = "$RDCODE" ]; then case "$c7out" in *"⚑"*) echo "  CTX7 200k @85% true → red % + ⚑ (both independent) OK" ;;
  *) echo "  ★ FAIL CTX7 ⚑ missing"; fail=1 ;; esac
else echo "  ★ FAIL CTX7 % not red ([$c7])"; fail=1; fi

# CTX8-CTX14: warning-aligned percentage source. The displayed % is computed locally on Claude Code's
# "Context low (N% remaining)" basis instead of echoing the upstream used_percentage: T = the four current_usage token
# counts summed, P = context_window_size - CTX_RESERVE, R = round-half-up(100*(P-T)/P) with (P-T) clamped at 0, and the
# displayed N = 100 - R. So the statusline number and the warning's remaining number always add up to 100.
mkctxa() {  # $1=model $2=input $3=cache_creation $4=cache_read $5=output $6=context_window_size $7=used% ("omit") $8=exceeds ("omit")
  jq -cn --arg cwd "$SL" --arg m "$1" --argjson i "$2" --argjson cc "$3" --argjson cr "$4" --argjson o "$5" \
     --arg win "$6" --arg up "$7" --arg ex "$8" --arg tp "$TP" '
    { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:$m},
      context_window: ( {current_usage:{input_tokens:$i, cache_creation_input_tokens:$cc, cache_read_input_tokens:$cr, output_tokens:$o}}
        + (if $win == "omit" then {} else {context_window_size:($win|tonumber)} end)
        + (if $up  == "omit" then {} else {used_percentage:($up|tonumber)} end)
        + (if $ex  == "omit" then {} else {exceeds_200k_tokens:($ex == "true")} end) ),
      session_id:"sl-selftest", transcript_path:$tp }'
}
# ctxpct: the percentage NUMBER the ctx segment displays (last "\e[<code>m[ctx:]NN%" match — these frames carry no rate
# segment, so the only percentage on the line is the ctx one). Empty when the segment is suppressed.
ctxpct() { perl -ne 'while(/\x1b\[[0-9;]*m(?:ctx:)?([0-9]+)%/g){$p=$1} END{print $p}'; }
# CTX8 aligned basis, the design's anchor frame: T=960400, window=1000000 → P=980000, R=round(100*19600/980000)=2 → 98
p8=$(run 200 "$(mkctxa 'Opus 4.8 (1M context)' 400000 60000 500000 400 1000000 omit omit)" | ctxpct)
case "$p8" in 98) echo "  CTX8 aligned basis (T=960400, win=1M) → 98% OK" ;; *) echo "  ★ FAIL CTX8 expected 98 got [$p8]"; fail=1 ;; esac
# CTX9 priority: the same frame ALSO carrying used_percentage 96 still shows 98 — the aligned value beats the upstream one
p9=$(run 200 "$(mkctxa 'Opus 4.8 (1M context)' 400000 60000 500000 400 1000000 96 omit)" | ctxpct)
case "$p9" in 98) echo "  CTX9 aligned value wins over upstream used_percentage 96 OK" ;; *) echo "  ★ FAIL CTX9 expected 98 got [$p9]"; fail=1 ;; esac
# CTX10 saturation: T=985000 exceeds P=980000 → (P-T) clamps to 0, R=0 → 100 (never a negative remaining)
p10=$(run 200 "$(mkctxa 'Opus 4.8 (1M context)' 500000 85000 400000 0 1000000 omit omit)" | ctxpct)
case "$p10" in 100) echo "  CTX10 usage past the reserve boundary clamps to 100% OK" ;; *) echo "  ★ FAIL CTX10 expected 100 got [$p10]"; fail=1 ;; esac
# CTX11 window not ABOVE the reserve (exactly 20000) → the aligned computation must not run; used_percentage 96 shows through
p11=$(run 200 "$(mkctxa 'Opus 4.8 (1M context)' 400000 60000 500000 400 20000 96 omit)" | ctxpct)
case "$p11" in 96) echo "  CTX11 window not above the reserve falls back to used_percentage 96 OK" ;; *) echo "  ★ FAIL CTX11 expected 96 got [$p11]"; fail=1 ;; esac
# CTX14 half-up boundary: T=955500 → exact remaining 100*24500/980000 = 2.5 → R rounds up to 3 → N=97. An independently
# rounded used% (97.5 → 98) would break the complement, which is why N is defined as 100 - R.
p14=$(run 200 "$(mkctxa 'Opus 4.8 (1M context)' 500000 55000 400000 500 1000000 omit omit)" | ctxpct)
case "$p14" in 97) echo "  CTX14 .5 remaining rounds half-up (R=3 → 97%) OK" ;; *) echo "  ★ FAIL CTX14 expected 97 got [$p14]"; fail=1 ;; esac
# CTX12 legacy frame (used_percentage only, no current_usage): the ctx segment must stay byte-identical to the pre-change
# output. CTX12_EXPECT was CAPTURED from the real pre-change script, not hand-written:
#   printf '{"workspace":{"current_dir":"'"$PWD"'"},"model":{"display_name":"Opus 4.8 (1M context)"},
#            "context_window":{"used_percentage":96},"session_id":"sl-selftest"}' | COLUMNS=200 bash statusline-command.sh
# (captured 2026-08-14 with the default STYLE=tokyo-night-claude; re-capture with that command if the default palette changes).
# ctxseg: the COMPLETE ctx segment, from the bar/percentage start up to the segment boundary (the " │ " separator, a
# >=2-space gap, or end of line). It deliberately does NOT stop at the % or the ⚑: anything trailing inside the segment
# (a duplicated marker, an unreset SGR, stray bytes) lands INSIDE the compared string instead of being cropped away.
ctxseg() { perl -0777 -ne 'chomp; print $1 if /(((?:\x1b\[48;2;[0-9;]+m )+\x1b\[0m )?\x1b\[[0-9;]+m(?:ctx:)?\d+%.*?)(?:\x1b\[[0-9;]+m │ \x1b\[0m|  |$)/s'; }
CTX12_EXPECT=$'\033[48;2;158;206;106m \033[48;2;158;206;106m \033[48;2;158;206;106m \033[48;2;224;175;104m \033[48;2;224;175;104m \033[48;2;224;175;104m \033[48;2;255;158;100m \033[48;2;255;158;100m \033[48;2;255;158;100m \033[48;2;247;118;142m \033[48;2;247;118;142m \033[48;2;41;46;66m \033[0m \033[38;2;247;118;142m96%\033[0m'
s12=$(run 200 "$(mkctx 'Opus 4.8 (1M context)' 96 omit)" | ctxseg)
if [ "$s12" = "$CTX12_EXPECT" ]; then echo "  CTX12 legacy used_percentage-only frame byte-identical to the pre-change capture (full segment, suffix included) OK"
else echo "  ★ FAIL CTX12 ctx segment differs from the pre-change capture: [$(printf '%s' "$s12" | cat -v)]"; fail=1; fi
# CTX13 neither source numeric → the WHOLE segment is suppressed, cliff marker included. exceeds_200k is true here on
# purpose: the ⚑ has no percentage to ride on, so it must not be emitted either.
c13out=$(run 200 "$(jq -cn --arg cwd "$SL" --arg tp "$TP" \
  '{workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{exceeds_200k_tokens:true}, session_id:"sl-selftest", transcript_path:$tp}')")
p13=$(printf '%s' "$c13out" | ctxpct)
case "$c13out" in
  *"⚑"*) echo "  ★ FAIL CTX13 ⚑ emitted with no numeric percentage to host it"; fail=1 ;;
  *) case "$p13" in '') echo "  CTX13 neither source numeric → whole ctx segment (and ⚑) suppressed OK" ;;
       *) echo "  ★ FAIL CTX13 percentage [$p13] rendered with no numeric source"; fail=1 ;; esac ;;
esac
# CTX15-CTX17 CTX_BAR knob on the aligned percentage: one fixed frame (aligned 98%, over-200k true) rendered by both builds.
# The knob selects between the two FULL forms only — it must not touch the bare compact form or the cliff marker.
mkdir -p "$WORK/nobar/lib" && cp "$SL"/lib/*.sh "$WORK/nobar/lib/"
sed 's/^CTX_BAR=true/CTX_BAR=false/' "$SL/statusline-command.sh" > "$WORK/nobar/statusline-command.sh"
runnobar() { printf '%s' "$2" | env COLUMNS="$1" HOME="$FAKE_HOME" bash "$WORK/nobar/statusline-command.sh"; }
barcells() { perl -0777 -ne '$n=()=/\x1b\[48;2;[0-9;]+m /g; print $n'; }   # count of background-painted bar cells
KNOBF=$(mkctxa 'Opus 4.8 (1M context)' 400000 60000 500000 400 1000000 omit true)
k15=$(run 200 "$KNOBF" | ctxseg); n15=$(printf '%s' "$k15" | barcells)
case "$n15:$(printf '%s' "$k15" | ctxpct):$k15" in
  12:98:*"⚑"*) echo "  CTX15 CTX_BAR=true full form = 12-cell bar + aligned 98% + ⚑ OK" ;;
  *) echo "  ★ FAIL CTX15 expected 12 cells/98%/⚑, got cells=[$n15] pct=[$(printf '%s' "$k15" | ctxpct)]"; fail=1 ;; esac
k16=$(runnobar 200 "$KNOBF" | ctxseg); n16=$(printf '%s' "$k16" | barcells)
case "$k16" in
  *"ctx:98%"*"⚑"*) case "$n16" in 0) echo "  CTX16 CTX_BAR=false full form = ctx:98% text, no bar, ⚑ kept OK" ;;
                     *) echo "  ★ FAIL CTX16 bar cells present with CTX_BAR=false: [$n16]"; fail=1 ;; esac ;;
  *) echo "  ★ FAIL CTX16 expected ctx:98% + ⚑, got [$(printf '%s' "$k16" | cat -v)]"; fail=1 ;; esac
# CTX17 compact form: at a width that forces degrade step 4 the bare N% is byte-identical under both knob settings, ⚑ included
k17a=$(run 45 "$KNOBF" | ctxseg); k17b=$(runnobar 45 "$KNOBF" | ctxseg); n17=$(printf '%s' "$k17a" | barcells)
if [ "$k17a" = "$k17b" ]; then
  case "$k17a" in *"ctx:"*) echo "  ★ FAIL CTX17 compact form carries the ctx: label"; fail=1 ;;
    *"98%"*"⚑"*) case "$n17" in 0) echo "  CTX17 bare 98%+⚑ compact form identical under both CTX_BAR settings, no bar cells OK" ;;
                   *) echo "  ★ FAIL CTX17 compact form still paints $n17 bar cells"; fail=1 ;; esac ;;
    *) echo "  ★ FAIL CTX17 compact form is not the bare 98%+⚑: [$(printf '%s' "$k17a" | cat -v)]"; fail=1 ;; esac
else echo "  ★ FAIL CTX17 compact form differs by knob: [$(printf '%s' "$k17a" | cat -v)] vs [$(printf '%s' "$k17b" | cat -v)]"; fail=1; fi

# CTX18-CTX22 hostile counter values. jq's tostring erases the JSON type, so a STRING-typed counter reaches the
# arithmetic verbatim — these frames send exactly that shape. Every case must exit 0 and keep stderr empty, because the
# statusline's output IS the screen: an arithmetic error message there is itself the bug.
mkctxh() {  # $1..$4 = the four current_usage counters, $5 = context_window_size (all JSON strings), $6 = used% ("omit")
  jq -cn --arg cwd "$SL" --arg i "$1" --arg cc "$2" --arg cr "$3" --arg o "$4" --arg win "$5" --arg up "$6" --arg tp "$TP" '
    { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
      context_window: ( {current_usage:{input_tokens:$i, cache_creation_input_tokens:$cc, cache_read_input_tokens:$cr, output_tokens:$o},
                         context_window_size:$win}
        + (if $up == "omit" then {} else {used_percentage:($up|tonumber)} end) ),
      session_id:"sl-selftest", transcript_path:$tp }'
}
runh() {   # $1=COLUMNS $2=json → stdout in $WORK/h.out, stderr in $WORK/h.err, exit code in HRC
  printf '%s' "$2" | env COLUMNS="$1" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" >"$WORK/h.out" 2>"$WORK/h.err"; HRC=$?
}
chkh() {   # $1=label $2=expected displayed % → assert exit 0 + empty stderr + that percentage
  local got errb; got=$(ctxpct < "$WORK/h.out"); errb=$(wc -c < "$WORK/h.err" | tr -d ' ')
  if   [ "$HRC" -ne 0 ];    then echo "  ★ FAIL $1 exited $HRC (expected 0)"; fail=1
  elif [ "$errb" != "0" ];  then echo "  ★ FAIL $1 wrote $errb bytes to stderr: [$(cat "$WORK/h.err")]"; fail=1
  elif [ "$got" != "$2" ];  then echo "  ★ FAIL $1 expected $2% got [$got]"; fail=1
  else echo "  $1 OK"; fi
}
# CTX18 leading zero "08": bash reads a leading zero as octal, and "08" is not even a legal octal literal — unguarded it
# aborts the expression and spills "value too great for base" onto the statusline. It must count as decimal 8:
# T = 8+60000+500000+400 = 560408, P = 980000 → R = round(100*419592/980000) = 43 → 57.
runh 200 "$(mkctxh 08 60000 500000 400 1000000 omit)"; chkh CTX18 57
# CTX19 leading zero "040000": a legal octal literal, so an unguarded read is SILENT — 16384 instead of 40000 (which
# would show 53% instead of 55%). T = 40000+0+500000+0 = 540000 → R = round(100*440000/980000) = 45 → 55.
runh 200 "$(mkctxh 040000 0 500000 0 1000000 omit)"; chkh CTX19 55
# CTX20 negative counter → ineligible → the used_percentage fallback (96), not a nonsense percentage
runh 200 "$(mkctxh -5 60000 500000 400 1000000 96)"; chkh CTX20 96
# CTX21 16-digit counter (past the 15-digit cap that keeps 200*(P-T) inside 64-bit) → fallback, no wrap-around
runh 200 "$(mkctxh 1234567890123456 0 0 0 1000000 96)"; chkh CTX21 96
# CTX22 mixed alphanumeric "12a" → fallback
runh 200 "$(mkctxh 12a 60000 500000 400 1000000 96)"; chkh CTX22 96
# CTX23-CTX26 walk the leading zero across the REMAINING four operands, one per case, so that dropping the decimal
# prefix on any single one of the five is caught: CTX18/19 cover input_tokens, these cover the other three counters and
# the window. The counter cases use "08" (illegal as octal → the expression aborts and stderr is no longer empty); the
# window uses "01000000", a legal octal literal that would silently read as 262144 and show 100% instead of 98%.
runh 200 "$(mkctxh 400000 08 500000 400 1000000 omit)"; chkh CTX23 92   # cache_creation: T=900408 → R=8
runh 200 "$(mkctxh 400000 60000 08 400 1000000 omit)"; chkh CTX24 47    # cache_read:     T=460408 → R=53
runh 200 "$(mkctxh 400000 60000 500000 08 1000000 omit)"; chkh CTX25 98 # output_tokens:  T=960008 → R=2
runh 200 "$(mkctxh 400000 60000 500000 400 01000000 omit)"; chkh CTX26 98 # window: P=980000 as decimal, 242144 as octal

echo "── X. _sum_inout dedups by message.id (CC logs one row per content block, each repeating the same message usage)"
# m1 appears 3× with the same usage (10+5), m2 once (100+20); a naive per-row sum = 165, the correct dedup = 135.
# A user row (no .message.usage) must be ignored. _sum_inout reads stdin only, so HOME is irrelevant here.
xdedup=$(printf '%s\n' \
  '{"message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5}}}' \
  '{"message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5}}}' \
  '{"message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5}}}' \
  '{"message":{"id":"m2","usage":{"input_tokens":100,"output_tokens":20}}}' \
  '{"type":"user","message":{"role":"user"}}' \
  | ( . "$SL/lib/collect.sh"; _sum_inout ))
case "$xdedup" in 135) echo "  X dedup by message.id → 135 (not 165) OK" ;; *) echo "  ★ FAIL X expected 135 got [$xdedup]"; fail=1 ;; esac
# XBAD: one bad line must not blank the subagent total. A subagent transcript Claude Code is still writing ends in a partial
# line, and a row may carry a usage of the wrong type; each is skipped and the other rows still count, as in the main-transcript
# sibling. m1 (10+5) and m2 (100+20) are good rows; the truncated row and the string count add nothing → 135.
xbad=$(printf '%s\n' \
  '{"message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":5}}}' \
  '{"message":{"id":"m9","usage":{"input_tok' \
  '{"message":{"id":"m8","usage":{"input_tokens":"7","output_tokens":1}}}' \
  '[1,2]' \
  '{"message":{"id":"m2","usage":{"input_tokens":100,"output_tokens":20}}}' \
  | ( . "$SL/lib/collect.sh"; _sum_inout ))
case "$xbad" in 135) echo "  XBAD partial line + wrong-type usage + non-object row skipped → 135 OK" ;; *) echo "  ★ FAIL XBAD expected 135 got [$xbad]"; fail=1 ;; esac

echo "── X2. tokens_update prunes eight-, twelve- and thirteen-field T-lines whose main_mtime is older than RL_REG_TTL, exact-matches sid, keeps other shapes"
# HOME=FAKE_HOME so TOKENS_CACHE resolves into the sandbox, NOT the real ~/.claude cache. 'ancient' mtime=1 → pruned;
# 'fresh' mtime=now → kept; 'xupd' has no seeded line → gate misses → the rewrite path (the code under test) runs.
NOWX=$(date +%s)
printf 'T ancient 100 0 10 1 0 0\nT fresh 200 0 10 %s 0 0\n' "$NOWX" > "$TKC"
( export HOME="$FAKE_HOME"; . "$SL/lib/collect.sh"; tokens_update "$TP" xupd "$NOWX" )
xp=$(cat "$TKC" 2>/dev/null); xok=1
case "$xp" in *"T ancient"*) echo "  ★ FAIL X2 stale 'ancient' line not pruned: [$xp]"; fail=1; xok=0 ;; esac
case "$xp" in *"T fresh "*) ;; *) echo "  ★ FAIL X2 'fresh' line wrongly dropped: [$xp]"; fail=1; xok=0 ;; esac
case "$xp" in *"T xupd "*) ;; *) echo "  ★ FAIL X2 own line not written: [$xp]"; fail=1; xok=0 ;; esac
# The spec example, cutoff 1718395200 (= 1719000000 - 604800): this session's old line is replaced by one fresh thirteen-field
# line appended last, the stale thirteen-field sess-new-old, twelve-field sess-old and eight-field sess-legacy are pruned, the
# live peers of all three shapes stay, and lines of any other shape (a five-field and a ten-field T line, a non-T line) are kept verbatim even
# though field 6 of the ten-field one is old.
printf '%s\n' 'T sess-1 1 1 1 1 1 1 0 0 0 0' 'T sess-old 100 0 10 1718000000 0 0 0 0 0 0' 'T sess-live 200 0 10 1718900000 0 0 1 0 0 0' \
  'T sess-new-old 100 0 10 1718000000 0 0 0 0 0 0 tf2' 'T sess-new-live 200 0 10 1718900000 0 0 1 0 0 0 tf2' \
  'T sess-legacy 300 0 10 1718000000 0 0' 'T sess-legacy-live 400 0 10 1718900000 0 0' 'T sess-odd 1 2 3' \
  'T sess-ten 1 2 3 1 5 6 7 8' '# not a T line' > "$TKC"
( export HOME="$FAKE_HOME"; . "$SL/lib/collect.sh"; tokens_update "$TP" sess-1 1719000000 )
x2keep=$(grep -v '^T sess-1 ' "$TKC" 2>/dev/null)
x2want=$(printf '%s\n' 'T sess-live 200 0 10 1718900000 0 0 1 0 0 0' 'T sess-new-live 200 0 10 1718900000 0 0 1 0 0 0 tf2' 'T sess-legacy-live 400 0 10 1718900000 0 0' 'T sess-odd 1 2 3' \
  'T sess-ten 1 2 3 1 5 6 7 8' '# not a T line')
[ "$x2keep" = "$x2want" ] || { printf '  ★ FAIL X2 spec example: peers left after the rewrite:\n%s\n  want:\n%s\n' "$x2keep" "$x2want"; fail=1; xok=0; }
x2own=$(grep '^T sess-1 ' "$TKC" 2>/dev/null)
[ "$(printf '%s\n' "$x2own" | grep -c .)" = 1 ] && [ "$(printf '%s' "$x2own" | awk '{print NF}')" = 13 ] && [ "$(tail -n 1 "$TKC")" = "$x2own" ] \
  || { echo "  ★ FAIL X2 spec example: this session's line is not one fresh thirteen-field line appended last: [$x2own]"; fail=1; xok=0; }
[ "$xok" = 1 ] && echo "  X2 prune stale + keep fresh + write own line; spec example: stale 8/12/13-field peers pruned, live kept, other shapes verbatim OK"
rm -f "$TKC" "$TKC".* 2>/dev/null; rm -rf "$TKC".lock 2>/dev/null

# ── Agent and reuse counts in the token cache (X3-X6, CNT, RU, RU2) ──────────────────────────────────────────────────────
# Change subagent-summary-resumable-gone-reused: the detached recompute also counts the session's agents and SendMessage
# reuses, and this session's cache line grows to twelve fields; change token-sum-max-per-message appends the formula tag:
#   T <sid> <session_tokens> <subagent_tokens> <main_size> <main_mtime> <sub_size> <sub_mtime> <agents_top> <agents_gone> <reused> <wf_mtime> tf2
# Every call below runs tokens_update synchronously in its own fake HOME ($TKH), so no detached job of another section can
# touch these lines. A fixture session is $TKS/<name>.jsonl (the main transcript) plus $TKS/<name>/ (its session directory:
# subagents/ and workflows/).
TKH="$WORK/tkhome"; mkdir -p "$TKH/.claude"; TKF="$TKH/.claude/sl-tokens-cache"; TKS="$WORK/tksess"
tku() {  # $1=main transcript $2=sid [$3=now] → one synchronous tokens_update in $TKH; its stderr in $WORK/tku.err
  ( export HOME="$TKH"; . "$SL/lib/collect.sh"; tokens_update "$1" "$2" "${3:-$(date +%s)}" ) 2>"$WORK/tku.err"
}
tkline() { awk -v s="$1" '$1=="T" && $2==s' "$TKF" 2>/dev/null; }   # $1=sid → its cache line, "" when none
tkf() {  # $1=sid $2=first field [$3=last field] → those fields of its line, space-joined
  tkline "$1" | awk -v a="$2" -v b="${3:-$2}" '{o=$a; for (i=a+1; i<=b; i++) o=o" "$i; print o}'
}
tkreset() { rm -rf "$TKF" "$TKF".* "$TKS"; mkdir -p "$TKS"; }
A1=a0000000000000001; A2=a0000000000000002; A3=a0000000000000003; W1=a00000000000000f1; W2=a00000000000000f2
R1=wf_0000aaaa-001; R2=wf_0000bbbb-002
tksess() {  # $1=name → $TKS/$1.jsonl holding one assistant message of 10 in + 5 out (session total 15)
  printf '{"type":"assistant","message":{"id":"msg_main","usage":{"input_tokens":10,"output_tokens":5}}}\n' > "$TKS/$1.jsonl"
}
tkfile() {  # $1=path under $TKS → create it and its directories, holding one message of 1 in + 1 out (2 tokens)
  mkdir -p "$(dirname "$TKS/$1")"
  printf '{"type":"assistant","message":{"id":"msg_%s","usage":{"input_tokens":1,"output_tokens":1}}}\n' "$(printf '%s' "$1" | tr '/.' '__')" > "$TKS/$1"
}
tksend() {  # $1=tool_use id → an assistant line (20 in + 7 out) holding a SendMessage tool_use block with that id
  printf '{"type":"assistant","message":{"id":"msg_%s","usage":{"input_tokens":20,"output_tokens":7},"content":[{"type":"tool_use","id":"%s","name":"SendMessage","input":{"to":"a0123456789abcdef","message":"go on"}}]}}\n' "$1" "$1"
}
tkresult() {  # $1=tool_use id $2=toolUseResult JSON → the user line that answers that call
  printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"done"}]},"toolUseResult":%s}\n' "$1" "$2"
}
TKRES='{"success":true,"message":"Resuming agent a012345","resumedAgentId":"a0123456789abcdef"}'
tkfields() { awk '{print NF}'; }   # stdin=a line → its field count

echo "── X3. TOKEN CACHE: tokens_update writes twelve canonical fields plus the formula tag; read_tokens adopts only canonical counts, stderr empty"
x3bad=0; tkreset
tksess s3
for x3p in "subagents/agent-$A1.jsonl" "subagents/agent-$A2.jsonl" "subagents/agent-$A3.jsonl" "subagents/workflows/$R1/agent-$W1.jsonl" \
           "subagents/workflows/$R1/agent-$W2.jsonl" "workflows/$R1.json"; do tkfile "s3/$x3p"; done
for x3i in 1 2 3; do tksend "toolu_x3$x3i"; tkresult "toolu_x3$x3i" "$TKRES"; done >> "$TKS/s3.jsonl"
touch -t 202406141200.00 "$TKS/s3/workflows"   # a known snapshot-directory mtime
tku "$TKS/s3.jsonl" sess-1
x3sig=$(find "$TKS/s3/subagents" -type f -name 'agent-*.jsonl' -exec stat -f '%z %m' {} + | awk '{s+=$1; if ($2+0>m+0) m=$2} END{print s+0, m+0}')
# session 15 + 3 x 27 = 96; subagents 5 transcripts x 2 = 10; agents_top 3, agents_gone 2, reused 3
x3want="T sess-1 96 10 $(stat -f '%z %m' "$TKS/s3.jsonl") $x3sig 3 2 3 $(stat -f %m "$TKS/s3/workflows") tf2"
x3got=$(tkline sess-1)
[ "$x3got" = "$x3want" ] || { echo "  ★ FAIL X3 written line [$x3got], want [$x3want]"; x3bad=1; }
[ "$(printf '%s' "$x3got" | tkfields)" = 13 ] || { echo "  ★ FAIL X3 written line has $(printf '%s' "$x3got" | tkfields) fields, want 13"; x3bad=1; }
for x3n in 3 4 5 6 7 8 9 10 11 12; do
  x3v=$(tkf sess-1 "$x3n")
  case "$x3v" in 0) ;; [1-9]*) case "$x3v" in *[!0-9]*) x3v=bad ;; esac ;; *) x3v=bad ;; esac
  [ "$x3v" != bad ] || { echo "  ★ FAIL X3 field $x3n is not canonical decimal: [$(tkf sess-1 "$x3n")]"; x3bad=1; }
done
[ ! -s "$WORK/tku.err" ] || { echo "  ★ FAIL X3 tokens_update stderr: [$(head -c 200 "$WORK/tku.err")]"; x3bad=1; }
# Reader: each count field is adopted only as 0, or 1-9 followed by at most nine digits; anything else, or an absent field,
# reads as 0, with nothing on stderr. The token totals of a twelve-field line are still adopted.
x3rd() {  # $1=the cache line → "<session_tokens> <subagent_tokens> | <agents_top> <agents_gone> <agents_reused>" after read_tokens
  printf '%s\n' "$1" > "$TKF"
  ( export HOME="$TKH"; . "$SL/lib/collect.sh"; session_id=sess-r; read_tokens
    printf '%s %s | %s %s %s' "$session_tokens" "$subagent_tokens" "${agents_top-unset}" "${agents_gone-unset}" "${agents_reused-unset}" ) 2>"$WORK/x3rd.err"
}
for x3c in "3:3" "0:0" "08:0" "x:0" "12345678901:0" "1234567890:1234567890" "-1:0" "+1:0"; do
  x3v=${x3c%%:*}; x3w=${x3c#*:}
  x3g=$(x3rd "T sess-r 5 6 1 2 3 4 $x3v $x3v $x3v 9")
  [ "$x3g" = "5 6 | $x3w $x3w $x3w" ] || { echo "  ★ FAIL X3 reader, every count [$x3v]: [$x3g], want [5 6 | $x3w $x3w $x3w]"; x3bad=1; }
  [ ! -s "$WORK/x3rd.err" ] || { echo "  ★ FAIL X3 reader, every count [$x3v]: stderr [$(head -c 200 "$WORK/x3rd.err")]"; x3bad=1; }
done
x3g=$(x3rd "T sess-r 5 6 1 2 3 4"); [ "$x3g" = "5 6 | 0 0 0" ] && [ ! -s "$WORK/x3rd.err" ] \
  || { echo "  ★ FAIL X3 reader, eight-field line: [$x3g], want [5 6 | 0 0 0] and empty stderr"; x3bad=1; }
x3g=$(x3rd "T sess-r 5 6 1 2 3 4 7 08 2 9"); [ "$x3g" = "5 6 | 7 0 2" ] \
  || { echo "  ★ FAIL X3 reader, counts judged one by one (7 08 2): [$x3g], want [5 6 | 7 0 2]"; x3bad=1; }
x3g=$(x3rd "T other 5 6 1 2 3 4 7 7 7 9"); [ "$x3g" = "  | 0 0 0" ] \
  || { echo "  ★ FAIL X3 reader, another session's line: [$x3g], want [  | 0 0 0] (both totals empty)"; x3bad=1; }
[ "$x3bad" -eq 0 ] && echo "  X3 twelve canonical fields + tf2 (96 10 sig 3 2 3 wf_mtime tf2); reader adopts 3/0/1234567890, reads 08/x/11 digits/-1/+1/absent as 0, stderr empty OK" || fail=1

echo "── X4. GATE: the signature includes the Workflow snapshot directory mtime; an eight-field line recomputes; the lock is released"
x4bad=0; tkreset
tksess s4
tkfile "s4/subagents/agent-$A1.jsonl"; tkfile "s4/subagents/workflows/$R1/agent-$W1.jsonl"; tkfile "s4/subagents/workflows/$R1/agent-$W2.jsonl"
mkdir -p "$TKS/s4/workflows"; touch -t 202406141200.00 "$TKS/s4/workflows"   # the run has not ended yet: no snapshot
tku "$TKS/s4.jsonl" sess-4
x4sent() {  # plant a sentinel session total in this session's line, leaving its signature alone
  awk '$1=="T" && $2=="sess-4" {$3=777777} {print}' "$TKF" > "$TKF.t" && mv "$TKF.t" "$TKF"
}
# (a) unchanged signature: the sentinel survives (nothing was re-scanned) and the lock directory is gone afterwards
x4sent; x4a=$(tkline sess-4)
tku "$TKS/s4.jsonl" sess-4
[ "$(tkline sess-4)" = "$x4a" ] || { echo "  ★ FAIL X4(a) unchanged signature re-scanned: [$(tkline sess-4)], want [$x4a]"; x4bad=1; }
[ ! -e "$TKF.lock" ] || { echo "  ★ FAIL X4(a) lock left behind on the unchanged-sources exit"; x4bad=1; }
# (b) the run ends: only <sd>/workflows changes (a new <runId>.json); no transcript moves. That must recompute.
tkfile "s4/workflows/$R1.json"
tku "$TKS/s4.jsonl" sess-4
[ "$(tkf sess-4 3)" = 15 ] && [ "$(tkf sess-4 10)" = 2 ] && [ "$(tkf sess-4 12)" = "$(stat -f %m "$TKS/s4/workflows")" ] \
  || { echo "  ★ FAIL X4(b) a new snapshot did not recompute: [$(tkline sess-4)], want session 15, agents_gone 2, wf_mtime $(stat -f %m "$TKS/s4/workflows")"; x4bad=1; }
[ ! -e "$TKF.lock" ] || { echo "  ★ FAIL X4(b) lock left behind after the rewrite"; x4bad=1; }
# (c) an eight-field line whose eight-field signature still matches the files is recomputed into thirteen fields
awk '$1=="T" && $2=="sess-4" {print $1,$2,777777,$4,$5,$6,$7,$8; next} {print}' "$TKF" > "$TKF.t" && mv "$TKF.t" "$TKF"
tku "$TKS/s4.jsonl" sess-4
[ "$(tkline sess-4 | tkfields)" = 13 ] && [ "$(tkf sess-4 3)" = 15 ] \
  || { echo "  ★ FAIL X4(c) an eight-field line was kept instead of recomputed: [$(tkline sess-4)]"; x4bad=1; }
[ ! -e "$TKF.lock" ] || { echo "  ★ FAIL X4(c) lock left behind"; x4bad=1; }
[ "$x4bad" -eq 0 ] && echo "  X4 unchanged thirteen-field signature kept (lock released); new snapshot alone recomputes gone + wf_mtime; eight-field line recomputed OK" || fail=1

echo "── X5. DATA SOURCES: <transcript without extension>/workflows/ is the snapshot directory; missing directories count 0; one line"
x5bad=0; tkreset
# (a) a snapshot anywhere but <sd>/workflows/ is not seen: beside the session directory, and inside subagents/workflows/
tksess s5a; tkfile "s5a/subagents/workflows/$R1/agent-$W1.jsonl"; tkfile "s5a/subagents/workflows/$R1/agent-$W2.jsonl"
tkfile "workflows/$R1.json"; tkfile "s5a/subagents/workflows/$R1.json"
tku "$TKS/s5a.jsonl" sess-5a
[ "$(tkf sess-5a 9 12)" = "0 0 0 0" ] || { echo "  ★ FAIL X5(a) a misplaced snapshot was seen: [$(tkline sess-5a)], want agents 0 0, reused 0, wf_mtime 0"; x5bad=1; }
tkfile "s5a/workflows/$R1.json"; tku "$TKS/s5a.jsonl" sess-5a     # control: the right place is seen
[ "$(tkf sess-5a 10)" = 2 ] || { echo "  ★ FAIL X5(a) control: the snapshot at <sd>/workflows/ was not seen: [$(tkline sess-5a)]"; x5bad=1; }
# (b) no subagents directory: agents_top 0 and agents_gone 0, even with a snapshot present
tksess s5b; tkfile "s5b/workflows/$R1.json"; tku "$TKS/s5b.jsonl" sess-5b
[ "$(tkf sess-5b 9 10)" = "0 0" ] && [ "$(tkf sess-5b 4)" = 0 ] || { echo "  ★ FAIL X5(b) no subagents directory: [$(tkline sess-5b)]"; x5bad=1; }
# (c) no workflows directory: agents_gone 0 and wf_mtime 0; the top-level transcript still counts
tksess s5c; tkfile "s5c/subagents/agent-$A1.jsonl"; tkfile "s5c/subagents/workflows/$R1/agent-$W1.jsonl"; tku "$TKS/s5c.jsonl" sess-5c
[ "$(tkf sess-5c 9 10)" = "1 0" ] && [ "$(tkf sess-5c 12)" = 0 ] || { echo "  ★ FAIL X5(c) no workflows directory: [$(tkline sess-5c)]"; x5bad=1; }
# (d) the counts land in the same line as the totals: two top-level, one ended run with two workers, three resumes → 2 2 3
tksess s5d; tkfile "s5d/subagents/agent-$A1.jsonl"; tkfile "s5d/subagents/agent-$A2.jsonl"
tkfile "s5d/subagents/workflows/$R1/agent-$W1.jsonl"; tkfile "s5d/subagents/workflows/$R1/agent-$W2.jsonl"; tkfile "s5d/workflows/$R1.json"
for x5i in 1 2 3; do tksend "toolu_x5$x5i"; tkresult "toolu_x5$x5i" "$TKRES"; done >> "$TKS/s5d.jsonl"
tku "$TKS/s5d.jsonl" sess-5d
[ "$(tkf sess-5d 3 4)" = "96 8" ] && [ "$(tkf sess-5d 9 11)" = "2 2 3" ] \
  || { echo "  ★ FAIL X5(d) [$(tkline sess-5d)], want totals 96 8 and counts 2 2 3 in the same line"; x5bad=1; }
[ "$x5bad" -eq 0 ] && echo "  X5 snapshot seen only at <sd>/workflows/; no subagents → 0 0; no workflows → gone 0, wf_mtime 0; totals and 2 2 3 in one line OK" || fail=1

echo "── X6. DEDUP + REUSE: ten content-block rows of msg_abc count once (150) and the resume inside them counts once"
x6bad=0; tkreset
{ x6i=1
  while [ "$x6i" -le 10 ]; do
    if [ "$x6i" = 4 ]; then x6b='{"type":"tool_use","id":"toolu_1","name":"SendMessage","input":{"to":"a0123456789abcdef"}}'
    else x6b='{"type":"text","text":"block '"$x6i"'"}'; fi
    printf '{"type":"assistant","message":{"id":"msg_abc","usage":{"input_tokens":100,"output_tokens":50},"content":[%s]}}\n' "$x6b"
    x6i=$((x6i + 1))
  done
  tkresult toolu_1 '{"success":true,"message":"Resuming agent a012345","resumedAgentId":"a0123456789abcdef"}'
} > "$TKS/x6.jsonl"
tku "$TKS/x6.jsonl" sess-x6
[ "$(tkf sess-x6 3)" = 150 ] || { echo "  ★ FAIL X6 session total [$(tkf sess-x6 3)], want 150 (not 1500)"; x6bad=1; }
[ "$(tkf sess-x6 11)" = 1 ] || { echo "  ★ FAIL X6 reused [$(tkf sess-x6 11)], want 1"; x6bad=1; }
[ "$x6bad" -eq 0 ] && echo "  X6 msg_abc x10 → session total 150, reused 1 OK" || fail=1

echo "── X7. MAX PER MESSAGE: streaming snapshots of one message.id count its largest usage; an old-formula cache line recomputes"
# Claude Code writes intermediate streaming snapshots of one message into subagent and Workflow transcripts: the first row of
# an id can carry output_tokens 2 and a later row 500. Each id counts the max input_tokens and the max output_tokens over its
# rows, whatever their order; a row with no id still counts as it is. Change token-sum-max-per-message.
x7bad=0; tkreset
x7rows() {  # stdout: mA (10 in, 2 out) then (10 in, 500 out); mB (20, 700) then (25, 3); one row with no id (1, 1) → 510 + 725 + 2
  printf '%s\n' \
    '{"type":"assistant","message":{"id":"mA","usage":{"input_tokens":10,"output_tokens":2}}}' \
    '{"type":"assistant","message":{"id":"mA","usage":{"input_tokens":10,"output_tokens":500}}}' \
    '{"type":"assistant","message":{"id":"mB","usage":{"input_tokens":20,"output_tokens":700}}}' \
    '{"type":"assistant","message":{"id":"mB","usage":{"input_tokens":25,"output_tokens":3}}}' \
    '{"type":"assistant","message":{"usage":{"input_tokens":1,"output_tokens":1}}}'
}
x7a=$(x7rows | ( . "$SL/lib/collect.sh"; _sum_inout ))
[ "$x7a" = 1237 ] || { echo "  ★ FAIL X7(a) _sum_inout [$x7a], want 1237 (510 + 725 + 2; first row per id gives 734)"; x7bad=1; }
# (b) through tokens_update: the same rows as the main transcript and as one agent transcript
x7rows > "$TKS/s7.jsonl"; mkdir -p "$TKS/s7/subagents"; x7rows > "$TKS/s7/subagents/agent-$A1.jsonl"
tku "$TKS/s7.jsonl" sess-7
[ "$(tkf sess-7 3 4)" = "1237 1237" ] \
  || { echo "  ★ FAIL X7(b) session/subagent totals [$(tkf sess-7 3 4)], want [1237 1237]"; x7bad=1; }
# (c) a twelve-field line (written by the first-row formula) whose signature still matches the files is recomputed once,
#     and the rewritten line carries the formula tag, so the next unchanged frame keeps it
awk '$1=="T" && $2=="sess-7" {$3=777777; NF=12} {print}' "$TKF" > "$TKF.t" && mv "$TKF.t" "$TKF"
tku "$TKS/s7.jsonl" sess-7
[ "$(tkf sess-7 3)" = 1237 ] && [ "$(tkline sess-7 | tkfields)" = 13 ] && [ "$(tkf sess-7 13)" = tf2 ] \
  || { echo "  ★ FAIL X7(c) an old-formula twelve-field line was kept instead of recomputed: [$(tkline sess-7)]"; x7bad=1; }
awk '$1=="T" && $2=="sess-7" {$3=777777} {print}' "$TKF" > "$TKF.t" && mv "$TKF.t" "$TKF"
tku "$TKS/s7.jsonl" sess-7
[ "$(tkf sess-7 3)" = 777777 ] || { echo "  ★ FAIL X7(c) a current-formula line with an unchanged signature was recomputed: [$(tkline sess-7)]"; x7bad=1; }
[ ! -e "$TKF.lock" ] || { echo "  ★ FAIL X7 lock left behind"; x7bad=1; }
# (d) a main-transcript row whose count is not a number adds nothing and does not blank the rest: the per-id map must not
#     store it for the final sum (it would fail there and take the session total and reused down with it)
{ x7rows; printf '%s\n' '{"type":"assistant","message":{"id":"mC","usage":{"input_tokens":"5","output_tokens":3}}}' \
    '{"type":"assistant","message":{"id":"mA","usage":{"input_tokens":10,"output_tokens":[1]}}}'
  tksend toolu_x7; tkresult toolu_x7 "$TKRES"; } > "$TKS/s7d.jsonl"
tku "$TKS/s7d.jsonl" sess-7d
[ "$(tkf sess-7d 3)" = 1264 ] && [ "$(tkf sess-7d 11)" = 1 ] \
  || { echo "  ★ FAIL X7(d) non-numeric counts: [$(tkline sess-7d)], want session 1264 (1237 + 27) and reused 1"; x7bad=1; }
[ "$x7bad" -eq 0 ] && echo "  X7 per-id max (2 then 500 counts 500) in _sum_inout, main and agent totals; old twelve-field line recomputed once OK" || fail=1

echo "── CNT. AGENT COUNTS: agents_top = top-level agent-*.jsonl files; agents_gone = workers of ended runs with no top-level file"
cntbad=0
cntrow() {  # $1=label $2=agents_top $3=agents_gone [$4...=paths under the session directory; a trailing / makes a directory]
  local l=$1 t=$2 g=$3 p; shift 3
  tkreset; tksess cs
  for p; do case "$p" in */) mkdir -p "$TKS/cs/$p" ;; *) tkfile "cs/$p" ;; esac; done
  tku "$TKS/cs.jsonl" sess-cnt
  [ "$(tkf sess-cnt 9 10)" = "$t $g" ] || { echo "  ★ FAIL CNT $l: agents_top agents_gone [$(tkf sess-cnt 9 10)], want [$t $g] (line [$(tkline sess-cnt)])"; cntbad=1; }
}
cntrow "two Agent-tool agents" 2 0 "subagents/agent-$A1.jsonl" "subagents/agent-$A2.jsonl"
cntrow "the run has ended" 0 2 "subagents/workflows/$R1/agent-$W1.jsonl" "subagents/workflows/$R1/agent-$W2.jsonl" "workflows/$R1.json"
cntrow "the run has not ended" 0 0 "subagents/workflows/$R1/agent-$W1.jsonl"
cntrow "the worker was resumed once" 1 0 "subagents/workflows/$R1/agent-$W1.jsonl" "subagents/agent-$W1.jsonl" "workflows/$R1.json"
cntrow "no agent transcript" 0 0 "subagents/agent-$A1.meta.json" "subagents/workflows/$R1/journal.jsonl" "workflows/$R1.json"
cntrow "never dispatched" 0 0
cntrow "a directory named like a transcript" 1 0 "subagents/agent-$A1.jsonl" "subagents/agent-$A2.jsonl/"
cntrow "one run ended, another still running" 0 1 "subagents/workflows/$R1/agent-$W1.jsonl" "workflows/$R1.json" "subagents/workflows/$R2/agent-$W2.jsonl"
[ "$cntbad" -eq 0 ] && echo "  CNT 8 file layouts → agents_top / agents_gone as the table says OK" || fail=1

echo "── RU. REUSED: distinct tool_use_ids of successful SendMessage resumes or queued deliveries; the session total stays the base build's"
rubad=0; tkreset
rucase() {  # $1=label $2=expected reused → tokens_update on $RUF (written just before, never piped in: a pipeline subshell would lose rubad)
  local f="$TKS/ru.jsonl" b
  rm -f "$TKF"
  tku "$f" sess-ru
  [ "$(tkf sess-ru 11)" = "$2" ] || { echo "  ★ FAIL RU $1: reused [$(tkf sess-ru 11)], want [$2]"; rubad=1; }
  if [ "$SUBBASE_OK" = yes ]; then
    b=$( . "$WORK/base/lib/collect.sh"; _sum_inout < "$f" ); case "$b" in ''|*[!0-9]*) b=0 ;; esac
    [ "$(tkf sess-ru 3)" = "$b" ] || { echo "  ★ FAIL RU $1: session total [$(tkf sess-ru 3)], want the base build's [$b]"; rubad=1; }
  else echo "  ★ FAIL RU $1: the base build is unavailable, so the session total cannot be compared"; rubad=1; fi
  [ ! -s "$WORK/tku.err" ] || { echo "  ★ FAIL RU $1: stderr [$(head -c 200 "$WORK/tku.err")]"; rubad=1; }
}
RUF="$TKS/ru.jsonl"
{ tksess ru0; cat "$TKS/ru0.jsonl"; for i in 1 2 3; do tksend "toolu_r$i"; tkresult "toolu_r$i" "$TKRES"; done; } > "$RUF"; rucase "three resumes" 3
{ tksend toolu_d; tkresult toolu_d "$TKRES"; tkresult toolu_d "$TKRES"; } > "$RUF"; rucase "result line written twice" 1
{ tksend toolu_f; tkresult toolu_f '{"success":false,"message":"Resuming agent a012345","resumedAgentId":"a0123456789abcdef"}'; } > "$RUF"; rucase "success false" 0
{ tksend toolu_o; tkresult toolu_o '{"success":true,"message":"Message sent to session 4f1c"}'; } > "$RUF"; rucase "message to another session" 0
{ tksend toolu_q; tkresult toolu_q '{"success":true,"message":"Message queued for delivery to a0123456789abcdef at its next tool round."}'; } > "$RUF"
rucase "queued delivery" 1
{ printf '{"type":"assistant","message":{"id":"msg_ag","usage":{"input_tokens":3,"output_tokens":4},"content":[{"type":"tool_use","id":"toolu_a","name":"Agent","input":{}}]}}\n'
  tkresult toolu_a '{"success":true,"resumedAgentId":"a0123456789abcdef","status":"completed"}'; } > "$RUF"; rucase "Agent result with resumedAgentId" 0
{ printf '{"type":"assistant","message":{"id":"msg_ag2","usage":{"input_tokens":3,"output_tokens":4},"content":[{"type":"tool_use","id":"toolu_b","name":"Agent","input":{}}]}}\n'
  printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_b","content":"it said \"resumedAgentId\":\"a0123456789abcdef\" and Message queued for delivery to a01 at its next tool round."}]},"toolUseResult":{"status":"completed","content":[{"type":"text","text":"\"success\":true,\"resumedAgentId\":\"a0123456789abcdef\""}]}}'
} > "$RUF"; rucase "quoted strings in a tool result" 0
{ printf '%s\n' '[1,2]' '42' '"text"' 'null'
  printf '{"type":"assistant","message":{"id":"msg_nu","content":[{"type":"tool_use","id":"toolu_n","name":"SendMessage","input":{}}]}}\n'
  tkresult toolu_n "$TKRES"; } > "$RUF"; rucase "non-object JSON lines before a resume" 1
{ tkresult toolu_e "$TKRES"; tksend toolu_e; } > "$RUF"; rucase "result before its call" 0
{ tksend toolu_s; tkresult toolu_s '{"success":"true","resumedAgentId":"a0123456789abcdef"}'; } > "$RUF"; rucase "success is the string true" 0
{ tksend toolu_t; printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_x","content":"x"},{"type":"tool_result","tool_use_id":"toolu_t","content":"y"}]},"toolUseResult":{"success":true,"resumedAgentId":"a0123456789abcdef"}}'; } > "$RUF"
rucase "the call answered only in a second tool_result block" 0
# A line that is not JSON at all (a crash left it, or Claude Code is still writing the last line while the recompute reads
# the file) adds nothing and does not abort the pass: the resume still counts and the session total is the sum of the valid
# lines. The base build's _sum_inout aborts on such a line and blanks the total, so this row is held against the same
# transcript without its broken lines instead of against the base build.
{ tksess ru1; cat "$TKS/ru1.jsonl"; tksend toolu_j; tkresult toolu_j "$TKRES"
  printf '%s\n' '{"type":"assistant","message":{"id":"m_cut","usa'
  printf '{"type":"assistant","message":{"id":"msg_after","usage":{"input_tokens":40,"output_tokens":2}}}\n'
  printf '%s' '{"type":"user","message":{"role":"us'; } > "$RUF"
rm -f "$TKF"; tku "$RUF" sess-ru
ruvalid=$(grep -v '"m_cut","usa$' "$RUF" | sed '$d' | ( . "$SL/lib/collect.sh"; _sum_inout ))
[ "$(tkf sess-ru 3 11 | awk '{print $1, $9}')" = "$ruvalid 1" ] \
  || { echo "  ★ FAIL RU broken JSON lines: session total and reused [$(tkf sess-ru 3 11 | awk '{print $1, $9}')], want [$ruvalid 1] (the valid lines' total, one resume)"; rubad=1; }
[ ! -s "$WORK/tku.err" ] || { echo "  ★ FAIL RU broken JSON lines: stderr [$(head -c 200 "$WORK/tku.err")]"; rubad=1; }
[ "$rubad" -eq 0 ] && echo "  RU 12 transcripts: 3 / 1 / 0 / 0 / 1 / 0 / 0 / 1 / 0 / 0 / 0 / 1 reused as the rules say; session totals equal the base build's (the valid lines' total past broken JSON) OK" || fail=1

echo "── RU2. ORACLE: tokens_update agrees with tests/reuse-oracle.py on a text-free fixture reduced from a real transcript"
# tests/fixtures/reuse-bc3d1f98.jsonl keeps, per line of a real main transcript, only the line type, each content block's
# type / id / name / tool_use_id, and the scalar fields of toolUseResult, with every string replaced by "x" except a message
# that starts with "Resuming agent " or "Message queued for delivery to ". tests/reuse-oracle.py applies the spec's four
# conditions in Python, sharing nothing with lib/collect.sh. The fixture holds no repeated result line, so a second run
# appends one, which a count without the tool_use_id deduplication would add.
ru2bad=0; tkreset
RU2FX="$SL/tests/fixtures/reuse-bc3d1f98.jsonl"
ru2txt=$(jq -c '[paths | select(.[-1] == "text" or .[-1] == "input")] | length' "$RU2FX" 2>&1 | sort -u | tr '\n' ' ')
ru2cs=$(jq -c '[.. | objects | select(has("content") and (.content | type) == "string")] | length' "$RU2FX" 2>&1 | sort -u | tr '\n' ' ')
[ "$ru2txt" = "0 " ] && [ "$ru2cs" = "0 " ] || { echo "  ★ FAIL RU2 the fixture carries text, input or a content string: [$ru2txt] [$ru2cs]"; ru2bad=1; }
ru2o=$(python3 "$SL/tests/reuse-oracle.py" "$RU2FX")
tku "$RU2FX" sess-oracle
[ "$ru2o" = 29 ] || { echo "  ★ FAIL RU2 the oracle counts [$ru2o] on the fixture, want the 29 counted when it was reduced"; ru2bad=1; }
[ "$(tkf sess-oracle 11)" = "$ru2o" ] || { echo "  ★ FAIL RU2 tokens_update reused [$(tkf sess-oracle 11)], the oracle [$ru2o]"; ru2bad=1; }
{ cat "$RU2FX"; jq -c 'select(.type == "user" and (.toolUseResult.resumedAgentId? | type) == "string")' "$RU2FX" | head -n 1; } > "$TKS/ru2dup.jsonl"
ru2od=$(python3 "$SL/tests/reuse-oracle.py" "$TKS/ru2dup.jsonl")
tku "$TKS/ru2dup.jsonl" sess-oracle2
[ "$ru2od" = "$ru2o" ] && [ "$(tkf sess-oracle2 11)" = "$ru2od" ] \
  || { echo "  ★ FAIL RU2 with one result line repeated: tokens_update [$(tkf sess-oracle2 11)], the oracle [$ru2od], want both [$ru2o]"; ru2bad=1; }
[ "$ru2bad" -eq 0 ] && echo "  RU2 fixture text-free; oracle 29 = tokens_update 29, also with a repeated result line OK" || fail=1
tkreset

echo "── Y. BURN: rate-limit burn-projection alarm — two-point slope from persisted P samples, ↘<ttl>, yellow>30m/red≤30m, sensitivity, gates, retention"
SLC="$FAKE_HOME/.claude/sl-ratelimit-cache"
NOWB=$(jq -n 'now|floor')
# brun: seed exactly ONE old sample, then report cur_used → render (raw, colours kept). rsj pins ctx=5% + five_hour-only.
brun() {  # $1=reset_epoch $2=old_ts $3=old_used $4=cur_used $5=sid → rendered line
  printf 'P %s %s %s\n' "$1" "$2" "$3" > "$SLC"
  run 200 "$(rsj "$4" "$1" "${5:-sBurn}")"
}
brunV() { # $1=variant-dir $2=reset $3=old_ts $4=old_used $5=cur_used $6=sid → render under a BURN_SENS-overridden copy
  local vd=$1; shift
  printf 'P %s %s %s\n' "$1" "$2" "$3" > "$SLC"
  printf '%s' "$(rsj "$4" "$1" "${5:-sBurnV}")" | env COLUMNS=200 HOME="$FAKE_HOME" bash "$WORK/$vd/statusline-command.sh"
}
hasarrow() { python3 -c 'import sys; print("yes" if "↘" in sys.stdin.buffer.read().decode("utf-8","replace") else "no")'; }
bcode() { python3 -c 'import sys,re
m=re.search("\x1b\\[([0-9;]*)m↘", sys.stdin.buffer.read().decode("utf-8","replace")); print(m.group(1) if m else "")'; }
rcode() { python3 -c 'import sys,re
ms=re.findall("\x1b\\[([0-9;]*)m[0-9]+%", sys.stdin.buffer.read().decode("utf-8","replace")); print(ms[-1] if ms else "")'; }
# BURN_SENS variant scripts (mirror the F/T6 copy-and-sed pattern)
mkdir -p "$WORK/bcons/lib" && cp "$SL"/lib/*.sh "$WORK/bcons/lib/"
sed 's/^BURN_SENS="balanced"/BURN_SENS="conservative"/' "$SL/statusline-command.sh" > "$WORK/bcons/statusline-command.sh"
mkdir -p "$WORK/bsens/lib" && cp "$SL"/lib/*.sh "$WORK/bsens/lib/"
sed 's/^BURN_SENS="balanced"/BURN_SENS="sensitive"/' "$SL/statusline-command.sh" > "$WORK/bsens/statusline-command.sh"

# Y1 two-point slope → seconds-to-exhaust: used 33→58 over 1h ⇒ slope 25%/h, remaining 42% ⇒ tte=42·3600/25=6048s=1H40m (task 3.2)
y1=$(brun $((NOWB+9000)) $((NOWB-3600)) 33 58 sTTE | strip)
case "$y1" in *"↘1H40m"*|*"↘1H39m"*|*"↘1H41m"*) echo "  Y1 two-point slope → ↘1H40m (tte = remaining·Δt/Δused) OK" ;;
  *) echo "  ★ FAIL Y1 expected ↘1H40m: [$y1]"; fail=1 ;; esac

# Y2 colour thresholds + capture YREF/RREF: align the rate colour to the burn colour so we pin yellow/red without theme constants (task 3.4)
yref=$(brun $((NOWB+9000)) $((NOWB-600)) 30 40 sYel)   # cur40→rate remaining60=YELLOW; tte=60·600/10=3600s=60m (>30m)=YELLOW
rref=$(brun $((NOWB+9000)) $((NOWB-600)) 70 80 sRed)   # cur80→rate remaining20=RED;    tte=20·600/10=1200s=20m (≤30m)=RED
YREF=$(printf '%s' "$yref" | bcode); RATEY=$(printf '%s' "$yref" | rcode)
RREF=$(printf '%s' "$rref" | bcode); RATER=$(printf '%s' "$rref" | rcode)
ybad=0
[ "$(printf '%s' "$yref" | hasarrow)" = yes ] || { echo "  ★ FAIL Y2 >30m scenario hid the alarm"; ybad=1; }
[ "$(printf '%s' "$rref" | hasarrow)" = yes ] || { echo "  ★ FAIL Y2 ≤30m scenario hid the alarm"; ybad=1; }
{ [ -n "$YREF" ] && [ "$YREF" = "$RATEY" ]; } || { echo "  ★ FAIL Y2 >30m burn not yellow (burn=$YREF rate=$RATEY)"; ybad=1; }
{ [ -n "$RREF" ] && [ "$RREF" = "$RATER" ]; } || { echo "  ★ FAIL Y2 ≤30m burn not red (burn=$RREF rate=$RATER)"; ybad=1; }
[ "$YREF" != "$RREF" ] || { echo "  ★ FAIL Y2 yellow/red colour identical ($YREF)"; ybad=1; }
[ "$ybad" -eq 0 ] && echo "  Y2 >30m yellow / ≤30m red (burn colour = same-tier rate colour) OK" || fail=1

# Y3 exact 30m/31m boundary (spec example): dp large + Δt large so %d truncation absorbs ≤2s clock skew (task 3.4)
y3a=$(brun $((NOWB+9000)) $((NOWB-4200)) 0 70 s30)    # rem30, tte=30·4200/70=1800s=30m → red, text ↘30m
y3b=$(brun $((NOWB+9000)) $((NOWB-4140)) 0 69 s31)    # rem31, tte=31·4140/69=1860s=31m → yellow, text ↘31m
y3bad=0
case "$(printf '%s' "$y3a" | strip)" in *"↘30m"*) ;; *) echo "  ★ FAIL Y3 expected ↘30m: [$(printf '%s' "$y3a" | strip)]"; y3bad=1 ;; esac
case "$(printf '%s' "$y3b" | strip)" in *"↘31m"*) ;; *) echo "  ★ FAIL Y3 expected ↘31m: [$(printf '%s' "$y3b" | strip)]"; y3bad=1 ;; esac
[ "$(printf '%s' "$y3a" | bcode)" = "$RREF" ] || { echo "  ★ FAIL Y3 30m not red"; y3bad=1; }
[ "$(printf '%s' "$y3b" | bcode)" = "$YREF" ] || { echo "  ★ FAIL Y3 31m not yellow"; y3bad=1; }
[ "$y3bad" -eq 0 ] && echo "  Y3 boundary ↘30m red / ↘31m yellow OK" || fail=1

# Y4 end-to-end result matrix (balanced default), 6 rows → hidden / yellow / red (task 3.7)
mbad=0
mrow() { # $1=label $2=reset $3=old_ts $4=old_u $5=cur_u $6=want(hidden|yellow|red)
  local o a; o=$(brun "$2" "$3" "$4" "$5" "mx$1"); a=$(printf '%s' "$o" | hasarrow)
  if [ "$6" = hidden ]; then
    [ "$a" = no ] || { echo "  ★ FAIL Y4[$1] expected hidden, got [$(printf '%s' "$o" | strip)]"; mbad=1; }
  else
    [ "$a" = yes ] || { echo "  ★ FAIL Y4[$1] expected $6 shown, got hidden"; mbad=1; return; }
    local c; c=$(printf '%s' "$o" | bcode)
    if [ "$6" = yellow ]; then [ "$c" = "$YREF" ] || { echo "  ★ FAIL Y4[$1] not yellow (code=$c)"; mbad=1; }
    else [ "$c" = "$RREF" ] || { echo "  ★ FAIL Y4[$1] not red (code=$c)"; mbad=1; }; fi
  fi
}
mrow 1 $((NOWB+7800)) $((NOWB-3600))  8 10 hidden   # 90% rem, slow burn, exhaust ~45h ≫ 2H10m reset → before-reset gate fails
mrow 2 $((NOWB+1800)) $((NOWB-3600)) 40 50 hidden   # 50% rem, tte 5h ≫ 30m reset → hidden
mrow 3 $((NOWB+7200)) $((NOWB-3600)) 70 70 hidden   # flat (slope 0) → slope gate fails
mrow 4 $((NOWB+7800)) $((NOWB-3600)) 33 58 yellow   # 42% rem, tte 1H40m < reset, within balanced ceiling, >30m → yellow
mrow 5 $((NOWB+7200)) $((NOWB-600))  70 80 red      # 20% rem, tte 20m ≤30m → red
mrow 6 $((NOWB+7200)) $((NOWB-60))    6 10 red      # 90% rem but bursting, tte ~22m ≤30m → red
[ "$mbad" -eq 0 ] && echo "  Y4 end-to-end matrix (hidden×3 / yellow / red×2) OK" || fail=1

# Y5 configurable sensitivity knob: same projection, three levels differ (task 3.6)
sbad=0
c60=$(brunV bcons $((NOWB+9000))  $((NOWB-600))  30 40 | hasarrow)   # 60m: conservative (≤30m) → hidden
b60=$(brun        $((NOWB+9000))  $((NOWB-600))  30 40 | hasarrow)   # 60m: balanced default → shown
s60=$(brunV bsens $((NOWB+9000))  $((NOWB-600))  30 40 | hasarrow)   # 60m: sensitive → shown
b120=$(brun        $((NOWB+14400)) $((NOWB-1200)) 30 40 | hasarrow)  # 120m: balanced (>~90m+) → hidden
s120=$(brunV bsens $((NOWB+14400)) $((NOWB-1200)) 30 40 | hasarrow)  # 120m: sensitive (before reset) → shown
c25=$(brunV bcons $((NOWB+9000))  $((NOWB-750))  70 80 | hasarrow)   # 25m: conservative (≤30m) → shown
[ "$c60" = no ]  || { echo "  ★ FAIL Y5 conservative 60m should hide"; sbad=1; }
[ "$b60" = yes ] || { echo "  ★ FAIL Y5 balanced 60m should show"; sbad=1; }
[ "$s60" = yes ] || { echo "  ★ FAIL Y5 sensitive 60m should show"; sbad=1; }
[ "$b120" = no ] || { echo "  ★ FAIL Y5 balanced 120m should hide"; sbad=1; }
[ "$s120" = yes ] || { echo "  ★ FAIL Y5 sensitive 120m should show"; sbad=1; }
[ "$c25" = yes ] || { echo "  ★ FAIL Y5 conservative 25m should show"; sbad=1; }
[ "$sbad" -eq 0 ] && echo "  Y5 conservative/balanced/sensitive gate the same projection differently OK" || fail=1

# Y6 depletion-only direction: a rising remaining budget (slope<0) emits no glyph at all (task 3.5)
case "$(brun $((NOWB+9000)) $((NOWB-1800)) 50 40 sDep | strip)" in
  *↘*|*↗*) echo "  ★ FAIL Y6 falling/rising emitted an indicator"; fail=1 ;;
  *) echo "  Y6 rising remaining (slope<0) → no ↘/↗ glyph OK" ;;
esac

# Y7 insufficient samples: only the current frame's own sample (no seed) → <2 in-horizon → no slope, no alarm (task 3.2)
rm -f "$SLC"
case "$(run 200 "$(rsj 58 "$((NOWB+9000))" sOne)" | strip)" in
  *↘*) echo "  ★ FAIL Y7 single sample produced an alarm"; fail=1 ;;
  *) echo "  Y7 <2 in-horizon samples → no alarm OK" ;; esac

# Y8 bounded retention: 9 frames each append one sample → window capped at 5 P-lines (task 3.1)
rm -f "$SLC"; RB=$((NOWB+9000))
for i in 1 2 3 4 5 6 7 8 9; do run 200 "$(rsj $((10+i)) "$RB" sRet)" >/dev/null; done
pc=$(grep -c "^P $RB " "$SLC" 2>/dev/null); pc=${pc:-0}
[ "$pc" -eq 5 ] && echo "  Y8 9 frames → series bounded to 5 samples/window OK" || { echo "  ★ FAIL Y8 expected 5 P-lines, got $pc"; fail=1; }

# Y9 expired-window pruning: a sample whose resets_at ≤ now is dropped on rewrite; the live window's sample survives (task 3.1)
PASTR=$((NOWB-100)); RL=$((NOWB+9000))
printf 'P %s %s 50\nP %s %s 60\n' "$PASTR" "$((NOWB-200))" "$RL" "$((NOWB-50))" > "$SLC"
run 200 "$(rsj 30 "$RL" sPrune)" >/dev/null
c9=$(cat "$SLC" 2>/dev/null); y9bad=0
case "$c9" in *"P $PASTR "*) echo "  ★ FAIL Y9 expired-window sample not pruned: [$c9]"; y9bad=1 ;; esac
case "$c9" in *"P $RL "*) ;; *) echo "  ★ FAIL Y9 live-window sample wrongly dropped: [$c9]"; y9bad=1 ;; esac
[ "$y9bad" -eq 0 ] && echo "  Y9 expired-window samples pruned, live kept OK" || fail=1

# Y10 sampled quantity is the freshest-observation authority, not the stale session report (task 3.1)
RA=$((NOWB+9000)); OLDA=$((NOWB-5000)); RECA=$((NOWB-100))
printf "S sRec %s %s 75 %s - - -\nS $(sidof sOldF) %s %s 40 %s - - -\nW5 %s 75 %s\n" "$RECA" "$RA" "$RECA" "$OLDA" "$RA" "$OLDA" "$RA" "$RECA" > "$SLC"
run 200 "$(rsj 40 "$RA" sOldF)" >/dev/null   # a stale carried observation reports 40 but adopts 75, so the sample records 75
case "$(grep "^P $RA " "$SLC")" in
  *" 75") echo "  Y10 sample records reconciled authority (75), not frozen report (40) OK" ;;
  *" 40") echo "  ★ FAIL Y10 sample recorded the stale report 40"; fail=1 ;;
  *) echo "  ★ FAIL Y10 no/odd P sample: [$(grep "^P $RA " "$SLC")]"; fail=1 ;; esac

# Y11 the alarm is width-bounded like every other left segment — burn-active frame stays single-line, never overflows (task 3.3)
printf 'P %s %s 33\n' "$((NOWB+9000))" "$((NOWB-3600))" > "$SLC"
JBW=$(rsj 58 "$((NOWB+9000))" sBW); wbad=0
for cols in 60 90 120 160; do
  o=$(printf '%s' "$JBW" | env COLUMNS="$cols" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh")
  nl=$(printf '%s' "$o" | grep -c ''); w=$(printf '%s' "$o" | vw)
  [ "$nl" -eq 1 ]                 || { echo "  ★ FAIL Y11 C=$cols not single line: $nl"; wbad=1; }
  [ "$w" -le $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL Y11 C=$cols overflow width=$w > $((cols-EDGE_PAD))"; wbad=1; }
done
[ "$wbad" -eq 0 ] && echo "  Y11 burn-active frame single-line + width-bounded 60..160 OK" || fail=1

# Y12 minimum-Δt gate (dt>=60, inclusive): a sub-minute render burst with a used% jump must NOT project a false alarm; a genuine
# 60s interval still alarms. brun's appended sample is at ~now, so dt = now - old_ts. (Y4 row 6's dt≈60 red alarm pins the inclusive boundary.)
y12bad=0
y12a=$(brun $((NOWB+9000)) $((NOWB-2))  40 70 sBurst | hasarrow)   # dt≈2s burst, used 40→70 — without the gate this falsely projects ↘
[ "$y12a" = no ]  || { echo "  ★ FAIL Y12 sub-minute burst (dt<60) emitted a false alarm"; y12bad=1; }
y12b=$(brun $((NOWB+9000)) $((NOWB-60)) 50 80 sEx60 | hasarrow)    # dt≈60s genuine interval, exhaust before reset → still shown (inclusive 60)
[ "$y12b" = yes ] || { echo "  ★ FAIL Y12 dt=60 genuine interval wrongly suppressed"; y12bad=1; }
[ "$y12bad" -eq 0 ] && echo "  Y12 dt>=60 gate: sub-minute burst hidden, genuine 60s shown OK" || fail=1
rm -f "$SLC" "$TKC" "$TKC".* 2>/dev/null; rm -rf "$TKC".lock 2>/dev/null

echo "── Z. ADAPTIVE-LAYOUT: fixed 14-step sacrifice order — width invariant, segment forms/priority, monotonic drop order, shrink-before-drop, core always remains"
# Full-set fixture on the hermetic GREPO (deterministic git segment: branch "grepo"/basename, no dirty/diffstat) so the degrade widths
# don't flake on this checkout's working tree. ctx=42% (bar present), worktree, both quotas, last-msg, long session name all populated.
JZ=$(jq -cn --arg cwd "$GREPO" --arg proj "$GREPO" --arg tp "$TP" '
  { workspace:{current_dir:$cwd, project_dir:$proj}, model:{display_name:"Opus 4.8 (1M context)"},
    context_window:{used_percentage:42}, worktree:{name:"wt1"},
    rate_limits:{ five_hour:{used_percentage:40, resets_at:(now+9000|floor)},
                  seven_day:{used_percentage:86, resets_at:(now+108000|floor)} },
    effort:{level:"high"}, session_id:"sl-selftest", transcript_path:$tp,
    session_name:"Consolidate statusline from two rows to one" }')
barcells() { python3 -c 'import sys; print(sys.stdin.buffer.read().decode("utf-8","replace").count("48;2"))'; }   # ctx bar = 12 bg cells

# Z1 (task 4.1) Drawable-width invariant + width-tiered: sweep many COLUMNS (incl. 1-2 col pathological) → always single line, width ≤ edge.
echo "── Z1. drawable-width invariant: every width emits ONE line ≤ term_cols-EDGE_PAD, no wrap (J/P/M method over the full degrade range)"
# Sweep down to cols=EDGE_PAD+1 (drawable width 1), the smallest POSITIVE drawable width — the strict width≤edge invariant. The
# pathological cols≤EDGE_PAD case (drawable width ≤0, where any glyph overflows) is the degraded "as far as drawable allows" fallback,
# asserted no-crash/single-line in Z5 and test R, not against an impossible ≤0 width bound.
z1bad=0
for cols in 200 160 140 130 120 110 100 90 80 70 60 50 40 30 24 20 17 10 5 $((EDGE_PAD+1)); do
  o=$(run "$cols" "$JZ"); nl=$(printf '%s' "$o" | grep -c ''); w=$(printf '%s' "$o" | vw)
  [ "$nl" -eq 1 ]                 || { echo "  ★ FAIL Z1 C=$cols not single line: $nl"; z1bad=1; }
  [ "$w" -le $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL Z1 C=$cols overflow width=$w > $((cols-EDGE_PAD))"; z1bad=1; }
done
[ "$z1bad" -eq 0 ] && echo "  Z1 200..$((EDGE_PAD+1)) cols: single line, never exceeds drawable width OK" || fail=1

# Z2 (task 4.2) Per-segment forms: model compacts "Opus 4.8(1M)"→"Opus", ctx bar collapses to plain N%, 5h collapses to remaining% only.
echo "── Z2. per-segment compact forms: model→Opus, ctx bar→plain N%, 5h→remaining% (compact preferred over drop)"
z2bad=0
z2full=$(run 200 "$JZ"); z2fp=$(printf '%s' "$z2full" | nocol)
[ "$(printf '%s' "$z2full" | barcells)" -eq 12 ] || { echo "  ★ FAIL Z2 wide: ctx bar (12 cells) absent"; z2bad=1; }
case "$z2fp" in *"Opus 4.8(1M)"*) ;; *) echo "  ★ FAIL Z2 wide: full model name absent"; z2bad=1 ;; esac
z2c=$(run 86 "$JZ"); z2cp=$(printf '%s' "$z2c" | nocol)
[ "$(printf '%s' "$z2c" | barcells)" -eq 0 ] || { echo "  ★ FAIL Z2 mid: ctx bar not collapsed to plain N%"; z2bad=1; }
case "$z2cp" in *"42%"*) ;; *) echo "  ★ FAIL Z2 mid: ctx % lost"; z2bad=1 ;; esac
z2m=$(run 46 "$JZ" | nocol)
case "$z2m" in *"grepo │ Opus │"*) ;; *) echo "  ★ FAIL Z2 model not compacted to 'Opus': [$z2m]"; z2bad=1 ;; esac
case "$z2m" in *"Opus 4.8"*) echo "  ★ FAIL Z2 model still in full form at C=46: [$z2m]"; z2bad=1 ;; esac
z2q=$(run 30 "$JZ" | nocol)   # 5h collapsed to remaining% only (countdown "2H..m" dropped)
case "$z2q" in *"2H"*m*) echo "  ★ FAIL Z2 5h countdown not dropped at C=30: [$z2q]"; z2bad=1 ;; esac
case "$z2q" in *"60%"*) ;; *) echo "  ★ FAIL Z2 5h remaining% lost at C=30: [$z2q]"; z2bad=1 ;; esac
[ "$z2bad" -eq 0 ] && echo "  Z2 model/ctx/5h compact forms render at their tiers OK" || fail=1

# Z3 (task 4.3) Fixed sacrifice order: as width decreases, segments disappear/compact in the exact 14-step order; the visible set is monotonic.
echo "── Z3. fixed sacrifice order: diffstat→worktree→ctx→git→last-msg→7d→model→5h-compact (11, 12: nothing), monotonic"
z3bad=0
has() { case "$1" in *"$2"*) echo y ;; *) echo n ;; esac; }   # $1=plain line $2=needle → y/n
# The widths sit mid-way between the steps' thresholds for JZ, whose session_name takes no width (there is no session segment).
p200=$(run 200 "$JZ" | nocol); p130=$(run 86 "$JZ" | nocol); p120=$(run 78 "$JZ" | nocol)
p110=$(run 68 "$JZ" | nocol); p95=$(run 58 "$JZ" | nocol);  p80=$(run 40 "$JZ" | nocol)
# step 2/3: diffstat present full, gone by 86; worktree present full, gone by 86
[ "$(has "$p200" "[wt:wt1]")" = y ] || { echo "  ★ FAIL Z3 worktree absent at full width"; z3bad=1; }
[ "$(has "$p130" "[wt:wt1]")" = n ] || { echo "  ★ FAIL Z3 worktree not dropped by C=86 (step 3)"; z3bad=1; }
# step 4: ctx bar present full, collapsed by 86 (checked in Z2); step 5: git "main" gone by 78 but last-msg still there
[ "$(has "$p130" " main")" = y ] || { echo "  ★ FAIL Z3 git not present at C=86"; z3bad=1; }
[ "$(has "$p120" " main")" = n ] || { echo "  ★ FAIL Z3 git not dropped by C=78 (step 5)"; z3bad=1; }
[ "$(has "$p120" "19:38")" = y ] || { echo "  ★ FAIL Z3 last-msg dropped too early (before git): order violated at C=78"; z3bad=1; }
# step 6: last-msg gone by 68; step 7: 7d "1D" gone by 58
[ "$(has "$p110" "19:38")" = n ] || { echo "  ★ FAIL Z3 last-msg not dropped by C=68 (step 6)"; z3bad=1; }
[ "$(has "$p110" "1D")" = y ]    || { echo "  ★ FAIL Z3 7d dropped before last-msg: order violated at C=68"; z3bad=1; }
[ "$(has "$p95"  "1D")" = n ]    || { echo "  ★ FAIL Z3 7d quota not dropped by C=58 (step 7)"; z3bad=1; }
[ "$(has "$p95" "Opus 4.8")" = y ] || { echo "  ★ FAIL Z3 model compacted before the 7d quota dropped: order violated at C=58"; z3bad=1; }
# step 10: model fully gone by 40 (compact step 9 verified in Z2)
[ "$(has "$p80" "Opus")" = n ]   || { echo "  ★ FAIL Z3 model not dropped by C=40 (step 10)"; z3bad=1; }
[ "$z3bad" -eq 0 ] && echo "  Z3 segments vanish/compact in the fixed 14-step order, monotonically OK" || fail=1

# Z4 Steps 11 and 12 find nothing: they truncated and dropped the session segment, which no longer exists (change
# drop-session-segment). JXLONG carries a session name far wider than the right half; at every width from 200 down to 20 no part of
# it is on the line and nothing on the right is cut with …, so the right half only ever loses whole segments.
echo "── Z4. steps 11 and 12 find nothing: a long session name never reaches the line and the right half is never … -truncated"
z4bad=0
for cols in $(seq 200 -5 20); do
  z4=$(run "$cols" "$JXLONG" | nocol)
  case "$z4" in *"very very"*|*"truncation"*) echo "  ★ FAIL Z4 C=$cols part of the session name is on the line: [$z4]"; z4bad=1 ;; esac
  case "$z4" in *"…"*) echo "  ★ FAIL Z4 C=$cols something was … -truncated: [$z4]"; z4bad=1 ;; esac
done
[ "$z4bad" -eq 0 ] && echo "  Z4 200..20: no session name, no … on the line OK" || fail=1

# Z5 (task 4.5) Core always remains: at the narrowest widths (incl. 1-2 col, perl present and absent) path basename + ctx% survive, single line.
echo "── Z5. core always remains: path basename + ctx% kept at the narrowest widths (1-2 col pathological), single line, no crash"
z5bad=0
for cols in 20 17 10; do   # core "grepo 42%" tier: both the path (head-truncated as needed) and the ctx% must be present
  o=$(run "$cols" "$JZ"); pl=$(printf '%s' "$o" | nocol); nl=$(printf '%s' "$o" | grep -c ''); w=$(printf '%s' "$o" | vw)
  [ "$nl" -eq 1 ]                 || { echo "  ★ FAIL Z5 C=$cols not single line"; z5bad=1; }
  [ "$w" -le $((cols-EDGE_PAD)) ] || { echo "  ★ FAIL Z5 C=$cols overflow width=$w"; z5bad=1; }
  case "$pl" in *"42%"*) ;; *) echo "  ★ FAIL Z5 C=$cols ctx% removed from core: [$pl]"; z5bad=1 ;; esac
  case "$pl" in g*) ;; *) echo "  ★ FAIL Z5 C=$cols path basename head not retained: [$pl]"; z5bad=1 ;; esac   # path basename head ("g…")
done
# 1-2 col pathological + perl absent (reuse the failing perl stub at $WORK/bin/perl planted by test M): no crash, single line, clean stderr
for cols in 1 2; do
  err=$(printf '%s' "$JZ" | env PATH="$WORK/bin:$PATH" COLUMNS="$cols" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" 2>&1 >/dev/null)
  o=$(printf '%s' "$JZ" | env PATH="$WORK/bin:$PATH" COLUMNS="$cols" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" 2>/dev/null)
  [ -z "$err" ]                              || { echo "  ★ FAIL Z5 C=$cols (perl absent) stderr noise: [$err]"; z5bad=1; }
  [ "$(printf '%s' "$o" | grep -c '')" -eq 1 ] || { echo "  ★ FAIL Z5 C=$cols (perl absent) not single line"; z5bad=1; }
done
[ "$z5bad" -eq 0 ] && echo "  Z5 core (path basename + ctx%) survives 20..1 cols, perl present/absent, single line OK" || fail=1

# CLK (PATH_CLICK) The statusline cannot make its own path clickable — CC re-renders the line through its own style model
# and drops OSC 8 hyperlinks (measured: zero OSC 8 bytes reach the terminal, FORCE_HYPERLINK included). So the terminal
# does the opening and the statusline only publishes what the terminal cannot see: this pane's working directory, keyed by
# the claude pid (CC's children have no controlling terminal, so the tty is unknowable on this side; $PPID is claude).
echo "── CLK. PATH_CLICK: publish claude-pid → cwd for the terminal-side opener, reap dead panes, opener guards"
cbad=0
CWDMAP="$FAKE_HOME/.claude/sl-cwd"
OPENER="$SL/scripts/open-pane-dir.sh"
rm -rf "$CWDMAP"
run 140 "$J" >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -d "$CWDMAP" ] && [ -n "$(ls -A "$CWDMAP" 2>/dev/null)" ] && break; sleep 0.2; done   # detached job
pub=$(ls -A "$CWDMAP" 2>/dev/null | grep '^[0-9][0-9]*$' | head -1)
if [ -z "$pub" ]; then echo "  ★ FAIL CLK nothing published"; cbad=1; else
  case $pub in ''|*[!0-9]*) echo "  ★ FAIL CLK record not keyed by pid: [$pub]"; cbad=1 ;; esac
  [ "$(cat "$CWDMAP/$pub" 2>/dev/null)" = "$SL" ] || { echo "  ★ FAIL CLK published dir [$(cat "$CWDMAP/$pub" 2>/dev/null)] != [$SL]"; cbad=1; }
  # the map leaks directory paths of every open pane → must not be world-readable
  perm=$(stat -f '%Lp' "$CWDMAP" 2>/dev/null); [ "$perm" = "700" ] || { echo "  ★ FAIL CLK dir mode $perm != 700"; cbad=1; }
  perm=$(stat -f '%Lp' "$CWDMAP/$pub" 2>/dev/null); [ "$perm" = "600" ] || { echo "  ★ FAIL CLK file mode $perm != 600"; cbad=1; }
fi
# a pane that is gone must not leave its directory behind forever (pid 1 is alive and must survive; a free high pid must not)
deadpid=$(( 99000 + RANDOM % 900 )); while kill -0 "$deadpid" 2>/dev/null; do deadpid=$((deadpid+1)); done
# the frame hands its own time to the job: the first sweep leaves it in .sweep
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$CWDMAP/.sweep" ] && break; sleep 0.2; done
clkst=$(cat "$CWDMAP/.sweep" 2>/dev/null); clkage=$(( $(date +%s) - ${clkst:-0} ))
[ "$clkage" -ge 0 ] && [ "$clkage" -le 30 ] || { echo "  ★ FAIL CLK-SW0 a rendered frame left no sweep stamp with its time: [$clkst]"; cbad=1; }
echo /tmp > "$CWDMAP/$deadpid"; echo /tmp > "$CWDMAP/1"; echo /tmp > "$CWDMAP/not-a-pid"
rm -f "$CWDMAP/.sweep"   # otherwise the second frame falls inside the 60 s limit
run 140 "$J" >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$CWDMAP/$deadpid" ] || break; sleep 0.2; done
[ -f "$CWDMAP/$deadpid" ] && { echo "  ★ FAIL CLK dead pane record not reaped"; cbad=1; }
[ -f "$CWDMAP/1" ]       || { echo "  ★ FAIL CLK live pid record wrongly reaped"; cbad=1; }
[ -f "$CWDMAP/not-a-pid" ] || { echo "  ★ FAIL CLK non-pid file wrongly removed"; cbad=1; }
# PATH_CLICK=false publishes nothing at all
mkdir -p "$WORK/noclick/lib" && cp "$SL"/lib/*.sh "$WORK/noclick/lib/"
sed 's/^PATH_CLICK=true/PATH_CLICK=false/' "$SL/statusline-command.sh" > "$WORK/noclick/statusline-command.sh"
rm -rf "$CWDMAP"
printf '%s' "$J" | env COLUMNS=140 HOME="$FAKE_HOME" bash "$WORK/noclick/statusline-command.sh" >/dev/null
sleep 0.6
[ -d "$CWDMAP" ] && { echo "  ★ FAIL CLK PATH_CLICK=false still published"; cbad=1; }
# opener guards: a tty string that is not a plain device name must be rejected before it reaches ps, and an unknown
# pane must fail cleanly rather than open something arbitrary. SL_OPEN_NOTIFY=0 keeps these paths silent.
out=$(SL_OPEN_NOTIFY=0 HOME="$FAKE_HOME" bash "$OPENER" '/dev/../etc/passwd' 2>&1); rc=$?
[ "$rc" -eq 1 ] && case "$out" in *"unexpected tty"*) ;; *) echo "  ★ FAIL CLK traversal tty not rejected: [$out]"; cbad=1 ;; esac
[ "$rc" -eq 1 ] || { echo "  ★ FAIL CLK traversal tty exit=$rc"; cbad=1; }
out=$(SL_OPEN_NOTIFY=0 HOME="$FAKE_HOME" bash "$OPENER" /dev/ttys999 2>&1); rc=$?
[ "$rc" -eq 1 ] || { echo "  ★ FAIL CLK unknown pane should fail, exit=$rc"; cbad=1; }
# notification text is data, never AppleScript source: a quote in a directory name or tty string must not end the string
# and run the rest. SL_OPEN_OSASCRIPT points the notification at a stub that only records its arguments, so the suite stays
# silent. The payload's injected command touches a marker, and its (item 2 of {1}) raises before any notification shows.
CLKSTUB="$WORK/clk-osascript"; CLKARGS="$WORK/clk-osascript.args"; CLKPWN="$WORK/clk-pwned"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s"\n' "$CLKARGS" > "$CLKSTUB"; chmod +x "$CLKSTUB"
clkp="x\" & (do shell script \"touch $CLKPWN\") & (item 2 of {1}) & \""
SL_OPEN_OSASCRIPT="$CLKSTUB" HOME="$FAKE_HOME" bash "$OPENER" "$clkp" >/dev/null 2>&1
[ -e "$CLKPWN" ] && { echo "  ★ FAIL CLK notification text ran as AppleScript (injected command executed)"; cbad=1; }
grep -qF "unexpected tty: $clkp" "$CLKARGS" 2>/dev/null \
  || { echo "  ★ FAIL CLK notification did not receive the message as a plain argument"; cbad=1; }
grep -A1 -x -e '-e' "$CLKARGS" 2>/dev/null | grep -qF 'do shell script' \
  && { echo "  ★ FAIL CLK the message was spliced into the AppleScript source"; cbad=1; }
swfail=0
sweep_cases CLK-SW cwd
# a records directory that is a link to a directory: published and swept on every frame, the stamp neither read nor written
for v in fresh none; do
  swsetup cwd; rmdir_t="$SWH/elsewhere"; mv "$SWDIR" "$rmdir_t"; ln -s "$rmdir_t" "$SWDIR"
  [ "$v" = none ] || echo $((SWNOW-10)) > "$rmdir_t/.sweep"
  swjob cwd $SWNOW >/dev/null; swswept "CLK-SW10 linked dir, stamp $v" 1; swmine "CLK-SW10 $v" cwd
  echo old > "$SWDIR/$SWDEAD"; swjob cwd $((SWNOW+1)) >/dev/null; swswept "CLK-SW10 linked dir, stamp $v, next frame" 2
  if [ "$v" = none ]; then [ ! -e "$rmdir_t/.sweep" ] || swbad "CLK-SW10 a stamp was created through the link"
  else [ "$(cat "$rmdir_t/.sweep")" = $((SWNOW-10)) ] || swbad "CLK-SW10 the stamp behind the link was changed"; fi
done
# a records link that leads to no directory (dangling, to a file): nothing published, nothing listed, link left as it is
for v in dangling file; do
  swsetup cwd; rm -rf "$SWDIR"; [ "$v" = dangling ] || echo keep > "$SWH/$v"; ln -s "$SWH/$v" "$SWDIR"
  swjob cwd $SWNOW >/dev/null
  [ "$(swlistings)" = 0 ] && [ -L "$SWDIR" ] && [ "$(readlink "$SWDIR")" = "$SWH/$v" ] || swbad "CLK-SW11 $v link: listed or changed"
  if [ "$v" = file ]; then [ "$(cat "$SWH/$v")" = keep ] || swbad "CLK-SW11 the link's file was changed"
  else [ ! -e "$SWH/$v" ] || swbad "CLK-SW11 the dangling link's target was created"; fi
done
[ "$swfail" -eq 0 ] && echo "  CLK-SW sweep at most once per 60 s: skip, due table, 23 panes, unusable and linked stamps, linked directory, failed listing, temp files OK" || cbad=1
[ "$cbad" -eq 0 ] && echo "  CLK publish + reap + private perms + disable + opener guards + inert notification text OK" || fail=1

echo "── Q. alternate-billing quota field"
# A session billing somewhere other than the personal subscription must not show
# the personal rate limits: those percentages belong to an account it is not
# spending, which is worse than showing nothing.
qbad=0
qdir="$WORK/quota"
mkdir -p "$qdir"
qrun() {  # $1=cols $2=json ; same as run() plus a configured gateway
  printf '%s' "$2" | env COLUMNS="$1" HOME="$FAKE_HOME" \
    ANTHROPIC_BASE_URL="https://gw.example.invalid/v1" \
    SL_QUOTA_MATCH="gw.example.invalid" SL_QUOTA_LABEL="TEAM" SL_QUOTA_DIR="$qdir" \
    bash "$SL/statusline-command.sh"
}
qrun_stale() {  # $1=stale seconds $2=cols $3=json
  printf '%s' "$3" | env COLUMNS="$2" HOME="$FAKE_HOME" SL_QUOTA_STALE="$1" \
    ANTHROPIC_BASE_URL="https://gw.example.invalid/v1" \
    SL_QUOTA_MATCH="gw.example.invalid" SL_QUOTA_LABEL="TEAM" SL_QUOTA_DIR="$qdir" \
    bash "$SL/statusline-command.sh"
}
# Extract the SGR code immediately before the quota value or label. References
# are derived from the live palette in one frame, so no colour triple is fixed.
qvaluecode() { perl -ne 'while(/\x1b\[([0-9;]*)m63%\*/g){$c=$1} END{print $c}'; }
qlabelcode() { perl -ne 'while(/\x1b\[([0-9;]*)mTEAM/g){$c=$1} END{print $c}'; }

# QS0: derive distinct severity and DM role codes from the current palette.
printf '63%%* red\n' > "$qdir/claude-opus-4-8"
qsref=$(qrun 200 "$J"); qs_sev=$(printf '%s' "$qsref" | qvaluecode); qs_dm=$(printf '%s' "$qsref" | qlabelcode)
if [ -n "$qs_sev" ] && [ -n "$qs_dm" ] && [ "$qs_sev" != "$qs_dm" ]; then
  echo "  QS0 quota severity/DM colours derived OK"
else
  echo "  ★ FAIL QS0 could not derive distinct quota colours (severity=[$qs_sev] DM=[$qs_dm])"; qbad=1
fi

qnow=$(date +%s)
# QS1: a timestamp 60 seconds ago remains in its severity role.
printf '63%%* red %s\n' "$((qnow-60))" > "$qdir/claude-opus-4-8"
qs1=$(qrun 200 "$J"); qs1code=$(printf '%s' "$qs1" | qvaluecode); qs1plain=$(printf '%s' "$qs1" | nocol)
[ "$qs1code" = "$qs_sev" ] || { echo "  ★ FAIL QS1 fresh value not in severity role (got=[$qs1code] want=[$qs_sev])"; qbad=1; }
case "$qs1plain" in *"63%*"*) ;; *) echo "  ★ FAIL QS1 value text changed: [$qs1plain]"; qbad=1 ;; esac
case "$qs1plain" in *"$((qnow-60))"*) echo "  ★ FAIL QS1 timestamp reached screen: [$qs1plain]"; qbad=1 ;; esac

# QS2: 901 seconds is strictly outside the default window, so only the value
# role changes to DM; the stripped frame stays byte-identical to QS1.
printf '63%%* red %s\n' "$((qnow-901))" > "$qdir/claude-opus-4-8"
qs2=$(qrun 200 "$J"); qs2code=$(printf '%s' "$qs2" | qvaluecode); qs2dm=$(printf '%s' "$qs2" | qlabelcode); qs2plain=$(printf '%s' "$qs2" | nocol)
[ "$qs2code" = "$qs2dm" ] || { echo "  ★ FAIL QS2 stale value not in DM role (value=[$qs2code] DM=[$qs2dm])"; qbad=1; }
[ "$qs2code" != "$qs_sev" ] || { echo "  ★ FAIL QS2 stale value retained severity role"; qbad=1; }
[ "$qs2plain" = "$qs1plain" ] || { echo "  ★ FAIL QS2 dimming changed stripped frame"; qbad=1; }

# QS3/QS4: old two-field files and unusable third fields keep severity colour;
# neither the timestamp nor any trailing content may reach the screen.
for qline in '63%* red' '63%* red abc' '63%* red 1756300000 extra'; do
  printf '%s\n' "$qline" > "$qdir/claude-opus-4-8"
  qso=$(qrun 200 "$J"); qscode=$(printf '%s' "$qso" | qvaluecode); qsplain=$(printf '%s' "$qso" | nocol)
  [ "$qscode" = "$qs_sev" ] || { echo "  ★ FAIL QS3/QS4 unusable timestamp changed severity for [$qline]"; qbad=1; }
  case "$qsplain" in *abc*|*1756300000*|*extra*) echo "  ★ FAIL QS3/QS4 third field reached screen: [$qsplain]"; qbad=1 ;; esac
done

# QS5: an environment override of 60 seconds dims age 61, while the same file
# remains fresh under the default 900-second window.
printf '63%%* red %s\n' "$((qnow-61))" > "$qdir/claude-opus-4-8"
qs5=$(qrun_stale 60 200 "$J"); qs5code=$(printf '%s' "$qs5" | qvaluecode); qs5dm=$(printf '%s' "$qs5" | qlabelcode)
[ "$qs5code" = "$qs5dm" ] || { echo "  ★ FAIL QS5 override did not dim age 61 (value=[$qs5code] DM=[$qs5dm])"; qbad=1; }
qs5default=$(qrun 200 "$J" | qvaluecode)
[ "$qs5default" = "$qs_sev" ] || { echo "  ★ FAIL QS5 default window dimmed age 61"; qbad=1; }

# QS6: unusable windows fall back to 900, and a leading zero is decimal. Ages
# 61 and 600 bind the fresh side (including against a bogus fallback of 100),
# while age 1200 binds the stale side of the same default.
for qwindow in '' sixty 1234567890123456789012345678901234567890 00900; do
  printf '63%%* red %s\n' "$((qnow-61))" > "$qdir/claude-opus-4-8"
  qscode=$(qrun_stale "$qwindow" 200 "$J" | qvaluecode)
  [ "$qscode" = "$qs_sev" ] || { echo "  ★ FAIL QS6 window [$qwindow] dimmed age 61"; qbad=1; }
  printf '63%%* red %s\n' "$((qnow-600))" > "$qdir/claude-opus-4-8"
  qscode=$(qrun_stale "$qwindow" 200 "$J" | qvaluecode)
  [ "$qscode" = "$qs_sev" ] || { echo "  ★ FAIL QS6 window [$qwindow] did not retain default/decimal 900"; qbad=1; }
  printf '63%%* red %s\n' "$((qnow-1200))" > "$qdir/claude-opus-4-8"
  qso=$(qrun_stale "$qwindow" 200 "$J"); qscode=$(printf '%s' "$qso" | qvaluecode); qsdm=$(printf '%s' "$qso" | qlabelcode)
  [ "$qscode" = "$qsdm" ] || { echo "  ★ FAIL QS6 window [$qwindow] did not use decimal/default 900"; qbad=1; }
done

# QS7: future/millisecond/oversized timestamps are never stale; a usable
# leading-zero timestamp is read in base 10 and remains fresh here.
for qat in "$((qnow+3600))" 1756300000000 1234567890123456789012345678901234567890 "0$((qnow-60))"; do
  printf '63%%* red %s\n' "$qat" > "$qdir/claude-opus-4-8"
  qscode=$(qrun 200 "$J" | qvaluecode)
  [ "$qscode" = "$qs_sev" ] || { echo "  ★ FAIL QS7 timestamp [$qat] was incorrectly dimmed"; qbad=1; }
done

# A colon is not a digit. It must fail closed to severity without entering
# arithmetic, printing diagnostics, or terminating the frame.
printf '63%%* red 123:456\n' > "$qdir/claude-opus-4-8"
qs7err="$WORK/qs7-colon.err"
qs7colon=$(qrun 200 "$J" 2>"$qs7err"); qs7rc=$?
qs7code=$(printf '%s' "$qs7colon" | qvaluecode); qs7lines=$(printf '%s' "$qs7colon" | grep -c '')
[ "$qs7rc" -eq 0 ] || { echo "  ★ FAIL QS7 colon timestamp terminated frame (exit=$qs7rc)"; qbad=1; }
[ ! -s "$qs7err" ] || { echo "  ★ FAIL QS7 colon timestamp wrote stderr"; qbad=1; }
[ "$qs7lines" -eq 1 ] || { echo "  ★ FAIL QS7 colon timestamp output lines=$qs7lines"; qbad=1; }
[ "$qs7code" = "$qs_sev" ] || { echo "  ★ FAIL QS7 colon timestamp changed severity"; qbad=1; }

# QS8: guarantee the writer timestamp and jq's render time are in the same
# wall-clock second, then bind the strict default boundary: age 900 is fresh.
qs8=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  qs8now=$(date +%s)
  printf '63%%* red %s\n' "$((qs8now-900))" > "$qdir/claude-opus-4-8"
  qs8try=$(qrun 200 "$J")
  [ "$(date +%s)" = "$qs8now" ] || continue
  qs8=$qs8try
  break
done
if [ -n "$qs8" ]; then
  qs8code=$(printf '%s' "$qs8" | qvaluecode)
  [ "$qs8code" = "$qs_sev" ] || { echo "  ★ FAIL QS8 age exactly 900 was dimmed"; qbad=1; }
else
  echo "  ★ FAIL QS8 could not capture a same-second boundary frame"; qbad=1
fi
[ "$qbad" -ne 0 ] || echo "  QS1-QS8 freshness, strict boundary, guards, fallback, and override cases OK"

# QJ: the writer joins two figures into this one slot with its own separator --
# U+00A0 │ U+00A0. The no-break spaces are deliberate: read_quota_field splits
# the file with IFS=' ', so only a space that is not an ASCII space keeps the
# joined text together as field one. That │ is punctuation, not data, so it must
# be drawn in the same neutral SP role as every other │ on the line instead of
# pulsing orange/red/DM with the numbers it divides.
qsep=$(printf '\302\240\342\224\202\302\240')
# SGR immediately before the value's own │, identified by the no-break space in
# front of it -- no other separator on the line is preceded by one.
qsepcode() { perl -ne 'while(/\x1b\[([0-9;]*)m\xc2\xa0\xe2\x94\x82/g){$c=$1} END{print $c}'; }
# SGR of the structural SP role, read off an ordinary " │ " join in the same frame.
qspcode()  { perl -ne 'while(/\x1b\[([0-9;]*)m \xe2\x94\x82/g){$c=$1} END{print $c}'; }
# SGR immediately before an arbitrary literal word.
qjcode()   { QW="$1" perl -ne 'while(/\x1b\[([0-9;]*)m\Q$ENV{QW}\E/g){$c=$1} END{print $c}'; }

qjnow=$(date +%s)
printf '36.9M%s26%% orange %s\n' "$qsep" "$((qjnow-60))" > "$qdir/claude-opus-4-8"
qj1=$(qrun 200 "$J")
qj1sp=$(printf '%s' "$qj1" | qspcode)
qj1sep=$(printf '%s' "$qj1" | qsepcode)
qj1l=$(printf '%s' "$qj1" | qjcode '36.9M')
qj1r=$(printf '%s' "$qj1" | qjcode '26%')
# Preconditions: without a live SP that differs from the severity role, the
# assertions below would pass no matter how the separator were coloured.
if [ -z "$qj1sp" ] || [ -z "$qj1l" ] || [ "$qj1sp" = "$qj1l" ]; then
  echo "  ★ FAIL QJ1 preconditions (SP=[$qj1sp] severity=[$qj1l]) -- assertions would be vacuous"; qbad=1
fi
[ "$qj1l" = "$qj1r" ] || { echo "  ★ FAIL QJ1 figures differ in colour (left=[$qj1l] right=[$qj1r])"; qbad=1; }
[ "$qj1sep" = "$qj1sp" ] || { echo "  ★ FAIL QJ1 separator not in SP role (sep=[$qj1sep] SP=[$qj1sp])"; qbad=1; }
[ "$qj1sep" != "$qj1l" ] || { echo "  ★ FAIL QJ1 separator took the severity colour [$qj1sep]"; qbad=1; }

# QJ4: recolouring must not disturb one character of the display text.
qj1plain=$(printf '%s' "$qj1" | nocol)
case "$qj1plain" in *"36.9M${qsep}26%"*) ;; *) echo "  ★ FAIL QJ4 display text altered: [$qj1plain]"; qbad=1 ;; esac
case "$qj1plain" in *"$((qjnow-60))"*) echo "  ★ FAIL QJ4 timestamp reached screen"; qbad=1 ;; esac

# QJ3: staleness dims the figures; the separator stays structural in both frames.
printf '36.9M%s26%% orange %s\n' "$qsep" "$((qjnow-901))" > "$qdir/claude-opus-4-8"
qj3=$(qrun 200 "$J")
qj3sp=$(printf '%s' "$qj3" | qspcode)
qj3sep=$(printf '%s' "$qj3" | qsepcode)
qj3l=$(printf '%s' "$qj3" | qjcode '36.9M')
qj3r=$(printf '%s' "$qj3" | qjcode '26%')
qj3dm=$(printf '%s' "$qj3" | qlabelcode)
if [ -z "$qj3sp" ] || [ -z "$qj3dm" ] || [ "$qj3sp" = "$qj3dm" ]; then
  echo "  ★ FAIL QJ3 preconditions (SP=[$qj3sp] DM=[$qj3dm]) -- assertions would be vacuous"; qbad=1
fi
[ "$qj3l" = "$qj3dm" ] || { echo "  ★ FAIL QJ3 stale left figure not DM (got=[$qj3l] DM=[$qj3dm])"; qbad=1; }
[ "$qj3r" = "$qj3dm" ] || { echo "  ★ FAIL QJ3 stale right figure not DM (got=[$qj3r] DM=[$qj3dm])"; qbad=1; }
[ "$qj3sep" = "$qj3sp" ] || { echo "  ★ FAIL QJ3 stale separator not in SP role (sep=[$qj3sep] SP=[$qj3sp])"; qbad=1; }
[ "$qj3sep" != "$qj3dm" ] || { echo "  ★ FAIL QJ3 separator was dimmed along with the figures"; qbad=1; }

# QJ2: a value carrying no separator keeps today's shape exactly -- one SGR, the
# whole string, one reset, with none of the splitting machinery in between.
printf 'no-cookie yellow %s\n' "$((qjnow-60))" > "$qdir/claude-opus-4-8"
qj2=$(qrun 200 "$J")
qj2one=$(printf '%s' "$qj2" | perl -ne 'print "y" if /\x1b\[[0-9;]*mno-cookie\x1b\[0m/')
[ "$qj2one" = "y" ] || { echo "  ★ FAIL QJ2 separatorless value no longer one contiguous coloured run"; qbad=1; }
[ -z "$(printf '%s' "$qj2" | qsepcode)" ] || { echo "  ★ FAIL QJ2 separator role appeared inside a value with no separator"; qbad=1; }

# QJ5: the separator sitting at the value's leading or trailing EDGE — the one arrangement QJ1-QJ4 never feed, since they all
# put text on both sides of it. build_quota_value splits the text on the separator and colours each run, so an edge separator
# leaves one run EMPTY: the loop emits a bare "<severity SGR><reset>" pair with no character between them. That pair is
# invisible by construction (vis_width consumes every ESC before it measures) and this case pins that claim down.
# The control fixture "2<sep>6%" is picked to carry exactly the SAME bytes as the two edge fixtures — three ASCII characters,
# two no-break spaces, one │ — so the renderer's width arithmetic sees an identical byte profile and the ONLY difference left
# is where the separator sits. Equal rendered width therefore means the empty run cost zero cells; an unequal one would mean
# it was measured. Roles are read against QJ1's own frame, so the severity and SP references come from the live palette.
qj5frame() {  # $1=quota value text → the raw frame that value renders at COLUMNS=200
  printf '%s orange %s\n' "$1" "$((qjnow-60))" > "$qdir/claude-opus-4-8"
  qrun 200 "$J"
}
qj5vw() {  # stdin=frame → visible width of the quota value alone: the text between the TEAM label and the next structural " │ ".
           # The value's own separator is no-break-space-delimited, so a non-greedy match cannot mistake it for that structural join.
  nocol | python3 -c '
import sys, re, unicodedata
line = sys.stdin.read().rstrip("\n")
m = re.search(u"TEAM \u2502 (.*?) \u2502 ", line)
print(sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in m.group(1)) if m else -1)'
}
qj5ctl=$(qj5frame "2${qsep}6%")            # interior separator, same bytes as both edge fixtures
qj5ctlw=$(printf '%s' "$qj5ctl" | vw); qj5ctlvw=$(printf '%s' "$qj5ctl" | qj5vw)
qj5lead=$(qj5frame "${qsep}26%")
qj5trail=$(qj5frame "26%${qsep}")
[ "$qj5ctlvw" -gt 0 ] || { echo "  ★ FAIL QJ5 control value not locatable in the frame — the asserts below would be vacuous"; qbad=1; }
for qj5n in lead trail; do
  case "$qj5n" in
    lead)  qj5v="${qsep}26%";  qj5f=$qj5lead  ;;
    trail) qj5v="26%${qsep}";  qj5f=$qj5trail ;;
  esac
  qj5plain=$(printf '%s' "$qj5f" | nocol)
  # Visible text, bounded on BOTH sides by the structural join, so a stray blank emitted for the empty run cannot hide in a
  # trailing wildcard: the value must be the writer's string exactly, no character more.
  case "$qj5plain" in *"TEAM │ ${qj5v} │ "*) ;; *) echo "  ★ FAIL QJ5/$qj5n visible text is not the value verbatim: [$qj5plain]"; qbad=1 ;; esac
  # Width, two independent ways. The value's own visible width catches a character leaking out of the empty run; the whole
  # frame's width catches the opposite error, the renderer MEASURING the empty run and under-filling the line to pay for it.
  qj5vwn=$(printf '%s' "$qj5f" | qj5vw)
  [ "$qj5vwn" = "$qj5ctlvw" ] || { echo "  ★ FAIL QJ5/$qj5n quota value width $qj5vwn != interior-control $qj5ctlvw — the empty colour run is not empty"; qbad=1; }
  qj5w=$(printf '%s' "$qj5f" | vw)
  [ "$qj5w" = "$qj5ctlw" ] || { echo "  ★ FAIL QJ5/$qj5n frame width $qj5w != interior-control $qj5ctlw — the empty colour run is being measured"; qbad=1; }
  qj5sep=$(printf '%s' "$qj5f" | qsepcode)
  qj5fig=$(printf '%s' "$qj5f" | qjcode '26%')
  [ "$qj5sep" = "$qj1sp" ] || { echo "  ★ FAIL QJ5/$qj5n edge separator left the neutral SP role (sep=[$qj5sep] SP=[$qj1sp])"; qbad=1; }
  [ "$qj5fig" = "$qj1l" ]  || { echo "  ★ FAIL QJ5/$qj5n figure lost the severity role (got=[$qj5fig] want=[$qj1l])"; qbad=1; }
done
rm -f "$qdir/claude-opus-4-8"

[ "$qbad" -ne 0 ] || echo "  QJ1-QJ5 inline separator neutral, figures coloured, stale dims figures only, text intact, edge separator costs no width OK"

# mkjson reports "Opus 4.8 (1M context)", which maps to claude-opus-4-8.
printf '3.3%% green\n' > "$qdir/claude-opus-4-8"
out=$(qrun 200 "$J" | nocol)
case "$out" in *"TEAM"*"3.3%"*) ;; *) echo "  ★ FAIL label+value missing: [$out]"; qbad=1 ;; esac
# 23 and 84 used render as 77% and 16% remaining; neither may survive here.
case "$out" in *"77%"*|*"16%"*) echo "  ★ FAIL personal rate limits leaked: [$out]"; qbad=1 ;; esac

# Unconfigured sessions keep the old behaviour exactly.
out=$(run 200 "$J" | nocol)
case "$out" in *TEAM*) echo "  ★ FAIL quota field shown while unconfigured: [$out]"; qbad=1 ;; esac
case "$out" in *"77%"*) ;; *) echo "  ★ FAIL personal rate limit vanished while unconfigured: [$out]"; qbad=1 ;; esac

# Configured label but a base URL that does not match: still the old behaviour.
out=$(printf '%s' "$J" | env COLUMNS=200 HOME="$FAKE_HOME" \
      ANTHROPIC_BASE_URL="https://api.anthropic.com" \
      SL_QUOTA_MATCH="gw.example.invalid" SL_QUOTA_LABEL="TEAM" SL_QUOTA_DIR="$qdir" \
      bash "$SL/statusline-command.sh" | nocol)
case "$out" in *TEAM*) echo "  ★ FAIL quota field shown for a non-matching base URL: [$out]"; qbad=1 ;; esac

# A marker the writer appends (an unenforced limit, say) must reach the screen
# untouched: without it a comfortable number looks like a line that would stop you.
printf '1.4%%* green\n' > "$qdir/claude-opus-4-8"
out=$(qrun 200 "$J" | nocol)
case "$out" in *"1.4%*"*) ;; *) echo "  ★ FAIL trailing marker dropped: [$out]"; qbad=1 ;; esac

# Nothing cached yet: still say which account this is, just without a number.
rm -f "$qdir/claude-opus-4-8"
out=$(qrun 200 "$J" | nocol)
case "$out" in *TEAM*) ;; *) echo "  ★ FAIL label needs no cached value: [$out]"; qbad=1 ;; esac
case "$out" in *"77%"*|*"16%"*) echo "  ★ FAIL personal limits reappeared with no cache: [$out]"; qbad=1 ;; esac

# An unrecognised model family falls through to the same safe state rather than
# reading some other model's file.
JQ2=$(printf '%s' "$J" | jq -c '.model.display_name="Nimbus 9 (1M context)"')
printf '99.9%% red\n' > "$qdir/claude-opus-4-8"
out=$(qrun 200 "$JQ2" | nocol)
case "$out" in *"99.9%"*) echo "  ★ FAIL unknown family read another model's value: [$out]"; qbad=1 ;; esac
case "$out" in *TEAM*) ;; *) echo "  ★ FAIL label missing for unknown family: [$out]"; qbad=1 ;; esac
rm -f "$qdir/claude-opus-4-8"

# Narrowing drops the value before the label. A percentage with nothing naming
# the account it belongs to is worse than no percentage: the label is the part
# that answers "whose allowance is this".
printf '42%% green\n' > "$qdir/claude-opus-4-8"
wide=$(qrun 200 "$J" | nocol)
case "$wide" in *"TEAM"*"42%"*) ;; *) echo "  ★ FAIL wide line lost label or value: [$wide]"; qbad=1 ;; esac
narrow=$(qrun 55 "$J" | nocol)
case "$narrow" in *"42%"*) echo "  ★ FAIL value survived a width that must drop it: [$narrow]"; qbad=1 ;; esac
case "$narrow" in *TEAM*) ;; *) echo "  ★ FAIL label dropped before the value: [$narrow]"; qbad=1 ;; esac
rm -f "$qdir/claude-opus-4-8"

[ "$qbad" -eq 0 ] && echo "  quota label + value + marker + no-cache + unknown-model + off-by-default + ladder OK" || fail=1

# ── SUBAGENT STATUS LINE (SA1-SA9) ──────────────────────────────────────────────────────────────────
# Second entry point. subagent-status-line.sh reads the subagent status JSON on stdin and prints JSON Lines
# ({"id":…,"content":…}), one record per task row it takes over. A task id it does NOT print keeps Claude
# Code's own default row, and that guaranteed fallback is this script's ONLY error path — so "emitted nothing
# for this id" is a PASS condition in several cases below, never an accident to be papered over.
# HOME is pinned to $FAKE_HOME like every other invocation in this file: the script resolves the user's theme
# from ~/.claude.json, and the real one would make the palette (hence the emitted SGR bytes) machine-dependent.
SASCRIPT="$SL/subagent-status-line.sh"

sarun() {   # $1=payload JSON → JSON Lines on stdout
  printf '%s' "$1" | env HOME="$FAKE_HOME" bash "$SASCRIPT"
}

saraw() {   # stdin=JSON Lines, $1=task id → that record's content verbatim (empty when the id was not emitted)
  # Must run via -c, NOT heredoc: a heredoc steals stdin so the data side would read nothing (harness-wide rule).
  python3 -c '
import sys, json
want = sys.argv[1]; out = ""
for line in sys.stdin.read().splitlines():
    if not line.strip(): continue
    o = json.loads(line)
    if o.get("id") == want: out = o.get("content", "")
sys.stdout.write(out)' "$1"
}

sasegs() {  # stdin=visible (SGR-stripped) content → how many " │ "-separated segments it has
  python3 -c '
import sys
print(len(sys.stdin.read().rstrip("\n").split(" │ ")))'
}

sajsonl() {  # stdin=JSON Lines → "OK <n>" when every line is an object with exactly id+content, else the reason
  python3 -c '
import sys, json
n = 0
for line in sys.stdin.read().splitlines():
    if not line.strip(): continue
    try: o = json.loads(line)
    except Exception as e: print("bad JSON line: %s" % e); sys.exit(0)
    if not isinstance(o, dict): print("line is not an object"); sys.exit(0)
    if set(o) != {"id", "content"}: print("unexpected keys: %r" % sorted(o)); sys.exit(0)
    n += 1
print("OK %d" % n)'
}

# Shared Python for the row and summary-line helpers below.
# savis(raw) → (visible text, per-character SGR): each visible character paired with the SGR code last set before it.
# sacells(text) → the logical cells of one visible row, by MEANING rather than by position, so a case names the cell it
# checks: 0 marker, 1 elapsed (brackets included), 2 ctx%, 3 tokens, 4 model (window marker included), 5 description,
# 6 label; each a (start, end) span, absent when the row has no such cell. The row is
# "<marker> [<elapsed>] <description> │ <ctx%> │ <tokens> │ <model> │ <label>". The values after the description are read
# in that order, and a shorter row by the narrowing order (the label goes first, then tokens, then the model), so three
# values are ctx%, tokens, model and two are ctx%, model. The second layout's " · "-joined stats group and the first
# layout's seven " │ "-joined cells (same index order) are recognised too, so a case whose expected text did not change
# also passes against those older scripts, and only the cases whose text changed fail there.
SAPY='
import re
def savis(s):
    vis = []; cur = ""; i = 0
    while i < len(s):
        m = re.match(r"\x1b\[[0-9;]*m", s[i:])
        if m: cur = m.group(0); i += m.end(); continue
        vis.append((s[i], cur)); i += 1
    return "".join(c for c, _ in vis), [g for _, g in vis]
def sacells(t):
    spans, a = [], 0
    while True:
        k = t.find(" │ ", a)
        if k < 0: spans.append((a, len(t))); break
        spans.append((a, k)); a = k + 3
    cells = {0: (0, min(4, len(t)))}
    if t[4:7] == " │ " and len(spans) >= 3:
        for i, sp in enumerate(spans[1:7], 1): cells[i] = sp
        return cells
    if t[4:7] != " │ ":
        p = 5
        if t[5:6] == "[" and "]" in t[5:]:
            q = t.index("]", 5); cells[1] = (5, q + 1); p = q + 2
        cells[5] = (p, spans[0][1])
    vals = []
    for a, b in spans[1:2]:   # the first value part; in the second layout it held all three values joined by " · "
        while True:
            k = t.find(" · ", a, b)
            if k < 0: vals.append((a, b)); break
            vals.append((a, k)); a = k + 3
    vals += spans[2:]
    if len(vals) >= 4:        # ctx%, tokens, model, label (a label holding " │ " runs to the end of the row)
        cells[2], cells[3], cells[4], cells[6] = vals[0], vals[1], vals[2], (vals[3][0], len(t))
    elif len(vals) == 3: cells[2], cells[3], cells[4] = vals
    elif len(vals) == 2: cells[2], cells[4] = vals
    elif len(vals) == 1: cells[2] = vals[0]
    return cells
'

sacolall() {  # stdin=raw content, $1=visible text to locate, $2=expected SGR → "OK" when EVERY character of its first
  # occurrence is drawn in that SGR, else the first mismatch. Per character, so it holds however the text is split into runs.
  python3 -c "$SAPY"'
import sys
text, roles = savis(sys.stdin.read()); needle = sys.argv[1]; want = sys.argv[2]
k = text.find(needle)
if k < 0: print("not found: %r" % needle); sys.exit(0)
bad = [(text[j], roles[j]) for j in range(k, k + len(needle)) if roles[j] != want]
print("OK" if not bad else "%r drawn in %r, wanted %r" % (bad[0][0], bad[0][1], want))' "$1" "$2"
}

saglyph() {  # stdin=raw content, $1=expected SGR → "│ a/b · c/d [ e/f ] g/h": per structural glyph, how many are in $1 of all
  python3 -c "$SAPY"'
import sys
text, roles = savis(sys.stdin.read()); want = sys.argv[1]; out = []
for g in "│·[]":
    hits = [roles[j] for j in range(len(text)) if text[j] == g]
    out.append("%s %d/%d" % (g, sum(1 for r in hits if r == want), len(hits)))
print(" ".join(out))' "$1"
}

samk() {  # $1=model $2=contextWindowSize $3=description $4=label $5=columns $6=tokenCount $7=status $8=startTime (epoch ms)
          # $9=tokenSamples (JSON array text) — "" or an absent trailing argument omits the field. The status data fields are
          # appended after tokenCount, so a call with the first six arguments only builds the same payload byte for byte.
  jq -cn --arg m "$1" --arg w "$2" --arg d "$3" --arg l "$4" --arg c "$5" --arg t "${6-}" \
         --arg s "${7-}" --arg st "${8-}" --arg ts "${9-}" '
    { tasks: [ {id:"tid"}
        + (if $m == "" then {} else {model:$m} end)
        + (if $w == "" then {} else {contextWindowSize:($w|tonumber)} end)
        + (if $d == "" then {} else {description:$d} end)
        + (if $l == "" then {} else {label:$l} end)
        + (if $t == "" then {} else {tokenCount:($t|tonumber)} end)
        + (if $s == "" then {} else {status:$s} end)
        + (if $st == "" then {} else {startTime:($st|tonumber)} end)
        + (if $ts == "" then {} else {tokenSamples:($ts|fromjson)} end) ] }
    + (if $c == "" then {} else {columns:($c|tonumber)} end)'
}

# startTime for a task that started $1 seconds ago (negative = in the future), in epoch ms from jq's sub-second clock.
# Whole-second `date +%s` would put the start up to 1 s early and turn a 59 s case into 60 s; with milliseconds the
# measured age is $1 plus the few tens of milliseconds the script takes to start, which floors back to $1.
sastart() { jq -n --argjson n "$1" '(now * 1000 | floor) - ($n * 1000)'; }

sarep() {  # $1=JSON value $2=count → a JSON array holding $2 copies of $1
  local a="" i=0
  while [ "$i" -lt "$2" ]; do a="$a${a:+,}$1"; i=$((i + 1)); done
  printf '[%s]' "$a"
}

sacell() {  # stdin=visible content, $1=logical cell index (see sacells in SAPY) → that cell verbatim, padding and brackets
  # included ("<none>" when the row has no such cell)
  python3 -c "$SAPY"'
import sys
t = sys.stdin.read().rstrip("\n"); c = sacells(t).get(int(sys.argv[1]))
sys.stdout.write(t[c[0]:c[1]] if c else "<none>")' "$1"
}

sacellsgr() {  # stdin=raw content, $1=logical cell index → the SGR in effect at that cell's first character that is not
  # padding or a bracket. Located by cell, not by text, so a "-" placeholder in one cell can never be mistaken for one in
  # another, and it holds whether the padding is drawn inside or outside the cell's colour.
  python3 -c "$SAPY"'
import sys
text, roles = savis(sys.stdin.read()); c = sacells(text).get(int(sys.argv[1]))
if not c: print("<no cell %s>" % sys.argv[1]); sys.exit(0)
p = c[0]
while p < c[1] and text[p] in " [": p += 1
sys.stdout.write(roles[p] if p < c[1] else "<empty cell>")' "$1"
}

sarole() {  # $1=raw content $2=cell index $3=expected SGR $4=what → rc 0 when that cell is drawn in $3, else prints the FAIL
  local got
  got=$(printf '%s' "$1" | sacellsgr "$2")
  [ "$got" = "$3" ] && return 0
  echo "  ★ FAIL $4 colour: cell $2 drawn in $(printf '%q' "$got"), wanted $(printf '%q' "$3")"
  return 1
}

# A complete task row that MUST be emitted, dropped into any payload whose real assertion is negative
# ("this id must NOT appear"). Without it such an assertion cannot tell "the guard rejected that row"
# from "the script emitted nothing at all" — a blanket blackout satisfies every negative assertion in
# the file. The check compares the control row's RENDERED TEXT, not just the presence of its id: one
# failure mode keeps the id and blanks the content, and an id-only check sails straight through it.
SACTL='{"id":"controlRow","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":50000,"description":"CTLDESC","label":"CTLLABEL"}'
sactl_check() {  # $1=the whole JSON Lines output → rc 0 when the control row is present AND rendered right
  local got
  got=$(printf '%s' "$1" | saraw controlRow | nocol)
  [ "$got" = "RUN  [    -] CTLDESC │ 5% │ 50K │ Sonnet 5(1M) │ CTLLABEL" ] && return 0
  echo "  ★ FAIL control row missing or mis-rendered — cannot tell a guard hit from a blackout: [$got]"
  return 1
}

# The palette the script itself will load: same STYLE source (statusline-command.sh's knob, pulled the way
# EDGE_PAD/JGAP are above) and same empty-theme = dark path. Asserting against the ROLE (MD / YL) rather than
# a hardcoded RGB keeps these checks true under any STYLE. Caveat: rose-pine defines MD and YL as the same
# bytes, so under that style the two colour asserts stop being able to tell the roles apart (they still pass).
SASTYLE=$(sed -n 's/^STYLE="\([^"]*\)".*/\1/p' "$SL/statusline-command.sh")
SAMD=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$MD" )
SAYL=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$YL" )
SAWH=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$WH" )
SADM=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$DM" )
SASP=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$SP" )
SAGR=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$GR" )
SAOG=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$OG" )
SARD=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$RD" )
# The head every SA1-SA4 row starts with when its fixture carries status running and no startTime: the marker padded to four
# columns and the elapsed placeholder right-aligned to five inside its brackets, then the space before the description.
SAPFX='RUN  [    -] '

echo "── SA1. SUBAGENT: Model display name derived by rule, never by lookup table (seven derivation cases)"
sa1bad=0
sacase() {  # $1=model identifier $2=expected display name (on this 1M window the model cell is the name plus "(1M)")
  local got want="${SAPFX}d │ 5% │ 50K │ $2(1M) │ l"
  got=$(sarun "$(samk "$1" 1000000 d l 120 50000 running)" | saraw tid | nocol)
  if [ "$got" = "$want" ]; then :; else
    echo "  ★ FAIL model [$1] → wanted [$want], got [$got]"; sa1bad=1
  fi
}
sacase 'claude-sonnet-5'   'Sonnet 5'
sacase 'claude-opus-5[1m]' 'Opus 5'
sacase 'claude-haiku-4-5'  'Haiku 4.5'
sacase 'claude-opus-4-8'   'Opus 4.8'
sacase 'claude-mystery'    'mystery'     # no numeric segment: printed verbatim after prefix strip, never guessed
sacase 'claude-opus-4x'    'opus-4x'     # version segment is not purely numeric → whole remainder verbatim
sacase 'claude-sonnet4-5'  'sonnet4-5'   # family is not a plain lowercase word → whole remainder verbatim
# The harness's `bash` is whatever PATH resolves first (homebrew bash 5 on this machine), so nothing above
# can prove the project's "target bash 3.2" rule. macOS's system bash IS 3.2.57: render the same frame
# through it and demand byte-identical output, so a bash-4-only construct fails here and not on a user's
# machine. A missing /bin/bash is reported as a skip, never counted as a pass.
if [ -x /bin/bash ]; then
  sa1p=$(samk claude-haiku-4-5 200000 DESCR LABEL 120 50000 running)
  sa1a=$(printf '%s' "$sa1p" | env HOME="$FAKE_HOME" bash "$SASCRIPT")
  sa1b=$(printf '%s' "$sa1p" | env HOME="$FAKE_HOME" /bin/bash "$SASCRIPT")
  if [ -n "$sa1b" ] && [ "$sa1a" = "$sa1b" ]; then :; else
    echo "  ★ FAIL system bash 3.2 renders differently from PATH bash"; echo "    PATH bash: [$sa1a]"; echo "    bash 3.2 : [$sa1b]"; sa1bad=1
  fi
else
  echo "  NOTE /bin/bash absent — the bash 3.2 cross-check did NOT run and is NOT a pass"
fi
[ "$sa1bad" -eq 0 ] && echo "  sonnet-5 / opus-5[1m] / haiku-4-5 / opus-4-8 / 3 verbatim-fallback shapes + bash 3.2 parity OK" || fail=1

echo "── SA2. SUBAGENT: Absent fields fall back to Claude Code's default row (each guard isolated)"
sa2bad=0
# (a) the smoke-test row captured alongside the real frames: id + name only. NOTE it is missing model AND
#     description AND label at once, so on its own it proves nothing about WHICH guard rejected it — (e)
#     and (f) below isolate the two that this row cannot. Keep it anyway: it is the real captured shape.
sa2out=$(sarun '{"columns":120,"tasks":[{"id":"t1","name":"demo"},'"$SACTL"']}'); sa2rc=$?
[ "$sa2rc" -eq 0 ] || { echo "  ★ FAIL exit $sa2rc on a row carrying no model"; sa2bad=1; }
case "$sa2out" in *t1*) echo "  ★ FAIL a row with no model was emitted: [$sa2out]"; sa2bad=1 ;; esac
sactl_check "$sa2out" || sa2bad=1
# (b) description absent, label present → label is promoted into the description cell and NOT repeated as the label
sa2b=$(sarun "$(samk claude-sonnet-5 1000000 '' PROMOTED 120 50000 running)" | saraw tid | nocol)
[ "$sa2b" = "${SAPFX}PROMOTED │ 5% │ 50K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL promoted label: wanted [${SAPFX}PROMOTED │ 5% │ 50K │ Sonnet 5(1M)], got [$sa2b]"; sa2bad=1; }
# (c) label absent → the label cell and the separator before it are both gone
sa2c=$(sarun "$(samk claude-sonnet-5 1000000 DESCR '' 120 50000 running)" | saraw tid | nocol)
[ "$sa2c" = "${SAPFX}DESCR │ 5% │ 50K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL missing label: wanted [${SAPFX}DESCR │ 5% │ 50K │ Sonnet 5(1M)], got [$sa2c]"; sa2bad=1; }
# (d) neither description nor label → the row cannot be attributed to any task, so it keeps its default row
sa2d=$(sarun '{"columns":120,"tasks":[{"id":"noTextRow","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000},'"$SACTL"']}')
case "$sa2d" in *noTextRow*) echo "  ★ FAIL row with no description and no label was emitted: [$sa2d]"; sa2bad=1 ;; esac
sactl_check "$sa2d" || sa2bad=1
# (e) model absent but description AND label both present — the case (a) cannot see. Without this fixture,
#     deleting the model check leaves the whole suite green while a row renders with an EMPTY model segment,
#     which is precisely the "never show a wrong model" rule inverted.
sa2e=$(sarun '{"columns":120,"tasks":[{"id":"noModelRow","status":"running","description":"DESCR","label":"LABEL"},'"$SACTL"']}'); sa2erc=$?
[ "$sa2erc" -eq 0 ] || { echo "  ★ FAIL exit $sa2erc on a row with no model but a full description and label"; sa2bad=1; }
case "$sa2e" in *noModelRow*) echo "  ★ FAIL model-less row emitted despite having description+label: [$sa2e]"; sa2bad=1 ;; esac
sactl_check "$sa2e" || sa2bad=1
# (f) id absent, everything else present. An emitted record keyed on an empty id addresses no row at all, and
#     Claude Code would be handed {"id":"",…}. Nothing else in the suite feeds an id-less task.
sa2f=$(sarun '{"columns":120,"tasks":[{"status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"description":"IDLESS","label":"IDLESS"},'"$SACTL"']}')
case "$sa2f" in *IDLESS*) echo "  ★ FAIL row with no id was emitted: [$sa2f]"; sa2bad=1 ;; esac
sactl_check "$sa2f" || sa2bad=1
[ "$sa2bad" -eq 0 ] && echo "  no-model(x2) / no-id / promoted-label / dropped-label / unattributable all fall back OK" || fail=1

echo "── SA2B. SUBAGENT: An activity label that only repeats the description is dropped"
# Claude Code fills `label` with the description while a subagent is starting and has no concrete action
# yet, so 45 of the 316 rows in the captured sample (14%) print the same sentence twice. Equal after
# trimming → drop the label cell and the separator before it. Trimming is the ONLY normalisation:
# no case folding, no width folding, no squeezing of inner whitespace — those would silently merge two
# genuinely different strings, and showing the real activity matters more than saving one segment.
sa2bbad=0
# (a) identical → the label cell is gone (four " │ " segments), and it is the LABEL that went, not the description
sa2ba=$(sarun "$(samk claude-sonnet-5 1000000 SAMETEXT SAMETEXT 120 50000 running)" | saraw tid | nocol)
[ "$sa2ba" = "${SAPFX}SAMETEXT │ 5% │ 50K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL identical label not dropped: wanted [${SAPFX}SAMETEXT │ 5% │ 50K │ Sonnet 5(1M)], got [$sa2ba]"; sa2bbad=1; }
# (b) identical only after trimming → still dropped; the description keeps its own spacing verbatim
# The exact string matters, not just the segment count: the two candidates differ ONLY in their
# surrounding spaces, so comparing text is the one way to prove the DESCRIPTION was kept and the label
# dropped rather than the other way round. A segment count cannot tell those two apart.
sa2bb=$(sarun "$(samk claude-sonnet-5 1000000 '  SAMETEXT  ' SAMETEXT 120 50000 running)" | saraw tid | nocol)
sa2bbn=$(printf '%s' "$sa2bb" | sasegs)
[ "$sa2bbn" -eq 4 ] || { echo "  ★ FAIL label differing only by surrounding spaces was kept ($sa2bbn segments): [$sa2bb]"; sa2bbad=1; }
[ "$sa2bb" = "${SAPFX}  SAMETEXT   │ 5% │ 50K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL kept the label instead of the description (spacing differs): got [$sa2bb]"; sa2bbad=1; }
# (c) CONTROL: genuinely different → the label cell survives (five " │ " segments). Guards against fixing (a) by always
#     dropping the label.
sa2bc=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 50000 running)" | saraw tid | nocol)
[ "$sa2bc" = "${SAPFX}DESCR │ 5% │ 50K │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL different label was not kept: wanted [${SAPFX}DESCR │ 5% │ 50K │ Sonnet 5(1M) │ LABEL], got [$sa2bc]"; sa2bbad=1; }
# (d) CONTROL: differing only in case is NOT the same string — no case folding
sa2bd=$(sarun "$(samk claude-sonnet-5 1000000 'Run Tests' 'run tests' 120 50000 running)" | saraw tid | nocol)
sa2bdn=$(printf '%s' "$sa2bd" | sasegs)
[ "$sa2bdn" -eq 5 ] || { echo "  ★ FAIL case-folded comparison dropped a different label ($sa2bdn segments): [$sa2bd]"; sa2bbad=1; }
# (e) CONTROL: differing only in inner whitespace is NOT the same string — no whitespace squeezing
sa2be=$(sarun "$(samk claude-sonnet-5 1000000 'a  b' 'a b' 120 50000 running)" | saraw tid | nocol)
sa2ben=$(printf '%s' "$sa2be" | sasegs)
[ "$sa2ben" -eq 5 ] || { echo "  ★ FAIL inner whitespace was squeezed before comparing ($sa2ben segments): [$sa2be]"; sa2bbad=1; }
# (f) the real captured shape this rule exists for
sa2bf=$(sarun '{"columns":160,"tasks":[{"id":"tid","type":"local_agent","status":"running","description":"Codex: review relay guard design","label":"Codex: review relay guard design","model":"claude-sonnet-5","contextWindowSize":1000000}]}' | saraw tid | nocol)
[ "$sa2bf" = "RUN  [    -] Codex: review relay guard design │ - │ - │ Sonnet 5(1M)" ] || { echo "  ★ FAIL real duplicated frame: [$sa2bf]"; sa2bbad=1; }
[ "$sa2bbad" -eq 0 ] && echo "  identical / trim-identical dropped; different, case-differing, spacing-differing all kept OK" || fail=1

echo "── SA2T. SUBAGENT: Token usage cell — position, colour, placeholders, and dropped whole, never cut"
# The user asked to see how many tokens each subagent has burned. The cell sits in the stats group AFTER the context
# percentage and BEFORE the model cell, separated from each by " │ ", with the thousands unit as an uppercase K.
# Colour is WH, deliberately NOT YL: the single status line uses YL for its own subagent-token total, and a warning
# colour on a plain count would read as an alarm that is not there.
sa2tbad=0
# (a) position and format together — one exact string covers order, separator count and the K form
sa2ta=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 262414 running)" | saraw tid | nocol)
[ "$sa2ta" = "${SAPFX}DESCR │ 26% │ 262K │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL token cell position/format: wanted [${SAPFX}DESCR │ 26% │ 262K │ Sonnet 5(1M) │ LABEL], got [$sa2ta]"; sa2tbad=1; }
# (b) colour ROLE is the plain-text one, not the warning one
sa2tb=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 262414 running)" | saraw tid)
sarole "$sa2tb" 3 "$SAWH" "token cell (must be WH, never YL)" || sa2tbad=1
# (c) absent → a "-" placeholder in the cell's own column; nothing else moves
sa2tc=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 '' running)" | saraw tid | nocol)
[ "$sa2tc" = "${SAPFX}DESCR │ - │ - │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL absent tokenCount: wanted [${SAPFX}DESCR │ - │ - │ Sonnet 5(1M) │ LABEL], got [$sa2tc]"; sa2tbad=1; }
# (d) non-numeric → the same placeholder, and the rest of the payload still renders
sa2td=$(sarun '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"description":"DESCR","label":"LABEL","tokenCount":"abc"},'"$SACTL"']}')
sa2tdc=$(printf '%s' "$sa2td" | saraw tid | nocol)
[ "$sa2tdc" = "${SAPFX}DESCR │ - │ - │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL non-numeric tokenCount: wanted [${SAPFX}DESCR │ - │ - │ Sonnet 5(1M) │ LABEL], got [$sa2tdc]"; sa2tbad=1; }
sactl_check "$sa2td" || sa2tbad=1
# (e) zero is a real count and prints 0 (and 0%), never a placeholder and never omitted
sa2te=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 0 running)" | saraw tid | nocol)
[ "$sa2te" = "${SAPFX}DESCR │ 0% │ 0 │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL zero tokenCount should print 0, got [$sa2te]"; sa2tbad=1; }
# (f) string-typed with a leading zero: jq's tostring erases the JSON type, and bash reads a leading zero
#     as OCTAL. 0262414 as octal is 91916, i.e. a confidently wrong 91K (and a wrong 9%).
sa2tf=$(sarun '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"description":"DESCR","label":"LABEL","tokenCount":"0262414"}]}' | saraw tid | nocol)
[ "$sa2tf" = "${SAPFX}DESCR │ 26% │ 262K │ Sonnet 5(1M) │ LABEL" ] || { echo "  ★ FAIL leading-zero tokenCount read as octal: wanted [… │ 26% │ 262K │ …], got [$sa2tf]"; sa2tbad=1; }
# (g) narrow: the label is sacrificed first; the token and model cells both survive whole
sa2tg=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label that will not fit' 60 262414 running)" | saraw tid | nocol)
sa2tgw=$(printf '%s' "$sa2tg" | vw)
[ "$sa2tgw" -le 60 ] || { echo "  ★ FAIL width $sa2tgw > 60: [$sa2tg]"; sa2tbad=1; }
case "$sa2tg" in "${SAPFX}DESCRIPTION │ 26% │ 262K │ Sonnet 5(1M) │ a"*…) ;; *) echo "  ★ FAIL label not the first to shrink at width 60: [$sa2tg]"; sa2tbad=1 ;; esac
# (h) narrower: the label is gone, token and model still whole
sa2th=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label that will not fit' 52 262414 running)" | saraw tid | nocol)
[ "$sa2th" = "${SAPFX}DESCRIPTION │ 26% │ 262K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL label-dropped tier: wanted [${SAPFX}DESCRIPTION │ 26% │ 262K │ Sonnet 5(1M)], got [$sa2th]"; sa2tbad=1; }
# (i) narrower still: the token cell is the next to go, and it goes WHOLE — no cut-down "262" is ever left behind
sa2ti=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label' 48 262414 running)" | saraw tid | nocol)
[ "$sa2ti" = "${SAPFX}DESCRIPTION │ 26% │ Sonnet 5(1M)" ] || { echo "  ★ FAIL token-dropped tier: wanted [${SAPFX}DESCRIPTION │ 26% │ Sonnet 5(1M)], got [$sa2ti]"; sa2tbad=1; }
case "$sa2ti" in *262*) echo "  ★ FAIL a partial token cell survived: [$sa2ti]"; sa2tbad=1 ;; esac
[ "$sa2tbad" -eq 0 ] && echo "  position/format/colour, absent+non-numeric '-', zero '0', octal guard, dropped whole OK" || fail=1
echo "── SA3. SUBAGENT: Per-task subagent line content on real frames + the context-window marker after the model name"
sa3bad=0
# Real captured frames, embedded verbatim so this section stays hermetic if scratchpad is ever cleared.
SAREAL1='{"session_id":"ceffb128-b1cd-4561-b8a7-0b522a1f582c","cwd":"/Users/will/Downloads/macOS","agent_type":"commander","columns":160,"tasks":[{"id":"ab4c560a44129c990","type":"local_agent","status":"running","description":"實作 wrap-up 感知的 ctx guard","label":"Extracting command-args from wrap-up envelopes","startTime":1788426930573,"model":"claude-opus-5[1m]","contextWindowSize":1000000,"tokenCount":254074,"tokenSamples":[254074],"cwd":"/Users/will/Downloads/macOS"}]}'
SAREAL2='{"columns":160,"tasks":[{"id":"aa0603d3a354ff732","type":"local_agent","status":"running","description":"Remove library-divergence-watch","label":"Reading threshold-watch.sh","startTime":1788427330881,"model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":66562},{"id":"acee8f6f3483fcf1f","type":"local_agent","status":"running","description":"Codex: review relay guard design","label":"Codex: review relay guard design","startTime":1788427376910,"model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":0}]}'
# The captured startTimes lie weeks in the past, so the elapsed value keeps growing with the wall clock. It is checked
# for its day form on its own and masked as [<E>] in the exact-row comparisons, which pin every other cell.
saemask() {  # stdin=visible content → the same with a bracketed elapsed value of the "<n>D<n>H" form replaced by [<E>]
  python3 -c '
import sys, re
sys.stdout.write(re.sub(r"^(.{4}) \[ *[0-9]+D[0-9]+H\]", r"\1 [<E>]", sys.stdin.read().rstrip("\n"), count=1))'
}
sa3j=$(sarun "$SAREAL1" | sajsonl)
case "$sa3j" in "OK 1") ;; *) echo "  ★ FAIL real 1-task frame is not clean JSON Lines: [$sa3j]"; sa3bad=1 ;; esac
sa3a=$(sarun "$SAREAL1" | saraw ab4c560a44129c990 | nocol | saemask)
# tokenCount 254074 of a 1000000 window: 25% and 254K; one token sample is too few for IDLE, so the marker is RUN.
[ "$sa3a" = "RUN  [<E>] 實作 wrap-up 感知的 ctx guard │ 25% │ 254K │ Opus 5(1M) │ Extracting command-args from wrap-up envelopes" ] \
  || { echo "  ★ FAIL real frame content: [$sa3a]"; sa3bad=1; }
sa3j2=$(sarun "$SAREAL2" | sajsonl)
case "$sa3j2" in "OK 2") ;; *) echo "  ★ FAIL real 2-task frame did not yield 2 clean records: [$sa3j2]"; sa3bad=1 ;; esac
sa3a2=$(sarun "$SAREAL2" | saraw aa0603d3a354ff732 | nocol | saemask)
[ "$sa3a2" = "RUN  [<E>] Remove library-divergence-watch │ 7% │ 66K │ Sonnet 5(1M) │ Reading threshold-watch.sh" ] \
  || { echo "  ★ FAIL first task of the real 2-task frame: [$sa3a2]"; sa3bad=1; }
# The second task of this captured frame carries label == description (the starting-up shape), so its
# label cell is dropped by the duplicate-label rule in SA2B, and its zero token count prints 0 and 0%.
# Both tasks of the frame must still be emitted — that is what this assertion is here for.
sa3b=$(sarun "$SAREAL2" | saraw acee8f6f3483fcf1f | nocol | saemask)
[ "$sa3b" = "RUN  [<E>] Codex: review relay guard design │ 0% │ 0 │ Sonnet 5(1M)" ] \
  || { echo "  ★ FAIL second task of the real 2-task frame: [$sa3b]"; sa3bad=1; }
# Context-window marker, directly after the model name: "(1M)" in the model role for a window of 1,000,000 or more,
# "(<n>K)" with its brackets in the warning role for a smaller one, and no marker at all without a usable positive window.
for sa3p in "1000000|Sonnet 5(1M)|(1M)|$SAMD" "200000|Sonnet 5(200K)|(200K)|$SAYL" "|Sonnet 5||" "0|Sonnet 5||"; do
  sa3w=${sa3p%%|*}; sa3r=${sa3p#*|}; sa3cell=${sa3r%%|*}; sa3r=${sa3r#*|}; sa3mk=${sa3r%%|*}; sa3want=${sa3r#*|}
  sa3d=$(sarun "$(samk claude-sonnet-5 "$sa3w" d l 120 50000 running)" | saraw tid)
  sa3m=$(printf '%s' "$sa3d" | nocol | sacell 4)
  [ "$sa3m" = "$sa3cell" ] || { echo "  ★ FAIL model cell for window [$sa3w]: wanted [$sa3cell], got [$sa3m] in [$(printf '%s' "$sa3d" | nocol)]"; sa3bad=1; }
  sa3r=$(printf '%s' "$sa3d" | sacolall "Sonnet 5" "$SAMD"); [ "$sa3r" = OK ] || { echo "  ★ FAIL model name role for window [$sa3w]: $sa3r"; sa3bad=1; }
  if [ -n "$sa3mk" ]; then
    sa3r=$(printf '%s' "$sa3d" | sacolall "$sa3mk" "$sa3want"); [ "$sa3r" = OK ] || { echo "  ★ FAIL window marker $sa3mk role: $sa3r"; sa3bad=1; }
  else
    case "$(printf '%s' "$sa3d" | nocol)" in *'('*) echo "  ★ FAIL a window marker was printed for window [$sa3w]: [$(printf '%s' "$sa3d" | nocol)]"; sa3bad=1 ;; esac
  fi
done
# a non-numeric window size: no marker, no guessed default, and the row is still emitted
sa3s=$(sarun '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":"abc","tokenCount":50000,"description":"d","label":"l"}]}' | saraw tid | nocol)
[ "$sa3s" = "${SAPFX}d │ - │ 50K │ Sonnet 5 │ l" ] || { echo "  ★ FAIL non-numeric window size: wanted [${SAPFX}d │ - │ 50K │ Sonnet 5 │ l], got [$sa3s]"; sa3bad=1; }
# a STRING-typed window size with a leading zero. jq's tostring erases the JSON type, so the value reaches
# the shell verbatim, and bash reads a leading zero as OCTAL: without the 10# prefix "0200000" evaluates to
# 65536 and 100000 tokens would confidently read as 153%. Same hazard lib/render.sh guards in ctx_aligned_pct.
sa3oct=$(sarun '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":"0200000","tokenCount":100000,"description":"d","label":"l"}]}' | saraw tid | nocol)
[ "$sa3oct" = "${SAPFX}d │ 50% │ 100K │ Sonnet 5(200K) │ l" ] || { echo "  ★ FAIL leading-zero window read as octal: wanted [${SAPFX}d │ 50% │ 100K │ Sonnet 5(200K) │ l], got [$sa3oct]"; sa3bad=1; }
# window size absent → the percentage cannot be computed and prints "-"; no guessed default window, no marker
sa3f=$(sarun "$(samk claude-sonnet-5 '' d l 120 50000 running)" | saraw tid | nocol)
[ "$sa3f" = "${SAPFX}d │ - │ 50K │ Sonnet 5 │ l" ] || { echo "  ★ FAIL absent window size: wanted [${SAPFX}d │ - │ 50K │ Sonnet 5 │ l], got [$sa3f]"; sa3bad=1; }
# Every colour role of the text cells on one row, each was unguarded until a mutation run showed that swapping
# the role changed the output with the suite green; the structural glyphs (│ [ ]) all in the separator role.
sa3g=$(sarun "$(samk claude-sonnet-5 1000000 DTEXT LTEXT 120 50000 running)" | saraw tid)
for sa3pair in "DTEXT:$SAWH:description" "Sonnet 5:$SAMD:model name" "LTEXT:$SADM:label"; do
  sa3needle=${sa3pair%%:*}; sa3rest=${sa3pair#*:}; sa3want=${sa3rest%:*}; sa3role=${sa3rest##*:}
  sa3r=$(printf '%s' "$sa3g" | sacolall "$sa3needle" "$sa3want")
  [ "$sa3r" = OK ] || { echo "  ★ FAIL $sa3role colour role: $sa3r"; sa3bad=1; }
done
sa3r=$(printf '%s' "$sa3g" | saglyph "$SASP")
[ "$sa3r" = "│ 4/4 · 0/0 [ 1/1 ] 1/1" ] || { echo "  ★ FAIL structural glyphs in the separator role: [$sa3r], want [│ 4/4 · 0/0 [ 1/1 ] 1/1]"; sa3bad=1; }
[ "$sa3bad" -eq 0 ] && echo "  real 1-task + 2-task frames, JSON Lines shape, window marker (1M)/(200K)/none x3, octal window, colour roles OK" || fail=1

echo "── SA4. SUBAGENT: Untrusted input is sanitised + Width is bounded by the reported column count"
sa4bad=0
# (a) a raw ESC in a field never reaches the terminal, and the REST of the field survives (a regex-based
#     control-char filter would strip the lot — jq's Oniguruma does not honour \u escapes in a class)
sa4esc=$(sarun "$(samk claude-sonnet-5 1000000 "$(printf 'A\033[1ZmB')" l 120 50000 running)" | saraw tid)
case "$sa4esc" in *$'\033''[1Z'*) echo "  ★ FAIL raw ESC survived into content"; sa4bad=1 ;; esac
case "$(printf '%s' "$sa4esc" | nocol)" in *'A[1ZmB'*) ;; *) echo "  ★ FAIL field was gutted instead of stripped: [$(printf '%s' "$sa4esc" | nocol)]"; sa4bad=1 ;; esac
# (b) the 8-bit C1 CSI (U+009B) is the same injection class as a raw ESC and is stripped too
sa4c1=$(sarun '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","description":"A\u009b[1ZmB","label":"l"}]}' | saraw tid | nocol)
case "$sa4c1" in *'A[1ZmB'*) ;; *) echo "  ★ FAIL C1 CSI case: [$sa4c1]"; sa4bad=1 ;; esac
case "$sa4c1" in *$'\302\233'*) echo "  ★ FAIL U+009B survived into content"; sa4bad=1 ;; esac
# (c1) a non-object task sitting next to a good one: jq aborts the WHOLE program (rc 5) on a type-mismatched
#      index, which would drop every row rather than the offending one. The control row is the assertion.
sa4mix=$(sarun '{"columns":120,"tasks":["not-an-object",'"$SACTL"',12345]}')
sactl_check "$sa4mix" || sa4bad=1
case "$sa4mix" in *not-an-object*) echo "  ★ FAIL a non-object task produced a record: [$sa4mix]"; sa4bad=1 ;; esac
# (c2) whole-document surprises yield zero records and a clean exit. These assertions are necessarily
#      negative-only — a document with no usable tasks has no room for a control row — so they lean on
#      the positive assertions elsewhere in SA1-SA8 to catch a blanket blackout.
for sa4in in '{"tasks":"not-an-array","columns":120}' '["not","an","object"]' '{"tasks":["not-an-object"],"columns":120}' '' 'not json at all'; do
  sa4o=$(sarun "$sa4in"); sa4rc=$?
  [ "$sa4rc" -eq 0 ] || { echo "  ★ FAIL exit $sa4rc on structurally invalid input [$sa4in]"; sa4bad=1; }
  [ -z "$sa4o" ]     || { echo "  ★ FAIL output on structurally invalid input [$sa4in]: [$sa4o]"; sa4bad=1; }
done
# (d) an 8KB description is capped, so vis_width's quadratic ASCII strip cannot stall the frame
SABIG=$(printf 'x%.0s' $(seq 1 8000))
SECONDS=0
sa4big=$(sarun "$(samk claude-sonnet-5 1000000 "$SABIG" l '' 50000 running)" | saraw tid | vw)
# Exact, so an empty output (script gone, script broken) cannot sail through as "nicely bounded": 13 columns of marker and
# bracketed elapsed + 256 capped description + " │ " + 23 columns of "5% │ 50K │ Sonnet 5(1M)" + " │ " + "l" = 299.
if [ "$SECONDS" -lt 3 ] && [ "$sa4big" -eq 299 ]; then echo "  8KB description → width $sa4big in ${SECONDS}s OK"
else echo "  ★ FAIL 8KB description: width $sa4big in ${SECONDS}s (want 299 — the 256-codepoint cap plus the other cells)"; sa4bad=1; fi
# (e) too narrow → the activity label is sacrificed FIRST (truncated); description, model and token cells stay whole
sa4n=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label that cannot possibly fit' 60 50000 running)" | saraw tid | nocol)
sa4w=$(printf '%s' "$sa4n" | vw)
[ "$sa4w" -le 60 ]      || { echo "  ★ FAIL narrow width $sa4w > 60: [$sa4n]"; sa4bad=1; }
case "$sa4n" in "${SAPFX}DESCRIPTION │ 5% │ 50K │ Sonnet 5(1M) │ a"*) ;; *) echo "  ★ FAIL a cell other than the label shrank at width 60: [$sa4n]"; sa4bad=1 ;; esac
case "$sa4n" in *…)                ;; *) echo "  ★ FAIL label dropped instead of truncated: [$sa4n]"; sa4bad=1 ;; esac
# (f) narrower still → label, tokens, model and elapsed are gone and the description is truncated; marker and
#     context percentage SURVIVE INTACT
sa4t=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label that cannot possibly fit' 20 50000 running)" | saraw tid | nocol)
sa4tw=$(printf '%s' "$sa4t" | vw)
[ "$sa4tw" -le 20 ]     || { echo "  ★ FAIL narrowest width $sa4tw > 20: [$sa4t]"; sa4bad=1; }
[ "$sa4t" = "RUN  DESCRIPTI… │ 5%" ] || { echo "  ★ FAIL description-truncated tier at width 20: wanted [RUN  DESCRIPTI… │ 5%], got [$sa4t]"; sa4bad=1; }
# (f2) narrower than marker + ctx% + one description character + the ellipsis: the description is gone too and
#      marker and ctx% are all that is left. They must still be there — they are never dropped at any width.
sa4core=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label' 11 50000 running)" | saraw tid | nocol)
[ "$sa4core" = "RUN  │ 5%" ] || { echo "  ★ FAIL narrowest tier lost the marker or the ctx%: wanted [RUN  │ 5%], got [$sa4core]"; sa4bad=1; }
# (g) no usable column count → no bounding at all, every cell intact
sa4u=$(sarun "$(samk claude-sonnet-5 1000000 DESCRIPTION 'a very long activity label that cannot possibly fit' '' 50000 running)" | saraw tid | nocol)
[ "$sa4u" = "${SAPFX}DESCRIPTION │ 5% │ 50K │ Sonnet 5(1M) │ a very long activity label that cannot possibly fit" ] \
  || { echo "  ★ FAIL unbounded render: [$sa4u]"; sa4bad=1; }
# (h) a task id that starts with "-" is still copied verbatim: jq must not read it as an option (an unknown one aborts every
#     row, a known cluster such as -abc is swallowed and shifts every later id/content pair)
sa4dash=$(sarun '{"columns":120,"tasks":[{"id":"-x","status":"running","model":"claude-sonnet-5","description":"one"},{"id":"-abc","status":"running","model":"claude-sonnet-5","description":"two"},{"id":"--n","status":"running","model":"claude-sonnet-5","description":"three"}]}' 2>/dev/null \
  | jq -r '.id' 2>/dev/null | tr '\n' ' ')
[ "$sa4dash" = "-x -abc --n " ] || { echo "  ★ FAIL ids starting with - not emitted verbatim: got [$sa4dash], want [-x -abc --n ]"; sa4bad=1; }
[ "$sa4bad" -eq 0 ] && echo "  ESC/C1 stripped, structural surprises inert, 256-cap, settled narrowing order, dash-leading ids verbatim OK" || fail=1

echo "── SA5. SUBAGENT: second-layout row — part order, joiners, only marker and elapsed aligned, colour roles, shared palette"
sa5bad=0
# (a) the 1M Opus example of the spec: marker, bracketed elapsed, description, │, ctx% │ tokens │ model with its window
#     marker, │, label. Only the marker (4 columns) and the elapsed value (5 columns inside the brackets) are padded.
SA5ROW='RUN  [  12m] Fold 682173 into 681727 │ 13% │ 128K │ Opus 5(1M) │ Confirming mirror refs after cleanup'
sa5raw=$(sarun "$(samk 'claude-opus-5[1m]' 1000000 'Fold 682173 into 681727' 'Confirming mirror refs after cleanup' '' 128000 running "$(sastart 720)")" | saraw tid)
sa5a=$(printf '%s' "$sa5raw" | nocol)
[ "$sa5a" = "$SA5ROW" ] || { echo "  ★ FAIL 1M Opus example row: wanted [$SA5ROW], got [$sa5a]"; sa5bad=1; }
[ "$(printf '%s' "$sa5a" | vw)" = 101 ] || { echo "  ★ FAIL 1M Opus example row is $(printf '%s' "$sa5a" | vw) columns, want 101"; sa5bad=1; }
# (b) colour role per cell: marker by class (RUN green), elapsed value grey, ctx% and tokens primary text, model with its
#     (1M) marker in the model role, description primary text, label grey; brackets, all four │ in the structural grey
sarole "$sa5raw" 0 "$SAGR" "RUN marker" || sa5bad=1
sarole "$sa5raw" 1 "$SADM" "elapsed value" || sa5bad=1
sarole "$sa5raw" 2 "$SAWH" "context percentage cell" || sa5bad=1
sarole "$sa5raw" 3 "$SAWH" "token cell" || sa5bad=1
sarole "$sa5raw" 4 "$SAMD" "model cell" || sa5bad=1
sarole "$sa5raw" 5 "$SAWH" "description cell" || sa5bad=1
sarole "$sa5raw" 6 "$SADM" "label cell" || sa5bad=1
for sa5c in "12m:$SADM:elapsed value" "13%:$SAWH:context percentage" "128K:$SAWH:tokens" "Opus 5(1M):$SAMD:model with its (1M) marker" \
            "Fold 682173 into 681727:$SAWH:description" "Confirming mirror refs after cleanup:$SADM:label"; do
  sa5n=${sa5c%%:*}; sa5r=${sa5c#*:}; sa5w=${sa5r%%:*}
  sa5r=$(printf '%s' "$sa5raw" | sacolall "$sa5n" "$sa5w"); [ "$sa5r" = OK ] || { echo "  ★ FAIL ${sa5c##*:} colour role: $sa5r"; sa5bad=1; }
done
sa5sep=$(printf '%s' "$sa5raw" | saglyph "$SASP")
[ "$sa5sep" = "│ 4/4 · 0/0 [ 1/1 ] 1/1" ] || { echo "  ★ FAIL structural glyphs in the structural grey role: [$sa5sep], want [│ 4/4 · 0/0 [ 1/1 ] 1/1]"; sa5bad=1; }
# (c) an Opus row and a Sonnet row in one payload: descriptions start at the same column (fixed-width marker and elapsed),
#     and nothing after them is padded, so ctx%, tokens and the model are printed at their own width (no padding to the
#     widest model name of the frame) and the two rows' │ need not line up. Sonnet's 200K window is red at 84% and its
#     (200K) marker, brackets included, is in the warning role.
sa5out=$(jq -cn --argjson a "$(sastart 45)" --argjson b "$(sastart 4500)" --argjson smp "$(sarep 100 16)" '{tasks:[
  {id:"a1", status:"running", model:"claude-opus-5[1m]", contextWindowSize:1000000, tokenCount:60000, startTime:$a, description:"Scan logs"},
  {id:"b2", status:"running", model:"claude-sonnet-5", contextWindowSize:200000, tokenCount:168000, startTime:$b, tokenSamples:$smp,
   description:"Build image and deliver OTA"}]}')
sa5o=$(sarun "$sa5out")
sa5o1=$(printf '%s' "$sa5o" | saraw a1 | nocol); sa5r2=$(printf '%s' "$sa5o" | saraw b2); sa5o2=$(printf '%s' "$sa5r2" | nocol)
[ "$sa5o1" = "RUN  [  45s] Scan logs │ 6% │ 60K │ Opus 5(1M)" ] || { echo "  ★ FAIL Opus row: wanted [RUN  [  45s] Scan logs │ 6% │ 60K │ Opus 5(1M)], got [$sa5o1]"; sa5bad=1; }
[ "$sa5o2" = "IDLE [1H15m] Build image and deliver OTA │ 84% │ 168K │ Sonnet 5(200K)" ] \
  || { echo "  ★ FAIL Sonnet row: wanted [IDLE [1H15m] Build image and deliver OTA │ 84% │ 168K │ Sonnet 5(200K)], got [$sa5o2]"; sa5bad=1; }
for sa5c in "84%:$SARD:84% on a 200K window" "(200K):$SAYL:(200K) window marker" "Sonnet 5:$SAMD:Sonnet model name"; do
  sa5n=${sa5c%%:*}; sa5r=${sa5c#*:}; sa5w=${sa5r%%:*}
  sa5r=$(printf '%s' "$sa5r2" | sacolall "$sa5n" "$sa5w"); [ "$sa5r" = OK ] || { echo "  ★ FAIL ${sa5c##*:} colour role: $sa5r"; sa5bad=1; }
done
# (d) machine-readable line by line: two classified tasks give two JSON objects, in input order, with exactly id+content
sa5j=$(printf '%s\n' "$sa5o" | sajsonl)
[ "$sa5j" = "OK 2" ] || { echo "  ★ FAIL two tasks did not give two clean JSON Lines records: [$sa5j]"; sa5bad=1; }
sa5ids=$(printf '%s\n' "$sa5o" | python3 -c 'import sys, json; print(" ".join(json.loads(l)["id"] for l in sys.stdin if l.strip()))')
[ "$sa5ids" = "a1 b2" ] || { echo "  ★ FAIL record order: [$sa5ids], want [a1 b2]"; sa5bad=1; }
# (e) a missing label drops the trailing cell and its separator: the row ends with the model cell, exactly three │, no ·
sa5e=$(sarun "$(samk claude-sonnet-5 1000000 DESCR '' '' 5000 running)" | saraw tid | nocol)
[ "$sa5e" = "${SAPFX}DESCR │ 1% │ 5K │ Sonnet 5(1M)" ] || { echo "  ★ FAIL missing label: [$sa5e]"; sa5bad=1; }
sa5n=$(printf '%s' "$sa5e" | python3 -c 'import sys; t = sys.stdin.read(); print("%d %d" % (t.count("│"), t.count("·")))')
[ "$sa5n" = "3 0" ] || { echo "  ★ FAIL missing label: [$sa5n] vertical bars and middle dots, want [3 0]: [$sa5e]"; sa5bad=1; }
# (f) the palette comes from the shared loader: under a light theme a FAIL marker carries the light RD bytes, and the
#     script defines no colour of its own. The light HOME is a separate fake HOME so no other section sees the theme.
SALIGHT="$WORK/sa-light-home"; mkdir -p "$SALIGHT/.claude"; printf '{"theme":"light"}\n' > "$SALIGHT/.claude.json"
SARDL=$( . "$SL/lib/render.sh"; _theme="light"; STYLE="$SASTYLE"; load_palette; printf '%s' "$RD" )
[ "$SARDL" != "$SARD" ] || { echo "  ★ FAIL light and dark RD are the same bytes, so the light-theme case proves nothing"; sa5bad=1; }
sa5l=$(printf '%s' "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 5000 failed)" | env HOME="$SALIGHT" bash "$SASCRIPT" | saraw tid)
sarole "$sa5l" 0 "$SARDL" "light-theme FAIL marker" || sa5bad=1
sa5lit=$(grep -c '38;2;' "$SASCRIPT")
[ "$sa5lit" -eq 0 ] || { echo "  ★ FAIL subagent-status-line.sh carries $sa5lit colour literal line(s) of its own"; sa5bad=1; }
[ "$sa5bad" -eq 0 ] && echo "  1M Opus example row (101 cols), cell colours + structural glyphs, Opus/Sonnet pair unpadded, JSON Lines order, missing label, light palette OK" || fail=1

echo "── SA6. SUBAGENT: Task status marker — classification table, the 15-pair IDLE rule, marker colours, unclassified status"
sa6bad=0
SA16=$(sarep 100 16)
sa6case() {  # $1=status ("" omits) $2=tokenSamples JSON ("" omits) $3=expected marker cell (padded) $4=what
  local got
  got=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 5000 "$1" '' "$2")" | saraw tid | nocol | sacell 0)
  [ "$got" = "$3" ] || { echo "  ★ FAIL $4: wanted marker [$3], got [$got]"; sa6bad=1; }
}
sa6case running "$SA16" "IDLE" "16 equal samples"
sa6case running "[100,100,100,100,100,100,100,100,90,90,90,90,90,90,90,90]" "IDLE" "16 samples, one decrease, no increase"
sa6case running "[100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,101]" "RUN " "16 samples, the last one greater"
sa6case running "[100,101,101,101,101,101,101,101,101,101,101,101,101,101,101,101]" "RUN " "16 samples, only the second greater than the first"
sa6case running "$(sarep 100 15)" "RUN " "15 equal samples (not enough evidence)"
sa6case running '[100,100,100,100,100,100,100,"100",100,100,100,100,100,100,100,100]' "RUN " "16 samples with one string"
sa6case running "" "RUN " "tokenSamples absent"
sa6case running "[1,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100,100]" "IDLE" "17 samples, only the last 16 compared"
sa6case pending "" "PEND" "pending"
sa6case paused "$SA16" "PAUS" "paused with 16 equal samples"
sa6case failed "$SA16" "FAIL" "failed"
sa6case killed "[1,2,3]" "KILL" "killed"
sa6case completed "$SA16" "DONE" "completed with 16 equal samples"
sa6case completed "" "DONE" "completed without samples"
# The status string is compared exactly and is never rendered.
sa6raw=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 5000 running)" | saraw tid | nocol)
case "$sa6raw" in *running*) echo "  ★ FAIL the payload status string was rendered: [$sa6raw]"; sa6bad=1 ;; esac
# Unclassified (absent, unknown, or a different case) → no record, so Claude Code keeps its default row; the control row
# next to it proves the guard, not a blackout.
for sa6st in mystery Running ABSENT; do
  if [ "$sa6st" = ABSENT ]; then sa6t='{"id":"tid","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":5000,"description":"DESCR","label":"LABEL"}'
  else sa6t='{"id":"tid","status":"'"$sa6st"'","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":5000,"description":"DESCR","label":"LABEL"}'; fi
  sa6o=$(sarun '{"columns":120,"tasks":['"$sa6t"','"$SACTL"']}')
  case "$sa6o" in *'"tid"'*) echo "  ★ FAIL a task with status [$sa6st] was emitted: [$sa6o]"; sa6bad=1 ;; esac
  sactl_check "$sa6o" || sa6bad=1
done
# Marker colours follow the class.
for sa6pair in "running|$SA16|IDLE|$SADM" "running||RUN|$SAGR" "completed||DONE|$SADM" "pending||PEND|$SADM" \
               "paused||PAUS|$SAOG" "failed||FAIL|$SARD" "killed||KILL|$SARD"; do
  sa6s=${sa6pair%%|*}; sa6r=${sa6pair#*|}; sa6smp=${sa6r%%|*}; sa6r=${sa6r#*|}; sa6m=${sa6r%%|*}; sa6want=${sa6r#*|}
  sa6c=$(sarun "$(samk claude-sonnet-5 1000000 DESCR LABEL 120 5000 "$sa6s" '' "$sa6smp")" | saraw tid)
  sarole "$sa6c" 0 "$sa6want" "$sa6m marker" || sa6bad=1
done
[ "$sa6bad" -eq 0 ] && echo "  14 classification cases, status never rendered, 3 unclassified shapes keep the default row, 7 marker colours OK" || fail=1

echo "── SA7. SUBAGENT: elapsed, context percentage and token cells — formats, thresholds, pending values, placeholders"
sa7bad=0
sa7cell() {  # $1=payload $2=logical cell index $3=expected cell (padding and brackets included) $4=what [$5=expected SGR]
  local raw got
  raw=$(sarun "$1" | saraw tid)
  got=$(printf '%s' "$raw" | nocol | sacell "$2")
  [ "$got" = "$3" ] || { echo "  ★ FAIL $4: wanted [$3], got [$got]"; sa7bad=1; return; }
  [ -z "${5-}" ] || sarole "$raw" "$2" "$5" "$4" || sa7bad=1
}
# elapsed: now - startTime, whole seconds, clamped at 0; under 60 s in seconds, from 60 s in fmt_dur's forms; the value
# right-aligned to five columns inside its brackets, the value grey (the brackets are checked in SA5)
for sa7p in "0|[   0s]" "45|[  45s]" "59|[  59s]" "60|[   1m]" "720|[  12m]" "4500|[1H15m]" "-100|[   0s]"; do
  sa7n=${sa7p%%|*}; sa7w=${sa7p#*|}
  sa7cell "$(samk claude-sonnet-5 1000000 D L 120 5000 running "$(sastart "$sa7n")")" 1 "$sa7w" "elapsed ${sa7n}s" "$SADM"
done
sa7cell "$(samk claude-sonnet-5 1000000 D L 120 5000 running)" 1 "[    -]" "elapsed with startTime absent"
sa7cell "$(samk claude-sonnet-5 1000000 D L 120 5000 pending)" 1 "[    -]" "elapsed with startTime absent on a pending row"
sa7cell "$(samk claude-sonnet-5 1000000 D L 120 5000 completed "$(sastart 720)")" 1 "[  12m]" "elapsed keeps counting on a completed row"
sa7cell '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":5000,"description":"D","label":"L","startTime":"abc"}]}' 1 "[    -]" "elapsed with a non-numeric startTime"
# context percentage: round half up of 100 * tokenCount / contextWindowSize, unpadded; red above 92 on a 1M window, above
# 80 below it
for sa7p in "128000|1000000|running|13%|$SAWH" "850000|1000000|running|85%|$SAWH" "920000|1000000|running|92%|$SAWH" \
            "930000|1000000|running|93%|$SARD" "168000|200000|paused|84%|$SARD" "160000|200000|running|80%|$SAWH" \
            "162000|200000|running|81%|$SARD" "|200000|running|-|$SAWH" "0|200000|pending|0%|$SADM" \
            "||pending|0%|$SADM" "950000|1000000|pending|95%|$SADM" "5000|1000000|running|1%|$SAWH" \
            "4999|1000000|running|0%|$SAWH" "5000||running|-|$SAWH" "5000|0|running|-|$SAWH" "60000|1000000|running|6%|$SAWH"; do
  sa7t=${sa7p%%|*}; sa7r=${sa7p#*|}; sa7win=${sa7r%%|*}; sa7r=${sa7r#*|}; sa7s=${sa7r%%|*}; sa7r=${sa7r#*|}
  sa7w=${sa7r%%|*}; sa7c=${sa7r#*|}
  sa7cell "$(samk claude-sonnet-5 "$sa7win" D L 120 "$sa7t" "$sa7s")" 2 "$sa7w" "ctx% tokens=[$sa7t] window=[$sa7win] $sa7s" "$sa7c"
done
sa7cell '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":"abc","description":"D","label":"L"}]}' 2 "-" "ctx% with a non-numeric tokenCount"
# token usage: fmt_tok with an uppercase K, unpadded; 0 prints 0; absent or unusable prints -, or 0 on a pending row
for sa7p in "9000|running|9K|$SAWH" "1200000|running|1.2M|$SAWH" "512|running|512|$SAWH" "0|running|0|$SAWH" \
            "128000|running|128K|$SAWH" "|running|-|$SAWH" "|pending|0|$SADM" "5000|pending|5K|$SADM" "60000|running|60K|$SAWH"; do
  sa7t=${sa7p%%|*}; sa7r=${sa7p#*|}; sa7s=${sa7r%%|*}; sa7r=${sa7r#*|}; sa7w=${sa7r%%|*}; sa7c=${sa7r#*|}
  sa7cell "$(samk claude-sonnet-5 1000000 D L 120 "$sa7t" "$sa7s")" 3 "$sa7w" "tokens [$sa7t] $sa7s" "$sa7c"
done
sa7cell '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":"abc","description":"D","label":"L"}]}' 3 "-" "tokens non-numeric"
sa7cell '{"columns":120,"tasks":[{"id":"tid","status":"running","model":"claude-sonnet-5","contextWindowSize":1000000,"tokenCount":"0262414","description":"D","label":"L"}]}' 3 "262K" "tokens with a leading zero (octal guard)"
# the missing-values row: no start time, no token count, no window → every missing value prints "-" in its place, and the
# model cell is the name alone
sa7m=$(sarun "$(samk claude-sonnet-5 '' D '' 120 '' running)" | saraw tid | nocol)
[ "$sa7m" = "RUN  [    -] D │ - │ - │ Sonnet 5" ] || { echo "  ★ FAIL missing-values row: wanted [RUN  [    -] D │ - │ - │ Sonnet 5], got [$sa7m]"; sa7bad=1; }
[ "$sa7bad" -eq 0 ] && echo "  bracketed elapsed table + placeholders, unpadded ctx% table with 80/92 thresholds and pending rows, token table with K/0/-/octal, missing-values row OK" || fail=1

echo "── SA8. SUBAGENT: Width is bounded by the reported column count — the settled narrowing order, per-row independence"
sa8bad=0
SA8D='Build image and deliver OTA'; SA8L='Polling build-final-2106.log for make_release DONE'
SA8H="IDLE [1H15m] $SA8D"; SA8S='6% │ 60K │ Opus 5(1M)'   # head (marker, elapsed, description) and stats group
sa8mk() { samk 'claude-opus-5[1m]' 1000000 "$SA8D" "$SA8L" "$1" 60000 running "$(sastart 4500)" "$SA16"; }
sa8row() {  # $1=columns $2=expected exact row $3=step name
  local got w
  got=$(sarun "$(sa8mk "$1")" | saraw tid | nocol)
  [ "$got" = "$2" ] || { echo "  ★ FAIL $3 at $1 columns: wanted [$2], got [$got]"; sa8bad=1; return; }
  w=$(printf '%s' "$got" | vw)
  [ "$w" -le "$1" ] || [ "$1" -lt 9 ] || { echo "  ★ FAIL width $w > $1: [$got]"; sa8bad=1; }
}
# Each step at the widths of the spec's table and at both boundary columns of its range.
sa8row 117 "$SA8H │ $SA8S │ $SA8L" "full row (117 and more)"
sa8row 116 "$SA8H │ $SA8S │ Polling build-final-2106.log for make_release DO…" "label truncated (69 to 116)"
sa8row 90  "$SA8H │ $SA8S │ Polling build-final-21…" "label truncated (69 to 116)"
sa8row 69  "$SA8H │ $SA8S │ P…" "label truncated (69 to 116)"
sa8row 68  "$SA8H │ $SA8S" "label dropped (64 to 68)"
sa8row 66  "$SA8H │ $SA8S" "label dropped (64 to 68)"
sa8row 64  "$SA8H │ $SA8S" "label dropped (64 to 68)"
sa8row 63  "$SA8H │ 6% │ Opus 5(1M)" "tokens dropped (58 to 63)"
sa8row 60  "$SA8H │ 6% │ Opus 5(1M)" "tokens dropped (58 to 63)"
sa8row 58  "$SA8H │ 6% │ Opus 5(1M)" "tokens dropped (58 to 63)"
sa8row 57  "$SA8H │ 6%" "model dropped (45 to 57)"
sa8row 50  "$SA8H │ 6%" "model dropped (45 to 57)"
sa8row 45  "$SA8H │ 6%" "model dropped (45 to 57)"
sa8row 44  "IDLE $SA8D │ 6%" "elapsed dropped (37 to 44)"
sa8row 40  "IDLE $SA8D │ 6%" "elapsed dropped (37 to 44)"
sa8row 37  "IDLE $SA8D │ 6%" "elapsed dropped (37 to 44)"
sa8row 36  "IDLE Build image and deliver O… │ 6%" "description truncated (12 to 36)"
sa8row 30  "IDLE Build image and del… │ 6%" "description truncated (12 to 36)"
sa8row 12  "IDLE B… │ 6%" "description truncated (12 to 36)"
sa8row 11  "IDLE │ 6%" "marker and ctx% only (11 and less)"
sa8row 10  "IDLE │ 6%" "marker and ctx% only (11 and less)"
# marker + ctx% survive even when they alone exceed the column count (Claude Code truncates what is left)
sa8row 5   "IDLE │ 6%" "marker and ctx% below their own width"
# no usable column count → no bounding
sa8u=$(sarun "$(sa8mk '')" | saraw tid | nocol)
[ "$sa8u" = "$SA8H │ $SA8S │ $SA8L" ] || { echo "  ★ FAIL unbounded row: [$sa8u]"; sa8bad=1; }
# every row is narrowed on its own: at 66 columns a short description keeps its token cell (label truncated) while a long
# one in the same payload has to give up tokens, model and elapsed and is truncated itself
sa8two=$(jq -cn --argjson st "$(sastart 4500)" --argjson smp "$SA16" '{columns:66, tasks:[
  {id:"short", status:"running", model:"claude-opus-5[1m]", contextWindowSize:1000000, tokenCount:60000, startTime:$st, tokenSamples:$smp,
   description:"short", label:"Polling build-final-2106.log for make_release DONE"},
  {id:"long", status:"running", model:"claude-opus-5[1m]", contextWindowSize:1000000, tokenCount:60000, startTime:$st, tokenSamples:$smp,
   description:"Build image and deliver OTA and then verify every partition", label:"Polling build-final-2106.log for make_release DONE"}]}')
sa8o=$(sarun "$sa8two")
sa8s=$(printf '%s' "$sa8o" | saraw short | nocol); sa8l=$(printf '%s' "$sa8o" | saraw long | nocol)
case "$sa8s" in "IDLE [1H15m] short │ 6% │ 60K │ Opus 5(1M) │ Polling"*…) ;; *) echo "  ★ FAIL short row at 66 columns: [$sa8s]"; sa8bad=1 ;; esac
case "$sa8l" in "IDLE Build image"*"… │ 6%") ;; *) echo "  ★ FAIL long row at 66 columns: [$sa8l]"; sa8bad=1 ;; esac
for sa8x in "$sa8s" "$sa8l"; do [ "$(printf '%s' "$sa8x" | vw)" -le 66 ] || { echo "  ★ FAIL row wider than 66: [$sa8x]"; sa8bad=1; }; done
# Row count, order and folding are left to Claude Code: seven classified tasks give seven non-empty records, in input order
sa8seven=$(jq -cn --argjson smp "$SA16" '{columns:120, tasks:[
  {id:"s1", status:"running", tokenSamples:$smp}, {id:"s2", status:"running"}, {id:"s3", status:"completed"},
  {id:"s4", status:"failed"}, {id:"s5", status:"killed"}, {id:"s6", status:"paused"}, {id:"s7", status:"pending"}]
  | map(. + {model:"claude-sonnet-5", contextWindowSize:1000000, tokenCount:5000, description:("task " + .id)})}')
sa8seo=$(sarun "$sa8seven")
sa8sev=$(printf '%s\n' "$sa8seo" | python3 -c '
import sys, json, re
out = []
for l in sys.stdin:
    if not l.strip(): continue
    o = json.loads(l); c = re.sub(r"\x1b\[[0-9;]*m", "", o["content"])
    out.append("%s:%s" % (o["id"], c[:4] if c else "<empty>"))
print(" ".join(out))')
[ "$sa8sev" = "s1:IDLE s2:RUN  s3:DONE s4:FAIL s5:KILL s6:PAUS s7:PEND" ] \
  || { echo "  ★ FAIL seven classified tasks: wanted [s1:IDLE s2:RUN  s3:DONE s4:FAIL s5:KILL s6:PAUS s7:PEND], got [$sa8sev]"; sa8bad=1; }
# One separator between all values, never doubled: " │ " is the row's only joiner, and a dropped label, token or model
# cell takes the " │ " before it. Four row shapes (the IDLE example with every cell, a PEND row, a row of "-" placeholders
# without a window, a FAIL row with a CJK description and no label), each narrowed on its own, at every column count from
# 120 down to 1: no row carries a middle dot, two │ with only spaces between them, or a trailing │. The row count is
# checked too, so a script that emits nothing cannot pass the guard.
sa8gp=$(jq -cn --argjson st "$(sastart 4500)" --argjson smp "$SA16" '{tasks:[
  {id:"g1", status:"running", model:"claude-opus-5[1m]", contextWindowSize:1000000, tokenCount:60000, startTime:$st, tokenSamples:$smp,
   description:"Build image and deliver OTA", label:"Polling build-final-2106.log for make_release DONE"},
  {id:"g2", status:"pending", model:"claude-haiku-4-5", contextWindowSize:200000, description:"Sweep stale state files", label:"Waiting"},
  {id:"g3", status:"running", model:"claude-sonnet-5", description:"Missing values", label:"no window, no tokens"},
  {id:"g4", status:"failed", model:"claude-sonnet-5", contextWindowSize:200000, tokenCount:9000, startTime:$st, description:"審查中繼防護設計"}]}')
sa8g=$(sa8gc=120; while [ "$sa8gc" -ge 1 ]; do sarun "{\"columns\":$sa8gc,${sa8gp#\{}"; echo; sa8gc=$((sa8gc - 1)); done | python3 -c '
import sys, json, re
n = 0
for l in sys.stdin:
    if not l.strip(): continue
    c = re.sub(r"\x1b\[[0-9;]*m", "", json.loads(l)["content"]); n += 1
    if "·" in c or re.search(r"│ *│", c) or c.rstrip().endswith("│"): print("bad row: [%s]" % c); sys.exit(0)
print("OK %d" % n)')
[ "$sa8g" = "OK 480" ] || { echo "  ★ FAIL separator guard (4 row shapes x 120 widths, want OK 480): $sa8g"; sa8bad=1; }
[ "$sa8bad" -eq 0 ] && echo "  IDLE table at 22 widths (every step and both range bounds), marker+ctx% floor, unbounded, per-row independence, 7 records in order, separator guard over 4 shapes x 120 widths OK" || fail=1

echo "── SA9. SUBAGENT: per-session state file — content, permissions, UUID gate, refusals, counting, mtime sweep"
# subagent-status-line.sh hands its per-class counts to the session line through ~/.claude/sl-subagents/<session_id>:
# one line "V1 <epoch> <FAIL> <KILL> <PAUS> <RUN> <IDLE> <PEND> <DONE>", written atomically on every invocation whose
# session_id is a real Claude Code UUID. Every case runs in its OWN fake HOME, so no case can see another's files, and
# the payloads carry no startTime, so stdout does not depend on the clock and can be compared byte for byte.
sa9bad=0
SA9SID=0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d
sa9n=0
sa9home() {  # → a fresh fake HOME holding an empty .claude, path in _h
  sa9n=$((sa9n + 1)); _h="$WORK/sa9-home-$sa9n"; mkdir -p "$_h/.claude"
}
sa9run() { printf '%s' "$2" | env HOME="$1" bash "$SASCRIPT"; }   # $1=HOME $2=payload → JSON Lines
sa9pay() {  # $1=session id ("ABSENT" omits the key) $2=JSON array of tasks → payload
  if [ "$1" = ABSENT ]; then jq -cn --argjson t "$2" '{columns:120, tasks:$t}'
  else jq -cn --arg s "$1" --argjson t "$2" '{session_id:$s, columns:120, tasks:$t}'; fi
}
sa9tasks() {  # $@="<kind>:<count>" with kind running|idle|pending|paused|failed|killed|completed|mystery → JSON array
  local a="" kind cnt i st smp
  for p in "$@"; do
    kind=${p%%:*}; cnt=${p#*:}; i=0
    while [ "$i" -lt "$cnt" ]; do
      st=$kind; smp=""; [ "$kind" != idle ] || { st=running; smp=",\"tokenSamples\":$SA16"; }
      a="$a${a:+,}{\"id\":\"$kind$i\",\"status\":\"$st\",\"model\":\"claude-sonnet-5\",\"contextWindowSize\":1000000,\"tokenCount\":5000,\"description\":\"task $kind $i\"$smp}"
      i=$((i + 1))
    done
  done
  printf '[%s]' "$a"
}
sa9line() {  # $1=state file $2=epoch lower bound $3=epoch upper bound → the counts after the epoch, or why not
  python3 -c '
import sys, re
try: b = open(sys.argv[1], "rb").read()
except Exception as e: print("unreadable: %s" % e.__class__.__name__); sys.exit(0)
m = re.fullmatch(rb"V1 (0|[1-9][0-9]*)((?: (?:0|[1-9][0-9]*)){7})\n", b)
if not m: print("malformed: %r" % b); sys.exit(0)
ep = int(m.group(1))
if not int(sys.argv[2]) <= ep <= int(sys.argv[3]): print("epoch %d outside [%s,%s]" % (ep, sys.argv[2], sys.argv[3])); sys.exit(0)
print(m.group(2).decode().strip())' "$1" "$2" "$3"
}
sa9mode() { stat -f '%Lp' "$1" 2>/dev/null || echo missing; }
SA9REF=$(sa9pay "$SA9SID" "$(sa9tasks running:2 idle:1 completed:1)")
# (a) RUN, RUN, IDLE, DONE → "V1 <now> 0 0 0 2 1 0 1", file 600 in a 700 directory
sa9home; sa9ha=$_h
sa9t0=$(date +%s); sa9out=$(sa9run "$sa9ha" "$SA9REF"); sa9t1=$(date +%s)
sa9f="$sa9ha/.claude/sl-subagents/$SA9SID"
sa9c=$(sa9line "$sa9f" "$sa9t0" "$sa9t1")
[ "$sa9c" = "0 0 0 2 1 0 1" ] || { echo "  ★ FAIL state file for RUN RUN IDLE DONE: wanted [0 0 0 2 1 0 1], got [$sa9c]"; sa9bad=1; }
[ "$(sa9mode "$sa9f")" = 600 ] || { echo "  ★ FAIL state file mode $(sa9mode "$sa9f"), want 600"; sa9bad=1; }
[ "$(sa9mode "$sa9ha/.claude/sl-subagents")" = 700 ] || { echo "  ★ FAIL state directory mode $(sa9mode "$sa9ha/.claude/sl-subagents"), want 700"; sa9bad=1; }
[ "$(printf '%s\n' "$sa9out" | sajsonl)" = "OK 4" ] || { echo "  ★ FAIL the four rows were not emitted next to the state write: [$sa9out]"; sa9bad=1; }
# stdout is byte-identical to the same run whose directory cannot be written, and that run writes nothing
sa9home; mkdir -m 500 "$_h/.claude/sl-subagents"
sa9ro=$(sa9run "$_h" "$SA9REF")
[ "$sa9ro" = "$sa9out" ] || { echo "  ★ FAIL stdout differs when the state directory is unwritable"; sa9bad=1; }
[ -z "$(ls -A "$_h/.claude/sl-subagents")" ] || { echo "  ★ FAIL something was written into an unwritable directory"; sa9bad=1; }
chmod 700 "$_h/.claude/sl-subagents"
# (b) every class in its own field, in the order FAIL KILL PAUS RUN IDLE PEND DONE, canonical decimals (10, not 010)
sa9home
sa9t0=$(date +%s); sa9run "$_h" "$(sa9pay "$SA9SID" "$(sa9tasks failed:1 killed:2 paused:3 running:10 idle:4 pending:5 completed:6)")" >/dev/null; sa9t1=$(date +%s)
sa9c=$(sa9line "$_h/.claude/sl-subagents/$SA9SID" "$sa9t0" "$sa9t1")
[ "$sa9c" = "1 2 3 10 4 5 6" ] || { echo "  ★ FAIL field order / canonical decimals: wanted [1 2 3 10 4 5 6], got [$sa9c]"; sa9bad=1; }
# (c) a session_id that is not a real Claude Code UUID writes nothing — not even the directory — and the rows still render
for sa9sid in sl-sepdemo ../x '' ABSENT 0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D "$SA9SID-x"; do
  sa9home
  sa9o=$(sa9run "$_h" "$(sa9pay "$sa9sid" "$(sa9tasks running:1)")")
  [ ! -e "$_h/.claude/sl-subagents" ] || { echo "  ★ FAIL session id [$sa9sid] created $(ls -A "$_h/.claude/sl-subagents" | head -3)"; sa9bad=1; }
  [ "$(printf '%s\n' "$sa9o" | sajsonl)" = "OK 1" ] || { echo "  ★ FAIL session id [$sa9sid] lost its row: [$sa9o]"; sa9bad=1; }
done
# (d) refused paths: nothing written through them, nothing repaired or removed, stdout unchanged
sa9home; mkdir "$_h/elsewhere"; ln -s "$_h/elsewhere" "$_h/.claude/sl-subagents"
sa9o=$(sa9run "$_h" "$SA9REF")
[ -L "$_h/.claude/sl-subagents" ] && [ -z "$(ls -A "$_h/elsewhere")" ] || { echo "  ★ FAIL written through a linked state directory"; sa9bad=1; }
[ "$sa9o" = "$sa9out" ] || { echo "  ★ FAIL stdout changed with a linked state directory"; sa9bad=1; }
sa9home; printf 'keep\n' > "$_h/.claude/sl-subagents"
sa9o=$(sa9run "$_h" "$SA9REF")
[ -f "$_h/.claude/sl-subagents" ] && [ "$(cat "$_h/.claude/sl-subagents")" = keep ] || { echo "  ★ FAIL a plain file at the directory path was touched"; sa9bad=1; }
[ "$sa9o" = "$sa9out" ] || { echo "  ★ FAIL stdout changed with a plain file at the directory path"; sa9bad=1; }
sa9home; mkdir -m 700 "$_h/.claude/sl-subagents"; printf 'orig\n' > "$_h/target"; ln -s "$_h/target" "$_h/.claude/sl-subagents/$SA9SID"
sa9o=$(sa9run "$_h" "$SA9REF")
[ -L "$_h/.claude/sl-subagents/$SA9SID" ] && [ "$(cat "$_h/target")" = orig ] || { echo "  ★ FAIL written through a linked entry"; sa9bad=1; }
[ "$(ls -A "$_h/.claude/sl-subagents")" = "$SA9SID" ] || { echo "  ★ FAIL leftover next to a linked entry: [$(ls -A "$_h/.claude/sl-subagents")]"; sa9bad=1; }
[ "$sa9o" = "$sa9out" ] || { echo "  ★ FAIL stdout changed with a linked entry"; sa9bad=1; }
sa9home; mkdir -p -m 700 "$_h/.claude/sl-subagents/$SA9SID"
sa9o=$(sa9run "$_h" "$SA9REF")
[ -d "$_h/.claude/sl-subagents/$SA9SID" ] && [ -z "$(ls -A "$_h/.claude/sl-subagents/$SA9SID")" ] || { echo "  ★ FAIL a directory at the entry path was written into"; sa9bad=1; }
[ "$(ls -A "$_h/.claude/sl-subagents")" = "$SA9SID" ] || { echo "  ★ FAIL leftover next to a directory entry: [$(ls -A "$_h/.claude/sl-subagents")]"; sa9bad=1; }
[ "$sa9o" = "$sa9out" ] || { echo "  ★ FAIL stdout changed with a directory at the entry path"; sa9bad=1; }
# An existing temp path: the temp name carries the writer's $$, and `exec` keeps the pid, so the wrapper below plants
# ".<sid>.<its own pid>" and then becomes the script under that same pid.
sa9home; mkdir -m 700 "$_h/.claude/sl-subagents"
sa9o=$(printf '%s' "$SA9REF" | env HOME="$_h" SA9SID="$SA9SID" bash -c 'printf "half" > "$HOME/.claude/sl-subagents/.$SA9SID.$$"; exec bash "$0"' "$SASCRIPT")
sa9tmp=$(ls -A "$_h/.claude/sl-subagents")
case "$sa9tmp" in ".$SA9SID."[0-9]*) [ "$(cat "$_h/.claude/sl-subagents/$sa9tmp")" = half ] || { echo "  ★ FAIL an existing temp file was overwritten"; sa9bad=1; } ;;
  *) echo "  ★ FAIL an existing temp path was not refused, the directory holds [$sa9tmp]"; sa9bad=1 ;; esac
[ "$sa9o" = "$sa9out" ] || { echo "  ★ FAIL stdout changed with an existing temp path"; sa9bad=1; }
# (e) counting depends on classification alone: a failed task without a model gets no record but is counted
sa9home
sa9o=$(sa9run "$_h" "$(sa9pay "$SA9SID" '[{"id":"ok","status":"running","model":"claude-sonnet-5","description":"has a model"},{"id":"nomodel","status":"failed","description":"no model"}]')")
sa9ids=$(printf '%s\n' "$sa9o" | python3 -c 'import sys, json; print(" ".join(json.loads(l)["id"] for l in sys.stdin if l.strip()))')
[ "$sa9ids" = ok ] || { echo "  ★ FAIL records for running + model-less failed: [$sa9ids], want [ok]"; sa9bad=1; }
sa9c=$(sa9line "$_h/.claude/sl-subagents/$SA9SID" 0 9999999999)
[ "$sa9c" = "1 0 0 1 0 0 0" ] || { echo "  ★ FAIL model-less failed task not counted: wanted [1 0 0 1 0 0 0], got [$sa9c]"; sa9bad=1; }
# eight tasks: five running, a completed background agent, a running nested subagent, and a mystery status → total 7,
# more than the five rows Claude Code draws before it folds
sa9home
sa9eight=$(jq -cn --argjson a "$(sa9tasks running:5 completed:1 mystery:1)" '$a + [{id:"nested", status:"running", model:"claude-sonnet-5", contextWindowSize:1000000, tokenCount:5000, description:"nested subagent of running0"}]')
sa9run "$_h" "$(sa9pay "$SA9SID" "$sa9eight")" >/dev/null
sa9c=$(sa9line "$_h/.claude/sl-subagents/$SA9SID" 0 9999999999)
[ "$sa9c" = "0 0 0 6 0 0 1" ] || { echo "  ★ FAIL eight tasks with one mystery: wanted [0 0 0 6 0 0 1], got [$sa9c]"; sa9bad=1; }
# (f) first write of a session sweeps files older than 86400 s by mtime alone; links, directories and young files stay
SA9OLD=$(date -v-2d +%Y%m%d%H%M.%S); SA9NEW=$(date -v-10S +%Y%m%d%H%M.%S)
sa9home; sa9d="$_h/.claude/sl-subagents"; mkdir -m 700 "$sa9d"
printf 'V1 1700000000 0 0 0 1 0 0 0\n' > "$sa9d/11111111-1111-4111-8111-111111111111"; touch -t "$SA9OLD" "$sa9d/11111111-1111-4111-8111-111111111111"
printf 'garbage\n' > "$sa9d/22222222-2222-4222-8222-222222222222"; touch -t "$SA9OLD" "$sa9d/22222222-2222-4222-8222-222222222222"
printf 'garbage\n' > "$sa9d/33333333-3333-4333-8333-333333333333"; touch -t "$SA9NEW" "$sa9d/33333333-3333-4333-8333-333333333333"
printf 'V1 17' > "$sa9d/.44444444-4444-4444-8444-444444444444.12345"; touch -t "$SA9OLD" "$sa9d/.44444444-4444-4444-8444-444444444444.12345"
printf 'V1 17' > "$sa9d/.55555555-5555-4555-8555-555555555555.12346"; touch -t "$SA9NEW" "$sa9d/.55555555-5555-4555-8555-555555555555.12346"
printf 'V1 1700000000 0 0 0 1 0 0 0\n' > "$_h/linktarget"; touch -t "$SA9OLD" "$_h/linktarget"
ln -s "$_h/linktarget" "$sa9d/66666666-6666-4666-8666-666666666666"; touch -h -t "$SA9OLD" "$sa9d/66666666-6666-4666-8666-666666666666"
mkdir "$sa9d/77777777-7777-4777-8777-777777777777"; printf 'inner\n' > "$sa9d/77777777-7777-4777-8777-777777777777/f"
touch -t "$SA9OLD" "$sa9d/77777777-7777-4777-8777-777777777777/f" "$sa9d/77777777-7777-4777-8777-777777777777"
sa9t0=$(date +%s); sa9run "$_h" "$SA9REF" >/dev/null; sa9t1=$(date +%s)
[ "$(sa9line "$sa9d/$SA9SID" "$sa9t0" "$sa9t1")" = "0 0 0 2 1 0 1" ] || { echo "  ★ FAIL this session's entry was not written on the sweeping run"; sa9bad=1; }
[ ! -e "$sa9d/11111111-1111-4111-8111-111111111111" ] || { echo "  ★ FAIL two-day-old valid entry kept"; sa9bad=1; }
[ ! -e "$sa9d/22222222-2222-4222-8222-222222222222" ] || { echo "  ★ FAIL two-day-old garbage entry kept"; sa9bad=1; }
[ -f "$sa9d/33333333-3333-4333-8333-333333333333" ] || { echo "  ★ FAIL 10-second-old garbage entry removed (content must never decide)"; sa9bad=1; }
[ ! -e "$sa9d/.44444444-4444-4444-8444-444444444444.12345" ] || { echo "  ★ FAIL two-day-old temp file kept"; sa9bad=1; }
[ -f "$sa9d/.55555555-5555-4555-8555-555555555555.12346" ] || { echo "  ★ FAIL 10-second-old temp file removed (another writer may be mid-write)"; sa9bad=1; }
[ -L "$sa9d/66666666-6666-4666-8666-666666666666" ] && [ "$(cat "$_h/linktarget")" = "V1 1700000000 0 0 0 1 0 0 0" ] \
  || { echo "  ★ FAIL two-day-old symbolic link or its target removed"; sa9bad=1; }
[ -f "$sa9d/77777777-7777-4777-8777-777777777777/f" ] || { echo "  ★ FAIL two-day-old directory or its contents removed"; sa9bad=1; }
# a steady-state write (this session's entry already present) sweeps nothing
sa9home; sa9d="$_h/.claude/sl-subagents"; mkdir -m 700 "$sa9d"
printf 'V1 1700000000 0 0 0 1 0 0 0\n' > "$sa9d/$SA9SID"
printf 'V1 1700000000 0 0 0 1 0 0 0\n' > "$sa9d/11111111-1111-4111-8111-111111111111"; touch -t "$SA9OLD" "$sa9d/11111111-1111-4111-8111-111111111111"
sa9t0=$(date +%s); sa9run "$_h" "$SA9REF" >/dev/null; sa9t1=$(date +%s)
[ "$(sa9line "$sa9d/$SA9SID" "$sa9t0" "$sa9t1")" = "0 0 0 2 1 0 1" ] || { echo "  ★ FAIL steady-state write did not refresh this session's entry"; sa9bad=1; }
[ -f "$sa9d/11111111-1111-4111-8111-111111111111" ] || { echo "  ★ FAIL a steady-state write swept another session's two-day-old entry"; sa9bad=1; }
[ "$sa9bad" -eq 0 ] && echo "  content + 600/700, unwritable dir, canonical order, 6 refused ids, 5 refused paths, counting, mtime sweep OK" || fail=1

# ── SUBAGENT SUMMARY LINE (SUB1-SUB8) ───────────────────────────────────────────────────────────────────────
# While the summary-line total is greater than zero, statusline-command.sh prints one summary line below the session line:
# "<total> agents = <state entries> │ reused <N>". The panel classes (failed killed paused running idle pending) come from
# this session's ~/.claude/sl-subagents/<session_id> (written by subagent-status-line.sh, SA9) while it is fresh and
# well-formed; agents_top, agents_gone and reused come from this session's token cache line (written by tokens_update,
# X3-RU2). resumable = max(DONE, agents_top - active), gone = agents_gone, total = active + resumable + gone; a zero total
# leaves exactly today's single line. Every frame below carries HOME="$FAKE_HOME" (or its own fake HOME). The frames carry
# no transcript, so no detached recompute rewrites a seeded cache line, and no clock-dependent segment unless a case says
# so, so two frames of the same input can be compared byte for byte.
SUBSID=$SA9SID
SUBDIR="$FAKE_HOME/.claude/sl-subagents"
SUBFULL='7 agents = 1 failed · 1 paused · 3 running · 1 idle · 1 pending'
SACY=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$CY" )
subjson() {  # $1=session id → a session-line frame without rate limits, transcript or cost (no clock-dependent text)
  jq -cn --arg cwd "$GREPO" --arg s "$1" '{workspace:{current_dir:$cwd, project_dir:$cwd},
    model:{display_name:"Opus 4.8 (1M context)"}, context_window:{used_percentage:6.2},
    session_id:$s, session_name:"summary line fixture"}'
}
SUBJ=$(subjson "$SUBSID")
subseed() {  # $1=the seven counts "FAIL KILL PAUS RUN IDLE PEND DONE" $2=epoch offset from now in s (negative = past) [$3=session id]
  mkdir -p "$SUBDIR" && chmod 700 "$SUBDIR"
  printf 'V1 %s %s\n' "$(( $(date +%s) + $2 ))" "$1" > "$SUBDIR/${3:-$SUBSID}"
}
subraw() {  # $1=exact entry content, printf %b escapes honoured → this session's entry
  mkdir -p "$SUBDIR" && chmod 700 "$SUBDIR"
  printf '%b' "$1" > "$SUBDIR/$SUBSID"
}
subclear() { rm -rf "$SUBDIR"; }
subcounts() {  # $1=agents_top $2=agents_gone $3=reused [$4=session id] → this session's twelve-field token cache line, no tokens
  printf 'T %s 0 0 0 0 0 0 %s %s %s 0\n' "${4:-$SUBSID}" "$1" "$2" "$3" > "$TKC"
}
subnocounts() { rm -f "$TKC"; }
subsync() { local s; s=$(date +%s); while [ "$(date +%s)" = "$s" ]; do sleep 0.02; done; }   # start of a fresh second
subframe() {  # $1=COLUMNS [$2=payload, default $SUBJ] → stdout in $WORK/sub.out, stderr in $WORK/sub.err
  printf '%s' "${2:-$SUBJ}" | env COLUMNS="$1" HOME="$FAKE_HOME" bash "$SL/statusline-command.sh" >"$WORK/sub.out" 2>"$WORK/sub.err"
}
subpick() {  # $1=summary|session [$2=output file, default $WORK/sub.out] → that line, raw, no newline ("" when there is none)
  # Which line is which comes from SUB_LINE_POS (SUBPOS, read from the script at the top of this file), never from position.
  python3 -c '
import sys
want, path, pos = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(path, "rb").read().decode("utf-8", "replace").split("\n")
if lines and lines[-1] == "": lines.pop()
if len(lines) == 1: summ, sess = "", lines[0]
elif len(lines) == 2: summ, sess = (lines[1], lines[0]) if pos == "below" else (lines[0], lines[1])
else: summ = sess = "<%d lines>" % len(lines)
sys.stdout.write(summ if want == "summary" else sess)' "$1" "${2:-$WORK/sub.out}" "$SUBPOS"
}
subnl() { grep -c '' "${1:-$WORK/sub.out}"; }   # number of output lines
subglyphs() {  # stdin=raw summary line → "= a/b · c/d │ e/f": per separator glyph, how many are drawn in SP of all
  python3 -c "$SAPY"'
import sys
text, roles = savis(sys.stdin.read()); want = sys.argv[1]; out = []
for g in "=·│":
    hits = [roles[j] for j in range(len(text)) if text[j] == g]
    out.append("%s %d/%d" % (g, sum(1 for r in hits if r == want), len(hits)))
print(" ".join(out))' "$SASP"
}
subends() {  # stdin=raw summary line → rc 0 when it starts and ends with ESC [ 0 m
  local s; s=$(cat); case "$s" in $'\033[0m'*$'\033[0m') return 0 ;; esac; return 1
}

echo "── SUB1. SUMMARY LINE: below the unchanged session line, '<total> agents = …' in the settled order, '│ reused N', colour roles, resets"
sub1bad=0
subclear; subnocounts; subframe 140; cp "$WORK/sub.out" "$WORK/sub1.base"
sub1case() {  # $1=label $2=expected visible summary line → the frame just rendered: two lines, the session line first and
  #           byte-identical to the frame without state and without counts, the summary second, resets at both ends
  local s; s=$(subpick summary)
  [ "$(subnl)" = 2 ] || { echo "  ★ FAIL SUB1 $1: $(subnl) line(s), want 2: [$(nocol < "$WORK/sub.out")]"; sub1bad=1; }
  [ "$(printf '%s' "$s" | nocol)" = "$2" ] || { echo "  ★ FAIL SUB1 $1: [$(printf '%s' "$s" | nocol)], want [$2]"; sub1bad=1; }
  head -n 1 "$WORK/sub.out" | cmp -s - "$WORK/sub1.base" \
    || { echo "  ★ FAIL SUB1 $1: the first line is not the session line of the frame without state and counts: [$(head -n 1 "$WORK/sub.out" | nocol)]"; sub1bad=1; }
  [ -n "$s" ] && [ "$(sed -n 2p "$WORK/sub.out")" = "$s" ] || { echo "  ★ FAIL SUB1 $1: the summary line is not the second line"; sub1bad=1; }
  printf '%s' "$s" | subends || { echo "  ★ FAIL SUB1 $1: the summary line does not start and end with ESC [ 0 m: $(printf '%q' "$s")"; sub1bad=1; }
  [ ! -s "$WORK/sub.err" ] || { echo "  ★ FAIL SUB1 $1: stderr [$(head -c 200 "$WORK/sub.err")]"; sub1bad=1; }
}
# the user's two examples: agents running, and every agent finished
subseed "0 0 0 1 0 0 0" 0; subcounts 3 2 3; subframe 140; sub1case "agents running" "5 agents = 1 running · 2 resumable · 2 gone │ reused 3"
subclear; subcounts 3 2 3; subframe 140; sub1case "every agent finished" "5 agents = 3 resumable · 2 gone │ reused 3"
# the settled order, panel classes only
subnocounts; subseed "1 0 1 3 1 1 0" 0; subframe 140; sub1case "full distribution" "$SUBFULL"
sub1s=$(subpick summary)
for sub1c in "7 agents:$SAWH" "1 failed:$SARD" "1 paused:$SAOG" "3 running:$SAGR" "1 idle:$SADM" "1 pending:$SADM"; do
  sub1r=$(printf '%s' "$sub1s" | sacolall "${sub1c%%:*}" "${sub1c#*:}")
  [ "$sub1r" = OK ] || { echo "  ★ FAIL SUB1 colour of [${sub1c%%:*}]: $sub1r"; sub1bad=1; }
done
sub1r=$(printf '%s' "$sub1s" | subglyphs); [ "$sub1r" = "= 1/1 · 4/4 │ 0/0" ] || { echo "  ★ FAIL SUB1 separator roles: [$sub1r], want [= 1/1 · 4/4 │ 0/0]"; sub1bad=1; }
# the shipped order: SUB_LINE_POS=below
[ "$SUBPOS" = below ] || { echo "  ★ FAIL SUB1 shipped SUB_LINE_POS is [$SUBPOS], want below"; sub1bad=1; }
# only non-zero states appear, and a zero reused count adds no reuse part
subseed "0 0 0 3 0 0 0" 0; subcounts 3 0 0; subframe 140; sub1case "only non-zero states, reused 0" "3 agents = 3 running"
subnocounts; subseed "0 0 0 1 0 0 0" 0; subframe 140; sub1case "a single agent" "1 agent = 1 running"
# a completed task is resumable, never done
subseed "0 0 0 2 0 0 1" 0; subcounts 3 0 0; subframe 140; sub1case "a completed task" "3 agents = 2 running · 1 resumable"
case "$(subpick summary | nocol)" in *done*) echo "  ★ FAIL SUB1 the word done appears: [$(subpick summary | nocol)]"; sub1bad=1 ;; esac
# every state at once at 140 columns: each entry (count included) in its role, the total and the reuse part in WH, and the
# =, every · and the │ in SP
subseed "1 1 1 1 1 1 1" 0; subcounts 7 1 1; subframe 140
sub1case "every state" "8 agents = 1 failed · 1 killed · 1 paused · 1 running · 1 idle · 1 pending · 1 resumable · 1 gone │ reused 1"
sub1s=$(subpick summary)
for sub1c in "8 agents:$SAWH" "1 failed:$SARD" "1 killed:$SARD" "1 paused:$SAOG" "1 running:$SAGR" "1 idle:$SADM" "1 pending:$SADM" \
             "1 resumable:$SACY" "1 gone:$SADM" "reused 1:$SAWH"; do
  sub1r=$(printf '%s' "$sub1s" | sacolall "${sub1c%%:*}" "${sub1c#*:}")
  [ "$sub1r" = OK ] || { echo "  ★ FAIL SUB1 colour of [${sub1c%%:*}]: $sub1r"; sub1bad=1; }
done
sub1r=$(printf '%s' "$sub1s" | subglyphs); [ "$sub1r" = "= 1/1 · 7/7 │ 1/1" ] || { echo "  ★ FAIL SUB1 separator roles (every state): [$sub1r], want [= 1/1 · 7/7 │ 1/1]"; sub1bad=1; }
subclear; subnocounts
[ "$sub1bad" -eq 0 ] && echo "  SUB1 the two user examples, settled order, non-zero only, singular, done shown as resumable, ten colour roles + SP glyphs, session line first and unchanged, resets OK" || fail=1

echo "── SUB2. SUMMARY LINE ABSENT: zero total (unusable state, zero counts, reuse alone); an unusable state never changes a counted line"
# With no counted agent, every case must leave the output byte-identical to the same frame rendered with no state file and
# no cache line: one line, empty stderr.
sub2bad=0
subclear; subnocounts; subframe 140; cp "$WORK/sub.out" "$WORK/sub2.base"
[ "$(subnl "$WORK/sub2.base")" = 1 ] && [ ! -s "$WORK/sub.err" ] || { echo "  ★ FAIL SUB2 baseline frame is not one clean line"; sub2bad=1; }
sub2chk() {  # $1=case label [$2=baseline output file] → assert on the frame just rendered
  cmp -s "$WORK/sub.out" "${2:-$WORK/sub2.base}" \
    || { echo "  ★ FAIL SUB2 $1: output differs from the frame without a state file: [$(head -c 300 "$WORK/sub.out" | nocol)]"; sub2bad=1; }
  [ "$(subnl)" = 1 ] || { echo "  ★ FAIL SUB2 $1: $(subnl) output lines, want 1"; sub2bad=1; }
  [ ! -s "$WORK/sub.err" ] || { echo "  ★ FAIL SUB2 $1: stderr [$(head -c 200 "$WORK/sub.err")]"; sub2bad=1; }
}
subclear; subframe 140; sub2chk "no file"
subseed "0 0 0 0 0 0 0" 0; subframe 140; sub2chk "total zero"
subseed "0 0 0 3 0 0 0" -21; subframe 140; sub2chk "written 21 s ago"
subsync; subseed "0 0 0 3 0 0 0" 6; subframe 140; sub2chk "written 6 s in the future"
subraw "V1 $(date +%s) 0 0 0 3\n"; subframe 140; sub2chk "wrong field count"
subraw "V1 $(date +%s) 0 0 0 3 x 0 0\n"; subframe 140; sub2chk "non-digit field"
subraw "V1 $(date +%s) 0 0 0 08 0 0 0\n"; subframe 140; sub2chk "leading zero 08"
subraw "V1 $(date +%s) 0 0 0 010 0 0 0\n"; subframe 140; sub2chk "leading zero 010"
subraw "V1 $(date +%s)  0 0 0 3 0 0 0\n"; subframe 140; sub2chk "double space"
subraw "V1 $(date +%s) 0 0 0 \033[31m3 0 0 0\n"; subframe 140; sub2chk "escape sequence"
subraw "V1 $(date +%s) 0 0 0 \302\2333 0 0 0\n"; subframe 140; sub2chk "C1 byte"
subraw "V1 $(date +%s) 0 0 0 $(head -c 4096 /dev/zero | tr '\0' '1') 0 0 0\n"; subframe 140; sub2chk "4 KB line"
subclear; mkdir -p "$WORK/sub2t"; printf 'V1 %s 0 0 0 3 0 0 0\n' "$(date +%s)" > "$WORK/sub2t/target"
mkdir -m 700 "$SUBDIR"; ln -s "$WORK/sub2t/target" "$SUBDIR/$SUBSID"; subframe 140; sub2chk "linked entry"
subclear; mkdir -p "$WORK/sub2d"; printf 'V1 %s 0 0 0 3 0 0 0\n' "$(date +%s)" > "$WORK/sub2d/$SUBSID"
ln -s "$WORK/sub2d" "$SUBDIR"; subframe 140; sub2chk "linked directory"
rm -f "$SUBDIR"; printf 'V1 %s 0 0 0 3 0 0 0\n' "$(date +%s)" > "$SUBDIR"; subframe 140; sub2chk "plain file at the directory path"
rm -f "$SUBDIR"; mkdir -p -m 700 "$SUBDIR/$SUBSID"; subframe 140; sub2chk "directory at the entry path"
subclear; subseed "0 0 0 3 0 0 0" 0 11111111-1111-4111-8111-111111111111; subframe 140; sub2chk "another session's file"
subclear; subframe 140 "$(subjson sl-sepdemo)"; cp "$WORK/sub.out" "$WORK/sub2.base2"
subseed "0 0 0 3 0 0 0" 0 sl-sepdemo; subframe 140 "$(subjson sl-sepdemo)"; sub2chk "non-UUID session id" "$WORK/sub2.base2"
# zero counts in the cache line, and a reuse count alone, add nothing either
subclear; subseed "0 0 0 0 0 0 0" 0; subcounts 0 0 0; subframe 140; sub2chk "total zero, counts 0 0 0"
subclear; subcounts 0 0 2; subframe 140; sub2chk "a reuse count alone (agents_top 0, agents_gone 0, reused 2)"
subnocounts
# the fresh-sandbox example: no sl-subagents directory and no token cache at all (SUB8 holds it against the base build)
SUB2FH="$WORK/sub2fresh"; mkdir -p "$SUB2FH/.claude"
printf '%s' "$(subjson 0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d)" | env COLUMNS=140 HOME="$SUB2FH" bash "$SL/statusline-command.sh" >"$WORK/sub.out" 2>"$WORK/sub.err"
[ "$(subnl)" = 1 ] && [ ! -s "$WORK/sub.err" ] && [ "$(tail -c 1 "$WORK/sub.out" | od -An -tx1 | tr -d ' ')" = 0a ] \
  || { echo "  ★ FAIL SUB2 fresh sandbox: not one newline-terminated line with empty stderr: [$(nocol < "$WORK/sub.out")]"; sub2bad=1; }
# With a counted agent, an unusable state file counts as no state at all: the frame equals the same frame without the file,
# and that frame carries the summary line built from the counts alone. Only digits the command formats reach the terminal.
subclear; subcounts 2 0 0; subframe 140; cp "$WORK/sub.out" "$WORK/sub2.cnt"
[ "$(subnl "$WORK/sub2.cnt")" = 2 ] && [ "$(subpick summary "$WORK/sub2.cnt" | nocol)" = "2 agents = 2 resumable" ] \
  || { echo "  ★ FAIL SUB2 no state, agents_top 2: [$(nocol < "$WORK/sub2.cnt")], want the session line and [2 agents = 2 resumable]"; sub2bad=1; }
sub2cnt() {  # $1=case label → the frame just rendered equals the counted frame without a state file, two lines, empty stderr
  cmp -s "$WORK/sub.out" "$WORK/sub2.cnt" \
    || { echo "  ★ FAIL SUB2 $1: output differs from the same frame without the state file: [$(head -c 300 "$WORK/sub.out" | nocol)]"; sub2bad=1; }
  [ "$(subnl)" = 2 ] && [ "$(subpick summary | nocol)" = "2 agents = 2 resumable" ] \
    || { echo "  ★ FAIL SUB2 $1: [$(nocol < "$WORK/sub.out")], want the session line and [2 agents = 2 resumable]"; sub2bad=1; }
  [ ! -s "$WORK/sub.err" ] || { echo "  ★ FAIL SUB2 $1: stderr [$(head -c 200 "$WORK/sub.err")]"; sub2bad=1; }
}
subseed "0 0 0 1 0 0 0" -21; subframe 140; sub2cnt "stale state RUN 1, agents_top 2"
subraw "V1 $(date +%s) 0 0 0 \033[31m3 0 0 0\n"; subframe 140; sub2cnt "escape sequence, agents_top 2"
subraw "V1 $(date +%s) 0 0 0 \302\2333 0 0 0\n"; subframe 140; sub2cnt "C1 byte, agents_top 2"
subraw "V1 $(date +%s) 0 0 0 $(head -c 4096 /dev/zero | tr '\0' '1') 0 0 0\n"; subframe 140; sub2cnt "4 KB line, agents_top 2"
subraw "V1 $(date +%s) 0 0 0 08 0 0 0\n"; subframe 140; sub2cnt "leading zero 08, agents_top 2"
# hostile counts in the cache line read as 0: no shell arithmetic error, nothing on stderr, the panel class alone
subclear; subseed "0 0 0 1 0 0 0" 0; printf 'T %s 0 0 0 0 0 0 08 x 12345678901 0\n' "$SUBSID" > "$TKC"; subframe 140
[ "$(subnl)" = 2 ] && [ "$(subpick summary | nocol)" = "1 agent = 1 running" ] && [ ! -s "$WORK/sub.err" ] \
  || { echo "  ★ FAIL SUB2 cache counts 08 x 12345678901: [$(nocol < "$WORK/sub.out")] stderr [$(head -c 200 "$WORK/sub.err")], want [1 agent = 1 running] and empty stderr"; sub2bad=1; }
subclear; subnocounts
[ "$sub2bad" -eq 0 ] && echo "  SUB2 18 unusable states + zero counts + reuse alone + fresh sandbox: one line, identical; with agents_top 2 five unusable states change nothing; hostile counts read as 0 OK" || fail=1

echo "── SUB3. SUMMARY LINE NARROWING: full, without gone and reuse, total + failed/killed/paused, total alone, nothing; '=' only when all add up"
sub3bad=0
sub3t() {  # $1=table $2=state counts $3="agents_top agents_gone reused" or none, then "<drawable width>:<expected>" pairs
  local t=$1 st=$2 c=$3 p d w g; shift 3
  for p; do
    d=${p%%:*}; w=${p#*:}
    subclear; subnocounts; subseed "$st" 0
    [ "$c" = none ] || subcounts $c
    subframe $(( d + EDGE_PAD ))
    g=$(subpick summary | nocol)
    [ "$g" = "$w" ] || { echo "  ★ FAIL SUB3 $t, drawable width $d: [$g], want [$w]"; sub3bad=1; }
  done
}
sub3t "five tiers" "0 0 1 1 0 0 0" "4 2 3" \
  "65:6 agents = 1 paused · 1 running · 2 resumable · 2 gone │ reused 3" "64:6 agents · 1 paused · 1 running · 2 resumable" \
  "45:6 agents · 1 paused · 1 running · 2 resumable" "44:6 agents · 1 paused" "19:6 agents · 1 paused" "18:6 agents" "8:6 agents" "7:"
# the · after the total of a narrowed form is drawn in SP like every joiner
subclear; subseed "0 0 1 1 0 0 0" 0; subcounts 4 2 3; subframe $(( 64 + EDGE_PAD ))
sub3r=$(subpick summary | subglyphs); [ "$sub3r" = "= 0/0 · 3/3 │ 0/0" ] || { echo "  ★ FAIL SUB3 separator roles of the second form: [$sub3r], want [= 0/0 · 3/3 │ 0/0]"; sub3bad=1; }
sub3t "second form without a gone entry" "0 0 0 1 0 0 0" "3 0 3" \
  "45:3 agents = 1 running · 2 resumable │ reused 3" "44:3 agents = 1 running · 2 resumable" "34:3 agents = 1 running · 2 resumable" \
  "33:3 agents" "8:3 agents" "7:"
sub3t "panel classes only" "1 0 1 3 1 1 0" none \
  "63:$SUBFULL" "62:7 agents · 1 failed · 1 paused" "30:7 agents · 1 failed · 1 paused" "29:7 agents" "8:7 agents" "7:"
subclear; subseed "0 0 1 1 0 0 0" 0; subcounts 4 2 3; subframe 0
[ "$(subpick summary | nocol)" = "6 agents = 1 paused · 1 running · 2 resumable · 2 gone │ reused 3" ] \
  || { echo "  ★ FAIL SUB3 unavailable width: [$(subpick summary | nocol)], want the full form unbounded"; sub3bad=1; }
# no failed, killed or paused entry: the third form has nothing to add, so a width too narrow for the first two gives the
# total alone
sub3t "no critical class" "0 0 0 3 1 0 0" none "10:4 agents"
subclear; subnocounts
[ "$sub3bad" -eq 0 ] && echo "  SUB3 five tiers at 65/64/45/44/19/18/8/7, second form keeps '=' without gone (45/44/34/33/8/7), panel only (63/62/30/29/8/7), unavailable → full, RUN+IDLE at 10 → total OK" || fail=1

echo "── SUB4. SUMMARY LINE vs THE 14-STEP ORDER: the first line is the unchanged session line at every width, the summary fits"
# A fixture that walks the sacrifice order: git, effort, a long session name, the 7d window (1D6H30m out, so its countdown
# reads 1D6H for half an hour either way and two frames a second apart cannot differ). State and counts give
# "11 agents = 1 failed · 1 paused · 3 running · 1 idle · 1 pending · 2 resumable · 2 gone │ reused 3", so every form shows up.
sub4bad=0
SUB4J=$(jq -cn --arg cwd "$GREPO" --arg s "$SUBSID" '{workspace:{current_dir:$cwd, project_dir:$cwd},
  model:{display_name:"Opus 4.8 (1M context)"}, context_window:{used_percentage:3}, effort:{level:"high"},
  rate_limits:{seven_day:{used_percentage:86, resets_at:(now+109800|floor)}}, session_id:$s,
  session_name:"a long session name so the right half degrades across the whole sweep"}')
for sub4c in 200 160 140 130 120 110 100 90 80 70 60 53 50 40 30 27 24 20 17 13 12 11 10 9 8 5 4 3 2; do
  subclear; subnocounts; subframe "$sub4c" "$SUB4J"; cp "$WORK/sub.out" "$WORK/sub4.a"
  subseed "1 0 1 3 1 1 0" 0; subcounts 9 2 3; subframe "$sub4c" "$SUB4J"
  [ "$(subnl "$WORK/sub4.a")" = 1 ] || { echo "  ★ FAIL SUB4 C=$sub4c the frame without state and counts has $(subnl "$WORK/sub4.a") lines"; sub4bad=1; }
  head -n 1 "$WORK/sub.out" | cmp -s - "$WORK/sub4.a" || { echo "  ★ FAIL SUB4 C=$sub4c the first line differs from the frame without state and counts"; sub4bad=1; }
  sub4s=$(sed -n 2p "$WORK/sub.out")
  if [ $(( sub4c - EDGE_PAD )) -ge 9 ]; then
    [ "$(subnl)" = 2 ] && [ -n "$sub4s" ] || { echo "  ★ FAIL SUB4 C=$sub4c no second line although '11 agents' fits"; sub4bad=1; }
    [ "$(printf '%s' "$sub4s" | vw)" -le $(( sub4c - EDGE_PAD )) ] || { echo "  ★ FAIL SUB4 C=$sub4c summary line wider than $(( sub4c - EDGE_PAD )): [$(printf '%s' "$sub4s" | nocol)]"; sub4bad=1; }
  else
    [ "$(subnl)" = 1 ] || { echo "  ★ FAIL SUB4 C=$sub4c summary line printed although '11 agents' cannot fit: [$(printf '%s' "$sub4s" | nocol)]"; sub4bad=1; }
  fi
done
subclear; subnocounts
[ "$sub4bad" -eq 0 ] && echo "  SUB4 200..2 cols: first line = the session line unchanged by the summary line, summary second and within the drawable width OK" || fail=1

echo "── SUB5. FRESHNESS: the subagent command writes the state, the next frame shows it; after it goes stale the counted agents stay"
sub5bad=0
SUB5SID=$(printf '%s' "$SAREAL1" | jq -r .session_id)
SUB5J=$(subjson "$SUB5SID")
sub5shift() {  # $1=seconds → move the entry's written epoch that far into the past
  local v="" ep="" rest=""
  [ -f "$SUBDIR/$SUB5SID" ] || return 0     # no entry written: the frame's own assertion reports it (set -u would abort here)
  IFS=' ' read -r v ep rest < "$SUBDIR/$SUB5SID"
  case "$ep" in ''|*[!0-9]*) return 0 ;; esac
  printf '%s %s %s\n' "$v" "$(( ep - $1 ))" "$rest" > "$SUBDIR/$SUB5SID"
}
sub5chk() {  # $1=what $2=expected summary line → the frame just rendered is two lines, the second one $2
  [ "$(subnl)" = 2 ] && [ "$(sed -n 2p "$WORK/sub.out" | nocol)" = "$2" ] \
    || { echo "  ★ FAIL SUB5 $1: [$(nocol < "$WORK/sub.out")], want the session line and below it [$2]"; sub5bad=1; }
}
subclear; subnocounts; sarun "$SAREAL1" >/dev/null
subframe 140 "$SUB5J"; sub5chk "captured payload → state file → summary line" "1 agent = 1 running"
sub5shift 19; subframe 140 "$SUB5J"; sub5chk "a write 19 s old" "1 agent = 1 running"
# a write 30 s old no longer counts; the finished agent's transcript does, so the line stays
sarun "$SAREAL1" >/dev/null; sub5shift 30; subcounts 1 0 0 "$SUB5SID"; subframe 140 "$SUB5J"
sub5chk "a write 30 s old, agents_top 1" "1 agent = 1 resumable"
# the same stale write with no agent counted: no summary line
subnocounts; subframe 140 "$SUB5J"
[ "$(subnl)" = 1 ] && [ -z "$(subpick summary)" ] || { echo "  ★ FAIL SUB5 a write 30 s old with no counted agent still shows: [$(nocol < "$WORK/sub.out")]"; sub5bad=1; }
# the counts are one recompute behind: a second top-level transcript appears after the cache line was written
SUB5T="$WORK/sub5t"; mkdir -p "$SUB5T/subagents"
printf '{"type":"user","message":{"role":"user","content":"hi"}}\n' > "$SUB5T.jsonl"
printf '{"type":"assistant","message":{"id":"m1"}}\n' > "$SUB5T/subagents/agent-$A1.jsonl"
printf '{"type":"assistant","message":{"id":"m2"}}\n' > "$SUB5T/subagents/agent-$A2.jsonl"
SUB5JT=$(printf '%s' "$SUB5J" | jq -c --arg t "$SUB5T.jsonl" '.transcript_path=$t')
subclear; subcounts 1 0 0 "$SUB5SID"
mkdir "$TKC.lock"   # a fresh lock: the frame's detached recompute starts and backs off, so this frame reads the old line
subframe 140 "$SUB5JT"; wtoksettle
sub5chk "cache line agents_top 1, two transcripts on disk" "1 agent = 1 resumable"
rmdir "$TKC.lock"
( export HOME="$FAKE_HOME"; . "$SL/lib/collect.sh"; tokens_update "$SUB5T.jsonl" "$SUB5SID" "$(date +%s)" )
subframe 140 "$SUB5JT"; wtoksettle
sub5chk "the next frame, after the recompute has run" "2 agents = 2 resumable"
# the frame itself starts that recompute: with the old line back and no lock, its detached job rewrites the line
subcounts 1 0 0 "$SUB5SID"; subframe 140 "$SUB5JT"; wtoksettle
[ "$(awk -v s="$SUB5SID" '$1=="T" && $2==s {print $9}' "$TKC" 2>/dev/null)" = 2 ] \
  || { echo "  ★ FAIL SUB5 a frame did not start the recompute: [$(awk -v s="$SUB5SID" '$1=="T" && $2==s' "$TKC" 2>/dev/null)]"; sub5bad=1; }
subclear; subnocounts; rm -rf "$TKC.lock"
[ "$sub5bad" -eq 0 ] && echo "  SUB5 payload → state → line, kept at 19 s; at 30 s the counted agent stays (resumable), none counted → gone; counts one recompute behind, started by the frame OK" || fail=1

echo "── SUB6. SUMMARY LINE COST: no added process on the session line or in the recompute, exactly one (mv) on the subagent command"
# (a) PATH shims log every external command a run starts. Each run has its own fake HOME so the detached jobs of other
#     sections cannot leave records behind, and every run waits for its own detached jobs before the next one starts.
sub6bad=0
SUB6H="$WORK/sub6home"; mkdir -p "$SUB6H/.claude"
SUB6SHIM="$WORK/sub6shim"; mkdir -p "$SUB6SHIM"
for sub6c in awk basename cat chmod cksum cut date dirname find git grep head jq ln md5 mkdir mv od openssl perl pgrep ps \
             python3 rm rmdir sed shasum sleep sort stat stty tail touch tr uniq wc; do
  sub6p=$(command -v "$sub6c" 2>/dev/null); case "$sub6p" in /*) ;; *) continue ;; esac
  printf '#!/bin/bash\nprintf "%%s\\n" %s >> "$SUB6LOG"\nexec %s "$@"\n' "$sub6c" "$sub6p" > "$SUB6SHIM/$sub6c"; chmod +x "$SUB6SHIM/$sub6c"
done
sub6settle() { local n=0; while [ "$n" -lt 30 ] && pgrep -f "$SL/(statusline-command|subagent-status-line)\.sh" >/dev/null 2>&1; do sleep 0.1; n=$((n+1)); done; }
sub6frame() {  # $1=log file → one session-line frame of $SUBJ in $SUB6H, every external command logged
  : > "$1"
  printf '%s' "$SUBJ" | env PATH="$SUB6SHIM:$PATH" SUB6LOG="$1" COLUMNS=140 HOME="$SUB6H" bash "$SL/statusline-command.sh" >/dev/null 2>&1
  sub6settle
}
sub6sa() {  # $1=log file $2=payload → one subagent-command run in $SUB6H, every external command logged
  : > "$1"
  printf '%s' "$2" | env PATH="$SUB6SHIM:$PATH" SUB6LOG="$1" HOME="$SUB6H" bash "$SASCRIPT" >/dev/null 2>&1
  sub6settle
}
sub6diff() {  # $1=log $2=log → "<cmd> +n" / "<cmd> -n" for every command started a different number of times, "same" if none
  python3 -c '
import sys, collections
a = collections.Counter(open(sys.argv[1]).read().split()); b = collections.Counter(open(sys.argv[2]).read().split())
d = ["%s %+d" % (k, b[k] - a[k]) for k in sorted(set(a) | set(b)) if a[k] != b[k]]
print(" ".join(d) if d else "same")' "$1" "$2"
}
sub6settle
sub6frame "$WORK/sub6.warm"
sub6frame "$WORK/sub6.a"
mkdir -p -m 700 "$SUB6H/.claude/sl-subagents"
printf 'V1 %s 1 0 1 3 1 1 0\n' "$(date +%s)" > "$SUB6H/.claude/sl-subagents/$SUBSID"
printf 'T %s 0 0 0 0 0 0 9 2 3 0\n' "$SUBSID" > "$SUB6H/.claude/sl-tokens-cache"
sub6frame "$WORK/sub6.b"
[ -s "$WORK/sub6.a" ] || { echo "  ★ FAIL SUB6 the shims logged nothing, so the trace is not running"; sub6bad=1; }
sub6r=$(sub6diff "$WORK/sub6.a" "$WORK/sub6.b")
[ "$sub6r" = same ] || { echo "  ★ FAIL SUB6 a fresh state file plus agent counts 9 2 3 change the session line's external commands: $sub6r"; sub6bad=1; }
SUB6SA=$(printf '%s' "$SAREAL1" | jq -c '.session_id="'"$SUBSID"'"')
rm -f "$SUB6H/.claude/sl-subagents/$SUBSID"   # the entry frame b was seeded with; the subagent command must write its own
sub6sa "$WORK/sub6.sa0" "$SUB6SA"        # first write of the run: creates the entry
[ -f "$SUB6H/.claude/sl-subagents/$SUBSID" ] || { echo "  ★ FAIL SUB6 the subagent command wrote no state entry"; sub6bad=1; }
sub6sa "$WORK/sub6.sau" "$SUB6SA"        # steady state: the entry is present
sub6sa "$WORK/sub6.san" "$(printf '%s' "$SAREAL1" | jq -c '.session_id="sl-sepdemo"')"   # no write at all
sub6r=$(sub6diff "$WORK/sub6.san" "$WORK/sub6.sau")
[ "$sub6r" = "mv +1" ] || { echo "  ★ FAIL SUB6 subagent command with its entry present vs no write: [$sub6r], want [mv +1]"; sub6bad=1; }
# (c) The detached recompute starts the same external commands as the base build's, on the recompute call and on the
#     gate-hit call that follows it, on a session with two top-level transcripts, one ended Workflow run with two worker
#     transcripts and its snapshot, and one successful SendMessage resume in the main transcript. So the counts add no
#     process, and the main transcript is read by no more jq invocations than before.
tkreset; tksess sub6
tkfile "sub6/subagents/agent-$A1.jsonl"; tkfile "sub6/subagents/agent-$A2.jsonl"
tkfile "sub6/subagents/workflows/$R1/agent-$W1.jsonl"; tkfile "sub6/subagents/workflows/$R1/agent-$W2.jsonl"; tkfile "sub6/workflows/$R1.json"
{ tksend toolu_c1; tkresult toolu_c1 "$TKRES"; } >> "$TKS/sub6.jsonl"
sub6tu() {  # $1=collect.sh to source $2=fake HOME $3=log file → one tokens_update on the fixture, every external command logged
  local n; n=$(date +%s); : > "$3"; mkdir -p "$2/.claude"
  ( export HOME="$2" SUB6LOG="$3"; PATH="$SUB6SHIM:$PATH"; . "$1"; tokens_update "$TKS/sub6.jsonl" sess-sub6 "$n" ) >/dev/null 2>&1
}
if [ "$SUBBASE_OK" = yes ]; then
  rm -rf "$WORK/sub6tb" "$WORK/sub6tn"
  sub6tu "$WORK/base/lib/collect.sh" "$WORK/sub6tb" "$WORK/sub6.tb1"; sub6tu "$WORK/base/lib/collect.sh" "$WORK/sub6tb" "$WORK/sub6.tb2"
  sub6tu "$SL/lib/collect.sh" "$WORK/sub6tn" "$WORK/sub6.tn1"; sub6tu "$SL/lib/collect.sh" "$WORK/sub6tn" "$WORK/sub6.tn2"
  grep -qx jq "$WORK/sub6.tn1" && ! grep -qx jq "$WORK/sub6.tn2" \
    || { echo "  ★ FAIL SUB6(c) the two recompute calls are not a recompute then a gate hit: [$(tr '\n' ' ' < "$WORK/sub6.tn1")] / [$(tr '\n' ' ' < "$WORK/sub6.tn2")]"; sub6bad=1; }
  sub6r=$(sub6diff "$WORK/sub6.tb1" "$WORK/sub6.tn1")
  [ "$sub6r" = same ] || { echo "  ★ FAIL SUB6(c) the recompute starts other external commands than the base build's: $sub6r"; sub6bad=1; }
  sub6r=$(sub6diff "$WORK/sub6.tb2" "$WORK/sub6.tn2")
  [ "$sub6r" = same ] || { echo "  ★ FAIL SUB6(c) the gate-hit call starts other external commands than the base build's: $sub6r"; sub6bad=1; }
  [ "$(awk '$2=="sess-sub6" {print $9, $10, $11}' "$WORK/sub6tn/.claude/sl-tokens-cache" 2>/dev/null)" = "2 2 1" ] \
    || { echo "  ★ FAIL SUB6(c) the traced recompute did not count 2 2 1: [$(cat "$WORK/sub6tn/.claude/sl-tokens-cache" 2>/dev/null)]"; sub6bad=1; }
else
  echo "  ★ FAIL SUB6(c) the base build is unavailable, so the recompute's processes cannot be compared"; sub6bad=1
fi
# (b) Timings, measured and printed, not asserted: a fraction of a millisecond of budget is far inside the jitter of a
#     ~30 ms frame on a shared machine. The whole-process medians make a regression visible; the in-process figure is the
#     summary line's own share (read_tokens + read_sub_state + build_sub_line, 1000 calls per sample, median of 5 samples)
#     with a fresh state file and counts 9 2 3 against neither, which the spec bounds at 0.3 ms.
python3 - "$SL" "$SUB6H" "$SUBSID" "$SUBJ" "$SUB6SA" "$(printf '%s' "$SAREAL1" | jq -c '.session_id="sl-sepdemo"')" <<'PYTIME'
import sys, os, subprocess, time, statistics
sl, home, sid, frame, sa_uuid, sa_none = sys.argv[1:7]
env = dict(os.environ, HOME=home, COLUMNS="140")
entry = os.path.join(home, ".claude", "sl-subagents", sid)
cache = os.path.join(home, ".claude", "sl-tokens-cache")
def med(script, payload, seed):
    ts = []
    for _ in range(11):
        if seed is True:
            with open(entry, "w") as f: f.write("V1 %d 1 0 1 3 1 1 0\n" % int(time.time()))
            with open(cache, "w") as f: f.write("T %s 0 0 0 0 0 0 9 2 3 0\n" % sid)
        elif seed is False:
            for p in (entry, cache):
                if os.path.exists(p): os.remove(p)
        t = time.perf_counter()
        subprocess.run(["bash", script], input=payload.encode(), env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ts.append((time.perf_counter() - t) * 1000)
    return statistics.median(ts)
s0 = med(os.path.join(sl, "statusline-command.sh"), frame, False)
s1 = med(os.path.join(sl, "statusline-command.sh"), frame, True)
a0 = med(os.path.join(sl, "subagent-status-line.sh"), sa_none, None)
a1 = med(os.path.join(sl, "subagent-status-line.sh"), sa_uuid, None)
print("  NOTE SUB6(b) medians of 11 (measured, not asserted): session line %.1f ms without state or counts, %.1f ms with (%+.1f); "
      "subagent command %.1f ms without a write, %.1f ms with (%+.1f)" % (s0, s1, s1 - s0, a0, a1, a1 - a0))
PYTIME
sub6ip() {  # $1=with|without → seconds for 1000 calls of the summary line's per-frame work, one sample
  ( export HOME="$SUB6H"; . "$SL/lib/collect.sh"; . "$SL/lib/render.sh"
    RIGHT_ALIGN=true; EDGE_PAD=4; term_cols=140; _theme=""; STYLE="$SASTYLE"; load_palette; session_id=$SUBSID; now=$(date +%s)
    mkdir -p -m 700 "$SUB6H/.claude/sl-subagents"
    if [ "$1" = with ]; then
      printf 'V1 %s 1 0 1 3 1 1 0\n' "$now" > "$SUB6H/.claude/sl-subagents/$SUBSID"
      printf 'T %s 0 0 0 0 0 0 9 2 3 0\n' "$SUBSID" > "$SUB6H/.claude/sl-tokens-cache"
    else rm -f "$SUB6H/.claude/sl-subagents/$SUBSID" "$SUB6H/.claude/sl-tokens-cache"; fi
    TIMEFORMAT=%R; i=0
    { time while [ "$i" -lt 1000 ]; do read_tokens; read_sub_state; build_sub_line; i=$((i + 1)); done; } 2>&1 )
}
sub6w=""; sub6o=""
for _ in 1 2 3 4 5; do sub6w="$sub6w $(sub6ip with)"; sub6o="$sub6o $(sub6ip without)"; done
python3 -c '
import sys, statistics
w = statistics.median(float(x) for x in sys.argv[1].split()); o = statistics.median(float(x) for x in sys.argv[2].split())
print("  NOTE SUB6(d) in-process, median of 5 x 1000 calls (measured, not asserted): %.3f ms per frame with a fresh state file and counts 9 2 3, %.3f ms with neither, %+.3f ms (bound 0.3)" % (w, o, w - o))' "$sub6w" "$sub6o"
rm -f "$SUB6H/.claude/sl-subagents/$SUBSID" "$SUB6H/.claude/sl-tokens-cache"
sub6settle; tkreset
[ "$sub6bad" -eq 0 ] && echo "  SUB6 session line starts the same commands with state + counts; recompute and gate hit start the base build's commands; subagent command starts exactly one more (mv) OK" || fail=1

echo "── SUB7. DERIVATION: resumable = max(DONE, agents_top - active), gone = agents_gone, total = active + resumable + gone"
sub7bad=0
sub7() {  # $1=label $2=state: seven counts, "stale:<seven counts>" or absent $3="agents_top agents_gone" or none $4=expected line ("" = none)
  local g
  subclear; subnocounts
  case "$2" in absent) ;; stale:*) subseed "${2#stale:}" -21 ;; *) subseed "$2" 0 ;; esac
  [ "$3" = none ] || subcounts ${3% *} ${3#* } 0
  subframe 140; g=$(subpick summary | nocol)
  [ "$g" = "$4" ] || { echo "  ★ FAIL SUB7 $1: [$g], want [${4:-no summary line}]"; sub7bad=1; }
  [ -n "$4" ] || [ "$(subnl)" = 1 ] || { echo "  ★ FAIL SUB7 $1: $(subnl) lines, want 1"; sub7bad=1; }
}
sub7 "RUN 1 fresh, 3 2" "0 0 0 1 0 0 0" "3 2" "5 agents = 1 running · 2 resumable · 2 gone"
sub7 "absent, 3 2" absent "3 2" "5 agents = 3 resumable · 2 gone"
sub7 "stale, 3 2" "stale:0 0 0 1 0 0 0" "3 2" "5 agents = 3 resumable · 2 gone"
sub7 "RUN 1 fresh, its transcript not yet counted" "0 0 0 1 0 0 0" "0 0" "1 agent = 1 running"
sub7 "RUN 2 and DONE 1 fresh, no cache line yet" "0 0 0 2 0 0 1" none "3 agents = 2 running · 1 resumable"
sub7 "FAIL 1 and RUN 1 fresh, 2 0" "1 0 0 1 0 0 0" "2 0" "2 agents = 1 failed · 1 running"
sub7 "RUN 1 and DONE 2 fresh, 2 0 (DONE above agents_top - active)" "0 0 0 1 0 0 2" "2 0" "3 agents = 1 running · 2 resumable"
sub7 "absent, 0 0" absent "0 0" ""
subclear; subnocounts
[ "$sub7bad" -eq 0 ] && echo "  SUB7 derivation table: 5 / 5 / 5 / 1 / 3 / 2 / 3 agents and none, as the spec rows say OK" || fail=1

echo "── SUB8. BOUNDARY vs THE BASE BUILD: no usable state and no counted agent → byte-identical; counted agents → same first line + summary"
# The README's sample frame at 140 columns, each build in its own sandbox HOME with no sl-subagents directory.
sub8bad=0
SUB8RD=$(jq -cn --arg cwd "$GREPO" '{workspace:{current_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"}, context_window:{used_percentage:42}}')
SUB8SID=0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d
SUB8RS=$(printf '%s' "$SUB8RD" | jq -c --arg s "$SUB8SID" '.session_id=$s')
sub8pair() {  # $1=payload $2=token cache line ("" = no cache file) → $WORK/sub8.base and $WORK/sub8.this
  local h
  for h in base this; do rm -rf "$WORK/sub8h.$h"; mkdir -p "$WORK/sub8h.$h/.claude"; [ -z "$2" ] || printf '%s\n' "$2" > "$WORK/sub8h.$h/.claude/sl-tokens-cache"; done
  printf '%s' "$1" | env COLUMNS=140 HOME="$WORK/sub8h.base" bash "$WORK/base/statusline-command.sh" >"$WORK/sub8.base" 2>/dev/null
  printf '%s' "$1" | env COLUMNS=140 HOME="$WORK/sub8h.this" bash "$SL/statusline-command.sh" >"$WORK/sub8.this" 2>"$WORK/sub8.err"
}
sub8same() {  # $1=label → both builds printed the same single line, byte for byte
  cmp -s "$WORK/sub8.base" "$WORK/sub8.this" && [ "$(subnl "$WORK/sub8.this")" = 1 ] && [ ! -s "$WORK/sub8.err" ] \
    || { echo "  ★ FAIL SUB8 $1: base [$(nocol < "$WORK/sub8.base")] this [$(nocol < "$WORK/sub8.this")], want one identical line"; sub8bad=1; }
}
if [ "$SUBBASE_OK" = yes ]; then
  sub8pair "$SUB8RD" ""; sub8same "sample frame, no session id, no token cache"
  sub8pair "$SUB8RS" ""; sub8same "sample frame with session id $SUB8SID, no token cache (the fresh sandbox)"
  sub8pair "$SUB8RS" "T $SUB8SID 0 0 0 0 0 0 0 0 2 0"; sub8same "agents_top 0, agents_gone 0, reused 2"
  sub8pair "$SUB8RS" "T $SUB8SID 0 0 0 0 0 0 2 0 0 0"
  [ "$(subnl "$WORK/sub8.base")" = 1 ] && [ "$(subnl "$WORK/sub8.this")" = 2 ] && head -n 1 "$WORK/sub8.this" | cmp -s - "$WORK/sub8.base" \
    && [ "$(sed -n 2p "$WORK/sub8.this" | nocol)" = "2 agents = 2 resumable" ] && [ ! -s "$WORK/sub8.err" ] \
    || { echo "  ★ FAIL SUB8 agents_top 2: base [$(nocol < "$WORK/sub8.base")] this [$(nocol < "$WORK/sub8.this")], want the base line and below it [2 agents = 2 resumable]"; sub8bad=1; }
else
  echo "  ★ FAIL SUB8 the base build is unavailable (git archive $SUBBASE_REV failed and SL_BASE_DIR is unset)"; sub8bad=1
fi
[ "$sub8bad" -eq 0 ] && echo "  SUB8 sample frame: no cache, fresh sandbox, reused 2 alone → identical to the base build; agents_top 2 → base line + [2 agents = 2 resumable] OK" || fail=1

# NOSESS (change drop-session-segment) The line has no session segment: neither the session name nor a bracketed six-hex
# reference ever reaches it, before the session-name hook names a session or after, with or without a registry record; the
# worktree segment stays. Every frame here goes through nswrap.sh, which plants a registry record under the wrapper's own $$
# (the statusline's $PPID), so a build that still derived a reference from it would find it and show it.
echo "── NOSESS. NO SESSION SEGMENT: no session name and no [six-hex] reference on the line, [wt:NAME] kept, every frame = the base build's empty-name, no-registry frame"
nsbad=0
# NOSESS-0 the pinned base build must be there, or every comparison below would compare the new build with nothing.
[ "$NOSESSBASE_OK" = yes ] \
  || { echo "  ★ FAIL NOSESS-0 the base build is missing (git archive $NOSESSBASE_REV failed and SL_NOSESSBASE_DIR is unset)"; nsbad=1; }
NSREF=7921c3                           # sha256("session:/tmp/cc-socks/88429.sock") starts with 7921c3: what the base build derives
NSPRE="Session-name-top-border-followup 實機確認"       # an auto title before the hook names the session: no reference in it
NSHOOK="claude-76 [$NSREF] Subagents lifecycle and SendMessage gap"   # the name the hook sets
NSH="$WORK/nshome"; mkdir -p "$NSH/.claude"
mkdir -p "$WORK/nsreg"
printf '%s\n' '{"sessionId":"5e6f","pid":4242,"cwd":"/x","name":"macos-54","messagingSocketPath":"/tmp/cc-socks/88429.sock","status":"idle"}' > "$WORK/nsreg/good.json"
nshost='/tmp/cc-socks/'$'\033''[1mAAAAAAAA'$'\302\233''AAAAAAAA.sock'   # raw ESC and raw U+009B in the one field the base build read
jq -cn --arg p "$nshost" '{messagingSocketPath:$p}' > "$WORK/nsreg/hostile.json"
# Hermetic repository named "repo" whose tracked change renders "main* +12/-3", and a directory "notes" outside any repository.
NSREPO="$WORK/ns/repo"; NSNOTES="$WORK/ns/notes"; mkdir -p "$NSREPO" "$NSNOTES"
nsgit() { git -C "$NSREPO" -c user.name=sl-test -c user.email=sl-test@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
nsgit init -q >/dev/null 2>&1; nsgit symbolic-ref HEAD refs/heads/main
seq 1 20 > "$NSREPO/list.txt"; nsgit add list.txt; nsgit commit -q --no-verify -m base >/dev/null 2>&1
{ seq 4 20; seq 101 112; } > "$NSREPO/list.txt"      # three lines removed, twelve added
git -C "$NSNOTES" rev-parse --git-dir >/dev/null 2>&1 && { echo "  ★ FAIL NOSESS-0 [$NSNOTES] sits inside a git repository"; nsbad=1; }
nsjson() {  # $1=cwd $2=session_name $3=worktree name ("" = none) → frame JSON with no rate limits, transcript or last-msg (time-invariant)
  jq -cn --arg cwd "$1" --arg sn "$2" --arg wt "$3" '
    { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
      context_window:{used_percentage:6}, session_id:"ns-selftest", session_name:$sn }
    + (if $wt == "" then {} else {worktree:{name:$wt}} end)'
}
cat > "$WORK/nswrap.sh" <<'NW'
#!/bin/bash
# Render frames whose claude pid is THIS script's $$. $1=build root $2=HOME $3=registry payload file ("-" plants none)
# $4=space-separated COLUMNS list $5=statusline JSON $6=output prefix → $6.c<COLUMNS> (+ .err, .rc) and $6.f1, a first frame
# rendered before the list. With a record planted, the list waits up to 2 s for a peer cache entry to appear, which is what a
# build that derives the reference writes after its first frame; the build under test never writes one, so it waits it out.
sl=$1; home=$2; payload=$3; colslist=$4; json=$5; out=$6
rm -rf "$home/.claude/sessions" "$home/.claude/sl-peer-ref"
mkdir -p "$home/.claude/sessions"
[ "$payload" = "-" ] || cp "$payload" "$home/.claude/sessions/$$.json"
frame() {   # $1=COLUMNS $2=output file
    printf '%s' "$json" | env COLUMNS="$1" HOME="$home" bash "$sl/statusline-command.sh" > "$2" 2> "$2.err"
    printf '%s\n' "$?" > "$2.rc"
}
frame 200 "$out.f1"
if [ "$payload" != "-" ]; then
    n=0; while [ "$n" -lt 20 ] && [ ! -s "$home/.claude/sl-peer-ref/$$" ]; do sleep 0.1; n=$((n+1)); done
fi
for c in $colslist; do frame "$c" "$out.c$c"; done
sleep 0.3                          # a detached job forked by the frames would land in this window and show up as a cache entry
ls -A "$home/.claude/sl-peer-ref" > "$out.entries" 2>/dev/null || : > "$out.entries"
[ -e "$home/.claude/sl-peer-ref" ] && printf 'present\n' > "$out.peerdir" || printf 'absent\n' > "$out.peerdir"
NW
nswrap() { bash "$WORK/nswrap.sh" "$@"; }   # nswrap.sh's arguments
nsframe() {  # $1=frame file $2=COLUMNS $3=label → one line within the drawable width, empty stderr, exit status 0
  [ "$(grep -c '' "$1")" = 1 ] || { echo "  ★ FAIL $3: $(grep -c '' "$1") lines, want 1"; nsbad=1; }
  [ "$2" = 0 ] || [ "$(vw < "$1")" -le $(( $2 - EDGE_PAD )) ] || { echo "  ★ FAIL $3: width $(vw < "$1") exceeds the drawable $(( $2 - EDGE_PAD ))"; nsbad=1; }
  [ ! -s "$1.err" ] || { echo "  ★ FAIL $3: stderr [$(cat "$1.err")]"; nsbad=1; }
  [ "$(cat "$1.rc" 2>/dev/null)" = 0 ] || { echo "  ★ FAIL $3: exit status $(cat "$1.rc" 2>/dev/null)"; nsbad=1; }
}
nsclean() {  # $1=label $2=plain line $3=session name → no bracketed six-hex token and no word of the name's title on the line
  case "$2" in *\[[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\]*) echo "  ★ FAIL $1 a [six-hex] reference is on the line: [$2]"; nsbad=1 ;; esac
  case "$2" in *Session-name-top-border*|*Subagents*|*claude-76*|*"實機確認"*) echo "  ★ FAIL $1 part of the session name [$3] is on the line: [$2]"; nsbad=1 ;; esac
}

# NOSESS-1 a session before the hook names it and after: with the registry record planted (the base build derives [7921c3] from it
# and shows it from the second frame on), neither the reference nor the name is on the line, first frame included; the right half
# is exactly the git segment, or the git and worktree segments, with nothing after them.
for ns1 in "$NSPRE" "$NSHOOK"; do
  nswrap "$SL" "$NSH" "$WORK/nsreg/good.json" "200" "$(nsjson "$NSREPO" "$ns1" "")" "$WORK/ns1"
  nsframe "$WORK/ns1.c200" 200 "NOSESS-1 [$ns1]"
  for f in f1 c200; do nsclean "NOSESS-1 [$ns1] frame $f" "$(nocol < "$WORK/ns1.$f")" "$ns1"; done
  o=$(nocol < "$WORK/ns1.c200")
  case "$o" in *"  main* +12/-3") ;; *) echo "  ★ FAIL NOSESS-1 [$ns1] right half is not exactly [main* +12/-3]: [$o]"; nsbad=1 ;; esac
  nswrap "$SL" "$NSH" "$WORK/nsreg/good.json" "200" "$(nsjson "$NSREPO" "$ns1" feature)" "$WORK/ns1"
  nsframe "$WORK/ns1.c200" 200 "NOSESS-1 [$ns1, worktree feature]"
  o=$(nocol < "$WORK/ns1.c200")
  nsclean "NOSESS-1 [$ns1, worktree feature]" "$o" "$ns1"
  case "$o" in *"  main* +12/-3 │ [wt:feature]") ;; *) echo "  ★ FAIL NOSESS-1 [$ns1, worktree feature] the line does not end with [main* +12/-3 │ [wt:feature]]: [$o]"; nsbad=1 ;; esac
done
nswrap "$SL" "$NSH" "$WORK/nsreg/good.json" "200" "$(nsjson "$NSNOTES" "$NSPRE" "")" "$WORK/ns1"
o=$(nocol < "$WORK/ns1.c200")
nsclean "NOSESS-1 [no repository]" "$o" "$NSPRE"
case "$o" in "notes │ "*" 6%") ;; *) echo "  ★ FAIL NOSESS-1 [no repository] the line is not the left half alone: [$o]"; nsbad=1 ;; esac

# NOSESS-2 no derivation: after first frames and a sweep with a registry record planted, no peer cache directory exists, so no
# frame derived, cached or started a job for a reference. A hostile record (raw ESC and U+009B in the socket path) changes nothing:
# every frame equals the frame with no record at all.
nswrap "$SL" "$NSH" "$WORK/nsreg/good.json" "200 90" "$(nsjson "$NSREPO" "$NSHOOK" "")" "$WORK/ns2"
[ "$(cat "$WORK/ns2.peerdir")" = absent ] || { echo "  ★ FAIL NOSESS-2 a peer cache was created: [$(cat "$WORK/ns2.entries")]"; nsbad=1; }
nswrap "$SL" "$NSH" "$WORK/nsreg/hostile.json" "200 90 44" "$(nsjson "$NSREPO" "$NSPRE" "")" "$WORK/ns2h"
nswrap "$SL" "$NSH" - "200 90 44" "$(nsjson "$NSREPO" "$NSPRE" "")" "$WORK/ns2n"
for c in 200 90 44; do
  nsframe "$WORK/ns2h.c$c" "$c" "NOSESS-2 [hostile record] C=$c"
  cmp -s "$WORK/ns2h.c$c" "$WORK/ns2n.c$c" || { echo "  ★ FAIL NOSESS-2 [hostile record] C=$c differs from the frame with no record: [$(nocol < "$WORK/ns2h.c$c")] vs [$(nocol < "$WORK/ns2n.c$c")]"; nsbad=1; }
done

# NOSESS-3 layout: every frame of this build, with a name and a registry record, equals byte for byte the base build's frame for the
# same input with an empty session name and no registry record, at every width from 200 down to 2 and with no usable terminal
# width (COLUMNS=0), with and without worktree "feature", for a not-yet-named and a hook-named session; then through
# RIGHT_ALIGN=false variant copies of both entry scripts. The base build renders no session segment for that input, so this is
# the whole layout contract: the unchanged 14-step order over a right half of git and worktree only.
NSSWEEP="$(seq 200 -1 2 | tr '\n' ' ')0"
nslayout() {  # $1=label $2=new build root $3=base build root $4=cwd $5=worktree name $6=COLUMNS list $7=session name
  local c bad="" n=0 first pn pb
  mkdir -p "$NSH.n/.claude" "$NSH.b/.claude"; rm -f "$WORK/ns3n".* "$WORK/ns3b".*
  nswrap "$2" "$NSH.n" "$WORK/nsreg/good.json" "$6" "$(nsjson "$4" "$7" "$5")" "$WORK/ns3n" & pn=$!
  nswrap "$3" "$NSH.b" - "$6" "$(nsjson "$4" "" "$5")" "$WORK/ns3b" & pb=$!
  wait "$pn" "$pb"
  for c in $6; do cmp -s "$WORK/ns3n.c$c" "$WORK/ns3b.c$c" || { bad="$bad $c"; n=$((n + 1)); }; done
  first=${bad# }; first=${first%% *}
  [ "$n" -eq 0 ] || { echo "  ★ FAIL NOSESS-3 [$1] $n width(s) differ from the base build's empty-name, no-registry frame, e.g. C=$first: new [$(nocol < "$WORK/ns3n.c$first")] base [$(nocol < "$WORK/ns3b.c$first")]"; nsbad=1; }
}
if [ "$NOSESSBASE_OK" = yes ]; then
  nslayout "not yet named, worktree feature" "$SL" "$WORK/nosessbase" "$NSREPO" feature "$NSSWEEP" "$NSPRE"
  nslayout "hook-named, no worktree" "$SL" "$WORK/nosessbase" "$NSREPO" "" "$NSSWEEP" "$NSHOOK"
  nslayout "not yet named, no repository" "$SL" "$WORK/nosessbase" "$NSNOTES" "" "200 120 90 60 44 30 20 12 0" "$NSPRE"
  for ns3 in new base; do
    rm -rf "$WORK/nsna/$ns3"; mkdir -p "$WORK/nsna/$ns3/lib"
    case "$ns3" in new) ns3src=$SL ;; *) ns3src=$WORK/nosessbase ;; esac
    cp "$ns3src"/lib/*.sh "$WORK/nsna/$ns3/lib/"
    sed 's/^RIGHT_ALIGN=true/RIGHT_ALIGN=false/' "$ns3src/statusline-command.sh" > "$WORK/nsna/$ns3/statusline-command.sh"
    grep -q '^RIGHT_ALIGN=false' "$WORK/nsna/$ns3/statusline-command.sh" || { echo "  ★ FAIL NOSESS-3 the $ns3 RIGHT_ALIGN=false variant was not made"; nsbad=1; }
  done
  nslayout "RIGHT_ALIGN=false, worktree feature" "$WORK/nsna/new" "$WORK/nsna/base" "$NSREPO" feature "200 90 44 0" "$NSHOOK"
  o=$(nocol < "$WORK/ns3n.c200")
  case "$o" in "repo │ "*" │ main* +12/-3 │ [wt:feature]") ;; *) echo "  ★ FAIL NOSESS-3 RIGHT_ALIGN=false: not the left half, │, git and worktree: [$o]"; nsbad=1 ;; esac
fi

rm -rf "$NSH" "$NSH.n" "$NSH.b"
[ "$nsbad" -eq 0 ] && echo "  NOSESS base pinned; no name and no [ref] before or after naming (first frame included), [wt:feature] kept, no peer cache, hostile record inert, layout = base empty-name frame at 200..2, 0 and RIGHT_ALIGN=false OK" || fail=1

echo "── ST. SESSION STATE: registry status + off-frame cache record → one label; freshness, sanitizing, colours, layout steps 11/12, off switch"
# Every ST frame runs from stwrap.sh, whose own $$ is the frame's $PPID (the claude pid), so the registry file
# ~/.claude/sessions/P.json and the cache record ~/.claude/sl-state/P are planted for exactly the pid the frame reads.
# The derivation command is a fake at the knob's default path ($HOME/.claude/scripts/session-state.py) in ST's own HOMEs,
# so no other section's frames ever find one. Its exit code, output and delay come from files in that HOME, and it appends
# one line to st-fake.calls when it finishes, which is how a case waits for the detached job.
stbad=0
STH="$WORK/sthome"                 # the build under test
STHB="$WORK/sthome.base"           # the pre-change build (off-switch comparisons)
STREV=64f6053                      # the build before change add-session-state-segment
STBASE_OK=no; pin_base "$STREV" "${SL_STBASE_DIR:-}" "$WORK/stbase" && STBASE_OK=yes
[ "$STBASE_OK" = yes ] || { echo "  ★ FAIL ST-0 the pre-change build is missing (git archive $STREV failed and SL_STBASE_DIR is unset)"; stbad=1; }
for h in "$STH" "$STHB"; do
  mkdir -p "$h/.claude/scripts" "$h/.claude/last-msg"
  cp "$FAKE_HOME/.claude/last-msg/sl-selftest" "$h/.claude/last-msg/"
  cat > "$h/.claude/scripts/session-state.py" <<'FK'
#!/bin/bash
c="$HOME/.claude"
[ -f "$c/st-fake.sleep" ] && sleep "$(cat "$c/st-fake.sleep")"
[ -f "$c/st-fake.out" ] && cat "$c/st-fake.out"
printf '%s\n' "$*" >> "$c/st-fake.calls"
exit "$(cat "$c/st-fake.rc" 2>/dev/null || echo 1)"
FK
  chmod 755 "$h/.claude/scripts/session-state.py"
done
cat > "$WORK/stwrap.sh" <<'SW'
#!/bin/bash
# $1=build root $2=HOME $3=setup code (eval'd with P=$$, NOW=epoch, c=$HOME/.claude) $4=COLUMNS list $5=statusline JSON
# $6=output prefix → $6.c<COLUMNS> (+ .err, .rc) and $6.pid. A "w" in the list waits (<=4 s) for the fake command to finish
# once, then 0.3 s more for the job's mv. Starts clean: no registry, no record, the fake exits 1 and prints nothing.
sl=$1; home=$2; colslist=$4; json=$5; out=$6
c="$home/.claude"; P=$$; NOW=$(date +%s)
rm -rf "$c/sessions" "$c/sl-state" "$c"/st-fake.* "$c/st-elsewhere"; mkdir -p "$c/sessions"
streg() { printf '{"pid":%s,"sessionId":"5e6f","cwd":"/x","name":"macos-54","status":"%s"}\n' "$P" "$1" > "$c/sessions/$P.json"; }
strec() { ( umask 077; mkdir -p "$c/sl-state"; printf 'V1 %s %s\t%s\n' "$1" "$2" "$3" > "$c/sl-state/$P" ); }   # epoch tag detail
stfake() { printf '%s\n' "$1" > "$c/st-fake.rc"; [ -z "$2" ] || printf '%b' "$2" > "$c/st-fake.out"; [ -z "${3:-}" ] || printf '%s\n' "$3" > "$c/st-fake.sleep"; }
eval "$3"
printf '%s\n' "$P" > "$out.pid"; rm -f "$out.t1"
for col in $colslist; do
    if [ "$col" = w ]; then
        n=0; while [ "$n" -lt 40 ] && [ ! -s "$c/st-fake.calls" ]; do sleep 0.1; n=$((n+1)); done; sleep 0.3; continue
    fi
    printf '%s' "$json" | env COLUMNS="$col" HOME="$home" bash "$sl/statusline-command.sh" > "$out.c$col" 2> "$out.c$col.err"
    printf '%s\n' "$?" > "$out.c$col.rc"
    [ -e "$out.t1" ] || perl -MTime::HiRes=time -e 'printf "%d", time*1000' > "$out.t1"
done
SW
stwrap() { bash "$WORK/stwrap.sh" "$@"; }
stjobwait() {  # $1=HOME → wait (<=4 s) until the fake finished once, then let the job's mv/reap land
  local n=0; while [ "$n" -lt 40 ] && [ ! -s "$1/.claude/st-fake.calls" ]; do sleep 0.1; n=$((n+1)); done
  sleep 0.3
}
# Hermetic repositories: "repo" with a tracked change rendering "main* +12/-3", "clean" rendering "main", "notes" outside git.
STREPO="$WORK/st/repo"; STCLEAN="$WORK/st/clean"; STNOTES="$WORK/st/notes"; mkdir -p "$STREPO" "$STCLEAN" "$STNOTES"
for r in "$STREPO" "$STCLEAN"; do
  git -C "$r" init -q >/dev/null 2>&1; git -C "$r" symbolic-ref HEAD refs/heads/main
  seq 1 20 > "$r/list.txt"; git -C "$r" add list.txt
  git -C "$r" -c user.name=sl-test -c user.email=sl-test@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null \
    commit -q --no-verify -m base >/dev/null 2>&1
done
{ seq 4 20; seq 101 112; } > "$STREPO/list.txt"
stjson() {  # $1=cwd $2=session_name $3=worktree ("" = none) $4=with a 5h quota (y/n) → frame JSON
  jq -cn --arg cwd "$1" --arg sn "$2" --arg wt "$3" --arg q "$4" '
    { workspace:{current_dir:$cwd, project_dir:$cwd}, model:{display_name:"Opus 4.8 (1M context)"},
      context_window:{used_percentage:6}, session_id:"st-selftest", session_name:$sn }
    + (if $wt == "" then {} else {worktree:{name:$wt}} end)
    + (if $q == "y" then {rate_limits:{five_hour:{used_percentage:40, resets_at:(now+9000|floor)}}} else {} end)'
}
STJ=$(stjson "$STREPO" "" "" n)
STJQ=$(stjson "$STREPO" "claude-76 [7921c3] Subagents" feature y)
STHOOK="claude-76 [7921c3] Subagents"
# Expected palette roles, from the renderer itself (same theme fallback and STYLE as the frames).
stpal() { ( _theme=dark; STYLE=$(sed -n 's/^STYLE="\([^"]*\)".*/\1/p' "$SL/statusline-command.sh"); . "$SL/lib/render.sh"; load_palette; printf '%s' "${!1}" ); }
STRD=$(stpal RD); STYL=$(stpal YL); STDM=$(stpal DM); STRS=$'\033[0m'
sttail() {  # $1=label $2=frame file $3=expected plain tail ("" = no state label on the line)
  local o; o=$(nocol < "$2")
  if [ -z "$3" ]; then
    case "$o" in *"needs you"*|*running*|*"wait agent"*|*"wait cmd"*|*" bg"*|*"stall?"*|*HACKED*|*IDLE*|*UNKNOWN*)
      echo "  ★ FAIL $1 a state label is on the line: [$o]"; stbad=1 ;; esac
  else
    case "$o" in *"$3") ;; *) echo "  ★ FAIL $1 the line does not end with [$3]: [$o]"; stbad=1 ;; esac
  fi
  [ ! -s "$2.err" ] || { echo "  ★ FAIL $1 stderr [$(cat "$2.err")]"; stbad=1; }
  [ "$(grep -c '' "$2")" = 1 ] || { echo "  ★ FAIL $1 not one line"; stbad=1; }
}

# ST-1 decision table ("Session-state tag and label" example rows plus the remaining rows). The fake exits 1, so the frame
# reads the planted record and the job leaves it as it is.
st1() {  # $1=label $2=setup $3=expected tail
  stwrap "$SL" "$STH" "$2" 200 "$STJ" "$WORK/st1"; sttail "ST-1 $1" "$WORK/st1.c200" "$3"
}
st1 "waiting, no record"            'streg waiting'                                           "  main* +12/-3 │ needs you"
st1 "waiting, record RUN"           'streg waiting; strec "$NOW" RUN ""'                      "  main* +12/-3 │ needs you"
st1 "busy RUN fresh"                'streg busy; strec "$NOW" RUN ""'                         "  main* +12/-3 │ running"
st1 "busy RUN 300 s old"            'streg busy; strec "$((NOW-300))" RUN ""'                 ""
st1 "busy RUN 95 s old"             'streg busy; strec "$((NOW-95))" RUN ""'                  ""
st1 "busy RUN 85 s old"             'streg busy; strec "$((NOW-85))" RUN ""'                  "  main* +12/-3 │ running"
st1 "busy IDLE fresh"               'streg busy; strec "$NOW" IDLE ""'                        ""
st1 "busy UNKNOWN fresh"            'streg busy; strec "$NOW" UNKNOWN shell'                  ""
st1 "busy NEEDS-YOU fresh"          'streg busy; strec "$NOW" NEEDS-YOU "input needed"'       ""
st1 "busy WAIT-TOOL Bash 2m"        'streg busy; strec "$NOW" WAIT-TOOL "Bash 2m"'            "  main* +12/-3 │ wait cmd Bash 2m"
st1 "busy WAIT-AGENT"               'streg busy; strec "$NOW" WAIT-AGENT "1 running"'         "  main* +12/-3 │ wait agent 1 running"
st1 "busy BG"                       'streg busy; strec "$NOW" BG "3m"'                        "  main* +12/-3 │ bg 3m"
st1 "busy STALL?"                   'streg busy; strec "$NOW" "STALL?" "6m"'                  "  main* +12/-3 │ stall? 6m"
st1 "busy RUN with a detail"        'streg busy; strec "$NOW" RUN "ignored"'                  "  main* +12/-3 │ running"
st1 "idle WAIT-AGENT 2 running"     'streg idle; strec "$NOW" WAIT-AGENT "2 running"'         "  main* +12/-3 │ wait agent 2 running"
st1 "idle RUN fresh"                'streg idle; strec "$NOW" RUN ""'                         ""
st1 "idle WAIT-TOOL fresh"          'streg idle; strec "$NOW" WAIT-TOOL "Bash 2m"'            ""
st1 "shell RUN fresh"               'streg shell; strec "$NOW" RUN ""'                        ""
st1 "registry missing, RUN fresh"   'strec "$NOW" RUN ""'                                     ""
st1 "busy HACKED (unknown tag)"     'streg busy; strec "$NOW" HACKED "x"'                     ""
st1 "busy, record not V1"           'streg busy; mkdir -p "$c/sl-state"; printf "V2 %s RUN\t\n" "$NOW" > "$c/sl-state/$P"'  ""
st1 "busy, epoch not numeric"       'streg busy; strec "12a4" RUN ""'                         ""
# ST-2 colours: needs you in RD, stall? in YL, other labels and every detail in DM, each ending with RS.
stwrap "$SL" "$STH" 'streg waiting' 200 "$STJ" "$WORK/st2"
grep -qF "${STRD}needs you${STRS}" "$WORK/st2.c200" || { echo "  ★ FAIL ST-2 needs you is not \${RD}needs you\${RS}"; stbad=1; }
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" "STALL?" "6m"' 200 "$STJ" "$WORK/st2"
grep -qF "${STYL}stall?${STRS} ${STDM}6m${STRS}" "$WORK/st2.c200" || { echo "  ★ FAIL ST-2 stall? is not YL with a DM detail"; stbad=1; }
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" WAIT-TOOL "Bash 2m"' 200 "$STJ" "$WORK/st2"
grep -qF "${STDM}wait cmd${STRS} ${STDM}Bash 2m${STRS}" "$WORK/st2.c200" || { echo "  ★ FAIL ST-2 wait cmd is not DM with a DM detail"; stbad=1; }
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN ""' 200 "$STJ" "$WORK/st2"
grep -qF "${STDM}running${STRS}" "$WORK/st2.c200" || { echo "  ★ FAIL ST-2 running is not DM"; stbad=1; }
# ST-3 sanitizing: ESC, a C1 byte and 300 more characters in the detail → only printable ASCII, at most 24 of them, no ESC but ours.
export STHOST=$'\033[31mX\302\233Y'"$(printf 'Z%.0s' $(seq 1 300))"
st3want="[31mXY$(printf 'Z%.0s' $(seq 1 18))"
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" WAIT-TOOL "$STHOST"' "200 0" "$STJ" "$WORK/st3"
for f in "$WORK/st3.c200" "$WORK/st3.c0"; do
  o=$(nocol < "$f")
  case "$o" in *"wait cmd $st3want") ;; *) echo "  ★ FAIL ST-3 ${f##*/} detail not the first 24 printable ASCII characters: [$o]"; stbad=1 ;; esac
  LC_ALL=C grep -q $'\302\233' "$f" && { echo "  ★ FAIL ST-3 ${f##*/} a C1 byte reached the line"; stbad=1; }
  perl -ne 's/\x1b\[[0-9;]*m//g; exit 1 if /\x1b/' "$f" || { echo "  ★ FAIL ST-3 ${f##*/} an ESC other than the renderer's SGR"; stbad=1; }
  grep -qF $'\033[31m' "$f" && { echo "  ★ FAIL ST-3 ${f##*/} the planted ESC[31m reached the line"; stbad=1; }
done
unset STHOST
# ST-4 hostile registry: a multi-kilobyte messagingSocketPath with escapes before "status":"busy", and a quoted status in a
# later string → byte-identical to a registry holding only the status.
export STHREG='{"pid":1,"messagingSocketPath":"/tmp/'$'\033''[1m'$'\302\233'"$(printf 'A%.0s' $(seq 1 5000))"'.sock","name":"\u001b[31mevil","status":"busy","x":"\"status\":\"waiting\""}'
stwrap "$SL" "$STH" 'printf "%s\n" "$STHREG" > "$c/sessions/$P.json"; strec "$NOW" RUN ""' "200 60 0" "$STJ" "$WORK/st4h"
stwrap "$SL" "$STH" 'printf "{\"status\":\"busy\"}\n" > "$c/sessions/$P.json"; strec "$NOW" RUN ""' "200 60 0" "$STJ" "$WORK/st4p"
unset STHREG
for col in 200 60 0; do
  cmp -s "$WORK/st4h.c$col" "$WORK/st4p.c$col" || { echo "  ★ FAIL ST-4 C=$col hostile registry frame differs from the status-only frame: [$(nocol < "$WORK/st4h.c$col")] vs [$(nocol < "$WORK/st4p.c$col")]"; stbad=1; }
done
sttail "ST-4 hostile registry still reads busy" "$WORK/st4h.c200" "  main* +12/-3 │ running"
# ST-5 right half ("No session segment"): the state follows git and worktree, no name, no [ref], nothing after the label.
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN ""' 200 "$(stjson "$STCLEAN" "$STHOOK" feature n)" "$WORK/st5"
sttail "ST-5 main │ [wt:feature] │ running" "$WORK/st5.c200" "  main │ [wt:feature] │ running"
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" WAIT-TOOL "Bash 2m"' 200 "$(stjson "$STREPO" "$STHOOK" "" n)" "$WORK/st5"
sttail "ST-5 diffstat then wait cmd Bash 2m" "$WORK/st5.c200" "  main* +12/-3 │ wait cmd Bash 2m"
case "$(nocol < "$WORK/st5.c200")" in *7921c3*|*claude-76*|*Subagents*) echo "  ★ FAIL ST-5 the session name or reference is on the line"; stbad=1 ;; esac
# ST-6 layout swept 200..20 with a 5h quota: step 11 compacts after the model is gone (10), the state outlives git (5),
# step 12 drops it while the 5h countdown is still there (13), git never outlives the state, and nothing is … -cut.
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" WAIT-TOOL "Bash 2m"' "$(seq 200 -1 20 | tr '\n' ' ')" "$STJQ" "$WORK/st6"
st6full=no; st6compact=no; st6alone=no; st6gone=no
for col in $(seq 200 -1 20); do
  o=$(nocol < "$WORK/st6.c$col")
  [ "$(vw < "$WORK/st6.c$col")" -le $(( col - EDGE_PAD )) ] || { echo "  ★ FAIL ST-6 C=$col wider than the drawable width"; stbad=1; }
  case "$o" in *"…"*) echo "  ★ FAIL ST-6 C=$col something was … -truncated: [$o]"; stbad=1 ;; esac
  case "$o" in
    *"wait cmd Bash 2m") st6full=yes ;;
    *"wait cmd")  st6compact=yes
                  case "$o" in *Opus*) echo "  ★ FAIL ST-6 C=$col the detail went before the model name (step 11 before 10): [$o]"; stbad=1 ;; esac ;;
    *"wait cmd"*) echo "  ★ FAIL ST-6 C=$col the state is not the last segment: [$o]"; stbad=1 ;;
    *) case "$o" in *main*) echo "  ★ FAIL ST-6 C=$col git kept after the state was dropped: [$o]"; stbad=1 ;; esac
       case "$o" in *"2H"*) st6gone=yes ;; esac ;;
  esac
  case "$o" in *"wait cmd"*) case "$o" in *main*) ;; *) st6alone=yes ;; esac ;; esac
done
[ "$st6full" = yes ]    || { echo "  ★ FAIL ST-6 no width shows the full form 'wait cmd Bash 2m'"; stbad=1; }
[ "$st6compact" = yes ] || { echo "  ★ FAIL ST-6 no width shows the compact form 'wait cmd' (step 11)"; stbad=1; }
[ "$st6alone" = yes ]   || { echo "  ★ FAIL ST-6 no width shows the state without the git segment (state outlives git)"; stbad=1; }
[ "$st6gone" = yes ]    || { echo "  ★ FAIL ST-6 no width drops the state (step 12) while the 5h countdown is still there (step 13)"; stbad=1; }
# ST-7 fallback join: RIGHT_ALIGN=false, and no usable width (COLUMNS=0): left │ git │ worktree │ state, nothing after it.
rm -rf "$WORK/stna"; mkdir -p "$WORK/stna/lib"; cp "$SL"/lib/*.sh "$WORK/stna/lib/"
sed 's/^RIGHT_ALIGN=true/RIGHT_ALIGN=false/' "$SL/statusline-command.sh" > "$WORK/stna/statusline-command.sh"
stwrap "$WORK/stna" "$STH" 'streg busy; strec "$NOW" RUN ""' 200 "$(stjson "$STCLEAN" "" feature n)" "$WORK/st7"
case "$(nocol < "$WORK/st7.c200")" in "clean │ "*" │ main │ [wt:feature] │ running") ;; *) echo "  ★ FAIL ST-7 RIGHT_ALIGN=false join: [$(nocol < "$WORK/st7.c200")]"; stbad=1 ;; esac
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN ""' 0 "$(stjson "$STCLEAN" "" feature n)" "$WORK/st7"
case "$(nocol < "$WORK/st7.c0")" in "clean │ "*" │ main │ [wt:feature] │ running") ;; *) echo "  ★ FAIL ST-7 COLUMNS=0 join: [$(nocol < "$WORK/st7.c0")]"; stbad=1 ;; esac
# ST-8 writer: the job runs the command with --pid P and writes "V1 <epoch> TAG\tdetail" (name dropped), dir 700 / record 600,
# no temp file left; the frame does not wait for a 2-second command; the next frame of the same pid reads the record.
st8t0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
stwrap "$SL" "$STH" 'streg busy; stfake 0 "WAIT-TOOL\tBash 2m\tmy name\n" 2' "200 w" "$STJ" "$WORK/st8"
st8ms=$(( $(cat "$WORK/st8.t1") - st8t0 ))
[ "$st8ms" -lt 1500 ] || { echo "  ★ FAIL ST-8 the frame waited for the 2 s command (${st8ms} ms)"; stbad=1; }
sttail "ST-8 first frame (no record yet)" "$WORK/st8.c200" ""
stjobwait "$STH"
st8p=$(cat "$WORK/st8.pid")
[ "$(cat "$STH/.claude/st-fake.calls" 2>/dev/null)" = "--pid $st8p" ] || { echo "  ★ FAIL ST-8 command not called as --pid $st8p: [$(cat "$STH/.claude/st-fake.calls" 2>/dev/null)]"; stbad=1; }
st8rec=$(cat "$STH/.claude/sl-state/$st8p" 2>/dev/null)
case "$st8rec" in "V1 "[0-9]*" WAIT-TOOL"$'\t'"Bash 2m") ;; *) echo "  ★ FAIL ST-8 record [$st8rec]"; stbad=1 ;; esac
[ "$(stat -f '%Lp' "$STH/.claude/sl-state" 2>/dev/null)" = 700 ] || { echo "  ★ FAIL ST-8 sl-state mode $(stat -f '%Lp' "$STH/.claude/sl-state" 2>/dev/null) != 700"; stbad=1; }
[ "$(stat -f '%Lp' "$STH/.claude/sl-state/$st8p" 2>/dev/null)" = 600 ] || { echo "  ★ FAIL ST-8 record mode != 600"; stbad=1; }
[ -z "$(ls -A "$STH/.claude/sl-state" 2>/dev/null | grep -v -e '^[0-9][0-9]*$' -e '^\.sweep$')" ] || { echo "  ★ FAIL ST-8 a temp file was left: [$(ls -A "$STH/.claude/sl-state" | tr '\n' ' ')]"; stbad=1; }
stwrap "$SL" "$STH" 'streg busy; stfake 0 "WAIT-TOOL\tBash 2m\tmy name\n"' "200 w 201" "$STJ" "$WORK/st8b"
sttail "ST-8 next frame reads the job's record" "$WORK/st8b.c201" "  main* +12/-3 │ wait cmd Bash 2m"
# ST-9 (1.6 a) a failing or silent command, or one printing an unknown tag, leaves the previous record byte-identical (its
# detail "keep" differs from anything the fake prints, so a rewrite in the same second is still visible).
for st9 in "1|" "0|" "3|RUN\t\tx\n" "0|HACKED\tx\ty\n"; do
  export ST9RC=${st9%%|*} ST9OUT=${st9#*|}
  stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN "keep"; stfake "$ST9RC" "$ST9OUT"; cp "$c/sl-state/$P" "$c/st-fake.before"' "200 w" "$STJ" "$WORK/st9"
  stjobwait "$STH"
  st9p=$(cat "$WORK/st9.pid")
  cmp -s "$STH/.claude/st-fake.before" "$STH/.claude/sl-state/$st9p" || { echo "  ★ FAIL ST-9 rc=$ST9RC out=[$ST9OUT] changed the previous record"; stbad=1; }
  sttail "ST-9 rc=$ST9RC frame reads the previous record" "$WORK/st9.c200" "  main* +12/-3 │ running"
done
unset ST9RC ST9OUT
# ST-10 (1.6 b) reaping by pid: a free pid's record goes, pid 1 (root's launchd) and a non-pid file stay, P is rewritten.
export STDEAD=$(( 99000 + RANDOM % 900 )); while ps -p "$STDEAD" >/dev/null 2>&1; do STDEAD=$((STDEAD+1)); done
stwrap "$SL" "$STH" 'streg busy; strec 1 RUN ""; stfake 0 "BG\t4m\tn\n"; for f in "$STDEAD" 1 notes.txt; do printf "V1 1 RUN\t\n" > "$c/sl-state/$f"; done' "200 w" "$STJ" "$WORK/st10"
stjobwait "$STH"
st10p=$(cat "$WORK/st10.pid")
[ -e "$STH/.claude/sl-state/$STDEAD" ] && { echo "  ★ FAIL ST-10 the gone pid's record was not reaped"; stbad=1; }
[ -e "$STH/.claude/sl-state/1" ] || { echo "  ★ FAIL ST-10 pid 1's record was reaped"; stbad=1; }
[ -e "$STH/.claude/sl-state/notes.txt" ] || { echo "  ★ FAIL ST-10 a non-pid file was removed"; stbad=1; }
case "$(cat "$STH/.claude/sl-state/$st10p" 2>/dev/null)" in "V1 "[0-9]*" BG"$'\t'"4m") ;; *) echo "  ★ FAIL ST-10 P's record was not rewritten: [$(cat "$STH/.claude/sl-state/$st10p" 2>/dev/null)]"; stbad=1 ;; esac
unset STDEAD
# ST-11 (1.6 c) a symlinked record, or a symlinked sl-state directory, is ignored; control: the same record as a regular file.
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN ""; mv "$c/sl-state/$P" "$c/st-elsewhere"; ln -s "$c/st-elsewhere" "$c/sl-state/$P"' 200 "$STJ" "$WORK/st11"
sttail "ST-11 symlinked record" "$WORK/st11.c200" ""
stwrap "$SL" "$STH" 'streg busy; mkdir -p "$c/st-elsewhere"; printf "V1 %s RUN\t\n" "$NOW" > "$c/st-elsewhere/$P"; ln -s "$c/st-elsewhere" "$c/sl-state"' 200 "$STJ" "$WORK/st11"
sttail "ST-11 symlinked sl-state directory" "$WORK/st11.c200" ""
stwrap "$SL" "$STH" 'streg busy; strec "$NOW" RUN ""' 200 "$STJ" "$WORK/st11"
sttail "ST-11 control: regular record" "$WORK/st11.c200" "  main* +12/-3 │ running"
# ST-12 (1.6 d) the registry is a symlink, or a directory: treated as missing. Control: the same content as a regular file.
stwrap "$SL" "$STH" 'streg waiting; mv "$c/sessions/$P.json" "$c/st-elsewhere"; ln -s "$c/st-elsewhere" "$c/sessions/$P.json"; strec "$NOW" RUN ""' 200 "$STJ" "$WORK/st12"
sttail "ST-12 symlinked registry" "$WORK/st12.c200" ""
stwrap "$SL" "$STH" 'mkdir -p "$c/sessions/$P.json"; strec "$NOW" RUN ""' 200 "$STJ" "$WORK/st12"
sttail "ST-12 registry is a directory" "$WORK/st12.c200" ""
stwrap "$SL" "$STH" 'streg waiting; strec "$NOW" RUN ""' 200 "$STJ" "$WORK/st12"
sttail "ST-12 control: regular registry" "$WORK/st12.c200" "  main* +12/-3 │ needs you"
# ST-13 (1.6 e) an epoch more than 5 s ahead is not fresh (planted 7 s ahead, so a clock tick before the frame cannot bring it
# within 5 s); 4 s ahead is fresh.
stwrap "$SL" "$STH" 'streg busy; strec "$((NOW+7))" RUN ""' 200 "$STJ" "$WORK/st13"
sttail "ST-13 epoch now+7" "$WORK/st13.c200" ""
stwrap "$SL" "$STH" 'streg busy; strec "$((NOW+4))" RUN ""' 200 "$STJ" "$WORK/st13"
sttail "ST-13 control: epoch now+4" "$WORK/st13.c200" "  main* +12/-3 │ running"
# ST-14 (1.6 f) adaptive-layout example "no git, no worktree": right half empty, left half alone. Control: registry waiting.
stwrap "$SL" "$STH" 'streg idle' 140 "$(stjson "$STNOTES" "$STHOOK" "" n)" "$WORK/st14"
case "$(nocol < "$WORK/st14.c140")" in "notes │ "*" 6%") ;; *) echo "  ★ FAIL ST-14 not the left half alone: [$(nocol < "$WORK/st14.c140")]"; stbad=1 ;; esac
case "$(nocol < "$WORK/st14.c140")" in *7921c3*) echo "  ★ FAIL ST-14 [7921c3] on the line"; stbad=1 ;; esac
stwrap "$SL" "$STH" 'streg waiting' 140 "$(stjson "$STNOTES" "$STHOOK" "" n)" "$WORK/st14"
sttail "ST-14 control: registry waiting" "$WORK/st14.c140" "  needs you"
# ST-15 off switch and a non-executable command: no job is started and every frame equals the pre-change build's frame, with a
# registry "waiting" and a fresh record planted (a build that ignored the switch would show a label).
rm -rf "$WORK/stoff"; mkdir -p "$WORK/stoff/lib"; cp "$SL"/lib/*.sh "$WORK/stoff/lib/"
sed 's/^SESSION_STATE=true/SESSION_STATE=false/' "$SL/statusline-command.sh" > "$WORK/stoff/statusline-command.sh"
grep -q '^SESSION_STATE=false' "$WORK/stoff/statusline-command.sh" || { echo "  ★ FAIL ST-15 the SESSION_STATE=false variant was not made"; stbad=1; }
STCOLS="200 160 140 120 100 90 80 70 60 50 44 40 30 20 12 2 0"
st15() {  # $1=label $2=build root under test
  local fx n=0 bad="" pn pb col
  for fx in J JCJK JNOGIT JLONG JXLONG JZ STJQ; do
    stwrap "$2" "$STH" 'streg waiting; strec "$NOW" RUN ""; stfake 0 "RUN\t\tx\n"' "$STCOLS" "${!fx}" "$WORK/st15n.$fx" & pn=$!
    stwrap "$WORK/stbase" "$STHB" 'streg waiting; strec "$NOW" RUN ""; stfake 0 "RUN\t\tx\n"' "$STCOLS" "${!fx}" "$WORK/st15b.$fx" & pb=$!
    wait "$pn" "$pb"
    # A mismatch is rendered once more as a pair, back to back: the fixtures carry countdowns computed when the JSON was
    # built, so two builds rendering one frame across a minute boundary can differ without either being wrong.
    for col in $STCOLS; do
      cmp -s "$WORK/st15n.$fx.c$col" "$WORK/st15b.$fx.c$col" && continue
      stwrap "$2" "$STH" 'streg waiting; strec "$NOW" RUN ""; stfake 0 "RUN\t\tx\n"' "$col" "${!fx}" "$WORK/st15n.$fx" & pn=$!
      stwrap "$WORK/stbase" "$STHB" 'streg waiting; strec "$NOW" RUN ""; stfake 0 "RUN\t\tx\n"' "$col" "${!fx}" "$WORK/st15b.$fx" & pb=$!
      wait "$pn" "$pb"
      cmp -s "$WORK/st15n.$fx.c$col" "$WORK/st15b.$fx.c$col" || { bad="$bad $fx@$col"; n=$((n+1)); }
    done
  done
  [ "$n" -eq 0 ] || { echo "  ★ FAIL ST-15 [$1] $n frame(s) differ from the pre-change build:$bad"; stbad=1; }
  sleep 0.5
  [ -e "$STH/.claude/st-fake.calls" ] && { echo "  ★ FAIL ST-15 [$1] the state job was started"; stbad=1; }
}
if [ "$STBASE_OK" = yes ]; then
  st15 "SESSION_STATE=false" "$WORK/stoff"
  chmod 644 "$STH/.claude/scripts/session-state.py"
  st15 "command not executable" "$SL"
  chmod 755 "$STH/.claude/scripts/session-state.py"
fi
# ST-16 a frame's job leaves the frame's time in sl-state/.sweep
stwrap "$SL" "$STH" 'streg busy; stfake 0 "RUN\t\tx\n"' "200 w" "$STJ" "$WORK/st16"
stjobwait "$STH"
st16=$(cat "$STH/.claude/sl-state/.sweep" 2>/dev/null); st16age=$(( $(date +%s) - ${st16:-0} ))
[ "$st16age" -ge 0 ] && [ "$st16age" -le 30 ] || { echo "  ★ FAIL ST-16 a rendered frame left no sweep stamp with its time: [$st16]"; stbad=1; }
swfail=0
sweep_cases ST-SW state
# a failing script leaves the record as it was and a due sweep still runs
swsetup state; : > "$SWH/state.fail"; echo "V1 1 RUN" > "$SWDIR/$$"
swjob state $SWNOW >/dev/null; swswept "ST-SW10 failing script" 1; swstamp "ST-SW10 failing script" $SWNOW
[ "$(cat "$SWDIR/$$")" = "V1 1 RUN" ] || swbad "ST-SW10 the previous record changed"
# a linked sl-state is left alone: nothing written, listed or deleted
swsetup state; mv "$SWDIR" "$SWH/elsewhere"; ln -s "$SWH/elsewhere" "$SWDIR"
swjob state $SWNOW >/dev/null
[ "$(swlistings)" = 0 ] && [ "$(ls -A "$SWH/elsewhere")" = "$SWDEAD" ] || swbad "ST-SW11 a linked sl-state was listed, written or swept"
[ "$swfail" -eq 0 ] && echo "  ST-SW sweep at most once per 60 s: skip, due table, 23 panes, unusable and linked stamps, linked directory, failed listing, temp files OK" || stbad=1
[ "$stbad" -eq 0 ] && echo "  ST decision table, freshness, sanitizing, colours, right half, steps 11/12, fallback join, writer (700/600, no wait, keep on failure, reap by pid), links, future epoch, no-git, off switch = pre-change build OK" || fail=1

echo "── EFF. EFFORT MODE: ultracode from attachment records, /effort output and the claude argv fallback; latest event wins; quoted text never counts"
effbad=0
EFFD="$WORK/eff"
mkdir -p "$EFFD/cwd" "$EFFD/noperl"
# Real-shaped JSONL builders, one line each, keys in the order Claude Code 2.1.283 writes them (the change's design.md quotes them).
eff_enter() { printf '{"parentUuid":"p1","isSidechain":false,"attachment":{"type":"ultra_effort_enter","reminderType":"%s"},"type":"attachment","uuid":"u1"}\n' "$1"; }
eff_exit()  { printf '{"parentUuid":"p1","isSidechain":false,"attachment":{"type":"ultra_effort_exit"},"type":"attachment","uuid":"u2"}\n'; }
eff_stdout() {  # $1=mode word → the text /effort prints for it
  case "$1" in
    auto)      printf 'Effort level set to auto' ;;
    ultracode) printf 'Set effort level to ultracode (this session only): xhigh + dynamic workflow orchestration' ;;
    *)         printf 'Set effort level to %s (this session only)' "$1" ;;
  esac
}
# $1=the command's stdout text. Interactive mode writes a user record; -p/SDK mode writes a system record of subtype local_command.
eff_set_user() { printf '{"parentUuid":"p1","isSidechain":false,"type":"user","message":{"role":"user","content":"<local-command-stdout>%s</local-command-stdout>"},"uuid":"u3"}\n' "$1"; }
eff_set_sys()  { printf '{"parentUuid":"p1","isSidechain":false,"type":"system","subtype":"local_command","content":"<local-command-stdout>%s</local-command-stdout>","level":"info","uuid":"u4"}\n' "$1"; }
# Quotations: a tool_result block that quotes a whole attachment record (its quotes escaped), and one whose content IS the stdout.
eff_quote_attach() { jq -cn --arg q "$(eff_enter full)" '{parentUuid:"p1",isSidechain:false,type:"user",message:{role:"user",content:[{tool_use_id:"toolu_q1",type:"tool_result",content:$q}]},uuid:"u5"}'; }
eff_quote_stdout() { printf '{"parentUuid":"p1","isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_q2","type":"tool_result","content":"<local-command-stdout>%s</local-command-stdout>"}]},"uuid":"u6"}\n' "$(eff_stdout ultracode)"; }
eff_fill_user() { printf '{"parentUuid":"p1","isSidechain":false,"type":"user","message":{"role":"user","content":"keep going"},"uuid":"u7"}\n'; }
eff_fill_asst() { printf '{"parentUuid":"p1","isSidechain":false,"message":{"id":"msg_1","type":"message","role":"assistant","content":[{"type":"text","text":"ok"}]},"type":"assistant","uuid":"u8"}\n'; }
eff_fill() {  # $1=line count → that many ordinary records, user and assistant alternating
  awk -v n="$1" -v u="$(eff_fill_user)" -v a="$(eff_fill_asst)" 'BEGIN { for (i = 0; i < n; i++) print (i % 2 ? a : u) }'
}
efft() {  # $1=file, then tokens in file order: enter sparse exit set:<word> sys:<word> say:<stdout text> qattach qstdout fill:<lines>
  local f=$1 t; shift
  for t in "$@"; do
    case "$t" in
      enter)   eff_enter full ;;
      sparse)  eff_enter sparse ;;
      exit)    eff_exit ;;
      set:*)   eff_set_user "$(eff_stdout "${t#set:}")" ;;
      sys:*)   eff_set_sys "$(eff_stdout "${t#sys:}")" ;;
      say:*)   eff_set_user "${t#say:}" ;;
      qattach) eff_quote_attach ;;
      qstdout) eff_quote_stdout ;;
      fill:*)  eff_fill "${t#fill:}" ;;
    esac
  done > "$f"
}
effhas() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }   # $1=haystack $2=literal needle

# EFF-B builder self-check: every line is JSON; the record's own attachment key is unescaped, a quotation of it is not.
EFFATT='"attachment":{"type":"ultra_effort_'
EFFSTD='"role":"user","content":"<local-command-stdout>'
for effb in "eff_enter full" "eff_enter sparse" eff_exit "eff_set_user x" "eff_set_sys x" eff_quote_attach eff_quote_stdout eff_fill_user eff_fill_asst; do
  $effb | jq -e . >/dev/null 2>&1 || { echo "  ★ FAIL EFF-B builder [$effb] does not emit one JSON object"; effbad=1; }
done
for effl in "$(eff_enter full)" "$(eff_enter sparse)" "$(eff_exit)"; do
  effhas "$effl" "$EFFATT" || { echo "  ★ FAIL EFF-B attachment line lacks the unescaped record key: [$effl]"; effbad=1; }
done
effl=$(eff_quote_attach)
effhas "$effl" 'ultra_effort_enter' && ! effhas "$effl" "$EFFATT" || { echo "  ★ FAIL EFF-B quoting line is not an escaped quotation: [$effl]"; effbad=1; }
effl=$(eff_quote_stdout)
effhas "$effl" '<local-command-stdout>Set effort level to ultracode' && ! effhas "$effl" "$EFFSTD" \
  || { echo "  ★ FAIL EFF-B quoted stdout line carries a record's own stdout anchor: [$effl]"; effbad=1; }
effhas "$(eff_set_user x)" "$EFFSTD" || { echo "  ★ FAIL EFF-B interactive stdout record lacks its anchor"; effbad=1; }
echo "  EFF-B builders emit JSON, attachment keys unescaped, quotations escaped"

# A stand-in claude process. The frame's argv lookup reads its parent's argument list through $PPID, so this script runs the frame
# as a CHILD (never exec, and not as its last command) with the flags it was itself given, and records what `ps` shows for it.
cat > "$EFFD/wrap.sh" <<'EW'
#!/bin/bash
# env: EFF_SL=statusline root, EFF_HOME=the fake HOME, EFF_SIDE=file that receives this process's own `ps -o args=` line
ps -o args= -p "$$" > "$EFF_SIDE"
env HOME="$EFF_HOME" bash "$EFF_SL/statusline-command.sh"
rc=$?
exit "$rc"
EW
effpre=""   # prepended to the frame's PATH; only the failed-source case sets it
effrender() {  # $1=effort.level $2=transcript_path, then the stand-in claude's argv → the raw frame
  local lvl=$1 tp=$2; shift 2
  jq -cn --arg cwd "$EFFD/cwd" --arg tp "$tp" --arg lvl "$lvl" \
      '{workspace:{current_dir:$cwd}, model:{display_name:"Opus"}, context_window:{used_percentage:5}, effort:{level:$lvl}, transcript_path:$tp}' \
    | env HOME="$FAKE_HOME" EFF_HOME="$FAKE_HOME" COLUMNS=200 PATH="$effpre$PATH" EFF_SL="$SL" EFF_SIDE="$EFFD/side" \
        bash "$EFFD/wrap.sh" "$@"
}
EFDM=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$DM" )
EFOG=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$OG" )
EFRD=$( . "$SL/lib/render.sh"; _theme=""; STYLE="$SASTYLE"; load_palette; printf '%s' "$RD" )
EFRS=$'\033[0m'
effcase() {  # $1=case id $2=expected effort text $3=expected SGR $4=effort.level $5=transcript_path, then the stand-in claude's argv
  local id=$1 want=$2 col=$3 raw got; shift 3
  raw=$(effrender "$@")
  got=$(printf '%s' "$raw" | nocol); got=${got#* │ }; got=${got#* │ }; got=${got%% │ *}   # path │ model │ EFFORT │ …
  printf '  %s want=[%s] got=[%s]\n' "$id" "$want" "$got"
  [ "$got" = "$want" ] && effhas "$raw" "$col$want$EFRS" && return 0
  echo "  ★ FAIL $id want [$want] in its colour, got [$got]"; effbad=1
}

# EFF-W wrapper self-check: the argument list a frame's lookup will read really carries the flag, so a red argv case is never the harness.
effrender xhigh "$EFFD/absent.jsonl" --settings '{"ultracode":true}' >/dev/null
effhas "$(cat "$EFFD/side" 2>/dev/null)" '{"ultracode":true}' \
  && echo "  EFF-W stand-in claude argv seen by ps: [$(cat "$EFFD/side")]" \
  || { echo "  ★ FAIL EFF-W ps does not show the wrapper's flag: [$(cat "$EFFD/side" 2>/dev/null)]"; effbad=1; }

ON='{"ultracode":true}'
# Display rules (effort_mode reaches render only through the transcript here).
efft "$EFFD/t-uc.jsonl" fill:4 set:ultracode fill:2
efft "$EFFD/t-auto.jsonl" fill:4 set:auto fill:2
efft "$EFFD/t-none.jsonl" fill:6
efft "$EFFD/t-said.jsonl" fill:4 "say:Effort level set to xhigh" fill:2
effcase EFF-1 ultra "$EFDM" xhigh "$EFFD/t-uc.jsonl"
effcase EFF-2 high "$EFDM" high "$EFFD/t-uc.jsonl"
effcase EFF-3 "auto·medium" "$EFOG" medium "$EFFD/t-auto.jsonl"
effcase EFF-4 low "$EFRD" low "$EFFD/t-none.jsonl"
effcase EFF-5 turbo "$EFDM" turbo "$EFFD/t-none.jsonl"
effcase EFF-6 xhigh "$EFDM" xhigh "$EFFD/t-said.jsonl"
# Flag-started ultracode: the real attachment record among ordinary records, no effort-set record, no argv flag.
efft "$EFFD/t-enter.jsonl" fill:4 enter fill:4
effcase EFF-7 ultra "$EFDM" xhigh "$EFFD/t-enter.jsonl"
# Plain xhigh, both ways a session gets there.
efft "$EFFD/t-setx.jsonl" fill:4 set:xhigh fill:2
effcase EFF-8 xhigh "$EFDM" xhigh "$EFFD/t-none.jsonl" --effort xhigh
effcase EFF-9 xhigh "$EFDM" xhigh "$EFFD/t-setx.jsonl"
# /effort ultracode in the interactive and in the -p record shape.
efft "$EFFD/t-ucsys.jsonl" fill:4 sys:ultracode fill:2
effcase EFF-10 ultra "$EFDM" xhigh "$EFFD/t-uc.jsonl"
effcase EFF-11 ultra "$EFDM" xhigh "$EFFD/t-ucsys.jsonl"
# Turn-off sequences in a flag-started session (the flag stays in argv; any transcript event outranks it).
efft "$EFFD/t-off1.jsonl" fill:2 enter fill:2 set:high fill:2
efft "$EFFD/t-off2.jsonl" fill:2 enter fill:2 set:high fill:2 exit fill:2
efft "$EFFD/t-off3.jsonl" fill:2 enter fill:2 set:xhigh fill:2 exit fill:2
efft "$EFFD/t-off4.jsonl" fill:2 enter fill:2 set:auto fill:2
efft "$EFFD/t-off5.jsonl" fill:2 enter fill:2 set:auto fill:2 exit fill:2
efft "$EFFD/t-off6.jsonl" fill:2 enter fill:2 exit fill:2
efft "$EFFD/t-off7.jsonl" fill:2 set:ultracode fill:2 enter fill:2 set:high fill:2 exit fill:2 set:ultracode fill:2
effcase EFF-12 high "$EFDM" high "$EFFD/t-off1.jsonl" --settings "$ON"
effcase EFF-13 high "$EFDM" high "$EFFD/t-off2.jsonl" --settings "$ON"
effcase EFF-14 xhigh "$EFDM" xhigh "$EFFD/t-off3.jsonl" --settings "$ON"
effcase EFF-15 "auto·xhigh" "$EFDM" xhigh "$EFFD/t-off4.jsonl" --settings "$ON"
effcase EFF-16 "auto·xhigh" "$EFDM" xhigh "$EFFD/t-off5.jsonl" --settings "$ON"
effcase EFF-17 xhigh "$EFDM" xhigh "$EFFD/t-off6.jsonl" --settings "$ON"
effcase EFF-18 ultra "$EFDM" xhigh "$EFFD/t-off7.jsonl" --settings "$ON"
# Ultracode whose level resolves to something other than xhigh (a model without xhigh).
effcase EFF-19 high "$EFDM" high "$EFFD/t-enter.jsonl"
# Quoted event text inside tool results.
efft "$EFFD/t-qatt.jsonl" fill:4 qattach fill:2
efft "$EFFD/t-qstd.jsonl" fill:4 qstdout fill:2
efft "$EFFD/t-qafter.jsonl" fill:2 enter fill:2 exit fill:2 qattach fill:2
effcase EFF-20 xhigh "$EFDM" xhigh "$EFFD/t-qatt.jsonl"
effcase EFF-21 xhigh "$EFDM" xhigh "$EFFD/t-qstd.jsonl"
effcase EFF-22 xhigh "$EFDM" xhigh "$EFFD/t-qafter.jsonl" --settings "$ON"
# An event on line 20 followed by 2500 ordinary records still decides.
efft "$EFFD/t-farenter.jsonl" fill:19 enter fill:2500
efft "$EFFD/t-farset.jsonl" fill:19 set:ultracode fill:2500
effcase EFF-23 ultra "$EFDM" xhigh "$EFFD/t-farenter.jsonl"
effcase EFF-24 ultra "$EFDM" xhigh "$EFFD/t-farset.jsonl"
# Argument fallback matrix: the transcript path is non-empty but names no file yet, or a file with no event.
effcase EFF-25 ultra "$EFDM" xhigh "$EFFD/absent.jsonl" --dangerously-skip-permissions --settings "$ON"
effcase EFF-26 ultra "$EFDM" xhigh "$EFFD/t-none.jsonl" --settings '{"ultracode": true}'
effcase EFF-27 ultra "$EFDM" xhigh "$EFFD/absent.jsonl" --effort ultracode
effcase EFF-27b ultra "$EFDM" xhigh "$EFFD/absent.jsonl" --effort=ultracode   # the one-argument spelling of EFF-27
effcase EFF-28 xhigh "$EFDM" xhigh "$EFFD/absent.jsonl" --settings '{"ultracode":false}'
effcase EFF-29 xhigh "$EFDM" xhigh "$EFFD/absent.jsonl" --dangerously-skip-permissions
effcase EFF-30 high "$EFDM" high "$EFFD/absent.jsonl" --settings "$ON"
effcase EFF-31 xhigh "$EFDM" xhigh "$EFFD/t-off6.jsonl" --settings "$ON"
# An empty or blanked transcript_path runs neither source, even with the flag in argv.
effcase EFF-32 xhigh "$EFDM" xhigh "$EFFD/p/../s.jsonl" --settings "$ON"
effcase EFF-33 xhigh "$EFDM" xhigh "" --effort ultracode
# A failed scan (perl exits 1) with no argv flag never yields ultra, even though an enter record is there.
printf '#!/bin/sh\nexit 1\n' > "$EFFD/noperl/perl"; chmod +x "$EFFD/noperl/perl"
effpre="$EFFD/noperl:"
effcase EFF-34 xhigh "$EFDM" xhigh "$EFFD/t-enter.jsonl"
effpre=""

# effort_scan called directly: "E <mode>" when the file holds an effort event, an empty line when it holds none.
effscan() {  # $1=transcript → effort_scan's exact output followed by "." so an empty line stays visible
  env HOME="$FAKE_HOME" bash -c '. "$1/lib/collect.sh"; effort_scan "$2"; printf .' _ "$SL" "$1" 2>/dev/null
}
effscancase() {  # $1=case id $2=expected line (without its newline) $3=transcript
  local got; got=$(effscan "$3")
  printf '  %s effort_scan want=[%s] got=[%s]\n' "$1" "$2" "${got%$'\n.'}"
  [ "$got" = "$2"$'\n.' ] && return 0
  echo "  ★ FAIL $1 effort_scan printed [${got%$'\n.'}], want exactly one line [$2]"; effbad=1
}
efft "$EFFD/d-reenter.jsonl" fill:2 enter fill:2 exit fill:2 sparse fill:2
effscancase EFF-35 "E ultracode" "$EFFD/d-reenter.jsonl"
effscancase EFF-36 "E auto" "$EFFD/t-off5.jsonl"
effscancase EFF-37 "E " "$EFFD/t-off6.jsonl"
efft "$EFFD/d-quoted.jsonl" fill:2 qattach fill:2 qstdout fill:2
effscancase EFF-38 "" "$EFFD/d-quoted.jsonl"

[ "$effbad" -eq 0 ] && echo "  EFF display rules, attachment + /effort events, latest-event-wins turn-off, quoted text ignored, whole-file scan, argv fallback + its gates, failed source OK" || fail=1

echo "── MUT. scripts/mutation-check.sh puts the source back when the run is hung up (terminal closed mid-suite)"
# A stand-in suite that takes a second, so the HUP lands while the mutated source is on disk. TMPDIR keeps the pristine
# copy under $WORK, so a run that dies without restoring cannot leave it in the real TMPDIR.
mutbad=0; MUTD="$WORK/mut"; mkdir -p "$MUTD"
printf 'keep me\n' > "$MUTD/target.txt"
printf '#!/bin/bash\nsleep 1\nexit 1\n' > "$MUTD/slow-suite.sh"
env TMPDIR="$MUTD" MUTATION_SUITE="$MUTD/slow-suite.sh" bash "$SL/scripts/mutation-check.sh" "$MUTD/target.txt" 'keep me' 'MUTATED' \
  >/dev/null 2>&1 &
mutpid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do grep -q MUTATED "$MUTD/target.txt" && break; sleep 0.05; done
grep -q MUTATED "$MUTD/target.txt" || { echo "  ★ FAIL MUT the mutation was never applied, so the hang-up went untested"; mutbad=1; }
kill -HUP "$mutpid" 2>/dev/null; wait "$mutpid" 2>/dev/null
[ "$(cat "$MUTD/target.txt")" = "keep me" ] || { echo "  ★ FAIL MUT source left mutated after SIGHUP: [$(cat "$MUTD/target.txt")]"; mutbad=1; }
[ "$mutbad" -eq 0 ] && echo "  MUT SIGHUP mid-suite → source restored OK" || fail=1

echo "── INST. install.sh: a symlinked settings.json stays a link to its updated target"
# HOME and CLAUDE_SETTINGS both point under $WORK, so the installer never sees the real ~/.claude.
instbad=0; INSTD="$WORK/inst"; mkdir -p "$INSTD/home/.claude" "$INSTD/dotfiles"
printf '{"model":"opus"}\n' > "$INSTD/dotfiles/settings.json"
ln -s "$INSTD/dotfiles/settings.json" "$INSTD/home/.claude/settings.json"
inst=$(env HOME="$INSTD/home" CLAUDE_SETTINGS="$INSTD/home/.claude/settings.json" bash "$SL/install.sh" 30 2>&1); instrc=$?
[ "$instrc" -eq 0 ] || { echo "  ★ FAIL INST exit $instrc: [$inst]"; instbad=1; }
[ -L "$INSTD/home/.claude/settings.json" ] || { echo "  ★ FAIL INST the settings symlink was replaced by a regular file"; instbad=1; }
instv=$(jq -c '[.model, .statusLine.refreshInterval]' "$INSTD/dotfiles/settings.json" 2>&1)
[ "$instv" = '["opus",30]' ] || { echo "  ★ FAIL INST link target not updated in place: [$instv]"; instbad=1; }
[ "$instbad" -eq 0 ] && echo "  INST symlinked settings.json kept as a link, target merged OK" || fail=1

echo "── TTY. terminal ownership: the status line and its jobs never write a terminal device or a title/tab/badge escape"
# Requirement "Out-of-pane needs-you signal comes from the terminal's agent status": the tab signal is iTerm2's own session
# status, so no shell source here may open /dev/tty or /dev/ttys* for writing, nor carry OSC 0/1/2/6/1337 (title, icon, tab
# title, tab colour/badge/user var). `stty size 2>/dev/null </dev/tty` is a read and passes. Comment lines are skipped.
ttyguard() {  # $@=files → prints "FAIL <file>:<line>: <text>" per hit, nothing when clean
  local f esc=$'\033'
  for f in "$@"; do
    grep -nE -e '(^|[^<])[0-9&]?>>?[[:space:]]*["'"'"']?(/dev/tty|\$\{?[A-Za-z_]*tty)' \
             -e '(tee|of=)[[:space:]]*["'"'"']?(-a[[:space:]]+)?/dev/tty' \
             -e "(\\\\033|\\\\e|\\\\x1[bB]|\\\\u001[bB]|\\\\0?33|$esc)\\]((0|1|2|6)|1337)[;=]" "$f" 2>/dev/null \
      | grep -vE '^[0-9]+:[[:space:]]*#' | sed "s|^|FAIL ${f#$SL/}:|"
  done
}
ttybad=0
ttyfiles=("$SL/statusline-command.sh" "$SL/subagent-status-line.sh" "$SL"/lib/*.sh)
for f in "${ttyfiles[@]}"; do [ -f "$f" ] || { echo "  ★ FAIL TTY guarded file missing: $f"; ttybad=1; }; done
ttyout=$(ttyguard "${ttyfiles[@]}")
[ -z "$ttyout" ] || { printf '  ★ %s\n' "$ttyout"; ttybad=1; }
# The guard itself: a title write in each spelling is flagged, the size read is not.
TTYD="$WORK/ttyguard"; mkdir -p "$TTYD"
printf '%s\n' "printf '\\033]1;x\\007' > /dev/ttys001" > "$TTYD/w1.sh"
printf '%s\n' "printf '\\e]2;x\\a' >/dev/tty" > "$TTYD/w2.sh"
printf '%s\n' "printf '\\033]1337;SetBadgeFormat=eA==\\007'" > "$TTYD/w3.sh"
printf '%s\n' 'echo hi | tee /dev/tty' > "$TTYD/w4.sh"
printf '%s\n' 'size=$(stty size 2>/dev/null </dev/tty)' > "$TTYD/r1.sh"
printf '%s\n' "printf '\\033]8;;file:///x\\033\\\\' ; # OSC 8 is a link, not a title" > "$TTYD/r2.sh"
for w in w1 w2 w3 w4; do
  [ -n "$(ttyguard "$TTYD/$w.sh")" ] || { echo "  ★ FAIL TTY guard missed the write in $w.sh"; ttybad=1; }
done
for r in r1 r2; do
  [ -z "$(ttyguard "$TTYD/$r.sh")" ] || { echo "  ★ FAIL TTY guard flagged the read-only line in $r.sh"; ttybad=1; }
done
[ "$ttybad" -eq 0 ] && echo "  TTY no terminal write or title/tab/badge OSC in statusline-command.sh, subagent-status-line.sh, lib/*.sh; guard flags 4 writer spellings, passes the stty read OK" || fail=1

echo "── GITB. the git jobs call the developer directory's git directly when PATH's git is the macOS xcrun stub, and only then"
# /usr/bin/git on macOS is a stub that asks xcrun where the real git is on every call. Each case puts fake git programs on PATH
# and in the two places lib/collect.sh names (GIT_STUB, GIT_DIRECT, rewritten in variant copies). A fake appends
# "<its name> <subcommand>" to $gb/calls on every call, so a case checks the branch segment AND that every git call of the frame
# went to the one expected program: the branch job, its detached-HEAD fallback, the diffstat job and the untracked job.
# GITB1, or GITB6 for the detached-HEAD fallback, fails on a build that runs PATH's git for any of them.
gbbad=0; gb="$WORK/gitb"
mkdir -p "$gb/v/lib" "$gb/nodirect/lib" "$gb/det/lib" "$gb/stubbin" "$gb/directbin" "$gb/otherbin" "$gb/detbin" "$gb/cwdbin"
gbgit() {  # $1=path $2=name $3=attached|detached: attached answers symbolic-ref with the name, detached fails it and answers rev-parse
  cat > "$1" <<GBEOF
#!/bin/sh
sub=
for a in "\$@"; do case "\$a" in symbolic-ref|rev-parse|diff|ls-files) sub=\$a ;; esac; done
[ -z "\$sub" ] || echo "$2 \$sub" >> "$gb/calls"
case "$3:\$sub" in
  attached:symbolic-ref|detached:rev-parse) echo "$2" ;;
  detached:symbolic-ref) exit 1 ;;
esac
exit 0
GBEOF
  chmod +x "$1"
}
gbgit "$gb/stubbin/git" via-stub attached; gbgit "$gb/directbin/git" via-direct attached; gbgit "$gb/otherbin/git" via-other attached
gbgit "$gb/detbin/git" via-detached detached; gbgit "$gb/cwdbin/git" via-cwd attached
gbvariant() {  # $1=variant name $2=GIT_DIRECT for it
  cp "$SL/statusline-command.sh" "$gb/$1/"; cp "$SL/lib/render.sh" "$gb/$1/lib/"
  sed -e "s|^GIT_STUB=.*|GIT_STUB=$gb/stubbin/git|" -e "s|^GIT_DIRECT=.*|GIT_DIRECT=$2|" "$SL/lib/collect.sh" > "$gb/$1/lib/collect.sh"
}
gbvariant v "$gb/directbin/git"; gbvariant nodirect "$gb/missing/git"; gbvariant det "$gb/detbin/git"
grep -q "^GIT_STUB=$gb/stubbin/git\$" "$gb/v/lib/collect.sh" && grep -q "^GIT_DIRECT=$gb/directbin/git\$" "$gb/v/lib/collect.sh" \
  || { echo "  ★ FAIL GITB the variant copy was not made: lib/collect.sh has no GIT_STUB / GIT_DIRECT line"; gbbad=1; }
GBJ='{"workspace":{"current_dir":"'"$GREPO"'"},"model":{"display_name":"Opus"},"context_window":{"used_percentage":5}}'
GBSUBS="symbolic-ref diff ls-files"
gbcase() {  # $1=label $2=PATH prefix $3=variant $4=the git expected to answer $5=subcommands it must have received $6...=extra environment
  local label=$1 p=$2 v=$3 want=$4 subs=$5 out others s; shift 5   # the caller's own DEVELOPER_DIR / TOOLCHAINS never leak into a case
  : > "$gb/calls"
  out=$(printf '%s' "$GBJ" | env -u DEVELOPER_DIR -u TOOLCHAINS "$@" PATH="$p:$PATH" COLUMNS=200 HOME="$FAKE_HOME" bash "$gb/$v/statusline-command.sh" | sed 's/\x1b\[[0-9;]*m//g')
  case "$out" in *"$want"*) ;; *) echo "  ★ FAIL $label expected the branch [$want]: [$out]"; gbbad=1; return ;; esac
  others=$(grep -v "^$want " "$gb/calls" | sort -u | tr '\n' ' ')
  [ -z "$others" ] || { echo "  ★ FAIL $label another git also ran: [$others]"; gbbad=1; return; }
  for s in $subs; do
    grep -q "^$want $s\$" "$gb/calls" || { echo "  ★ FAIL $label no $s call reached $want: [$(sort -u "$gb/calls" | tr '\n' ' ')]"; gbbad=1; return; }
  done
  echo "  $label → every git call went to $want OK"
}
gbcase "GITB1 PATH's git is the stub" "$gb/stubbin" v via-direct "$GBSUBS"
gbcase "GITB2 another git precedes the stub on PATH" "$gb/otherbin:$gb/stubbin" v via-other "$GBSUBS"
gbcase "GITB3 the direct binary is missing" "$gb/stubbin" nodirect via-stub "$GBSUBS"
gbcase "GITB4 DEVELOPER_DIR is set" "$gb/stubbin" v via-stub "$GBSUBS" DEVELOPER_DIR=/nonexistent
gbcase "GITB5 TOOLCHAINS is set" "$gb/stubbin" v via-stub "$GBSUBS" TOOLCHAINS=x
gbcase "GITB6 detached HEAD: the fallback runs the same git" "$gb/stubbin" det via-detached "symbolic-ref rev-parse diff ls-files"
# An empty PATH segment is the current directory, so a git there is the one a bare `git` runs: not the stub, hence no bypass.
# GITB8 is the same directory with no empty segment: the git in it is not on PATH and the stub still leads.
pushd "$gb/cwdbin" >/dev/null || gbbad=1
gbcase "GITB7 an empty PATH segment puts the current directory's git first" ":$gb/stubbin" v via-cwd "$GBSUBS"
gbcase "GITB8 a git in the current directory that is not on PATH" "$gb/stubbin" v via-direct "$GBSUBS"
popd >/dev/null || gbbad=1
# The shell expands a leading ~ in a PATH segment when it looks a command up, so a git there is still the one a bare `git`
# runs. A segment written with a trailing slash names the same directory as one without.
mkdir -p "$FAKE_HOME/gbtilde"; gbgit "$FAKE_HOME/gbtilde/git" via-tilde attached
gbcase "GITB9 a ~ segment holding a git precedes the stub" "~/gbtilde:$gb/stubbin" v via-tilde "$GBSUBS"
gbcase "GITB10 the stub's directory is written with a trailing slash" "$gb/stubbin/" v via-direct "$GBSUBS"
# The stub is recognised as a file, not as a path string: a link to it that leads PATH is still the stub. GITB11 fails on a
# build that compares the two paths as text.
mkdir -p "$gb/linkbin"; ln -s "$gb/stubbin/git" "$gb/linkbin/git"
gbcase "GITB11 PATH's git is a link to the stub" "$gb/linkbin" v via-direct "$GBSUBS"
[ "$gbbad" -eq 0 ] || fail=1

echo "── G. perf: 10 frames"
time (for _ in 1 2 3 4 5 6 7 8 9 10; do run 140 "$J" >/dev/null; done)


echo "── SET. SETTINGS UNTOUCHED: after every frame of this run, both seeded settings files keep content and mtime, none added"
setbad=0
[ "$(setsnap)" = "$SETSNAP0" ] || { printf '  ★ FAIL SET a settings file changed:\n  before: %s\n  after:  %s\n' "$SETSNAP0" "$(setsnap)"; setbad=1; }
setls=$(cd "$FAKE_HOME/.claude" && ls -d settings*.json 2>&1 | tr '\n' ' ')
[ "$setls" = "settings.json settings.local.json " ] || { echo "  ★ FAIL SET ~/.claude/settings*.json is now [$setls]"; setbad=1; }
[ "$setbad" -eq 0 ] && echo "  SET settings.json + settings.local.json unchanged (content + mtime), no other settings*.json OK" || fail=1

if [ "$fail" -eq 0 ]; then echo "ALL CHECKS PASSED"; else echo "SOME FAILED"; exit 1; fi
