---
name: plan-file
description: How a non-trivial change is planned, handed over and checked in the KHE workspace - the plan file and its ADR criteria, the plan-reviewer agent, the /goal line with its clauses, the model to run it on, and the plan-checker agent's check of the diff against the plan. Use when entering plan mode, writing or reviewing a plan file, handing over or running a /goal line.
---

# Plan file

The plan, execute and check steps of the `CLAUDE.md` Workflow. Review, See
it working and Close out stay there, since they apply to every change.

- **Plan** a non-trivial change in plan mode, with each step's check
  command. Plan files land in `repos/khe-meta/plans/` (`plansDirectory`).
  The operator does not switch modes: when a task needs a plan, enter plan
  mode yourself with the `EnterPlanMode` tool rather than planning in chat.
  The header is `**Card:** #<n>` and `**Plan review:**`. The plan says how;
  where it stands is on its card only (estate ADR-057): the state, what the
  operator must do, and the steps as a checklist, so the plan numbers its
  steps and ticks none. Make the card with the plan, outside the sandbox:
  `python3 scripts/cards.py new "<title>" --first "<what, how long>" --why
  "<why>" --done-when "<what is then true>" --plan <name> --repo <repo>...
  --step "<text>"... --mine "<operator's step>"...`, all in plain Estonian, with
  `--yours` when it waits for the operator, `--blocked-by <n>` when for
  other work, and `--agent` when the agent may take it to the end alone. A
  plan is **ready** when it has a Plan review count, no open question and a
  `## Run` section. **Startable**, which `next` starts on the operator's
  word: ready, and its card is labelled `agent saab ise`, not blocked and
  not the operator's turn. Under the
  header the plan opens with a
  `**TL;DR:**` of two to four plain sentences in the shape of a PR's
  (`AGENTS.md` "Who runs what"): what changes and what the operator will
  notice, what could go wrong, how to undo it. The same TL;DR, in
  Estonian, goes beside the `/goal` line when the plan is handed over.
  A gain the plan promises (money, energy, time) names the script or data it
  was computed from and how it will be measured, or says it cannot be.
  A new plan is at most 600 words when it is handed over, header and
  `## Run` included (`wc -w`); what a run adds later does not count. A
  longer one says why in a `**Length:**` header line. Cut what the code, an
  ADR or a linked doc already says, and answer a review finding by
  rewriting the step, not by adding a paragraph about it.
  The plan's Context names the ready-made solutions found for what it
  builds, which one was tried, and what it lacks that our own code fills
  (`AGENTS.md` "Judgement"); "none found" says where it looked. Context
  also lists the decisions the plan makes, each with its ADR or
  why it needs none. A decision needs one when it is hard to reverse,
  picks between real alternatives, and spans two or more repos or decides
  which repo owns a concern (estate ADR in `khe-architecture/decisions/`),
  or shapes one repo's architecture (that repo's
  `docs/decisions/`; khe-homelab's `docs/service-choices.md`). Not an
  estate ADR: an exception to an estate rule (a point of that ADR), one
  repo's design, one machine's set-up (its runbook) or an agent convention
  (`AGENTS.md`, `CLAUDE.md`). Amend an existing ADR before writing a new
  one: an extension, narrowing or exception edits it in place, and only a
  reversal gets a new ADR (khe-architecture `AGENTS.md` Rules 2 and 4).
  Writing it is a step of the plan, Accepted on the day the operator
  approves the plan. A plan in the area of a Proposed ADR says whether it
  accepts, changes or leaves it, and why.
  After writing the plan file and before handing over the `/goal` line,
  have the `plan-reviewer` agent (`.claude/agents/`, called without a
  `model` parameter, so it runs on opus) review it: what does the plan
  get wrong or leave out that would break the goal or correctness,
  which decision it makes lacks its ADR step, does it build something a
  ready-made solution already does, does the TL;DR still match the
  Steps, and is it over 600 words without a `**Length:**` reason? Gaps,
  not style. Verify
  each finding, fix the plan for the real ones, say which
  were dropped, and write `**Plan review:** <n> (<d> dropped)` under the
  plan's Card line for `retro`'s Caught line to copy. Plan mode names the file with a random slug and allows no
  other edits, so after leaving it rename the file (`git mv` once
  committed) to a descriptive kebab-case name (`n8n-removal.md`) before
  the `/goal` line names it, then commit and push it (root `AGENTS.md`,
  "Who runs what"), so the run can start on either machine.
- **Execute** a written plan through `/goal`, which only the operator can
  type: end the planning turn with the exact line to paste, a condition
  provable from output plus a turn cap, e.g. `/goal every step in
  repos/khe-meta/plans/x.md is checked, a plan-checker agent comparing the
  diff to the plan reports no unfixed gaps, grep -c '^## Outcome'
  repos/khe-meta/plans/x.md prints 1, and npm test exits 0 in the output,
  or stop after 20 turns`. The Outcome clause makes the retro part of the
  run. The same line and the model go into the plan's last section, `## Run`
  (`Model: <model>`, then the line in backticks), committed with the plan,
  so a session that did not write it can start it. When a step touches a surface `CLAUDE.md` Review names for
  `/security-review`, the line also has the clause "a security-reviewer
  agent's findings are each fixed or dropped with a reason", since as a
  separate step it gets skipped. Also offer the same line as a
  `mcp__ccd_session__start_session` card, so one click runs it in a fresh
  session. A card started on 2026-11-12 delivered the line to the new
  session as text in its brief, not as an active goal: the new session
  works to it as its task, and the goal evaluator runs only if the operator
  types the `/goal` line there. Say which model the goal session should
  run. The default is `sonnet`, for steps that are spelled out. `opus` when
  most steps are judgement calls (layout and copy, an ADR's wording, a
  security boundary), with that reason in `## Run`: Opus costs twice Sonnet
  per token, and parallel Opus runs hit the usage limit on 2026-11-30. A run
  of mostly mechanical steps with a few calls is not an opus run: settle
  those calls in the plan. No `/advisor`: it turns off on 2027-01-05. The
  card passes
  that model as `start_session`'s `model`, so the session starts on it
  rather than on the app's last pick. Pick the model before the session
  starts, since switching models inside a session drops the earlier thinking.
  A run marks what it is changing, because neither machine can see the
  other's running work: before its first edit `python3 scripts/cards.py start
  <n> <laptop|agent-vm|windows> <repo>...`, leaving khe-meta out. It refuses a
  blocked card, and one with a plan in a repo where another plan runs: then
  ask the operator. `tick <n> <step>` follows each
  finished step, counted from the card's top, the operator's steps included.
  A run that stops for the operator says so on the card before it ends the
  turn: `yours <n> "<what, how long>"`, or `review` when a build waits for
  the operator's look. Either frees its repos; the run that resumes calls
  `start` again.
- **Check against the plan** at the end of a `/goal` run, before the
  review: the `plan-checker` agent, called without a `model` parameter,
  compares the diff to the plan file.
  Every step implemented, the listed edge cases tested, nothing outside the
  plan's scope changed. The goal evaluator reads only the transcript, so
  "every step is checked" is the executor's own claim until this passes.
  It is a clause of the goal condition because as a separate step it
  gets skipped. Fix the real gaps and say which
  findings were dropped.
