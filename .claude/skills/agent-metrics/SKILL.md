---
name: agent-metrics
description: Refresh the agent-loop and cost numbers on khe.ee/agents and /agents/inside, once a week - run scripts/agent-metrics.sh and scripts/agent-cost.py into khe-architecture's metrics/agent-loop.json and metrics/agent-cost.json and push them when a number changed (estate ADR-044). Use when the operator asks to refresh the agent-loop numbers, or when next reports they are more than a week old.
---

# Agent-loop numbers

The numbers on `khe.ee/agents/` and `/agents/inside/` come from
`metrics/agent-loop.json` and `metrics/agent-cost.json` in
khe-architecture, which this refreshes once a week (estate ADR-044). The
script reads the plans' `**Caught:**` lines that `retro` writes, so a retro
does not run it. In the work account's instance, where `git push` is
refused, stop with one line saying the numbers wait for a session that can
push.

1. In `repos/khe-architecture` on a clean `main`, `git pull --ff-only`.
   Not on `main`, dirty, or the pull fails: stop with one line naming why.
2. From the root, run `bash scripts/agent-metrics.sh --since 2026-10-22
   --json > repos/khe-architecture/metrics/agent-loop.json`: unsandboxed on
   the laptop (it calls gh and reads remote refs), inside the sandbox on
   agent-vm. It takes about five minutes, so run it in the background and
   wait for it to finish. On the laptop only, since it reads both machines'
   transcripts and the repos as last fetched, also refresh the cost, in
   seconds: `for r in . repos/*/; do [ -d "$r/.git" ] && git -C "$r" fetch -q; done`, then
   `python3 scripts/agent-cost.py
   repos/khe-architecture/metrics/agent-cost.json > <scratchpad>/agent-cost.json`.
   It exits non-zero if a model from `SINCE` on lacks a price row in
   `scripts/plan-cost.sh` or if agent-vm cannot be read: stop and report it
   instead of copying; only when it exits 0, `cp` it over
   `repos/khe-architecture/metrics/agent-cost.json`.
3. Compare each updated file with its committed version without `.until`:
   `for f in agent-loop.json agent-cost.json; do diff -q <(git -C repos/khe-architecture show HEAD:metrics/$f | jq 'del(.until)') <(jq 'del(.until)' repos/khe-architecture/metrics/$f) >/dev/null && git -C repos/khe-architecture checkout -- metrics/$f; done`.
   If `git -C repos/khe-architecture status --porcelain metrics` is empty,
   say so in one line and skip step 4.
4. Otherwise run `bash scripts/check.sh` in `repos/khe-architecture`. When
   it passes, `git -C repos/khe-architecture add metrics`,
   then `KHE_REVIEW_SKIP="generated agent-loop snapshot" git -C
   repos/khe-architecture commit -m "agent-loop numbers"` as a command of
   its own, and push after the `@{u}..` check in the root `AGENTS.md`. When
   it fails, restore both files with
   `git -C repos/khe-architecture checkout -- metrics` and report the
   check's line.

5. Whichever way steps 1 to 4 end, run `bash scripts/agent-metrics.sh
   --since 2026-10-22` (no `--json`, same sandbox rule, in the background,
   alongside step 2) and keep its "Cost" section: the
   plans' `**Cost:**` lines summed per bucket, of which the page shows only
   the shares and the median.

6. On the laptop only, count the week's players of Over the Edge: in
   `repos/khe-meta`, after `git pull --ff-only`, unsandboxed,
   `GRAFANA_URL=<the address in khe-homelab scripts/mcp-grafana.sh> python3 -B
   ../khe-homelab/scripts/players.py --csv
   plans/research/over-the-edge-first-players/players.csv`, then commit that
   file and push. Once a week: it adds a row each time it runs.

The closing message says whether a count changed and what was pushed,
quotes the Cost section, and names the review skip and its reason, as
`AGENTS.md` "Workspace hooks" asks.
