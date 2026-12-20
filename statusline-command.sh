#!/usr/bin/env bash
# Reference: https://github.com/Raymondhou0917/claude-code-resources/blob/master/starter-kit/06-statusline.md
# Claude Code statusline — reads JSON from stdin, prints a single colored status line, plus one subagent summary line below
# it for a session that has counted agents: running ones from this session's subagent state while it is fresh, finished ones
# (resumable / gone) from the token cache, so the line stays after every agent has finished (see SUB_LINE_POS, read_sub_state
# and read_tokens in lib/collect.sh, build_sub_line in lib/render.sh).
# Left: path + resource state (model / ctx / quota) + last-message time; right: git / worktree, right-aligned to the terminal edge.
# A │ separator sits at the left/right junction (reads as " │ ", matching in-segment separators); when the line doesn't fit,
# segments degrade through a fixed sacrifice order and the right part is truncated with … — never overflows and gets hard-cut
# by the terminal.
#
# The entry point holds only config and the main flow; the implementation is split into two modules (collect vs render):
#   lib/collect.sh  stdin JSON parsing + theme / width / git / effort collected concurrently in the background
#   lib/render.sh   palette + single-line (left ── gap ── right) assembly and output
# Performance: every slow external command (jq/git/tail+grep) is parallelized; wall-clock = the slowest one (~20ms), not the sum.
# Hard rule: never use set -e anywhere (an FD read hitting EOF with no trailing newline returns rc=1 as a normal path; -e would kill it).
export LC_ALL=C   # pin the %.0f decimal format; avoids parse failures under comma-decimal locales

CTX_BAR=true       # ctx shows a gradient progress bar (█████░░░ N%); false falls back to plain text ctx:N%
CTX_RESERVE=20000  # output reserve (tokens) subtracted from the context window when the ctx % is computed locally. NOT a user
                   # preference: it mirrors Claude Code's own "Context low (N% remaining)" arithmetic, so the ctx % shown here and
                   # that warning's remaining % always add up to 100. Provenance: the value is a constant inside the CC binary,
                   # verified against CC 2.1.232 on 2026-08-14 by string-searching the binary; a future CC build may change it, so
                   # re-verify the same way and edit it HERE — this is the repo's single definition (lib/render.sh's ctx_aligned_pct
                   # reads this variable rather than repeating the number).
NORM_THINKING=true # thinking normally on: warn in red (no-think) only when it's off, stay silent when on (set false to invert: show gray "thinking" only when on)
PATH_CLICK=true    # make the path segment cmd+clickable WITHOUT changing what it displays. The statusline itself cannot carry a
                   # hyperlink: CC re-renders the line through its own style model and drops OSC 8 (measured on a real session — zero
                   # OSC 8 bytes reach the terminal, and FORCE_HYPERLINK does not change that). So the terminal does the opening
                   # instead, and this knob only publishes what it needs: this pane's working directory, written to
                   # ~/.claude/sl-cwd/<claude pid> by a detached job that never blocks a frame. The iTerm2 half is a one-off Smart
                   # Selection rule whose action runs scripts/open-pane-dir.sh (see README "Clickable path"). false = publish nothing.
SESSION_STATE=true # session-state segment at the end of the right half: needs you / running / wait agent / wait cmd / bg / stall?
                   # (see read_state in lib/collect.sh for the decision table). false = no job, no reads, the frame is exactly
                   # what it was before the segment existed.
SESSION_STATE_CMD="$HOME/.claude/scripts/session-state.py"   # derivation script, run off-frame as `CMD --pid <claude pid>`;
                   # missing or not executable = no segment (and no job). It reads Claude Code internals, so a Claude Code
                   # update can make it print nothing: the segment then disappears rather than showing a wrong state.
SL_STATE_TTL=90    # seconds a cached state record stays usable: above statusLine.refreshInterval (60), so a quiet pane's own
                   # periodic frames keep it fresh, and a record whose pane stopped rendering is ignored within two refreshes.
STYLE="tokyo-night-claude"     # color style: claude / tokyo-night / tokyo-night-claude / catppuccin / rose-pine (for dark themes; light themes always use the light palette)
RIGHT_ALIGN=true   # right-align the git/session part to the terminal edge; falls back to a │-separated join when width is unavailable or it doesn't fit
EDGE_PAD=4         # CC's statusline drawable area is N cols narrower than the width stty reports (overflow gets truncated to …);
                   # measured correction = 4. CC renders the line inside Ink's <Text wrap="truncate">, so it re-truncates whatever this script emits:
                   # drawable = COLUMNS - 4. Re-measured 2026-08-26 on CC 2.1.246 at a 166-col iTerm2 window, two independent ways:
                   # a session name ending in a CJK char lost exactly that char + …, and a git diffstat lost exactly its deletion count + ….
                   # With EDGE_PAD=3 the emitted line is 1 col too wide and CC eats the tail. Tune here if a future CC build changes its drawable area.
JGAP=2             # minimum whitespace gap for the two parts to count as "separated": gap>=JGAP → plain whitespace, no junction │; <JGAP → the parts are too tight,
                   # so insert a │ separator (truncating the name to make room if needed). Larger → fewer │; set 1 → a │ appears as soon as they nearly touch
RL_SYNC=true       # cross-session rate-limit sync. CC refreshes a session's rate_limits only after that session's own API responses, so an
                   # idle session keeps showing its last reading. When true, each window CLASS's (5h / 7d) authority in
                   # ~/.claude/sl-ratelimit-cache is the (used%, resets_at) of the FRESHEST observation: the session whose API-activity
                   # counter (cost.total_api_duration_ms) most recently advanced, whatever its start time and in either direction. So an
                   # idle session adopts a busier session's value, a genuine drop (Anthropic raised the cap → % recomputed down) is
                   # honoured, and after a window ROLLS an idle session adopts the live window's value AND countdown (no stale % + 0m).
                   # false → trust only this session's (possibly stale) value. See _reconcile_core in lib/collect.sh for the full rule.
RL_REG_TTL=604800  # session-registry retention (sec), measured from each session's last activity (its latest writable frame): drop a
                   # session's row once it has not written for this long. An open session writes every minute, so it keeps its row
                   # however long it stays open. Authority VALUES persist independently of this.
BURN_SENS="balanced" # rate-limit burn-projection alarm sensitivity (needs RL_SYNC=true — it samples the reconciled authority
                   # used%, so with sync off there is no series to project). Three levels: conservative (alarm only when ≤30m to
                   # exhaust) / balanced (default, alarm when projected exhaust is ≤~90m+ away) / sensitive (alarm whenever exhaust
                   # is projected before the window resets). ALL levels still require a positive burn slope AND a projected exhaust
                   # strictly before the window's reset; otherwise the segment stays hidden (the "show only when abnormal" rule).
                   # The alarm shows "↘<time-to-exhaust>" next to the 5h quota, coloured yellow >30m / red ≤30m.
# last-message age coloring — the time segment shows "HH:MM (Δ)" where Δ = how long since the last prompt; its COLOR signals
# prompt-cache freshness, NOT just elapsed time. Why these two thresholds (and not arbitrary ones): Anthropic's prompt cache TTL
# is idle-based and slides on every cache hit — it survives as long as you keep interacting, and only dies after going idle past
# the TTL. There are exactly two TTLs: 5 min (default) and 1 h (extended). So idle time IS the cache-liveness clock, and these two
# TTLs are the real breakpoints: <5m the (default) cache is still warm → continuing is near-free; 5m–1h the 5m cache has expired,
# the 1h one may still hold → next turn re-writes cache; ≥1h even the extended cache is gone → continuing costs a full cache write,
# same as a fresh session (consider starting one). Δ under 1 min is hidden (just "HH:MM"). The timestamp itself stays dim; only Δ colors.
# We deliberately show the honest elapsed time as text and let colour carry the cache meaning — the script CAN read CC's structured
# usage fields (current_usage / context_window: used%, exceeds_200k_tokens — the ctx meter keys on these), but none of them expose the
# actual prompt-cache TTL/state, so the colour stays an idle-time INFERENCE, never a literal "cache cold" assertion; the duration is a fact, the colour is the read.
LASTMSG_WARN=300   # Δ ≥ this (sec) → yellow: default 5-min prompt cache has gone idle-cold (5 min)
LASTMSG_STALE=3600 # Δ ≥ this (sec) → red: even the 1-hour extended cache is gone; continuing pays a full cache write (1 h)
SUB_LINE_POS=below # where the subagent summary line goes relative to the session line: below (printed after it) or above; any
                   # other value behaves as above. NOT a user knob: the settled layout (2026-10-02, second layout) is below
                   # (Claude Code draws every line this command prints between the input box and its own hint line, so below =
                   # directly under the session line). Claude Code carries a line's SGR state into the next line, so the
                   # summary line starts with a reset (build_sub_line) and the session line's bytes stay as they are.
                   # tests/run-tests.sh reads this constant; the cases pinning the shipped order check line positions.

# RL_REG_TTL floor: registry retention MUST never be shorter than the longest reset window (604800s / 7d). Retention runs from last
# activity, and the floor keeps the row of a session whose frames pause (the machine slept) for at least the longest window; a pruned
# session loses its pair history and counter and has to earn freshness again. Floor only (a larger value is kept); non-numeric/empty →
# 604800. One builtin test, no fork.
case "$RL_REG_TTL" in ''|*[!0-9]*) RL_REG_TTL=604800 ;; *) [ "$RL_REG_TTL" -ge 604800 ] || RL_REG_TTL=604800 ;; esac

case $0 in */*) SL_DIR=${0%/*} ;; *) SL_DIR=. ;; esac   # pure-bash dirname, saves a fork
. "$SL_DIR/lib/collect.sh"
. "$SL_DIR/lib/render.sh"

start_theme_job    # t=0: kick off the theme background job first; it overlaps the stdin parse in the next step
start_width_job    # at the same instant, start the terminal-width job (for the right-align gap); also never touches stdin
parse_input        # main shell blocks parsing the stdin JSON (the only reader of stdin)
start_tokens_job   # fire-and-forget: detached, gated token re-sum updates the cache for the next frame (never blocks this one)
$PATH_CLICK && start_cwdmap_job "$PPID"   # fire-and-forget: publish claude-pid → cwd for the terminal-side folder opener.
                   # $PPID must be read HERE, in the main shell: it is the claude process that owns this pane's tty, and a
                   # subshell's own $PPID is not it. CC's children have no controlling terminal, so the tty cannot be read on this side.
$SESSION_STATE && [ -x "$SESSION_STATE_CMD" ] && start_state_job "$PPID"   # fire-and-forget: derive this session's state
                   # tag for the NEXT frame (~21 ms of python, never waited on). $PPID read here in the main shell, as above.
reconcile_start    # cross-session rate-limit sync as a background FD job — its serialized cache read+awk+mv overlaps the git stage below
collect_status     # git×3 + effort scan collected concurrently, blocking until the slowest job finishes
read_theme         # the theme/width jobs are long done by now (covered by the two steps above), zero wait
read_width
reconcile_read     # reap the reconcile job: adopt the freshest used% any session has seen for this window (numeric-guarded)
read_tokens        # read this session's cached token totals and agent counts (agents_top / agents_gone / reused, thirteen-field
                   # line; tiny file, builtins only; the heavy sum and the counting run only in the bg job above)
read_quota_field   # alternate-billing quota (one tiny file; returns immediately unless SL_QUOTA_MATCH is set and matches)
read_sub_state     # this session's panel classes for the summary line (~/.claude/sl-subagents/<session_id>, written by
                   # subagent-status-line.sh): builtins only, zero forks; left empty (counted as 0) unless fresh, well-formed and non-zero
$SESSION_STATE && [ -x "$SESSION_STATE_CMD" ] && read_state "$PPID"   # registry status + cached record → state_label /
                   # state_detail / state_role; builtins only, zero forks; all empty = no segment

load_palette
build_left
build_right
build_sub_line     # "" when the summary-line total is 0 (no usable state and no counted agent; a reuse count alone included) →
                   # nothing at all is printed for it (no blank, no escape-only line)
[ -z "$_subline" ] || [ "$SUB_LINE_POS" = below ] || printf '%s\n' "$_subline"
render_line
[ -z "$_subline" ] || [ "$SUB_LINE_POS" != below ] || printf '%s\n' "$_subline"
