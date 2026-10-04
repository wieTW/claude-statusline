<!-- SPECTRA:START v1.0.2 -->

# Spectra Instructions

This project uses Spectra for Spec-Driven Development(SDD). Specs live in `openspec/specs/`, change proposals in `openspec/changes/`.

## Use `/spectra-*` skills when:

- A discussion needs structure before coding → `/spectra-discuss`
- User wants to plan, propose, or design a change → `/spectra-propose`
- Tasks are ready to implement → `/spectra-apply`
- There's an in-progress change to continue → `/spectra-ingest`
- User asks about specs or how something works → `/spectra-ask`
- Implementation is done → `/spectra-archive`
- Commit only files related to a specific change → `/spectra-commit`

## Workflow

discuss? → propose → apply ⇄ ingest → archive

- `discuss` is optional — skip if requirements are clear
- Requirements change mid-work? Plan mode → `ingest` → resume `apply`

## Parked Changes

Changes can be parked（暫存）— temporarily moved out of `openspec/changes/`. Parked changes won't appear in `spectra list` but can be found with `spectra list --parked`. To restore: `spectra unpark <name>`. The `/spectra-apply` and `/spectra-ingest` skills handle parked changes automatically.

<!-- SPECTRA:END -->

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A single-line Claude Code statusline. Claude Code invokes `statusline-command.sh`,
piping a status JSON on **stdin**; the script prints **one colored line** on stdout.
It is not auto-installed — wire it up by pointing the `statusLine.command` setting (in
`~/.claude/settings.json`) at the script's absolute path. Reference guide:
`github.com/Raymondhou0917/claude-code-resources` starter-kit `06-statusline.md`.

The line has two halves: a **left** part (path · model · effort · thinking · ctx bar +
200k cliff marker · token usage · rate-limit countdowns + burn-projection alarm ·
session wall-clock age — clock fallback — + idle cache-age delta)
and a **right** part (git · worktree · peer reference + session name),
right-aligned to the terminal edge with a `│` junction that appears only when the two halves
nearly touch. When the terminal is too narrow, the line degrades through a fixed 14-step
sacrifice order (shrink before drop; path + ctx% never dropped) so it never wraps.
The session segment leads with a six-hex **peer reference** (`[7921c3] my-session`) — the same value Claude Code's own
agent listing prints in brackets, so a user reading it aloud names the pane an orchestrating session sees. It is derived
from CC's per-session registry record and degrades to today's line whenever that is unavailable. When the session name
already contains this session's own bracketed reference (a hook-set `claude-76 [7921c3] <title>`, which CC also draws on the
prompt box border), the whole `[ref] <name>` segment is omitted rather than printed twice; every other name renders as before.
See "Session peer reference" below.
The path segment is cmd+clickable **without changing what it displays** (`PATH_CLICK`). It is not a hyperlink:
CC re-renders the statusline through its own style model and drops OSC 8, so the line cannot carry one. Instead the
statusline publishes this pane's directory to `~/.claude/sl-cwd/<claude pid>`, and an iTerm2 Smart Selection rule
opens it through `scripts/open-pane-dir.sh`. See "Clickable path" below.
A second entry point, `subagent-status-line.sh` (setting `subagentStatusLine`), draws Claude Code's subagent rows and
hands this session's per-class counts to the session line through `~/.claude/sl-subagents/<session_id>`; that file is
all it hands over. For a session with counted agents the session line command prints **one summary line** below the
session line (`SUB_LINE_POS=below`), e.g. `5 agents = 1 running · 2 resumable · 2 gone │ reused 3`: the panel classes
come from that state file while it is fresh, and `agents_top`, `agents_gone` and `reused` (hence resumable and gone)
from the session line's own token recompute through this session's token cache line, so the line stays after every
agent has finished. Its output equals the previous build's only when there is no usable state file and no counted
agent. Each subagent row reads `RUN  [  12m] Fold 682173 into 681727 │ 13% │ 128K │ Opus 5(1M) │ Confirming mirror refs
after cleanup`. See "Subagent rows and the summary line" below.

## Commands

```bash
# Full check (this is the verify.json gate — all three must exit 0)
bash -n statusline-command.sh && bash -n lib/collect.sh && bash -n lib/render.sh && bash -n subagent-status-line.sh   # syntax
shellcheck -x statusline-command.sh && shellcheck -x subagent-status-line.sh     # lint (follows the . sources)
bash tests/run-tests.sh                                                           # suite → prints "ALL CHECKS PASSED"

# Render one frame by hand (the fastest dev loop) — ALWAYS through scripts/sandbox-run.sh, NEVER
# `bash statusline-command.sh` directly: see "Never render against the real $HOME" below.
printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":"Opus 4.8 (1M context)"},"context_window":{"used_percentage":6.2}}' "$PWD" \
  | bash scripts/sandbox-run.sh --columns 140

# Seed a cross-session rate-limit scenario and inspect what the frame persisted (throwaway HOME kept),
# seed a summary line (--subagents SID=FILE), or run subagent-status-line.sh by hand (--script):
bash scripts/sandbox-run.sh --help

# Regenerate the README screenshot SVGs (hero/alerts/degrade/themes): fixture JSON piped
# through the REAL script, ANSI→SVG via assets/ansi2svg.py (python3 — dev-only dep).
# Run after any display-affecting change so the README images stay truthful.
bash assets/generate.sh
```

`tests/run-tests.sh` is one monolithic suite — each check prints a labeled section (`A`,
`A2`, `B`… through the alphabet, plus `G` perf at the very end). Key feature sections:
`T`/`T2` = rate-sync rule matrix + concurrency, `U` = last-msg age (incl. cross-day),
`DUR` = session-duration primary, `API` = API counter never shown + 2-level fallback,
`V` = parse_input positional sentinel, `W`/`X`/`X2` = token display/dedup/prune, `X3`–`X6` = twelve-field cache line +
count reader / gate on the Workflow snapshot directory / data sources / dedup with a resume, `CNT` = agents_top and
agents_gone per file layout, `RU`/`RU2` = reused rules and the agreement with `tests/reuse-oracle.py` on
`tests/fixtures/reuse-bc3d1f98.jsonl`,
`CTX` = budget-aware context meter + 200k cliff, `Y` = burn projection, `CLK` = path-click publish + opener,
`EFF` = effort mode (`ultra` detection), `Z`/`Z1`–`Z5` = adaptive-layout 14-step degrade,
`SA1`–`SA9` = subagent rows + the state file, `SUB1`–`SUB8` = summary line (content, absence, tiers, session line
unchanged, freshness, cost incl. the recompute's processes, the resumable/gone derivation, the boundary against the base
build pinned at `SUBBASE_REV` or `SL_BASE_DIR`), `PEER` = session peer reference, `OWN` = the session segment omitted when
the name carries this session's own reference (against the base build pinned at `OWNBASE_REV` or `SL_OWNBASE_DIR`),
`KEEP` = the peer reference kept across a registry rewrite that keeps the socket (against the base build pinned at
`KEEPBASE_REV` or `SL_KEEPBASE_DIR`), `SET` = no settings file ever written. A failure prints `★ FAIL` and the script exits 1. There is **no
per-test flag**; to isolate a case, read its labeled output or temporarily edit the
script. The harness is self-locating (`SL=$(cd "$(dirname "$0")/.." …)`) and uses a
fresh `mktemp` work dir + fake `$HOME`, so it survives directory renames and tmp clears.

After editing any `.sh` file, write `.claude/verify.json` before stopping (per the global
review-loop convention) — the three commands above are the standard gate.

## Never render the statusline against the real `$HOME`

**Rule: never run `statusline-command.sh`, `subagent-status-line.sh` (or anything that sources `lib/collect.sh`) with
the real `$HOME`. Always go through `scripts/sandbox-run.sh` (`--script subagent-status-line.sh` for the subagent
command), which builds a throwaway HOME and refuses to run if that HOME would land inside a real user home.**
`tests/run-tests.sh` is already isolated — every invocation of either command carries a `HOME="$FAKE_HOME"` override,
and section `T4` fails the suite if any invocation loses it. The subagent command writes
`~/.claude/sl-subagents/<session_id>`, which every frame of that session turns into its summary line.

**Why.** The rate-limit segment is shared across sessions through `~/.claude/sl-ratelimit-cache`, and the
authority rule there is *freshest observation wins*. One frame rendered by hand is therefore not a read-only
experiment: its observation is the newest in the file, so it wins the `W5`/`W7` election and rewrites the
number **every live session displays**. On 2026-08-31 a demo frame run with the made-up id `sl-sepdemo`
against the real `$HOME` did exactly that — the 7d segment went from "84% left, 6D15H" to a red
"16% left, 1D7H" in every open session, and the real authority had to be restored by hand.

**The write gate is not a substitute for isolating HOME.** `sid_persistable` in `lib/collect.sh` now refuses to
persist any `session_id` that is not a real Claude Code UUID (8-4-4-4-12 lowercase hex), so a synthetic id
takes the read-only path and cannot seize the authority (section `T3` reproduces the incident and asserts it).
That is the **last** line of defence, not permission to skip the sandbox: a hand-run frame carrying a *real*
session id still writes, and the gate says nothing about the token cache, `~/.claude/sl-cwd`, `~/.claude/sl-subagents`,
or whatever shared state a future change adds.

**Changes to either script, or to `lib/`, are made in a git worktree.** The user's `statusLine` and
`subagentStatusLine` settings run the scripts straight from this checkout, so an edit here is live in every open
session on its next redraw or tick. Develop on a feature branch in a worktree (under `.claude/worktrees/`), run the
suite there, and merge only when the user approves.

## Architecture

**Entry point** `statusline-command.sh` holds only config + the main flow; it sources two
modules. The flow is ordered to overlap I/O:

```
start_theme_job → start_width_job   # background jobs kicked off first (don't touch stdin)
parse_input                         # main shell blocks parsing the stdin JSON (the ONLY stdin reader)
start_tokens_job                    # fire-and-forget detached token re-sum for the NEXT frame (never blocks this one)
read_peer_ref                       # zero-fork read of this session's cached peer ref; fires a detached derivation job when cold/stale
reconcile_start                     # cross-session rate-limit sync as a background FD job — overlaps the git stage below (see RL_SYNC)
collect_status                      # git×3 + effort scan, concurrent, blocks on the slowest
read_theme / read_width             # jobs already done → zero wait
reconcile_read                      # reap the reconcile FD: adopt the freshest used% any session saw + the burn-projection time-to-exhaust
read_tokens                         # read this session's cached token totals (tiny file; heavy sum runs only in the bg job)
read_quota_field / read_sub_state   # alternate-billing quota; this session's subagent counts (builtins only, zero forks)
load_palette → build_left → build_right → build_sub_line → render_line → [summary line]
```

- **`lib/collect.sh`** — all input collection. Parses the stdin JSON in a single `jq`
  pass and runs theme / terminal-width / git / effort-mode lookups as **concurrent
  background jobs**. It `WRITES` a set of globals (listed in its header comment).
- **`lib/render.sh`** — palette + line assembly. `READS` those globals + the config knobs
  and `WRITES` the final line to stdout.

The collect→render boundary is a **global-variable contract**: collect.sh's `WRITES:`
header and render.sh's `READS:` header are the source of truth. Shellcheck disables for
SC2034/SC2154 are intentional (cross-module globals); always lint via `shellcheck -x` on
the entry point so it follows the `. ` sources.

### Concurrency model (the core idea)

Every slow external command (jq, git, stty, the transcript scan, ps) runs as a background job
opened through **process substitution onto a dedicated file descriptor** (`exec 3< <(…)`).
A `read <&3` blocks until that job hits EOF — **the read IS the sync point**, no `wait` /
temp files. Jobs are independent, so wall-clock ≈ the single slowest job (~20ms), not the
sum. Adding a new collected field = add a job + its FD read, keeping read order aligned.

### Effort mode (`effort_scan` / `effort_argv_flag`)

The stdin JSON carries only the resolved `effort.level`, so whether a session is in ultracode (shown as `ultra`, only at
`xhigh`) or `auto` (shown as `auto·<level>`) is recovered as `effort_mode`, the fourth line of `collect_all`, by two concurrent
jobs. `render.sh` only picks among the three display forms. This depends on Claude Code **internals** (verified on 2.1.283).

- **Transcript events** (`effort_scan`, one `perl` pass over the **whole** file, never a trailing window: gaps between markers
  reach thousands of lines). Three event kinds count: an `ultra_effort_enter` attachment record (entered; `reminderType`
  `full` or `sparse`, written on the first regular prompt once ultracode is in effect, and never by a plain `xhigh` session), an
  `ultra_effort_exit` attachment record (exited), and the `/effort` stdout as a record's own string content, in a user record
  (interactive) or a `local_command` system record (`-p`/SDK), saying `Set effort level to <word>` or `Effort level set to
  <word>` (set). **Latest event wins**: entered sets `ultracode`, exited clears the mode only when it is `ultracode` (so a
  flag-started session that ran `/effort auto` stays `auto·xhigh`), set takes its word. Every pattern is anchored on the
  record's own keys; inside a JSON string every quote is escaped, so a tool result or Read result that *quotes* a marker or
  the stdout never counts.
- **Argv fallback** (`effort_argv_flag`): only when the transcript holds **no** event (before the first regular prompt the
  file does not exist yet; a session opened with a skill slash command can go hours without a marker), the level is `xhigh`,
  and `transcript_path` is non-empty after sanitization (a path blanked for `..` stays a no-op). Then `ps -o args=` of `$PPID`
  (read in the main shell, the claude process) showing a `"ultracode"` key set to `true`, `--effort ultracode` or
  `--effort=ultracode` means `ultracode`. Argv never changes after `/effort`, so it never outranks a transcript event.
  Limits: a settings **file** with `ultracode: true` is invisible to it (those sessions show `xhigh` until their first
  marker); a `$PPID` that is `sh` finds no flag; and a session whose argv carries the flag but has ultracode off with no
  transcript event yet (workflows disabled, or ultracode turned off and then `/clear`) shows `ultra` until its first marker.

Every failure (no `perl`, unreadable transcript, failed `ps`, non-decimal pid) falls to the plain level; only a genuine argv
flag can produce `ultra` without a transcript event. **If `ultra` stops appearing after a Claude Code upgrade, check these two
record patterns first**: the attachment record (`"attachment":{"type":"ultra_effort_enter"`: type names and key order), then
the `/effort` stdout record (`"role":"user","content":"<local-command-stdout>Set effort level to …`: record shape and wording).
Section `EFF` covers the display rules, every event and non-event shape, the turn-off sequences, quoted text, events far from
the end, the argv matrix through a stand-in claude process, the empty-path gate, and a failed scan.

### Right-align / adaptive-layout width algorithm (`render_line` + `degrade_layout`)

Goal: the line **never exceeds the drawable width** (`term_cols - EDGE_PAD`) and so never
gets hard-cut/wrapped by the terminal. `render_line` is tiered from roomiest to tightest:
plain-whitespace gap (no `│`) → insert `│` junction → … . When even the junction tier
overflows, it walks **`degrade_layout` over a fixed 14-step sacrifice order** — applying
each step only when the prior step still overflows (earliest sufficient step), so a wide
terminal never enters the ladder and renders unchanged.

The principle is **shrink/truncate before drop; the core (path + ctx%) is never dropped**.
The 14 steps, widest→narrowest: 1 gap→junction (the junction tier) · 2 drop git diffstat ·
3 drop worktree · 4 ctx bar→plain `N%` · 5 drop git branch · 6 drop last-msg · 7 drop 7d ·
8 drop token (session+subagent as one unit) · 9 model→first-word compact · 10 drop model ·
11 truncate session with `…` (the right-truncation tier, keeps git) · 12 drop session ·
13 5h→remaining-% compact (**keeps any burn alarm**, drops only the reset countdown) ·
14 core only = path + ctx%, head-truncating the **path** (not the %) so the percentage
survives a 1–2 column terminal. Segments with two forms shrink at their step before any
later drop (4 ctx, 9 model, 11 session, 13 5h). `vis_width` computes visible columns by
folding the narrow multibyte glyphs we emit (`│ · … ⊂ ↘ ⚑`) to 1 byte then estimating cells
(byte-count overestimate, safe direction — only shrinks the gap); `trunc_head` uses perl for
correct wide-char truncation with a pure-bash degraded fallback when perl is absent.
Sections `Z`/`Z1`–`Z5` cover the invariant, the per-segment compact forms, the monotone order,
shrink-before-drop, and core survival at pathological widths.

### Cross-session rate-limit sync (`reconcile_start` / `reconcile_read` / `_reconcile_core`)

CC refreshes a session's `rate_limits` after each API round trip; an idle session keeps its
last received value. Reconcile (in `lib/collect.sh`, gated by `RL_SYNC`) shares the freshest
observation through `~/.claude/sl-ratelimit-cache` using one `awk` pass over four line types:
`S <session_id> <first_seen> <r5> <u5> <o5> <r7> <u7> <o7> <api_ms> <last_seen>` (per-session last
pairs and observation times, the API-activity counter of the session's latest writable frame or `-`,
and that frame's second), `W5 <resets_at> <used> <auth_observed_at>` / `W7 …` (ONE authority record
per window class), and `P <resets_at> <timestamp> <used>` (bounded burn-projection samples).
Nine-field and three-field `S` rows from older code are read and rewritten in the eleven-field form
(`api_ms` `-`, `last_seen` = `first_seen`); code from before the counter drops eleven-field rows, so a
rollback makes every live session re-register once.
**Rule: the freshest observation is the authority, per class**, and a class record is replaced whole
only when `observed_at >= auth_observed_at`. Climbs, cap-raise drops, and changed reset keys
therefore follow the same rule. **Freshness comes from Claude Code's API-activity counter,
`cost.total_api_duration_ms`, whenever it is usable (decimal digits only)**: a frame whose counter
advanced past the one recorded in its own row is stamped `now`, even when the number is unchanged; a
frame whose counter did not advance carries its recorded time over, even when the number changed (a
startup quota probe or a 429 moves `rate_limits` without a response); a report with no recorded
counter (a new session id, as after `/clear` in an idle process; a pruned row; a row written before
the counter) gets its recorded time or `0`, freshness unknown, which fills an empty class but never
replaces a live record. That closes the cases where "the number changed" and "new data arrived"
disagree: a new id carrying an hours-old reading, a week-old session re-registering, and a session
whose first reply came after its start. Cases `T19`-`T19g` cover the rule.
**If rate sync misbehaves after a Claude Code upgrade, check the counter first.** The rule relies on
three facts read from the 2.1.272 and 2.1.283 binaries, not on a documented contract: the counter
advances only when a model response completes on the main query path, after that response's
rate-limit headers were applied; `/clear` resets it to 0 while the process-wide reading survives; and
resume restores the saved value (a smaller counter simply becomes the new baseline). A frame without
a usable counter falls back to the **pair-change rule**: a changed pair gets `observed_at = now`, an
unchanged pair carries its previous time, a first report gets `first_seen`.
**The pair test compares used% rounded to one decimal place, on both
sides**, and the rounded value is what the `S` row, the class record and the `P` sample store in both modes: older CC builds
send the unrounded product `utilization*100` (`56.00000000000001`), which the cache writes back as `56`, so a
raw comparison saw a change on every frame and an idle session re-took the authority once a minute
(2026-09-28; newer builds already round to one decimal). A row written before the rule is compared on its
rounded form, so upgrading re-stamps nothing. Cases `T18`-`T18e` cover both classes and both CC formulas. Because the record carries its own `resets_at`, a session
whose reported window has ROLLED adopts the live class authority whole — used% AND
countdown (`reconcile_read` overwrites `five_reset`/`seven_reset` with the adopted effective
key) — instead of staying stale on its pre-roll % with a permanent `0m` (the roll-staleness
bug). Claude Code leaves an expired window out of the JSON altogether, so an idle session past a
roll usually reports no object for that class: when its own row shows it reported that class
before, it still adopts the live class authority (value and countdown) and, for the 5h class, keeps
appending burn samples; a session that never reported the class stays silent (case `T20`).
Window keys are sane only below `now+691200` (8d = the longest 7d window + 1d skew
margin), so an absurd far-future key can never become an immortal cache line; legacy untagged
`W` lines and malformed S rows are dropped on rewrite. `RL_REG_TTL` prunes a registry row whose
`last_seen` is that old (retention is measured from the session's last write, never from its start;
an open session writes every minute, and a frame never drops its own row), so a session open for a
week keeps its pair history and counter instead of re-registering as new (case `T22`).
**A lock-contention frame records when it first saw a new count.** When its counter advanced past
its own row, it writes `<counter> <second>` to `~/.claude/sl-ratelimit-cache.seen.<session_id>`
(one writer per file, so no lock; mode 600, written by the shell to a per-pid temp file and renamed,
never through a symbolic link, and never when anything already sits at the temp path, so a failed
sighting write costs the frame nothing).
The session's next writable frame with that same counter stamps the earlier second instead of
`now`, so a change seen while another writer held the lock cannot later overwrite a newer
observation, and it removes the file after its cache write. Orphans older than `RL_REG_TTL` are
swept by `find`, only on a frame that wrote or removed a sighting (cases `T21`-`T21d`); every other
frame pays one builtin `[ -f ]`. Test section `T` covers the full matrix.

**Backgrounded + serialized.** `reconcile_start` launches `_reconcile_core` as a background FD
job (`exec 9< <(… </dev/null)`) overlapping the git stage; `reconcile_read` reaps the FD and
applies numeric adoption guards. The whole read+awk+mv is serialized by an **`mkdir` spin-lock**
(`<cache>.lock` — stock macOS has no `flock`; `mkdir` is the POSIX-atomic primitive) with
bounded retry + stale-steal (`RL_LOCK_TRIES`/`RL_LOCK_WAIT`/`RL_LOCK_STALE`, defined in
collect.sh), so concurrent renders don't lose updates. Two safe-degradation paths, both still
**adopting the value they READ** (never their own stale report): lock not acquired → skip the
`mv`, run awk read-only, write nothing shared except its own sighting; **a `session_id` that cannot persist** → skip the lock and `mv` entirely (a frame
that cannot record an observation never does a destructive rewrite). That covers an empty `session_id` and,
per `sid_persistable`, any id that is not a real Claude Code UUID (8-4-4-4-12 lowercase hex) — a synthetic id
would otherwise be the freshest observation and seize the class authority for every live session (the
2026-08-31 `sl-sepdemo` incident; see "Never render the statusline against the real `$HOME`"). Any awk/mv/lock failure leaves
the emitted fields empty → `reconcile_read`'s guards keep this frame's own parse_input values
(never `set -e`). Section `T2` covers the concurrency, lock-contention safe-skip, and empty-sid path.

### Rate-limit burn-projection alarm (`_reconcile_core` awk → `build_burn`)

The 5h window samples its **adopted** used% (the reconciled authority, not a stale
snapshot) into the `P` series each frame, keeping ≤5 samples over a ~3h horizon. The awk
computes a **two-point slope** (oldest→newest in-horizon sample) and emits `burn_tte` =
seconds-to-exhaust only when **both mandatory gates** pass: the slope is positive (used% is
climbing) AND extrapolating it hits 100% strictly **before** `resets_at`. (Falling used%
→ empty `burn_tte` → nothing shown; only the depletion glyph `↘` is ever emitted.) `build_burn`
in render.sh then applies the `BURN_SENS` sensitivity ceiling and the colour threshold,
rendering `↘<time-to-exhaust>` next to the 5h quota — yellow `>30m`, red `≤30m`. Otherwise the
segment stays silent (the statusline's "show only when abnormal" rule). The alarm rides inside
the 5h segment and is **retained** when that segment collapses to its compact form (degrade
step 13). Section `Y` covers the result matrix, thresholds, the depletion-only direction,
the gates, the bounded sample retention, and the sensitivity knob.

### Token usage (`start_tokens_job` / `read_tokens` / `tokens_update`)

Cumulative **input+output** tokens (cache tokens deliberately EXCLUDED, so the number is
stable across prompt-cache churn) for this session and its subagents, shown left between
the ctx bar and the rate windows. Summing ~6–23MB of transcript JSONL is too slow for the
hot path, so the foreground only ever **reads** a tiny one-line-per-session cache at
`~/.claude/sl-tokens-cache` (`read_tokens`); a **detached** background job
(`start_tokens_job` → `tokens_update`) re-sums and rewrites the cache for the *next* frame,
gated on the transcript's size/mtime so it only recomputes when sources changed. So this
frame shows the previous result (first-ever frame: nothing). Cache line (twelve fields):
`T <sid> <session_tokens> <subagent_tokens> <main_size> <main_mtime> <sub_size> <sub_mtime> <agents_top> <agents_gone> <reused> <wf_mtime>`;
subagent transcripts are summed from `<transcript without extension>/subagents/**/agent-*.jsonl`.
**`_sum_inout` dedups by `.message.id`** — CC writes one JSONL row per content block, each
repeating the same message-level usage, so a naive per-row sum over-counts (~10x on real
logs). The rewrite is single-flighted by an `mkdir` lock (stale-stolen after 30s) and prunes
`T`-lines of eight or twelve fields whose `main_mtime` is older than `RL_REG_TTL` so the file can't grow unbounded
(eight-field lines are the ones written before the agent counts; other shapes are kept verbatim).

The same recompute counts the session's agents for the summary line, so the frame never lists transcript files itself
(0.2 ms at 6 agents, 6.9 ms at 128): `agents_top` = `agent-*.jsonl` files directly in `subagents/`; `agents_gone` =
`subagents/workflows/<runId>/agent-<id>.jsonl` with no top-level `agent-<id>.jsonl` and an existing
`<transcript without extension>/workflows/<runId>.json` (CC writes that snapshot once, when the run has ended; a running
run's workers are not counted). Both are bash globs and tests, no process. `reused` comes from `_sum_main`, the main
transcript's sibling of `_sum_inout`: one jq pass that prints the session total (the `_sum_inout` expression verbatim,
inside `try`, so an odd line adds nothing instead of aborting the pass) and the number of distinct `tool_use_id`s of
SendMessage calls answered by a first `tool_result` whose `toolUseResult` is an object with `success == true` and a
string `resumedAgentId` or a message starting with `Message queued for delivery to `. `wf_mtime` (mtime of the `workflows/`
directory, 0 when absent) is read by the same `stat` as the main transcript and is part of the gate, because the end of
a run changes `agents_gone` without touching any transcript; an eight-field line is a gate miss, so it is rewritten with
the counts. `read_tokens` adopts each count only as `0` or 1-9 plus at most nine digits (anything else reads as 0, since
`08` is an arithmetic error). Process counts of the recompute and of the frame are the same as before the counts existed
(`SUB6`). Test sections `W` (display) / `X` (dedup) / `X2` (prune) / `X3`–`X6`, `CNT`, `RU`, `RU2` cover it.

### Session peer reference (`read_peer_ref` / `peer_ref_update`)

The six hex characters at the head of the session segment (`[7921c3] my-session`) are the SAME value Claude Code's own
agent listing prints in brackets after a session's name. Nothing else on the line is shared with that listing, so this
is the one thing that lets a user read a token aloud and have an orchestrating session point at the exact pane.

Provenance, and this is a dependency on Claude Code **internals**, not on a public interface: CC 2.1.263 writes a
per-session registry record at `~/.claude/sessions/<claude pid>.json` (fields seen: `sessionId`, `pid`, `cwd`, `name`,
`nameSource`, `messagingSocketPath`, `status`, `updatedAt`), and the listing's reference is
`sha256("session:" + .messagingSocketPath)` truncated to the first 6 lowercase hex — no separator, no trailing newline,
no normalisation of the path. Fixed vector, pinned by the tests: `session:/tmp/cc-socks/88429.sock` → `7921c3`.
**If the six characters vanish after a CC upgrade, the first thing to check is that registry field name** (then the
directory, then the formula). The statusline cannot detect a *divergence* on its own — it never sees the listing's
output — so a reference that is present but no longer matches can only be caught by a human comparing the two.

The record's own `name` field (`macos-54`) is deliberately NOT displayed: its two-hex suffix is random per process start,
so two sessions in one directory can collide and it is not an identifier; its prefix repeats the working directory the
leftmost segment already shows; and at ~18 cells it would push the ctx bar down the sacrifice order.

Cost and caching mirror the token-usage split. Deriving costs `jq` 3.6ms + `shasum` 10.5ms against a ~26ms frame, and
the value is constant for the life of the claude process, so a **detached** job (`peer_ref_update`) derives it once into
`~/.claude/sl-peer-ref/<claude pid>` and the foreground (`read_peer_ref`) only reads that: two file tests, one `read`
builtin, one `case` glob, **zero forks** (measured steady-state cost +0.14 ms/frame). One file per pid means no lock and
no read-modify-write, the same reasoning as the PATH_CLICK map. `$PPID` is read in the **main shell** for the same
reason as the cwd map: a subshell's own `$PPID` is not claude. The cache is derived data, never authority: whenever the
registry record is **newer** than the cache entry, the frame starts the job and the entry is re-derived; that
self-correction is why this cache needs no `ps` liveness sweep (the cwd map has no other source to fix it and therefore
does). Entries are 600 inside a 700 directory (`umask 077`), landed write-then-rename so a concurrent frame cannot read a
partial value, and pruned at `RL_REG_TTL` (7d).

A newer record does **not** mean a recycled pid. Claude Code rewrites the record in place on every busy/idle switch (2.1.289:
across one turn only `updatedAt` and `statusUpdatedAt` changed), and when that frame rendered with no reference, a hook name
carrying its own `[ref]` lost the omission and came back whole at the right edge until the next redraw (seen live 2026-10-04,
about 44 s). The socket string decides instead, because the reference is a function of it alone. A derived entry is two
lines, the reference and then the exact socket string it was hashed from (after the 256-byte cap; left out when that string
holds a line feed); the `-` marker stays one line, and a one-line entry from an older build reads as "no socket recorded".
On a stale frame `peer_ref_keep` keeps the entry's reference only when it can prove with builtins that the record names that
same string: line 1 is six hex and line 2 is non-empty; one read of at most `PEER_REG_MAX` (8192) bytes reaches the end of
the record (a record of exactly 8192 bytes, or one with a NUL, is refused); the record has no backslash; the token
`"messagingSocketPath"` occurs exactly once; and it is followed by JSON whitespace, a colon, whitespace and a quoted run whose
first 256 bytes equal line 2. Anything else renders as before the rule, with no reference until the job lands, so a pid reused
by a session with another socket still never shows the previous reference. The job starts on every stale frame either way,
and its rewrite is what makes the next frame current again; the frame itself never writes the entry. Cost of the test:
builtins only, measured +0.17 ms per call with a 634-byte record and +0.31 ms with an 8100-byte one (bound 1 ms, `KEEP-9`);
a frame whose entry is current never reads the record. The test lives in its own function because bash copies a function
body on every call: inlined, the steady state measured +0.003..0.006 ms. Records with escapes (a name holding a quote or
backslash) never pass the test and keep the old one-frame flicker; so does the first stale frame of a session that still
holds a one-line entry. A torn read that makes the job write `-` is a separate, rarer flicker this rule does not touch.

A derivation that **cannot** succeed is cached too, as a single `-` entry. Without that marker a record which can never yield a
reference (unparseable, wrong type, field missing, empty value) re-forks a doomed `jq`+`shasum` on **every** frame: it never
converges, and with a large record the background jq steals enough CPU to push the **foreground** past its 2 ms budget — measured
+3.7 ms/frame against a 10 MB unparseable record, versus −0.2 ms with the marker in place. `-` can never be displayed because only
six hex passes the whitelist, and the retry trigger stays the record's own mtime, so a CC build that starts writing a usable record
is picked up on the frame after it does. The cache path is required to be **exactly what we create there**, and both halves check
it: `read_peer_ref` refuses a linked entry, a linked cache directory, a plain file standing where the directory belongs and a
directory standing where the entry belongs; the job re-checks the directory after `mkdir -p` (which succeeds on a link) and again
before the prune loop, which deletes, and checks the destination before `mv`. The symlink half is defense in depth rather than a
boundary — planting such a link needs write access to `~/.claude`, which also buys writing the registry record itself, and a
six-hex target is cheap to brute-force. The wrong-shape half is not an attack at all but it costs the same: a plain file makes
every `mkdir -p` fail so the marker can never land, a directory makes `[ -f ]` false forever, and either way every frame re-forks
a doomed job while `mv -f` buries one temp file per frame inside that directory. Nothing on that path is repaired or deleted: it
is not ours to remove.

**Trust boundary.** The record is written by another program in a format that is not public, so it is untrusted input —
and unlike every other external source it is **not** made safe by filtering. It is made safe by the **output
whitelist**: exactly one field is read, only when its JSON type is string, bounded to the same 256 cap, and the only
value that can reach the line is a digest matching `^[0-9a-f]{6}$`. No byte of that file can be displayed even if the
file is entirely ESC sequences. Its `jq` call is deliberately kept OUT of `parse_input`'s single pass — folding it in
(say with `--slurpfile`) would let one half-written record empty all 23 stdin fields, amplifying a decorative field's
failure into a broken line.

Every failure is silent and byte-identical to the pre-capability line: no record, unparseable record, an absent,
non-string or empty field, a `$PPID` that is not decimal, no SHA-256 tool on `PATH`, or a cache not yet written — a session's
FIRST frame never shows the reference, which is the price of the zero-fork steady state. Truncation is all-or-nothing:
a cut that would land inside `[7921c3]` drops the whole session segment (step 12) instead, because a half-rendered
reference does not read as damaged, it reads as a DIFFERENT session. Section `PEER` covers the fixed vector, the
empty-name segment, the five silent failure modes byte-for-byte, hostile records, a 44-width all-or-nothing truncation
sweep, the pid guard, the negative-cache marker, and the private cache with its re-derivation; the `PEER-10` and `PEER-11`
cases within it cover the symlink and wrong-shape refusals, on the reading side and on the writing side separately.

**Own-reference omission** (`build_right`). A hook may name the session `<messaging name> [<ref>] <title>`, and CC draws that
name on the prompt box border, so printing `[7921c3] claude-76 [7921c3] <title>` at the right edge would spend ~60 cells on
text the border already shows and push other segments down the sacrifice order. When `peer_ref` is non-empty and the
sanitized `session_name` contains the exact, case-sensitive token `[<peer_ref>]`, `build_right` appends no session segment
at all, so the ` │ ` before it goes too; the git and worktree segments render as they always do (`[wt:NAME]` is not part of
this segment, and the name does not carry it). The token is quoted in the `[[ == ]]` pattern because, unquoted, `[7921c3]`
is a bracket expression matching any one of `7 9 2 1 c 3`. Every other name renders byte-identically to the build before
the rule: another session's reference (or this pane's before a resume), a different case, no brackets, a partial or empty
reference, and every frame with no reference, so a session's first frame still shows the hook name once. The test is one
builtin pattern match on values the frame already holds, and the omitted frame lays out exactly like the base build's
frame with an empty name and no reference, so `degrade_layout`, `render_line` and `_right_trunc_floor` are unchanged.
Section `OWN` covers it against the pinned base build (`OWNBASE_REV`): the omission cases, the first two frames, byte-identity
of the names above at six widths, the layout at every width from 200 to 2, the external commands a frame starts, and the
`build_right` time bound.

### Context meter (`build_left`, ctx segment)

The ctx% turns red only near the session's context limit, on a **budget-aware** threshold —
NOT a fixed 80%. The reported `context_window.context_window_size` is the primary signal;
the display name's exact ` (1M context)` marker is the fallback when that size is unusable.
A 1M window has ~5x the budget, so 80% there is still huge headroom and would falsely flag
red; the threshold is **80% for 200k-class windows, 92% for 1M windows** (keeps the spec's
worked 85% example normal-coloured while still warning as the 1M window nears full).
Separately, a **200k cost/cache cliff marker** `⚑` is
appended iff the upstream `exceeds_200k_tokens` flag is true AND a numeric selected percentage is
present to host it (from either the aligned computation or the `used_percentage` fallback). The
marker is **decoupled** from the percentage colour: driven solely by the flag, independent of the
percentage's VALUE and its COLOUR, and of which budget the colour threshold picked (a
normal-coloured 1M frame can still show the cliff). "Solely" scopes to those two things and
nothing else: the marker still needs a
percentage to ride on, so when NO numeric percentage can be produced from either source the whole
segment is suppressed and the `⚑` goes with it (layer 3 of the three layers below). Section `CTX`
covers the budget-aware threshold and the decoupled marker.

**The percentage itself is NOT the upstream `used_percentage`.** Every ctx form (bar, `ctx:N%`,
bare `N%`, the colour threshold, the cliff marker's host gate) consumes one *selected context
percentage* produced by **`ctx_aligned_pct`** (render.sh), which recomputes the figure on the
basis Claude Code uses for its own `Context low (N% remaining)` banner: `T` = the four
`context_window.current_usage` counters summed (output tokens included, unlike `used_percentage`),
`P` = `context_window_size - CTX_RESERVE`, `R` = round-half-up(`100*(P-T)/P`) with `P-T` clamped at
0, and the displayed `N` = `100 - R`. Deriving `N` from `R` (rather than rounding `T/P`
independently) is what keeps the two readings exact complements on a `.5` boundary. The two
bases differ by ~2 points near a full window, which is where the meter matters: a frame that
showed `96%` now shows `98%` while CC warns `2% remaining`. `CTX_RESERVE` (20000) is a named
constant in statusline-command.sh's config area, **not a user knob**: it mirrors a constant
inside the CC binary (verified against 2.1.232, 2026-08-14; the comment carries the
re-verification method), and render.sh reads that variable rather than repeating the number.
The five counters are collected the usual way: appended at the **tail** of `parse_input`'s jq
array with the positional `read` order extended one-for-one (fields 19-23), so there is still
exactly one stdin reader and one sanitization entry.

Three layers decide what the segment shows: (1) all five counters numeric **and**
`context_window_size` > `CTX_RESERVE` → the aligned value; (2) otherwise `ctx_aligned_pct`
returns an empty string and the legacy `used_percentage` → `fmt_pct` path runs, byte-identical
to the pre-change output (older CC builds send no `current_usage`); (3) neither source numeric →
the whole segment is suppressed, cliff marker included. The gate is also the safety gate: it
guarantees a positive denominator, and every arithmetic step is pure bash integer math with no
fork. Cases `CTX8`-`CTX17` cover the aligned basis, the priority over `used_percentage`, the
clamp, the half-up boundary, both fallback layers, and the `CTX_BAR` knob on all three forms.

### Session duration + last-message age (`build_left`, time segment)

The time segment's **primary** text is selected by a **two-level fallback chain**, shown
dim and **replacing** the absolute last-prompt clock:
1. **session wall-clock age**: `cost.total_duration_ms` when usable (`_ms_ok`: digits only, `>0`,
   read as decimal) — upstream wall-clock since session start, idle included — divided to seconds
   and run through `fmt_dur` (`23H19m` / `1H15m` / `40m` / `2D3H`).
2. else the legacy **`HH:MM` clock** (see clock fallback below).
`cost.total_api_duration_ms` is **never displayed**: Claude Code sums it over the main
conversation and every subagent and Workflow worker, parallel ones included, so it can exceed the
elapsed time (8.34h counted over a 6.67h span with 11 parallel subagents) and is not the session's
age (7.84h counted in a 23.3h-old session). `collect.sh` still reads it as the rate-limit sync's
freshness counter. The primary lands in `dur_str`, so the segment-emit guard, the `(Δ)` logic,
and the clock-fallback branch are shared. `fmt_dur` itself is untouched. A parenthesized delta
`(Δ)` — the **idle since the session's last activity** (how long since Claude or any agent last did work), NOT the age
since the last prompt — is appended once that idle is ≥60s, and the **delta's colour** signals
prompt-cache freshness via the two idle tiers (dim < `LASTMSG_WARN` ≤ yellow < `LASTMSG_STALE` ≤ red).
The idle is anchored on `act_epoch`, written by `collect.sh` as the **newest mtime among the main
transcript, `<transcript without .jsonl>/subagents/*.jsonl` and `subagents/workflows/*/agent-*.jsonl`**:
each transcript is appended per request and frozen while idle, so the newest mtime ≈ the last request ≈
the last cache refresh. Subagent and Workflow worker transcripts never touch the main file, so without
them `(Δ)` grew yellow then red while agents were working. The lookup is still **one** `stat` process
over two fixed-depth globs (no `find`, no recursion), and only when `subagents/` exists; a session
without agents runs the old single-operand stat. This is what makes the colour thresholds line up with the real cache TTL — a long
turn that just finished reads as a small warm delta, not a red one the size of the turn. When the
transcript is unavailable `act_epoch` is empty and the delta **falls back to `lm_epoch`** (prompt submit),
reproducing the pre-change behaviour; the clock-fallback label and cross-day prefix below still use
`lm_epoch` regardless. A sub-minute idle hides the delta. Both texts are honest elapsed time; only the Δ
colour asserts the cache read (the script can't see CC's real cache TTL). Negative ages (clock skew) clamp to 0.

**Clock fallback (backward compatible):** when `cost.total_duration_ms` is not usable (older
CC, absent, or non-numeric/≤0 values), the primary text falls back to the legacy `HH:MM` clock with the same
`(Δ)`. This is the no-`cost` path that every test frame without a `cost` field takes, so the
whole `U` section's clock behaviour is preserved unchanged. **Cross-day correctness applies to
that clock fallback only:** `lm_epoch` is UTC but the stored `HH:MM` label is LOCAL, so a
prior-day prompt would read as today. When `lm_epoch` and `now` fall on **different LOCAL
calendar days** the clock is prefixed with the date (`MM-DD HH:MM`). The test is a calendar-day
difference, **not a fixed 24h age** — a `23:50` prompt rendered at `00:10` next day is cross-day
at Δ=20m and still gets the prefix (the spec's normative "cross-midnight under one hour"
scenario; this supersedes design.md/tasks.md 6.5's stale "Δ≥1h gate" wording — spec.md is the
authority). The date is resolved with `date -r <epoch>` (BSD/macOS, DST-correct, no manual
offset) and the fork is **gated behind the Δ≥60s + clock-fallback branch** so the common path
(a duration primary, or a sub-minute prompt) stays fork-free. The session-duration primary needs
no cross-day fix — it is an elapsed span, not a wall clock. A legacy file
with no numeric epoch tail is shown verbatim when it is the fallback (backward compatible).
Section `U` covers the clock-fallback tiers, sub-minute hide, legacy format, cross-day prefix, and
(`U11`-`U14`) the subagent and Workflow worker anchors;
section `DUR` covers the session-duration primary, clock replacement, `fmt_dur` boundaries, the
no-last-msg case, and the no-`cost` fallback; section `API` covers the API counter never being shown
(`23H19m`, not `7H50m`), an API counter alone giving the clock fallback or no segment, and the
invalid-value and leading-zero cases.

### Subagent rows and the summary line (`subagent-status-line.sh` → `read_sub_state` / `build_sub_line`)

`subagent-status-line.sh` is Claude Code's `subagentStatusLine` command: one subagent payload on stdin, JSON Lines
`{"id","content"}` out, one record per task row it takes over. It sources `lib/render.sh` (palette, `vis_width`,
`trunc_head`, `fmt_tok`, `fmt_elapsed`) but never `lib/collect.sh`. Its header comment is the full reference; in short:

- **Row**: `<marker> [<elapsed>] <description> │ <ctx%> │ <tokens> │ <model>(<window>) │ <label>`, e.g.
  `RUN  [  12m] Fold 682173 into 681727 │ 13% │ 128K │ Opus 5(1M) │ Confirming mirror refs after cleanup`. Only the
  marker (left, 4 columns) and the elapsed value (right, 5 columns inside `SP` brackets) are padded; nothing else is, so
  descriptions start at one column and the `│` after them need not line up. The window marker follows the model name:
  `(1M)` in `MD` for a window of 1,000,000 or more, `(200K)` with its brackets in `YL` for a smaller one, none without a
  usable window. ` │ ` (`SEP`) is the row's only joiner, between the parts and between the three values; every `│` and
  the brackets are `SP`. A missing value prints `-`; a `PEND` row prints `0%` and `0` in grey. Narrowing order when a
  row exceeds `columns`: label truncated, label dropped, tokens, model (each with the `│` before it), elapsed
  (with its brackets), description truncated; marker and ctx% are never dropped (`IDLE │ 6%` at the narrowest).
- **Classification**, one jq pass, shared by the marker and the counts: `running` is `IDLE` when the last
  `SA_IDLE_SAMPLES` (16) `tokenSamples` are all numbers and none of their 15 adjacent pairs increases, otherwise `RUN`;
  `pending` `PEND`, `paused` `PAUS`, `failed` `FAIL`, `killed` `KILL`, `completed` `DONE`; anything else is unclassified
  (no record, not counted). Claude Code keeps its default row for every task without a record.
- **State hand-over**: every run whose `session_id` is UUID-shaped writes `V1 <epoch_s> <FAIL> <KILL> <PAUS> <RUN> <IDLE>
  <PEND> <DONE>` to `~/.claude/sl-subagents/<session_id>` (700 directory, 600 file, temp file + `mv -f`, link and shape
  refusals, `-mmin +1440` sweep on a session's first write). Every classified task counts, including rows Claude Code
  folds into `↓ N more`, finished tasks it keeps for 30 s, nested subagents and tasks without a record.

The session line reads that file in `read_sub_state` (lib/collect.sh) with builtins only: UUID gate (`sid_persistable`),
link and shape refusals, `V1` plus eight fields of 1 to 10 digits with single spaces and **no leading zero** (bash
arithmetic would read `08` as invalid octal and `010` as 8), stale when older than `SUB_STALE=20` s, refused when dated
more than `SUB_FUTURE=5` s ahead, all classes left empty (counted as 0; `build_sub_line`'s early exit relies on the empty
form) when the total is 0. An unusable file is simply no state: the summary
line is then built from the agent counts alone (absent when they are 0 too), byte-identical to the frame without the file.

`build_sub_line` (lib/render.sh) renders scheme B: `<total> agents` (`1 agent` for one) in `WH`, ` = `, the non-zero
state entries joined by ` · `, then ` │ reused <N>` in `WH` when `reused` > 0, e.g.
`5 agents = 1 running · 2 resumable · 2 gone │ reused 3` while one agent runs and
`5 agents = 3 resumable · 2 gone │ reused 3` once every agent has finished. Derivation per frame: `active` = FAIL + KILL +
PAUS + RUN + IDLE + PEND from the state file; `resumable` = max(DONE, `agents_top` - `active`) (the DONE floor keeps a
completed task on the line while the cache has no counts yet); `gone` = `agents_gone`; total = `active` + `resumable` +
`gone`, so the entries add up to it (`reused` is an event count, not part of it); no `done` entry. Order and roles:
`failed` `killed` (`RD`), `paused` (`OG`), `running` (`GR`), `idle` `pending` (`DM`), `resumable` (`CY`), `gone` (`DM`);
` = `, ` · `, ` │ ` in `SP`. Nothing is printed when the total is 0, a reuse count alone included. It starts with `ESC[0m`
and ends with one: Claude Code carries a line's colour into the next line, so the leading reset keeps the session line's
colour out of the summary line without touching the session line's bytes. Five tiers against the drawable width: full;
without `gone` and without the reuse part; `N agents` + the non-zero failed/killed/paused; `N agents`; nothing; width
unknown → full. The separator after the total is ` = ` only when the form prints every non-zero state entry, otherwise
` · ` (`6 agents · 1 paused · 1 running · 2 resumable`), so the line never shows a false equation. A form's plain text
is measured by its byte length first (never below its cell width here) and only measured with `vis_width` when longer than
the budget. The entry point prints it after `render_line`, on the line below the session line, because
`SUB_LINE_POS=below` (shipped; `above` prints it first; not a user knob; the tests read the constant, and `SUB1`, `SUB4`,
`SUB5` and `T4(e)` pin the line positions). The session line itself is untouched: same 14 steps, same bytes. Cost: zero
added processes on the session line and in the recompute (`SUB6`); in-process the summary line's share (read_tokens +
read_sub_state + build_sub_line, fresh file and counts against neither) measured about 0.28 ms against 0.27 ms for the
previous build (budget 0.3 ms); one `mv` per subagent-command run.

**Timing** (the summary line is only as fresh as the session line's redraw): the failed, killed, paused, running, idle and
pending entries are current while the main conversation is active (every redraw reads a write at most one 5 s tick old);
the resumable, gone and reused counts are up to one recompute behind (a frame shows the counts of the last recompute that
had finished when it read them, usually one an earlier frame started; its own detached recompute can win that race on a
small transcript; a recompute runs only after the main transcript, a subagent transcript or the Workflow snapshot
directory changed); the line can lag the rows by up to about 60 s while the conversation is idle (`refreshInterval`, kept at 60 s);
and after the last subagent finishes the line does not disappear: the finished agents move from the panel classes to
resumable or gone, the total stays, and the line stays for as long as the session's token cache line counts them (it is
kept while the main transcript was touched within `RL_REG_TTL`; a session that never dispatched an agent has no line).

Claude Code facts this rests on, read from the 2.1.287 binary. **Check these first after a Claude Code upgrade**:
F1 the subagent command runs on a 5 s tick chain while a task exists (single-flight, 5000 ms timeout, never with zero
tasks), and `SUB_STALE` is derived from that tick; F2 the payload fields (`status`, `startTime` in epoch ms, `model`,
`contextWindowSize`, `tokenCount`, `tokenSamples`, `description`, `label`; top-level `session_id`, `columns`) and the
30 s retention of finished tasks; F3 `tokenSamples` gets one entry per tick and keeps the last 16 (the IDLE window);
F4 only `running`/`completed`/`failed`/`killed` are written for `local_agent`, so `PEND`/`PAUS` may never appear;
F5 rows with `""` content are filtered and the rest fold into `↓ N more` in Claude Code's order. If the rows go back to
Claude Code's default, check the payload field names; if `IDLE` never or always shows, the 16-sample window; if running
agents flicker into `resumable` (or the line off) while they run, the 5 s tick against `SUB_STALE`. The agent counts rest
on facts read from the 2.1.288 binary and this machine's files: the payload holds only `local_agent` tasks; a task id is the
`<id>` of `agent-<id>.jsonl`; Workflow workers never appear in the payload; `<session dir>/workflows/<runId>.json` is
written once, when a run has ended; a SendMessage result is a `toolUseResult` object (`resumedAgentId` on a resume, the
`Message queued for delivery to ` message on a queued delivery). If `gone` stays 0 after a Workflow ends, check the
snapshot path; if `reused` stays 0 after a resume, check the `toolUseResult` shape against `tests/reuse-oracle.py`.

## Hard rules — violating these reintroduces fixed bugs

- **Never render against the real `$HOME`.** `statusline-command.sh` writes cross-session state
  (`~/.claude/sl-ratelimit-cache` and its `.seen.<session_id>` sightings, `~/.claude/sl-tokens-cache`, `~/.claude/sl-cwd`, `~/.claude/sl-peer-ref`), and
  `subagent-status-line.sh` writes `~/.claude/sl-subagents/<session_id>`; a frame run by hand
  becomes the freshest observation and rewrites what every live session shows. Use `scripts/sandbox-run.sh`.
- **Never `set -e`, anywhere.** A `read` hitting EOF with no trailing newline returns
  rc=1 as a normal path; `-e` would kill the script mid-frame.
- **Every background job gets `</dev/null`.** Jobs inherit the stdin JSON pipe; only
  `parse_input`'s jq is allowed to consume stdin. A stray reader steals the JSON.
- **`LC_ALL=C` is pinned** (top of the entry point). It fixes the `%.0f` decimal format
  *and* makes `${#x}` count bytes — `vis_width`'s cell math depends on byte counting.
- **`parse_input` is the only sanitization entry for external strings.** It escapes
  `\n`/`\r`, strips C0 + DEL **and the C1 block U+0080–U+009F** (`select(. >= 32 and (. <
  127 or . > 159))`), and caps every field to 256 codepoints. Downstream code may then
  assume "only our own SGR codes reach the terminal." Three sources bypass it, each satisfying
  the invariant its own way: the last-message file (read in `build_left`) **re-strips the same
  control set** via glob — keep those two filters in sync — the session registry record
  (`peer_ref_update`) is never filtered at all, because nothing read from it is ever rendered;
  only a derived digest matching `^[0-9a-f]{6}$` can reach the line; and the subagent state file
  (`read_sub_state`) is accepted only as `V1` plus eight canonical decimal fields, so only counts
  `build_sub_line` formats itself can reach the summary line.
- **The 256-cap is load-bearing, not cosmetic.** `vis_width`'s ASCII strip is O(n²) under
  macOS's bash 3.2; an uncapped multi-KB field stalls every frame (20KB ≈ 33s). Test `O`
  guards this.
- **jq control-char filtering uses `explode`/`implode`, not regex** — jq's Oniguruma
  doesn't honor `\u` escapes and treats a control range as a literal class.
- **`parse_input`'s `read` order must match the jq array order one-for-one.** They are
  positional.
- **Target bash 3.2** (macOS system bash). No bash-4+ features.

## Security model

Defense-in-depth, all regression-tested (cases `H`, `L`, `N`, `P`, `Q`, `R`, `S`, `PEER`, and `SUB2`):
ANSI/escape **injection** is neutralized by the control-char strip above (a raw ESC would
both inject into the terminal and desync `vis_width` into a line wrap); `session_id` is
**path-traversal-checked** (`''|*/*|*..*` → skip) before being interpolated into the
last-msg file path; width bounding guarantees **no overflow/wrap** even on 1–2 column
terminals or with perl absent; rate-limit "remaining" is clamped to ≥0%. The fourth external source, CC's
per-session **registry record**, satisfies the same invariant by construction rather than by filtering — see
"Session peer reference" — so a hostile record can contribute a six-hex digest to the line and nothing else. The fifth,
`~/.claude/sl-subagents/<session_id>`, does the same: escape bytes, C1 bytes, a 4 KB line, a leading zero, a link or the
wrong kind of file all count as no state at all, with nothing on stderr. The summary line is then built from the agent
counts in the session's own token cache line alone, byte-identical to the same frame without the file, and absent when
those counts are 0 too; the counts reach the line only as digits `read_tokens` accepted (section `SUB2`).

### Clickable path (`PATH_CLICK` + `scripts/open-pane-dir.sh`)

Goal: cmd+click the path segment, that folder opens in Finder, and the segment still shows the short name.

**The statusline cannot do this itself.** CC does not pass the statusline string through to the terminal: it parses it
into its own style model and re-emits it (our `\033[0m` comes out as `\033[22m`), which drops OSC 8 hyperlinks. Measured
on a real session's raw pty output: zero OSC 8 bytes, with `FORCE_HYPERLINK=1` making no difference, and the binary has
no hyperlink support anywhere near the statusline renderer. So the terminal has to do the opening.

The terminal's only handle on a pane is its **tty**, and CC's children get **no controlling terminal** (`ps -o tty=` →
`??`, `/dev/tty` unopenable), so the statusline cannot record the tty. What it can see is **`$PPID`, which is the claude
process** — and that process does own the pane's tty. Hence the split:

- **Publisher** (`start_cwdmap_job` / `cwdmap_update` in `lib/collect.sh`): a detached job writes `cwd` to
  `~/.claude/sl-cwd/<claude pid>`. `$PPID` is read in the **main shell** and passed in, because a subshell's own `$PPID`
  is not claude. One file per pid means no lock and no read-modify-write, so concurrent panes cannot clobber each other
  (unlike the token/rate caches, which share a file and therefore need one). Each write sweeps records whose pid is gone,
  using one `ps -A` rather than `kill -0` — `kill -0` returns EPERM for another user's process, indistinguishable from
  "gone", which would delete a live pane's record. Mode is 700/600: the map lists the directories of every open pane.
- **Opener** (`scripts/open-pane-dir.sh`): resolves tty → claude pid (`ps -t`) → published directory → `open`. The tty
  comes from the rule's `\(session.tty)`, or from asking iTerm2 for the frontmost session when no argument is given (the
  click focuses the pane first). Nested sessions put several claude processes on one tty, so it takes the most recently
  written record. Failures surface as a desktop notification, because a Smart Selection action's output goes nowhere.

The iTerm2 half is a one-off Smart Selection rule; the regex and action are in the README. Section `CLK` covers the
publish format, the reaping rule, the private permissions, the disable path, and the opener's guards.

## Config knobs

Top of `statusline-command.sh`: `CTX_BAR` (gradient ctx bar vs plain text), `PATH_CLICK` (publish this pane's
directory to `~/.claude/sl-cwd/<claude pid>` for the terminal-side opener; false publishes nothing), `NORM_THINKING`
(whether thinking-on is the norm), `STYLE` (`claude` / `tokyo-night` /
`tokyo-night-claude` / `catppuccin` / `rose-pine`; light themes always use a fixed light
palette), `RIGHT_ALIGN`, `EDGE_PAD` (drawable-width correction; bump if a CC build
truncates the right edge again), `JGAP` (min gap before a `│` junction is inserted),
`RL_SYNC` (cross-session rate-limit sync on/off; see above), `RL_REG_TTL` (session-registry
retention in sec from each session's last activity, default 7d), `BURN_SENS` (rate-limit burn-projection alarm sensitivity —
`conservative` alarms only ≤30m to exhaust / `balanced` default ~90m+ / `sensitive` alarms
whenever exhaust is projected before reset; needs `RL_SYNC=true` since it samples the
reconciled authority; all levels still require a positive slope AND projected exhaust before
reset), and the last-message age tiers `LASTMSG_WARN` (Δ ≥ this → yellow, default 300s = 5-min
cache idle-cold) / `LASTMSG_STALE` (Δ ≥ this → red, default 3600s = extended cache gone). The
age colours track Anthropic's two prompt-cache TTLs (5 min / 1 h); the timestamp is shown as
honest elapsed text, only Δ carries the cache read. (The reconcile `mkdir`-lock knobs
`RL_LOCK_STALE` / `RL_LOCK_TRIES` / `RL_LOCK_WAIT` live at the top of `lib/collect.sh`, not the
entry point — they tune the serialization spin-lock, not appearance.)

The token segment shows **cumulative input+output only — cache tokens are excluded**, so the
number is stable across prompt-cache churn and is NOT a measure of real spend (cache-write
cost is deliberately not counted; see the Token usage section).
